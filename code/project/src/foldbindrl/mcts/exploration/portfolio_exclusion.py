"""
Cross-generation Portfolio Exclusion（跨代候选组合排除）。

只排除 historical exact candidate identity（历史完全相同候选）。

不会自动排除：
- entire root（整个搜索根节点）
- entire scaffold（整个骨架）
- entire pose（整个姿态）
- same root with a new candidate（同一根节点的新候选）

因此可以让相同 root 在新 Dirichlet noise 下继续探索，
同时避免昂贵 terminal evaluation 重复评估同一 candidate。
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable


def _normalize_identity(value: str) -> str:
    if not isinstance(value, str):
        raise TypeError("candidate identity must be str")

    normalized = value.strip()

    if not normalized:
        raise ValueError("candidate identity must not be empty")

    return normalized


@dataclass(frozen=True, slots=True)
class PortfolioExclusionResult:
    input_count: int
    retained_count: int
    excluded_count: int
    retained_ids: tuple[str, ...]
    excluded_ids: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class CrossGenerationPortfolioExclusion:
    historical_candidate_ids: frozenset[str]

    @classmethod
    def from_candidate_ids(
        cls,
        candidate_ids: Iterable[str],
    ) -> "CrossGenerationPortfolioExclusion":
        return cls(
            historical_candidate_ids=frozenset(
                _normalize_identity(value)
                for value in candidate_ids
            )
        )

    def is_excluded(self, candidate_id: str) -> bool:
        return (
            _normalize_identity(candidate_id)
            in self.historical_candidate_ids
        )

    def filter_candidate_ids(
        self,
        candidate_ids: Iterable[str],
    ) -> PortfolioExclusionResult:
        retained: list[str] = []
        excluded: list[str] = []
        seen_current: set[str] = set()
        input_count = 0

        for raw_value in candidate_ids:
            input_count += 1
            candidate_id = _normalize_identity(raw_value)

            if (
                candidate_id in self.historical_candidate_ids
                or candidate_id in seen_current
            ):
                excluded.append(candidate_id)
                continue

            seen_current.add(candidate_id)
            retained.append(candidate_id)

        return PortfolioExclusionResult(
            input_count=input_count,
            retained_count=len(retained),
            excluded_count=len(excluded),
            retained_ids=tuple(retained),
            excluded_ids=tuple(excluded),
        )


__all__ = [
    "PortfolioExclusionResult",
    "CrossGenerationPortfolioExclusion",
]
