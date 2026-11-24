#!/usr/bin/env bash
# FoldBindRL_next Stage 10AO R2: repair the terminal-workplan config class used by Stage 97 tests.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/99_repair_mcts_portfolio_terminal_config_name.log"
    local stage97="$project/scripts/admin/97_initialize_mcts_portfolio_boltz2_workplan.sh"
    local backup="${log_root}/97_initialize_mcts_portfolio_boltz2_workplan.sh.before_stage10ao_r2.$$"
    local patcher="${log_root}/stage10ao_r2_patcher.$$"
    local patch_rc=0
    local stage97_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$stage97" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AO_R2_STATUS=FAIL\nRC=990\nREASON=STAGE_97_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 990
    fi

    cp "$stage97" "$backup" || {
        printf 'STAGE_10AO_R2_STATUS=FAIL\nRC=991\nREASON=STAGE_97_BACKUP_FAILED\nLOG=%s\n' "$log_file"
        return 991
    }

    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text("utf-8")
old_name = "ProductionTerminalConfig"
new_name = "ProductionTerminalWorkplanConfig"
expected_module = "foldbindrl.workers.boltz2_complex"

if text.count(expected_module) != 2:
    raise SystemExit("STAGE_10AO_R1_WORKERS_NAMESPACE_NOT_PRESENT")
if text.count(old_name) != 2:
    raise SystemExit("STAGE_10AO_R2_CONFIG_SOURCE_NOT_RECOGNIZED")
if new_name in text:
    raise SystemExit("STAGE_10AO_R2_CONFIG_NAME_ALREADY_PRESENT")

text = text.replace(old_name, new_name)
path.write_text(text, "utf-8")
PY

    "$python_bin" "$patcher" "$stage97" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$backup" "$stage97"
        tail -n 80 "$log_file"
        printf 'STAGE_10AO_R2_STATUS=FAIL\nRC=992\nPATCH_RC=%s\nREASON=STAGE_97_REPAIR_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup" "$log_file"
        return 992
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage97" \
        >>"$log_file" 2>&1 || stage97_rc=$?
    if [ "$stage97_rc" -ne 0 ]; then
        tail -n 120 "$log_file"
        printf 'STAGE_10AO_R2_STATUS=FAIL\nRC=993\nSTAGE97_RC=%s\nREASON=REPAIRED_STAGE_97_INSTALL_OR_TEST_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$stage97_rc" "$backup" "$log_file"
        return 993
    fi

    printf '%s\n' \
        'STAGE_10AO_R2_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'STAGE79_WORKERS_NAMESPACE_PRESERVED=true' \
        'PRODUCTION_TERMINAL_WORKPLAN_CONFIG_IMPORT_REPAIRED=true' \
        'STAGE_10AO_INSTALL_AND_TEST_COMPLETE=true' \
        'REAL_BOLTZ_WORKPLAN_BUILD_PENDING=true' \
        'GPU3_BOLTZ2_EXECUTION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "BACKUP=$backup" "LOG=$log_file"
}

main "$@"
