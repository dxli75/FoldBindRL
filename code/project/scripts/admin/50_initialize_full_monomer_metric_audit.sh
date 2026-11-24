#!/usr/bin/env bash
# FoldBindRL_next Stage 10C: full cached-monomer metric audit with provisional non-compensatory gate.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/50_initialize_full_monomer_metric_audit.log"
    local payload="${log_root}/payload.50.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/workers/esmfold_batch.py" ] || \
       [ ! -f "$project/src/foldbindrl/terminal/structure_reward.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/structure_loader.py" ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=401\nREASON=STAGE_10A_10B_OR_STRUCTURE_LOADER_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 401
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import numpy, pytest; from foldbindrl.input.structure_loader import StructureLoader; from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=402\nREASON=NUMPY_OR_PROJECT_DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 402
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 403

    cat >"$payload/src/foldbindrl/terminal/monomer_metrics.py" <<'PY'
"""Reference-aligned monomer geometry metrics for cached ESMFold structures."""

from __future__ import annotations

import math
from dataclasses import dataclass
from typing import Sequence

import numpy as np


class MonomerMetricError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class AlignedBackboneMetrics:
    ca_rmsd: float
    aligned_tm_like: float
    maximum_ca_deviation: float
    rotation: tuple[tuple[float, float, float], ...]
    translation: tuple[float, float, float]


def align_candidate_to_reference(reference: Sequence[Sequence[float]], candidate: Sequence[Sequence[float]]):
    reference_array = np.asarray(reference, dtype=np.float64)
    candidate_array = np.asarray(candidate, dtype=np.float64)
    if reference_array.shape != candidate_array.shape or reference_array.ndim != 2 \
            or reference_array.shape[1] != 3 or reference_array.shape[0] < 3:
        raise MonomerMetricError("reference/candidate CA coordinates must be equal Nx3 arrays")
    if not np.isfinite(reference_array).all() or not np.isfinite(candidate_array).all():
        raise MonomerMetricError("CA coordinates contain non-finite values")
    reference_center = reference_array.mean(axis=0)
    candidate_center = candidate_array.mean(axis=0)
    reference_centered = reference_array - reference_center
    candidate_centered = candidate_array - candidate_center
    covariance = candidate_centered.T @ reference_centered
    left, _, right_t = np.linalg.svd(covariance)
    rotation = left @ right_t
    if np.linalg.det(rotation) < 0:
        left[:, -1] *= -1.0
        rotation = left @ right_t
    translation = reference_center - candidate_center @ rotation
    aligned = candidate_array @ rotation + translation
    deviations = np.linalg.norm(aligned - reference_array, axis=1)
    rmsd = float(np.sqrt(np.mean(deviations ** 2)))
    length = reference_array.shape[0]
    d0 = max(0.5, 1.24 * max(1.0, length - 15.0) ** (1.0 / 3.0) - 1.8)
    tm_like = float(np.mean(1.0 / (1.0 + (deviations / d0) ** 2)))
    return AlignedBackboneMetrics(
        rmsd, tm_like, float(deviations.max()),
        tuple(tuple(float(value) for value in row) for row in rotation),
        tuple(float(value) for value in translation),
    ), aligned


def core_contact_retention(
    reference: Sequence[Sequence[float]], candidate_aligned: Sequence[Sequence[float]],
    residue_roles: Sequence[str], *, cutoff: float = 8.0,
) -> tuple[float, int, int]:
    reference_array = np.asarray(reference, dtype=np.float64)
    candidate_array = np.asarray(candidate_aligned, dtype=np.float64)
    if reference_array.shape != candidate_array.shape or len(residue_roles) != len(reference_array):
        raise MonomerMetricError("core contact inputs are not residue-aligned")
    core = [index for index, role in enumerate(residue_roles) if str(role) == "CORE"]
    contacts = []
    for left_index, left in enumerate(core):
        for right in core[left_index + 1:]:
            if abs(left - right) <= 2:
                continue
            if np.linalg.norm(reference_array[left] - reference_array[right]) <= cutoff:
                contacts.append((left, right))
    retained = sum(
        np.linalg.norm(candidate_array[left] - candidate_array[right]) <= cutoff
        for left, right in contacts
    )
    fraction = retained / len(contacts) if contacts else 1.0
    return float(fraction), len(contacts), int(retained)


def helix_continuity(reference_helices, candidate_secondary_structure: str) -> float:
    codes = set("HGI")
    fractions = []
    for helix in reference_helices:
        segment = candidate_secondary_structure[helix.start:helix.end]
        if not segment:
            fractions.append(0.0)
        else:
            fractions.append(sum(value in codes for value in segment) / len(segment))
    return float(sum(fractions) / len(fractions)) if fractions else 0.0


def eligible_helix_count(secondary_structure: str, *, minimum_length: int = 6) -> int:
    count, run = 0, 0
    for value in secondary_structure + "-":
        if value in set("HGI"):
            run += 1
        else:
            if run >= minimum_length:
                count += 1
            run = 0
    return count


def exposed_hydrophobic_fraction(dssp_records, *, rsa_threshold: float = 0.25) -> tuple[float, int, int]:
    hydrophobic = set("AVILMFWY")
    total = exposed = 0
    for record in dssp_records:
        if record.amino_acid not in hydrophobic:
            continue
        total += 1
        if record.relative_accessibility is not None and record.relative_accessibility >= rsa_threshold:
            exposed += 1
    return (exposed / total if total else 0.0), total, exposed


def severe_heavy_atom_clash_count(residues, *, cutoff: float = 1.5) -> int:
    atoms = []
    for residue_index, residue in enumerate(residues):
        for atom in residue:
            element = str(getattr(atom, "element", "")).strip().upper()
            if element == "H" or str(atom.name).upper().startswith("H"):
                continue
            atoms.append((residue_index, np.asarray(atom.coord, dtype=np.float64)))
    clashes = 0
    cutoff_squared = cutoff * cutoff
    for index, (left_residue, left) in enumerate(atoms):
        for right_residue, right in atoms[index + 1:]:
            if abs(left_residue - right_residue) <= 1:
                continue
            difference = left - right
            if float(difference @ difference) < cutoff_squared:
                clashes += 1
    return clashes
PY

    cat >"$payload/scripts/diagnostics/audit_cached_esmfold_full_monomer_metrics.py" <<'PY'
#!/usr/bin/env python3
"""Compute full observe-only monomer metrics from cached real ESMFold PDBs."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.terminal.monomer_metrics import (
    align_candidate_to_reference, core_contact_retention, eligible_helix_count,
    exposed_hydrophobic_fraction, helix_continuity, severe_heavy_atom_clash_count,
)
from foldbindrl.terminal.structure_reward import (
    EvaluationStatus, InterfaceFirstStructureReward, MonomerGateMetrics,
)
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.workers.esmfold_batch import ESMFoldBatchError, ESMFoldRecordStore


def _residues_and_ca(loaded, chain_id):
    residues, ca = [], []
    for residue in loaded.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        residues.append(residue)
        ca.append([float(value) for value in residue["CA"].coord])
    return residues, ca


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "monomer_gate_audits"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ESMFoldBatchError("content-addressed monomer audit collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return digest, output, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--esmfold-run-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        run_path, run = load_content_addressed(
            args.esmfold_run_artifact, "esmfold-real-hhh-batch-run-v1",
        )
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        roots_path, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem \
                or run.get("target_id") != contexts.get("target_id"):
            raise ESMFoldBatchError("monomer audit source artifacts have different provenance")
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected, seen = [], set()
        for root in sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        )):
            context_id = str(root["context_id"])
            if context_id not in seen:
                selected.append(root); seen.add(context_id)
                if len(selected) >= int(run["request_count"]):
                    break
        store, loader, dssp, adapter = (
            ESMFoldRecordStore(args.project_root), StructureLoader(), DsspRunner(args.mkdssp), HHHAdapter(),
        )
        scaffold_root = args.scaffold_root.resolve()
        results = []
        for root, request_key in zip(selected, run["record_cache_keys"], strict=True):
            record = store.load(str(request_key))
            if record is None:
                raise ESMFoldBatchError(f"ESMFold record is missing: {request_key}")
            sequence = str(root["initial_mcts_state"]["sequence"])
            expected_key = store.request_key(sequence, str(run["config_fingerprint"]))
            if str(request_key) != expected_key or str(record.get("sequence")) != sequence:
                raise ESMFoldBatchError("ESMFold record is not bound to the reconstructed seed root")
            context = context_by_id[str(root["context_id"])]
            static = static_by_id[str(context["scaffold_static_id"])]
            reference_path = (scaffold_root / str(static["relative_path"])).resolve()
            if not reference_path.is_relative_to(scaffold_root) or not reference_path.is_file() \
                    or sha256_file(reference_path) != static["structure_sha256"]:
                raise ESMFoldBatchError("reference scaffold is unsafe or content-mismatched")
            predicted_path = store.pdb_root / f"{request_key}.pdb"
            reference_loaded, predicted_loaded = loader.load(reference_path), loader.load(predicted_path)
            reference_residues, reference_ca = _residues_and_ca(reference_loaded, str(static["chain_id"]))
            predicted_residues, predicted_ca = _residues_and_ca(predicted_loaded, "A")
            aligned_metrics, predicted_aligned = align_candidate_to_reference(reference_ca, predicted_ca)
            contact_fraction, reference_contacts, retained_contacts = core_contact_retention(
                reference_ca, predicted_aligned, static["residue_roles"],
            )
            annotation = dssp.annotate(predicted_path)
            candidate_secondary = annotation.secondary_structure_for_chain("A")
            reference_topology = adapter.parse(static["sequence"], static["secondary_structure"])
            continuity = helix_continuity(reference_topology.helix_segments, candidate_secondary)
            helix_count = eligible_helix_count(
                candidate_secondary, minimum_length=adapter.config.min_helix_length,
            )
            exposed_fraction, hydrophobic_count, exposed_count = exposed_hydrophobic_fraction(
                annotation.for_chain("A"),
            )
            clash_count = severe_heavy_atom_clash_count(predicted_residues)
            topology = record["hhh_retention"]
            metrics = MonomerGateMetrics(
                mean_plddt=float(record["mean_plddt"]),
                topology_retention=float(topology["mean_helix_iou"]),
                helix_continuity=continuity,
                core_contact_retention=contact_fraction,
                backbone_similarity=aligned_metrics.aligned_tm_like,
                predicted_helix_count=helix_count,
                severe_clash_count=clash_count,
            )
            decision = InterfaceFirstStructureReward().evaluate(
                terminal_key=f"observe:{root['root_id']}", legality_passed=True,
                sequence_passed=True, monomer=metrics, complex_metrics=None,
            )
            results.append({
                "request_cache_key": request_key, "root_id": root["root_id"],
                "context_id": root["context_id"], "scaffold_id": static["scaffold_id"],
                "sequence": sequence,
                "mean_plddt": metrics.mean_plddt, "ca_rmsd": aligned_metrics.ca_rmsd,
                "aligned_tm_like": aligned_metrics.aligned_tm_like,
                "maximum_ca_deviation": aligned_metrics.maximum_ca_deviation,
                "topology_retention": metrics.topology_retention,
                "hhh_retained": bool(topology["retained"]),
                "hhh_failure_reason": topology["failure_reason"],
                "predicted_helix_count": helix_count,
                "candidate_secondary_structure": candidate_secondary,
                "reference_secondary_structure": static["secondary_structure"],
                "helix_continuity": continuity,
                "core_contact_retention": contact_fraction,
                "reference_core_contact_count": reference_contacts,
                "retained_core_contact_count": retained_contacts,
                "severe_heavy_atom_clash_count": clash_count,
                "hydrophobic_residue_count": hydrophobic_count,
                "exposed_hydrophobic_residue_count": exposed_count,
                "exposed_hydrophobic_fraction": exposed_fraction,
                "provisional_gate_status": decision.monomer_status.value,
                "provisional_failure_stage": decision.failure_stage.value if decision.failure_stage else None,
                "production_gate_decision": "NOT_ALLOWED_THRESHOLDS_UNFROZEN",
            })
        document = {
            "contract": "cached-esmfold-full-monomer-metric-audit-v1",
            "target_id": contexts["target_id"],
            "source_esmfold_run_sha256": run_path.stem,
            "source_context_artifact_sha256": context_path.stem,
            "source_seed_root_artifact_sha256": roots_path.stem,
            "candidate_count": len(results), "results": results,
            "provisional_pass_count": sum(item["provisional_gate_status"] == "PASS" for item in results),
            "provisional_fail_count": sum(item["provisional_gate_status"] == "FAIL" for item in results),
            "metrics_complete": True, "real_esmfold_called": False,
            "production_thresholds_frozen": False, "production_gate_ready": False,
            "terminal_truth_ready": False, "mcts_backup_count": 0,
            "rl_replay_record_count": 0, "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write(args.project_root, document)
        summary = [{
            key: item[key] for key in (
                "request_cache_key", "scaffold_id", "mean_plddt", "ca_rmsd",
                "aligned_tm_like", "topology_retention", "predicted_helix_count",
                "helix_continuity", "core_contact_retention",
                "severe_heavy_atom_clash_count", "exposed_hydrophobic_fraction",
                "hhh_retained", "hhh_failure_reason", "provisional_gate_status",
            )
        } for item in results]
        print(json.dumps({
            "status": "PASS", **{key: value for key, value in document.items() if key != "results"},
            "candidate_summaries": summary, "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (ESMFoldBatchError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_monomer_metrics.py" <<'PY'
import numpy as np
import pytest

from foldbindrl.terminal.monomer_metrics import (
    align_candidate_to_reference, core_contact_retention,
    eligible_helix_count, helix_continuity,
)


class Segment:
    def __init__(self, start, end): self.start, self.end = start, end


def test_kabsch_alignment_removes_shared_rigid_transform():
    reference = np.asarray([[0, 0, 0], [1, 0, 0], [0, 2, 0], [0, 0, 3]], dtype=float)
    rotation = np.asarray([[0, -1, 0], [1, 0, 0], [0, 0, 1]], dtype=float)
    candidate = reference @ rotation.T + np.asarray([4, -2, 7])
    metrics, aligned = align_candidate_to_reference(reference, candidate)
    assert metrics.ca_rmsd == pytest.approx(0.0, abs=1e-10)
    assert metrics.aligned_tm_like == pytest.approx(1.0, abs=1e-10)
    np.testing.assert_allclose(aligned, reference, atol=1e-10)


def test_core_contact_and_helix_metrics_are_explicit():
    coordinates = [[0, 0, 0], [1, 0, 0], [2, 0, 0], [3, 0, 0], [4, 0, 0]]
    retention, total, retained = core_contact_retention(
        coordinates, coordinates, ["CORE"] * 5, cutoff=8.0,
    )
    assert retention == 1.0 and total == retained == 3
    assert eligible_helix_count("HHHHHH--GGGGGG") == 2
    assert helix_continuity([Segment(0, 6), Segment(8, 14)], "HHHHHH--GGGGGG") == 1.0
PY

    cat >"$payload/docs/architecture/full_monomer_metric_audit.md" <<'MD'
# Full Monomer Metric Audit

Stage 10C reads cached ESMFold structures and adds Kabsch-aligned CA RMSD, an explicitly named TM-like similarity,
core-contact retention, reference-helix continuity, eligible helix count, nonlocal heavy-atom clash count, and exposed
hydrophobic fraction. It preserves the original DSSP/HHH result instead of relaxing topology rules because pLDDT measures
prediction confidence, not retention of the intended scaffold geometry.

The resulting gate status is provisional and observe-only. Threshold defaults have not been scientifically frozen, the
TM-like value is not an external TM-align score, and no candidate is sent to Boltz, backed up into MCTS, or written to
replay at this stage. The detailed output determines whether failures are topology changes, boundary shifts, core loss,
clashes, or hydrophobic exposure.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=404\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 404
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=405\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 405
    fi
    chmod 750 "$project/scripts/diagnostics/audit_cached_esmfold_full_monomer_metrics.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10C_STATUS=FAIL\nRC=406\nTEST_RC=%s\nREASON=MONOMER_METRICS_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 406
    fi
    printf 'STAGE_10C_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nKABSCH_CA_ALIGNMENT_READY=true\nCA_RMSD_AND_TM_LIKE_READY=true\nCORE_CONTACT_RETENTION_READY=true\nHELIX_CONTINUITY_READY=true\nHEAVY_ATOM_CLASH_AUDIT_READY=true\nEXPOSED_HYDROPHOBIC_AUDIT_READY=true\nCACHED_ESMFOLD_FULL_METRIC_AUDIT_READY=true\nREAL_ESMFOLD_RECALL_REQUIRED=false\nPROVISIONAL_MONOMER_GATE_ONLY=true\nPRODUCTION_THRESHOLDS_FROZEN=false\nBOLTZ_SUBMISSION_ALLOWED=false\nMCTS_BACKUP_ALLOWED=false\nRL_REPLAY_ALLOWED=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
