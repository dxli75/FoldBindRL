#!/usr/bin/env bash
# FoldBindRL_next Stage 10E-R1: repair BBDep query-index chi-count lookups to use one-letter amino-acid keys.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/55_repair_bbdep2010_query_index_chi_key.log"
    local payload="${log_root}/payload.55.$$"
    local backup_root="${log_root}/bbdep2010_query_index_chi_key_backup.55.$$"
    local patch_rc=0 syntax_rc=0 targeted_test_rc=0 regression_test_rc=0
    local module_rel="src/foldbindrl/rotamer_library/bbdep_index.py"
    local test_rel="tests/unit/rotamer_library/test_bbdep_index.py"
    local installer_rel="scripts/admin/54_initialize_bbdep2010_query_index.sh"

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=551\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 551
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=552\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 552
    fi
    for relative in "$module_rel" "$test_rel" "$installer_rel"; do
        if [ ! -f "$project/$relative" ]; then
            printf 'STAGE_10E_R1_STATUS=FAIL\nRC=553\nREASON=FAILED_STAGE_10E_FILE_MISSING\nMISSING=%s\nLOG=%s\n' \
                "$relative" "$log_file"
            return 553
        fi
    done
    if [ -e "$payload" ] || [ -e "$backup_root" ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=554\nREASON=UNEXPECTED_TEMP_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 554
    fi
    mkdir -p "$payload" "$backup_root" >>"$log_file" 2>&1 || {
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=555\nREASON=TEMP_DIRECTORY_CREATION_FAILED\nLOG=%s\n' "$log_file"
        return 555
    }

    cat >"$payload/repair.py" <<'PY'
from __future__ import annotations

import ast
import os
import shutil
import stat
from pathlib import Path


project = Path(os.environ["REPAIR_PROJECT"]).resolve()
backup_root = Path(os.environ["REPAIR_BACKUP_ROOT"]).resolve()

module_path = project / "src/foldbindrl/rotamer_library/bbdep_index.py"
test_path = project / "tests/unit/rotamer_library/test_bbdep_index.py"
installer_path = project / "scripts/admin/54_initialize_bbdep2010_query_index.sh"

MODULE_OLD = "expected_chi_count = BBDEP_CHI_COUNTS[residue_name]"
MODULE_NEW = "expected_chi_count = BBDEP_CHI_COUNTS[amino_acid]"
TEST_OLD = "aa = THREE_TO_ONE[residue_name]; count = BBDEP_CHI_COUNTS[residue_name]"
TEST_NEW = "aa = THREE_TO_ONE[residue_name]; count = BBDEP_CHI_COUNTS[aa]"


def replace_one(text: str, old: str, new: str, label: str) -> str:
    old_count = text.count(old)
    new_count = text.count(new)
    if old_count == 1:
        return text.replace(old, new, 1)
    if old_count == 0 and new_count == 1:
        return text
    raise RuntimeError(
        f"{label}: expected one old form or one repaired form; old={old_count}, new={new_count}"
    )


def atomic_write(path: Path, text: str) -> None:
    existing_mode = stat.S_IMODE(path.stat().st_mode)
    temporary = path.with_name(path.name + f".tmp.55.{os.getpid()}")
    temporary.write_text(text, encoding="utf-8", newline="\n")
    os.chmod(temporary, existing_mode)
    os.replace(temporary, path)


for path in (module_path, test_path, installer_path):
    destination = backup_root / path.relative_to(project)
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, destination)

module = replace_one(module_path.read_text(encoding="utf-8"), MODULE_OLD, MODULE_NEW, "module")
test = replace_one(test_path.read_text(encoding="utf-8"), TEST_OLD, TEST_NEW, "test")
installer = installer_path.read_text(encoding="utf-8")
installer = replace_one(installer, MODULE_OLD, MODULE_NEW, "installer module payload")
installer = replace_one(installer, TEST_OLD, TEST_NEW, "installer test payload")

ast.parse(module, filename=str(module_path))
ast.parse(test, filename=str(test_path))
if module.count(MODULE_NEW) != 1 or test.count(TEST_NEW) != 1:
    raise RuntimeError("repaired Python source did not retain exactly one one-letter chi lookup")
if installer.count(MODULE_NEW) != 1 or installer.count(TEST_NEW) != 1:
    raise RuntimeError("repaired Stage 54 installer payload is inconsistent")

atomic_write(module_path, module)
atomic_write(test_path, test)
atomic_write(installer_path, installer)
print("PATCH_STATUS=PASS")
print("MODULE_CHI_KEY=ONE_LETTER_AMINO_ACID")
print("TEST_CHI_KEY=ONE_LETTER_AMINO_ACID")
print("INSTALLER_CHI_KEY=ONE_LETTER_AMINO_ACID")
PY

    REPAIR_PROJECT="$project" REPAIR_BACKUP_ROOT="$backup_root" \
        "$python_bin" "$payload/repair.py" >>"$log_file" 2>&1 || patch_rc=$?
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=556\nPATCH_RC=%s\nREASON=CHI_KEY_REPAIR_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 556
    fi

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m py_compile \
        "$project/$module_rel" "$project/$test_rel" >>"$log_file" 2>&1 || syntax_rc=$?
    if [ "$syntax_rc" -ne 0 ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=557\nSYNTAX_RC=%s\nREASON=REPAIRED_SOURCE_SYNTAX_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$syntax_rc" "$backup_root" "$log_file"
        return 557
    fi

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/rotamer_library/test_bbdep_index.py" \
        "$project/tests/unit/rotamer_library/test_bbdep2010_import.py" \
        >>"$log_file" 2>&1 || targeted_test_rc=$?
    if [ "$targeted_test_rc" -ne 0 ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=558\nTARGETED_TEST_RC=%s\nREASON=BBDEP_TARGETED_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$targeted_test_rc" "$backup_root" "$log_file"
        return 558
    fi

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || regression_test_rc=$?
    if [ "$regression_test_rc" -ne 0 ]; then
        printf 'STAGE_10E_R1_STATUS=FAIL\nRC=559\nREGRESSION_TEST_RC=%s\nREASON=REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$regression_test_rc" "$backup_root" "$log_file"
        return 559
    fi

    printf 'STAGE_10E_R1_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nBBDEP_CHI_LOOKUP_ONE_LETTER_READY=true\nQUERY_INDEX_MODULE_REPAIRED=true\nQUERY_INDEX_TEST_REPAIRED=true\nSTAGE_10E_INSTALLER_REPAIRED=true\nREAL_BBDEP_DATA_TOUCHED=false\nREAL_INDEX_BUILD_PENDING=true\nEXPLICIT_HEAVY_ATOM_COORDINATES_READY=false\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTARGETED_TEST_RC=0\nREGRESSION_TEST_RC=0\nBACKUP=%s\nLOG=%s\n' \
        "$project" "$python_bin" "$backup_root" "$log_file"
}

main "$@"
