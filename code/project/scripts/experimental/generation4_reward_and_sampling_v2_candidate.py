"""Unbound Generation4 reward and replay-sampling v2 candidate."""

from __future__ import annotations

from collections import Counter


CONTRACT = "generation4-reward-and-sequence-balanced-sampling-v2-candidate"
LOCAL_SHAPING_LAMBDA = 0.02


def shaped_terminal_reward(*, strict_reward: float, anchor_tier: str,
                           expected_binder_position_engagement_fraction: float) -> float:
    strict = min(1.0, max(0.0, float(strict_reward)))
    engagement = min(1.0, max(0.0, float(expected_binder_position_engagement_fraction)))
    if anchor_tier != "LOCAL_COMPATIBLE":
        return strict
    return strict + LOCAL_SHAPING_LAMBDA * engagement * (1.0 - strict)


def sequence_balanced_weights(sequences: list[str]) -> list[float]:
    if not sequences or any(not str(x) for x in sequences):
        raise ValueError("non-empty sequences are required")
    counts = Counter(map(str, sequences))
    group_weight = 1.0 / len(counts)
    return [group_weight / counts[str(sequence)] for sequence in sequences]
