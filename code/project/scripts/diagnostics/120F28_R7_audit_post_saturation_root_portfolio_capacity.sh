#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R7
# Read-only audit of post-saturation root-portfolio expansion capacity.
#
# Scientific question:
#   All 10 active roots are recursively exhausted. Before changing branching
#   semantics, determine whether the existing packing-bound root pool contains
#   enough unused, diverse roots to continue the SAME frozen-checkpoint MCTS run
#   with fresh roots while preserving:
#     - the existing 10 exhausted tree snapshots,
#     - all 7 native terminal backups,
#     - the persistent terminal-candidate ledger,
#     - the current checkpoint and reward contracts.
#
# This stage does NOT run GPU inference, mutate MCTS trees, reset the ledger,
# evaluate terminals, apply native backups, replay, train, or promote.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R7_audit_post_saturation_root_portfolio_capacity.sh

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

    local r6_report="$log_root/120F28_R6_recursive_exhaustion_mask_feasibility.json"
    local module_expanded_workplan="$project/src/foldbindrl/mcts/expanded_interleaved_root_workplan.py"
    local module_expanded_wave="$project/src/foldbindrl/mcts/expanded_interleaved_wave.py"
    local runner_expanded="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local builder_expanded="$project/scripts/data/build_expanded_interleaved_root_workplan.py"

    local log="$log_root/120F28_R7_post_saturation_root_portfolio_capacity.log"
    local report="$log_root/120F28_R7_post_saturation_root_portfolio_capacity.json"
    local summary="$log_root/120F28_R7_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$field" "$rotamer" "$geometry" \
        "$scaffold_root" "$receptor" "$r6_report" \
        "$module_expanded_workplan" "$module_expanded_wave" \
        "$runner_expanded" "$builder_expanded"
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
            echo "STAGE_120F28_R7_STATUS=FAIL"
            echo "REASON=ROOT_PORTFOLIO_CAPACITY_AUDIT_PREREQUISITE_DIFFERS"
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
        "$scaffold_root" "$receptor" "$checkpoint_sha" "$r6_report" \
        "$module_expanded_workplan" "$module_expanded_wave" \
        "$runner_expanded" "$builder_expanded" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import inspect
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

import foldbindrl.mcts.expanded_interleaved_root_workplan as erw
import foldbindrl.mcts.expanded_interleaved_wave as eiw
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
    scaffold_root_s, receptor_s, checkpoint_sha, r6_report_s,
    module_expanded_workplan_s, module_expanded_wave_s,
    runner_expanded_s, builder_expanded_s, report_s,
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
r6_report_p = Path(r6_report_s)
module_expanded_workplan_p = Path(module_expanded_workplan_s)
module_expanded_wave_p = Path(module_expanded_wave_s)
runner_expanded_p = Path(runner_expanded_s)
builder_expanded_p = Path(builder_expanded_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def safe_source(obj):
    try:
        return inspect.getsource(obj)
    except (OSError, TypeError):
        return "<source unavailable>"


def first_value(mapping, names):
    for name in names:
        value = mapping.get(name)
        if value not in (None, ""):
            return value
    return None


wave2 = load(wave2_p)
continuation = load(continuation_p)
f27 = load(f27_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
ledger_doc = load(ledger_p)
roots = load(roots_p)
verified = load(verified_p)
r6 = load(r6_report_p)

if wave2.get("wave_index") != 2 \
        or int(wave2.get("fresh_terminal_request_count", -1)) != 0:
    raise SystemExit("F28_R7_WAVE2_RESULT_DIFFERS")
if continuation.get("wave_index") != 2 \
        or continuation.get("source_native_backup_commit_sha256") != f27_p.stem:
    raise SystemExit("F28_R7_CONTINUATION_LINEAGE_DIFFERS")
if wave2.get("search_workplan_sha256") != workplan_p.stem \
        or wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R7_WAVE2_AUTHORITY_DIFFERS")
if wave2.get("terminal_candidate_ledger_artifact_sha256") != ledger_p.stem:
    raise SystemExit("F28_R7_LEDGER_BINDING_DIFFERS")
if r6.get("classification") != "ALL_ROOTS_RECURSIVELY_EXHAUSTED_UNDER_DERIVED_MASK" \
        or int(r6.get("recursively_exhausted_root_count", -1)) != 10:
    raise SystemExit("F28_R7_R6_SATURATION_CLASSIFICATION_DIFFERS")

root_rows = roots.get("roots")
if not isinstance(root_rows, list) or not root_rows:
    raise SystemExit("F28_R7_PACKING_ROOT_INVENTORY_ABSENT")

# Current active task authority = 8 expanded + 2 historical.
primary_tasks = {str(x["root_id"]): x for x in workplan["tasks"]}
historical_tasks_all = {
    str(x["root_id"]): x for x in historical_workplan["tasks"]
}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
current_tasks = dict(primary_tasks)
for root_id in historical_ids:
    current_tasks[root_id] = historical_tasks_all[root_id]

all_root_by_id = {str(x["root_id"]): x for x in root_rows}
if not set(current_tasks) <= set(all_root_by_id):
    raise SystemExit("F28_R7_CURRENT_TASK_ROOTS_NOT_IN_PACKING_POOL")

current_root_ids = set(current_tasks)
all_root_ids = set(all_root_by_id)
unused_root_ids = sorted(all_root_ids - current_root_ids)

# Extract stable semantic labels without assuming one exact historical schema.
def context_id(record):
    return str(first_value(
        record,
        ("context_id", "verified_context_id", "scaffold_pose_context_id"),
    ) or "")


def scaffold_id(record):
    direct = first_value(
        record,
        ("scaffold_id", "scaffold_name", "scaffold_key"),
    )
    if direct is not None:
        return str(direct)
    cid = context_id(record)
    # Map through verified context when root record only carries context ID.
    ctx = verified_by_id.get(cid, {})
    return str(first_value(
        ctx,
        ("scaffold_id", "scaffold_name", "scaffold_key"),
    ) or "")


verified_by_id = {
    str(x["context_id"]): x for x in verified.get("contexts", [])
}

current_contexts = {
    context_id(current_tasks[rid]) or context_id(all_root_by_id[rid])
    for rid in current_root_ids
}
current_contexts.discard("")
unused_contexts = {
    context_id(all_root_by_id[rid]) for rid in unused_root_ids
}
unused_contexts.discard("")

current_scaffolds = {
    scaffold_id(all_root_by_id[rid]) for rid in current_root_ids
}
current_scaffolds.discard("")
unused_scaffolds = {
    scaffold_id(all_root_by_id[rid]) for rid in unused_root_ids
}
unused_scaffolds.discard("")

unused_new_context_root_ids = [
    rid for rid in unused_root_ids
    if context_id(all_root_by_id[rid]) not in current_contexts
]
unused_new_scaffold_root_ids = [
    rid for rid in unused_root_ids
    if scaffold_id(all_root_by_id[rid]) not in current_scaffolds
]

unused_by_context = Counter(
    context_id(all_root_by_id[rid]) for rid in unused_root_ids
)
unused_by_scaffold = Counter(
    scaffold_id(all_root_by_id[rid]) for rid in unused_root_ids
)

# Sequence/root-state diversity.
def parent_sequence(record):
    return str(first_value(
        record,
        ("parent_sequence", "sequence", "root_sequence", "binder_sequence"),
    ) or "")


current_parent_sequences = {
    parent_sequence(all_root_by_id[rid]) for rid in current_root_ids
}
current_parent_sequences.discard("")
unused_parent_sequences = {
    parent_sequence(all_root_by_id[rid]) for rid in unused_root_ids
}
unused_parent_sequences.discard("")
unused_novel_parent_sequence_root_ids = [
    rid for rid in unused_root_ids
    if parent_sequence(all_root_by_id[rid]) not in current_parent_sequences
]

# Restore current exhausted trees only to audit actual branching pressure.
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
if set(snapshot_records) != current_root_ids:
    raise SystemExit("F28_R7_WAVE2_CURRENT_ROOT_INVENTORY_DIFFERS")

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


tree_topology = []
internal_node_count = 0
internal_at_or_above_four = 0
internal_below_four = 0
max_child_count_observed = 0
total_node_count = 0

for root_id in sorted(current_root_ids):
    rec = snapshot_records[root_id]
    doc = load(Path(str(rec["cache_path"])))
    task = current_tasks[root_id]
    cid = str(task["context_id"])
    tree = restore_tree(
        doc,
        task=task,
        root_record=all_root_by_id[root_id],
        verified_context=verified_by_id[cid],
        expected_search_workplan_sha256=workplan_p.stem,
        expected_checkpoint_sha256=checkpoint_sha,
        packing_provider=provider,
        static_geometry=resolver.resolve(cid),
    )

    child_hist = Counter()
    internal = 0
    childless = 0
    unexpanded = 0
    for node in tree.nodes.values():
        cc = len(children(node))
        child_hist[cc] += 1
        max_child_count_observed = max(max_child_count_observed, cc)
        total_node_count += 1
        if cc > 0:
            internal += 1
            internal_node_count += 1
            if cc >= 4:
                internal_at_or_above_four += 1
            else:
                internal_below_four += 1
        else:
            childless += 1
            if not expanded(node):
                unexpanded += 1

    tree_topology.append({
        "root_id": root_id,
        "node_count": len(tree.nodes),
        "root_visits": int(tree.root.visits),
        "maximum_branching_attribute": getattr(tree, "maximum_branching", None),
        "maximum_on_demand_proposals_attribute":
            getattr(tree, "maximum_on_demand_proposals", None),
        "internal_node_count": internal,
        "childless_node_count": childless,
        "unexpanded_childless_node_count": unexpanded,
        "child_count_histogram": {
            str(k): v for k, v in sorted(child_hist.items())
        },
    })

branch_cap_pressure_fraction = (
    internal_at_or_above_four / internal_node_count
    if internal_node_count else 0.0
)

# Audit existing expansion machinery for one-shot assumptions.
expanded_workplan_source = module_expanded_workplan_p.read_text(encoding="utf-8")
expanded_wave_source = module_expanded_wave_p.read_text(encoding="utf-8")
runner_source = runner_expanded_p.read_text(encoding="utf-8")
builder_source = builder_expanded_p.read_text(encoding="utf-8")

source_blob = "\n".join((
    expanded_workplan_source,
    expanded_wave_source,
    runner_source,
    builder_source,
))
hardcoded_two_backed = any(token in source_blob for token in (
    "len(backed) != 2",
    "backed_root_count\": 2",
    "backed_root_count\":2",
))
hardcoded_eight_fresh = any(token in source_blob for token in (
    "len(fresh) != 8",
    "fresh_root_count\": 8",
    "fresh_root_count\":8",
))
creates_fresh_tree = "PackingPUCTTree(" in runner_source
candidate_ledger_reused = (
    "TerminalCandidateLedger" in runner_source
    and "candidate_ledger" in runner_source
)
reward_transfer_prohibited = (
    "reward_transfer_to_fresh_roots" in runner_source
    or "reward_transfer_to_new_roots" in expanded_workplan_source
)
exhausted_root_retirement_support = any(
    token in source_blob.lower()
    for token in (
        "retired_root",
        "inactive_root",
        "exhausted_root",
        "saturated_root",
        "active_root_ids",
    )
)

# Root portfolio capacity decision.
total_root_count = len(all_root_ids)
current_root_count = len(current_root_ids)
unused_root_count = len(unused_root_ids)
unused_new_context_count = len(
    {context_id(all_root_by_id[rid]) for rid in unused_new_context_root_ids}
)
unused_new_scaffold_count = len(
    {scaffold_id(all_root_by_id[rid]) for rid in unused_new_scaffold_root_ids}
)
unused_novel_parent_sequence_count = len(
    {parent_sequence(all_root_by_id[rid])
     for rid in unused_novel_parent_sequence_root_ids}
)

root_portfolio_expansion_capacity = unused_root_count >= 8
diverse_unused_capacity = (
    unused_root_count >= 8
    and (
        unused_new_context_count > 0
        or unused_new_scaffold_count > 0
        or unused_novel_parent_sequence_count >= 8
    )
)

# Increasing branching mid-tree is less attractive when all current trees are
# already expanded and the code lacks reopening semantics. Audit source for such support.
reopen_expanded_support = any(
    token in source_blob.lower()
    for token in (
        "reopen",
        "reexpand",
        "re-expand",
        "increase_branch",
        "branching_override",
    )
)

if root_portfolio_expansion_capacity and not exhausted_root_retirement_support:
    classification = "UNUSED_ROOT_CAPACITY_PRESENT_BUT_POST_SATURATION_PORTFOLIO_RUNTIME_MISSING"
    next_action = "DESIGN_POST_SATURATION_ROOT_PORTFOLIO_WORKPLAN_AND_ACTIVE_ROOT_RUNTIME"
elif root_portfolio_expansion_capacity:
    classification = "UNUSED_ROOT_CAPACITY_AND_RETIREMENT_SUPPORT_PRESENT"
    next_action = "BUILD_POST_SATURATION_ROOT_PORTFOLIO_WORKPLAN"
elif branch_cap_pressure_fraction >= 0.75 and reopen_expanded_support:
    classification = "ROOT_POOL_LOW_BRANCHING_REOPEN_PATH_PRESENT"
    next_action = "AUDIT_BRANCHING_EXPANSION_CONTRACT"
else:
    classification = "ROOT_PORTFOLIO_CAPACITY_INSUFFICIENT_FOR_SAFE_CONTINUATION"
    next_action = "AUDIT_NEW_ROOT_GENERATION_OR_BRANCHING_REINITIALIZATION"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "wave2_sha256": wave2_p.stem,
    "continuation_sha256": continuation_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "r6_classification": r6["classification"],
    "total_packing_root_count": total_root_count,
    "current_active_root_count": current_root_count,
    "unused_root_count": unused_root_count,
    "current_context_count": len(current_contexts),
    "unused_context_count": len(unused_contexts),
    "unused_new_context_root_count": len(unused_new_context_root_ids),
    "unused_new_context_count": unused_new_context_count,
    "current_scaffold_count": len(current_scaffolds),
    "unused_scaffold_count": len(unused_scaffolds),
    "unused_new_scaffold_root_count": len(unused_new_scaffold_root_ids),
    "unused_new_scaffold_count": unused_new_scaffold_count,
    "unused_novel_parent_sequence_root_count":
        len(unused_novel_parent_sequence_root_ids),
    "unused_novel_parent_sequence_count":
        unused_novel_parent_sequence_count,
    "root_portfolio_expansion_capacity": root_portfolio_expansion_capacity,
    "diverse_unused_capacity": diverse_unused_capacity,
    "internal_node_count": internal_node_count,
    "internal_node_at_or_above_four_count":
        internal_at_or_above_four,
    "internal_node_below_four_count": internal_below_four,
    "maximum_child_count_observed": max_child_count_observed,
    "branch_cap_pressure_fraction": branch_cap_pressure_fraction,
    "hardcoded_two_backed_assumption": hardcoded_two_backed,
    "hardcoded_eight_fresh_assumption": hardcoded_eight_fresh,
    "existing_runner_creates_fresh_tree": creates_fresh_tree,
    "existing_runner_reuses_candidate_ledger": candidate_ledger_reused,
    "reward_transfer_to_fresh_roots_prohibited":
        reward_transfer_prohibited,
    "exhausted_root_retirement_support_present":
        exhausted_root_retirement_support,
    "reopen_expanded_tree_support_present": reopen_expanded_support,
    "classification": classification,
    "next_action": next_action,
    "current_root_ids": sorted(current_root_ids),
    "unused_root_ids": unused_root_ids,
    "unused_new_context_root_ids": unused_new_context_root_ids,
    "unused_new_scaffold_root_ids": unused_new_scaffold_root_ids,
    "unused_novel_parent_sequence_root_ids":
        unused_novel_parent_sequence_root_ids,
    "unused_root_count_by_context": dict(sorted(unused_by_context.items())),
    "unused_root_count_by_scaffold": dict(sorted(unused_by_scaffold.items())),
    "tree_topology": tree_topology,
    "source_files": {
        "expanded_interleaved_root_workplan":
            str(module_expanded_workplan_p.resolve()),
        "expanded_interleaved_wave":
            str(module_expanded_wave_p.resolve()),
        "expanded_gpu3_runner":
            str(runner_expanded_p.resolve()),
        "expanded_workplan_builder":
            str(builder_expanded_p.resolve()),
    },
    "expanded_interleaved_root_workplan_source":
        expanded_workplan_source,
    "expanded_interleaved_wave_source": expanded_wave_source,
    "expanded_gpu3_runner_source": runner_source,
    "expanded_workplan_builder_source": builder_source,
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

print("F28_R7_AUDIT=PASS")
print("TOTAL_PACKING_ROOT_COUNT=", total_root_count)
print("CURRENT_ACTIVE_ROOT_COUNT=", current_root_count)
print("UNUSED_ROOT_COUNT=", unused_root_count)
print("CURRENT_CONTEXT_COUNT=", len(current_contexts))
print("UNUSED_CONTEXT_COUNT=", len(unused_contexts))
print("UNUSED_NEW_CONTEXT_ROOT_COUNT=", len(unused_new_context_root_ids))
print("UNUSED_NEW_CONTEXT_COUNT=", unused_new_context_count)
print("CURRENT_SCAFFOLD_COUNT=", len(current_scaffolds))
print("UNUSED_SCAFFOLD_COUNT=", len(unused_scaffolds))
print("UNUSED_NEW_SCAFFOLD_ROOT_COUNT=", len(unused_new_scaffold_root_ids))
print("UNUSED_NEW_SCAFFOLD_COUNT=", unused_new_scaffold_count)
print(
    "UNUSED_NOVEL_PARENT_SEQUENCE_ROOT_COUNT=",
    len(unused_novel_parent_sequence_root_ids),
)
print("ROOT_PORTFOLIO_EXPANSION_CAPACITY=", root_portfolio_expansion_capacity)
print("DIVERSE_UNUSED_CAPACITY=", diverse_unused_capacity)
print("INTERNAL_NODE_COUNT=", internal_node_count)
print("INTERNAL_NODE_AT_OR_ABOVE_FOUR_COUNT=", internal_at_or_above_four)
print("INTERNAL_NODE_BELOW_FOUR_COUNT=", internal_below_four)
print("MAXIMUM_CHILD_COUNT_OBSERVED=", max_child_count_observed)
print("BRANCH_CAP_PRESSURE_FRACTION=", branch_cap_pressure_fraction)
print("HARDCODED_TWO_BACKED_ASSUMPTION=", hardcoded_two_backed)
print("HARDCODED_EIGHT_FRESH_ASSUMPTION=", hardcoded_eight_fresh)
print(
    "EXHAUSTED_ROOT_RETIREMENT_SUPPORT_PRESENT=",
    exhausted_root_retirement_support,
)
print(
    "REOPEN_EXPANDED_TREE_SUPPORT_PRESENT=",
    reopen_expanded_support,
)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R7_STATUS=FAIL"
            echo "REASON=POST_SATURATION_ROOT_PORTFOLIO_AUDIT_FAILED"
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

    local classification next_action total current unused current_ctx unused_ctx
    local new_ctx_roots new_ctx current_scaf unused_scaf new_scaf_roots new_scaf
    local novel roots_capacity diverse internal at4 below4 max_child pressure
    local hard2 hard8 retirement reopen

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    total="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_packing_root_count"])' "$report")"
    current="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["current_active_root_count"])' "$report")"
    unused="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_root_count"])' "$report")"
    current_ctx="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["current_context_count"])' "$report")"
    unused_ctx="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_context_count"])' "$report")"
    new_ctx_roots="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_new_context_root_count"])' "$report")"
    new_ctx="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_new_context_count"])' "$report")"
    current_scaf="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["current_scaffold_count"])' "$report")"
    unused_scaf="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_scaffold_count"])' "$report")"
    new_scaf_roots="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_new_scaffold_root_count"])' "$report")"
    new_scaf="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_new_scaffold_count"])' "$report")"
    novel="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_novel_parent_sequence_root_count"])' "$report")"
    roots_capacity="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["root_portfolio_expansion_capacity"]).lower())' "$report")"
    diverse="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["diverse_unused_capacity"]).lower())' "$report")"
    internal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["internal_node_count"])' "$report")"
    at4="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["internal_node_at_or_above_four_count"])' "$report")"
    below4="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["internal_node_below_four_count"])' "$report")"
    max_child="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["maximum_child_count_observed"])' "$report")"
    pressure="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["branch_cap_pressure_fraction"])' "$report")"
    hard2="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["hardcoded_two_backed_assumption"]).lower())' "$report")"
    hard8="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["hardcoded_eight_fresh_assumption"]).lower())' "$report")"
    retirement="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["exhausted_root_retirement_support_present"]).lower())' "$report")"
    reopen="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["reopen_expanded_tree_support_present"]).lower())' "$report")"

    {
        echo "STAGE_120F28_R7_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "TOTAL_PACKING_ROOT_COUNT=$total"
        echo "CURRENT_ACTIVE_ROOT_COUNT=$current"
        echo "UNUSED_ROOT_COUNT=$unused"
        echo "CURRENT_CONTEXT_COUNT=$current_ctx"
        echo "UNUSED_CONTEXT_COUNT=$unused_ctx"
        echo "UNUSED_NEW_CONTEXT_ROOT_COUNT=$new_ctx_roots"
        echo "UNUSED_NEW_CONTEXT_COUNT=$new_ctx"
        echo "CURRENT_SCAFFOLD_COUNT=$current_scaf"
        echo "UNUSED_SCAFFOLD_COUNT=$unused_scaf"
        echo "UNUSED_NEW_SCAFFOLD_ROOT_COUNT=$new_scaf_roots"
        echo "UNUSED_NEW_SCAFFOLD_COUNT=$new_scaf"
        echo "UNUSED_NOVEL_PARENT_SEQUENCE_ROOT_COUNT=$novel"
        echo "ROOT_PORTFOLIO_EXPANSION_CAPACITY=$roots_capacity"
        echo "DIVERSE_UNUSED_CAPACITY=$diverse"
        echo "INTERNAL_NODE_COUNT=$internal"
        echo "INTERNAL_NODE_AT_OR_ABOVE_FOUR_COUNT=$at4"
        echo "INTERNAL_NODE_BELOW_FOUR_COUNT=$below4"
        echo "MAXIMUM_CHILD_COUNT_OBSERVED=$max_child"
        echo "BRANCH_CAP_PRESSURE_FRACTION=$pressure"
        echo "HARDCODED_TWO_BACKED_ASSUMPTION=$hard2"
        echo "HARDCODED_EIGHT_FRESH_ASSUMPTION=$hard8"
        echo "EXHAUSTED_ROOT_RETIREMENT_SUPPORT_PRESENT=$retirement"
        echo "REOPEN_EXPANDED_TREE_SUPPORT_PRESENT=$reopen"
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
