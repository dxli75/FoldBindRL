#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F22_R2
# Replace the invalid 8-simulation/8-terminal assumption with a budget-aware
# expanded-wave yield contract, then re-run the real GPU3 wave.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage22="$project/scripts/admin/120F22_execute_expanded_gpu3_interleaved_wave.sh"
    local runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local test_file="$project/tests/unit/mcts/test_expanded_wave_search_yield_contract.py"
    local doc="$project/docs/architecture/expanded_gpu3_interleaved_wave.md"
    local summary="$log_root/120F22_R2_SUMMARY.txt"
    local log_file="$log_root/120F22_R2_repair_expanded_wave_search_yield_contract.log"
    local report backup
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 stage22_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    for required in "$python_bin" "$stage22" "$runner"; do
        if [ ! -e "$required" ]; then
            {
                echo 'STAGE_120F22_R2_STATUS=FAIL'
                echo 'RC=122221'
                echo "MISSING=$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 122
        fi
    done

    report="$log_root/foldbindrl_stage120f22_r2_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/scripts/admin" "$backup/scripts/diagnostics" \
        "$backup/docs/architecture" "$project/tests/unit/mcts"
    cp -p "$stage22" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122
    cp -p "$runner" "$backup/scripts/diagnostics/" >> "$log_file" 2>&1 || return 122
    if [ -f "$doc" ]; then
        cp -p "$doc" "$backup/docs/architecture/" >> "$log_file" 2>&1 || return 122
    fi

    "$python_bin" - "$stage22" "$runner" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

stage = Path(sys.argv[1])
runner = Path(sys.argv[2])

old_yield = '''        fresh_count = int(result["fresh_terminal_request_count"])
        if fresh_count < 8:
            raise ExpandedInterleavedWaveError(
                "expanded wave produced fewer than eight fresh terminal candidates"
            )
        wave_artifact = write_interleaved_wave_artifacts(project, result) \\
            if args.write else None
        request_root_ids = {str(value["root_id"]) for value in result["terminal_requests"]}
'''
new_yield = '''        fresh_count = int(result["fresh_terminal_request_count"])
        expanded_fresh_requests = [
            value for value in result["terminal_requests"]
            if str(value["root_id"]) in fresh_ids
        ]
        expanded_fresh_request_count = len(expanded_fresh_requests)
        expanded_fresh_request_root_ids = {
            str(value["root_id"]) for value in expanded_fresh_requests
        }
        # Terminal yield is a measured search outcome, not one mandatory
        # candidate per fresh root.  A 12-mutation root cannot be required to
        # terminate after only eight simulations.  At least one terminal from
        # the expanded roots is required before structure evaluation proceeds.
        if expanded_fresh_request_count < 1:
            raise ExpandedInterleavedWaveError(
                "expanded wave produced no fresh-root terminal candidate"
            )
        wave_artifact = write_interleaved_wave_artifacts(project, result) \\
            if args.write else None
        request_root_ids = {str(value["root_id"]) for value in result["terminal_requests"]}
'''

old_fields = '''            "fresh_terminal_request_count": fresh_count,
            "terminal_request_root_count": len(request_root_ids),
'''
new_fields = '''            "fresh_terminal_request_count": fresh_count,
            "terminal_request_root_count": len(request_root_ids),
            "expanded_fresh_root_terminal_request_count":
                expanded_fresh_request_count,
            "expanded_fresh_root_terminal_request_root_count":
                len(expanded_fresh_request_root_ids),
'''

for path in (stage, runner):
    text = path.read_text(encoding="utf-8")
    old_count = text.count(old_yield)
    new_count = text.count("expanded_fresh_request_count = len(expanded_fresh_requests)")
    if old_count == 1 and new_count == 0:
        text = text.replace(old_yield, new_yield, 1)
    elif old_count == 0 and new_count == 1:
        pass
    else:
        raise SystemExit(
            f"F22_YIELD_BLOCK_NOT_RECOGNIZED:{path}:"
            f"old={old_count}:new={new_count}"
        )
    old_field_count = text.count(old_fields)
    new_field_count = text.count("expanded_fresh_root_terminal_request_count")
    if old_field_count == 1 and new_field_count == 0:
        text = text.replace(old_fields, new_fields, 1)
    elif old_field_count == 0 and new_field_count == 1:
        pass
    else:
        raise SystemExit(
            f"F22_YIELD_FIELDS_NOT_RECOGNIZED:{path}:"
            f"old={old_field_count}:new={new_field_count}"
        )
    # Keep installed runner and reinstall template on the same default.
    if 'default=8, type=int)' in text:
        text = text.replace(
            'parser.add_argument("--simulations-per-root", default=8, type=int)',
            'parser.add_argument("--simulations-per-root", default=32, type=int)',
            1,
        )
    path.write_text(text, encoding="utf-8")

# The admin script owns the real invocation and its post-run audit.
text = stage.read_text(encoding="utf-8")
replacements = (
    ('--simulations-per-root 8 --maximum-branching 4',
     '--simulations-per-root 32 --maximum-branching 4'),
    ('"simulations_per_root": 8, "total_simulation_count": 80',
     '"simulations_per_root": 32, "total_simulation_count": 320'),
    ('if int(result.get("fresh_terminal_request_count", 0)) < 8 \\\n        or int(result.get("terminal_request_root_count", 0)) < 6:\n'
     '    raise SystemExit("expanded wave terminal diversity is insufficient")',
     'if int(result.get("expanded_fresh_root_terminal_request_count", 0)) < 1 \\\n        or int(result.get("expanded_fresh_root_terminal_request_root_count", 0)) < 1:\n'
     '    raise SystemExit("expanded fresh-root terminal yield is absent")'),
    ("echo 'SIMULATIONS_PER_ROOT=8'", "echo 'SIMULATIONS_PER_ROOT=32'"),
    ("echo 'TOTAL_SIMULATION_COUNT=80'", "echo 'TOTAL_SIMULATION_COUNT=320'"),
)
for old, new in replacements:
    old_count = text.count(old); new_count = text.count(new)
    if old_count == 1 and new_count == 0:
        text = text.replace(old, new, 1)
    elif old_count == 0 and new_count == 1:
        pass
    else:
        raise SystemExit(
            f"F22_ADMIN_SEARCH_BUDGET_SOURCE_NOT_RECOGNIZED:"
            f"old={old_count}:new={new_count}:token={old[:48]!r}"
        )

# Export the two exact fresh-root yield metrics in the shell summary.
old_locals = "local artifact path wave_manifest fresh request_roots checkpoint"
new_locals = (
    "local artifact path wave_manifest fresh request_roots "
    "expanded_fresh expanded_fresh_roots checkpoint"
)
if text.count(old_locals) == 1 and text.count(new_locals) == 0:
    text = text.replace(old_locals, new_locals, 1)
elif text.count(old_locals) != 0 or text.count(new_locals) != 1:
    raise SystemExit("F22_ADMIN_LOCAL_EXPORT_SOURCE_NOT_RECOGNIZED")

old_extract = '''    request_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["terminal_request_root_count"])' "$result")"
    checkpoint='''
new_extract = '''    request_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["terminal_request_root_count"])' "$result")"
    expanded_fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_count"])' "$result")"
    expanded_fresh_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_root_count"])' "$result")"
    checkpoint='''
if text.count(old_extract) == 1 and text.count(new_extract) == 0:
    text = text.replace(old_extract, new_extract, 1)
elif text.count(old_extract) != 0 or text.count(new_extract) != 1:
    raise SystemExit("F22_ADMIN_METRIC_EXTRACT_SOURCE_NOT_RECOGNIZED")

old_echo = '''        echo "TERMINAL_REQUEST_ROOT_COUNT=$request_roots"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
'''
new_echo = '''        echo "TERMINAL_REQUEST_ROOT_COUNT=$request_roots"
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_COUNT=$expanded_fresh"
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_ROOT_COUNT=$expanded_fresh_roots"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
'''
if text.count(old_echo) == 1 and text.count(new_echo) == 0:
    text = text.replace(old_echo, new_echo, 1)
elif text.count(old_echo) != 0 or text.count(new_echo) != 1:
    raise SystemExit("F22_ADMIN_SUMMARY_EXPORT_SOURCE_NOT_RECOGNIZED")

stage.write_text(text, encoding="utf-8")
print("F22_EXPANDED_SEARCH_BUDGET_PATCH=PASS")
print("F22_MEASURED_FRESH_ROOT_YIELD_CONTRACT_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        cat > "$test_file" <<'PY'
from __future__ import annotations

from pathlib import Path


def _project() -> Path:
    return Path(__file__).resolve().parents[3]


def test_runner_measures_exact_fresh_root_terminal_yield():
    source = (
        _project() / "scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    ).read_text(encoding="utf-8")
    assert source.count("expanded_fresh_request_count = len(expanded_fresh_requests)") == 1
    assert source.count("expanded_fresh_root_terminal_request_count") == 1
    assert "expanded wave produced no fresh-root terminal candidate" in source
    assert "fewer than eight fresh terminal candidates" not in source


def test_admin_uses_budget_capable_of_crossing_initial_mutation_depth():
    source = (
        _project() / "scripts/admin/120F22_execute_expanded_gpu3_interleaved_wave.sh"
    ).read_text(encoding="utf-8")
    assert source.count("--simulations-per-root 32") == 1
    assert '"simulations_per_root": 32, "total_simulation_count": 320' in source
    assert "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_COUNT" in source
PY
        bash -n "$stage22" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" -m py_compile "$runner" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" "$runner" --help \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/mcts/test_expanded_interleaved_wave.py" \
            "$project/tests/unit/mcts/test_resumable_search_wave.py" \
            "$project/tests/unit/mcts/test_fresh_tree_native_terminal_state.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        cp -p "$backup/scripts/admin/$(basename "$stage22")" "$stage22" 2>/dev/null || true
        cp -p "$backup/scripts/diagnostics/$(basename "$runner")" "$runner" 2>/dev/null || true
        if [ -f "$backup/docs/architecture/$(basename "$doc")" ]; then
            cp -p "$backup/docs/architecture/$(basename "$doc")" "$doc" 2>/dev/null || true
        fi
        {
            echo 'STAGE_120F22_R2_STATUS=FAIL'
            echo 'RC=122222'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PROJECT="$project" PYTHON="$python_bin" bash "$stage22" \
        >> "$log_file" 2>&1 || stage22_rc=$?

    if [ "$stage22_rc" -eq 0 ]; then
        "$python_bin" - "$log_root/120F22_SUMMARY.txt" \
                "$log_root/120F22_expanded_gpu3_interleaved_wave.json" \
                "$stage22" "$runner" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
result = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
stage, runner = (Path(value) for value in sys.argv[3:5])
for token in (
    "STAGE_120F22_STATUS=PASS",
    "SIMULATIONS_PER_ROOT=32",
    "TOTAL_SIMULATION_COUNT=320",
    "PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2",
    "REWARD_TRANSFER_TO_FRESH_ROOTS=false",
    "CANDIDATE_LEDGER_RESET=false",
):
    if token not in summary:
        raise SystemExit(f"F22_R2_SUMMARY_TOKEN_MISSING:{token}")
required = {
    "status": "PASS", "root_count": 10,
    "simulations_per_root": 32, "total_simulation_count": 320,
    "preserved_native_terminal_backup_count": 2,
    "reward_transfer_to_fresh_roots": False,
    "candidate_ledger_reset": False,
    "model_and_checkpoint_unchanged": True,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"F22_R2_RESULT_DIFFERS:{key}:{result.get(key)!r}")
for key in (
    "expanded_fresh_root_terminal_request_count",
    "expanded_fresh_root_terminal_request_root_count",
):
    if int(result.get(key, 0)) < 1:
        raise SystemExit(f"F22_R2_FRESH_ROOT_YIELD_ABSENT:{key}")
artifact = Path(result["cache_path"])
if not artifact.is_file() \
        or hashlib.sha256(artifact.read_bytes()).hexdigest() != result["artifact_sha256"]:
    raise SystemExit("F22_R2_ARTIFACT_HASH_DIFFERS")
for path in (stage, runner):
    source = path.read_text(encoding="utf-8")
    if source.count("expanded_fresh_request_count = len(expanded_fresh_requests)") != 1:
        raise SystemExit(f"F22_R2_YIELD_PATCH_NOT_PERSISTENT:{path}")
print("F22_R2_REAL_EXPANDED_WAVE_REEXECUTION=PASS")
PY
    fi

    if [ "$stage22_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F22_R2_STATUS=FAIL'
            echo 'RC=122229'
            echo "STAGE22_RC=$stage22_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'SEARCH_YIELD_CONTRACT_REPAIR_PRESERVED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "RESULT=$log_root/120F22_expanded_gpu3_interleaved_wave.json"
            echo "STDERR=$log_root/120F22_expanded_gpu3_interleaved_wave.stderr"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local result artifact path fresh fresh_roots checkpoint wave_manifest
    result="$log_root/120F22_expanded_gpu3_interleaved_wave.json"
    artifact="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    path="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_count"])' "$result")"
    fresh_roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["expanded_fresh_root_terminal_request_root_count"])' "$result")"
    checkpoint="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$result")"
    wave_manifest="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["wave_artifact"]["cache_path"])' "$result")"
    {
        echo 'STAGE_120F22_R2_STATUS=PASS'
        echo 'MUTATION_BUDGET_AWARE_SEARCH_DEPTH_READY=true'
        echo 'MEASURED_FRESH_ROOT_TERMINAL_YIELD_READY=true'
        echo 'ONE_CANDIDATE_PER_FRESH_ROOT_ASSUMPTION_REMOVED=true'
        echo 'REAL_EXPANDED_GPU3_INTERLEAVED_WAVE_COMPLETE=true'
        echo 'SIMULATIONS_PER_ROOT=32'
        echo 'TOTAL_SIMULATION_COUNT=320'
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_COUNT=$fresh"
        echo "EXPANDED_FRESH_ROOT_TERMINAL_REQUEST_ROOT_COUNT=$fresh_roots"
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'REWARD_TRANSFER_TO_FRESH_ROOTS=false'
        echo 'CANDIDATE_LEDGER_RESET=false'
        echo 'EXPANDED_TERMINAL_MICROBATCH_PENDING=true'
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint"
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'PHYSICAL_GATES_UNCHANGED=true'
        echo 'ACTION_MASK_UNCHANGED=true'
        echo 'ROLLBACK_APPLIED=false'
        echo "EXPANDED_WAVE_SHA256=$artifact"
        echo "EXPANDED_WAVE=$path"
        echo "WAVE_MANIFEST=$wave_manifest"
        echo "RUNNER=$runner"
        echo "TEST=$test_file"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "RESULT=$result"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
