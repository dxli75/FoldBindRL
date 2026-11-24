#!/usr/bin/env bash
# FoldBindRL_next Stage 10AO R3: accept the audited native terminal-backup field in the Boltz2 executor.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/100_repair_boltz2_learning_state_audit_alias.log"
    local runner="$project/scripts/run/run_boltz2_complex_workplan.py"
    local stage80="$project/scripts/admin/80_initialize_boltz2_cli_complex_executor.sh"
    local test_dir="$project/tests/unit/workers"
    local test_file="$test_dir/test_boltz2_learning_state_audit_alias.py"
    local runner_backup="${log_root}/run_boltz2_complex_workplan.py.before_stage10ao_r3.$$"
    local stage80_backup="${log_root}/80_initialize_boltz2_cli_complex_executor.sh.before_stage10ao_r3.$$"
    local patcher="${log_root}/stage10ao_r3_patcher.$$"
    local patch_rc=0
    local test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -x "$python_bin" ] || [ ! -f "$runner" ] || [ ! -f "$stage80" ]; then
        printf 'STAGE_10AO_R3_STATUS=FAIL\nRC=1001\nREASON=PYTHON_RUNNER_OR_STAGE80_MISSING\nLOG=%s\n' "$log_file"
        return 1001
    fi

    cp "$runner" "$runner_backup" && cp "$stage80" "$stage80_backup" || {
        printf 'STAGE_10AO_R3_STATUS=FAIL\nRC=1002\nREASON=SOURCE_BACKUP_FAILED\nLOG=%s\n' "$log_file"
        return 1002
    }

    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

FUNCTION = '''\n\ndef _assert_pristine_learning_state(workplan):
    backup_keys = ("mcts_backup_count", "native_terminal_tree_backup_count")
    present_keys = [key for key in backup_keys if key in workplan]
    if not present_keys:
        raise Boltz2CLIError("Boltz workplan lacks a terminal-backup audit field")
    try:
        backup_counts = [int(workplan[key]) for key in present_keys]
        replay_count = int(workplan.get("rl_replay_record_count", -1))
    except (TypeError, ValueError) as error:
        raise Boltz2CLIError("Boltz workplan learning-state audit is not integral") from error
    if any(value != 0 for value in backup_counts) or replay_count != 0:
        raise Boltz2CLIError("Boltz workplan already contains learning state")
'''

OLD_CHECK = '''        if int(workplan.get("mcts_backup_count", -1)) != 0 \\
                or int(workplan.get("rl_replay_record_count", -1)) != 0:
            raise Boltz2CLIError("Boltz workplan already contains learning state")'''

NEW_CHECK = '''        _assert_pristine_learning_state(workplan)'''


def patch(path: Path) -> None:
    text = path.read_text("utf-8")
    marker = "\n\ndef _confidence_summary(value):"
    if text.count(marker) != 1 or text.count(OLD_CHECK) != 1:
        raise SystemExit(f"STAGE_10AO_R3_SOURCE_NOT_RECOGNIZED:{path}")
    if "def _assert_pristine_learning_state" in text:
        raise SystemExit(f"STAGE_10AO_R3_ALREADY_PATCHED:{path}")
    text = text.replace(marker, FUNCTION + marker, 1)
    text = text.replace(OLD_CHECK, NEW_CHECK, 1)
    path.write_text(text, "utf-8")


for value in sys.argv[1:]:
    patch(Path(value))
PY

    "$python_bin" "$patcher" "$runner" "$stage80" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$runner_backup" "$runner"
        cp "$stage80_backup" "$stage80"
        tail -n 80 "$log_file"
        printf 'STAGE_10AO_R3_STATUS=FAIL\nRC=1003\nPATCH_RC=%s\nREASON=BOLTZ2_RUNNER_SOURCE_NOT_RECOGNIZED\nLOG=%s\n' \
            "$patch_rc" "$log_file"
        return 1003
    fi

    mkdir -p "$test_dir" || return 1004
    cat >"$test_file" <<'PY'
import runpy
from pathlib import Path

import pytest


RUNNER = Path(__file__).resolve().parents[3] / "scripts" / "run" / "run_boltz2_complex_workplan.py"
NAMESPACE = runpy.run_path(str(RUNNER))
CHECK = NAMESPACE["_assert_pristine_learning_state"]
ERROR = NAMESPACE["Boltz2CLIError"]


def test_accepts_legacy_zero_backup_audit():
    CHECK({"mcts_backup_count": 0, "rl_replay_record_count": 0})


def test_accepts_native_terminal_zero_backup_audit():
    CHECK({"native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0})


@pytest.mark.parametrize(
    "document",
    [
        {"rl_replay_record_count": 0},
        {"mcts_backup_count": 1, "rl_replay_record_count": 0},
        {"native_terminal_tree_backup_count": 1, "rl_replay_record_count": 0},
        {"native_terminal_tree_backup_count": 0, "rl_replay_record_count": 1},
    ],
)
def test_rejects_missing_or_nonzero_learning_state(document):
    with pytest.raises(ERROR):
        CHECK(document)
PY

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" "$project/tests/unit/workers/test_boltz2_cli_complex.py" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -eq 0 ]; then
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
            >>"$log_file" 2>&1 || test_rc=$?
    fi
    if [ "$test_rc" -ne 0 ]; then
        tail -n 140 "$log_file"
        printf 'STAGE_10AO_R3_STATUS=FAIL\nRC=1005\nTEST_RC=%s\nREASON=BOLTZ2_AUDIT_ALIAS_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1005
    fi

    printf '%s\n' \
        'STAGE_10AO_R3_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'LEGACY_MCTS_BACKUP_AUDIT_SUPPORTED=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_AUDIT_SUPPORTED=true' \
        'MISSING_BACKUP_AUDIT_REJECTED=true' \
        'NONZERO_LEARNING_STATE_REJECTED=true' \
        'MCTS_PORTFOLIO_BOLTZ2_EXECUTOR_READY=true' \
        'REAL_GPU3_REEXECUTION_REQUIRED=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "RUNNER_BACKUP=$runner_backup" "STAGE80_BACKUP=$stage80_backup" \
        "LOG=$log_file"
}

main "$@"
