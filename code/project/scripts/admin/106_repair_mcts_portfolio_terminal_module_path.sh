#!/usr/bin/env bash
# FoldBindRL_next Stage 10AT R1: repair the Stage 93 terminal-candidate portfolio module path.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/106_repair_mcts_portfolio_terminal_module_path.log"
    local stage105="$project/scripts/admin/105_initialize_mcts_portfolio_terminal_evaluations.sh"
    local cli="$project/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"
    local test_file="$project/tests/unit/terminal/test_portfolio_terminal_cli_import.py"
    local stage105_backup="${log_root}/105_initialize_mcts_portfolio_terminal_evaluations.sh.before_stage10at_r1.$$"
    local cli_backup="${log_root}/cache_mcts_portfolio_terminal_evaluations.py.before_stage10at_r1.$$"
    local patcher="${log_root}/stage10at_r1_patcher.$$"
    local patch_rc=0
    local help_rc=0
    local test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage105" ] || [ ! -f "$cli" ] \
            || [ ! -f "$project/src/foldbindrl/mcts/terminal_candidate_portfolio.py" ]; then
        printf 'STAGE_10AT_R1_STATUS=FAIL\nRC=1061\nREASON=PYTHON_STAGE105_CLI_OR_STAGE93_MODULE_MISSING\nLOG=%s\n' "$log_file"
        return 1061
    fi
    cp "$stage105" "$stage105_backup" && cp "$cli" "$cli_backup" || {
        printf 'STAGE_10AT_R1_STATUS=FAIL\nRC=1062\nREASON=SOURCE_BACKUP_FAILED\nLOG=%s\n' "$log_file"
        return 1062
    }
    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

old = "foldbindrl.mcts.terminal_portfolio"
new = "foldbindrl.mcts.terminal_candidate_portfolio"
for value in sys.argv[1:]:
    path = Path(value)
    text = path.read_text("utf-8")
    if text.count(old) != 1 or new in text:
        raise SystemExit(f"STAGE_10AT_R1_SOURCE_NOT_RECOGNIZED:{path}")
    path.write_text(text.replace(old, new, 1), "utf-8")
PY
    "$python_bin" "$patcher" "$stage105" "$cli" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$stage105_backup" "$stage105"
        cp "$cli_backup" "$cli"
        tail -n 80 "$log_file"
        printf 'STAGE_10AT_R1_STATUS=FAIL\nRC=1063\nPATCH_RC=%s\nREASON=STAGE105_MODULE_SOURCE_NOT_RECOGNIZED\nLOG=%s\n' \
            "$patch_rc" "$log_file"
        return 1063
    fi

    mkdir -p "$project/tests/unit/terminal" || return 1064
    cat >"$test_file" <<'PY'
import runpy
from pathlib import Path


def test_portfolio_terminal_cli_imports_installed_stage93_module():
    project = Path(__file__).resolve().parents[3]
    namespace = runpy.run_path(
        str(project / "scripts" / "data" / "cache_mcts_portfolio_terminal_evaluations.py")
    )
    assert "TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT" in namespace
    assert callable(namespace["main"])
PY

    PYTHONPATH="$project/src" "$python_bin" "$cli" --help \
        >>"$log_file" 2>&1 || help_rc=$?
    if [ "$help_rc" -eq 0 ]; then
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
            >>"$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$help_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AT_R1_STATUS=FAIL\nRC=1065\nHELP_RC=%s\nTEST_RC=%s\nREASON=TERMINAL_CLI_IMPORT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$help_rc" "$test_rc" "$log_file"
        return 1065
    fi
    printf '%s\n' \
        'STAGE_10AT_R1_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'STAGE93_TERMINAL_CANDIDATE_PORTFOLIO_IMPORT_REPAIRED=true' \
        'INSTALLED_TERMINAL_CLI_REPAIRED=true' \
        'STAGE105_REINSTALL_PATH_REPAIRED=true' \
        'CLI_IMPORT_REGRESSION_TEST_READY=true' \
        'REAL_TERMINAL_EVALUATION_REEXECUTION_REQUIRED=true' \
        'TREE_MUTATION_NOT_PERFORMED=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "HELP_RC=$help_rc" "TEST_RC=$test_rc" \
        "STAGE105_BACKUP=$stage105_backup" "CLI_BACKUP=$cli_backup" "LOG=$log_file"
}

main "$@"
