#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117D1
# Wire Root Dirichlet Noise into Production MCTS
#
# 目标：
# 将 Stage 117A 已验证的 Root Dirichlet Noise（根节点狄利克雷噪声）
# 正式接入 production Packing-aware PUCT（装填感知 PUCT）搜索。
#
# Stage 117C 已确认真实接线链路：
# run_production_learning_cycle.py
#   -> build_production_mcts_workplan.py
#   -> ProductionSearchConfig
#   -> run_gpu3_packing_puct_search.py
#   -> PackingPUCTTree.expand(...)
#
# 本阶段只接 Root Dirichlet Noise。
# Cross-generation Portfolio Exclusion（跨代候选组合排除）留到 Stage 117D2。
#
# 关键约束：
# 1. Noise 只作用于 MCTS root 第一次 expand。
# 2. Noise support 使用 Effective Action Mask：
#      state_action_mask AND packing_action_mask
# 3. illegal action 永远保持 0。
# 4. 每个 root 的 seed 由 base_seed + root_id 稳定派生。
# 5. 不修改 Terminal Reward、Exactly-once Backup、Training Loss、Promotion Threshold。
# 6. 本阶段不自动启动 Explore02。
#
# 修改：
#   src/foldbindrl/mcts/production_workplan.py
#   scripts/data/build_production_mcts_workplan.py
#   scripts/run/run_gpu3_packing_puct_search.py
#   scripts/run/run_production_learning_cycle.py
#
# 新增：
#   tests/unit/mcts/test_production_root_dirichlet_wiring.py
#   configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json
#   docs/architecture/production_root_dirichlet_wiring_v1.md
#
# 安全：
# - 不使用顶层 set -e；
# - 不调用 exit 关闭当前 shell；
# - patch 前检查唯一 source pattern；
# - 修改前备份到 /tmp/a_x；
# - 不触碰旧 FoldBindRL；
# - 不启动 GPU worker。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117d1_root_dirichlet_wiring_${STAMP}
BACKUP="$REPORT/backups"
STAGED="$REPORT/staged"

mkdir -p \
  "$REPORT" \
  "$BACKUP" \
  "$STAGED/tests/unit/mcts" \
  "$STAGED/configs/learning_cycles" \
  "$STAGED/docs/architecture"

STATUS=PASS
PATCH_RC=-1
CONFIG_RC=-1
SYNTAX_RC=-1
IMPORT_RC=-1
STATIC_RC=-1
TEST_RC=-1

WORKPLAN="$PROJECT/src/foldbindrl/mcts/production_workplan.py"
BUILD_WORKPLAN="$PROJECT/scripts/data/build_production_mcts_workplan.py"
GPU_SEARCH="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
CYCLE="$PROJECT/scripts/run/run_production_learning_cycle.py"
ROOT_DIRICHLET="$PROJECT/src/foldbindrl/mcts/exploration/root_dirichlet.py"
EXPLORE_V1="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v1.json"

TEST_TARGET="$PROJECT/tests/unit/mcts/test_production_root_dirichlet_wiring.py"
CONFIG_TARGET="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"
DOC_TARGET="$PROJECT/docs/architecture/production_root_dirichlet_wiring_v1.md"

TEST_STAGED="$STAGED/tests/unit/mcts/test_production_root_dirichlet_wiring.py"
CONFIG_STAGED="$STAGED/configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"
DOC_STAGED="$STAGED/docs/architecture/production_root_dirichlet_wiring_v1.md"

# ============================================================================
# 1. Preflight（前置检查）
# ============================================================================

for REQUIRED in \
  "$WORKPLAN" \
  "$BUILD_WORKPLAN" \
  "$GPU_SEARCH" \
  "$CYCLE" \
  "$ROOT_DIRICHLET" \
  "$EXPLORE_V1"
do
  if [ ! -s "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" >> "$REPORT/preflight_errors.txt"
fi

# ============================================================================
# 2. 新增 unit test（单元测试）
# ============================================================================

cat > "$TEST_STAGED" <<'PY_TEST'
"""Production Root Dirichlet wiring contract tests."""

from __future__ import annotations

import numpy as np
import pytest

from foldbindrl.mcts.exploration import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)
from foldbindrl.mcts.production_workplan import ProductionSearchConfig


def test_production_search_config_accepts_root_dirichlet() -> None:
    config = ProductionSearchConfig(
        simulations_per_root=256,
        maximum_branching=16,
        c_puct=2.5,
        inference_batch_size=32,
        maximum_pending_terminal_requests_per_root=12,
        root_dirichlet_enabled=True,
        root_dirichlet_alpha=0.3,
        root_dirichlet_epsilon=0.25,
        root_dirichlet_seed=20260812,
        physical_gpu_id=3,
    )
    config.validate()
    assert config.root_dirichlet_enabled is True
    assert config.root_dirichlet_alpha == pytest.approx(0.3)
    assert config.root_dirichlet_epsilon == pytest.approx(0.25)
    assert config.root_dirichlet_seed == 20260812


def test_root_noise_respects_effective_mask() -> None:
    prior = np.array(
        [[0.9, 0.1, 0.0], [0.0, 0.0, 0.0]],
        dtype=float,
    )
    effective_mask = np.array(
        [[True, True, True], [False, True, False]],
        dtype=bool,
    )
    mixed = mix_root_prior_with_dirichlet(
        prior,
        effective_mask,
        config=RootDirichletConfig(
            alpha=0.3,
            epsilon=0.25,
            seed=20260812,
        ),
    )
    assert mixed.sum() == pytest.approx(1.0)
    assert mixed[0, 2] > 0.0
    assert mixed[1, 1] > 0.0
    assert mixed[1, 0] == 0.0
    assert mixed[1, 2] == 0.0


def test_disabled_config_remains_valid() -> None:
    config = ProductionSearchConfig()
    config.validate()
    assert config.root_dirichlet_enabled is False
PY_TEST

# ============================================================================
# 3. 架构文档
# ============================================================================

cat > "$DOC_STAGED" <<'MD_DOC'
# Production Root Dirichlet Wiring v1

## Motivation

Generation 3 Explore01 已确认：

- 98 cumulative replay records；
- 81 unique policy-target fingerprints；
- 79/98 policy targets 只有 2 个 non-zero root actions；
- 19/98 只有 1 个 non-zero root action；
- 10496 total simulations；
- 105 neural-forward leaf backups；
- 10391 inherited-terminal fallback backups；
- Stage 04 为 `SHALLOW_TREE_SATURATED_SIMULATION_BUDGET`。

因此当前需要改变 Exploration Strategy（探索策略），而不是降低 Training / Promotion Gate。

## Production data flow

    policy_probability [L,20]
            +
    Effective Action Mask
      = state_action_mask
        AND packing_action_mask
            |
            v
    Root Dirichlet Noise
            |
            v
    PackingPUCTTree.expand(root)
            |
            v
    PUCT Search

Noise 只作用于 root。

## Deterministic per-root seed

配置保存一个 base seed。
实际 root seed 由 `base_seed + root_id` 通过 SHA256 稳定派生。

## Frozen invariants

本阶段不改变：

- Terminal Reward；
- ESMFold / Boltz2 evaluator；
- Exactly-once Native Backup；
- Policy / Value Loss；
- Promotion Threshold；
- Active Checkpoint；
- AF3 external-validation boundary。

## Next stage

Stage 117D2 接入 Cross-generation Portfolio Exclusion。
生产排除身份必须采用稳定的 `context_id + sequence` complex-evaluation identity，
不能直接使用跨 generation 会变化的 `candidate_id`。
MD_DOC

# ============================================================================
# 4. 从 Explore01 克隆 Root-Noise Canary Config（试运行配置）
# ============================================================================

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$EXPLORE_V1" "$CONFIG_STAGED" <<'PY_CONFIG' \
    > "$REPORT/config_build.log" \
    2> "$REPORT/config_build_error.log"
from __future__ import annotations

import json
import sys
from pathlib import Path

source = Path(sys.argv[1])
target = Path(sys.argv[2])
config = json.loads(source.read_text(encoding="utf-8"))

if config.get("contract") != "production-learning-cycle-config-v1":
    raise RuntimeError("unexpected learning-cycle config contract")

search = config.get("search")
if not isinstance(search, dict):
    raise RuntimeError("search configuration is absent")

search.update(
    {
        "root_dirichlet_enabled": True,
        "root_dirichlet_alpha": 0.3,
        "root_dirichlet_epsilon": 0.25,
        "root_dirichlet_seed": 20260812,
    }
)

target.write_text(
    json.dumps(config, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
print("CONFIG_BUILD=PASS")
PY_CONFIG

  CONFIG_RC=$?
  if [ "$CONFIG_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

# ============================================================================
# 5. Exact source patch（精确源码补丁）
# ============================================================================

PATCHER="$REPORT/patch_stage117d1.py"

cat > "$PATCHER" <<'PY_PATCH'
from __future__ import annotations

import shutil
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()


def patch_once(relative: str, old: str, new: str, marker: str) -> str:
    path = project / relative
    text = path.read_text(encoding="utf-8")

    if marker in text:
        return "ALREADY_PATCHED"

    count = text.count(old)
    if count != 1:
        raise RuntimeError(
            f"{relative}: expected exactly one source pattern, found {count}"
        )

    backup_path = backup / relative
    backup_path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, backup_path)

    path.write_text(
        text.replace(old, new, 1),
        encoding="utf-8",
        newline="\n",
    )
    return "PATCHED"


results = {}

# A. ProductionSearchConfig：让 exploration 参数进入 content-addressed workplan。
relative = "src/foldbindrl/mcts/production_workplan.py"
old = """    maximum_pending_terminal_requests_per_root: int = 8
    physical_gpu_id: int = 3
"""
new = """    maximum_pending_terminal_requests_per_root: int = 8

    # Root Dirichlet Noise belongs to immutable production search config.
    root_dirichlet_enabled: bool = False
    root_dirichlet_alpha: float = 0.3
    root_dirichlet_epsilon: float = 0.25
    root_dirichlet_seed: int = 20260812

    physical_gpu_id: int = 3
"""
results["production_workplan_fields"] = patch_once(
    relative, old, new, "root_dirichlet_enabled: bool"
)

old = """        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0 or self.physical_gpu_id < 0:
            raise ProductionMCTSWorkplanError("production search scalar or GPU identity is invalid")
"""
new = """        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0 or self.physical_gpu_id < 0:
            raise ProductionMCTSWorkplanError("production search scalar or GPU identity is invalid")
        if not isinstance(self.root_dirichlet_enabled, bool):
            raise ProductionMCTSWorkplanError("root Dirichlet enabled flag must be bool")
        if not math.isfinite(self.root_dirichlet_alpha) or self.root_dirichlet_alpha <= 0.0:
            raise ProductionMCTSWorkplanError("root Dirichlet alpha must be finite and positive")
        if not math.isfinite(self.root_dirichlet_epsilon) \\
                or not 0.0 <= self.root_dirichlet_epsilon <= 1.0:
            raise ProductionMCTSWorkplanError("root Dirichlet epsilon must be within [0,1]")
        if self.root_dirichlet_enabled and self.root_dirichlet_epsilon <= 0.0:
            raise ProductionMCTSWorkplanError("enabled root Dirichlet noise requires epsilon > 0")
        if isinstance(self.root_dirichlet_seed, bool) \\
                or not isinstance(self.root_dirichlet_seed, int) \\
                or self.root_dirichlet_seed < 0:
            raise ProductionMCTSWorkplanError("root Dirichlet seed must be a non-negative int")
"""
results["production_workplan_validation"] = patch_once(
    relative,
    old,
    new,
    "root Dirichlet alpha must be finite and positive",
)

# B. build_production_mcts_workplan.py：CLI -> ProductionSearchConfig。
relative = "scripts/data/build_production_mcts_workplan.py"
old = """    parser.add_argument("--c-puct", type=float, default=1.5)
    parser.add_argument("--inference-batch-size", type=int, default=32)
"""
new = """    parser.add_argument("--c-puct", type=float, default=1.5)
    parser.add_argument(
        "--root-dirichlet-enabled",
        choices=("true", "false"),
        default="false",
    )
    parser.add_argument("--root-dirichlet-alpha", type=float, default=0.3)
    parser.add_argument("--root-dirichlet-epsilon", type=float, default=0.25)
    parser.add_argument("--root-dirichlet-seed", type=int, default=20260812)
    parser.add_argument("--inference-batch-size", type=int, default=32)
"""
results["build_workplan_parser"] = patch_once(
    relative, old, new, '"--root-dirichlet-enabled"'
)

old = """            c_puct=args.c_puct,
            inference_batch_size=args.inference_batch_size,
"""
new = """            c_puct=args.c_puct,
            root_dirichlet_enabled=(args.root_dirichlet_enabled == "true"),
            root_dirichlet_alpha=args.root_dirichlet_alpha,
            root_dirichlet_epsilon=args.root_dirichlet_epsilon,
            root_dirichlet_seed=args.root_dirichlet_seed,
            inference_batch_size=args.inference_batch_size,
"""
results["build_workplan_config"] = patch_once(
    relative, old, new, "root_dirichlet_enabled=(args.root_dirichlet_enabled"
)

# C. GPU production search：只在 root expand 前混合 noise。
relative = "scripts/run/run_gpu3_packing_puct_search.py"
old = """from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT, DynamicPackingSampleEncoder,
    PackingPUCTError, PackingPUCTTree,
)
"""
new = """from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT, DynamicPackingSampleEncoder,
    PackingPUCTError, PackingPUCTTree,
)
from foldbindrl.mcts.exploration import (
    RootDirichletConfig,
    mix_root_prior_with_dirichlet,
)
"""
results["gpu_search_import"] = patch_once(
    relative, old, new, "mix_root_prior_with_dirichlet"
)

old = """def main(argv=None) -> int:
"""
new = """def _stable_root_dirichlet_seed(base_seed: int, root_id: str) -> int:
    \"\"\"Derive a deterministic per-root exploration seed.\"\"\"
    payload = f"foldbindrl-root-dirichlet-v1:{int(base_seed)}:{root_id}".encode("utf-8")
    return int.from_bytes(hashlib.sha256(payload).digest()[:8], "big", signed=False)


def _effective_action_mask(sample):
    \"\"\"Return state_action_mask AND packing_action_mask.\"\"\"
    mask = sample.base.encoded.state_action_mask & sample.packing_action_mask
    if hasattr(mask, "detach"):
        mask = mask.detach().cpu().numpy()
    return mask


def main(argv=None) -> int:
"""
results["gpu_search_helpers"] = patch_once(
    relative, old, new, "def _stable_root_dirichlet_seed"
)

old = """        simulations = int(config["simulations_per_root"])
        for _ in range(simulations):
"""
new = """        simulations = int(config["simulations_per_root"])
        root_dirichlet_enabled = bool(config.get("root_dirichlet_enabled", False))
        root_dirichlet_applied_count = 0
        for _ in range(simulations):
"""
results["gpu_search_runtime_config"] = patch_once(
    relative, old, new, "root_dirichlet_applied_count = 0"
)

old = """                for (tree, leaf, path, _), policy, value in zip(group, probabilities, values, strict=True):
                    leaf.cached_value = float(value)
                    tree.expand(leaf, policy)
                    tree.backup(path, float(value), source="NEURAL_FORWARD")
"""
new = """                for (tree, leaf, path, sample), policy, value in zip(
                    group, probabilities, values, strict=True,
                ):
                    leaf.cached_value = float(value)
                    if root_dirichlet_enabled and leaf is tree.root:
                        root_seed = _stable_root_dirichlet_seed(
                            int(config["root_dirichlet_seed"]),
                            str(tree.task["root_id"]),
                        )
                        policy = mix_root_prior_with_dirichlet(
                            policy,
                            _effective_action_mask(sample),
                            config=RootDirichletConfig(
                                alpha=float(config["root_dirichlet_alpha"]),
                                epsilon=float(config["root_dirichlet_epsilon"]),
                                seed=root_seed,
                            ),
                        )
                        root_dirichlet_applied_count += 1
                    tree.expand(leaf, policy)
                    tree.backup(path, float(value), source="NEURAL_FORWARD")
"""
results["gpu_search_root_wiring"] = patch_once(
    relative,
    old,
    new,
    "root_dirichlet_applied_count += 1",
)

old = """            "provisional_policy_target_count": len(results),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests),
"""
new = """            "provisional_policy_target_count": len(results),
            "root_dirichlet_execution_status": (
                "ENABLED" if root_dirichlet_enabled else "DISABLED"
            ),
            "root_dirichlet_applied_count": root_dirichlet_applied_count,
            "root_dirichlet_alpha": (
                float(config["root_dirichlet_alpha"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_epsilon": (
                float(config["root_dirichlet_epsilon"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_seed": (
                int(config["root_dirichlet_seed"]) if root_dirichlet_enabled else None
            ),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests),
"""
results["gpu_search_stdout_metadata"] = patch_once(
    relative,
    old,
    new,
    '"root_dirichlet_execution_status"',
)

old = """            "provisional_policy_target_count": len(results),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests), "results": results,
"""
new = """            "provisional_policy_target_count": len(results),
            "root_dirichlet_wiring_status": "ROOT_ONLY_EFFECTIVE_MASK_V1",
            "root_dirichlet_enabled": root_dirichlet_enabled,
            "root_dirichlet_applied_count": root_dirichlet_applied_count,
            "root_dirichlet_alpha": (
                float(config["root_dirichlet_alpha"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_epsilon": (
                float(config["root_dirichlet_epsilon"]) if root_dirichlet_enabled else None
            ),
            "root_dirichlet_seed": (
                int(config["root_dirichlet_seed"]) if root_dirichlet_enabled else None
            ),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests), "results": results,
"""
results["gpu_search_artifact_metadata"] = patch_once(
    relative,
    old,
    new,
    '"root_dirichlet_wiring_status"',
)

# D. Learning cycle：把 config 中 exploration 参数显式送入 Stage 02 workplan。
relative = "scripts/run/run_production_learning_cycle.py"
old = """            "--maximum-branching", common["maximum_branching"], "--c-puct", common["c_puct"],
            "--inference-batch-size", common["inference_batch_size"],
"""
new = """            "--maximum-branching", common["maximum_branching"], "--c-puct", common["c_puct"],
            "--root-dirichlet-enabled",
            "true" if common.get("root_dirichlet_enabled", False) else "false",
            "--root-dirichlet-alpha", common.get("root_dirichlet_alpha", 0.3),
            "--root-dirichlet-epsilon", common.get("root_dirichlet_epsilon", 0.25),
            "--root-dirichlet-seed", common.get("root_dirichlet_seed", 20260812),
            "--inference-batch-size", common["inference_batch_size"],
"""
results["learning_cycle_workplan_wiring"] = patch_once(
    relative,
    old,
    new,
    '"--root-dirichlet-seed", common.get',
)

for key, value in sorted(results.items()):
    print(f"{key}={value}")
PY_PATCH

if [ "$STATUS" = PASS ]; then
  "$PYTHON" "$PATCHER" "$PROJECT" "$BACKUP" \
    > "$REPORT/patch.log" \
    2> "$REPORT/patch_error.log"
  PATCH_RC=$?
  if [ "$PATCH_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

# ============================================================================
# 6. 安装新增文件（冲突不覆盖）
# ============================================================================

install_if_safe() {
  local STAGED_FILE="$1"
  local TARGET_FILE="$2"

  mkdir -p "$(dirname "$TARGET_FILE")"

  if [ ! -e "$TARGET_FILE" ]; then
    cp "$STAGED_FILE" "$TARGET_FILE"
    return $?
  fi

  if cmp -s "$STAGED_FILE" "$TARGET_FILE"; then
    return 0
  fi

  echo "CONFLICT=$TARGET_FILE" >> "$REPORT/install_conflicts.txt"
  return 1
}

if [ "$STATUS" = PASS ]; then
  install_if_safe "$TEST_STAGED" "$TEST_TARGET" || STATUS=FAIL
  install_if_safe "$CONFIG_STAGED" "$CONFIG_TARGET" || STATUS=FAIL
  install_if_safe "$DOC_STAGED" "$DOC_TARGET" || STATUS=FAIL
fi

# ============================================================================
# 7. Syntax check（语法检查）
# ============================================================================

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - \
    "$WORKPLAN" \
    "$BUILD_WORKPLAN" \
    "$GPU_SEARCH" \
    "$CYCLE" \
    "$TEST_TARGET" <<'PY_SYNTAX' \
    > "$REPORT/syntax.log" \
    2> "$REPORT/syntax_error.log"
from __future__ import annotations
import sys
from pathlib import Path

for raw in sys.argv[1:]:
    path = Path(raw)
    compile(path.read_text(encoding="utf-8"), str(path), "exec")
    print(f"OK {path}")
PY_SYNTAX
  SYNTAX_RC=$?
  if [ "$SYNTAX_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

# ============================================================================
# 8. Import + config contract verification
# ============================================================================

if [ "$STATUS" = PASS ]; then
  (
    cd /tmp 2>/dev/null || true
    env -u PYTHONPATH PYTHONDONTWRITEBYTECODE=1 \
      "$PYTHON" - "$CONFIG_TARGET" <<'PY_IMPORT'
from __future__ import annotations
import json
import sys
from pathlib import Path
from foldbindrl.mcts.production_workplan import ProductionSearchConfig

config_path = Path(sys.argv[1]).resolve()
config = json.loads(config_path.read_text(encoding="utf-8"))
search = config["search"]

contract = ProductionSearchConfig(
    simulations_per_root=int(search["simulations_per_root"]),
    maximum_branching=int(search["maximum_branching"]),
    c_puct=float(search["c_puct"]),
    inference_batch_size=int(search["inference_batch_size"]),
    maximum_pending_terminal_requests_per_root=int(
        search["maximum_pending_terminal_requests_per_root"]
    ),
    root_dirichlet_enabled=bool(search["root_dirichlet_enabled"]),
    root_dirichlet_alpha=float(search["root_dirichlet_alpha"]),
    root_dirichlet_epsilon=float(search["root_dirichlet_epsilon"]),
    root_dirichlet_seed=int(search["root_dirichlet_seed"]),
    physical_gpu_id=int(config["physical_gpu_id"]),
)
contract.validate()
print(json.dumps({
    "status": "PASS",
    "root_dirichlet_enabled": contract.root_dirichlet_enabled,
    "root_dirichlet_alpha": contract.root_dirichlet_alpha,
    "root_dirichlet_epsilon": contract.root_dirichlet_epsilon,
    "root_dirichlet_seed": contract.root_dirichlet_seed,
}, indent=2, sort_keys=True))
PY_IMPORT
  ) > "$REPORT/import_verification.json" \
    2> "$REPORT/import_verification_error.log"
  IMPORT_RC=$?
  if [ "$IMPORT_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

# ============================================================================
# 9. Static wiring verification（静态接线验证）
# ============================================================================

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$WORKPLAN" "$BUILD_WORKPLAN" "$GPU_SEARCH" "$CYCLE" <<'PY_STATIC' \
    > "$REPORT/static_wiring.json" \
    2> "$REPORT/static_wiring_error.log"
from __future__ import annotations
import json
import sys
from pathlib import Path

workplan = Path(sys.argv[1]).read_text(encoding="utf-8")
builder = Path(sys.argv[2]).read_text(encoding="utf-8")
search = Path(sys.argv[3]).read_text(encoding="utf-8")
cycle = Path(sys.argv[4]).read_text(encoding="utf-8")

checks = {
    "workplan_fields": all(token in workplan for token in (
        "root_dirichlet_enabled",
        "root_dirichlet_alpha",
        "root_dirichlet_epsilon",
        "root_dirichlet_seed",
    )),
    "builder_cli": all(token in builder for token in (
        "--root-dirichlet-enabled",
        "--root-dirichlet-alpha",
        "--root-dirichlet-epsilon",
        "--root-dirichlet-seed",
    )),
    "root_only": "leaf is tree.root" in search,
    "effective_mask": (
        "state_action_mask" in search and "packing_action_mask" in search
    ),
    "noise_call": "mix_root_prior_with_dirichlet" in search,
    "cycle_wiring": (
        "--root-dirichlet-enabled" in cycle and
        "--root-dirichlet-seed" in cycle
    ),
}

ok = all(checks.values())
print(json.dumps({"status": "PASS" if ok else "FAIL", "checks": checks}, indent=2))
raise SystemExit(0 if ok else 1)
PY_STATIC
  STATIC_RC=$?
  if [ "$STATIC_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

# ============================================================================
# 10. Targeted unit tests
# ============================================================================

if [ "$STATUS" = PASS ]; then
  (
    cd "$PROJECT" 2>/dev/null || true
    env -u PYTHONPATH PYTHONDONTWRITEBYTECODE=1 \
      "$PYTHON" -m pytest \
      "$PROJECT/tests/unit/mcts/exploration" \
      "$PROJECT/tests/unit/mcts/test_production_workplan.py" \
      "$PROJECT/tests/unit/mcts/test_production_root_dirichlet_wiring.py" \
      -q -p no:cacheprovider
  ) > "$REPORT/pytest.log" \
    2> "$REPORT/pytest_error.log"
  TEST_RC=$?
  if [ "$TEST_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

# ============================================================================
# 11. Failure rollback（失败回滚）
#
# 如果 production source 已经完成 patch，但后续 syntax/import/static/test
# 任一步失败，则恢复本次运行前备份，避免留下半接线状态。
# 新增的 canary config / test / doc 不影响 production execution，可保留审计。
# ============================================================================

ROLLBACK_APPLIED=false

if [ "$STATUS" != PASS ] && [ "$PATCH_RC" -eq 0 ]; then
  for RELATIVE in \
    "src/foldbindrl/mcts/production_workplan.py" \
    "scripts/data/build_production_mcts_workplan.py" \
    "scripts/run/run_gpu3_packing_puct_search.py" \
    "scripts/run/run_production_learning_cycle.py"
  do
    if [ -s "$BACKUP/$RELATIVE" ]; then
      cp "$BACKUP/$RELATIVE" "$PROJECT/$RELATIVE"
    fi
  done

  ROLLBACK_APPLIED=true
fi

# ============================================================================
# 12. Quiet summary（精简摘要）
# ============================================================================

TEST_SUMMARY=$(tail -n 1 "$REPORT/pytest.log" 2>/dev/null)

if [ "$STATUS" = PASS ]; then
  ROOT_DIRICHLET_PRODUCTION_WIRING_READY=true
else
  ROOT_DIRICHLET_PRODUCTION_WIRING_READY=false
fi

{
  echo "STAGE_117D1_STATUS=$STATUS"
  echo "ROOT_DIRICHLET_PRODUCTION_WIRING_READY=$ROOT_DIRICHLET_PRODUCTION_WIRING_READY"
  echo "ROOT_NOISE_SCOPE=MCTS_ROOT_ONLY"
  echo "ROOT_NOISE_SUPPORT=EFFECTIVE_ACTION_MASK"
  echo "PER_ROOT_DETERMINISTIC_SEED=true"
  echo "EXPLORE02_STARTED=false"
  echo "CROSS_GENERATION_PORTFOLIO_EXCLUSION_ACTIVE=false"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "ROLLBACK_APPLIED=$ROLLBACK_APPLIED"
  echo "PATCH_RC=$PATCH_RC"
  echo "CONFIG_RC=$CONFIG_RC"
  echo "SYNTAX_RC=$SYNTAX_RC"
  echo "IMPORT_RC=$IMPORT_RC"
  echo "STATIC_RC=$STATIC_RC"
  echo "TEST_RC=$TEST_RC"
  echo "TEST_SUMMARY=$TEST_SUMMARY"
  echo "CANARY_CONFIG=$CONFIG_TARGET"
  echo "BACKUP=$BACKUP"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then
  true
else
  false
fi
