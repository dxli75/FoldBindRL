"""
FoldBindRL 软件版本信息。

版本管理原则
------------
1. Python包版本只在本文件中维护。
2. ``pyproject.toml`` 动态读取 ``__version__``。
3. 这里不得导入 PyTorch、NumPy 或任何业务模块。
4. 数据契约版本、评价器版本和运行配置版本以后分别管理，
   不应与软件包版本混为一体。

当前版本
--------
``0.1.0.dev0`` 表示：

- 0：架构仍处于早期开发阶段；
- 1：第一代新数据契约与流程架构；
- 0：当前补丁版本；
- dev0：尚未形成正式冻结发布。
"""

from __future__ import annotations


# PEP 440兼容的软件包版本。
__version__ = "0.1.0.dev0"


# 便于程序进行结构化版本判断。
VERSION_INFO: tuple[int, int, int, str] = (
    0,
    1,
    0,
    "dev0",
)


__all__ = [
    "__version__",
    "VERSION_INFO",
]
