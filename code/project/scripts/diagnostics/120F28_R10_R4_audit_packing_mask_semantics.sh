#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R4
# Read-only semantic audit of packing_action_mask and the expand() pre-provider
# committed-position guard.
#
# Why this stage exists:
#   R10_R3 proved that provider feasibility is high (15/17 = 88.2%) and that
#   20/37 masked actions were never sent to provider.evaluate().
#   However, R10_R2 intentionally used packing_action_mask as probability
#   support. Before treating those 20 actions as "lost legal branches", we must
#   verify what packing_action_mask actually means in production.
#
# This audit answers:
#   1) Is packing_action_mask a hard action-legality mask, or a packing-feature
#      availability/support tensor supplied to the Policy-Value model?
#   2) Where is it constructed and consumed?
#   3) Does PackingPUCTTree.expand() consume it directly? (expected: no)
#   4) Do its positive coordinates overlap seed/committed mutation positions,
#      explaining the pre-provider `position in committed` skips observed in R10_R3?
#   5) What exact runtime encode_leaf/infer_batch path should be used for the next
#      scientifically valid expansion-width probe?
#
# Safety:
#   READ_ONLY, CPU only, no model inference, no provider execution, no project
#   cache/tree/ledger writes, no source modification.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R4_audit_packing_mask_semantics.sh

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
    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local contexts_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local packing_features_sha=5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9
    local field_sha=de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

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

    local r9_report="$log_root/120F28_R9_legal_packing_action_collapse.json"
    local r10r1_report="$log_root/120F28_R10_R1_exact_runtime_expansion_path.json"
    local r10r2_report="$log_root/120F28_R10_R2_root_expand_boundary.json"
    local r10r3_report="$log_root/120F28_R10_R3_expand_control_flow.json"

    local src_root="$project/src/foldbindrl"
    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local policy_value="$project/src/foldbindrl/model/packing_aware_policy_value.py"
    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R10_R4_packing_mask_semantics.log"
    local report="$log_root/120F28_R10_R4_packing_mask_semantics.json"
    local summary="$log_root/120F28_R10_R4_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$workplan" \
        "$historical_workplan" "$historical_commit" "$ledger" "$roots" \
        "$contexts" "$verified" "$packing_features" "$field" \
        "$r9_report" "$r10r1_report" "$r10r2_report" "$r10r3_report" \
        "$src_root" "$packing_executor" "$policy_value" \
        "$expanded_runner" "$continuation_runner"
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
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R4_STATUS=FAIL"
            echo "REASON=PACKING_MASK_SEMANTICS_AUDIT_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$src_root" "$packing_executor" "$policy_value" \
        "$expanded_runner" "$continuation_runner" \
        "$workplan" "$historical_workplan" "$historical_commit" \
        "$roots" "$contexts" "$verified" "$packing_features" "$field" \
        "$r9_report" "$r10r1_report" "$r10r2_report" "$r10r3_report" \
        "$checkpoint_sha" "$report" >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import dataclasses
import hashlib
import inspect
import json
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
    project_s, src_root_s, packing_executor_s, policy_value_s,
    expanded_runner_s, continuation_runner_s,
    workplan_s, historical_workplan_s, historical_commit_s,
    roots_s, contexts_s, verified_s, packing_features_s, field_s,
    r9_report_s, r10r1_report_s, r10r2_report_s, r10r3_report_s,
    checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
src_root = Path(src_root_s)
packing_executor_p = Path(packing_executor_s)
policy_value_p = Path(policy_value_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
workplan_p = Path(workplan_s)
historical_workplan_p = Path(historical_workplan_s)
historical_commit_p = Path(historical_commit_s)
roots_p = Path(roots_s)
contexts_p = Path(contexts_s)
verified_p = Path(verified_s)
packing_features_p = Path(packing_features_s)
field_p = Path(field_s)
r9_p = Path(r9_report_s)
r10r1_p = Path(r10r1_report_s)
r10r2_p = Path(r10r2_report_s)
r10r3_p = Path(r10r3_report_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def read(path):
    return path.read_text(encoding="utf-8")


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


def find_mask(obj, token, prefix="", depth=0):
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
                matches.extend(find_mask(value, token, path, depth + 1))
    return matches


def select_l20(matches):
    if not matches:
        return None, None
    matches = list(matches)
    matches.sort(
        key=lambda x: (
            int(x[1].ndim >= 2 and x[1].shape[-1] == 20),
            x[1].size,
        ),
        reverse=True,
    )
    return matches[0]


def positive_coords(arr):
    a = np.asarray(arr)
    if a.ndim < 2 or a.shape[-1] != 20:
        return []
    idx = np.argwhere(a > 0)
    return [(int(row[-2]), int(row[-1])) for row in idx]


def diff_positions(parent, sequence):
    n = min(len(parent), len(sequence))
    out = [i for i in range(n) if parent[i] != sequence[i]]
    out.extend(range(n, max(len(parent), len(sequence))))
    return out


r9 = load(r9_p)
r10r1 = load(r10r1_p)
r10r2 = load(r10r2_p)
r10r3 = load(r10r3_p)
roots = load(roots_p)
workplan = load(workplan_p)
historical_workplan = load(historical_workplan_p)
historical_commit = load(historical_commit_p)

if r10r3.get("classification") != \
        "PRIMARY_PRE_PROVIDER_PROPOSAL_LOSS_PLUS_MINOR_PACKING_REJECTION":
    raise SystemExit("F28_R10_R4_R10_R3_CLASSIFICATION_DIFFERS")
if r10r2.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R4_CHECKPOINT_DIFFERS")

# ------------------------------------------------------------------
# 1. All packing_action_mask references in src/foldbindrl.
# ------------------------------------------------------------------
mask_references = []
definition_references = []
consumer_references = []
for path in sorted(src_root.rglob("*.py")):
    source = read(path)
    if "packing_action_mask" not in source:
        continue
    lines = source.splitlines()
    try:
        tree = ast.parse(source)
    except SyntaxError:
        tree = None
    for i, line in enumerate(lines, 1):
        if "packing_action_mask" not in line:
            continue
        lo = max(1, i - 4)
        hi = min(len(lines), i + 4)
        excerpt = "\n".join(
            f"{j}:{lines[j-1]}" for j in range(lo, hi + 1)
        )
        row = {
            "path": str(path),
            "lineno": i,
            "line": line.strip(),
            "excerpt": excerpt,
        }
        mask_references.append(row)
        low = line.lower()
        if any(token in low for token in (
            "packing_action_mask =", "packing_action_mask:",
            '"packing_action_mask"', "'packing_action_mask'",
        )):
            definition_references.append(row)
        if any(token in low for token in (
            "* packing_action_mask",
            "packing_action_mask *",
            "masked_fill",
            "where(",
            "logit",
            "probab",
            "policy",
            "legal",
        )):
            consumer_references.append(row)

# Exact executor use/non-use.
tree_classes = [
    obj for obj in vars(ppe).values()
    if inspect.isclass(obj)
    and hasattr(obj, "expand")
    and hasattr(obj, "select_leaf")
]
if not tree_classes:
    raise SystemExit("F28_R10_R4_TREE_CLASS_NOT_FOUND")
tree_type = tree_classes[0]
expand_source = inspect.getsource(tree_type.expand)
expand_uses_packing_action_mask = "packing_action_mask" in expand_source
expand_uses_probabilities = "probabilities" in expand_source

# ------------------------------------------------------------------
# 2. Exact production runner encode_leaf/infer_batch call graph.
# ------------------------------------------------------------------
def analyze_runner(path):
    source = read(path)
    tree = ast.parse(source)
    rows = {
        "path": str(path),
        "imports": [],
        "function_defs": [],
        "encode_leaf_defs": [],
        "infer_batch_defs": [],
        "relevant_calls": [],
    }
    lines = source.splitlines()
    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom):
            rows["imports"].append({
                "lineno": node.lineno,
                "module": node.module,
                "names": [x.name for x in node.names],
            })
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            lo = node.lineno
            hi = getattr(node, "end_lineno", node.lineno)
            text = "\n".join(lines[lo-1:hi])
            entry = {
                "name": node.name,
                "lineno": lo,
                "end_lineno": hi,
                "source": text,
            }
            rows["function_defs"].append(entry)
            if "encode" in node.name.lower() and "leaf" in node.name.lower():
                rows["encode_leaf_defs"].append(entry)
            if "infer" in node.name.lower() and "batch" in node.name.lower():
                rows["infer_batch_defs"].append(entry)
        elif isinstance(node, ast.Call):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            if any(token in text.lower() for token in (
                "execute_resumable_search_wave",
                "dynamicpackingsampleencoder",
                ".encode(",
                "infer_batch",
                "packing_action_mask",
                "legal_action_mask",
            )):
                rows["relevant_calls"].append({
                    "lineno": node.lineno,
                    "call": text[:4000],
                })
    return rows

expanded_runner_analysis = analyze_runner(expanded_runner_p)
continuation_runner_analysis = analyze_runner(continuation_runner_p)

# ------------------------------------------------------------------
# 3. Real mask-coordinate overlap with root committed/seed positions.
# ------------------------------------------------------------------
root_by_id = {str(x["root_id"]): x for x in roots["roots"]}

primary_ids = {str(x["root_id"]) for x in workplan["tasks"]}
historical_ids = {
    str(x["root_id"]) for x in historical_commit["output_tree_snapshots"]
}
current_ids = primary_ids | historical_ids

fresh_ids = [str(x) for x in r9.get("fresh_panel_root_ids", [])]
audit_ids = sorted(current_ids | set(fresh_ids))

samples = load_real_packing_policy_value_samples(
    context_artifact=contexts_p,
    verified_context_artifact=verified_p,
    packing_seed_root_artifact=roots_p,
    packing_feature_artifact=packing_features_p,
    field_artifact=field_p,
    scaffold_root=project / "resources" / "scaffold_library" / "raw" / "cao_2021" / "scaffolds",
)
sample_by_root = {}
for sample in samples:
    base = getattr(sample, "base", sample)
    rid = getattr(base, "root_id", None)
    if rid is None:
        rid = getattr(sample, "root_id", None)
    if rid is not None:
        sample_by_root[str(rid)] = sample

per_root = []
total_positive = 0
total_on_seed_mut = 0
total_on_packing_assignment = 0
total_on_parent_diff = 0

for rid in audit_ids:
    if rid not in root_by_id or rid not in sample_by_root:
        continue
    root = root_by_id[rid]
    sample = sample_by_root[rid]
    packing_path, packing_mask = select_l20(
        find_mask(sample, "packing_action_mask")
    )
    legal_path, legal_mask = select_l20(
        find_mask(sample, "legal_action_mask")
    )
    coords = positive_coords(packing_mask) if packing_mask is not None else []

    seed_positions = {
        int(x) for x in root.get("seed_mutation_positions_zero_based", [])
    }
    packing_positions = {
        int(x[0]) for x in root.get("packing_assignments", [])
        if isinstance(x, (list, tuple)) and len(x) >= 1
    }
    parent = str(root.get("parent_sequence", ""))
    sequence = str(root.get("sequence", ""))
    parent_diff = set(diff_positions(parent, sequence))

    positions = [p for p, aa in coords]
    on_seed = sum(p in seed_positions for p in positions)
    on_packing = sum(p in packing_positions for p in positions)
    on_diff = sum(p in parent_diff for p in positions)

    total_positive += len(coords)
    total_on_seed_mut += on_seed
    total_on_packing_assignment += on_packing
    total_on_parent_diff += on_diff

    per_root.append({
        "root_id": rid,
        "cohort": (
            "CURRENT" if rid in current_ids else "FRESH_PANEL"
        ),
        "packing_mask_path": packing_path,
        "packing_positive_count": len(coords),
        "packing_positive_coordinates": coords,
        "packing_positive_positions": sorted(set(positions)),
        "legal_mask_path": legal_path,
        "legal_positive_count": (
            None if legal_mask is None
            else int(np.count_nonzero(np.asarray(legal_mask) > 0))
        ),
        "seed_mutation_positions": sorted(seed_positions),
        "packing_assignment_positions": sorted(packing_positions),
        "parent_sequence_diff_positions": sorted(parent_diff),
        "packing_actions_on_seed_mutation_positions": on_seed,
        "packing_actions_on_packing_assignment_positions": on_packing,
        "packing_actions_on_parent_diff_positions": on_diff,
    })

seed_overlap_fraction = (
    total_on_seed_mut / total_positive if total_positive else None
)
packing_overlap_fraction = (
    total_on_packing_assignment / total_positive if total_positive else None
)
diff_overlap_fraction = (
    total_on_parent_diff / total_positive if total_positive else None
)

# ------------------------------------------------------------------
# 4. Infer semantics conservatively from code references + overlap.
# ------------------------------------------------------------------
# A hard action mask should normally appear in logits/probability masking or in
# expand/action selection itself. A feature-support tensor may be concatenated or
# carried as an input but not used to suppress policy logits.
hard_mask_evidence = any(
    any(token in row["excerpt"].lower() for token in (
        "masked_fill",
        "where(",
        "-inf",
        "policy_logits",
        "logits",
    ))
    for row in mask_references
)
feature_evidence = any(
    any(token in row["excerpt"].lower() for token in (
        "packing_action_features",
        "packing_feature",
        "action_features",
        "concatenate",
        "concat",
        "np.concatenate",
        "torch.cat",
        "feature",
    ))
    for row in mask_references
)

high_committed_overlap = (
    max(
        x for x in (
            seed_overlap_fraction,
            packing_overlap_fraction,
            diff_overlap_fraction,
        )
        if x is not None
    ) >= 0.50
    if total_positive else False
)

if (
    not expand_uses_packing_action_mask
    and feature_evidence
    and not hard_mask_evidence
):
    classification = "PACKING_ACTION_MASK_IS_MODEL_FEATURE_SUPPORT_NOT_HARD_EXPANSION_MASK"
    next_action = "PROBE_EXACT_PRODUCTION_POLICY_PROBABILITIES_WITH_REAL_ENCODE_LEAF_PATH"
elif (
    not expand_uses_packing_action_mask
    and high_committed_overlap
    and not hard_mask_evidence
):
    classification = "PACKING_ACTION_MASK_NOT_EXPAND_MASK_AND_OVERLAPS_COMMITTED_POSITIONS"
    next_action = "PROBE_EXACT_PRODUCTION_POLICY_PROBABILITIES_WITH_REAL_ENCODE_LEAF_PATH"
elif hard_mask_evidence:
    classification = "PACKING_ACTION_MASK_PARTICIPATES_IN_POLICY_MASKING"
    next_action = "AUDIT_EXACT_POLICY_MASK_COMPOSITION_AND_COMMITTED_POSITION_FILTER"
else:
    classification = "PACKING_ACTION_MASK_SEMANTICS_REQUIRE_RUNTIME_CALL_GRAPH_CONFIRMATION"
    next_action = "REVIEW_R10_R4_REFERENCES_AND_RUNNER_ENCODER_SOURCE"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "r10_r3_classification": r10r3.get("classification"),
    "packing_action_mask_reference_count": len(mask_references),
    "packing_action_mask_references": mask_references,
    "definition_reference_count": len(definition_references),
    "consumer_reference_count": len(consumer_references),
    "hard_policy_mask_evidence_present": hard_mask_evidence,
    "packing_feature_evidence_present": feature_evidence,
    "expand_uses_packing_action_mask": expand_uses_packing_action_mask,
    "expand_uses_probabilities": expand_uses_probabilities,
    "total_audited_root_count": len(per_root),
    "total_packing_mask_positive_actions": total_positive,
    "packing_actions_on_seed_mutation_positions":
        total_on_seed_mut,
    "packing_actions_on_packing_assignment_positions":
        total_on_packing_assignment,
    "packing_actions_on_parent_sequence_diff_positions":
        total_on_parent_diff,
    "seed_mutation_overlap_fraction": seed_overlap_fraction,
    "packing_assignment_overlap_fraction": packing_overlap_fraction,
    "parent_diff_overlap_fraction": diff_overlap_fraction,
    "high_committed_overlap": high_committed_overlap,
    "per_root": per_root,
    "expanded_runner_analysis": expanded_runner_analysis,
    "continuation_runner_analysis": continuation_runner_analysis,
    "classification": classification,
    "next_action": next_action,
    "source_sha256": {
        "packing_puct_executor":
            hashlib.sha256(packing_executor_p.read_bytes()).hexdigest(),
        "packing_aware_policy_value":
            hashlib.sha256(policy_value_p.read_bytes()).hexdigest(),
        "expanded_runner":
            hashlib.sha256(expanded_runner_p.read_bytes()).hexdigest(),
        "continuation_runner":
            hashlib.sha256(continuation_runner_p.read_bytes()).hexdigest(),
    },
    "gpu_used": False,
    "production_code_modified": False,
    "project_cache_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_artifact_modified": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R10_R4_AUDIT=PASS")
print("PACKING_ACTION_MASK_REFERENCE_COUNT=", len(mask_references))
print("DEFINITION_REFERENCE_COUNT=", len(definition_references))
print("CONSUMER_REFERENCE_COUNT=", len(consumer_references))
print("HARD_POLICY_MASK_EVIDENCE_PRESENT=", hard_mask_evidence)
print("PACKING_FEATURE_EVIDENCE_PRESENT=", feature_evidence)
print("EXPAND_USES_PACKING_ACTION_MASK=", expand_uses_packing_action_mask)
print("EXPAND_USES_PROBABILITIES=", expand_uses_probabilities)
print("TOTAL_AUDITED_ROOT_COUNT=", len(per_root))
print("TOTAL_PACKING_MASK_POSITIVE_ACTIONS=", total_positive)
print(
    "PACKING_ACTIONS_ON_SEED_MUTATION_POSITIONS=",
    total_on_seed_mut,
)
print(
    "PACKING_ACTIONS_ON_PACKING_ASSIGNMENT_POSITIONS=",
    total_on_packing_assignment,
)
print(
    "PACKING_ACTIONS_ON_PARENT_SEQUENCE_DIFF_POSITIONS=",
    total_on_parent_diff,
)
print("SEED_MUTATION_OVERLAP_FRACTION=", seed_overlap_fraction)
print("PACKING_ASSIGNMENT_OVERLAP_FRACTION=", packing_overlap_fraction)
print("PARENT_DIFF_OVERLAP_FRACTION=", diff_overlap_fraction)
print("HIGH_COMMITTED_OVERLAP=", high_committed_overlap)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R4_STATUS=FAIL"
            echo "REASON=PACKING_MASK_SEMANTICS_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "CANDIDATE_LEDGER_UNCHANGED=true"
            echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action refs defs consumers hard feature expand_mask expand_probs roots positives
    local on_seed on_pack on_diff seed_frac pack_frac diff_frac overlap

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    refs="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["packing_action_mask_reference_count"])' "$report")"
    defs="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["definition_reference_count"])' "$report")"
    consumers="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["consumer_reference_count"])' "$report")"
    hard="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["hard_policy_mask_evidence_present"]).lower())' "$report")"
    feature="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["packing_feature_evidence_present"]).lower())' "$report")"
    expand_mask="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_uses_packing_action_mask"]).lower())' "$report")"
    expand_probs="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["expand_uses_probabilities"]).lower())' "$report")"
    roots="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_audited_root_count"])' "$report")"
    positives="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["total_packing_mask_positive_actions"])' "$report")"
    on_seed="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["packing_actions_on_seed_mutation_positions"])' "$report")"
    on_pack="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["packing_actions_on_packing_assignment_positions"])' "$report")"
    on_diff="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["packing_actions_on_parent_sequence_diff_positions"])' "$report")"
    seed_frac="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["seed_mutation_overlap_fraction"])' "$report")"
    pack_frac="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["packing_assignment_overlap_fraction"])' "$report")"
    diff_frac="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["parent_diff_overlap_fraction"])' "$report")"
    overlap="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["high_committed_overlap"]).lower())' "$report")"

    {
        echo "STAGE_120F28_R10_R4_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "PACKING_ACTION_MASK_REFERENCE_COUNT=$refs"
        echo "DEFINITION_REFERENCE_COUNT=$defs"
        echo "CONSUMER_REFERENCE_COUNT=$consumers"
        echo "HARD_POLICY_MASK_EVIDENCE_PRESENT=$hard"
        echo "PACKING_FEATURE_EVIDENCE_PRESENT=$feature"
        echo "EXPAND_USES_PACKING_ACTION_MASK=$expand_mask"
        echo "EXPAND_USES_PROBABILITIES=$expand_probs"
        echo "TOTAL_AUDITED_ROOT_COUNT=$roots"
        echo "TOTAL_PACKING_MASK_POSITIVE_ACTIONS=$positives"
        echo "PACKING_ACTIONS_ON_SEED_MUTATION_POSITIONS=$on_seed"
        echo "PACKING_ACTIONS_ON_PACKING_ASSIGNMENT_POSITIONS=$on_pack"
        echo "PACKING_ACTIONS_ON_PARENT_SEQUENCE_DIFF_POSITIONS=$on_diff"
        echo "SEED_MUTATION_OVERLAP_FRACTION=$seed_frac"
        echo "PACKING_ASSIGNMENT_OVERLAP_FRACTION=$pack_frac"
        echo "PARENT_DIFF_OVERLAP_FRACTION=$diff_frac"
        echo "HIGH_COMMITTED_OVERLAP=$overlap"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
