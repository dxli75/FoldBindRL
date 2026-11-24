#!/usr/bin/env bash
#
# FoldBindRL 新架构 Python 包初始化脚本
# =====================================
#
# 本脚本负责：
# 1. 创建项目级 pyproject.toml。
# 2. 创建 src/foldbindrl/__init__.py。
# 3. 创建 src/foldbindrl/version.py。
# 4. 使用 foldbindrl_main_v2 环境执行 editable install（可编辑安装）。
# 5. 在干净子进程中验证：
#       import foldbindrl
#       foldbindrl.__version__
#       importlib.metadata.version("foldbindrl")
#       实际导入路径是否属于新项目。
#
# 本脚本不会：
# 1. 修改旧 /public/ldx/x_proj/FoldBindRL 项目。
# 2. 修改旧 foldbindrl_main 环境。
# 3. 复制任何旧 FoldBindRL 模块。
# 4. 创建模型、MCTS、评价器或数据处理实现。
# 5. 启动 ESMFold、Boltz、PyRosetta。
# 6. 自动覆盖已存在且内容不同的项目文件。
#
# 文件冲突原则：
# - 目标文件不存在：创建。
# - 目标文件内容与标准模板一致：保持不变。
# - 目标文件存在但内容不同：停止安装，并将冲突内容写入报告。
#
# 路径迁移原则：
# - pyproject.toml 内不出现 FoldBindRL_next 的绝对路径。
# - Python 包名始终为 foldbindrl。
# - 外层目录以后从 FoldBindRL_next 改为 FoldBindRL 时，
#   包内导入和项目元数据不需要修改。
#
# 本脚本不使用顶层 set -e，也不使用顶层 exit，
# 避免意外终止当前交互式 shell。

PROJECT=/public/ldx/x_proj/FoldBindRL_next
LEGACY_PROJECT=/public/ldx/x_proj/FoldBindRL

ENV_ROOT=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2
PYTHON="$ENV_ROOT/bin/python"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_next_package_init_$STAMP
STAGED="$REPORT/staged"
CONFLICTS="$REPORT/conflicts"

mkdir -p "$REPORT" "$STAGED/src/foldbindrl" "$CONFLICTS"

STATUS=PASS
CREATED_COUNT=0
UNCHANGED_COUNT=0
CONFLICT_COUNT=0
COMPILE_RC=-1
INSTALL_RC=-1
VERIFY_RC=-1

PYPROJECT_TARGET="$PROJECT/pyproject.toml"
INIT_TARGET="$PROJECT/src/foldbindrl/__init__.py"
VERSION_TARGET="$PROJECT/src/foldbindrl/version.py"

PYPROJECT_STAGED="$STAGED/pyproject.toml"
INIT_STAGED="$STAGED/src/foldbindrl/__init__.py"
VERSION_STAGED="$STAGED/src/foldbindrl/version.py"


# ---------------------------------------------------------------------
# 1. 生成标准 pyproject.toml
#
# 关键设计：
#
# package-dir = {"" = "src"}
#   表示采用 src layout（源代码布局）。
#
# namespaces = false
#   表示只有包含 __init__.py 的目录才成为正式Python包。
#   当前空模块目录不会被意外注册为尚未实现的包。
#
# dynamic version
#   项目版本统一从 foldbindrl.version.__version__ 读取，
#   避免 pyproject.toml 和源码各维护一套版本号。
#
# 当前依赖暂不锁死精确版本。
# 第一轮核心数据接口稳定后，再建立环境冻结文件和版本约束。
# ---------------------------------------------------------------------

cat > "$PYPROJECT_STAGED" <<'TOML'
# FoldBindRL 新架构项目元数据
#
# 本文件不包含服务器绝对路径，因此项目目录可以安全迁移或改名。

[build-system]
requires = ["setuptools>=64", "wheel"]
build-backend = "setuptools.build_meta"


[project]
name = "foldbindrl"
dynamic = ["version"]

description = "相互作用场引导的骨架检索、姿态匹配与策略—价值MCTS蛋白质binder设计框架"

requires-python = ">=3.10"

# 当前仅声明新框架基础运行依赖。
# ESMFold、Boltz和PyRosetta由独立环境与worker管理，
# 不在主Python包安装阶段自动安装。
dependencies = [
    "numpy",
    "PyYAML",
    "torch",
    "pandas",
    "scipy",
    "biopython",
    "networkx",
]


[project.optional-dependencies]
test = [
    "pytest",
]


[tool.setuptools]
# src layout：
# Python源码位于 src/foldbindrl，而不是仓库根目录。
package-dir = {"" = "src"}

include-package-data = true


[tool.setuptools.packages.find]
where = ["src"]

# 当前只注册具有 __init__.py 的正式包。
# 尚未实现的空目录不会自动成为namespace package。
namespaces = false

include = ["foldbindrl", "foldbindrl.*"]


[tool.setuptools.dynamic]
# 项目版本只在 src/foldbindrl/version.py 中维护。
version = {attr = "foldbindrl.version.__version__"}


[tool.pytest.ini_options]
# 测试默认从 tests 目录发现。
testpaths = ["tests"]

# 未安装项目时，pytest仍可从src目录解析源码。
pythonpath = ["src"]

# -ra：显示跳过、失败等测试摘要。
addopts = ["-ra"]
TOML


# ---------------------------------------------------------------------
# 2. 生成统一版本模块
#
# version.py必须保持轻量：
# - 不导入torch、numpy或其他大型依赖；
# - 构建系统读取版本号时不会触发模型初始化；
# - 所有版本相关字段集中在此处。
# ---------------------------------------------------------------------

cat > "$VERSION_STAGED" <<'PY'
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
PY


# ---------------------------------------------------------------------
# 3. 生成顶层包入口
#
# 顶层 __init__.py 只暴露稳定、轻量的公共信息。
#
# 当前不在这里导入：
# - MCTS
# - model
# - evaluator
# - worker
# - schema
#
# 这样 ``import foldbindrl`` 不会加载PyTorch模型、
# 结构预测服务或其他有副作用的模块。
# ---------------------------------------------------------------------

cat > "$INIT_STAGED" <<'PY'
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
PY


# ---------------------------------------------------------------------
# 函数：安全安装一个标准文件
#
# 参数：
#   $1 = staged标准文件
#   $2 = 正式目标文件
#   $3 = 用于报告的逻辑名称
#
# 安全规则：
# - 不存在：创建；
# - 内容相同：不重复改写；
# - 内容不同：标记冲突，不覆盖。
# ---------------------------------------------------------------------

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
            echo "$LOGICAL_NAME" >> "$REPORT/created_files.txt"
        else
            STATUS=FAIL
            echo "$LOGICAL_NAME" >> "$REPORT/copy_failures.txt"
        fi

    elif cmp -s "$STAGED_FILE" "$TARGET_FILE"; then
        UNCHANGED_COUNT=$((UNCHANGED_COUNT + 1))
        echo "$LOGICAL_NAME" >> "$REPORT/unchanged_files.txt"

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

        echo "$LOGICAL_NAME" >> "$REPORT/conflicting_files.txt"
    fi
}


# ---------------------------------------------------------------------
# 4. 前置条件检查
# ---------------------------------------------------------------------

if [ ! -d "$PROJECT" ]; then
    STATUS=FAIL
    echo "PROJECT_NOT_FOUND=$PROJECT" \
        > "$REPORT/preflight_errors.txt"
fi

if [ ! -x "$PYTHON" ]; then
    STATUS=FAIL
    echo "PYTHON_NOT_FOUND=$PYTHON" \
        >> "$REPORT/preflight_errors.txt"
fi

if [ -d "$LEGACY_PROJECT" ]; then
    echo "LEGACY_PROJECT_PRESENT=true" \
        > "$REPORT/legacy_project_state.txt"
else
    echo "LEGACY_PROJECT_PRESENT=false" \
        > "$REPORT/legacy_project_state.txt"
fi


# ---------------------------------------------------------------------
# 5. 安装三个项目文件
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    install_standard_file \
        "$PYPROJECT_STAGED" \
        "$PYPROJECT_TARGET" \
        "pyproject.toml"

    install_standard_file \
        "$INIT_STAGED" \
        "$INIT_TARGET" \
        "src/foldbindrl/__init__.py"

    install_standard_file \
        "$VERSION_STAGED" \
        "$VERSION_TARGET" \
        "src/foldbindrl/version.py"
fi


# ---------------------------------------------------------------------
# 6. 语法检查
#
# py_compile只检查Python语法，不执行模型计算。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    "$PYTHON" -m py_compile \
        "$INIT_TARGET" \
        "$VERSION_TARGET" \
        > "$REPORT/python_compile.log" \
        2>&1

    COMPILE_RC=$?

    if [ "$COMPILE_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ---------------------------------------------------------------------
# 7. 安装前检查当前foldbindrl解析位置
#
# 允许：
# - NOT_FOUND：新环境尚未安装FoldBindRL；
# - NEW_PROJECT：脚本重复运行，新项目已经安装。
#
# 不允许：
# - LEGACY_PROJECT：新环境仍绑定旧项目；
# - OTHER_LOCATION：指向未知安装位置。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    PRE_BINDING=$(
        (
            cd /tmp 2>/dev/null || true

            env -u PYTHONPATH \
                "$PYTHON" \
                - "$PROJECT" "$LEGACY_PROJECT" <<'PY'
from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

new_root = Path(sys.argv[1]).resolve()
legacy_root = Path(sys.argv[2]).resolve()


def inside(path: str | None, root: Path) -> bool:
    """判断路径是否位于指定项目根目录中。"""

    if not path:
        return False

    try:
        Path(path).resolve().relative_to(root)
        return True
    except (ValueError, OSError):
        return False


try:
    spec = importlib.util.find_spec("foldbindrl")
except Exception:
    print("OTHER_LOCATION")
    raise SystemExit(0)

if spec is None:
    print("NOT_FOUND")
    raise SystemExit(0)

paths: list[str] = []

if isinstance(spec.origin, str):
    paths.append(spec.origin)

if spec.submodule_search_locations is not None:
    paths.extend(
        str(item)
        for item in spec.submodule_search_locations
    )

if any(inside(path, new_root) for path in paths):
    print("NEW_PROJECT")
elif any(inside(path, legacy_root) for path in paths):
    print("LEGACY_PROJECT")
else:
    print("OTHER_LOCATION")
PY
        )
    )

    echo "PRE_BINDING=$PRE_BINDING" \
        > "$REPORT/binding_before_install.txt"

    case "$PRE_BINDING" in
        NOT_FOUND|NEW_PROJECT)
            ;;
        *)
            STATUS=FAIL
            echo "UNSAFE_PRE_BINDING=$PRE_BINDING" \
                >> "$REPORT/preflight_errors.txt"
            ;;
    esac
else
    PRE_BINDING=UNKNOWN
fi


# ---------------------------------------------------------------------
# 8. 安装新项目
#
# --editable：
#   修改src/foldbindrl下的源码后，无需反复重新复制整个包。
#
# --no-deps：
#   当前依赖已由Stage 0B准备，不允许pip在此阶段自动升级
#   PyTorch、NumPy等核心运行库。
#
# --no-build-isolation：
#   使用当前环境中的setuptools和wheel，不创建临时构建环境，
#   避免无必要的网络下载。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    "$PYTHON" -m pip install \
        --editable "$PROJECT" \
        --no-deps \
        --no-build-isolation \
        --disable-pip-version-check \
        > "$REPORT/pip_editable_install.log" \
        2>&1

    INSTALL_RC=$?

    if [ "$INSTALL_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ---------------------------------------------------------------------
# 9. 在干净子进程中验证安装结果
#
# 验证项目：
# - import foldbindrl成功；
# - 源码路径位于新项目；
# - 包内版本与distribution版本一致；
# - 当前工作目录和PYTHONPATH不会伪造导入结果。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    (
        cd /tmp 2>/dev/null || true

        env -u PYTHONPATH \
            "$PYTHON" \
            - "$PROJECT" <<'PY'
from __future__ import annotations

import importlib.metadata
import json
import sys
from pathlib import Path

project_root = Path(sys.argv[1]).resolve()

result = {
    "ok": False,
    "project_root": str(project_root),
    "module_file": None,
    "package_version": None,
    "distribution_version": None,
    "path_inside_project": False,
    "version_match": False,
    "error": None,
}

try:
    import foldbindrl

    module_file = Path(foldbindrl.__file__).resolve()
    package_version = str(foldbindrl.__version__)
    distribution_version = importlib.metadata.version("foldbindrl")

    try:
        module_file.relative_to(project_root)
        path_inside_project = True
    except ValueError:
        path_inside_project = False

    version_match = package_version == distribution_version

    result.update(
        {
            "module_file": str(module_file),
            "package_version": package_version,
            "distribution_version": distribution_version,
            "path_inside_project": path_inside_project,
            "version_match": version_match,
            "ok": path_inside_project and version_match,
        }
    )

except Exception as exc:
    result["error"] = f"{type(exc).__name__}: {exc}"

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

    VERIFY_RC=$?

    if [ "$VERIFY_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ---------------------------------------------------------------------
# 10. 记录安装后的pip元数据
# ---------------------------------------------------------------------

if [ -x "$PYTHON" ]; then
    "$PYTHON" -m pip show foldbindrl \
        > "$REPORT/pip_show_foldbindrl.txt" \
        2>&1 || true

    "$PYTHON" - <<'PY' \
        > "$REPORT/build_runtime_versions.json" \
        2> "$REPORT/build_runtime_versions_error.log"
from __future__ import annotations

import json
import platform
import sys

result = {
    "python_executable": sys.executable,
    "python_version": platform.python_version(),
}

try:
    import setuptools
    result["setuptools_version"] = setuptools.__version__
except Exception as exc:
    result["setuptools_error"] = repr(exc)

try:
    import wheel
    result["wheel_version"] = wheel.__version__
except Exception as exc:
    result["wheel_error"] = repr(exc)

print(
    json.dumps(
        result,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    )
)
PY
fi


# ---------------------------------------------------------------------
# 11. 输出精简摘要
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    PACKAGE_READY=true
else
    PACKAGE_READY=false
fi

{
    echo "PACKAGE_INIT_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "PYTHON=$PYTHON"
    echo "PACKAGE_NAME=foldbindrl"
    echo "PACKAGE_VERSION=0.1.0.dev0"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "COMPILE_RC=$COMPILE_RC"
    echo "PRE_BINDING=$PRE_BINDING"
    echo "INSTALL_RC=$INSTALL_RC"
    echo "VERIFY_RC=$VERIFY_RC"
    echo "PACKAGE_READY=$PACKAGE_READY"
    echo "OLD_PROJECT_TOUCHED=false"
    echo "OLD_ENV_TOUCHED=false"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

# 详细错误和pip日志保存在REPORT目录。
# 不使用exit终止用户当前shell。
true
