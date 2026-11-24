#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117A
# Exploration Diversification Foundation
#
# 本阶段建立两个新的 exploration primitive（探索基础组件）：
#
# 1. Root Dirichlet Noise（根节点狄利克雷噪声）
# 2. Cross-generation Portfolio Exclusion（跨代候选组合排除）
#
# 当前 10BE 已确认：
# - 98/98 replay records 都存在 policy_target；
# - policy_target 为 list；
# - 来源为 POST_NATIVE_TERMINAL_BACKUP_ROOT_VISIT_DISTRIBUTION；
# - 79/98 只有 2 个 non-zero actions；
# - 19/98 只有 1 个 non-zero action；
# - 81 个 unique policy_target fingerprints；
# - action map shape 覆盖 [58,20] ~ [62,20]。
#
# 因此当前问题不是 policy supervision 缺失，
# 而是 root policy support（根节点策略支持集）过窄。
#
# 本阶段只建立可测试的基础组件，不直接修改 production learning cycle。
# 下一阶段 117B 再根据服务器真实 MCTS 接口精确接线。
#
# 本阶段不会修改：
# - terminal reward（终端奖励）
# - promotion threshold（晋升阈值）
# - exactly-once backup（恰好一次回传）
# - active checkpoint（活动检查点）
# - training loss definition（训练损失定义）
#
# 不使用顶层 set -e，也不关闭当前 shell。

SCRIPT_DIR=$(
    cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null &&
    pwd -P
)

PROJECT=$(
    cd "$SCRIPT_DIR/../.." 2>/dev/null &&
    pwd -P
)

PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117a_exploration_diversification_${STAMP}
STAGED="$REPORT/staged"
CONFLICTS="$REPORT/conflicts"

mkdir -p \
    "$REPORT" \
    "$STAGED/src/foldbindrl/mcts/exploration" \
    "$STAGED/tests/unit/mcts/exploration" \
    "$STAGED/configs/mcts" \
    "$STAGED/docs/architecture" \
    "$CONFLICTS"

STATUS=PASS
CREATED_COUNT=0
UNCHANGED_COUNT=0
CONFLICT_COUNT=0
SYNTAX_CHECK_RC=-1
INSTALL_RC=-1
IMPORT_VERIFY_RC=-1
TEST_RC=-1

EXP_ROOT="$PROJECT/src/foldbindrl/mcts/exploration"

INIT_TARGET="$EXP_ROOT/__init__.py"
DIRICHLET_TARGET="$EXP_ROOT/root_dirichlet.py"
EXCLUSION_TARGET="$EXP_ROOT/portfolio_exclusion.py"

TEST_DIRICHLET_TARGET="$PROJECT/tests/unit/mcts/exploration/test_root_dirichlet.py"
TEST_EXCLUSION_TARGET="$PROJECT/tests/unit/mcts/exploration/test_portfolio_exclusion.py"

CONFIG_TARGET="$PROJECT/configs/mcts/exploration_diversification_v1.json"
DOC_TARGET="$PROJECT/docs/architecture/exploration_diversification_v1.md"

INIT_STAGED="$STAGED/src/foldbindrl/mcts/exploration/__init__.py"
DIRICHLET_STAGED="$STAGED/src/foldbindrl/mcts/exploration/root_dirichlet.py"
EXCLUSION_STAGED="$STAGED/src/foldbindrl/mcts/exploration/portfolio_exclusion.py"

TEST_DIRICHLET_STAGED="$STAGED/tests/unit/mcts/exploration/test_root_dirichlet.py"
TEST_EXCLUSION_STAGED="$STAGED/tests/unit/mcts/exploration/test_portfolio_exclusion.py"

CONFIG_STAGED="$STAGED/configs/mcts/exploration_diversification_v1.json"
DOC_STAGED="$STAGED/docs/architecture/exploration_diversification_v1.md"


# ============================================================================
# 1. Root Dirichlet Noise
# ============================================================================

cat > "$DIRICHLET_STAGED" <<'PY'
"""
Root Dirichlet Noise（根节点狄利克雷噪声）。

只用于 MCTS root（蒙特卡洛树搜索根节点）。

公式：
    p' = (1 - epsilon) * p + epsilon * eta

其中 eta 在全部 legal root actions（合法根节点动作）上采样，
而不是只在原先非零 prior 上采样。

这点对 FoldBindRL 很重要，因为当前 replay policy_target
多数只有 1~2 个 non-zero actions。
"""

from __future__ import annotations

from dataclasses import dataclass

import numpy as np


@dataclass(frozen=True, slots=True)
class RootDirichletConfig:
    """Root Dirichlet Noise 配置。"""

    alpha: float
    epsilon: float
    seed: int

    def __post_init__(self) -> None:
        if not np.isfinite(self.alpha) or self.alpha <= 0:
            raise ValueError("alpha must be finite and > 0")

        if (
            not np.isfinite(self.epsilon)
            or self.epsilon < 0
            or self.epsilon > 1
        ):
            raise ValueError("epsilon must be within [0, 1]")

        if isinstance(self.seed, bool) or not isinstance(self.seed, int):
            raise TypeError("seed must be int and must not be bool")


def mix_root_prior_with_dirichlet(
    prior: np.ndarray,
    legal_mask: np.ndarray,
    *,
    config: RootDirichletConfig,
) -> np.ndarray:
    """
    将 root prior 与 Dirichlet noise 混合。

    prior 与 legal_mask 可使用 FoldBindRL 的 [L,20] shape。
    返回 shape 不变。

    illegal actions 始终保持 0。
    """

    prior_array = np.asarray(prior, dtype=np.float64)
    mask_array = np.asarray(legal_mask, dtype=bool)

    if prior_array.shape != mask_array.shape:
        raise ValueError("prior and legal_mask must have the same shape")

    if prior_array.size == 0:
        raise ValueError("prior must not be empty")

    if not np.all(np.isfinite(prior_array)):
        raise ValueError("prior must contain finite values")

    if np.any(prior_array < 0):
        raise ValueError("prior probabilities must be non-negative")

    legal_count = int(np.count_nonzero(mask_array))

    if legal_count < 1:
        raise ValueError("legal_mask must contain a legal action")

    base = np.where(mask_array, prior_array, 0.0)
    base_sum = float(base.sum())

    if base_sum <= 0:
        base = np.zeros_like(prior_array, dtype=np.float64)
        base[mask_array] = 1.0 / legal_count
    else:
        base = base / base_sum

    rng = np.random.default_rng(config.seed)

    sampled = rng.dirichlet(
        np.full(legal_count, config.alpha, dtype=np.float64)
    )

    noise = np.zeros_like(base, dtype=np.float64)
    noise[mask_array] = sampled

    mixed = (
        (1.0 - config.epsilon) * base
        + config.epsilon * noise
    )

    mixed = np.where(mask_array, mixed, 0.0)
    mixed = mixed / float(mixed.sum())

    return mixed


__all__ = [
    "RootDirichletConfig",
    "mix_root_prior_with_dirichlet",
]
PY


# ============================================================================
# 2. Cross-generation Portfolio Exclusion
# ============================================================================

cat > "$EXCLUSION_STAGED" <<'PY'
"""
Cross-generation Portfolio Exclusion（跨代候选组合排除）。

只排除 historical exact candidate identity（历史完全相同候选）。

不会自动排除：
- entire root（整个搜索根节点）
- entire scaffold（整个骨架）
- entire pose（整个姿态）
- same root with a new candidate（同一根节点的新候选）

因此可以让相同 root 在新 Dirichlet noise 下继续探索，
同时避免昂贵 terminal evaluation 重复评估同一 candidate。
"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Iterable


def _normalize_identity(value: str) -> str:
    if not isinstance(value, str):
        raise TypeError("candidate identity must be str")

    normalized = value.strip()

    if not normalized:
        raise ValueError("candidate identity must not be empty")

    return normalized


@dataclass(frozen=True, slots=True)
class PortfolioExclusionResult:
    input_count: int
    retained_count: int
    excluded_count: int
    retained_ids: tuple[str, ...]
    excluded_ids: tuple[str, ...]


@dataclass(frozen=True, slots=True)
class CrossGenerationPortfolioExclusion:
    historical_candidate_ids: frozenset[str]

    @classmethod
    def from_candidate_ids(
        cls,
        candidate_ids: Iterable[str],
    ) -> "CrossGenerationPortfolioExclusion":
        return cls(
            historical_candidate_ids=frozenset(
                _normalize_identity(value)
                for value in candidate_ids
            )
        )

    def is_excluded(self, candidate_id: str) -> bool:
        return (
            _normalize_identity(candidate_id)
            in self.historical_candidate_ids
        )

    def filter_candidate_ids(
        self,
        candidate_ids: Iterable[str],
    ) -> PortfolioExclusionResult:
        retained: list[str] = []
        excluded: list[str] = []
        seen_current: set[str] = set()
        input_count = 0

        for raw_value in candidate_ids:
            input_count += 1
            candidate_id = _normalize_identity(raw_value)

            if (
                candidate_id in self.historical_candidate_ids
                or candidate_id in seen_current
            ):
                excluded.append(candidate_id)
                continue

            seen_current.add(candidate_id)
            retained.append(candidate_id)

        return PortfolioExclusionResult(
            input_count=input_count,
            retained_count=len(retained),
            excluded_count=len(excluded),
            retained_ids=tuple(retained),
            excluded_ids=tuple(excluded),
        )


__all__ = [
    "PortfolioExclusionResult",
    "CrossGenerationPortfolioExclusion",
]
PY


# ============================================================================
# 3. exploration 公共入口
# ============================================================================

cat > "$INIT_STAGED" <<'PY'
"""
FoldBindRL MCTS Exploration（蒙特卡洛树搜索探索）基础组件。
"""

from __future__ import annotations

from .portfolio_exclusion import (
    CrossGenerationPortfolioExclusion,
    PortfolioExclusionResult,
)
from .root_dirichlet import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)


__all__ = [
    "RootDirichletConfig",
    "mix_root_prior_with_dirichlet",
    "PortfolioExclusionResult",
    "CrossGenerationPortfolioExclusion",
]
PY


# ============================================================================
# 4. 单元测试
# ============================================================================

cat > "$TEST_DIRICHLET_STAGED" <<'PY'
from __future__ import annotations

import numpy as np
import pytest

from foldbindrl.mcts.exploration import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)


def test_normalized_and_masked() -> None:
    prior = np.array([0.7, 0.3, 0.0, 0.0])
    mask = np.array([True, True, True, False])

    result = mix_root_prior_with_dirichlet(
        prior,
        mask,
        config=RootDirichletConfig(
            alpha=0.3,
            epsilon=0.25,
            seed=117,
        ),
    )

    assert result.sum() == pytest.approx(1.0)
    assert result[3] == 0.0


def test_noise_expands_legal_support() -> None:
    prior = np.array([1.0, 0.0, 0.0])
    mask = np.array([True, True, True])

    result = mix_root_prior_with_dirichlet(
        prior,
        mask,
        config=RootDirichletConfig(
            alpha=0.3,
            epsilon=0.25,
            seed=117,
        ),
    )

    assert result[1] > 0
    assert result[2] > 0


def test_seed_is_deterministic() -> None:
    prior = np.array([0.5, 0.5, 0.0])
    mask = np.array([True, True, True])

    config = RootDirichletConfig(
        alpha=0.3,
        epsilon=0.25,
        seed=1234,
    )

    first = mix_root_prior_with_dirichlet(
        prior,
        mask,
        config=config,
    )

    second = mix_root_prior_with_dirichlet(
        prior,
        mask,
        config=config,
    )

    assert np.array_equal(first, second)
PY


cat > "$TEST_EXCLUSION_STAGED" <<'PY'
from __future__ import annotations

from foldbindrl.mcts.exploration import (
    CrossGenerationPortfolioExclusion,
)


def test_exact_candidate_excluded() -> None:
    index = (
        CrossGenerationPortfolioExclusion
        .from_candidate_ids(
            ["candidate_A"]
        )
    )

    result = index.filter_candidate_ids(
        [
            "candidate_A",
            "candidate_B",
        ]
    )

    assert result.excluded_ids == ("candidate_A",)
    assert result.retained_ids == ("candidate_B",)


def test_current_batch_duplicate_excluded() -> None:
    index = (
        CrossGenerationPortfolioExclusion
        .from_candidate_ids([])
    )

    result = index.filter_candidate_ids(
        [
            "candidate_A",
            "candidate_A",
            "candidate_B",
        ]
    )

    assert result.retained_ids == (
        "candidate_A",
        "candidate_B",
    )


def test_same_root_new_candidate_allowed() -> None:
    index = (
        CrossGenerationPortfolioExclusion
        .from_candidate_ids(
            ["root1_seqA"]
        )
    )

    result = index.filter_candidate_ids(
        [
            "root1_seqA",
            "root1_seqB",
        ]
    )

    assert result.retained_ids == (
        "root1_seqB",
    )
PY


# ============================================================================
# 5. 配置契约
#
# 注意：117A 只冻结组件参数和语义。
# 117B 才会把它接入 production MCTS。
# ============================================================================

cat > "$CONFIG_STAGED" <<'JSON'
{
  "config_version": "exploration_diversification_v1",
  "root_dirichlet_noise": {
    "apply_at": "MCTS_ROOT_ONLY",
    "support": "ALL_LEGAL_ROOT_ACTIONS",
    "alpha": 0.3,
    "epsilon": 0.25,
    "deterministic_seed_required": true
  },
  "cross_generation_portfolio_exclusion": {
    "scope": "EXACT_CANDIDATE_IDENTITY_ONLY",
    "exclude_historical_exact_candidates": true,
    "exclude_current_batch_duplicates": true,
    "exclude_entire_root": false,
    "exclude_entire_scaffold": false,
    "allow_same_root_new_candidate": true
  },
  "frozen_invariants": {
    "terminal_reward_unchanged": true,
    "promotion_thresholds_unchanged": true,
    "training_loss_definition_unchanged": true,
    "exactly_once_backup_unchanged": true
  }
}
JSON


# ============================================================================
# 6. 架构文档
# ============================================================================

cat > "$DOC_STAGED" <<'MD'
# Exploration Diversification v1

当前 replay 已确认：

- 98 replay records；
- 11 scaffolds；
- 40 roots；
- 81 unique policy target fingerprints；
- 79/98 policy target 只有 2 个 non-zero actions；
- 19/98 只有 1 个 non-zero action；
- policy target 来源为 POST_NATIVE_TERMINAL_BACKUP_ROOT_VISIT_DISTRIBUTION。

因此下一步需要扩大 MCTS root exploration support。

数据流：

    Root Prior
        +
    Legal Action Mask
        |
        v
    Root Dirichlet Noise
        |
        v
    MCTS Search
        |
        v
    Candidate Portfolio
        |
        +
    Historical Exact Candidate Index
        |
        v
    Cross-generation Portfolio Exclusion
        |
        v
    Novel Candidate Portfolio
        |
        v
    ESMFold / Boltz2 / Terminal Evaluation
        |
        v
    Replay
        |
        v
    Policy-Value Training

Root Dirichlet Noise 只能作用在合法动作上。

Cross-generation Portfolio Exclusion 只排除 exact candidate，
不排除整个 root / scaffold / pose。

Stage 117A 只建立基础组件；
Stage 117B 才接入 production learning cycle。
MD


# ============================================================================
# 7. 冲突安全安装
# ============================================================================

install_new_file() {
    local SOURCE_FILE="$1"
    local TARGET_FILE="$2"
    local NAME="$3"

    mkdir -p "$(dirname "$TARGET_FILE")"

    if [ ! -e "$TARGET_FILE" ]; then
        cp "$SOURCE_FILE" "$TARGET_FILE"
        RC=$?

        if [ "$RC" -eq 0 ]; then
            CREATED_COUNT=$((CREATED_COUNT + 1))
        else
            STATUS=FAIL
        fi

    elif cmp -s "$SOURCE_FILE" "$TARGET_FILE"; then
        UNCHANGED_COUNT=$((UNCHANGED_COUNT + 1))

    else
        STATUS=FAIL
        CONFLICT_COUNT=$((CONFLICT_COUNT + 1))

        SAFE_NAME=$(printf '%s' "$NAME" | tr '/ ' '__')

        cp "$TARGET_FILE" \
            "$CONFLICTS/${SAFE_NAME}.existing"

        cp "$SOURCE_FILE" \
            "$CONFLICTS/${SAFE_NAME}.expected"
    fi
}


# ============================================================================
# 8. Preflight（前置检查）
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

for REQUIRED in \
    "$PROJECT/src/foldbindrl" \
    "$PROJECT/src/foldbindrl/mcts" \
    "$PROJECT/src/foldbindrl/mcts/__init__.py" \
    "$PROJECT/scripts/run/run_production_learning_cycle.py" \
    "$PROJECT/cache/cumulative_mcts_rl_replay_datasets"
do
    if [ ! -e "$REQUIRED" ]; then
        STATUS=FAIL
        echo "MISSING_PREREQUISITE=$REQUIRED" \
            >> "$REPORT/preflight_errors.txt"
    fi
done


# ============================================================================
# 9. 安装
# ============================================================================

if [ "$STATUS" = PASS ]; then
    install_new_file \
        "$DIRICHLET_STAGED" \
        "$DIRICHLET_TARGET" \
        "root_dirichlet.py"

    install_new_file \
        "$EXCLUSION_STAGED" \
        "$EXCLUSION_TARGET" \
        "portfolio_exclusion.py"

    install_new_file \
        "$INIT_STAGED" \
        "$INIT_TARGET" \
        "exploration/__init__.py"

    install_new_file \
        "$TEST_DIRICHLET_STAGED" \
        "$TEST_DIRICHLET_TARGET" \
        "test_root_dirichlet.py"

    install_new_file \
        "$TEST_EXCLUSION_STAGED" \
        "$TEST_EXCLUSION_TARGET" \
        "test_portfolio_exclusion.py"

    install_new_file \
        "$CONFIG_STAGED" \
        "$CONFIG_TARGET" \
        "exploration_diversification_v1.json"

    install_new_file \
        "$DOC_STAGED" \
        "$DOC_TARGET" \
        "exploration_diversification_v1.md"
fi


# ============================================================================
# 10. Syntax check（语法检查）
# ============================================================================

if [ "$STATUS" = PASS ]; then
    "$PYTHON" \
        - \
        "$DIRICHLET_TARGET" \
        "$EXCLUSION_TARGET" \
        "$INIT_TARGET" <<'PY' \
        > "$REPORT/syntax.log" \
        2> "$REPORT/syntax_error.log"
import sys
from pathlib import Path

for raw in sys.argv[1:]:
    path = Path(raw)
    compile(
        path.read_text(encoding="utf-8"),
        str(path),
        "exec",
    )

print("SYNTAX_OK")
PY

    SYNTAX_CHECK_RC=$?

    if [ "$SYNTAX_CHECK_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 11. Editable reinstall（可编辑安装刷新）
# ============================================================================

if [ "$STATUS" = PASS ]; then
    env PYTHONDONTWRITEBYTECODE=1 \
        "$PYTHON" -m pip install \
        --editable "$PROJECT" \
        --no-deps \
        --no-build-isolation \
        --disable-pip-version-check \
        > "$REPORT/pip_editable.log" \
        2>&1

    INSTALL_RC=$?

    if [ "$INSTALL_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 12. Clean import smoke（干净导入冒烟测试）
# ============================================================================

if [ "$STATUS" = PASS ]; then
    (
        cd /tmp 2>/dev/null || true

        env \
            -u PYTHONPATH \
            PYTHONDONTWRITEBYTECODE=1 \
            "$PYTHON" - <<'PY'
import numpy as np

from foldbindrl.mcts.exploration import (
    CrossGenerationPortfolioExclusion,
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)

prior = np.array([1.0, 0.0, 0.0])
mask = np.array([True, True, True])

mixed = mix_root_prior_with_dirichlet(
    prior,
    mask,
    config=RootDirichletConfig(
        alpha=0.3,
        epsilon=0.25,
        seed=117,
    ),
)

assert abs(float(mixed.sum()) - 1.0) < 1e-12
assert mixed[1] > 0
assert mixed[2] > 0

index = (
    CrossGenerationPortfolioExclusion
    .from_candidate_ids(
        ["old_candidate"]
    )
)

result = index.filter_candidate_ids(
    [
        "old_candidate",
        "new_candidate",
    ]
)

assert result.retained_ids == (
    "new_candidate",
)

print("IMPORT_VERIFY=PASS")
PY
    ) > "$REPORT/import_verify.log" \
      2> "$REPORT/import_verify_error.log"

    IMPORT_VERIFY_RC=$?

    if [ "$IMPORT_VERIFY_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 13. Unit tests（单元测试）
# ============================================================================

if [ "$STATUS" = PASS ]; then
    (
        cd "$PROJECT" 2>/dev/null || true

        env \
            -u PYTHONPATH \
            PYTHONDONTWRITEBYTECODE=1 \
            "$PYTHON" \
            -m pytest \
            "$PROJECT/tests/unit/mcts/exploration" \
            -q \
            -p no:cacheprovider
    ) > "$REPORT/pytest.log" \
      2> "$REPORT/pytest_error.log"

    TEST_RC=$?

    if [ "$TEST_RC" -ne 0 ]; then
        STATUS=FAIL
    fi
fi


# ============================================================================
# 14. Quiet summary（精简摘要）
# ============================================================================

if [ "$STATUS" = PASS ]; then
    READY=true
else
    READY=false
fi

TEST_SUMMARY=$(
    tail -n 1 "$REPORT/pytest.log" 2>/dev/null
)

{
    echo "STAGE_117A_STATUS=$STATUS"
    echo "ROOT_DIRICHLET_NOISE_COMPONENT_READY=$READY"
    echo "DIRICHLET_SUPPORT=ALL_LEGAL_ROOT_ACTIONS"
    echo "CROSS_GENERATION_PORTFOLIO_EXCLUSION_COMPONENT_READY=$READY"
    echo "PORTFOLIO_EXCLUSION_SCOPE=EXACT_CANDIDATE_IDENTITY_ONLY"
    echo "PRODUCTION_INTEGRATION_ACTIVE=false"
    echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
    echo "TERMINAL_REWARD_UNCHANGED=true"
    echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
    echo "CREATED_FILE_COUNT=$CREATED_COUNT"
    echo "UNCHANGED_FILE_COUNT=$UNCHANGED_COUNT"
    echo "CONFLICT_FILE_COUNT=$CONFLICT_COUNT"
    echo "SYNTAX_CHECK_RC=$SYNTAX_CHECK_RC"
    echo "INSTALL_RC=$INSTALL_RC"
    echo "IMPORT_VERIFY_RC=$IMPORT_VERIFY_RC"
    echo "TEST_RC=$TEST_RC"
    echo "TEST_SUMMARY=$TEST_SUMMARY"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then
    true
else
    false
fi
