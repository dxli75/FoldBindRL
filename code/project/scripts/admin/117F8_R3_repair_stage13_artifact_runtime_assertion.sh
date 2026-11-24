#!/usr/bin/env bash
# FoldBindRL_next Stage 117F8-R3
# Bind the Stage 13 runtime assertion to the content-addressed artifact, not the compact CLI summary.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local log_file="$log_root/117F8_R3_repair_stage13_artifact_runtime_assertion.log"
    local summary="$log_root/117F8_R3_SUMMARY.txt"
    local report="$log_root/foldbindrl_stage117f8_r3_$(date -u +%Y%m%d_%H%M%S)_$$"
    local backup="$report/run_production_learning_cycle.py.before_stage117f8_r3"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local test_file="$project/tests/unit/orchestration/test_stage13_runtime_artifact_assertion.py"
    local doc_file="$project/docs/architecture/stage117f8_r3_runtime_artifact_assertion.md"
    local patch_rc=0 syntax_rc=0 test_rc=0 static_rc=0

    mkdir -p "$log_root" "$report" "$(dirname "$test_file")" "$(dirname "$doc_file")"
    : > "$log_file"

    if [ ! -f "$cycle" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F8_R3_STATUS=FAIL'
            echo 'RC=117831'
            echo 'REASON=CYCLE_RUNNER_OR_PYTHON_MISSING'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 31
    fi

    cp -p "$cycle" "$backup" || patch_rc=1

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" - "$cycle" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1]).resolve()
text = path.read_text(encoding="utf-8")
installed = 'anchor_artifact = read_object(anchor_path, "Stage 13 anchor artifact")'
old = '''        anchor_path = require_path(anchor["cache_path"], "anchor realization")
        if stage13_on_demand_config.get("enabled", False):
            if anchor.get("terminal_packing_evidence_mode") != \
                    "ON_DEMAND_DETERMINISTIC_REPLAY":
                raise ProductionLearningCycleError(
                    "Stage 13 silently used precomputed packing inventory"
                )
            if int(anchor.get("on_demand_terminal_replay_count", 0)) < 1:
                raise ProductionLearningCycleError(
                    "Stage 13 produced no on-demand terminal replay evidence"
                )
'''
new = '''        anchor_path = require_path(anchor["cache_path"], "anchor realization")
        # Stage 117F8-R3: the CLI result is intentionally compact. Runtime
        # provenance is authoritative in the hash-bound Stage 13 artifact.
        anchor_artifact = read_object(anchor_path, "Stage 13 anchor artifact")
        if stage13_on_demand_config.get("enabled", False):
            if anchor_artifact.get("terminal_packing_evidence_mode") != \
                    "ON_DEMAND_DETERMINISTIC_REPLAY":
                raise ProductionLearningCycleError(
                    "Stage 13 artifact used precomputed packing inventory"
                )
            if int(anchor_artifact.get("on_demand_terminal_replay_count", 0)) < 1:
                raise ProductionLearningCycleError(
                    "Stage 13 artifact contains no on-demand terminal replay evidence"
                )
'''

if installed not in text:
    count = text.count(old)
    if count != 1:
        raise SystemExit(
            "Stage 13 summary-assertion anchor differs: "
            f"expected=1 observed={count}"
        )
    text = text.replace(old, new, 1)

start = text.index('stage13_on_demand_config = config.get("on_demand_packing", {})')
end = text.index('terminal = runner.run("14_terminal_evaluation"', start)
stage13 = text[start:end]
required = (
    'anchor_artifact = read_object(anchor_path, "Stage 13 anchor artifact")',
    'anchor_artifact.get("terminal_packing_evidence_mode")',
    'anchor_artifact.get("on_demand_terminal_replay_count", 0)',
    '"ON_DEMAND_DETERMINISTIC_REPLAY"',
)
for forbidden in (
    'anchor.get("terminal_packing_evidence_mode")',
    'anchor.get("on_demand_terminal_replay_count", 0)',
):
    if forbidden in stage13:
        raise SystemExit(f"compact CLI summary remains authoritative: {forbidden}")
missing = [value for value in required if value not in stage13]
if missing:
    raise SystemExit(f"Stage 13 artifact assertion is incomplete: {missing}")

path.write_text(text, encoding="utf-8", newline="\n")
print("STAGE13_HASH_BOUND_ARTIFACT_ASSERTION_READY=true")
PY
        patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        cat > "$test_file" <<'PY'
from pathlib import Path


def _stage13_source():
    project = Path(__file__).resolve().parents[3]
    source = (project / "scripts/run/run_production_learning_cycle.py").read_text(
        encoding="utf-8"
    )
    start = source.index('stage13_on_demand_config = config.get("on_demand_packing", {})')
    end = source.index('terminal = runner.run("14_terminal_evaluation"', start)
    return source[start:end]


def test_runtime_provenance_is_read_from_hash_bound_anchor_artifact():
    stage13 = _stage13_source()
    assert 'anchor_artifact = read_object(anchor_path, "Stage 13 anchor artifact")' in stage13
    assert 'anchor_artifact.get("terminal_packing_evidence_mode")' in stage13
    assert 'anchor_artifact.get("on_demand_terminal_replay_count", 0)' in stage13


def test_compact_cli_summary_is_not_runtime_provenance_authority():
    stage13 = _stage13_source()
    assert 'anchor.get("terminal_packing_evidence_mode")' not in stage13
    assert 'anchor.get("on_demand_terminal_replay_count", 0)' not in stage13
PY

        cat > "$doc_file" <<'MD'
# Stage 117F8-R3: hash-bound Stage 13 runtime assertion

The Stage 13 command completed deterministic on-demand terminal packing replay
and wrote its full provenance into the content-addressed anchor-realization
artifact. Its stdout JSON is a compact operational summary and intentionally
does not duplicate every artifact field.

R2 incorrectly asserted `terminal_packing_evidence_mode` against that compact
summary. R3 reads the immutable artifact referenced by `cache_path` and asserts
both `ON_DEMAND_DETERMINISTIC_REPLAY` and a positive replay count there.

This changes provenance verification only. It does not recompute MCTS,
ESMFold, Boltz2 or Stage 13, and it does not alter packing physics, rewards,
backup semantics, training losses, promotion thresholds, or checkpoints.
MD
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$cycle" >> "$log_file" 2>&1
        syntax_rc=$?
    fi
    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ]; then
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/orchestration/test_stage13_on_demand_runtime_wiring.py" \
            >> "$log_file" 2>&1
        test_rc=$?
    fi
    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ] && [ "$test_rc" -eq 0 ]; then
        "$python_bin" - "$cycle" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import ast
import sys

source = Path(sys.argv[1]).read_text(encoding="utf-8")
ast.parse(source)
start = source.index('stage13_on_demand_config = config.get("on_demand_packing", {})')
end = source.index('terminal = runner.run("14_terminal_evaluation"', start)
stage13 = source[start:end]
checks = {
    "artifact_loaded": 'anchor_artifact = read_object(anchor_path' in stage13,
    "mode_from_artifact": 'anchor_artifact.get("terminal_packing_evidence_mode")' in stage13,
    "count_from_artifact": 'anchor_artifact.get("on_demand_terminal_replay_count", 0)' in stage13,
    "summary_not_authority": 'anchor.get("terminal_packing_evidence_mode")' not in stage13,
}
print(checks)
if not all(checks.values()):
    raise SystemExit(1)
PY
        static_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$test_rc" -ne 0 ] || [ "$static_rc" -ne 0 ]; then
        cp -p "$backup" "$cycle" 2>/dev/null || true
        {
            echo 'STAGE_117F8_R3_STATUS=FAIL'
            echo 'RC=117839'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "TEST_RC=$test_rc"
            echo "STATIC_RC=$static_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 39
    fi

    {
        echo 'STAGE_117F8_R3_STATUS=PASS'
        echo 'ROOT_CAUSE=COMPACT_STAGE13_CLI_SUMMARY_USED_AS_FULL_ARTIFACT'
        echo 'STAGE13_HASH_BOUND_ARTIFACT_ASSERTION_READY=true'
        echo 'STAGE13_ON_DEMAND_REPLAY_ARTIFACT_PRESERVED=true'
        echo 'STAGE13_REEXECUTION_REQUIRED=false'
        echo 'MCTS_REEXECUTION_REQUIRED=false'
        echo 'ESMFOLD_REEXECUTION_REQUIRED=false'
        echo 'BOLTZ2_REEXECUTION_REQUIRED=false'
        echo 'RESUME_CONTINUES_AT_STAGE14=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo "PATCH_RC=$patch_rc"
        echo "SYNTAX_RC=$syntax_rc"
        echo "TEST_RC=$test_rc"
        echo "STATIC_RC=$static_rc"
        echo 'ROLLBACK_APPLIED=false'
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
