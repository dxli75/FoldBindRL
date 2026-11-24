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
