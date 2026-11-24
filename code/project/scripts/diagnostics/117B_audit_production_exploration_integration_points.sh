#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117B
# Production Exploration Integration Point Audit
#
# 目的：
# 在已经完成 Stage 117A 的前提下，只读审计当前 production learning cycle
# （正式学习循环）和 MCTS 实现，定位 Root Dirichlet Noise（根节点狄利克雷噪声）
# 与 Cross-generation Portfolio Exclusion（跨代候选组合排除）的真实接线位置。
#
# 本阶段不修改生产代码。
#
# 为什么必须先审计：
# - 117A 已经建立可测试 exploration primitives（探索基础组件）；
# - 但 production MCTS 的 root prior、legal mask、candidate portfolio
#   具体接口必须以服务器真实代码为准；
# - 不能凭文件名猜测后直接 patch。
#
# 重点定位：
# 1. c_puct / prior / root visit distribution；
# 2. legal_action_mask；
# 3. root node selection / expansion；
# 4. candidate portfolio 构建与去重；
# 5. Stage 16 replay；
# 6. Stage 17 policy-value training；
# 7. learning-cycle config 中的 exploration 参数；
# 8. active checkpoint / cycle seed 的传递路径。
#
# 输出：
# /tmp/a_x/foldbindrl_stage117b_production_exploration_audit_TIMESTAMP/
#
# 安全：
# - read-only；
# - 不修改任何 src/config；
# - 不启动 GPU worker；
# - 不修改 reward / promotion threshold / checkpoint；
# - 不使用顶层 set -e；
# - 不 exit 当前 shell。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117b_production_exploration_audit_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

echo "PROJECT=$PROJECT"
echo "PYTHON=$PYTHON"
echo "REPORT=$REPORT"


# ============================================================================
# 1. 前置检查
# ============================================================================

for REQUIRED in \
    "$PROJECT/scripts/run/run_production_learning_cycle.py" \
    "$PROJECT/src/foldbindrl/mcts/__init__.py" \
    "$PROJECT/src/foldbindrl/mcts/exploration/root_dirichlet.py" \
    "$PROJECT/src/foldbindrl/mcts/exploration/portfolio_exclusion.py" \
    "$PROJECT/configs/mcts/exploration_diversification_v1.json"
do
    if [ ! -s "$REQUIRED" ]; then
        STATUS=FAIL
        echo "MISSING_PREREQUISITE=$REQUIRED" \
            >> "$REPORT/preflight_errors.txt"
    fi
done


# ============================================================================
# 2. Python 只读代码审计
# ============================================================================

if [ "$STATUS" = PASS ]; then

"$PYTHON" - "$PROJECT" "$REPORT" <<'PY' \
    > "$REPORT/audit_stdout.log" \
    2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import json
import re
import sys
from pathlib import Path
from collections import Counter, defaultdict

project = Path(sys.argv[1]).resolve()
report = Path(sys.argv[2]).resolve()

SEARCH_ROOTS = [
    project / "src" / "foldbindrl",
    project / "scripts" / "run",
    project / "scripts" / "data",
]

CONFIG_ROOTS = [
    project / "configs" / "learning_cycles",
    project / "configs" / "mcts",
]

TOKENS = {
    "root_prior": [
        "root_prior",
        "root prior",
        "prior_probability",
        "prior_prob",
        "policy_prior",
        "action_prior",
    ],
    "c_puct": [
        "c_puct",
        "cpuct",
        "puct",
    ],
    "legal_mask": [
        "legal_action_mask",
        "legal_mask",
        "action_mask",
    ],
    "root_visit": [
        "visit_probability",
        "visit_count",
        "root_visit",
        "policy_target",
    ],
    "candidate_portfolio": [
        "candidate_portfolio",
        "portfolio",
        "candidate_id",
        "candidate_ids",
        "dedup",
        "duplicate",
    ],
    "replay": [
        "16_rl_replay",
        "16b_cumulative_rl_replay",
        "cumulative_replay",
        "replay_dataset",
    ],
    "training": [
        "17_gpu3_policy_value_training",
        "policy_value_training",
        "policy_loss",
        "value_loss",
    ],
    "promotion": [
        "18_checkpoint_audit_promotion",
        "promotion",
        "checkpoint_audit",
    ],
    "seed": [
        "seed",
        "random_seed",
        "rng",
    ],
    "exploration_component": [
        "RootDirichletConfig",
        "mix_root_prior_with_dirichlet",
        "CrossGenerationPortfolioExclusion",
    ],
}

python_files: list[Path] = []

for root in SEARCH_ROOTS:
    if not root.exists():
        continue
    python_files.extend(
        p for p in root.rglob("*.py")
        if "__pycache__" not in p.parts
    )

hits = defaultdict(list)
file_hit_counts = Counter()

for path in sorted(set(python_files)):
    try:
        lines = path.read_text(
            encoding="utf-8",
            errors="replace",
        ).splitlines()
    except Exception:
        continue

    rel = str(path.relative_to(project))

    for lineno, line in enumerate(lines, 1):
        lower = line.lower()

        for category, needles in TOKENS.items():
            matched = False

            for needle in needles:
                if needle.lower() in lower:
                    matched = True
                    break

            if matched:
                hits[category].append(
                    {
                        "file": rel,
                        "line": lineno,
                        "text": line.strip()[:300],
                    }
                )
                file_hit_counts[rel] += 1

config_hits = []

for root in CONFIG_ROOTS:
    if not root.exists():
        continue

    for path in root.rglob("*"):
        if not path.is_file():
            continue

        if path.suffix.lower() not in {
            ".json",
            ".yaml",
            ".yml",
        }:
            continue

        text = path.read_text(
            encoding="utf-8",
            errors="replace",
        )

        lower = text.lower()

        matched = [
            token
            for token in (
                "c_puct",
                "maximum_pending_terminal_requests_per_root",
                "maximum_candidates_per_context",
                "maximum_candidates_per_root",
                "exploration",
                "seed",
                "policy_value",
            )
            if token.lower() in lower
        ]

        if matched:
            config_hits.append(
                {
                    "file": str(path.relative_to(project)),
                    "matched_tokens": matched,
                }
            )

# 对每一类只保留高价值前若干条，避免报告过大。
TRIM_LIMITS = {
    "root_prior": 40,
    "c_puct": 40,
    "legal_mask": 40,
    "root_visit": 60,
    "candidate_portfolio": 60,
    "replay": 60,
    "training": 40,
    "promotion": 40,
    "seed": 50,
    "exploration_component": 20,
}

trimmed_hits = {
    category: rows[:TRIM_LIMITS[category]]
    for category, rows in hits.items()
}

likely_integration_files = [
    {
        "file": file,
        "hit_count": count,
    }
    for file, count in file_hit_counts.most_common(30)
]

summary = {
    "status": "PASS",
    "project": str(project),
    "python_file_count_scanned": len(set(python_files)),
    "likely_integration_files": likely_integration_files,
    "category_hit_counts": {
        category: len(rows)
        for category, rows in hits.items()
    },
    "hits": trimmed_hits,
    "config_hits": config_hits,
    "stage117a_components_present": {
        "root_dirichlet": (
            project
            / "src"
            / "foldbindrl"
            / "mcts"
            / "exploration"
            / "root_dirichlet.py"
        ).is_file(),
        "portfolio_exclusion": (
            project
            / "src"
            / "foldbindrl"
            / "mcts"
            / "exploration"
            / "portfolio_exclusion.py"
        ).is_file(),
    },
}

(report / "summary.json").write_text(
    json.dumps(
        summary,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    ),
    encoding="utf-8",
)

# 额外生成便于人工查看的精简文本。
with (report / "integration_points.txt").open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== LIKELY INTEGRATION FILES ===\n"
    )

    for row in likely_integration_files:
        handle.write(
            f"{row['hit_count']:4d}  {row['file']}\n"
        )

    for category in (
        "root_prior",
        "c_puct",
        "legal_mask",
        "root_visit",
        "candidate_portfolio",
        "seed",
        "replay",
        "training",
        "promotion",
    ):
        handle.write(
            f"\n=== {category.upper()} ===\n"
        )

        for row in trimmed_hits.get(
            category,
            [],
        ):
            handle.write(
                f"{row['file']}:{row['line']}: "
                f"{row['text']}\n"
            )

print(
    json.dumps(
        {
            "status": "PASS",
            "python_file_count_scanned": len(
                set(python_files)
            ),
            "likely_integration_file_count": len(
                likely_integration_files
            ),
            "root_prior_hits": len(
                hits.get("root_prior", [])
            ),
            "c_puct_hits": len(
                hits.get("c_puct", [])
            ),
            "legal_mask_hits": len(
                hits.get("legal_mask", [])
            ),
            "candidate_portfolio_hits": len(
                hits.get("candidate_portfolio", [])
            ),
            "config_hit_count": len(
                config_hits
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


# ============================================================================
# 3. Quiet summary
# ============================================================================

TOP_FILES=$(
    "$PYTHON" - "$REPORT/summary.json" <<'PY' 2>/dev/null
import json
import sys

try:
    data = json.load(open(sys.argv[1]))
except Exception:
    print("UNKNOWN")
    raise SystemExit(0)

rows = data.get(
    "likely_integration_files",
    [],
)[:8]

print(
    ",".join(
        row["file"]
        for row in rows
    )
)
PY
)

CATEGORY_COUNTS=$(
    "$PYTHON" - "$REPORT/summary.json" <<'PY' 2>/dev/null
import json
import sys

try:
    data = json.load(open(sys.argv[1]))
except Exception:
    print("UNKNOWN")
    raise SystemExit(0)

counts = data.get(
    "category_hit_counts",
    {},
)

keys = [
    "root_prior",
    "c_puct",
    "legal_mask",
    "root_visit",
    "candidate_portfolio",
    "replay",
    "training",
    "promotion",
]

print(
    ";".join(
        f"{key}={counts.get(key,0)}"
        for key in keys
    )
)
PY
)

{
    echo "STAGE_117B_STATUS=$STATUS"
    echo "PROJECT=$PROJECT"
    echo "AUDIT_MODE=READ_ONLY"
    echo "PRODUCTION_CODE_MODIFIED=false"
    echo "ROOT_DIRICHLET_COMPONENT_PRESENT=true"
    echo "PORTFOLIO_EXCLUSION_COMPONENT_PRESENT=true"
    echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
    echo "TERMINAL_REWARD_UNCHANGED=true"
    echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
    echo "AUDIT_RC=$AUDIT_RC"
    echo "CATEGORY_COUNTS=$CATEGORY_COUNTS"
    echo "TOP_INTEGRATION_FILES=$TOP_FILES"
    echo "SUMMARY_JSON=$REPORT/summary.json"
    echo "INTEGRATION_POINTS=$REPORT/integration_points.txt"
    echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then
    true
else
    false
fi
