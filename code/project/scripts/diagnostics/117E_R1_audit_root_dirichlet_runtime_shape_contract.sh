#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R1
# Root Dirichlet Runtime Shape Contract Audit
#
# 目的：
# Explore02 在 Stage 03 失败：
#
#   prior and legal_mask must have the same shape
#
# 这说明 Root Dirichlet Noise（根节点狄利克雷噪声）
# 接线位置正确触发了，但 production policy prior（生产策略先验）
# 与 Effective Action Mask（有效动作掩码）的运行时 shape contract（形状契约）
# 还没有对齐。
#
# 本脚本只读，不修改任何源码和 artifact。
#
# 它提取：
# 1. run_gpu3_packing_puct_search.py 中 policy inference -> tree.expand 路径；
# 2. PackingPUCTTree.expand 的真实概率索引方式；
# 3. packing-aware policy/value model 的 forward 输出 shape；
# 4. state_action_mask / packing_action_mask 的 shape 生成逻辑；
# 5. Explore02 Stage 03 stderr/stdout/state；
# 6. 所有 reshape / flatten / squeeze / softmax / masked_select 相关代码。
#
# 输出：
# /tmp/a_x/foldbindrl_stage117e_r1_shape_contract_<timestamp>/
#
# 安全：
# - READ ONLY（只读）
# - 不运行 GPU
# - 不修改 checkpoint / reward / promotion gate
# - 不使用顶层 set -e
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE_ROOT="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r1_shape_contract_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

FILES=(
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
  "$PROJECT/src/foldbindrl/model/active_policy_value_provider.py"
  "$PROJECT/src/foldbindrl/model/packing_policy_features.py"
  "$PROJECT/src/foldbindrl/context/scaffold_pose_context_reader.py"
)

for P in "${FILES[@]}"; do
  if [ ! -s "$P" ]; then
    STATUS=FAIL
    echo "MISSING=$P" >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" >> "$REPORT/preflight_errors.txt"
fi

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$CYCLE_ROOT" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import ast
import json
import re
import sys
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
cycle_root = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

sources = {
    "gpu_search":
        project / "scripts/run/run_gpu3_packing_puct_search.py",
    "packing_puct":
        project / "src/foldbindrl/mcts/packing_puct_executor.py",
    "policy_value":
        project / "src/foldbindrl/model/packing_aware_policy_value.py",
    "active_provider":
        project / "src/foldbindrl/model/active_policy_value_provider.py",
    "packing_features":
        project / "src/foldbindrl/model/packing_policy_features.py",
    "context_reader":
        project / "src/foldbindrl/context/scaffold_pose_context_reader.py",
}

tokens = [
    "probabilities",
    "policy",
    "policy_logits",
    "softmax",
    "reshape",
    "view(",
    "flatten",
    "squeeze",
    "unsqueeze",
    "masked_fill",
    "masked_select",
    "effective_action_mask",
    "state_action_mask",
    "packing_action_mask",
    "legal_action_mask",
    "tree.expand",
    "mix_root_prior_with_dirichlet",
    "forward(",
]


def read(path: Path) -> list[str]:
    return path.read_text(
        encoding="utf-8",
        errors="replace",
    ).splitlines()


def extract_functions(path: Path) -> list[dict[str, Any]]:
    source = path.read_text(
        encoding="utf-8",
        errors="replace",
    )

    tree = ast.parse(
        source,
        filename=str(path),
    )

    rows = []

    for node in ast.walk(tree):
        if isinstance(
            node,
            (
                ast.FunctionDef,
                ast.AsyncFunctionDef,
            ),
        ):
            if node.name in {
                "main",
                "expand",
                "forward",
                "predict",
                "infer",
                "_effective_action_mask",
            }:
                rows.append(
                    {
                        "name": node.name,
                        "line_start": node.lineno,
                        "line_end": getattr(
                            node,
                            "end_lineno",
                            node.lineno,
                        ),
                        "args": [
                            arg.arg
                            for arg in node.args.args
                        ],
                        "kwonlyargs": [
                            arg.arg
                            for arg in node.args.kwonlyargs
                        ],
                    }
                )

    return sorted(
        rows,
        key=lambda row: (
            row["line_start"],
            row["name"],
        ),
    )


hits = {}

for name, path in sources.items():
    lines = read(path)
    file_hits = []

    for lineno, line in enumerate(lines, 1):
        lower = line.lower()

        matched = [
            token
            for token in tokens
            if token.lower() in lower
        ]

        if matched:
            file_hits.append(
                {
                    "line": lineno,
                    "text": line,
                    "matched": matched,
                }
            )

    hits[name] = file_hits


failure_files = {}

for filename in (
    "03_gpu3_mcts_search.stderr",
    "03_gpu3_mcts_search.json",
    "state.json",
    "02_mcts_workplan.json",
):
    path = cycle_root / filename

    if path.is_file():
        failure_files[filename] = path.read_text(
            encoding="utf-8",
            errors="replace",
        )[-20000:]


document = {
    "status": "PASS",
    "sources": {
        name: str(path.relative_to(project))
        for name, path in sources.items()
    },
    "function_inventory": {
        name: extract_functions(path)
        for name, path in sources.items()
    },
    "shape_related_hits": hits,
    "failed_cycle_files": failure_files,
}

(report / "shape_contract.json").write_text(
    json.dumps(
        document,
        ensure_ascii=False,
        indent=2,
    ),
    encoding="utf-8",
)


with (
    report / "shape_contract.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== EXPLORE02 FAILURE ===\n"
    )

    for name, text in failure_files.items():
        handle.write(
            f"\n--- {name} ---\n"
        )
        handle.write(text)
        handle.write("\n")

    for name in (
        "gpu_search",
        "packing_puct",
        "policy_value",
        "active_provider",
        "packing_features",
        "context_reader",
    ):
        handle.write(
            f"\n=== {name.upper()} SHAPE HITS ===\n"
        )

        for row in hits[name]:
            handle.write(
                f"{row['line']:5d}: {row['text']}\n"
            )

    handle.write(
        "\n=== FUNCTION INVENTORY ===\n"
    )

    handle.write(
        json.dumps(
            document["function_inventory"],
            ensure_ascii=False,
            indent=2,
        )
    )
    handle.write("\n")


print(
    json.dumps(
        {
            "status": "PASS",
            "gpu_search_hit_count":
                len(hits["gpu_search"]),
            "packing_puct_hit_count":
                len(hits["packing_puct"]),
            "policy_value_hit_count":
                len(hits["policy_value"]),
            "failure_file_count":
                len(failure_files),
            "shape_contract":
                str(
                    report
                    / "shape_contract.txt"
                ),
        },
        ensure_ascii=False,
        indent=2,
    )
)
PY

  AUDIT_RC=$?

  if [ "$AUDIT_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

{
  echo "STAGE_117E_R1_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  echo "FAILED_STAGE=03_gpu3_mcts_search"
  echo "FAILURE_CLASS=ROOT_DIRICHLET_RUNTIME_SHAPE_CONTRACT"
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "SHAPE_CONTRACT=$REPORT/shape_contract.txt"
  echo "SHAPE_CONTRACT_JSON=$REPORT/shape_contract.json"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
