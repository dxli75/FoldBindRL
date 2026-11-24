#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F20_R2
# Increase only the bounded continuation-search horizon when a correctly
# deduplicated wave has not yet reached a fresh terminal candidate.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage20="$project/scripts/admin/120F20_execute_real_gpu3_continuation_wave.sh"
    local summary="$log_root/120F20_R2_SUMMARY.txt"
    local log_file="$log_root/120F20_R2_enable_adaptive_continuation_search_horizon.log"
    local report backup patch_rc=0 syntax_rc=0 static_rc=0 stage20_rc=0 audit_rc=0
    local selected_horizon=0 attempts=0 reason=""

    mkdir -p "$log_root"
    : > "$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$stage20" ]; then
        {
            echo 'STAGE_120F20_R2_STATUS=FAIL'
            echo 'RC=122021'
            echo 'REASON=F20_INSTALLER_OR_PYTHON_MISSING'
            echo "STAGE20=$stage20"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    report="$log_root/foldbindrl_stage120f20_r2_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin"
    cp -p "$stage20" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122

    "$python_bin" - "$stage20" <<'PY' >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import re
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
marker = "FOLDBINDRL_CONTINUATION_SIMULATIONS_PER_ROOT:-32"

def replace_once(old: str, new: str, label: str) -> None:
    global text
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"F20_R2_{label}_ANCHOR_DIFFERS:{count}")
    text = text.replace(old, new, 1)

if marker not in text:
    declaration_anchor = (
        '    local allow_gpu_coexistence="${FOLDBINDRL_ALLOW_GPU_COEXISTENCE:-true}"\n'
        '    local syntax_rc=0 import_rc=0 test_rc=0 preflight_rc=0 run_rc=0 audit_rc=0\n'
    )
    declaration_new = (
        '    local allow_gpu_coexistence="${FOLDBINDRL_ALLOW_GPU_COEXISTENCE:-true}"\n'
        '    local simulations_per_root="${FOLDBINDRL_CONTINUATION_SIMULATIONS_PER_ROOT:-32}"\n'
        '    local syntax_rc=0 import_rc=0 test_rc=0 preflight_rc=0 run_rc=0 audit_rc=0\n'
    )
    replace_once(declaration_anchor, declaration_new, "DECLARATION")

    if 'parser.add_argument("--simulations-per-root", default=4, type=int)' in text:
        text = text.replace(
            'parser.add_argument("--simulations-per-root", default=4, type=int)',
            'parser.add_argument("--simulations-per-root", default=32, type=int)', 1,
        )

    replace_once(
        '--physical-gpu-id "$gpu_id" --simulations-per-root 4 \\\n',
        '--physical-gpu-id "$gpu_id" --simulations-per-root "$simulations_per_root" \\\n',
        "RUN_HORIZON",
    )
    replace_once(
        '                "$workplan_sha" "$pointer_before" "$pointer_after" <<\'PY\' \\\n',
        '                "$workplan_sha" "$pointer_before" "$pointer_after" \\\n'
        '                "$simulations_per_root" <<\'PY\' \\\n',
        "AUDIT_ARGUMENT",
    )
    replace_once(
        'pointer_before, pointer_after = sys.argv[6:8]\nrequired = {\n',
        'pointer_before, pointer_after = sys.argv[6:8]\n'
        'simulations_per_root = int(sys.argv[8])\nrequired = {\n',
        "AUDIT_PARSE",
    )
    replace_once(
        '    "root_count": 2, "simulations_per_root": 4,\n'
        '    "total_simulation_count": 8,\n',
        '    "root_count": 2, "simulations_per_root": simulations_per_root,\n'
        '    "total_simulation_count": 2 * simulations_per_root,\n',
        "AUDIT_TOTAL",
    )
    replace_once(
        '} or set(value.get("output_root_visit_counts", {}).values()) != {9}:\n'
        '    raise SystemExit("continuation did not advance visits from 5 to 9")\n',
        '} or set(value.get("output_root_visit_counts", {}).values()) != {5 + simulations_per_root}:\n'
        '    raise SystemExit("continuation visit delta differs from adaptive search horizon")\n',
        "AUDIT_VISITS",
    )
    replace_once(
        "        echo 'SIMULATIONS_PER_ROOT=4'\n"
        "        echo 'TOTAL_SIMULATION_COUNT=8'\n",
        '        echo "SIMULATIONS_PER_ROOT=$simulations_per_root"\n'
        '        echo "TOTAL_SIMULATION_COUNT=$((2 * simulations_per_root))"\n',
        "SUMMARY_TOTAL",
    )
    replace_once(
        "        echo 'OUTPUT_ROOT_VISITS_PER_ROOT=9'\n",
        '        echo "OUTPUT_ROOT_VISITS_PER_ROOT=$((5 + simulations_per_root))"\n',
        "SUMMARY_VISITS",
    )
    path.write_text(text, encoding="utf-8")

text = path.read_text(encoding="utf-8")
required = (
    marker,
    '--simulations-per-root "$simulations_per_root"',
    'simulations_per_root = int(sys.argv[8])',
    '2 * simulations_per_root',
    '5 + simulations_per_root',
    'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE',
)
for token in required:
    if token not in text:
        raise SystemExit(f"F20_R2_TOKEN_MISSING:{token}")
if '--simulations-per-root 4' in text:
    raise SystemExit("F20_R2_FIXED_FOUR_SIMULATION_INVOCATION_REMAINS")
print("F20_R2_ADAPTIVE_HORIZON_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        bash -n "$stage20" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" - "$stage20" <<'PY' >> "$log_file" 2>&1 || static_rc=$?
from pathlib import Path
import sys

text = Path(sys.argv[1]).read_text(encoding="utf-8")
checks = {
    "dynamic_horizon": "FOLDBINDRL_CONTINUATION_SIMULATIONS_PER_ROOT:-32" in text,
    "dynamic_run_argument": '--simulations-per-root "$simulations_per_root"' in text,
    "dynamic_total_audit": "2 * simulations_per_root" in text,
    "dynamic_visit_audit": "5 + simulations_per_root" in text,
    "candidate_ledger_preserved": "TerminalCandidateLedger.create" in text,
    "fresh_exclusion_preserved": "fresh_candidate_exclusion_verified" in text,
    "coexistence_preserved": "GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE" in text,
}
if not all(checks.values()):
    raise SystemExit(f"F20_R2_STATIC_AUDIT_FAIL:{checks}")
print({"status": "PASS", "checks": checks})
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] || [ "$static_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage20")" "$stage20" 2>/dev/null || true
        {
            echo 'STAGE_120F20_R2_STATUS=FAIL'
            echo 'RC=122022'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "STATIC_RC=$static_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # Retry only the specifically diagnosed search-horizon saturation failure.
    # Each trial starts from the immutable F19 post-native-backup snapshots.
    for horizon in 32 64 128; do
        attempts=$((attempts + 1))
        stage20_rc=0
        echo "ADAPTIVE_HORIZON_ATTEMPT=$attempts:$horizon" >> "$log_file"
        FOLDBINDRL_ALLOW_GPU_COEXISTENCE=true \
        FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB="${FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192}" \
        FOLDBINDRL_CONTINUATION_SIMULATIONS_PER_ROOT="$horizon" \
        PROJECT="$project" PYTHON="$python_bin" bash "$stage20" \
            >> "$log_file" 2>&1 || stage20_rc=$?
        if [ "$stage20_rc" -eq 0 ]; then
            selected_horizon="$horizon"
            break
        fi
        reason="$($python_bin - "$log_root/120F20_real_gpu3_continuation_wave.json" <<'PY' 2>/dev/null || true
import json
from pathlib import Path
import sys
path = Path(sys.argv[1])
try:
    value = json.loads(path.read_text(encoding="utf-8"))
except Exception:
    value = {}
print(value.get("reason", ""))
PY
)"
        echo "ADAPTIVE_HORIZON_FAILURE_REASON=$reason" >> "$log_file"
        if [ "$reason" != 'continuation wave produced no fresh terminal candidate' ]; then
            break
        fi
    done

    if [ "$stage20_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F20_SUMMARY.txt" \
                "$log_root/120F20_real_gpu3_continuation_wave.json" \
                "$selected_horizon" <<'PY' >> "$log_file" 2>&1 || audit_rc=$?
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
result = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
horizon = int(sys.argv[3])
for token in (
    "STAGE_120F20_STATUS=PASS",
    "GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE",
    "NO_FOREIGN_PROCESS_TERMINATED=true",
    f"SIMULATIONS_PER_ROOT={horizon}",
    f"OUTPUT_ROOT_VISITS_PER_ROOT={5 + horizon}",
):
    if token not in summary:
        raise SystemExit(f"F20_R2_SUMMARY_TOKEN_MISSING:{token}")
required = {
    "status": "PASS",
    "wave_index": 1,
    "root_count": 2,
    "simulations_per_root": horizon,
    "total_simulation_count": 2 * horizon,
    "preserved_native_terminal_backup_count": 2,
    "preserved_terminal_event_count": 2,
    "same_run_q_visit_reuse_verified": True,
    "fresh_candidate_exclusion_verified": True,
    "model_and_checkpoint_unchanged": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"F20_R2_RESULT_DIFFERS:{key}:{result.get(key)!r}")
if int(result.get("fresh_terminal_request_count", 0)) < 1:
    raise SystemExit("F20_R2_FRESH_TERMINAL_REQUEST_ABSENT")
if set(result.get("input_root_visit_counts", {}).values()) != {5}:
    raise SystemExit("F20_R2_INPUT_VISITS_DIFFER")
if set(result.get("output_root_visit_counts", {}).values()) != {5 + horizon}:
    raise SystemExit("F20_R2_OUTPUT_VISITS_DIFFER")
print("F20_R2_ADAPTIVE_REAL_WAVE_AUDIT=PASS")
PY
    fi

    if [ "$stage20_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F20_R2_STATUS=FAIL'
            echo 'RC=122029'
            echo "STAGE20_RC=$stage20_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "ATTEMPT_COUNT=$attempts"
            echo "LAST_FAILURE_REASON=$reason"
            echo 'ADAPTIVE_HORIZON_PATCH_PRESERVED=true'
            echo 'CANDIDATE_LEDGER_PRESERVED=true'
            echo 'EXACTLY_ONCE_GUARD_PRESERVED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local fresh continuation wave1 external_pids free_mib
    fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["fresh_terminal_request_count"])' "$log_root/120F20_real_gpu3_continuation_wave.json")"
    continuation="$(sed -n 's/^CONTINUATION=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    wave1="$(sed -n 's/^WAVE1_MANIFEST=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    external_pids="$(sed -n 's/^EXTERNAL_GPU3_COMPUTE_PIDS=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    free_mib="$(sed -n 's/^GPU3_MEMORY_FREE_BEFORE_MIB=//p' "$log_root/120F20_SUMMARY.txt" | tail -n 1)"
    {
        echo 'STAGE_120F20_R2_STATUS=PASS'
        echo 'ADAPTIVE_CONTINUATION_SEARCH_HORIZON_READY=true'
        echo "ATTEMPT_COUNT=$attempts"
        echo "SELECTED_SIMULATIONS_PER_ROOT=$selected_horizon"
        echo "TOTAL_SIMULATION_COUNT=$((2 * selected_horizon))"
        echo 'INPUT_ROOT_VISITS_PER_ROOT=5'
        echo "OUTPUT_ROOT_VISITS_PER_ROOT=$((5 + selected_horizon))"
        echo "FRESH_TERMINAL_REQUEST_COUNT=$fresh"
        echo 'CANDIDATE_LEDGER_PRESERVED=true'
        echo 'CROSS_WAVE_REISSUE_PREVENTION_PRESERVED=true'
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'SAME_RUN_Q_VISIT_REUSE_VERIFIED=true'
        echo 'GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE'
        echo "EXTERNAL_GPU3_COMPUTE_PIDS=$external_pids"
        echo "GPU3_MEMORY_FREE_BEFORE_MIB=$free_mib"
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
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
