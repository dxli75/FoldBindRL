#!/usr/bin/env bash
#
# FoldBindRL 新架构主环境准备脚本
# =================================
#
# 主要职责：
# 1. 从旧 foldbindrl_main 环境克隆出独立的 foldbindrl_main_v2。
# 2. 解除新环境中继承的旧 FoldBindRL Python 包绑定。
# 3. 安装当前新架构缺少的必需依赖 SciPy。
# 4. 验证基础依赖、PyTorch、CUDA和 foldbindrl 包解析状态。
# 5. 将完整日志写入 /tmp/a_x，终端只打印关键状态。
#
# 本脚本不会：
# 1. 修改或删除旧 foldbindrl_main 环境。
# 2. 修改旧 /public/ldx/x_proj/FoldBindRL 项目。
# 3. 安装新 FoldBindRL_next 项目。
# 4. 启动 ESMFold、Boltz或PyRosetta。
# 5. 修改GPU或worker配置。
#
# 该脚本可以重复运行：
# - 如果目标环境不存在，则执行克隆。
# - 如果目标环境已经存在，则跳过克隆并重新审计。
#
# 注意：
# 本脚本不使用顶层 set -e，也不使用顶层 exit，
# 避免影响用户当前交互式shell。

PROJECT=/public/ldx/x_proj/FoldBindRL_next
LEGACY_PROJECT=/public/ldx/x_proj/FoldBindRL

CONDA_ROOT=/public/ldx/program/miniconda3
CONDA="$CONDA_ROOT/bin/conda"

SOURCE_ENV="$CONDA_ROOT/envs/foldbindrl_main"
TARGET_ENV="$CONDA_ROOT/envs/foldbindrl_main_v2"

SOURCE_PYTHON="$SOURCE_ENV/bin/python"
TARGET_PYTHON="$TARGET_ENV/bin/python"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT_ROOT=/tmp/a_x
REPORT="$REPORT_ROOT/foldbindrl_main_v2_prepare_$STAMP"

mkdir -p "$REPORT"

STATUS=PASS
ENV_CREATED=false
LEGACY_BINDING_REMOVED=false
SCIPY_INSTALLED=false

# ---------------------------------------------------------------------
# 函数：在干净工作目录中判断当前解释器解析到的 foldbindrl 包位置。
#
# 返回值：
#   LEGACY_PROJECT  当前指向旧项目
#   NEW_PROJECT     当前指向新项目
#   OTHER_LOCATION 当前指向其他位置
#   NOT_FOUND       当前没有可解析的 foldbindrl 包
#
# 使用 /tmp 作为工作目录并清除 PYTHONPATH，
# 防止当前shell所在目录干扰导入判断。
# ---------------------------------------------------------------------
inspect_foldbindrl_binding() {
    local PYTHON_EXE="$1"

    (
        cd /tmp 2>/dev/null || true

        env -u PYTHONPATH \
            "$PYTHON_EXE" \
            - "$LEGACY_PROJECT" "$PROJECT" <<'PY'
from __future__ import annotations

import importlib.util
import sys
from pathlib import Path

legacy_root = Path(sys.argv[1]).expanduser().resolve()
new_root = Path(sys.argv[2]).expanduser().resolve()


def is_within(candidate: str | None, root: Path) -> bool:
    """判断候选路径是否位于指定项目根目录下。"""

    if not candidate:
        return False

    try:
        Path(candidate).expanduser().resolve().relative_to(root)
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
    paths.extend(str(item) for item in spec.submodule_search_locations)

if any(is_within(path, new_root) for path in paths):
    print("NEW_PROJECT")
elif any(is_within(path, legacy_root) for path in paths):
    print("LEGACY_PROJECT")
else:
    print("OTHER_LOCATION")
PY
    )
}


# ---------------------------------------------------------------------
# 函数：检查新架构当前阶段所需的基础Python模块。
#
# 这里只检查导入，不启动模型，也不分配大块GPU显存。
# ---------------------------------------------------------------------
inspect_required_modules() {
    local PYTHON_EXE="$1"

    "$PYTHON_EXE" - <<'PY'
from __future__ import annotations

import importlib
import json

required_modules = (
    "numpy",
    "yaml",
    "torch",
    "pandas",
    "scipy",
    "Bio",
    "networkx",
    "pytest",
)

missing: list[str] = []
available: list[str] = []

for module_name in required_modules:
    try:
        importlib.import_module(module_name)
        available.append(module_name)
    except Exception:
        missing.append(module_name)

print(
    json.dumps(
        {
            "available": available,
            "missing": missing,
            "missing_count": len(missing),
        },
        ensure_ascii=False,
        sort_keys=True,
    )
)
PY
}


# ---------------------------------------------------------------------
# 1. 前置条件检查
# ---------------------------------------------------------------------

if [ ! -x "$CONDA" ]; then
    echo "[ERROR] Conda不存在：$CONDA" \
        > "$REPORT/preflight_error.log"
    STATUS=FAIL
fi

if [ ! -x "$SOURCE_PYTHON" ]; then
    echo "[ERROR] 源环境Python不存在：$SOURCE_PYTHON" \
        >> "$REPORT/preflight_error.log"
    STATUS=FAIL
fi

if [ ! -d "$PROJECT" ]; then
    echo "[ERROR] 新项目目录不存在：$PROJECT" \
        >> "$REPORT/preflight_error.log"
    STATUS=FAIL
fi


# ---------------------------------------------------------------------
# 2. 克隆主环境
#
# 使用路径方式克隆：
#   foldbindrl_main → foldbindrl_main_v2
#
# 若目标环境已经存在，则跳过克隆，不覆盖已有环境。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    if [ -x "$TARGET_PYTHON" ]; then
        ENV_CREATED=false
        echo "TARGET_ENV_ALREADY_EXISTS=true" \
            > "$REPORT/clone_status.txt"
    else
        "$CONDA" create \
            -y \
            -p "$TARGET_ENV" \
            --clone "$SOURCE_ENV" \
            > "$REPORT/conda_clone.log" \
            2>&1

        CLONE_RC=$?

        if [ "$CLONE_RC" -eq 0 ] && [ -x "$TARGET_PYTHON" ]; then
            ENV_CREATED=true
            echo "TARGET_ENV_CREATED=true" \
                > "$REPORT/clone_status.txt"
        else
            STATUS=FAIL
            echo "TARGET_ENV_CREATED=false" \
                > "$REPORT/clone_status.txt"
            echo "CLONE_RC=$CLONE_RC" \
                >> "$REPORT/clone_status.txt"
        fi
    fi
fi


# ---------------------------------------------------------------------
# 3. 检查克隆后 foldbindrl 包的解析位置
#
# Conda clone 会复制site-packages以及editable install记录。
# 因此新环境可能仍然指向：
#   /public/ldx/x_proj/FoldBindRL
#
# 这会造成新旧项目包名冲突，必须解除。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    PRE_BINDING=$(
        inspect_foldbindrl_binding "$TARGET_PYTHON" 2>/dev/null
    )

    echo "PRE_BINDING=$PRE_BINDING" \
        > "$REPORT/foldbindrl_binding_before.txt"

    if [ "$PRE_BINDING" = LEGACY_PROJECT ]; then
        "$TARGET_PYTHON" -m pip uninstall \
            -y \
            foldbindrl \
            > "$REPORT/pip_uninstall_legacy_foldbindrl.log" \
            2>&1

        UNINSTALL_RC=$?

        if [ "$UNINSTALL_RC" -eq 0 ]; then
            LEGACY_BINDING_REMOVED=true
        else
            STATUS=FAIL
        fi
    fi
fi


# ---------------------------------------------------------------------
# 4. 再次检查包绑定
#
# 当前阶段尚未安装新项目，因此通常应为：
#   NOT_FOUND
#
# 如果脚本在新项目安装后重复运行，也允许：
#   NEW_PROJECT
#
# 不允许继续指向旧项目或其他未知位置。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    POST_BINDING=$(
        inspect_foldbindrl_binding "$TARGET_PYTHON" 2>/dev/null
    )

    echo "POST_BINDING=$POST_BINDING" \
        > "$REPORT/foldbindrl_binding_after.txt"

    case "$POST_BINDING" in
        NOT_FOUND|NEW_PROJECT)
            ;;
        *)
            STATUS=FAIL
            ;;
    esac
fi


# ---------------------------------------------------------------------
# 5. 安装SciPy
#
# 环境审计显示旧环境缺少SciPy。
# 当前只补装必需依赖，不提前安装scikit-learn或pydantic。
#
# 版本范围使用：
#   scipy >= 1.11 且 < 2
#
# 不主动升级PyTorch或其他大型依赖。
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    "$TARGET_PYTHON" -c "import scipy" \
        > "$REPORT/scipy_import_before.log" \
        2>&1

    SCIPY_BEFORE_RC=$?

    if [ "$SCIPY_BEFORE_RC" -ne 0 ]; then
        "$TARGET_PYTHON" -m pip install \
            --disable-pip-version-check \
            --no-input \
            "scipy>=1.11,<2" \
            > "$REPORT/pip_install_scipy.log" \
            2>&1

        SCIPY_INSTALL_RC=$?

        if [ "$SCIPY_INSTALL_RC" -eq 0 ]; then
            SCIPY_INSTALLED=true
        else
            STATUS=FAIL
        fi
    fi
fi


# ---------------------------------------------------------------------
# 6. 验证所有必需模块
# ---------------------------------------------------------------------

if [ "$STATUS" = PASS ]; then
    MODULE_AUDIT=$(
        inspect_required_modules "$TARGET_PYTHON" 2>/dev/null
    )

    printf '%s\n' "$MODULE_AUDIT" \
        > "$REPORT/required_modules.json"

    MISSING_COUNT=$(
        "$TARGET_PYTHON" \
            - "$REPORT/required_modules.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    report = json.load(handle)

print(int(report.get("missing_count", 999)))
PY
    )

    if [ "$MISSING_COUNT" -ne 0 ]; then
        STATUS=FAIL
    fi
else
    MISSING_COUNT=-1
fi


# ---------------------------------------------------------------------
# 7. 记录Python、PyTorch和CUDA信息
#
# torch.cuda.is_available()只查询运行时状态，
# 不加载FoldBindRL模型，也不启动worker。
# ---------------------------------------------------------------------

if [ -x "$TARGET_PYTHON" ]; then
    "$TARGET_PYTHON" - <<'PY' \
        > "$REPORT/runtime_manifest.json" \
        2> "$REPORT/runtime_manifest_error.log"
from __future__ import annotations

import json
import platform
import sys

runtime = {
    "python_executable": sys.executable,
    "python_version": platform.python_version(),
}

try:
    import numpy
    runtime["numpy_version"] = str(numpy.__version__)
except Exception as exc:
    runtime["numpy_error"] = repr(exc)

try:
    import scipy
    runtime["scipy_version"] = str(scipy.__version__)
except Exception as exc:
    runtime["scipy_error"] = repr(exc)

try:
    import torch

    runtime["torch_version"] = str(torch.__version__)
    runtime["torch_cuda_version"] = torch.version.cuda
    runtime["cuda_available"] = bool(torch.cuda.is_available())
    runtime["cuda_device_count"] = (
        int(torch.cuda.device_count())
        if torch.cuda.is_available()
        else 0
    )
except Exception as exc:
    runtime["torch_error"] = repr(exc)

print(
    json.dumps(
        runtime,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    )
)
PY
fi


# ---------------------------------------------------------------------
# 8. 输出精简摘要
#
# 详细clone、pip和模块导入日志均保存在REPORT目录。
# ---------------------------------------------------------------------

if [ -z "${PRE_BINDING:-}" ]; then
    PRE_BINDING=UNKNOWN
fi

if [ -z "${POST_BINDING:-}" ]; then
    POST_BINDING=UNKNOWN
fi

if [ "$STATUS" = PASS ]; then
    ENV_READY=true
else
    ENV_READY=false
fi

{
    echo "ENV_PREPARE_STATUS=$STATUS"
    echo "SOURCE_ENV=$SOURCE_ENV"
    echo "TARGET_ENV=$TARGET_ENV"
    echo "TARGET_PYTHON=$TARGET_PYTHON"
    echo "ENV_CREATED=$ENV_CREATED"
    echo "PRE_BINDING=$PRE_BINDING"
    echo "LEGACY_BINDING_REMOVED=$LEGACY_BINDING_REMOVED"
    echo "POST_BINDING=$POST_BINDING"
    echo "SCIPY_INSTALLED=$SCIPY_INSTALLED"
    echo "REQUIRED_MISSING_COUNT=${MISSING_COUNT:--1}"
    echo "ENV_READY=$ENV_READY"
    echo "OLD_ENV_TOUCHED=false"
    echo "OLD_PROJECT_TOUCHED=false"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

# 不使用顶层exit。
# 执行失败通过ENV_PREPARE_STATUS和ENV_READY明确呈现。
true
