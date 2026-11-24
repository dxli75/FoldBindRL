#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R15"
TMP_ROOT="/tmp/a_x"

R14_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R14_remaining_runtime_bindings.json"

R14_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R14_audit_remaining_runtime_bindings_terminal_config_static_artifacts_dynamic_keys.sh"
R14_SCRIPT_SHA="f97073d2fdd1e3364114e9ef9114f374970731e6283c7c32678a8796fd3b23c7"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"

SELECTED_TERMINAL="$PROJECT/scripts/run/run_production_learning_cycle.py"
SELECTED_TERMINAL_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

CFG0="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json"
CFG0_SHA="1bcf7953e553ccad8db1bf2a6bb936633189158fef2c5bad9f153f7ab613692e"
CFG1="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v1.json"
CFG1_SHA="8491a1e89b414a830dd9d06ccbc78b26f37dfa869513547e8e53517522188a68"
CFG2="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
CFG2_SHA="278f62adafac8e4df4929bacc8ab174a300c18c780093a8588b805d0f4f1c712"
CFG3="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"
CFG3_SHA="ea2978d54fdf3b8d9b6cc8b0500406ef8b3c85b0bbefc0e17ccc74dd75372c40"
CFG4="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
CFG4_SHA="8868da04afb23641856b6e81be4efcebfa2d6d41b149b45b75510ca8a8995fbf"

REPORT="${TMP_ROOT}/${STAGE}_terminal_config_provenance_and_resume_safety.json"
DETAILS="${TMP_ROOT}/${STAGE}_terminal_config_provenance_and_resume_safety.txt"
LOG="${TMP_ROOT}/${STAGE}_terminal_config_provenance_and_resume_safety.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_terminal_config_provenance_and_resume_safety_excerpts.txt"

mkdir -p "$TMP_ROOT"
: >"$LOG"
: >"$EXCERPTS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "EXCERPTS=${EXCERPTS}"
  exit "$rc"
}

for p in \
  "$R14_REPORT" "$R14_SCRIPT" "$PREEXEC_AUTH" "$CONTROLLED_AUTH" \
  "$PLAN" "$WORKPLAN" "$CANDIDATE_AUTH" "$SELECTED_TERMINAL" \
  "$CFG0" "$CFG1" "$CFG2" "$CFG3" "$CFG4"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R14_REPORT" \
  "$R14_SCRIPT" "$R14_SCRIPT_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$CANDIDATE_SHA" \
  "$SELECTED_TERMINAL" "$SELECTED_TERMINAL_SHA" \
  "$CFG0" "$CFG0_SHA" \
  "$CFG1" "$CFG1_SHA" \
  "$CFG2" "$CFG2_SHA" \
  "$CFG3" "$CFG3_SHA" \
  "$CFG4" "$CFG4_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r14_report_s,
    r14_script_s, r14_script_sha,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    candidate_auth_s, candidate_auth_sha,
    candidate_sha,
    terminal_s, terminal_sha,
    cfg0_s, cfg0_sha,
    cfg1_s, cfg1_sha,
    cfg2_s, cfg2_sha,
    cfg3_s, cfg3_sha,
    cfg4_s, cfg4_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R14_REPORT = Path(r14_report_s).resolve()
R14_SCRIPT = Path(r14_script_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
TERMINAL = Path(terminal_s).resolve()
CONFIGS = [
    (Path(cfg0_s).resolve(), cfg0_sha),
    (Path(cfg1_s).resolve(), cfg1_sha),
    (Path(cfg2_s).resolve(), cfg2_sha),
    (Path(cfg3_s).resolve(), cfg3_sha),
    (Path(cfg4_s).resolve(), cfg4_sha),
]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CURRENT_TOKENS = {
    "candidate_sha": candidate_sha,
    "workplan_sha": workplan_sha,
    "preexec_sha": preexec_sha,
    "controlled_sha": controlled_sha,
    "plan_sha": plan_sha,
    "candidate_auth_sha": candidate_auth_sha,
}

FROZEN_SEARCH_CONSTRAINTS = {
    "c_puct": 2.5,
    "inference_batch_size": 8,
    "maximum_branching": 4,
    "physical_gpu_id": 3,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_enabled": True,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
    "simulations_per_root": 32,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "on_demand_proposal_multiplier": 2,
    "maximum_on_demand_proposals": 8,
}

FORBIDDEN_OLD_VALUES = {
    "on_demand_candidate_limit": {16},
    "on_demand_cumulative_probability": {0.99},
    "on_demand_proposal_multiplier": {4},
}

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

def flatten(x: Any, prefix: tuple[str, ...] = ()) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if isinstance(x, dict):
        for k, v in x.items():
            out.update(flatten(v, prefix + (str(k),)))
    elif isinstance(x, list):
        for i, v in enumerate(x):
            out.update(flatten(v, prefix + (str(i),)))
    else:
        out[".".join(prefix)] = x
    return out

def leaf_index(flat: dict[str, Any]) -> dict[str, list[tuple[str, Any]]]:
    idx: dict[str, list[tuple[str, Any]]] = defaultdict(list)
    for path, value in flat.items():
        leaf = path.split(".")[-1]
        idx[leaf].append((path, value))
    return idx

def recursively_collect_strings(x: Any) -> list[str]:
    out = []
    if isinstance(x, dict):
        for k, v in x.items():
            if isinstance(k, str):
                out.append(k)
            out.extend(recursively_collect_strings(v))
    elif isinstance(x, list):
        for v in x:
            out.extend(recursively_collect_strings(v))
    elif isinstance(x, str):
        out.append(x)
    return out

def contains_value(x: Any, target: str) -> bool:
    if isinstance(x, dict):
        return any(
            contains_value(k, target) or contains_value(v, target)
            for k, v in x.items()
        )
    if isinstance(x, list):
        return any(contains_value(v, target) for v in x)
    return x == target

def callable_name(node: ast.AST) -> str | None:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts = []
        cur: Any = node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr)
            cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return None

def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        seg = ast.get_source_segment(text, node)
    except Exception:
        seg = None
    return (seg or "").strip()

def project_provenance_files() -> list[Path]:
    # Intentionally exclude current R8C13 audit scripts to avoid self-created
    # co-occurrence false positives. Runtime/cache state is higher-value.
    roots = [
        PROJECT / "runs",
        PROJECT / "cache",
        PROJECT / "outputs",
        PROJECT / "releases",
        PROJECT / "scripts" / "admin",
        PROJECT / "scripts" / "run",
        PROJECT / "docs",
    ]
    out = []
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*"):
            if not p.is_file():
                continue
            if p == TERMINAL:
                continue
            if p.suffix.lower() not in (
                ".json", ".sh", ".py", ".md", ".txt", ".yaml", ".yml"
            ):
                continue
            try:
                if p.stat().st_size > 3_000_000:
                    continue
            except Exception:
                continue
            rel = str(p.relative_to(PROJECT))
            if "R8C13" in rel or "r8c13" in rel:
                continue
            out.append(p)
    return out

PROVENANCE_FILES = project_provenance_files()

def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return ""

def exact_reference_hits(path: Path, sha: str) -> list[dict[str, Any]]:
    abs_s = str(path)
    rel_s = str(path.relative_to(PROJECT))
    hits = []
    for p in PROVENANCE_FILES:
        text = read_text(p)
        if abs_s not in text and rel_s not in text and sha not in text:
            continue
        current_token_hits = [
            name for name, token in CURRENT_TOKENS.items()
            if token in text
        ]
        hits.append({
            "path": str(p.relative_to(PROJECT)),
            "mentions_absolute_path": abs_s in text,
            "mentions_relative_path": rel_s in text,
            "mentions_config_sha": sha in text,
            "current_token_hits": current_token_hits,
        })
    return hits

def exact_production_callsites(config_path: Path) -> list[dict[str, Any]]:
    target_names = {
        str(config_path),
        str(config_path.relative_to(PROJECT)),
        config_path.name,
    }
    hits = []
    for p in PROVENANCE_FILES:
        text = read_text(p)
        if TERMINAL.name not in text or "--config" not in text:
            continue
        for target in target_names:
            if target not in text:
                continue
            idx = text.find(target)
            lo = max(0, idx - 1500)
            hi = min(len(text), idx + len(target) + 1500)
            excerpt = text[lo:hi]
            token_hits = [
                name for name, token in CURRENT_TOKENS.items()
                if token in excerpt or token in text
            ]
            hits.append({
                "path": str(p.relative_to(PROJECT)),
                "matched": target,
                "current_token_hits": token_hits,
                "excerpt": excerpt[:3500],
            })
            break
    return hits

def search_state_config_refs(config_path: Path, config_sha: str) -> list[dict[str, Any]]:
    hits = []
    roots = [PROJECT / "runs", PROJECT / "outputs", PROJECT / "cache"]
    needles = {
        str(config_path),
        str(config_path.relative_to(PROJECT)),
        config_path.name,
        config_sha,
    }
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*.json"):
            try:
                if p.stat().st_size > 3_000_000:
                    continue
                text = p.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if not any(n in text for n in needles):
                continue
            token_hits = [
                name for name, token in CURRENT_TOKENS.items()
                if token in text
            ]
            hits.append({
                "path": str(p.relative_to(PROJECT)),
                "current_token_hits": token_hits,
                "mentions_candidate_sha": candidate_sha in text,
                "mentions_workplan_sha": workplan_sha in text,
            })
    return hits

def compatible_constraint_matches(cfg_flat: dict[str, Any]) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    idx = leaf_index(cfg_flat)
    matches = []
    mismatches = []
    for leaf, expected in FROZEN_SEARCH_CONSTRAINTS.items():
        rows = idx.get(leaf, [])
        for path, value in rows:
            if value == expected:
                matches.append({
                    "leaf": leaf,
                    "path": path,
                    "value": value,
                    "expected": expected,
                })
            else:
                mismatches.append({
                    "leaf": leaf,
                    "path": path,
                    "value": value,
                    "expected": expected,
                })
    return matches, mismatches

def forbidden_hits(cfg_flat: dict[str, Any]) -> list[dict[str, Any]]:
    idx = leaf_index(cfg_flat)
    out = []
    for leaf, forbidden in FORBIDDEN_OLD_VALUES.items():
        for path, value in idx.get(leaf, []):
            if value in forbidden:
                out.append({
                    "leaf": leaf,
                    "path": path,
                    "value": value,
                })
    return out

# ------------------------------------------------------------------
# 1. Exact prerequisite state.
# ------------------------------------------------------------------
for path, expected, label in (
    (R14_SCRIPT, r14_script_sha, "R14_SCRIPT"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
    (TERMINAL, terminal_sha, "SELECTED_TERMINAL"),
):
    require_sha(path, expected, label)

for i, (path, expected) in enumerate(CONFIGS):
    require_sha(path, expected, f"CONFIG_{i}")

r14 = load_json(R14_REPORT)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)
candidate_auth = load_json(CANDIDATE_AUTH)

if r14.get("status") != "PASS":
    raise BoundaryError("R14_NOT_PASS")
if r14.get("config_binding_resolved") is not False:
    raise BoundaryError("R14_CONFIG_ALREADY_RESOLVED_UNEXPECTEDLY")
if r14.get("strong_config_candidate_count") != 5:
    raise BoundaryError(
        f"R14_CONFIG_CANDIDATE_COUNT_DIFFERS:"
        f"{r14.get('strong_config_candidate_count')}"
    )

# ------------------------------------------------------------------
# 2. Compare the five configs only on discriminating fields.
# ------------------------------------------------------------------
config_docs = []
for path, expected_sha in CONFIGS:
    doc = load_json(path)
    config_docs.append({
        "path": path,
        "sha256": expected_sha,
        "doc": doc,
        "flat": flatten(doc),
    })

all_paths = sorted({
    path
    for rec in config_docs
    for path in rec["flat"].keys()
})
discriminating_paths = []
for path in all_paths:
    values = [
        rec["flat"].get(path, "__MISSING__")
        for rec in config_docs
    ]
    reps = [json.dumps(v, sort_keys=True) for v in values]
    if len(set(reps)) > 1:
        discriminating_paths.append({
            "path": path,
            "values": {
                rec["path"].name: rec["flat"].get(path, "__MISSING__")
                for rec in config_docs
            },
        })

# ------------------------------------------------------------------
# 3. Exact provenance from pre-R8C13 runtime/history.
# ------------------------------------------------------------------
records = []
for rec in config_docs:
    path = rec["path"]
    sha = rec["sha256"]
    exact_refs = exact_reference_hits(path, sha)
    callsites = exact_production_callsites(path)
    state_refs = search_state_config_refs(path, sha)
    matches, mismatches = compatible_constraint_matches(rec["flat"])
    old_hits = forbidden_hits(rec["flat"])

    exact_current_refs = [
        h for h in exact_refs
        if h["current_token_hits"]
    ]
    current_callsites = [
        h for h in callsites
        if h["current_token_hits"]
    ]
    current_state_refs = [
        h for h in state_refs
        if h["current_token_hits"]
    ]

    records.append({
        "path": str(path),
        "name": path.name,
        "sha256": sha,
        "exact_reference_count": len(exact_refs),
        "exact_current_reference_count": len(exact_current_refs),
        "production_callsite_count": len(callsites),
        "current_production_callsite_count": len(current_callsites),
        "runtime_state_reference_count": len(state_refs),
        "current_runtime_state_reference_count": len(current_state_refs),
        "constraint_match_count": len(matches),
        "constraint_mismatch_count": len(mismatches),
        "forbidden_old_value_count": len(old_hits),
        "exact_references": exact_refs[:40],
        "production_callsites": callsites[:20],
        "runtime_state_references": state_refs[:40],
        "constraint_matches": matches,
        "constraint_mismatches": mismatches,
        "forbidden_old_values": old_hits,
    })

# Strong provenance tiers:
# TIER_1: exact runtime state or real production callsite tied to current
#         candidate/workplan/authority.
# TIER_2: exact pre-R8C13 reference tied to current frozen token.
# Compatibility is necessary but never sufficient on its own.
for rec in records:
    if (
        rec["current_runtime_state_reference_count"] > 0
        or rec["current_production_callsite_count"] > 0
    ):
        rec["provenance_tier"] = 1
    elif rec["exact_current_reference_count"] > 0:
        rec["provenance_tier"] = 2
    else:
        rec["provenance_tier"] = 99

    rec["frozen_compatible"] = (
        rec["constraint_mismatch_count"] == 0
        and rec["forbidden_old_value_count"] == 0
    )

strong = [
    rec for rec in records
    if rec["provenance_tier"] in (1, 2)
    and rec["frozen_compatible"]
]

best_tier = min(
    (rec["provenance_tier"] for rec in strong),
    default=99,
)
best = [
    rec for rec in strong
    if rec["provenance_tier"] == best_tier
]

config_provenance_resolved = len(best) == 1
resolved_config = best[0] if config_provenance_resolved else None

# ------------------------------------------------------------------
# 4. Exact --resume safety. R14 treated --resume as terminal-only control;
#    that must be proven, not assumed.
# ------------------------------------------------------------------
terminal_text = TERMINAL.read_text(encoding="utf-8")
tree = ast.parse(terminal_text)

resume_option = None
resume_arg_dest = "resume"
main_functions = []
training_calls = []
promotion_calls = []
resume_guards = []
stage_order_literals = []

for node in ast.walk(tree):
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        if node.name in ("main", "run", "cli"):
            main_functions.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
            })

    if isinstance(node, ast.Call):
        name = callable_name(node.func)
        text = source_segment(terminal_text, node)
        low = text.lower()

        if name and name.endswith("add_argument"):
            opts = [
                arg.value
                for arg in node.args
                if isinstance(arg, ast.Constant)
                and isinstance(arg.value, str)
            ]
            if "--resume" in opts:
                kwargs = {
                    kw.arg: source_segment(terminal_text, kw.value)
                    for kw in node.keywords if kw.arg
                }
                resume_option = {
                    "line": int(node.lineno),
                    "options": opts,
                    "kwargs": kwargs,
                }
                dest_raw = kwargs.get("dest")
                if dest_raw:
                    resume_arg_dest = dest_raw.strip("'\"")

        if any(
            token in low
            for token in (
                "optimizer.step",
                ".backward(",
                "train_model",
                "run_training",
                "stage17",
            )
        ):
            training_calls.append({
                "line": int(node.lineno),
                "name": name,
                "text": text[:1800],
            })

        if any(
            token in low
            for token in (
                "promote",
                "promotion",
                "registry",
            )
        ):
            promotion_calls.append({
                "line": int(node.lineno),
                "name": name,
                "text": text[:1800],
            })

    if isinstance(node, ast.If):
        test = source_segment(terminal_text, node.test)
        low = test.lower()
        if "resume" in low:
            resume_guards.append({
                "line": int(node.lineno),
                "test": test[:1800],
            })

    if isinstance(node, (ast.List, ast.Tuple)):
        vals = []
        ok = True
        for elt in node.elts:
            if isinstance(elt, ast.Constant) and isinstance(elt.value, str):
                vals.append(elt.value)
            else:
                ok = False
                break
        if ok and len(vals) >= 3:
            low_blob = " ".join(vals).lower()
            if any(tok in low_blob for tok in ("terminal", "replay", "train", "promotion")):
                stage_order_literals.append({
                    "line": int(node.lineno),
                    "values": vals,
                })

# Determine whether --resume itself can prevent later training/promotion.
# Strong proof requires a resume-dependent guard that returns/exits before all
# training and promotion calls, or explicit stop/through-stage option.
control_options = []
for node in ast.walk(tree):
    if not isinstance(node, ast.Call):
        continue
    name = callable_name(node.func)
    if not name or not name.endswith("add_argument"):
        continue
    opts = [
        arg.value
        for arg in node.args
        if isinstance(arg, ast.Constant)
        and isinstance(arg.value, str)
    ]
    for opt in opts:
        low = opt.lower()
        if any(tok in low for tok in ("stop", "until", "through", "only", "skip-train", "no-train", "skip-promotion", "no-promotion")):
            control_options.append(opt)

resume_early_exit_evidence = []
for node in ast.walk(tree):
    if not isinstance(node, ast.If):
        continue
    test = source_segment(terminal_text, node.test)
    if "resume" not in test.lower():
        continue
    body_has_exit = any(
        isinstance(inner, (ast.Return, ast.Raise))
        or (
            isinstance(inner, ast.Call)
            and (callable_name(inner.func) or "") in ("sys.exit", "exit")
        )
        for stmt in node.body
        for inner in ast.walk(stmt)
    )
    if body_has_exit:
        resume_early_exit_evidence.append({
            "line": int(node.lineno),
            "test": test[:1800],
        })

training_reachable_in_source = bool(training_calls)
promotion_reachable_in_source = bool(promotion_calls)

resume_terminal_only_proven = bool(
    resume_option
    and (
        control_options
        or (
            resume_early_exit_evidence
            and not training_reachable_in_source
            and not promotion_reachable_in_source
        )
    )
)

# If source contains training/promotion and there is no explicit stop/only
# control, --resume alone is NOT accepted as a terminal-only safety boundary.
if (
    resume_option
    and not control_options
    and (training_reachable_in_source or promotion_reachable_in_source)
):
    resume_terminal_only_proven = False

# ------------------------------------------------------------------
# 5. Decision.
# ------------------------------------------------------------------
blockers = []

if not config_provenance_resolved:
    blockers.append(
        f"CONFIG_PROVENANCE_BEST_TIER_{best_tier}_CANDIDATE_COUNT={len(best)}"
    )

if not resume_terminal_only_proven:
    blockers.append("RESUME_IS_NOT_PROVEN_TERMINAL_ONLY_EXECUTION_BOUNDARY")

if config_provenance_resolved and resume_terminal_only_proven:
    classification = (
        "EXACT_TERMINAL_CONFIG_PROVENANCE_AND_TERMINAL_ONLY_RESUME_BOUNDARY_"
        "PROVEN_READY_TO_AUDIT_RECEPTOR_AND_DYNAMIC_OUTPUT_BINDINGS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R16_AUDIT_EXACT_RECEPTOR_AND_DYNAMIC_"
        "RUNTIME_OUTPUT_BINDINGS"
    )
elif config_provenance_resolved and not resume_terminal_only_proven:
    classification = (
        "EXACT_TERMINAL_CONFIG_PROVENANCE_RESOLVED_BUT_PRODUCTION_LEARNING_"
        "CYCLE_RESUME_IS_NOT_A_SAFE_TERMINAL_ONLY_BOUNDARY_REQUIRES_"
        "DEDICATED_TERMINAL_ONLY_ENTRYPOINT_ENGINEERING_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R16_AUDIT_DEDICATED_TERMINAL_ONLY_"
        "ENTRYPOINT_MODIFICATION_TARGETS_AND_TEST_CONTRACTS"
    )
elif not config_provenance_resolved and not resume_terminal_only_proven:
    classification = (
        "TERMINAL_CONFIG_PROVENANCE_REMAINS_AMBIGUOUS_AND_RESUME_IS_NOT_"
        "PROVEN_TERMINAL_ONLY_REQUIRES_DEDICATED_TERMINAL_ENTRYPOINT_"
        "BOUNDARY_BEFORE_REAL_EXECUTION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R16_AUDIT_DEDICATED_TERMINAL_ONLY_"
        "ENTRYPOINT_WITH_EXPLICIT_CONFIG_BINDING"
    )
else:
    classification = (
        "TERMINAL_ONLY_RESUME_BOUNDARY_PROVEN_BUT_CONFIG_PROVENANCE_"
        "REMAINS_AMBIGUOUS_REQUIRES_EXPLICIT_CONFIG_SELECTION_AUTHORITY_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R16_AUDIT_EXPLICIT_TERMINAL_CONFIG_"
        "SELECTION_AUTHORITY"
    )

# ------------------------------------------------------------------
# 6. Reports.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## CONFIG PROVENANCE RECORDS ########\n"
    + json.dumps(records, indent=2, sort_keys=True)
    + "\n\n######## DISCRIMINATING CONFIG PATHS ########\n"
    + json.dumps(discriminating_paths, indent=2, sort_keys=True)
    + "\n\n######## RESUME OPTION ########\n"
    + json.dumps(resume_option, indent=2, sort_keys=True)
    + "\n\n######## RESUME GUARDS ########\n"
    + json.dumps(resume_guards, indent=2, sort_keys=True)
    + "\n\n######## RESUME EARLY EXIT EVIDENCE ########\n"
    + json.dumps(resume_early_exit_evidence, indent=2, sort_keys=True)
    + "\n\n######## CONTROL OPTIONS ########\n"
    + json.dumps(sorted(set(control_options)), indent=2)
    + "\n\n######## TRAINING CALLS ########\n"
    + json.dumps(training_calls, indent=2, sort_keys=True)
    + "\n\n######## PROMOTION CALLS ########\n"
    + json.dumps(promotion_calls, indent=2, sort_keys=True)
    + "\n\n######## STAGE ORDER LITERALS ########\n"
    + json.dumps(stage_order_literals, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R15",
    "status": "PASS",
    "classification": classification,
    "selected_terminal_path": str(TERMINAL.relative_to(PROJECT)),
    "selected_terminal_sha256": terminal_sha,
    "config_records": records,
    "discriminating_config_path_count": len(discriminating_paths),
    "config_provenance_best_tier": best_tier,
    "config_provenance_best_candidate_count": len(best),
    "config_provenance_resolved": config_provenance_resolved,
    "resolved_config": resolved_config,
    "resume_option": resume_option,
    "resume_guards": resume_guards,
    "control_options": sorted(set(control_options)),
    "resume_early_exit_evidence": resume_early_exit_evidence,
    "training_call_count": len(training_calls),
    "promotion_call_count": len(promotion_calls),
    "training_reachable_in_source": training_reachable_in_source,
    "promotion_reachable_in_source": promotion_reachable_in_source,
    "resume_terminal_only_proven": resume_terminal_only_proven,
    "blockers": blockers,
    "execution_started": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"SELECTED_TERMINAL={TERMINAL.relative_to(PROJECT)}",
        f"SELECTED_TERMINAL_SHA256={terminal_sha}",
        f"CONFIG_PROVENANCE_BEST_TIER={best_tier}",
        f"CONFIG_PROVENANCE_BEST_CANDIDATE_COUNT={len(best)}",
        f"CONFIG_PROVENANCE_RESOLVED={'true' if config_provenance_resolved else 'false'}",
        "RESOLVED_CONFIG="
        + json.dumps(
            (
                {
                    "path": resolved_config["path"],
                    "sha256": resolved_config["sha256"],
                    "provenance_tier": resolved_config["provenance_tier"],
                    "constraint_match_count": resolved_config["constraint_match_count"],
                    "constraint_mismatch_count": resolved_config["constraint_mismatch_count"],
                    "forbidden_old_value_count": resolved_config["forbidden_old_value_count"],
                }
                if resolved_config else None
            ),
            sort_keys=True,
            separators=(",", ":"),
        ),
        f"DISCRIMINATING_CONFIG_PATH_COUNT={len(discriminating_paths)}",
        f"RESUME_OPTION_PRESENT={'true' if resume_option else 'false'}",
        "EXPLICIT_TERMINAL_STOP_CONTROL_OPTIONS="
        + json.dumps(sorted(set(control_options)), separators=(",", ":")),
        f"RESUME_EARLY_EXIT_EVIDENCE_COUNT={len(resume_early_exit_evidence)}",
        f"TRAINING_CALL_COUNT={len(training_calls)}",
        f"PROMOTION_CALL_COUNT={len(promotion_calls)}",
        f"TRAINING_REACHABLE_IN_SOURCE={'true' if training_reachable_in_source else 'false'}",
        f"PROMOTION_REACHABLE_IN_SOURCE={'true' if promotion_reachable_in_source else 'false'}",
        f"RESUME_TERMINAL_ONLY_PROVEN={'true' if resume_terminal_only_proven else 'false'}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        "EXECUTION_STARTED=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R15 FAILURE ====="
  tail -240 "$LOG"
  fail "$rc" "TERMINAL_CONFIG_PROVENANCE_AND_RESUME_SAFETY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|SELECTED_TERMINAL|SELECTED_TERMINAL_SHA256|CONFIG_PROVENANCE_BEST_TIER|CONFIG_PROVENANCE_BEST_CANDIDATE_COUNT|CONFIG_PROVENANCE_RESOLVED|RESOLVED_CONFIG|DISCRIMINATING_CONFIG_PATH_COUNT|RESUME_OPTION_PRESENT|EXPLICIT_TERMINAL_STOP_CONTROL_OPTIONS|RESUME_EARLY_EXIT_EVIDENCE_COUNT|TRAINING_CALL_COUNT|PROMOTION_CALL_COUNT|TRAINING_REACHABLE_IN_SOURCE|PROMOTION_REACHABLE_IN_SOURCE|RESUME_TERMINAL_ONLY_PROVEN|BLOCKERS|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
