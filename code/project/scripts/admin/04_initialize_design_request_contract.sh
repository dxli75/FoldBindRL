#!/usr/bin/env bash
#
# FoldBindRL Stage 1B：DesignRequest数据契约
# ==========================================
#
# 本脚本建立FoldBindRL的正式用户设计请求对象：
#
#   src/foldbindrl/schema/design_request.py
#
# 其中包含：
#
#   ReceptorSpec
#       受体结构文件和受体链。
#
#   TargetPatchSpec
#       目标结合区域、区域扩展半径和off-patch策略。
#
#   BinderSpec
#       binder长度模式、长度约束和允许的骨架拓扑。
#
#   ComputeBudget
#       骨架检索、姿态采样、种子生成和MCTS预算。
#
#   DesignRequest
#       将以上对象组合成一次完整设计请求。
#
# 同时建立：
#
#   configs/schema/design_request.example.yaml
#   tests/unit/schema/test_design_request.py
#
# 并安全更新：
#
#   src/foldbindrl/schema/__init__.py
#
# 本阶段不会：
#
# 1. 检查受体结构文件是否真实存在；
# 2. 读取PDB或mmCIF；
# 3. 构建target interaction field；
# 4. 检索骨架；
# 5. 启动ESMFold、Boltz或PyRosetta；
# 6. 修改旧FoldBindRL项目；
# 7. 覆盖内容未知的现有文件。
#
# 为什么暂不检查结构文件存在
# ----------------------------
# DesignRequest属于可序列化数据契约。相对路径应在后续input/runtime层
# 根据project root或run root解析。若在schema层直接resolve并检查文件，
# 会导致配置文件难以迁移，也会让单元测试依赖服务器实际数据。
#
# 安全原则
# --------
# - 新文件不存在：创建；
# - 新文件内容相同：保持不变；
# - schema/__init__.py仍是Stage 1A标准版本：受控更新；
# - 文件内容未知：报告冲突，不覆盖；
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
REPORT=/tmp/a_x/foldbindrl_next_design_request_$STAMP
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

DESIGN_REQUEST_TARGET="$SCHEMA_ROOT/design_request.py"
SCHEMA_INIT_TARGET="$SCHEMA_ROOT/__init__.py"
TEST_TARGET="$PROJECT/tests/unit/schema/test_design_request.py"
EXAMPLE_TARGET="$PROJECT/configs/schema/design_request.example.yaml"

DESIGN_REQUEST_STAGED="$STAGED/src/foldbindrl/schema/design_request.py"
SCHEMA_INIT_BEFORE="$STAGED/src/foldbindrl/schema/__init__.before.py"
SCHEMA_INIT_AFTER="$STAGED/src/foldbindrl/schema/__init__.after.py"
TEST_STAGED="$STAGED/tests/unit/schema/test_design_request.py"
EXAMPLE_STAGED="$STAGED/configs/schema/design_request.example.yaml"


# =====================================================================
# 2. 生成DesignRequest数据契约
# =====================================================================

cat > "$DESIGN_REQUEST_STAGED" <<'PY'
"""
FoldBindRL设计请求数据契约。

该模块定义FoldBindRL一次设计任务的最外层输入对象：

- ReceptorSpec：受体结构；
- TargetPatchSpec：目标结合区域；
- BinderSpec：binder长度和拓扑约束；
- ComputeBudget：计算预算；
- DesignRequest：完整设计请求。

职责边界
--------
本模块只负责：

1. 类型约束；
2. 字段组合约束；
3. JSON/YAML兼容的序列化；
4. 跨字段一致性检查。

本模块不负责：

1. 检查结构文件是否存在；
2. 解析PDB或mmCIF；
3. 判断目标残基是否真实存在；
4. 构建受体表面或相互作用场；
5. 启动任何结构预测模型。

上述工作属于后续input和runtime模块。
"""

from __future__ import annotations

import math
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .contract_version import SCHEMA_VERSION
from .enums import LengthMode, OffPatchPolicy
from .identifiers import (
    DesignRequestId,
    ResidueRef,
    require_identifier,
)


# =====================================================================
# 通用内部校验函数
#
# 这些函数暂时只服务DesignRequest。
# 后续出现更多数据对象后，可以在不改变外部接口的前提下，
# 将通用部分迁移到独立validation模块。
# =====================================================================


def _reject_unknown_keys(
    data: Mapping[str, Any],
    *,
    allowed_keys: set[str],
    object_name: str,
) -> None:
    """
    拒绝数据字典中的未知字段。

    不允许静默忽略拼写错误。例如：

        exact_lenght

    若被静默忽略，可能导致模型使用错误的默认参数。
    """

    unknown_keys = [
        key
        for key in data
        if key not in allowed_keys
    ]

    if unknown_keys:
        raise ValueError(
            f"{object_name} contains unknown keys: "
            f"{unknown_keys!r}"
        )


def _require_keys(
    data: Mapping[str, Any],
    *,
    required_keys: set[str],
    object_name: str,
) -> None:
    """检查数据字典是否包含全部必需字段。"""

    missing_keys = [
        key
        for key in required_keys
        if key not in data
    ]

    if missing_keys:
        raise ValueError(
            f"{object_name} is missing required keys: "
            f"{missing_keys!r}"
        )


def _require_mapping(
    value: Any,
    *,
    field_name: str,
) -> Mapping[str, Any]:
    """要求输入是Mapping，而不是任意对象。"""

    if not isinstance(value, Mapping):
        raise TypeError(
            f"{field_name} must be a mapping, "
            f"got {type(value).__name__}"
        )

    return value


def _normalize_structure_path(
    value: str | Path,
) -> Path:
    """
    规范化结构文件路径，但不检查文件是否存在。

    保留相对路径是有意设计：
    后续runtime层会根据项目根目录或运行根目录解析路径。
    """

    if isinstance(value, Path):
        path = value.expanduser()

    elif isinstance(value, str):
        normalized = value.strip()

        if not normalized:
            raise ValueError(
                "structure_path must not be empty"
            )

        path = Path(normalized).expanduser()

    else:
        raise TypeError(
            "structure_path must be str or Path, "
            f"got {type(value).__name__}"
        )

    if path.name in {"", ".", ".."}:
        raise ValueError(
            "structure_path must identify a structure file"
        )

    return path


def _normalize_chain_id(value: str) -> str:
    """
    规范化受体链ID。

    mmCIF链ID可能包含多个字符，因此不限制为单字符。
    禁止冒号、斜杠、@和空白字符，以保持后续结构引用无歧义。
    """

    if not isinstance(value, str):
        raise TypeError(
            "chain_id must be str, "
            f"got {type(value).__name__}"
        )

    normalized = value.strip()

    if not normalized:
        raise ValueError("chain_id must not be empty")

    if len(normalized) > 32:
        raise ValueError(
            "chain_id must not exceed 32 characters"
        )

    if any(
        character in normalized
        for character in (":", "/", "@")
    ):
        raise ValueError(
            "chain_id must not contain ':', '/' or '@'"
        )

    if any(
        character.isspace()
        for character in normalized
    ):
        raise ValueError(
            "chain_id must not contain whitespace"
        )

    return normalized


def _require_integer(
    value: Any,
    *,
    field_name: str,
    minimum: int,
) -> int:
    """
    校验整数参数。

    bool是int的子类，因此需要显式拒绝True和False。
    """

    if isinstance(value, bool) or not isinstance(value, int):
        raise TypeError(
            f"{field_name} must be int and must not be bool"
        )

    if value < minimum:
        raise ValueError(
            f"{field_name} must be >= {minimum}, "
            f"got {value}"
        )

    return value


def _require_real_number(
    value: Any,
    *,
    field_name: str,
    minimum: float,
    maximum: float | None = None,
) -> float:
    """校验有限浮点参数，并应用上下界。"""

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

    if normalized < minimum:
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


def _coerce_length_mode(
    value: LengthMode | str,
) -> LengthMode:
    """将字符串或LengthMode转换为正式枚举。"""

    if isinstance(value, LengthMode):
        return value

    if isinstance(value, str):
        try:
            return LengthMode(value.strip())
        except ValueError as exc:
            raise ValueError(
                f"unsupported length_mode: {value!r}"
            ) from exc

    raise TypeError(
        "length_mode must be LengthMode or str"
    )


def _coerce_off_patch_policy(
    value: OffPatchPolicy | str,
) -> OffPatchPolicy:
    """将字符串或OffPatchPolicy转换为正式枚举。"""

    if isinstance(value, OffPatchPolicy):
        return value

    if isinstance(value, str):
        try:
            return OffPatchPolicy(value.strip())
        except ValueError as exc:
            raise ValueError(
                f"unsupported off_patch_policy: {value!r}"
            ) from exc

    raise TypeError(
        "off_patch_policy must be "
        "OffPatchPolicy or str"
    )


def _normalize_topologies(
    value: Sequence[str],
) -> tuple[str, ...]:
    """
    规范化允许的骨架拓扑列表。

    拓扑名称保持原始大小写，例如HHH。
    不自动转换大小写，避免把不同注册项错误合并。
    """

    if isinstance(value, (str, bytes)) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "allowed_topologies must be a sequence of strings"
        )

    if not value:
        raise ValueError(
            "allowed_topologies must not be empty"
        )

    normalized: list[str] = []
    seen: set[str] = set()

    for index, item in enumerate(value):
        topology = require_identifier(
            item,
            field_name=f"allowed_topologies[{index}]",
        )

        if topology in seen:
            raise ValueError(
                "allowed_topologies contains duplicate value: "
                f"{topology!r}"
            )

        seen.add(topology)
        normalized.append(topology)

    return tuple(normalized)


def _normalize_target_residues(
    value: Sequence[ResidueRef | Mapping[str, Any]],
) -> tuple[ResidueRef, ...]:
    """
    规范化目标区域残基列表。

    支持直接传入ResidueRef，也支持从YAML/JSON字典构建。
    保留用户给定顺序，但拒绝重复残基。
    """

    if isinstance(value, (str, bytes)) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "target patch residues must be a sequence"
        )

    if not value:
        raise ValueError(
            "target patch residues must not be empty"
        )

    normalized: list[ResidueRef] = []
    seen: set[ResidueRef] = set()

    for index, item in enumerate(value):
        if isinstance(item, ResidueRef):
            residue = item

        elif isinstance(item, Mapping):
            residue = ResidueRef.from_dict(item)

        else:
            raise TypeError(
                "target patch residue at index "
                f"{index} must be ResidueRef or mapping"
            )

        if residue in seen:
            raise ValueError(
                "target patch contains duplicate residue: "
                f"{residue.compact}"
            )

        seen.add(residue)
        normalized.append(residue)

    return tuple(normalized)


# =====================================================================
# 受体定义
# =====================================================================


@dataclass(frozen=True, slots=True)
class ReceptorSpec:
    """
    受体结构定义。

    字段
    ----
    structure_path
        PDB或mmCIF结构路径。可以是相对路径或绝对路径。

    chain_id
        参与设计的受体链ID。

    注意
    ----
    本对象不检查文件是否存在，也不检查链是否真实存在。
    这些工作属于后续structure loader。
    """

    structure_path: Path
    chain_id: str

    def __post_init__(self) -> None:
        """规范化结构路径和链ID。"""

        object.__setattr__(
            self,
            "structure_path",
            _normalize_structure_path(
                self.structure_path
            ),
        )

        object.__setattr__(
            self,
            "chain_id",
            _normalize_chain_id(
                self.chain_id
            ),
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "structure_path": str(self.structure_path),
            "chain_id": self.chain_id,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ReceptorSpec":
        """从字典构建受体定义。"""

        data = _require_mapping(
            data,
            field_name="receptor",
        )

        _reject_unknown_keys(
            data,
            allowed_keys={
                "structure_path",
                "chain_id",
            },
            object_name="ReceptorSpec",
        )

        _require_keys(
            data,
            required_keys={
                "structure_path",
                "chain_id",
            },
            object_name="ReceptorSpec",
        )

        return cls(
            structure_path=data["structure_path"],
            chain_id=data["chain_id"],
        )


# =====================================================================
# 目标区域定义
# =====================================================================


@dataclass(frozen=True, slots=True)
class TargetPatchSpec:
    """
    目标结合区域定义。

    字段
    ----
    residues
        构成目标区域的受体残基。

    padding_radius
        以目标残基为核心向周围扩展的空间半径，单位为Å。

    off_patch_policy
        对目标区域之外接触的处理策略。
    """

    residues: tuple[ResidueRef, ...]
    padding_radius: float = 6.0
    off_patch_policy: OffPatchPolicy = (
        OffPatchPolicy.PENALIZE
    )

    def __post_init__(self) -> None:
        """规范化残基、扩展半径和off-patch策略。"""

        object.__setattr__(
            self,
            "residues",
            _normalize_target_residues(
                self.residues
            ),
        )

        object.__setattr__(
            self,
            "padding_radius",
            _require_real_number(
                self.padding_radius,
                field_name="padding_radius",
                minimum=0.0,
            ),
        )

        object.__setattr__(
            self,
            "off_patch_policy",
            _coerce_off_patch_policy(
                self.off_patch_policy
            ),
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "residues": [
                residue.to_dict()
                for residue in self.residues
            ],
            "padding_radius": self.padding_radius,
            "off_patch_policy": (
                self.off_patch_policy.value
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "TargetPatchSpec":
        """从字典构建目标区域定义。"""

        data = _require_mapping(
            data,
            field_name="target_patch",
        )

        _reject_unknown_keys(
            data,
            allowed_keys={
                "residues",
                "padding_radius",
                "off_patch_policy",
            },
            object_name="TargetPatchSpec",
        )

        _require_keys(
            data,
            required_keys={"residues"},
            object_name="TargetPatchSpec",
        )

        return cls(
            residues=data["residues"],
            padding_radius=data.get(
                "padding_radius",
                6.0,
            ),
            off_patch_policy=data.get(
                "off_patch_policy",
                OffPatchPolicy.PENALIZE,
            ),
        )


# =====================================================================
# binder长度与拓扑定义
# =====================================================================


@dataclass(frozen=True, slots=True)
class BinderSpec:
    """
    binder搜索空间定义。

    长度模式
    --------
    exact
        必须提供exact_length，不允许提供length_range。

    range
        必须提供length_range，不允许提供exact_length。

    auto
        不允许提供exact_length或length_range，
        长度由后续骨架检索与界面几何确定。

    allowed_topologies
        允许使用的骨架拓扑，例如：

        - HHH
        - all_alpha
        - alpha_beta
    """

    length_mode: LengthMode
    allowed_topologies: tuple[str, ...]
    exact_length: int | None = None
    length_range: tuple[int, int] | None = None

    def __post_init__(self) -> None:
        """校验长度模式、长度字段和拓扑列表。"""

        length_mode = _coerce_length_mode(
            self.length_mode
        )

        topologies = _normalize_topologies(
            self.allowed_topologies
        )

        exact_length = self.exact_length
        length_range = self.length_range

        if length_mode is LengthMode.EXACT:
            if exact_length is None:
                raise ValueError(
                    "exact length mode requires exact_length"
                )

            exact_length = _require_integer(
                exact_length,
                field_name="exact_length",
                minimum=1,
            )

            if length_range is not None:
                raise ValueError(
                    "exact length mode must not provide "
                    "length_range"
                )

        elif length_mode is LengthMode.RANGE:
            if exact_length is not None:
                raise ValueError(
                    "range length mode must not provide "
                    "exact_length"
                )

            if length_range is None:
                raise ValueError(
                    "range length mode requires length_range"
                )

            if (
                isinstance(length_range, (str, bytes))
                or not isinstance(length_range, Sequence)
                or len(length_range) != 2
            ):
                raise TypeError(
                    "length_range must contain exactly "
                    "two integers"
                )

            minimum_length = _require_integer(
                length_range[0],
                field_name="length_range[0]",
                minimum=1,
            )

            maximum_length = _require_integer(
                length_range[1],
                field_name="length_range[1]",
                minimum=1,
            )

            if minimum_length > maximum_length:
                raise ValueError(
                    "length_range minimum must not exceed "
                    "maximum"
                )

            length_range = (
                minimum_length,
                maximum_length,
            )

        elif length_mode is LengthMode.AUTO:
            if exact_length is not None:
                raise ValueError(
                    "auto length mode must not provide "
                    "exact_length"
                )

            if length_range is not None:
                raise ValueError(
                    "auto length mode must not provide "
                    "length_range"
                )

        object.__setattr__(
            self,
            "length_mode",
            length_mode,
        )
        object.__setattr__(
            self,
            "allowed_topologies",
            topologies,
        )
        object.__setattr__(
            self,
            "exact_length",
            exact_length,
        )
        object.__setattr__(
            self,
            "length_range",
            length_range,
        )

    @property
    def minimum_length(self) -> int | None:
        """返回明确的最小长度；auto模式返回None。"""

        if self.length_mode is LengthMode.EXACT:
            return self.exact_length

        if self.length_mode is LengthMode.RANGE:
            assert self.length_range is not None
            return self.length_range[0]

        return None

    @property
    def maximum_length(self) -> int | None:
        """返回明确的最大长度；auto模式返回None。"""

        if self.length_mode is LengthMode.EXACT:
            return self.exact_length

        if self.length_mode is LengthMode.RANGE:
            assert self.length_range is not None
            return self.length_range[1]

        return None

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "length_mode": self.length_mode.value,
            "exact_length": self.exact_length,
            "length_range": (
                list(self.length_range)
                if self.length_range is not None
                else None
            ),
            "allowed_topologies": list(
                self.allowed_topologies
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "BinderSpec":
        """从字典构建binder定义。"""

        data = _require_mapping(
            data,
            field_name="binder",
        )

        _reject_unknown_keys(
            data,
            allowed_keys={
                "length_mode",
                "exact_length",
                "length_range",
                "allowed_topologies",
            },
            object_name="BinderSpec",
        )

        _require_keys(
            data,
            required_keys={
                "length_mode",
                "allowed_topologies",
            },
            object_name="BinderSpec",
        )

        return cls(
            length_mode=data["length_mode"],
            exact_length=data.get("exact_length"),
            length_range=data.get("length_range"),
            allowed_topologies=data[
                "allowed_topologies"
            ],
        )


# =====================================================================
# 计算预算定义
# =====================================================================


@dataclass(frozen=True, slots=True)
class ComputeBudget:
    """
    一次FoldBindRL设计任务的主要计算预算。

    max_scaffolds
        骨架库初始检索允许保留的最大骨架数。

    poses_per_scaffold
        每个骨架允许生成的刚体姿态数量。

    admitted_contexts
        scaffold–pose admission gate通过后保留的上下文数量。

    seed_sequences_per_context
        每个上下文生成的初始种子序列数量。

    mcts_simulations
        每个种子或上下文的MCTS模拟次数。

    max_mutation_fraction
        相对父序列允许修改的最大残基比例。
        取值范围为0到1。
    """

    max_scaffolds: int = 5000
    poses_per_scaffold: int = 100
    admitted_contexts: int = 50
    seed_sequences_per_context: int = 4
    mcts_simulations: int = 64
    max_mutation_fraction: float = 0.30

    def __post_init__(self) -> None:
        """校验全部计算预算字段。"""

        object.__setattr__(
            self,
            "max_scaffolds",
            _require_integer(
                self.max_scaffolds,
                field_name="max_scaffolds",
                minimum=1,
            ),
        )

        object.__setattr__(
            self,
            "poses_per_scaffold",
            _require_integer(
                self.poses_per_scaffold,
                field_name="poses_per_scaffold",
                minimum=1,
            ),
        )

        object.__setattr__(
            self,
            "admitted_contexts",
            _require_integer(
                self.admitted_contexts,
                field_name="admitted_contexts",
                minimum=1,
            ),
        )

        object.__setattr__(
            self,
            "seed_sequences_per_context",
            _require_integer(
                self.seed_sequences_per_context,
                field_name=(
                    "seed_sequences_per_context"
                ),
                minimum=1,
            ),
        )

        object.__setattr__(
            self,
            "mcts_simulations",
            _require_integer(
                self.mcts_simulations,
                field_name="mcts_simulations",
                minimum=1,
            ),
        )

        object.__setattr__(
            self,
            "max_mutation_fraction",
            _require_real_number(
                self.max_mutation_fraction,
                field_name="max_mutation_fraction",
                minimum=0.0,
                maximum=1.0,
            ),
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "max_scaffolds": self.max_scaffolds,
            "poses_per_scaffold": (
                self.poses_per_scaffold
            ),
            "admitted_contexts": (
                self.admitted_contexts
            ),
            "seed_sequences_per_context": (
                self.seed_sequences_per_context
            ),
            "mcts_simulations": (
                self.mcts_simulations
            ),
            "max_mutation_fraction": (
                self.max_mutation_fraction
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ComputeBudget":
        """
        从字典构建计算预算。

        预算字段可以部分省略，省略字段使用稳定默认值。
        未知字段仍会被拒绝。
        """

        data = _require_mapping(
            data,
            field_name="budget",
        )

        _reject_unknown_keys(
            data,
            allowed_keys={
                "max_scaffolds",
                "poses_per_scaffold",
                "admitted_contexts",
                "seed_sequences_per_context",
                "mcts_simulations",
                "max_mutation_fraction",
            },
            object_name="ComputeBudget",
        )

        return cls(
            max_scaffolds=data.get(
                "max_scaffolds",
                5000,
            ),
            poses_per_scaffold=data.get(
                "poses_per_scaffold",
                100,
            ),
            admitted_contexts=data.get(
                "admitted_contexts",
                50,
            ),
            seed_sequences_per_context=data.get(
                "seed_sequences_per_context",
                4,
            ),
            mcts_simulations=data.get(
                "mcts_simulations",
                64,
            ),
            max_mutation_fraction=data.get(
                "max_mutation_fraction",
                0.30,
            ),
        )


# =====================================================================
# 完整设计请求
# =====================================================================


@dataclass(frozen=True, slots=True)
class DesignRequest:
    """
    FoldBindRL一次完整设计任务的输入契约。

    字段
    ----
    request_id
        本次请求的稳定ID。

    config_version
        当前请求配置模板版本，例如design_request_v1。

    receptor
        受体结构定义。

    target_patch
        目标结合区域定义。

    binder
        binder长度与拓扑约束。

    budget
        骨架、姿态、种子和MCTS计算预算。

    跨字段约束
    ----------
    当前版本只支持一个明确的受体设计链，因此target patch中的
    所有ResidueRef必须属于receptor.chain_id。
    """

    request_id: DesignRequestId
    config_version: str
    receptor: ReceptorSpec
    target_patch: TargetPatchSpec
    binder: BinderSpec
    budget: ComputeBudget

    def __post_init__(self) -> None:
        """校验嵌套对象、ID和跨字段一致性。"""

        request_id = DesignRequestId(
            require_identifier(
                self.request_id,
                field_name="request_id",
            )
        )

        config_version = require_identifier(
            self.config_version,
            field_name="config_version",
        )

        if not isinstance(self.receptor, ReceptorSpec):
            raise TypeError(
                "receptor must be ReceptorSpec"
            )

        if not isinstance(
            self.target_patch,
            TargetPatchSpec,
        ):
            raise TypeError(
                "target_patch must be TargetPatchSpec"
            )

        if not isinstance(self.binder, BinderSpec):
            raise TypeError(
                "binder must be BinderSpec"
            )

        if not isinstance(self.budget, ComputeBudget):
            raise TypeError(
                "budget must be ComputeBudget"
            )

        mismatched_residues = [
            residue.compact
            for residue in self.target_patch.residues
            if residue.chain_id != self.receptor.chain_id
        ]

        if mismatched_residues:
            raise ValueError(
                "target patch residues must belong to "
                f"receptor chain {self.receptor.chain_id!r}; "
                f"mismatched residues: {mismatched_residues!r}"
            )

        object.__setattr__(
            self,
            "request_id",
            request_id,
        )

        object.__setattr__(
            self,
            "config_version",
            config_version,
        )

    @property
    def schema_version(self) -> str:
        """返回当前请求所使用的数据契约版本。"""

        return SCHEMA_VERSION

    def to_dict(self) -> dict[str, Any]:
        """
        转换为稳定的JSON/YAML兼容字典。

        schema_version总是显式写入，避免缓存或运行记录失去版本信息。
        """

        return {
            "schema_version": SCHEMA_VERSION,
            "request_id": str(self.request_id),
            "config_version": self.config_version,
            "receptor": self.receptor.to_dict(),
            "target_patch": (
                self.target_patch.to_dict()
            ),
            "binder": self.binder.to_dict(),
            "budget": self.budget.to_dict(),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "DesignRequest":
        """
        从JSON/YAML兼容字典构建完整设计请求。

        当前采用严格版本检查：
        输入必须明确携带schema_version，并与当前版本一致。
        """

        data = _require_mapping(
            data,
            field_name="design_request",
        )

        _reject_unknown_keys(
            data,
            allowed_keys={
                "schema_version",
                "request_id",
                "config_version",
                "receptor",
                "target_patch",
                "binder",
                "budget",
            },
            object_name="DesignRequest",
        )

        _require_keys(
            data,
            required_keys={
                "schema_version",
                "request_id",
                "config_version",
                "receptor",
                "target_patch",
                "binder",
                "budget",
            },
            object_name="DesignRequest",
        )

        schema_version = data["schema_version"]

        if schema_version != SCHEMA_VERSION:
            raise ValueError(
                "unsupported schema_version: "
                f"{schema_version!r}; "
                f"expected {SCHEMA_VERSION!r}"
            )

        return cls(
            request_id=DesignRequestId(
                data["request_id"]
            ),
            config_version=data["config_version"],
            receptor=ReceptorSpec.from_dict(
                data["receptor"]
            ),
            target_patch=TargetPatchSpec.from_dict(
                data["target_patch"]
            ),
            binder=BinderSpec.from_dict(
                data["binder"]
            ),
            budget=ComputeBudget.from_dict(
                data["budget"]
            ),
        )


__all__ = [
    "ReceptorSpec",
    "TargetPatchSpec",
    "BinderSpec",
    "ComputeBudget",
    "DesignRequest",
]
PY


# =====================================================================
# 3. Stage 1A版schema/__init__.py
#
# 用于确认当前文件没有被人工或其他脚本意外修改。
# =====================================================================

cat > "$SCHEMA_INIT_BEFORE" <<'PY'
"""
FoldBindRL公共数据契约。

当前基础层公开：

- 数据契约版本；
- 稳定枚举；
- 业务对象ID；
- ResidueRef（残基引用）；
- AtomRef（原子引用）。

后续将逐步加入：

- DesignRequest；
- InteractionAnchor；
- ScaffoldRecord；
- ScaffoldPoseContext；
- MCTSState；
- TerminalEvaluation。
"""

from __future__ import annotations

from .contract_version import (
    SCHEMA_VERSION,
    SCHEMA_VERSION_INFO,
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
]
PY


# =====================================================================
# 4. 更新后的schema/__init__.py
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
# 5. 生成示例YAML
#
# 这是接口示例，不代表示例结构文件已经存在，
# 也不代表示例残基是任何真实靶点的正式设计区域。
# =====================================================================

cat > "$EXAMPLE_STAGED" <<'YAML'
# FoldBindRL DesignRequest示例
#
# 注意：
# 1. 这是数据契约示例，不是可直接运行的正式任务。
# 2. structure_path和目标残基仅用于演示字段格式。
# 3. 正式运行前必须由input层验证结构文件和残基是否真实存在。

schema_version: "1.0.0-dev0"

request_id: "example_hhh_exact_001"
config_version: "design_request_v1"

receptor:
  structure_path: "resources/receptors/example_receptor.cif"
  chain_id: "A"

target_patch:
  residues:
    - chain_id: "A"
      residue_number: 10
      insertion_code: ""
    - chain_id: "A"
      residue_number: 11
      insertion_code: ""
    - chain_id: "A"
      residue_number: 25
      insertion_code: ""

  padding_radius: 6.0
  off_patch_policy: "penalize"

binder:
  length_mode: "exact"
  exact_length: 58
  length_range: null

  allowed_topologies:
    - "HHH"

budget:
  max_scaffolds: 5000
  poses_per_scaffold: 100
  admitted_contexts: 50
  seed_sequences_per_context: 4
  mcts_simulations: 64
  max_mutation_fraction: 0.30
YAML


# =====================================================================
# 6. 生成单元测试
# =====================================================================

cat > "$TEST_STAGED" <<'PY'
"""
FoldBindRL DesignRequest数据契约单元测试。
"""

from __future__ import annotations

import json
from pathlib import Path

import pytest
import yaml

from foldbindrl.schema import (
    BinderSpec,
    ComputeBudget,
    DesignRequest,
    DesignRequestId,
    LengthMode,
    OffPatchPolicy,
    ReceptorSpec,
    ResidueRef,
    TargetPatchSpec,
)


def build_exact_request() -> DesignRequest:
    """构建一个标准exact长度设计请求。"""

    return DesignRequest(
        request_id=DesignRequestId(
            "test_exact_request_001"
        ),
        config_version="design_request_v1",
        receptor=ReceptorSpec(
            structure_path=Path(
                "resources/receptors/test.cif"
            ),
            chain_id="A",
        ),
        target_patch=TargetPatchSpec(
            residues=(
                ResidueRef("A", 10),
                ResidueRef("A", 11),
            ),
            padding_radius=6.0,
            off_patch_policy=(
                OffPatchPolicy.PENALIZE
            ),
        ),
        binder=BinderSpec(
            length_mode=LengthMode.EXACT,
            exact_length=58,
            allowed_topologies=("HHH",),
        ),
        budget=ComputeBudget(
            max_scaffolds=100,
            poses_per_scaffold=20,
            admitted_contexts=10,
            seed_sequences_per_context=2,
            mcts_simulations=16,
            max_mutation_fraction=0.25,
        ),
    )


def test_exact_request_fields() -> None:
    """检查标准exact请求的核心字段。"""

    request = build_exact_request()

    assert request.schema_version == "1.0.0-dev0"
    assert request.receptor.chain_id == "A"
    assert request.binder.length_mode is LengthMode.EXACT
    assert request.binder.exact_length == 58
    assert request.binder.minimum_length == 58
    assert request.binder.maximum_length == 58
    assert request.binder.allowed_topologies == ("HHH",)


def test_request_dictionary_round_trip() -> None:
    """完整请求应支持字典无损往返。"""

    original = build_exact_request()
    payload = original.to_dict()
    restored = DesignRequest.from_dict(payload)

    assert restored == original


def test_request_is_json_serializable() -> None:
    """序列化结果应可直接进入JSON。"""

    request = build_exact_request()

    encoded = json.dumps(
        request.to_dict(),
        sort_keys=True,
    )

    assert '"schema_version": "1.0.0-dev0"' in encoded
    assert '"length_mode": "exact"' in encoded
    assert '"allowed_topologies": ["HHH"]' in encoded


def test_range_length_mode() -> None:
    """range模式应正确提供最小和最大长度。"""

    binder = BinderSpec(
        length_mode="range",
        length_range=[50, 65],
        allowed_topologies=["HHH"],
    )

    assert binder.length_mode is LengthMode.RANGE
    assert binder.length_range == (50, 65)
    assert binder.minimum_length == 50
    assert binder.maximum_length == 65


def test_auto_length_mode() -> None:
    """auto模式不得预先指定长度。"""

    binder = BinderSpec(
        length_mode="auto",
        allowed_topologies=["HHH"],
    )

    assert binder.minimum_length is None
    assert binder.maximum_length is None


@pytest.mark.parametrize(
    "kwargs",
    [
        {
            "length_mode": "exact",
            "allowed_topologies": ["HHH"],
        },
        {
            "length_mode": "exact",
            "exact_length": 58,
            "length_range": [50, 65],
            "allowed_topologies": ["HHH"],
        },
        {
            "length_mode": "range",
            "exact_length": 58,
            "length_range": [50, 65],
            "allowed_topologies": ["HHH"],
        },
        {
            "length_mode": "range",
            "allowed_topologies": ["HHH"],
        },
        {
            "length_mode": "auto",
            "exact_length": 58,
            "allowed_topologies": ["HHH"],
        },
    ],
)
def test_invalid_length_combinations(
    kwargs: dict[str, object],
) -> None:
    """互相矛盾的长度字段必须被拒绝。"""

    with pytest.raises(ValueError):
        BinderSpec(**kwargs)  # type: ignore[arg-type]


def test_invalid_length_range_order() -> None:
    """长度区间下界不能大于上界。"""

    with pytest.raises(ValueError):
        BinderSpec(
            length_mode="range",
            length_range=[65, 50],
            allowed_topologies=["HHH"],
        )


def test_duplicate_topology_is_rejected() -> None:
    """拓扑列表不能包含重复项。"""

    with pytest.raises(ValueError):
        BinderSpec(
            length_mode="exact",
            exact_length=58,
            allowed_topologies=["HHH", "HHH"],
        )


def test_duplicate_patch_residue_is_rejected() -> None:
    """target patch不能包含重复残基。"""

    with pytest.raises(ValueError):
        TargetPatchSpec(
            residues=(
                ResidueRef("A", 10),
                ResidueRef("A", 10),
            )
        )


def test_patch_chain_must_match_receptor_chain() -> None:
    """目标区域必须属于当前受体设计链。"""

    with pytest.raises(ValueError):
        DesignRequest(
            request_id=DesignRequestId(
                "chain_mismatch_001"
            ),
            config_version="design_request_v1",
            receptor=ReceptorSpec(
                structure_path="receptor.cif",
                chain_id="A",
            ),
            target_patch=TargetPatchSpec(
                residues=(
                    ResidueRef("B", 10),
                )
            ),
            binder=BinderSpec(
                length_mode="exact",
                exact_length=58,
                allowed_topologies=["HHH"],
            ),
            budget=ComputeBudget(),
        )


@pytest.mark.parametrize(
    "field_name,value",
    [
        ("max_scaffolds", 0),
        ("poses_per_scaffold", -1),
        ("mcts_simulations", True),
        ("max_mutation_fraction", 1.1),
        ("max_mutation_fraction", -0.1),
    ],
)
def test_invalid_budget_values(
    field_name: str,
    value: object,
) -> None:
    """非法预算字段必须被拒绝。"""

    kwargs = {
        field_name: value,
    }

    with pytest.raises((TypeError, ValueError)):
        ComputeBudget(**kwargs)  # type: ignore[arg-type]


def test_schema_version_mismatch_is_rejected() -> None:
    """不能静默读取不兼容的数据契约。"""

    payload = build_exact_request().to_dict()
    payload["schema_version"] = "0.9.0"

    with pytest.raises(ValueError):
        DesignRequest.from_dict(payload)


def test_unknown_field_is_rejected() -> None:
    """字段拼写错误或未知字段不能被静默忽略。"""

    payload = build_exact_request().to_dict()
    payload["unexpected_field"] = True

    with pytest.raises(ValueError):
        DesignRequest.from_dict(payload)


def test_structure_path_does_not_require_existing_file() -> None:
    """
    schema层应允许尚未解析的可迁移相对路径。

    文件存在性由后续input层负责检查。
    """

    receptor = ReceptorSpec(
        structure_path=(
            "resources/receptors/not_created_yet.cif"
        ),
        chain_id="A",
    )

    assert receptor.structure_path == Path(
        "resources/receptors/not_created_yet.cif"
    )


def test_example_yaml_matches_contract() -> None:
    """项目中的示例YAML必须能够通过正式数据契约。"""

    project_root = Path(__file__).resolve().parents[3]

    example_path = (
        project_root
        / "configs"
        / "schema"
        / "design_request.example.yaml"
    )

    with example_path.open(
        "r",
        encoding="utf-8",
    ) as handle:
        payload = yaml.safe_load(handle)

    request = DesignRequest.from_dict(payload)

    assert request.request_id == (
        "example_hhh_exact_001"
    )
    assert request.binder.exact_length == 58
    assert request.binder.allowed_topologies == ("HHH",)
    assert len(request.target_patch.residues) == 3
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

for REQUIRED_FILE in \
    "$PROJECT/pyproject.toml" \
    "$PROJECT/src/foldbindrl/__init__.py" \
    "$PROJECT/src/foldbindrl/version.py" \
    "$SCHEMA_ROOT/contract_version.py" \
    "$SCHEMA_ROOT/enums.py" \
    "$SCHEMA_ROOT/identifiers.py" \
    "$SCHEMA_INIT_TARGET"
do
    if [ ! -s "$REQUIRED_FILE" ]; then
        STATUS=FAIL
        echo "MISSING_STAGE_1A_FILE=$REQUIRED_FILE" \
            >> "$REPORT/preflight_errors.txt"
    fi
done

if [ -e "$SCHEMA_ROOT/version.py" ]; then
    STATUS=FAIL
    echo "AMBIGUOUS_SCHEMA_VERSION_FILE_PRESENT=true" \
        >> "$REPORT/preflight_errors.txt"
fi


# =====================================================================
# 9. 安装和更新文件
# =====================================================================

if [ "$STATUS" = PASS ]; then
    install_new_file \
        "$DESIGN_REQUEST_STAGED" \
        "$DESIGN_REQUEST_TARGET" \
        "src/foldbindrl/schema/design_request.py"

    install_new_file \
        "$TEST_STAGED" \
        "$TEST_TARGET" \
        "tests/unit/schema/test_design_request.py"

    install_new_file \
        "$EXAMPLE_STAGED" \
        "$EXAMPLE_TARGET" \
        "configs/schema/design_request.example.yaml"

    update_known_file \
        "$SCHEMA_INIT_BEFORE" \
        "$SCHEMA_INIT_AFTER" \
        "$SCHEMA_INIT_TARGET" \
        "src/foldbindrl/schema/__init__.py"
fi


# =====================================================================
# 10. Python语法检查
#
# 使用compile检查源码，不创建额外pyc缓存。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$DESIGN_REQUEST_TARGET" \
        "$SCHEMA_INIT_TARGET" \
        "$TEST_TARGET" <<'PY' \
        > "$REPORT/python_syntax_check.log" \
        2> "$REPORT/python_syntax_check_error.log"
from __future__ import annotations

import sys
from pathlib import Path

for raw_path in sys.argv[1:]:
    path = Path(raw_path)
    source = path.read_text(encoding="utf-8")
    compile(source, str(path), "exec")
    print(f"OK\t{path}")
PY

    SYNTAX_CHECK_RC=$?

    if [ "$SYNTAX_CHECK_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# =====================================================================
# 11. 干净子进程导入验证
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
    "request_id": None,
    "schema_version": None,
    "exact_length": None,
    "inside_project": False,
    "error": None,
}

try:
    from foldbindrl.schema import (
        BinderSpec,
        ComputeBudget,
        DesignRequest,
        DesignRequestId,
        ReceptorSpec,
        ResidueRef,
        TargetPatchSpec,
    )

    import foldbindrl.schema.design_request as module

    module_file = Path(module.__file__).resolve()

    try:
        module_file.relative_to(project_root)
        inside_project = True
    except ValueError:
        inside_project = False

    request = DesignRequest(
        request_id=DesignRequestId(
            "import_smoke_001"
        ),
        config_version="design_request_v1",
        receptor=ReceptorSpec(
            structure_path="receptor.cif",
            chain_id="A",
        ),
        target_patch=TargetPatchSpec(
            residues=(
                ResidueRef("A", 10),
            )
        ),
        binder=BinderSpec(
            length_mode="exact",
            exact_length=58,
            allowed_topologies=("HHH",),
        ),
        budget=ComputeBudget(
            mcts_simulations=4
        ),
    )

    result.update(
        {
            "module_file": str(module_file),
            "request_id": str(request.request_id),
            "schema_version": request.schema_version,
            "exact_length": (
                request.binder.exact_length
            ),
            "inside_project": inside_project,
            "ok": (
                inside_project
                and request.schema_version
                == "1.0.0-dev0"
                and request.binder.exact_length == 58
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
# 12. 运行Stage 1A和Stage 1B单元测试
#
# 同时执行Stage 1A测试，确认新增DesignRequest没有破坏基础契约。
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
    DESIGN_REQUEST_READY=true
else
    DESIGN_REQUEST_READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 "$REPORT/pytest.log" 2>/dev/null
)

{
    echo "DESIGN_REQUEST_STATUS=$STATUS"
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
    echo "DESIGN_REQUEST_READY=$DESIGN_REQUEST_READY"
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
