#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R5_R1_R1
# Read-only audit of repeated childless leaves versus terminal-candidate eligibility.
#
# Goal:
#   Distinguish two mechanisms that R4 could not separate:
#     1) re-selection of already-issued terminal leaves;
#     2) re-selection of expanded childless nodes that are NOT terminal-candidate
#        eligible (structural dead ends / exhausted search leaves).
#
# This stage does not run GPU inference, mutate trees, reset the ledger, write project
# cache artifacts, evaluate terminals, apply native backups, replay, train, or promote.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R5_R1_audit_childless_dead_end_selection.sh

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

    local r4_report="$log_root/120F28_R4_terminal_leaf_reselection.json"
    local log="$log_root/120F28_R5_R1_childless_dead_end_selection.log"
    local report="$log_root/120F28_R5_R1_childless_dead_end_selection.json"
    local summary="$log_root/120F28_R5_R1_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor" "$r4_report"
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
            echo "STAGE_120F28_R5_R1_R1_STATUS=FAIL"
            echo "REASON=DEAD_END_AUDIT_PREREQUISITE_DIFFERS"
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
        "$scaffold_root" "$receptor" "$checkpoint_sha" "$r4_report" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import inspect
import json
import sys
from collections import defaultdict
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
    scaffold_root_s, receptor_s, checkpoint_sha, r4_report_s, report_s,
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
r4_report_p = Path(r4_report_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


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
r4_report = load(r4_report_p)

if wave2.get("wave_index") != 2 \
        or int(wave2.get("fresh_terminal_request_count", -1)) != 0:
    raise SystemExit("F28_R5_WAVE2_RESULT_DIFFERS")
if continuation.get("source_native_backup_commit_sha256") != f27_p.stem \
        or continuation.get("wave_index") != 2:
    raise SystemExit("F28_R5_CONTINUATION_LINEAGE_DIFFERS")
if wave2.get("search_workplan_sha256") != workplan_p.stem \
        or wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R5_WAVE2_AUTHORITY_DIFFERS")
if wave2.get("terminal_candidate_ledger_artifact_sha256") != ledger_p.stem:
    raise SystemExit("F28_R5_LEDGER_BINDING_DIFFERS")
if r4_report.get("classification") != "LEDGER_ISSUED_TERMINALS_EXHAUST_VISIBLE_FRONTIER":
    raise SystemExit("F28_R5_R4_CLASSIFICATION_DIFFERS")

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

# Exact historical provider authority used by the tree snapshots.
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
    raise SystemExit("F28_R5_SNAPSHOT_TASK_INVENTORY_DIFFERS")

trees = {}
for root_id in sorted(snapshot_records):
    rec = snapshot_records[root_id]
    doc = load(Path(str(rec["cache_path"])))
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

selector = getattr(rsw, "_round_robin_candidates", None)
if not callable(selector):
    raise SystemExit("F28_R5_CANDIDATE_SELECTOR_ABSENT")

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

tree_tuple = tuple(trees[k] for k in sorted(trees))
real_candidates = tuple(
    selector(tree_tuple, real_ledger, global_limit=10000, per_root_limit=10000)
)
empty_candidates = tuple(
    selector(tree_tuple, empty_ledger, global_limit=10000, per_root_limit=10000)
)
if len(real_candidates) != 0 or len(empty_candidates) != 7:
    raise SystemExit("F28_R5_CANDIDATE_BASELINE_DIFFERS")

issued_request_ids = set(map(str, ledger_doc["issued_request_ids"]))
issued_node_ids = set(map(str, ledger_doc["issued_node_ids"]))
issued_keys = set(map(str, ledger_doc["issued_context_sequence_keys"]))

candidate_by_root = defaultdict(list)
candidate_node_ids = set()
for c in empty_candidates:
    row = {str(k): safe_json(v) for k, v in c.items()}
    root_id = str(c["root_id"])
    nid = str(c["node_id"])
    candidate_node_ids.add(nid)
    row["request_in_ledger"] = str(c["request_id"]) in issued_request_ids
    row["node_in_ledger"] = nid in issued_node_ids
    row["context_sequence_in_ledger"] = (
        str(c["context_sequence_key"]) in issued_keys
    )
    candidate_by_root[root_id].append(row)

# SearchNode / tree helpers.
def nid(node):
    for name in ("node_id", "id"):
        value = getattr(node, name, None)
        if value is not None:
            return str(value)
    raise RuntimeError("node identity field absent")


def children_items(node):
    children = getattr(node, "children", {})
    if isinstance(children, dict):
        return list(children.items())
    if isinstance(children, (list, tuple)):
        return list(enumerate(children))
    return []


def visits(node):
    return int(getattr(node, "visits", 0))


def value_sum(node):
    return float(getattr(node, "value_sum", 0.0))


def prior(node):
    for name in ("prior", "prior_probability", "policy_prior"):
        value = getattr(node, name, None)
        if value is not None:
            try:
                return float(value)
            except Exception:
                return safe_json(value)
    return None


def seq(node):
    value = getattr(node, "sequence", None)
    return None if value is None else str(value)


def expanded(node):
    return bool(getattr(node, "expanded", False))


def qvalue(node):
    for name in ("q_value", "mean_value", "value"):
        value = getattr(node, name, None)
        if callable(value):
            try:
                return float(value())
            except Exception:
                continue
        if value is not None and isinstance(value, (int, float)):
            return float(value)
    return value_sum(node) / visits(node) if visits(node) > 0 else 0.0


# Build parent map for each root and inspect the currently selected leaf.
root_rows = []
selected_candidate_eligible_count = 0
selected_ledger_node_count = 0
selected_noncandidate_childless_count = 0
roots_with_alternative_siblings = 0
roots_with_candidate_sibling = 0

for root_id in sorted(trees):
    tree = trees[root_id]
    node_by_id = {nid(n): n for n in tree.nodes.values()}
    parent_by_child = {}
    action_by_child = {}
    for parent in tree.nodes.values():
        for action, child in children_items(parent):
            child_id = nid(child)
            parent_by_child[child_id] = parent
            action_by_child[child_id] = safe_json(action)

    before_visits = visits(tree.root)
    before_nodes = len(tree.nodes)
    leaf1, path1 = tree.select_leaf()
    leaf2, path2 = tree.select_leaf()
    if visits(tree.root) != before_visits or len(tree.nodes) != before_nodes:
        raise SystemExit("F28_R5_SELECT_LEAF_MUTATED_TREE:" + root_id)

    leaf_id = nid(leaf1)
    leaf_id2 = nid(leaf2)
    childless = len(children_items(leaf1)) == 0
    candidate_eligible = leaf_id in candidate_node_ids
    ledger_node = leaf_id in issued_node_ids
    if candidate_eligible:
        selected_candidate_eligible_count += 1
    if ledger_node:
        selected_ledger_node_count += 1
    if expanded(leaf1) and childless and not candidate_eligible:
        selected_noncandidate_childless_count += 1

    parent = parent_by_child.get(leaf_id)
    siblings = []
    candidate_sibling_count = 0
    if parent is not None:
        for action, sibling in children_items(parent):
            sibling_id = nid(sibling)
            is_candidate = sibling_id in candidate_node_ids
            is_issued = sibling_id in issued_node_ids
            if sibling_id != leaf_id and is_candidate:
                candidate_sibling_count += 1
            siblings.append({
                "node_id": sibling_id,
                "is_selected": sibling_id == leaf_id,
                "action_from_parent": safe_json(action),
                "expanded": expanded(sibling),
                "child_count": len(children_items(sibling)),
                "visits": visits(sibling),
                "value_sum": value_sum(sibling),
                "q_value": qvalue(sibling),
                "prior": prior(sibling),
                "candidate_eligible_under_empty_ledger": is_candidate,
                "node_id_in_ledger": is_issued,
                "sequence": seq(sibling),
            })
    alternative_sibling_count = sum(not x["is_selected"] for x in siblings)
    roots_with_alternative_siblings += int(alternative_sibling_count > 0)
    roots_with_candidate_sibling += int(candidate_sibling_count > 0)

    task = task_by_root[root_id]
    task_diag = {
        str(k): safe_json(v)
        for k, v in task.items()
        if any(token in str(k).lower() for token in (
            "budget", "mutation", "depth", "branch", "terminal", "limit"
        ))
    }
    def selected_node_relevant_fields(node):
        names = []
        if hasattr(node, "__dict__"):
            names.extend(str(k) for k in node.__dict__.keys())
        slots = getattr(type(node), "__slots__", ())
        if isinstance(slots, str):
            slots = (slots,)
        names.extend(str(k) for k in slots)
        # Include likely public fields even when dataclass(slots=True) or another
        # slot-backed class hides storage from vars().
        names.extend(
            name for name in dir(node)
            if not name.startswith("_")
            and any(token in name.lower() for token in (
                "depth", "mutation", "action", "budget", "legal",
                "terminal", "expanded", "visit", "value", "prior"
            ))
        )
        output = {}
        for name in sorted(set(names)):
            if not any(token in name.lower() for token in (
                "depth", "mutation", "action", "budget", "legal",
                "terminal", "expanded", "visit", "value", "prior"
            )):
                continue
            try:
                value = getattr(node, name)
            except Exception:
                continue
            if callable(value):
                continue
            output[name] = safe_json(value)
        return output

    node_diag = selected_node_relevant_fields(leaf1)

    root_rows.append({
        "root_id": root_id,
        "selected_node_id": leaf_id,
        "selected_repeat_node_id": leaf_id2,
        "selected_repeat_stable": leaf_id == leaf_id2,
        "selected_expanded": expanded(leaf1),
        "selected_child_count": len(children_items(leaf1)),
        "selected_candidate_eligible_under_empty_ledger": candidate_eligible,
        "selected_node_id_in_ledger": ledger_node,
        "selected_sequence": seq(leaf1),
        "selected_visits": visits(leaf1),
        "selected_value_sum": value_sum(leaf1),
        "selected_q_value": qvalue(leaf1),
        "selected_prior": prior(leaf1),
        "selected_path_node_ids": [nid(x) for x in path1],
        "parent_node_id": None if parent is None else nid(parent),
        "parent_visits": None if parent is None else visits(parent),
        "parent_value_sum": None if parent is None else value_sum(parent),
        "alternative_sibling_count": alternative_sibling_count,
        "candidate_sibling_count": candidate_sibling_count,
        "siblings": siblings,
        "empty_ledger_candidates_for_root": candidate_by_root[root_id],
        "task_terminal_budget_fields": task_diag,
        "selected_node_relevant_fields": node_diag,
    })

# Source audit for actual support surface.
tree_type = type(next(iter(trees.values())))
node_type = type(next(iter(next(iter(trees.values())).nodes.values())))
tree_methods = {}
for name in sorted(dir(tree_type)):
    if not any(token in name.lower() for token in (
        "select", "expand", "child", "legal", "terminal", "backup"
    )):
        continue
    obj = getattr(tree_type, name)
    if callable(obj):
        try:
            tree_methods[name] = inspect.getsource(obj)
        except (OSError, TypeError):
            tree_methods[name] = "<source unavailable>"

try:
    node_source = inspect.getsource(node_type)
except (OSError, TypeError):
    node_source = "<source unavailable>"
try:
    execute_source = inspect.getsource(rsw.execute_resumable_search_wave)
except (OSError, TypeError):
    execute_source = "<source unavailable>"
try:
    selector_source = inspect.getsource(selector)
except (OSError, TypeError):
    selector_source = "<source unavailable>"
fallback = getattr(rsw, "_fallback_value", None)
if callable(fallback):
    try:
        fallback_source = inspect.getsource(fallback)
    except (OSError, TypeError):
        fallback_source = "<source unavailable>"
else:
    fallback_source = ""

candidate_helpers = {}
for name in sorted(dir(rsw)):
    if "candidate" in name.lower() or "terminal" in name.lower():
        obj = getattr(rsw, name)
        if callable(obj):
            try:
                candidate_helpers[name] = inspect.getsource(obj)
            except (OSError, TypeError):
                candidate_helpers[name] = "<source unavailable>"

source_blob = "\n".join(tree_methods.values()) + "\n" + node_source
explicit_exhaustion_support = any(
    token in source_blob.lower()
    for token in (
        "exhausted", "is_exhausted", "closed", "disabled",
        "blocked_node", "excluded_node", "terminal_consumed"
    )
)
select_accepts_exclusion = any(
    token in tree_methods.get("select_leaf", "").lower()
    for token in ("exclude", "blocked", "ledger", "exhaust")
)
fallback_on_expanded_childless = (
    "leaf.expanded and not leaf.children" in execute_source
)

# Classification.
all_selected_childless = all(
    x["selected_expanded"] and x["selected_child_count"] == 0 for x in root_rows
)
all_selection_stable = all(x["selected_repeat_stable"] for x in root_rows)

if (
    all_selected_childless
    and all_selection_stable
    and selected_candidate_eligible_count == 0
    and selected_noncandidate_childless_count == 10
    and not explicit_exhaustion_support
    and fallback_on_expanded_childless
):
    classification = "CONFIRMED_NONCANDIDATE_CHILDLESS_DEAD_END_RESELECTION"
    next_action = "DESIGN_EXHAUSTED_NODE_SELECTION_MASK_WITH_LEDGER_AWARE_TERMINAL_CLOSURE"
elif (
    all_selected_childless
    and selected_candidate_eligible_count > 0
    and selected_noncandidate_childless_count > 0
):
    classification = "MIXED_TERMINAL_AND_NONCANDIDATE_CHILDLESS_RESELECTION"
    next_action = "DESIGN_UNIFIED_TERMINAL_AND_DEAD_END_EXHAUSTION_MASK"
elif all_selected_childless and selected_candidate_eligible_count == 10:
    classification = "TERMINAL_CANDIDATE_LEAF_RESELECTION"
    next_action = "DESIGN_LEDGER_AWARE_TERMINAL_CLOSURE"
else:
    classification = "SELECTION_STALL_MECHANISM_REQUIRES_PER_ROOT_REVIEW"
    next_action = "STOP_AND_REVIEW_R5_ROOT_DIAGNOSTICS"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "slot_safe_node_introspection": True,
    "guarded_source_introspection": True,
    "wave2_sha256": wave2_p.stem,
    "continuation_sha256": continuation_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "root_count": 10,
    "real_ledger_candidate_count": len(real_candidates),
    "empty_ledger_candidate_count": len(empty_candidates),
    "selected_candidate_eligible_count":
        selected_candidate_eligible_count,
    "selected_node_id_in_ledger_count":
        selected_ledger_node_count,
    "selected_noncandidate_childless_count":
        selected_noncandidate_childless_count,
    "roots_with_alternative_siblings":
        roots_with_alternative_siblings,
    "roots_with_candidate_sibling":
        roots_with_candidate_sibling,
    "all_selected_expanded_childless": all_selected_childless,
    "all_select_leaf_repeat_stable": all_selection_stable,
    "explicit_exhaustion_support_present":
        explicit_exhaustion_support,
    "select_leaf_accepts_exclusion_state":
        select_accepts_exclusion,
    "expanded_childless_fallback_present":
        fallback_on_expanded_childless,
    "classification": classification,
    "next_action": next_action,
    "root_rows": root_rows,
    "empty_ledger_candidate_rows": [
        {str(k): safe_json(v) for k, v in c.items()} for c in empty_candidates
    ],
    "tree_method_sources": tree_methods,
    "search_node_source": node_source,
    "execute_wave_source": execute_source,
    "candidate_selector_source": selector_source,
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

print("F28_R5_AUDIT=PASS")
print("REAL_LEDGER_CANDIDATE_COUNT=", len(real_candidates))
print("EMPTY_LEDGER_CANDIDATE_COUNT=", len(empty_candidates))
print(
    "SELECTED_CANDIDATE_ELIGIBLE_COUNT=",
    selected_candidate_eligible_count,
)
print(
    "SELECTED_NODE_ID_IN_LEDGER_COUNT=",
    selected_ledger_node_count,
)
print(
    "SELECTED_NONCANDIDATE_CHILDLESS_COUNT=",
    selected_noncandidate_childless_count,
)
print(
    "ROOTS_WITH_ALTERNATIVE_SIBLINGS=",
    roots_with_alternative_siblings,
)
print(
    "ROOTS_WITH_CANDIDATE_SIBLING=",
    roots_with_candidate_sibling,
)
print(
    "EXPLICIT_EXHAUSTION_SUPPORT_PRESENT=",
    explicit_exhaustion_support,
)
print(
    "SELECT_LEAF_ACCEPTS_EXCLUSION_STATE=",
    select_accepts_exclusion,
)
print(
    "EXPANDED_CHILDLESS_FALLBACK_PRESENT=",
    fallback_on_expanded_childless,
)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R5_R1_R1_STATUS=FAIL"
            echo "REASON=CHILDLESS_DEAD_END_AUDIT_RUNTIME_FAILED"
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

    local classification next_action real_count empty_count selected_candidate
    local selected_ledger selected_dead roots_siblings roots_candidate_sibling
    local exhaustion exclusion fallback

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    real_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["real_ledger_candidate_count"])' "$report")"
    empty_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["empty_ledger_candidate_count"])' "$report")"
    selected_candidate="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["selected_candidate_eligible_count"])' "$report")"
    selected_ledger="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["selected_node_id_in_ledger_count"])' "$report")"
    selected_dead="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["selected_noncandidate_childless_count"])' "$report")"
    roots_siblings="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_alternative_siblings"])' "$report")"
    roots_candidate_sibling="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_candidate_sibling"])' "$report")"
    exhaustion="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["explicit_exhaustion_support_present"]).lower())' "$report")"
    exclusion="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["select_leaf_accepts_exclusion_state"]).lower())' "$report")"
    fallback="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expanded_childless_fallback_present"]).lower())' "$report")"

    {
        echo "STAGE_120F28_R5_R1_R1_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SLOT_SAFE_NODE_INTROSPECTION=true"
        echo "GUARDED_SOURCE_INTROSPECTION=true"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "REAL_LEDGER_CANDIDATE_COUNT=$real_count"
        echo "EMPTY_LEDGER_CANDIDATE_COUNT=$empty_count"
        echo "SELECTED_CANDIDATE_ELIGIBLE_COUNT=$selected_candidate"
        echo "SELECTED_NODE_ID_IN_LEDGER_COUNT=$selected_ledger"
        echo "SELECTED_NONCANDIDATE_CHILDLESS_COUNT=$selected_dead"
        echo "ROOTS_WITH_ALTERNATIVE_SIBLINGS=$roots_siblings"
        echo "ROOTS_WITH_CANDIDATE_SIBLING=$roots_candidate_sibling"
        echo "EXPLICIT_EXHAUSTION_SUPPORT_PRESENT=$exhaustion"
        echo "SELECT_LEAF_ACCEPTS_EXCLUSION_STATE=$exclusion"
        echo "EXPANDED_CHILDLESS_FALLBACK_PRESENT=$fallback"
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
