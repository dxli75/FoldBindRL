#!/usr/bin/env bash
# Stage 120F30E_R9F_C3_R8C3A
# Read-only audit of exact production-MCTS workplan task identity and fingerprint
# recomputation boundaries before constructing any Fresh8 candidate-bound workplan.

set -uo pipefail

STAGE="120F30E_R9F_C3_R8C3A"
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
REPORT="${TMP_ROOT}/${STAGE}_exact_workplan_task_identity_recomputation_boundary.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_workplan_task_identity_recomputation_boundary.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_workplan_task_identity_recomputation_boundary.log"

mkdir -p "$TMP_ROOT"
: > "$LOG"

fail() {
  local rc="${1:-1}"
  local msg="${2:-UNKNOWN_FAILURE}"
  printf 'STAGE_%s_STATUS=FAIL\n' "$STAGE"
  printf 'RC=%s\n' "$rc"
  printf 'FAILURE=%s\n' "$msg"
  printf 'REPORT=%s\n' "$REPORT"
  printf 'DETAILS=%s\n' "$DETAILS"
  printf 'LOG=%s\n' "$LOG"
  exit "$rc"
}

[[ -d "$PROJECT" ]] || fail 2 "PROJECT_NOT_FOUND:$PROJECT"
[[ -x "$PYTHON" ]] || fail 3 "PYTHON_NOT_EXECUTABLE:$PYTHON"

cd "$PROJECT" || fail 4 "CANNOT_CD_PROJECT"

export PYTHONDONTWRITEBYTECODE=1
export CUDA_VISIBLE_DEVICES=""

"$PYTHON" - "$PROJECT" "$REPORT" "$DETAILS" >"$LOG" 2>&1 <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
report_path = Path(sys.argv[2])
details_path = Path(sys.argv[3])

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
PARENT_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
PACKING_ROOT_SHA = "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
FRESH8 = [
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
]
FROZEN = {
    "root_count": 8,
    "simulations_per_root": 32,
    "c_puct": 2.5,
    "maximum_branching": 4,
    "maximum_on_demand_proposals": 8,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "on_demand_proposal_multiplier": 2,
    "dirichlet_alpha": 0.3,
    "dirichlet_fraction": 0.25,
    "seed": 20260812,
    "fresh_tree_only": True,
    "online_sidechain_packing_required": True,
    "terminal_evaluation_enabled": False,
    "native_backup_enabled": False,
    "training_enabled": False,
    "promotion_enabled": False,
}

candidate_path = project / "checkpoints" / "packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
workplan_dir = project / "cache" / "production_mcts_workplans"
r8c3_report = Path("/tmp/a_x/120F30E_R9F_C3_R8C3_exact_fresh_candidate_workplan_rebinding_contract.json")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def canon_sha(obj: Any) -> str:
    raw = json.dumps(obj, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


def iter_values(obj: Any):
    if isinstance(obj, dict):
        for v in obj.values():
            yield from iter_values(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from iter_values(v)
    else:
        yield obj


def flatten(obj: Any, prefix: str = "") -> dict[str, Any]:
    out: dict[str, Any] = {}
    if isinstance(obj, dict):
        for k in sorted(obj):
            p = f"{prefix}.{k}" if prefix else str(k)
            out.update(flatten(obj[k], p))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            p = f"{prefix}[{i}]"
            out.update(flatten(v, p))
    else:
        out[prefix] = obj
    return out


def root_ids_in_task(task: Any) -> list[str]:
    vals = {v for v in iter_values(task) if isinstance(v, str)}
    return [r for r in FRESH8 if r in vals]


def changed_paths(a: Any, b: Any) -> list[dict[str, Any]]:
    fa, fb = flatten(a), flatten(b)
    keys = sorted(set(fa) | set(fb))
    rows = []
    for k in keys:
        va, vb = fa.get(k, "__MISSING__"), fb.get(k, "__MISSING__")
        if va != vb:
            rows.append({"path": k, "a": va, "b": vb})
    return rows

errors: list[str] = []
if not candidate_path.is_file():
    errors.append(f"CANDIDATE_NOT_FOUND:{candidate_path}")
elif sha256_file(candidate_path) != CANDIDATE_SHA:
    errors.append("CANDIDATE_SHA_MISMATCH")
if not workplan_dir.is_dir():
    errors.append(f"WORKPLAN_DIR_NOT_FOUND:{workplan_dir}")
if not r8c3_report.is_file():
    errors.append(f"R8C3_REPORT_NOT_FOUND:{r8c3_report}")

r8c3 = {}
if r8c3_report.is_file():
    try:
        r8c3 = json.loads(r8c3_report.read_text())
    except Exception as exc:
        errors.append(f"R8C3_REPORT_PARSE_ERROR:{type(exc).__name__}:{exc}")

# ---------------- Workplan structural comparison ----------------
workplans: list[dict[str, Any]] = []
if workplan_dir.is_dir():
    for p in sorted(workplan_dir.glob("*.json")):
        try:
            obj = json.loads(p.read_text())
        except Exception:
            continue
        tasks = obj.get("tasks")
        if not isinstance(tasks, list):
            continue
        root_map: dict[str, list[int]] = defaultdict(list)
        for idx, task in enumerate(tasks):
            for root_id in root_ids_in_task(task):
                root_map[root_id].append(idx)
        if set(root_map) == set(FRESH8):
            workplans.append({
                "path": str(p.relative_to(project)),
                "sha256": sha256_file(p),
                "checkpoint_sha256": obj.get("checkpoint_sha256"),
                "model_state_fingerprint": obj.get("model_state_fingerprint"),
                "search_config_fingerprint": obj.get("search_config_fingerprint"),
                "workplan_fingerprint": obj.get("workplan_fingerprint"),
                "search_config": obj.get("search_config"),
                "task_count": len(tasks),
                "root_map": {k: v for k, v in sorted(root_map.items())},
                "obj": obj,
            })

# Compare exact Fresh8 task records across all matching workplans.
root_variants: dict[str, list[dict[str, Any]]] = {}
for root in FRESH8:
    rows = []
    for wp in workplans:
        idxs = wp["root_map"].get(root, [])
        for idx in idxs:
            task = wp["obj"]["tasks"][idx]
            rows.append({
                "workplan_sha256": wp["sha256"],
                "checkpoint_sha256": wp["checkpoint_sha256"],
                "search_config_fingerprint": wp["search_config_fingerprint"],
                "task_index": idx,
                "task_sha256": canon_sha(task),
                "task": task,
            })
    root_variants[root] = rows

root_comparison: dict[str, Any] = {}
for root, rows in root_variants.items():
    hashes = sorted({r["task_sha256"] for r in rows})
    checkpoints = sorted({str(r["checkpoint_sha256"]) for r in rows})
    configs = sorted({str(r["search_config_fingerprint"]) for r in rows})
    diff_examples = []
    if len(rows) >= 2 and len(hashes) > 1:
        seen_pairs = 0
        for i in range(len(rows)):
            for j in range(i + 1, len(rows)):
                if rows[i]["task_sha256"] == rows[j]["task_sha256"]:
                    continue
                diff_examples.append({
                    "a_workplan": rows[i]["workplan_sha256"],
                    "b_workplan": rows[j]["workplan_sha256"],
                    "a_checkpoint": rows[i]["checkpoint_sha256"],
                    "b_checkpoint": rows[j]["checkpoint_sha256"],
                    "a_search_config_fingerprint": rows[i]["search_config_fingerprint"],
                    "b_search_config_fingerprint": rows[j]["search_config_fingerprint"],
                    "changed_paths": changed_paths(rows[i]["task"], rows[j]["task"])[:80],
                })
                seen_pairs += 1
                if seen_pairs >= 3:
                    break
            if seen_pairs >= 3:
                break
    root_comparison[root] = {
        "record_count": len(rows),
        "unique_task_sha256_count": len(hashes),
        "unique_task_sha256": hashes,
        "checkpoint_count": len(checkpoints),
        "search_config_count": len(configs),
        "exact_task_record_invariant_across_observed_templates": len(hashes) == 1 and len(rows) > 0,
        "diff_examples": diff_examples,
    }

all_fresh8_task_records_invariant = bool(root_comparison) and all(
    x["exact_task_record_invariant_across_observed_templates"] for x in root_comparison.values()
)
all_fresh8_present_once_each_somewhere = all(root_variants[r] for r in FRESH8)

# Workplan-level paths that demonstrably vary with checkpoint/config across otherwise Fresh8-containing plans.
wp_pair_diffs = []
for i in range(len(workplans)):
    for j in range(i + 1, len(workplans)):
        a, b = workplans[i], workplans[j]
        if a["checkpoint_sha256"] == b["checkpoint_sha256"] and a["search_config_fingerprint"] == b["search_config_fingerprint"]:
            continue
        diffs = changed_paths(a["obj"], b["obj"])
        identity_diffs = [d for d in diffs if any(tok in d["path"].lower() for tok in (
            "checkpoint", "model_state", "search_config", "workplan", "search_id", "simulation_id", "identity", "fingerprint"
        ))]
        wp_pair_diffs.append({
            "a": a["sha256"],
            "b": b["sha256"],
            "a_checkpoint": a["checkpoint_sha256"],
            "b_checkpoint": b["checkpoint_sha256"],
            "a_search_config_fingerprint": a["search_config_fingerprint"],
            "b_search_config_fingerprint": b["search_config_fingerprint"],
            "identity_related_changed_paths": identity_diffs[:120],
        })
        if len(wp_pair_diffs) >= 8:
            break
    if len(wp_pair_diffs) >= 8:
        break

# ---------------- Static source audit ----------------
scan_roots = [
    project / "src" / "foldbindrl",
    project / "scripts",
    project / "tests",
]
source_files: list[Path] = []
for root in scan_roots:
    if not root.exists():
        continue
    source_files.extend(root.rglob("*.py"))
    source_files.extend(root.rglob("*.sh"))
source_files = sorted(set(source_files))

TERMS = (
    "production_mcts_workplans",
    "workplan_fingerprint",
    "search_config_fingerprint",
    "model_state_fingerprint",
    "checkpoint_sha256",
    "known_root_terminal_decision_fingerprint",
    "SEARCH_ID_PLUS_SIMULATION_ID",
    "search_id",
    "simulation_id",
    "backup_commit_contract",
)

source_hits = []
for path in source_files:
    try:
        text = path.read_text(errors="replace")
    except Exception:
        continue
    hits = [term for term in TERMS if term in text]
    if not hits:
        continue
    lines = text.splitlines()
    excerpts = []
    for n, line in enumerate(lines, 1):
        if any(term in line for term in hits):
            excerpts.append({"line": n, "text": line[:500]})
            if len(excerpts) >= 80:
                break
    source_hits.append({
        "path": str(path.relative_to(project)),
        "sha256": sha256_file(path),
        "terms": hits,
        "excerpts": excerpts,
    })

# AST function-level proof for Python builders/recomputation helpers.
function_records = []
for path in source_files:
    if path.suffix != ".py":
        continue
    try:
        text = path.read_text(errors="replace")
        tree = ast.parse(text, filename=str(path))
    except Exception:
        continue
    lines = text.splitlines()
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        const_strings = set()
        assigned_keys = set()
        call_names = set()
        for sub in ast.walk(node):
            if isinstance(sub, ast.Constant) and isinstance(sub.value, str):
                const_strings.add(sub.value)
            elif isinstance(sub, ast.Dict):
                for key in sub.keys:
                    if isinstance(key, ast.Constant) and isinstance(key.value, str):
                        assigned_keys.add(key.value)
            elif isinstance(sub, (ast.Assign, ast.AnnAssign, ast.AugAssign)):
                targets = []
                if isinstance(sub, ast.Assign):
                    targets = sub.targets
                elif hasattr(sub, "target"):
                    targets = [sub.target]
                for tgt in targets:
                    if isinstance(tgt, ast.Subscript):
                        sl = tgt.slice
                        if isinstance(sl, ast.Constant) and isinstance(sl.value, str):
                            assigned_keys.add(sl.value)
            elif isinstance(sub, ast.Call):
                fn = sub.func
                if isinstance(fn, ast.Name):
                    call_names.add(fn.id)
                elif isinstance(fn, ast.Attribute):
                    call_names.add(fn.attr)
        signal = set(TERMS) & const_strings
        signal |= set(TERMS) & assigned_keys
        if not signal:
            continue
        arg_names = [a.arg for a in node.args.args + node.args.kwonlyargs]
        body_text = "\n".join(lines[max(0, node.lineno-1): min(len(lines), getattr(node, "end_lineno", node.lineno))])
        lower_body = body_text.lower()
        checkpoint_explicit = any("checkpoint" in x.lower() for x in arg_names)
        hashing_present = ("sha256" in lower_body or "hashlib" in lower_body or "canonical" in lower_body)
        json_present = ("json.dumps" in lower_body or "sort_keys" in lower_body or "canonical" in lower_body)
        builder_keys = set(assigned_keys) | set(const_strings)
        workplan_builder_like = {
            "checkpoint_sha256", "workplan_fingerprint", "search_config_fingerprint"
        }.issubset(builder_keys) and ("tasks" in builder_keys or "production_mcts_workplans" in lower_body)
        task_identity_like = any(k in builder_keys for k in (
            "known_root_terminal_decision_fingerprint", "search_id", "simulation_id", "backup_commit_contract"
        ))
        function_records.append({
            "path": str(path.relative_to(project)),
            "sha256": sha256_file(path),
            "function": node.name,
            "line": node.lineno,
            "args": arg_names,
            "signal_terms": sorted(signal),
            "assigned_or_literal_keys": sorted(k for k in builder_keys if k in TERMS or k in {
                "tasks", "checkpoint_sha256", "workplan_fingerprint", "search_config_fingerprint",
                "model_state_fingerprint", "known_root_terminal_decision_fingerprint", "search_id",
                "simulation_id", "backup_commit_contract"
            }),
            "checkpoint_explicit_parameter": checkpoint_explicit,
            "hashing_present": hashing_present,
            "canonical_json_signal_present": json_present,
            "workplan_builder_like": workplan_builder_like,
            "task_identity_like": task_identity_like,
        })

workplan_builders = [r for r in function_records if r["workplan_builder_like"]]
checkpoint_explicit_workplan_builders = [r for r in workplan_builders if r["checkpoint_explicit_parameter"]]
task_identity_helpers = [r for r in function_records if r["task_identity_like"]]

# Stronger exact recomputation proof: one function has explicit checkpoint and all major fingerprint keys,
# plus hashing/canonicalization evidence. This is intentionally conservative.
exact_recompute_builders = [
    r for r in checkpoint_explicit_workplan_builders
    if r["hashing_present"] and {
        "checkpoint_sha256", "model_state_fingerprint", "workplan_fingerprint", "search_config_fingerprint"
    }.issubset(set(r["assigned_or_literal_keys"]))
]

# Find formulas/helpers that name model-state and search/workplan fingerprints even if split across functions.
model_state_helpers = [r for r in function_records if "model_state_fingerprint" in r["assigned_or_literal_keys"] or "model_state_fingerprint" in r["signal_terms"]]
search_config_helpers = [r for r in function_records if "search_config_fingerprint" in r["assigned_or_literal_keys"] or "search_config_fingerprint" in r["signal_terms"]]
workplan_fp_helpers = [r for r in function_records if "workplan_fingerprint" in r["assigned_or_literal_keys"] or "workplan_fingerprint" in r["signal_terms"]]

# ---------------- Classification ----------------
observed_multi_checkpoint = len({str(w["checkpoint_sha256"]) for w in workplans}) >= 2
observed_multi_config = len({str(w["search_config_fingerprint"]) for w in workplans}) >= 2

if errors:
    classification = "WORKPLAN_TASK_IDENTITY_RECOMPUTATION_AUDIT_INCOMPLETE_REQUIRES_TARGETED_RESOLUTION"
    next_stage = "120F30E_R9F_C3_R8C3A_R1_RESOLVE_AUDIT_INPUT_CONTRACT"
elif exact_recompute_builders and all_fresh8_present_once_each_somewhere:
    classification = "EXACT_CHECKPOINT_EXPLICIT_WORKPLAN_RECOMPUTATION_BUILDER_PROVEN_READY_FOR_DEDICATED_FRESH8_CANDIDATE_WORKPLAN_BUILD"
    next_stage = "120F30E_R9F_C3_R8C3B_BUILD_DEDICATED_FRESH8_CANDIDATE_WORKPLAN_FAIL_CLOSED"
elif all_fresh8_task_records_invariant and observed_multi_checkpoint and observed_multi_config and workplan_fp_helpers and search_config_helpers and model_state_helpers:
    classification = "FRESH8_TASK_RECORDS_OBSERVED_CHECKPOINT_CONFIG_INVARIANT_WORKPLAN_LEVEL_FINGERPRINT_RECOMPUTATION_BOUNDARY_IDENTIFIED_REQUIRES_DEDICATED_BUILDER"
    next_stage = "120F30E_R9F_C3_R8C3B_BUILD_DEDICATED_CONTENT_ADDRESSED_FRESH8_CANDIDATE_WORKPLAN_BUILDER_FROM_PROVEN_BOUNDARIES"
elif all_fresh8_present_once_each_somewhere and (task_identity_helpers or workplan_builders):
    classification = "FRESH8_TASK_IDENTITY_OR_WORKPLAN_FINGERPRINT_IS_DYNAMIC_REQUIRES_EXACT_RECOMPUTATION_HELPER_AUDIT_BEFORE_BUILD"
    next_stage = "120F30E_R9F_C3_R8C3A_R1_AUDIT_EXACT_IDENTITY_AND_FINGERPRINT_HELPERS"
else:
    classification = "NO_SAFE_WORKPLAN_TASK_IDENTITY_RECOMPUTATION_BOUNDARY_PROVEN_DO_NOT_BUILD_OR_REBIND"
    next_stage = "120F30E_R9F_C3_R8C3A_R1_RESOLVE_EXACT_WORKPLAN_IDENTITY_SOURCE"

build_allowed = classification.startswith("EXACT_CHECKPOINT_EXPLICIT_WORKPLAN_RECOMPUTATION_BUILDER_PROVEN")
# A dedicated builder can also be engineered in the second classification, but this audit itself does not write it.
dedicated_builder_engineering_allowed = classification in {
    "EXACT_CHECKPOINT_EXPLICIT_WORKPLAN_RECOMPUTATION_BUILDER_PROVEN_READY_FOR_DEDICATED_FRESH8_CANDIDATE_WORKPLAN_BUILD",
    "FRESH8_TASK_RECORDS_OBSERVED_CHECKPOINT_CONFIG_INVARIANT_WORKPLAN_LEVEL_FINGERPRINT_RECOMPUTATION_BOUNDARY_IDENTIFIED_REQUIRES_DEDICATED_BUILDER",
}

compact_workplans = []
for w in workplans:
    compact_workplans.append({k: w[k] for k in (
        "path", "sha256", "checkpoint_sha256", "model_state_fingerprint",
        "search_config_fingerprint", "workplan_fingerprint", "search_config", "task_count", "root_map"
    )})

report = {
    "stage": "120F30E_R9F_C3_R8C3A",
    "status": "PASS" if not errors else "FAIL",
    "classification": classification,
    "errors": errors,
    "candidate": {
        "sha256": CANDIDATE_SHA,
        "path": str(candidate_path),
        "exists": candidate_path.is_file(),
        "sha256_verified": candidate_path.is_file() and sha256_file(candidate_path) == CANDIDATE_SHA,
        "parent_checkpoint_sha256": PARENT_SHA,
    },
    "r8c3_input": {
        "path": str(r8c3_report),
        "classification": r8c3.get("classification"),
        "safe_checkpoint_explicit_builder_found": ((r8c3.get("build_readiness") or r8c3.get("BUILD_READINESS") or {}).get("safe_checkpoint_explicit_builder_found")),
    },
    "fresh8": FRESH8,
    "frozen_constraints": FROZEN,
    "matching_workplans": compact_workplans,
    "observed_multi_checkpoint": observed_multi_checkpoint,
    "observed_multi_search_config": observed_multi_config,
    "fresh8_task_record_comparison": root_comparison,
    "all_fresh8_task_records_invariant_across_observed_templates": all_fresh8_task_records_invariant,
    "workplan_identity_diff_examples": wp_pair_diffs,
    "source_hits": source_hits,
    "function_records": function_records,
    "checkpoint_explicit_workplan_builders": checkpoint_explicit_workplan_builders,
    "exact_recompute_builders": exact_recompute_builders,
    "task_identity_helpers": task_identity_helpers,
    "model_state_fingerprint_helpers": model_state_helpers,
    "search_config_fingerprint_helpers": search_config_helpers,
    "workplan_fingerprint_helpers": workplan_fp_helpers,
    "build_readiness": {
        "existing_workplan_direct_rebinding_allowed": False,
        "old_wave2_resume_allowed": False,
        "candidate_workplan_write_performed": False,
        "exact_recompute_builder_proven": bool(exact_recompute_builders),
        "dedicated_builder_engineering_allowed": dedicated_builder_engineering_allowed,
        "candidate_workplan_build_allowed_yet": build_allowed,
    },
    "model_status": {
        "fresh_candidate_workplan_built": False,
        "fresh_mcts_behavioral_closure_complete": False,
        "model_problem_closed": False,
        "multi_round_native_backup_allowed_yet": False,
    },
    "side_effects": {
        "source_modified": False,
        "runner_modified": False,
        "checkpoint_modified": False,
        "registry_modified": False,
        "replay_modified": False,
        "ledger_modified": False,
        "wave2_modified": False,
        "cache_modified": False,
        "gpu_used": False,
        "provider_inference_called": False,
        "mcts_used": False,
        "native_backup_started": False,
        "training_started": False,
    },
    "next": next_stage,
}

report_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")

lines = []
lines.append(f"CLASSIFICATION={classification}")
lines.append(f"MATCHING_WORKPLAN_COUNT={len(workplans)}")
lines.append(f"OBSERVED_MULTI_CHECKPOINT={str(observed_multi_checkpoint).lower()}")
lines.append(f"OBSERVED_MULTI_SEARCH_CONFIG={str(observed_multi_config).lower()}")
lines.append(f"ALL_FRESH8_TASK_RECORDS_INVARIANT={str(all_fresh8_task_records_invariant).lower()}")
for root in FRESH8:
    rc = root_comparison[root]
    lines.append(
        f"ROOT={root} RECORDS={rc['record_count']} UNIQUE_TASK_SHA_COUNT={rc['unique_task_sha256_count']} INVARIANT={str(rc['exact_task_record_invariant_across_observed_templates']).lower()}"
    )
lines.append(f"CHECKPOINT_EXPLICIT_WORKPLAN_BUILDER_COUNT={len(checkpoint_explicit_workplan_builders)}")
lines.append(f"EXACT_RECOMPUTE_BUILDER_COUNT={len(exact_recompute_builders)}")
for r in exact_recompute_builders[:20]:
    lines.append(f"EXACT_RECOMPUTE_BUILDER={r['path']}:{r['line']}:{r['function']}")
lines.append(f"TASK_IDENTITY_HELPER_COUNT={len(task_identity_helpers)}")
for r in task_identity_helpers[:30]:
    lines.append(f"TASK_IDENTITY_HELPER={r['path']}:{r['line']}:{r['function']}")
lines.append(f"MODEL_STATE_FP_HELPER_COUNT={len(model_state_helpers)}")
for r in model_state_helpers[:20]:
    lines.append(f"MODEL_STATE_FP_HELPER={r['path']}:{r['line']}:{r['function']}")
lines.append(f"SEARCH_CONFIG_FP_HELPER_COUNT={len(search_config_helpers)}")
for r in search_config_helpers[:20]:
    lines.append(f"SEARCH_CONFIG_FP_HELPER={r['path']}:{r['line']}:{r['function']}")
lines.append(f"WORKPLAN_FP_HELPER_COUNT={len(workplan_fp_helpers)}")
for r in workplan_fp_helpers[:20]:
    lines.append(f"WORKPLAN_FP_HELPER={r['path']}:{r['line']}:{r['function']}")
lines.append(f"DEDICATED_BUILDER_ENGINEERING_ALLOWED={str(dedicated_builder_engineering_allowed).lower()}")
lines.append(f"CANDIDATE_WORKPLAN_BUILD_ALLOWED_YET={str(build_allowed).lower()}")
lines.append(f"NEXT={next_stage}")
details_path.write_text("\n".join(lines) + "\n")

if errors:
    print("AUDIT_ERRORS=" + json.dumps(errors, sort_keys=True))
    sys.exit(21)

print(f"CLASSIFICATION={classification}")
print(f"MATCHING_WORKPLAN_COUNT={len(workplans)}")
print(f"OBSERVED_MULTI_CHECKPOINT={str(observed_multi_checkpoint).lower()}")
print(f"OBSERVED_MULTI_SEARCH_CONFIG={str(observed_multi_config).lower()}")
print(f"ALL_FRESH8_TASK_RECORDS_INVARIANT={str(all_fresh8_task_records_invariant).lower()}")
print(f"CHECKPOINT_EXPLICIT_WORKPLAN_BUILDER_COUNT={len(checkpoint_explicit_workplan_builders)}")
print(f"EXACT_RECOMPUTE_BUILDER_COUNT={len(exact_recompute_builders)}")
print(f"TASK_IDENTITY_HELPER_COUNT={len(task_identity_helpers)}")
print(f"MODEL_STATE_FP_HELPER_COUNT={len(model_state_helpers)}")
print(f"SEARCH_CONFIG_FP_HELPER_COUNT={len(search_config_helpers)}")
print(f"WORKPLAN_FP_HELPER_COUNT={len(workplan_fp_helpers)}")
print(f"DEDICATED_BUILDER_ENGINEERING_ALLOWED={str(dedicated_builder_engineering_allowed).lower()}")
print(f"CANDIDATE_WORKPLAN_BUILD_ALLOWED_YET={str(build_allowed).lower()}")
print(f"NEXT={next_stage}")
PY
rc=$?

if [[ $rc -ne 0 ]]; then
  tail -80 "$LOG" 2>/dev/null || true
  fail "$rc" "PYTHON_AUDIT_FAILED"
fi

cat "$LOG"
printf 'STAGE_%s_STATUS=PASS\n' "$STAGE"
printf 'SOURCE_MODIFIED=false\n'
printf 'RUNNER_MODIFIED=false\n'
printf 'CHECKPOINT_MODIFIED=false\n'
printf 'REGISTRY_MODIFIED=false\n'
printf 'REPLAY_MODIFIED=false\n'
printf 'LEDGER_MODIFIED=false\n'
printf 'WAVE2_MODIFIED=false\n'
printf 'CACHE_MODIFIED=false\n'
printf 'GPU_USED=false\n'
printf 'PROVIDER_INFERENCE_CALLED=false\n'
printf 'MCTS_USED=false\n'
printf 'NATIVE_BACKUP_STARTED=false\n'
printf 'TRAINING_STARTED=false\n'
printf 'REPORT=%s\n' "$REPORT"
printf 'DETAILS=%s\n' "$DETAILS"
printf 'LOG=%s\n' "$LOG"
