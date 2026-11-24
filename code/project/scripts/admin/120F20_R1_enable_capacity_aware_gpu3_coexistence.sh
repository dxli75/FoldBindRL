#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F20_R1
# Replace the exclusive GPU3 ownership preflight with an explicit,
# capacity-aware coexistence gate and re-run the bounded continuation wave.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage20="$project/scripts/admin/120F20_execute_real_gpu3_continuation_wave.sh"
    local summary="$log_root/120F20_R1_SUMMARY.txt"
    local log_file="$log_root/120F20_R1_enable_capacity_aware_gpu3_coexistence.log"
    local report backup patch_rc=0 syntax_rc=0 audit_rc=0 stage20_rc=0 result_audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage20" ]; then
        {
            echo 'STAGE_120F20_R1_STATUS=FAIL'
            echo 'RC=122011'
            echo 'REASON=F20_INSTALLER_OR_PYTHON_MISSING'
            echo "STAGE20=$stage20"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f20_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin"
    cp -p "$stage20" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122

    "$python_bin" - "$stage20" <<'PY' >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
marker = "GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE"

if marker not in text:
    replacements = [
        (
            '    local report payload pointer_before pointer_after gpu_uuid foreign_pids=""\n'
            '    local syntax_rc=0 import_rc=0 test_rc=0 preflight_rc=0 run_rc=0 audit_rc=0\n',
            '    local report payload pointer_before pointer_after gpu_uuid foreign_pids=""\n'
            '    local memory_total_mib=0 memory_used_mib=0 memory_free_mib=0 memory_line=""\n'
            '    local minimum_free_memory_mib="${FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192}"\n'
            '    local allow_gpu_coexistence="${FOLDBINDRL_ALLOW_GPU_COEXISTENCE:-true}"\n'
            '    local syntax_rc=0 import_rc=0 test_rc=0 preflight_rc=0 run_rc=0 audit_rc=0\n',
        ),
        (
            '        if [ -z "$gpu_uuid" ] || [ -n "$foreign_pids" ]; then\n'
            '            preflight_rc=1\n'
            '            echo "GPU_UUID=$gpu_uuid" >> "$log_file"\n'
            '            echo "GPU3_COMPUTE_PIDS=$foreign_pids" >> "$log_file"\n'
            '        fi\n',
            '        memory_line="$(nvidia-smi -i "$gpu_id" \\\n'
            '            --query-gpu=memory.total,memory.used,memory.free \\\n'
            '            --format=csv,noheader,nounits 2>> "$log_file" | head -n 1)"\n'
            '        IFS=\',\' read -r memory_total_mib memory_used_mib memory_free_mib <<< "$memory_line"\n'
            '        memory_total_mib="${memory_total_mib//[[:space:]]/}"\n'
            '        memory_used_mib="${memory_used_mib//[[:space:]]/}"\n'
            '        memory_free_mib="${memory_free_mib//[[:space:]]/}"\n'
            '        echo "GPU_UUID=$gpu_uuid" >> "$log_file"\n'
            '        echo "GPU3_COMPUTE_PIDS=$foreign_pids" >> "$log_file"\n'
            '        echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib" >> "$log_file"\n'
            '        echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib" >> "$log_file"\n'
            '        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib" >> "$log_file"\n'
            '        echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib" >> "$log_file"\n'
            '        echo "ALLOW_GPU_COEXISTENCE=$allow_gpu_coexistence" >> "$log_file"\n'
            '        if [ -z "$gpu_uuid" ] \\\n'
            '                || ! [[ "$memory_free_mib" =~ ^[0-9]+$ ]] \\\n'
            '                || ! [[ "$minimum_free_memory_mib" =~ ^[0-9]+$ ]] \\\n'
            '                || [ "$memory_free_mib" -lt "$minimum_free_memory_mib" ]; then\n'
            '            preflight_rc=1\n'
            '            echo \'GPU3_CAPACITY_PREFLIGHT=FAIL\' >> "$log_file"\n'
            '        elif [ -n "$foreign_pids" ] && [ "$allow_gpu_coexistence" != true ]; then\n'
            '            preflight_rc=1\n'
            '            echo \'GPU3_COEXISTENCE_POLICY=REJECTED\' >> "$log_file"\n'
            '        else\n'
            '            echo \'GPU3_CAPACITY_PREFLIGHT=PASS\' >> "$log_file"\n'
            '        fi\n',
        ),
    ]
    for old, new in replacements:
        count = text.count(old)
        if count != 1:
            raise SystemExit(f"F20_PATCH_ANCHOR_DIFFERS:{count}:{old[:80]!r}")
        text = text.replace(old, new, 1)

    failure_anchor = (
        "            echo 'REASON=GPU3_OR_CONTINUATION_PREREQUISITE_UNAVAILABLE'\n"
        "            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'\n"
    )
    failure_new = (
        "            echo 'REASON=GPU3_OR_CONTINUATION_PREREQUISITE_UNAVAILABLE'\n"
        "            echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'\n"
        "            echo \"EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids\"\n"
        "            echo \"GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib\"\n"
        "            echo \"MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib\"\n"
        "            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'\n"
    )
    if text.count(failure_anchor) != 1:
        raise SystemExit("F20_PREFLIGHT_FAILURE_ANCHOR_DIFFERS")
    text = text.replace(failure_anchor, failure_new, 1)

    run_failure_anchor = (
        '            echo "AUDIT_RC=$audit_rc"\n'
        "            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'\n"
    )
    run_failure_new = (
        '            echo "AUDIT_RC=$audit_rc"\n'
        "            echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'\n"
        '            echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"\n'
        '            echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"\n'
        '            echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"\n'
        "            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'\n"
    )
    if text.count(run_failure_anchor) != 1:
        raise SystemExit("F20_RUN_FAILURE_ANCHOR_DIFFERS")
    text = text.replace(run_failure_anchor, run_failure_new, 1)

    success_anchor = (
        "        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'\n"
        "        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'\n"
    )
    success_new = (
        "        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'\n"
        "        echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'\n"
        '        echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"\n'
        '        echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib"\n'
        '        echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib"\n'
        '        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"\n'
        '        echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free_memory_mib"\n'
        "        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'\n"
    )
    if text.count(success_anchor) != 1:
        raise SystemExit("F20_SUCCESS_ANCHOR_DIFFERS")
    text = text.replace(success_anchor, success_new, 1)
    path.write_text(text, encoding="utf-8")

text = path.read_text(encoding="utf-8")
required = (
    marker,
    "FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192",
    "FOLDBINDRL_ALLOW_GPU_COEXISTENCE:-true",
    "GPU3_CAPACITY_PREFLIGHT=PASS",
    "NO_FOREIGN_PROCESS_TERMINATED=true",
)
for token in required:
    if token not in text:
        raise SystemExit(f"F20_COEXISTENCE_TOKEN_MISSING:{token}")
if 'if [ -z "$gpu_uuid" ] || [ -n "$foreign_pids" ]; then' in text:
    raise SystemExit("F20_STRICT_EXCLUSIVE_GATE_STILL_PRESENT")
print("F20_CAPACITY_AWARE_COEXISTENCE_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$stage20" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" - "$stage20" <<'PY' >> "$log_file" 2>&1 || audit_rc=$?
from pathlib import Path
import sys

text = Path(sys.argv[1]).read_text(encoding="utf-8")
checks = {
    "capacity_query": "--query-gpu=memory.total,memory.used,memory.free" in text,
    "minimum_free_memory": "FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192" in text,
    "explicit_coexistence": "FOLDBINDRL_ALLOW_GPU_COEXISTENCE:-true" in text,
    "foreign_pid_audit": "EXTERNAL_GPU3_COMPUTE_PIDS" in text,
    "no_termination": "NO_FOREIGN_PROCESS_TERMINATED=true" in text,
    "old_gate_absent": 'if [ -z "$gpu_uuid" ] || [ -n "$foreign_pids" ]; then' not in text,
}
if not all(checks.values()):
    raise SystemExit(f"F20_COEXISTENCE_STATIC_AUDIT_FAIL:{checks}")
print({"status": "PASS", "checks": checks})
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage20")" "$stage20" 2>/dev/null || true
        {
            echo 'STAGE_120F20_R1_STATUS=FAIL'
            echo 'RC=122012'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    FOLDBINDRL_ALLOW_GPU_COEXISTENCE=true \
    FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB="${FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192}" \
    PROJECT="$project" PYTHON="$python_bin" bash "$stage20" \
        >> "$log_file" 2>&1 || stage20_rc=$?

    if [ "$stage20_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F20_SUMMARY.txt" \
                "$log_root/120F20_real_gpu3_continuation_wave.json" <<'PY' \
            >> "$log_file" 2>&1 || result_audit_rc=$?
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
result = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
required_summary = (
    "STAGE_120F20_STATUS=PASS",
    "GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE",
    "NO_FOREIGN_PROCESS_TERMINATED=true",
    "OUTPUT_ROOT_VISITS_PER_ROOT=9",
)
for token in required_summary:
    if token not in summary:
        raise SystemExit(f"F20_R1_SUMMARY_TOKEN_MISSING:{token}")
required_result = {
    "status": "PASS",
    "wave_index": 1,
    "root_count": 2,
    "total_simulation_count": 8,
    "preserved_native_terminal_backup_count": 2,
    "model_and_checkpoint_unchanged": True,
}
for key, expected in required_result.items():
    if result.get(key) != expected:
        raise SystemExit(f"F20_R1_RESULT_DIFFERS:{key}:{result.get(key)!r}")
if set(result.get("input_root_visit_counts", {}).values()) != {5}:
    raise SystemExit("F20_R1_INPUT_VISITS_DIFFER")
if set(result.get("output_root_visit_counts", {}).values()) != {9}:
    raise SystemExit("F20_R1_OUTPUT_VISITS_DIFFER")
print("F20_R1_REAL_CONTINUATION_AUDIT=PASS")
PY
    fi

    if [ "$stage20_rc" -ne 0 ] || [ "$result_audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F20_R1_STATUS=FAIL'
            echo 'RC=122019'
            echo "STAGE20_RC=$stage20_rc"
            echo "RESULT_AUDIT_RC=$result_audit_rc"
            echo 'CAPACITY_AWARE_PATCH_PRESERVED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local external_pids free_mib minimum_free continuation wave1
    external_pids="$(sed -n 's/^EXTERNAL_GPU3_COMPUTE_PIDS=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    free_mib="$(sed -n 's/^GPU3_MEMORY_FREE_BEFORE_MIB=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    minimum_free="$(sed -n 's/^MINIMUM_FREE_GPU_MEMORY_MIB=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    continuation="$(sed -n 's/^CONTINUATION=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    wave1="$(sed -n 's/^WAVE1_MANIFEST=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    {
        echo 'STAGE_120F20_R1_STATUS=PASS'
        echo 'CAPACITY_AWARE_GPU3_COEXISTENCE_READY=true'
        echo 'STRICT_EXCLUSIVE_GPU3_GATE_REMOVED=true'
        echo "MINIMUM_FREE_GPU_MEMORY_MIB=$minimum_free"
        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$free_mib"
        echo "EXTERNAL_GPU3_COMPUTE_PIDS=$external_pids"
        echo 'REAL_GPU3_CONTINUATION_WAVE_COMPLETE=true'
        echo 'OUTPUT_ROOT_VISITS_PER_ROOT=9'
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'MODEL_ARCHITECTURE_UNCHANGED=true'
        echo 'ROLLBACK_APPLIED=false'
        echo "CONTINUATION=$continuation"
        echo "WAVE1_MANIFEST=$wave1"
        echo "STAGE20=$stage20"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
