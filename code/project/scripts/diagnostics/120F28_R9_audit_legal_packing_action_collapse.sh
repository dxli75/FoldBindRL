#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R9
# Read-only audit of legal-action and packing-mask collapse at the expansion boundary.
#
# Goal:
#   R8 proved PackingPUCTTree.expand() supports multi-child expansion, but all
#   observed internal nodes still have exactly one child. This stage determines
#   whether the effective action set has already collapsed before child creation.
#
# It audits:
#   - action/mask tensors carried by real packing-policy samples;
#   - current exhausted roots versus unused root pool;
#   - a deterministic 8-root diverse fresh audit panel;
#   - exact expand() packing-provider call sites and truncation/break semantics.
#
# No GPU, no tree/cache mutation, no ledger reset, no terminal evaluation,
# no native backup, no replay/training/promotion, no src/foldbindrl edit.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R9_audit_legal_packing_action_collapse.sh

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
    local packing_features_sha=5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9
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
    local packing_features="$project/cache/packing_policy_features/$packing_features_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local rotamer="$project/cache/rotamer_index_manifests/$rotamer_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"

    local r7_report="$log_root/120F28_R7_post_saturation_root_portfolio_capacity.json"
    local r8_report="$log_root/120F28_R8_effective_mcts_branching.json"

    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local resumable_wave="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    local policy_samples="$project/src/foldbindrl/model/packing_aware_policy_value.py"
    local ondemand_packing="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R9_legal_packing_action_collapse.log"
    local report="$log_root/120F28_R9_legal_packing_action_collapse.json"
    local summary="$log_root/120F28_R9_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$continuation" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$packing_features" "$field" "$rotamer" \
        "$geometry" "$scaffold_root" "$r7_report" "$r8_report" \
        "$packing_executor" "$resumable_wave" "$policy_samples" \
        "$ondemand_packing" "$expanded_runner" "$continuation_runner"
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
$packing_features|$packing_features_sha
$rotamer|$rotamer_sha
$geometry|$geometry_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R9_STATUS=FAIL"
            echo "REASON=ACTION_COLLAPSE_AUDIT_PREREQUISITE_DIFFERS"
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
        "$contexts" "$verified" "$packing_features" "$field" "$rotamer" \
        "$geometry" "$scaffold_root" "$checkpoint_sha" "$r7_report" "$r8_report" \
        "$packing_executor" "$resumable_wave" "$policy_samples" \
        "$ondemand_packing" "$expanded_runner" "$continuation_runner" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import dataclasses
import inspect
import json
import math
import statistics
import sys
import textwrap
from collections import Counter
from pathlib import Path

import numpy as np

import foldbindrl.mcts.packing_puct_executor as ppe
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)

(
    project_s, wave2_s, continuation_s, f27_s, workplan_s,
    historical_workplan_s, historical_commit_s, ledger_s, roots_s,
    contexts_s, verified_s, packing_features_s, field_s, rotamer_s,
    geometry_s, scaffold_root_s, checkpoint_sha, r7_report_s, r8_report_s,
    packing_executor_s, resumable_wave_s, policy_samples_s,
    ondemand_packing_s, expanded_runner_s, continuation_runner_s, report_s,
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
packing_features_p = Path(packing_features_s)
field_p = Path(field_s)
rotamer_p = Path(rotamer_s)
geometry_p = Path(geometry_s)
scaffold_root = Path(scaffold_root_s)
r7_report_p = Path(r7_report_s)
r8_report_p = Path(r8_report_s)
packing_executor_p = Path(packing_executor_s)
resumable_wave_p = Path(resumable_wave_s)
policy_samples_p = Path(policy_samples_s)
ondemand_packing_p = Path(ondemand_packing_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def safe_source(obj):
    try:
        return inspect.getsource(obj)
    except (OSError, TypeError):
        return "<source unavailable>"


def safe_value(value):
    if value is None or isinstance(value, (str, int, float, bool)):
        return value
    if isinstance(value, dict):
        return {str(k): safe_value(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [safe_value(v) for v in value]
    return repr(value)


def iter_fields(obj):
    seen = set()
    if dataclasses.is_dataclass(obj):
        for field in dataclasses.fields(obj):
            name = field.name
            try:
                value = getattr(obj, name)
            except Exception:
                continue
            seen.add(name)
            yield name, value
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
    # torch tensors without importing torch explicitly.
    detach = getattr(value, "detach", None)
    if callable(detach):
        try:
            return value.detach().cpu().numpy()
        except Exception:
            pass
    if isinstance(value, (list, tuple)) and value:
        try:
            arr = np.asarray(value)
            if arr.dtype.kind in "biuf":
                return arr
        except Exception:
            pass
    return None


def array_summary(path, value):
    arr = as_numpy(value)
    if arr is None or arr.size == 0:
        return None
    if arr.dtype.kind not in "biuf":
        return None
    finite = np.isfinite(arr) if arr.dtype.kind in "f" else np.ones(arr.shape, dtype=bool)
    positive = np.logical_and(finite, arr > 0)
    nonzero = np.logical_and(finite, arr != 0)
    boolean_true = positive if arr.dtype.kind != "b" else arr
    return {
        "path": path,
        "shape": list(arr.shape),
        "dtype": str(arr.dtype),
        "size": int(arr.size),
        "positive_count": int(np.count_nonzero(positive)),
        "nonzero_count": int(np.count_nonzero(nonzero)),
        "true_count": int(np.count_nonzero(boolean_true)),
        "minimum": float(np.nanmin(arr.astype(float))),
        "maximum": float(np.nanmax(arr.astype(float))),
    }


def collect_named_arrays(obj, prefix="", depth=0, max_depth=3):
    rows = []
    if depth > max_depth:
        return rows
    for name, value in iter_fields(obj):
        path = f"{prefix}.{name}" if prefix else name
        summary = array_summary(path, value)
        if summary is not None:
            rows.append(summary)
        if depth < max_depth and not isinstance(
            value, (str, bytes, int, float, bool, type(None), np.ndarray)
        ):
            # Recurse only into model/sample-like objects, not arbitrary modules.
            mod = type(value).__module__
            if (
                mod.startswith("foldbindrl")
                or dataclasses.is_dataclass(value)
                or hasattr(value, "__slots__")
            ):
                rows.extend(collect_named_arrays(
                    value, path, depth + 1, max_depth
                ))
    return rows


wave2 = load(wave2_p)
continuation = load(continuation_p)
f27 = load(f27_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)
ledger = load(ledger_p)
roots = load(roots_p)
verified = load(verified_p)
r7 = load(r7_report_p)
r8 = load(r8_report_p)

if r8.get("classification") != "MULTI_CHILD_EXPAND_CODE_PRESENT_BUT_EFFECTIVE_ACTIONS_COLLAPSE_TO_ONE":
    raise SystemExit("F28_R9_R8_CLASSIFICATION_DIFFERS")
if r7.get("root_portfolio_expansion_capacity") is not True:
    raise SystemExit("F28_R9_R7_UNUSED_ROOT_CAPACITY_DIFFERS")
if wave2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R9_CHECKPOINT_DIFFERS")

# ----------------------------------------------------------------------
# 1. Load the real packing-aware model samples for all packing roots.
# ----------------------------------------------------------------------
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

root_records = {
    str(row["root_id"]): row for row in roots.get("roots", [])
}
if set(root_records) - set(sample_by_root):
    missing = sorted(set(root_records) - set(sample_by_root))
    raise SystemExit(
        "F28_R9_POLICY_SAMPLE_ROOT_COVERAGE_DIFFERS:" + ",".join(missing[:10])
    )

primary_ids = {str(x["root_id"]) for x in workplan["tasks"]}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
current_root_ids = primary_ids | historical_ids
unused_root_ids = set(root_records) - current_root_ids

# Deterministic diverse fresh panel from R7 evidence:
fresh_priority = []
for key in (
    "unused_new_context_root_ids",
    "unused_new_scaffold_root_ids",
    "unused_novel_parent_sequence_root_ids",
    "unused_root_ids",
):
    for rid in r7.get(key, []):
        rid = str(rid)
        if rid in unused_root_ids and rid not in fresh_priority:
            fresh_priority.append(rid)
fresh_panel_ids = fresh_priority[:8]
if len(fresh_panel_ids) < 8:
    for rid in sorted(unused_root_ids):
        if rid not in fresh_panel_ids:
            fresh_panel_ids.append(rid)
        if len(fresh_panel_ids) == 8:
            break
if len(fresh_panel_ids) != 8:
    raise SystemExit("F28_R9_DIVERSE_FRESH_PANEL_COUNT_DIFFERS")

# ----------------------------------------------------------------------
# 2. Discover masks/action tensors actually carried by each sample.
# ----------------------------------------------------------------------
per_root = []
all_field_names = Counter()
for root_id in sorted(sample_by_root):
    sample = sample_by_root[root_id]
    arrays = collect_named_arrays(sample)
    action_like = []
    for row in arrays:
        low = row["path"].lower()
        if any(token in low for token in (
            "mask", "legal", "action", "packing", "policy"
        )):
            action_like.append(row)
            all_field_names[row["path"]] += 1
    per_root.append({
        "root_id": root_id,
        "cohort": (
            "CURRENT_EXHAUSTED" if root_id in current_root_ids
            else "FRESH_PANEL" if root_id in fresh_panel_ids
            else "UNUSED_RESERVE"
        ),
        "action_like_arrays": action_like,
    })

# Pick canonical candidates by semantic name.
paths = sorted(all_field_names)
legal_paths = [
    p for p in paths
    if "legal" in p.lower() and "mask" in p.lower()
]
packing_mask_paths = [
    p for p in paths
    if "packing" in p.lower() and "mask" in p.lower()
]
generic_action_mask_paths = [
    p for p in paths
    if "action" in p.lower() and "mask" in p.lower()
]

def row_path_value(root_row, path):
    for arr in root_row["action_like_arrays"]:
        if arr["path"] == path:
            return arr
    return None


def choose_path(candidates):
    if not candidates:
        return None
    # Prefer a path observed for all roots and with Lx20-like shape.
    scored = []
    for path in candidates:
        rows = [row_path_value(r, path) for r in per_root]
        rows = [x for x in rows if x is not None]
        coverage = len(rows)
        l20 = sum(
            len(x["shape"]) >= 2 and x["shape"][-1] == 20 for x in rows
        )
        scored.append((coverage, l20, path))
    return sorted(scored, reverse=True)[0][2]

legal_path = choose_path(legal_paths or generic_action_mask_paths)
packing_mask_path = choose_path(packing_mask_paths)

def active_count(summary):
    if summary is None:
        return None
    # Boolean/0-1 masks and score masks are both represented by positive_count.
    return int(summary["positive_count"])


def cohort_counts(path, cohort):
    values = []
    if path is None:
        return values
    for row in per_root:
        if row["cohort"] != cohort:
            continue
        summary = row_path_value(row, path)
        if summary is not None:
            values.append(active_count(summary))
    return values


def stats(values):
    if not values:
        return None
    return {
        "count": len(values),
        "minimum": min(values),
        "median": float(statistics.median(values)),
        "mean": float(statistics.mean(values)),
        "maximum": max(values),
        "count_le_1": sum(v <= 1 for v in values),
        "count_ge_4": sum(v >= 4 for v in values),
        "count_ge_8": sum(v >= 8 for v in values),
    }

legal_current = stats(cohort_counts(legal_path, "CURRENT_EXHAUSTED"))
legal_fresh = stats(cohort_counts(legal_path, "FRESH_PANEL"))
packing_current = stats(cohort_counts(
    packing_mask_path, "CURRENT_EXHAUSTED"
))
packing_fresh = stats(cohort_counts(
    packing_mask_path, "FRESH_PANEL"
))

# ----------------------------------------------------------------------
# 3. Exact expand() mechanics and packing-provider call sites.
# ----------------------------------------------------------------------
tree_classes = [
    obj for obj in vars(ppe).values()
    if inspect.isclass(obj)
    and hasattr(obj, "select_leaf")
    and hasattr(obj, "expand")
]
if not tree_classes:
    raise SystemExit("F28_R9_TREE_CLASS_NOT_FOUND")
tree_type = tree_classes[0]
expand_source = safe_source(tree_type.expand)
expand_tree = ast.parse(textwrap.dedent(expand_source))

provider_calls = []
break_rows = []
continue_rows = []
child_write_rows = []
for node in ast.walk(expand_tree):
    if isinstance(node, ast.Call):
        try:
            call_text = ast.unparse(node)
        except Exception:
            call_text = ""
        low = call_text.lower()
        if "packing" in low or "provider" in low or "proposal" in low:
            provider_calls.append({
                "lineno": getattr(node, "lineno", None),
                "call": call_text,
            })
    elif isinstance(node, ast.Break):
        break_rows.append({"lineno": node.lineno})
    elif isinstance(node, ast.Continue):
        continue_rows.append({"lineno": node.lineno})
    elif isinstance(node, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
        try:
            text = ast.unparse(node)
        except Exception:
            text = ""
        if "children" in text:
            child_write_rows.append({
                "lineno": getattr(node, "lineno", None),
                "source": text,
            })

expand_lines = expand_source.splitlines()
control_excerpts = []
interesting_lines = set()
for row in provider_calls + break_rows + continue_rows + child_write_rows:
    if row.get("lineno") is not None:
        interesting_lines.add(int(row["lineno"]))
for lineno in sorted(interesting_lines):
    lo = max(1, lineno - 4)
    hi = min(len(expand_lines), lineno + 5)
    control_excerpts.append({
        "center_lineno": lineno,
        "source": "\n".join(
            f"{i}:{expand_lines[i-1]}" for i in range(lo, hi + 1)
        ),
    })

# Exact runners: how tree configuration is instantiated.
expanded_runner_source = expanded_runner_p.read_text(encoding="utf-8")
continuation_runner_source = continuation_runner_p.read_text(encoding="utf-8")
constructor_excerpts = []
for label, source in (
    ("expanded_runner", expanded_runner_source),
    ("continuation_runner", continuation_runner_source),
):
    lines = source.splitlines()
    for i, line in enumerate(lines):
        if "PackingPUCTTree(" in line:
            lo, hi = max(0, i - 8), min(len(lines), i + 25)
            constructor_excerpts.append({
                "source_file": label,
                "lineno": i + 1,
                "source": "\n".join(
                    f"{j+1}:{lines[j]}" for j in range(lo, hi)
                ),
            })

# ----------------------------------------------------------------------
# 4. Classification.
# ----------------------------------------------------------------------
def median_or_none(s):
    return None if s is None else s["median"]

legal_fresh_median = median_or_none(legal_fresh)
packing_fresh_median = median_or_none(packing_fresh)

if (
    legal_fresh_median is not None
    and legal_fresh_median <= 1
):
    classification = "LEGAL_ACTION_MASK_COLLAPSE_TO_ONE_OR_ZERO"
    next_action = "AUDIT_LEGAL_MASK_CONSTRUCTION_AND_RESIDUE_ROLE_CONSTRAINTS"
elif (
    legal_fresh_median is not None
    and legal_fresh_median >= 4
    and packing_fresh_median is not None
    and packing_fresh_median <= 1
):
    classification = "PACKING_MASK_COLLAPSE_AFTER_LEGAL_ACTION_STAGE"
    next_action = "AUDIT_PACKING_MASK_AND_ON_DEMAND_ACCEPTANCE_PER_ACTION"
elif (
    legal_fresh_median is not None
    and legal_fresh_median >= 4
    and (
        packing_fresh_median is None
        or packing_fresh_median >= 4
    )
):
    classification = "MASKS_RETAIN_MULTIPLE_ACTIONS_BUT_RUNTIME_EXPANSION_YIELDS_ONE_CHILD"
    next_action = "INSTRUMENT_EPHEMERAL_EXPAND_PROVIDER_ACCEPT_REJECT_COUNTS"
else:
    classification = "ACTION_MASK_COLLAPSE_LOCATION_REQUIRES_FIELD_LEVEL_REVIEW"
    next_action = "REVIEW_R9_DISCOVERED_ACTION_MASK_FIELDS"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "wave2_sha256": wave2_p.stem,
    "source_f27_commit_sha256": f27_p.stem,
    "candidate_ledger_sha256": ledger_p.stem,
    "checkpoint_sha256": checkpoint_sha,
    "r8_classification": r8["classification"],
    "packing_root_count": len(root_records),
    "policy_sample_count": len(sample_by_root),
    "current_exhausted_root_count": len(current_root_ids),
    "unused_root_count": len(unused_root_ids),
    "fresh_panel_root_ids": fresh_panel_ids,
    "discovered_action_array_paths": paths,
    "legal_mask_candidate_paths": legal_paths,
    "packing_mask_candidate_paths": packing_mask_paths,
    "generic_action_mask_candidate_paths": generic_action_mask_paths,
    "selected_legal_mask_path": legal_path,
    "selected_packing_mask_path": packing_mask_path,
    "legal_action_count_current_exhausted": legal_current,
    "legal_action_count_fresh_panel": legal_fresh,
    "packing_action_count_current_exhausted": packing_current,
    "packing_action_count_fresh_panel": packing_fresh,
    "per_root_action_arrays": per_root,
    "expand_provider_calls": provider_calls,
    "expand_break_rows": break_rows,
    "expand_continue_rows": continue_rows,
    "expand_child_write_rows": child_write_rows,
    "expand_control_excerpts": control_excerpts,
    "packing_puct_constructor_excerpts": constructor_excerpts,
    "expand_source": expand_source,
    "classification": classification,
    "next_action": next_action,
    "production_source_sha256": {
        "packing_puct_executor":
            __import__("hashlib").sha256(
                packing_executor_p.read_bytes()
            ).hexdigest(),
        "resumable_search_wave":
            __import__("hashlib").sha256(
                resumable_wave_p.read_bytes()
            ).hexdigest(),
        "packing_aware_policy_value":
            __import__("hashlib").sha256(
                policy_samples_p.read_bytes()
            ).hexdigest(),
        "on_demand_rotamer_packing":
            __import__("hashlib").sha256(
                ondemand_packing_p.read_bytes()
            ).hexdigest(),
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

print("F28_R9_AUDIT=PASS")
print("PACKING_ROOT_COUNT=", len(root_records))
print("POLICY_SAMPLE_COUNT=", len(sample_by_root))
print("CURRENT_EXHAUSTED_ROOT_COUNT=", len(current_root_ids))
print("UNUSED_ROOT_COUNT=", len(unused_root_ids))
print("FRESH_PANEL_ROOT_IDS=", ",".join(fresh_panel_ids))
print("SELECTED_LEGAL_MASK_PATH=", legal_path)
print("SELECTED_PACKING_MASK_PATH=", packing_mask_path)

def print_stats(prefix, value):
    if value is None:
        print(prefix + "_AVAILABLE=false")
        return
    print(prefix + "_AVAILABLE=true")
    for key in ("count", "minimum", "median", "mean", "maximum", "count_le_1", "count_ge_4", "count_ge_8"):
        print(prefix + "_" + key.upper() + "=", value[key])

print_stats("LEGAL_CURRENT", legal_current)
print_stats("LEGAL_FRESH", legal_fresh)
print_stats("PACKING_CURRENT", packing_current)
print_stats("PACKING_FRESH", packing_fresh)
print("EXPAND_PROVIDER_CALL_COUNT=", len(provider_calls))
print("EXPAND_BREAK_COUNT=", len(break_rows))
print("EXPAND_CONTINUE_COUNT=", len(continue_rows))
print("EXPAND_CHILD_WRITE_COUNT=", len(child_write_rows))
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R9_STATUS=FAIL"
            echo "REASON=LEGAL_PACKING_ACTION_COLLAPSE_AUDIT_FAILED"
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

    local classification next_action samples current unused panel legal_path packing_path
    local lc_av lc_min lc_med lc_max lf_av lf_min lf_med lf_max
    local pc_av pc_min pc_med pc_max pf_av pf_min pf_med pf_max
    local provider_calls breaks continues writes

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    samples="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["policy_sample_count"])' "$report")"
    current="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["current_exhausted_root_count"])' "$report")"
    unused="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["unused_root_count"])' "$report")"
    panel="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(",".join(d["fresh_panel_root_ids"]))' "$report")"
    legal_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["selected_legal_mask_path"])' "$report")"
    packing_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["selected_packing_mask_path"])' "$report")"

    "$python_bin" - "$report" >"$log_root/120F28_R9_stats.env" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for key,prefix in (
    ("legal_action_count_current_exhausted","LC"),
    ("legal_action_count_fresh_panel","LF"),
    ("packing_action_count_current_exhausted","PC"),
    ("packing_action_count_fresh_panel","PF"),
):
    value=d[key]
    if value is None:
        print(f"{prefix}_AV=false")
        print(f"{prefix}_MIN=NA")
        print(f"{prefix}_MED=NA")
        print(f"{prefix}_MAX=NA")
    else:
        print(f"{prefix}_AV=true")
        print(f"{prefix}_MIN={value['minimum']}")
        print(f"{prefix}_MED={value['median']}")
        print(f"{prefix}_MAX={value['maximum']}")
print("PROVIDER_CALLS="+str(len(d["expand_provider_calls"])))
print("BREAKS="+str(len(d["expand_break_rows"])))
print("CONTINUES="+str(len(d["expand_continue_rows"])))
print("WRITES="+str(len(d["expand_child_write_rows"])))
PY
    # shellcheck disable=SC1090
    source "$log_root/120F28_R9_stats.env"
    rm -f "$log_root/120F28_R9_stats.env"

    {
        echo "STAGE_120F28_R9_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "POLICY_SAMPLE_COUNT=$samples"
        echo "CURRENT_EXHAUSTED_ROOT_COUNT=$current"
        echo "UNUSED_ROOT_COUNT=$unused"
        echo "FRESH_PANEL_ROOT_IDS=$panel"
        echo "SELECTED_LEGAL_MASK_PATH=$legal_path"
        echo "SELECTED_PACKING_MASK_PATH=$packing_path"
        echo "LEGAL_CURRENT_AVAILABLE=$LC_AV"
        echo "LEGAL_CURRENT_MIN=$LC_MIN"
        echo "LEGAL_CURRENT_MEDIAN=$LC_MED"
        echo "LEGAL_CURRENT_MAX=$LC_MAX"
        echo "LEGAL_FRESH_AVAILABLE=$LF_AV"
        echo "LEGAL_FRESH_MIN=$LF_MIN"
        echo "LEGAL_FRESH_MEDIAN=$LF_MED"
        echo "LEGAL_FRESH_MAX=$LF_MAX"
        echo "PACKING_CURRENT_AVAILABLE=$PC_AV"
        echo "PACKING_CURRENT_MIN=$PC_MIN"
        echo "PACKING_CURRENT_MEDIAN=$PC_MED"
        echo "PACKING_CURRENT_MAX=$PC_MAX"
        echo "PACKING_FRESH_AVAILABLE=$PF_AV"
        echo "PACKING_FRESH_MIN=$PF_MIN"
        echo "PACKING_FRESH_MEDIAN=$PF_MED"
        echo "PACKING_FRESH_MAX=$PF_MAX"
        echo "EXPAND_PROVIDER_CALL_COUNT=$PROVIDER_CALLS"
        echo "EXPAND_BREAK_COUNT=$BREAKS"
        echo "EXPAND_CONTINUE_COUNT=$CONTINUES"
        echo "EXPAND_CHILD_WRITE_COUNT=$WRITES"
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
