"""
FoldBindRL 顶层Python包。

FoldBindRL是一个相互作用场引导的蛋白质binder计算设计框架，
主要包含：

- target interaction field（靶点相互作用场）；
- scaffold retrieval（骨架检索）；
- rigid-body pose matching（刚体姿态匹配）；
- policy–value guided MCTS（策略—价值网络引导的MCTS）；
- hierarchical terminal evaluation（分层终端评价）。

顶层包保持轻量，不在导入时加载模型、GPU依赖或worker。
"""

from __future__ import annotations

from .version import VERSION_INFO, __version__


__all__ = [
    "__version__",
    "VERSION_INFO",
]
