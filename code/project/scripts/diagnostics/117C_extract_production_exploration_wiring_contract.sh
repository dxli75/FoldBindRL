#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117C
# Production Exploration Wiring Contract Extraction
#
# 中文说明
# --------
# Stage 117B 已经定位了 Production Exploration Integration Points
# （正式探索接线点），但还不能安全修改生产 MCTS，因为我们仍需要知道：
#
# 1. PackingPUCTTree 的真实 constructor / expand / select 接口；
# 2. root prior 在哪里真正进入 child.prior；
# 3. legal_action_mask 如何进入 packing-aware action mask；
# 4. terminal candidate portfolio 的 candidate identity 如何定义；
# 5. build_production_mcts_workplan.py 的 config contract；
# 6. run_production_learning_cycle.py 如何把 config 传到 Stage 02/03/04；
# 7. Explore01 当前 config 的真实字段；
# 8. 当前 cycle state 中 Stage 02/03/04/16 的 artifact 路径。
#
# 本阶段只做 Read-only Contract Extraction（只读接口契约提取）。
# 不修改生产源码，不运行 GPU，不改 reward、training 或 promotion gate。
#
# 输出：
# /tmp/a_x/foldbindrl_stage117c_wiring_contract_TIMESTAMP/
# ├── SUMMARY.txt
# ├── wiring_contract.json
# ├── wiring_contract.txt
# └── source_snapshots/
#
# 安全原则
# --------
# - 不使用顶层 set -e；
# - 不调用 exit 关闭用户 shell；
# - 不修改 src / configs / checkpoints；
# - 不启动 ESMFold / Boltz2 / PyRosetta；
# - 完整输出写入 /tmp/a_x。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore01

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117c_wiring_contract_${STAMP}

mkdir -p \
  "$REPORT" \
  "$REPORT/source_snapshots"

STATUS=PASS
EXTRACT_RC=-1

echo "PROJECT=$PROJECT"
echo "TARGET_ID=$TARGET_ID"
echo "CYCLE_ID=$CYCLE_ID"
echo "REPORT=$REPORT"


# ============================================================================
# 1. 前置检查
# ============================================================================

for REQUIRED in \
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py" \
  "$PROJECT/src/foldbindrl/mcts/terminal_candidate_portfolio.py" \
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py" \
  "$PROJECT/scripts/data/build_production_mcts_workplan.py" \
  "$PROJECT/scripts/data/build_mcts_terminal_candidate_portfolio.py" \
  "$PROJECT/scripts/run/run_production_learning_cycle.py" \
  "$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v1.json" \
  "$PROJECT/src/foldbindrl/mcts/exploration/root_dirichlet.py" \
  "$PROJECT/src/foldbindrl/mcts/exploration/portfolio_exclusion.py"
do
  if [ ! -s "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" \
      >> "$REPORT/preflight_errors.txt"
  fi
done


# ============================================================================
# 2. 精确提取 Production Wiring Contract
# ============================================================================

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$REPORT" \
  "$TARGET_ID" \
  "$CYCLE_ID" <<'PY' \
  > "$REPORT/extract_stdout.log" \
  2> "$REPORT/extract_stderr.log"

from __future__ import annotations

import ast
import json
import sys
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
report = Path(sys.argv[2]).resolve()
target_id = sys.argv[3]
cycle_id = sys.argv[4]

snapshot_root = report / "source_snapshots"

FILES = {
    "packing_puct_executor":
        project / "src/foldbindrl/mcts/packing_puct_executor.py",

    "terminal_candidate_portfolio":
        project / "src/foldbindrl/mcts/terminal_candidate_portfolio.py",

    "run_gpu3_search":
        project / "scripts/run/run_gpu3_packing_puct_search.py",

    "build_workplan":
        project / "scripts/data/build_production_mcts_workplan.py",

    "build_portfolio":
        project / "scripts/data/build_mcts_terminal_candidate_portfolio.py",

    "learning_cycle":
        project / "scripts/run/run_production_learning_cycle.py",

    "training_replay":
        project / "src/foldbindrl/training/mcts_rl_replay.py",

    "native_backup":
        project / "src/foldbindrl/mcts/native_terminal_backup.py",
}

CONFIG = (
    project
    / "configs"
    / "learning_cycles"
    / "pdl1_generic_v1_explore_v1.json"
)

STATE = (
    project
    / "runs"
    / "learning_cycles"
    / target_id
    / cycle_id
    / "state.json"
)


def read_lines(path: Path) -> list[str]:
    return path.read_text(
        encoding="utf-8",
        errors="replace",
    ).splitlines()


def line_window(
    lines: list[str],
    start: int,
    end: int,
) -> list[dict[str, Any]]:
    start = max(1, start)
    end = min(len(lines), end)

    return [
        {
            "line": lineno,
            "text": lines[lineno - 1],
        }
        for lineno in range(start, end + 1)
    ]


def ast_inventory(path: Path) -> dict[str, Any]:
    source = path.read_text(
        encoding="utf-8",
        errors="replace",
    )

    tree = ast.parse(
        source,
        filename=str(path),
    )

    classes = []
    functions = []

    for node in tree.body:
        if isinstance(
            node,
            (ast.FunctionDef, ast.AsyncFunctionDef),
        ):
            functions.append(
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

        elif isinstance(node, ast.ClassDef):
            methods = []

            for child in node.body:
                if isinstance(
                    child,
                    (
                        ast.FunctionDef,
                        ast.AsyncFunctionDef,
                    ),
                ):
                    methods.append(
                        {
                            "name": child.name,
                            "line_start": child.lineno,
                            "line_end": getattr(
                                child,
                                "end_lineno",
                                child.lineno,
                            ),
                            "args": [
                                arg.arg
                                for arg in child.args.args
                            ],
                            "kwonlyargs": [
                                arg.arg
                                for arg in child.args.kwonlyargs
                            ],
                        }
                    )

            classes.append(
                {
                    "name": node.name,
                    "line_start": node.lineno,
                    "line_end": getattr(
                        node,
                        "end_lineno",
                        node.lineno,
                    ),
                    "methods": methods,
                }
            )

    return {
        "functions": functions,
        "classes": classes,
    }


def find_lines(
    path: Path,
    needles: list[str],
) -> list[dict[str, Any]]:
    rows = []
    lines = read_lines(path)

    for lineno, text in enumerate(lines, 1):
        lower = text.lower()

        matched = [
            needle
            for needle in needles
            if needle.lower() in lower
        ]

        if matched:
            rows.append(
                {
                    "line": lineno,
                    "text": text,
                    "matched": matched,
                }
            )

    return rows


def snapshot(
    path: Path,
    name: str,
) -> None:
    target = snapshot_root / name

    lines = read_lines(path)

    with target.open(
        "w",
        encoding="utf-8",
    ) as handle:
        for lineno, text in enumerate(lines, 1):
            handle.write(
                f"{lineno:5d}: {text}\n"
            )


# ---------------------------------------------------------------------------
# A. AST inventory
# ---------------------------------------------------------------------------

inventories = {
    name: ast_inventory(path)
    for name, path in FILES.items()
}


# ---------------------------------------------------------------------------
# B. 只保存关键 production 源文件 line-numbered snapshot
# ---------------------------------------------------------------------------

for name in (
    "packing_puct_executor",
    "run_gpu3_search",
    "build_workplan",
    "terminal_candidate_portfolio",
    "build_portfolio",
    "learning_cycle",
):
    snapshot(
        FILES[name],
        f"{name}.txt",
    )


# ---------------------------------------------------------------------------
# C. 精确关键字定位
# ---------------------------------------------------------------------------

SEARCHES = {
    "packing_puct_executor": [
        "class PackingPUCTTree",
        "def __init__",
        "def expand",
        "def select",
        "prior",
        "legal",
        "mask",
        "c_puct",
        "terminal_requests",
        "root_policy_target",
    ],

    "run_gpu3_search": [
        "PackingPUCTTree(",
        "expand(",
        "run_round",
        "workplan",
        "seed",
        "config",
        "maximum_branching",
        "c_puct",
        "terminal_requests",
    ],

    "build_workplan": [
        "ArgumentParser",
        "--c-puct",
        "maximum_branching",
        "maximum_pending_terminal_requests_per_root",
        "maximum_candidates",
        "seed",
        "config",
    ],

    "terminal_candidate_portfolio": [
        "candidate_id",
        "sequence",
        "context_id",
        "root_id",
        "pose_id",
        "dedup",
        "portfolio",
        "fingerprint",
    ],

    "build_portfolio": [
        "candidate_id",
        "maximum_candidates",
        "portfolio",
        "dedup",
        "sequence",
        "root",
        "config",
    ],

    "learning_cycle": [
        "02_mcts_workplan",
        "03_gpu3_mcts_search",
        "04_terminal_portfolio",
        "16_rl_replay",
        "16b_cumulative_rl_replay",
        "17_gpu3_policy_value_training",
        "18_checkpoint_audit_promotion",
        "c_puct",
        "maximum_pending_terminal_requests_per_root",
        "maximum_candidates",
        "seed",
    ],
}

search_hits = {
    name: find_lines(
        FILES[name],
        needles,
    )
    for name, needles in SEARCHES.items()
}


# ---------------------------------------------------------------------------
# D. 配置与 cycle state
# ---------------------------------------------------------------------------

config_obj = json.loads(
    CONFIG.read_text(
        encoding="utf-8",
    )
)

state_obj = None

if STATE.is_file():
    state_obj = json.loads(
        STATE.read_text(
            encoding="utf-8",
        )
    )


def compact_step(
    state: dict[str, Any] | None,
    step_name: str,
) -> Any:
    if not isinstance(state, dict):
        return None

    steps = state.get("steps", {})

    if not isinstance(steps, dict):
        return None

    step = steps.get(step_name)

    if not isinstance(step, dict):
        return step

    keep = {}

    for key, value in step.items():
        if (
            "path" in key.lower()
            or "artifact" in key.lower()
            or "sha" in key.lower()
            or key.lower() in {
                "status",
                "result",
                "return_code",
                "contract",
            }
        ):
            keep[key] = value

    return keep


state_steps = {
    name: compact_step(
        state_obj,
        name,
    )
    for name in (
        "02_mcts_workplan",
        "03_gpu3_mcts_search",
        "04_terminal_portfolio",
        "16_rl_replay",
        "16b_cumulative_rl_replay",
        "17_gpu3_policy_value_training",
    )
}


# ---------------------------------------------------------------------------
# E. 当前 portfolio cache 中的 candidate identity 样例
# ---------------------------------------------------------------------------

portfolio_cache = (
    project
    / "cache"
    / "mcts_terminal_candidate_portfolios"
)

portfolio_examples = []

if portfolio_cache.is_dir():
    portfolio_files = sorted(
        portfolio_cache.glob("*.json"),
        key=lambda p: p.stat().st_mtime,
        reverse=True,
    )

    for path in portfolio_files[:3]:
        try:
            obj = json.loads(
                path.read_text(
                    encoding="utf-8",
                )
            )
        except Exception:
            continue

        rows = (
            obj.get("candidates")
            or obj.get("portfolio")
            or obj.get("records")
            or []
        )

        example_rows = []

        if isinstance(rows, list):
            for row in rows[:3]:
                if isinstance(row, dict):
                    example_rows.append(
                        {
                            key: row.get(key)
                            for key in (
                                "candidate_id",
                                "root_id",
                                "context_id",
                                "pose_id",
                                "sequence",
                                "node_id",
                                "search_id",
                            )
                            if key in row
                        }
                    )

        portfolio_examples.append(
            {
                "artifact": str(
                    path.relative_to(project)
                ),
                "contract": obj.get("contract")
                    if isinstance(obj, dict)
                    else None,
                "top_level_keys": sorted(
                    obj.keys()
                ) if isinstance(obj, dict) else [],
                "candidate_examples": example_rows,
            }
        )


# ---------------------------------------------------------------------------
# F. 生成 machine-readable contract
# ---------------------------------------------------------------------------

document = {
    "status": "PASS",
    "project": str(project),
    "target_id": target_id,
    "cycle_id": cycle_id,
    "production_files": {
        name: str(
            path.relative_to(project)
        )
        for name, path in FILES.items()
    },
    "ast_inventory": inventories,
    "search_hits": search_hits,
    "learning_cycle_config": config_obj,
    "cycle_state_exists": STATE.is_file(),
    "cycle_state_steps": state_steps,
    "terminal_portfolio_examples": portfolio_examples,
    "stage117a_components": {
        "root_dirichlet":
            "src/foldbindrl/mcts/exploration/root_dirichlet.py",
        "portfolio_exclusion":
            "src/foldbindrl/mcts/exploration/portfolio_exclusion.py",
    },
}

(report / "wiring_contract.json").write_text(
    json.dumps(
        document,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    ),
    encoding="utf-8",
)


# ---------------------------------------------------------------------------
# G. 生成适合直接发回 ChatGPT 的精简文本
# ---------------------------------------------------------------------------

with (
    report
    / "wiring_contract.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== PACKING PUCT CLASS / METHODS ===\n"
    )

    for cls in inventories[
        "packing_puct_executor"
    ]["classes"]:

        if cls["name"] == "PackingPUCTTree":
            handle.write(
                json.dumps(
                    cls,
                    ensure_ascii=False,
                    indent=2,
                )
            )
            handle.write("\n")

    handle.write(
        "\n=== RUN GPU3 SEARCH HITS ===\n"
    )

    for row in search_hits[
        "run_gpu3_search"
    ]:
        handle.write(
            f"{row['line']:5d}: {row['text']}\n"
        )

    handle.write(
        "\n=== PACKING PUCT HITS ===\n"
    )

    for row in search_hits[
        "packing_puct_executor"
    ]:
        handle.write(
            f"{row['line']:5d}: {row['text']}\n"
        )

    handle.write(
        "\n=== WORKPLAN HITS ===\n"
    )

    for row in search_hits[
        "build_workplan"
    ]:
        handle.write(
            f"{row['line']:5d}: {row['text']}\n"
        )

    handle.write(
        "\n=== TERMINAL PORTFOLIO HITS ===\n"
    )

    for row in search_hits[
        "terminal_candidate_portfolio"
    ]:
        handle.write(
            f"{row['line']:5d}: {row['text']}\n"
        )

    handle.write(
        "\n=== BUILD PORTFOLIO HITS ===\n"
    )

    for row in search_hits[
        "build_portfolio"
    ]:
        handle.write(
            f"{row['line']:5d}: {row['text']}\n"
        )

    handle.write(
        "\n=== LEARNING CYCLE HITS ===\n"
    )

    for row in search_hits[
        "learning_cycle"
    ]:
        handle.write(
            f"{row['line']:5d}: {row['text']}\n"
        )

    handle.write(
        "\n=== EXPLORE CONFIG ===\n"
    )

    handle.write(
        json.dumps(
            config_obj,
            ensure_ascii=False,
            indent=2,
        )
    )
    handle.write("\n")

    handle.write(
        "\n=== CURRENT CYCLE STATE STEPS ===\n"
    )

    handle.write(
        json.dumps(
            state_steps,
            ensure_ascii=False,
            indent=2,
        )
    )
    handle.write("\n")

    handle.write(
        "\n=== PORTFOLIO IDENTITY EXAMPLES ===\n"
    )

    handle.write(
        json.dumps(
            portfolio_examples,
            ensure_ascii=False,
            indent=2,
        )
    )
    handle.write("\n")


print(
    json.dumps(
        {
            "status": "PASS",
            "packing_puct_class_found": any(
                cls["name"] == "PackingPUCTTree"
                for cls in inventories[
                    "packing_puct_executor"
                ]["classes"]
            ),
            "cycle_state_exists": STATE.is_file(),
            "portfolio_example_artifact_count":
                len(portfolio_examples),
            "wiring_contract_json":
                str(report / "wiring_contract.json"),
            "wiring_contract_txt":
                str(report / "wiring_contract.txt"),
        },
        ensure_ascii=False,
        indent=2,
    )
)
PY

  EXTRACT_RC=$?

  if [ "$EXTRACT_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi


# ============================================================================
# 3. Quiet summary
# ============================================================================

PACKING_FOUND=$(
  "$PYTHON" - "$REPORT/wiring_contract.json" <<'PY' 2>/dev/null
import json
import sys

try:
    data = json.load(open(sys.argv[1]))
except Exception:
    print("UNKNOWN")
    raise SystemExit(0)

found = any(
    cls.get("name") == "PackingPUCTTree"
    for cls in data.get(
        "ast_inventory",
        {},
    ).get(
        "packing_puct_executor",
        {},
    ).get(
        "classes",
        [],
    )
)

print("true" if found else "false")
PY
)

STATE_EXISTS=$(
  "$PYTHON" - "$REPORT/wiring_contract.json" <<'PY' 2>/dev/null
import json
import sys

try:
    data = json.load(open(sys.argv[1]))
except Exception:
    print("UNKNOWN")
    raise SystemExit(0)

print(
    "true"
    if data.get("cycle_state_exists")
    else "false"
)
PY
)

{
  echo "STAGE_117C_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "PACKING_PUCT_TREE_FOUND=$PACKING_FOUND"
  echo "CURRENT_CYCLE_STATE_FOUND=$STATE_EXISTS"
  echo "ROOT_DIRICHLET_COMPONENT_UNCHANGED=true"
  echo "PORTFOLIO_EXCLUSION_COMPONENT_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "EXTRACT_RC=$EXTRACT_RC"
  echo "WIRING_CONTRACT=$REPORT/wiring_contract.txt"
  echo "WIRING_CONTRACT_JSON=$REPORT/wiring_contract.json"
  echo "SOURCE_SNAPSHOTS=$REPORT/source_snapshots"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then
  true
else
  false
fi
