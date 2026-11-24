#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117A-R1
# Activate MCTS Package and Resume Stage 117A
#
# 目的：
# 修复 Stage 117A preflight（前置检查）发现的唯一问题：
#
#   src/foldbindrl/mcts/ 目录存在，
#   但缺少 __init__.py，
#   因而在当前 namespaces=false 的 src-layout 包配置下，
#   foldbindrl.mcts 尚未被正式激活为 Python subpackage（Python 子包）。
#
# 本脚本执行：
#
# 1. 安全创建：
#      src/foldbindrl/mcts/__init__.py
#
# 2. 重新执行 editable install（可编辑安装），仅刷新包发现；
#    不升级任何依赖。
#
# 3. 在干净环境验证：
#      import foldbindrl.mcts
#
# 4. 若验证通过，继续执行已有：
#      scripts/admin/117A_initialize_exploration_diversification_foundation.sh
#
# 安全原则：
# - 不使用顶层 set -e；
# - 不调用 exit 关闭用户 shell；
# - 若 __init__.py 已存在且内容不同，不覆盖；
# - 不修改旧 FoldBindRL；
# - 不修改 reward / promotion threshold / checkpoint。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAGE117A="$PROJECT/scripts/admin/117A_initialize_exploration_diversification_foundation.sh"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117a_r1_activate_mcts_${STAMP}
STAGED="$REPORT/staged"
CONFLICTS="$REPORT/conflicts"

mkdir -p \
    "$REPORT" \
    "$STAGED" \
    "$CONFLICTS"

STATUS=PASS

CREATED_COUNT=0
UNCHANGED_COUNT=0
CONFLICT_COUNT=0

INSTALL_RC=-1
IMPORT_VERIFY_RC=-1
STAGE117A_RC=-1

MCTS_DIR="$PROJECT/src/foldbindrl/mcts"
MCTS_INIT="$MCTS_DIR/__init__.py"
MCTS_INIT_STAGED="$STAGED/mcts___init__.py"


# ============================================================================
# 1. 生成最小 MCTS package initializer
# ============================================================================

cat > "$MCTS_INIT_STAGED" <<'PY_INIT'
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
PY_INIT


# ============================================================================
# 2. 前置检查
# ============================================================================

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

if [ ! -d "$MCTS_DIR" ]; then
    STATUS=FAIL
    echo "MCTS_DIRECTORY_NOT_FOUND=$MCTS_DIR" \
        >> "$REPORT/preflight_errors.txt"
fi

if [ ! -s "$STAGE117A" ]; then
    STATUS=FAIL
    echo "STAGE117A_SCRIPT_NOT_FOUND=$STAGE117A" \
        >> "$REPORT/preflight_errors.txt"
fi


# ============================================================================
# 3. 冲突安全地创建 mcts/__init__.py
# ============================================================================

if [ "$STATUS" = PASS ]; then

    if [ ! -e "$MCTS_INIT" ]; then

        cp "$MCTS_INIT_STAGED" "$MCTS_INIT"
        COPY_RC=$?

        if [ "$COPY_RC" -eq 0 ]; then
            CREATED_COUNT=1
            echo "src/foldbindrl/mcts/__init__.py" \
                > "$REPORT/created_files.txt"
        else
            STATUS=FAIL
            echo "COPY_FAILED=$MCTS_INIT" \
                > "$REPORT/copy_failures.txt"
        fi

    elif cmp -s "$MCTS_INIT_STAGED" "$MCTS_INIT"; then

        UNCHANGED_COUNT=1

        echo "src/foldbindrl/mcts/__init__.py" \
            > "$REPORT/unchanged_files.txt"

    else

        STATUS=FAIL
        CONFLICT_COUNT=1

        cp "$MCTS_INIT" \
            "$CONFLICTS/mcts___init__.py.existing"

        cp "$MCTS_INIT_STAGED" \
            "$CONFLICTS/mcts___init__.py.expected"

        echo "src/foldbindrl/mcts/__init__.py" \
            > "$REPORT/conflicting_files.txt"
    fi
fi


# ============================================================================
# 4. 刷新 editable install
#
# namespaces=false 时，新增加 __init__.py 后需要重新刷新 package discovery。
#
# --no-deps：
# 不允许自动升级 Torch / NumPy / SciPy 等依赖。
# ============================================================================

if [ "$STATUS" = PASS ]; then

    env PYTHONDONTWRITEBYTECODE=1 \
        "$PYTHON" -m pip install \
        --editable "$PROJECT" \
        --no-deps \
        --no-build-isolation \
        --disable-pip-version-check \
        > "$REPORT/pip_editable_refresh.log" \
        2>&1

    INSTALL_RC=$?

    if [ "$INSTALL_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 5. Clean import verification（干净导入验证）
# ============================================================================

if [ "$STATUS" = PASS ]; then

    (
        cd /tmp 2>/dev/null || true

        env \
            -u PYTHONPATH \
            PYTHONDONTWRITEBYTECODE=1 \
            "$PYTHON" \
            - "$PROJECT" <<'PY_VERIFY'
from __future__ import annotations

import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()

result = {
    "ok": False,
    "module_path": None,
    "inside_project": False,
    "error": None,
}

try:
    import foldbindrl.mcts

    module_path = Path(
        foldbindrl.mcts.__file__
    ).resolve()

    try:
        module_path.relative_to(project)
        inside_project = True
    except ValueError:
        inside_project = False

    result.update(
        {
            "module_path": str(module_path),
            "inside_project": inside_project,
            "ok": (
                inside_project
                and module_path
                == (
                    project
                    / "src"
                    / "foldbindrl"
                    / "mcts"
                    / "__init__.py"
                )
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

raise SystemExit(
    0 if result["ok"] else 1
)
PY_VERIFY

    ) > "$REPORT/import_verification.json" \
      2> "$REPORT/import_verification_error.log"

    IMPORT_VERIFY_RC=$?

    if [ "$IMPORT_VERIFY_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 6. 继续 Stage 117A
# ============================================================================

if [ "$STATUS" = PASS ]; then

    bash "$STAGE117A" \
        > "$REPORT/stage117a_stdout.log" \
        2> "$REPORT/stage117a_stderr.log"

    STAGE117A_RC=$?

    if [ "$STAGE117A_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 7. 提取 Stage 117A 摘要
# ============================================================================

STAGE117A_STATUS=$(
    grep '^STAGE_117A_STATUS=' \
        "$REPORT/stage117a_stdout.log" \
        2>/dev/null |
    tail -n 1 |
    cut -d= -f2-
)

STAGE117A_TEST_RC=$(
    grep '^TEST_RC=' \
        "$REPORT/stage117a_stdout.log" \
        2>/dev/null |
    tail -n 1 |
    cut -d= -f2-
)

STAGE117A_REPORT=$(
    grep '^REPORT=' \
        "$REPORT/stage117a_stdout.log" \
        2>/dev/null |
    tail -n 1 |
    cut -d= -f2-
)

if [ "$STAGE117A_STATUS" != "PASS" ]; then
    if [ "$STAGE117A_RC" -eq 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 8. Quiet summary
# ============================================================================

{
    echo "STAGE_117A_R1_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "MCTS_PACKAGE_INIT=$MCTS_INIT"
    echo "MCTS_PACKAGE_ACTIVATED=$([ "$IMPORT_VERIFY_RC" -eq 0 ] && echo true || echo false)"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "INSTALL_RC=$INSTALL_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "STAGE117A_RC=$STAGE117A_RC"
    echo "STAGE117A_STATUS=${STAGE117A_STATUS:-UNKNOWN}"
    echo "STAGE117A_TEST_RC=${STAGE117A_TEST_RC:-UNKNOWN}"
    echo "STAGE117A_REPORT=${STAGE117A_REPORT:-UNKNOWN}"
    echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
    echo "TERMINAL_REWARD_UNCHANGED=true"
    echo "OLD_PROJECT_TOUCHED=false"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then
    true
else
    false
fi
