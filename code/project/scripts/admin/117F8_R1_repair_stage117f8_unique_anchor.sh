#!/usr/bin/env bash
# FoldBindRL_next Stage 117F8-R1
# Repair the F8 installer's ambiguous document-level patch anchor, then rerun F8.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="$log_root/117F8_R1_repair_stage117f8_unique_anchor.log"
    local summary="$log_root/117F8_R1_SUMMARY.txt"
    local f8="$project/scripts/admin/117F8_repair_on_demand_terminal_packing_evidence.sh"
    local backup="$log_root/117F8.before_r1.$$.sh"
    local patch_rc=0 f8_rc=0
    mkdir -p "$log_root"
    : > "$log_file"

    if [ ! -f "$f8" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F8_R1_STATUS=FAIL'
            echo 'RC=81'
            echo 'REASON=F8_INSTALLER_OR_PYTHON_MISSING'
            echo "F8_INSTALLER=$f8"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 81
    fi
    cp -p "$f8" "$backup" || patch_rc=1

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" - "$f8" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1]).resolve()
text = path.read_text(encoding="utf-8")

old_marker = '    \'"ON_DEMAND_DETERMINISTIC_REPLAY"\\n                if replayer is not None\','
installed_marker = (
    '    \'"full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),\\n\'\n'
    '    \'            "dynamic_sequence_packing_compatibility_status": "VERIFIED",\\n\'\n'
    '    \'            "terminal_packing_evidence_mode": (\','
)
if installed_marker in text:
    print("F8_UNIQUE_ANCHOR_ALREADY_REPAIRED=true")
elif text.count(old_marker) == 1:
    start_search = '''replace_once(
    anchor_cli,
    ''' + "'''" + '''            "dynamic_sequence_packing_compatibility_status": "VERIFIED",'''
    start = text.rfind(start_search, 0, text.index(old_marker) + 1)
    end = text.find("\n)\n", text.index(old_marker))
    if start < 0 or end < 0:
        raise SystemExit("F8 ambiguous-anchor block boundary is absent")
    end += len("\n)\n")
    new = '''replace_once(
    anchor_cli,
    ''' + "'''" + '''            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "anchor_realization_status": "COMPLETE",
''' + "'''" + ''',
    ''' + "'''" + '''            "full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),
            "dynamic_sequence_packing_compatibility_status": "VERIFIED",
            "terminal_packing_evidence_mode": (
                "ON_DEMAND_DETERMINISTIC_REPLAY"
                if replayer is not None else "PRECOMPUTED_INVENTORY"
            ),
            "anchor_realization_status": "COMPLETE",
''' + "'''" + ''',
    '"full_anchor_realization_candidate_count": sum(value == 1.0 for value in values),\\n'
    '            "dynamic_sequence_packing_compatibility_status": "VERIFIED",\\n'
    '            "terminal_packing_evidence_mode": (',
)
'''
    path.write_text(text[:start] + new + text[end:], encoding="utf-8", newline="\n")
    print("F8_UNIQUE_ANCHOR_REPAIRED=true")
else:
    raise SystemExit(
        f"F8 installer repair anchor differs: expected=1 observed={text.count(old_marker)}"
    )
PY
        patch_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ]; then
        cp -p "$backup" "$f8" 2>/dev/null || true
        {
            echo 'STAGE_117F8_R1_STATUS=FAIL'
            echo 'RC=82'
            echo "PATCH_RC=$patch_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 82
    fi

    chmod 750 "$f8"
    PROJECT="$project" PYTHON="$python_bin" bash "$f8" \
        >> "$log_file" 2>&1
    f8_rc=$?
    if [ "$f8_rc" -ne 0 ] \
            || ! grep -qx 'STAGE_117F8_STATUS=PASS' "$log_root/117F8_SUMMARY.txt"; then
        cp -p "$backup" "$f8" 2>/dev/null || true
        {
            echo 'STAGE_117F8_R1_STATUS=FAIL'
            echo 'RC=83'
            echo "PATCH_RC=$patch_rc"
            echo "F8_RC=$f8_rc"
            echo 'F8_INSTALLER_ROLLBACK_APPLIED=true'
            echo 'PROJECT_CODE_ROLLBACK_MANAGED_BY_F8=true'
            echo "BACKUP=$backup"
            echo "F8_SUMMARY=$log_root/117F8_SUMMARY.txt"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 83
    fi

    {
        echo 'STAGE_117F8_R1_STATUS=PASS'
        echo 'F8_UNIQUE_DOCUMENT_ANCHOR_REPAIRED=true'
        echo 'F8_IDEMPOTENCY_MARKER_REPAIRED=true'
        echo 'ON_DEMAND_TERMINAL_PACKING_EVIDENCE_READY=true'
        echo 'FAILED_CYCLE_RESUME_FROM_STAGE13_READY=true'
        echo 'STAGE03_REEXECUTION_REQUIRED=false'
        echo 'ESMFOLD_REEXECUTION_REQUIRED=false'
        echo 'BOLTZ2_REEXECUTION_REQUIRED=false'
        echo "PATCH_RC=$patch_rc"
        echo "F8_RC=$f8_rc"
        echo 'ROLLBACK_APPLIED=false'
        echo "PROJECT=$project"
        echo "BACKUP=$backup"
        echo "F8_SUMMARY=$log_root/117F8_SUMMARY.txt"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
