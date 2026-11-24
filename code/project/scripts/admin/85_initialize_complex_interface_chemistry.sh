#!/usr/bin/env bash
# FoldBindRL_next Stage 10AD: observed chemistry for validity-passing Boltz2 complexes.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/85_initialize_complex_interface_chemistry.log"
    local payload="${log_root}/foldbindrl_stage10ad_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AD_STATUS=FAIL\nRC=851\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 851
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AD_STATUS=FAIL\nRC=852\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 852
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/complex_validity_gate.py" ] || \
       [ ! -f "$project/src/foldbindrl/workers/boltz2_cli_complex.py" ]; then
        printf 'STAGE_10AD_STATUS=FAIL\nRC=853\nREASON=STAGE_10AC_OR_BOLTZ_EVIDENCE_READER_MISSING\nLOG=%s\n' "$log_file"
        return 853
    fi
    mkdir -p "$project/src/foldbindrl/evaluators" "$project/scripts/data" \
        "$project/tests/unit/evaluators" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 854
    if [ -e "$payload" ]; then
        printf 'STAGE_10AD_STATUS=FAIL\nRC=854\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 854
    fi
    mkdir -p "$payload/src/foldbindrl/evaluators" "$payload/scripts/data" \
        "$payload/tests/unit/evaluators" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 854

    cat >"$payload/src/foldbindrl/evaluators/complex_interface_chemistry.py" <<'PY'
"""Observed heavy-atom chemistry across a predicted protein-protein interface."""

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Iterable

import numpy as np
from Bio.PDB.Polypeptide import is_aa

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.input.structure_loader import StructureLoader


CHEMISTRY_CONTRACT = "boltz2-observed-interface-chemistry-v1"


class InterfaceChemistryError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class InterfaceChemistryConfig:
    contact_cutoff_angstrom: float = 5.0
    hydrogen_bond_distance_maximum: float = 3.5
    hydrogen_bond_base_angle_minimum_degrees: float = 90.0
    salt_bridge_distance_maximum: float = 4.0
    hydrophobic_distance_maximum: float = 4.5
    aromatic_centroid_distance_maximum: float = 6.0
    aromatic_parallel_angle_maximum_degrees: float = 30.0
    aromatic_t_angle_minimum_degrees: float = 60.0
    receptor_chain_id: str = "A"
    binder_chain_id: str = "B"

    def validate(self) -> None:
        distances = (
            self.hydrogen_bond_distance_maximum, self.salt_bridge_distance_maximum,
            self.hydrophobic_distance_maximum, self.contact_cutoff_angstrom,
            self.aromatic_centroid_distance_maximum,
        )
        if any(value <= 0.0 for value in distances):
            raise InterfaceChemistryError("chemistry distances must be positive")
        if not 0.0 <= self.hydrogen_bond_base_angle_minimum_degrees <= 180.0 \
                or not 0.0 <= self.aromatic_parallel_angle_maximum_degrees <= 90.0 \
                or not 0.0 <= self.aromatic_t_angle_minimum_degrees <= 90.0:
            raise InterfaceChemistryError("chemistry angles are invalid")
        if self.receptor_chain_id == self.binder_chain_id:
            raise InterfaceChemistryError("receptor and binder chain identities must differ")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "observed-interface-chemistry-config-v1", **asdict(self),
        })).hexdigest()


_DONOR_BASES = {
    "ARG": {"NE": "CD", "NH1": "CZ", "NH2": "CZ"},
    "ASN": {"ND2": "CG"}, "GLN": {"NE2": "CD"},
    "HIS": {"ND1": "CG", "NE2": "CD2"}, "LYS": {"NZ": "CE"},
    "SER": {"OG": "CB"}, "THR": {"OG1": "CB"}, "TRP": {"NE1": "CD1"},
    "TYR": {"OH": "CZ"}, "CYS": {"SG": "CB"},
}
_ACCEPTORS = {
    "ASP": {"OD1", "OD2"}, "GLU": {"OE1", "OE2"},
    "ASN": {"OD1"}, "GLN": {"OE1"}, "HIS": {"ND1", "NE2"},
    "SER": {"OG"}, "THR": {"OG1"}, "TYR": {"OH"}, "CYS": {"SG"},
}
_POSITIVE = {"ARG": {"NE", "NH1", "NH2"}, "LYS": {"NZ"}}
_NEGATIVE = {"ASP": {"OD1", "OD2"}, "GLU": {"OE1", "OE2"}}
_HYDROPHOBIC = {"ALA", "VAL", "LEU", "ILE", "MET", "PHE", "TRP", "TYR", "CYS"}
_AROMATIC_RINGS = {
    "PHE": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TYR": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TRP": ("CD2", "CE2", "CE3", "CZ2", "CZ3", "CH2"),
    "HIS": ("CG", "ND1", "CD2", "CE1", "NE2"),
}
_BACKBONE = {"N", "CA", "C", "O", "OXT"}


def _label(residue: Any) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _residues(chain: Any) -> tuple[Any, ...]:
    return tuple(
        value for value in chain
        if str(value.id[0]).strip() in {"", " "} and is_aa(value, standard=False)
    )


def _coord(atom: Any) -> np.ndarray:
    return np.asarray(atom.coord, dtype=np.float64)


def _distance(left: Any, right: Any) -> float:
    return float(np.linalg.norm(_coord(left) - _coord(right)))


def _heavy_atoms(residue: Any, *, sidechain_only: bool = False) -> tuple[Any, ...]:
    values = []
    for atom in residue.get_atoms():
        name = str(atom.name).strip().upper()
        element = str(getattr(atom, "element", "")).strip().upper()
        if element == "H" or name.startswith("H") or (sidechain_only and name in _BACKBONE):
            continue
        values.append(atom)
    return tuple(values)


def _minimum_residue_distance(left: Any, right: Any) -> float:
    left_atoms, right_atoms = _heavy_atoms(left), _heavy_atoms(right)
    if not left_atoms or not right_atoms:
        return math.inf
    return min(_distance(a, b) for a in left_atoms for b in right_atoms)


def _angle(base: Any, donor: Any, acceptor: Any) -> float:
    first = _coord(base) - _coord(donor)
    second = _coord(acceptor) - _coord(donor)
    denominator = float(np.linalg.norm(first) * np.linalg.norm(second))
    if denominator == 0.0:
        return 0.0
    cosine = float(np.clip(np.dot(first, second) / denominator, -1.0, 1.0))
    return math.degrees(math.acos(cosine))


def _donors(residue: Any):
    name = str(residue.resname).strip().upper()
    mapping = dict(_DONOR_BASES.get(name, {}))
    if name != "PRO" and "N" in residue and "CA" in residue:
        mapping["N"] = "CA"
    for donor_name, base_name in mapping.items():
        if donor_name in residue and base_name in residue:
            yield residue[donor_name], residue[base_name]


def _acceptors(residue: Any):
    name = str(residue.resname).strip().upper()
    names = set(_ACCEPTORS.get(name, set()))
    names.update(value for value in ("O", "OXT") if value in residue)
    for atom_name in sorted(names):
        if atom_name in residue:
            yield residue[atom_name]


def _charge_atoms(residue: Any, table):
    name = str(residue.resname).strip().upper()
    return tuple(residue[value] for value in table.get(name, set()) if value in residue)


def _ring(residue: Any):
    names = _AROMATIC_RINGS.get(str(residue.resname).strip().upper())
    if not names or any(value not in residue for value in names):
        return None
    points = np.stack([_coord(residue[value]) for value in names])
    centroid = np.mean(points, axis=0)
    _, _, vectors = np.linalg.svd(points - centroid, full_matrices=False)
    normal = vectors[-1]
    return centroid, normal


def evaluate_interface_chemistry(
    structure_path: str | Path,
    *,
    target_patch_residue_labels: Iterable[str],
    config: InterfaceChemistryConfig | None = None,
) -> dict[str, Any]:
    cfg = config or InterfaceChemistryConfig()
    cfg.validate()
    loaded = StructureLoader().load(structure_path)
    model = loaded.first_model
    if cfg.receptor_chain_id not in model or cfg.binder_chain_id not in model:
        raise InterfaceChemistryError("predicted complex lacks receptor A or binder B")
    receptor = _residues(model[cfg.receptor_chain_id])
    binder = _residues(model[cfg.binder_chain_id])
    patch = {str(value) for value in target_patch_residue_labels}
    if not receptor or not binder or not patch:
        raise InterfaceChemistryError("receptor, binder, or target patch is empty")

    contacts = {
        (_label(left), _label(right)) for left in receptor for right in binder
        if _minimum_residue_distance(left, right) <= cfg.contact_cutoff_angstrom
    }
    interactions: list[dict[str, Any]] = []

    def add(kind, left_residue, right_residue, left_atom=None, right_atom=None, **metrics):
        interactions.append({
            "kind": kind,
            "receptor_residue_label": _label(left_residue),
            "receptor_residue_name": str(left_residue.resname).strip().upper(),
            "binder_residue_label": _label(right_residue),
            "binder_residue_name": str(right_residue.resname).strip().upper(),
            "receptor_atom": str(left_atom.name).strip() if left_atom is not None else None,
            "binder_atom": str(right_atom.name).strip() if right_atom is not None else None,
            **metrics,
        })

    for left in receptor:
        for right in binder:
            pair = (_label(left), _label(right))
            if pair not in contacts:
                continue
            for donor, base in _donors(left):
                for acceptor in _acceptors(right):
                    distance = _distance(donor, acceptor)
                    angle = _angle(base, donor, acceptor)
                    if distance <= cfg.hydrogen_bond_distance_maximum \
                            and angle >= cfg.hydrogen_bond_base_angle_minimum_degrees:
                        add("HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE", left, right, donor, acceptor,
                            donor_chain="RECEPTOR", distance_angstrom=distance,
                            donor_base_angle_degrees=angle)
            for donor, base in _donors(right):
                for acceptor in _acceptors(left):
                    distance = _distance(donor, acceptor)
                    angle = _angle(base, donor, acceptor)
                    if distance <= cfg.hydrogen_bond_distance_maximum \
                            and angle >= cfg.hydrogen_bond_base_angle_minimum_degrees:
                        add("HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE", left, right, acceptor, donor,
                            donor_chain="BINDER", distance_angstrom=distance,
                            donor_base_angle_degrees=angle)
            charge_pairs = (
                (_charge_atoms(left, _POSITIVE), _charge_atoms(right, _NEGATIVE)),
                (_charge_atoms(left, _NEGATIVE), _charge_atoms(right, _POSITIVE)),
            )
            if any(_distance(a, b) <= cfg.salt_bridge_distance_maximum
                   for left_atoms, right_atoms in charge_pairs for a in left_atoms for b in right_atoms):
                add("SALT_BRIDGE_CANDIDATE", left, right)
            left_name, right_name = str(left.resname).strip().upper(), str(right.resname).strip().upper()
            if left_name in _HYDROPHOBIC and right_name in _HYDROPHOBIC:
                left_atoms = tuple(a for a in _heavy_atoms(left, sidechain_only=True)
                                   if str(getattr(a, "element", "")).strip().upper() in {"C", "S"})
                right_atoms = tuple(a for a in _heavy_atoms(right, sidechain_only=True)
                                    if str(getattr(a, "element", "")).strip().upper() in {"C", "S"})
                if any(_distance(a, b) <= cfg.hydrophobic_distance_maximum
                       for a in left_atoms for b in right_atoms):
                    add("HYDROPHOBIC_CONTACT", left, right)
            left_ring, right_ring = _ring(left), _ring(right)
            if left_ring is not None and right_ring is not None:
                centroid_distance = float(np.linalg.norm(left_ring[0] - right_ring[0]))
                cosine = float(np.clip(abs(np.dot(left_ring[1], right_ring[1])), 0.0, 1.0))
                plane_angle = math.degrees(math.acos(cosine))
                orientation = None
                if plane_angle <= cfg.aromatic_parallel_angle_maximum_degrees:
                    orientation = "PARALLEL_LIKE"
                elif plane_angle >= cfg.aromatic_t_angle_minimum_degrees:
                    orientation = "T_LIKE"
                if centroid_distance <= cfg.aromatic_centroid_distance_maximum and orientation:
                    add("AROMATIC_CONTACT", left, right,
                        centroid_distance_angstrom=centroid_distance,
                        plane_angle_degrees=plane_angle, orientation=orientation)

    supported_pairs = sorted({
        (value["receptor_residue_label"], value["binder_residue_label"])
        for value in interactions
    })
    patch_supported = sorted({left for left, _ in supported_pairs if left in patch})
    kinds = {value["kind"] for value in interactions}
    kind_counts = {kind: sum(value["kind"] == kind for value in interactions) for kind in sorted(kinds)}
    core = {
        "contract": CHEMISTRY_CONTRACT,
        "config_fingerprint": cfg.fingerprint,
        "contact_residue_pair_count": len(contacts),
        "chemically_supported_residue_pair_count": len(supported_pairs),
        "chemical_support_fraction": len(supported_pairs) / len(contacts) if contacts else 0.0,
        "interaction_kind_count": len(kinds),
        "interaction_kind_counts": kind_counts,
        "interaction_record_count": len(interactions),
        "target_patch_chemically_supported_residue_count": len(patch_supported),
        "target_patch_chemical_coverage": len(patch_supported) / len(patch),
        "target_patch_chemically_supported_residue_labels": patch_supported,
        "interaction_inventory": interactions,
        "interaction_inventory_sha256": hashlib.sha256(canonical(interactions)).hexdigest(),
        "hydrogen_bond_semantics": "HEAVY_ATOM_DONOR_BASE_DIRECTIONAL_CANDIDATE_WITHOUT_EXPLICIT_HYDROGEN",
        "score_is_affinity": False,
    }
    return {**core, "chemistry_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
PY

    cat >"$payload/scripts/data/cache_complex_interface_chemistry.py" <<'PY'
#!/usr/bin/env python3
"""Cache observed chemistry for Stage 10AC validity-passing complexes."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.complex_interface_chemistry import (
    InterfaceChemistryConfig, InterfaceChemistryError, evaluate_interface_chemistry,
)
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.runtime import ProjectPaths
from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore


CONTRACT = "boltz2-validity-passing-interface-chemistry-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "complex_interface_chemistry"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterfaceChemistryError("content-addressed interface-chemistry collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--expected-passing-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        interface_path, interface = load_content_addressed(
            args.interface_evidence_artifact,
            "boltz2-complex-interface-evidence-collection-v1",
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, "boltz2-complex-validity-gate-collection-v1",
        )
        if gate.get("source_interface_evidence_sha256") != interface_path.stem \
                or gate.get("target_id") != interface.get("target_id"):
            raise InterfaceChemistryError("validity gate and interface evidence provenance differ")
        keys = tuple(sorted(str(value) for value in gate.get("eligible_runtime_request_keys", [])))
        if len(keys) != int(gate.get("validity_pass_count", -1)) or len(set(keys)) != len(keys):
            raise InterfaceChemistryError("validity-passing request inventory differs")
        if args.expected_passing_count > 0 and len(keys) != args.expected_passing_count:
            raise InterfaceChemistryError("validity-passing count differs from expectation")
        if int(gate.get("mcts_backup_count", -1)) != 0 \
                or int(gate.get("rl_replay_record_count", -1)) != 0:
            raise InterfaceChemistryError("validity gate unexpectedly contains learning state")
        source_by_key = {str(value["runtime_request_key"]): value for value in interface["results"]}
        target = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.target_manifest, patch_path=args.target_patch,
        )
        if target.target_id != gate["target_id"] \
                or target.patch.patch_fingerprint != gate["target_patch_fingerprint"]:
            raise InterfaceChemistryError("target registry differs from validity gate")
        patch_labels = tuple(value.label() for value in target.patch.residues)
        store, config = Boltz2EvidenceStore(args.project_root), InterfaceChemistryConfig()
        results = []
        for key in keys:
            source = source_by_key.get(key)
            record = store.load(key)
            if source is None or record is None:
                raise InterfaceChemistryError(f"passing complex evidence is missing: {key}")
            structure = store.structure_root / f"{key}.cif"
            chemistry = evaluate_interface_chemistry(
                structure, target_patch_residue_labels=patch_labels, config=config,
            )
            if chemistry["contact_residue_pair_count"] != source["geometry"]["contact_residue_pair_count"]:
                raise InterfaceChemistryError("chemistry and Stage 10AB contact inventories differ")
            results.append({
                "runtime_request_key": key,
                "root_ids": source["root_ids"],
                "binder_sequence": source["binder_sequence"],
                "structure_sha256": source["structure_sha256"],
                "confidence_summary": source["confidence_summary"],
                "geometry_fingerprint": source["geometry"]["geometry_fingerprint"],
                "chemistry": chemistry,
            })
        support = [value["chemistry"]["chemical_support_fraction"] for value in results]
        patch_coverage = [value["chemistry"]["target_patch_chemical_coverage"] for value in results]
        kinds = Counter(
            kind for value in results for kind, count in value["chemistry"]["interaction_kind_counts"].items()
            for _ in range(int(count))
        )
        document = {
            "contract": CONTRACT,
            "target_id": target.target_id,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "target_registry_fingerprint": target.registry_fingerprint,
            "target_patch_fingerprint": target.patch.patch_fingerprint,
            "chemistry_config_fingerprint": config.fingerprint,
            "candidate_count": len(results),
            "results": results,
            "interaction_kind_counts": dict(sorted(kinds.items())),
            "chemical_support_fraction_minimum": min(support),
            "chemical_support_fraction_median": statistics.median(support),
            "chemical_support_fraction_maximum": max(support),
            "target_patch_chemical_coverage_minimum": min(patch_coverage),
            "target_patch_chemical_coverage_median": statistics.median(patch_coverage),
            "target_patch_chemical_coverage_maximum": max(patch_coverage),
            "observed_interface_chemistry_status": "COMPLETE",
            "hydrogen_bond_semantics": "HEAVY_ATOM_DIRECTIONAL_CANDIDATE_NOT_EXPLICIT_HYDROGEN",
            "score_semantics": "OBSERVED_INTERFACE_CHEMISTRY_NOT_AFFINITY",
            "anchor_realization_status": "PENDING_PREDICTED_COMPLEX_TO_DESIGN_ANCHOR_RECONCILIATION",
            "terminal_reward_status": "PENDING_ANCHOR_RECONCILIATION_AND_METRIC_MAPPING",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "interaction_kind_counts": document["interaction_kind_counts"],
            "chemical_support_fraction_minimum": document["chemical_support_fraction_minimum"],
            "chemical_support_fraction_median": document["chemical_support_fraction_median"],
            "chemical_support_fraction_maximum": document["chemical_support_fraction_maximum"],
            "target_patch_chemical_coverage_minimum": document["target_patch_chemical_coverage_minimum"],
            "target_patch_chemical_coverage_median": document["target_patch_chemical_coverage_median"],
            "target_patch_chemical_coverage_maximum": document["target_patch_chemical_coverage_maximum"],
            "observed_interface_chemistry_status": "COMPLETE",
            "anchor_realization_status": document["anchor_realization_status"],
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (InterfaceChemistryError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/evaluators/test_complex_interface_chemistry.py" <<'PY'
from pathlib import Path

from foldbindrl.evaluators.complex_interface_chemistry import evaluate_interface_chemistry


def _atom(serial, name, residue, chain, number, x, y, z, element):
    return (f"ATOM  {serial:5d} {name:^4s} {residue:>3s} {chain}{number:4d}    "
            f"{x:8.3f}{y:8.3f}{z:8.3f}  1.00 90.00          {element:>2s}\n")


def test_observed_salt_hbond_and_hydrophobic_candidates(tmp_path: Path):
    path = tmp_path / "chemistry.pdb"
    lines = [
        _atom(1, "N", "ASP", "A", 1, -2, 0, 0, "N"),
        _atom(2, "CA", "ASP", "A", 1, -1, 0, 0, "C"),
        _atom(3, "OD1", "ASP", "A", 1, 0, 0, 0, "O"),
        _atom(4, "N", "LEU", "A", 2, -2, 10, 0, "N"),
        _atom(5, "CA", "LEU", "A", 2, -1, 10, 0, "C"),
        _atom(6, "CD1", "LEU", "A", 2, 0, 10, 0, "C"), "TER\n",
        _atom(7, "N", "LYS", "B", 1, 6, 0, 0, "N"),
        _atom(8, "CA", "LYS", "B", 1, 5, 0, 0, "C"),
        _atom(9, "CE", "LYS", "B", 1, 4, 0, 0, "C"),
        _atom(10, "NZ", "LYS", "B", 1, 3, 0, 0, "N"),
        _atom(11, "N", "VAL", "B", 2, 6, 10, 0, "N"),
        _atom(12, "CA", "VAL", "B", 2, 5, 10, 0, "C"),
        _atom(13, "CG1", "VAL", "B", 2, 4, 10, 0, "C"), "TER\nEND\n",
    ]
    path.write_text("".join(lines), encoding="ascii")
    result = evaluate_interface_chemistry(path, target_patch_residue_labels=("1", "2"))
    assert result["interaction_kind_counts"]["SALT_BRIDGE_CANDIDATE"] == 1
    assert result["interaction_kind_counts"]["HYDROPHOBIC_CONTACT"] == 1
    assert result["interaction_kind_counts"]["HYDROGEN_BOND_HEAVY_ATOM_CANDIDATE"] >= 1
    assert result["target_patch_chemical_coverage"] == 1.0
    assert result["score_is_affinity"] is False
PY

    cat >"$payload/docs/architecture/complex_interface_chemistry.md" <<'MD'
# Observed complex-interface chemistry

Stage 10AD evaluates only validity-passing Boltz complexes. It records
heavy-atom directional hydrogen-bond candidates, salt-bridge candidates,
hydrophobic contacts and aromatic contacts. The absence of explicit hydrogen
coordinates is preserved in the contract: a donor-base angle is a directional
proxy, not proof of a hydrogen bond or binding affinity.

Every chemistry record remains bound to the Boltz structure hash, Stage 10AB
geometry fingerprint, Stage 10AC gate artifact and target-patch fingerprint.
Chemical support and target-patch chemical coverage remain observed features.
Anchor realization and final terminal-reward mapping are intentionally deferred.
MD

    install -m 0644 "$payload/src/foldbindrl/evaluators/complex_interface_chemistry.py" \
        "$project/src/foldbindrl/evaluators/complex_interface_chemistry.py" >>"$log_file" 2>&1 || return 855
    install -m 0750 "$payload/scripts/data/cache_complex_interface_chemistry.py" \
        "$project/scripts/data/cache_complex_interface_chemistry.py" >>"$log_file" 2>&1 || return 855
    install -m 0644 "$payload/tests/unit/evaluators/test_complex_interface_chemistry.py" \
        "$project/tests/unit/evaluators/test_complex_interface_chemistry.py" >>"$log_file" 2>&1 || return 855
    install -m 0644 "$payload/docs/architecture/complex_interface_chemistry.md" \
        "$project/docs/architecture/complex_interface_chemistry.md" >>"$log_file" 2>&1 || return 855

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AD_STATUS=FAIL\nRC=856\nTEST_RC=%s\nREASON=INTERFACE_CHEMISTRY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 856
    fi
    printf '%s\n' \
        'STAGE_10AD_STATUS=PASS' 'RC=0' \
        "PROJECT=$project" "PYTHON=$python_bin" \
        'VALIDITY_PASSING_COMPLEX_READER_READY=true' \
        'HEAVY_ATOM_DIRECTIONAL_HBOND_CANDIDATES_READY=true' \
        'SALT_BRIDGE_GEOMETRY_READY=true' \
        'HYDROPHOBIC_CONTACT_GEOMETRY_READY=true' \
        'AROMATIC_CONTACT_GEOMETRY_READY=true' \
        'TARGET_PATCH_CHEMISTRY_READY=true' \
        'ANCHOR_REALIZATION_PENDING=true' \
        'TERMINAL_REWARD_PENDING=true' \
        'MCTS_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
exit $?
