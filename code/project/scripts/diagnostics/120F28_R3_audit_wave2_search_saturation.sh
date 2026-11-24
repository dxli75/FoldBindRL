#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R3
# Read-only scientific audit of wave-2 terminal-yield saturation.
#
# Purpose:
#   Determine whether F28 wave-2 produced zero new terminal requests because
#   (A) the persistent candidate ledger excluded already-issued terminals,
#   (B) the tree frontier itself contains no eligible terminal states,
#   (C) the trees are still expanding but did not reach new terminals within
#       this wave, or
#   (D) the recorded zero-yield result cannot be reproduced.
#
# This stage does NOT:
#   - run GPU inference
#   - mutate trees
#   - write MCTS/cache artifacts
#   - evaluate terminal candidates
#   - apply native backup
#   - start replay/training/promotion
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R3_audit_wave2_search_saturation.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local continuation_sha=56a3a953da6517d66f0a6771f690583a605c9130a1784f3caa0f40f85d9d5e27
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local source_wave_sha=f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef
    local expanded_workplan_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
    local historical_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local historical_commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local source_ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local contexts_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local field_sha=de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d
    local rotamer_sha=090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9
    local geometry_sha=2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9

    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local continuation="$project/cache/interleaved_mcts_continuations/$continuation_sha.json"
    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local source_wave="$project/cache/interleaved_mcts_wave_runs/$source_wave_sha.json"
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$expanded_workplan_sha.json"
    local historical_workplan="$project/cache/interleaved_mcts_canary_workplans/$historical_workplan_sha.json"
    local historical_commit="$project/cache/interleaved_native_terminal_backup_commits/$historical_commit_sha.json"
    local source_ledger="$project/cache/interleaved_terminal_candidate_ledgers/$source_ledger_sha.json"

    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/$contexts_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local rotamer="$project/cache/rotamer_index_manifests/$rotamer_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local log="$log_root/120F28_R3_saturation_audit.log"
    local report="$log_root/120F28_R3_saturation_audit.json"
    local summary="$log_root/120F28_R3_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$source_wave" \
        "$workplan" "$historical_workplan" "$historical_commit" "$source_ledger" \
        "$roots" "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >>"$log"
            preflight_rc=1
        fi
    done

    local p expected observed
    while IFS='|' read -r p expected; do
        [ -z "$p" ] && continue
        observed="$(sha256sum "$p" 2>>"$log" | awk '{print $1}')"
        if [ "$observed" != "$expected" ]; then
            echo "AUTHORITY_SHA_DIFFERS=$p EXPECTED=$expected OBSERVED=$observed" >>"$log"
            preflight_rc=1
        fi
    done <<EOF
$wave2|$wave2_sha
$continuation|$continuation_sha
$f27_commit|$f27_commit_sha
$source_wave|$source_wave_sha
$workplan|$expanded_workplan_sha
$historical_workplan|$historical_workplan_sha
$historical_commit|$historical_commit_sha
$source_ledger|$source_ledger_sha
$roots|$roots_sha
$verified|$verified_sha
$rotamer|$rotamer_sha
$geometry|$geometry_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R3_STATUS=FAIL"
            echo "REASON=SATURATION_AUDIT_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$wave2" "$continuation" "$f27_commit" "$source_wave" \
        "$workplan" "$historical_workplan" "$historical_commit" "$source_ledger" \
        "$roots" "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor" "$checkpoint_sha" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import inspect
import json
import math
import sys
from collections import Counter
from pathlib import Path

import foldbindrl.mcts.resumable_search_wave as rsw
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


(
    project_s, wave2_s, continuation_s, f27_s, source_wave_s,
    workplan_s, historical_workplan_s, historical_commit_s, source_ledger_s,
    roots_s, contexts_s, verified_s, field_s, rotamer_s, geometry_s,
    scaffold_root_s, receptor_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
wave2_p = Path(wave2_s)
continuation_p = Path(continuation_s)
f27_p = Path(f27_s)
source_wave_p = Path(source_wave_s)
workplan_p = Path(workplan_s)
historical_workplan_p = Path(historical_workplan_s)
historical_commit_p = Path(historical_commit_s)
source_ledger_p = Path(source_ledger_s)
roots_p = Path(roots_s)
contexts_p = Path(contexts_s)
verified_p = Path(verified_s)
field_p = Path(field_s)
rotamer_p = Path(rotamer_s)
geometry_p = Path(geometry_s)
scaffold_root = Path(scaffold_root_s)
receptor = Path(receptor_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


wave2 = load(wave2_p)
continuation = load(continuation_p)
f27 = load(f27_p)
source_wave = load(source_wave_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
source_ledger_doc = load(source_ledger_p)
roots = load(roots_p)
verified = load(verified_p)

# ------------------------------------------------------------------
# 1. Immutable lineage / zero-yield result
# ------------------------------------------------------------------
if wave2.get("wave_index") != 2:
    raise SystemExit("F28_R3_WAVE2_INDEX_DIFFERS")
if continuation.get("wave_index") != 2 \
        or continuation.get("source_wave_manifest_sha256") != source_wave_p.stem \
        or continuation.get("source_native_backup_commit_sha256") != f27_p.stem:
    raise SystemExit("F28_R3_CONTINUATION_LINEAGE_DIFFERS")
if wave2.get("search_workplan_sha256") != workplan_p.stem \
        or continuation.get("source_search_workplan_sha256") != workplan_p.stem:
    raise SystemExit("F28_R3_WORKPLAN_LINEAGE_DIFFERS")
if wave2.get("checkpoint_sha256") != checkpoint_sha \
        or continuation.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R3_CHECKPOINT_LINEAGE_DIFFERS")
if int(wave2.get("root_count", -1)) != 10 \
        or int(wave2.get("total_simulation_count", -1)) != 320 \
        or int(wave2.get("fresh_terminal_request_count", -1)) != 0:
    raise SystemExit("F28_R3_WAVE2_ZERO_YIELD_RECORD_DIFFERS")
if continuation.get("terminal_yield_status") != "NO_FRESH_TERMINAL_EVENTS":
    raise SystemExit("F28_R3_CONTINUATION_YIELD_STATUS_DIFFERS")
if wave2.get("terminal_candidate_ledger_artifact_sha256") != source_ledger_p.stem:
    raise SystemExit("F28_R3_LEDGER_WAS_NOT_PRESERVED")

# ------------------------------------------------------------------
# 2. Per-root search activity and node growth
# ------------------------------------------------------------------
per_root = wave2.get("per_root_results")
if not isinstance(per_root, list) or len(per_root) != 10:
    raise SystemExit("F28_R3_PER_ROOT_RESULT_INVENTORY_DIFFERS")

root_activity = []
total_node_growth = 0
roots_with_node_growth = 0
for row in sorted(per_root, key=lambda x: str(x["root_id"])):
    before_visits = int(row["root_visit_count_before"])
    after_visits = int(row["root_visit_count_after"])
    before_nodes = int(row.get("expanded_node_count_before", -1))
    after_nodes = int(row.get("expanded_node_count_after", -1))
    if after_visits - before_visits != 32:
        raise SystemExit("F28_R3_VISIT_DELTA_DIFFERS:" + str(row["root_id"]))
    node_growth = after_nodes - before_nodes if before_nodes >= 0 and after_nodes >= 0 else None
    if node_growth is not None:
        total_node_growth += node_growth
        roots_with_node_growth += int(node_growth > 0)
    root_activity.append({
        "root_id": str(row["root_id"]),
        "visits_before": before_visits,
        "visits_after": after_visits,
        "nodes_before": before_nodes,
        "nodes_after": after_nodes,
        "node_growth": node_growth,
    })

# ------------------------------------------------------------------
# 3. Restore exact wave-2 output trees with mixed task authority.
# ------------------------------------------------------------------
primary_tasks = {str(x["root_id"]): x for x in workplan["tasks"]}
historical_all = {
    str(x["root_id"]): x for x in historical_workplan["tasks"]
}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
mixed_tasks = dict(primary_tasks)
for root_id in historical_ids:
    mixed_tasks[root_id] = historical_all[root_id]

snapshot_records = wave2.get("tree_snapshot_artifacts")
if not isinstance(snapshot_records, list) or len(snapshot_records) != 10:
    raise SystemExit("F28_R3_WAVE2_SNAPSHOT_INVENTORY_DIFFERS")
snapshot_root_ids = {str(x["root_id"]) for x in snapshot_records}
if set(mixed_tasks) != snapshot_root_ids:
    raise SystemExit("F28_R3_MIXED_TASK_COVERAGE_DIFFERS")

root_by_id = {str(x["root_id"]): x for x in roots["roots"]}
context_by_id = {str(x["context_id"]): x for x in verified["contexts"]}
if not snapshot_root_ids <= set(root_by_id):
    raise SystemExit("F28_R3_PACKING_ROOT_COVERAGE_DIFFERS")

resolver = StaticGeometryResolver(
    project_root=project,
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    field_artifact=field_p,
    scaffold_root=scaffold_root,
    receptor_path=receptor,
)
raw_provider = BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    index_artifact=rotamer_p,
    geometry_audit_artifact=geometry_p,
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=8,
        cumulative_probability=0.95,
    ),
)
provider = PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=project / "cache" / "on_demand_packing_decisions",
)

trees = []
tree_by_root = {}
snapshot_diagnostics = []
for rec in sorted(snapshot_records, key=lambda x: str(x["root_id"])):
    root_id = str(rec["root_id"])
    doc = load(Path(str(rec["cache_path"])))
    if doc.get("snapshot_fingerprint") != rec.get("snapshot_fingerprint"):
        raise SystemExit("F28_R3_SNAPSHOT_BINDING_DIFFERS:" + root_id)
    task = mixed_tasks[root_id]
    context_id = str(task["context_id"])
    tree = restore_tree(
        doc,
        task=task,
        root_record=root_by_id[root_id],
        verified_context=context_by_id[context_id],
        expected_search_workplan_sha256=workplan_p.stem,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=provider,
        static_geometry=resolver.resolve(context_id),
    )
    trees.append(tree)
    tree_by_root[root_id] = tree

    nodes = list(tree.nodes.values())
    expanded_leaf_count = 0
    expandable_leaf_count = 0
    terminal_like_leaf_count = 0
    max_path_depth = 0
    visit_sum = 0
    for node in nodes:
        visit_sum += int(getattr(node, "visits", 0))
        children = getattr(node, "children", {})
        expanded = bool(getattr(node, "expanded", False))
        if not children:
            if expanded:
                expanded_leaf_count += 1
                terminal_like_leaf_count += 1
            else:
                expandable_leaf_count += 1
        depth = getattr(node, "depth", None)
        if isinstance(depth, int):
            max_path_depth = max(max_path_depth, depth)
        else:
            path = getattr(node, "path", None)
            if isinstance(path, (list, tuple)):
                max_path_depth = max(max_path_depth, len(path))

    snapshot_diagnostics.append({
        "root_id": root_id,
        "node_count": len(nodes),
        "root_visits": int(tree.root.visits),
        "native_terminal_backup_count": int(tree.native_terminal_backup_count),
        "applied_terminal_event_count": len(tree.applied_terminal_event_ids),
        "expanded_leaf_count": expanded_leaf_count,
        "expandable_leaf_count": expandable_leaf_count,
        "terminal_like_leaf_count": terminal_like_leaf_count,
        "max_observed_depth": max_path_depth,
        "node_visit_sum": visit_sum,
    })

# ------------------------------------------------------------------
# 4. Re-run only terminal candidate selection, not search/inference.
# ------------------------------------------------------------------
selector = getattr(rsw, "_round_robin_candidates", None)
if selector is None or not callable(selector):
    raise SystemExit("F28_R3_ROUND_ROBIN_SELECTOR_NOT_FOUND")

source_ledger = TerminalCandidateLedger.create(
    run_id=str(source_ledger_doc["run_id"]),
    issued_request_ids=source_ledger_doc["issued_request_ids"],
    issued_node_ids=source_ledger_doc["issued_node_ids"],
    issued_context_sequence_keys=source_ledger_doc[
        "issued_context_sequence_keys"
    ],
)
empty_ledger = TerminalCandidateLedger.create(
    run_id=str(source_ledger_doc["run_id"]),
    issued_request_ids=[],
    issued_node_ids=[],
    issued_context_sequence_keys=[],
)

selected_with_source_ledger = tuple(
    selector(
        tuple(trees),
        source_ledger,
        global_limit=16,
        per_root_limit=2,
    )
)
selected_with_empty_ledger = tuple(
    selector(
        tuple(trees),
        empty_ledger,
        global_limit=16,
        per_root_limit=2,
    )
)
all_with_empty_ledger = tuple(
    selector(
        tuple(trees),
        empty_ledger,
        global_limit=10000,
        per_root_limit=10000,
    )
)

if selected_with_source_ledger:
    reproduction_status = "MISMATCH_RECORDED_ZERO_YIELD_NOT_REPRODUCED"
else:
    reproduction_status = "RECORDED_ZERO_YIELD_REPRODUCED"

source_issued_request_ids = set(source_ledger_doc["issued_request_ids"])
source_issued_node_ids = set(source_ledger_doc["issued_node_ids"])
source_issued_keys = set(source_ledger_doc["issued_context_sequence_keys"])

empty_candidates = []
for value in all_with_empty_ledger:
    empty_candidates.append({
        "root_id": str(value.get("root_id")),
        "request_id": str(value.get("request_id")),
        "node_id": str(value.get("node_id")),
        "context_sequence_key": str(value.get("context_sequence_key")),
        "request_already_issued": str(value.get("request_id")) in source_issued_request_ids,
        "node_already_issued": str(value.get("node_id")) in source_issued_node_ids,
        "context_sequence_already_issued":
            str(value.get("context_sequence_key")) in source_issued_keys,
    })

all_empty_count = len(all_with_empty_ledger)
source_selected_count = len(selected_with_source_ledger)

if source_selected_count != 0:
    classification = "ZERO_YIELD_REPRODUCTION_FAILURE"
elif all_empty_count > 0:
    if total_node_growth == 0:
        classification = "LEDGER_EXCLUSION_WITH_STATIC_FRONTIER"
    else:
        classification = "LEDGER_EXCLUSION_WITH_ACTIVE_TREE_GROWTH"
else:
    if total_node_growth == 0:
        classification = "TREE_FRONTIER_STRUCTURALLY_SATURATED"
    else:
        classification = "ACTIVE_TREE_NO_TERMINAL_YIELD_WITHIN_WAVE"

# ------------------------------------------------------------------
# 5. Source-level mechanism audit.
# ------------------------------------------------------------------
round_robin_source = inspect.getsource(selector)
fallback = getattr(rsw, "_fallback_value", None)
fallback_source = inspect.getsource(fallback) if callable(fallback) else None
execute_source = inspect.getsource(rsw.execute_resumable_search_wave)

mechanism_flags = {
    "expanded_childless_leaf_immediate_fallback_present":
        "leaf.expanded and not leaf.children" in execute_source,
    "candidate_ledger_applied_after_search":
        "_round_robin_candidates" in execute_source,
    "fallback_value_function_present": callable(fallback),
}

# ------------------------------------------------------------------
# 6. Decision recommendation. This is classification only; no mutation.
# ------------------------------------------------------------------
if classification == "LEDGER_EXCLUSION_WITH_STATIC_FRONTIER":
    next_action = "AUDIT_TERMINAL_LEAF_RESELECTION_AND_FRONTIER_EXHAUSTION"
elif classification == "LEDGER_EXCLUSION_WITH_ACTIVE_TREE_GROWTH":
    next_action = "AUDIT_LEDGER_AWARE_TERMINAL_FRONTIER_SELECTION"
elif classification == "TREE_FRONTIER_STRUCTURALLY_SATURATED":
    next_action = "AUDIT_BRANCHING_OR_ROOT_PORTFOLIO_EXPANSION"
elif classification == "ACTIVE_TREE_NO_TERMINAL_YIELD_WITHIN_WAVE":
    next_action = "CONSIDER_ONE_MORE_BOUNDED_WAVE_AFTER_FRONTIER_AUDIT"
else:
    next_action = "STOP_AND_RECONCILE_WAVE2_ARTIFACT_WITH_SELECTOR"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "wave2_sha256": wave2_p.stem,
    "continuation_sha256": continuation_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "source_wave_sha256": source_wave_p.stem,
    "source_candidate_ledger_sha256": source_ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "root_count": 10,
    "simulations_per_root": 32,
    "total_simulation_count": 320,
    "recorded_fresh_terminal_request_count": 0,
    "candidate_ledger_count": len(source_ledger_doc["issued_request_ids"]),
    "candidate_selector_with_source_ledger_count": source_selected_count,
    "candidate_selector_with_empty_ledger_bounded_count":
        len(selected_with_empty_ledger),
    "candidate_selector_with_empty_ledger_all_count": all_empty_count,
    "zero_yield_reproduction_status": reproduction_status,
    "total_node_growth": total_node_growth,
    "roots_with_node_growth": roots_with_node_growth,
    "classification": classification,
    "next_action": next_action,
    "root_activity": root_activity,
    "snapshot_diagnostics": snapshot_diagnostics,
    "empty_ledger_candidate_diagnostics": empty_candidates,
    "mechanism_flags": mechanism_flags,
    "selector_source": round_robin_source,
    "fallback_source": fallback_source,
    "execute_wave_source": execute_source,
    "gpu_used": False,
    "production_code_modified": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "rl_replay_started": False,
    "training_started": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R3_AUDIT=PASS")
print("ZERO_YIELD_REPRODUCTION_STATUS=", reproduction_status)
print("TOTAL_NODE_GROWTH=", total_node_growth)
print("ROOTS_WITH_NODE_GROWTH=", roots_with_node_growth)
print("SOURCE_LEDGER_CANDIDATE_COUNT=", source_selected_count)
print("EMPTY_LEDGER_BOUNDED_CANDIDATE_COUNT=", len(selected_with_empty_ledger))
print("EMPTY_LEDGER_ALL_CANDIDATE_COUNT=", all_empty_count)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R3_STATUS=FAIL"
            echo "REASON=SATURATION_AUDIT_RUNTIME_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "TERMINAL_EVALUATION_STARTED=false"
            echo "NATIVE_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action node_growth roots_growth source_count empty_bounded empty_all reproduction
    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    node_growth="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_node_growth"])' "$report")"
    roots_growth="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_node_growth"])' "$report")"
    source_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["candidate_selector_with_source_ledger_count"])' "$report")"
    empty_bounded="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["candidate_selector_with_empty_ledger_bounded_count"])' "$report")"
    empty_all="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["candidate_selector_with_empty_ledger_all_count"])' "$report")"
    reproduction="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["zero_yield_reproduction_status"])' "$report")"

    {
        echo "STAGE_120F28_R3_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_CONTINUATION_SHA256=$continuation_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$source_ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "ROOT_COUNT=10"
        echo "SIMULATIONS_PER_ROOT=32"
        echo "TOTAL_SIMULATION_COUNT=320"
        echo "RECORDED_FRESH_TERMINAL_REQUEST_COUNT=0"
        echo "ZERO_YIELD_REPRODUCTION_STATUS=$reproduction"
        echo "TOTAL_NODE_GROWTH=$node_growth"
        echo "ROOTS_WITH_NODE_GROWTH=$roots_growth"
        echo "SOURCE_LEDGER_CANDIDATE_COUNT=$source_count"
        echo "EMPTY_LEDGER_BOUNDED_CANDIDATE_COUNT=$empty_bounded"
        echo "EMPTY_LEDGER_ALL_CANDIDATE_COUNT=$empty_all"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
