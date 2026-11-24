#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R20"
TMP_ROOT="/tmp/a_x"

R19_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R19_primitive_signature_output_test_boundary.json"
R19_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R19_audit_exact_terminal_primitive_call_signatures_output_contracts_and_test_boundary.sh"
R19_SCRIPT_SHA="e2b4cb5f6de3f1e3633f170af02a8e3770cb5bbb499df3663696425357bbae86"

R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"
R7_REPORT_SHA="15e5831c863a6607809c0633f070eef060afc31d920126d724f9c20ba981c847"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_unsafe_primitive_and_esmfold_lifecycle.json"
DETAILS="${TMP_ROOT}/${STAGE}_unsafe_primitive_and_esmfold_lifecycle.txt"
LOG="${TMP_ROOT}/${STAGE}_unsafe_primitive_and_esmfold_lifecycle.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_unsafe_primitive_and_esmfold_lifecycle_excerpts.txt"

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

for p in "$R19_REPORT" "$R19_SCRIPT" "$R7_REPORT" "$MINCFG_AUTH"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R19_REPORT" \
  "$R19_SCRIPT" "$R19_SCRIPT_SHA" \
  "$R7_REPORT" "$R7_REPORT_SHA" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r19_report_s,
    r19_script_s, r19_script_sha,
    r7_report_s, r7_report_sha,
    mincfg_s, mincfg_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R19_REPORT = Path(r19_report_s).resolve()
R19_SCRIPT = Path(r19_script_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
MINCFG = Path(mincfg_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

DANGEROUS_CALL_TOKENS = (
    "optimizer.step",
    ".backward",
    "train_model",
    "run_training",
    "stage17",
    "promote",
    "promotion",
    "update_registry",
    "write_registry",
    "set_current",
    "activate_checkpoint",
)
ESMFOLD_TOKENS = ("esmfold", "esm_fold", "esm-fold")
START_TOKENS = ("start", "launch", "spawn", "resident", "worker", "serve", "ensure")
STOP_TOKENS = ("stop", "shutdown", "terminate", "close", "cleanup", "release", "kill")
PREDICT_TOKENS = ("predict", "infer", "fold", "evaluate", "request")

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
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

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
        return (ast.get_source_segment(text, node) or "").strip()
    except Exception:
        return ""

def find_function(path: Path, symbol: str):
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
            return text, tree, node
    return None

def scan_lifecycle_module(path: Path, reason: str) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    low_all = text.lower()

    functions = []
    start = []
    stop = []
    predict = []
    process_start = []
    process_stop = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            name = node.name
            low = name.lower()
            rec = {
                "symbol": name,
                "line": int(node.lineno),
                "args": [a.arg for a in node.args.args] + [a.arg for a in node.args.kwonlyargs],
            }
            functions.append(rec)
            if any(t in low for t in START_TOKENS):
                start.append(rec)
            if any(t in low for t in STOP_TOKENS):
                stop.append(rec)
            if any(t in low for t in PREDICT_TOKENS):
                predict.append(rec)

        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func) or ""
        call = source_segment(text, node)
        low = f"{name} {call}".lower()

        if any(t in low for t in ESMFOLD_TOKENS):
            if any(t in low for t in ("subprocess.popen", "create_subprocess", "popen(")):
                process_start.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call[:1600],
                })
            if any(t in low for t in (".terminate(", ".kill(", "shutdown", "cleanup", "close")):
                process_stop.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call[:1600],
                })

    # Only accept lifecycle evidence in modules actually related to ESMFold.
    esmfold_module = any(t in low_all for t in ESMFOLD_TOKENS)
    ready = bool(
        esmfold_module
        and (start or process_start)
        and (stop or process_stop)
        and predict
    )

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "reason": reason,
        "esmfold_module": esmfold_module,
        "start_surfaces": start,
        "stop_surfaces": stop,
        "predict_surfaces": predict,
        "process_start_calls": process_start,
        "process_stop_calls": process_stop,
        "lifecycle_ready": ready,
    }

# ------------------------------------------------------------------
# 1. Preconditions.
# ------------------------------------------------------------------
require_sha(R19_SCRIPT, r19_script_sha, "R19_SCRIPT")
require_sha(R7_REPORT, r7_report_sha, "R7_REPORT")
require_sha(MINCFG, mincfg_sha, "MINCFG_AUTHORITY")

r19 = load_json(R19_REPORT)
r7 = load_json(R7_REPORT)
mincfg = load_json(MINCFG)

if r19.get("status") != "PASS":
    raise BoundaryError("R19_NOT_PASS")
if r19.get("forbidden_primitive_count") != 1:
    raise BoundaryError("R19_FORBIDDEN_PRIMITIVE_COUNT_DIFFERS")
if r19.get("esmfold_lifecycle_status") != "DELEGATED_LIFECYCLE_REQUIRES_FOCUSED_ADAPTER_AUDIT":
    raise BoundaryError("R19_ESMFOLD_LIFECYCLE_STATUS_DIFFERS")
if r7.get("status") != "PASS" or r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R7_DATAFLOW_NOT_PROVEN")
if mincfg.get("contract") != "minimal-terminal-config-authority-v1":
    raise BoundaryError("MINCFG_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")

# ------------------------------------------------------------------
# 2. Determine whether R19's forbidden primitive is a lexical false positive.
# ------------------------------------------------------------------
forbidden = r19.get("forbidden_primitives")
if not isinstance(forbidden, list) or len(forbidden) != 1:
    raise BoundaryError("FORBIDDEN_PRIMITIVE_RECORD_INVALID")

rec = forbidden[0]
rel = rec.get("path")
symbol = rec.get("symbol")
if not isinstance(rel, str) or not isinstance(symbol, str):
    raise BoundaryError("FORBIDDEN_PRIMITIVE_FIELDS_INVALID")

unsafe_path = PROJECT / rel
if not unsafe_path.is_file():
    raise BoundaryError(f"FORBIDDEN_PRIMITIVE_PATH_MISSING:{rel}")

found = find_function(unsafe_path, symbol)
if found is None:
    raise BoundaryError(f"FORBIDDEN_PRIMITIVE_SYMBOL_MISSING:{symbol}")

text, tree, fn = found

actual_dangerous_calls = []
registry_like_writes = []
lexical_mentions = []

doc = ast.get_docstring(fn, clean=False) or ""
for token in DANGEROUS_CALL_TOKENS:
    if token in doc.lower():
        lexical_mentions.append({
            "kind": "docstring",
            "token": token,
        })

for node in ast.walk(fn):
    if isinstance(node, ast.Call):
        name = callable_name(node.func) or ""
        call = source_segment(text, node)
        low = f"{name} {call}".lower()

        matched = [t for t in DANGEROUS_CALL_TOKENS if t in low]
        if matched:
            actual_dangerous_calls.append({
                "line": int(node.lineno),
                "name": name,
                "matched": matched,
                "text": call[:1800],
            })

        lname = name.lower()
        if any(t in lname for t in ("write_text", "write_bytes", "json.dump", "replace", "rename")):
            if any(t in low for t in ("registry", "current.json", "promotion", "promote")):
                registry_like_writes.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call[:1800],
                })

    elif isinstance(node, (ast.Assign, ast.AnnAssign, ast.If, ast.Return)):
        txt = source_segment(text, node)
        low = txt.lower()
        hits = [t for t in ("promotion", "promote", "registry", "stage17") if t in low]
        if hits:
            lexical_mentions.append({
                "kind": type(node).__name__,
                "line": int(getattr(node, "lineno", 0) or 0),
                "hits": hits,
                "text": txt[:1600],
            })

actual_side_effect = bool(actual_dangerous_calls or registry_like_writes)
false_positive = bool(not actual_side_effect and lexical_mentions)

# ------------------------------------------------------------------
# 3. Exact ESMFold dependency candidates from R19 lifecycle records.
# ------------------------------------------------------------------
candidate_modules = {}

for dep in r19.get("dependency_lifecycle_records", []) or []:
    if not isinstance(dep, dict):
        continue
    ext = dep.get("external_hits")
    if not isinstance(ext, dict) or not ext.get("esmfold"):
        continue
    drel = dep.get("path")
    if isinstance(drel, str) and (PROJECT / drel).is_file():
        candidate_modules[drel] = "R19_DEPENDENCY_LIFECYCLE_RECORD"

# Also scan source for a dedicated ESMFold resident/worker implementation.
discovered = []
src_root = PROJECT / "src" / "foldbindrl"
for p in src_root.rglob("*.py"):
    try:
        raw = p.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        continue
    low = raw.lower()
    if not any(t in low for t in ESMFOLD_TOKENS):
        continue
    if "resident" not in low and "worker" not in low:
        continue
    drel = str(p.relative_to(PROJECT))
    if drel not in candidate_modules:
        discovered.append(drel)

exact_modules = [
    scan_lifecycle_module(PROJECT / drel, reason)
    for drel, reason in sorted(candidate_modules.items())
]
discovered_modules = [
    scan_lifecycle_module(
        PROJECT / drel,
        "DISCOVERED_ESMFOLD_RESIDENT_OR_WORKER_MODULE",
    )
    for drel in sorted(discovered)
]

exact_ready = [m for m in exact_modules if m["lifecycle_ready"]]
discovered_ready = [m for m in discovered_modules if m["lifecycle_ready"]]

esmfold_exact_integrated_lifecycle_ready = bool(exact_ready)
esmfold_capability_exists_not_integrated = bool(
    not exact_ready and discovered_ready
)

# ------------------------------------------------------------------
# 4. Decision.
# ------------------------------------------------------------------
if actual_side_effect:
    classification = (
        "R19_FORBIDDEN_PRIMITIVE_CONFIRMED_REAL_SIDE_EFFECT_THIN_ORCHESTRATOR_"
        "BOUNDARY_UNSAFE_REQUIRES_ALTERNATE_SAFE_PRIMITIVE_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R21_AUDIT_ALTERNATE_SAFE_TERMINAL_PRIMITIVE"
    )
elif esmfold_exact_integrated_lifecycle_ready:
    classification = (
        "R19_FORBIDDEN_PRIMITIVE_CONFIRMED_LEXICAL_FALSE_POSITIVE_AND_"
        "EXACT_ESMFOLD_RUN_SCOPED_LIFECYCLE_INTEGRATION_PROVEN_READY_FOR_"
        "BACKUP_AND_MINIMAL_TERMINAL_ONLY_ENTRYPOINT_SOURCE_CHANGE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R21_BACKUP_AND_IMPLEMENT_MINIMAL_DEDICATED_"
        "TERMINAL_ONLY_ENTRYPOINT"
    )
elif esmfold_capability_exists_not_integrated:
    classification = (
        "R19_FORBIDDEN_PRIMITIVE_CONFIRMED_LEXICAL_FALSE_POSITIVE_ESMFOLD_"
        "RESIDENT_CAPABILITY_EXISTS_BUT_EXACT_PRIMITIVE_INTEGRATION_UNPROVEN_"
        "REQUIRES_THIN_ADAPTER_INTEGRATION_BOUNDARY_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R21_AUDIT_ESMFOLD_RESIDENT_ADAPTER_INTEGRATION_"
        "BOUNDARY_FOR_TERMINAL_ONLY_ENTRYPOINT"
    )
else:
    classification = (
        "R19_FORBIDDEN_PRIMITIVE_CONFIRMED_LEXICAL_FALSE_POSITIVE_BUT_"
        "ESMFOLD_RUN_SCOPED_LIFECYCLE_REMAINS_UNRESOLVED_REQUIRES_FOCUSED_"
        "WORKER_LIFECYCLE_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R21_AUDIT_ESMFOLD_RUN_SCOPED_WORKER_LIFECYCLE"
    )

source_change_ready = bool(
    not actual_side_effect and esmfold_exact_integrated_lifecycle_ready
)

# ------------------------------------------------------------------
# 5. Reports.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## FORBIDDEN PRIMITIVE ########\n"
    + json.dumps(
        {
            "r19_record": rec,
            "path": rel,
            "sha256": sha256_file(unsafe_path),
            "symbol": symbol,
            "actual_dangerous_calls": actual_dangerous_calls,
            "registry_like_writes": registry_like_writes,
            "lexical_mentions": lexical_mentions,
        },
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## EXACT ESMFOLD MODULES ########\n"
    + json.dumps(exact_modules, indent=2, sort_keys=True)
    + "\n\n######## DISCOVERED ESMFOLD MODULES ########\n"
    + json.dumps(discovered_modules, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R20",
    "status": "PASS",
    "classification": classification,
    "r19_forbidden_primitive_path": rel,
    "r19_forbidden_primitive_symbol": symbol,
    "r19_forbidden_hits": rec.get("hits"),
    "unsafe_primitive_sha256": sha256_file(unsafe_path),
    "actual_dangerous_call_count": len(actual_dangerous_calls),
    "registry_like_write_count": len(registry_like_writes),
    "lexical_mention_count": len(lexical_mentions),
    "forbidden_primitive_actual_side_effect": actual_side_effect,
    "forbidden_primitive_false_positive": false_positive,
    "esmfold_exact_dependency_module_count": len(exact_modules),
    "esmfold_exact_ready_module_count": len(exact_ready),
    "esmfold_exact_ready_modules": exact_ready,
    "esmfold_discovered_resident_module_count": len(discovered_modules),
    "esmfold_discovered_ready_module_count": len(discovered_ready),
    "esmfold_discovered_ready_modules": discovered_ready,
    "esmfold_exact_integrated_lifecycle_ready":
        esmfold_exact_integrated_lifecycle_ready,
    "esmfold_resident_capability_exists_but_not_integrated":
        esmfold_capability_exists_not_integrated,
    "source_change_ready": source_change_ready,
    "core_source_modification_required": False,
    "proposed_new_entrypoint":
        "scripts/run/run_controlled_terminal_only_evaluation.py",
    "proposed_test":
        "tests/unit/run/test_controlled_terminal_only_evaluation.py",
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
        f"R19_FORBIDDEN_PRIMITIVE={rel}::{symbol}",
        "R19_FORBIDDEN_HITS="
        + json.dumps(rec.get("hits"), separators=(",", ":")),
        f"ACTUAL_DANGEROUS_CALL_COUNT={len(actual_dangerous_calls)}",
        f"REGISTRY_LIKE_WRITE_COUNT={len(registry_like_writes)}",
        f"LEXICAL_MENTION_COUNT={len(lexical_mentions)}",
        f"FORBIDDEN_PRIMITIVE_ACTUAL_SIDE_EFFECT={'true' if actual_side_effect else 'false'}",
        f"FORBIDDEN_PRIMITIVE_FALSE_POSITIVE={'true' if false_positive else 'false'}",
        f"ESMFOLD_EXACT_DEPENDENCY_MODULE_COUNT={len(exact_modules)}",
        f"ESMFOLD_EXACT_READY_MODULE_COUNT={len(exact_ready)}",
        f"ESMFOLD_DISCOVERED_RESIDENT_MODULE_COUNT={len(discovered_modules)}",
        f"ESMFOLD_DISCOVERED_READY_MODULE_COUNT={len(discovered_ready)}",
        f"ESMFOLD_EXACT_INTEGRATED_LIFECYCLE_READY={'true' if esmfold_exact_integrated_lifecycle_ready else 'false'}",
        f"ESMFOLD_RESIDENT_CAPABILITY_EXISTS_BUT_NOT_INTEGRATED={'true' if esmfold_capability_exists_not_integrated else 'false'}",
        f"SOURCE_CHANGE_READY={'true' if source_change_ready else 'false'}",
        "CORE_SOURCE_MODIFICATION_REQUIRED=false",
        "PROPOSED_NEW_ENTRYPOINT=scripts/run/run_controlled_terminal_only_evaluation.py",
        "PROPOSED_TEST=tests/unit/run/test_controlled_terminal_only_evaluation.py",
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
  echo "===== R8C13_R20 FAILURE ====="
  tail -260 "$LOG"
  fail "$rc" "UNSAFE_PRIMITIVE_AND_ESMFOLD_LIFECYCLE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R19_FORBIDDEN_PRIMITIVE|R19_FORBIDDEN_HITS|ACTUAL_DANGEROUS_CALL_COUNT|REGISTRY_LIKE_WRITE_COUNT|LEXICAL_MENTION_COUNT|FORBIDDEN_PRIMITIVE_ACTUAL_SIDE_EFFECT|FORBIDDEN_PRIMITIVE_FALSE_POSITIVE|ESMFOLD_EXACT_DEPENDENCY_MODULE_COUNT|ESMFOLD_EXACT_READY_MODULE_COUNT|ESMFOLD_DISCOVERED_RESIDENT_MODULE_COUNT|ESMFOLD_DISCOVERED_READY_MODULE_COUNT|ESMFOLD_EXACT_INTEGRATED_LIFECYCLE_READY|ESMFOLD_RESIDENT_CAPABILITY_EXISTS_BUT_NOT_INTEGRATED|SOURCE_CHANGE_READY|CORE_SOURCE_MODIFICATION_REQUIRED|PROPOSED_NEW_ENTRYPOINT|PROPOSED_TEST|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
