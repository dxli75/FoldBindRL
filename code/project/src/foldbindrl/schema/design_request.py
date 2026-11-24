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
