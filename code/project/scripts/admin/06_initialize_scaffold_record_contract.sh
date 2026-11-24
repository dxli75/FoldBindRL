#!/usr/bin/env bash
#
# FoldBindRL Stage 1D：ScaffoldRecord数据契约
# ============================================
#
# 本脚本建立：
#
#   src/foldbindrl/schema/scaffold_record.py
#
# 其中定义：
#
#   SecondaryStructureClass
#       规范化的二级结构类别。
#
#   SecondaryStructureSegment
#       一个连续的二级结构片段。
#
#   ScaffoldRecord
#       一个已经完成基础规范化、可以进入骨架库索引的数据记录。
#
# ScaffoldRecord包含：
#
#   scaffold_id
#       骨架稳定ID。
#
#   sequence
#       骨架原始父序列。
#
#   length
#       序列长度，必须与sequence严格一致。
#
#   topology_class
#       拓扑类别，例如HHH、all_alpha。
#
#   topology_fingerprint
#       更细粒度的拓扑指纹。
#
#   structure_path
#       规范化单体骨架结构路径。
#
#   sse_segments
#       Secondary Structure Element（二级结构单元）片段。
#
#   core_positions
#       折叠核心位置。
#
#   surface_positions
#       表面位置。
#
#   structure_cluster
#       结构去冗余簇ID。
#
#   source_category
#       骨架来源类别：
#         GENERIC_MONOMER
#         TARGET_SPECIFIC_DESIGN
#         UNKNOWN
#
#   provenance_hash
#       来源及规范化记录的SHA-256哈希。
#
# 重要约定
# --------
# 1. core_positions、surface_positions以及SSE区间全部使用：
#
#       1-based sequence position（从1开始的序列位置）
#
#    它们不是PDB residue number。
#
# 2. ScaffoldRecord代表“规范化后、可进入索引”的记录。
#    原始文件解析失败、DSSP失败等状态以后由scaffold_library
#    的审计记录保存，不塞进ScaffoldRecord。
#
# 3. source_category只记录来源属性。
#    GENERIC_MONOMER并不意味着已经通过长度、质量和拓扑等全部门控。
#
# 4. source_eligible_for_generic_retrieval属性只回答：
#
#       来源上是否允许进入通用骨架检索
#
#    不代表最终检索一定接受该骨架。
#
# 5. 本阶段不读取真实骨架、不计算DSSP、不聚类、不计算hash。
#
# 6. 不复制旧FoldBindRL代码或数据库。
#
# 7. 不启动ESMFold、Boltz或PyRosetta。
#
# 文件安全原则
# ------------
# - 新文件不存在：创建。
# - 内容一致：保持不变。
# - 已存在但内容不同：不覆盖，写入冲突报告。
# - schema/__init__.py只通过明确文本锚点做受控修改。
# - 不使用顶层set -e。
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
REPORT=/tmp/a_x/foldbindrl_next_scaffold_record_$STAMP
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

SCAFFOLD_TARGET="$SCHEMA_ROOT/scaffold_record.py"
SCHEMA_INIT_TARGET="$SCHEMA_ROOT/__init__.py"

EXAMPLE_TARGET="$PROJECT/configs/schema/scaffold_record.example.yaml"
TEST_TARGET="$PROJECT/tests/unit/schema/test_scaffold_record.py"

SCAFFOLD_STAGED="$STAGED/src/foldbindrl/schema/scaffold_record.py"
EXAMPLE_STAGED="$STAGED/configs/schema/scaffold_record.example.yaml"
TEST_STAGED="$STAGED/tests/unit/schema/test_scaffold_record.py"


# =====================================================================
# 2. 生成ScaffoldRecord数据契约
# =====================================================================

cat > "$SCAFFOLD_STAGED" <<'PY'
"""
FoldBindRL骨架记录数据契约。

本模块定义规范化骨架库中的基础记录：

- SecondaryStructureClass（二级结构类别）；
- SecondaryStructureSegment（二级结构片段）；
- ScaffoldRecord（骨架记录）。

数据流位置
----------
原始骨架资源
    ↓
结构规范化
    ↓
序列 / DSSP / 拓扑 / core-surface解析
    ↓
结构聚类与来源审计
    ↓
ScaffoldRecord
    ↓
scaffold index
    ↓
按长度、拓扑、质量和来源进行骨架检索

职责边界
--------
本模块负责：

1. 骨架记录字段定义；
2. 基础序列合法性；
3. 长度一致性；
4. SSE区间合法性；
5. core/surface位置合法性；
6. 来源类别规范化；
7. provenance hash格式校验；
8. JSON/YAML兼容序列化。

本模块不负责：

1. 读取PDB/mmCIF；
2. 运行DSSP；
3. 判断实际二级结构；
4. 计算SASA；
5. 计算core/surface；
6. 结构聚类；
7. 计算SHA-256；
8. 判断结构质量；
9. 执行最终骨架检索。

这些工作属于后续scaffold_library和topology模块。
"""

from __future__ import annotations

import re
from collections.abc import Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from .contract_version import SCHEMA_VERSION
from .enums import (
    ScaffoldSourceCategory,
    StringEnum,
)
from .identifiers import (
    ScaffoldId,
    require_identifier,
)


# 20种标准蛋白质氨基酸。
_CANONICAL_AMINO_ACIDS = frozenset(
    "ACDEFGHIKLMNPQRSTVWY"
)

# SHA-256必须是64位十六进制字符串。
_SHA256_PATTERN = re.compile(
    r"^[0-9a-fA-F]{64}$"
)


class SecondaryStructureClass(StringEnum):
    """
    规范化二级结构类别。

    HELIX
        α/3-10/π等螺旋在高层拓扑处理中统一归入helix。

    STRAND
        β-strand / β-bridge等片层相关结构。

    COIL
        未形成稳定规则二级结构的区域。

    TURN
        明确的turn/bend连接区域。

    OTHER
        DSSP或其他解析器输出无法归入上述类别的情况。

    注意
    ----
    这是FoldBindRL用于拓扑建模的“规范化类别”，
    并不替代原始DSSP代码。

    后续scaffold index可以同时保存原始DSSP字符串。
    """

    HELIX = "helix"
    STRAND = "strand"
    COIL = "coil"
    TURN = "turn"
    OTHER = "other"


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
    """拒绝未知字段，避免拼写错误被静默忽略。"""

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


def _require_positive_integer(
    value: Any,
    *,
    field_name: str,
) -> int:
    """
    要求严格正整数。

    bool虽然是int子类，但不能作为序列位置或长度。
    """

    if isinstance(value, bool) or not isinstance(
        value,
        int,
    ):
        raise TypeError(
            f"{field_name} must be int and must not be bool"
        )

    if value < 1:
        raise ValueError(
            f"{field_name} must be >= 1, got {value}"
        )

    return value


def _normalize_structure_path(
    value: str | Path,
) -> Path:
    """
    规范化结构路径，但不检查文件是否存在。

    文件存在性和真实结构合法性由后续scaffold loader处理。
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
            "structure_path must be str or Path"
        )

    if path.name in {"", ".", ".."}:
        raise ValueError(
            "structure_path must identify a structure file"
        )

    return path


def _normalize_sequence(
    value: str,
) -> str:
    """
    规范化蛋白质序列。

    当前骨架库只接受标准20种氨基酸。
    不允许X、B、Z、U、O或gap。
    """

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
        - _CANONICAL_AMINO_ACIDS
    )

    if invalid:
        raise ValueError(
            "sequence contains non-canonical amino acids: "
            f"{invalid!r}"
        )

    return sequence


def _coerce_source_category(
    value: ScaffoldSourceCategory | str,
) -> ScaffoldSourceCategory:
    """将字符串转换为正式骨架来源枚举。"""

    if isinstance(
        value,
        ScaffoldSourceCategory,
    ):
        return value

    if isinstance(value, str):
        normalized = value.strip()

        try:
            return ScaffoldSourceCategory(
                normalized
            )
        except ValueError as exc:
            raise ValueError(
                "unsupported source_category: "
                f"{value!r}"
            ) from exc

    raise TypeError(
        "source_category must be "
        "ScaffoldSourceCategory or str"
    )


def _coerce_sse_class(
    value: SecondaryStructureClass | str,
) -> SecondaryStructureClass:
    """将字符串转换为标准二级结构类别。"""

    if isinstance(
        value,
        SecondaryStructureClass,
    ):
        return value

    if isinstance(value, str):
        normalized = value.strip().lower()

        try:
            return SecondaryStructureClass(
                normalized
            )
        except ValueError as exc:
            raise ValueError(
                "unsupported sse_class: "
                f"{value!r}"
            ) from exc

    raise TypeError(
        "sse_class must be "
        "SecondaryStructureClass or str"
    )


def _normalize_provenance_hash(
    value: str,
) -> str:
    """
    规范化SHA-256 provenance hash。

    统一保存为小写64位十六进制。
    """

    if not isinstance(value, str):
        raise TypeError(
            "provenance_hash must be str"
        )

    normalized = value.strip()

    if not _SHA256_PATTERN.fullmatch(
        normalized
    ):
        raise ValueError(
            "provenance_hash must be a "
            "64-character SHA-256 hexadecimal string"
        )

    return normalized.lower()


def _normalize_positions(
    value: Sequence[int],
    *,
    field_name: str,
    length: int,
) -> tuple[int, ...]:
    """
    规范化1-based序列位置集合。

    输出自动按升序排列，但输入不允许重复位置。
    """

    if isinstance(
        value,
        (str, bytes),
    ) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            f"{field_name} must be a sequence of integers"
        )

    positions: list[int] = []
    seen: set[int] = set()

    for index, item in enumerate(value):
        position = _require_positive_integer(
            item,
            field_name=f"{field_name}[{index}]",
        )

        if position > length:
            raise ValueError(
                f"{field_name}[{index}]={position} "
                f"exceeds sequence length {length}"
            )

        if position in seen:
            raise ValueError(
                f"{field_name} contains duplicate position: "
                f"{position}"
            )

        seen.add(position)
        positions.append(position)

    return tuple(
        sorted(positions)
    )


@dataclass(
    frozen=True,
    slots=True,
    order=True,
)
class SecondaryStructureSegment:
    """
    连续二级结构片段。

    所有位置均采用：

        1-based sequence position

    并且start_position和end_position均为闭区间。

    例如：

        start_position = 2
        end_position = 16

    表示序列第2到第16位。
    """

    segment_id: str
    sse_class: SecondaryStructureClass
    start_position: int
    end_position: int

    def __post_init__(self) -> None:
        """执行字段规范化和区间检查。"""

        segment_id = require_identifier(
            self.segment_id,
            field_name="segment_id",
        )

        sse_class = _coerce_sse_class(
            self.sse_class
        )

        start_position = _require_positive_integer(
            self.start_position,
            field_name="start_position",
        )

        end_position = _require_positive_integer(
            self.end_position,
            field_name="end_position",
        )

        if start_position > end_position:
            raise ValueError(
                "start_position must not exceed "
                "end_position"
            )

        object.__setattr__(
            self,
            "segment_id",
            segment_id,
        )
        object.__setattr__(
            self,
            "sse_class",
            sse_class,
        )
        object.__setattr__(
            self,
            "start_position",
            start_position,
        )
        object.__setattr__(
            self,
            "end_position",
            end_position,
        )

    @property
    def length(self) -> int:
        """返回当前二级结构片段长度。"""

        return (
            self.end_position
            - self.start_position
            + 1
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON/YAML兼容字典。"""

        return {
            "segment_id": self.segment_id,
            "sse_class": self.sse_class.value,
            "start_position": self.start_position,
            "end_position": self.end_position,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "SecondaryStructureSegment":
        """从普通字典构建二级结构片段。"""

        data = _require_mapping(
            data,
            field_name="sse_segment",
        )

        allowed_keys = {
            "segment_id",
            "sse_class",
            "start_position",
            "end_position",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="SecondaryStructureSegment",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="SecondaryStructureSegment",
        )

        return cls(
            segment_id=data["segment_id"],
            sse_class=data["sse_class"],
            start_position=data["start_position"],
            end_position=data["end_position"],
        )


def _normalize_sse_segments(
    value: Sequence[
        SecondaryStructureSegment
        | Mapping[str, Any]
    ],
    *,
    length: int,
) -> tuple[SecondaryStructureSegment, ...]:
    """
    规范化SSE片段。

    规则
    ----
    1. 至少包含一个片段；
    2. 每个片段必须位于1..length；
    3. segment_id不能重复；
    4. 片段之间不能重叠；
    5. 输出按start_position排序。

    当前不要求SSE片段覆盖全部序列，
    因为未标注区域可以由后续拓扑解析器处理。
    """

    if isinstance(
        value,
        (str, bytes),
    ) or not isinstance(
        value,
        Sequence,
    ):
        raise TypeError(
            "sse_segments must be a sequence"
        )

    if not value:
        raise ValueError(
            "sse_segments must not be empty"
        )

    segments: list[
        SecondaryStructureSegment
    ] = []

    seen_ids: set[str] = set()

    for index, item in enumerate(value):
        if isinstance(
            item,
            SecondaryStructureSegment,
        ):
            segment = item

        elif isinstance(item, Mapping):
            segment = (
                SecondaryStructureSegment.from_dict(
                    item
                )
            )

        else:
            raise TypeError(
                "sse_segments"
                f"[{index}] must be "
                "SecondaryStructureSegment or mapping"
            )

        if segment.segment_id in seen_ids:
            raise ValueError(
                "duplicate SSE segment_id: "
                f"{segment.segment_id!r}"
            )

        if segment.end_position > length:
            raise ValueError(
                "SSE segment exceeds sequence length: "
                f"{segment.segment_id!r}"
            )

        seen_ids.add(
            segment.segment_id
        )
        segments.append(segment)

    segments.sort(
        key=lambda segment: (
            segment.start_position,
            segment.end_position,
            segment.segment_id,
        )
    )

    previous: (
        SecondaryStructureSegment | None
    ) = None

    for segment in segments:
        if (
            previous is not None
            and segment.start_position
            <= previous.end_position
        ):
            raise ValueError(
                "SSE segments must not overlap: "
                f"{previous.segment_id!r} and "
                f"{segment.segment_id!r}"
            )

        previous = segment

    return tuple(segments)


@dataclass(frozen=True, slots=True)
class ScaffoldRecord:
    """
    FoldBindRL规范化骨架记录。

    该对象代表已经完成基础解析、来源标注和结构聚类，
    可以进入骨架索引的数据记录。

    注意
    ----
    ScaffoldRecord本身不表示该骨架已经被FoldBindRL接受。

    后续仍需执行：

    - 用户长度过滤；
    - topology过滤；
    - 单体结构质量过滤；
    - structure cluster去冗余；
    - provenance/source gate；
    - pose sampling；
    - scaffold–pose admission gate。
    """

    scaffold_id: ScaffoldId
    sequence: str
    length: int

    topology_class: str
    topology_fingerprint: str

    structure_path: Path

    sse_segments: tuple[
        SecondaryStructureSegment,
        ...,
    ]

    core_positions: tuple[int, ...]
    surface_positions: tuple[int, ...]

    structure_cluster: str

    source_category: ScaffoldSourceCategory

    provenance_hash: str

    def __post_init__(self) -> None:
        """执行骨架记录的完整基础一致性检查。"""

        scaffold_id = ScaffoldId(
            require_identifier(
                self.scaffold_id,
                field_name="scaffold_id",
            )
        )

        sequence = _normalize_sequence(
            self.sequence
        )

        length = _require_positive_integer(
            self.length,
            field_name="length",
        )

        if len(sequence) != length:
            raise ValueError(
                "sequence length mismatch: "
                f"declared length={length}, "
                f"actual length={len(sequence)}"
            )

        topology_class = require_identifier(
            self.topology_class,
            field_name="topology_class",
        )

        topology_fingerprint = require_identifier(
            self.topology_fingerprint,
            field_name="topology_fingerprint",
        )

        structure_path = _normalize_structure_path(
            self.structure_path
        )

        sse_segments = _normalize_sse_segments(
            self.sse_segments,
            length=length,
        )

        core_positions = _normalize_positions(
            self.core_positions,
            field_name="core_positions",
            length=length,
        )

        surface_positions = _normalize_positions(
            self.surface_positions,
            field_name="surface_positions",
            length=length,
        )

        overlap = sorted(
            set(core_positions)
            & set(surface_positions)
        )

        if overlap:
            raise ValueError(
                "core_positions and surface_positions "
                "must be disjoint; overlap="
                f"{overlap!r}"
            )

        structure_cluster = require_identifier(
            self.structure_cluster,
            field_name="structure_cluster",
        )

        source_category = _coerce_source_category(
            self.source_category
        )

        provenance_hash = (
            _normalize_provenance_hash(
                self.provenance_hash
            )
        )

        object.__setattr__(
            self,
            "scaffold_id",
            scaffold_id,
        )
        object.__setattr__(
            self,
            "sequence",
            sequence,
        )
        object.__setattr__(
            self,
            "length",
            length,
        )
        object.__setattr__(
            self,
            "topology_class",
            topology_class,
        )
        object.__setattr__(
            self,
            "topology_fingerprint",
            topology_fingerprint,
        )
        object.__setattr__(
            self,
            "structure_path",
            structure_path,
        )
        object.__setattr__(
            self,
            "sse_segments",
            sse_segments,
        )
        object.__setattr__(
            self,
            "core_positions",
            core_positions,
        )
        object.__setattr__(
            self,
            "surface_positions",
            surface_positions,
        )
        object.__setattr__(
            self,
            "structure_cluster",
            structure_cluster,
        )
        object.__setattr__(
            self,
            "source_category",
            source_category,
        )
        object.__setattr__(
            self,
            "provenance_hash",
            provenance_hash,
        )

    @property
    def schema_version(self) -> str:
        """返回当前对象的数据契约版本。"""

        return SCHEMA_VERSION

    @property
    def source_eligible_for_generic_retrieval(
        self,
    ) -> bool:
        """
        返回来源属性是否允许进入通用骨架检索。

        只有GENERIC_MONOMER返回True。

        该属性不替代后续长度、拓扑、质量和多样性门控。
        """

        return (
            self.source_category
            is ScaffoldSourceCategory.GENERIC_MONOMER
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为稳定JSON/YAML兼容字典。"""

        return {
            "schema_version": SCHEMA_VERSION,
            "scaffold_id": str(self.scaffold_id),
            "sequence": self.sequence,
            "length": self.length,
            "topology_class": self.topology_class,
            "topology_fingerprint": (
                self.topology_fingerprint
            ),
            "structure_path": str(
                self.structure_path
            ),
            "sse_segments": [
                segment.to_dict()
                for segment in self.sse_segments
            ],
            "core_positions": list(
                self.core_positions
            ),
            "surface_positions": list(
                self.surface_positions
            ),
            "structure_cluster": (
                self.structure_cluster
            ),
            "source_category": (
                self.source_category.value
            ),
            "provenance_hash": (
                self.provenance_hash
            ),
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ScaffoldRecord":
        """
        从JSON/YAML兼容字典构建骨架记录。

        当前对schema_version执行严格匹配。
        """

        data = _require_mapping(
            data,
            field_name="scaffold_record",
        )

        allowed_keys = {
            "schema_version",
            "scaffold_id",
            "sequence",
            "length",
            "topology_class",
            "topology_fingerprint",
            "structure_path",
            "sse_segments",
            "core_positions",
            "surface_positions",
            "structure_cluster",
            "source_category",
            "provenance_hash",
        }

        _reject_unknown_keys(
            data,
            allowed_keys=allowed_keys,
            object_name="ScaffoldRecord",
        )

        _require_keys(
            data,
            required_keys=allowed_keys,
            object_name="ScaffoldRecord",
        )

        if data["schema_version"] != SCHEMA_VERSION:
            raise ValueError(
                "unsupported schema_version: "
                f"{data['schema_version']!r}; "
                f"expected {SCHEMA_VERSION!r}"
            )

        return cls(
            scaffold_id=ScaffoldId(
                data["scaffold_id"]
            ),
            sequence=data["sequence"],
            length=data["length"],
            topology_class=data[
                "topology_class"
            ],
            topology_fingerprint=data[
                "topology_fingerprint"
            ],
            structure_path=data[
                "structure_path"
            ],
            sse_segments=data[
                "sse_segments"
            ],
            core_positions=data[
                "core_positions"
            ],
            surface_positions=data[
                "surface_positions"
            ],
            structure_cluster=data[
                "structure_cluster"
            ],
            source_category=data[
                "source_category"
            ],
            provenance_hash=data[
                "provenance_hash"
            ],
        )


__all__ = [
    "SecondaryStructureClass",
    "SecondaryStructureSegment",
    "ScaffoldRecord",
]
PY


# =====================================================================
# 3. 生成示例ScaffoldRecord YAML
#
# 示例只是字段格式，不代表已经导入了真实Cao骨架。
# =====================================================================

cat > "$EXAMPLE_STAGED" <<'YAML'
# FoldBindRL ScaffoldRecord示例
#
# 这是数据契约示例，不是正式骨架库记录。
#
# 所有core_positions、surface_positions和SSE区间都使用：
#   1-based sequence position
#
# 不使用PDB residue number。

schema_version: "1.0.0-dev0"

scaffold_id: "generic_hhh_scaffold_0001"

sequence: "AEKLAKLEAAGADKPEADKLAEAGADKPEADKLAEAGADKPEADKLAEAGADKPEAAA"
length: 58

topology_class: "HHH"
topology_fingerprint: "HHH.h3.v1"

structure_path: "resources/scaffold_library/normalized/generic_hhh_scaffold_0001.cif"

sse_segments:
  - segment_id: "H1"
    sse_class: "helix"
    start_position: 2
    end_position: 16

  - segment_id: "H2"
    sse_class: "helix"
    start_position: 21
    end_position: 35

  - segment_id: "H3"
    sse_class: "helix"
    start_position: 40
    end_position: 55

core_positions:
  - 3
  - 6
  - 10
  - 13
  - 23
  - 27
  - 31
  - 42
  - 46
  - 50

surface_positions:
  - 2
  - 5
  - 8
  - 11
  - 14
  - 22
  - 25
  - 29
  - 33
  - 41
  - 44
  - 48
  - 53

structure_cluster: "hhh_cluster_001"

# 正式通用骨架检索只能接受GENERIC_MONOMER来源。
source_category: "GENERIC_MONOMER"

# 示例SHA-256，仅展示格式。
provenance_hash: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
YAML


# =====================================================================
# 4. 生成ScaffoldRecord单元测试
# =====================================================================

cat > "$TEST_STAGED" <<'PY'
"""
FoldBindRL ScaffoldRecord数据契约单元测试。
"""

from __future__ import annotations

import json
from pathlib import Path

import pytest
import yaml

from foldbindrl.schema import (
    ScaffoldId,
    ScaffoldRecord,
    ScaffoldSourceCategory,
    SecondaryStructureClass,
    SecondaryStructureSegment,
)


SEQUENCE_58 = (
    "AEKLAKLEAAGADKPE"
    "ADKLAEAGADKPEADK"
    "LAEAGADKPEADKLAE"
    "AGADKPEAAA"
)

SHA256_EXAMPLE = (
    "0123456789abcdef"
    "0123456789abcdef"
    "0123456789abcdef"
    "0123456789abcdef"
)


def build_scaffold(
    *,
    source_category: (
        ScaffoldSourceCategory | str
    ) = ScaffoldSourceCategory.GENERIC_MONOMER,
) -> ScaffoldRecord:
    """构建一个标准58 aa HHH测试骨架。"""

    return ScaffoldRecord(
        scaffold_id=ScaffoldId(
            "generic_hhh_scaffold_0001"
        ),
        sequence=SEQUENCE_58,
        length=58,
        topology_class="HHH",
        topology_fingerprint="HHH.h3.v1",
        structure_path=(
            "resources/scaffold_library/"
            "normalized/test.cif"
        ),
        sse_segments=(
            SecondaryStructureSegment(
                segment_id="H1",
                sse_class="helix",
                start_position=2,
                end_position=16,
            ),
            SecondaryStructureSegment(
                segment_id="H2",
                sse_class="helix",
                start_position=21,
                end_position=35,
            ),
            SecondaryStructureSegment(
                segment_id="H3",
                sse_class="helix",
                start_position=40,
                end_position=55,
            ),
        ),
        core_positions=(
            3,
            6,
            10,
            13,
            23,
            27,
            31,
            42,
            46,
            50,
        ),
        surface_positions=(
            2,
            5,
            8,
            11,
            14,
            22,
            25,
            29,
            33,
            41,
            44,
            48,
            53,
        ),
        structure_cluster="hhh_cluster_001",
        source_category=source_category,
        provenance_hash=SHA256_EXAMPLE,
    )


def test_sequence_fixture_length() -> None:
    """测试使用的示例序列必须确实为58 aa。"""

    assert len(SEQUENCE_58) == 58


def test_scaffold_core_fields() -> None:
    """检查标准ScaffoldRecord核心字段。"""

    scaffold = build_scaffold()

    assert scaffold.schema_version == "1.0.0-dev0"
    assert scaffold.length == 58
    assert scaffold.topology_class == "HHH"

    assert (
        scaffold.source_category
        is ScaffoldSourceCategory.GENERIC_MONOMER
    )

    assert scaffold.core_positions == (
        3,
        6,
        10,
        13,
        23,
        27,
        31,
        42,
        46,
        50,
    )

    assert len(scaffold.sse_segments) == 3


def test_sse_segment_properties() -> None:
    """SSE片段应使用闭区间1-based位置。"""

    segment = SecondaryStructureSegment(
        segment_id="H1",
        sse_class="helix",
        start_position=2,
        end_position=16,
    )

    assert (
        segment.sse_class
        is SecondaryStructureClass.HELIX
    )

    assert segment.length == 15


def test_source_eligibility() -> None:
    """只有GENERIC_MONOMER来源允许进入通用检索。"""

    generic = build_scaffold(
        source_category="GENERIC_MONOMER"
    )

    target_specific = build_scaffold(
        source_category="TARGET_SPECIFIC_DESIGN"
    )

    unknown = build_scaffold(
        source_category="UNKNOWN"
    )

    assert (
        generic.source_eligible_for_generic_retrieval
        is True
    )

    assert (
        target_specific
        .source_eligible_for_generic_retrieval
        is False
    )

    assert (
        unknown.source_eligible_for_generic_retrieval
        is False
    )


def test_dictionary_round_trip() -> None:
    """ScaffoldRecord应支持字典无损往返。"""

    original = build_scaffold()

    restored = ScaffoldRecord.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_json_serialization() -> None:
    """ScaffoldRecord输出必须可直接JSON序列化。"""

    encoded = json.dumps(
        build_scaffold().to_dict(),
        sort_keys=True,
    )

    assert (
        '"source_category": "GENERIC_MONOMER"'
        in encoded
    )

    assert '"topology_class": "HHH"' in encoded


def test_declared_length_must_match_sequence() -> None:
    """声明长度必须与真实序列长度一致。"""

    with pytest.raises(ValueError):
        ScaffoldRecord(
            scaffold_id=ScaffoldId(
                "bad_length_scaffold"
            ),
            sequence=SEQUENCE_58,
            length=57,
            topology_class="HHH",
            topology_fingerprint="HHH.h3.v1",
            structure_path="test.cif",
            sse_segments=(
                SecondaryStructureSegment(
                    "H1",
                    "helix",
                    2,
                    16,
                ),
            ),
            core_positions=(),
            surface_positions=(),
            structure_cluster="cluster_001",
            source_category="GENERIC_MONOMER",
            provenance_hash=SHA256_EXAMPLE,
        )


def test_noncanonical_sequence_is_rejected() -> None:
    """骨架父序列当前只接受标准20种氨基酸。"""

    bad_sequence = (
        SEQUENCE_58[:-1]
        + "X"
    )

    with pytest.raises(ValueError):
        ScaffoldRecord(
            scaffold_id=ScaffoldId(
                "bad_sequence_scaffold"
            ),
            sequence=bad_sequence,
            length=58,
            topology_class="HHH",
            topology_fingerprint="HHH.h3.v1",
            structure_path="test.cif",
            sse_segments=(
                SecondaryStructureSegment(
                    "H1",
                    "helix",
                    2,
                    16,
                ),
            ),
            core_positions=(),
            surface_positions=(),
            structure_cluster="cluster_001",
            source_category="GENERIC_MONOMER",
            provenance_hash=SHA256_EXAMPLE,
        )


def test_core_and_surface_must_be_disjoint() -> None:
    """同一位置不能同时被标记为core和surface。"""

    scaffold = build_scaffold().to_dict()

    scaffold["surface_positions"].append(3)

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_position_must_be_inside_sequence() -> None:
    """core/surface位置不能超出序列长度。"""

    scaffold = build_scaffold().to_dict()

    scaffold["core_positions"].append(59)

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_overlapping_sse_segments_are_rejected() -> None:
    """SSE片段之间不能发生位置重叠。"""

    scaffold = build_scaffold().to_dict()

    scaffold["sse_segments"] = [
        {
            "segment_id": "H1",
            "sse_class": "helix",
            "start_position": 2,
            "end_position": 16,
        },
        {
            "segment_id": "H2",
            "sse_class": "helix",
            "start_position": 16,
            "end_position": 30,
        },
    ]

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_sse_must_not_exceed_sequence_length() -> None:
    """SSE区间不能越过序列末端。"""

    scaffold = build_scaffold().to_dict()

    scaffold["sse_segments"] = [
        {
            "segment_id": "H1",
            "sse_class": "helix",
            "start_position": 2,
            "end_position": 59,
        },
    ]

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_provenance_hash_is_normalized() -> None:
    """SHA-256输入可为大写，但内部统一保存小写。"""

    scaffold = build_scaffold().to_dict()

    scaffold["provenance_hash"] = (
        SHA256_EXAMPLE.upper()
    )

    restored = ScaffoldRecord.from_dict(
        scaffold
    )

    assert (
        restored.provenance_hash
        == SHA256_EXAMPLE
    )


@pytest.mark.parametrize(
    "bad_hash",
    [
        "",
        "abc123",
        "g" * 64,
        "0" * 63,
        "0" * 65,
    ],
)
def test_invalid_provenance_hash_is_rejected(
    bad_hash: str,
) -> None:
    """provenance_hash必须为标准SHA-256字符串。"""

    scaffold = build_scaffold().to_dict()

    scaffold["provenance_hash"] = bad_hash

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_schema_version_mismatch_is_rejected() -> None:
    """不同数据契约版本不能被静默读取。"""

    scaffold = build_scaffold().to_dict()

    scaffold["schema_version"] = "0.9.0"

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_unknown_field_is_rejected() -> None:
    """未知字段不能被静默忽略。"""

    scaffold = build_scaffold().to_dict()

    scaffold["unexpected_field"] = True

    with pytest.raises(ValueError):
        ScaffoldRecord.from_dict(scaffold)


def test_structure_path_does_not_need_to_exist() -> None:
    """schema层不负责检查实际结构文件是否存在。"""

    scaffold = build_scaffold()

    assert scaffold.structure_path == Path(
        "resources/scaffold_library/"
        "normalized/test.cif"
    )


def test_example_yaml_matches_contract() -> None:
    """项目示例YAML必须满足正式ScaffoldRecord契约。"""

    project_root = Path(__file__).resolve().parents[3]

    example_path = (
        project_root
        / "configs"
        / "schema"
        / "scaffold_record.example.yaml"
    )

    with example_path.open(
        "r",
        encoding="utf-8",
    ) as handle:
        payload = yaml.safe_load(handle)

    scaffold = ScaffoldRecord.from_dict(
        payload
    )

    assert scaffold.length == 58

    assert (
        scaffold.source_category
        is ScaffoldSourceCategory.GENERIC_MONOMER
    )

    assert (
        scaffold.source_eligible_for_generic_retrieval
        is True
    )

    assert len(scaffold.sse_segments) == 3
PY


# =====================================================================
# 5. 安全安装新文件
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
# 6. 安全更新schema/__init__.py
#
# 不整文件覆盖。
#
# 只在确认Stage 1C的InteractionAnchor导出存在后，
# 插入ScaffoldRecord相关导入和__all__项。
#
# 若文件内容不符合预期，则不修改。
# =====================================================================

update_schema_init() {
    local TARGET_FILE="$1"

    "$PYTHON" \
        - "$TARGET_FILE" "$REPORT" <<'PY'
from __future__ import annotations

import sys
from pathlib import Path

target = Path(sys.argv[1])
report = Path(sys.argv[2])

text = target.read_text(
    encoding="utf-8"
)

import_block = """from .scaffold_record import (
    ScaffoldRecord,
    SecondaryStructureClass,
    SecondaryStructureSegment,
)
"""

required_anchor_import = """from .interaction_anchor import (
    CANONICAL_AMINO_ACIDS,
    InteractionAnchor,
)
"""

old_all_tail = """    "CANONICAL_AMINO_ACIDS",
    "InteractionAnchor",
]
"""

new_all_tail = """    "CANONICAL_AMINO_ACIDS",
    "InteractionAnchor",
    "SecondaryStructureClass",
    "SecondaryStructureSegment",
    "ScaffoldRecord",
]
"""

# 已经更新过时直接视为幂等成功。
already_updated = (
    import_block in text
    and new_all_tail in text
)

if already_updated:
    print("UNCHANGED")
    raise SystemExit(0)

# 必须确认Stage 1C公共接口存在。
if required_anchor_import not in text:
    (report / "schema_init_update_error.txt").write_text(
        "Stage 1C interaction_anchor import block not found\n",
        encoding="utf-8",
    )
    raise SystemExit(2)

if old_all_tail not in text:
    (report / "schema_init_update_error.txt").write_text(
        "Expected Stage 1C __all__ tail not found\n",
        encoding="utf-8",
    )
    raise SystemExit(3)

# 在interaction_anchor导入后增加scaffold_record导入。
updated = text.replace(
    required_anchor_import,
    required_anchor_import
    + import_block,
    1,
)

# 在__all__中增加三个公共对象。
updated = updated.replace(
    old_all_tail,
    new_all_tail,
    1,
)

backup = (
    report
    / "schema_init_before_stage1d.py"
)

backup.write_text(
    text,
    encoding="utf-8",
)

target.write_text(
    updated,
    encoding="utf-8",
)

print("UPDATED")
PY

    UPDATE_RC=$?

    if [ "$UPDATE_RC" -ne 0 ]; then
        STATUS=FAIL
        CONFLICT_COUNT=$((CONFLICT_COUNT + 1))

        echo "src/foldbindrl/schema/__init__.py" \
            >> "$REPORT/conflicting_files.txt"

        return
    fi

    UPDATE_STATE=$(
        tail -n 1 \
            "$REPORT/schema_init_update_stdout.txt" \
            2>/dev/null
    )
}


# =====================================================================
# 7. 前置条件检查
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

# Stage 1A / 1B / 1C必须已经完成。
for REQUIRED_FILE in \
    "$PROJECT/pyproject.toml" \
    "$PROJECT/src/foldbindrl/__init__.py" \
    "$PROJECT/src/foldbindrl/version.py" \
    "$SCHEMA_ROOT/contract_version.py" \
    "$SCHEMA_ROOT/enums.py" \
    "$SCHEMA_ROOT/identifiers.py" \
    "$SCHEMA_ROOT/design_request.py" \
    "$SCHEMA_ROOT/interaction_anchor.py" \
    "$SCHEMA_INIT_TARGET" \
    "$PROJECT/tests/unit/schema/test_schema_foundations.py" \
    "$PROJECT/tests/unit/schema/test_design_request.py" \
    "$PROJECT/tests/unit/schema/test_interaction_anchor.py"
do
    if [ ! -s "$REQUIRED_FILE" ]; then
        STATUS=FAIL

        echo "MISSING_PREREQUISITE=$REQUIRED_FILE" \
            >> "$REPORT/preflight_errors.txt"
    fi
done

# 禁止上一版曾讨论但已弃用的schema/version.py。
if [ -e "$SCHEMA_ROOT/version.py" ]; then
    STATUS=FAIL

    echo "AMBIGUOUS_SCHEMA_VERSION_FILE_PRESENT=true" \
        >> "$REPORT/preflight_errors.txt"
fi


# =====================================================================
# 8. 安装Stage 1D三个新文件
# =====================================================================

if [ "$STATUS" = PASS ]; then
    install_new_file \
        "$SCAFFOLD_STAGED" \
        "$SCAFFOLD_TARGET" \
        "src/foldbindrl/schema/scaffold_record.py"

    install_new_file \
        "$EXAMPLE_STAGED" \
        "$EXAMPLE_TARGET" \
        "configs/schema/scaffold_record.example.yaml"

    install_new_file \
        "$TEST_STAGED" \
        "$TEST_TARGET" \
        "tests/unit/schema/test_scaffold_record.py"
fi


# =====================================================================
# 9. 更新schema/__init__.py
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - "$SCHEMA_INIT_TARGET" "$REPORT" <<'PY' \
        > "$REPORT/schema_init_update_stdout.txt" \
        2> "$REPORT/schema_init_update_error.log"
from __future__ import annotations

import sys
from pathlib import Path

target = Path(sys.argv[1])
report = Path(sys.argv[2])

text = target.read_text(
    encoding="utf-8"
)

anchor_import = """from .interaction_anchor import (
    CANONICAL_AMINO_ACIDS,
    InteractionAnchor,
)
"""

scaffold_import = """from .scaffold_record import (
    ScaffoldRecord,
    SecondaryStructureClass,
    SecondaryStructureSegment,
)
"""

old_tail = """    "CANONICAL_AMINO_ACIDS",
    "InteractionAnchor",
]
"""

new_tail = """    "CANONICAL_AMINO_ACIDS",
    "InteractionAnchor",
    "SecondaryStructureClass",
    "SecondaryStructureSegment",
    "ScaffoldRecord",
]
"""

if (
    scaffold_import in text
    and new_tail in text
):
    print("UNCHANGED")
    raise SystemExit(0)

if anchor_import not in text:
    (report / "schema_init_update_failure.txt").write_text(
        "Required Stage 1C interaction_anchor import not found.\n",
        encoding="utf-8",
    )
    raise SystemExit(2)

if old_tail not in text:
    (report / "schema_init_update_failure.txt").write_text(
        "Required Stage 1C __all__ tail not found.\n",
        encoding="utf-8",
    )
    raise SystemExit(3)

updated = text.replace(
    anchor_import,
    anchor_import + scaffold_import,
    1,
)

updated = updated.replace(
    old_tail,
    new_tail,
    1,
)

(report / "schema_init_before_stage1d.py").write_text(
    text,
    encoding="utf-8",
)

target.write_text(
    updated,
    encoding="utf-8",
)

print("UPDATED")
PY

    INIT_UPDATE_RC=$?

    INIT_UPDATE_STATE=$(
        tail -n 1 \
            "$REPORT/schema_init_update_stdout.txt" \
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
# 10. Python语法检查
#
# 使用compile，不生成pyc文件。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$SCAFFOLD_TARGET" \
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
    "length": None,
    "topology": None,
    "source_category": None,
    "source_eligible": None,
    "sse_count": None,
    "inside_project": False,
    "error": None,
}

try:
    from foldbindrl.schema import (
        ScaffoldId,
        ScaffoldRecord,
        SecondaryStructureSegment,
    )

    import foldbindrl.schema.scaffold_record as module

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

    sequence = (
        "AEKLAKLEAAGADKPE"
        "ADKLAEAGADKPEADK"
        "LAEAGADKPEADKLAE"
        "AGADKPEAAA"
    )

    scaffold = ScaffoldRecord(
        scaffold_id=ScaffoldId(
            "import_scaffold_001"
        ),
        sequence=sequence,
        length=58,
        topology_class="HHH",
        topology_fingerprint="HHH.h3.v1",
        structure_path="test.cif",
        sse_segments=(
            SecondaryStructureSegment(
                "H1",
                "helix",
                2,
                16,
            ),
            SecondaryStructureSegment(
                "H2",
                "helix",
                21,
                35,
            ),
            SecondaryStructureSegment(
                "H3",
                "helix",
                40,
                55,
            ),
        ),
        core_positions=(3, 6, 10),
        surface_positions=(2, 5, 8),
        structure_cluster="cluster_001",
        source_category="GENERIC_MONOMER",
        provenance_hash=(
            "0123456789abcdef"
            "0123456789abcdef"
            "0123456789abcdef"
            "0123456789abcdef"
        ),
    )

    result.update(
        {
            "module_file": str(module_file),
            "length": scaffold.length,
            "topology": scaffold.topology_class,
            "source_category": (
                scaffold.source_category.value
            ),
            "source_eligible": (
                scaffold
                .source_eligible_for_generic_retrieval
            ),
            "sse_count": len(
                scaffold.sse_segments
            ),
            "inside_project": inside_project,
            "ok": (
                inside_project
                and scaffold.length == 58
                and scaffold.topology_class == "HHH"
                and scaffold
                .source_eligible_for_generic_retrieval
                is True
                and len(scaffold.sse_segments) == 3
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
# 12. 运行全部schema单元测试
#
# 会同时回归Stage 1A、1B、1C。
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
    SCAFFOLD_RECORD_READY=true
else
    SCAFFOLD_RECORD_READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 \
        "$REPORT/pytest.log" \
        2>/dev/null
)

{
    echo "SCAFFOLD_RECORD_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "PYTHON=$PYTHON"
    echo "SCHEMA_VERSION=1.0.0-dev0"
    echo "POSITION_CONVENTION=1_BASED_SEQUENCE_POSITION"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UPDATED_FILE_COUNT=$UPDATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "SYNTAX_CHECK_RC=$SYNTAX_CHECK_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_SUMMARY=$TEST_SUMMARY"
    echo "SCAFFOLD_RECORD_READY=$SCAFFOLD_RECORD_READY"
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
