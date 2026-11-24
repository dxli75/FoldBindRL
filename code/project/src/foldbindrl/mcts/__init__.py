"""
FoldBindRL MCTS package（蒙特卡洛树搜索包）。

该 package 负责：

- MCTS search core（MCTS 搜索核心）；
- exploration components（探索组件）；
- search-state transition（搜索状态转移）；
- 后续与 terminal manager / backup ledger 的接口。

当前 __init__.py 只负责正式激活 Python subpackage，
不在顶层导入具体 MCTS 实现，避免引入循环依赖。
"""

from __future__ import annotations


__all__: list[str] = []

# Stage 117F1 on-demand physical-feasibility contract exports.
from .on_demand_packing_contract import (
    OnDemandPackingDecision,
    OnDemandPackingDecisionCache,
    OnDemandPackingProvider,
    OnDemandPackingRequest,
)

# Stage 117F3 real on-demand rotamer/packing provider exports.
from .on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
    OnDemandRotamerPackingError,
)
