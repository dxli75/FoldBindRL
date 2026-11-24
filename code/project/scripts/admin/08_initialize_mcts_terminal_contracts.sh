#!/usr/bin/env bash
#
# FoldBindRL Stage 1F：MCTSState与TerminalEvaluation数据契约
# ============================================================
#
# 本阶段建立两个核心动态数据对象：
#
#   1. MCTSState
#      MCTS节点中的动态状态。
#
#   2. TerminalEvaluation
#      一个terminal candidate经过分层评价后的完整结果。
#
# ---------------------------------------------------------------------
# MCTSState架构边界
# ---------------------------------------------------------------------
#
# MCTSState只保存：
#
#   context_id
#   sequence
#   mutation_history
#   remaining_budget
#
# 不允许复制：
#
#   ScaffoldRecord
#   RigidTransform
#   ContextGraph
#   interaction_opportunity
#   legal_action_mask
#   residue_roles
#
# 这些静态信息已经属于ScaffoldPoseContext。
#
# MCTS节点只通过context_id引用静态上下文。
#
# ---------------------------------------------------------------------
# TerminalEvaluation层级规则
# ---------------------------------------------------------------------
#
# 固定非补偿式评价顺序：
#
#   legality
#       ↓
#   sequence
#       ↓
#   monomer
#       ↓
#   complex
#       ↓
#   target_patch
#       ↓
#   physics
#
# 如果某一层FAIL：
#
#   - 前面所有层必须PASS；
#   - 当前层必须FAIL；
#   - 后续层必须NOT_RUN；
#   - failure_stage必须等于当前失败层；
#   - terminal_stage必须等于当前失败层。
#
# 如果全部通过：
#
#   failure_stage = null
#   terminal_stage = full_pass
#
# ---------------------------------------------------------------------
# exactly-one native backup
# ---------------------------------------------------------------------
#
# 本阶段不会执行MCTS backup。
#
# schema层建立：
#
#   candidate_id
#   context_id
#   sequence_hash
#   terminal_key
#   terminal_value
#
# 后续terminal manager将使用稳定terminal_key建立backup ledger，
# 并强制：
#
#   one terminal_key -> exactly one native backup
#
# 这样可以避免把有副作用的MCTS逻辑塞进纯数据对象。
#
# ---------------------------------------------------------------------
# 文件安全原则
# ---------------------------------------------------------------------
#
# - 新文件不存在：创建；
# - 内容一致：保持不变；
# - 内容冲突：不覆盖；
# - schema/__init__.py只做受控增量更新；
# - 不修改旧FoldBindRL项目；
# - 不启动ESMFold/Boltz/PyRosetta；
# - 不使用顶层set -e；
# - 不终止用户当前交互shell。


# =====================================================================
# 1. 自动确定项目根目录
# =====================================================================

SCRIPT_DIR=$(
    cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null &&
    pwd -P
)

PROJECT=$(
    cd "$SCRIPT_DIR/../.." 2>/dev/null &&
    pwd -P
)

ENV_ROOT=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2
PYTHON="$ENV_ROOT/bin/python"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_next_mcts_terminal_$STAMP
STAGED="$REPORT/staged"
CONFLICTS="$REPORT/conflicts"

mkdir -p \
    "$REPORT" \
    "$STAGED/src/foldbindrl/schema" \
    "$STAGED/configs/schema" \
    "$STAGED/tests/unit/schema" \
    "$CONFLICTS"

STATUS=PASS

CREATED_COUNT=0
UPDATED_COUNT=0
UNCHANGED_COUNT=0
CONFLICT_COUNT=0

SYNTAX_CHECK_RC=-1
IMPORT_VERIFY_RC=-1
TEST_RC=-1

SCHEMA_ROOT="$PROJECT/src/foldbindrl/schema"

MCTS_STATE_TARGET="$SCHEMA_ROOT/mcts_state.py"
TERMINAL_EVAL_TARGET="$SCHEMA_ROOT/terminal_evaluation.py"
SCHEMA_INIT_TARGET="$SCHEMA_ROOT/__init__.py"

MCTS_EXAMPLE_TARGET="$PROJECT/configs/schema/mcts_state.example.yaml"
TERMINAL_EXAMPLE_TARGET="$PROJECT/configs/schema/terminal_evaluation.example.yaml"

MCTS_TEST_TARGET="$PROJECT/tests/unit/schema/test_mcts_state.py"
TERMINAL_TEST_TARGET="$PROJECT/tests/unit/schema/test_terminal_evaluation.py"

MCTS_STATE_STAGED="$STAGED/src/foldbindrl/schema/mcts_state.py"
TERMINAL_EVAL_STAGED="$STAGED/src/foldbindrl/schema/terminal_evaluation.py"

MCTS_EXAMPLE_STAGED="$STAGED/configs/schema/mcts_state.example.yaml"
TERMINAL_EXAMPLE_STAGED="$STAGED/configs/schema/terminal_evaluation.example.yaml"

MCTS_TEST_STAGED="$STAGED/tests/unit/schema/test_mcts_state.py"
TERMINAL_TEST_STAGED="$STAGED/tests/unit/schema/test_terminal_evaluation.py"


# =====================================================================
# 2. 生成MCTSState
# =====================================================================

cat > "$MCTS_STATE_STAGED" <<'PY'
"""
FoldBindRL MCTS动态状态数据契约。

MCTSState只表示搜索树中会变化的数据：

- sequence；
- mutation_history；
- remaining_budget；
- context_id。

静态结构环境必须保存在ScaffoldPoseContext中。

因此MCTSState不得复制：

- scaffold；
- pose；
- interaction opportunity；
- legal action mask；
- target graph；
- cross-interface graph。

这种设计使大量MCTS节点可以共享一个静态上下文。
"""

from __future__ import annotations

import hashlib
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from .contract_version import SCHEMA_VERSION
from .identifiers import (
    ContextId,
    require_identifier,
)
from .interaction_anchor import (
    CANONICAL_AMINO_ACIDS,
)


_CANONICAL_AMINO_ACID_SET = frozenset(
    CANONICAL_AMINO_ACIDS
)


def _require_mapping(
    value: Any,
    *,
    field_name: str,
) -> Mapping[str, Any]:
    """要求输入为Mapping。"""

    if not isinstance(value, Mapping):
        raise TypeError(
            f"{field_name} must be a mapping, "
            f"got {type(value).__name__}"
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
    """规范化标准20种氨基酸组成的蛋白质序列。"""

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


def _normalize_amino_acid(
    value: str,
    *,
    field_name: str,
) -> str:
    """规范化单个标准氨基酸一字母代码。"""

    if not isinstance(value, str):
        raise TypeError(
            f"{field_name} must be str"
        )

    amino_acid = value.strip().upper()

    if (
        len(amino_acid) != 1
        or amino_acid
        not in _CANONICAL_AMINO_ACID_SET
    ):
        raise ValueError(
            f"{field_name} must be a canonical "
            "one-letter amino-acid code"
        )

    return amino_acid


def _require_nonnegative_integer(
    value: Any,
    *,
    field_name: str,
) -> int:
    """要求非负整数并显式拒绝bool。"""

    if isinstance(value, bool) or not isinstance(
        value,
        int,
    ):
        raise TypeError(
            f"{field_name} must be int "
            "and must not be bool"
        )

    if value < 0:
        raise ValueError(
            f"{field_name} must be >= 0"
        )

    return value


def _require_positive_integer(
    value: Any,
    *,
    field_name: str,
) -> int:
    """要求严格正整数。"""

    normalized = _require_nonnegative_integer(
        value,
        field_name=field_name,
    )

    if normalized < 1:
        raise ValueError(
            f"{field_name} must be >= 1"
        )

    return normalized


@dataclass(
    frozen=True,
    slots=True,
    order=True,
)
class MutationRecord:
    """
    MCTS路径上的一次氨基酸替换。

    step_index
        当前搜索路径中的第几次mutation，从1开始。

    position
        binder的1-based sequence position。

    from_amino_acid
        mutation之前的氨基酸。

    to_amino_acid
        mutation之后的氨基酸。

    当前FoldBindRL MCTS只允许substitution（替换），
    不允许插入、删除和长度变化。
    """

    step_index: int
    position: int
    from_amino_acid: str
    to_amino_acid: str

    def __post_init__(self) -> None:
        """执行mutation记录合法性检查。"""

        step_index = _require_positive_integer(
            self.step_index,
            field_name="step_index",
        )

        position = _require_positive_integer(
            self.position,
            field_name="position",
        )

        from_amino_acid = _normalize_amino_acid(
            self.from_amino_acid,
            field_name="from_amino_acid",
        )

        to_amino_acid = _normalize_amino_acid(
            self.to_amino_acid,
            field_name="to_amino_acid",
        )

        if from_amino_acid == to_amino_acid:
            raise ValueError(
                "mutation must change the amino acid"
            )

        object.__setattr__(
            self,
            "step_index",
            step_index,
        )

        object.__setattr__(
            self,
            "position",
            position,
        )

        object.__setattr__(
            self,
            "from_amino_acid",
            from_amino_acid,
        )

        object.__setattr__(
            self,
            "to_amino_acid",
            to_amino_acid,
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "step_index": self.step_index,
            "position": self.position,
            "from_amino_acid": (
                self.from_amino_acid
            ),
            "to_amino_acid": (
                self.to_amino_acid
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "MutationRecord":
        """从字典恢复MutationRecord。"""

        data = _require_mapping(
            data,
            field_name="mutation_record",
        )

        allowed_keys = {
            "step_index",
            "position",
            "from_amino_acid",
            "to_amino_acid",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="MutationRecord",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="MutationRecord",
        )

        return cls(
            step_index=data["step_index"],
            position=data["position"],
            from_amino_acid=data[
                "from_amino_acid"
            ],
            to_amino_acid=data[
                "to_amino_acid"
            ],
        )


@dataclass(frozen=True, slots=True)
class MCTSState:
    """
    FoldBindRL MCTS节点动态状态。

    只包含动态搜索信息，不包含ScaffoldPoseContext静态结构信息。
    """

    context_id: ContextId
    sequence: str
    mutation_history: tuple[
        MutationRecord,
        ...,
    ]
    remaining_budget: int

    def __post_init__(self) -> None:
        """执行完整动态状态一致性校验。"""

        context_id = ContextId(
            require_identifier(
                self.context_id,
                field_name="context_id",
            )
        )

        sequence = _normalize_sequence(
            self.sequence
        )

        remaining_budget = (
            _require_nonnegative_integer(
                self.remaining_budget,
                field_name="remaining_budget",
            )
        )

        if isinstance(
            self.mutation_history,
            (str, bytes),
        ) or not isinstance(
            self.mutation_history,
            Sequence,
        ):
            raise TypeError(
                "mutation_history must be a sequence"
            )

        history: list[MutationRecord] = []

        for index, item in enumerate(
            self.mutation_history
        ):
            if isinstance(
                item,
                MutationRecord,
            ):
                mutation = item

            elif isinstance(item, Mapping):
                mutation = MutationRecord.from_dict(
                    item
                )

            else:
                raise TypeError(
                    f"mutation_history[{index}] "
                    "must be MutationRecord or mapping"
                )

            expected_step = index + 1

            if mutation.step_index != expected_step:
                raise ValueError(
                    "mutation_history step_index must "
                    "be consecutive starting from 1; "
                    f"expected {expected_step}, "
                    f"got {mutation.step_index}"
                )

            if mutation.position > len(sequence):
                raise ValueError(
                    "mutation position exceeds "
                    f"sequence length: {mutation.position}"
                )

            history.append(mutation)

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
            "mutation_history",
            tuple(history),
        )

        object.__setattr__(
            self,
            "remaining_budget",
            remaining_budget,
        )

    @property
    def schema_version(self) -> str:
        """当前数据契约版本。"""

        return SCHEMA_VERSION

    @property
    def depth(self) -> int:
        """返回当前MCTS路径mutation深度。"""

        return len(
            self.mutation_history
        )

    @property
    def sequence_hash(self) -> str:
        """返回当前序列的SHA-256。"""

        return hashlib.sha256(
            self.sequence.encode("ascii")
        ).hexdigest()

    def to_dict(self) -> dict[str, Any]:
        """
        转换为JSON/YAML兼容字典。

        注意：
        输出中不存在scaffold、pose或任何大型静态上下文字段。
        """

        return {
            "schema_version": SCHEMA_VERSION,
            "context_id": str(self.context_id),
            "sequence": self.sequence,
            "sequence_hash": self.sequence_hash,
            "mutation_history": [
                mutation.to_dict()
                for mutation in self.mutation_history
            ],
            "remaining_budget": (
                self.remaining_budget
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "MCTSState":
        """从JSON/YAML兼容字典恢复MCTSState。"""

        data = _require_mapping(
            data,
            field_name="mcts_state",
        )

        allowed_keys = {
            "schema_version",
            "context_id",
            "sequence",
            "sequence_hash",
            "mutation_history",
            "remaining_budget",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="MCTSState",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="MCTSState",
        )

        if data["schema_version"] != SCHEMA_VERSION:
            raise ValueError(
                "unsupported schema_version: "
                f"{data['schema_version']!r}"
            )

        state = cls(
            context_id=ContextId(
                data["context_id"]
            ),
            sequence=data["sequence"],
            mutation_history=data[
                "mutation_history"
            ],
            remaining_budget=data[
                "remaining_budget"
            ],
        )

        if data["sequence_hash"] != state.sequence_hash:
            raise ValueError(
                "sequence_hash does not match sequence"
            )

        return state


__all__ = [
    "MutationRecord",
    "MCTSState",
]
PY


# =====================================================================
# 3. 生成TerminalEvaluation
# =====================================================================

cat > "$TERMINAL_EVAL_STAGED" <<'PY'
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
PY


# =====================================================================
# 4. MCTSState示例YAML
# =====================================================================

cat > "$MCTS_EXAMPLE_STAGED" <<'YAML'
# FoldBindRL MCTSState示例
#
# 该文件只包含动态搜索状态。
#
# 注意它没有保存：
# scaffold、pose、graphs、opportunity或legal mask。

schema_version: "1.0.0-dev0"

context_id: "example_context_pose_001"

# 当前搜索状态序列。
sequence: "ASDE"

# SHA-256将在正式对象序列化时自动生成。
sequence_hash: "3c97b35c9c246b60c9bfa0f27ec1d0093d5ca6f5c4d1512a156128833a39824b"

mutation_history:
  - step_index: 1
    position: 2
    from_amino_acid: "C"
    to_amino_acid: "S"

remaining_budget: 15
YAML


# =====================================================================
# 5. TerminalEvaluation示例YAML
# =====================================================================

cat > "$TERMINAL_EXAMPLE_STAGED" <<'YAML'
# FoldBindRL TerminalEvaluation示例
#
# 示例展示complex阶段失败：
#
# legality      PASS
# sequence      PASS
# monomer       PASS
# complex       FAIL
# target_patch  NOT_RUN
# physics       NOT_RUN
#
# 后续阶段不会继续运行。

schema_version: "1.0.0-dev0"

candidate_id: "candidate_example_001"
context_id: "example_context_pose_001"

sequence: "ASDE"
sequence_hash: "3c97b35c9c246b60c9bfa0f27ec1d0093d5ca6f5c4d1512a156128833a39824b"

stage_results:
  - stage: "legality"
    status: "pass"
    evaluator_version: "legality_v1"
    metrics:
      legal_sequence: true
    failure_reason: null

  - stage: "sequence"
    status: "pass"
    evaluator_version: "sequence_v1"
    metrics:
      sequence_score: 0.82
    failure_reason: null

  - stage: "monomer"
    status: "pass"
    evaluator_version: "monomer_v1"
    metrics:
      mean_plddt: 87.5
    failure_reason: null

  - stage: "complex"
    status: "fail"
    evaluator_version: "complex_v1"
    metrics:
      backbone_clash: 2.4
    failure_reason: "complex_clash_threshold_exceeded"

  - stage: "target_patch"
    status: "not_run"
    evaluator_version: "target_patch_v1"
    metrics: {}
    failure_reason: null

  - stage: "physics"
    status: "not_run"
    evaluator_version: "physics_v1"
    metrics: {}
    failure_reason: null

failure_stage: "complex"
terminal_stage: "complex"

terminal_value: -0.75

# 总体terminal evaluator聚合器版本。
evaluator_version: "terminal_eval_v1"
YAML


# =====================================================================
# 6. MCTSState单元测试
# =====================================================================

cat > "$MCTS_TEST_STAGED" <<'PY'
"""
FoldBindRL MCTSState数据契约单元测试。
"""

from __future__ import annotations

import hashlib

import pytest

from foldbindrl.schema import (
    ContextId,
    MCTSState,
    MutationRecord,
)


def build_state() -> MCTSState:
    """构建标准测试MCTS状态。"""

    return MCTSState(
        context_id=ContextId(
            "test_context_001"
        ),
        sequence="ASDE",
        mutation_history=(
            MutationRecord(
                step_index=1,
                position=2,
                from_amino_acid="C",
                to_amino_acid="S",
            ),
        ),
        remaining_budget=15,
    )


def test_state_contains_only_dynamic_fields() -> None:
    """
    MCTSState序列化结果不能复制ScaffoldPoseContext静态信息。
    """

    payload = build_state().to_dict()

    assert set(payload) == {
        "schema_version",
        "context_id",
        "sequence",
        "sequence_hash",
        "mutation_history",
        "remaining_budget",
    }

    forbidden = {
        "scaffold",
        "pose_transform",
        "target_patch_graph",
        "cross_interface_graph",
        "interaction_opportunity",
        "residue_roles",
        "legal_action_mask",
    }

    assert not (
        forbidden
        & set(payload)
    )


def test_state_depth() -> None:
    """depth应等于mutation history长度。"""

    state = build_state()

    assert state.depth == 1


def test_sequence_hash() -> None:
    """序列hash必须为标准SHA-256。"""

    state = build_state()

    expected = hashlib.sha256(
        b"ASDE"
    ).hexdigest()

    assert state.sequence_hash == expected


def test_state_round_trip() -> None:
    """MCTSState应支持无损序列化往返。"""

    original = build_state()

    restored = MCTSState.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_mutation_step_must_be_consecutive() -> None:
    """mutation history的step_index必须连续。"""

    with pytest.raises(ValueError):
        MCTSState(
            context_id=ContextId(
                "test_context"
            ),
            sequence="ASDE",
            mutation_history=(
                MutationRecord(
                    step_index=2,
                    position=2,
                    from_amino_acid="C",
                    to_amino_acid="S",
                ),
            ),
            remaining_budget=5,
        )


def test_mutation_position_must_be_in_sequence() -> None:
    """mutation position不能超过当前序列长度。"""

    with pytest.raises(ValueError):
        MCTSState(
            context_id=ContextId(
                "test_context"
            ),
            sequence="ASDE",
            mutation_history=(
                MutationRecord(
                    step_index=1,
                    position=5,
                    from_amino_acid="C",
                    to_amino_acid="S",
                ),
            ),
            remaining_budget=5,
        )


def test_self_mutation_is_rejected() -> None:
    """C->C不是有效substitution。"""

    with pytest.raises(ValueError):
        MutationRecord(
            step_index=1,
            position=2,
            from_amino_acid="C",
            to_amino_acid="C",
        )


def test_remaining_budget_cannot_be_negative() -> None:
    """remaining_budget必须为非负整数。"""

    with pytest.raises(ValueError):
        MCTSState(
            context_id=ContextId(
                "test_context"
            ),
            sequence="ACDE",
            mutation_history=(),
            remaining_budget=-1,
        )


def test_noncanonical_sequence_is_rejected() -> None:
    """MCTS序列只能包含标准20种氨基酸。"""

    with pytest.raises(ValueError):
        MCTSState(
            context_id=ContextId(
                "test_context"
            ),
            sequence="ACXE",
            mutation_history=(),
            remaining_budget=5,
        )


def test_tampered_sequence_hash_is_rejected() -> None:
    """反序列化时不能接受被篡改的sequence hash。"""

    payload = build_state().to_dict()

    payload["sequence_hash"] = (
        "0" * 64
    )

    with pytest.raises(ValueError):
        MCTSState.from_dict(payload)
PY


# =====================================================================
# 7. TerminalEvaluation单元测试
# =====================================================================

cat > "$TERMINAL_TEST_STAGED" <<'PY'
"""
FoldBindRL TerminalEvaluation数据契约单元测试。
"""

from __future__ import annotations

import math

import pytest

from foldbindrl.schema import (
    CandidateId,
    ContextId,
    GateStatus,
    StageEvaluation,
    TerminalEvaluation,
    TerminalStage,
)


def pass_stage(
    stage: TerminalStage,
) -> StageEvaluation:
    """构建一个PASS阶段。"""

    return StageEvaluation(
        stage=stage,
        status=GateStatus.PASS,
        evaluator_version=(
            f"{stage.value}_v1"
        ),
        metrics={
            "score": 1.0,
        },
    )


def not_run_stage(
    stage: TerminalStage,
) -> StageEvaluation:
    """构建一个NOT_RUN阶段。"""

    return StageEvaluation(
        stage=stage,
        status=GateStatus.NOT_RUN,
        evaluator_version=(
            f"{stage.value}_v1"
        ),
        metrics={},
    )


def build_full_pass() -> TerminalEvaluation:
    """构建六层全部PASS的终端评价。"""

    stages = (
        TerminalStage.LEGALITY,
        TerminalStage.SEQUENCE,
        TerminalStage.MONOMER,
        TerminalStage.COMPLEX,
        TerminalStage.TARGET_PATCH,
        TerminalStage.PHYSICS,
    )

    return TerminalEvaluation(
        candidate_id=CandidateId(
            "candidate_full_pass"
        ),
        context_id=ContextId(
            "context_001"
        ),
        sequence="ACDE",
        stage_results=tuple(
            pass_stage(stage)
            for stage in stages
        ),
        failure_stage=None,
        terminal_stage=(
            TerminalStage.FULL_PASS
        ),
        terminal_value=0.85,
        evaluator_version="terminal_eval_v1",
    )


def build_complex_failure() -> TerminalEvaluation:
    """构建complex阶段失败的终端评价。"""

    return TerminalEvaluation(
        candidate_id=CandidateId(
            "candidate_complex_fail"
        ),
        context_id=ContextId(
            "context_001"
        ),
        sequence="ACDE",
        stage_results=(
            pass_stage(
                TerminalStage.LEGALITY
            ),
            pass_stage(
                TerminalStage.SEQUENCE
            ),
            pass_stage(
                TerminalStage.MONOMER
            ),
            StageEvaluation(
                stage=TerminalStage.COMPLEX,
                status=GateStatus.FAIL,
                evaluator_version="complex_v1",
                metrics={
                    "backbone_clash": 2.4,
                },
                failure_reason=(
                    "complex_clash_threshold_exceeded"
                ),
            ),
            not_run_stage(
                TerminalStage.TARGET_PATCH
            ),
            not_run_stage(
                TerminalStage.PHYSICS
            ),
        ),
        failure_stage=TerminalStage.COMPLEX,
        terminal_stage=TerminalStage.COMPLEX,
        terminal_value=-0.75,
        evaluator_version="terminal_eval_v1",
    )


def test_full_pass_hierarchy() -> None:
    """全部通过时terminal_stage必须为full_pass。"""

    evaluation = build_full_pass()

    assert evaluation.failure_stage is None

    assert (
        evaluation.terminal_stage
        is TerminalStage.FULL_PASS
    )

    assert all(
        result.status is GateStatus.PASS
        for result in evaluation.stage_results
    )


def test_failure_hierarchy() -> None:
    """complex失败后后续层必须NOT_RUN。"""

    evaluation = build_complex_failure()

    assert (
        evaluation.failure_stage
        is TerminalStage.COMPLEX
    )

    assert (
        evaluation.stage_result(
            TerminalStage.TARGET_PATCH
        ).status
        is GateStatus.NOT_RUN
    )

    assert (
        evaluation.stage_result(
            TerminalStage.PHYSICS
        ).status
        is GateStatus.NOT_RUN
    )


def test_terminal_key_is_context_plus_sequence() -> None:
    """terminal_key必须稳定绑定context和sequence。"""

    first = build_full_pass()

    second = TerminalEvaluation(
        candidate_id=CandidateId(
            "another_candidate_id"
        ),
        context_id=first.context_id,
        sequence=first.sequence,
        stage_results=first.stage_results,
        failure_stage=None,
        terminal_stage="full_pass",
        terminal_value=0.85,
        evaluator_version="terminal_eval_v1",
    )

    # candidate_id不同，但context+sequence相同。
    assert (
        first.terminal_key
        == second.terminal_key
    )


def test_backup_key_and_value_are_stable() -> None:
    """
    schema应提供exactly-one backup所需的稳定key和值。

    但schema本身不执行backup。
    """

    evaluation = build_complex_failure()

    assert (
        evaluation.backup_key
        == evaluation.terminal_key
    )

    assert (
        evaluation.backup_value
        == evaluation.terminal_value
    )


def test_failure_followed_by_pass_is_rejected() -> None:
    """失败后不能继续让后续阶段PASS。"""

    evaluation = build_complex_failure()

    stages = list(
        evaluation.stage_results
    )

    stages[4] = pass_stage(
        TerminalStage.TARGET_PATCH
    )

    with pytest.raises(ValueError):
        TerminalEvaluation(
            candidate_id=evaluation.candidate_id,
            context_id=evaluation.context_id,
            sequence=evaluation.sequence,
            stage_results=tuple(stages),
            failure_stage=(
                TerminalStage.COMPLEX
            ),
            terminal_stage=(
                TerminalStage.COMPLEX
            ),
            terminal_value=-0.75,
            evaluator_version="terminal_eval_v1",
        )


def test_wrong_failure_stage_is_rejected() -> None:
    """failure_stage必须与实际FAIL阶段一致。"""

    evaluation = build_complex_failure()

    with pytest.raises(ValueError):
        TerminalEvaluation(
            candidate_id=evaluation.candidate_id,
            context_id=evaluation.context_id,
            sequence=evaluation.sequence,
            stage_results=(
                evaluation.stage_results
            ),
            failure_stage=(
                TerminalStage.MONOMER
            ),
            terminal_stage=(
                TerminalStage.COMPLEX
            ),
            terminal_value=-0.75,
            evaluator_version="terminal_eval_v1",
        )


def test_full_pass_cannot_contain_not_run() -> None:
    """full_pass不能存在NOT_RUN层。"""

    evaluation = build_full_pass()

    stages = list(
        evaluation.stage_results
    )

    stages[-1] = not_run_stage(
        TerminalStage.PHYSICS
    )

    with pytest.raises(ValueError):
        TerminalEvaluation(
            candidate_id=evaluation.candidate_id,
            context_id=evaluation.context_id,
            sequence=evaluation.sequence,
            stage_results=tuple(stages),
            failure_stage=None,
            terminal_stage="full_pass",
            terminal_value=0.85,
            evaluator_version="terminal_eval_v1",
        )


def test_fail_requires_reason() -> None:
    """FAIL阶段必须记录明确失败原因。"""

    with pytest.raises(ValueError):
        StageEvaluation(
            stage="complex",
            status="fail",
            evaluator_version="complex_v1",
            metrics={
                "clash": 2.0,
            },
            failure_reason=None,
        )


def test_not_run_must_not_have_metrics() -> None:
    """未执行阶段不能伪造评价指标。"""

    with pytest.raises(ValueError):
        StageEvaluation(
            stage="physics",
            status="not_run",
            evaluator_version="physics_v1",
            metrics={
                "fake_score": 1.0,
            },
        )


def test_nonfinite_metric_is_rejected() -> None:
    """NaN/inf不能进入正式终端指标。"""

    with pytest.raises(ValueError):
        StageEvaluation(
            stage="sequence",
            status="pass",
            evaluator_version="sequence_v1",
            metrics={
                "score": math.nan,
            },
        )


def test_round_trip() -> None:
    """TerminalEvaluation应支持无损序列化往返。"""

    original = build_complex_failure()

    restored = TerminalEvaluation.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_tampered_sequence_hash_is_rejected() -> None:
    """sequence_hash被篡改时必须失败。"""

    payload = build_full_pass().to_dict()

    payload["sequence_hash"] = (
        "0" * 64
    )

    with pytest.raises(ValueError):
        TerminalEvaluation.from_dict(
            payload
        )
PY


# =====================================================================
# 8. 安全安装新文件
# =====================================================================

install_new_file() {
    local STAGED_FILE="$1"
    local TARGET_FILE="$2"
    local LOGICAL_NAME="$3"

    mkdir -p "$(dirname "$TARGET_FILE")"

    if [ ! -e "$TARGET_FILE" ]; then
        cp "$STAGED_FILE" "$TARGET_FILE"
        COPY_RC=$?

        if [ "$COPY_RC" -eq 0 ]; then
            CREATED_COUNT=$((CREATED_COUNT + 1))

            echo "$LOGICAL_NAME" \
                >> "$REPORT/created_files.txt"
        else
            STATUS=FAIL

            echo "$LOGICAL_NAME" \
                >> "$REPORT/copy_failures.txt"
        fi

    elif cmp -s "$STAGED_FILE" "$TARGET_FILE"; then
        UNCHANGED_COUNT=$((UNCHANGED_COUNT + 1))

        echo "$LOGICAL_NAME" \
            >> "$REPORT/unchanged_files.txt"

    else
        STATUS=FAIL
        CONFLICT_COUNT=$((CONFLICT_COUNT + 1))

        SAFE_NAME=$(
            printf '%s' "$LOGICAL_NAME" |
            tr '/ ' '__'
        )

        cp "$TARGET_FILE" \
            "$CONFLICTS/${SAFE_NAME}.existing"

        cp "$STAGED_FILE" \
            "$CONFLICTS/${SAFE_NAME}.expected"

        echo "$LOGICAL_NAME" \
            >> "$REPORT/conflicting_files.txt"
    fi
}


# =====================================================================
# 9. 前置条件检查
# =====================================================================

if [ -z "$PROJECT" ] || [ ! -d "$PROJECT" ]; then
    STATUS=FAIL

    echo "PROJECT_NOT_FOUND=$PROJECT" \
        > "$REPORT/preflight_errors.txt"
fi

if [ ! -x "$PYTHON" ]; then
    STATUS=FAIL

    echo "PYTHON_NOT_FOUND=$PYTHON" \
        >> "$REPORT/preflight_errors.txt"
fi

# Stage 1A～1E关键文件必须已经存在。
for REQUIRED_FILE in \
    "$PROJECT/pyproject.toml" \
    "$PROJECT/src/foldbindrl/__init__.py" \
    "$PROJECT/src/foldbindrl/version.py" \
    "$SCHEMA_ROOT/contract_version.py" \
    "$SCHEMA_ROOT/enums.py" \
    "$SCHEMA_ROOT/identifiers.py" \
    "$SCHEMA_ROOT/design_request.py" \
    "$SCHEMA_ROOT/interaction_anchor.py" \
    "$SCHEMA_ROOT/scaffold_record.py" \
    "$SCHEMA_ROOT/scaffold_pose_context.py" \
    "$SCHEMA_INIT_TARGET" \
    "$PROJECT/tests/unit/schema/test_schema_foundations.py" \
    "$PROJECT/tests/unit/schema/test_design_request.py" \
    "$PROJECT/tests/unit/schema/test_interaction_anchor.py" \
    "$PROJECT/tests/unit/schema/test_scaffold_record.py" \
    "$PROJECT/tests/unit/schema/test_scaffold_pose_context.py"
do
    if [ ! -s "$REQUIRED_FILE" ]; then
        STATUS=FAIL

        echo "MISSING_PREREQUISITE=$REQUIRED_FILE" \
            >> "$REPORT/preflight_errors.txt"
    fi
done

if [ -e "$SCHEMA_ROOT/version.py" ]; then
    STATUS=FAIL

    echo "AMBIGUOUS_SCHEMA_VERSION_FILE_PRESENT=true" \
        >> "$REPORT/preflight_errors.txt"
fi


# =====================================================================
# 10. 安装Stage 1F六个新文件
# =====================================================================

if [ "$STATUS" = PASS ]; then
    install_new_file \
        "$MCTS_STATE_STAGED" \
        "$MCTS_STATE_TARGET" \
        "src/foldbindrl/schema/mcts_state.py"

    install_new_file \
        "$TERMINAL_EVAL_STAGED" \
        "$TERMINAL_EVAL_TARGET" \
        "src/foldbindrl/schema/terminal_evaluation.py"

    install_new_file \
        "$MCTS_EXAMPLE_STAGED" \
        "$MCTS_EXAMPLE_TARGET" \
        "configs/schema/mcts_state.example.yaml"

    install_new_file \
        "$TERMINAL_EXAMPLE_STAGED" \
        "$TERMINAL_EXAMPLE_TARGET" \
        "configs/schema/terminal_evaluation.example.yaml"

    install_new_file \
        "$MCTS_TEST_STAGED" \
        "$MCTS_TEST_TARGET" \
        "tests/unit/schema/test_mcts_state.py"

    install_new_file \
        "$TERMINAL_TEST_STAGED" \
        "$TERMINAL_TEST_TARGET" \
        "tests/unit/schema/test_terminal_evaluation.py"
fi


# =====================================================================
# 11. 安全增量更新schema/__init__.py
#
# 不要求整个文件逐字完全匹配。
#
# 只要求Stage 1E的ScaffoldPoseContext导入和__all__存在。
# 然后增量加入MCTS与terminal对象。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - "$SCHEMA_INIT_TARGET" "$REPORT" <<'PY' \
        > "$REPORT/schema_init_update.log" \
        2> "$REPORT/schema_init_update_error.log"
from __future__ import annotations

import sys
from pathlib import Path

target = Path(sys.argv[1])
report = Path(sys.argv[2])

text = target.read_text(
    encoding="utf-8"
)

required_anchor = """from .scaffold_pose_context import (
    AMINO_ACID_COUNT,
    ContextGraph,
    ContextGraphEdge,
    RigidTransform,
    ScaffoldPoseContext,
)
"""

mcts_import = """from .mcts_state import (
    MCTSState,
    MutationRecord,
)
"""

terminal_import = """from .terminal_evaluation import (
    MetricEntry,
    StageEvaluation,
    TerminalEvaluation,
)
"""

required_exports = (
    '"ScaffoldPoseContext",'
)

for required in required_exports:
    if required not in text:
        (report / "schema_init_update_failure.txt").write_text(
            f"Required Stage 1E export missing: {required}\n",
            encoding="utf-8",
        )
        raise SystemExit(2)

changed = False

if mcts_import not in text:
    if required_anchor not in text:
        (report / "schema_init_update_failure.txt").write_text(
            "Stage 1E scaffold_pose_context import block missing.\n",
            encoding="utf-8",
        )
        raise SystemExit(3)

    text = text.replace(
        required_anchor,
        required_anchor + mcts_import,
        1,
    )

    changed = True

if terminal_import not in text:
    # 插在mcts import之后。
    if mcts_import not in text:
        raise SystemExit(4)

    text = text.replace(
        mcts_import,
        mcts_import + terminal_import,
        1,
    )

    changed = True

exports_to_add = [
    "MutationRecord",
    "MCTSState",
    "MetricEntry",
    "StageEvaluation",
    "TerminalEvaluation",
]

missing_exports = [
    name
    for name in exports_to_add
    if f'"{name}",' not in text
]

if missing_exports:
    closing_index = text.rfind(
        "\n]"
    )

    if closing_index < 0:
        (report / "schema_init_update_failure.txt").write_text(
            "__all__ closing bracket not found.\n",
            encoding="utf-8",
        )
        raise SystemExit(5)

    additions = "".join(
        f'    "{name}",\n'
        for name in missing_exports
    )

    text = (
        text[:closing_index]
        + "\n"
        + additions
        + text[closing_index:]
    )

    changed = True

# 更新过时的Stage 1E说明文字。
old_note = (
    "后续将加入MCTSState和TerminalEvaluation。"
)

new_note = (
    "Stage 1核心数据契约现已包含MCTSState和TerminalEvaluation。"
)

if old_note in text:
    text = text.replace(
        old_note,
        new_note,
        1,
    )
    changed = True

if changed:
    backup = (
        report
        / "schema_init_before_stage1f.py"
    )

    backup.write_text(
        target.read_text(
            encoding="utf-8"
        ),
        encoding="utf-8",
    )

    target.write_text(
        text,
        encoding="utf-8",
    )

    print("UPDATED")

else:
    print("UNCHANGED")
PY

    INIT_UPDATE_RC=$?

    INIT_UPDATE_STATE=$(
        tail -n 1 \
            "$REPORT/schema_init_update.log" \
            2>/dev/null
    )

    if [ "$INIT_UPDATE_RC" -ne 0 ]; then
        STATUS=FAIL
        CONFLICT_COUNT=$((CONFLICT_COUNT + 1))

    elif [ "$INIT_UPDATE_STATE" = UPDATED ]; then
        UPDATED_COUNT=$((UPDATED_COUNT + 1))

    elif [ "$INIT_UPDATE_STATE" = UNCHANGED ]; then
        UNCHANGED_COUNT=$((UNCHANGED_COUNT + 1))

    else
        STATUS=FAIL
    fi
fi


# =====================================================================
# 12. Python语法检查
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$MCTS_STATE_TARGET" \
        "$TERMINAL_EVAL_TARGET" \
        "$SCHEMA_INIT_TARGET" \
        "$MCTS_TEST_TARGET" \
        "$TERMINAL_TEST_TARGET" <<'PY' \
        > "$REPORT/python_syntax_check.log" \
        2> "$REPORT/python_syntax_check_error.log"
from __future__ import annotations

import sys
from pathlib import Path

for raw_path in sys.argv[1:]:
    path = Path(raw_path)

    source = path.read_text(
        encoding="utf-8"
    )

    compile(
        source,
        str(path),
        "exec",
    )

    print(f"OK\t{path}")
PY

    SYNTAX_CHECK_RC=$?

    if [ "$SYNTAX_CHECK_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# =====================================================================
# 13. 干净子进程导入验证
# =====================================================================

if [ "$STATUS" = PASS ]; then
    (
        cd /tmp 2>/dev/null || true

        env \
            -u PYTHONPATH \
            PYTHONDONTWRITEBYTECODE=1 \
            "$PYTHON" \
            - "$PROJECT" <<'PY'
from __future__ import annotations

import json
import sys
from pathlib import Path

project_root = Path(
    sys.argv[1]
).resolve()

result = {
    "ok": False,
    "mcts_module": None,
    "terminal_module": None,
    "mcts_dynamic_only": False,
    "terminal_key_present": False,
    "terminal_value": None,
    "inside_project": False,
    "error": None,
}

try:
    from foldbindrl.schema import (
        CandidateId,
        ContextId,
        MCTSState,
        StageEvaluation,
        TerminalEvaluation,
    )

    import foldbindrl.schema.mcts_state as mcts_module
    import foldbindrl.schema.terminal_evaluation as terminal_module

    mcts_path = Path(
        mcts_module.__file__
    ).resolve()

    terminal_path = Path(
        terminal_module.__file__
    ).resolve()

    try:
        mcts_path.relative_to(
            project_root
        )
        terminal_path.relative_to(
            project_root
        )
        inside_project = True
    except ValueError:
        inside_project = False

    state = MCTSState(
        context_id=ContextId(
            "import_context"
        ),
        sequence="ACDE",
        mutation_history=(),
        remaining_budget=4,
    )

    stages = (
        "legality",
        "sequence",
        "monomer",
        "complex",
        "target_patch",
        "physics",
    )

    stage_results = tuple(
        StageEvaluation(
            stage=stage,
            status="pass",
            evaluator_version=(
                f"{stage}_v1"
            ),
            metrics={
                "score": 1.0,
            },
        )
        for stage in stages
    )

    evaluation = TerminalEvaluation(
        candidate_id=CandidateId(
            "import_candidate"
        ),
        context_id=ContextId(
            "import_context"
        ),
        sequence="ACDE",
        stage_results=stage_results,
        failure_stage=None,
        terminal_stage="full_pass",
        terminal_value=0.5,
        evaluator_version="terminal_eval_v1",
    )

    state_keys = set(
        state.to_dict()
    )

    static_forbidden = {
        "scaffold",
        "pose_transform",
        "interaction_opportunity",
        "legal_action_mask",
    }

    mcts_dynamic_only = not (
        state_keys
        & static_forbidden
    )

    result.update(
        {
            "mcts_module": str(mcts_path),
            "terminal_module": str(
                terminal_path
            ),
            "mcts_dynamic_only": (
                mcts_dynamic_only
            ),
            "terminal_key_present": bool(
                evaluation.terminal_key
            ),
            "terminal_value": (
                evaluation.terminal_value
            ),
            "inside_project": inside_project,
            "ok": (
                inside_project
                and mcts_dynamic_only
                and bool(
                    evaluation.terminal_key
                )
                and evaluation.backup_value
                == 0.5
            ),
        }
    )

except Exception as exc:
    result["error"] = (
        f"{type(exc).__name__}: {exc}"
    )

print(
    json.dumps(
        result,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    )
)

raise SystemExit(
    0 if result["ok"] else 1
)
PY
    ) > "$REPORT/import_verification.json" \
      2> "$REPORT/import_verification_error.log"

    IMPORT_VERIFY_RC=$?

    if [ "$IMPORT_VERIFY_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# =====================================================================
# 14. 运行全部schema单元测试
#
# 回归Stage 1A～1F全部schema测试。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    (
        cd "$PROJECT" 2>/dev/null || true

        env \
            -u PYTHONPATH \
            PYTHONDONTWRITEBYTECODE=1 \
            "$PYTHON" \
            -m pytest \
            "$PROJECT/tests/unit/schema" \
            -q \
            -p no:cacheprovider
    ) > "$REPORT/pytest.log" \
      2> "$REPORT/pytest_error.log"

    TEST_RC=$?

    if [ "$TEST_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# =====================================================================
# 15. 输出精简摘要
# =====================================================================

if [ "$STATUS" = PASS ]; then
    MCTS_TERMINAL_CONTRACTS_READY=true
else
    MCTS_TERMINAL_CONTRACTS_READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 \
        "$REPORT/pytest.log" \
        2>/dev/null
)

{
    echo "MCTS_TERMINAL_CONTRACTS_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "PYTHON=$PYTHON"
    echo "SCHEMA_VERSION=1.0.0-dev0"
    echo "MCTS_STATE_STATIC_CONTEXT_EMBEDDED=false"
    echo "TERMINAL_STAGE_ORDER=legality,sequence,monomer,complex,target_patch,physics"
    echo "TERMINAL_KEY_RULE=context_id_plus_sequence_sha256"
    echo "EXACTLY_ONE_BACKUP_EXECUTION=DEFERRED_TO_TERMINAL_MANAGER"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UPDATED_FILE_COUNT=$UPDATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "SYNTAX_CHECK_RC=$SYNTAX_CHECK_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_SUMMARY=$TEST_SUMMARY"
    echo "MCTS_TERMINAL_CONTRACTS_READY=$MCTS_TERMINAL_CONTRACTS_READY"
    echo "OLD_PROJECT_TOUCHED=false"
    echo "OLD_ENV_TOUCHED=false"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then
    true
else
    false
fi
