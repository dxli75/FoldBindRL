"""
FoldBindRL标识符和结构引用类型。

本模块定义：

- 业务对象ID的类型别名；
- 通用标识符校验；
- ResidueRef（残基引用）；
- AtomRef（原子引用）。

目标是避免模块间继续传递格式不统一的松散字符串。
"""

from __future__ import annotations

import re
from collections.abc import Mapping
from dataclasses import dataclass
from typing import Any, NewType


# ---------------------------------------------------------------------
# 业务对象ID
#
# NewType在运行时仍表现为str，不增加JSON序列化负担；
# 在静态类型检查时则被视为不同类型。
# ---------------------------------------------------------------------

DesignRequestId = NewType("DesignRequestId", str)
AnchorId = NewType("AnchorId", str)
ScaffoldId = NewType("ScaffoldId", str)
PoseId = NewType("PoseId", str)
ContextId = NewType("ContextId", str)
CandidateId = NewType("CandidateId", str)
RunId = NewType("RunId", str)


# 通用ID允许：
# - 英文字母；
# - 数字；
# - 点、下划线、冒号和短横线。
#
# 不允许：
# - 空格；
# - 路径分隔符；
# - 控制字符；
# - 超过128个字符。
_IDENTIFIER_PATTERN = re.compile(
    r"^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$"
)


# 残基紧凑格式：
#
#   A:123
#   A:123B
#   receptor:-5
#
# chain_id不允许包含冒号、斜杠、@或空白字符。
_RESIDUE_COMPACT_PATTERN = re.compile(
    r"^(?P<chain>[^:/@\s]+):"
    r"(?P<number>-?\d+)"
    r"(?P<insertion>[A-Za-z0-9_.-]{0,4})$"
)


def require_identifier(
    value: str,
    *,
    field_name: str = "identifier",
) -> str:
    """
    校验并返回通用标识符。

    参数
    ----
    value
        待校验字符串。

    field_name
        错误信息中显示的字段名称。

    异常
    ----
    TypeError
        输入不是字符串。

    ValueError
        输入为空、过长或包含非法字符。
    """

    if not isinstance(value, str):
        raise TypeError(
            f"{field_name} must be str, "
            f"got {type(value).__name__}"
        )

    if not _IDENTIFIER_PATTERN.fullmatch(value):
        raise ValueError(
            f"{field_name} must match "
            r"[A-Za-z0-9][A-Za-z0-9._:-]{0,127}; "
            f"got {value!r}"
        )

    return value


def _require_chain_id(value: str) -> str:
    """
    校验并规范化结构链ID。

    mmCIF链ID可能包含多个字符，因此不限制为单字符。
    为保证紧凑格式无歧义，禁止使用冒号、斜杠、@和空白字符。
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


def _normalize_insertion_code(value: str) -> str:
    """
    规范化PDB/mmCIF insertion code（插入码）。

    空字符串、点和问号都表示“没有插入码”，
    在内部统一保存为空字符串。
    """

    if not isinstance(value, str):
        raise TypeError(
            "insertion_code must be str, "
            f"got {type(value).__name__}"
        )

    normalized = value.strip()

    if normalized in {"", ".", "?"}:
        return ""

    if len(normalized) > 4:
        raise ValueError(
            "insertion_code must not exceed 4 characters"
        )

    if not re.fullmatch(
        r"[A-Za-z0-9_.-]{1,4}",
        normalized,
    ):
        raise ValueError(
            "insertion_code contains unsupported characters"
        )

    return normalized


def _require_atom_name(value: str) -> str:
    """
    校验原子名称。

    支持常见名称，例如：

    - CA
    - OXT
    - OD1
    - OP1
    - C1'
    """

    if not isinstance(value, str):
        raise TypeError(
            "atom_name must be str, "
            f"got {type(value).__name__}"
        )

    normalized = value.strip()

    if not normalized:
        raise ValueError("atom_name must not be empty")

    if len(normalized) > 8:
        raise ValueError(
            "atom_name must not exceed 8 characters"
        )

    if any(
        character in normalized
        for character in ("/", "@")
    ):
        raise ValueError(
            "atom_name must not contain '/' or '@'"
        )

    if any(
        character.isspace()
        for character in normalized
    ):
        raise ValueError(
            "atom_name must not contain whitespace"
        )

    return normalized


@dataclass(frozen=True, slots=True, order=True)
class ResidueRef:
    """
    结构残基的稳定引用。

    字段
    ----
    chain_id
        PDB或mmCIF链标识符。

    residue_number
        author residue number（作者残基编号）。

    insertion_code
        可选插入码。没有插入码时保存为空字符串。

    示例
    ----
    >>> ResidueRef("A", 123).compact
    'A:123'

    >>> ResidueRef("A", 123, "B").compact
    'A:123B'
    """

    chain_id: str
    residue_number: int
    insertion_code: str = ""

    def __post_init__(self) -> None:
        """在冻结数据类中执行输入校验和规范化。"""

        normalized_chain = _require_chain_id(
            self.chain_id
        )
        normalized_insertion = _normalize_insertion_code(
            self.insertion_code
        )

        # bool是int的子类，但不应被当作残基编号。
        if isinstance(self.residue_number, bool) or not isinstance(
            self.residue_number,
            int,
        ):
            raise TypeError(
                "residue_number must be int "
                "and must not be bool"
            )

        object.__setattr__(
            self,
            "chain_id",
            normalized_chain,
        )
        object.__setattr__(
            self,
            "insertion_code",
            normalized_insertion,
        )

    @property
    def compact(self) -> str:
        """
        返回稳定紧凑格式。

        格式：

            chain_id:residue_number[insertion_code]
        """

        return (
            f"{self.chain_id}:"
            f"{self.residue_number}"
            f"{self.insertion_code}"
        )

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON和YAML兼容的普通字典。"""

        return {
            "chain_id": self.chain_id,
            "residue_number": self.residue_number,
            "insertion_code": self.insertion_code,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "ResidueRef":
        """从普通字典构建残基引用。"""

        if not isinstance(data, Mapping):
            raise TypeError(
                "ResidueRef data must be a mapping"
            )

        if "chain_id" not in data:
            raise ValueError(
                "ResidueRef requires chain_id"
            )

        if "residue_number" not in data:
            raise ValueError(
                "ResidueRef requires residue_number"
            )

        return cls(
            chain_id=data["chain_id"],
            residue_number=data["residue_number"],
            insertion_code=data.get(
                "insertion_code",
                "",
            ),
        )

    @classmethod
    def parse(cls, value: str) -> "ResidueRef":
        """
        从紧凑字符串解析残基引用。

        支持：

            A:123
            A:123B
            receptor:-5
        """

        if not isinstance(value, str):
            raise TypeError(
                "ResidueRef compact value must be str"
            )

        match = _RESIDUE_COMPACT_PATTERN.fullmatch(
            value
        )

        if match is None:
            raise ValueError(
                "ResidueRef must use "
                "'chain:residue_number[insertion_code]' "
                f"format; got {value!r}"
            )

        return cls(
            chain_id=match.group("chain"),
            residue_number=int(
                match.group("number")
            ),
            insertion_code=match.group(
                "insertion"
            ),
        )

    def __str__(self) -> str:
        """字符串表示统一使用紧凑格式。"""

        return self.compact


@dataclass(frozen=True, slots=True, order=True)
class AtomRef:
    """
    结构原子的稳定引用。

    字段
    ----
    residue
        原子所属的ResidueRef。

    atom_name
        原子名称，例如CA、CB、NZ或OD1。

    altloc
        可选替代构象标识。没有替代构象时为空字符串。
    """

    residue: ResidueRef
    atom_name: str
    altloc: str = ""

    def __post_init__(self) -> None:
        """校验残基对象、原子名称和替代构象标识。"""

        if not isinstance(self.residue, ResidueRef):
            raise TypeError(
                "residue must be a ResidueRef instance"
            )

        normalized_atom_name = _require_atom_name(
            self.atom_name
        )

        if not isinstance(self.altloc, str):
            raise TypeError(
                "altloc must be str, "
                f"got {type(self.altloc).__name__}"
            )

        normalized_altloc = self.altloc.strip()

        if normalized_altloc in {".", "?"}:
            normalized_altloc = ""

        if len(normalized_altloc) > 2:
            raise ValueError(
                "altloc must not exceed 2 characters"
            )

        if any(
            character.isspace()
            for character in normalized_altloc
        ):
            raise ValueError(
                "altloc must not contain whitespace"
            )

        if any(
            character in normalized_altloc
            for character in ("/", "@")
        ):
            raise ValueError(
                "altloc must not contain '/' or '@'"
            )

        object.__setattr__(
            self,
            "atom_name",
            normalized_atom_name,
        )
        object.__setattr__(
            self,
            "altloc",
            normalized_altloc,
        )

    @property
    def compact(self) -> str:
        """
        返回稳定紧凑格式。

        无altloc：

            A:123/CA

        有altloc：

            A:123/CA@B
        """

        base = (
            f"{self.residue.compact}/"
            f"{self.atom_name}"
        )

        if self.altloc:
            return f"{base}@{self.altloc}"

        return base

    def to_dict(self) -> dict[str, Any]:
        """转换为JSON和YAML兼容的普通字典。"""

        return {
            "residue": self.residue.to_dict(),
            "atom_name": self.atom_name,
            "altloc": self.altloc,
        }

    @classmethod
    def from_dict(
        cls,
        data: Mapping[str, Any],
    ) -> "AtomRef":
        """从普通字典构建原子引用。"""

        if not isinstance(data, Mapping):
            raise TypeError(
                "AtomRef data must be a mapping"
            )

        if "residue" not in data:
            raise ValueError(
                "AtomRef requires residue"
            )

        if "atom_name" not in data:
            raise ValueError(
                "AtomRef requires atom_name"
            )

        residue_data = data["residue"]

        if isinstance(residue_data, ResidueRef):
            residue = residue_data
        else:
            residue = ResidueRef.from_dict(
                residue_data
            )

        return cls(
            residue=residue,
            atom_name=data["atom_name"],
            altloc=data.get("altloc", ""),
        )

    def __str__(self) -> str:
        """字符串表示统一使用紧凑格式。"""

        return self.compact


__all__ = [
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
