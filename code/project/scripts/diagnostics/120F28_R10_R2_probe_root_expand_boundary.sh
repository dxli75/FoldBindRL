#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R2
# Corrected CPU-only ephemeral expansion-boundary probe.
#
# R10 failed because it guessed the DynamicPackingSampleEncoder import path.
# R10_R1 proved that encoder exists elsewhere. For this root-level expansion
# probe the encoder is not required at all: the real packing-aware sample already
# contains the exact packing_action_mask used at the root.
#
# This probe therefore:
#   1) restores the exact 10 current task authorities (8 expanded + 2 historical);
#   2) creates NEW in-memory PackingPUCTTree objects for those same root records;
#   3) uses each real sample's packing_action_mask directly as a deterministic
#      probability support (descending weights over all positive packing actions);
#   4) wraps the exact historical 8/.95 on-demand packing provider with a spy;
#   5) calls tree.expand(root, probabilities) exactly once per root;
#   6) records provider calls, rejections/exceptions and children created.
#
# No DynamicPackingSampleEncoder is imported or guessed.
#
# Safety:
#   - CPU only; no GPU/model inference
#   - project content-addressed caches are not written
#   - persistent packing cache redirected to /tmp/a_x and deleted on exit
#   - existing MCTS snapshots are never restored for mutation and never written
#   - candidate ledger is read-only
#   - no terminal evaluation / native backup / replay / training / promotion
#   - no src/foldbindrl modification
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R2_probe_root_expand_boundary.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local workplan_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
    local historical_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local historical_commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local contexts_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local packing_features_sha=5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9
    local field_sha=de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d
    local rotamer_sha=090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9
    local geometry_sha=2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9

    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$workplan_sha.json"
    local historical_workplan="$project/cache/interleaved_mcts_canary_workplans/$historical_workplan_sha.json"
    local historical_commit="$project/cache/interleaved_native_terminal_backup_commits/$historical_commit_sha.json"
    local ledger="$project/cache/interleaved_terminal_candidate_ledgers/$ledger_sha.json"

    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/$contexts_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local packing_features="$project/cache/packing_policy_features/$packing_features_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local rotamer="$project/cache/rotamer_index_manifests/$rotamer_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"

    local r8_report="$log_root/120F28_R8_effective_mcts_branching.json"
    local r9_report="$log_root/120F28_R9_legal_packing_action_collapse.json"
    local r10r1_report="$log_root/120F28_R10_R1_exact_runtime_expansion_path.json"

    local log="$log_root/120F28_R10_R2_root_expand_boundary.log"
    local report="$log_root/120F28_R10_R2_root_expand_boundary.json"
    local summary="$log_root/120F28_R10_R2_SUMMARY.txt"
    local temp_cache="$log_root/120F28_R10_R2_ephemeral_packing_cache"

    mkdir -p "$log_root"
    rm -rf "$temp_cache"
    mkdir -p "$temp_cache"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$packing_features" "$field" "$rotamer" \
        "$geometry" "$scaffold_root" "$receptor" \
        "$r8_report" "$r9_report" "$r10r1_report"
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
$f27_commit|$f27_commit_sha
$workplan|$workplan_sha
$historical_workplan|$historical_workplan_sha
$historical_commit|$historical_commit_sha
$ledger|$ledger_sha
$roots|$roots_sha
$verified|$verified_sha
$packing_features|$packing_features_sha
$rotamer|$rotamer_sha
$geometry|$geometry_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R2_STATUS=FAIL"
            echo "REASON=ROOT_EXPAND_PROBE_PREREQUISITE_DIFFERS"
            echo "PROBE_MODE=CPU_EPHEMERAL"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        rm -rf "$temp_cache"
        return 128
    fi

    local probe_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$packing_features" "$field" "$rotamer" \
        "$geometry" "$scaffold_root" "$receptor" "$checkpoint_sha" \
        "$r8_report" "$r9_report" "$r10r1_report" "$temp_cache" "$report" \
        >>"$log" 2>&1 <<'PY' || probe_rc=$?
import dataclasses
import inspect
import json
import statistics
import sys
import traceback
from collections import Counter
from pathlib import Path

import numpy as np

import foldbindrl.mcts.packing_puct_executor as ppe
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


(
    project_s, wave2_s, f27_s, workplan_s, historical_workplan_s,
    historical_commit_s, ledger_s, roots_s, contexts_s, verified_s,
    packing_features_s, field_s, rotamer_s, geometry_s, scaffold_root_s,
    receptor_s, checkpoint_sha, r8_report_s, r9_report_s, r10r1_report_s,
    temp_cache_s, report_s,
) = sys.argv[1:]

project = Path(project_s)
wave2_p = Path(wave2_s)
f27_p = Path(f27_s)
workplan_p = Path(workplan_s)
historical_workplan_p = Path(historical_workplan_s)
historical_commit_p = Path(historical_commit_s)
ledger_p = Path(ledger_s)
roots_p = Path(roots_s)
contexts_p = Path(contexts_s)
verified_p = Path(verified_s)
packing_features_p = Path(packing_features_s)
field_p = Path(field_s)
rotamer_p = Path(rotamer_s)
geometry_p = Path(geometry_s)
scaffold_root = Path(scaffold_root_s)
receptor = Path(receptor_s)
r8_report_p = Path(r8_report_s)
r9_report_p = Path(r9_report_s)
r10r1_report_p = Path(r10r1_report_s)
temp_cache = Path(temp_cache_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def iter_fields(obj):
    seen = set()
    if dataclasses.is_dataclass(obj):
        for f in dataclasses.fields(obj):
            try:
                value = getattr(obj, f.name)
            except Exception:
                continue
            seen.add(f.name)
            yield f.name, value
    d = getattr(obj, "__dict__", None)
    if isinstance(d, dict):
        for name, value in d.items():
            if name not in seen:
                seen.add(name)
                yield name, value
    slots = getattr(type(obj), "__slots__", ())
    if isinstance(slots, str):
        slots = (slots,)
    for name in slots:
        name = str(name)
        if name in seen:
            continue
        try:
            value = getattr(obj, name)
        except Exception:
            continue
        seen.add(name)
        yield name, value


def as_numpy(value):
    if isinstance(value, np.ndarray):
        return value
    detach = getattr(value, "detach", None)
    if callable(detach):
        try:
            return value.detach().cpu().numpy()
        except Exception:
            pass
    if isinstance(value, (list, tuple)):
        try:
            arr = np.asarray(value)
            if arr.dtype.kind in "biuf":
                return arr
        except Exception:
            pass
    return None


def find_named_array(obj, token, prefix="", depth=0):
    matches = []
    if depth > 4:
        return matches
    for name, value in iter_fields(obj):
        path = f"{prefix}.{name}" if prefix else name
        arr = as_numpy(value)
        if arr is not None and token.lower() in path.lower():
            matches.append((path, arr))
        if depth < 4 and not isinstance(
            value, (str, bytes, int, float, bool, type(None), np.ndarray)
        ):
            if (
                type(value).__module__.startswith("foldbindrl")
                or dataclasses.is_dataclass(value)
            ):
                matches.extend(find_named_array(
                    value, token, path, depth + 1
                ))
    return matches


def select_mask(sample, token):
    matches = find_named_array(sample, token)
    if not matches:
        return None, None
    matches.sort(
        key=lambda x: (
            int(x[1].ndim >= 2 and x[1].shape[-1] == 20),
            x[1].size,
        ),
        reverse=True,
    )
    return matches[0]


def result_summary(value):
    row = {
        "type": type(value).__name__,
        "repr": repr(value)[:1200],
    }
    if isinstance(value, dict):
        for key in (
            "accepted", "feasible", "is_feasible", "valid", "success",
            "status", "reason", "decision", "packing_score",
        ):
            if key in value:
                v = value[key]
                row[key] = (
                    v if isinstance(v, (str, int, float, bool, type(None)))
                    else repr(v)
                )
    else:
        for key in (
            "accepted", "feasible", "is_feasible", "valid", "success",
            "status", "reason", "decision", "packing_score",
        ):
            if hasattr(value, key):
                try:
                    v = getattr(value, key)
                    row[key] = (
                        v if isinstance(v, (str, int, float, bool, type(None)))
                        else repr(v)
                    )
                except Exception:
                    pass
    return row


class SpyProvider:
    def __init__(self, inner):
        self.inner = inner
        self.calls = []

    def __getattr__(self, name):
        value = getattr(self.inner, name)
        if not callable(value):
            return value

        def wrapped(*args, **kwargs):
            rec = {
                "method": name,
                "args": [repr(v)[:700] for v in args],
                "kwargs": {
                    str(k): repr(v)[:700] for k, v in kwargs.items()
                },
            }
            try:
                out = value(*args, **kwargs)
                rec["outcome"] = "RETURN"
                rec["result"] = result_summary(out)
                self.calls.append(rec)
                return out
            except Exception as exc:
                rec["outcome"] = "EXCEPTION"
                rec["exception_type"] = type(exc).__name__
                rec["exception"] = str(exc)
                self.calls.append(rec)
                raise
        return wrapped


wave2 = load(wave2_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
ledger_doc = load(ledger_p)
roots = load(roots_p)
verified = load(verified_p)
r8 = load(r8_report_p)
r9 = load(r9_report_p)
r10r1 = load(r10r1_report_p)

if r8.get("classification") != \
        "MULTI_CHILD_EXPAND_CODE_PRESENT_BUT_EFFECTIVE_ACTIONS_COLLAPSE_TO_ONE":
    raise SystemExit("F28_R10_R2_R8_CLASSIFICATION_DIFFERS")
if r9.get("classification") != \
        "MASKS_RETAIN_MULTIPLE_ACTIONS_BUT_RUNTIME_EXPANSION_YIELDS_ONE_CHILD":
    raise SystemExit("F28_R10_R2_R9_CLASSIFICATION_DIFFERS")
if r10r1.get("classification") != \
        "DYNAMIC_ENCODER_EXISTS_IN_DIFFERENT_MODULE":
    raise SystemExit("F28_R10_R2_R10_R1_CLASSIFICATION_DIFFERS")
if wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R2_CHECKPOINT_DIFFERS")

# Current authority: 8 expanded tasks + 2 historical tasks.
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
if len(task_by_root) != 10:
    raise SystemExit("F28_R10_R2_CURRENT_TASK_COUNT_DIFFERS")

root_by_id = {str(x["root_id"]): x for x in roots["roots"]}
verified_by_id = {
    str(x["context_id"]): x for x in verified["contexts"]
}
if not set(task_by_root) <= set(root_by_id):
    raise SystemExit("F28_R10_R2_ROOT_COVERAGE_DIFFERS")

# Real root-level packing-aware samples.
samples = load_real_packing_policy_value_samples(
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    packing_seed_root_artifact=roots_p,
    packing_feature_artifact=packing_features_p,
    field_artifact=field_p,
    scaffold_root=scaffold_root,
)
sample_by_root = {}
for sample in samples:
    base = getattr(sample, "base", sample)
    root_id = getattr(base, "root_id", None)
    if root_id is None:
        root_id = getattr(sample, "root_id", None)
    if root_id is not None:
        sample_by_root[str(root_id)] = sample
if not set(task_by_root) <= set(sample_by_root):
    raise SystemExit("F28_R10_R2_SAMPLE_COVERAGE_DIFFERS")

# Exact historical packing authority.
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
temp_provider = PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=temp_cache,
)
spy = SpyProvider(temp_provider)

# Runtime tree class/signature.
tree_classes = [
    obj for obj in vars(ppe).values()
    if inspect.isclass(obj)
    and hasattr(obj, "expand")
    and hasattr(obj, "select_leaf")
]
if not tree_classes:
    raise SystemExit("F28_R10_R2_TREE_CLASS_NOT_FOUND")
tree_type = tree_classes[0]
tree_sig = inspect.signature(tree_type)

runtime_attrs = r8.get("tree_runtime_attributes", {})
maximum_branching = int(
    runtime_attrs.get("maximum_branching", 4)
)
maximum_on_demand_proposals = int(
    runtime_attrs.get("maximum_on_demand_proposals", 8)
)
c_puct = runtime_attrs.get("c_puct")
if c_puct is None:
    c_puct = runtime_attrs.get("exploration_constant")
if c_puct is None:
    # c_puct affects select_leaf(), not expand(). It is still required by the
    # constructor, so use the standard value only if the audit artifact lacks it.
    c_puct = 1.5
c_puct = float(c_puct)

# Confirm constructor contract before creating any tree.
expected_params = {
    "task", "root_record", "verified_context", "maximum_branching",
    "c_puct", "packing_provider", "static_geometry",
    "maximum_on_demand_proposals",
}
actual_params = set(tree_sig.parameters)
if not expected_params <= actual_params:
    raise SystemExit(
        "F28_R10_R2_TREE_CONSTRUCTOR_CONTRACT_DIFFERS:"
        + ",".join(sorted(actual_params))
    )

rows = []
all_provider_calls = []
children_counts = []
positive_mask_counts = []
legal_mask_counts = []

for root_id in sorted(task_by_root):
    row = {
        "root_id": root_id,
        "task_authority": (
            "HISTORICAL_CANARY"
            if root_id in historical_ids
            else "EXPANDED_WORKPLAN"
        ),
    }
    before_call_count = len(spy.calls)
    try:
        task = task_by_root[root_id]
        root_record = root_by_id[root_id]
        context_id = str(task["context_id"])
        verified_context = verified_by_id[context_id]
        static_geometry = resolver.resolve(context_id)

        sample = sample_by_root[root_id]
        packing_path, packing_mask = select_mask(
            sample, "packing_action_mask"
        )
        legal_path, legal_mask = select_mask(
            sample, "legal_action_mask"
        )
        if packing_mask is None:
            raise RuntimeError("packing_action_mask not found")
        if packing_mask.ndim < 2 or packing_mask.shape[-1] != 20:
            raise RuntimeError(
                "packing_action_mask shape differs: "
                + str(packing_mask.shape)
            )

        positive_indices = np.flatnonzero(
            np.asarray(packing_mask) > 0
        )
        if len(positive_indices) == 0:
            raise RuntimeError("packing_action_mask has zero positives")

        probabilities = np.zeros(
            np.asarray(packing_mask).shape,
            dtype=np.float64,
        )
        flat = probabilities.reshape(-1)
        # Deterministic strict ranking: first positive gets highest weight.
        weights = np.arange(
            len(positive_indices),
            0,
            -1,
            dtype=np.float64,
        )
        weights /= weights.sum()
        for index, weight in zip(positive_indices, weights):
            flat[int(index)] = float(weight)

        legal_count = (
            None
            if legal_mask is None
            else int(np.count_nonzero(np.asarray(legal_mask) > 0))
        )

        tree = tree_type(
            task=task,
            root_record=root_record,
            verified_context=verified_context,
            maximum_branching=maximum_branching,
            c_puct=c_puct,
            packing_provider=spy,
            static_geometry=static_geometry,
            maximum_on_demand_proposals=maximum_on_demand_proposals,
        )

        before_children = len(tree.root.children)
        before_expanded = bool(tree.root.expanded)
        tree.expand(tree.root, probabilities)
        after_children = len(tree.root.children)
        after_expanded = bool(tree.root.expanded)

        child_keys = []
        child_nodes = []
        if isinstance(tree.root.children, dict):
            for key, child in tree.root.children.items():
                child_keys.append(repr(key))
                child_nodes.append({
                    "key": repr(key),
                    "node_id": str(
                        getattr(child, "node_id", getattr(child, "id", ""))
                    ),
                    "sequence": str(getattr(child, "sequence", "")),
                    "expanded": bool(getattr(child, "expanded", False)),
                    "visits": int(getattr(child, "visits", 0)),
                })

        children_counts.append(after_children)
        positive_mask_counts.append(len(positive_indices))
        if legal_count is not None:
            legal_mask_counts.append(legal_count)

        row.update({
            "outcome": "RETURN",
            "context_id": context_id,
            "packing_mask_path": packing_path,
            "packing_action_count": len(positive_indices),
            "legal_mask_path": legal_path,
            "legal_action_count": legal_count,
            "probability_nonzero_count":
                int(np.count_nonzero(probabilities > 0)),
            "children_before": before_children,
            "children_after": after_children,
            "root_expanded_before": before_expanded,
            "root_expanded_after": after_expanded,
            "child_keys": child_keys,
            "child_nodes": child_nodes,
        })
    except Exception as exc:
        row.update({
            "outcome": "EXCEPTION",
            "exception_type": type(exc).__name__,
            "exception": str(exc),
            "traceback": traceback.format_exc(),
        })

    calls = spy.calls[before_call_count:]
    row["provider_call_count"] = len(calls)
    row["provider_calls"] = calls
    all_provider_calls.extend(calls)
    rows.append(row)

success_rows = [r for r in rows if r["outcome"] == "RETURN"]
exception_rows = [r for r in rows if r["outcome"] == "EXCEPTION"]

method_counts = Counter(call["method"] for call in all_provider_calls)
outcome_counts = Counter(call["outcome"] for call in all_provider_calls)
result_status_counts = Counter()
for call in all_provider_calls:
    if call["outcome"] == "EXCEPTION":
        result_status_counts[
            "EXCEPTION:" + call.get("exception_type", "UNKNOWN")
        ] += 1
        continue
    result = call.get("result", {})
    status = None
    for key in (
        "accepted", "feasible", "is_feasible", "valid", "success",
        "status", "decision", "reason",
    ):
        if key in result:
            status = f"{key}={result[key]}"
            break
    if status is None:
        status = "UNCLASSIFIED_RETURN"
    result_status_counts[status] += 1

median_children = (
    float(statistics.median(children_counts))
    if children_counts else None
)
median_packing_actions = (
    float(statistics.median(positive_mask_counts))
    if positive_mask_counts else None
)

if len(exception_rows) == 10:
    classification = "EPHEMERAL_EXPAND_CONTRACT_RUNTIME_EXCEPTION"
    next_action = "AUDIT_R10_R2_EXCEPTION_AND_EXACT_PROVIDER_METHOD_CONTRACT"
elif (
    median_children is not None
    and median_packing_actions is not None
    and median_packing_actions >= 4
    and median_children >= 4
):
    classification = "ROOT_EXPAND_BOUNDARY_SUPPORTS_FOUR_CHILDREN"
    next_action = "AUDIT_PRODUCTION_POLICY_PROBABILITY_SUPPORT_AND_NODE_STATE_TRANSITION"
elif (
    median_children is not None
    and median_packing_actions is not None
    and median_packing_actions >= 4
    and median_children == 1
):
    classification = "FOUR_PACKING_ACTIONS_COLLAPSE_TO_ONE_INSIDE_EXPAND_OR_PROVIDER"
    next_action = "REPAIR_EXPAND_PROVIDER_ACCEPTANCE_AFTER_PER_CALL_REASON_AUDIT"
elif (
    median_children is not None
    and median_packing_actions is not None
    and median_packing_actions >= 4
    and median_children == 0
):
    classification = "PACKING_MASK_PROVIDER_CONTRACT_MISMATCH"
    next_action = "AUDIT_PACKING_MASK_GENERATION_AGAINST_ON_DEMAND_PROVIDER"
else:
    classification = "ROOT_EXPAND_BOUNDARY_BEHAVIOR_MIXED"
    next_action = "REVIEW_R10_R2_PER_ROOT_DIAGNOSTICS"

report = {
    "status": "PASS",
    "probe_mode": "CPU_EPHEMERAL_ROOT_BOUNDARY",
    "wave2_sha256": wave2_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "tree_constructor_signature": str(tree_sig),
    "maximum_branching": maximum_branching,
    "maximum_on_demand_proposals": maximum_on_demand_proposals,
    "c_puct": c_puct,
    "root_probe_count": len(rows),
    "successful_expand_root_count": len(success_rows),
    "expand_exception_root_count": len(exception_rows),
    "median_packing_action_count": median_packing_actions,
    "median_legal_action_count": (
        float(statistics.median(legal_mask_counts))
        if legal_mask_counts else None
    ),
    "total_provider_call_count": len(all_provider_calls),
    "provider_method_counts": dict(method_counts),
    "provider_outcome_counts": dict(outcome_counts),
    "provider_result_status_counts": dict(result_status_counts),
    "total_children_created": int(sum(children_counts)),
    "median_children_created": median_children,
    "roots_with_four_or_more_children":
        sum(r.get("children_after", -1) >= 4 for r in success_rows),
    "roots_with_one_child":
        sum(r.get("children_after", -1) == 1 for r in success_rows),
    "roots_with_zero_children":
        sum(r.get("children_after", -1) == 0 for r in success_rows),
    "classification": classification,
    "next_action": next_action,
    "per_root": rows,
    "dynamic_encoder_used": False,
    "dynamic_encoder_reason":
        "Root-level real packing_action_mask is already present in the "
        "production sample; no guessed encoder import is required.",
    "gpu_used": False,
    "production_code_modified": False,
    "project_cache_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_artifact_modified": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "rl_replay_started": False,
    "training_started": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R10_R2_PROBE=PASS")
print("TREE_CONSTRUCTOR_SIGNATURE=", tree_sig)
print("MAXIMUM_BRANCHING=", maximum_branching)
print("MAXIMUM_ON_DEMAND_PROPOSALS=", maximum_on_demand_proposals)
print("C_PUCT=", c_puct)
print("ROOT_PROBE_COUNT=", len(rows))
print("SUCCESSFUL_EXPAND_ROOT_COUNT=", len(success_rows))
print("EXPAND_EXCEPTION_ROOT_COUNT=", len(exception_rows))
print("MEDIAN_PACKING_ACTION_COUNT=", median_packing_actions)
print(
    "MEDIAN_LEGAL_ACTION_COUNT=",
    float(statistics.median(legal_mask_counts))
    if legal_mask_counts else None,
)
print("TOTAL_PROVIDER_CALL_COUNT=", len(all_provider_calls))
print("PROVIDER_METHOD_COUNTS=", json.dumps(dict(method_counts), sort_keys=True))
print("PROVIDER_OUTCOME_COUNTS=", json.dumps(dict(outcome_counts), sort_keys=True))
print("PROVIDER_RESULT_STATUS_COUNTS=", json.dumps(dict(result_status_counts), sort_keys=True))
print("TOTAL_CHILDREN_CREATED=", int(sum(children_counts)))
print("MEDIAN_CHILDREN_CREATED=", median_children)
print(
    "ROOTS_WITH_FOUR_OR_MORE_CHILDREN=",
    sum(r.get("children_after", -1) >= 4 for r in success_rows),
)
print(
    "ROOTS_WITH_ONE_CHILD=",
    sum(r.get("children_after", -1) == 1 for r in success_rows),
)
print(
    "ROOTS_WITH_ZERO_CHILDREN=",
    sum(r.get("children_after", -1) == 0 for r in success_rows),
)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    rm -rf "$temp_cache"

    if [ "$probe_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R2_STATUS=FAIL"
            echo "REASON=ROOT_EXPAND_BOUNDARY_PROBE_RUNTIME_FAILED"
            echo "PROBE_MODE=CPU_EPHEMERAL_ROOT_BOUNDARY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "CANDIDATE_LEDGER_UNCHANGED=true"
            echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
            echo "TEMP_CACHE_REMOVED=true"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action roots success exceptions packing legal calls children median four one zero
    local max_branch max_props cpuct methods outcomes statuses

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    roots="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["root_probe_count"])' "$report")"
    success="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["successful_expand_root_count"])' "$report")"
    exceptions="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["expand_exception_root_count"])' "$report")"
    packing="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["median_packing_action_count"])' "$report")"
    legal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["median_legal_action_count"])' "$report")"
    calls="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_provider_call_count"])' "$report")"
    children="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_children_created"])' "$report")"
    median="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["median_children_created"])' "$report")"
    four="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_four_or_more_children"])' "$report")"
    one="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_one_child"])' "$report")"
    zero="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_zero_children"])' "$report")"
    max_branch="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["maximum_branching"])' "$report")"
    max_props="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["maximum_on_demand_proposals"])' "$report")"
    cpuct="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["c_puct"])' "$report")"
    methods="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["provider_method_counts"],sort_keys=True))' "$report")"
    outcomes="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["provider_outcome_counts"],sort_keys=True))' "$report")"
    statuses="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["provider_result_status_counts"],sort_keys=True))' "$report")"

    {
        echo "STAGE_120F28_R10_R2_STATUS=PASS"
        echo "PROBE_MODE=CPU_EPHEMERAL_ROOT_BOUNDARY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "MAXIMUM_BRANCHING=$max_branch"
        echo "MAXIMUM_ON_DEMAND_PROPOSALS=$max_props"
        echo "C_PUCT=$cpuct"
        echo "ROOT_PROBE_COUNT=$roots"
        echo "SUCCESSFUL_EXPAND_ROOT_COUNT=$success"
        echo "EXPAND_EXCEPTION_ROOT_COUNT=$exceptions"
        echo "MEDIAN_PACKING_ACTION_COUNT=$packing"
        echo "MEDIAN_LEGAL_ACTION_COUNT=$legal"
        echo "TOTAL_PROVIDER_CALL_COUNT=$calls"
        echo "PROVIDER_METHOD_COUNTS=$methods"
        echo "PROVIDER_OUTCOME_COUNTS=$outcomes"
        echo "PROVIDER_RESULT_STATUS_COUNTS=$statuses"
        echo "TOTAL_CHILDREN_CREATED=$children"
        echo "MEDIAN_CHILDREN_CREATED=$median"
        echo "ROOTS_WITH_FOUR_OR_MORE_CHILDREN=$four"
        echo "ROOTS_WITH_ONE_CHILD=$one"
        echo "ROOTS_WITH_ZERO_CHILDREN=$zero"
        echo "DYNAMIC_ENCODER_USED=false"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TEMP_CACHE_REMOVED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
