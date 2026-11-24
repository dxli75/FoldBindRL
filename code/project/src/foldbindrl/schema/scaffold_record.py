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
