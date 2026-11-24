#!/usr/bin/env bash
# FoldBindRL_next Stage 10AO R1: repair Stage 79 Boltz2 module namespace in Stage 97.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/98_repair_mcts_portfolio_boltz2_module_path.log"
    local stage97="$project/scripts/admin/97_initialize_mcts_portfolio_boltz2_workplan.sh"
    local backup="${log_root}/97_initialize_mcts_portfolio_boltz2_workplan.sh.before_stage10ao_r1.$$"
    local patcher="${log_root}/stage10ao_r1_patcher.$$"
    local patch_rc=0
    local install_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$stage97" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AO_R1_STATUS=FAIL\nRC=980\nREASON=STAGE_97_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 980
    fi
    cp "$stage97" "$backup" || return 981
    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text("utf-8")
wrong_path = "src/foldbindrl/terminal/boltz2_complex.py"
wrong_import = "foldbindrl.terminal.boltz2_complex"
if text.count(wrong_path) != 1 or text.count(wrong_import) != 2:
    raise SystemExit("STAGE_10AO_SOURCE_NOT_RECOGNIZED")
text = text.replace(wrong_path, "src/foldbindrl/workers/boltz2_complex.py", 1)
text = text.replace(wrong_import, "foldbindrl.workers.boltz2_complex")
path.write_text(text, "utf-8")
PY
    "$python_bin" "$patcher" "$stage97" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$backup" "$stage97"
        printf 'STAGE_10AO_R1_STATUS=FAIL\nRC=982\nPATCH_RC=%s\nREASON=STAGE_10AO_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup" "$log_file"
        return 982
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage97" \
        >>"$log_file" 2>&1 || install_rc=$?
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10AO_R1_STATUS=FAIL\nRC=983\nSTAGE97_RC=%s\nREASON=REPAIRED_STAGE_97_INSTALL_OR_TEST_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$install_rc" "$backup" "$log_file"
        return 983
    fi
    printf '%s\n' \
        'STAGE_10AO_R1_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'STAGE79_WORKERS_NAMESPACE_REPAIRED=true' \
        'BOLTZ2_WORKPLAN_CONTRACT_IMPORT_READY=true' \
        'BOLTZ2_WORKPLAN_STORE_IMPORT_READY=true' \
        'STAGE_10AO_INSTALL_AND_TEST_COMPLETE=true' \
        'REAL_BOLTZ_WORKPLAN_BUILD_PENDING=true' \
        'GPU3_BOLTZ2_EXECUTION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "BACKUP=$backup" "LOG=$log_file"
}

main "$@"
