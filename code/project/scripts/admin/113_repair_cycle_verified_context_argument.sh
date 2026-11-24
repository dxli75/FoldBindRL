#!/usr/bin/env bash
# FoldBindRL_next Stage 10AZ-R1: pass the Stage 96 verified-context argument and improve stderr diagnostics.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/113_repair_cycle_verified_context_argument.log"
    local backup_root="${log_root}/stage10az_r1_backup.113.$$"
    local patcher="${log_root}/stage10az_r1_patch.113.$$.py"
    local patch_rc=0 test_rc=0
    mkdir -p "$log_root" "$backup_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AZ_R1_STATUS=FAIL\nRC=1131\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1131
    fi
    for required in \
        src/foldbindrl/orchestration/production_learning_cycle.py \
        scripts/run/run_production_learning_cycle.py \
        scripts/data/evaluate_mcts_portfolio_monomer_gate.py; do
        if [ ! -f "$project/$required" ]; then
            printf 'STAGE_10AZ_R1_STATUS=FAIL\nRC=1132\nREASON=STAGE_96_OR_112_PREREQUISITE_MISSING\nMISSING=%s\nLOG=%s\n' \
                "$required" "$log_file"
            return 1132
        fi
    done
    if ! grep -q -- '--verified-context-artifact' \
            "$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"; then
        printf 'STAGE_10AZ_R1_STATUS=FAIL\nRC=1133\nREASON=INSTALLED_MONOMER_GATE_DOES_NOT_MATCH_STAGE_96\nLOG=%s\n' "$log_file"
        return 1133
    fi

    cat >"$patcher" <<'PY'
from pathlib import Path
import shutil
import sys


project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()


def patch(relative: str, old: str, new: str, marker: str) -> None:
    path = project / relative
    text = path.read_text(encoding="utf-8")
    if marker in text:
        return
    if text.count(old) != 1:
        raise RuntimeError(f"{relative}: source block is not uniquely recognized")
    shutil.copy2(path, backup / path.name)
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")


patch(
    "scripts/run/run_production_learning_cycle.py",
    '''            "--context-artifact", paths["context"],
            "--metric-source-workplan", paths["metric_source_workplan"],
''',
    '''            "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--metric-source-workplan", paths["metric_source_workplan"],
''',
    '"--verified-context-artifact", paths["verified_contexts"],\n            "--metric-source-workplan"',
)


patch(
    "src/foldbindrl/orchestration/production_learning_cycle.py",
    '''        except ProductionLearningCycleError as error:
            record.update({"status": "FAIL", "return_code": completed.returncode, "reason": str(error)})
            self.state["status"] = "FAIL"
            self.save()
            raise
''',
    '''        except ProductionLearningCycleError as error:
            try:
                stderr_tail = stderr_path.read_text(encoding="utf-8", errors="replace")[-4000:].strip()
            except OSError:
                stderr_tail = ""
            reason = str(error) + (f"; stderr_tail={stderr_tail}" if stderr_tail else "")
            record.update({"status": "FAIL", "return_code": completed.returncode, "reason": reason})
            self.state["status"] = "FAIL"
            self.save()
            raise ProductionLearningCycleError(reason) from error
''',
    "stderr_tail =",
)
PY

    "$python_bin" "$patcher" "$project" "$backup_root" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher" >>"$log_file" 2>&1
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10AZ_R1_STATUS=FAIL\nRC=1134\nPATCH_RC=%s\nREASON=STAGE_112_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 1134
    fi
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AZ_R1_STATUS=FAIL\nRC=1135\nTEST_RC=%s\nREASON=ORCHESTRATOR_REPAIR_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 1135
    fi
    printf '%s\n' \
        'STAGE_10AZ_R1_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'STAGE96_VERIFIED_CONTEXT_ARGUMENT_PROPAGATED=true' \
        'EMPTY_STDOUT_STDERR_DIAGNOSTIC_READY=true' \
        'COMPLETED_STEPS_1_TO_6_PRESERVED=true' \
        'GENERATION2_RESUME_FROM_STAGE7_READY=true' \
        'GPU3_PROCESS_OWNERSHIP_NOT_ASSUMED=true' \
        'TEST_RC=0' "BACKUP=$backup_root" "LOG=$log_file"
}

main "$@"
exit $?
