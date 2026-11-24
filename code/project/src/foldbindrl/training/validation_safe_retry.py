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
