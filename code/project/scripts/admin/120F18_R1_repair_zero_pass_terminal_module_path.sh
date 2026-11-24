#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F18_R1
# Repair the Stage 93 terminal-candidate portfolio module path used by F18,
# then re-run the real zero-pass terminal evaluation.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage18="$project/scripts/admin/120F18_initialize_zero_pass_interleaved_terminal_evaluations.sh"
    local cli="$project/scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
    local authoritative="$project/src/foldbindrl/mcts/terminal_candidate_portfolio.py"
    local legacy="$project/src/foldbindrl/mcts/terminal_portfolio.py"
    local summary="$log_root/120F18_R1_SUMMARY.txt"
    local log_file="$log_root/120F18_R1_repair_zero_pass_terminal_module_path.log"
    local report backup patch_rc=0 help_rc=0 import_rc=0 stage18_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage18" ] || [ ! -f "$cli" ] \
            || [ ! -f "$authoritative" ]; then
        {
            echo 'STAGE_120F18_R1_STATUS=FAIL'
            echo 'RC=121811'
            echo 'REASON=F18_CLI_INSTALLER_OR_AUTHORITATIVE_MODULE_MISSING'
            echo "STAGE18=$stage18"
            echo "CLI=$cli"
            echo "AUTHORITATIVE_MODULE=$authoritative"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    report="$log_root/foldbindrl_stage120f18_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin" "$backup/scripts/data"
    cp -p "$stage18" "$backup/scripts/admin/" \
        >> "$log_file" 2>&1 || return 121
    cp -p "$cli" "$backup/scripts/data/" \
        >> "$log_file" 2>&1 || return 121

    "$python_bin" - "$stage18" "$cli" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

old = "foldbindrl.mcts.terminal_portfolio"
new = "foldbindrl.mcts.terminal_candidate_portfolio"
for raw in sys.argv[1:]:
    path = Path(raw)
    text = path.read_text(encoding="utf-8")
    old_count = text.count(old)
    new_count = text.count(new)
    if old_count == 1 and new_count == 0:
        path.write_text(text.replace(old, new, 1), encoding="utf-8")
    elif old_count == 0 and new_count == 1:
        pass
    else:
        raise SystemExit(
            f"F18_MODULE_PATH_SOURCE_NOT_RECOGNIZED:{path}:old={old_count}:new={new_count}"
        )
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$cli" >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" "$cli" --help \
            >> "$log_file" 2>&1 || help_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || import_rc=$?
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
)
assert TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT == "mcts-terminal-candidate-portfolio-v1"
print("F18_AUTHORITATIVE_TERMINAL_PORTFOLIO_IMPORT=PASS")
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$help_rc" -ne 0 ] || [ "$import_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage18")" "$stage18" 2>/dev/null || true
        cp -p "$backup/scripts/data/$(basename "$cli")" "$cli" 2>/dev/null || true
        {
            echo 'STAGE_120F18_R1_STATUS=FAIL'
            echo 'RC=121812'
            echo "PATCH_RC=$patch_rc"
            echo "HELP_RC=$help_rc"
            echo "IMPORT_RC=$import_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage18" \
        >> "$log_file" 2>&1 || stage18_rc=$?
    if [ "$stage18_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F18_SUMMARY.txt" \
                "$log_root/120F18_zero_pass_terminal_evaluations.json" \
                "$stage18" "$cli" "$legacy" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import json
import pathlib
import sys

summary_path = pathlib.Path(sys.argv[1])
result_path = pathlib.Path(sys.argv[2])
stage_path = pathlib.Path(sys.argv[3])
cli_path = pathlib.Path(sys.argv[4])
legacy_path = pathlib.Path(sys.argv[5])
if not summary_path.is_file() or "STAGE_120F18_STATUS=PASS" not in summary_path.read_text():
    raise SystemExit("re-executed F18 summary is not PASS")
result = json.loads(result_path.read_text(encoding="utf-8"))
required = {
    "status": "PASS",
    "candidate_count": 2,
    "negative_terminal_candidate_count": 2,
    "backup_ready_count": 2,
    "backup_value_minimum": -1.0,
    "backup_value_median": -1.0,
    "backup_value_maximum": -1.0,
    "chemistry_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
    "anchor_execution_status": "SKIPPED_NO_VALID_CANDIDATES",
    "native_terminal_tree_backup_count": 0,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"re-executed F18 result differs: {key}")
old = "foldbindrl.mcts.terminal_portfolio"
new = "foldbindrl.mcts.terminal_candidate_portfolio"
for path in (stage_path, cli_path):
    text = path.read_text(encoding="utf-8")
    if old in text or text.count(new) != 1:
        raise SystemExit(f"F18 authoritative import path differs: {path}")
print("F18_REAL_ZERO_PASS_REEXECUTION=PASS")
print(f"LEGACY_MODULE_PRESENT={legacy_path.is_file()}")
PY
    fi

    if [ "$stage18_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F18_R1_STATUS=FAIL'
            echo 'RC=121819'
            echo "STAGE18_RC=$stage18_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'MODULE_PATH_REPAIR_PRESERVED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 121
    fi

    local terminal_sha terminal_path
    terminal_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$log_root/120F18_zero_pass_terminal_evaluations.json")"
    terminal_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$log_root/120F18_zero_pass_terminal_evaluations.json")"
    {
        echo 'STAGE_120F18_R1_STATUS=PASS'
        echo 'AUTHORITATIVE_TERMINAL_CANDIDATE_PORTFOLIO_IMPORT_REPAIRED=true'
        echo 'F18_INSTALLER_IMPORT_REPAIRED=true'
        echo 'F18_INSTALLED_CLI_IMPORT_REPAIRED=true'
        echo 'REAL_ZERO_PASS_TERMINAL_REEXECUTION_COMPLETE=true'
        echo 'NEGATIVE_TERMINAL_CANDIDATE_COUNT=2'
        echo 'MCTS_BACKUP_VALUE=-1.0'
        echo 'EXACTLY_ONCE_BACKUP_STATUS=PENDING_LEDGER_COMMIT'
        echo 'FROZEN_THRESHOLDS_UNCHANGED=true'
        echo 'TERMINAL_REWARD_SEMANTICS_UNCHANGED=true'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo 'ROLLBACK_APPLIED=false'
        echo "TERMINAL_EVALUATION_SHA256=$terminal_sha"
        echo "TERMINAL_EVALUATION=$terminal_path"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
