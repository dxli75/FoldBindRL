#!/usr/bin/env bash
# FoldBindRL_next Stage 10D-R1: separate BBDep PRO chi1 from proline ring coordinate degrees.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/52_repair_bbdep2010_proline_dimension.log"
    local payload="${log_root}/payload.52.$$"
    local backup_root="${log_root}/bbdep2010_proline_repair_backup.52.$$"
    local patch_rc=0 test_rc=0
    local module_rel="src/foldbindrl/rotamer_library/bbdep2010.py"
    local test_rel="tests/unit/rotamer_library/test_bbdep2010_import.py"
    local doc_rel="docs/architecture/bbdep2010_simple18_import.md"
    local installer_rel="scripts/admin/51_initialize_bbdep2010_simple18_importer.sh"
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10D_R1_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10D_R1_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    for relative in "$module_rel" "$test_rel" "$doc_rel" "$installer_rel"; do
        if [ ! -f "$project/$relative" ]; then
            printf 'STAGE_10D_R1_STATUS=FAIL\nRC=521\nREASON=STAGE_10D_FILE_MISSING:%s\nLOG=%s\n' "$relative" "$log_file"; return 521
        fi
    done
    rm -rf "$payload" "$backup_root" >>"$log_file" 2>&1
    mkdir -p "$payload/$(dirname "$module_rel")" "$payload/$(dirname "$test_rel")" \
        "$payload/$(dirname "$doc_rel")" "$backup_root" >>"$log_file" 2>&1 || return 522
    mkdir -p "$payload/$(dirname "$installer_rel")" >>"$log_file" 2>&1 || return 522
    cp "$project/$module_rel" "$payload/$module_rel"
    cp "$project/$test_rel" "$payload/$test_rel"
    cp "$project/$doc_rel" "$payload/$doc_rel"
    cp "$project/$installer_rel" "$payload/$installer_rel"

    "$python_bin" - "$payload/$module_rel" "$payload/$test_rel" "$payload/$doc_rel" \
        "$payload/$installer_rel" \
        >>"$log_file" 2>&1 <<'PY' || patch_rc=$?
from __future__ import annotations

import sys
from pathlib import Path


module_path, test_path, doc_path, installer_path = map(Path, sys.argv[1:])


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected one old pattern, observed {count}")
    return text.replace(old, new, 1)


module = module_path.read_text(encoding="utf-8")
if 'BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 1}' not in module:
    module = replace_once(
        module,
        "EXPECTED_RESIDUES = frozenset(THREE_TO_ONE)\n",
        "EXPECTED_RESIDUES = frozenset(THREE_TO_ONE)\n"
        "# BBDep2010 reports only chi1 for PRO. Stage 9I's second proline degree belongs\n"
        "# to later closed-ring coordinate construction, not to a second BBDep bin.\n"
        'BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 1}\n',
        "module constant",
    )
    module = replace_once(
        module, "chi_count = CHI_COUNTS[amino_acid]", "chi_count = BBDEP_CHI_COUNTS[amino_acid]",
        "module chi lookup",
    )
module_path.write_text(module, encoding="utf-8", newline="\n")

test = test_path.read_text(encoding="utf-8")
if "BBDEP_CHI_COUNTS" not in test:
    test = replace_once(
        test,
        "from foldbindrl.rotamer_library.bbdep2010 import EXPECTED_RESIDUES, THREE_TO_ONE, parse_bbdep2010_simple18\n"
        "from foldbindrl.rotamer_library.contract import CHI_COUNTS\n",
        "from foldbindrl.rotamer_library.bbdep2010 import (\n"
        "    BBDEP_CHI_COUNTS, EXPECTED_RESIDUES, THREE_TO_ONE, parse_bbdep2010_simple18,\n"
        ")\n",
        "test imports",
    )
    test = replace_once(
        test,
        "chi_count = CHI_COUNTS[THREE_TO_ONE[residue_name]]",
        "chi_count = BBDEP_CHI_COUNTS[THREE_TO_ONE[residue_name]]",
        "test chi lookup",
    )
    test = replace_once(
        test,
        '    assert b\'"chi_mean_degrees"\' in normalized.getvalue()\n',
        '    assert b\'"chi_mean_degrees"\' in normalized.getvalue()\n'
        '    proline = [line for line in normalized.getvalue().splitlines() if b\'"residue_name":"PRO"\' in line]\n'
        '    assert len(proline) == 1 and b\'"rotamer_bins":[1]\' in proline[0]\n',
        "test proline assertion",
    )
test_path.write_text(test, encoding="utf-8", newline="\n")

doc = doc_path.read_text(encoding="utf-8")
marker = "BBDep2010 reports one library chi for PRO."
if marker not in doc:
    doc += (
        "\n" + marker + " This is intentionally distinct from Stage 9I's two-degree coordinate-building\n"
        "contract for the closed proline ring; the coordinate expander must enforce ring closure instead of requiring a\n"
        "second independent BBDep rotamer-bin column.\n"
    )
doc_path.write_text(doc, encoding="utf-8", newline="\n")

installer = installer_path.read_text(encoding="utf-8")
if 'BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 1}' not in installer:
    installer = replace_once(
        installer,
        "EXPECTED_RESIDUES = frozenset(THREE_TO_ONE)\n",
        "EXPECTED_RESIDUES = frozenset(THREE_TO_ONE)\n"
        "# BBDep2010 reports only chi1 for PRO; ring closure is handled during coordinate expansion.\n"
        'BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 1}\n',
        "installer module constant",
    )
    installer = replace_once(
        installer, "chi_count = CHI_COUNTS[amino_acid]", "chi_count = BBDEP_CHI_COUNTS[amino_acid]",
        "installer module chi lookup",
    )
    installer = replace_once(
        installer,
        "from foldbindrl.rotamer_library.bbdep2010 import EXPECTED_RESIDUES, THREE_TO_ONE, parse_bbdep2010_simple18\n"
        "from foldbindrl.rotamer_library.contract import CHI_COUNTS\n",
        "from foldbindrl.rotamer_library.bbdep2010 import (\n"
        "    BBDEP_CHI_COUNTS, EXPECTED_RESIDUES, THREE_TO_ONE, parse_bbdep2010_simple18,\n"
        ")\n",
        "installer test imports",
    )
    installer = replace_once(
        installer,
        "chi_count = CHI_COUNTS[THREE_TO_ONE[residue_name]]",
        "chi_count = BBDEP_CHI_COUNTS[THREE_TO_ONE[residue_name]]",
        "installer test chi lookup",
    )
installer_path.write_text(installer, encoding="utf-8", newline="\n")
PY
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10D_R1_STATUS=FAIL\nRC=523\nPATCH_RC=%s\nREASON=INSTALLED_SOURCE_NOT_RECOGNIZED\nLOG=%s\n' "$patch_rc" "$log_file"; return 523
    fi

    "$python_bin" -m py_compile "$payload/$module_rel" "$payload/$test_rel" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10D_R1_STATUS=FAIL\nRC=524\nTEST_RC=%s\nREASON=STAGED_PROLINE_REPAIR_SYNTAX_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 524
    fi

    mkdir -p "$backup_root/$(dirname "$module_rel")" "$backup_root/$(dirname "$test_rel")" \
        "$backup_root/$(dirname "$doc_rel")"
    mkdir -p "$backup_root/$(dirname "$installer_rel")"
    cp "$project/$module_rel" "$backup_root/$module_rel"
    cp "$project/$test_rel" "$backup_root/$test_rel"
    cp "$project/$doc_rel" "$backup_root/$doc_rel"
    cp "$project/$installer_rel" "$backup_root/$installer_rel"
    cp "$payload/$module_rel" "$project/$module_rel"
    cp "$payload/$test_rel" "$project/$test_rel"
    cp "$payload/$doc_rel" "$project/$doc_rel"
    cp "$payload/$installer_rel" "$project/$installer_rel"
    chmod 750 "$project/$installer_rel" >>"$log_file" 2>&1 || true

    test_rc=0
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        cp "$backup_root/$module_rel" "$project/$module_rel"
        cp "$backup_root/$test_rel" "$project/$test_rel"
        cp "$backup_root/$doc_rel" "$project/$doc_rel"
        cp "$backup_root/$installer_rel" "$project/$installer_rel"
        printf 'STAGE_10D_R1_STATUS=FAIL\nRC=525\nTEST_RC=%s\nREASON=FULL_REGRESSION_FAILED_AND_FILES_RESTORED\nBACKUP=%s\nLOG=%s\n' "$test_rc" "$backup_root" "$log_file"; return 525
    fi
    printf 'STAGE_10D_R1_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nBBDEP_PROLINE_SINGLE_CHI_READY=true\nPROLINE_RING_COORDINATE_DEGREES_SEPARATED=true\nSIMPLE18_STRICTNESS_PRESERVED=true\nPROBABILITY_NORMALIZATION_AUDIT_PRESERVED=true\nREAL_BBDEP_REIMPORT_REQUIRED=true\nEXPLICIT_HEAVY_ATOM_COORDINATES_READY=false\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nBACKUP=%s\nLOG=%s\n' "$project" "$python_bin" "$backup_root" "$log_file"
}

main "$@"
