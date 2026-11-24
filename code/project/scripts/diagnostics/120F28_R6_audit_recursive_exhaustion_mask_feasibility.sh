#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R6
# Read-only audit of recursive exhaustion-mask feasibility and snapshot/schema impact.
#
# Goal:
#   Before modifying src/foldbindrl MCTS code, determine whether an exhaustion mask
#   derived entirely from existing tree state (expanded + children) can recover
#   searchable frontier without adding a new persistent SearchNode field.
#
# This stage does NOT run GPU inference, mutate trees, write project cache artifacts,
# reset the candidate ledger, evaluate terminals, apply native backups, replay, train,
# or promote.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R6_audit_recursive_exhaustion_mask_feasibility.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local continuation_sha=56a3a953da6517d66f0a6771f690583a605c9130a1784f3caa0f40f85d9d5e27
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local workplan_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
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
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$workplan_sha.json"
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

    local r5_report="$log_root/120F28_R5_R1_childless_dead_end_selection.json"
    local log="$log_root/120F28_R6_recursive_exhaustion_mask_feasibility.log"
    local report="$log_root/120F28_R6_recursive_exhaustion_mask_feasibility.json"
    local summary="$log_root/120F28_R6_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor" "$r5_report"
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
$workplan|$workplan_sha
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
            echo "STAGE_120F28_R6_STATUS=FAIL"
            echo "REASON=EXHAUSTION_MASK_AUDIT_PREREQUISITE_DIFFERS"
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
        "$scaffold_root" "$receptor" "$checkpoint_sha" "$r5_report" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import dataclasses
import inspect
import json
import sys
from collections import Counter
from pathlib import Path

import foldbindrl.mcts.packing_puct_executor as ppe
import foldbindrl.mcts.packing_puct_tree_snapshot as pts
import foldbindrl.mcts.resumable_search_wave as rsw
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


(
    project_s, wave2_s, continuation_s, f27_s, workplan_s,
    historical_workplan_s, historical_commit_s, ledger_s, roots_s,
    contexts_s, verified_s, field_s, rotamer_s, geometry_s,
    scaffold_root_s, receptor_s, checkpoint_sha, r5_report_s, report_s,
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
r5_report_p = Path(r5_report_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def safe_source(obj):
    try:
        return inspect.getsource(obj)
    except (OSError, TypeError):
        return "<source unavailable>"


def safe_json(value):
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if isinstance(value, dict):
        return {str(k): safe_json(v) for k, v in value.items()}
    if isinstance(value, (list, tuple, set)):
        return [safe_json(v) for v in value]
    try:
        return value.item()
    except Exception:
        return repr(value)


wave2 = load(wave2_p)
continuation = load(continuation_p)
f27 = load(f27_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
ledger_doc = load(ledger_p)
roots = load(roots_p)
verified = load(verified_p)
r5 = load(r5_report_p)

if wave2.get("wave_index") != 2 \
        or int(wave2.get("fresh_terminal_request_count", -1)) != 0:
    raise SystemExit("F28_R6_WAVE2_RESULT_DIFFERS")
if continuation.get("wave_index") != 2 \
        or continuation.get("source_native_backup_commit_sha256") != f27_p.stem:
    raise SystemExit("F28_R6_CONTINUATION_LINEAGE_DIFFERS")
if wave2.get("search_workplan_sha256") != workplan_p.stem \
        or wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R6_WAVE2_AUTHORITY_DIFFERS")
if r5.get("classification") != "MIXED_TERMINAL_AND_NONCANDIDATE_CHILDLESS_RESELECTION":
    raise SystemExit("F28_R6_R5_CLASSIFICATION_DIFFERS")

# Mixed task authority.
primary_tasks = {str(x["root_id"]): x for x in workplan["tasks"]}
historical_tasks = {str(x["root_id"]): x for x in historical_workplan["tasks"]}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
task_by_root = dict(primary_tasks)
for root_id in historical_ids:
    task_by_root[root_id] = historical_tasks[root_id]

root_by_id = {str(x["root_id"]): x for x in roots["roots"]}
context_by_id = {str(x["context_id"]): x for x in verified["contexts"]}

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

snapshot_records = {
    str(x["root_id"]): x for x in wave2["tree_snapshot_artifacts"]
}
if len(snapshot_records) != 10 or set(snapshot_records) != set(task_by_root):
    raise SystemExit("F28_R6_SNAPSHOT_TASK_INVENTORY_DIFFERS")

trees = {}
snapshot_docs = {}
for root_id in sorted(snapshot_records):
    rec = snapshot_records[root_id]
    doc = load(Path(str(rec["cache_path"])))
    snapshot_docs[root_id] = doc
    task = task_by_root[root_id]
    context_id = str(task["context_id"])
    trees[root_id] = restore_tree(
        doc,
        task=task,
        root_record=root_by_id[root_id],
        verified_context=context_by_id[context_id],
        expected_search_workplan_sha256=workplan_p.stem,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=provider,
        static_geometry=resolver.resolve(context_id),
    )


def node_id(node):
    for name in ("node_id", "id"):
        value = getattr(node, name, None)
        if value is not None:
            return str(value)
    raise RuntimeError("node identity field absent")


def children(node):
    value = getattr(node, "children", {})
    if isinstance(value, dict):
        return list(value.values())
    if isinstance(value, (list, tuple)):
        return list(value)
    return []


def expanded(node):
    return bool(getattr(node, "expanded", False))


def visits(node):
    return int(getattr(node, "visits", 0))


def value_sum(node):
    return float(getattr(node, "value_sum", 0.0))


# Derived exhaustion definition using ONLY state already present in snapshots:
# - unexpanded node: searchable
# - expanded childless node: exhausted
# - expanded internal node: exhausted iff every child subtree is exhausted
def exhaustion_map(tree):
    memo = {}
    visiting = set()

    def rec(node):
        nid = node_id(node)
        if nid in memo:
            return memo[nid]
        if nid in visiting:
            raise RuntimeError("tree cycle detected")
        visiting.add(nid)
        kids = children(node)
        if not expanded(node):
            result = False
        elif not kids:
            result = True
        else:
            result = all(rec(child) for child in kids)
        visiting.remove(nid)
        memo[nid] = result
        return result

    for node in tree.nodes.values():
        rec(node)
    return memo


root_rows = []
total_unexpanded_leaf_count = 0
total_expanded_childless_count = 0
total_derived_exhausted_node_count = 0
total_derived_searchable_node_count = 0
recursively_exhausted_root_count = 0
roots_with_recoverable_frontier = 0
roots_with_current_selection_on_exhausted_node = 0
roots_with_nonexhausted_alternative_from_selected_path = 0

for root_id in sorted(trees):
    tree = trees[root_id]
    emap = exhaustion_map(tree)
    by_id = {node_id(n): n for n in tree.nodes.values()}

    unexpanded_leaf_count = 0
    expanded_childless_count = 0
    for node in tree.nodes.values():
        kids = children(node)
        if not kids and not expanded(node):
            unexpanded_leaf_count += 1
        if not kids and expanded(node):
            expanded_childless_count += 1

    total_unexpanded_leaf_count += unexpanded_leaf_count
    total_expanded_childless_count += expanded_childless_count
    exhausted_count = sum(bool(v) for v in emap.values())
    searchable_count = len(emap) - exhausted_count
    total_derived_exhausted_node_count += exhausted_count
    total_derived_searchable_node_count += searchable_count

    root_exhausted = bool(emap[node_id(tree.root)])
    recursively_exhausted_root_count += int(root_exhausted)
    roots_with_recoverable_frontier += int(not root_exhausted)

    # Current selected path, without mutation.
    rv = visits(tree.root)
    nc = len(tree.nodes)
    leaf, path = tree.select_leaf()
    if visits(tree.root) != rv or len(tree.nodes) != nc:
        raise SystemExit("F28_R6_SELECT_LEAF_MUTATED_TREE:" + root_id)

    selected_id = node_id(leaf)
    selected_exhausted = bool(emap[selected_id])
    roots_with_current_selection_on_exhausted_node += int(selected_exhausted)

    nonexhausted_alternatives = []
    path_ids = [node_id(n) for n in path]
    for parent, selected_child in zip(path[:-1], path[1:]):
        selected_child_id = node_id(selected_child)
        alternatives = [
            child for child in children(parent)
            if node_id(child) != selected_child_id and not emap[node_id(child)]
        ]
        for child in alternatives:
            nonexhausted_alternatives.append({
                "parent_node_id": node_id(parent),
                "alternative_node_id": node_id(child),
                "alternative_expanded": expanded(child),
                "alternative_child_count": len(children(child)),
                "alternative_visits": visits(child),
                "alternative_value_sum": value_sum(child),
            })

    roots_with_nonexhausted_alternative_from_selected_path += int(
        bool(nonexhausted_alternatives)
    )

    root_rows.append({
        "root_id": root_id,
        "node_count": len(tree.nodes),
        "root_visits": visits(tree.root),
        "derived_root_exhausted": root_exhausted,
        "derived_exhausted_node_count": exhausted_count,
        "derived_searchable_node_count": searchable_count,
        "unexpanded_leaf_count": unexpanded_leaf_count,
        "expanded_childless_count": expanded_childless_count,
        "current_selected_node_id": selected_id,
        "current_selected_path_node_ids": path_ids,
        "current_selected_node_derived_exhausted": selected_exhausted,
        "nonexhausted_alternatives_on_selected_path":
            nonexhausted_alternatives,
    })

# Inspect actual schema/serialization support.
tree_type = type(next(iter(trees.values())))
node_type = type(next(iter(next(iter(trees.values())).nodes.values())))

if dataclasses.is_dataclass(node_type):
    node_dataclass_fields = [
        {
            "name": f.name,
            "type": repr(f.type),
            "default": (
                "<MISSING>" if f.default is dataclasses.MISSING
                else safe_json(f.default)
            ),
        }
        for f in dataclasses.fields(node_type)
    ]
else:
    slots = getattr(node_type, "__slots__", ())
    if isinstance(slots, str):
        slots = (slots,)
    node_dataclass_fields = [{"name": str(x)} for x in slots]

snapshot_fn_source = safe_source(getattr(pts, "snapshot_tree", None))
restore_fn_source = safe_source(getattr(pts, "restore_tree", None))
select_leaf_source = safe_source(getattr(tree_type, "select_leaf"))
expand_source = safe_source(getattr(tree_type, "expand"))
backup_source = safe_source(getattr(tree_type, "backup"))
execute_source = safe_source(rsw.execute_resumable_search_wave)

snapshot_samples = {}
for root_id, doc in snapshot_docs.items():
    node_records = doc.get("nodes")
    if isinstance(node_records, list) and node_records:
        snapshot_samples[root_id] = {
            "top_level_keys": sorted(doc.keys()),
            "node_record_keys": sorted(node_records[0].keys()),
        }
    elif isinstance(node_records, dict) and node_records:
        first = next(iter(node_records.values()))
        snapshot_samples[root_id] = {
            "top_level_keys": sorted(doc.keys()),
            "node_record_keys": sorted(first.keys()) if isinstance(first, dict) else [],
        }
    else:
        snapshot_samples[root_id] = {
            "top_level_keys": sorted(doc.keys()),
            "node_record_keys": [],
        }

snapshot_contains_expanded = all(
    "expanded" in sample["node_record_keys"] for sample in snapshot_samples.values()
)
snapshot_contains_children_or_action_link = all(
    any(
        token in key.lower()
        for key in sample["node_record_keys"]
        for token in ("child", "parent", "action")
    )
    for sample in snapshot_samples.values()
)

derived_state_reconstructible = (
    snapshot_contains_expanded and snapshot_contains_children_or_action_link
)

if recursively_exhausted_root_count == 10:
    classification = "ALL_ROOTS_RECURSIVELY_EXHAUSTED_UNDER_DERIVED_MASK"
    next_action = "EXPAND_ROOT_PORTFOLIO_OR_BRANCHING_AFTER_AUDIT"
elif (
    roots_with_recoverable_frontier > 0
    and roots_with_current_selection_on_exhausted_node > 0
    and derived_state_reconstructible
):
    classification = "DERIVED_EXHAUSTION_MASK_CAN_RECOVER_SEARCHABLE_FRONTIER"
    next_action = "IMPLEMENT_DERIVED_EXHAUSTION_AWARE_SELECT_LEAF_WITHOUT_SCHEMA_CHANGE"
elif roots_with_recoverable_frontier > 0:
    classification = "SEARCHABLE_FRONTIER_EXISTS_BUT_SCHEMA_RECONSTRUCTION_NEEDS_REVIEW"
    next_action = "AUDIT_SNAPSHOT_CHILD_LINK_SERIALIZATION_BEFORE_REPAIR"
else:
    classification = "EXHAUSTION_MASK_FEASIBILITY_INCONCLUSIVE"
    next_action = "STOP_AND_REVIEW_R6_ROOT_DIAGNOSTICS"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "wave2_sha256": wave2_p.stem,
    "continuation_sha256": continuation_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "r5_classification": r5["classification"],
    "root_count": 10,
    "total_unexpanded_leaf_count": total_unexpanded_leaf_count,
    "total_expanded_childless_count": total_expanded_childless_count,
    "total_derived_exhausted_node_count": total_derived_exhausted_node_count,
    "total_derived_searchable_node_count": total_derived_searchable_node_count,
    "recursively_exhausted_root_count": recursively_exhausted_root_count,
    "roots_with_recoverable_frontier": roots_with_recoverable_frontier,
    "roots_with_current_selection_on_exhausted_node":
        roots_with_current_selection_on_exhausted_node,
    "roots_with_nonexhausted_alternative_from_selected_path":
        roots_with_nonexhausted_alternative_from_selected_path,
    "snapshot_contains_expanded": snapshot_contains_expanded,
    "snapshot_contains_children_or_action_link":
        snapshot_contains_children_or_action_link,
    "derived_exhaustion_state_reconstructible_from_snapshot":
        derived_state_reconstructible,
    "persistent_exhaustion_field_required": False
        if derived_state_reconstructible else None,
    "classification": classification,
    "next_action": next_action,
    "root_rows": root_rows,
    "search_node_fields": node_dataclass_fields,
    "snapshot_schema_samples": snapshot_samples,
    "select_leaf_source": select_leaf_source,
    "expand_source": expand_source,
    "backup_source": backup_source,
    "snapshot_tree_source": snapshot_fn_source,
    "restore_tree_source": restore_fn_source,
    "execute_wave_source": execute_source,
    "production_source_paths": {
        "packing_puct_executor":
            str(Path(inspect.getsourcefile(ppe)).resolve()),
        "packing_puct_tree_snapshot":
            str(Path(inspect.getsourcefile(pts)).resolve()),
        "resumable_search_wave":
            str(Path(inspect.getsourcefile(rsw)).resolve()),
    },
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

print("F28_R6_AUDIT=PASS")
print("TOTAL_UNEXPANDED_LEAF_COUNT=", total_unexpanded_leaf_count)
print("TOTAL_EXPANDED_CHILDLESS_COUNT=", total_expanded_childless_count)
print(
    "RECURSIVELY_EXHAUSTED_ROOT_COUNT=",
    recursively_exhausted_root_count,
)
print(
    "ROOTS_WITH_RECOVERABLE_FRONTIER=",
    roots_with_recoverable_frontier,
)
print(
    "ROOTS_WITH_CURRENT_SELECTION_ON_EXHAUSTED_NODE=",
    roots_with_current_selection_on_exhausted_node,
)
print(
    "ROOTS_WITH_NONEXHAUSTED_ALTERNATIVE_FROM_SELECTED_PATH=",
    roots_with_nonexhausted_alternative_from_selected_path,
)
print("SNAPSHOT_CONTAINS_EXPANDED=", snapshot_contains_expanded)
print(
    "SNAPSHOT_CONTAINS_CHILDREN_OR_ACTION_LINK=",
    snapshot_contains_children_or_action_link,
)
print(
    "DERIVED_EXHAUSTION_STATE_RECONSTRUCTIBLE_FROM_SNAPSHOT=",
    derived_state_reconstructible,
)
print("PERSISTENT_EXHAUSTION_FIELD_REQUIRED=", False if derived_state_reconstructible else "UNKNOWN")
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R6_STATUS=FAIL"
            echo "REASON=RECURSIVE_EXHAUSTION_MASK_AUDIT_FAILED"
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

    local classification next_action unexpanded childless exhausted roots_recoverable
    local selected_exhausted alternatives snap_expanded snap_links reconstructible persistent_required

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    unexpanded="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_unexpanded_leaf_count"])' "$report")"
    childless="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_expanded_childless_count"])' "$report")"
    exhausted="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["recursively_exhausted_root_count"])' "$report")"
    roots_recoverable="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_recoverable_frontier"])' "$report")"
    selected_exhausted="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_current_selection_on_exhausted_node"])' "$report")"
    alternatives="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_nonexhausted_alternative_from_selected_path"])' "$report")"
    snap_expanded="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["snapshot_contains_expanded"]).lower())' "$report")"
    snap_links="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["snapshot_contains_children_or_action_link"]).lower())' "$report")"
    reconstructible="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["derived_exhaustion_state_reconstructible_from_snapshot"]).lower())' "$report")"
    persistent_required="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["persistent_exhaustion_field_required"])' "$report")"

    {
        echo "STAGE_120F28_R6_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "TOTAL_UNEXPANDED_LEAF_COUNT=$unexpanded"
        echo "TOTAL_EXPANDED_CHILDLESS_COUNT=$childless"
        echo "RECURSIVELY_EXHAUSTED_ROOT_COUNT=$exhausted"
        echo "ROOTS_WITH_RECOVERABLE_FRONTIER=$roots_recoverable"
        echo "ROOTS_WITH_CURRENT_SELECTION_ON_EXHAUSTED_NODE=$selected_exhausted"
        echo "ROOTS_WITH_NONEXHAUSTED_ALTERNATIVE_FROM_SELECTED_PATH=$alternatives"
        echo "SNAPSHOT_CONTAINS_EXPANDED=$snap_expanded"
        echo "SNAPSHOT_CONTAINS_CHILDREN_OR_ACTION_LINK=$snap_links"
        echo "DERIVED_EXHAUSTION_STATE_RECONSTRUCTIBLE_FROM_SNAPSHOT=$reconstructible"
        echo "PERSISTENT_EXHAUSTION_FIELD_REQUIRED=$persistent_required"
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
