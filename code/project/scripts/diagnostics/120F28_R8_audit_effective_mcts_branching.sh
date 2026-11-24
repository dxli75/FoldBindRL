#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R8
# Read-only audit of effective MCTS branching / expansion mechanics.
#
# Goal:
#   Explain why all observed internal MCTS nodes have only one child despite a
#   nominal maximum_branching > 1, and determine whether the bottleneck is:
#     A) one-shot/single-child tree expansion semantics;
#     B) legal-action / packing-proposal collapse before expand();
#     C) wave scheduler calling expand() with only one proposal at a time;
#     D) another implementation mismatch.
#
# This stage does NOT run GPU inference, mutate/write project cache artifacts,
# reset the candidate ledger, evaluate terminals, apply native backups, replay,
# train, promote, or modify src/foldbindrl.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R8_audit_effective_mcts_branching.sh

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

    local r7_report="$log_root/120F28_R7_post_saturation_root_portfolio_capacity.json"

    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local resumable_wave="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    local ondemand_packing="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local packing_snapshot="$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

    local log="$log_root/120F28_R8_effective_mcts_branching.log"
    local report="$log_root/120F28_R8_effective_mcts_branching.json"
    local summary="$log_root/120F28_R8_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor" "$r7_report" \
        "$packing_executor" "$resumable_wave" "$ondemand_packing" "$packing_snapshot"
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
            echo "STAGE_120F28_R8_STATUS=FAIL"
            echo "REASON=BRANCHING_AUDIT_PREREQUISITE_DIFFERS"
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
        "$scaffold_root" "$receptor" "$checkpoint_sha" "$r7_report" \
        "$packing_executor" "$resumable_wave" "$ondemand_packing" \
        "$packing_snapshot" "$report" >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import inspect
import json
import re
import sys
from collections import Counter
from pathlib import Path

import foldbindrl.mcts.on_demand_rotamer_packing as odp
import foldbindrl.mcts.packing_puct_executor as ppe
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
    scaffold_root_s, receptor_s, checkpoint_sha, r7_report_s,
    packing_executor_s, resumable_wave_s, ondemand_packing_s,
    packing_snapshot_s, report_s,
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
r7_report_p = Path(r7_report_s)
packing_executor_p = Path(packing_executor_s)
resumable_wave_p = Path(resumable_wave_s)
ondemand_packing_p = Path(ondemand_packing_s)
packing_snapshot_p = Path(packing_snapshot_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def safe_source(obj):
    try:
        return inspect.getsource(obj)
    except (OSError, TypeError):
        return "<source unavailable>"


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


wave2 = load(wave2_p)
continuation = load(continuation_p)
f27 = load(f27_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
ledger_doc = load(ledger_p)
roots = load(roots_p)
verified = load(verified_p)
r7 = load(r7_report_p)

if wave2.get("wave_index") != 2 \
        or int(wave2.get("fresh_terminal_request_count", -1)) != 0:
    raise SystemExit("F28_R8_WAVE2_RESULT_DIFFERS")
if continuation.get("wave_index") != 2 \
        or continuation.get("source_native_backup_commit_sha256") != f27_p.stem:
    raise SystemExit("F28_R8_CONTINUATION_LINEAGE_DIFFERS")
if wave2.get("search_workplan_sha256") != workplan_p.stem \
        or wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R8_WAVE2_AUTHORITY_DIFFERS")
if wave2.get("terminal_candidate_ledger_artifact_sha256") != ledger_p.stem:
    raise SystemExit("F28_R8_LEDGER_BINDING_DIFFERS")
if r7.get("classification") != "UNUSED_ROOT_CAPACITY_AND_RETIREMENT_SUPPORT_PRESENT":
    raise SystemExit("F28_R8_R7_CLASSIFICATION_DIFFERS")

# ----------------------------------------------------------------------
# 1. Identify actual runtime tree and core method sources.
# ----------------------------------------------------------------------
tree_classes = []
for name, obj in vars(ppe).items():
    if inspect.isclass(obj) and hasattr(obj, "select_leaf") and hasattr(obj, "expand"):
        tree_classes.append((name, obj))
if not tree_classes:
    raise SystemExit("F28_R8_PACKING_PUCT_TREE_CLASS_NOT_FOUND")
tree_class_name, tree_type = tree_classes[0]

select_leaf_obj = getattr(tree_type, "select_leaf")
expand_obj = getattr(tree_type, "expand")
backup_obj = getattr(tree_type, "backup", None)

select_leaf_source = safe_source(select_leaf_obj)
expand_source = safe_source(expand_obj)
backup_source = safe_source(backup_obj) if backup_obj is not None else ""
execute_source = safe_source(rsw.execute_resumable_search_wave)

try:
    tree_init_signature = str(inspect.signature(tree_type))
except Exception:
    tree_init_signature = "<unavailable>"
try:
    select_leaf_signature = str(inspect.signature(select_leaf_obj))
except Exception:
    select_leaf_signature = "<unavailable>"
try:
    expand_signature = str(inspect.signature(expand_obj))
except Exception:
    expand_signature = "<unavailable>"

# ----------------------------------------------------------------------
# 2. AST-level expansion semantics.
# ----------------------------------------------------------------------
def parse_function_source(source):
    if source == "<source unavailable>":
        return None
    # inspect.getsource(method) is indented inside its class.
    import textwrap
    try:
        return ast.parse(textwrap.dedent(source))
    except Exception:
        return None


expand_ast = parse_function_source(expand_source)
execute_ast = parse_function_source(execute_source)

expand_for_loop_count = 0
expand_while_loop_count = 0
expand_children_write_count = 0
expand_returns_after_child_write = False
expand_references_maximum_branching = "maximum_branching" in expand_source
expand_references_maximum_on_demand = (
    "maximum_on_demand" in expand_source
    or "proposal" in expand_source.lower()
)
expand_sets_expanded = bool(re.search(r"\.expanded\s*=\s*True", expand_source))
expand_has_already_expanded_guard = (
    "expanded" in expand_source
    and any(token in expand_source for token in (
        "if node.expanded", "if leaf.expanded", "if parent.expanded",
    ))
)

if expand_ast is not None:
    expand_for_loop_count = sum(
        isinstance(n, ast.For) for n in ast.walk(expand_ast)
    )
    expand_while_loop_count = sum(
        isinstance(n, ast.While) for n in ast.walk(expand_ast)
    )
    # Any assignment/subscript write containing "children".
    for n in ast.walk(expand_ast):
        if isinstance(n, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
            text = ast.unparse(n) if hasattr(ast, "unparse") else ""
            if "children" in text:
                expand_children_write_count += 1

# Heuristic: direct single Action input is a strong signal that scheduler supplies
# one action per expand call rather than a ranked proposal set.
expand_parameter_names = []
if expand_ast is not None:
    fns = [n for n in ast.walk(expand_ast) if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]
    if fns:
        expand_parameter_names = [a.arg for a in fns[0].args.args]

expand_accepts_policy_distribution = any(
    token in name.lower()
    for name in expand_parameter_names
    for token in ("policy", "logit", "prob", "distribution", "actions", "proposals")
)
expand_accepts_single_action = (
    "action" in expand_parameter_names and "actions" not in expand_parameter_names
)

# ----------------------------------------------------------------------
# 3. Wave scheduler call-site analysis.
# ----------------------------------------------------------------------
execute_calls_expand = ".expand(" in execute_source
execute_calls_select_leaf = ".select_leaf(" in execute_source
execute_expanded_childless_fallback = (
    "leaf.expanded and not leaf.children" in execute_source
)

expand_call_excerpts = []
for i, line in enumerate(execute_source.splitlines()):
    if ".expand(" in line:
        left = max(0, i - 5)
        right = min(len(execute_source.splitlines()), i + 12)
        expand_call_excerpts.append(
            "\n".join(execute_source.splitlines()[left:right])
        )

# Search for ranking/top-k/proposal mechanics in wave and executor.
ranking_tokens = {
    "topk": "topk" in execute_source.lower() or "top_k" in execute_source.lower(),
    "argsort": "argsort" in execute_source.lower(),
    "maximum_branching": "maximum_branching" in execute_source,
    "maximum_on_demand_proposals":
        "maximum_on_demand_proposals" in execute_source,
    "policy_distribution": "policy" in execute_source.lower(),
    "packing_provider": "packing_provider" in execute_source,
}

# ----------------------------------------------------------------------
# 4. Restore current trees and verify effective branching numerically.
# ----------------------------------------------------------------------
primary_tasks = {str(x["root_id"]): x for x in workplan["tasks"]}
historical_tasks = {str(x["root_id"]): x for x in historical_workplan["tasks"]}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
task_by_root = dict(primary_tasks)
for root_id in historical_ids:
    task_by_root[root_id] = historical_tasks[root_id]

root_by_id = {str(x["root_id"]): x for x in roots["roots"]}
verified_by_id = {
    str(x["context_id"]): x for x in verified["contexts"]
}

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
if set(snapshot_records) != set(task_by_root):
    raise SystemExit("F28_R8_SNAPSHOT_TASK_INVENTORY_DIFFERS")

topology_rows = []
all_child_counts = []
tree_runtime_attributes = {}
for root_id in sorted(snapshot_records):
    task = task_by_root[root_id]
    cid = str(task["context_id"])
    doc = load(Path(str(snapshot_records[root_id]["cache_path"])))
    tree = restore_tree(
        doc,
        task=task,
        root_record=root_by_id[root_id],
        verified_context=verified_by_id[cid],
        expected_search_workplan_sha256=workplan_p.stem,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=provider,
        static_geometry=resolver.resolve(cid),
    )

    child_hist = Counter()
    internal_rows = []
    for node in tree.nodes.values():
        cc = len(children(node))
        child_hist[cc] += 1
        all_child_counts.append(cc)
        if cc > 0:
            internal_rows.append({
                "node_id": node_id(node),
                "child_count": cc,
                "expanded": bool(getattr(node, "expanded", False)),
                "visits": int(getattr(node, "visits", 0)),
            })
    topology_rows.append({
        "root_id": root_id,
        "node_count": len(tree.nodes),
        "root_visits": int(tree.root.visits),
        "child_count_histogram": {
            str(k): v for k, v in sorted(child_hist.items())
        },
        "internal_nodes": internal_rows,
    })

    if not tree_runtime_attributes:
        for name in (
            "maximum_branching",
            "maximum_on_demand_proposals",
            "exploration_constant",
            "c_puct",
        ):
            if hasattr(tree, name):
                value = getattr(tree, name)
                if isinstance(value, (str, int, float, bool)) or value is None:
                    tree_runtime_attributes[name] = value

maximum_child_count_observed = max(all_child_counts) if all_child_counts else 0
internal_node_count = sum(
    1 for row in topology_rows for n in row["internal_nodes"]
)
internal_child_count_one = sum(
    n["child_count"] == 1
    for row in topology_rows for n in row["internal_nodes"]
)

# ----------------------------------------------------------------------
# 5. Inspect action/legal/proposal-related source surfaces.
# ----------------------------------------------------------------------
packing_executor_source = packing_executor_p.read_text(encoding="utf-8")
resumable_wave_source = resumable_wave_p.read_text(encoding="utf-8")
ondemand_source = ondemand_packing_p.read_text(encoding="utf-8")
packing_snapshot_source = packing_snapshot_p.read_text(encoding="utf-8")

def definitions_with_tokens(source, tokens):
    tree = ast.parse(source)
    rows = []
    lines = source.splitlines()
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            continue
        name = node.name
        body_text = "\n".join(lines[node.lineno - 1:getattr(node, "end_lineno", node.lineno)])
        if any(token in name.lower() or token in body_text.lower() for token in tokens):
            rows.append({
                "name": name,
                "kind": type(node).__name__,
                "lineno": node.lineno,
                "end_lineno": getattr(node, "end_lineno", node.lineno),
                "source": body_text,
            })
    # Deduplicate nested/overlapping names by (name, line).
    unique = {}
    for row in rows:
        unique[(row["name"], row["lineno"])] = row
    return list(sorted(unique.values(), key=lambda x: x["lineno"]))

action_related_definitions = {
    "packing_puct_executor": definitions_with_tokens(
        packing_executor_source,
        ("expand", "action", "legal", "branch", "proposal", "policy"),
    ),
    "resumable_search_wave": definitions_with_tokens(
        resumable_wave_source,
        ("expand", "action", "legal", "branch", "proposal", "policy", "candidate"),
    ),
    "on_demand_rotamer_packing": definitions_with_tokens(
        ondemand_source,
        ("action", "proposal", "candidate", "legal", "packing"),
    ),
}

# ----------------------------------------------------------------------
# 6. Classification.
# ----------------------------------------------------------------------
single_child_topology_confirmed = (
    internal_node_count > 0
    and internal_child_count_one == internal_node_count
    and maximum_child_count_observed == 1
)

# Strong one-shot signature:
# - expand accepts a single action
# - no loop in expand
# - expanded is set true
# - scheduler invokes expand
one_shot_expand_signature = (
    expand_accepts_single_action
    and expand_for_loop_count == 0
    and expand_while_loop_count == 0
    and expand_sets_expanded
    and execute_calls_expand
)

# Multi-proposal expand signature:
multi_proposal_expand_signature = (
    expand_accepts_policy_distribution
    or expand_for_loop_count > 0
    or expand_references_maximum_branching
)

if single_child_topology_confirmed and one_shot_expand_signature:
    classification = "ONE_SHOT_SINGLE_CHILD_EXPANSION_CONFIRMED"
    next_action = "DESIGN_PROGRESSIVE_MULTI_CHILD_PUCT_EXPANSION"
elif single_child_topology_confirmed and multi_proposal_expand_signature:
    classification = "MULTI_CHILD_EXPAND_CODE_PRESENT_BUT_EFFECTIVE_ACTIONS_COLLAPSE_TO_ONE"
    next_action = "AUDIT_LEGAL_ACTION_AND_PACKING_PROPOSAL_COUNTS_PER_NODE"
elif single_child_topology_confirmed and not expand_references_maximum_branching:
    classification = "MAXIMUM_BRANCHING_NOT_ENFORCED_AT_EXPAND_BOUNDARY"
    next_action = "REPAIR_EXPAND_CONTRACT_TO_CONSUME_RANKED_LEGAL_ACTIONS"
else:
    classification = "BRANCHING_BOTTLENECK_REQUIRES_SOURCE_LEVEL_REVIEW"
    next_action = "REVIEW_R8_EXPAND_AND_WAVE_CALL_EXCERPTS"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "wave2_sha256": wave2_p.stem,
    "continuation_sha256": continuation_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "r7_classification": r7["classification"],
    "tree_class_name": tree_class_name,
    "tree_init_signature": tree_init_signature,
    "select_leaf_signature": select_leaf_signature,
    "expand_signature": expand_signature,
    "expand_parameter_names": expand_parameter_names,
    "expand_for_loop_count": expand_for_loop_count,
    "expand_while_loop_count": expand_while_loop_count,
    "expand_children_write_count": expand_children_write_count,
    "expand_references_maximum_branching":
        expand_references_maximum_branching,
    "expand_references_maximum_on_demand":
        expand_references_maximum_on_demand,
    "expand_sets_expanded": expand_sets_expanded,
    "expand_has_already_expanded_guard":
        expand_has_already_expanded_guard,
    "expand_accepts_single_action": expand_accepts_single_action,
    "expand_accepts_policy_distribution":
        expand_accepts_policy_distribution,
    "execute_calls_select_leaf": execute_calls_select_leaf,
    "execute_calls_expand": execute_calls_expand,
    "execute_expanded_childless_fallback":
        execute_expanded_childless_fallback,
    "wave_ranking_tokens": ranking_tokens,
    "tree_runtime_attributes": tree_runtime_attributes,
    "internal_node_count": internal_node_count,
    "internal_child_count_one": internal_child_count_one,
    "maximum_child_count_observed": maximum_child_count_observed,
    "single_child_topology_confirmed": single_child_topology_confirmed,
    "one_shot_expand_signature": one_shot_expand_signature,
    "multi_proposal_expand_signature": multi_proposal_expand_signature,
    "classification": classification,
    "next_action": next_action,
    "topology_rows": topology_rows,
    "expand_call_excerpts": expand_call_excerpts,
    "select_leaf_source": select_leaf_source,
    "expand_source": expand_source,
    "backup_source": backup_source,
    "execute_resumable_search_wave_source": execute_source,
    "action_related_definitions": action_related_definitions,
    "production_source_sha256": {
        "packing_puct_executor": __import__("hashlib").sha256(
            packing_executor_p.read_bytes()
        ).hexdigest(),
        "resumable_search_wave": __import__("hashlib").sha256(
            resumable_wave_p.read_bytes()
        ).hexdigest(),
        "on_demand_rotamer_packing": __import__("hashlib").sha256(
            ondemand_packing_p.read_bytes()
        ).hexdigest(),
        "packing_puct_tree_snapshot": __import__("hashlib").sha256(
            packing_snapshot_p.read_bytes()
        ).hexdigest(),
    },
    "production_source_paths": {
        "packing_puct_executor": str(packing_executor_p.resolve()),
        "resumable_search_wave": str(resumable_wave_p.resolve()),
        "on_demand_rotamer_packing": str(ondemand_packing_p.resolve()),
        "packing_puct_tree_snapshot": str(packing_snapshot_p.resolve()),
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

print("F28_R8_AUDIT=PASS")
print("TREE_CLASS_NAME=", tree_class_name)
print("TREE_INIT_SIGNATURE=", tree_init_signature)
print("EXPAND_SIGNATURE=", expand_signature)
print("EXPAND_PARAMETER_NAMES=", ",".join(expand_parameter_names))
print("EXPAND_FOR_LOOP_COUNT=", expand_for_loop_count)
print("EXPAND_WHILE_LOOP_COUNT=", expand_while_loop_count)
print("EXPAND_CHILDREN_WRITE_COUNT=", expand_children_write_count)
print("EXPAND_REFERENCES_MAXIMUM_BRANCHING=", expand_references_maximum_branching)
print("EXPAND_REFERENCES_MAXIMUM_ON_DEMAND=", expand_references_maximum_on_demand)
print("EXPAND_SETS_EXPANDED=", expand_sets_expanded)
print("EXPAND_ACCEPTS_SINGLE_ACTION=", expand_accepts_single_action)
print("EXPAND_ACCEPTS_POLICY_DISTRIBUTION=", expand_accepts_policy_distribution)
print("INTERNAL_NODE_COUNT=", internal_node_count)
print("INTERNAL_CHILD_COUNT_ONE=", internal_child_count_one)
print("MAXIMUM_CHILD_COUNT_OBSERVED=", maximum_child_count_observed)
for key, value in sorted(tree_runtime_attributes.items()):
    print("TREE_RUNTIME_" + key.upper() + "=", value)
print("ONE_SHOT_EXPAND_SIGNATURE=", one_shot_expand_signature)
print("MULTI_PROPOSAL_EXPAND_SIGNATURE=", multi_proposal_expand_signature)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R8_STATUS=FAIL"
            echo "REASON=EFFECTIVE_BRANCHING_AUDIT_FAILED"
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

    local classification next_action tree_class expand_sig expand_params
    local loops while_loops writes ref_branch ref_ondemand sets_expanded
    local single_action policy_dist internal child_one max_child one_shot multi_proposal

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    tree_class="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["tree_class_name"])' "$report")"
    expand_sig="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["expand_signature"])' "$report")"
    expand_params="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(",".join(d["expand_parameter_names"]))' "$report")"
    loops="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["expand_for_loop_count"])' "$report")"
    while_loops="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["expand_while_loop_count"])' "$report")"
    writes="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["expand_children_write_count"])' "$report")"
    ref_branch="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_references_maximum_branching"]).lower())' "$report")"
    ref_ondemand="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_references_maximum_on_demand"]).lower())' "$report")"
    sets_expanded="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_sets_expanded"]).lower())' "$report")"
    single_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_accepts_single_action"]).lower())' "$report")"
    policy_dist="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_accepts_policy_distribution"]).lower())' "$report")"
    internal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["internal_node_count"])' "$report")"
    child_one="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["internal_child_count_one"])' "$report")"
    max_child="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["maximum_child_count_observed"])' "$report")"
    one_shot="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["one_shot_expand_signature"]).lower())' "$report")"
    multi_proposal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["multi_proposal_expand_signature"]).lower())' "$report")"

    {
        echo "STAGE_120F28_R8_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "TREE_CLASS_NAME=$tree_class"
        echo "EXPAND_SIGNATURE=$expand_sig"
        echo "EXPAND_PARAMETER_NAMES=$expand_params"
        echo "EXPAND_FOR_LOOP_COUNT=$loops"
        echo "EXPAND_WHILE_LOOP_COUNT=$while_loops"
        echo "EXPAND_CHILDREN_WRITE_COUNT=$writes"
        echo "EXPAND_REFERENCES_MAXIMUM_BRANCHING=$ref_branch"
        echo "EXPAND_REFERENCES_MAXIMUM_ON_DEMAND=$ref_ondemand"
        echo "EXPAND_SETS_EXPANDED=$sets_expanded"
        echo "EXPAND_ACCEPTS_SINGLE_ACTION=$single_action"
        echo "EXPAND_ACCEPTS_POLICY_DISTRIBUTION=$policy_dist"
        echo "INTERNAL_NODE_COUNT=$internal"
        echo "INTERNAL_CHILD_COUNT_ONE=$child_one"
        echo "MAXIMUM_CHILD_COUNT_OBSERVED=$max_child"
        echo "ONE_SHOT_EXPAND_SIGNATURE=$one_shot"
        echo "MULTI_PROPOSAL_EXPAND_SIGNATURE=$multi_proposal"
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
