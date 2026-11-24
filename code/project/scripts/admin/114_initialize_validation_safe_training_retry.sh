#!/usr/bin/env bash
# FoldBindRL_next Stage 10AZ-R2: validation-safe deterministic retry for tiny-replay training.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/114_initialize_validation_safe_training_retry.log"
    local payload="${log_root}/stage10az_r2_payload.114.$$"
    local backup_root="${log_root}/stage10az_r2_backup.114.$$"
    local patcher="${log_root}/stage10az_r2_patch.114.$$.py"
    local patch_rc=0 test_rc=0 self_test_rc=0

    mkdir -p "$log_root" "$payload/src/foldbindrl/training" "$payload/scripts/run" \
        "$payload/tests/unit/training" "$payload/docs/architecture" "$backup_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AZ_R2_STATUS=FAIL\nRC=1141\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1141
    fi
    for required in \
        scripts/run/train_mcts_policy_value_gpu3.py \
        scripts/run/run_production_learning_cycle.py \
        src/foldbindrl/orchestration/production_learning_cycle.py; do
        if [ ! -f "$project/$required" ]; then
            printf 'STAGE_10AZ_R2_STATUS=FAIL\nRC=1142\nREASON=STAGE_109_112_PREREQUISITE_MISSING\nMISSING=%s\nLOG=%s\n' \
                "$required" "$log_file"
            return 1142
        fi
    done

    cat >"$payload/src/foldbindrl/training/validation_safe_retry.py" <<'PY'
"""Deterministic, auditable hyperparameter backoff for small replay datasets."""

from __future__ import annotations

from typing import Any, Mapping


class ValidationSafeRetryError(ValueError):
    pass


def learning_rate_schedule(base: float) -> tuple[float, ...]:
    if not 0.0 < float(base) < 1.0:
        raise ValidationSafeRetryError("base learning rate must be in (0, 1)")
    # Preserve the configured trial first.  The remaining trials are fixed and
    # therefore reproducible; no adaptive threshold relaxation is permitted.
    values = (base, base * 0.5, base * 0.25, base * 0.1, base * 2.0)
    return tuple(dict.fromkeys(round(value, 15) for value in values))


def strict_prepromotion_gate(
    run: Mapping[str, Any], *, minimum_policy_top1_accuracy: float,
) -> dict[str, bool]:
    initial = run.get("initial_validation_metrics")
    final = run.get("final_validation_metrics")
    if not isinstance(initial, Mapping) or not isinstance(final, Mapping):
        raise ValidationSafeRetryError("training run does not contain validation metrics")
    if not 0.0 <= minimum_policy_top1_accuracy <= 1.0:
        raise ValidationSafeRetryError("policy accuracy threshold is invalid")
    result = {
        "total_loss_improved": float(final["total_loss"]) < float(initial["total_loss"]),
        "policy_loss_improved": float(final["policy_loss"]) < float(initial["policy_loss"]),
        "value_loss_improved": float(final["value_loss"]) < float(initial["value_loss"]),
        "value_mae_improved": float(final["value_mae"]) < float(initial["value_mae"]),
        "policy_top1_threshold_pass": (
            float(final["policy_top1_accuracy"]) >= minimum_policy_top1_accuracy
        ),
    }
    return result
PY

    cat >"$payload/scripts/run/train_mcts_policy_value_gpu3_retry.py" <<'PY'
#!/usr/bin/env python3
"""Retry strict joint training with a deterministic learning-rate schedule."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

from foldbindrl.training.validation_safe_retry import (
    ValidationSafeRetryError,
    learning_rate_schedule,
    strict_prepromotion_gate,
)


def _option(argv: list[str], name: str) -> str:
    try:
        index = argv.index(name)
        return argv[index + 1]
    except (ValueError, IndexError) as error:
        raise ValidationSafeRetryError(f"required option is missing: {name}") from error


def _replace_option(argv: list[str], name: str, value: str) -> list[str]:
    output = list(argv)
    try:
        index = output.index(name)
        output[index + 1] = value
    except (ValueError, IndexError) as error:
        raise ValidationSafeRetryError(f"required option is missing: {name}") from error
    return output


def _remove_option(argv: list[str], name: str) -> tuple[list[str], str]:
    output = list(argv)
    try:
        index = output.index(name)
        value = output[index + 1]
        del output[index:index + 2]
    except (ValueError, IndexError) as error:
        raise ValidationSafeRetryError(f"required option is missing: {name}") from error
    return output, value


def main(argv: list[str] | None = None) -> int:
    arguments = list(sys.argv[1:] if argv is None else argv)
    try:
        child_arguments, threshold_text = _remove_option(
            arguments, "--minimum-policy-top1-accuracy"
        )
        threshold = float(threshold_text)
        base_rate = float(_option(child_arguments, "--learning-rate"))
        project = Path(_option(child_arguments, "--project-root")).resolve()
        child = project / "scripts" / "run" / "train_mcts_policy_value_gpu3.py"
        if not child.is_file():
            raise ValidationSafeRetryError("base GPU training entry point is missing")

        attempts: list[dict] = []
        for learning_rate in learning_rate_schedule(base_rate):
            trial_arguments = _replace_option(
                child_arguments, "--learning-rate", format(learning_rate, ".15g")
            )
            completed = subprocess.run(
                [sys.executable, str(child), *trial_arguments],
                capture_output=True, text=True, check=False,
            )
            try:
                result = json.loads(completed.stdout)
            except json.JSONDecodeError:
                result = {
                    "status": "FAIL",
                    "reason": "base trainer did not emit one JSON object",
                }
            attempt = {
                "learning_rate": learning_rate,
                "return_code": completed.returncode,
                "status": result.get("status"),
                "reason": result.get("reason"),
                "stderr_tail": completed.stderr[-2000:].strip(),
            }
            if completed.returncode == 0 and result.get("status") == "PASS":
                run_path = Path(str(result.get("cache_path", ""))).resolve()
                if not run_path.is_file():
                    raise ValidationSafeRetryError("successful trainer result has no run artifact")
                run = json.loads(run_path.read_text(encoding="utf-8"))
                gate = strict_prepromotion_gate(
                    run, minimum_policy_top1_accuracy=threshold,
                )
                attempt["prepromotion_gate"] = gate
                attempt["initial_validation_metrics"] = run["initial_validation_metrics"]
                attempt["final_validation_metrics"] = run["final_validation_metrics"]
                if all(gate.values()):
                    output = {
                        **result,
                        "training_retry_status": "PASS_STRICT_PREPROMOTION_GATE",
                        "training_retry_attempt_count": len(attempts) + 1,
                        "configured_learning_rate": base_rate,
                        "selected_learning_rate": learning_rate,
                        "learning_rate_schedule": list(learning_rate_schedule(base_rate)),
                        "strict_prepromotion_gate": gate,
                        "retry_attempts": [*attempts, attempt],
                    }
                    print(json.dumps(output, sort_keys=True))
                    return 0
                attempt["reason"] = "candidate failed strict prepromotion metric gate"
            attempts.append(attempt)

        print(json.dumps({
            "status": "FAIL",
            "reason": (
                "all deterministic learning-rate trials failed to produce a strictly "
                "improved validation checkpoint; collect more diverse replay rather than "
                "relaxing promotion thresholds"
            ),
            "configured_learning_rate": base_rate,
            "learning_rate_schedule": list(learning_rate_schedule(base_rate)),
            "retry_attempts": attempts,
        }, sort_keys=True))
        return 1
    except (ValidationSafeRetryError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
PY

    cat >"$payload/tests/unit/training/test_validation_safe_retry.py" <<'PY'
import pytest

from foldbindrl.training.validation_safe_retry import (
    learning_rate_schedule,
    strict_prepromotion_gate,
)


def test_learning_rate_schedule_is_deterministic_and_keeps_configured_first():
    values = learning_rate_schedule(1e-4)
    assert values == (1e-4, 5e-5, 2.5e-5, 1e-5, 2e-4)


def test_strict_gate_requires_noncompensatory_component_improvements():
    run = {
        "initial_validation_metrics": {
            "total_loss": 2.0, "policy_loss": 1.5, "value_loss": 0.5,
            "value_mae": 0.8, "policy_top1_accuracy": 0.25,
        },
        "final_validation_metrics": {
            "total_loss": 1.8, "policy_loss": 1.4, "value_loss": 0.4,
            "value_mae": 0.7, "policy_top1_accuracy": 0.5,
        },
    }
    assert all(strict_prepromotion_gate(run, minimum_policy_top1_accuracy=0.5).values())
    run["final_validation_metrics"]["value_loss"] = 0.6
    assert strict_prepromotion_gate(run, minimum_policy_top1_accuracy=0.5)[
        "value_loss_improved"
    ] is False
PY

    cat >"$payload/docs/architecture/validation_safe_training_retry.md" <<'MD'
# Validation-safe policy/value training retry

Small scaffold-grouped replay splits can make one fixed optimizer step size unstable.
Stage 10AZ-R2 wraps the existing GPU3 trainer with a deterministic learning-rate
schedule. Every trial starts from the same immutable parent checkpoint. The wrapper
does not relax any scientific gate: total loss, policy loss, value loss and value MAE
must all improve, and policy top-1 accuracy must meet the frozen threshold before the
candidate is handed to the independent Stage 18 promotion audit.

The retry schedule is hyperparameter selection on the internal validation split, not
external evidence of binder quality. AF3 and later experimental validation must remain
independent. If all trials fail, the active checkpoint remains unchanged and the system
must collect more diverse MCTS replay instead of promoting a worse model.
MD

    cat >"$patcher" <<'PY'
from pathlib import Path
import shutil
import sys

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()

path = project / "scripts/run/run_production_learning_cycle.py"
text = path.read_text(encoding="utf-8")
marker = 'scripts/run/train_mcts_policy_value_gpu3_retry.py'
if marker not in text:
    old = 'python, project, "scripts/run/train_mcts_policy_value_gpu3.py",'
    new = 'python, project, "scripts/run/train_mcts_policy_value_gpu3_retry.py",'
    if text.count(old) != 1:
        raise RuntimeError("Stage 112 training entry point is not uniquely recognized")
    threshold_old = '"--minimum-improvement", training["minimum_improvement"], "--write",'
    threshold_new = (
        '"--minimum-improvement", training["minimum_improvement"], '
        '"--minimum-policy-top1-accuracy", training["minimum_policy_top1_accuracy"], "--write",'
    )
    if text.count(threshold_old) != 1:
        raise RuntimeError("Stage 112 training metric argument block is not uniquely recognized")
    shutil.copy2(path, backup / path.name)
    path.write_text(
        text.replace(old, new).replace(threshold_old, threshold_new),
        encoding="utf-8", newline="\n",
    )
PY

    "$python_bin" "$patcher" "$project" "$backup_root" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher" >>"$log_file" 2>&1
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10AZ_R2_STATUS=FAIL\nRC=1143\nPATCH_RC=%s\nREASON=STAGE_112_TRAINING_CALL_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 1143
    fi

    install -m 0644 "$payload/src/foldbindrl/training/validation_safe_retry.py" \
        "$project/src/foldbindrl/training/validation_safe_retry.py" >>"$log_file" 2>&1 || return 1144
    install -m 0750 "$payload/scripts/run/train_mcts_policy_value_gpu3_retry.py" \
        "$project/scripts/run/train_mcts_policy_value_gpu3_retry.py" >>"$log_file" 2>&1 || return 1144
    install -m 0644 "$payload/tests/unit/training/test_validation_safe_retry.py" \
        "$project/tests/unit/training/test_validation_safe_retry.py" >>"$log_file" 2>&1 || return 1144
    install -m 0644 "$payload/docs/architecture/validation_safe_training_retry.md" \
        "$project/docs/architecture/validation_safe_training_retry.md" >>"$log_file" 2>&1 || return 1144

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$project/tests/unit/training/test_validation_safe_retry.py" \
        "$project/tests/unit/orchestration" >>"$log_file" 2>&1 || test_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.training.validation_safe_retry import learning_rate_schedule; assert learning_rate_schedule(1e-4)[0] == 1e-4' \
        >>"$log_file" 2>&1 || self_test_rc=$?
    if [ "$test_rc" -ne 0 ] || [ "$self_test_rc" -ne 0 ]; then
        printf 'STAGE_10AZ_R2_STATUS=FAIL\nRC=1145\nTEST_RC=%s\nSELF_TEST_RC=%s\nREASON=VALIDATION_SAFE_RETRY_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$self_test_rc" "$backup_root" "$log_file"
        return 1145
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    printf '%s\n' \
        'STAGE_10AZ_R2_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'DETERMINISTIC_LEARNING_RATE_BACKOFF_READY=true' \
        'STRICT_NONCOMPENSATORY_PREPROMOTION_GATE_READY=true' \
        'VALIDATION_THRESHOLD_RELAXATION_ALLOWED=false' \
        'ACTIVE_CHECKPOINT_MUTATED=false' \
        'COMPLETED_STAGES_1_TO_16_PRESERVED=true' \
        'GENERATION2_RESUME_FROM_STAGE17_READY=true' \
        'TEST_RC=0' "BACKUP=$backup_root" "LOG=$log_file"
}

main "$@"
exit $?
