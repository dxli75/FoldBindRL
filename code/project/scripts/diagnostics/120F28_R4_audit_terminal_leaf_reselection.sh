#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R4
# Read-only audit of terminal-leaf reselection and frontier exhaustion after wave-2.
#
# Purpose:
#   Explain why 320 additional same-tree simulations produced zero new nodes and
#   zero new terminal requests while an empty ledger still sees seven terminals.
#
# This stage does NOT:
#   - run GPU inference
#   - mutate/write MCTS trees or project cache
#   - reset the persistent candidate ledger
#   - evaluate terminal candidates
#   - apply native terminal backup
#   - start replay/training/promotion
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R4_audit_terminal_leaf_reselection.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local continuation_sha=56a3a953da6517d66f0a6771f690583a605c9130a1784f3caa0f40f85d9d5e27
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local expanded_workplan_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
    local historical_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local historical_commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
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
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$expanded_workplan_sha.json"
    local historical_workplan="$project/cache/interleaved_mcts_canary_workplans/$historical_workplan_sha.json"
    local historical_commit="$project/cache/interleaved_native_terminal_backup_commits/$historical_commit_sha.json"
    local ledger="$project/cache/interleaved_terminal_candidate_ledgers/$ledger_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/$contexts_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local rotamer="$project/cache/rotamer_index_manifests/$rotamer_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local log="$log_root/120F28_R4_terminal_leaf_reselection.log"
    local report="$log_root/120F28_R4_terminal_leaf_reselection.json"
    local summary="$log_root/120F28_R4_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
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
$workplan|$expanded_workplan_sha
$historical_workplan|$historical_workplan_sha
$historical_commit|$historical_commit_sha
$ledger|$ledger_sha
$roots|$roots_sha
$verified|$verified_sha
$rotamer|$rotamer_sha
$geometry|$geometry_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R4_STATUS=FAIL"
            echo "REASON=RESELECTION_AUDIT_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor" "$checkpoint_sha" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import inspect
import json
import sys
from collections import Counter, defaultdict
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
    project_s, wave2_s, continuation_s, f27_s, workplan_s,
    historical_workplan_s, historical_commit_s, ledger_s, roots_s,
    contexts_s, verified_s, field_s, rotamer_s, geometry_s,
    scaffold_root_s, receptor_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
wave2_p = Path(wave2_s)
continuation_p = Path(continuation_s)
f27_p = Path(f27_s)
workplan_p = Path(workplan_s)
historical_workplan_p = Path(historical_workplan_s)
historical_commit_p = Path(historical_commit_s)
ledger_p = Path(ledger_s)
roots_p = Path(roots_s)
contexts_p = Path(contexts_s)
verified_p = Path(verified_s)
field_p = Path(field_s)
rotamer_p = Path(rotamer_s)
geometry_p = Path(geometry_s)
scaffold_root = Path(scaffold_root_s)
receptor = Path(receptor_s)
report_p = Path(report_s)


def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))


wave2 = load(wave2_p)
continuation = load(continuation_p)
f27 = load(f27_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
ledger_doc = load(ledger_p)
roots = load(roots_p)
verified = load(verified_p)

if wave2.get("wave_index") != 2 \
        or int(wave2.get("fresh_terminal_request_count", -1)) != 0:
    raise SystemExit("F28_R4_WAVE2_RESULT_DIFFERS")
if continuation.get("source_native_backup_commit_sha256") != f27_p.stem \
        or continuation.get("wave_index") != 2:
    raise SystemExit("F28_R4_CONTINUATION_LINEAGE_DIFFERS")
if wave2.get("search_workplan_sha256") != workplan_p.stem \
        or wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R4_WAVE2_AUTHORITY_DIFFERS")
if wave2.get("terminal_candidate_ledger_artifact_sha256") != ledger_p.stem:
    raise SystemExit("F28_R4_WAVE2_LEDGER_DIFFERS")

# ----------------------------------------------------------------------
# Mixed task authority
# ----------------------------------------------------------------------
primary_tasks = {str(x["root_id"]): x for x in workplan["tasks"]}
historical_tasks = {
    str(x["root_id"]): x for x in historical_workplan["tasks"]
}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
task_by_root = dict(primary_tasks)
for root_id in historical_ids:
    task_by_root[root_id] = historical_tasks[root_id]

root_by_id = {str(x["root_id"]): x for x in roots["roots"]}
context_by_id = {str(x["context_id"]): x for x in verified["contexts"]}

# ----------------------------------------------------------------------
# Runtime provider: exact F22/F27 historical packing authority.
# ----------------------------------------------------------------------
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

# ----------------------------------------------------------------------
# Load F27 pre-wave2 and wave2 post-simulation snapshots.
# ----------------------------------------------------------------------
pre_records = {
    str(x["root_id"]): x for x in f27["output_tree_snapshots"]
}
post_records = {
    str(x["root_id"]): x for x in wave2["tree_snapshot_artifacts"]
}
if set(pre_records) != set(post_records) or len(pre_records) != 10:
    raise SystemExit("F28_R4_PRE_POST_ROOT_INVENTORY_DIFFERS")

pre_docs = {}
post_docs = {}
pre_trees = {}
post_trees = {}

for root_id in sorted(pre_records):
    task = task_by_root[root_id]
    context_id = str(task["context_id"])

    pre_doc = load(Path(str(pre_records[root_id]["cache_path"])))
    post_doc = load(Path(str(post_records[root_id]["cache_path"])))
    pre_docs[root_id] = pre_doc
    post_docs[root_id] = post_doc

    pre_trees[root_id] = restore_tree(
        pre_doc,
        task=task,
        root_record=root_by_id[root_id],
        verified_context=context_by_id[context_id],
        expected_search_workplan_sha256=workplan_p.stem,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=provider,
        static_geometry=resolver.resolve(context_id),
    )
    post_trees[root_id] = restore_tree(
        post_doc,
        task=task,
        root_record=root_by_id[root_id],
        verified_context=context_by_id[context_id],
        expected_search_workplan_sha256=workplan_p.stem,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=provider,
        static_geometry=resolver.resolve(context_id),
    )

# ----------------------------------------------------------------------
# Helpers robust to minor SearchNode schema differences.
# ----------------------------------------------------------------------
def node_id(node):
    for name in ("node_id", "id"):
        value = getattr(node, name, None)
        if value is not None:
            return str(value)
    raise RuntimeError("node identity field is absent")


def children_of(node):
    value = getattr(node, "children", {})
    if isinstance(value, dict):
        return value
    if isinstance(value, (list, tuple)):
        return value
    return ()


def sequence_of(node):
    value = getattr(node, "sequence", None)
    return None if value is None else str(value)


def visits_of(node):
    return int(getattr(node, "visits", 0))


def value_sum_of(node):
    return float(getattr(node, "value_sum", 0.0))


def expanded_of(node):
    return bool(getattr(node, "expanded", False))


def node_map(tree):
    return {node_id(n): n for n in tree.nodes.values()}


# ----------------------------------------------------------------------
# 1. Exact node-level accounting: where did the 320 simulation backups go?
# ----------------------------------------------------------------------
root_node_deltas = []
all_positive_visit_deltas = []
all_new_node_ids = []

for root_id in sorted(pre_trees):
    before = node_map(pre_trees[root_id])
    after = node_map(post_trees[root_id])
    new_ids = sorted(set(after) - set(before))
    removed_ids = sorted(set(before) - set(after))
    if removed_ids:
        raise SystemExit("F28_R4_NODE_REMOVAL_DETECTED:" + root_id)
    all_new_node_ids.extend(new_ids)

    positive = []
    total_visit_delta = 0
    total_value_delta = 0.0
    for nid in sorted(set(before) & set(after)):
        dv = visits_of(after[nid]) - visits_of(before[nid])
        dsum = value_sum_of(after[nid]) - value_sum_of(before[nid])
        if dv != 0 or abs(dsum) > 1e-12:
            positive.append({
                "node_id": nid,
                "visit_delta": dv,
                "value_sum_delta": dsum,
                "expanded": expanded_of(after[nid]),
                "child_count": len(children_of(after[nid])),
                "sequence": sequence_of(after[nid]),
            })
        if dv > 0:
            all_positive_visit_deltas.append((root_id, nid, dv))
        total_visit_delta += dv
        total_value_delta += dsum

    root_node_deltas.append({
        "root_id": root_id,
        "pre_node_count": len(before),
        "post_node_count": len(after),
        "new_node_count": len(new_ids),
        "new_node_ids": new_ids,
        "changed_existing_node_count": len(positive),
        "changed_existing_nodes": positive,
        "sum_existing_node_visit_delta": total_visit_delta,
        "sum_existing_node_value_delta": total_value_delta,
        "root_visit_delta":
            visits_of(post_trees[root_id].root) - visits_of(pre_trees[root_id].root),
    })

# ----------------------------------------------------------------------
# 2. Candidate identities under real vs empty ledger.
# ----------------------------------------------------------------------
selector = getattr(rsw, "_round_robin_candidates", None)
if not callable(selector):
    raise SystemExit("F28_R4_CANDIDATE_SELECTOR_ABSENT")

real_ledger = TerminalCandidateLedger.create(
    run_id=str(ledger_doc["run_id"]),
    issued_request_ids=ledger_doc["issued_request_ids"],
    issued_node_ids=ledger_doc["issued_node_ids"],
    issued_context_sequence_keys=ledger_doc["issued_context_sequence_keys"],
)
empty_ledger = TerminalCandidateLedger.create(
    run_id=str(ledger_doc["run_id"]),
    issued_request_ids=[],
    issued_node_ids=[],
    issued_context_sequence_keys=[],
)

post_tree_tuple = tuple(post_trees[k] for k in sorted(post_trees))
with_real = tuple(selector(
    post_tree_tuple, real_ledger, global_limit=10000, per_root_limit=10000
))
with_empty = tuple(selector(
    post_tree_tuple, empty_ledger, global_limit=10000, per_root_limit=10000
))

issued_requests = set(map(str, ledger_doc["issued_request_ids"]))
issued_nodes = set(map(str, ledger_doc["issued_node_ids"]))
issued_keys = set(map(str, ledger_doc["issued_context_sequence_keys"]))

candidate_identity_rows = []
for c in with_empty:
    request_id = str(c["request_id"])
    candidate_node_id = str(c["node_id"])
    key = str(c["context_sequence_key"])
    candidate_identity_rows.append({
        "root_id": str(c["root_id"]),
        "request_id": request_id,
        "node_id": candidate_node_id,
        "context_sequence_key": key,
        "request_in_ledger": request_id in issued_requests,
        "node_in_ledger": candidate_node_id in issued_nodes,
        "context_sequence_in_ledger": key in issued_keys,
        "fully_ledger_issued":
            request_id in issued_requests
            and candidate_node_id in issued_nodes
            and key in issued_keys,
    })

all_empty_candidates_fully_issued = (
    bool(candidate_identity_rows)
    and all(x["fully_ledger_issued"] for x in candidate_identity_rows)
)

# ----------------------------------------------------------------------
# 3. Pure select_leaf() audit. No backup/expand/inference is performed.
#    Call twice and confirm selection is stable without mutation.
# ----------------------------------------------------------------------
selection_rows = []
all_selected_expanded_childless = True
all_selected_nodes_issued = True
all_selection_stable = True

for root_id in sorted(post_trees):
    tree = post_trees[root_id]
    root_visits_before = visits_of(tree.root)
    node_count_before = len(tree.nodes)

    leaf1, path1 = tree.select_leaf()
    leaf2, path2 = tree.select_leaf()

    root_visits_after = visits_of(tree.root)
    node_count_after = len(tree.nodes)
    id1 = node_id(leaf1)
    id2 = node_id(leaf2)
    stable = id1 == id2
    child_count = len(children_of(leaf1))
    expanded_childless = expanded_of(leaf1) and child_count == 0
    issued = id1 in issued_nodes

    all_selected_expanded_childless &= expanded_childless
    all_selected_nodes_issued &= issued
    all_selection_stable &= stable

    selection_rows.append({
        "root_id": root_id,
        "selected_node_id": id1,
        "selected_sequence": sequence_of(leaf1),
        "selected_expanded": expanded_of(leaf1),
        "selected_child_count": child_count,
        "selected_is_expanded_childless": expanded_childless,
        "selected_node_in_ledger": issued,
        "selection_repeat_same_node": stable,
        "path_length": len(path1),
        "path_node_ids": [node_id(x) for x in path1],
        "second_path_node_ids": [node_id(x) for x in path2],
        "select_leaf_mutated_root_visits": root_visits_after != root_visits_before,
        "select_leaf_mutated_node_count": node_count_after != node_count_before,
    })

if any(
    x["select_leaf_mutated_root_visits"] or x["select_leaf_mutated_node_count"]
    for x in selection_rows
):
    raise SystemExit("F28_R4_SELECT_LEAF_IS_NOT_READ_ONLY")

# ----------------------------------------------------------------------
# 4. Source semantics.
# ----------------------------------------------------------------------
tree_type = type(next(iter(post_trees.values())))
node_type = type(next(iter(next(iter(post_trees.values())).nodes.values())))

select_leaf_source = inspect.getsource(tree_type.select_leaf)
node_source = inspect.getsource(node_type)
execute_source = inspect.getsource(rsw.execute_resumable_search_wave)
selector_source = inspect.getsource(selector)
fallback = getattr(rsw, "_fallback_value", None)
fallback_source = inspect.getsource(fallback) if callable(fallback) else ""

candidate_helpers = {}
for name in sorted(dir(rsw)):
    if "candidate" not in name.lower():
        continue
    obj = getattr(rsw, name)
    if callable(obj):
        try:
            candidate_helpers[name] = inspect.getsource(obj)
        except (OSError, TypeError):
            candidate_helpers[name] = "<source unavailable>"

ledger_passed_to_select_leaf = "select_leaf(" in execute_source and "ledger" in execute_source.split(
    "select_leaf(", 1
)[0].splitlines()[-1]
# Stronger semantic flag: the actual call observed in installed code is tree.select_leaf().
select_leaf_call_without_ledger = "leaf, path = tree.select_leaf()" in execute_source
expanded_childless_fallback_present = (
    "leaf.expanded and not leaf.children" in execute_source
)
candidate_selection_after_simulations = (
    execute_source.find("_round_robin_candidates") >
    execute_source.find("for _ in range(int(simulations_per_root))")
)
node_has_exhaustion_field = any(
    token in node_source.lower()
    for token in ("exhaust", "closed", "disabled", "absorbing")
)
tree_select_mentions_exhaustion = any(
    token in select_leaf_source.lower()
    for token in ("exhaust", "closed", "disabled", "ledger")
)

# ----------------------------------------------------------------------
# 5. Classification.
# ----------------------------------------------------------------------
no_new_nodes = len(all_new_node_ids) == 0
real_selector_zero = len(with_real) == 0
empty_selector_seven = len(with_empty) == 7

if (
    no_new_nodes
    and real_selector_zero
    and empty_selector_seven
    and all_empty_candidates_fully_issued
    and all_selected_expanded_childless
    and all_selected_nodes_issued
    and all_selection_stable
    and expanded_childless_fallback_present
    and select_leaf_call_without_ledger
):
    classification = "CONFIRMED_RESELECTION_OF_LEDGER_ISSUED_TERMINAL_LEAVES"
    next_action = "DESIGN_LEDGER_AWARE_TERMINAL_EXHAUSTION_WITHOUT_LEDGER_RESET"
elif (
    no_new_nodes
    and real_selector_zero
    and empty_selector_seven
    and all_empty_candidates_fully_issued
):
    classification = "LEDGER_ISSUED_TERMINALS_EXHAUST_VISIBLE_FRONTIER"
    next_action = "AUDIT_SELECTION_MASK_OR_EXHAUSTION_STATE_SUPPORT"
else:
    classification = "TERMINAL_RESELECTION_MECHANISM_NOT_FULLY_CONFIRMED"
    next_action = "STOP_AND_INSPECT_PER_ROOT_SELECTION_DIAGNOSTICS"

# ----------------------------------------------------------------------
# 6. Report.
# ----------------------------------------------------------------------
report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "wave2_sha256": wave2_p.stem,
    "continuation_sha256": continuation_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "root_count": 10,
    "wave2_new_node_count": len(all_new_node_ids),
    "real_ledger_candidate_count": len(with_real),
    "empty_ledger_candidate_count": len(with_empty),
    "all_empty_candidates_fully_ledger_issued":
        all_empty_candidates_fully_issued,
    "all_current_selected_leaves_expanded_childless":
        all_selected_expanded_childless,
    "all_current_selected_node_ids_in_ledger":
        all_selected_nodes_issued,
    "all_current_select_leaf_repeat_stable":
        all_selection_stable,
    "select_leaf_call_without_ledger": select_leaf_call_without_ledger,
    "expanded_childless_fallback_present":
        expanded_childless_fallback_present,
    "candidate_selection_after_simulations":
        candidate_selection_after_simulations,
    "node_has_explicit_exhaustion_field": node_has_exhaustion_field,
    "select_leaf_mentions_exhaustion_or_ledger":
        tree_select_mentions_exhaustion,
    "classification": classification,
    "next_action": next_action,
    "root_node_deltas": root_node_deltas,
    "candidate_identity_rows": candidate_identity_rows,
    "selection_rows": selection_rows,
    "select_leaf_source": select_leaf_source,
    "search_node_source": node_source,
    "execute_wave_source": execute_source,
    "selector_source": selector_source,
    "fallback_source": fallback_source,
    "candidate_helper_sources": candidate_helpers,
    "gpu_used": False,
    "production_code_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_modified": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "rl_replay_started": False,
    "training_started": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R4_AUDIT=PASS")
print("WAVE2_NEW_NODE_COUNT=", len(all_new_node_ids))
print("REAL_LEDGER_CANDIDATE_COUNT=", len(with_real))
print("EMPTY_LEDGER_CANDIDATE_COUNT=", len(with_empty))
print(
    "ALL_EMPTY_CANDIDATES_FULLY_LEDGER_ISSUED=",
    all_empty_candidates_fully_issued,
)
print(
    "ALL_SELECTED_LEAVES_EXPANDED_CHILDLESS=",
    all_selected_expanded_childless,
)
print(
    "ALL_SELECTED_NODE_IDS_IN_LEDGER=",
    all_selected_nodes_issued,
)
print(
    "ALL_SELECT_LEAF_REPEAT_STABLE=",
    all_selection_stable,
)
print("SELECT_LEAF_CALL_WITHOUT_LEDGER=", select_leaf_call_without_ledger)
print(
    "EXPANDED_CHILDLESS_FALLBACK_PRESENT=",
    expanded_childless_fallback_present,
)
print(
    "NODE_HAS_EXPLICIT_EXHAUSTION_FIELD=",
    node_has_exhaustion_field,
)
print(
    "SELECT_LEAF_MENTIONS_EXHAUSTION_OR_LEDGER=",
    tree_select_mentions_exhaustion,
)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R4_STATUS=FAIL"
            echo "REASON=TERMINAL_RESELECTION_AUDIT_RUNTIME_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "CANDIDATE_LEDGER_UNCHANGED=true"
            echo "MCTS_TREE_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action new_nodes real_count empty_count
    local all_issued selected_childless selected_issued stable
    local no_ledger_select fallback_present node_exhaust select_exhaust

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    new_nodes="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["wave2_new_node_count"])' "$report")"
    real_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["real_ledger_candidate_count"])' "$report")"
    empty_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["empty_ledger_candidate_count"])' "$report")"
    all_issued="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["all_empty_candidates_fully_ledger_issued"]).lower())' "$report")"
    selected_childless="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["all_current_selected_leaves_expanded_childless"]).lower())' "$report")"
    selected_issued="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["all_current_selected_node_ids_in_ledger"]).lower())' "$report")"
    stable="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["all_current_select_leaf_repeat_stable"]).lower())' "$report")"
    no_ledger_select="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["select_leaf_call_without_ledger"]).lower())' "$report")"
    fallback_present="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expanded_childless_fallback_present"]).lower())' "$report")"
    node_exhaust="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["node_has_explicit_exhaustion_field"]).lower())' "$report")"
    select_exhaust="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["select_leaf_mentions_exhaustion_or_ledger"]).lower())' "$report")"

    {
        echo "STAGE_120F28_R4_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "WAVE2_NEW_NODE_COUNT=$new_nodes"
        echo "REAL_LEDGER_CANDIDATE_COUNT=$real_count"
        echo "EMPTY_LEDGER_CANDIDATE_COUNT=$empty_count"
        echo "ALL_EMPTY_CANDIDATES_FULLY_LEDGER_ISSUED=$all_issued"
        echo "ALL_SELECTED_LEAVES_EXPANDED_CHILDLESS=$selected_childless"
        echo "ALL_SELECTED_NODE_IDS_IN_LEDGER=$selected_issued"
        echo "ALL_SELECT_LEAF_REPEAT_STABLE=$stable"
        echo "SELECT_LEAF_CALL_WITHOUT_LEDGER=$no_ledger_select"
        echo "EXPANDED_CHILDLESS_FALLBACK_PRESENT=$fallback_present"
        echo "NODE_HAS_EXPLICIT_EXHAUSTION_FIELD=$node_exhaust"
        echo "SELECT_LEAF_MENTIONS_EXHAUSTION_OR_LEDGER=$select_exhaust"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_MODIFIED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
