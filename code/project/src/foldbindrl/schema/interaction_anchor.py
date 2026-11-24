"""
FoldBindRL相互作用锚点数据契约。

InteractionAnchor表示靶点表面某个位置能够提供的有利相互作用机会。

它是以下流程的基础数据单元：

    target patch
    → target-side rotamer sampling
    → interaction scoring
    → InteractionAnchor
    → anchor clustering
    → target interaction field
    → scaffold–pose opportunity map

职责边界
--------
本模块只负责：

1. 相互作用锚点字段定义；
2. 类型和数值约束；
3. 坐标与方向向量规范化；
4. JSON/YAML兼容序列化；
5. 跨字段一致性校验。

本模块不负责：

1. 生成rotamer；
2. 计算实际相互作用能量；
3. 计算空间冲突；
4. 聚类锚点；
5. 构建相互作用场；
6. 判断骨架位置能否承载该锚点。

上述功能属于后续interaction_field和pose模块。
"""

from __future__ import annotations

import math
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from .contract_version import SCHEMA_VERSION
from .enums import InteractionType
from .identifiers import (
    AnchorId,
    AtomRef,
    ResidueRef,
    require_identifier,
)


# 20种标准蛋白质氨基酸的一字母代码。
#
# 该顺序同时作为allowed_amino_acids的规范化顺序，
# 保证同一个氨基酸集合不会因为输入排列不同而产生不同序列化结果。
CANONICAL_AMINO_ACIDS: tuple[str, ...] = tuple(
    "ACDEFGHIKLMNPQRSTVWY"
)

_CANONICAL_AMINO_ACID_SET = frozenset(
    CANONICAL_AMINO_ACIDS
)


def _require_mapping(
    value: Any,
    *,
    field_name: str,
) -> Mapping[str, Any]:
    """要求输入是Mapping。"""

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
    """
    拒绝未知字段。

    这可以防止字段拼写错误被静默忽略。
    """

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
    """检查全部必需字段是否存在。"""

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


def _require_finite_real(
    value: Any,
    *,
    field_name: str,
    minimum: float | None = None,
    maximum: float | None = None,
) -> float:
    """
    校验有限实数。

    bool是int的子类，因此必须显式拒绝。
    """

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

    if minimum is not None and normalized < minimum:
        raise ValueError(
            f"{field_name} must be >= {minimum}, "
            f"got {normalized}"
        )

    if maximum is not None and normalized > maximum:
        raise ValueError(
            f"{field_name} must be <= {maximum}, "
            f"got {normalized}"
        )

    return normalized


def _normalize_vector3(
    value: Sequence[float],
    *,
    field_name: str,
) -> tuple[float, float, float]:
    """
    将输入规范为长度为3的有限浮点向量。

    该函数不改变向量长度，仅执行shape和数值校验。
    """

    if isinstance(value, (str, bytes)) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            f"{field_name} must be a sequence of 3 real numbers"
        )

    if len(value) != 3:
        raise ValueError(
            f"{field_name} must contain exactly 3 values"
        )

    normalized = tuple(
        _require_finite_real(
            component,
            field_name=f"{field_name}[{index}]",
        )
        for index, component in enumerate(value)
    )

    return (
        normalized[0],
        normalized[1],
        normalized[2],
    )


def _normalize_direction3(
    value: Sequence[float],
) -> tuple[float, float, float]:
    """
    将方向向量规范为单位向量。

    输入可以不是单位长度，但不能是零向量。
    """

    vector = _normalize_vector3(
        value,
        field_name="orientation",
    )

    norm = math.sqrt(
        vector[0] ** 2
        + vector[1] ** 2
        + vector[2] ** 2
    )

    if norm <= 1.0e-12:
        raise ValueError(
            "orientation must not be a zero vector"
        )

    return (
        vector[0] / norm,
        vector[1] / norm,
        vector[2] / norm,
    )


def _normalize_allowed_amino_acids(
    value: Sequence[str],
) -> tuple[str, ...]:
    """
    校验并规范化可利用当前锚点的binder氨基酸集合。

    规则：
    - 至少包含一种氨基酸；
    - 只允许20种标准氨基酸的一字母代码；
    - 自动转换为大写；
    - 不允许重复；
    - 输出按照固定20种氨基酸顺序排列。
    """

    if isinstance(value, (str, bytes)) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "allowed_amino_acids must be a sequence of strings"
        )

    if not value:
        raise ValueError(
            "allowed_amino_acids must not be empty"
        )

    seen: set[str] = set()

    for index, item in enumerate(value):
        if not isinstance(item, str):
            raise TypeError(
                "allowed_amino_acids"
                f"[{index}] must be str"
            )

        amino_acid = item.strip().upper()

        if len(amino_acid) != 1:
            raise ValueError(
                "allowed_amino_acids"
                f"[{index}] must be a one-letter code"
            )

        if amino_acid not in _CANONICAL_AMINO_ACID_SET:
            raise ValueError(
                "allowed_amino_acids"
                f"[{index}] is not a canonical amino acid: "
                f"{amino_acid!r}"
            )

        if amino_acid in seen:
            raise ValueError(
                "allowed_amino_acids contains duplicate value: "
                f"{amino_acid!r}"
            )

        seen.add(amino_acid)

    # 使用固定字母表顺序，保证序列化结果确定。
    return tuple(
        amino_acid
        for amino_acid in CANONICAL_AMINO_ACIDS
        if amino_acid in seen
    )


def _coerce_interaction_type(
    value: InteractionType | str,
) -> InteractionType:
    """将字符串或枚举转换为InteractionType。"""

    if isinstance(value, InteractionType):
        return value

    if isinstance(value, str):
        normalized = value.strip()

        try:
            return InteractionType(normalized)
        except ValueError as exc:
            raise ValueError(
                f"unsupported interaction_type: {value!r}"
            ) from exc

    raise TypeError(
        "interaction_type must be InteractionType or str"
    )


def _coerce_residue_ref(
    value: ResidueRef | Mapping[str, Any],
) -> ResidueRef:
    """将对象或字典转换为ResidueRef。"""

    if isinstance(value, ResidueRef):
        return value

    if isinstance(value, Mapping):
        return ResidueRef.from_dict(value)

    raise TypeError(
        "target_residue must be ResidueRef or mapping"
    )


def _coerce_atom_ref(
    value: AtomRef | Mapping[str, Any],
) -> AtomRef:
    """将对象或字典转换为AtomRef。"""

    if isinstance(value, AtomRef):
        return value

    if isinstance(value, Mapping):
        return AtomRef.from_dict(value)

    raise TypeError(
        "target_atom must be AtomRef or mapping"
    )


@dataclass(frozen=True, slots=True)
class InteractionAnchor:
    """
    靶点表面的单个相互作用锚点。

    字段
    ----
    anchor_id
        当前锚点的稳定标识符。

    target_residue
        锚点所属的靶点残基。

    target_atom
        锚点关联的靶点功能原子。
        target_atom.residue必须与target_residue一致。

    interaction_type
        当前锚点代表的化学作用类型。

    allowed_amino_acids
        binder侧能够利用该锚点的标准氨基酸集合。

    functional_atom_xyz
        目标功能原子的三维坐标，单位为Å。

    orientation
        相互作用方向。输入会自动规范为单位向量。

    rotamer_id
        产生该锚点的靶点侧链rotamer标识。

    interaction_score
        有利相互作用评分。允许正值、零或负值，
        但必须是有限实数。

    clash_score
        空间冲突评分，必须为非负有限实数。

    注意
    ----
    InteractionAnchor表示“潜在相互作用机会”，
    不表示某个binder候选已经真实实现了该相互作用。
    """

    anchor_id: AnchorId
    target_residue: ResidueRef
    target_atom: AtomRef
    interaction_type: InteractionType
    allowed_amino_acids: tuple[str, ...]
    functional_atom_xyz: tuple[float, float, float]
    orientation: tuple[float, float, float]
    rotamer_id: str
    interaction_score: float
    clash_score: float

    def __post_init__(self) -> None:
        """执行类型、数值和跨字段一致性校验。"""

        anchor_id = AnchorId(
            require_identifier(
                self.anchor_id,
                field_name="anchor_id",
            )
        )

        target_residue = _coerce_residue_ref(
            self.target_residue
        )

        target_atom = _coerce_atom_ref(
            self.target_atom
        )

        if target_atom.residue != target_residue:
            raise ValueError(
                "target_atom.residue must equal "
                "target_residue"
            )

        interaction_type = _coerce_interaction_type(
            self.interaction_type
        )

        allowed_amino_acids = (
            _normalize_allowed_amino_acids(
                self.allowed_amino_acids
            )
        )

        functional_atom_xyz = _normalize_vector3(
            self.functional_atom_xyz,
            field_name="functional_atom_xyz",
        )

        orientation = _normalize_direction3(
            self.orientation
        )

        rotamer_id = require_identifier(
            self.rotamer_id,
            field_name="rotamer_id",
        )

        interaction_score = _require_finite_real(
            self.interaction_score,
            field_name="interaction_score",
        )

        clash_score = _require_finite_real(
            self.clash_score,
            field_name="clash_score",
            minimum=0.0,
        )

        object.__setattr__(
            self,
            "anchor_id",
            anchor_id,
        )
        object.__setattr__(
            self,
            "target_residue",
            target_residue,
        )
        object.__setattr__(
            self,
            "target_atom",
            target_atom,
        )
        object.__setattr__(
            self,
            "interaction_type",
            interaction_type,
        )
        object.__setattr__(
            self,
            "allowed_amino_acids",
            allowed_amino_acids,
        )
        object.__setattr__(
            self,
            "functional_atom_xyz",
            functional_atom_xyz,
        )
        object.__setattr__(
            self,
            "orientation",
            orientation,
        )
        object.__setattr__(
            self,
            "rotamer_id",
            rotamer_id,
        )
        object.__setattr__(
            self,
            "interaction_score",
            interaction_score,
        )
        object.__setattr__(
            self,
            "clash_score",
            clash_score,
        )

    @property
    def schema_version(self) -> str:
        """返回该对象使用的数据契约版本。"""

        return SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        """
        转换为JSON/YAML兼容字典。

        tuple会显式转换为list，确保输出格式不依赖Python实现。
        """

        return {
            "schema_version": SCHEMA_VERSION,
            "anchor_id": str(self.anchor_id),
            "target_residue": (
                self.target_residue.to_dict()
            ),
            "target_atom": self.target_atom.to_dict(),
            "interaction_type": (
                self.interaction_type.value
            ),
            "allowed_amino_acids": list(
                self.allowed_amino_acids
            ),
            "functional_atom_xyz": list(
                self.functional_atom_xyz
            ),
            "orientation": list(self.orientation),
            "rotamer_id": self.rotamer_id,
            "interaction_score": (
                self.interaction_score
            ),
            "clash_score": self.clash_score,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "InteractionAnchor":
        """
        从JSON/YAML兼容字典构建InteractionAnchor。

        schema_version采用严格匹配，避免静默读取不兼容缓存。
        """

        data = _require_mapping(
            data,
            field_name="interaction_anchor",
        )

        allowed_keys = {
            "schema_version",
            "anchor_id",
            "target_residue",
            "target_atom",
            "interaction_type",
            "allowed_amino_acids",
            "functional_atom_xyz",
            "orientation",
            "rotamer_id",
            "interaction_score",
            "clash_score",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="InteractionAnchor",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="InteractionAnchor",
        )

        schema_version = data["schema_version"]

        if schema_version != SCHEMA_VERSION:
            raise ValueError(
                "unsupported schema_version: "
                f"{schema_version!r}; "
                f"expected {SCHEMA_VERSION!r}"
            )

        return cls(
            anchor_id=AnchorId(data["anchor_id"]),
            target_residue=_coerce_residue_ref(
                data["target_residue"]
            ),
            target_atom=_coerce_atom_ref(
                data["target_atom"]
            ),
            interaction_type=data["interaction_type"],
            allowed_amino_acids=data[
                "allowed_amino_acids"
            ],
            functional_atom_xyz=data[
                "functional_atom_xyz"
            ],
            orientation=data["orientation"],
            rotamer_id=data["rotamer_id"],
            interaction_score=data[
                "interaction_score"
            ],
            clash_score=data["clash_score"],
        )


__all__ = [
    "CANONICAL_AMINO_ACIDS",
    "InteractionAnchor",
]
