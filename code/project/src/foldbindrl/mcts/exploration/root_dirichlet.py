"""
Root Dirichlet Noise（根节点狄利克雷噪声）。

只用于 MCTS root（蒙特卡洛树搜索根节点）。

公式：
    p' = (1 - epsilon) * p + epsilon * eta

其中 eta 在全部 legal root actions（合法根节点动作）上采样，
而不是只在原先非零 prior 上采样。

这点对 FoldBindRL 很重要，因为当前 replay policy_target
多数只有 1~2 个 non-zero actions。
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass(frozen=True, slots=True)
class RootDirichletConfig:
    """Root Dirichlet Noise 配置。"""

    alpha: float
    epsilon: float
    seed: int

    def __post_init__(self) -> None:
        if not np.isfinite(self.alpha) or self.alpha <= 0:
            raise ValueError("alpha must be finite and > 0")

        if (
            not np.isfinite(self.epsilon)
            or self.epsilon < 0
            or self.epsilon > 1
        ):
            raise ValueError("epsilon must be within [0, 1]")

        if isinstance(self.seed, bool) or not isinstance(self.seed, int):
            raise TypeError("seed must be int and must not be bool")


def mix_root_prior_with_dirichlet(
    prior: np.ndarray,
    legal_mask: np.ndarray,
    *,
    config: RootDirichletConfig,
) -> np.ndarray:
    """
    将 root prior 与 Dirichlet noise 混合。

    prior 与 legal_mask 可使用 FoldBindRL 的 [L,20] shape。
    返回 shape 不变。

    illegal actions 始终保持 0。
    """

    prior_array = np.asarray(prior, dtype=np.float64)
    mask_array = np.asarray(legal_mask, dtype=bool)

    if prior_array.shape != mask_array.shape:
        raise ValueError("prior and legal_mask must have the same shape")

    if prior_array.size == 0:
        raise ValueError("prior must not be empty")

    if not np.all(np.isfinite(prior_array)):
        raise ValueError("prior must contain finite values")

    if np.any(prior_array < 0):
        raise ValueError("prior probabilities must be non-negative")

    legal_count = int(np.count_nonzero(mask_array))

    if legal_count < 1:
        raise ValueError("legal_mask must contain a legal action")

    base = np.where(mask_array, prior_array, 0.0)
    base_sum = float(base.sum())

    if base_sum <= 0:
        base = np.zeros_like(prior_array, dtype=np.float64)
        base[mask_array] = 1.0 / legal_count
    else:
        base = base / base_sum

    rng = np.random.default_rng(config.seed)

    sampled = rng.dirichlet(
        np.full(legal_count, config.alpha, dtype=np.float64)
    )

    noise = np.zeros_like(base, dtype=np.float64)
    noise[mask_array] = sampled

    mixed = (
        (1.0 - config.epsilon) * base
        + config.epsilon * noise
    )

    mixed = np.where(mask_array, mixed, 0.0)
    mixed = mixed / float(mixed.sum())

    return mixed


__all__ = [
    "RootDirichletConfig",
    "mix_root_prior_with_dirichlet",
]
