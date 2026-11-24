#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R12_R0"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_silent_r12_failure_${STAMP}"
mkdir -p "$OUT"

LATEST_R12="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R12_single_native_backup_ephemeral_tree_smoke_*' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"

if [ -z "${LATEST_R12:-}" ] || [ ! -d "$LATEST_R12" ]; then
  echo "ERROR=R46_R12_RUN_DIR_NOT_FOUND"
  exit 2
fi

STDERR="$LATEST_R12/python.stderr.log"
RESULT="$LATEST_R12/r46_r12_result.json"
SOURCE="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R12_execute_single_native_backup_on_exact_ephemeral_restored_tree.sh"
REPORT="$OUT/r46_r12_r0_audit.json"

"$PYTHON" - "$LATEST_R12" "$STDERR" "$RESULT" "$SOURCE" >"$REPORT" <<'PY'
from __future__ import annotations
import ast, hashlib, json, pathlib, re, sys

run_dir=pathlib.Path(sys.argv[1]).resolve()
stderr_path=pathlib.Path(sys.argv[2]).resolve()
result_path=pathlib.Path(sys.argv[3]).resolve()
source_path=pathlib.Path(sys.argv[4]).resolve()

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None

stderr=stderr_path.read_text(encoding="utf-8",errors="ignore") if stderr_path.is_file() else ""
result_text=result_path.read_text(encoding="utf-8",errors="ignore") if result_path.is_file() else ""
result_json=None
if result_text.strip():
    try:
        result_json=json.loads(result_text)
    except Exception:
        result_json=None

source=source_path.read_text(encoding="utf-8",errors="ignore") if source_path.is_file() else ""
set_e_present="set -euo pipefail" in source
python_rc_guard_ready=bool(re.search(r'<<\'PY\'.*?\nPY\n\s*\nRC=\$\?',source,re.S))
python_call_has_fail_capture="|| RC=$?" in source or "|| SMOKE_RC=$?" in source

trace_lines=[]
for line in stderr.splitlines():
    s=line.strip()
    if (
        s.startswith("Traceback")
        or s.startswith('File "')
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):",s)
    ):
        trace_lines.append(s)

low=stderr.lower()
if "verified_context consumption mode unresolved" in low:
    failure_class="RESTORE_VERIFIED_CONTEXT_MODE_RESOLUTION_FAILED"
elif "source portfolio" in low or "portfolio" in low and "not found" in low:
    failure_class="PORTFOLIO_LINEAGE_RESOLUTION_FAILED"
elif "search task" in low:
    failure_class="SEARCH_TASK_RESOLUTION_FAILED"
elif "packing root" in low:
    failure_class="PACKING_ROOT_RESOLUTION_FAILED"
elif "verified context" in low:
    failure_class="VERIFIED_CONTEXT_RESOLUTION_FAILED"
elif "restore_tree" in low:
    failure_class="RESTORE_TREE_RUNTIME_FAILED"
elif "restored tree path nodes missing" in low:
    failure_class="RESTORED_TREE_PATH_NODE_MAPPING_FAILED"
elif "node statistic missing" in low:
    failure_class="TREE_STATISTIC_SURFACE_MISMATCH"
elif "commit_terminal_evaluations" in low or "native" in low and "backup" in low:
    failure_class="NATIVE_COMMIT_RUNTIME_FAILED"
elif stderr.strip():
    failure_class="R12_PYTHON_RUNTIME_FAILURE_REQUIRES_EXACT_TRACE_REVIEW"
else:
    failure_class="R12_EXIT_WITHOUT_STDERR_REQUIRES_SHELL_FLOW_REVIEW"

result={
    "contract":"r46-r12-r0-silent-failure-audit-v1",
    "source_run_dir":str(run_dir),
    "source_script":str(source_path),
    "source_script_sha256":sha(source_path),
    "stderr_path":str(stderr_path),
    "stderr_size":len(stderr.encode()),
    "result_path":str(result_path),
    "result_size":len(result_text.encode()),
    "result_json_ready":isinstance(result_json,dict),
    "trace_lines":trace_lines,
    "stderr_tail":"\n".join(stderr.splitlines()[-120:]),
    "failure_class":failure_class,
    "set_e_present":set_e_present,
    "python_rc_guard_after_heredoc":python_rc_guard_ready,
    "python_call_has_inline_failure_capture":python_call_has_fail_capture,
    "silent_summary_root_cause_confirmed":(
        set_e_present
        and python_rc_guard_ready
        and not python_call_has_fail_capture
        and bool(stderr.strip())
    ),
    "production_snapshot_modified":False,
    "production_ledger_modified":False,
    "persistent_native_backup_proven":False,
    "same_tree_continuation_started":False,
    "source_modified":False,
    "cache_modified":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

FAILURE="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["failure_class"])' "$REPORT")"
STDERR_SIZE="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["stderr_size"])' "$REPORT")"
RESULT_SIZE="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["result_size"])' "$REPORT")"
SILENT_CAUSE="$("$PYTHON" -c 'import json,sys;print(str(bool(json.load(open(sys.argv[1]))["silent_summary_root_cause_confirmed"])).lower())' "$REPORT")"

{
  echo "CLASSIFICATION=R46_R12_R0_SILENT_R12_FAILURE_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "PRODUCTION_TREE_SNAPSHOT_MODIFIED=false"
  echo "PRODUCTION_LEDGER_MODIFIED=false"
  echo "PERSISTENT_NATIVE_BACKUP_PROVEN=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "FAILURE_CLASS=$FAILURE"
  echo "STDERR_SIZE=$STDERR_SIZE"
  echo "RESULT_SIZE=$RESULT_SIZE"
  echo "SET_E_SILENT_SUMMARY_ROOT_CAUSE_CONFIRMED=$SILENT_CAUSE"
  "$PYTHON" - "$REPORT" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for x in d["trace_lines"]:
    print("R12_TRACE="+x)
print("R12_STDERR_TAIL_BEGIN")
print(d["stderr_tail"])
print("R12_STDERR_TAIL_END")
PY
  echo "NEXT=R46_R12_R1_PATCH_ONLY_CONFIRMED_EPHEMERAL_RESTORE_OR_NATIVE_COMMIT_FAILURE_AND_ADD_INLINE_RC_CAPTURE"
  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R0_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
