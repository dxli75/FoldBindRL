"""Offline-only Generation4 reward calibration candidate.

This module is deliberately not imported by any production Wave runner.
"""

from __future__ import annotations

import math


CONTRACT = "generation4-strict-reward-calibration-v2-candidate"


def strict_linear_value(terminal_reward: float) -> float:
    reward = min(1.0, max(0.0, float(terminal_reward)))
    return 2.0 * reward - 1.0


def strict_sqrt_value_candidate(terminal_reward: float) -> float:
    """Monotone calibration that preserves reward ordering and endpoints."""
    reward = min(1.0, max(0.0, float(terminal_reward)))
    return 2.0 * math.sqrt(reward) - 1.0


def anchor_progress_candidate(
    *,
    exact_realization_fraction: float,
    expected_position_engagement_fraction: float,
) -> float:
    """Diagnostic signal only; it must not replace the strict anchor objective.

    Exact anchor realization remains authoritative. Position engagement is a
    bounded secondary diagnostic for future calibration studies.
    """
    exact = min(1.0, max(0.0, float(exact_realization_fraction)))
    engaged = min(1.0, max(0.0, float(expected_position_engagement_fraction)))
    return exact + (1.0 - exact) * 0.1 * engaged
