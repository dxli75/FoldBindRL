"""
FoldBindRL分层终端评价数据契约。

TerminalEvaluation保存一个terminal candidate的完整评价结果。

固定非补偿式门控顺序：

    legality
    → sequence
    → monomer
    → complex
    → target_patch
    → physics

任何前置层FAIL时，后续层必须NOT_RUN。

这可以防止：

    一个严重单体失败
    被后面的界面分数补偿

或：

    一个严重complex clash
    被某个高interaction score抵消。

TerminalEvaluation只记录结果。

真正的exactly-one native backup由后续terminal manager
和MCTS backup ledger实现。
"""

from __future__ import annotations

import hashlib
import math
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from .contract_version import SCHEMA_VERSION
from .enums import (
    GateStatus,
    TerminalStage,
)
from .identifiers import (
    CandidateId,
    ContextId,
    require_identifier,
)
from .interaction_anchor import (
    CANONICAL_AMINO_ACIDS,
)


_CANONICAL_AMINO_ACID_SET = frozenset(
    CANONICAL_AMINO_ACIDS
)

_REQUIRED_STAGE_ORDER = (
    TerminalStage.LEGALITY,
    TerminalStage.SEQUENCE,
    TerminalStage.MONOMER,
    TerminalStage.COMPLEX,
    TerminalStage.TARGET_PATCH,
    TerminalStage.PHYSICS,
)


def _require_mapping(
    value: Any,
    *,
    field_name: str,
) -> Mapping[str, Any]:
    """要求输入为Mapping。"""

    if not isinstance(value, Mapping):
        raise TypeError(
            f"{field_name} must be a mapping"
        )

    return value


def _reject_unknown_keys(
    data: Mapping[str, Any],
    *,
    allowed_keys: set[str],
    object_name: str,
) -> None:
    """拒绝未知字段。"""

    unknown = [
        key
        for key in data
        if key not in allowed_keys
    ]

    if unknown:
        raise ValueError(
            f"{object_name} contains unknown keys: "
            f"{unknown!r}"
        )


def _require_keys(
    data: Mapping[str, Any],
    *,
    required_keys: set[str],
    object_name: str,
) -> None:
    """检查必需字段。"""

    missing = [
        key
        for key in required_keys
        if key not in data
    ]

    if missing:
        raise ValueError(
            f"{object_name} is missing required keys: "
            f"{missing!r}"
        )


def _normalize_sequence(
    value: str,
) -> str:
    """规范化terminal candidate序列。"""

    if not isinstance(value, str):
        raise TypeError(
            "sequence must be str"
        )

    sequence = value.strip().upper()

    if not sequence:
        raise ValueError(
            "sequence must not be empty"
        )

    invalid = sorted(
        set(sequence)
        - _CANONICAL_AMINO_ACID_SET
    )

    if invalid:
        raise ValueError(
            "sequence contains non-canonical "
            f"amino acids: {invalid!r}"
        )

    return sequence


def _require_finite_real(
    value: Any,
    *,
    field_name: str,
) -> float:
    """要求有限实数。"""

    if isinstance(value, bool) or not isinstance(
        value,
        (int, float),
    ):
        raise TypeError(
            f"{field_name} must be int or float "
            "and must not be bool"
        )

    normalized = float(value)

    if not math.isfinite(normalized):
        raise ValueError(
            f"{field_name} must be finite"
        )

    return normalized


def _coerce_gate_status(
    value: GateStatus | str,
) -> GateStatus:
    """转换GateStatus。"""

    if isinstance(
        value,
        GateStatus,
    ):
        return value

    if isinstance(value, str):
        try:
            return GateStatus(
                value.strip()
            )
        except ValueError as exc:
            raise ValueError(
                f"unsupported gate status: {value!r}"
            ) from exc

    raise TypeError(
        "status must be GateStatus or str"
    )


def _coerce_terminal_stage(
    value: TerminalStage | str,
) -> TerminalStage:
    """转换TerminalStage。"""

    if isinstance(
        value,
        TerminalStage,
    ):
        return value

    if isinstance(value, str):
        try:
            return TerminalStage(
                value.strip()
            )
        except ValueError as exc:
            raise ValueError(
                f"unsupported terminal stage: {value!r}"
            ) from exc

    raise TypeError(
        "stage must be TerminalStage or str"
    )


def _normalize_metric_value(
    value: Any,
    *,
    metric_name: str,
) -> bool | int | float | str | None:
    """
    指标值只允许JSON标量。

    float必须为有限数。
    """

    if value is None:
        return None

    if isinstance(value, bool):
        return value

    if isinstance(value, int):
        return value

    if isinstance(value, float):
        if not math.isfinite(value):
            raise ValueError(
                f"metric {metric_name!r} must be finite"
            )

        return value

    if isinstance(value, str):
        return value

    raise TypeError(
        "metric values must be JSON scalars; "
        f"metric={metric_name!r}"
    )


@dataclass(
    frozen=True,
    slots=True,
    order=True,
)
class MetricEntry:
    """
    一个终端评价指标。

    使用显式不可变对象，而不是在frozen dataclass内部直接保存可变dict。
    """

    name: str
    value: bool | int | float | str | None

    def __post_init__(self) -> None:
        """校验指标名称和值。"""

        name = require_identifier(
            self.name,
            field_name="metric_name",
        )

        value = _normalize_metric_value(
            self.value,
            metric_name=name,
        )

        object.__setattr__(
            self,
            "name",
            name,
        )

        object.__setattr__(
            self,
            "value",
            value,
        )


def _normalize_metrics(
    value: (
        Mapping[str, Any]
        | Sequence[MetricEntry]
    ),
) -> tuple[MetricEntry, ...]:
    """
    将metrics规范化为按名称排序的不可变MetricEntry tuple。
    """

    entries: list[MetricEntry] = []

    if isinstance(value, Mapping):
        for name, metric_value in value.items():
            entries.append(
                MetricEntry(
                    name=name,
                    value=metric_value,
                )
            )

    elif (
        not isinstance(value, (str, bytes))
        and isinstance(value, Sequence)
    ):
        for index, item in enumerate(value):
            if not isinstance(
                item,
                MetricEntry,
            ):
                raise TypeError(
                    f"metrics[{index}] must be MetricEntry"
                )

            entries.append(item)

    else:
        raise TypeError(
            "metrics must be a mapping "
            "or sequence of MetricEntry"
        )

    seen: set[str] = set()

    for entry in entries:
        if entry.name in seen:
            raise ValueError(
                "duplicate metric name: "
                f"{entry.name!r}"
            )

        seen.add(entry.name)

    return tuple(
        sorted(
            entries,
            key=lambda entry: entry.name,
        )
    )


@dataclass(frozen=True, slots=True)
class StageEvaluation:
    """
    一个hierarchical terminal gate的评价结果。

    stage
        当前评价阶段。

    status
        PASS / FAIL / NOT_RUN。

    evaluator_version
        该stage evaluator的冻结版本。

    metrics
        当前阶段产生的指标。

    failure_reason
        只有FAIL时允许存在。
    """

    stage: TerminalStage
    status: GateStatus
    evaluator_version: str
    metrics: tuple[MetricEntry, ...]
    failure_reason: str | None = None

    def __post_init__(self) -> None:
        """执行stage result一致性检查。"""

        stage = _coerce_terminal_stage(
            self.stage
        )

        if stage is TerminalStage.FULL_PASS:
            raise ValueError(
                "FULL_PASS is a terminal summary state, "
                "not an evaluator stage"
            )

        status = _coerce_gate_status(
            self.status
        )

        evaluator_version = require_identifier(
            self.evaluator_version,
            field_name="evaluator_version",
        )

        metrics = _normalize_metrics(
            self.metrics
        )

        failure_reason = self.failure_reason

        if failure_reason is not None:
            if not isinstance(
                failure_reason,
                str,
            ):
                raise TypeError(
                    "failure_reason must be str or None"
                )

            failure_reason = (
                failure_reason.strip()
            )

            if not failure_reason:
                failure_reason = None

        if status is GateStatus.FAIL:
            if failure_reason is None:
                raise ValueError(
                    "FAIL stage requires failure_reason"
                )

        else:
            if failure_reason is not None:
                raise ValueError(
                    "failure_reason is only allowed "
                    "when status=FAIL"
                )

        if status is GateStatus.NOT_RUN:
            if metrics:
                raise ValueError(
                    "NOT_RUN stage must not contain metrics"
                )

        object.__setattr__(
            self,
            "stage",
            stage,
        )

        object.__setattr__(
            self,
            "status",
            status,
        )

        object.__setattr__(
            self,
            "evaluator_version",
            evaluator_version,
        )

        object.__setattr__(
            self,
            "metrics",
            metrics,
        )

        object.__setattr__(
            self,
            "failure_reason",
            failure_reason,
        )

    def metrics_dict(
        self,
    ) -> dict[str, Any]:
        """将不可变metrics转换为普通字典。"""

        return {
            entry.name: entry.value
            for entry in self.metrics
        }

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "stage": self.stage.value,
            "status": self.status.value,
            "evaluator_version": (
                self.evaluator_version
            ),
            "metrics": self.metrics_dict(),
            "failure_reason": (
                self.failure_reason
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "StageEvaluation":
        """从字典恢复StageEvaluation。"""

        data = _require_mapping(
            data,
            field_name="stage_evaluation",
        )

        allowed_keys = {
            "stage",
            "status",
            "evaluator_version",
            "metrics",
            "failure_reason",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="StageEvaluation",
        )

        _require_keys(
            data,
            required_keys={
                "stage",
                "status",
                "evaluator_version",
                "metrics",
            },
            object_name="StageEvaluation",
        )

        return cls(
            stage=data["stage"],
            status=data["status"],
            evaluator_version=data[
                "evaluator_version"
            ],
            metrics=data["metrics"],
            failure_reason=data.get(
                "failure_reason"
            ),
        )


@dataclass(frozen=True, slots=True)
class TerminalEvaluation:
    """
    一个terminal candidate的完整分层评价结果。

    terminal_key定义为：

        context_id + sequence_sha256

    后续exactly-one backup ledger将以terminal_key
    作为稳定终端身份之一。
    """

    candidate_id: CandidateId
    context_id: ContextId
    sequence: str

    stage_results: tuple[
        StageEvaluation,
        ...,
    ]

    failure_stage: TerminalStage | None

    terminal_stage: TerminalStage

    terminal_value: float

    evaluator_version: str

    def __post_init__(self) -> None:
        """执行完整hierarchical evaluation一致性检查。"""

        candidate_id = CandidateId(
            require_identifier(
                self.candidate_id,
                field_name="candidate_id",
            )
        )

        context_id = ContextId(
            require_identifier(
                self.context_id,
                field_name="context_id",
            )
        )

        sequence = _normalize_sequence(
            self.sequence
        )

        evaluator_version = require_identifier(
            self.evaluator_version,
            field_name="terminal_evaluator_version",
        )

        terminal_value = _require_finite_real(
            self.terminal_value,
            field_name="terminal_value",
        )

        if isinstance(
            self.stage_results,
            (str, bytes),
        ) or not isinstance(
            self.stage_results,
            Sequence,
        ):
            raise TypeError(
                "stage_results must be a sequence"
            )

        results: list[
            StageEvaluation
        ] = []

        for index, item in enumerate(
            self.stage_results
        ):
            if isinstance(
                item,
                StageEvaluation,
            ):
                result = item

            elif isinstance(
                item,
                Mapping,
            ):
                result = StageEvaluation.from_dict(
                    item
                )

            else:
                raise TypeError(
                    f"stage_results[{index}] must be "
                    "StageEvaluation or mapping"
                )

            results.append(result)

        if len(results) != len(
            _REQUIRED_STAGE_ORDER
        ):
            raise ValueError(
                "stage_results must contain exactly "
                "the six hierarchical evaluator stages"
            )

        actual_order = tuple(
            result.stage
            for result in results
        )

        if actual_order != _REQUIRED_STAGE_ORDER:
            raise ValueError(
                "stage_results must follow fixed order: "
                "legality -> sequence -> monomer -> "
                "complex -> target_patch -> physics"
            )

        terminal_stage = _coerce_terminal_stage(
            self.terminal_stage
        )

        if self.failure_stage is None:
            failure_stage = None

        else:
            failure_stage = _coerce_terminal_stage(
                self.failure_stage
            )

            if failure_stage is TerminalStage.FULL_PASS:
                raise ValueError(
                    "failure_stage cannot be full_pass"
                )

        fail_indices = [
            index
            for index, result in enumerate(results)
            if result.status is GateStatus.FAIL
        ]

        if not fail_indices:
            # 全部通过时不允许出现NOT_RUN。
            if any(
                result.status
                is not GateStatus.PASS
                for result in results
            ):
                raise ValueError(
                    "without a FAIL stage, all six stages "
                    "must be PASS"
                )

            if failure_stage is not None:
                raise ValueError(
                    "failure_stage must be None "
                    "when all stages PASS"
                )

            if (
                terminal_stage
                is not TerminalStage.FULL_PASS
            ):
                raise ValueError(
                    "terminal_stage must be full_pass "
                    "when all stages PASS"
                )

        else:
            if len(fail_indices) != 1:
                raise ValueError(
                    "hierarchical evaluation must contain "
                    "exactly one FAIL stage"
                )

            failed_index = fail_indices[0]
            failed_stage = results[
                failed_index
            ].stage

            # 前置层必须全部PASS。
            for result in results[
                :failed_index
            ]:
                if (
                    result.status
                    is not GateStatus.PASS
                ):
                    raise ValueError(
                        "all stages before failure "
                        "must be PASS"
                    )

            # 后续层必须全部NOT_RUN。
            for result in results[
                failed_index + 1:
            ]:
                if (
                    result.status
                    is not GateStatus.NOT_RUN
                ):
                    raise ValueError(
                        "all stages after failure "
                        "must be NOT_RUN"
                    )

            if failure_stage is not failed_stage:
                raise ValueError(
                    "failure_stage must equal "
                    "the actual failed stage"
                )

            if terminal_stage is not failed_stage:
                raise ValueError(
                    "terminal_stage must equal "
                    "the failed stage"
                )

        object.__setattr__(
            self,
            "candidate_id",
            candidate_id,
        )

        object.__setattr__(
            self,
            "context_id",
            context_id,
        )

        object.__setattr__(
            self,
            "sequence",
            sequence,
        )

        object.__setattr__(
            self,
            "stage_results",
            tuple(results),
        )

        object.__setattr__(
            self,
            "failure_stage",
            failure_stage,
        )

        object.__setattr__(
            self,
            "terminal_stage",
            terminal_stage,
        )

        object.__setattr__(
            self,
            "terminal_value",
            terminal_value,
        )

        object.__setattr__(
            self,
            "evaluator_version",
            evaluator_version,
        )

    @property
    def schema_version(self) -> str:
        """当前数据契约版本。"""

        return SCHEMA_VERSION

    @property
    def sequence_hash(self) -> str:
        """terminal sequence的SHA-256。"""

        return hashlib.sha256(
            self.sequence.encode("ascii")
        ).hexdigest()

    @property
    def terminal_key(self) -> str:
        """
        sequence + design context的稳定去重键。

        同一context中的同一序列得到相同terminal_key。
        """

        return (
            f"{self.context_id}:"
            f"{self.sequence_hash}"
        )

    @property
    def backup_key(self) -> str:
        """
        exactly-one native backup后续使用的稳定键。

        当前与terminal_key相同。
        """

        return self.terminal_key

    @property
    def backup_value(self) -> float:
        """
        后续native backup应使用的最终终端值。

        schema层只暴露值，不执行backup。
        """

        return self.terminal_value

    def stage_result(
        self,
        stage: TerminalStage | str,
    ) -> StageEvaluation:
        """返回指定评价阶段结果。"""

        normalized = _coerce_terminal_stage(
            stage
        )

        if normalized is TerminalStage.FULL_PASS:
            raise ValueError(
                "full_pass has no standalone StageEvaluation"
            )

        for result in self.stage_results:
            if result.stage is normalized:
                return result

        raise RuntimeError(
            "required stage result is missing"
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "schema_version": SCHEMA_VERSION,
            "candidate_id": str(
                self.candidate_id
            ),
            "context_id": str(
                self.context_id
            ),
            "sequence": self.sequence,
            "sequence_hash": self.sequence_hash,
            "stage_results": [
                result.to_dict()
                for result in self.stage_results
            ],
            "failure_stage": (
                self.failure_stage.value
                if self.failure_stage is not None
                else None
            ),
            "terminal_stage": (
                self.terminal_stage.value
            ),
            "terminal_value": (
                self.terminal_value
            ),
            "evaluator_version": (
                self.evaluator_version
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "TerminalEvaluation":
        """从JSON/YAML兼容字典恢复终端评价。"""

        data = _require_mapping(
            data,
            field_name="terminal_evaluation",
        )

        allowed_keys = {
            "schema_version",
            "candidate_id",
            "context_id",
            "sequence",
            "sequence_hash",
            "stage_results",
            "failure_stage",
            "terminal_stage",
            "terminal_value",
            "evaluator_version",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="TerminalEvaluation",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="TerminalEvaluation",
        )

        if data["schema_version"] != SCHEMA_VERSION:
            raise ValueError(
                "unsupported schema_version: "
                f"{data['schema_version']!r}"
            )

        evaluation = cls(
            candidate_id=CandidateId(
                data["candidate_id"]
            ),
            context_id=ContextId(
                data["context_id"]
            ),
            sequence=data["sequence"],
            stage_results=data[
                "stage_results"
            ],
            failure_stage=data[
                "failure_stage"
            ],
            terminal_stage=data[
                "terminal_stage"
            ],
            terminal_value=data[
                "terminal_value"
            ],
            evaluator_version=data[
                "evaluator_version"
            ],
        )

        if (
            data["sequence_hash"]
            != evaluation.sequence_hash
        ):
            raise ValueError(
                "sequence_hash does not match sequence"
            )

        return evaluation


__all__ = [
    "MetricEntry",
    "StageEvaluation",
    "TerminalEvaluation",
]
