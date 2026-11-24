#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10
# Ephemeral CPU-only expansion probe for the 8-root diverse fresh panel.
#
# Purpose:
#   R9 showed ~900 legal actions and exactly 4 packing-mask actions per fresh root,
#   while historical MCTS internal nodes still had one child. This probe creates
#   fresh PackingPUCTTree objects only in memory, feeds deterministic probabilities
#   over the REAL packing-action mask, and records:
#       packing provider calls -> accept/reject/exception -> children created.
#
# Safety:
#   - no GPU
#   - no production tree/cache artifact writes
#   - persistent packing cache redirected to /tmp/a_x only
#   - no candidate-ledger mutation
#   - no terminal evaluation / native backup / replay / training / promotion
#   - no src/foldbindrl modification
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_probe_ephemeral_expand_accept_reject.sh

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

    local r9_report="$log_root/120F28_R9_legal_packing_action_collapse.json"

    local log="$log_root/120F28_R10_ephemeral_expand_accept_reject.log"
    local report="$log_root/120F28_R10_ephemeral_expand_accept_reject.json"
    local summary="$log_root/120F28_R10_SUMMARY.txt"
    local temp_cache="$log_root/120F28_R10_ephemeral_packing_cache"

    mkdir -p "$log_root"
    rm -rf "$temp_cache"
    mkdir -p "$temp_cache"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$packing_features" "$field" "$rotamer" \
        "$geometry" "$scaffold_root" "$receptor" "$r9_report"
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
            echo "STAGE_120F28_R10_STATUS=FAIL"
            echo "REASON=EPHEMERAL_EXPAND_PROBE_PREREQUISITE_DIFFERS"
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
        "$r9_report" "$temp_cache" "$report" >>"$log" 2>&1 <<'PY' || probe_rc=$?
import dataclasses
import inspect
import json
import math
import sys
import traceback
from pathlib import Path
from types import SimpleNamespace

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
    DynamicPackingSampleEncoder,
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


(
    project_s, wave2_s, f27_s, workplan_s, historical_workplan_s,
    historical_commit_s, ledger_s, roots_s, contexts_s, verified_s,
    packing_features_s, field_s, rotamer_s, geometry_s, scaffold_root_s,
    receptor_s, checkpoint_sha, r9_report_s, temp_cache_s, report_s,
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
r9_report_p = Path(r9_report_s)
temp_cache = Path(temp_cache_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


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


def iter_named_values(obj, prefix="", depth=0):
    if depth > 4:
        return
    names = []
    if dataclasses.is_dataclass(obj):
        names.extend(f.name for f in dataclasses.fields(obj))
    d = getattr(obj, "__dict__", None)
    if isinstance(d, dict):
        names.extend(d.keys())
    slots = getattr(type(obj), "__slots__", ())
    if isinstance(slots, str):
        slots = (slots,)
    names.extend(slots)
    for name in sorted(set(str(x) for x in names)):
        try:
            value = getattr(obj, name)
        except Exception:
            continue
        path = f"{prefix}.{name}" if prefix else name
        yield path, value
        if not isinstance(value, (str, bytes, int, float, bool, type(None), np.ndarray)):
            mod = type(value).__module__
            if mod.startswith("foldbindrl") or dataclasses.is_dataclass(value):
                yield from iter_named_values(value, path, depth + 1)


def find_array(obj, suffixes):
    matches = []
    for path, value in iter_named_values(obj):
        arr = as_numpy(value)
        if arr is None:
            continue
        low = path.lower()
        if any(low.endswith(s.lower()) or s.lower() in low for s in suffixes):
            matches.append((path, arr))
    if not matches:
        return None, None
    # Prefer Lx20 shaped arrays.
    matches.sort(
        key=lambda x: (
            int(x[1].ndim >= 2 and x[1].shape[-1] == 20),
            x[1].size,
        ),
        reverse=True,
    )
    return matches[0]


def result_summary(value):
    output = {"type": type(value).__name__}
    if value is None:
        output["repr"] = "None"
        return output
    for name in (
        "accepted", "feasible", "is_feasible", "status", "reason",
        "decision", "valid", "success", "packing_score",
    ):
        if hasattr(value, name):
            try:
                v = getattr(value, name)
                if isinstance(v, (str, int, float, bool)) or v is None:
                    output[name] = v
                else:
                    output[name] = repr(v)
            except Exception:
                pass
    if isinstance(value, dict):
        for name in (
            "accepted", "feasible", "is_feasible", "status", "reason",
            "decision", "valid", "success", "packing_score",
        ):
            if name in value:
                v = value[name]
                output[name] = v if isinstance(v, (str, int, float, bool, type(None))) else repr(v)
    output["repr"] = repr(value)[:1000]
    return output


class SpyProvider:
    def __init__(self, inner):
        self._inner = inner
        self.calls = []

    def __getattr__(self, name):
        value = getattr(self._inner, name)
        if not callable(value):
            return value

        def wrapped(*args, **kwargs):
            rec = {
                "method": name,
                "args": [repr(x)[:600] for x in args],
                "kwargs": {str(k): repr(v)[:600] for k, v in kwargs.items()},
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
roots = load(roots_p)
verified = load(verified_p)
r9 = load(r9_report_p)

if r9.get("classification") != "MASKS_RETAIN_MULTIPLE_ACTIONS_BUT_RUNTIME_EXPANSION_YIELDS_ONE_CHILD":
    raise SystemExit("F28_R10_R9_CLASSIFICATION_DIFFERS")
fresh_ids = [str(x) for x in r9.get("fresh_panel_root_ids", [])]
if len(fresh_ids) != 8:
    raise SystemExit("F28_R10_FRESH_PANEL_COUNT_DIFFERS")

root_by_id = {str(x["root_id"]): x for x in roots["roots"]}
context_by_id = {
    str(x["context_id"]): x for x in verified["contexts"]
}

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
    rid = getattr(base, "root_id", None)
    if rid is None:
        rid = getattr(sample, "root_id", None)
    if rid is not None:
        sample_by_root[str(rid)] = sample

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
temp_persistent = PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=temp_cache,
)
spy = SpyProvider(temp_persistent)

# Find tree class.
tree_classes = [
    obj for obj in vars(ppe).values()
    if inspect.isclass(obj)
    and hasattr(obj, "expand")
    and hasattr(obj, "select_leaf")
]
if not tree_classes:
    raise SystemExit("F28_R10_TREE_CLASS_NOT_FOUND")
tree_type = tree_classes[0]
tree_sig = inspect.signature(tree_type)

# Constructor mapping.
initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
maximum_branching = 4
maximum_on_demand_proposals = 8

def construct_tree(root_id):
    root_record = root_by_id[root_id]
    sample = sample_by_root[root_id]
    base = getattr(sample, "base", sample)
    context_id = str(
        getattr(base, "context_id", None)
        or root_record.get("context_id")
        or root_record.get("verified_context_id")
    )
    if context_id not in context_by_id:
        raise RuntimeError("context not found: " + context_id)
    context = context_by_id[context_id]
    static_geometry = resolver.resolve(context_id)
    task = {
        "root_id": root_id,
        "context_id": context_id,
        "checkpoint_sha256": checkpoint_sha,
    }

    mapping = {
        "task": task,
        "root_record": root_record,
        "context": context,
        "verified_context": context,
        "packing_provider": spy,
        "provider": spy,
        "static_geometry": static_geometry,
        "checkpoint_sha256": checkpoint_sha,
        "search_workplan_sha256": workplan_p.stem,
        "maximum_branching": maximum_branching,
        "max_branching": maximum_branching,
        "maximum_on_demand_proposals": maximum_on_demand_proposals,
        "max_on_demand_proposals": maximum_on_demand_proposals,
        "initial_budget": initial_budget,
        "initial_mutation_budget": initial_budget,
        "mutation_budget": initial_budget,
        "parent_sequence": str(root_record.get("parent_sequence", "")),
        "root_sequence": str(root_record.get("parent_sequence", "")),
        "initial_sequence": str(root_record.get("parent_sequence", "")),
    }

    kwargs = {}
    unsupported = []
    for name, param in tree_sig.parameters.items():
        if name == "self":
            continue
        if name in mapping:
            kwargs[name] = mapping[name]
        elif param.default is not inspect._empty:
            continue
        else:
            unsupported.append(name)
    if unsupported:
        raise RuntimeError(
            "unsupported PackingPUCTTree constructor parameters: "
            + ",".join(unsupported)
            + " signature=" + str(tree_sig)
        )
    return tree_type(**kwargs), sample, context_id


encoder = DynamicPackingSampleEncoder(on_demand_mode=True)

def encode_root(tree, sample, root_record):
    return encoder.encode(
        initial_sample=sample,
        parent_sequence=str(root_record["parent_sequence"]),
        context=tree.context,
        node=tree.root,
        initial_budget=initial_budget,
    )


def normalized_probabilities(encoded):
    pack_path, pack = find_array(
        encoded,
        ("packing_action_mask",),
    )
    legal_path, legal = find_array(
        encoded,
        ("legal_action_mask",),
    )
    if pack is None:
        # Fall back to original sample packing mask.
        pack_path, pack = find_array(
            encoded,
            ("packing_mask",),
        )
    if pack is not None and np.count_nonzero(pack > 0) > 0:
        mask = (pack > 0).astype(np.float64)
        source = pack_path
    elif legal is not None and np.count_nonzero(legal > 0) > 0:
        mask = (legal > 0).astype(np.float64)
        source = legal_path
    else:
        raise RuntimeError("no positive legal/packing action mask found")
    probs = mask / float(mask.sum())
    return probs, source, int(mask.sum()), legal_path, (
        None if legal is None else int(np.count_nonzero(legal > 0))
    ), pack_path, (
        None if pack is None else int(np.count_nonzero(pack > 0))
    )


rows = []
total_children = 0
total_provider_calls = 0
roots_with_four_children = 0
roots_with_one_child = 0
roots_with_zero_children = 0
roots_with_expand_exception = 0

for root_id in fresh_ids:
    before_calls = len(spy.calls)
    row = {"root_id": root_id}
    try:
        tree, sample, context_id = construct_tree(root_id)
        root_record = root_by_id[root_id]
        encoded = encode_root(tree, sample, root_record)
        (
            probabilities, probability_source, probability_positive_count,
            legal_path, legal_count, packing_path, packing_count,
        ) = normalized_probabilities(encoded)

        row.update({
            "context_id": context_id,
            "tree_constructor_signature": str(tree_sig),
            "probability_source": probability_source,
            "probability_positive_count": probability_positive_count,
            "legal_mask_path": legal_path,
            "legal_action_count": legal_count,
            "packing_mask_path": packing_path,
            "packing_action_count": packing_count,
            "children_before": len(getattr(tree.root, "children", {})),
            "root_expanded_before": bool(getattr(tree.root, "expanded", False)),
        })

        tree.expand(tree.root, probabilities)

        children_obj = getattr(tree.root, "children", {})
        child_count = len(children_obj)
        row.update({
            "expand_outcome": "RETURN",
            "children_after": child_count,
            "root_expanded_after": bool(getattr(tree.root, "expanded", False)),
        })
        total_children += child_count
        roots_with_four_children += int(child_count >= 4)
        roots_with_one_child += int(child_count == 1)
        roots_with_zero_children += int(child_count == 0)
    except Exception as exc:
        roots_with_expand_exception += 1
        row.update({
            "expand_outcome": "EXCEPTION",
            "exception_type": type(exc).__name__,
            "exception": str(exc),
            "traceback": traceback.format_exc(),
        })

    calls = spy.calls[before_calls:]
    total_provider_calls += len(calls)
    row["provider_call_count"] = len(calls)
    row["provider_calls"] = calls
    rows.append(row)

# Aggregate provider return semantics.
provider_method_counts = {}
provider_result_status_counts = {}
provider_exception_count = 0
for call in spy.calls:
    provider_method_counts[call["method"]] = (
        provider_method_counts.get(call["method"], 0) + 1
    )
    if call["outcome"] == "EXCEPTION":
        provider_exception_count += 1
        key = "EXCEPTION:" + call.get("exception_type", "UNKNOWN")
    else:
        result = call.get("result", {})
        status = (
            result.get("accepted")
            if "accepted" in result else
            result.get("feasible")
            if "feasible" in result else
            result.get("is_feasible")
            if "is_feasible" in result else
            result.get("valid")
            if "valid" in result else
            result.get("success")
            if "success" in result else
            result.get("status", "UNCLASSIFIED")
        )
        key = str(status)
    provider_result_status_counts[key] = (
        provider_result_status_counts.get(key, 0) + 1
    )

successful_rows = [r for r in rows if r["expand_outcome"] == "RETURN"]
successful_count = len(successful_rows)
median_children = (
    float(np.median([r["children_after"] for r in successful_rows]))
    if successful_rows else None
)

if roots_with_expand_exception == 8:
    classification = "EPHEMERAL_TREE_CONSTRUCTION_OR_EXPAND_CONTRACT_INCOMPATIBLE"
    next_action = "REPAIR_PROBE_USING_EXACT_EXPANDED_RUNNER_CONSTRUCTOR"
elif successful_count > 0 and median_children is not None and median_children >= 4:
    classification = "EXPAND_CAN_CREATE_MULTI_CHILDREN_WITH_REAL_PACKING_MASK"
    next_action = "AUDIT_POLICY_PROBABILITY_OR_RUNTIME_STATE_CAUSING_HISTORICAL_SINGLE_CHILD"
elif successful_count > 0 and median_children == 1:
    classification = "PACKING_PROVIDER_OR_EXPAND_CONTROL_FLOW_COLLAPSES_FOUR_ACTIONS_TO_ONE"
    next_action = "CLASSIFY_PER_ACTION_PACKING_REJECTIONS_AND_REPAIR_EXPANSION_ACCEPTANCE"
elif successful_count > 0 and median_children == 0:
    classification = "PACKING_PROVIDER_REJECTS_ALL_MASKED_ACTIONS_IN_EPHEMERAL_FRESH_ROOTS"
    next_action = "AUDIT_PACKING_MASK_PROVIDER_CONSISTENCY"
else:
    classification = "EPHEMERAL_EXPAND_BEHAVIOR_MIXED"
    next_action = "REVIEW_R10_PER_ROOT_PROVIDER_CALLS"

report = {
    "status": "PASS",
    "probe_mode": "CPU_EPHEMERAL",
    "wave2_sha256": wave2_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "fresh_panel_root_ids": fresh_ids,
    "tree_constructor_signature": str(tree_sig),
    "root_probe_count": len(rows),
    "successful_expand_root_count": successful_count,
    "expand_exception_root_count": roots_with_expand_exception,
    "total_children_created": total_children,
    "median_children_created": median_children,
    "roots_with_four_or_more_children": roots_with_four_children,
    "roots_with_one_child": roots_with_one_child,
    "roots_with_zero_children": roots_with_zero_children,
    "total_provider_call_count": total_provider_calls,
    "provider_method_counts": provider_method_counts,
    "provider_result_status_counts": provider_result_status_counts,
    "provider_exception_count": provider_exception_count,
    "classification": classification,
    "next_action": next_action,
    "per_root": rows,
    "gpu_used": False,
    "production_code_modified": False,
    "project_cache_modified": False,
    "temporary_cache_root": str(temp_cache),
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

print("F28_R10_PROBE=PASS")
print("TREE_CONSTRUCTOR_SIGNATURE=", tree_sig)
print("ROOT_PROBE_COUNT=", len(rows))
print("SUCCESSFUL_EXPAND_ROOT_COUNT=", successful_count)
print("EXPAND_EXCEPTION_ROOT_COUNT=", roots_with_expand_exception)
print("TOTAL_PROVIDER_CALL_COUNT=", total_provider_calls)
print("PROVIDER_EXCEPTION_COUNT=", provider_exception_count)
print("TOTAL_CHILDREN_CREATED=", total_children)
print("MEDIAN_CHILDREN_CREATED=", median_children)
print("ROOTS_WITH_FOUR_OR_MORE_CHILDREN=", roots_with_four_children)
print("ROOTS_WITH_ONE_CHILD=", roots_with_one_child)
print("ROOTS_WITH_ZERO_CHILDREN=", roots_with_zero_children)
print("PROVIDER_METHOD_COUNTS=", json.dumps(provider_method_counts, sort_keys=True))
print("PROVIDER_RESULT_STATUS_COUNTS=", json.dumps(provider_result_status_counts, sort_keys=True))
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    # Remove all temporary packing decisions whether probe passes or fails.
    rm -rf "$temp_cache"

    if [ "$probe_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_STATUS=FAIL"
            echo "REASON=EPHEMERAL_EXPAND_PROBE_RUNTIME_FAILED"
            echo "PROBE_MODE=CPU_EPHEMERAL"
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

    local classification next_action roots success exceptions calls provider_exceptions
    local children median four one zero methods statuses

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    roots="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["root_probe_count"])' "$report")"
    success="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["successful_expand_root_count"])' "$report")"
    exceptions="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["expand_exception_root_count"])' "$report")"
    calls="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_provider_call_count"])' "$report")"
    provider_exceptions="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["provider_exception_count"])' "$report")"
    children="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_children_created"])' "$report")"
    median="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["median_children_created"])' "$report")"
    four="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_four_or_more_children"])' "$report")"
    one="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_one_child"])' "$report")"
    zero="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["roots_with_zero_children"])' "$report")"
    methods="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["provider_method_counts"],sort_keys=True))' "$report")"
    statuses="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["provider_result_status_counts"],sort_keys=True))' "$report")"

    {
        echo "STAGE_120F28_R10_STATUS=PASS"
        echo "PROBE_MODE=CPU_EPHEMERAL"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "ROOT_PROBE_COUNT=$roots"
        echo "SUCCESSFUL_EXPAND_ROOT_COUNT=$success"
        echo "EXPAND_EXCEPTION_ROOT_COUNT=$exceptions"
        echo "TOTAL_PROVIDER_CALL_COUNT=$calls"
        echo "PROVIDER_EXCEPTION_COUNT=$provider_exceptions"
        echo "TOTAL_CHILDREN_CREATED=$children"
        echo "MEDIAN_CHILDREN_CREATED=$median"
        echo "ROOTS_WITH_FOUR_OR_MORE_CHILDREN=$four"
        echo "ROOTS_WITH_ONE_CHILD=$one"
        echo "ROOTS_WITH_ZERO_CHILDREN=$zero"
        echo "PROVIDER_METHOD_COUNTS=$methods"
        echo "PROVIDER_RESULT_STATUS_COUNTS=$statuses"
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
