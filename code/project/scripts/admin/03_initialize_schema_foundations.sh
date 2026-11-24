#!/usr/bin/env bash
#
# FoldBindRL Stage 1A：基础数据契约初始化
# =========================================
#
# 本脚本建立FoldBindRL新架构中最基础的数据接口：
#
#   src/foldbindrl/schema/
#   ├── __init__.py
#   ├── contract_version.py
#   ├── enums.py
#   └── identifiers.py
#
# 同时建立对应单元测试：
#
#   tests/unit/schema/test_schema_foundations.py
#
# 设计原则
# --------
# 1. foldbindrl/version.py只表示软件包版本。
# 2. schema/contract_version.py只表示数据契约版本。
# 3. 不创建schema/version.py，避免两个version.py产生歧义。
# 4. 不复制旧FoldBindRL项目的代码。
# 5. 不启动ESMFold、Boltz或PyRosetta。
# 6. 已存在但内容不同的文件不会被覆盖。
# 7. 所有正式模块和测试都带有中文说明和必要注释。
#
# 路径原则
# --------
# 项目根目录由本脚本所在位置自动推断，不写死FoldBindRL_next。
# 因此以后外层目录改为FoldBindRL时，本脚本仍可使用。
#
# 本脚本不使用set -e，也不会退出用户当前交互式shell。


# ---------------------------------------------------------------------
# 1. 自动解析项目根目录
#
# 当前脚本位置：
#   <project>/scripts/admin/03_initialize_schema_foundations.sh
#
# scripts/admin向上两层即为项目根目录。
# cd只发生在命令替换子进程中，不会改变用户当前工作目录。
# ---------------------------------------------------------------------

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
REPORT=/tmp/a_x/foldbindrl_next_schema_foundations_$STAMP
STAGED="$REPORT/staged"
CONFLICTS="$REPORT/conflicts"

mkdir -p \
    "$REPORT" \
    "$STAGED/src/foldbindrl/schema" \
    "$STAGED/tests/unit/schema" \
    "$CONFLICTS"

STATUS=PASS

CREATED_COUNT=0
UNCHANGED_COUNT=0
CONFLICT_COUNT=0

SYNTAX_CHECK_RC=-1
INSTALL_RC=-1
IMPORT_VERIFY_RC=-1
TEST_RC=-1

SCHEMA_ROOT="$PROJECT/src/foldbindrl/schema"
TEST_ROOT="$PROJECT/tests/unit/schema"

SCHEMA_INIT_TARGET="$SCHEMA_ROOT/__init__.py"
CONTRACT_VERSION_TARGET="$SCHEMA_ROOT/contract_version.py"
ENUMS_TARGET="$SCHEMA_ROOT/enums.py"
IDENTIFIERS_TARGET="$SCHEMA_ROOT/identifiers.py"
TEST_TARGET="$TEST_ROOT/test_schema_foundations.py"

# 该路径不应存在。它对应上一版未采用的命名方案。
AMBIGUOUS_VERSION_FILE="$SCHEMA_ROOT/version.py"

SCHEMA_INIT_STAGED="$STAGED/src/foldbindrl/schema/__init__.py"
CONTRACT_VERSION_STAGED="$STAGED/src/foldbindrl/schema/contract_version.py"
ENUMS_STAGED="$STAGED/src/foldbindrl/schema/enums.py"
IDENTIFIERS_STAGED="$STAGED/src/foldbindrl/schema/identifiers.py"
TEST_STAGED="$STAGED/tests/unit/schema/test_schema_foundations.py"


# =====================================================================
# 2. 生成数据契约版本模块
#
# 软件版本：
#   foldbindrl.__version__
#   文件：src/foldbindrl/version.py
#
# 数据契约版本：
#   foldbindrl.schema.SCHEMA_VERSION
#   文件：src/foldbindrl/schema/contract_version.py
#
# 数据契约包括：
# - JSON/YAML字段；
# - 枚举值；
# - 数据类字段；
# - 缓存格式；
# - replay record；
# - run manifest中的结构化字段。
# =====================================================================

cat > "$CONTRACT_VERSION_STAGED" <<'PY'
"""
FoldBindRL数据契约版本。

本文件只管理模块之间交换的数据结构版本，不表示软件包版本。

版本区分
--------
软件包版本：

    foldbindrl.__version__

数据契约版本：

    foldbindrl.schema.SCHEMA_VERSION

当字段名称、字段语义、枚举值或序列化格式发生不兼容变化时，
必须升级数据契约版本。运行清单和缓存记录以后都应保存该版本。
"""

from __future__ import annotations


# 新架构第一代数据契约的开发版本。
SCHEMA_VERSION = "1.0.0-dev0"


# 结构化版本信息，用于程序执行兼容性判断。
SCHEMA_VERSION_INFO: tuple[int, int, int, str] = (
    1,
    0,
    0,
    "dev0",
)


__all__ = [
    "SCHEMA_VERSION",
    "SCHEMA_VERSION_INFO",
]
PY


# =====================================================================
# 3. 生成基础枚举
#
# 所有枚举同时继承str和Enum：
#
# - Python内部具有明确类型；
# - JSON序列化时表现为普通字符串；
# - 兼容当前Python 3.10环境；
# - 避免不同脚本使用不同拼写表达相同概念。
# =====================================================================

cat > "$ENUMS_STAGED" <<'PY'
"""
FoldBindRL基础枚举类型。

这些枚举会进入配置、缓存、运行清单和回放数据。
正式使用后，已有字符串值不能随意修改。
"""

from __future__ import annotations

from enum import Enum


class StringEnum(str, Enum):
    """
    Python 3.10兼容的字符串枚举基类。

    继承str，使枚举可以直接进入JSON；
    继承Enum，使程序仍能执行严格的枚举比较。
    """

    def __str__(self) -> str:
        """返回稳定字符串值。"""

        return self.value


class LengthMode(StringEnum):
    """
    binder长度选择模式。

    EXACT
        用户指定唯一长度。

    RANGE
        用户指定允许长度区间。

    AUTO
        由界面几何和骨架检索决定长度。
    """

    EXACT = "exact"
    RANGE = "range"
    AUTO = "auto"


class OffPatchPolicy(StringEnum):
    """
    非目标区域接触的处理策略。

    PENALIZE
        允许少量存在，但在评价中扣分。

    FORBID
        超过允许范围时直接判定失败。

    IGNORE
        不使用该信号，主要用于诊断或消融实验。
    """

    PENALIZE = "penalize"
    FORBID = "forbid"
    IGNORE = "ignore"


class ScaffoldSourceCategory(StringEnum):
    """
    骨架来源类别。

    GENERIC_MONOMER
        通用单体骨架。正式骨架检索默认只接受此类别。

    TARGET_SPECIFIC_DESIGN
        已针对特定靶点设计或优化的binder。
        不能作为普通通用骨架进入正式检索。

    UNKNOWN
        来源无法确认，默认不进入正式检索。
    """

    GENERIC_MONOMER = "GENERIC_MONOMER"
    TARGET_SPECIFIC_DESIGN = "TARGET_SPECIFIC_DESIGN"
    UNKNOWN = "UNKNOWN"


class ResidueRole(StringEnum):
    """
    binder残基在设计上下文中的角色。

    FIXED
        完全固定，MCTS不得修改。

    CORE
        维持单体折叠核心的残基。

    INTERFACE
        直接参与受体界面的残基。

    SUPPORT
        支撑界面或核心几何的第二层残基。

    LOOP
        环区、转角或连接区残基。

    OTHER
        已解析但暂未归入以上类别。
    """

    FIXED = "fixed"
    CORE = "core"
    INTERFACE = "interface"
    SUPPORT = "support"
    LOOP = "loop"
    OTHER = "other"


class InteractionType(StringEnum):
    """
    相互作用锚点的化学作用类型。

    更具体的功能原子、方向和几何约束，
    后续由InteractionAnchor对象保存。
    """

    HYDROGEN_BOND = "hydrogen_bond"
    SALT_BRIDGE = "salt_bridge"
    HYDROPHOBIC = "hydrophobic"
    AROMATIC = "aromatic"
    CATION_PI = "cation_pi"
    PI_STACKING = "pi_stacking"
    OTHER = "other"


class GateStatus(StringEnum):
    """
    分层评价器状态。

    NOT_RUN
        尚未执行，通常因为前置门控已经失败。

    PASS
        当前评价层通过。

    FAIL
        当前评价层失败。
    """

    NOT_RUN = "not_run"
    PASS = "pass"
    FAIL = "fail"


class TerminalStage(StringEnum):
    """
    分层终端评价阶段。

    固定顺序为：

        legality
        → sequence
        → monomer
        → complex
        → target_patch
        → physics
        → full_pass
    """

    LEGALITY = "legality"
    SEQUENCE = "sequence"
    MONOMER = "monomer"
    COMPLEX = "complex"
    TARGET_PATCH = "target_patch"
    PHYSICS = "physics"
    FULL_PASS = "full_pass"


__all__ = [
    "StringEnum",
    "LengthMode",
    "OffPatchPolicy",
    "ScaffoldSourceCategory",
    "ResidueRole",
    "InteractionType",
    "GateStatus",
    "TerminalStage",
]
PY


# =====================================================================
# 4. 生成标识符与结构引用模块
#
# 该模块解决不同脚本对残基、原子和业务ID表示不统一的问题。
#
# 以后目标残基统一表示为：
#
#   ResidueRef(chain_id="A", residue_number=123)
#
# 紧凑字符串：
#
#   A:123
#
# 原子统一表示为：
#
#   AtomRef(
#       residue=ResidueRef("A", 123),
#       atom_name="NZ",
#   )
#
# 紧凑字符串：
#
#   A:123/NZ
# =====================================================================

cat > "$IDENTIFIERS_STAGED" <<'PY'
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
PY


# =====================================================================
# 5. 生成schema公共入口
#
# 其他模块以后统一通过：
#
#   from foldbindrl.schema import ResidueRef
#
# 使用基础契约，不需要知道类型具体位于哪个源文件。
# =====================================================================

cat > "$SCHEMA_INIT_STAGED" <<'PY'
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
# 6. 生成Stage 1A单元测试
#
# 测试用于锁定：
# - 数据契约版本；
# - 枚举字符串；
# - JSON序列化；
# - ID校验；
# - 残基引用；
# - 原子引用；
# - 非法输入拒绝。
# =====================================================================

cat > "$TEST_STAGED" <<'PY'
"""
FoldBindRL Stage 1A基础数据契约单元测试。
"""

from __future__ import annotations

import json

import pytest

from foldbindrl.schema import (
    AtomRef,
    GateStatus,
    InteractionType,
    LengthMode,
    OffPatchPolicy,
    ResidueRef,
    ResidueRole,
    SCHEMA_VERSION,
    ScaffoldSourceCategory,
    TerminalStage,
    require_identifier,
)


def test_schema_version() -> None:
    """数据契约版本应与当前Stage 1A定义一致。"""

    assert SCHEMA_VERSION == "1.0.0-dev0"


def test_length_mode_values() -> None:
    """长度模式的外部字符串必须保持稳定。"""

    assert LengthMode.EXACT.value == "exact"
    assert LengthMode.RANGE.value == "range"
    assert LengthMode.AUTO.value == "auto"


def test_scaffold_source_values() -> None:
    """骨架来源类别必须保持正式命名。"""

    assert (
        ScaffoldSourceCategory.GENERIC_MONOMER.value
        == "GENERIC_MONOMER"
    )
    assert (
        ScaffoldSourceCategory.TARGET_SPECIFIC_DESIGN.value
        == "TARGET_SPECIFIC_DESIGN"
    )
    assert (
        ScaffoldSourceCategory.UNKNOWN.value
        == "UNKNOWN"
    )


def test_gate_and_terminal_values() -> None:
    """检查分层评价流程依赖的关键枚举。"""

    assert GateStatus.NOT_RUN.value == "not_run"
    assert GateStatus.PASS.value == "pass"
    assert GateStatus.FAIL.value == "fail"

    assert (
        TerminalStage.TARGET_PATCH.value
        == "target_patch"
    )
    assert (
        TerminalStage.FULL_PASS.value
        == "full_pass"
    )


def test_other_enum_values() -> None:
    """检查相互作用和残基角色枚举。"""

    assert (
        OffPatchPolicy.PENALIZE.value
        == "penalize"
    )
    assert (
        ResidueRole.INTERFACE.value
        == "interface"
    )
    assert (
        InteractionType.SALT_BRIDGE.value
        == "salt_bridge"
    )


def test_string_enum_is_json_serializable() -> None:
    """字符串枚举应无需自定义编码器即可进入JSON。"""

    payload = {
        "length_mode": LengthMode.EXACT,
        "terminal_stage": TerminalStage.MONOMER,
    }

    encoded = json.dumps(
        payload,
        sort_keys=True,
    )

    assert '"length_mode": "exact"' in encoded
    assert '"terminal_stage": "monomer"' in encoded


def test_identifier_accepts_valid_value() -> None:
    """合法业务标识符应原样返回。"""

    value = "context.HHH-001:pose_02"

    assert (
        require_identifier(
            value,
            field_name="context_id",
        )
        == value
    )


@pytest.mark.parametrize(
    "value",
    [
        "",
        " has_space",
        "contains/slash",
        "contains\\backslash",
        "中文标识符",
    ],
)
def test_identifier_rejects_invalid_values(
    value: str,
) -> None:
    """非法业务标识符必须明确失败。"""

    with pytest.raises(ValueError):
        require_identifier(value)


def test_residue_ref_compact_round_trip() -> None:
    """残基引用应能在对象和紧凑格式间无损转换。"""

    original = ResidueRef(
        chain_id="A",
        residue_number=123,
        insertion_code="B",
    )

    assert original.compact == "A:123B"
    assert str(original) == "A:123B"
    assert ResidueRef.parse("A:123B") == original


def test_residue_ref_multichar_chain() -> None:
    """应支持mmCIF多字符链ID和负残基编号。"""

    residue = ResidueRef.parse("receptor:-5")

    assert residue.chain_id == "receptor"
    assert residue.residue_number == -5
    assert residue.insertion_code == ""


def test_residue_ref_normalizes_missing_insertion() -> None:
    """点、问号和空字符串都应规范为无插入码。"""

    assert ResidueRef("A", 10, ".").insertion_code == ""
    assert ResidueRef("A", 10, "?").insertion_code == ""
    assert ResidueRef("A", 10, "").insertion_code == ""


def test_residue_ref_dictionary_round_trip() -> None:
    """残基引用应支持JSON兼容字典往返。"""

    original = ResidueRef("B", 42, "A")
    restored = ResidueRef.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_residue_ref_rejects_boolean_number() -> None:
    """bool不能被误认为有效整数残基编号。"""

    with pytest.raises(TypeError):
        ResidueRef("A", True)


@pytest.mark.parametrize(
    "value",
    [
        "A123",
        "A:",
        ":123",
        "A:abc",
        "A:12 3",
        "A/1:123",
    ],
)
def test_residue_parse_rejects_invalid_format(
    value: str,
) -> None:
    """格式不明确的残基字符串必须被拒绝。"""

    with pytest.raises(ValueError):
        ResidueRef.parse(value)


def test_atom_ref_round_trip() -> None:
    """原子引用应支持紧凑格式和字典往返。"""

    original = AtomRef(
        residue=ResidueRef("A", 123),
        atom_name="NZ",
        altloc="B",
    )

    assert original.compact == "A:123/NZ@B"
    assert str(original) == "A:123/NZ@B"

    restored = AtomRef.from_dict(
        original.to_dict()
    )

    assert restored == original


def test_atom_ref_requires_residue_object() -> None:
    """AtomRef不能直接接收含义不明确的普通字符串。"""

    with pytest.raises(TypeError):
        AtomRef(
            residue="A:123",  # type: ignore[arg-type]
            atom_name="CA",
        )
PY


# =====================================================================
# 7. 安全安装文件
#
# 文件不存在：
#   创建。
#
# 文件与标准内容一致：
#   保持不变。
#
# 文件存在但内容不同：
#   不覆盖，将existing和expected版本写入冲突报告。
# =====================================================================

install_standard_file() {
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
# 8. 前置检查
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

if [ ! -s "$PROJECT/pyproject.toml" ]; then
    STATUS=FAIL
    echo "PYPROJECT_NOT_FOUND=true" \
        >> "$REPORT/preflight_errors.txt"
fi

if [ ! -s "$PROJECT/src/foldbindrl/__init__.py" ]; then
    STATUS=FAIL
    echo "PACKAGE_INIT_NOT_FOUND=true" \
        >> "$REPORT/preflight_errors.txt"
fi

if [ ! -s "$PROJECT/src/foldbindrl/version.py" ]; then
    STATUS=FAIL
    echo "SOFTWARE_VERSION_NOT_FOUND=true" \
        >> "$REPORT/preflight_errors.txt"
fi

# 防止误用上一版命名。
if [ -e "$AMBIGUOUS_VERSION_FILE" ]; then
    STATUS=FAIL
    echo "AMBIGUOUS_SCHEMA_VERSION_FILE=$AMBIGUOUS_VERSION_FILE" \
        >> "$REPORT/preflight_errors.txt"
fi


# =====================================================================
# 9. 安装Stage 1A文件
# =====================================================================

if [ "$STATUS" = PASS ]; then
    install_standard_file \
        "$CONTRACT_VERSION_STAGED" \
        "$CONTRACT_VERSION_TARGET" \
        "src/foldbindrl/schema/contract_version.py"

    install_standard_file \
        "$ENUMS_STAGED" \
        "$ENUMS_TARGET" \
        "src/foldbindrl/schema/enums.py"

    install_standard_file \
        "$IDENTIFIERS_STAGED" \
        "$IDENTIFIERS_TARGET" \
        "src/foldbindrl/schema/identifiers.py"

    install_standard_file \
        "$SCHEMA_INIT_STAGED" \
        "$SCHEMA_INIT_TARGET" \
        "src/foldbindrl/schema/__init__.py"

    install_standard_file \
        "$TEST_STAGED" \
        "$TEST_TARGET" \
        "tests/unit/schema/test_schema_foundations.py"
fi


# =====================================================================
# 10. Python语法检查
#
# 使用内置compile读取源码并检查语法，不生成新的pyc文件。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$CONTRACT_VERSION_TARGET" \
        "$ENUMS_TARGET" \
        "$IDENTIFIERS_TARGET" \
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
# 11. 更新editable install
#
# schema目录现在加入__init__.py，成为正式Python子包。
# 重新安装只更新新项目包发现和元数据，不安装或升级依赖。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    env PYTHONDONTWRITEBYTECODE=1 \
        "$PYTHON" -m pip install \
        --editable "$PROJECT" \
        --no-deps \
        --no-build-isolation \
        --disable-pip-version-check \
        > "$REPORT/pip_editable_reinstall.log" \
        2>&1

    INSTALL_RC=$?

    if [ "$INSTALL_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# =====================================================================
# 12. 验证导入路径和两个版本的区分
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
    "package_file": None,
    "schema_file": None,
    "software_version": None,
    "schema_version": None,
    "residue_example": None,
    "inside_project": False,
    "error": None,
}

try:
    import foldbindrl
    import foldbindrl.schema
    from foldbindrl.schema import ResidueRef

    package_file = Path(
        foldbindrl.__file__
    ).resolve()

    schema_file = Path(
        foldbindrl.schema.__file__
    ).resolve()

    try:
        package_file.relative_to(project_root)
        schema_file.relative_to(project_root)
        inside_project = True
    except ValueError:
        inside_project = False

    residue = ResidueRef("A", 123, "B")

    software_version = foldbindrl.__version__
    schema_version = foldbindrl.schema.SCHEMA_VERSION

    result.update(
        {
            "package_file": str(package_file),
            "schema_file": str(schema_file),
            "software_version": software_version,
            "schema_version": schema_version,
            "residue_example": residue.compact,
            "inside_project": inside_project,
            "ok": (
                inside_project
                and software_version == "0.1.0.dev0"
                and schema_version == "1.0.0-dev0"
                and residue.compact == "A:123B"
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
# 13. 执行单元测试
#
# -p no:cacheprovider：
#   不生成.pytest_cache。
#
# PYTHONDONTWRITEBYTECODE=1：
#   测试期间不额外生成Python字节码缓存。
# =====================================================================

if [ "$STATUS" = PASS ]; then
    (
        cd "$PROJECT" 2>/dev/null || true

        env \
            -u PYTHONPATH \
            PYTHONDONTWRITEBYTECODE=1 \
            "$PYTHON" \
            -m pytest \
            "$TEST_TARGET" \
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
# 14. 输出精简摘要
# =====================================================================

if [ "$STATUS" = PASS ]; then
    SCHEMA_FOUNDATIONS_READY=true
else
    SCHEMA_FOUNDATIONS_READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 "$REPORT/pytest.log" 2>/dev/null
)

{
    echo "SCHEMA_FOUNDATIONS_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "PYTHON=$PYTHON"
    echo "SOFTWARE_VERSION=0.1.0.dev0"
    echo "SCHEMA_VERSION=1.0.0-dev0"
    echo "SCHEMA_VERSION_FILE=src/foldbindrl/schema/contract_version.py"
    echo "AMBIGUOUS_SCHEMA_VERSION_FILE_PRESENT=$([ -e "$AMBIGUOUS_VERSION_FILE" ] && echo true || echo false)"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "SYNTAX_CHECK_RC=$SYNTAX_CHECK_RC"
    echo "INSTALL_RC=$INSTALL_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_SUMMARY=$TEST_SUMMARY"
    echo "SCHEMA_FOUNDATIONS_READY=$SCHEMA_FOUNDATIONS_READY"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

# 让调用方获得真实返回码，但不会终止用户当前交互shell。
if [ "$STATUS" = PASS ]; then
    true
else
    false
fi
