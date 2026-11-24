#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F21_R1
# Repair the authoritative content-addressed loader import in both the
# installed F21 CLI and its reinstalling admin template, then re-run F21.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage21="$project/scripts/admin/120F21_initialize_expanded_interleaved_root_workplan.sh"
    local cli="$project/scripts/data/build_expanded_interleaved_root_workplan.py"
    local summary="$log_root/120F21_R1_SUMMARY.txt"
    local log_file="$log_root/120F21_R1_repair_content_addressed_loader_import.log"
    local report backup patch_rc=0 syntax_rc=0 import_rc=0 stage21_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage21" ] || [ ! -f "$cli" ]; then
        {
            echo 'STAGE_120F21_R1_STATUS=FAIL'
            echo 'RC=122111'
            echo 'REASON=F21_INSTALLER_CLI_OR_PYTHON_MISSING'
            echo "STAGE21=$stage21"
            echo "CLI=$cli"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f21_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin" "$backup/scripts/data"
    cp -p "$stage21" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122
    cp -p "$cli" "$backup/scripts/data/" >> "$log_file" 2>&1 || return 122

    "$python_bin" - "$stage21" "$cli" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

old = "from foldbindrl.mcts.packing_puct_executor import load_content_addressed"
new = "from foldbindrl.context.generalized_multi_scaffold import load_content_addressed"
old_wave_contract = "interleaved-mcts-wave-artifact-v1"
new_wave_contract = "content-addressed-interleaved-wave-artifact-v1"
for index, raw in enumerate(sys.argv[1:]):
    path = Path(raw)
    text = path.read_text(encoding="utf-8")
    old_count = text.count(old)
    new_count = text.count(new)
    if old_count == 1 and new_count == 0:
        path.write_text(text.replace(old, new, 1), encoding="utf-8")
    elif old_count == 0 and new_count == 1:
        pass
    else:
        raise SystemExit(
            f"F21_LOADER_IMPORT_SOURCE_NOT_RECOGNIZED:{path}:"
            f"old={old_count}:new={new_count}"
        )
    # The admin template contains the core contract check, CLI loader and unit
    # fixture. Repair all three before it reinstalls F21. The installed CLI
    # does not itself embed the old wave contract beyond its loader call.
    text = path.read_text(encoding="utf-8")
    old_wave_count = text.count(old_wave_contract)
    new_wave_count = text.count(new_wave_contract)
    if index == 0:
        if old_wave_count == 3 and new_wave_count == 0:
            path.write_text(
                text.replace(old_wave_contract, new_wave_contract),
                encoding="utf-8",
            )
        elif old_wave_count == 0 and new_wave_count == 3:
            pass
        else:
            raise SystemExit(
                f"F21_WAVE_CONTRACT_SOURCE_NOT_RECOGNIZED:{path}:"
                f"old={old_wave_count}:new={new_wave_count}"
            )
    else:
        if old_wave_count == 1 and new_wave_count == 0:
            path.write_text(
                text.replace(old_wave_contract, new_wave_contract, 1),
                encoding="utf-8",
            )
        elif old_wave_count == 0 and new_wave_count == 1:
            pass
        else:
            raise SystemExit(
                f"F21_INSTALLED_CLI_WAVE_CONTRACT_NOT_RECOGNIZED:{path}:"
                f"old={old_wave_count}:new={new_wave_count}"
            )
print("F21_AUTHORITATIVE_LOADER_IMPORT_PATCH=PASS")
print("F21_AUTHORITATIVE_WAVE_CONTRACT_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$stage21" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" -m py_compile "$cli" >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || import_rc=$?
from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.gpu3_wave_runtime import INTERLEAVED_WAVE_ARTIFACT_CONTRACT
from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    build_expanded_interleaved_root_workplan,
)
assert callable(load_content_addressed)
assert callable(build_expanded_interleaved_root_workplan)
assert INTERLEAVED_WAVE_ARTIFACT_CONTRACT == (
    "content-addressed-interleaved-wave-artifact-v1"
)
print("F21_AUTHORITATIVE_LOADER_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" "$cli" --help \
            >> "$log_file" 2>&1 || import_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage21")" "$stage21" 2>/dev/null || true
        cp -p "$backup/scripts/data/$(basename "$cli")" "$cli" 2>/dev/null || true
        {
            echo 'STAGE_120F21_R1_STATUS=FAIL'
            echo 'RC=122112'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage21" \
        >> "$log_file" 2>&1 || stage21_rc=$?

    if [ "$stage21_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F21_SUMMARY.txt" \
                "$log_root/120F21_expanded_interleaved_root_workplan.json" \
                "$stage21" "$cli" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
result = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
stage21 = Path(sys.argv[3])
cli = Path(sys.argv[4])
for token in (
    "STAGE_120F21_STATUS=PASS",
    "EXPANDED_INTERLEAVED_ROOT_WORKPLAN_READY=true",
    "EXPANDED_ROOT_COUNT=8",
    "CANDIDATE_LEDGER_RESET=false",
    "REWARD_TRANSFER_TO_NEW_ROOTS=false",
):
    if token not in summary:
        raise SystemExit(f"F21_R1_SUMMARY_TOKEN_MISSING:{token}")
required = {
    "status": "PASS", "target_id": "pdl1_generic_v1",
    "saturated_root_count": 2, "expanded_root_count": 8,
    "preserved_native_terminal_backup_count": 2,
    "candidate_ledger_reset": False,
    "reward_transfer_to_new_roots": False,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"F21_R1_RESULT_DIFFERS:{key}:{result.get(key)!r}")
path = Path(result["cache_path"]); digest = result["artifact_sha256"]
if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F21_R1_WORKPLAN_HASH_DIFFERS")
old = "from foldbindrl.mcts.packing_puct_executor import load_content_addressed"
new = "from foldbindrl.context.generalized_multi_scaffold import load_content_addressed"
old_wave_contract = "interleaved-mcts-wave-artifact-v1"
new_wave_contract = "content-addressed-interleaved-wave-artifact-v1"
for index, source in enumerate((stage21, cli)):
    text = source.read_text(encoding="utf-8")
    if old in text or text.count(new) != 1:
        raise SystemExit(f"F21_R1_IMPORT_NOT_PERSISTENT:{source}")
    if old_wave_contract in text:
        raise SystemExit(f"F21_R1_OLD_WAVE_CONTRACT_PERSISTS:{source}")
    expected_wave_count = 3 if index == 0 else 1
    if text.count(new_wave_contract) != expected_wave_count:
        raise SystemExit(
            f"F21_R1_WAVE_CONTRACT_COUNT_DIFFERS:{source}:"
            f"expected={expected_wave_count}"
        )
print("F21_R1_REAL_WORKPLAN_REEXECUTION=PASS")
PY
    fi

    if [ "$stage21_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F21_R1_STATUS=FAIL'
            echo 'RC=122119'
            echo "STAGE21_RC=$stage21_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'AUTHORITATIVE_IMPORT_REPAIR_PRESERVED=true'
            echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
            echo 'GPU_REQUIRED=false'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local workplan_sha workplan contexts scaffolds selected
    workplan_sha="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$log_root/120F21_expanded_interleaved_root_workplan.json")"
    workplan="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$log_root/120F21_expanded_interleaved_root_workplan.json")"
    contexts="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_context_count"])' "$log_root/120F21_expanded_interleaved_root_workplan.json")"
    scaffolds="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_scaffold_count"])' "$log_root/120F21_expanded_interleaved_root_workplan.json")"
    selected="$($python_bin -c 'import json,sys; print(",".join(json.load(open(sys.argv[1]))["selected_root_ids"]))' "$log_root/120F21_expanded_interleaved_root_workplan.json")"
    {
        echo 'STAGE_120F21_R1_STATUS=PASS'
        echo 'AUTHORITATIVE_CONTENT_ADDRESSED_LOADER_IMPORT_REPAIRED=true'
        echo 'CONTENT_ADDRESSED_WAVE_CONTRACT_REPAIRED=true'
        echo 'F21_INSTALLER_TEMPLATE_REPAIRED=true'
        echo 'F21_INSTALLED_CLI_REPAIRED=true'
        echo 'REAL_EXPANDED_ROOT_WORKPLAN_COMPLETE=true'
        echo 'EXPANDED_ROOT_COUNT=8'
        echo "EXPANDED_CONTEXT_COUNT=$contexts"
        echo "EXPANDED_SCAFFOLD_COUNT=$scaffolds"
        echo "SELECTED_ROOT_IDS=$selected"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'CANDIDATE_LEDGER_RESET=false'
        echo 'REWARD_TRANSFER_TO_NEW_ROOTS=false'
        echo 'EXPANDED_GPU3_WAVE_PENDING=true'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'GPU_REQUIRED=false'
        echo 'ROLLBACK_APPLIED=false'
        echo "WORKPLAN_SHA256=$workplan_sha"
        echo "WORKPLAN=$workplan"
        echo "STAGE21=$stage21"
        echo "CLI=$cli"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
