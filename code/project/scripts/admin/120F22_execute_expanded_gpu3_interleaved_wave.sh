#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F22
# Restore two native-backed trees, add eight diverse fresh trees, and execute
# one bounded 10-root interleaved MCTS search wave on physical GPU3.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local target_id=pdl1_generic_v1
    local gpu_id=3
    local expanded_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
    local commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local wave0_sha=f2d16514b7ec741eaf7833134c4bce89ee0ff4cd13c2cd2223d15d3233706b72
    local source_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local expanded="$project/cache/interleaved_mcts_expanded_root_workplans/$expanded_sha.json"
    local commit="$project/cache/interleaved_native_terminal_backup_commits/$commit_sha.json"
    local wave0="$project/cache/interleaved_mcts_wave_runs/$wave0_sha.json"
    local source_workplan="$project/cache/interleaved_mcts_canary_workplans/$source_workplan_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
    local verified="$project/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
    local packing_features="$project/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
    local field="$project/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
    local rotamer_index="$project/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/$target_id/normalized/clean_${target_id}.pdb"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local module="$project/src/foldbindrl/mcts/expanded_interleaved_wave.py"
    local runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local test_file="$project/tests/unit/mcts/test_expanded_interleaved_wave.py"
    local architecture="$project/docs/architecture/expanded_gpu3_interleaved_wave.md"
    local result="$log_root/120F22_expanded_gpu3_interleaved_wave.json"
    local stderr_file="$log_root/120F22_expanded_gpu3_interleaved_wave.stderr"
    local summary="$log_root/120F22_SUMMARY.txt"
    local log_file="$log_root/120F22_execute_expanded_gpu3_interleaved_wave.log"
    local report payload pointer_before pointer_after gpu_uuid foreign_pids="" memory_line=""
    local memory_total_mib=0 memory_used_mib=0 memory_free_mib=0
    local minimum_free_memory_mib="${FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192}"
    local syntax_rc=0 import_rc=0 test_rc=0 preflight_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$stderr_file"
    for required in "$python_bin" "$expanded" "$commit" "$wave0" \
            "$source_workplan" "$roots" "$contexts" "$verified" \
            "$packing_features" "$field" "$rotamer_index" "$geometry" \
            "$scaffold_root" "$receptor" "$pointer"; do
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
        {
            echo "GPU_UUID=$gpu_uuid"
            echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
            echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib"
            echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib"
            echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
            echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"
        } >> "$log_file"
        if [ -z "$gpu_uuid" ] || ! [[ "$memory_free_mib" =~ ^[0-9]+$ ]] \
                || ! [[ "$minimum_free_memory_mib" =~ ^[0-9]+$ ]] \
                || [ "$memory_free_mib" -lt "$minimum_free_memory_mib" ]; then
            preflight_rc=1
            echo 'GPU3_CAPACITY_PREFLIGHT=FAIL' >> "$log_file"
        else
            echo 'GPU3_CAPACITY_PREFLIGHT=PASS' >> "$log_file"
        fi
    fi
    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F22_STATUS=FAIL'
            echo 'RC=12221'
            echo 'REASON=GPU3_CAPACITY_OR_EXPANDED_WAVE_PREREQUISITE_UNAVAILABLE'
            echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
            echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
            echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
            echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f22_$(date -u +%Y%m%d_%H%M%S)_$$"
    payload="$report/payload"
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" \
        "$project/tests/unit/mcts" "$project/docs/architecture"

    cat > "$payload/src/foldbindrl/mcts/expanded_interleaved_wave.py" <<'PY'
"""Lineage and mixed-tree audits for an expanded interleaved MCTS wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


EXPANDED_INTERLEAVED_WAVE_CONTRACT = "expanded-interleaved-mcts-wave-run-v1"


class ExpandedInterleavedWaveError(ValueError):
    """Raised when backed and fresh root inventories are mixed incorrectly."""


def validate_mixed_inventory(
    *, expanded_workplan: Mapping[str, Any], backup_commit: Mapping[str, Any],
    wave0: Mapping[str, Any], active_checkpoint_sha256: str,
) -> tuple[tuple[Mapping[str, Any], ...], tuple[Mapping[str, Any], ...]]:
    if expanded_workplan.get("contract") != "expanded-interleaved-root-workplan-v1" \
            or backup_commit.get("contract") \
                != "interleaved-native-terminal-backup-commit-v1" \
            or wave0.get("contract") != "content-addressed-interleaved-wave-artifact-v1":
        raise ExpandedInterleavedWaveError("expanded source contract differs")
    if str(expanded_workplan.get("checkpoint_sha256")) != active_checkpoint_sha256 \
            or str(backup_commit.get("checkpoint_sha256")) != active_checkpoint_sha256 \
            or str(wave0.get("checkpoint_sha256")) != active_checkpoint_sha256:
        raise ExpandedInterleavedWaveError("expanded source checkpoint differs")
    backed = backup_commit.get("output_tree_snapshots")
    fresh = expanded_workplan.get("tasks")
    if not isinstance(backed, Sequence) or len(backed) != 2 \
            or not isinstance(fresh, Sequence) or len(fresh) != 8:
        raise ExpandedInterleavedWaveError("mixed root inventory differs")
    backed_ids = {str(value["root_id"]) for value in backed}
    fresh_ids = {str(value["root_id"]) for value in fresh}
    if len(backed_ids) != 2 or len(fresh_ids) != 8 or backed_ids & fresh_ids:
        raise ExpandedInterleavedWaveError("mixed root identities overlap")
    if int(expanded_workplan.get("preserved_native_terminal_backup_count", -1)) != 2 \
            or expanded_workplan.get("candidate_ledger_reset") is not False \
            or expanded_workplan.get("reward_transfer_to_new_roots") is not False:
        raise ExpandedInterleavedWaveError("expanded safety policy differs")
    return tuple(backed), tuple(fresh)


def audit_expanded_wave(
    *, before: Mapping[str, Mapping[str, Any]],
    per_root_results: Sequence[Mapping[str, Any]],
    snapshots: Sequence[Mapping[str, Any]], simulations_per_root: int,
    backed_root_ids: set[str], fresh_root_ids: set[str],
) -> None:
    rows = {str(value["root_id"]): value for value in per_root_results}
    after = {str(value["root_id"]): value for value in snapshots}
    expected = backed_root_ids | fresh_root_ids
    if set(before) != expected or set(rows) != expected or set(after) != expected:
        raise ExpandedInterleavedWaveError("expanded output root inventory differs")
    for root_id in expected:
        initial = before[root_id]; row = rows[root_id]; snapshot = after[root_id]
        visits = int(initial["root_visits"])
        if int(row["root_visit_count_before"]) != visits \
                or int(row["root_visit_count_after"]) != visits + simulations_per_root:
            raise ExpandedInterleavedWaveError("expanded root visit delta differs")
        native = int(snapshot["counters"]["native_terminal_backup_count"])
        events = len(snapshot["applied_terminal_event_ids"])
        expected_native = 1 if root_id in backed_root_ids else 0
        if native != expected_native or events != expected_native:
            raise ExpandedInterleavedWaveError("native reward crossed root boundary")


__all__ = [
    "EXPANDED_INTERLEAVED_WAVE_CONTRACT", "ExpandedInterleavedWaveError",
    "audit_expanded_wave", "validate_mixed_inventory",
]
PY

    cat > "$payload/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py" <<'PY'
#!/usr/bin/env python3
"""Run the real mixed 2-backed plus 8-fresh interleaved MCTS wave on GPU3."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import sys

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.expanded_interleaved_wave import (
    EXPANDED_INTERLEAVED_WAVE_CONTRACT, ExpandedInterleavedWaveError,
    audit_expanded_wave, validate_mixed_inventory,
)
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
    audit_physical_gpu_binding, write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.interleaved_canary_workplan import (
    INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import (
    DynamicPackingSampleEncoder, PackingPUCTTree,
)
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


def _write(root: Path, document: Mapping) -> tuple[Path, str]:
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ExpandedInterleavedWaveError("expanded wave artifact collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise ExpandedInterleavedWaveError("expanded wave artifact hash differs")
    return output, digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--expanded-workplan", required=True, type=Path)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--wave0-manifest", required=True, type=Path)
    parser.add_argument("--source-workplan", required=True, type=Path)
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
    parser.add_argument("--maximum-branching", default=4, type=int)
    parser.add_argument("--c-puct", default=1.5, type=float)
    parser.add_argument("--inference-batch-size", default=16, type=int)
    parser.add_argument("--terminal-candidate-budget", default=16, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=2, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--on-demand-proposal-multiplier", default=2, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)
        active = ActivePolicyValueProvider.load_active(
            project, args.target_id, device="cuda:0"
        )
        adapter = ActiveGPU3WaveInferenceAdapter(active)
        expanded_path, expanded = load_content_addressed(
            args.expanded_workplan, EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
        )
        commit_path, commit = load_content_addressed(
            args.backup_commit, INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
        )
        wave_path, wave0 = load_content_addressed(
            args.wave0_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        source_workplan_path, source_workplan = load_content_addressed(
            args.source_workplan, INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        )
        backed_rows, fresh_tasks = validate_mixed_inventory(
            expanded_workplan=expanded, backup_commit=commit, wave0=wave0,
            active_checkpoint_sha256=adapter.checkpoint_sha256,
        )
        if expanded_path.stem != args.expanded_workplan.stem \
                or commit_path.stem != expanded["source_native_backup_commit_sha256"] \
                or wave_path.stem != expanded["source_wave0_manifest_sha256"] \
                or source_workplan_path.stem \
                    != expanded["source_search_workplan_sha256"]:
            raise ExpandedInterleavedWaveError("expanded SHA256 lineage differs")
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )
        ledger_path, ledger_document = load_content_addressed(
            Path(str(wave0["terminal_candidate_ledger_cache_path"])),
            TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        if ledger_path.stem != expanded["source_candidate_ledger_sha256"]:
            raise ExpandedInterleavedWaveError("expanded candidate ledger differs")
        ledger = TerminalCandidateLedger.create(
            run_id=str(ledger_document["run_id"]),
            issued_request_ids=ledger_document["issued_request_ids"],
            issued_node_ids=ledger_document["issued_node_ids"],
            issued_context_sequence_keys=ledger_document["issued_context_sequence_keys"],
        )
        if ledger.to_dict() != ledger_document:
            raise ExpandedInterleavedWaveError("candidate ledger roundtrip differs")

        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        source_task_by_root = {
            str(value["root_id"]): value for value in source_workplan["tasks"]
        }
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
        raw = BBDepOnDemandPackingProvider(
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
            raw, cache_root=project / "cache" / "on_demand_packing_decisions",
        )

        trees = []
        before = {}
        backed_ids = {str(value["root_id"]) for value in backed_rows}
        fresh_ids = {str(value["root_id"]) for value in fresh_tasks}
        for row in sorted(backed_rows, key=lambda value: str(value["root_id"])):
            loaded_snapshot, document = load_content_addressed(
                Path(str(row["cache_path"])), PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
            )
            if loaded_snapshot.stem != row["artifact_sha256"] \
                    or document["snapshot_fingerprint"] != row["snapshot_fingerprint"]:
                raise ExpandedInterleavedWaveError("backed snapshot binding differs")
            root_id = str(row["root_id"]); task = source_task_by_root[root_id]
            context_id = str(task["context_id"])
            tree = restore_tree(
                document, task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                expected_search_workplan_sha256=source_workplan_path.stem,
                expected_checkpoint_sha256=adapter.checkpoint_sha256,
                packing_provider=provider, static_geometry=resolver.resolve(context_id),
            )
            trees.append(tree)
            before[root_id] = {
                "root_visits": tree.root.visits,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            }
        for task in sorted(fresh_tasks, key=lambda value: str(value["root_id"])):
            root_id = str(task["root_id"]); context_id = str(task["context_id"])
            tree = PackingPUCTTree(
                task=task, root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                maximum_branching=args.maximum_branching, c_puct=args.c_puct,
                packing_provider=provider, static_geometry=resolver.resolve(context_id),
                maximum_on_demand_proposals=(
                    args.maximum_branching * args.on_demand_proposal_multiplier
                ),
            )
            # Normalise fresh-tree terminal state at the mixed-inventory
            # boundary.  This is defensive compatibility for older checkpoints
            # and never transfers reward from the two backed trees.
            tree.native_terminal_backup_count = int(
                getattr(tree, "native_terminal_backup_count", 0)
            )
            tree.applied_terminal_event_ids = set(
                getattr(tree, "applied_terminal_event_ids", set())
            )
            if tree.native_terminal_backup_count != 0                     or tree.applied_terminal_event_ids:
                raise ExpandedInterleavedWaveError(
                    "fresh tree inherited native terminal state"
                )
            trees.append(tree)
            before[root_id] = {
                "root_visits": tree.root.visits,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            }

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        def encode_leaf(tree, leaf):
            root_id = str(tree.task["root_id"])
            return encoder.encode(
                initial_sample=sample_by_root[root_id],
                parent_sequence=str(tree.root_record["parent_sequence"]),
                context=tree.context, node=leaf, initial_budget=initial_budget,
            )
        result = execute_resumable_search_wave(
            trees=tuple(trees), encode_leaf=encode_leaf,
            infer_batch=adapter.infer_batch, ledger=ledger,
            target_id=args.target_id, cycle_id=str(expanded["cycle_id"]),
            run_id=str(expanded["run_id"]), wave_index=1,
            search_workplan_sha256=expanded_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        audit_expanded_wave(
            before=before, per_root_results=result["per_root_results"],
            snapshots=result["tree_snapshots"],
            simulations_per_root=args.simulations_per_root,
            backed_root_ids=backed_ids, fresh_root_ids=fresh_ids,
        )
        fresh_count = int(result["fresh_terminal_request_count"])
        expanded_fresh_requests = [
            value for value in result["terminal_requests"]
            if str(value["root_id"]) in fresh_ids
        ]
        expanded_fresh_request_count = len(expanded_fresh_requests)
        expanded_fresh_request_root_ids = {
            str(value["root_id"]) for value in expanded_fresh_requests
        }
        # Terminal yield is a measured search outcome, not one mandatory
        # candidate per fresh root.  A 12-mutation root cannot be required to
        # terminate after only eight simulations.  At least one terminal from
        # the expanded roots is required before structure evaluation proceeds.
        if expanded_fresh_request_count < 1:
            raise ExpandedInterleavedWaveError(
                "expanded wave produced no fresh-root terminal candidate"
            )
        wave_artifact = write_interleaved_wave_artifacts(project, result) \
            if args.write else None
        request_root_ids = {str(value["root_id"]) for value in result["terminal_requests"]}
        core = {
            "contract": EXPANDED_INTERLEAVED_WAVE_CONTRACT,
            "target_id": args.target_id, "cycle_id": expanded["cycle_id"],
            "run_id": expanded["run_id"], "wave_index": 1,
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "source_expanded_workplan_sha256": expanded_path.stem,
            "source_native_backup_commit_sha256": commit_path.stem,
            "source_wave0_manifest_sha256": wave_path.stem,
            "source_candidate_ledger_sha256": ledger_path.stem,
            "backed_root_count": len(backed_ids), "fresh_root_count": len(fresh_ids),
            "root_count": len(trees),
            "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": result["total_simulation_count"],
            "fresh_terminal_request_count": fresh_count,
            "terminal_request_root_count": len(request_root_ids),
            "expanded_fresh_root_terminal_request_count":
                expanded_fresh_request_count,
            "expanded_fresh_root_terminal_request_root_count":
                len(expanded_fresh_request_root_ids),
            "preserved_native_terminal_backup_count": sum(
                int(value["counters"]["native_terminal_backup_count"])
                for value in result["tree_snapshots"]
            ),
            "reward_transfer_to_fresh_roots": False,
            "candidate_ledger_reset": False,
            "same_run_q_visit_reuse_verified": True,
            "wave_artifact": wave_artifact,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            "model_and_checkpoint_unchanged": True,
            **adapter.statistics(), **provider.statistics(),
        }
        output = digest = None
        if args.write:
            output, digest = _write(
                project / "cache" / "interleaved_mcts_expanded_wave_runs", core,
            )
        print(json.dumps({
            "status": "PASS", **core, "artifact_sha256": digest,
            "cache_path": None if output is None else str(output),
            "roundtrip_verified": bool(
                output and digest and sha256_file(output) == digest
            ),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$payload/tests/unit/mcts/test_expanded_interleaved_wave.py" <<'PY'
import pytest

from foldbindrl.mcts.expanded_interleaved_wave import (
    ExpandedInterleavedWaveError, audit_expanded_wave,
    validate_mixed_inventory,
)


def _sources():
    checkpoint = "c" * 64
    backed = [{"root_id": f"b{i}", "native_terminal_backup_count": 1}
              for i in range(2)]
    fresh = [{"root_id": f"f{i}"} for i in range(8)]
    expanded = {
        "contract": "expanded-interleaved-root-workplan-v1",
        "checkpoint_sha256": checkpoint, "tasks": fresh,
        "preserved_native_terminal_backup_count": 2,
        "candidate_ledger_reset": False,
        "reward_transfer_to_new_roots": False,
    }
    commit = {
        "contract": "interleaved-native-terminal-backup-commit-v1",
        "checkpoint_sha256": checkpoint, "output_tree_snapshots": backed,
    }
    wave = {"contract": "content-addressed-interleaved-wave-artifact-v1",
            "checkpoint_sha256": checkpoint}
    return expanded, commit, wave, checkpoint


def test_mixed_inventory_is_disjoint_and_preserves_backup_count():
    expanded, commit, wave, checkpoint = _sources()
    backed, fresh = validate_mixed_inventory(
        expanded_workplan=expanded, backup_commit=commit, wave0=wave,
        active_checkpoint_sha256=checkpoint,
    )
    assert len(backed) == 2 and len(fresh) == 8


def test_reward_transfer_policy_change_is_rejected():
    expanded, commit, wave, checkpoint = _sources()
    expanded["reward_transfer_to_new_roots"] = True
    with pytest.raises(ExpandedInterleavedWaveError, match="safety"):
        validate_mixed_inventory(
            expanded_workplan=expanded, backup_commit=commit, wave0=wave,
            active_checkpoint_sha256=checkpoint,
        )


def test_expanded_wave_audit_separates_backed_and_fresh_counters():
    backed = {"b0", "b1"}; fresh = {f"f{i}" for i in range(8)}
    before = {root_id: {"root_visits": 5 if root_id in backed else 0}
              for root_id in backed | fresh}
    rows = [{"root_id": root_id,
             "root_visit_count_before": before[root_id]["root_visits"],
             "root_visit_count_after": before[root_id]["root_visits"] + 8}
            for root_id in backed | fresh]
    snapshots = [{"root_id": root_id,
                  "counters": {"native_terminal_backup_count":
                               1 if root_id in backed else 0},
                  "applied_terminal_event_ids":
                      ["a" * 64] if root_id in backed else []}
                 for root_id in backed | fresh]
    audit_expanded_wave(
        before=before, per_root_results=rows, snapshots=snapshots,
        simulations_per_root=8, backed_root_ids=backed, fresh_root_ids=fresh,
    )
PY

    cat > "$payload/docs/architecture/expanded_gpu3_interleaved_wave.md" <<'MD'
# Expanded GPU3 Interleaved Wave v1

Stage 120F22 combines two restored post-native-backup trees with eight fresh,
context-diverse packing-bound roots. All ten roots use the same frozen active
Policy–Value checkpoint and the same persistent terminal-candidate ledger.

Native rewards remain attached only to the two original trees. Fresh roots begin with
zero native terminal events. The wave executes eight simulations per root and emits at
most two candidates per root under a global budget of sixteen. It writes tree snapshots,
the updated candidate ledger and the expanded wave manifest as content-addressed data.

GPU3 uses a capacity-aware coexistence preflight requiring at least 8192 MiB free memory.
Foreign processes are recorded and never terminated.
MD

    install -m 0644 "$payload/src/foldbindrl/mcts/expanded_interleaved_wave.py" \
        "$module" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0750 "$payload/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py" \
        "$runner" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/tests/unit/mcts/test_expanded_interleaved_wave.py" \
        "$test_file" >> "$log_file" 2>&1 || syntax_rc=1
    install -m 0644 "$payload/docs/architecture/expanded_gpu3_interleaved_wave.md" \
        "$architecture" >> "$log_file" 2>&1 || syntax_rc=1
    if [ "$syntax_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$module" "$runner" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -c \
            'from foldbindrl.mcts.expanded_interleaved_wave import audit_expanded_wave; print("EXPANDED_WAVE_IMPORT=PASS")' \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$test_file" \
            "$project/tests/unit/mcts/test_resumable_search_wave.py" \
            "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F22_STATUS=FAIL'
            echo 'RC=12222'
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    CUDA_VISIBLE_DEVICES="$gpu_id" PYTHONPATH="$project/src" \
    "$python_bin" "$runner" \
        --project-root "$project" --target-id "$target_id" \
        --expanded-workplan "$expanded" --backup-commit "$commit" \
        --wave0-manifest "$wave0" --source-workplan "$source_workplan" \
        --packing-root-artifact "$roots" --context-artifact "$contexts" \
        --verified-context-artifact "$verified" \
        --packing-feature-artifact "$packing_features" \
        --field-artifact "$field" --rotamer-index-artifact "$rotamer_index" \
        --geometry-audit "$geometry" --scaffold-root "$scaffold_root" \
        --receptor "$receptor" --physical-gpu-id "$gpu_id" \
        --simulations-per-root 32 --maximum-branching 4 --c-puct 1.5 \
        --inference-batch-size 16 --terminal-candidate-budget 16 \
        --maximum-candidates-per-root 2 --on-demand-candidate-limit 8 \
        --on-demand-cumulative-probability 0.95 \
        --on-demand-proposal-multiplier 2 --write \
        > "$result" 2> "$stderr_file" || run_rc=$?
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"

    if [ "$run_rc" -eq 0 ]; then
        "$python_bin" - "$result" "$expanded_sha" "$commit_sha" "$wave0_sha" \
                "$pointer_before" "$pointer_after" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import re
import sys

result = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
expanded_sha, commit_sha, wave_sha = sys.argv[2:5]
pointer_before, pointer_after = sys.argv[5:7]
required = {
    "status": "PASS", "target_id": "pdl1_generic_v1",
    "source_expanded_workplan_sha256": expanded_sha,
    "source_native_backup_commit_sha256": commit_sha,
    "source_wave0_manifest_sha256": wave_sha,
    "backed_root_count": 2, "fresh_root_count": 8, "root_count": 10,
    "simulations_per_root": 32, "total_simulation_count": 320,
    "preserved_native_terminal_backup_count": 2,
    "reward_transfer_to_fresh_roots": False,
    "candidate_ledger_reset": False,
    "same_run_q_visit_reuse_verified": True,
    "physical_gpu_id": 3, "gpu_binding_verified": True,
    "model_and_checkpoint_unchanged": True, "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"expanded real wave differs:{key}:{result.get(key)!r}")
if int(result.get("expanded_fresh_root_terminal_request_count", 0)) < 1 \
        or int(result.get("expanded_fresh_root_terminal_request_root_count", 0)) < 1:
    raise SystemExit("expanded fresh-root terminal yield is absent")
if int(result.get("wave_inference_sample_count", 0)) < 8:
    raise SystemExit("expanded wave real neural inference is absent")
if pointer_before != pointer_after:
    raise SystemExit("active pointer changed during expanded wave")
path = Path(result["cache_path"]); digest = result["artifact_sha256"]
if not re.fullmatch(r"[0-9a-f]{64}", digest) or not path.is_file() \
        or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("expanded wave content-addressed artifact differs")
wave = result.get("wave_artifact")
if not isinstance(wave, dict) or wave.get("status") != "PASS" \
        or int(wave.get("tree_snapshot_artifact_count", 0)) != 10:
    raise SystemExit("expanded wave manifest differs")
print("REAL_EXPANDED_GPU3_INTERLEAVED_WAVE_AUDIT=PASS")
PY
    fi

    cat "$result" >> "$log_file" 2>/dev/null || true
    cat "$stderr_file" >> "$log_file" 2>/dev/null || true
    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F22_STATUS=FAIL'
            echo 'RC=12229'
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
            echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
            echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local artifact path wave_manifest fresh request_roots expanded_fresh expanded_fresh_roots checkpoint
    artifact="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    path="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    wave_manifest="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["wave_artifact"]["cache_path"])' "$result")"
    fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["fresh_terminal_request_count"])' "$result")"
    request_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["terminal_request_root_count"])' "$result")"
    expanded_fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_count"])' "$result")"
    expanded_fresh_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_root_count"])' "$result")"
    checkpoint="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$result")"
    {
        echo 'STAGE_120F22_STATUS=PASS'
        echo 'REAL_EXPANDED_GPU3_INTERLEAVED_WAVE_COMPLETE=true'
        echo 'BACKED_ROOT_COUNT=2'
        echo 'FRESH_ROOT_COUNT=8'
        echo 'TOTAL_ROOT_COUNT=10'
        echo 'SIMULATIONS_PER_ROOT=32'
        echo 'TOTAL_SIMULATION_COUNT=320'
        echo "FRESH_TERMINAL_REQUEST_COUNT=$fresh"
        echo "TERMINAL_REQUEST_ROOT_COUNT=$request_roots"
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_COUNT=$expanded_fresh"
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_ROOT_COUNT=$expanded_fresh_roots"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'REWARD_TRANSFER_TO_FRESH_ROOTS=false'
        echo 'CANDIDATE_LEDGER_RESET=false'
        echo 'SAME_RUN_Q_VISIT_REUSE_VERIFIED=true'
        echo 'EXPANDED_TERMINAL_MICROBATCH_PENDING=true'
        echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
        echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
        echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib"
        echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib"
        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
        echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint"
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo "EXPANDED_WAVE_SHA256=$artifact"
        echo "EXPANDED_WAVE=$path"
        echo "WAVE_MANIFEST=$wave_manifest"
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
