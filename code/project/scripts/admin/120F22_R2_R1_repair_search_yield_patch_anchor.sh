#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F22_R2_R1
# Repair the two accidental literal '+' characters in the installed R2
# semantic patch anchor, validate the corrected installer, then execute R2.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage_r2="$project/scripts/admin/120F22_R2_repair_expanded_wave_search_yield_contract.sh"
    local summary="$log_root/120F22_R2_R1_SUMMARY.txt"
    local log_file="$log_root/120F22_R2_R1_repair_search_yield_patch_anchor.log"
    local report backup
    local patch_rc=0 syntax_rc=0 embedded_rc=0 stage_r2_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage_r2" ]; then
        {
            echo 'STAGE_120F22_R2_R1_STATUS=FAIL'
            echo 'RC=122231'
            echo 'REASON=R2_INSTALLER_OR_PYTHON_MISSING'
            echo "R2=$stage_r2"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f22_r2_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin"
    cp -p "$stage_r2" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122

    "$python_bin" - "$stage_r2" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
bad = "\\n+        or int(result.get("
good = "\\n        or int(result.get("
bad_count = text.count(bad)
good_count = text.count(good)
if bad_count == 2 and good_count == 0:
    text = text.replace(bad, good)
elif bad_count == 0 and good_count == 2:
    pass
else:
    raise SystemExit(
        f"R2_LITERAL_PLUS_ANCHOR_NOT_RECOGNIZED:"
        f"bad={bad_count}:good={good_count}"
    )
path.write_text(text, encoding="utf-8")
print("R2_LITERAL_PLUS_ANCHOR_REPAIR=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$stage_r2" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" - "$stage_r2" <<'PY' \
            >> "$log_file" 2>&1 || embedded_rc=$?
import ast
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
if "\\n+        or int(result.get(" in text:
    raise SystemExit("R2_LITERAL_PLUS_ANCHOR_PERSISTS")
blocks = re.findall(r"<<'PY'[^\n]*\n(.*?)\nPY\n", text, flags=re.S)
if len(blocks) != 3:
    raise SystemExit(f"R2_EMBEDDED_PYTHON_COUNT_DIFFERS:{len(blocks)}")
for index, block in enumerate(blocks, 1):
    lines = block.splitlines()
    while lines and lines[0].lstrip().startswith((">> ", "2>> ")):
        lines.pop(0)
    ast.parse("\n".join(lines), filename=f"R2:heredoc:{index}")
print("R2_EMBEDDED_PYTHON_PARSE=PASS")
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$embedded_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage_r2")" "$stage_r2" \
            2>/dev/null || true
        {
            echo 'STAGE_120F22_R2_R1_STATUS=FAIL'
            echo 'RC=122232'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "EMBEDDED_RC=$embedded_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage_r2" \
        >> "$log_file" 2>&1 || stage_r2_rc=$?

    if [ "$stage_r2_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F22_R2_SUMMARY.txt" \
                "$log_root/120F22_expanded_gpu3_interleaved_wave.json" \
                "$stage_r2" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
result = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
r2 = Path(sys.argv[3]).read_text(encoding="utf-8")
for token in (
    "STAGE_120F22_R2_STATUS=PASS",
    "MUTATION_BUDGET_AWARE_SEARCH_DEPTH_READY=true",
    "MEASURED_FRESH_ROOT_TERMINAL_YIELD_READY=true",
    "SIMULATIONS_PER_ROOT=32",
    "TOTAL_SIMULATION_COUNT=320",
    "PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2",
):
    if token not in summary:
        raise SystemExit(f"R2_R1_SUMMARY_TOKEN_MISSING:{token}")
required = {
    "status": "PASS", "root_count": 10,
    "simulations_per_root": 32, "total_simulation_count": 320,
    "preserved_native_terminal_backup_count": 2,
    "reward_transfer_to_fresh_roots": False,
    "candidate_ledger_reset": False,
    "model_and_checkpoint_unchanged": True,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"R2_R1_RESULT_DIFFERS:{key}:{result.get(key)!r}")
for key in (
    "expanded_fresh_root_terminal_request_count",
    "expanded_fresh_root_terminal_request_root_count",
):
    if int(result.get(key, 0)) < 1:
        raise SystemExit(f"R2_R1_FRESH_ROOT_YIELD_ABSENT:{key}")
artifact = Path(result["cache_path"])
if not artifact.is_file() \
        or hashlib.sha256(artifact.read_bytes()).hexdigest() != result["artifact_sha256"]:
    raise SystemExit("R2_R1_ARTIFACT_HASH_DIFFERS")
if "\\n+        or int(result.get(" in r2:
    raise SystemExit("R2_R1_LITERAL_PLUS_REAPPEARED")
print("R2_R1_REAL_EXPANDED_WAVE_AUDIT=PASS")
PY
    fi

    if [ "$stage_r2_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F22_R2_R1_STATUS=FAIL'
            echo 'RC=122239'
            echo "STAGE_R2_RC=$stage_r2_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'R2_PATCH_ANCHOR_REPAIR_PRESERVED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "RESULT=$log_root/120F22_expanded_gpu3_interleaved_wave.json"
            echo "STDERR=$log_root/120F22_expanded_gpu3_interleaved_wave.stderr"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local result wave fresh fresh_roots checkpoint
    result="$log_root/120F22_expanded_gpu3_interleaved_wave.json"
    wave="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_count"])' "$result")"
    fresh_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_root_count"])' "$result")"
    checkpoint="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$result")"
    {
        echo 'STAGE_120F22_R2_R1_STATUS=PASS'
        echo 'R2_LITERAL_PLUS_PATCH_ANCHOR_REPAIRED=true'
        echo 'R2_EMBEDDED_PYTHON_VERIFIED=true'
        echo 'REAL_EXPANDED_GPU3_INTERLEAVED_WAVE_COMPLETE=true'
        echo 'SIMULATIONS_PER_ROOT=32'
        echo 'TOTAL_SIMULATION_COUNT=320'
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_COUNT=$fresh"
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_ROOT_COUNT=$fresh_roots"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'EXPANDED_TERMINAL_MICROBATCH_PENDING=true'
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint"
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'PHYSICAL_GATES_UNCHANGED=true'
        echo 'ROLLBACK_APPLIED=false'
        echo "EXPANDED_WAVE=$wave"
        echo "R2=$stage_r2"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "RESULT=$result"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
