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

Stage 1核心数据契约现已包含MCTSState和TerminalEvaluation。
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
from .mcts_state import (
    MCTSState,
    MutationRecord,
)
from .terminal_evaluation import (
    MetricEntry,
    StageEvaluation,
    TerminalEvaluation,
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
    "MutationRecord",
    "MCTSState",
    "MetricEntry",
    "StageEvaluation",
    "TerminalEvaluation",

]
