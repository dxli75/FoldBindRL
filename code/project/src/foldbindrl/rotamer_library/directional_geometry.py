"""Heavy-atom directional chemistry for explicit scaffold-frame rotamers."""

from __future__ import annotations

import hashlib
import math
import os
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Iterable, Mapping, Sequence

import numpy as np
from Bio.PDB import PDBParser

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .deep_aggregate import DEEP_AGGREGATE_CONTRACT
from .geometric_screen import PASS_STATUS as COARSE_PASS_STATUS


DIRECTIONAL_GEOMETRY_CONTRACT = "directional-rotamer-interaction-geometry-v1"
INTERACTION_PASS_STATUS = "PASS_INTERACTION_GEOMETRY"


class DirectionalGeometryError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class DirectionalGeometryConfig:
    aromatic_parallel_maximum_degrees: float = 35.0
    aromatic_t_shape_minimum_degrees: float = 55.0

    def __post_init__(self) -> None:
        if not 0.0 < self.aromatic_parallel_maximum_degrees < 90.0:
            raise DirectionalGeometryError("aromatic parallel threshold must be in (0, 90)")
        if not 0.0 < self.aromatic_t_shape_minimum_degrees < 90.0:
            raise DirectionalGeometryError("aromatic T-shape threshold must be in (0, 90)")
        if self.aromatic_parallel_maximum_degrees >= self.aromatic_t_shape_minimum_degrees:
            raise DirectionalGeometryError("aromatic orientation acceptance regions overlap")


_POSITIVE = {"H": ("ND1", "NE2"), "K": ("NZ",), "R": ("NE", "NH1", "NH2")}
_NEGATIVE = {"D": ("OD1", "OD2"), "E": ("OE1", "OE2")}
_DONOR = {
    "C": ("SG",), "H": ("ND1", "NE2"), "K": ("NZ",), "N": ("ND2",),
    "Q": ("NE2",), "R": ("NE", "NH1", "NH2"), "S": ("OG",),
    "T": ("OG1",), "W": ("NE1",), "Y": ("OH",),
}
_ACCEPTOR = {
    "C": ("SG",), "D": ("OD1", "OD2"), "E": ("OE1", "OE2"),
    "H": ("ND1", "NE2"), "M": ("SD",), "N": ("OD1",), "Q": ("OE1",),
    "S": ("OG",), "T": ("OG1",), "Y": ("OH",),
}
_AROMATIC = {
    "F": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "H": ("CG", "ND1", "CD2", "CE1", "NE2"),
    "W": ("CG", "CD1", "CD2", "NE1", "CE2", "CE3", "CZ2", "CZ3", "CH2"),
    "Y": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
}
_PARENT = {
    ("C", "SG"): "CB", ("H", "ND1"): "CG", ("H", "NE2"): "CE1",
    ("K", "NZ"): "CE", ("N", "ND2"): "CG", ("Q", "NE2"): "CD",
    ("R", "NE"): "CD", ("R", "NH1"): "CZ", ("R", "NH2"): "CZ",
    ("S", "OG"): "CB", ("T", "OG1"): "CB", ("W", "NE1"): "CD1",
    ("Y", "OH"): "CZ", ("D", "OD1"): "CG", ("D", "OD2"): "CG",
    ("E", "OE1"): "CD", ("E", "OE2"): "CD", ("N", "OD1"): "CG",
    ("Q", "OE1"): "CD", ("M", "SD"): "CG",
}
_TARGET_AROMATIC = {
    "PHE": _AROMATIC["F"], "HIS": _AROMATIC["H"],
    "TRP": _AROMATIC["W"], "TYR": _AROMATIC["Y"],
}


def _vector(value: Any) -> np.ndarray:
    result = np.asarray(value, dtype=np.float64)
    if result.shape != (3,) or not np.all(np.isfinite(result)):
        raise DirectionalGeometryError("coordinate must be a finite three-vector")
    return result


def _unit(value: Any) -> np.ndarray | None:
    vector = _vector(value)
    norm = float(np.linalg.norm(vector))
    return vector / norm if norm > 1.0e-8 else None


def _angle_degrees(left: Any, right: Any) -> float | None:
    first, second = _unit(left), _unit(right)
    if first is None or second is None:
        return None
    cosine = float(np.clip(np.dot(first, second), -1.0, 1.0))
    return math.degrees(math.acos(cosine))


def _plane_normal(points: Iterable[Any]) -> np.ndarray | None:
    values = np.stack([_vector(value) for value in points])
    if values.shape[0] < 3:
        return None
    centered = values - np.mean(values, axis=0)
    _, singular, vectors = np.linalg.svd(centered, full_matrices=False)
    if len(singular) < 2 or float(singular[1]) < 1.0e-8:
        return None
    return _unit(vectors[-1])


def receptor_aromatic_normals(structure_path: str | Path) -> dict[str, tuple[float, float, float]]:
    path = Path(structure_path).resolve()
    if not path.is_file():
        raise DirectionalGeometryError(f"receptor structure does not exist: {path}")
    structure = PDBParser(QUIET=True).get_structure("DIRECTIONAL_RECEPTOR", str(path))
    result = {}
    for model in structure:
        for chain in model:
            for residue in chain:
                residue_name = str(residue.get_resname()).upper()
                names = _TARGET_AROMATIC.get(residue_name)
                if names is None:
                    continue
                atoms = {atom.get_name(): atom for atom in residue.get_atoms()}
                normal = _plane_normal(atoms[name].coord for name in names if name in atoms)
                if normal is None:
                    continue
                label = f"{int(residue.id[1])}{str(residue.id[2]).strip()}"
                key = f"{chain.id}:{label}:{residue_name}"
                result[key] = tuple(float(value) for value in normal)
        break
    return result


def _expanded_atoms(record: Mapping[str, Any]) -> dict[str, Mapping[str, Any]]:
    expanded = record.get("expanded_rotamer")
    if not isinstance(expanded, Mapping):
        raise DirectionalGeometryError("coarse-pass record lacks expanded rotamer coordinates")
    atoms = expanded.get("atoms")
    if not isinstance(atoms, list) or not atoms:
        raise DirectionalGeometryError("expanded rotamer contains no side-chain heavy atoms")
    result = {str(atom["name"]): atom for atom in atoms}
    for atom in result.values():
        _vector(atom["xyz"])
    return result


def _feature_geometries(record: Mapping[str, Any], kind: str) -> list[dict[str, Any]]:
    aa = str(record["amino_acid"])
    atoms = _expanded_atoms(record)
    if kind == "NEGATIVE_CHARGE":
        names = _POSITIVE.get(aa, ())
    elif kind == "POSITIVE_CHARGE":
        names = _NEGATIVE.get(aa, ())
    elif kind == "HYDROGEN_BOND_ACCEPTOR":
        names = _DONOR.get(aa, ())
    elif kind == "HYDROGEN_BOND_DONOR":
        names = _ACCEPTOR.get(aa, ())
    elif kind == "AROMATIC":
        names = _AROMATIC.get(aa, ())
        points = [atoms[name]["xyz"] for name in names if name in atoms]
        normal = _plane_normal(points) if points else None
        if normal is None:
            return []
        center = np.mean(np.stack([_vector(value) for value in points]), axis=0)
        return [{
            "feature_name": "AROMATIC_RING",
            "position": center,
            "normal": normal,
        }]
    elif kind == "HYDROPHOBIC":
        excluded = set(_POSITIVE.get(aa, ())) | set(_NEGATIVE.get(aa, ()))
        points = [
            _vector(atom["xyz"])
            for name, atom in atoms.items()
            if str(atom["element"]).upper() in {"C", "S"} and name not in excluded
        ]
        if not points:
            return []
        return [{
            "feature_name": "HYDROPHOBIC_CENTER",
            "position": np.mean(np.stack(points), axis=0),
        }]
    else:
        return []
    result = []
    for name in names:
        if name not in atoms:
            continue
        feature = {"feature_name": name, "position": _vector(atoms[name]["xyz"])}
        parent_name = _PARENT.get((aa, name))
        if parent_name in atoms:
            feature["direction"] = _unit(
                _vector(atoms[name]["xyz"]) - _vector(atoms[parent_name]["xyz"])
            )
        result.append(feature)
    return result


class DirectionalInteractionEvaluator:
    def __init__(self, config: DirectionalGeometryConfig | None = None) -> None:
        self.config = config or DirectionalGeometryConfig()

    def evaluate(
        self,
        record: Mapping[str, Any],
        *,
        anchors: Sequence[Any],
        target_aromatic_normals: Mapping[str, Sequence[float]],
    ) -> dict[str, Any]:
        aa = str(record["amino_acid"])
        distance_hit_count = 0
        interaction_records = []
        failure_reasons = Counter()
        for anchor in anchors:
            if aa not in tuple(anchor.partner_amino_acids):
                continue
            kind = str(anchor.interaction_kind.value)
            features = _feature_geometries(record, kind)
            if not features:
                continue
            anchor_position = _vector(anchor.position.as_tuple())
            feature = min(
                features,
                key=lambda value: float(np.linalg.norm(value["position"] - anchor_position)),
            )
            distance = float(np.linalg.norm(feature["position"] - anchor_position))
            if distance > float(anchor.distance_tolerance):
                continue
            distance_hit_count += 1
            angle = None
            orientation_mode = "NON_DIRECTIONAL_DISTANCE"
            passed = True
            orientation_score = 1.0
            if kind in {"HYDROGEN_BOND_ACCEPTOR", "HYDROGEN_BOND_DONOR"}:
                if anchor.direction is None or feature.get("direction") is None:
                    passed = False
                    failure_reasons["FAIL_HYDROGEN_BOND_DIRECTION_UNAVAILABLE"] += 1
                else:
                    angle = _angle_degrees(
                        feature["direction"], anchor.direction.as_tuple()
                    )
                    tolerance = float(anchor.angular_tolerance_degrees or 45.0)
                    passed = angle is not None and angle <= tolerance
                    orientation_mode = "HYDROGEN_BOND_HEAVY_ATOM_DIRECTION"
                    observed_angle = float(angle) if angle is not None else 180.0
                    orientation_score = max(0.0, 1.0 - observed_angle / tolerance)
                    if not passed:
                        failure_reasons["FAIL_HYDROGEN_BOND_DIRECTION"] += 1
            elif kind == "AROMATIC":
                target_normal = target_aromatic_normals.get(anchor.receptor_residue_id)
                candidate_normal = feature.get("normal")
                if target_normal is None or candidate_normal is None:
                    passed = False
                    failure_reasons["FAIL_AROMATIC_NORMAL_UNAVAILABLE"] += 1
                else:
                    raw_angle = _angle_degrees(candidate_normal, target_normal)
                    angle = min(float(raw_angle), 180.0 - float(raw_angle))
                    if angle <= self.config.aromatic_parallel_maximum_degrees:
                        orientation_mode = "AROMATIC_PARALLEL_STACKING"
                        orientation_score = 1.0 - angle / self.config.aromatic_parallel_maximum_degrees
                    elif angle >= self.config.aromatic_t_shape_minimum_degrees:
                        orientation_mode = "AROMATIC_T_SHAPED"
                        orientation_score = (
                            angle - self.config.aromatic_t_shape_minimum_degrees
                        ) / (90.0 - self.config.aromatic_t_shape_minimum_degrees)
                    else:
                        passed = False
                        orientation_mode = "AROMATIC_DISALLOWED_OBLIQUE"
                        orientation_score = 0.0
                        failure_reasons["FAIL_AROMATIC_ORIENTATION"] += 1
            elif kind in {"NEGATIVE_CHARGE", "POSITIVE_CHARGE"}:
                orientation_mode = "SALT_BRIDGE_DISTANCE"
            elif kind == "HYDROPHOBIC":
                orientation_mode = "HYDROPHOBIC_CENTER_DISTANCE"

            distance_score = max(
                0.0, 1.0 - distance / float(anchor.distance_tolerance)
            )
            score = float(anchor.weight) * distance_score * orientation_score
            interaction_records.append({
                "anchor_id": anchor.candidate_id,
                "interaction_kind": kind,
                "receptor_residue_id": anchor.receptor_residue_id,
                "feature_name": feature["feature_name"],
                "distance_angstrom": distance,
                "angle_degrees": angle,
                "orientation_mode": orientation_mode,
                "passed": passed,
                "interaction_geometry_score": score,
            })
        passed_records = [value for value in interaction_records if value["passed"]]
        if passed_records:
            status = INTERACTION_PASS_STATUS
        elif distance_hit_count == 0:
            status = "FAIL_DIRECTIONAL_ANCHOR_DISTANCE"
        elif failure_reasons:
            status = sorted(failure_reasons.items(), key=lambda value: (-value[1], value[0]))[0][0]
        else:
            status = "FAIL_NO_INTERACTION_GEOMETRY"
        passed_records.sort(key=lambda value: (
            -float(value["interaction_geometry_score"]), value["anchor_id"]
        ))
        identity = {
            "candidate_id": record["candidate"]["candidate_id"],
            "coordinate_fingerprint": record["expanded_rotamer"]["coordinate_fingerprint"],
            "status": status,
            "config": asdict(self.config),
            "passed_interactions": passed_records,
        }
        return {
            "status": status,
            "distance_hit_count": distance_hit_count,
            "interaction_pass_count": len(passed_records),
            "interaction_geometry_score": sum(
                float(value["interaction_geometry_score"]) for value in passed_records
            ),
            "passed_interactions": passed_records,
            "failure_reason_counts": dict(sorted(failure_reasons.items())),
            "directional_geometry_ready": status == INTERACTION_PASS_STATUS,
            "production_rotamer_feasibility_ready": False,
            "evaluation_fingerprint": hashlib.sha256(canonical(identity)).hexdigest(),
        }


class DirectionalGeometryCollectionBuilder:
    def __init__(self, config: DirectionalGeometryConfig | None = None) -> None:
        self.config = config or DirectionalGeometryConfig()

    def build(
        self,
        *,
        deep_aggregate: Mapping[str, Any],
        deep_aggregate_sha256: str,
        workplan: Mapping[str, Any],
        workplan_sha256: str,
        shards: Sequence[Mapping[str, Any]],
        field: Any,
        field_sha256: str,
        receptor_sha256: str,
        target_aromatic_normals: Mapping[str, Sequence[float]],
        minimum_interaction_positions: int = 1,
    ) -> dict[str, Any]:
        if deep_aggregate.get("contract") != DEEP_AGGREGATE_CONTRACT:
            raise DirectionalGeometryError("unsupported deep aggregate contract")
        if deep_aggregate.get("deep_rotamer_evaluation_status") != "COMPLETE":
            raise DirectionalGeometryError("deep rotamer evaluation is not complete")
        if deep_aggregate.get("deep_workplan_sha256") != workplan_sha256:
            raise DirectionalGeometryError("deep aggregate/workplan provenance mismatch")
        if minimum_interaction_positions < 1:
            raise DirectionalGeometryError("minimum interaction positions must be positive")
        selected_source = deep_aggregate.get("selected")
        if not isinstance(selected_source, list) or not selected_source:
            raise DirectionalGeometryError("deep aggregate selected no directional inputs")
        selected_by_id = {str(value["context_id"]): value for value in selected_source}
        if len(selected_by_id) != len(selected_source):
            raise DirectionalGeometryError("deep aggregate selected duplicate contexts")
        if any(shard.get("field_artifact_sha256") != field_sha256 for shard in shards):
            raise DirectionalGeometryError("deep shard/interaction field provenance mismatch")

        evaluator = DirectionalInteractionEvaluator(self.config)
        status_counts = Counter()
        by_context = defaultdict(list)
        coarse_input_count = 0
        for shard in shards:
            for task in shard["task_results"]:
                context_id = str(task["context_id"])
                if context_id not in selected_by_id:
                    continue
                for record in task["pass_candidates"]:
                    if record["decision"]["status"] != COARSE_PASS_STATUS:
                        raise DirectionalGeometryError("non-passing record entered directional evaluation")
                    coarse_input_count += 1
                    evaluation = evaluator.evaluate(
                        record,
                        anchors=field.anchors,
                        target_aromatic_normals=target_aromatic_normals,
                    )
                    status_counts[evaluation["status"]] += 1
                    if evaluation["status"] == INTERACTION_PASS_STATUS:
                        by_context[context_id].append({
                            "task_id": task["task_id"],
                            "context_id": context_id,
                            "scaffold_id": task["scaffold_id"],
                            "pose_id": task["pose_id"],
                            "residue_index_zero_based": task["residue_index_zero_based"],
                            "residue_label": task["residue_label"],
                            "amino_acid": record["amino_acid"],
                            "opportunity": record["opportunity"],
                            "candidate": record["candidate"],
                            "expanded_rotamer": record["expanded_rotamer"],
                            "coarse_decision": record["decision"],
                            "directional_evaluation": evaluation,
                        })

        expected_coarse_inputs = sum(
            int(value["pass_candidate_count"]) for value in selected_source
        )
        if coarse_input_count != expected_coarse_inputs:
            raise DirectionalGeometryError(
                "selected-context coarse-pass inventory differs from deep aggregate"
            )

        summaries = []
        candidates = []
        for context_id, source in selected_by_id.items():
            values = by_context.get(context_id, [])
            positions = {str(value["residue_label"]) for value in values}
            kinds = Counter(
                interaction["interaction_kind"]
                for value in values
                for interaction in value["directional_evaluation"]["passed_interactions"]
            )
            score = sum(
                float(value["directional_evaluation"]["interaction_geometry_score"])
                * float(value["candidate"]["probability"])
                * float(value["opportunity"])
                for value in values
            )
            summaries.append({
                "context_id": context_id,
                "deep_rotamer_rank": int(source["deep_rotamer_rank"]),
                "scaffold_id": source["scaffold_id"],
                "scaffold_static_id": source["scaffold_static_id"],
                "pose_id": source["pose_id"],
                "source_family": source["source_family"],
                "coarse_pass_candidate_count": int(source["pass_candidate_count"]),
                "interaction_ready_candidate_count": len(values),
                "interaction_position_count": len(positions),
                "interaction_residue_labels": sorted(positions),
                "interaction_amino_acids": sorted({value["amino_acid"] for value in values}),
                "interaction_kind_counts": dict(sorted(kinds.items())),
                "probability_opportunity_directional_score": score,
            })
            candidates.extend(values)
        summaries.sort(key=lambda value: (
            -int(value["interaction_position_count"]),
            -float(value["probability_opportunity_directional_score"]),
            -int(value["interaction_ready_candidate_count"]),
            int(value["deep_rotamer_rank"]),
            value["context_id"],
        ))
        for rank, value in enumerate(summaries, 1):
            value["directional_geometry_rank"] = rank
        eligible = [
            value for value in summaries
            if int(value["interaction_position_count"]) >= minimum_interaction_positions
        ]
        eligible_ids = {value["context_id"] for value in eligible}
        retained_candidates = [
            value for value in candidates if value["context_id"] in eligible_ids
        ]
        interaction_kinds = Counter(
            interaction["interaction_kind"]
            for value in retained_candidates
            for interaction in value["directional_evaluation"]["passed_interactions"]
        )
        core = {
            "contract": DIRECTIONAL_GEOMETRY_CONTRACT,
            "target_id": deep_aggregate["target_id"],
            "deep_aggregate_sha256": deep_aggregate_sha256,
            "deep_aggregate_fingerprint": deep_aggregate["aggregate_fingerprint"],
            "deep_workplan_sha256": workplan_sha256,
            "interaction_field_sha256": field_sha256,
            "receptor_sha256": receptor_sha256,
            "config": asdict(self.config),
            "source_shard_count": len(shards),
            "source_selected_context_count": len(selected_source),
            "coarse_pass_candidate_input_count": coarse_input_count,
            "evaluation_status_counts": dict(sorted(status_counts.items())),
            "interaction_ready_candidate_count": status_counts.get(INTERACTION_PASS_STATUS, 0),
            "interaction_ready_context_count": len(eligible),
            "interaction_ready_scaffold_count": len(
                {value["scaffold_id"] for value in eligible}
            ),
            "interaction_kind_counts": dict(sorted(interaction_kinds.items())),
            "selection": {
                "minimum_interaction_positions": minimum_interaction_positions,
                "selected_context_count": len(eligible),
                "selected_context_ids": [value["context_id"] for value in eligible],
                "purpose": "SIMULTANEOUS_SIDECHAIN_PACKING_INPUT",
            },
            "contexts": summaries,
            "selected": eligible,
            "candidates": retained_candidates,
            "score_semantics": "DIRECTIONAL_CHEMICAL_GEOMETRY_NOT_AFFINITY",
            "directional_interaction_geometry_status": "COMPLETE",
            "simultaneous_sidechain_packing_status": "PENDING",
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {
            **core,
            "collection_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
        }


class DirectionalGeometryStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "directional_rotamer_geometry"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != DIRECTIONAL_GEOMETRY_CONTRACT:
            raise DirectionalGeometryError("unsupported directional geometry contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise DirectionalGeometryError("content-addressed directional artifact collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise DirectionalGeometryError("stored directional artifact failed SHA256 roundtrip")
        return destination, artifact_sha
