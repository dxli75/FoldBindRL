#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C3A_R1"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
REPORT="${OUT_ROOT}/${STAGE}_exact_identity_and_fingerprint_helpers.json"
DETAILS="${OUT_ROOT}/${STAGE}_exact_identity_and_fingerprint_helpers.txt"
LOG="${OUT_ROOT}/${STAGE}_exact_identity_and_fingerprint_helpers.log"

mkdir -p "$OUT_ROOT"

fail() {
  local rc="${1:-1}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "RC=${rc}"
  echo "SOURCE_MODIFIED=false"
  echo "RUNNER_MODIFIED=false"
  echo "CHECKPOINT_MODIFIED=false"
  echo "REGISTRY_MODIFIED=false"
  echo "REPLAY_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "WAVE2_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "PROVIDER_INFERENCE_CALLED=false"
  echo "MCTS_USED=false"
  echo "NATIVE_BACKUP_STARTED=false"
  echo "TRAINING_STARTED=false"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "$rc"
}

[[ -d "$PROJECT" ]] || fail 2
[[ -x "$PYTHON" ]] || fail 3

export CUDA_VISIBLE_DEVICES=""
export PROJECT REPORT DETAILS LOG STAGE

set +e
"$PYTHON" - <<'PY' >"$LOG" 2>&1
from __future__ import annotations

import ast
import hashlib
import json
import os
import re
from pathlib import Path
from typing import Any, Dict, List, Tuple

PROJECT = Path(os.environ["PROJECT"]).resolve()
REPORT = Path(os.environ["REPORT"])
DETAILS = Path(os.environ["DETAILS"])
STAGE = os.environ["STAGE"]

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

# This stage is deliberately read-only.  It audits exact formulas/authorities
# before any candidate-bound workplan builder is engineered.
SEARCH_DIRS = [PROJECT / "src", PROJECT / "scripts"]
SKIP_PARTS = {".git", "__pycache__", ".pytest_cache", ".mypy_cache", ".ruff_cache"}

IDENTITY_TERMS = (
    "task_id", "task_identity", "task_fingerprint", "task_key",
    "work_item_id", "request_id", "root_task",
)
MODEL_FP_TERMS = (
    "model_state_fingerprint", "model_state_fp", "checkpoint_fingerprint",
    "checkpoint_sha256", "state_dict_fingerprint",
)
SEARCH_FP_TERMS = (
    "search_config_fingerprint", "search_config_fp", "search_fingerprint",
    "config_fingerprint",
)
WORKPLAN_FP_TERMS = (
    "workplan_fingerprint", "workplan_fp", "workplan_sha256",
    "manifest_fingerprint", "plan_fingerprint",
)
HASH_TERMS = ("sha256", "hashlib", "canonical", "json.dumps", "sort_keys", "fingerprint")

def rel(p: Path) -> str:
    try:
        return str(p.relative_to(PROJECT))
    except Exception:
        return str(p)

def sha256_file(p: Path) -> str:
    h = hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

def iter_py() -> List[Path]:
    out = []
    for d in SEARCH_DIRS:
        if not d.exists():
            continue
        for p in d.rglob("*.py"):
            if any(x in SKIP_PARTS for x in p.parts):
                continue
            out.append(p)
    return sorted(set(out))

def node_name(node: ast.AST) -> str:
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
        return node.name
    return type(node).__name__

def get_segment(lines: List[str], start: int, end: int, pad: int = 2) -> str:
    lo = max(1, start - pad)
    hi = min(len(lines), end + pad)
    return "\n".join(f"{i:05d}: {lines[i-1]}" for i in range(lo, hi + 1))

def source_lower(node: ast.AST, text: str) -> str:
    try:
        seg = ast.get_source_segment(text, node) or ""
    except Exception:
        seg = ""
    return seg.lower()

def has_any(s: str, terms: Tuple[str, ...]) -> bool:
    s = s.lower()
    return any(t.lower() in s for t in terms)

def classify_node(name: str, seg: str) -> List[str]:
    s = (name + "\n" + seg).lower()
    cats = []
    if has_any(s, IDENTITY_TERMS): cats.append("task_identity")
    if has_any(s, MODEL_FP_TERMS): cats.append("model_state_fingerprint")
    if has_any(s, SEARCH_FP_TERMS): cats.append("search_config_fingerprint")
    if has_any(s, WORKPLAN_FP_TERMS): cats.append("workplan_fingerprint")
    return cats

records: List[Dict[str, Any]] = []
parse_errors: List[Dict[str, str]] = []

for p in iter_py():
    try:
        text = p.read_text(encoding="utf-8")
        tree = ast.parse(text, filename=str(p))
    except Exception as e:
        parse_errors.append({"path": rel(p), "error": repr(e)})
        continue
    lines = text.splitlines()
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            continue
        name = node_name(node)
        seg = source_lower(node, text)
        cats = classify_node(name, seg)
        if not cats:
            continue
        start = getattr(node, "lineno", 1)
        end = getattr(node, "end_lineno", start)
        rec = {
            "path": rel(p),
            "sha256": sha256_file(p),
            "kind": type(node).__name__,
            "name": name,
            "line_start": start,
            "line_end": end,
            "categories": cats,
            "uses_hash_primitive": has_any(seg, HASH_TERMS),
            "mentions_checkpoint": "checkpoint" in seg or "model_state" in seg or "state_dict" in seg,
            "mentions_search_config": "search_config" in seg or "c_puct" in seg or "maximum_branching" in seg,
            "mentions_root": "root" in seg,
            "mentions_task": "task" in seg,
            "mentions_workplan": "workplan" in seg or "manifest" in seg,
            "excerpt": get_segment(lines, start, end, pad=2),
        }
        records.append(rec)

# Add top-level assignments/calls that define fingerprint/identity formulas outside functions.
for p in iter_py():
    try:
        text = p.read_text(encoding="utf-8")
        tree = ast.parse(text, filename=str(p))
    except Exception:
        continue
    lines = text.splitlines()
    for node in tree.body:
        if isinstance(node, (ast.Assign, ast.AnnAssign)):
            names = []
            if isinstance(node, ast.Assign):
                targets = node.targets
            else:
                targets = [node.target]
            for t in targets:
                if isinstance(t, ast.Name):
                    names.append(t.id)
                elif isinstance(t, ast.Attribute):
                    names.append(t.attr)
            joined = " ".join(names)
            seg = source_lower(node, text)
            cats = classify_node(joined, seg)
            if cats:
                start = getattr(node, "lineno", 1)
                end = getattr(node, "end_lineno", start)
                records.append({
                    "path": rel(p),
                    "sha256": sha256_file(p),
                    "kind": type(node).__name__,
                    "name": joined or "<assignment>",
                    "line_start": start,
                    "line_end": end,
                    "categories": cats,
                    "uses_hash_primitive": has_any(seg, HASH_TERMS),
                    "mentions_checkpoint": "checkpoint" in seg or "model_state" in seg or "state_dict" in seg,
                    "mentions_search_config": "search_config" in seg or "c_puct" in seg or "maximum_branching" in seg,
                    "mentions_root": "root" in seg,
                    "mentions_task": "task" in seg,
                    "mentions_workplan": "workplan" in seg or "manifest" in seg,
                    "excerpt": get_segment(lines, start, end, pad=2),
                })

# Deduplicate exact same node/category records.
dedup = {}
for r in records:
    k = (r["path"], r["kind"], r["name"], r["line_start"], r["line_end"], tuple(r["categories"]))
    dedup[k] = r
records = list(dedup.values())

# Rank likely authorities: direct name hit + actual hash primitive + cross-domain inputs.
def authority_score(r: Dict[str, Any], cat: str) -> int:
    s = 0
    name = r["name"].lower()
    if cat in r["categories"]: s += 4
    if r["uses_hash_primitive"]: s += 3
    if r["mentions_checkpoint"]: s += 2
    if r["mentions_search_config"]: s += 2
    if r["mentions_root"]: s += 1
    if r["mentions_task"]: s += 1
    if r["mentions_workplan"]: s += 1
    if cat == "task_identity" and any(x in name for x in ("task_id","identity","fingerprint")): s += 4
    if cat == "model_state_fingerprint" and ("model_state" in name or "checkpoint" in name): s += 4
    if cat == "search_config_fingerprint" and ("search" in name and ("fingerprint" in name or "config" in name)): s += 4
    if cat == "workplan_fingerprint" and ("workplan" in name or "manifest" in name): s += 4
    return s

categories = {}
for cat in ("task_identity","model_state_fingerprint","search_config_fingerprint","workplan_fingerprint"):
    rr = [dict(r, authority_score=authority_score(r, cat)) for r in records if cat in r["categories"]]
    rr.sort(key=lambda x: (-x["authority_score"], x["path"], x["line_start"]))
    categories[cat] = rr

# Search JSON workplans containing all Fresh8 roots, to connect code helpers to observed schema.
json_matches: List[Dict[str, Any]] = []
roots_set = set(FRESH8)
json_scan_roots = [
    PROJECT / "runs",
    PROJECT / "outputs",
    PROJECT / "cache",
    PROJECT / "artifacts",
]
seen = set()
max_json_bytes = 64 * 1024 * 1024

def walk_find(obj: Any, key_terms: Tuple[str, ...], found: Dict[str, List[Any]], prefix=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            kl = str(k).lower()
            if any(t in kl for t in key_terms):
                found.setdefault(str(k), []).append(v)
            walk_find(v, key_terms, found, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj[:5000]):
            walk_find(v, key_terms, found, f"{prefix}[{i}]")

for base in json_scan_roots:
    if not base.exists():
        continue
    for p in base.rglob("*.json"):
        if p in seen:
            continue
        seen.add(p)
        try:
            if p.stat().st_size > max_json_bytes:
                continue
            raw = p.read_text(encoding="utf-8")
        except Exception:
            continue
        root_hits = [r for r in FRESH8 if r in raw]
        if len(root_hits) < 8:
            continue
        try:
            obj = json.loads(raw)
        except Exception:
            continue
        found: Dict[str, List[Any]] = {}
        walk_find(obj, ("task_id","identity","fingerprint","checkpoint","search_config","root"), found)
        # Summarize scalar values only; do not dump giant payloads.
        scalar_found = {}
        for k, vals in found.items():
            sv = []
            for v in vals:
                if isinstance(v, (str, int, float, bool)) or v is None:
                    sv.append(v)
            if sv:
                scalar_found[k] = sv[:64]
        json_matches.append({
            "path": rel(p),
            "sha256": sha256_file(p),
            "size_bytes": p.stat().st_size,
            "fresh8_root_hits": len(root_hits),
            "observed_scalar_identity_fields": scalar_found,
        })

# Determine whether there is one exact helper chain strong enough to authorize builder engineering.
# We require a concrete code authority for each dynamic domain and evidence that task identity
# depends on root plus checkpoint/model state and search config, directly or via a workplan/task payload.
task_candidates = categories["task_identity"]
model_candidates = categories["model_state_fingerprint"]
search_candidates = categories["search_config_fingerprint"]
workplan_candidates = categories["workplan_fingerprint"]

strong_task = [r for r in task_candidates if r["authority_score"] >= 9 and r["uses_hash_primitive"]]
strong_model = [r for r in model_candidates if r["authority_score"] >= 9 and r["uses_hash_primitive"]]
strong_search = [r for r in search_candidates if r["authority_score"] >= 9 and r["uses_hash_primitive"]]
strong_workplan = [r for r in workplan_candidates if r["authority_score"] >= 9 and r["uses_hash_primitive"]]

# Cross-reference callers by function names. This is textual on purpose after AST definition discovery:
# it makes delegation visible in excerpts rather than guessing semantics.
all_py_text: Dict[str, str] = {}
for p in iter_py():
    try:
        all_py_text[rel(p)] = p.read_text(encoding="utf-8")
    except Exception:
        pass

def callers_for(name: str, max_items=20) -> List[Dict[str, Any]]:
    if not name or name.startswith("<"):
        return []
    pat = re.compile(r"\b" + re.escape(name) + r"\b")
    out = []
    for rp, text in all_py_text.items():
        lines = text.splitlines()
        for i, line in enumerate(lines, 1):
            if pat.search(line):
                out.append({"path": rp, "line": i, "text": line.strip()[:500]})
                if len(out) >= max_items:
                    return out
    return out

top_authorities = {}
for cat, arr in categories.items():
    top = arr[:8]
    top_authorities[cat] = []
    for r in top:
        x = dict(r)
        x["references"] = callers_for(r["name"], 12)
        top_authorities[cat].append(x)

# Conservative semantic readiness:
# - exact formulas must exist in source (not inferred from old JSON IDs),
# - both checkpoint/model-state and search config fingerprints must be source-derived,
# - at least one task/workplan identity authority must hash/canonicalize data,
# - observed Fresh8 workplans remain evidence only.
exact_formula_domains = {
    "task_identity": bool(strong_task),
    "model_state_fingerprint": bool(strong_model),
    "search_config_fingerprint": bool(strong_search),
    "workplan_fingerprint": bool(strong_workplan),
}
dedicated_builder_engineering_allowed = (
    exact_formula_domains["task_identity"]
    and exact_formula_domains["model_state_fingerprint"]
    and exact_formula_domains["search_config_fingerprint"]
)

if dedicated_builder_engineering_allowed:
    classification = "EXACT_DYNAMIC_IDENTITY_AND_FINGERPRINT_AUTHORITIES_RESOLVED_DEDICATED_CANDIDATE_WORKPLAN_BUILDER_MAY_BE_ENGINEERED"
    nxt = "120F30E_R9F_C3_R8C3B_BUILD_CONTENT_ADDRESSED_CANDIDATE_BOUND_FRESH8_WORKPLAN"
else:
    # Distinguish missing helper from likely delegation/inline formulas needing exact caller audit.
    any_each = bool(task_candidates) and bool(model_candidates) and bool(search_candidates)
    if any_each:
        classification = "IDENTITY_HELPERS_FOUND_BUT_EXACT_DYNAMIC_HASH_CHAIN_NOT_PROVEN_REQUIRES_FOCUSED_CALL_CHAIN_AUDIT"
        nxt = "120F30E_R9F_C3_R8C3A_R2_AUDIT_FOCUSED_IDENTITY_HASH_CALL_CHAIN"
    else:
        classification = "EXACT_IDENTITY_OR_FINGERPRINT_AUTHORITY_MISSING_REQUIRES_MINIMAL_BUILDER_BOUNDARY_AUDIT"
        nxt = "120F30E_R9F_C3_R8C3A_R2_AUDIT_MINIMAL_IDENTITY_BUILDER_BOUNDARY"

report = {
    "stage": STAGE,
    "classification": classification,
    "project": str(PROJECT),
    "read_only": True,
    "fresh8_roots": FRESH8,
    "python_parse_error_count": len(parse_errors),
    "python_parse_errors": parse_errors[:50],
    "matching_fresh8_json_count": len(json_matches),
    "matching_fresh8_json": json_matches[:30],
    "category_counts": {k: len(v) for k, v in categories.items()},
    "strong_authority_counts": {
        "task_identity": len(strong_task),
        "model_state_fingerprint": len(strong_model),
        "search_config_fingerprint": len(strong_search),
        "workplan_fingerprint": len(strong_workplan),
    },
    "exact_formula_domains": exact_formula_domains,
    "dedicated_builder_engineering_allowed": dedicated_builder_engineering_allowed,
    "candidate_workplan_build_allowed_yet": False,
    "top_authorities": top_authorities,
    "next": nxt,
    "frozen_requirements": {
        "copy_old_task_ids_forbidden": True,
        "copy_old_workplan_fingerprint_forbidden": True,
        "candidate_checkpoint_must_be_explicit": True,
        "fresh_tree_required": True,
        "maximum_branching": 4,
        "maximum_on_demand_proposals": 8,
        "on_demand_candidate_limit": 8,
        "on_demand_cumulative_probability": 0.95,
        "on_demand_proposal_multiplier": 2,
        "search_only": True,
        "native_backup_started": False,
        "training_started": False,
        "promotion_allowed": False,
    },
    "modifications": {
        "source": False, "runner": False, "checkpoint": False, "registry": False,
        "replay": False, "ledger": False, "wave2": False, "cache": False,
    },
    "runtime": {
        "gpu_used": False, "provider_inference_called": False, "mcts_used": False,
        "native_backup_started": False, "training_started": False,
    },
}
REPORT.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n", encoding="utf-8")

with DETAILS.open("w", encoding="utf-8") as f:
    f.write(f"STAGE={STAGE}\n")
    f.write(f"CLASSIFICATION={classification}\n")
    f.write(f"DEDICATED_BUILDER_ENGINEERING_ALLOWED={str(dedicated_builder_engineering_allowed).lower()}\n")
    f.write("CANDIDATE_WORKPLAN_BUILD_ALLOWED_YET=false\n")
    f.write(f"MATCHING_FRESH8_JSON_COUNT={len(json_matches)}\n")
    f.write("CATEGORY_COUNTS=" + json.dumps({k: len(v) for k, v in categories.items()}, sort_keys=True) + "\n")
    f.write("STRONG_AUTHORITY_COUNTS=" + json.dumps(report["strong_authority_counts"], sort_keys=True) + "\n")
    f.write("EXACT_FORMULA_DOMAINS=" + json.dumps(exact_formula_domains, sort_keys=True) + "\n")
    f.write(f"NEXT={nxt}\n\n")
    for cat in ("task_identity","model_state_fingerprint","search_config_fingerprint","workplan_fingerprint"):
        f.write("=" * 100 + "\n")
        f.write(f"CATEGORY={cat}\n")
        for idx, r in enumerate(top_authorities[cat], 1):
            f.write("-" * 100 + "\n")
            f.write(
                f"[{idx}] {r['path']}:{r['line_start']}-{r['line_end']} "
                f"{r['kind']} {r['name']} score={r['authority_score']} "
                f"hash={r['uses_hash_primitive']}\n"
            )
            f.write(r["excerpt"] + "\n")
            if r["references"]:
                f.write("REFERENCES:\n")
                for q in r["references"]:
                    f.write(f"  {q['path']}:{q['line']}  {q['text']}\n")
        f.write("\n")
    f.write("=" * 100 + "\nMATCHING_FRESH8_JSON\n")
    for j in json_matches[:30]:
        f.write(f"{j['path']} sha256={j['sha256']} size={j['size_bytes']}\n")
        fields = j.get("observed_scalar_identity_fields", {})
        for k, vals in sorted(fields.items()):
            f.write(f"  {k}={json.dumps(vals, ensure_ascii=False)[:2000]}\n")
        f.write("\n")

print(f"CLASSIFICATION={classification}")
print(f"MATCHING_FRESH8_JSON_COUNT={len(json_matches)}")
print(f"TASK_IDENTITY_HELPER_COUNT={len(task_candidates)}")
print(f"MODEL_STATE_FP_HELPER_COUNT={len(model_candidates)}")
print(f"SEARCH_CONFIG_FP_HELPER_COUNT={len(search_candidates)}")
print(f"WORKPLAN_FP_HELPER_COUNT={len(workplan_candidates)}")
print(f"STRONG_TASK_IDENTITY_AUTHORITY_COUNT={len(strong_task)}")
print(f"STRONG_MODEL_STATE_FP_AUTHORITY_COUNT={len(strong_model)}")
print(f"STRONG_SEARCH_CONFIG_FP_AUTHORITY_COUNT={len(strong_search)}")
print(f"STRONG_WORKPLAN_FP_AUTHORITY_COUNT={len(strong_workplan)}")
print("EXACT_FORMULA_DOMAINS=" + json.dumps(exact_formula_domains, sort_keys=True))
print(f"DEDICATED_BUILDER_ENGINEERING_ALLOWED={str(dedicated_builder_engineering_allowed).lower()}")
print("CANDIDATE_WORKPLAN_BUILD_ALLOWED_YET=false")
print(f"NEXT={nxt}")
print(f"REPORT={REPORT}")
print(f"DETAILS={DETAILS}")
PY
rc=$?
set -e

if [[ "$rc" -ne 0 ]]; then
  fail "$rc"
fi

# Fail closed if the audit did not emit its durable report.
[[ -s "$REPORT" ]] || fail 21
[[ -s "$DETAILS" ]] || fail 22

# Read-only stage: classification can require a follow-up audit without making this stage itself fail.
"$PYTHON" - "$REPORT" <<'PY'
import json, sys
p=sys.argv[1]
d=json.load(open(p, encoding="utf-8"))
required = [
    "classification", "exact_formula_domains",
    "dedicated_builder_engineering_allowed",
    "candidate_workplan_build_allowed_yet", "next",
]
missing=[k for k in required if k not in d]
if missing:
    raise SystemExit("missing report keys: " + ",".join(missing))
if d["candidate_workplan_build_allowed_yet"] is not False:
    raise SystemExit("audit stage must not authorize candidate workplan build directly")
PY
rc=$?
[[ "$rc" -eq 0 ]] || fail "$rc"

# Reprint compact status from durable report, not from grep-derived assumptions.
"$PYTHON" - "$REPORT" <<'PY'
import json, sys
d=json.load(open(sys.argv[1], encoding="utf-8"))
print("STAGE_120F30E_R9F_C3_R8C3A_R1_STATUS=PASS")
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_INFERENCE_CALLED=false")
print("MCTS_USED=false")
print("NATIVE_BACKUP_STARTED=false")
print("TRAINING_STARTED=false")
print("REPORT=" + sys.argv[1])
PY
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
