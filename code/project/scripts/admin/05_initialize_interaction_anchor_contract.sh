#!/usr/bin/env bash
#
# FoldBindRL Stage 1C：InteractionAnchor数据契约
# =================================================
#
# 本脚本建立：
#
#   src/foldbindrl/schema/interaction_anchor.py
#
# 该模块定义InteractionAnchor（相互作用锚点），用于表示靶点表面
# 某个位置能够提供的有利化学和几何相互作用机会。
#
# 一个InteractionAnchor包含：
#
#   anchor_id
#       锚点稳定标识符。
#
#   target_residue
#       锚点所属的靶点残基。
#
#   target_atom
#       锚点关联的靶点功能原子。
#
#   interaction_type
#       氢键、盐桥、疏水、芳香、阳离子-π等作用类型。
#
#   allowed_amino_acids
#       binder侧能够利用该锚点的标准氨基酸集合。
#
#   functional_atom_xyz
#       目标功能原子的三维坐标，单位为Å。
#
#   orientation
#       相互作用方向单位向量。
#
#   rotamer_id
#       生成该锚点的靶点侧链构象标识。
#
#   interaction_score
#       该锚点自身的有利相互作用分数。
#
#   clash_score
#       该锚点构象的冲突分数，必须为非负有限值。
#
# 同时建立：
#
#   configs/schema/interaction_anchor.example.yaml
#   tests/unit/schema/test_interaction_anchor.py
#
# 并更新：
#
#   src/foldbindrl/schema/__init__.py
#
# 本阶段不会：
#
# 1. 枚举真实侧链rotamer；
# 2. 计算氢键或盐桥能量；
# 3. 读取受体结构；
# 4. 聚类interaction anchors；
# 5. 构建target interaction field；
# 6. 生成L×20 interaction opportunity map；
# 7. 启动ESMFold、Boltz或PyRosetta；
# 8. 修改旧FoldBindRL项目。
#
# 数据表示原则
# ------------
# 坐标和方向在数据契约中使用长度为3的float tuple，而不是NumPy数组。
#
# 原因：
# - 可以直接序列化为JSON和YAML；
# - 数据契约保持轻量，不在import时依赖NumPy运行逻辑；
# - 后续计算模块可以显式转换为np.ndarray；
# - 避免数组dtype和shape隐式不一致。
#
# 文件安全原则
# ------------
# - 新文件不存在：创建；
# - 内容完全一致：保持不变；
# - schema/__init__.py是Stage 1B标准版本：受控更新；
# - 已存在但内容未知：报告冲突，不覆盖；
# - 不使用顶层set -e；
# - 不终止用户当前交互式shell。


# =====================================================================
# 1. 自动解析项目根目录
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
REPORT=/tmp/a_x/foldbindrl_next_interaction_anchor_$STAMP
STAGED="$REPORT/staged"
CONFLICTS="$REPORT/conflicts"

mkdir -p \
    "$REPORT" \
    "$STAGED/src/foldbindrl/schema" \
    "$STAGED/tests/unit/schema" \
    "$STAGED/configs/schema" \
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

ANCHOR_TARGET="$SCHEMA_ROOT/interaction_anchor.py"
SCHEMA_INIT_TARGET="$SCHEMA_ROOT/__init__.py"

EXAMPLE_TARGET="$PROJECT/configs/schema/interaction_anchor.example.yaml"
TEST_TARGET="$PROJECT/tests/unit/schema/test_interaction_anchor.py"

ANCHOR_STAGED="$STAGED/src/foldbindrl/schema/interaction_anchor.py"

SCHEMA_INIT_BEFORE="$STAGED/src/foldbindrl/schema/__init__.before.py"
SCHEMA_INIT_AFTER="$STAGED/src/foldbindrl/schema/__init__.after.py"

EXAMPLE_STAGED="$STAGED/configs/schema/interaction_anchor.example.yaml"
TEST_STAGED="$STAGED/tests/unit/schema/test_interaction_anchor.py"


# =====================================================================
# 2. 生成InteractionAnchor数据契约
# =====================================================================

cat > "$ANCHOR_STAGED" <<'PY'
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
PY


# =====================================================================
# 3. Stage 1B版本的schema/__init__.py
#
# 只有当前文件与该版本完全一致时，才执行受控更新。
# =====================================================================

cat > "$SCHEMA_INIT_BEFORE" <<'PY'
"""
FoldBindRL公共数据契约。

当前公开：

基础契约
--------
- 数据契约版本；
- 稳定枚举；
- 业务对象ID；
- ResidueRef（残基引用）；
- AtomRef（原子引用）。

设计请求
--------
- ReceptorSpec（受体定义）；
- TargetPatchSpec（目标区域定义）；
- BinderSpec（binder长度与拓扑定义）；
- ComputeBudget（计算预算）；
- DesignRequest（完整设计请求）。

后续将逐步加入InteractionAnchor、ScaffoldRecord、
ScaffoldPoseContext、MCTSState和TerminalEvaluation。
"""

from __future__ import annotations

from .contract_version import (
    SCHEMA_VERSION,
    SCHEMA_VERSION_INFO,
)
from .design_request import (
    BinderSpec,
    ComputeBudget,
    DesignRequest,
    ReceptorSpec,
    TargetPatchSpec,
)
from .enums import (
    GateStatus,
    InteractionType,
    LengthMode,
    OffPatchPolicy,
    ResidueRole,
    ScaffoldSourceCategory,
    StringEnum,
    TerminalStage,
)
from .identifiers import (
    AnchorId,
    AtomRef,
    CandidateId,
    ContextId,
    DesignRequestId,
    PoseId,
    ResidueRef,
    RunId,
    ScaffoldId,
    require_identifier,
)


__all__ = [
    "SCHEMA_VERSION",
    "SCHEMA_VERSION_INFO",
    "StringEnum",
    "LengthMode",
    "OffPatchPolicy",
    "ScaffoldSourceCategory",
    "ResidueRole",
    "InteractionType",
    "GateStatus",
    "TerminalStage",
    "DesignRequestId",
    "AnchorId",
    "ScaffoldId",
    "PoseId",
    "ContextId",
    "CandidateId",
    "RunId",
    "require_identifier",
    "ResidueRef",
    "AtomRef",
    "ReceptorSpec",
    "TargetPatchSpec",
    "BinderSpec",
    "ComputeBudget",
    "DesignRequest",
]
PY


# =====================================================================
# 4. Stage 1C更新后的schema/__init__.py
# =====================================================================

cat > "$SCHEMA_INIT_AFTER" <<'PY'
"""
FoldBindRL公共数据契约。

当前公开：

基础契约
--------
- 数据契约版本；
- 稳定枚举；
- 业务对象ID；
- ResidueRef（残基引用）；
- AtomRef（原子引用）。

设计请求
--------
- ReceptorSpec（受体定义）；
- TargetPatchSpec（目标区域定义）；
- BinderSpec（binder长度与拓扑定义）；
- ComputeBudget（计算预算）；
- DesignRequest（完整设计请求）。

相互作用场基础对象
------------------
- InteractionAnchor（相互作用锚点）；
- CANONICAL_AMINO_ACIDS（标准氨基酸顺序）。

后续将逐步加入ScaffoldRecord、ScaffoldPoseContext、
MCTSState和TerminalEvaluation。
"""

from __future__ import annotations

from .contract_version import (
    SCHEMA_VERSION,
    SCHEMA_VERSION_INFO,
)
from .design_request import (
    BinderSpec,
    ComputeBudget,
    DesignRequest,
    ReceptorSpec,
    TargetPatchSpec,
)
from .enums import (
    GateStatus,
    InteractionType,
    LengthMode,
    OffPatchPolicy,
    ResidueRole,
    ScaffoldSourceCategory,
    StringEnum,
    TerminalStage,
)
from .identifiers import (
    AnchorId,
    AtomRef,
    CandidateId,
    ContextId,
    DesignRequestId,
    PoseId,
    ResidueRef,
    RunId,
    ScaffoldId,
    require_identifier,
)
from .interaction_anchor import (
    CANONICAL_AMINO_ACIDS,
    InteractionAnchor,
)


__all__ = [
    "SCHEMA_VERSION",
    "SCHEMA_VERSION_INFO",
    "StringEnum",
    "LengthMode",
    "OffPatchPolicy",
    "ScaffoldSourceCategory",
    "ResidueRole",
    "InteractionType",
    "GateStatus",
    "TerminalStage",
    "DesignRequestId",
    "AnchorId",
    "ScaffoldId",
    "PoseId",
    "ContextId",
    "CandidateId",
    "RunId",
    "require_identifier",
    "ResidueRef",
    "AtomRef",
    "ReceptorSpec",
    "TargetPatchSpec",
    "BinderSpec",
    "ComputeBudget",
    "DesignRequest",
    "CANONICAL_AMINO_ACIDS",
    "InteractionAnchor",
]
PY


# =====================================================================
# 5. 生成InteractionAnchor示例配置
#
# 该示例只展示字段格式，不表示已完成真实物理计算。
# =====================================================================

cat > "$EXAMPLE_STAGED" <<'YAML'
# FoldBindRL InteractionAnchor示例
#
# 注意：
# 1. 这是数据契约示例，不是已经计算完成的真实锚点。
# 2. 坐标、方向和分数仅用于展示字段格式。
# 3. 正式锚点必须由interaction_field模块根据真实结构生成。

schema_version: "1.0.0-dev0"

anchor_id: "anchor_A10_OD1_hbond_001"

target_residue:
  chain_id: "A"
  residue_number: 10
  insertion_code: ""

target_atom:
  residue:
    chain_id: "A"
    residue_number: 10
    insertion_code: ""
  atom_name: "OD1"
  altloc: ""

interaction_type: "hydrogen_bond"

# binder侧可利用该氢键锚点的标准氨基酸。
allowed_amino_acids:
  - "N"
  - "Q"
  - "S"
  - "T"
  - "H"
  - "K"
  - "R"

# 靶点功能原子坐标，单位为Å。
functional_atom_xyz:
  - 12.500
  - 18.250
  - -3.750

# 相互作用方向。读取后会自动规范为单位向量。
orientation:
  - 0.0
  - 0.0
  - 2.0

rotamer_id: "rotamer_A10_ASP_001"

interaction_score: 1.25
clash_score: 0.05
YAML


# =====================================================================
# 6. 生成InteractionAnchor单元测试
# =====================================================================

cat > "$TEST_STAGED" <<'PY'
"""
FoldBindRL InteractionAnchor数据契约单元测试。
"""

from __future__ import annotations

import json
import math
from pathlib import Path

import pytest
import yaml

from foldbindrl.schema import (
    AnchorId,
    AtomRef,
    InteractionAnchor,
    InteractionType,
    ResidueRef,
)


def build_anchor() -> InteractionAnchor:
    """构建一个标准氢键锚点。"""

    residue = ResidueRef(
        chain_id="A",
        residue_number=10,
    )

    return InteractionAnchor(
        anchor_id=AnchorId(
            "anchor_A10_OD1_hbond_001"
        ),
        target_residue=residue,
        target_atom=AtomRef(
            residue=residue,
            atom_name="OD1",
        ),
        interaction_type=(
            InteractionType.HYDROGEN_BOND
        ),
        allowed_amino_acids=(
            "Q",
            "N",
            "S",
            "T",
        ),
        functional_atom_xyz=(
            12.5,
            18.25,
            -3.75,
        ),
        orientation=(
            0.0,
            0.0,
            2.0,
        ),
        rotamer_id="rotamer_A10_ASP_001",
        interaction_score=1.25,
        clash_score=0.05,
    )


def test_anchor_core_fields() -> None:
    """检查标准锚点的核心字段。"""

    anchor = build_anchor()

    assert anchor.schema_version == "1.0.0-dev0"

    assert (
        anchor.interaction_type
        is InteractionType.HYDROGEN_BOND
    )

    # 氨基酸集合按照固定标准字母表顺序规范化。
    assert anchor.allowed_amino_acids == (
        "N",
        "Q",
        "S",
        "T",
    )

    assert anchor.target_residue == ResidueRef(
        "A",
        10,
    )

    assert anchor.target_atom.atom_name == "OD1"


def test_orientation_is_normalized() -> None:
    """输入方向向量应自动规范为单位向量。"""

    anchor = build_anchor()

    norm = math.sqrt(
        sum(
            component ** 2
            for component in anchor.orientation
        )
    )

    assert norm == pytest.approx(1.0)
    assert anchor.orientation == pytest.approx(
        (0.0, 0.0, 1.0)
    )


def test_anchor_dictionary_round_trip() -> None:
    """InteractionAnchor应支持字典无损往返。"""

    original = build_anchor()
    restored = InteractionAnchor.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_anchor_is_json_serializable() -> None:
    """InteractionAnchor输出应可直接进入JSON。"""

    payload = build_anchor().to_dict()

    encoded = json.dumps(
        payload,
        sort_keys=True,
    )

    assert (
        '"interaction_type": "hydrogen_bond"'
        in encoded
    )

    assert (
        '"allowed_amino_acids": ["N", "Q", "S", "T"]'
        in encoded
    )


def test_target_atom_must_match_target_residue() -> None:
    """target_atom必须属于target_residue。"""

    with pytest.raises(ValueError):
        InteractionAnchor(
            anchor_id=AnchorId("anchor_mismatch_001"),
            target_residue=ResidueRef("A", 10),
            target_atom=AtomRef(
                residue=ResidueRef("A", 11),
                atom_name="OD1",
            ),
            interaction_type="hydrogen_bond",
            allowed_amino_acids=("N",),
            functional_atom_xyz=(1.0, 2.0, 3.0),
            orientation=(0.0, 0.0, 1.0),
            rotamer_id="rotamer_001",
            interaction_score=1.0,
            clash_score=0.0,
        )


@pytest.mark.parametrize(
    "amino_acids",
    [
        (),
        ("B",),
        ("N", "N"),
        ("ASN",),
    ],
)
def test_invalid_allowed_amino_acids(
    amino_acids: tuple[str, ...],
) -> None:
    """非法或重复氨基酸集合必须被拒绝。"""

    residue = ResidueRef("A", 10)

    with pytest.raises((TypeError, ValueError)):
        InteractionAnchor(
            anchor_id=AnchorId("anchor_invalid_aa"),
            target_residue=residue,
            target_atom=AtomRef(
                residue=residue,
                atom_name="OD1",
            ),
            interaction_type="hydrogen_bond",
            allowed_amino_acids=amino_acids,
            functional_atom_xyz=(1.0, 2.0, 3.0),
            orientation=(0.0, 0.0, 1.0),
            rotamer_id="rotamer_001",
            interaction_score=1.0,
            clash_score=0.0,
        )


def test_zero_orientation_is_rejected() -> None:
    """方向零向量没有几何意义，必须被拒绝。"""

    residue = ResidueRef("A", 10)

    with pytest.raises(ValueError):
        InteractionAnchor(
            anchor_id=AnchorId(
                "anchor_zero_orientation"
            ),
            target_residue=residue,
            target_atom=AtomRef(
                residue=residue,
                atom_name="OD1",
            ),
            interaction_type="hydrogen_bond",
            allowed_amino_acids=("N",),
            functional_atom_xyz=(1.0, 2.0, 3.0),
            orientation=(0.0, 0.0, 0.0),
            rotamer_id="rotamer_001",
            interaction_score=1.0,
            clash_score=0.0,
        )


@pytest.mark.parametrize(
    "coordinate",
    [
        (float("nan"), 0.0, 0.0),
        (float("inf"), 0.0, 0.0),
        (1.0, 2.0),
        (1.0, 2.0, 3.0, 4.0),
    ],
)
def test_invalid_coordinate_is_rejected(
    coordinate: tuple[float, ...],
) -> None:
    """坐标必须是长度为3的有限实数向量。"""

    residue = ResidueRef("A", 10)

    with pytest.raises((TypeError, ValueError)):
        InteractionAnchor(
            anchor_id=AnchorId(
                "anchor_invalid_coordinate"
            ),
            target_residue=residue,
            target_atom=AtomRef(
                residue=residue,
                atom_name="OD1",
            ),
            interaction_type="hydrogen_bond",
            allowed_amino_acids=("N",),
            functional_atom_xyz=coordinate,
            orientation=(0.0, 0.0, 1.0),
            rotamer_id="rotamer_001",
            interaction_score=1.0,
            clash_score=0.0,
        )


def test_negative_clash_score_is_rejected() -> None:
    """clash_score必须为非负数。"""

    residue = ResidueRef("A", 10)

    with pytest.raises(ValueError):
        InteractionAnchor(
            anchor_id=AnchorId(
                "anchor_negative_clash"
            ),
            target_residue=residue,
            target_atom=AtomRef(
                residue=residue,
                atom_name="OD1",
            ),
            interaction_type="hydrogen_bond",
            allowed_amino_acids=("N",),
            functional_atom_xyz=(1.0, 2.0, 3.0),
            orientation=(0.0, 0.0, 1.0),
            rotamer_id="rotamer_001",
            interaction_score=1.0,
            clash_score=-0.01,
        )


def test_schema_version_mismatch_is_rejected() -> None:
    """不能静默读取其他契约版本的锚点。"""

    payload = build_anchor().to_dict()
    payload["schema_version"] = "0.9.0"

    with pytest.raises(ValueError):
        InteractionAnchor.from_dict(payload)


def test_unknown_field_is_rejected() -> None:
    """未知字段不能被静默忽略。"""

    payload = build_anchor().to_dict()
    payload["unexpected_field"] = True

    with pytest.raises(ValueError):
        InteractionAnchor.from_dict(payload)


def test_example_yaml_matches_contract() -> None:
    """示例YAML必须能够通过正式数据契约。"""

    project_root = Path(__file__).resolve().parents[3]

    example_path = (
        project_root
        / "configs"
        / "schema"
        / "interaction_anchor.example.yaml"
    )

    with example_path.open(
        "r",
        encoding="utf-8",
    ) as handle:
        payload = yaml.safe_load(handle)

    anchor = InteractionAnchor.from_dict(payload)

    assert (
        str(anchor.anchor_id)
        == "anchor_A10_OD1_hbond_001"
    )

    assert (
        anchor.interaction_type
        is InteractionType.HYDROGEN_BOND
    )

    assert anchor.target_residue.compact == "A:10"
    assert anchor.target_atom.compact == "A:10/OD1"

    assert anchor.orientation == pytest.approx(
        (0.0, 0.0, 1.0)
    )
PY


# =====================================================================
# 7. 文件安装函数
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


update_known_file() {
    local BEFORE_FILE="$1"
    local AFTER_FILE="$2"
    local TARGET_FILE="$3"
    local LOGICAL_NAME="$4"

    if [ ! -e "$TARGET_FILE" ]; then
        STATUS=FAIL
        CONFLICT_COUNT=$((CONFLICT_COUNT + 1))

        echo "$LOGICAL_NAME missing" \
            >> "$REPORT/conflicting_files.txt"

    elif cmp -s "$AFTER_FILE" "$TARGET_FILE"; then
        UNCHANGED_COUNT=$((UNCHANGED_COUNT + 1))

        echo "$LOGICAL_NAME" \
            >> "$REPORT/unchanged_files.txt"

    elif cmp -s "$BEFORE_FILE" "$TARGET_FILE"; then
        cp "$TARGET_FILE" \
            "$REPORT/schema_init_before_update.py"

        cp "$AFTER_FILE" "$TARGET_FILE"
        COPY_RC=$?

        if [ "$COPY_RC" -eq 0 ]; then
            UPDATED_COUNT=$((UPDATED_COUNT + 1))

            echo "$LOGICAL_NAME" \
                >> "$REPORT/updated_files.txt"
        else
            STATUS=FAIL

            echo "$LOGICAL_NAME" \
                >> "$REPORT/copy_failures.txt"
        fi

    else
        STATUS=FAIL
        CONFLICT_COUNT=$((CONFLICT_COUNT + 1))

        cp "$TARGET_FILE" \
            "$CONFLICTS/schema_init.existing.py"

        cp "$AFTER_FILE" \
            "$CONFLICTS/schema_init.expected.py"

        echo "$LOGICAL_NAME content is not recognized" \
            >> "$REPORT/conflicting_files.txt"
    fi
}


# =====================================================================
# 8. 前置条件检查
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

# Stage 1A和Stage 1B的关键文件必须全部存在。
for REQUIRED_FILE in \
    "$PROJECT/pyproject.toml" \
    "$PROJECT/src/foldbindrl/__init__.py" \
    "$PROJECT/src/foldbindrl/version.py" \
    "$SCHEMA_ROOT/contract_version.py" \
    "$SCHEMA_ROOT/enums.py" \
    "$SCHEMA_ROOT/identifiers.py" \
    "$SCHEMA_ROOT/design_request.py" \
    "$SCHEMA_INIT_TARGET" \
    "$PROJECT/configs/schema/design_request.example.yaml" \
    "$PROJECT/tests/unit/schema/test_schema_foundations.py" \
    "$PROJECT/tests/unit/schema/test_design_request.py"
do
    if [ ! -s "$REQUIRED_FILE" ]; then
        STATUS=FAIL

        echo "MISSING_PREREQUISITE=$REQUIRED_FILE" \
            >> "$REPORT/preflight_errors.txt"
    fi
done

# 不允许出现容易混淆的schema/version.py。
if [ -e "$SCHEMA_ROOT/version.py" ]; then
    STATUS=FAIL

    echo "AMBIGUOUS_SCHEMA_VERSION_FILE_PRESENT=true" \
        >> "$REPORT/preflight_errors.txt"
fi


# =====================================================================
# 9. 安装Stage 1C文件
# =====================================================================

if [ "$STATUS" = PASS ]; then
    install_new_file \
        "$ANCHOR_STAGED" \
        "$ANCHOR_TARGET" \
        "src/foldbindrl/schema/interaction_anchor.py"

    install_new_file \
        "$EXAMPLE_STAGED" \
        "$EXAMPLE_TARGET" \
        "configs/schema/interaction_anchor.example.yaml"

    install_new_file \
        "$TEST_STAGED" \
        "$TEST_TARGET" \
        "tests/unit/schema/test_interaction_anchor.py"

    update_known_file \
        "$SCHEMA_INIT_BEFORE" \
        "$SCHEMA_INIT_AFTER" \
        "$SCHEMA_INIT_TARGET" \
        "src/foldbindrl/schema/__init__.py"
fi


# =====================================================================
# 10. Python语法检查
#
# 使用compile检查源码，不生成额外pyc文件。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$ANCHOR_TARGET" \
        "$SCHEMA_INIT_TARGET" \
        "$TEST_TARGET" <<'PY' \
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
# 11. 干净子进程导入验证
#
# schema包已经通过editable install映射到src目录，
# 新增同一包内的.py文件不需要再次执行pip install -e。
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

project_root = Path(sys.argv[1]).resolve()

result = {
    "ok": False,
    "module_file": None,
    "anchor_id": None,
    "interaction_type": None,
    "orientation": None,
    "inside_project": False,
    "error": None,
}

try:
    from foldbindrl.schema import (
        AnchorId,
        AtomRef,
        InteractionAnchor,
        ResidueRef,
    )

    import foldbindrl.schema.interaction_anchor as module

    module_file = Path(module.__file__).resolve()

    try:
        module_file.relative_to(project_root)
        inside_project = True
    except ValueError:
        inside_project = False

    residue = ResidueRef("A", 10)

    anchor = InteractionAnchor(
        anchor_id=AnchorId(
            "import_anchor_001"
        ),
        target_residue=residue,
        target_atom=AtomRef(
            residue=residue,
            atom_name="OD1",
        ),
        interaction_type="hydrogen_bond",
        allowed_amino_acids=("N", "Q"),
        functional_atom_xyz=(1.0, 2.0, 3.0),
        orientation=(0.0, 0.0, 2.0),
        rotamer_id="rotamer_import_001",
        interaction_score=1.0,
        clash_score=0.0,
    )

    result.update(
        {
            "module_file": str(module_file),
            "anchor_id": str(anchor.anchor_id),
            "interaction_type": (
                anchor.interaction_type.value
            ),
            "orientation": list(
                anchor.orientation
            ),
            "inside_project": inside_project,
            "ok": (
                inside_project
                and str(anchor.anchor_id)
                == "import_anchor_001"
                and anchor.orientation
                == (0.0, 0.0, 1.0)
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

raise SystemExit(0 if result["ok"] else 1)
PY
    ) > "$REPORT/import_verification.json" \
      2> "$REPORT/import_verification_error.log"

    IMPORT_VERIFY_RC=$?

    if [ "$IMPORT_VERIFY_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# =====================================================================
# 12. 运行全部schema单元测试
#
# 同时运行Stage 1A、1B和1C测试，确保新增对象没有破坏已有契约。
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
# 13. 输出精简摘要
# =====================================================================

if [ "$STATUS" = PASS ]; then
    INTERACTION_ANCHOR_READY=true
else
    INTERACTION_ANCHOR_READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 "$REPORT/pytest.log" 2>/dev/null
)

{
    echo "INTERACTION_ANCHOR_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "PYTHON=$PYTHON"
    echo "SCHEMA_VERSION=1.0.0-dev0"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UPDATED_FILE_COUNT=$UPDATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "SYNTAX_CHECK_RC=$SYNTAX_CHECK_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_SUMMARY=$TEST_SUMMARY"
    echo "INTERACTION_ANCHOR_READY=$INTERACTION_ANCHOR_READY"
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
