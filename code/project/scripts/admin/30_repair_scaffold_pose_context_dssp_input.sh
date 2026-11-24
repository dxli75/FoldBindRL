#!/usr/bin/env bash
# FoldBindRL_next Stage 8A-R1: repair the real-data diagnostic DSSP path/API contract.
set -uo pipefail

stage_8a_r1_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_8a_r1}"
    local log_file="${log_root}/30_repair_scaffold_pose_context_dssp_input.log"
    local diagnostic="$project/scripts/diagnostics/cache_scaffold_pose_contexts.py"
    local payload="${log_root}/payload.$$"
    local migration_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root" || {
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=239\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 239
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] diagnostic=%s\n' "$diagnostic"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -x "$python_bin" ] || [ ! -f "$diagnostic" ]; then
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=240\nREASON=PYTHON_OR_STAGE_8A_DIAGNOSTIC_MISSING\nLOG=%s\n' "$log_file"
        return 240
    fi
    mkdir -p "$payload/tests/unit/context" "$payload/docs/architecture" || {
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=241\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 241
    }

    cat >"$payload/tests/unit/context/test_scaffold_pose_context_dssp_contract.py" <<'PY'
from pathlib import Path


def test_real_context_diagnostic_uses_dssp_path_and_public_chain_api() -> None:
    project = Path(__file__).resolve().parents[3]
    source = (
        project / "scripts" / "diagnostics" / "cache_scaffold_pose_contexts.py"
    ).read_text(encoding="utf-8")
    assert "DsspRunner(args.mkdssp).annotate(args.scaffold)" in source
    assert "DsspRunner(args.mkdssp).annotate(scaffold)" not in source
    assert "annotation.sequence_for_chain(args.chain)" in source
    assert "annotation.secondary_structure_for_chain(args.chain)" in source
    assert "annotation.sequence(args.chain)" not in source
    assert "annotation.dssp_string(args.chain)" not in source
PY

    cat >"$payload/docs/architecture/scaffold_pose_context_dssp_input_repair.md" <<'MD'
# ScaffoldPoseContext DSSP Input Repair

Stage 8A installed and passed its unit/regression suite, but its real-data diagnostic passed a `LoadedStructure` object to
`DsspRunner.annotate()`. The DSSP adapter boundary intentionally accepts a structure filesystem path (`str | Path`) so it
can validate content, calculate SHA256, select a parser, and invoke the external `mkdssp` executable reproducibly.

Stage 8A-R1 changes the call to `annotate(args.scaffold)` and uses the frozen public chain methods
`sequence_for_chain()` and `secondary_structure_for_chain()`. The already-loaded structure remains in memory for CA
extraction and cross-interface matching. No pose, opportunity, prior, target, scaffold, or cache data are modified.
MD

    "$python_bin" - "$diagnostic" "$log_root" >>"$log_file" 2>&1 <<'PY'
from __future__ import annotations

import hashlib
import os
import py_compile
import shutil
import sys
from pathlib import Path


diagnostic = Path(sys.argv[1]).resolve()
log_root = Path(sys.argv[2]).resolve()
source = diagnostic.read_text(encoding="utf-8")

old_annotate = "annotation = DsspRunner(args.mkdssp).annotate(scaffold)"
new_annotate = "annotation = DsspRunner(args.mkdssp).annotate(args.scaffold)"
old_topology = (
    "topology = HHHAdapter().parse(annotation.sequence(args.chain), "
    "annotation.dssp_string(args.chain))"
)
new_topology = """topology = HHHAdapter().parse(
            annotation.sequence_for_chain(args.chain),
            annotation.secondary_structure_for_chain(args.chain),
        )"""

observed_sha = hashlib.sha256(diagnostic.read_bytes()).hexdigest()
print(f"OBSERVED_DIAGNOSTIC_SHA256={observed_sha}")
old_counts = (source.count(old_annotate), source.count(old_topology))
new_counts = (source.count(new_annotate), source.count(new_topology))
print(f"OLD_ANCHOR_COUNTS={old_counts}")
print(f"NEW_ANCHOR_COUNTS={new_counts}")

if old_counts == (0, 0) and new_counts == (1, 1):
    print("MIGRATION=ALREADY_REPAIRED")
    raise SystemExit(0)
if old_counts != (1, 1) or new_counts != (0, 0):
    raise SystemExit("REFUSING_UNKNOWN_OR_MIXED_STAGE_8A_DIAGNOSTIC_CONTENT")

candidate_source = source.replace(old_annotate, new_annotate).replace(old_topology, new_topology)
if candidate_source.count(new_annotate) != 1 or candidate_source.count(new_topology) != 1:
    raise SystemExit("REPAIRED_ANCHOR_COUNT_INVALID")
candidate = candidate_source.encode("utf-8")
candidate_sha = hashlib.sha256(candidate).hexdigest()
print(f"CANDIDATE_DIAGNOSTIC_SHA256={candidate_sha}")

backup = log_root / "cache_scaffold_pose_contexts.py.stage_8a.backup"
shutil.copy2(diagnostic, backup)
temporary = diagnostic.with_name(f".{diagnostic.name}.{os.getpid()}.tmp")
try:
    temporary.write_bytes(candidate)
    py_compile.compile(str(temporary), doraise=True)
    os.chmod(temporary, diagnostic.stat().st_mode)
    os.replace(temporary, diagnostic)
finally:
    temporary.unlink(missing_ok=True)

if hashlib.sha256(diagnostic.read_bytes()).hexdigest() != candidate_sha:
    shutil.copy2(backup, diagnostic)
    raise SystemExit("POST_REPLACE_SHA256_MISMATCH_ROLLED_BACK")
print(f"BACKUP={backup}")
print("MIGRATION=REPAIRED_TO_STAGE_8A_R1")
PY
    migration_rc=$?
    if [ "$migration_rc" -ne 0 ]; then
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=242\nREASON=CONTROLLED_DIAGNOSTIC_MIGRATION_FAILED\nMIGRATION_RC=%s\nLOG=%s\n' \
            "$migration_rc" "$log_file"
        return 242
    fi

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=243\nREASON=REPAIR_SUPPORT_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 243
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=244\nREASON=REPAIR_SUPPORT_FILE_INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 244
    fi

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/schema tests/unit/runtime tests/unit/input \
                tests/unit/topology tests/unit/interaction_field \
                tests/unit/pose tests/unit/prior tests/unit/context
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_8A_R1_STATUS=FAIL\nRC=245\nTEST_RC=%s\nREASON=REPAIR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 245
    fi

    printf 'STAGE_8A_R1_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nDSSP_PATH_INPUT_REPAIRED=true\nDSSP_CHAIN_API_REPAIRED=true\nREAL_CONTEXT_DIAGNOSTIC_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_8a_r1_main "$@"
STAGE_8A_R1_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_8A_R1_RC"
fi
return "$STAGE_8A_R1_RC"
