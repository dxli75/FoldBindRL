#!/usr/bin/env bash
# FoldBindRL_next Stage 10D-R2: parse official per-residue chi-count headers instead of hard-coding PRO.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/53_repair_bbdep2010_self_described_chi_headers.log"
    local payload="${log_root}/payload.53.$$"
    local backup_root="${log_root}/bbdep2010_header_repair_backup.53.$$"
    local patch_rc=0 syntax_rc=0 test_rc=0
    local module_rel="src/foldbindrl/rotamer_library/bbdep2010.py"
    local importer_rel="scripts/data/import_bbdep2010_simple18.py"
    local test_rel="tests/unit/rotamer_library/test_bbdep2010_import.py"
    local doc_rel="docs/architecture/bbdep2010_simple18_import.md"
    local installer_rel="scripts/admin/51_initialize_bbdep2010_simple18_importer.sh"
    local files=("$module_rel" "$importer_rel" "$test_rel" "$doc_rel" "$installer_rel")
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10D_R2_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10D_R2_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    local relative
    for relative in "${files[@]}"; do
        if [ ! -f "$project/$relative" ]; then
            printf 'STAGE_10D_R2_STATUS=FAIL\nRC=531\nREASON=REQUIRED_FILE_MISSING:%s\nLOG=%s\n' "$relative" "$log_file"; return 531
        fi
        mkdir -p "$payload/$(dirname "$relative")" "$backup_root/$(dirname "$relative")" \
            >>"$log_file" 2>&1 || return 532
        cp "$project/$relative" "$payload/$relative"
        cp "$project/$relative" "$backup_root/$relative"
    done

    "$python_bin" - \
        "$payload/$module_rel" "$payload/$importer_rel" "$payload/$test_rel" \
        "$payload/$doc_rel" "$payload/$installer_rel" \
        >>"$log_file" 2>&1 <<'PY' || patch_rc=$?
from __future__ import annotations

import sys
from pathlib import Path


module_path, importer_path, test_path, doc_path, installer_path = map(Path, sys.argv[1:])


def replace_once(text: str, old: str, new: str, label: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"{label}: expected one old pattern, observed {count}")
    return text.replace(old, new, 1)


def repair_parser(text: str, label: str) -> str:
    if "observed_header_chi_counts: dict[str, int]" in text:
        return text
    constant = 'BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 1}'
    if constant not in text:
        raise SystemExit(f"{label}: Stage 10D-R1 PRO constant not found")
    text = text.replace(constant, 'BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 3}', 1)
    text = text.replace(
        "# BBDep2010 reports only chi1 for PRO. Stage 9I's second proline degree belongs\n"
        "# to later closed-ring coordinate construction, not to a second BBDep bin.\n",
        "# SimpleOpt2-5 self-declares three PRO chi degrees; official headers remain authoritative.\n",
        1,
    )
    text = text.replace(
        "# BBDep2010 reports only chi1 for PRO; ring closure is handled during coordinate expansion.\n",
        "# SimpleOpt2-5 self-declares three PRO chi degrees; official headers remain authoritative.\n",
        1,
    )
    text = replace_once(
        text,
        "    maximum_probability_sum_error: float\n    residue_record_counts: dict[str, int]\n",
        "    maximum_probability_sum_error: float\n    residue_record_counts: dict[str, int]\n"
        "    residue_chi_counts: dict[str, int]\n",
        f"{label} audit fields",
    )
    text = replace_once(
        text,
        "    backbone_bins = set()\n    seen_rotamers = set()\n    record_count = 0\n",
        "    backbone_bins = set()\n    seen_rotamers = set()\n"
        "    observed_header_chi_counts: dict[str, int] = {}\n"
        "    current_header_residue: str | None = None\n"
        "    current_header_chi_count: int | None = None\n"
        "    record_count = 0\n",
        f"{label} parser state",
    )
    text = replace_once(
        text,
        '        if not stripped or stripped.startswith("#"):\n            continue\n',
        '        if not stripped:\n            continue\n'
        '        if stripped.startswith("#"):\n'
        '            residue_prefix = "# Residue type"\n'
        '            residue_value = stripped[len(residue_prefix):].strip() if stripped.startswith(residue_prefix) else ""\n'
        '            if residue_value in EXPECTED_RESIDUES:\n'
        '                current_header_residue = residue_value\n'
        '                current_header_chi_count = None\n'
        '            elif stripped.startswith("# Number of chi angles (degrees of freedom)"):\n'
        '                try:\n'
        '                    current_header_chi_count = int(stripped.split()[-1])\n'
        '                except ValueError as error:\n'
        '                    raise BBDep2010Error(f"invalid chi-count header at source line {line_number}") from error\n'
        '            continue\n',
        f"{label} comment parser",
    )
    text = replace_once(
        text,
        "        amino_acid = THREE_TO_ONE[residue_name]\n        chi_count = BBDEP_CHI_COUNTS[amino_acid]\n",
        "        amino_acid = THREE_TO_ONE[residue_name]\n"
        "        if current_header_residue != residue_name or current_header_chi_count is None:\n"
        "            raise BBDep2010Error(f\"missing or mismatched residue chi-count header at source line {line_number}\")\n"
        "        chi_count = current_header_chi_count\n"
        "        expected_chi_count = BBDEP_CHI_COUNTS[amino_acid]\n"
        "        if chi_count != expected_chi_count:\n"
        "            raise BBDep2010Error(\n"
        "                f\"official chi-count header mismatch for {residue_name}: expected {expected_chi_count}, observed {chi_count}\"\n"
        "            )\n"
        "        previous_chi_count = observed_header_chi_counts.setdefault(residue_name, chi_count)\n"
        "        if previous_chi_count != chi_count:\n"
        "            raise BBDep2010Error(f\"inconsistent chi-count headers for {residue_name}\")\n",
        f"{label} chi header binding",
    )
    text = replace_once(
        text,
        "        residue_record_counts=dict(sorted(residue_counts.items())),\n    )\n",
        "        residue_record_counts=dict(sorted(residue_counts.items())),\n"
        "        residue_chi_counts=dict(sorted(observed_header_chi_counts.items())),\n"
        "    )\n",
        f"{label} audit return",
    )
    return text


def repair_importer(text: str, label: str) -> str:
    if '"residue_chi_counts": audit.residue_chi_counts' in text:
        return text
    return replace_once(
        text,
        '            "residue_record_counts": audit.residue_record_counts,\n',
        '            "residue_record_counts": audit.residue_record_counts,\n'
        '            "residue_chi_counts": audit.residue_chi_counts,\n',
        f"{label} manifest chi counts",
    )


def repair_test(text: str, label: str) -> str:
    if 'audit.residue_chi_counts["PRO"] == 3' in text:
        return text
    text = replace_once(
        text,
        "        chi_count = BBDEP_CHI_COUNTS[THREE_TO_ONE[residue_name]]\n"
        "        bins = [1] * chi_count + [0] * (4 - chi_count)\n",
        "        chi_count = BBDEP_CHI_COUNTS[THREE_TO_ONE[residue_name]]\n"
        "        lines.append(f\"# Residue type\\t{residue_name}\\n\")\n"
        "        lines.append(f\"# Number of chi angles (degrees of freedom)\\t{chi_count}\\n\")\n"
        "        bins = [1] * chi_count + [0] * (4 - chi_count)\n",
        f"{label} fixture headers",
    )
    text = replace_once(
        text,
        '    assert len(proline) == 1 and b\'"rotamer_bins":[1]\' in proline[0]\n',
        '    assert len(proline) == 1 and b\'"rotamer_bins":[1,1,1]\' in proline[0]\n'
        '    assert audit.residue_chi_counts["PRO"] == 3\n',
        f"{label} PRO assertion",
    )
    return text


module_path.write_text(repair_parser(module_path.read_text("utf-8"), "module"), encoding="utf-8", newline="\n")
importer_path.write_text(repair_importer(importer_path.read_text("utf-8"), "importer"), encoding="utf-8", newline="\n")
test_path.write_text(repair_test(test_path.read_text("utf-8"), "test"), encoding="utf-8", newline="\n")

doc = doc_path.read_text("utf-8")
old_marker = "\nBBDep2010 reports one library chi for PRO."
if old_marker in doc:
    doc = doc[:doc.index(old_marker)].rstrip() + "\n"
if "official per-residue chi-count header" not in doc:
    doc += (
        "\nThe importer uses the official per-residue chi-count header as the source of truth and cross-checks it against\n"
        "the Simple-18 schema. PRO carries all official table columns; later ring geometry treats constrained columns\n"
        "as ring-closure evidence rather than independent sampling degrees.\n"
    )
doc_path.write_text(doc, encoding="utf-8", newline="\n")

installer = installer_path.read_text("utf-8")
installer = repair_parser(installer, "Stage51 installer")
installer = repair_importer(installer, "Stage51 installer")
installer = repair_test(installer, "Stage51 installer")
installer_path.write_text(installer, encoding="utf-8", newline="\n")
PY
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10D_R2_STATUS=FAIL\nRC=533\nPATCH_RC=%s\nREASON=INSTALLED_STAGE_10D_R1_SOURCE_NOT_RECOGNIZED\nLOG=%s\n' "$patch_rc" "$log_file"; return 533
    fi

    "$python_bin" -m py_compile "$payload/$module_rel" "$payload/$importer_rel" "$payload/$test_rel" \
        >>"$log_file" 2>&1 || syntax_rc=$?
    if [ "$syntax_rc" -ne 0 ]; then
        printf 'STAGE_10D_R2_STATUS=FAIL\nRC=534\nSYNTAX_RC=%s\nREASON=STAGED_HEADER_REPAIR_SYNTAX_FAILED\nLOG=%s\n' "$syntax_rc" "$log_file"; return 534
    fi

    for relative in "${files[@]}"; do
        cp "$payload/$relative" "$project/$relative"
    done
    chmod 750 "$project/$importer_rel" "$project/$installer_rel" >>"$log_file" 2>&1 || true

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
        for relative in "${files[@]}"; do
            cp "$backup_root/$relative" "$project/$relative"
        done
        printf 'STAGE_10D_R2_STATUS=FAIL\nRC=535\nTEST_RC=%s\nREASON=FULL_REGRESSION_FAILED_AND_FILES_RESTORED\nBACKUP=%s\nLOG=%s\n' "$test_rc" "$backup_root" "$log_file"; return 535
    fi
    printf 'STAGE_10D_R2_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSELF_DESCRIBED_RESIDUE_CHI_HEADERS_READY=true\nPRO_HARD_CODE_REMOVED=true\nOFFICIAL_HEADER_DATA_CROSS_CHECK_READY=true\nSIMPLE18_STRICTNESS_PRESERVED=true\nPROBABILITY_NORMALIZATION_AUDIT_PRESERVED=true\nREAL_BBDEP_REIMPORT_REQUIRED=true\nEXPLICIT_HEAVY_ATOM_COORDINATES_READY=false\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nBACKUP=%s\nLOG=%s\n' "$project" "$python_bin" "$backup_root" "$log_file"
}

main "$@"
