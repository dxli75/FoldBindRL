#!/usr/bin/env bash
# FoldBindRL_next Stage 10AB: hash-bound Boltz2 complex-interface evidence audit.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/82_initialize_boltz2_complex_interface_evidence.log"
    local payload="${log_root}/foldbindrl_stage10ab_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AB_STATUS=FAIL\nRC=821\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 821
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AB_STATUS=FAIL\nRC=822\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 822
    fi
    if [ ! -f "$project/src/foldbindrl/workers/boltz2_cli_complex.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/target_registry.py" ]; then
        printf 'STAGE_10AB_STATUS=FAIL\nRC=823\nREASON=STAGE_10AA_OR_TARGET_REGISTRY_MISSING\nLOG=%s\n' "$log_file"
        return 823
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AB_STATUS=FAIL\nRC=824\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 824
    fi
    mkdir -p "$payload/src/foldbindrl/evaluators" "$payload/scripts/data" \
        "$payload/tests/unit/evaluators" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 824

    cat >"$payload/src/foldbindrl/evaluators/boltz2_complex_interface.py" <<'PY'
"""Observe-only geometric evidence from a hash-verified Boltz2 complex."""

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


INTERFACE_GEOMETRY_CONTRACT = "boltz2-complex-interface-geometry-v1"


class ComplexInterfaceError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class InterfaceGeometryConfig:
    contact_cutoff_angstrom: float = 5.0
    near_contact_cutoff_angstrom: float = 8.0
    severe_clash_cutoff_angstrom: float = 1.8
    receptor_chain_id: str = "A"
    binder_chain_id: str = "B"

    def validate(self) -> None:
        if not 0.0 < self.severe_clash_cutoff_angstrom \
                < self.contact_cutoff_angstrom < self.near_contact_cutoff_angstrom:
            raise ComplexInterfaceError("interface distance cutoffs are not strictly ordered")
        if len(self.receptor_chain_id) != 1 or len(self.binder_chain_id) != 1 \
                or self.receptor_chain_id == self.binder_chain_id:
            raise ComplexInterfaceError("receptor/binder chain identities are invalid")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "boltz2-interface-geometry-config-v1", **asdict(self),
        })).hexdigest()


def _residue_label(residue: Any) -> str:
    number = int(residue.id[1])
    insertion = str(residue.id[2]).strip()
    return f"{number}{insertion}"


def _polymer_residues(chain: Any) -> tuple[Any, ...]:
    return tuple(
        residue for residue in chain
        if str(residue.id[0]).strip() in {"", " "} and is_aa(residue, standard=False)
    )


def _heavy_coordinates(residue: Any) -> np.ndarray:
    coordinates = []
    for atom in residue.get_atoms():
        name = str(atom.name).strip().upper()
        element = str(getattr(atom, "element", "")).strip().upper()
        if element == "H" or name.startswith("H"):
            continue
        coordinates.append(np.asarray(atom.coord, dtype=np.float64))
    if not coordinates:
        return np.empty((0, 3), dtype=np.float64)
    return np.stack(coordinates, axis=0)


def evaluate_interface_geometry(
    structure_path: str | Path,
    *,
    target_patch_residue_labels: Iterable[str],
    config: InterfaceGeometryConfig | None = None,
) -> dict[str, Any]:
    cfg = config or InterfaceGeometryConfig()
    cfg.validate()
    loaded = StructureLoader().load(structure_path)
    model = loaded.first_model
    if cfg.receptor_chain_id not in model or cfg.binder_chain_id not in model:
        raise ComplexInterfaceError("Boltz complex lacks receptor chain A or binder chain B")
    receptor = _polymer_residues(model[cfg.receptor_chain_id])
    binder = _polymer_residues(model[cfg.binder_chain_id])
    if not receptor or not binder:
        raise ComplexInterfaceError("Boltz complex receptor or binder chain is empty")
    receptor_rows = [(_residue_label(value), _heavy_coordinates(value)) for value in receptor]
    binder_rows = [(_residue_label(value), _heavy_coordinates(value)) for value in binder]
    if any(value.size == 0 for _, value in receptor_rows + binder_rows):
        raise ComplexInterfaceError("polymer residue without heavy-atom coordinates")

    contact_cutoff2 = cfg.contact_cutoff_angstrom ** 2
    near_cutoff2 = cfg.near_contact_cutoff_angstrom ** 2
    clash_cutoff2 = cfg.severe_clash_cutoff_angstrom ** 2
    minimum2 = math.inf
    contact_pairs: list[tuple[str, str]] = []
    near_pairs: list[tuple[str, str]] = []
    severe_atom_pair_count = 0
    total_atom_pair_count = 0
    for receptor_label, receptor_atoms in receptor_rows:
        for binder_label, binder_atoms in binder_rows:
            squared = np.sum(
                (receptor_atoms[:, None, :] - binder_atoms[None, :, :]) ** 2,
                axis=2,
            )
            local_minimum = float(np.min(squared))
            minimum2 = min(minimum2, local_minimum)
            total_atom_pair_count += int(squared.size)
            severe_atom_pair_count += int(np.count_nonzero(squared < clash_cutoff2))
            if local_minimum <= near_cutoff2:
                near_pairs.append((receptor_label, binder_label))
            if local_minimum <= contact_cutoff2:
                contact_pairs.append((receptor_label, binder_label))

    receptor_interface = sorted({left for left, _ in contact_pairs}, key=lambda x: (int(''.join(filter(str.isdigit, x)) or 0), x))
    binder_interface = sorted({right for _, right in contact_pairs}, key=lambda x: (int(''.join(filter(str.isdigit, x)) or 0), x))
    patch = tuple(sorted({str(value) for value in target_patch_residue_labels}))
    if not patch:
        raise ComplexInterfaceError("target patch is empty")
    receptor_labels = {label for label, _ in receptor_rows}
    missing_patch = sorted(set(patch) - receptor_labels)
    if missing_patch:
        raise ComplexInterfaceError(f"target patch residues absent from predicted receptor: {missing_patch}")
    contacted_patch = sorted(set(patch) & set(receptor_interface))
    off_patch = sorted(set(receptor_interface) - set(patch))
    pair_inventory = [f"A:{left}|B:{right}" for left, right in sorted(contact_pairs)]
    core = {
        "contract": INTERFACE_GEOMETRY_CONTRACT,
        "config_fingerprint": cfg.fingerprint,
        "receptor_chain_id": cfg.receptor_chain_id,
        "binder_chain_id": cfg.binder_chain_id,
        "receptor_residue_count": len(receptor_rows),
        "binder_residue_count": len(binder_rows),
        "target_patch_residue_count": len(patch),
        "contact_residue_pair_count": len(contact_pairs),
        "near_contact_residue_pair_count": len(near_pairs),
        "receptor_interface_residue_count": len(receptor_interface),
        "binder_interface_residue_count": len(binder_interface),
        "contacted_target_patch_residue_count": len(contacted_patch),
        "off_patch_receptor_interface_residue_count": len(off_patch),
        "target_patch_coverage": len(contacted_patch) / len(patch),
        "patch_specificity": (
            len(contacted_patch) / len(receptor_interface) if receptor_interface else 0.0
        ),
        "binder_interface_fraction": len(binder_interface) / len(binder_rows),
        "minimum_inter_chain_heavy_atom_distance_angstrom": math.sqrt(minimum2),
        "severe_inter_chain_clash_atom_pair_count": severe_atom_pair_count,
        "total_inter_chain_heavy_atom_pair_count": total_atom_pair_count,
        "target_patch_residue_labels": list(patch),
        "contacted_target_patch_residue_labels": contacted_patch,
        "off_patch_receptor_interface_residue_labels": off_patch,
        "receptor_interface_residue_labels": receptor_interface,
        "binder_interface_residue_labels": binder_interface,
        "contact_pair_inventory_sha256": hashlib.sha256(canonical(pair_inventory)).hexdigest(),
    }
    return {**core, "geometry_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
PY

    cat >"$payload/scripts/data/cache_boltz2_complex_interface_evidence.py" <<'PY'
#!/usr/bin/env python3
"""Validate a complete Boltz2 batch and cache observe-only interface geometry."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.evaluators.boltz2_complex_interface import (
    ComplexInterfaceError, InterfaceGeometryConfig, evaluate_interface_geometry,
)
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.runtime import ProjectPaths
from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore


CONTRACT = "boltz2-complex-interface-evidence-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "boltz2_complex_interface_evidence"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ComplexInterfaceError("content-addressed interface evidence collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _summary(values):
    return min(values), statistics.median(values), max(values)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--boltz-run-artifact", required=True, type=Path)
    parser.add_argument("--target-manifest", required=True, type=Path)
    parser.add_argument("--target-patch", required=True, type=Path)
    parser.add_argument("--expected-record-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        run_path, run = load_content_addressed(
            args.boltz_run_artifact, "boltz2-complex-batch-run-v1",
        )
        total = int(run["total_workplan_task_count"])
        selected = int(run["selected_task_count"])
        verified = int(run["verified_record_count"])
        if run.get("execution_scope") != "FULL" \
                or run.get("complex_prediction_stage_status") != "COMPLETE" \
                or selected != total or verified != total:
            raise ComplexInterfaceError("Boltz2 full batch is incomplete")
        if args.expected_record_count > 0 and total != args.expected_record_count:
            raise ComplexInterfaceError("Boltz2 record count differs from the expected inventory")
        if int(run.get("mcts_backup_count", -1)) != 0 \
                or int(run.get("rl_replay_record_count", -1)) != 0:
            raise ComplexInterfaceError("Boltz run unexpectedly contains learning state")

        target = TargetRegistryLoader(
            ProjectPaths.from_project_root(args.project_root)
        ).load(manifest_path=args.target_manifest, patch_path=args.target_patch)
        if target.target_id != run.get("target_id"):
            raise ComplexInterfaceError("Boltz run target differs from target registry")
        patch_labels = tuple(value.label() for value in target.patch.residues)
        store = Boltz2EvidenceStore(args.project_root)
        config = InterfaceGeometryConfig()
        results = []
        keys = tuple(sorted(str(value) for value in run.get("runtime_request_keys", [])))
        if len(keys) != total or len(set(keys)) != total:
            raise ComplexInterfaceError("Boltz runtime-request inventory is incomplete or duplicated")
        for key in keys:
            record = store.load(key)
            if record is None:
                raise ComplexInterfaceError(f"Boltz evidence record is missing: {key}")
            if record.get("target_id") != target.target_id \
                    or record.get("receptor_sha256") != target.receptor.sha256 \
                    or record.get("prediction_status") != "COMPLETE" \
                    or not record.get("real_model_called"):
                raise ComplexInterfaceError("Boltz evidence target, receptor, or completion state differs")
            structure = store.structure_root / f"{key}.cif"
            if sha256_file(structure) != record.get("structure_sha256"):
                raise ComplexInterfaceError("Boltz structure hash differs during interface evaluation")
            geometry = evaluate_interface_geometry(
                structure, target_patch_residue_labels=patch_labels, config=config,
            )
            results.append({
                "runtime_request_key": key,
                "base_request_cache_key": record["base_request_cache_key"],
                "root_ids": sorted(str(value) for value in record["root_ids"]),
                "binder_sequence": record["binder_sequence"],
                "binder_sequence_length": int(record["binder_sequence_length"]),
                "structure_sha256": record["structure_sha256"],
                "confidence_sha256": record["confidence_sha256"],
                "confidence_summary": record["confidence_summary"],
                "geometry": geometry,
            })

        contacts = [int(value["geometry"]["contact_residue_pair_count"]) for value in results]
        coverage = [float(value["geometry"]["target_patch_coverage"]) for value in results]
        clashes = [int(value["geometry"]["severe_inter_chain_clash_atom_pair_count"]) for value in results]
        confidence = [float(value["confidence_summary"]["confidence_score"]) for value in results]
        contact_min, contact_median, contact_max = _summary(contacts)
        coverage_min, coverage_median, coverage_max = _summary(coverage)
        confidence_min, confidence_median, confidence_max = _summary(confidence)
        document = {
            "contract": CONTRACT,
            "target_id": target.target_id,
            "source_boltz_run_sha256": run_path.stem,
            "source_boltz_workplan_sha256": run["boltz2_workplan_sha256"],
            "runtime_policy_fingerprint": run["runtime_policy_fingerprint"],
            "target_registry_fingerprint": target.registry_fingerprint,
            "target_patch_fingerprint": target.patch.patch_fingerprint,
            "receptor_sha256": target.receptor.sha256,
            "geometry_config_fingerprint": config.fingerprint,
            "record_count": len(results),
            "results": results,
            "contact_residue_pair_count_minimum": contact_min,
            "contact_residue_pair_count_median": contact_median,
            "contact_residue_pair_count_maximum": contact_max,
            "target_patch_coverage_minimum": coverage_min,
            "target_patch_coverage_median": coverage_median,
            "target_patch_coverage_maximum": coverage_max,
            "confidence_score_minimum": confidence_min,
            "confidence_score_median": confidence_median,
            "confidence_score_maximum": confidence_max,
            "record_with_severe_inter_chain_clash_count": sum(value > 0 for value in clashes),
            "complex_interface_geometry_status": "COMPLETE",
            "metric_semantics": "OBSERVED_GEOMETRY_AND_NATIVE_CONFIDENCE_NOT_AFFINITY",
            "terminal_reward_status": "PENDING_METRIC_MAPPING_AND_THRESHOLD_FREEZE",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "record_count": document["record_count"],
            "contact_residue_pair_count_minimum": contact_min,
            "contact_residue_pair_count_median": contact_median,
            "contact_residue_pair_count_maximum": contact_max,
            "target_patch_coverage_minimum": coverage_min,
            "target_patch_coverage_median": coverage_median,
            "target_patch_coverage_maximum": coverage_max,
            "confidence_score_minimum": confidence_min,
            "confidence_score_median": confidence_median,
            "confidence_score_maximum": confidence_max,
            "record_with_severe_inter_chain_clash_count": document["record_with_severe_inter_chain_clash_count"],
            "complex_interface_geometry_status": "COMPLETE",
            "terminal_reward_status": document["terminal_reward_status"],
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ComplexInterfaceError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/evaluators/test_boltz2_complex_interface.py" <<'PY'
from pathlib import Path

from foldbindrl.evaluators.boltz2_complex_interface import (
    InterfaceGeometryConfig, evaluate_interface_geometry,
)


def _atom(serial, name, residue, chain, number, x, y, z, element):
    return (
        f"ATOM  {serial:5d} {name:^4s} {residue:>3s} {chain}{number:4d}    "
        f"{x:8.3f}{y:8.3f}{z:8.3f}  1.00 90.00          {element:>2s}\n"
    )


def _complex(path: Path, binder_x: float = 3.5):
    lines = [
        _atom(1, "N", "ALA", "A", 1, 0.0, 0.0, 0.0, "N"),
        _atom(2, "CA", "ALA", "A", 1, 1.0, 0.0, 0.0, "C"),
        _atom(3, "N", "GLU", "A", 2, 20.0, 0.0, 0.0, "N"),
        _atom(4, "CA", "GLU", "A", 2, 21.0, 0.0, 0.0, "C"),
        "TER\n",
        _atom(5, "N", "ARG", "B", 1, binder_x, 0.0, 0.0, "N"),
        _atom(6, "CA", "ARG", "B", 1, binder_x + 1.0, 0.0, 0.0, "C"),
        _atom(7, "N", "LEU", "B", 2, 30.0, 0.0, 0.0, "N"),
        _atom(8, "CA", "LEU", "B", 2, 31.0, 0.0, 0.0, "C"),
        "TER\nEND\n",
    ]
    path.write_text("".join(lines), encoding="ascii")


def test_interface_geometry_counts_patch_contact(tmp_path):
    structure = tmp_path / "complex.pdb"
    _complex(structure)
    result = evaluate_interface_geometry(
        structure, target_patch_residue_labels=("1", "2"),
    )
    assert result["contact_residue_pair_count"] == 1
    assert result["contacted_target_patch_residue_labels"] == ["1"]
    assert result["target_patch_coverage"] == 0.5
    assert result["patch_specificity"] == 1.0
    assert result["severe_inter_chain_clash_atom_pair_count"] == 0


def test_interface_geometry_detects_severe_cross_chain_clash(tmp_path):
    structure = tmp_path / "clash.pdb"
    _complex(structure, binder_x=1.2)
    result = evaluate_interface_geometry(
        structure, target_patch_residue_labels=("1", "2"),
    )
    assert result["severe_inter_chain_clash_atom_pair_count"] > 0


def test_config_rejects_unordered_cutoffs():
    value = InterfaceGeometryConfig(contact_cutoff_angstrom=1.0)
    try:
        value.validate()
    except ValueError as error:
        assert "cutoffs" in str(error)
    else:
        raise AssertionError("unordered cutoffs were accepted")
PY

    cat >"$payload/docs/architecture/boltz2_complex_interface_evidence.md" <<'MD'
# Boltz2 complex-interface evidence

This stage consumes only a complete, content-addressed Boltz2 batch. Every
prediction record, mmCIF structure, confidence JSON, receptor hash, target
registry and target-patch fingerprint is verified before geometry is read.

The evaluator treats Boltz chain A as receptor and chain B as binder. It records
heavy-atom residue contacts, near contacts, severe inter-chain overlaps, binder
interface residues, normalized target-patch coverage and off-patch contacts.
All distance cutoffs are fingerprinted. These outputs are observed structural
evidence, not binding affinity and not a terminal reward.

The next stage must map native Boltz confidence and these raw geometric metrics
into the existing ComplexGateMetrics contract, freeze thresholds, and document
how unavailable quantities such as a calibrated inverse inter-chain PAE are
handled. Until then this stage writes no MCTS backup and no RL replay record.
MD

    install -m 0644 "$payload/src/foldbindrl/evaluators/boltz2_complex_interface.py" \
        "$project/src/foldbindrl/evaluators/boltz2_complex_interface.py" >>"$log_file" 2>&1 || return 825
    install -m 0750 "$payload/scripts/data/cache_boltz2_complex_interface_evidence.py" \
        "$project/scripts/data/cache_boltz2_complex_interface_evidence.py" >>"$log_file" 2>&1 || return 825
    install -m 0644 "$payload/tests/unit/evaluators/test_boltz2_complex_interface.py" \
        "$project/tests/unit/evaluators/test_boltz2_complex_interface.py" >>"$log_file" 2>&1 || return 825
    install -m 0644 "$payload/docs/architecture/boltz2_complex_interface_evidence.md" \
        "$project/docs/architecture/boltz2_complex_interface_evidence.md" >>"$log_file" 2>&1 || return 825

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AB_STATUS=FAIL\nRC=826\nTEST_RC=%s\nREASON=COMPLEX_INTERFACE_EVALUATOR_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 826
    fi
    printf '%s\n' \
        'STAGE_10AB_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'FULL_BOLTZ_BATCH_READER_READY=true' \
        'HASH_BOUND_MMCIF_AND_CONFIDENCE_READY=true' \
        'TARGET_PATCH_INTERFACE_GEOMETRY_READY=true' \
        'SEVERE_INTER_CHAIN_CLASH_AUDIT_READY=true' \
        'COMPLEX_METRICS_MAPPING_PENDING=true' \
        'TERMINAL_REWARD_PENDING=true' \
        'MCTS_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "LOG=$log_file"
}

main "$@"
exit $?
