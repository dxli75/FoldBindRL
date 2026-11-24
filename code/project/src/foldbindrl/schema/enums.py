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
