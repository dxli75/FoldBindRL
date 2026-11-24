#!/usr/bin/env bash
# FoldBindRL_next Stage 10Q: directional chemistry validation for deep-screen rotamer candidates.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/67_initialize_directional_interaction_geometry.log"
    local payload="${log_root}/payload.67.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=671\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 671
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=672\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 672
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/deep_aggregate.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/sentinel_aggregate.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/field_cache.py" ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=673\nREASON=STAGE_10P_OR_INTERACTION_FIELD_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 673
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import numpy, pytest; import Bio.PDB; from foldbindrl.interaction_field.field_cache import FieldCache; from foldbindrl.rotamer_library.deep_aggregate import DEEP_AGGREGATE_CONTRACT' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=674\nIMPORT_RC=%s\nREASON=DIRECTIONAL_GEOMETRY_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 674
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=675\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 675
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 675

    cat >"$payload/src/foldbindrl/rotamer_library/directional_geometry.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/evaluate_directional_rotamer_geometry.py" <<'PY'
#!/usr/bin/env python3
"""Evaluate directional chemical geometry for deep-screen rotamer candidates."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.rotamer_library.deep_aggregate import DEEP_AGGREGATE_CONTRACT
from foldbindrl.rotamer_library.directional_geometry import (
    DirectionalGeometryCollectionBuilder,
    DirectionalGeometryError,
    DirectionalGeometryStore,
    receptor_aromatic_normals,
)
from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader
from foldbindrl.rotamer_library.sentinel_aggregate import load_complete_shards


def _load_deep(source: Path):
    path = source.resolve()
    if not path.is_file() or sha256_file(path) != path.stem:
        raise DirectionalGeometryError("deep aggregate is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise DirectionalGeometryError("deep aggregate is not valid JSON") from error
    if document.get("contract") != DEEP_AGGREGATE_CONTRACT:
        raise DirectionalGeometryError("unsupported deep aggregate contract")
    return path, document


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--deep-aggregate", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--minimum-interaction-positions", default=1, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        deep_path, deep = _load_deep(args.deep_aggregate)
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        expected_shard_root = (
            project / "cache" / "rotamer_screen_shards" / workplan_path.stem
        )
        if args.shard_root.resolve() != expected_shard_root:
            raise DirectionalGeometryError("shard root differs from deep workplan root")
        shards = load_complete_shards(expected_shard_root, workplan)
        field_root = (project / "cache" / "interaction_fields").resolve()
        field_path = args.field_artifact.resolve()
        if field_path.parent != field_root:
            raise DirectionalGeometryError("field artifact must be in cache/interaction_fields")
        field = FieldCache(field_root).load(field_path.stem)
        receptor = args.receptor.resolve()
        receptor_sha = sha256_file(receptor)
        if receptor_sha != field.receptor_sha256:
            raise DirectionalGeometryError("receptor SHA256 differs from interaction field")
        document = DirectionalGeometryCollectionBuilder().build(
            deep_aggregate=deep,
            deep_aggregate_sha256=deep_path.stem,
            workplan=workplan,
            workplan_sha256=workplan_path.stem,
            shards=shards,
            field=field,
            field_sha256=field.artifact_sha256,
            receptor_sha256=receptor_sha,
            target_aromatic_normals=receptor_aromatic_normals(receptor),
            minimum_interaction_positions=args.minimum_interaction_positions,
        )
        stored_path = artifact_sha = None
        roundtrip = False
        if args.write:
            stored_path, artifact_sha = DirectionalGeometryStore(project).write(document)
            roundtrip = stored_path.read_bytes() == canonical(document)
            if not roundtrip:
                raise DirectionalGeometryError("directional artifact failed semantic roundtrip")
        print(json.dumps({
            "status": "PASS",
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "source_shard_count": document["source_shard_count"],
            "source_selected_context_count": document["source_selected_context_count"],
            "coarse_pass_candidate_input_count": document["coarse_pass_candidate_input_count"],
            "evaluation_status_counts": document["evaluation_status_counts"],
            "interaction_ready_candidate_count": document["interaction_ready_candidate_count"],
            "interaction_ready_context_count": document["interaction_ready_context_count"],
            "interaction_ready_scaffold_count": document["interaction_ready_scaffold_count"],
            "interaction_kind_counts": document["interaction_kind_counts"],
            "selected_context_count": document["selection"]["selected_context_count"],
            "top_context": document["selected"][0] if document["selected"] else None,
            "score_semantics": document["score_semantics"],
            "directional_interaction_geometry_status": document[
                "directional_interaction_geometry_status"
            ],
            "simultaneous_sidechain_packing_status": document[
                "simultaneous_sidechain_packing_status"
            ],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
            "written": args.write,
        }, sort_keys=True))
        return 0
    except (DirectionalGeometryError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_directional_geometry.py" <<'PY'
from types import SimpleNamespace

from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.rotamer_library.directional_geometry import (
    INTERACTION_PASS_STATUS,
    DirectionalInteractionEvaluator,
)


def _record(direction="aligned"):
    ce = [1.0, 0.0, 0.0] if direction == "aligned" else [-1.0, 0.0, 0.0]
    return {
        "amino_acid": "K",
        "candidate": {"candidate_id": "a" * 64},
        "expanded_rotamer": {
            "coordinate_fingerprint": "b" * 64,
            "atoms": [
                {"name": "CE", "element": "C", "xyz": ce},
                {"name": "NZ", "element": "N", "xyz": [0.0, 0.0, 0.0]},
            ],
        },
    }


def _anchor():
    return SimpleNamespace(
        candidate_id="c" * 64,
        interaction_kind=SimpleNamespace(value="HYDROGEN_BOND_ACCEPTOR"),
        receptor_residue_id="A:1:ASP",
        partner_amino_acids=("K",),
        position=Vector3(0.0, 0.0, 0.0),
        direction=Vector3(-1.0, 0.0, 0.0),
        distance_tolerance=1.5,
        angular_tolerance_degrees=45.0,
        weight=1.0,
    )


def test_heavy_atom_hydrogen_bond_direction_passes_when_aligned():
    result = DirectionalInteractionEvaluator().evaluate(
        _record("aligned"), anchors=(_anchor(),), target_aromatic_normals={}
    )
    assert result["status"] == INTERACTION_PASS_STATUS
    assert result["passed_interactions"][0]["angle_degrees"] == 0.0


def test_heavy_atom_hydrogen_bond_direction_rejects_opposite_orientation():
    result = DirectionalInteractionEvaluator().evaluate(
        _record("opposite"), anchors=(_anchor(),), target_aromatic_normals={}
    )
    assert result["status"] == "FAIL_HYDROGEN_BOND_DIRECTION"
    assert result["directional_geometry_ready"] is False
PY

    cat >"$payload/docs/architecture/directional_rotamer_interaction_geometry.md" <<'MD'
# Directional Rotamer Interaction Geometry

Stage 10Q reopens the full explicit coordinates retained for every deep coarse-pass rotamer in the Top-32 contexts. It
re-evaluates partner-typed anchors and adds chemistry-specific geometry: donor/acceptor heavy-atom direction for hydrogen
bonds, charged functional-group placement for salt bridges, receptor/candidate ring-plane relationships for aromatic
contacts, and carbon/sulfur center placement for hydrophobic contacts.

The interaction field already points hydrogen-bond anchors from the expected partner location back toward the receptor
functional atom. Candidate terminal-bond directions must align within the anchor's stored angular tolerance. Aromatic
contacts accept either parallel stacking or T-shaped ring-plane classes; ambiguous oblique orientations are rejected.

The artifact retains full side-chain coordinates for successful candidates so the next stage can solve simultaneous
multi-position packing. Independent directional success is still not proof that several side chains can coexist and is not
an affinity estimate; production MCTS and RL therefore remain gated.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=676\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 676
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=677\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 677
    fi
    chmod 750 "$project/scripts/data/evaluate_directional_rotamer_geometry.py" \
        >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" \
        "$project/tests/unit/input" "$project/tests/unit/scaffold_library" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/terminal" "$project/tests/unit/workers" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10Q_STATUS=FAIL\nRC=678\nTEST_RC=%s\nREASON=DIRECTIONAL_GEOMETRY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 678
    fi
    printf 'STAGE_10Q_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nHYDROGEN_BOND_HEAVY_ATOM_DIRECTION_READY=true\nSALT_BRIDGE_GEOMETRY_READY=true\nAROMATIC_RING_PLANE_GEOMETRY_READY=true\nHYDROPHOBIC_CONTACT_GEOMETRY_READY=true\nTOP32_DIRECTIONAL_EVALUATION_READY=true\nDIRECTIONAL_EXECUTION_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_ROTAMER_FEASIBILITY_READY=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
