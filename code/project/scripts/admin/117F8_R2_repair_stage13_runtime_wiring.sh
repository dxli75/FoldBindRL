#!/usr/bin/env bash
# FoldBindRL_next Stage 117F8-R2
# Repair the Stage 13 learning-cycle command so on-demand terminal packing replay is actually used.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local log_file="$log_root/117F8_R2_repair_stage13_runtime_wiring.log"
    local summary="$log_root/117F8_R2_SUMMARY.txt"
    local report="$log_root/foldbindrl_stage117f8_r2_$(date -u +%Y%m%d_%H%M%S)_$$"
    local backup="$report/run_production_learning_cycle.py.before_stage117f8_r2"
    local anchor_backup="$report/cache_mcts_portfolio_anchor_realization.py.before_stage117f8_r2"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local test_file="$project/tests/unit/orchestration/test_stage13_on_demand_runtime_wiring.py"
    local doc_file="$project/docs/architecture/stage117f8_r2_stage13_runtime_wiring.md"
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 static_rc=0

    mkdir -p "$log_root" "$report" "$(dirname "$test_file")" "$(dirname "$doc_file")"
    : > "$log_file"

    if [ ! -f "$cycle" ] || [ ! -f "$anchor_cli" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F8_R2_STATUS=FAIL'
            echo 'RC=117821'
            echo 'REASON=REQUIRED_RUNTIME_FILE_OR_PYTHON_MISSING'
            echo "CYCLE=$cycle"
            echo "ANCHOR_CLI=$anchor_cli"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 21
    fi

    cp -p "$cycle" "$backup" || patch_rc=1
    cp -p "$anchor_cli" "$anchor_backup" || patch_rc=1

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" - "$cycle" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1]).resolve()
text = path.read_text(encoding="utf-8")

stage_start_token = '        anchor = runner.run("13_anchor_realization", _command('
stage_end_token = '        anchor_path = require_path(anchor["cache_path"], "anchor realization")'
start = text.find(stage_start_token)
end = text.find(stage_end_token, start)
if start < 0 or end < 0:
    raise SystemExit("Stage 13 command boundary is absent")

stage_block = text[start:end]
args_marker = 'stage13_on_demand_arguments = []'
runtime_flag = '"--on-demand-packing"'

if args_marker not in text[max(0, start - 3500):end]:
    setup = '''        # Stage 117F8-R2: Stage 13 must replay the same sequence-conditioned
        # BBDep packing evidence that admitted the MCTS terminal mutation path.
        stage13_on_demand_config = config.get("on_demand_packing", {})
        stage13_on_demand_arguments = []
        if stage13_on_demand_config.get("enabled", False):
            required_stage13_keys = (
                "rotamer_index_artifact", "geometry_audit", "receptor",
                "candidate_limit", "cumulative_probability",
            )
            missing_stage13_keys = [
                key for key in required_stage13_keys
                if key not in stage13_on_demand_config
            ]
            if missing_stage13_keys:
                raise ProductionLearningCycleError(
                    "Stage 13 on-demand packing configuration is incomplete: "
                    f"{missing_stage13_keys}"
                )
            stage13_on_demand_arguments = [
                "--on-demand-packing",
                "--context-artifact", paths["context"],
                "--field-artifact", paths["field"],
                "--rotamer-index-artifact", require_path(
                    stage13_on_demand_config["rotamer_index_artifact"],
                    "Stage 13 rotamer index artifact",
                ),
                "--geometry-audit", require_path(
                    stage13_on_demand_config["geometry_audit"],
                    "Stage 13 sidechain geometry audit",
                ),
                "--scaffold-root", paths["scaffold_root"],
                "--receptor", require_path(
                    stage13_on_demand_config["receptor"],
                    "Stage 13 normalized receptor",
                ),
                "--on-demand-candidate-limit",
                stage13_on_demand_config["candidate_limit"],
                "--on-demand-cumulative-probability",
                stage13_on_demand_config["cumulative_probability"],
            ]

'''
    text = text[:start] + setup + text[start:]
    start = text.find(stage_start_token)
    end = text.find(stage_end_token, start)
    stage_block = text[start:end]

if runtime_flag not in stage_block:
    old = '''            "--simultaneous-packing-artifact", paths["simultaneous_packing"],
            "--expected-candidate-count", validity_pass, "--write",
'''
    new = '''            "--simultaneous-packing-artifact", paths["simultaneous_packing"],
            *stage13_on_demand_arguments,
            "--expected-candidate-count", validity_pass, "--write",
'''
    if stage_block.count(old) != 1:
        raise SystemExit(
            "Stage 13 command patch anchor differs: "
            f"observed={stage_block.count(old)}"
        )
    stage_block = stage_block.replace(old, new, 1)
    text = text[:start] + stage_block + text[end:]

guard_marker = 'Stage 13 silently used precomputed packing inventory'
if guard_marker not in text:
    old = stage_end_token + '\n'
    new = stage_end_token + '''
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
    if text.count(old) != 1:
        raise SystemExit(
            "Stage 13 result-guard anchor differs: "
            f"observed={text.count(old)}"
        )
    text = text.replace(old, new, 1)

# This verifies the Stage 13 slice specifically. A token elsewhere (Stage 03)
# must never satisfy the installation test again.
start = text.find('        stage13_on_demand_config = config.get("on_demand_packing", {})')
end = text.find('        terminal = runner.run("14_terminal_evaluation"', start)
stage13_slice = text[start:end]
required = (
    'stage13_on_demand_arguments', '"--on-demand-packing"',
    '"--context-artifact"', '"--rotamer-index-artifact"',
    '"--geometry-audit"', '"--receptor"',
    'ON_DEMAND_DETERMINISTIC_REPLAY',
    'on_demand_terminal_replay_count',
)
missing = [token for token in required if token not in stage13_slice]
if missing:
    raise SystemExit(f"Stage 13 runtime wiring remains incomplete: {missing}")

path.write_text(text, encoding="utf-8", newline="\n")
print("STAGE13_ON_DEMAND_COMMAND_ARGUMENTS_READY=true")
print("STAGE13_RUNTIME_MODE_ASSERTION_READY=true")
PY
        patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" - "$anchor_cli" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1]).resolve()
text = path.read_text(encoding="utf-8")
marker = '"on_demand_terminal_replay_count": ('
if marker not in text:
    old = '''            "terminal_packing_evidence_mode": (
                "ON_DEMAND_DETERMINISTIC_REPLAY"
                if replayer is not None else "PRECOMPUTED_INVENTORY"
            ),
            "anchor_realization_status": "COMPLETE",
'''
    new = '''            "terminal_packing_evidence_mode": (
                "ON_DEMAND_DETERMINISTIC_REPLAY"
                if replayer is not None else "PRECOMPUTED_INVENTORY"
            ),
            "on_demand_terminal_replay_count": (
                len(results) if replayer is not None else 0
            ),
            "anchor_realization_status": "COMPLETE",
'''
    if text.count(old) != 1:
        raise SystemExit(
            "Stage 13 replay-count document anchor differs: "
            f"observed={text.count(old)}"
        )
    text = text.replace(old, new, 1)
path.write_text(text, encoding="utf-8", newline="\n")
print("STAGE13_POSITIVE_REPLAY_COUNT_FIELD_READY=true")
PY
        patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        cat > "$test_file" <<'PY'
from pathlib import Path


def test_stage13_has_its_own_on_demand_runtime_arguments_and_guard():
    project = Path(__file__).resolve().parents[3]
    source = (project / "scripts/run/run_production_learning_cycle.py").read_text(
        encoding="utf-8"
    )
    start = source.index('stage13_on_demand_config = config.get("on_demand_packing", {})')
    end = source.index('terminal = runner.run("14_terminal_evaluation"', start)
    stage13 = source[start:end]
    required = (
        "stage13_on_demand_arguments",
        '"--on-demand-packing"',
        '"--context-artifact"',
        '"--field-artifact"',
        '"--rotamer-index-artifact"',
        '"--geometry-audit"',
        '"--scaffold-root"',
        '"--receptor"',
        "ON_DEMAND_DETERMINISTIC_REPLAY",
        "on_demand_terminal_replay_count",
    )
    assert all(token in stage13 for token in required)


def test_stage13_does_not_use_a_global_token_as_its_idempotency_proof():
    project = Path(__file__).resolve().parents[3]
    source = (project / "scripts/run/run_production_learning_cycle.py").read_text(
        encoding="utf-8"
    )
    assert source.count("stage13_on_demand_arguments = []") == 1
PY

        cat > "$doc_file" <<'MD'
# Stage 117F8-R2 Stage 13 runtime wiring

Stage 117F8 installed the deterministic terminal packing replayer, but its
idempotency marker was not Stage-13-specific. The marker also occurred in the
Stage 03 on-demand search command, so the installer could skip the Stage 13
command patch even though the latter still used precomputed packing inventory.

R2 constructs a dedicated `stage13_on_demand_arguments` list from the frozen
cycle configuration and passes the real context, interaction field, BBDep
index, side-chain geometry audit, scaffold root and receptor to the Stage 13
CLI. The cycle now also rejects a PASS result unless the artifact explicitly
reports `ON_DEMAND_DETERMINISTIC_REPLAY` and a positive replay count.

This repair changes orchestration only. It does not change MCTS actions,
physical thresholds, terminal reward, exactly-once backup, training loss,
promotion thresholds, or the active checkpoint. A failed cycle resumes at
Stage 13; Stages 03 and 06-12 remain content-addressed PASS results.
MD
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$cycle" "$anchor_cli" >> "$log_file" 2>&1
        syntax_rc=$?
    fi
    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ]; then
        PYTHONPATH="$project/src" "$python_bin" - "$cycle" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import ast
import sys

source = Path(sys.argv[1]).read_text(encoding="utf-8")
ast.parse(source)
start = source.index('stage13_on_demand_config = config.get("on_demand_packing", {})')
end = source.index('terminal = runner.run("14_terminal_evaluation"', start)
stage13 = source[start:end]
assert '"--on-demand-packing"' in stage13
assert '*stage13_on_demand_arguments' in stage13
assert 'ON_DEMAND_DETERMINISTIC_REPLAY' in stage13
print("STAGE13_AST_AND_SLICE_AUDIT=PASS")
PY
        import_rc=$?
    fi
    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ] && [ "$import_rc" -eq 0 ]; then
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/mcts/test_on_demand_terminal_replay.py" \
            >> "$log_file" 2>&1
        test_rc=$?
    fi
    if [ "$patch_rc" -eq 0 ] && [ "$syntax_rc" -eq 0 ] \
            && [ "$import_rc" -eq 0 ] && [ "$test_rc" -eq 0 ]; then
        "$python_bin" - "$cycle" "$anchor_cli" >> "$log_file" 2>&1 <<'PY'
from pathlib import Path
import sys

cycle = Path(sys.argv[1]).read_text(encoding="utf-8")
cli = Path(sys.argv[2]).read_text(encoding="utf-8")
start = cycle.index('stage13_on_demand_config = config.get("on_demand_packing", {})')
end = cycle.index('terminal = runner.run("14_terminal_evaluation"', start)
stage13 = cycle[start:end]
checks = {
    "stage13_dedicated_arguments": "stage13_on_demand_arguments" in stage13,
    "stage13_runtime_flag": '"--on-demand-packing"' in stage13,
    "stage13_runtime_mode_guard": "ON_DEMAND_DETERMINISTIC_REPLAY" in stage13,
    "stage13_positive_replay_guard": "on_demand_terminal_replay_count" in stage13,
    "anchor_cli_runtime_flag": 'parser.add_argument("--on-demand-packing"' in cli,
    "anchor_cli_replayer": "OnDemandTerminalPackingReplayer" in cli,
}
print(checks)
if not all(checks.values()):
    raise SystemExit(1)
PY
        static_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ] \
            || [ "$static_rc" -ne 0 ]; then
        cp -p "$backup" "$cycle" 2>/dev/null || true
        cp -p "$anchor_backup" "$anchor_cli" 2>/dev/null || true
        {
            echo 'STAGE_117F8_R2_STATUS=FAIL'
            echo 'RC=117829'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "STATIC_RC=$static_rc"
            echo 'ROLLBACK_APPLIED=true'
            echo "BACKUP=$backup"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 29
    fi

    {
        echo 'STAGE_117F8_R2_STATUS=PASS'
        echo 'ROOT_CAUSE=AMBIGUOUS_STAGE03_TOKEN_FALSELY_SATISFIED_STAGE13_IDEMPOTENCY'
        echo 'STAGE13_ON_DEMAND_COMMAND_ARGUMENTS_READY=true'
        echo 'STAGE13_RUNTIME_MODE_ASSERTION_READY=true'
        echo 'STAGE13_POSITIVE_REPLAY_COUNT_ASSERTION_READY=true'
        echo 'LEGACY_PRECOMPUTED_PATH_PRESERVED_FOR_NON_ON_DEMAND_CONFIG=true'
        echo 'FAILED_CYCLE_RESUME_FROM_STAGE13_READY=true'
        echo 'STAGE03_REEXECUTION_REQUIRED=false'
        echo 'ESMFOLD_REEXECUTION_REQUIRED=false'
        echo 'BOLTZ2_REEXECUTION_REQUIRED=false'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo "PATCH_RC=$patch_rc"
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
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
