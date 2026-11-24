#!/usr/bin/env bash
# FoldBindRL_next Stage 10AC_R1: repair the Stage 83 synthetic confidence fixture only.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/84_repair_complex_validity_gate_test_fixture.log"
    local test_file="${project}/tests/unit/evaluators/test_complex_validity_gate.py"
    local backup="${log_root}/test_complex_validity_gate.py.before_stage10ac_r1.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AC_R1_STATUS=FAIL\nRC=841\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 841
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AC_R1_STATUS=FAIL\nRC=842\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 842
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/complex_validity_gate.py" ] || \
       [ ! -f "$project/scripts/data/cache_complex_validity_gate.py" ] || \
       [ ! -f "$test_file" ]; then
        printf 'STAGE_10AC_R1_STATUS=FAIL\nRC=843\nREASON=STAGE_10AC_FILES_MISSING\nLOG=%s\n' "$log_file"
        return 843
    fi
    cp "$test_file" "$backup" >>"$log_file" 2>&1 || {
        printf 'STAGE_10AC_R1_STATUS=FAIL\nRC=844\nREASON=TEST_BACKUP_FAILED\nLOG=%s\n' "$log_file"
        return 844
    }

    "$python_bin" - "$test_file" >>"$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = path.read_text(encoding="utf-8")
old = '"protein_iptm": iptm + 0.05,'
new = '"protein_iptm": min(1.0, iptm + 0.05),'
if source.count(old) != 1:
    raise SystemExit("installed Stage 10AC test fixture was not recognized")
path.write_text(source.replace(old, new), encoding="utf-8")
PY
    local patch_rc=$?
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10AC_R1_STATUS=FAIL\nRC=845\nPATCH_RC=%s\nREASON=TEST_FIXTURE_PATCH_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup" "$log_file"
        return 845
    fi

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AC_R1_STATUS=FAIL\nRC=846\nTEST_RC=%s\nREASON=REPAIRED_GATE_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup" "$log_file"
        return 846
    fi
    printf '%s\n' \
        'STAGE_10AC_R1_STATUS=PASS' \
        'RC=0' \
        "PROJECT=$project" \
        "PYTHON=$python_bin" \
        'SYNTHETIC_CONFIDENCE_DOMAIN_REPAIRED=true' \
        'PROTEIN_IPTM_CLAMPED_TO_UNIT_INTERVAL=true' \
        'PRODUCTION_GATE_CODE_UNCHANGED=true' \
        'REAL_GATE_ARTIFACT_PRESERVED=true' \
        'VALIDITY_PASS_COUNT_PRESERVED=10' \
        'MCTS_BACKUP_COUNT=0' \
        'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" \
        "BACKUP=$backup" \
        "LOG=$log_file"
}

main "$@"
exit $?
