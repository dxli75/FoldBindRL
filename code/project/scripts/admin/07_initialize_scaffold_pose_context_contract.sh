#!/usr/bin/env bash
#
# FoldBindRL Stage 1E：ScaffoldPoseContext数据契约
# =================================================
#
# 本脚本建立：
#
#   src/foldbindrl/schema/scaffold_pose_context.py
#
# 其中定义：
#
#   RigidTransform
#       scaffold坐标系到receptor坐标系的刚体变换。
#
#   ContextGraphEdge
#       target patch图或跨界面图中的一条边。
#
#   ContextGraph
#       用于保存静态target-patch图和cross-interface图。
#
#   ScaffoldPoseContext
#       一个固定scaffold + 固定pose下的完整静态设计上下文。
#
# ScaffoldPoseContext包含：
#
#   context_id
#   scaffold
#   pose_transform
#   target_patch_graph
#   cross_interface_graph
#   interaction_opportunity
#   matched_anchor_ids
#   anchor_coverage
#   backbone_clash_score
#   shape_compatibility
#   residue_roles
#   legal_action_mask
#   admission_pass
#
# ---------------------------------------------------------------------
# 最重要的架构原则
# ---------------------------------------------------------------------
#
# 在一次MCTS搜索内部：
#
#   固定：
#       backbone
#       binder length
#       topology
#       scaffold
#       initial pose
#       interaction opportunity
#       legal action mask
#
#   可变化：
#       amino-acid sequence
#
# 因此ScaffoldPoseContext属于静态环境，
# 不应该复制到每一个MCTS node中。
#
# 后续MCTSState只需要通过context_id引用它。
#
# ---------------------------------------------------------------------
# L×20矩阵约定
# ---------------------------------------------------------------------
#
# interaction_opportunity和legal_action_mask都采用：
#
#   行：
#       1-based binder sequence position
#
#   列：
#       CANONICAL_AMINO_ACIDS
#
# 固定顺序：
#
#   A C D E F G H I K L M N P Q R S T V W Y
#
# 其中：
#
# interaction_opportunity[L][20]
#     表示在当前固定scaffold-pose环境下，
#     第i个序列位置放置某种氨基酸的“相互作用机会先验”。
#
# legal_action_mask[L][20]
#     表示MCTS是否允许该位置采用该氨基酸。
#
# interaction_opportunity是soft prior（软先验），
# 不是结构真值，也不是最终terminal reward。
#
# legal_action_mask是hard constraint（硬约束）。
#
# ---------------------------------------------------------------------
# 本阶段不会
# ---------------------------------------------------------------------
#
# 1. 真正执行pose sampling；
# 2. 计算interaction opportunity；
# 3. 计算backbone clash；
# 4. 计算shape compatibility；
# 5. 构建真实target patch graph；
# 6. 构建真实cross-interface graph；
# 7. 执行scaffold-pose admission gate；
# 8. 启动ESMFold、Boltz或PyRosetta；
# 9. 创建MCTS节点；
# 10. 修改旧FoldBindRL项目。
#
# 本脚本只建立数据合同和对应测试。
#
# ---------------------------------------------------------------------
# 文件安全规则
# ---------------------------------------------------------------------
#
# - 新文件不存在：创建；
# - 内容一致：不重复覆盖；
# - 内容不同：报告冲突；
# - schema/__init__.py只接受已知Stage 1D版本；
# - 不使用顶层set -e；
# - 不终止用户当前交互shell。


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
REPORT=/tmp/a_x/foldbindrl_next_scaffold_pose_context_$STAMP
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

CONTEXT_TARGET="$SCHEMA_ROOT/scaffold_pose_context.py"
SCHEMA_INIT_TARGET="$SCHEMA_ROOT/__init__.py"

EXAMPLE_TARGET="$PROJECT/configs/schema/scaffold_pose_context.example.yaml"
TEST_TARGET="$PROJECT/tests/unit/schema/test_scaffold_pose_context.py"

CONTEXT_STAGED="$STAGED/src/foldbindrl/schema/scaffold_pose_context.py"
SCHEMA_INIT_BEFORE="$STAGED/src/foldbindrl/schema/__init__.before.py"
SCHEMA_INIT_AFTER="$STAGED/src/foldbindrl/schema/__init__.after.py"
EXAMPLE_STAGED="$STAGED/configs/schema/scaffold_pose_context.example.yaml"
TEST_STAGED="$STAGED/tests/unit/schema/test_scaffold_pose_context.py"


# =====================================================================
# 2. 生成ScaffoldPoseContext数据契约
# =====================================================================

cat > "$CONTEXT_STAGED" <<'PY'
"""
FoldBindRL骨架—姿态设计上下文数据契约。

ScaffoldPoseContext表示：

    一个固定ScaffoldRecord
    +
    一个固定刚体pose
    +
    一个固定target patch环境

所形成的静态设计环境。

它是MCTS搜索与结构环境之间的关键边界。

MCTS节点本身不应该复制这里保存的大型静态信息，
而只通过context_id进行引用。

数据流
------
ScaffoldRecord
      +
target interaction field
      +
rigid-body pose sampling
      ↓
scaffold-pose matching
      ↓
admission gate
      ↓
ScaffoldPoseContext
      ↓
seed generation
      ↓
policy-value guided MCTS

矩阵坐标体系
------------
两个L×20矩阵：

    interaction_opportunity
    legal_action_mask

行索引对应binder的1-based sequence position。

列顺序严格使用：

    A C D E F G H I K L M N P Q R S T V W Y

即CANONICAL_AMINO_ACIDS。

注意
----
interaction_opportunity只是soft prior（软先验）。

它不能被解释为：

    真实复合物结构
    最终界面接触
    Boltz结果
    PyRosetta能量
    terminal reward

真正的终端结构评价属于后续evaluators。
"""

from __future__ import annotations

import math
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from .contract_version import SCHEMA_VERSION
from .enums import ResidueRole
from .identifiers import (
    AnchorId,
    ContextId,
    require_identifier,
)
from .interaction_anchor import (
    CANONICAL_AMINO_ACIDS,
)
from .scaffold_record import ScaffoldRecord


AMINO_ACID_COUNT = len(CANONICAL_AMINO_ACIDS)

_AMINO_ACID_TO_COLUMN = {
    amino_acid: index
    for index, amino_acid in enumerate(
        CANONICAL_AMINO_ACIDS
    )
}


# =====================================================================
# 通用校验
# =====================================================================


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
    """拒绝未知字段，避免配置拼写错误被静默忽略。"""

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


def _require_finite_real(
    value: Any,
    *,
    field_name: str,
    minimum: float | None = None,
    maximum: float | None = None,
) -> float:
    """校验有限实数并应用可选上下界。"""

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
    """规范化长度为3的有限浮点向量。"""

    if isinstance(value, (str, bytes)) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            f"{field_name} must be a sequence"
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


# =====================================================================
# 刚体变换
# =====================================================================


@dataclass(frozen=True, slots=True)
class RigidTransform:
    """
    scaffold坐标系到receptor坐标系的刚体变换。

    定义：

        x_receptor = R @ x_scaffold + t

    rotation_matrix
        3×3旋转矩阵。

    translation_xyz
        三维平移向量，单位Å。

    旋转矩阵必须：
    - 行向量单位长度；
    - 行之间正交；
    - determinant约等于+1。

    这可以阻止scale、reflection或shear被错误当作刚体pose。
    """

    rotation_matrix: tuple[
        tuple[float, float, float],
        tuple[float, float, float],
        tuple[float, float, float],
    ]

    translation_xyz: tuple[
        float,
        float,
        float,
    ]

    def __post_init__(self) -> None:
        """规范化并验证刚体变换。"""

        if isinstance(
            self.rotation_matrix,
            (str, bytes),
        ) or not isinstance(
            self.rotation_matrix,
            Sequence,
        ):
            raise TypeError(
                "rotation_matrix must be a 3x3 sequence"
            )

        if len(self.rotation_matrix) != 3:
            raise ValueError(
                "rotation_matrix must contain exactly 3 rows"
            )

        rows = tuple(
            _normalize_vector3(
                row,
                field_name=(
                    f"rotation_matrix[{index}]"
                ),
            )
            for index, row in enumerate(
                self.rotation_matrix
            )
        )

        # 检查每个row的长度是否约等于1。
        for index, row in enumerate(rows):
            norm = math.sqrt(
                sum(
                    component * component
                    for component in row
                )
            )

            if not math.isclose(
                norm,
                1.0,
                rel_tol=0.0,
                abs_tol=1.0e-5,
            ):
                raise ValueError(
                    "rotation_matrix row "
                    f"{index} is not unit length"
                )

        # 检查三行两两正交。
        for first in range(3):
            for second in range(
                first + 1,
                3,
            ):
                dot = sum(
                    rows[first][axis]
                    * rows[second][axis]
                    for axis in range(3)
                )

                if not math.isclose(
                    dot,
                    0.0,
                    rel_tol=0.0,
                    abs_tol=1.0e-5,
                ):
                    raise ValueError(
                        "rotation_matrix rows are not orthogonal"
                    )

        # 三阶矩阵determinant。
        determinant = (
            rows[0][0]
            * (
                rows[1][1] * rows[2][2]
                - rows[1][2] * rows[2][1]
            )
            - rows[0][1]
            * (
                rows[1][0] * rows[2][2]
                - rows[1][2] * rows[2][0]
            )
            + rows[0][2]
            * (
                rows[1][0] * rows[2][1]
                - rows[1][1] * rows[2][0]
            )
        )

        if not math.isclose(
            determinant,
            1.0,
            rel_tol=0.0,
            abs_tol=1.0e-5,
        ):
            raise ValueError(
                "rotation_matrix determinant must be +1"
            )

        translation = _normalize_vector3(
            self.translation_xyz,
            field_name="translation_xyz",
        )

        object.__setattr__(
            self,
            "rotation_matrix",
            rows,
        )

        object.__setattr__(
            self,
            "translation_xyz",
            translation,
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "rotation_matrix": [
                list(row)
                for row in self.rotation_matrix
            ],
            "translation_xyz": list(
                self.translation_xyz
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "RigidTransform":
        """从字典构建刚体变换。"""

        data = _require_mapping(
            data,
            field_name="pose_transform",
        )

        allowed_keys = {
            "rotation_matrix",
            "translation_xyz",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="RigidTransform",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="RigidTransform",
        )

        return cls(
            rotation_matrix=data[
                "rotation_matrix"
            ],
            translation_xyz=data[
                "translation_xyz"
            ],
        )


# =====================================================================
# 静态图结构
# =====================================================================


@dataclass(frozen=True, slots=True, order=True)
class ContextGraphEdge:
    """
    ScaffoldPoseContext静态图中的一条边。

    source_id / target_id
        图节点ID。

    edge_type
        边类别，例如：
            spatial_contact
            patch_neighbor
            cross_interface_candidate

    distance_angstrom
        两节点代表空间对象之间的距离。

    weight
        非负边权重。
    """

    source_id: str
    target_id: str
    edge_type: str
    distance_angstrom: float
    weight: float = 1.0

    def __post_init__(self) -> None:
        """验证图边。"""

        source_id = require_identifier(
            self.source_id,
            field_name="source_id",
        )

        target_id = require_identifier(
            self.target_id,
            field_name="target_id",
        )

        if source_id == target_id:
            raise ValueError(
                "ContextGraphEdge must not be a self-edge"
            )

        edge_type = require_identifier(
            self.edge_type,
            field_name="edge_type",
        )

        distance = _require_finite_real(
            self.distance_angstrom,
            field_name="distance_angstrom",
            minimum=0.0,
        )

        weight = _require_finite_real(
            self.weight,
            field_name="weight",
            minimum=0.0,
        )

        object.__setattr__(
            self,
            "source_id",
            source_id,
        )

        object.__setattr__(
            self,
            "target_id",
            target_id,
        )

        object.__setattr__(
            self,
            "edge_type",
            edge_type,
        )

        object.__setattr__(
            self,
            "distance_angstrom",
            distance,
        )

        object.__setattr__(
            self,
            "weight",
            weight,
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为普通字典。"""

        return {
            "source_id": self.source_id,
            "target_id": self.target_id,
            "edge_type": self.edge_type,
            "distance_angstrom": (
                self.distance_angstrom
            ),
            "weight": self.weight,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ContextGraphEdge":
        """从字典构建图边。"""

        data = _require_mapping(
            data,
            field_name="graph_edge",
        )

        allowed_keys = {
            "source_id",
            "target_id",
            "edge_type",
            "distance_angstrom",
            "weight",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="ContextGraphEdge",
        )

        _require_keys(
            data,
            required_keys={
                "source_id",
                "target_id",
                "edge_type",
                "distance_angstrom",
            },
            object_name="ContextGraphEdge",
        )

        return cls(
            source_id=data["source_id"],
            target_id=data["target_id"],
            edge_type=data["edge_type"],
            distance_angstrom=data[
                "distance_angstrom"
            ],
            weight=data.get(
                "weight",
                1.0,
            ),
        )


@dataclass(frozen=True, slots=True)
class ContextGraph:
    """
    ScaffoldPoseContext中的静态轻量图。

    target_patch_graph
        表示靶点patch内部的静态邻接关系。

    cross_interface_graph
        表示当前固定scaffold-pose下，
        binder位置与target节点之间的候选跨界面关系。

    ContextGraph不保存神经网络tensor，
    只保存可复现、可序列化的基础图结构。
    """

    graph_id: str
    node_ids: tuple[str, ...]
    edges: tuple[ContextGraphEdge, ...]
    directed: bool = False

    def __post_init__(self) -> None:
        """验证节点、边和图一致性。"""

        graph_id = require_identifier(
            self.graph_id,
            field_name="graph_id",
        )

        if isinstance(
            self.node_ids,
            (str, bytes),
        ) or not isinstance(
            self.node_ids,
            Sequence,
        ):
            raise TypeError(
                "node_ids must be a sequence"
            )

        if not self.node_ids:
            raise ValueError(
                "node_ids must not be empty"
            )

        normalized_nodes: list[str] = []
        seen_nodes: set[str] = set()

        for index, node_id in enumerate(
            self.node_ids
        ):
            normalized = require_identifier(
                node_id,
                field_name=f"node_ids[{index}]",
            )

            if normalized in seen_nodes:
                raise ValueError(
                    "duplicate graph node_id: "
                    f"{normalized!r}"
                )

            seen_nodes.add(normalized)
            normalized_nodes.append(normalized)

        if isinstance(
            self.edges,
            (str, bytes),
        ) or not isinstance(
            self.edges,
            Sequence,
        ):
            raise TypeError(
                "edges must be a sequence"
            )

        normalized_edges: list[
            ContextGraphEdge
        ] = []

        seen_edges: set[
            tuple[str, str, str]
        ] = set()

        for index, edge_value in enumerate(
            self.edges
        ):
            if isinstance(
                edge_value,
                ContextGraphEdge,
            ):
                edge = edge_value

            elif isinstance(
                edge_value,
                Mapping,
            ):
                edge = (
                    ContextGraphEdge.from_dict(
                        edge_value
                    )
                )

            else:
                raise TypeError(
                    f"edges[{index}] must be "
                    "ContextGraphEdge or mapping"
                )

            if (
                edge.source_id not in seen_nodes
                or edge.target_id not in seen_nodes
            ):
                raise ValueError(
                    "graph edge endpoint is not present "
                    "in node_ids"
                )

            if self.directed:
                key = (
                    edge.source_id,
                    edge.target_id,
                    edge.edge_type,
                )
            else:
                first, second = sorted(
                    (
                        edge.source_id,
                        edge.target_id,
                    )
                )

                key = (
                    first,
                    second,
                    edge.edge_type,
                )

            if key in seen_edges:
                raise ValueError(
                    "duplicate graph edge: "
                    f"{key!r}"
                )

            seen_edges.add(key)
            normalized_edges.append(edge)

        if not isinstance(
            self.directed,
            bool,
        ):
            raise TypeError(
                "directed must be bool"
            )

        object.__setattr__(
            self,
            "graph_id",
            graph_id,
        )

        object.__setattr__(
            self,
            "node_ids",
            tuple(normalized_nodes),
        )

        object.__setattr__(
            self,
            "edges",
            tuple(normalized_edges),
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "graph_id": self.graph_id,
            "node_ids": list(self.node_ids),
            "edges": [
                edge.to_dict()
                for edge in self.edges
            ],
            "directed": self.directed,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ContextGraph":
        """从字典构建图。"""

        data = _require_mapping(
            data,
            field_name="context_graph",
        )

        allowed_keys = {
            "graph_id",
            "node_ids",
            "edges",
            "directed",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="ContextGraph",
        )

        _require_keys(
            data,
            required_keys={
                "graph_id",
                "node_ids",
                "edges",
            },
            object_name="ContextGraph",
        )

        return cls(
            graph_id=data["graph_id"],
            node_ids=data["node_ids"],
            edges=data["edges"],
            directed=data.get(
                "directed",
                False,
            ),
        )


# =====================================================================
# L×20矩阵校验
# =====================================================================


def _normalize_opportunity_matrix(
    value: Sequence[Sequence[float]],
    *,
    length: int,
) -> tuple[tuple[float, ...], ...]:
    """
    规范化interaction opportunity矩阵。

    shape必须严格为：

        [length, 20]

    分值只要求是有限实数，不在schema层限制正负或范围。
    """

    if isinstance(
        value,
        (str, bytes),
    ) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "interaction_opportunity must be a sequence"
        )

    if len(value) != length:
        raise ValueError(
            "interaction_opportunity row count "
            f"must equal scaffold length {length}"
        )

    rows: list[tuple[float, ...]] = []

    for row_index, row in enumerate(value):
        if isinstance(
            row,
            (str, bytes),
        ) or not isinstance(
            row,
            Sequence,
        ):
            raise TypeError(
                "interaction_opportunity"
                f"[{row_index}] must be a sequence"
            )

        if len(row) != AMINO_ACID_COUNT:
            raise ValueError(
                "interaction_opportunity"
                f"[{row_index}] must contain "
                f"{AMINO_ACID_COUNT} columns"
            )

        normalized_row = tuple(
            _require_finite_real(
                item,
                field_name=(
                    "interaction_opportunity"
                    f"[{row_index}][{column_index}]"
                ),
            )
            for column_index, item in enumerate(
                row
            )
        )

        rows.append(normalized_row)

    return tuple(rows)


def _normalize_action_mask(
    value: Sequence[Sequence[bool]],
    *,
    sequence: str,
) -> tuple[tuple[bool, ...], ...]:
    """
    规范化L×20合法动作mask。

    额外保证：
    - 每个位置至少有一个合法氨基酸；
    - scaffold当前父序列氨基酸在该位置必须合法。

    因此FIXED位置可以表示为：
        只有当前氨基酸为True。
    """

    length = len(sequence)

    if isinstance(
        value,
        (str, bytes),
    ) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "legal_action_mask must be a sequence"
        )

    if len(value) != length:
        raise ValueError(
            "legal_action_mask row count "
            f"must equal scaffold length {length}"
        )

    rows: list[tuple[bool, ...]] = []

    for row_index, row in enumerate(value):
        if isinstance(
            row,
            (str, bytes),
        ) or not isinstance(
            row,
            Sequence,
        ):
            raise TypeError(
                f"legal_action_mask[{row_index}] "
                "must be a sequence"
            )

        if len(row) != AMINO_ACID_COUNT:
            raise ValueError(
                f"legal_action_mask[{row_index}] "
                f"must contain {AMINO_ACID_COUNT} columns"
            )

        normalized_row: list[bool] = []

        for column_index, item in enumerate(
            row
        ):
            if not isinstance(item, bool):
                raise TypeError(
                    "legal_action_mask"
                    f"[{row_index}][{column_index}] "
                    "must be bool"
                )

            normalized_row.append(item)

        if not any(normalized_row):
            raise ValueError(
                "each legal_action_mask row must "
                "contain at least one True"
            )

        native_amino_acid = sequence[
            row_index
        ]

        native_column = (
            _AMINO_ACID_TO_COLUMN[
                native_amino_acid
            ]
        )

        if not normalized_row[
            native_column
        ]:
            raise ValueError(
                "native scaffold amino acid must "
                "remain legal at every position; "
                f"position={row_index + 1}, "
                f"amino_acid={native_amino_acid}"
            )

        rows.append(
            tuple(normalized_row)
        )

    return tuple(rows)


def _normalize_residue_roles(
    value: Sequence[ResidueRole | str],
    *,
    length: int,
) -> tuple[ResidueRole, ...]:
    """规范化每个binder位置的设计角色。"""

    if isinstance(
        value,
        (str, bytes),
    ) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "residue_roles must be a sequence"
        )

    if len(value) != length:
        raise ValueError(
            "residue_roles length must equal "
            f"scaffold length {length}"
        )

    roles: list[ResidueRole] = []

    for index, item in enumerate(value):
        if isinstance(
            item,
            ResidueRole,
        ):
            role = item

        elif isinstance(item, str):
            try:
                role = ResidueRole(
                    item.strip()
                )
            except ValueError as exc:
                raise ValueError(
                    "unsupported residue role at "
                    f"position {index + 1}: {item!r}"
                ) from exc

        else:
            raise TypeError(
                f"residue_roles[{index}] must be "
                "ResidueRole or str"
            )

        roles.append(role)

    return tuple(roles)


def _normalize_anchor_ids(
    value: Sequence[str],
) -> tuple[AnchorId, ...]:
    """规范化已匹配InteractionAnchor ID集合。"""

    if isinstance(
        value,
        (str, bytes),
    ) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "matched_anchor_ids must be a sequence"
        )

    anchors: list[AnchorId] = []
    seen: set[str] = set()

    for index, item in enumerate(value):
        normalized = require_identifier(
            item,
            field_name=(
                f"matched_anchor_ids[{index}]"
            ),
        )

        if normalized in seen:
            raise ValueError(
                "matched_anchor_ids contains duplicate: "
                f"{normalized!r}"
            )

        seen.add(normalized)

        anchors.append(
            AnchorId(normalized)
        )

    return tuple(anchors)


# =====================================================================
# ScaffoldPoseContext
# =====================================================================


@dataclass(frozen=True, slots=True)
class ScaffoldPoseContext:
    """
    固定scaffold + 固定pose的静态设计上下文。

    这是MCTS真正依赖的静态结构环境。

    字段
    ----
    context_id
        当前scaffold-pose上下文的稳定ID。

    scaffold
        对应ScaffoldRecord。

    pose_transform
        scaffold坐标到受体坐标的刚体变换。

    target_patch_graph
        target patch内部静态图。

    cross_interface_graph
        当前pose下binder与target之间的候选跨界面图。

    interaction_opportunity
        shape=[L,20]的soft interaction prior。

    matched_anchor_ids
        当前scaffold-pose匹配到的InteractionAnchor ID。

    anchor_coverage
        已覆盖target interaction anchors的比例，范围0~1。

    backbone_clash_score
        当前固定骨架姿态的backbone clash指标。
        必须为非负有限实数。

    shape_compatibility
        当前scaffold-pose形状匹配指标，范围0~1。

    residue_roles
        每个binder位置在当前上下文中的设计角色。

    legal_action_mask
        shape=[L,20]的MCTS硬动作约束。

    admission_pass
        当前scaffold-pose是否通过admission gate。
    """

    context_id: ContextId

    scaffold: ScaffoldRecord

    pose_transform: RigidTransform

    target_patch_graph: ContextGraph

    cross_interface_graph: ContextGraph

    interaction_opportunity: tuple[
        tuple[float, ...],
        ...,
    ]

    matched_anchor_ids: tuple[
        AnchorId,
        ...,
    ]

    anchor_coverage: float

    backbone_clash_score: float

    shape_compatibility: float

    residue_roles: tuple[
        ResidueRole,
        ...,
    ]

    legal_action_mask: tuple[
        tuple[bool, ...],
        ...,
    ]

    admission_pass: bool

    def __post_init__(self) -> None:
        """执行上下文的完整静态一致性检查。"""

        context_id = ContextId(
            require_identifier(
                self.context_id,
                field_name="context_id",
            )
        )

        if isinstance(
            self.scaffold,
            ScaffoldRecord,
        ):
            scaffold = self.scaffold

        elif isinstance(
            self.scaffold,
            Mapping,
        ):
            scaffold = ScaffoldRecord.from_dict(
                self.scaffold
            )

        else:
            raise TypeError(
                "scaffold must be ScaffoldRecord or mapping"
            )

        if isinstance(
            self.pose_transform,
            RigidTransform,
        ):
            pose_transform = self.pose_transform

        elif isinstance(
            self.pose_transform,
            Mapping,
        ):
            pose_transform = RigidTransform.from_dict(
                self.pose_transform
            )

        else:
            raise TypeError(
                "pose_transform must be "
                "RigidTransform or mapping"
            )

        if isinstance(
            self.target_patch_graph,
            ContextGraph,
        ):
            target_patch_graph = (
                self.target_patch_graph
            )

        elif isinstance(
            self.target_patch_graph,
            Mapping,
        ):
            target_patch_graph = ContextGraph.from_dict(
                self.target_patch_graph
            )

        else:
            raise TypeError(
                "target_patch_graph must be "
                "ContextGraph or mapping"
            )

        if isinstance(
            self.cross_interface_graph,
            ContextGraph,
        ):
            cross_interface_graph = (
                self.cross_interface_graph
            )

        elif isinstance(
            self.cross_interface_graph,
            Mapping,
        ):
            cross_interface_graph = ContextGraph.from_dict(
                self.cross_interface_graph
            )

        else:
            raise TypeError(
                "cross_interface_graph must be "
                "ContextGraph or mapping"
            )

        interaction_opportunity = (
            _normalize_opportunity_matrix(
                self.interaction_opportunity,
                length=scaffold.length,
            )
        )

        matched_anchor_ids = (
            _normalize_anchor_ids(
                self.matched_anchor_ids
            )
        )

        anchor_coverage = _require_finite_real(
            self.anchor_coverage,
            field_name="anchor_coverage",
            minimum=0.0,
            maximum=1.0,
        )

        backbone_clash_score = (
            _require_finite_real(
                self.backbone_clash_score,
                field_name="backbone_clash_score",
                minimum=0.0,
            )
        )

        shape_compatibility = (
            _require_finite_real(
                self.shape_compatibility,
                field_name="shape_compatibility",
                minimum=0.0,
                maximum=1.0,
            )
        )

        residue_roles = (
            _normalize_residue_roles(
                self.residue_roles,
                length=scaffold.length,
            )
        )

        legal_action_mask = (
            _normalize_action_mask(
                self.legal_action_mask,
                sequence=scaffold.sequence,
            )
        )

        if not isinstance(
            self.admission_pass,
            bool,
        ):
            raise TypeError(
                "admission_pass must be bool"
            )

        # 没有匹配锚点时，coverage必须为0。
        if (
            not matched_anchor_ids
            and anchor_coverage != 0.0
        ):
            raise ValueError(
                "anchor_coverage must be 0 when "
                "matched_anchor_ids is empty"
            )

        # 已通过admission的上下文至少应该实现一个anchor匹配。
        if self.admission_pass:
            if not matched_anchor_ids:
                raise ValueError(
                    "admission_pass=True requires "
                    "at least one matched anchor"
                )

            if anchor_coverage <= 0.0:
                raise ValueError(
                    "admission_pass=True requires "
                    "anchor_coverage > 0"
                )

            if not cross_interface_graph.edges:
                raise ValueError(
                    "admission_pass=True requires "
                    "at least one cross-interface edge"
                )

        object.__setattr__(
            self,
            "context_id",
            context_id,
        )

        object.__setattr__(
            self,
            "scaffold",
            scaffold,
        )

        object.__setattr__(
            self,
            "pose_transform",
            pose_transform,
        )

        object.__setattr__(
            self,
            "target_patch_graph",
            target_patch_graph,
        )

        object.__setattr__(
            self,
            "cross_interface_graph",
            cross_interface_graph,
        )

        object.__setattr__(
            self,
            "interaction_opportunity",
            interaction_opportunity,
        )

        object.__setattr__(
            self,
            "matched_anchor_ids",
            matched_anchor_ids,
        )

        object.__setattr__(
            self,
            "anchor_coverage",
            anchor_coverage,
        )

        object.__setattr__(
            self,
            "backbone_clash_score",
            backbone_clash_score,
        )

        object.__setattr__(
            self,
            "shape_compatibility",
            shape_compatibility,
        )

        object.__setattr__(
            self,
            "residue_roles",
            residue_roles,
        )

        object.__setattr__(
            self,
            "legal_action_mask",
            legal_action_mask,
        )

    @property
    def schema_version(self) -> str:
        """返回当前数据契约版本。"""

        return SCHEMA_VERSION

    @property
    def length(self) -> int:
        """返回binder长度。"""

        return self.scaffold.length

    def allowed_amino_acids_at(
        self,
        position: int,
    ) -> tuple[str, ...]:
        """
        返回指定1-based序列位置允许的氨基酸。

        这是legal_action_mask的便捷只读接口。
        """

        if isinstance(position, bool) or not isinstance(
            position,
            int,
        ):
            raise TypeError(
                "position must be int and must not be bool"
            )

        if position < 1 or position > self.length:
            raise ValueError(
                f"position must be within 1..{self.length}"
            )

        row = self.legal_action_mask[
            position - 1
        ]

        return tuple(
            amino_acid
            for amino_acid, allowed in zip(
                CANONICAL_AMINO_ACIDS,
                row,
                strict=True,
            )
            if allowed
        )

    def opportunity_at(
        self,
        position: int,
        amino_acid: str,
    ) -> float:
        """
        查询指定1-based位置和氨基酸的interaction opportunity。
        """

        if isinstance(position, bool) or not isinstance(
            position,
            int,
        ):
            raise TypeError(
                "position must be int and must not be bool"
            )

        if position < 1 or position > self.length:
            raise ValueError(
                f"position must be within 1..{self.length}"
            )

        if not isinstance(
            amino_acid,
            str,
        ):
            raise TypeError(
                "amino_acid must be str"
            )

        normalized = amino_acid.strip().upper()

        if normalized not in _AMINO_ACID_TO_COLUMN:
            raise ValueError(
                "amino_acid must be a canonical "
                "one-letter amino-acid code"
            )

        column = _AMINO_ACID_TO_COLUMN[
            normalized
        ]

        return self.interaction_opportunity[
            position - 1
        ][column]

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "schema_version": SCHEMA_VERSION,
            "context_id": str(self.context_id),
            "scaffold": self.scaffold.to_dict(),
            "pose_transform": (
                self.pose_transform.to_dict()
            ),
            "target_patch_graph": (
                self.target_patch_graph.to_dict()
            ),
            "cross_interface_graph": (
                self.cross_interface_graph.to_dict()
            ),
            "interaction_opportunity": [
                list(row)
                for row in self.interaction_opportunity
            ],
            "matched_anchor_ids": [
                str(anchor_id)
                for anchor_id in self.matched_anchor_ids
            ],
            "anchor_coverage": self.anchor_coverage,
            "backbone_clash_score": (
                self.backbone_clash_score
            ),
            "shape_compatibility": (
                self.shape_compatibility
            ),
            "residue_roles": [
                role.value
                for role in self.residue_roles
            ],
            "legal_action_mask": [
                list(row)
                for row in self.legal_action_mask
            ],
            "admission_pass": self.admission_pass,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ScaffoldPoseContext":
        """从JSON/YAML兼容字典恢复完整上下文。"""

        data = _require_mapping(
            data,
            field_name="scaffold_pose_context",
        )

        allowed_keys = {
            "schema_version",
            "context_id",
            "scaffold",
            "pose_transform",
            "target_patch_graph",
            "cross_interface_graph",
            "interaction_opportunity",
            "matched_anchor_ids",
            "anchor_coverage",
            "backbone_clash_score",
            "shape_compatibility",
            "residue_roles",
            "legal_action_mask",
            "admission_pass",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="ScaffoldPoseContext",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="ScaffoldPoseContext",
        )

        if data["schema_version"] != SCHEMA_VERSION:
            raise ValueError(
                "unsupported schema_version: "
                f"{data['schema_version']!r}; "
                f"expected {SCHEMA_VERSION!r}"
            )

        return cls(
            context_id=ContextId(
                data["context_id"]
            ),
            scaffold=ScaffoldRecord.from_dict(
                data["scaffold"]
            ),
            pose_transform=RigidTransform.from_dict(
                data["pose_transform"]
            ),
            target_patch_graph=ContextGraph.from_dict(
                data["target_patch_graph"]
            ),
            cross_interface_graph=ContextGraph.from_dict(
                data["cross_interface_graph"]
            ),
            interaction_opportunity=data[
                "interaction_opportunity"
            ],
            matched_anchor_ids=data[
                "matched_anchor_ids"
            ],
            anchor_coverage=data[
                "anchor_coverage"
            ],
            backbone_clash_score=data[
                "backbone_clash_score"
            ],
            shape_compatibility=data[
                "shape_compatibility"
            ],
            residue_roles=data[
                "residue_roles"
            ],
            legal_action_mask=data[
                "legal_action_mask"
            ],
            admission_pass=data[
                "admission_pass"
            ],
        )


__all__ = [
    "AMINO_ACID_COUNT",
    "RigidTransform",
    "ContextGraphEdge",
    "ContextGraph",
    "ScaffoldPoseContext",
]
PY


# =====================================================================
# 3. Stage 1D预期schema/__init__.py
#
# 这是Stage 1D完成后的标准状态。
# 只有与该内容一致时才允许受控更新。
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
from .scaffold_record import (
    ScaffoldRecord,
    SecondaryStructureClass,
    SecondaryStructureSegment,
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
    "SecondaryStructureClass",
    "SecondaryStructureSegment",
    "ScaffoldRecord",
]
PY


# =====================================================================
# 4. Stage 1E更新后的schema/__init__.py
# =====================================================================

cat > "$SCHEMA_INIT_AFTER" <<'PY'
"""
FoldBindRL公共数据契约。

当前正式数据对象分为四层：

基础契约
--------
- 数据契约版本；
- 稳定枚举；
- 业务对象ID；
- ResidueRef；
- AtomRef。

设计请求
--------
- ReceptorSpec；
- TargetPatchSpec；
- BinderSpec；
- ComputeBudget；
- DesignRequest。

靶点和骨架基础对象
------------------
- InteractionAnchor；
- SecondaryStructureSegment；
- ScaffoldRecord。

骨架—姿态静态设计上下文
------------------------
- RigidTransform；
- ContextGraphEdge；
- ContextGraph；
- ScaffoldPoseContext。

后续将加入MCTSState和TerminalEvaluation。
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
from .scaffold_pose_context import (
    AMINO_ACID_COUNT,
    ContextGraph,
    ContextGraphEdge,
    RigidTransform,
    ScaffoldPoseContext,
)
from .scaffold_record import (
    ScaffoldRecord,
    SecondaryStructureClass,
    SecondaryStructureSegment,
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
    "SecondaryStructureClass",
    "SecondaryStructureSegment",
    "ScaffoldRecord",
    "AMINO_ACID_COUNT",
    "RigidTransform",
    "ContextGraphEdge",
    "ContextGraph",
    "ScaffoldPoseContext",
]
PY


# =====================================================================
# 5. ScaffoldPoseContext YAML示例
#
# 为避免示例文件出现58×20的大型矩阵，
# 这里使用一个4 aa纯示意骨架。
#
# 它只测试数据格式，不代表正式HHH设计骨架。
# =====================================================================

cat > "$EXAMPLE_STAGED" <<'YAML'
# FoldBindRL ScaffoldPoseContext示例
#
# 这是结构化数据契约示例，不是真实设计结果。
#
# interaction_opportunity与legal_action_mask的列顺序固定为：
#
# A C D E F G H I K L M N P Q R S T V W Y
#
# 当前示例binder只有4 aa，用于保持示例文件可读。

schema_version: "1.0.0-dev0"

context_id: "example_context_pose_001"

scaffold:
  schema_version: "1.0.0-dev0"
  scaffold_id: "example_scaffold_4aa"
  sequence: "ACDE"
  length: 4
  topology_class: "TEST"
  topology_fingerprint: "TEST.v1"
  structure_path: "resources/scaffold_library/normalized/example_4aa.cif"

  sse_segments:
    - segment_id: "H1"
      sse_class: "helix"
      start_position: 1
      end_position: 4

  core_positions:
    - 1

  surface_positions:
    - 2
    - 3
    - 4

  structure_cluster: "test_cluster_001"
  source_category: "GENERIC_MONOMER"

  provenance_hash: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

# 该变换表示：
# x_receptor = R @ x_scaffold + t
pose_transform:
  rotation_matrix:
    - [1.0, 0.0, 0.0]
    - [0.0, 1.0, 0.0]
    - [0.0, 0.0, 1.0]

  translation_xyz:
    - 5.0
    - -2.0
    - 1.0

target_patch_graph:
  graph_id: "target_patch_graph_001"

  node_ids:
    - "A:10"
    - "A:11"

  edges:
    - source_id: "A:10"
      target_id: "A:11"
      edge_type: "patch_neighbor"
      distance_angstrom: 5.2
      weight: 1.0

  directed: false

cross_interface_graph:
  graph_id: "cross_interface_graph_001"

  node_ids:
    - "A:10"
    - "A:11"
    - "binder:2"
    - "binder:3"

  edges:
    - source_id: "binder:2"
      target_id: "A:10"
      edge_type: "cross_interface_candidate"
      distance_angstrom: 4.1
      weight: 0.9

    - source_id: "binder:3"
      target_id: "A:11"
      edge_type: "cross_interface_candidate"
      distance_angstrom: 4.6
      weight: 0.8

  directed: false

# shape = [4, 20]
#
# 每行对应一个binder位置；
# 每列按固定20种氨基酸顺序。
interaction_opportunity:
  - [0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00, 0.00]
  - [0.10, 0.20, 0.10, 0.10, 0.30, 0.10, 0.20, 0.15, 0.10, 0.25, 0.20, 0.35, 0.05, 0.40, 0.15, 0.30, 0.25, 0.20, 0.35, 0.25]
  - [0.10, 0.05, 0.45, 0.40, 0.05, 0.10, 0.20, 0.05, 0.30, 0.05, 0.05, 0.35, 0.05, 0.30, 0.25, 0.20, 0.20, 0.05, 0.05, 0.05]
  - [0.05, 0.05, 0.35, 0.45, 0.05, 0.10, 0.20, 0.05, 0.30, 0.05, 0.05, 0.25, 0.05, 0.35, 0.25, 0.15, 0.20, 0.05, 0.05, 0.05]

matched_anchor_ids:
  - "anchor_A10_OD1_hbond_001"

anchor_coverage: 0.50

backbone_clash_score: 0.00

shape_compatibility: 0.82

residue_roles:
  - "fixed"
  - "interface"
  - "interface"
  - "support"

# shape = [4, 20]
#
# True代表该位置允许使用对应氨基酸。
#
# 第1位为FIXED，因此只有父序列A允许。
legal_action_mask:
  - [true,  false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false, false]
  - [false, true,  false, false, false, false, false, false, false, false, false, false, false, false, false, true,  false, false, false, false]
  - [false, false, true,  true,  false, false, false, false, false, false, false, true,  false, true,  false, false, false, false, false, false]
  - [false, false, true,  true,  false, false, false, false, true,  false, false, false, false, true,  false, false, false, false, false, false]

admission_pass: true
YAML


# =====================================================================
# 6. 单元测试
# =====================================================================

cat > "$TEST_STAGED" <<'PY'
"""
FoldBindRL ScaffoldPoseContext数据契约单元测试。
"""

from __future__ import annotations

from pathlib import Path

import pytest
import yaml

from foldbindrl.schema import (
    ContextGraph,
    ContextGraphEdge,
    ContextId,
    RigidTransform,
    ScaffoldId,
    ScaffoldPoseContext,
    ScaffoldRecord,
    SecondaryStructureSegment,
)


AA_COUNT = 20

SHA256_EXAMPLE = (
    "0123456789abcdef"
    "0123456789abcdef"
    "0123456789abcdef"
    "0123456789abcdef"
)


def build_scaffold() -> ScaffoldRecord:
    """构建最小4 aa测试骨架。"""

    return ScaffoldRecord(
        scaffold_id=ScaffoldId(
            "test_scaffold_4aa"
        ),
        sequence="ACDE",
        length=4,
        topology_class="TEST",
        topology_fingerprint="TEST.v1",
        structure_path="test.cif",
        sse_segments=(
            SecondaryStructureSegment(
                "H1",
                "helix",
                1,
                4,
            ),
        ),
        core_positions=(1,),
        surface_positions=(2, 3, 4),
        structure_cluster="test_cluster",
        source_category="GENERIC_MONOMER",
        provenance_hash=SHA256_EXAMPLE,
    )


def build_target_graph() -> ContextGraph:
    """构建target patch测试图。"""

    return ContextGraph(
        graph_id="target_graph",
        node_ids=(
            "A:10",
            "A:11",
        ),
        edges=(
            ContextGraphEdge(
                source_id="A:10",
                target_id="A:11",
                edge_type="patch_neighbor",
                distance_angstrom=5.0,
            ),
        ),
    )


def build_cross_graph() -> ContextGraph:
    """构建跨界面测试图。"""

    return ContextGraph(
        graph_id="cross_graph",
        node_ids=(
            "A:10",
            "binder:2",
        ),
        edges=(
            ContextGraphEdge(
                source_id="binder:2",
                target_id="A:10",
                edge_type="cross_interface_candidate",
                distance_angstrom=4.0,
            ),
        ),
    )


def build_opportunity() -> tuple[
    tuple[float, ...],
    ...,
]:
    """生成4×20测试interaction opportunity矩阵。"""

    return tuple(
        tuple(
            float(
                row_index + column_index
            )
            / 100.0
            for column_index in range(
                AA_COUNT
            )
        )
        for row_index in range(4)
    )


def build_mask() -> tuple[
    tuple[bool, ...],
    ...,
]:
    """
    生成4×20合法动作mask。

    当前序列：
        A C D E

    每个位置至少保证父序列氨基酸合法。
    """

    # 列顺序：
    # A C D E F G H I K L M N P Q R S T V W Y
    return (
        (
            True, False, False, False, False,
            False, False, False, False, False,
            False, False, False, False, False,
            False, False, False, False, False,
        ),
        (
            False, True, False, False, False,
            False, False, False, False, False,
            False, False, False, False, False,
            True, False, False, False, False,
        ),
        (
            False, False, True, True, False,
            False, False, False, False, False,
            False, True, False, True, False,
            False, False, False, False, False,
        ),
        (
            False, False, True, True, False,
            False, False, False, True, False,
            False, False, False, True, False,
            False, False, False, False, False,
        ),
    )


def build_context() -> ScaffoldPoseContext:
    """构建完整测试上下文。"""

    return ScaffoldPoseContext(
        context_id=ContextId(
            "test_context_001"
        ),
        scaffold=build_scaffold(),
        pose_transform=RigidTransform(
            rotation_matrix=(
                (1.0, 0.0, 0.0),
                (0.0, 1.0, 0.0),
                (0.0, 0.0, 1.0),
            ),
            translation_xyz=(
                1.0,
                2.0,
                3.0,
            ),
        ),
        target_patch_graph=build_target_graph(),
        cross_interface_graph=build_cross_graph(),
        interaction_opportunity=build_opportunity(),
        matched_anchor_ids=(
            "anchor_001",
        ),
        anchor_coverage=0.50,
        backbone_clash_score=0.0,
        shape_compatibility=0.80,
        residue_roles=(
            "fixed",
            "interface",
            "interface",
            "support",
        ),
        legal_action_mask=build_mask(),
        admission_pass=True,
    )


def test_context_core_fields() -> None:
    """检查ScaffoldPoseContext核心字段。"""

    context = build_context()

    assert context.schema_version == "1.0.0-dev0"
    assert context.length == 4
    assert context.scaffold.sequence == "ACDE"
    assert context.anchor_coverage == 0.50
    assert context.admission_pass is True

    assert len(
        context.interaction_opportunity
    ) == 4

    assert all(
        len(row) == 20
        for row in context.interaction_opportunity
    )


def test_rigid_transform_identity() -> None:
    """标准单位旋转矩阵应通过验证。"""

    transform = RigidTransform(
        rotation_matrix=(
            (1.0, 0.0, 0.0),
            (0.0, 1.0, 0.0),
            (0.0, 0.0, 1.0),
        ),
        translation_xyz=(
            5.0,
            -2.0,
            1.0,
        ),
    )

    assert transform.rotation_matrix[0] == (
        1.0,
        0.0,
        0.0,
    )


def test_invalid_rotation_scale_is_rejected() -> None:
    """包含scale的矩阵不能冒充刚体rotation。"""

    with pytest.raises(ValueError):
        RigidTransform(
            rotation_matrix=(
                (2.0, 0.0, 0.0),
                (0.0, 1.0, 0.0),
                (0.0, 0.0, 1.0),
            ),
            translation_xyz=(0.0, 0.0, 0.0),
        )


def test_reflection_is_rejected() -> None:
    """det=-1的reflection不能作为旋转矩阵。"""

    with pytest.raises(ValueError):
        RigidTransform(
            rotation_matrix=(
                (-1.0, 0.0, 0.0),
                (0.0, 1.0, 0.0),
                (0.0, 0.0, 1.0),
            ),
            translation_xyz=(0.0, 0.0, 0.0),
        )


def test_graph_endpoint_must_exist() -> None:
    """图边端点必须存在于node_ids中。"""

    with pytest.raises(ValueError):
        ContextGraph(
            graph_id="bad_graph",
            node_ids=("A:10",),
            edges=(
                ContextGraphEdge(
                    source_id="A:10",
                    target_id="binder:2",
                    edge_type="contact",
                    distance_angstrom=4.0,
                ),
            ),
        )


def test_duplicate_undirected_edge_is_rejected() -> None:
    """无向图中的A-B和B-A不能重复出现。"""

    with pytest.raises(ValueError):
        ContextGraph(
            graph_id="duplicate_graph",
            node_ids=(
                "A:10",
                "A:11",
            ),
            edges=(
                ContextGraphEdge(
                    "A:10",
                    "A:11",
                    "neighbor",
                    4.0,
                ),
                ContextGraphEdge(
                    "A:11",
                    "A:10",
                    "neighbor",
                    4.0,
                ),
            ),
            directed=False,
        )


def test_opportunity_shape_must_match_length() -> None:
    """interaction opportunity行数必须等于binder长度。"""

    payload = build_context().to_dict()

    payload["interaction_opportunity"] = (
        payload["interaction_opportunity"][:3]
    )

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_opportunity_must_have_20_columns() -> None:
    """每个interaction opportunity row必须有20列。"""

    payload = build_context().to_dict()

    payload["interaction_opportunity"][0] = (
        payload["interaction_opportunity"][0][:19]
    )

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_mask_must_have_20_columns() -> None:
    """每个legal action row必须有20列。"""

    payload = build_context().to_dict()

    payload["legal_action_mask"][0] = (
        payload["legal_action_mask"][0][:19]
    )

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_native_amino_acid_must_remain_legal() -> None:
    """父序列当前氨基酸必须始终保留为合法动作。"""

    payload = build_context().to_dict()

    # 第1位父序列为A，对应第0列。
    payload["legal_action_mask"][0][0] = False

    # 先增加另一个True，
    # 避免失败原因只是整行没有合法动作。
    payload["legal_action_mask"][0][1] = True

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_allowed_amino_acids_at() -> None:
    """应能从mask读取指定位置的合法氨基酸。"""

    context = build_context()

    assert context.allowed_amino_acids_at(
        1
    ) == ("A",)

    assert context.allowed_amino_acids_at(
        2
    ) == (
        "C",
        "S",
    )


def test_opportunity_lookup() -> None:
    """应能按1-based位置和氨基酸查询机会分值。"""

    context = build_context()

    # A是第0列。
    assert context.opportunity_at(
        1,
        "A",
    ) == pytest.approx(0.0)

    # C是第1列，第2行：
    # (row_index=1 + column_index=1) / 100
    assert context.opportunity_at(
        2,
        "C",
    ) == pytest.approx(0.02)


def test_no_anchor_requires_zero_coverage() -> None:
    """无matched anchor时coverage必须为0。"""

    payload = build_context().to_dict()

    payload["matched_anchor_ids"] = []
    payload["anchor_coverage"] = 0.5
    payload["admission_pass"] = False

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_admitted_context_requires_anchor() -> None:
    """已准入上下文必须至少匹配一个anchor。"""

    payload = build_context().to_dict()

    payload["matched_anchor_ids"] = []
    payload["anchor_coverage"] = 0.0
    payload["admission_pass"] = True

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_dictionary_round_trip() -> None:
    """完整ScaffoldPoseContext应支持无损字典往返。"""

    original = build_context()

    restored = ScaffoldPoseContext.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_schema_version_mismatch_is_rejected() -> None:
    """不同schema版本不能被静默读取。"""

    payload = build_context().to_dict()

    payload["schema_version"] = "0.9.0"

    with pytest.raises(ValueError):
        ScaffoldPoseContext.from_dict(payload)


def test_example_yaml_matches_contract() -> None:
    """示例YAML必须满足正式数据契约。"""

    project_root = Path(
        __file__
    ).resolve().parents[3]

    example_path = (
        project_root
        / "configs"
        / "schema"
        / "scaffold_pose_context.example.yaml"
    )

    with example_path.open(
        "r",
        encoding="utf-8",
    ) as handle:
        payload = yaml.safe_load(handle)

    context = ScaffoldPoseContext.from_dict(
        payload
    )

    assert context.length == 4
    assert context.admission_pass is True
    assert context.anchor_coverage == 0.50
    assert len(context.matched_anchor_ids) == 1
PY


# =====================================================================
# 7. 安全安装普通新文件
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
# 8. 安全更新已知文件
# =====================================================================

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
            "$REPORT/schema_init_before_stage1e.py"

        cp "$AFTER_FILE" "$TARGET_FILE"
        COPY_RC=$?

        if [ "$COPY_RC" -eq 0 ]; then
            UPDATED_COUNT=$((UPDATED_COUNT + 1))

            echo "$LOGICAL_NAME" \
                >> "$REPORT/updated_files.txt"
        else
            STATUS=FAIL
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

# Stage 1A～1D必须完成。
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
    "$SCHEMA_INIT_TARGET" \
    "$PROJECT/tests/unit/schema/test_schema_foundations.py" \
    "$PROJECT/tests/unit/schema/test_design_request.py" \
    "$PROJECT/tests/unit/schema/test_interaction_anchor.py" \
    "$PROJECT/tests/unit/schema/test_scaffold_record.py"
do
    if [ ! -s "$REQUIRED_FILE" ]; then
        STATUS=FAIL

        echo "MISSING_PREREQUISITE=$REQUIRED_FILE" \
            >> "$REPORT/preflight_errors.txt"
    fi
done

# 已弃用的模糊命名仍然禁止出现。
if [ -e "$SCHEMA_ROOT/version.py" ]; then
    STATUS=FAIL

    echo "AMBIGUOUS_SCHEMA_VERSION_FILE_PRESENT=true" \
        >> "$REPORT/preflight_errors.txt"
fi


# =====================================================================
# 10. 安装三个Stage 1E新文件
# =====================================================================

if [ "$STATUS" = PASS ]; then
    install_new_file \
        "$CONTEXT_STAGED" \
        "$CONTEXT_TARGET" \
        "src/foldbindrl/schema/scaffold_pose_context.py"

    install_new_file \
        "$EXAMPLE_STAGED" \
        "$EXAMPLE_TARGET" \
        "configs/schema/scaffold_pose_context.example.yaml"

    install_new_file \
        "$TEST_STAGED" \
        "$TEST_TARGET" \
        "tests/unit/schema/test_scaffold_pose_context.py"
fi


# =====================================================================
# 11. 更新schema公共入口
# =====================================================================

if [ "$STATUS" = PASS ]; then
    update_known_file \
        "$SCHEMA_INIT_BEFORE" \
        "$SCHEMA_INIT_AFTER" \
        "$SCHEMA_INIT_TARGET" \
        "src/foldbindrl/schema/__init__.py"
fi


# =====================================================================
# 12. Python语法检查
#
# 使用compile，不写入新的pyc缓存。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$CONTEXT_TARGET" \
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
    "module_file": None,
    "context_id": None,
    "length": None,
    "matrix_shape": None,
    "allowed_position_1": None,
    "inside_project": False,
    "error": None,
}

try:
    from foldbindrl.schema import (
        ContextGraph,
        ContextGraphEdge,
        ContextId,
        RigidTransform,
        ScaffoldId,
        ScaffoldPoseContext,
        ScaffoldRecord,
        SecondaryStructureSegment,
    )

    import foldbindrl.schema.scaffold_pose_context as module

    module_file = Path(
        module.__file__
    ).resolve()

    try:
        module_file.relative_to(
            project_root
        )
        inside_project = True
    except ValueError:
        inside_project = False

    scaffold = ScaffoldRecord(
        scaffold_id=ScaffoldId(
            "import_scaffold"
        ),
        sequence="ACDE",
        length=4,
        topology_class="TEST",
        topology_fingerprint="TEST.v1",
        structure_path="test.cif",
        sse_segments=(
            SecondaryStructureSegment(
                "H1",
                "helix",
                1,
                4,
            ),
        ),
        core_positions=(1,),
        surface_positions=(2, 3, 4),
        structure_cluster="test_cluster",
        source_category="GENERIC_MONOMER",
        provenance_hash=(
            "0123456789abcdef"
            "0123456789abcdef"
            "0123456789abcdef"
            "0123456789abcdef"
        ),
    )

    target_graph = ContextGraph(
        graph_id="target_graph",
        node_ids=("A:10",),
        edges=(),
    )

    cross_graph = ContextGraph(
        graph_id="cross_graph",
        node_ids=(
            "A:10",
            "binder:2",
        ),
        edges=(
            ContextGraphEdge(
                "binder:2",
                "A:10",
                "contact",
                4.0,
            ),
        ),
    )

    opportunity = tuple(
        tuple(
            0.0
            for _ in range(20)
        )
        for _ in range(4)
    )

    mask = (
        (
            True, False, False, False, False,
            False, False, False, False, False,
            False, False, False, False, False,
            False, False, False, False, False,
        ),
        (
            False, True, False, False, False,
            False, False, False, False, False,
            False, False, False, False, False,
            True, False, False, False, False,
        ),
        (
            False, False, True, True, False,
            False, False, False, False, False,
            False, True, False, True, False,
            False, False, False, False, False,
        ),
        (
            False, False, True, True, False,
            False, False, False, True, False,
            False, False, False, True, False,
            False, False, False, False, False,
        ),
    )

    context = ScaffoldPoseContext(
        context_id=ContextId(
            "import_context"
        ),
        scaffold=scaffold,
        pose_transform=RigidTransform(
            rotation_matrix=(
                (1.0, 0.0, 0.0),
                (0.0, 1.0, 0.0),
                (0.0, 0.0, 1.0),
            ),
            translation_xyz=(
                0.0,
                0.0,
                0.0,
            ),
        ),
        target_patch_graph=target_graph,
        cross_interface_graph=cross_graph,
        interaction_opportunity=opportunity,
        matched_anchor_ids=(
            "anchor_001",
        ),
        anchor_coverage=0.5,
        backbone_clash_score=0.0,
        shape_compatibility=0.8,
        residue_roles=(
            "fixed",
            "interface",
            "interface",
            "support",
        ),
        legal_action_mask=mask,
        admission_pass=True,
    )

    result.update(
        {
            "module_file": str(module_file),
            "context_id": str(
                context.context_id
            ),
            "length": context.length,
            "matrix_shape": [
                len(
                    context.interaction_opportunity
                ),
                len(
                    context.interaction_opportunity[0]
                ),
            ],
            "allowed_position_1": list(
                context.allowed_amino_acids_at(
                    1
                )
            ),
            "inside_project": inside_project,
            "ok": (
                inside_project
                and context.length == 4
                and len(
                    context.interaction_opportunity
                ) == 4
                and len(
                    context.interaction_opportunity[0]
                ) == 20
                and context.allowed_amino_acids_at(
                    1
                ) == ("A",)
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
# 同时回归Stage 1A～1D。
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
    SCAFFOLD_POSE_CONTEXT_READY=true
else
    SCAFFOLD_POSE_CONTEXT_READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 \
        "$REPORT/pytest.log" \
        2>/dev/null
)

{
    echo "SCAFFOLD_POSE_CONTEXT_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "PYTHON=$PYTHON"
    echo "SCHEMA_VERSION=1.0.0-dev0"
    echo "MATRIX_SHAPE_RULE=Lx20"
    echo "POSITION_CONVENTION=1_BASED_SEQUENCE_POSITION"
    echo "AA_COLUMN_ORDER=ACDEFGHIKLMNPQRSTVWY"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UPDATED_FILE_COUNT=$UPDATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "SYNTAX_CHECK_RC=$SYNTAX_CHECK_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_SUMMARY=$TEST_SUMMARY"
    echo "SCAFFOLD_POSE_CONTEXT_READY=$SCAFFOLD_POSE_CONTEXT_READY"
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
