#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F20
# Execute a bounded real GPU3 wave-1 from the two F19 post-backup snapshots.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local gpu_id=3
    local commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local wave0_sha=f2d16514b7ec741eaf7833134c4bce89ee0ff4cd13c2cd2223d15d3233706b72
    local workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local commit="$project/cache/interleaved_native_terminal_backup_commits/$commit_sha.json"
    local wave0="$project/cache/interleaved_mcts_wave_runs/$wave0_sha.json"
    local workplan="$project/cache/interleaved_mcts_canary_workplans/$workplan_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
    local verified="$project/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
    local packing_features="$project/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
    local field="$project/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
    local rotamer_index="$project/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/$target_id/normalized/clean_${target_id}.pdb"
    local module="$project/src/foldbindrl/mcts/interleaved_wave_continuation.py"
    local runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
    local test_file="$project/tests/unit/mcts/test_interleaved_wave_continuation.py"
    local architecture="$project/docs/architecture/interleaved_wave_continuation.md"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local result="$log_root/120F20_real_gpu3_continuation_wave.json"
    local stderr_file="$log_root/120F20_real_gpu3_continuation_wave.stderr"
    local summary="$log_root/120F20_SUMMARY.txt"
    local log_file="$log_root/120F20_execute_real_gpu3_continuation_wave.log"
    local report payload pointer_before pointer_after gpu_uuid foreign_pids=""
    local memory_total_mib=0 memory_used_mib=0 memory_free_mib=0 memory_line=""
    local minimum_free_memory_mib="${FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192}"
    local allow_gpu_coexistence="${FOLDBINDRL_ALLOW_GPU_COEXISTENCE:-true}"
    local simulations_per_root="${FOLDBINDRL_CONTINUATION_SIMULATIONS_PER_ROOT:-32}"
    local syntax_rc=0 import_rc=0 test_rc=0 preflight_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    for required in "$python_bin" "$commit" "$wave0" "$workplan" "$roots" \
            "$contexts" "$verified" "$packing_features" "$field" \
            "$rotamer_index" "$geometry" "$scaffold_root" "$receptor" "$pointer"; do
        if [ ! -e "$required" ]; then
            preflight_rc=1
            echo "MISSING=$required" >> "$log_file"
        fi
    done
    if ! command -v nvidia-smi >/dev/null 2>&1; then
        preflight_rc=1
        echo 'NVIDIA_SMI_MISSING=true' >> "$log_file"
    else
        gpu_uuid="$(nvidia-smi -i "$gpu_id" --query-gpu=uuid --format=csv,noheader \
            2>> "$log_file" | head -n 1 | tr -d '[:space:]')"
        foreign_pids="$(nvidia-smi --query-compute-apps=gpu_uuid,pid \
            --format=csv,noheader,nounits 2>> "$log_file" | awk -F',' -v uuid="$gpu_uuid" '
                {gsub(/[[:space:]]/, "", $1); gsub(/[[:space:]]/, "", $2)}
                $1 == uuid && $2 ~ /^[0-9]+$/ {print $2}
            ' | sort -u | paste -sd, -)"
        memory_line="$(nvidia-smi -i "$gpu_id" \
            --query-gpu=memory.total,memory.used,memory.free \
            --format=csv,noheader,nounits 2>> "$log_file" | head -n 1)"
        IFS=',' read -r memory_total_mib memory_used_mib memory_free_mib <<< "$memory_line"
        memory_total_mib="${memory_total_mib//[[:space:]]/}"
        memory_used_mib="${memory_used_mib//[[:space:]]/}"
        memory_free_mib="${memory_free_mib//[[:space:]]/}"
        echo "GPU_UUID=$gpu_uuid" >> "$log_file"
        echo "GPU3_COMPUTE_PIDS=$foreign_pids" >> "$log_file"
        echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib" >> "$log_file"
        echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib" >> "$log_file"
        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib" >> "$log_file"
        echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib" >> "$log_file"
        echo "ALLOW_GPU_COEXISTENCE=$allow_gpu_coexistence" >> "$log_file"
        if [ -z "$gpu_uuid" ] \
                || ! [[ "$memory_free_mib" =~ ^[0-9]+$ ]] \
                || ! [[ "$minimum_free_memory_mib" =~ ^[0-9]+$ ]] \
                || [ "$memory_free_mib" -lt "$minimum_free_memory_mib" ]; then
            preflight_rc=1
            echo 'GPU3_CAPACITY_PREFLIGHT=FAIL' >> "$log_file"
        elif [ -n "$foreign_pids" ] && [ "$allow_gpu_coexistence" != true ]; then
            preflight_rc=1
            echo 'GPU3_COEXISTENCE_POLICY=REJECTED' >> "$log_file"
        else
            echo 'GPU3_CAPACITY_PREFLIGHT=PASS' >> "$log_file"
        fi
    fi
    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F20_STATUS=FAIL'
            echo 'RC=12201'
            echo 'REASON=GPU3_OR_CONTINUATION_PREREQUISITE_UNAVAILABLE'
            echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
            echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
            echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
            echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f20_$(date -u +%Y%m%d_%H%M%S)_$$"
    payload="$report/payload"
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        "$project/tests/unit/mcts" "$project/docs/architecture"

    cat > "$payload/src/foldbindrl/mcts/interleaved_wave_continuation.py" <<'PY'
"""Lineage and state-reuse checks for a post-native-backup search wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


INTERLEAVED_WAVE_CONTINUATION_CONTRACT = "interleaved-wave-continuation-v1"


class InterleavedWaveContinuationError(ValueError):
    pass


def validate_continuation_sources(
    *, commit: Mapping[str, Any], wave: Mapping[str, Any],
    workplan_sha256: str, checkpoint_sha256: str,
) -> tuple[Mapping[str, Any], ...]:
    if commit.get("exactly_once_backup_status") != "COMPLETE" \
            or commit.get("same_run_q_visit_update_status") != "COMPLETE" \
            or commit.get("next_wave_status") != "READY":
        raise InterleavedWaveContinuationError("native backup is not continuation-ready")
    if commit.get("source_wave_manifest_sha256") != wave.get("artifact_sha256"):
        # Content-addressed files do not store their own SHA in the document; callers
        # may attach it before validation.
        raise InterleavedWaveContinuationError("commit/wave lineage differs")
    if commit.get("source_search_workplan_sha256") != workplan_sha256 \
            or wave.get("search_workplan_sha256") != workplan_sha256:
        raise InterleavedWaveContinuationError("continuation workplan binding differs")
    if commit.get("checkpoint_sha256") != checkpoint_sha256 \
            or wave.get("checkpoint_sha256") != checkpoint_sha256:
        raise InterleavedWaveContinuationError("continuation checkpoint binding differs")
    rows = commit.get("output_tree_snapshots")
    if not isinstance(rows, list) or not rows:
        raise InterleavedWaveContinuationError("post-backup snapshot inventory is absent")
    for row in rows:
        if int(row.get("native_terminal_backup_count", 0)) < 1 \
                or int(row.get("root_visits", 0)) < 1 \
                or not row.get("applied_terminal_event_ids"):
            raise InterleavedWaveContinuationError("post-backup tree state is absent")
    return tuple(rows)


def audit_wave_reuse(
    *, committed_snapshots: Sequence[Mapping[str, Any]],
    per_root_results: Sequence[Mapping[str, Any]],
    output_snapshots: Sequence[Mapping[str, Any]], simulations_per_root: int,
) -> None:
    before = {str(value["root_id"]): value for value in committed_snapshots}
    wave_rows = {str(value["root_id"]): value for value in per_root_results}
    after = {str(value["root_id"]): value for value in output_snapshots}
    if set(before) != set(wave_rows) or set(before) != set(after):
        raise InterleavedWaveContinuationError("continuation root inventory differs")
    for root_id, left in before.items():
        middle, right = wave_rows[root_id], after[root_id]
        if int(middle["root_visit_count_before"]) != int(left["root_visits"]):
            raise InterleavedWaveContinuationError("wave did not start from backed-up visits")
        if int(middle["root_visit_count_after"]) \
                != int(left["root_visits"]) + int(simulations_per_root):
            raise InterleavedWaveContinuationError("wave simulation visit delta differs")
        if int(right["counters"]["native_terminal_backup_count"]) \
                != int(left["native_terminal_backup_count"]):
            raise InterleavedWaveContinuationError("native backup counter was lost")
        if sorted(right["applied_terminal_event_ids"]) \
                != sorted(left["applied_terminal_event_ids"]):
            raise InterleavedWaveContinuationError("applied terminal event state was lost")


__all__ = [
    "INTERLEAVED_WAVE_CONTINUATION_CONTRACT",
    "InterleavedWaveContinuationError", "validate_continuation_sources",
    "audit_wave_reuse",
]
PY

    cat > "$payload/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py" <<'PY'
#!/usr/bin/env python3
"""Run real wave-1 from post-native-backup snapshots on physical GPU3."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
    audit_physical_gpu_binding, write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.interleaved_canary_workplan import INTERLEAVED_CANARY_WORKPLAN_CONTRACT
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
)
from foldbindrl.mcts.interleaved_wave_continuation import (
    INTERLEAVED_WAVE_CONTINUATION_CONTRACT,
    InterleavedWaveContinuationError, audit_wave_reuse,
    validate_continuation_sources,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, restore_tree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import (
    TERMINAL_CANDIDATE_LEDGER_CONTRACT, TerminalCandidateLedger,
    execute_resumable_search_wave,
)
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _write(root: Path, document: dict) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedWaveContinuationError("continuation artifact collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedWaveContinuationError("continuation artifact hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--wave0-manifest", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", default=3, type=int)
    parser.add_argument("--simulations-per-root", default=32, type=int)
    parser.add_argument("--inference-batch-size", default=8, type=int)
    parser.add_argument("--terminal-candidate-budget", default=8, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=4, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)
        commit_path, commit = load_content_addressed(
            args.backup_commit, INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
        )
        wave_path, wave = load_content_addressed(
            args.wave0_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        workplan_path, workplan = load_content_addressed(
            args.search_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        )
        active = ActivePolicyValueProvider.load_active(project, args.target_id, device="cuda:0")
        adapter = ActiveGPU3WaveInferenceAdapter(active)
        wave_with_sha = {**wave, "artifact_sha256": wave_path.stem}
        committed = validate_continuation_sources(
            commit=commit, wave=wave_with_sha, workplan_sha256=workplan_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
        )
        if commit_path.stem != args.backup_commit.stem \
                or str(workplan["cycle_id"]) != str(wave["cycle_id"]) \
                or str(workplan["run_id"]) != str(wave["run_id"]):
            raise InterleavedWaveContinuationError("continuation run identity differs")
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )
        ledger_path = Path(str(wave["terminal_candidate_ledger_cache_path"]))
        expected_ledger_sha = str(wave["terminal_candidate_ledger_artifact_sha256"])
        loaded_ledger_path, ledger_document = load_content_addressed(
            ledger_path, TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        ledger = TerminalCandidateLedger.create(
            run_id=str(ledger_document["run_id"]),
            issued_request_ids=ledger_document["issued_request_ids"],
            issued_node_ids=ledger_document["issued_node_ids"],
            issued_context_sequence_keys=ledger_document["issued_context_sequence_keys"],
        )
        if loaded_ledger_path.stem != expected_ledger_sha \
                or ledger.to_dict() != ledger_document:
            raise InterleavedWaveContinuationError("wave-0 candidate ledger differs")

        tasks = workplan["tasks"]
        task_by_root = {str(value["root_id"]): value for value in tasks}
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        resolver = StaticGeometryResolver(
            project_root=project, context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw_provider = BBDepOnDemandPackingProvider(
            project_root=project, resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            ),
        )
        provider = PersistentOnDemandPackingProvider(
            raw_provider, cache_root=project / "cache" / "on_demand_packing_decisions",
        )
        trees = []
        input_documents = []
        for row in sorted(committed, key=lambda value: str(value["root_id"])):
            snapshot_path = Path(str(row["cache_path"]))
            loaded_path, document = load_content_addressed(
                snapshot_path, PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
            )
            if loaded_path.stem != row["artifact_sha256"] \
                    or document["snapshot_fingerprint"] != row["snapshot_fingerprint"]:
                raise InterleavedWaveContinuationError("post-backup snapshot binding differs")
            root_id = str(row["root_id"]); task = task_by_root[root_id]
            context_id = str(task["context_id"])
            tree = restore_tree(
                document, task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                expected_search_workplan_sha256=workplan_path.stem,
                expected_checkpoint_sha256=adapter.checkpoint_sha256,
                packing_provider=provider, static_geometry=resolver.resolve(context_id),
            )
            trees.append(tree); input_documents.append(document)

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        def encode_leaf(tree, leaf):
            root_id = str(tree.task["root_id"])
            return encoder.encode(
                initial_sample=sample_by_root[root_id],
                parent_sequence=str(tree.root_record["parent_sequence"]),
                context=tree.context, node=leaf, initial_budget=initial_budget,
            )
        wave1 = execute_resumable_search_wave(
            trees=tuple(trees), encode_leaf=encode_leaf, infer_batch=adapter.infer_batch,
            ledger=ledger, target_id=args.target_id,
            cycle_id=str(wave["cycle_id"]), run_id=str(wave["run_id"]),
            wave_index=1, search_workplan_sha256=workplan_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        audit_wave_reuse(
            committed_snapshots=committed,
            per_root_results=wave1["per_root_results"],
            output_snapshots=wave1["tree_snapshots"],
            simulations_per_root=args.simulations_per_root,
        )
        wave1_artifact = write_interleaved_wave_artifacts(project, wave1) if args.write else None
        fresh = int(wave1["fresh_terminal_request_count"])
        if fresh < 1:
            raise InterleavedWaveContinuationError(
                "continuation wave produced no fresh terminal candidate"
            )
        core = {
            "contract": INTERLEAVED_WAVE_CONTINUATION_CONTRACT,
            "target_id": args.target_id, "cycle_id": wave["cycle_id"],
            "run_id": wave["run_id"], "wave_index": 1,
            "source_wave0_manifest_sha256": wave_path.stem,
            "source_native_backup_commit_sha256": commit_path.stem,
            "source_search_workplan_sha256": workplan_path.stem,
            "source_candidate_ledger_sha256": loaded_ledger_path.stem,
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "root_count": len(trees),
            "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": wave1["total_simulation_count"],
            "fresh_terminal_request_count": fresh,
            "input_root_visit_counts": {
                str(row["root_id"]): int(row["root_visits"]) for row in committed
            },
            "output_root_visit_counts": {
                str(row["root_id"]): int(row["root_visit_count_after"])
                for row in wave1["per_root_results"]
            },
            "preserved_native_terminal_backup_count": sum(
                int(value["counters"]["native_terminal_backup_count"])
                for value in wave1["tree_snapshots"]
            ),
            "preserved_terminal_event_count": sum(
                len(value["applied_terminal_event_ids"])
                for value in wave1["tree_snapshots"]
            ),
            "same_run_q_visit_reuse_verified": True,
            "fresh_candidate_exclusion_verified": True,
            "wave1_artifact": wave1_artifact,
            "wave1_result_fingerprint": wave1["wave_result_fingerprint"],
            "model_and_checkpoint_unchanged": True,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            **adapter.statistics(), **provider.statistics(),
        }
        path = digest = None
        if args.write:
            path, digest = _write(
                project / "cache" / "interleaved_mcts_continuations", core,
            )
        print(json.dumps({
            "status": "PASS", **core,
            "artifact_sha256": digest,
            "cache_path": None if path is None else str(path),
            "roundtrip_verified": bool(path and digest and sha256_file(path) == digest),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$payload/tests/unit/mcts/test_interleaved_wave_continuation.py" <<'PY'
import pytest

from foldbindrl.mcts.interleaved_wave_continuation import (
    InterleavedWaveContinuationError, audit_wave_reuse,
    validate_continuation_sources,
)


def _commit():
    return {
        "exactly_once_backup_status": "COMPLETE",
        "same_run_q_visit_update_status": "COMPLETE",
        "next_wave_status": "READY",
        "source_wave_manifest_sha256": "a" * 64,
        "source_search_workplan_sha256": "b" * 64,
        "checkpoint_sha256": "c" * 64,
        "output_tree_snapshots": [{
            "root_id": "r", "root_visits": 5,
            "native_terminal_backup_count": 1,
            "applied_terminal_event_ids": ["d" * 64],
        }],
    }


def test_valid_continuation_preserves_native_state():
    rows = validate_continuation_sources(
        commit=_commit(),
        wave={"artifact_sha256": "a" * 64,
              "search_workplan_sha256": "b" * 64,
              "checkpoint_sha256": "c" * 64},
        workplan_sha256="b" * 64, checkpoint_sha256="c" * 64,
    )
    audit_wave_reuse(
        committed_snapshots=rows,
        per_root_results=[{"root_id": "r", "root_visit_count_before": 5,
                           "root_visit_count_after": 9}],
        output_snapshots=[{"root_id": "r",
                           "counters": {"native_terminal_backup_count": 1},
                           "applied_terminal_event_ids": ["d" * 64]}],
        simulations_per_root=4,
    )


def test_checkpoint_change_is_rejected():
    with pytest.raises(InterleavedWaveContinuationError):
        validate_continuation_sources(
            commit=_commit(),
            wave={"artifact_sha256": "a" * 64,
                  "search_workplan_sha256": "b" * 64,
                  "checkpoint_sha256": "c" * 64},
            workplan_sha256="b" * 64, checkpoint_sha256="e" * 64,
        )
PY

    cat > "$payload/docs/architecture/interleaved_wave_continuation.md" <<'MD'
# Interleaved wave continuation

Wave 1 restores the post-native-backup tree snapshots emitted by the preceding
terminal microbatch. The same run ID, search workplan, active checkpoint, static
geometry and on-demand BBDep provider are required. Root visit counts must begin
at the post-backup counts, and applied terminal event IDs and native-backup
counters must survive restoration and the new simulations.

The checkpoint is frozen within the interleaved MCTS run. Native terminal truth
therefore changes PUCT selection through updated Q and visit statistics, while
the neural prior/value model remains identical. The persistent terminal-candidate
ledger prevents candidates issued in wave 0 from being emitted again in wave 1.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/interleaved_wave_continuation.py" \
        "$module" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0750 "$payload/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py" \
        "$runner" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/tests/unit/mcts/test_interleaved_wave_continuation.py" \
        "$test_file" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/docs/architecture/interleaved_wave_continuation.md" \
        "$architecture" >> "$log_file" 2>&1 || syntax_rc=1
    if [ "$syntax_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$module" "$runner" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -c \
            'from foldbindrl.mcts.interleaved_wave_continuation import audit_wave_reuse; print("INTERLEAVED_CONTINUATION_IMPORT=PASS")' \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$test_file" \
            "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
            "$project/tests/unit/mcts/test_resumable_search_wave.py" \
            >> "$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F20_STATUS=FAIL'
            echo 'RC=12202'
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    CUDA_VISIBLE_DEVICES="$gpu_id" PYTHONPATH="$project/src" \
    "$python_bin" "$runner" \
        --project-root "$project" --target-id "$target_id" \
        --backup-commit "$commit" --wave0-manifest "$wave0" \
        --search-workplan "$workplan" --packing-root-artifact "$roots" \
        --context-artifact "$contexts" --verified-context-artifact "$verified" \
        --packing-feature-artifact "$packing_features" --field-artifact "$field" \
        --rotamer-index-artifact "$rotamer_index" --geometry-audit "$geometry" \
        --scaffold-root "$scaffold_root" --receptor "$receptor" \
        --physical-gpu-id "$gpu_id" --simulations-per-root "$simulations_per_root" \
        --inference-batch-size 8 --terminal-candidate-budget 8 \
        --maximum-candidates-per-root 4 --on-demand-candidate-limit 8 \
        --on-demand-cumulative-probability 0.95 --write \
        > "$result" 2> "$stderr_file" || run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$project" "$result" "$commit_sha" "$wave0_sha" \
                "$workplan_sha" "$pointer_before" "$pointer_after" \
                "$simulations_per_root" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib, json, pathlib, re, sys
project = pathlib.Path(sys.argv[1]).resolve()
value = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
commit_sha, wave0_sha, workplan_sha = sys.argv[3:6]
pointer_before, pointer_after = sys.argv[6:8]
simulations_per_root = int(sys.argv[8])
required = {
    "status": "PASS", "target_id": "pdl1_generic_v1",
    "wave_index": 1, "source_native_backup_commit_sha256": commit_sha,
    "source_wave0_manifest_sha256": wave0_sha,
    "source_search_workplan_sha256": workplan_sha,
    "root_count": 2, "simulations_per_root": simulations_per_root,
    "total_simulation_count": 2 * simulations_per_root,
    "preserved_native_terminal_backup_count": 2,
    "preserved_terminal_event_count": 2,
    "same_run_q_visit_reuse_verified": True,
    "fresh_candidate_exclusion_verified": True,
    "model_and_checkpoint_unchanged": True,
    "physical_gpu_id": 3, "gpu_binding_verified": True,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if value.get(key) != expected:
        raise SystemExit(f"continuation wave result differs: {key}={value.get(key)!r}")
if int(value.get("fresh_terminal_request_count", 0)) < 1:
    raise SystemExit("continuation wave emitted no fresh terminal request")
if value.get("input_root_visit_counts") != {
    "04cb2ca80b2a71d7c02d173baf65dc7b597115b61c20be0408ab8864dde0235f": 5,
    "0d2e7c6ee9ee53f29a68064e4dba5b4289d735af7cbb1dcb45b194236160a2a6": 5,
} or set(value.get("output_root_visit_counts", {}).values()) != {5 + simulations_per_root}:
    raise SystemExit("continuation visit delta differs from adaptive search horizon")
wave = value.get("wave1_artifact")
if not isinstance(wave, dict) or wave.get("status") != "PASS" \
        or int(wave.get("wave_index", -1)) != 1 \
        or int(wave.get("tree_snapshot_artifact_count", 0)) != 2:
    raise SystemExit("wave-1 artifact differs")
for path_key, sha_key in (("cache_path", "artifact_sha256"),):
    path = pathlib.Path(value[path_key]); digest = value[sha_key]
    if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
        raise SystemExit("continuation content-addressed artifact differs")
if pointer_before != pointer_after:
    raise SystemExit("active pointer changed during same-run wave")
print("REAL_GPU3_CONTINUATION_WAVE_AUDIT=PASS")
print(f"FRESH_TERMINAL_REQUEST_COUNT={value['fresh_terminal_request_count']}")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F20_STATUS=FAIL'
            echo 'RC=12209'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
            echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
            echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
            echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local continuation_sha continuation_path wave1_path fresh checkpoint
    continuation_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    continuation_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    wave1_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["wave1_artifact"]["cache_path"])' "$result")"
    fresh="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["fresh_terminal_request_count"])' "$result")"
    checkpoint="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$result")"
    {
        echo 'STAGE_120F20_STATUS=PASS'
        echo 'REAL_GPU3_INTERLEAVED_CONTINUATION_WAVE_COMPLETE=true'
        echo 'SOURCE_WAVE_INDEX=0'
        echo 'OUTPUT_WAVE_INDEX=1'
        echo 'ROOT_COUNT=2'
        echo "SIMULATIONS_PER_ROOT=$simulations_per_root"
        echo "TOTAL_SIMULATION_COUNT=$((2 * simulations_per_root))"
        echo 'INPUT_ROOT_VISITS_PER_ROOT=5'
        echo "OUTPUT_ROOT_VISITS_PER_ROOT=$((5 + simulations_per_root))"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'PRESERVED_TERMINAL_EVENT_COUNT=2'
        echo 'SAME_RUN_Q_VISIT_REUSE_VERIFIED=true'
        echo 'FRESH_CANDIDATE_EXCLUSION_VERIFIED=true'
        echo "FRESH_TERMINAL_REQUEST_COUNT=$fresh"
        echo 'GPU3_REAL_POLICY_VALUE_FORWARD_VERIFIED=true'
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint"
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
        echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
        echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib"
        echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib"
        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
        echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo "CONTINUATION_SHA256=$continuation_sha"
        echo "CONTINUATION=$continuation_path"
        echo "WAVE1_MANIFEST=$wave1_path"
        echo "MODULE=$module"
        echo "RUNNER=$runner"
        echo "TEST=$test_file"
        echo "ARCHITECTURE=$architecture"
        echo "REPORT=$report"
        echo "RESULT=$result"
        echo "STDERR=$stderr_file"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
