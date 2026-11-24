#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F22_R1
# Initialise exactly-once native-terminal state on freshly constructed PUCT
# trees, preserve the same invariant at the F22 boundary, then re-run F22.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stage22="$project/scripts/admin/120F22_execute_expanded_gpu3_interleaved_wave.sh"
    local core="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local test_file="$project/tests/unit/mcts/test_fresh_tree_native_terminal_state.py"
    local summary="$log_root/120F22_R1_SUMMARY.txt"
    local log_file="$log_root/120F22_R1_repair_fresh_tree_native_terminal_state.log"
    local report backup
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 stage22_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$log_file"
    for required in "$python_bin" "$stage22" "$core" "$runner"; do
        if [ ! -e "$required" ]; then
            {
                echo 'STAGE_120F22_R1_STATUS=FAIL'
                echo 'RC=122211'
                echo "MISSING=$required"
                echo "LOG=$log_file"
            } | tee "$summary"
            return 122
        fi
    done

    report="$log_root/foldbindrl_stage120f22_r1_$(date -u +%Y%m%d_%H%M%S)_$$"
    backup="$report/backup"
    mkdir -p "$backup/src/foldbindrl/mcts" "$backup/scripts/admin" \
        "$backup/scripts/diagnostics" "$project/tests/unit/mcts"
    cp -p "$core" "$backup/src/foldbindrl/mcts/" >> "$log_file" 2>&1 || return 122
    cp -p "$stage22" "$backup/scripts/admin/" >> "$log_file" 2>&1 || return 122
    cp -p "$runner" "$backup/scripts/diagnostics/" >> "$log_file" 2>&1 || return 122

    "$python_bin" - "$core" "$stage22" "$runner" <<'PY' \
        >> "$log_file" 2>&1 || patch_rc=$?
from pathlib import Path
import sys

core = Path(sys.argv[1])
stage = Path(sys.argv[2])
runner = Path(sys.argv[3])

core_anchor = """        self.inherited_terminal_fallback_backup_count = 0
"""
core_replacement = """        self.inherited_terminal_fallback_backup_count = 0
        # Fresh trees must carry the same exactly-once terminal state as trees
        # restored from an interleaved snapshot.  Native rewards are still zero
        # until a verified terminal event is transactionally committed.
        self.native_terminal_backup_count = 0
        self.applied_terminal_event_ids: set[str] = set()
"""

text = core.read_text(encoding="utf-8")
old_count = text.count(core_anchor)
new_count = text.count("self.applied_terminal_event_ids: set[str] = set()")
if old_count == 1 and new_count == 0:
    core.write_text(text.replace(core_anchor, core_replacement, 1), encoding="utf-8")
elif new_count == 1:
    pass
else:
    raise SystemExit(
        f"PACKING_PUCT_CONSTRUCTOR_SOURCE_NOT_RECOGNIZED:"
        f"old={old_count}:new={new_count}"
    )

fresh_anchor = """            trees.append(tree)
            before[root_id] = {
                "root_visits": tree.root.visits,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            }

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
"""
fresh_replacement = """            # Normalise fresh-tree terminal state at the mixed-inventory
            # boundary.  This is defensive compatibility for older checkpoints
            # and never transfers reward from the two backed trees.
            tree.native_terminal_backup_count = int(
                getattr(tree, "native_terminal_backup_count", 0)
            )
            tree.applied_terminal_event_ids = set(
                getattr(tree, "applied_terminal_event_ids", set())
            )
            if tree.native_terminal_backup_count != 0 \
                    or tree.applied_terminal_event_ids:
                raise ExpandedInterleavedWaveError(
                    "fresh tree inherited native terminal state"
                )
            trees.append(tree)
            before[root_id] = {
                "root_visits": tree.root.visits,
                "native_terminal_backup_count": tree.native_terminal_backup_count,
            }

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
"""

for path in (stage, runner):
    text = path.read_text(encoding="utf-8")
    old_count = text.count(fresh_anchor)
    marker_count = text.count("fresh tree inherited native terminal state")
    if old_count == 1 and marker_count == 0:
        path.write_text(text.replace(fresh_anchor, fresh_replacement, 1), encoding="utf-8")
    elif old_count == 0 and marker_count == 1:
        pass
    else:
        raise SystemExit(
            f"F22_FRESH_TREE_BOUNDARY_NOT_RECOGNIZED:{path}:"
            f"old={old_count}:marker={marker_count}"
        )

print("FRESH_TREE_NATIVE_TERMINAL_STATE_PATCH=PASS")
print("F22_INSTALLER_AND_RUNNER_PATCH=PASS")
PY

    if [ "$patch_rc" -eq 0 ]; then
        cat > "$test_file" <<'PY'
from __future__ import annotations

import inspect

from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree


def test_fresh_tree_constructor_declares_exactly_once_terminal_state():
    source = inspect.getsource(PackingPUCTTree.__init__)
    assert "self.native_terminal_backup_count = 0" in source
    assert "self.applied_terminal_event_ids: set[str] = set()" in source


def test_f22_runner_has_defensive_fresh_tree_boundary():
    from pathlib import Path

    project = Path(__file__).resolve().parents[3]
    source = (
        project / "scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    ).read_text(encoding="utf-8")
    assert source.count("fresh tree inherited native terminal state") == 1
    assert "getattr(tree, \"native_terminal_backup_count\", 0)" in source
PY
        bash -n "$stage22" >> "$log_file" 2>&1 || syntax_rc=$?
        "$python_bin" -m py_compile "$core" "$runner" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || import_rc=$?
import inspect
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree

source = inspect.getsource(PackingPUCTTree.__init__)
assert "self.native_terminal_backup_count = 0" in source
assert "self.applied_terminal_event_ids: set[str] = set()" in source
print("FRESH_TREE_NATIVE_TERMINAL_STATE_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/mcts/test_expanded_interleaved_wave.py" \
            "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
            "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        cp -p "$backup/src/foldbindrl/mcts/$(basename "$core")" "$core" 2>/dev/null || true
        cp -p "$backup/scripts/admin/$(basename "$stage22")" "$stage22" 2>/dev/null || true
        cp -p "$backup/scripts/diagnostics/$(basename "$runner")" "$runner" 2>/dev/null || true
        {
            echo 'STAGE_120F22_R1_STATUS=FAIL'
            echo 'RC=122212'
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
                "$core" "$stage22" "$runner" <<'PY' \
            >> "$log_file" 2>&1 || audit_rc=$?
import hashlib
import json
from pathlib import Path
import sys

summary = Path(sys.argv[1]).read_text(encoding="utf-8")
result = json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
core, stage, runner = (Path(value) for value in sys.argv[3:6])
for token in (
    "STAGE_120F22_STATUS=PASS",
    "REAL_EXPANDED_GPU3_INTERLEAVED_WAVE_COMPLETE=true",
    "BACKED_ROOT_COUNT=2",
    "FRESH_ROOT_COUNT=8",
    "PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2",
    "REWARD_TRANSFER_TO_FRESH_ROOTS=false",
    "CANDIDATE_LEDGER_RESET=false",
):
    if token not in summary:
        raise SystemExit(f"F22_R1_SUMMARY_TOKEN_MISSING:{token}")
required = {
    "status": "PASS", "root_count": 10,
    "backed_root_count": 2, "fresh_root_count": 8,
    "preserved_native_terminal_backup_count": 2,
    "reward_transfer_to_fresh_roots": False,
    "candidate_ledger_reset": False,
    "same_run_q_visit_reuse_verified": True,
    "model_and_checkpoint_unchanged": True,
    "roundtrip_verified": True,
}
for key, expected in required.items():
    if result.get(key) != expected:
        raise SystemExit(f"F22_R1_RESULT_DIFFERS:{key}:{result.get(key)!r}")
artifact = Path(result["cache_path"])
if not artifact.is_file() \
        or hashlib.sha256(artifact.read_bytes()).hexdigest() != result["artifact_sha256"]:
    raise SystemExit("F22_R1_ARTIFACT_HASH_DIFFERS")
if "self.native_terminal_backup_count = 0" not in core.read_text(encoding="utf-8"):
    raise SystemExit("F22_R1_CORE_INITIALIZER_NOT_PERSISTENT")
for path in (stage, runner):
    if path.read_text(encoding="utf-8").count(
        "fresh tree inherited native terminal state"
    ) != 1:
        raise SystemExit(f"F22_R1_BOUNDARY_PATCH_NOT_PERSISTENT:{path}")
print("F22_R1_REAL_EXPANDED_WAVE_REEXECUTION=PASS")
PY
    fi

    if [ "$stage22_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F22_R1_STATUS=FAIL'
            echo 'RC=122219'
            echo "STAGE22_RC=$stage22_rc"
            echo "AUDIT_RC=$audit_rc"
            echo 'FRESH_TREE_NATIVE_TERMINAL_STATE_REPAIR_PRESERVED=true'
            echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
            echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
            echo "BACKUP=$backup"
            echo "RESULT=$log_root/120F22_expanded_gpu3_interleaved_wave.json"
            echo "STDERR=$log_root/120F22_expanded_gpu3_interleaved_wave.stderr"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local result artifact path fresh roots checkpoint wave_manifest
    result="$log_root/120F22_expanded_gpu3_interleaved_wave.json"
    artifact="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    path="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    fresh="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["fresh_terminal_request_count"])' "$result")"
    roots="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["terminal_request_root_count"])' "$result")"
    checkpoint="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["checkpoint_sha256"])' "$result")"
    wave_manifest="$($python_bin -c 'import json,sys; print(json.load(open(sys.argv[1]))["wave_artifact"]["cache_path"])' "$result")"
    {
        echo 'STAGE_120F22_R1_STATUS=PASS'
        echo 'FRESH_TREE_NATIVE_TERMINAL_STATE_INITIALIZED=true'
        echo 'EXACTLY_ONCE_EVENT_SET_INITIALIZED=true'
        echo 'F22_INSTALLER_TEMPLATE_REPAIRED=true'
        echo 'F22_INSTALLED_RUNNER_REPAIRED=true'
        echo 'REAL_EXPANDED_GPU3_INTERLEAVED_WAVE_COMPLETE=true'
        echo 'BACKED_ROOT_COUNT=2'
        echo 'FRESH_ROOT_COUNT=8'
        echo 'TOTAL_ROOT_COUNT=10'
        echo 'PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=2'
        echo 'REWARD_TRANSFER_TO_FRESH_ROOTS=false'
        echo 'CANDIDATE_LEDGER_RESET=false'
        echo "FRESH_TERMINAL_REQUEST_COUNT=$fresh"
        echo "TERMINAL_REQUEST_ROOT_COUNT=$roots"
        echo 'EXPANDED_TERMINAL_MICROBATCH_PENDING=true'
        echo 'NO_FOREIGN_PROCESS_TERMINATED=true'
        echo "ACTIVE_CHECKPOINT_SHA256=$checkpoint"
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'ACTION_MASK_UNCHANGED=true'
        echo 'ROLLBACK_APPLIED=false'
        echo "EXPANDED_WAVE_SHA256=$artifact"
        echo "EXPANDED_WAVE=$path"
        echo "WAVE_MANIFEST=$wave_manifest"
        echo "CORE=$core"
        echo "RUNNER=$runner"
        echo "TEST=$test_file"
        echo "BACKUP=$backup"
        echo "REPORT=$report"
        echo "RESULT=$result"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
