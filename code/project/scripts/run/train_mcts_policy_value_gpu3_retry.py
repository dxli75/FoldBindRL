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
