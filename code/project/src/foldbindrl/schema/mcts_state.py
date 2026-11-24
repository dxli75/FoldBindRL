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
