#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R4
# Audit Cross-generation Exclusion Saturation after Explore02 Stage 03 PASS
#
# 背景
# ----
# Explore02 已经：
#
#   03_gpu3_mcts_search = PASS
#   03b_cross_generation_portfolio_exclusion_index = PASS
#   04_terminal_portfolio = FAIL
#
# 失败原因：
#
#   cross-generation exclusion removed every terminal request
#
# 这不是结构评价错误，而是 Stage 04 的 fail-closed（失败即阻断）保护：
# 当前 Stage 03 产生的 terminal requests（终端请求）全部命中历史
# stable complex identity（稳定复合物身份）。
#
# 本阶段只读审计以下问题：
#
# 1. Root Dirichlet Noise 是否真实执行？
# 2. Stage 03 产生了多少 terminal requests？
# 3. 这些 request 的 context+sequence 有多少唯一组合？
# 4. 多少命中历史 exclusion index？
# 5. 是否真的是 100% historical exact duplicate？
# 6. 与 Explore01 Stage 03/04 相比，sequence 是否实际上没有变化？
# 7. root policy target support（根策略支持集）是否扩大？
#
# 本脚本不修改任何生产代码、配置、checkpoint 或 artifact。
#
# 输出：
# /tmp/a_x/foldbindrl_stage117e_r4_exclusion_saturation_<timestamp>/
#
# Quiet mode：
# 终端只打印关键摘要；完整 JSON / 明细写入 report。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
EXPLORE02=g0002_c7d7164ba9d4_explore02
EXPLORE01=g0002_c7d7164ba9d4_explore01

CYCLE02="$PROJECT/runs/learning_cycles/$TARGET_ID/$EXPLORE02"
CYCLE01="$PROJECT/runs/learning_cycles/$TARGET_ID/$EXPLORE01"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r4_exclusion_saturation_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

for REQUIRED in \
  "$CYCLE02/state.json" \
  "$CYCLE02/03_gpu3_mcts_search.json" \
  "$CYCLE02/03b_cross_generation_portfolio_exclusion_index.json" \
  "$PROJECT/src/foldbindrl/mcts/exploration/cross_generation_portfolio.py"
do
  if [ ! -s "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" \
      >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" \
    >> "$REPORT/preflight_errors.txt"
fi

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$CYCLE02" \
  "$CYCLE01" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import json
import math
import sys
from collections import Counter, defaultdict
from pathlib import Path

from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    stable_complex_evaluation_identity,
)

project = Path(sys.argv[1]).resolve()
cycle02 = Path(sys.argv[2]).resolve()
cycle01 = Path(sys.argv[3]).resolve()
report = Path(sys.argv[4]).resolve()


def load(path: Path):
    return json.loads(
        path.read_text(
            encoding="utf-8",
        )
    )


def resolve_result_artifact(
    state: dict,
    step_name: str,
) -> Path | None:
    step = (
        state.get("steps", {})
        .get(step_name, {})
    )

    result = step.get("result")

    if not isinstance(result, dict):
        return None

    raw = result.get("cache_path")

    if not raw:
        return None

    path = Path(str(raw)).resolve()

    return path if path.is_file() else None


state02 = load(
    cycle02 / "state.json"
)

stage03_stdout = load(
    cycle02 / "03_gpu3_mcts_search.json"
)

stage03_path = resolve_result_artifact(
    state02,
    "03_gpu3_mcts_search",
)

if stage03_path is None:
    raise RuntimeError(
        "Explore02 Stage03 search artifact is absent"
    )

search02 = load(stage03_path)

stage03b_stdout = load(
    cycle02
    / "03b_cross_generation_portfolio_exclusion_index.json"
)

index_path = resolve_result_artifact(
    state02,
    "03b_cross_generation_portfolio_exclusion_index",
)

if index_path is None:
    raise RuntimeError(
        "Explore02 Stage03B exclusion-index artifact is absent"
    )

index_doc = load(index_path)

historical_ids = set(
    map(
        str,
        index_doc.get(
            "complex_evaluation_identities",
            [],
        ),
    )
)

requests02 = search02.get(
    "terminal_requests",
    [],
)

if not isinstance(requests02, list):
    raise RuntimeError(
        "Explore02 terminal request inventory is invalid"
    )

request_rows = []

for request in requests02:
    context_id = str(
        request["context_id"]
    )
    sequence = str(
        request["sequence"]
    )

    stable_id = (
        stable_complex_evaluation_identity(
            context_id=context_id,
            sequence=sequence,
        )
    )

    request_rows.append(
        {
            "request_id":
                str(
                    request.get(
                        "request_id",
                        "",
                    )
                ),
            "root_id":
                str(
                    request.get(
                        "root_id",
                        "",
                    )
                ),
            "context_id":
                context_id,
            "scaffold_id":
                str(
                    request.get(
                        "scaffold_id",
                        "",
                    )
                ),
            "pose_id":
                str(
                    request.get(
                        "pose_id",
                        "",
                    )
                ),
            "sequence":
                sequence,
            "sequence_length":
                len(sequence),
            "stable_complex_evaluation_identity":
                stable_id,
            "historically_excluded":
                stable_id in historical_ids,
            "node_visit_count":
                int(
                    request.get(
                        "node_visit_count",
                        0,
                    )
                ),
        }
    )

unique_stable_ids = {
    row[
        "stable_complex_evaluation_identity"
    ]
    for row in request_rows
}

excluded_rows = [
    row
    for row in request_rows
    if row["historically_excluded"]
]

novel_rows = [
    row
    for row in request_rows
    if not row["historically_excluded"]
]


# ---------------------------------------------------------------------------
# Compare with Explore01
# ---------------------------------------------------------------------------

historical_portfolio_identity_to_source = defaultdict(
    list
)

historical_portfolios = []

for state_path in sorted(
    (
        project
        / "runs"
        / "learning_cycles"
        / "pdl1_generic_v1"
    ).glob("*/state.json")
):
    if state_path.resolve() == (
        cycle02 / "state.json"
    ).resolve():
        continue

    try:
        state = load(state_path)
    except Exception:
        continue

    portfolio_path = resolve_result_artifact(
        state,
        "04_terminal_portfolio",
    )

    if portfolio_path is None:
        continue

    try:
        portfolio = load(
            portfolio_path
        )
    except Exception:
        continue

    historical_portfolios.append(
        {
            "cycle_id":
                state.get("cycle_id"),
            "artifact":
                str(portfolio_path),
            "candidate_count":
                len(
                    portfolio.get(
                        "candidates",
                        [],
                    )
                ),
        }
    )

    for candidate in portfolio.get(
        "candidates",
        [],
    ):
        stable_id = (
            stable_complex_evaluation_identity(
                context_id=str(
                    candidate["context_id"]
                ),
                sequence=str(
                    candidate["sequence"]
                ),
            )
        )

        historical_portfolio_identity_to_source[
            stable_id
        ].append(
            {
                "cycle_id":
                    state.get("cycle_id"),
                "candidate_id":
                    candidate.get(
                        "candidate_id"
                    ),
                "scaffold_id":
                    candidate.get(
                        "scaffold_id"
                    ),
                "root_id":
                    candidate.get(
                        "root_id"
                    ),
            }
        )

for row in request_rows:
    row["historical_sources"] = (
        historical_portfolio_identity_to_source.get(
            row[
                "stable_complex_evaluation_identity"
            ],
            [],
        )
    )


# ---------------------------------------------------------------------------
# Root policy support diagnostics
# ---------------------------------------------------------------------------

results = search02.get(
    "results",
    [],
)

support_counts = []
root_policy_rows = []

for result in results:
    policy = result.get(
        "root_policy_target",
        [],
    )

    if not isinstance(policy, list):
        continue

    nonzero = [
        action
        for action in policy
        if float(
            action.get(
                "visit_probability",
                0.0,
            )
        ) > 0.0
    ]

    support_counts.append(
        len(nonzero)
    )

    root_policy_rows.append(
        {
            "root_id":
                result.get(
                    "root_id"
                ),
            "task_id":
                result.get(
                    "task_id"
                ),
            "support_count":
                len(nonzero),
            "actions":
                nonzero,
        }
    )


# ---------------------------------------------------------------------------
# Explore01 exact comparison if available
# ---------------------------------------------------------------------------

explore01_compare = {
    "available": False,
}

state01_path = (
    cycle01 / "state.json"
)

if state01_path.is_file():
    state01 = load(
        state01_path
    )

    search01_path = resolve_result_artifact(
        state01,
        "03_gpu3_mcts_search",
    )

    if search01_path is not None:
        search01 = load(
            search01_path
        )

        requests01 = search01.get(
            "terminal_requests",
            [],
        )

        ids01 = {
            stable_complex_evaluation_identity(
                context_id=str(
                    value["context_id"]
                ),
                sequence=str(
                    value["sequence"]
                ),
            )
            for value in requests01
        }

        ids02 = unique_stable_ids

        explore01_compare = {
            "available": True,
            "explore01_terminal_request_count":
                len(requests01),
            "explore01_unique_context_sequence_count":
                len(ids01),
            "explore02_terminal_request_count":
                len(requests02),
            "explore02_unique_context_sequence_count":
                len(ids02),
            "exact_context_sequence_overlap_count":
                len(
                    ids01 & ids02
                ),
            "explore02_new_vs_explore01_count":
                len(
                    ids02 - ids01
                ),
            "explore01_missing_in_explore02_count":
                len(
                    ids01 - ids02
                ),
        }


# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

request_count = len(
    request_rows
)

excluded_count = len(
    excluded_rows
)

novel_count = len(
    novel_rows
)

excluded_fraction = (
    excluded_count / request_count
    if request_count
    else 0.0
)

support_counter = Counter(
    support_counts
)

summary = {
    "status": "PASS",

    "stage03_search_artifact":
        str(stage03_path),

    "stage03b_exclusion_index_artifact":
        str(index_path),

    "root_dirichlet_enabled":
        search02.get(
            "root_dirichlet_enabled"
        ),

    "root_dirichlet_applied_count":
        search02.get(
            "root_dirichlet_applied_count"
        ),

    "root_dirichlet_alpha":
        search02.get(
            "root_dirichlet_alpha"
        ),

    "root_dirichlet_epsilon":
        search02.get(
            "root_dirichlet_epsilon"
        ),

    "terminal_request_count":
        request_count,

    "unique_context_sequence_count":
        len(
            unique_stable_ids
        ),

    "historical_identity_index_count":
        len(
            historical_ids
        ),

    "historically_excluded_request_count":
        excluded_count,

    "historically_excluded_fraction":
        excluded_fraction,

    "novel_request_count":
        novel_count,

    "all_terminal_requests_historical":
        (
            request_count > 0
            and novel_count == 0
        ),

    "root_policy_support_distribution":
        dict(
            sorted(
                support_counter.items()
            )
        ),

    "root_policy_support_min":
        min(
            support_counts
        ) if support_counts else None,

    "root_policy_support_max":
        max(
            support_counts
        ) if support_counts else None,

    "root_policy_support_mean":
        (
            sum(support_counts)
            / len(support_counts)
            if support_counts
            else None
        ),

    "historical_portfolio_count":
        len(
            historical_portfolios
        ),

    "explore01_comparison":
        explore01_compare,
}

(report / "summary.json").write_text(
    json.dumps(
        summary,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    )
    + "\n",
    encoding="utf-8",
)

(report / "terminal_request_audit.json").write_text(
    json.dumps(
        request_rows,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "root_policy_support.json").write_text(
    json.dumps(
        root_policy_rows,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "historical_portfolios.json").write_text(
    json.dumps(
        historical_portfolios,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

with (
    report
    / "exclusion_saturation.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== SUMMARY ===\n"
    )

    for key in (
        "root_dirichlet_enabled",
        "root_dirichlet_applied_count",
        "root_dirichlet_alpha",
        "root_dirichlet_epsilon",
        "terminal_request_count",
        "unique_context_sequence_count",
        "historical_identity_index_count",
        "historically_excluded_request_count",
        "historically_excluded_fraction",
        "novel_request_count",
        "all_terminal_requests_historical",
        "root_policy_support_distribution",
        "root_policy_support_min",
        "root_policy_support_max",
        "root_policy_support_mean",
        "historical_portfolio_count",
    ):
        handle.write(
            f"{key}={summary.get(key)}\n"
        )

    handle.write(
        "\n=== EXPLORE01 COMPARISON ===\n"
    )

    handle.write(
        json.dumps(
            explore01_compare,
            ensure_ascii=False,
            indent=2,
        )
    )

    handle.write(
        "\n\n=== FIRST 30 EXPLORE02 TERMINAL REQUESTS ===\n"
    )

    for row in request_rows[:30]:
        handle.write(
            json.dumps(
                row,
                ensure_ascii=False,
                sort_keys=True,
            )
        )
        handle.write("\n")


print(
    json.dumps(
        {
            "status": "PASS",
            "root_dirichlet_applied_count":
                summary[
                    "root_dirichlet_applied_count"
                ],
            "terminal_request_count":
                request_count,
            "unique_context_sequence_count":
                len(
                    unique_stable_ids
                ),
            "historically_excluded_request_count":
                excluded_count,
            "novel_request_count":
                novel_count,
            "all_terminal_requests_historical":
                summary[
                    "all_terminal_requests_historical"
                ],
            "root_policy_support_distribution":
                summary[
                    "root_policy_support_distribution"
                ],
            "explore01_new_identity_count":
                explore01_compare.get(
                    "explore02_new_vs_explore01_count"
                ),
        },
        ensure_ascii=False,
        sort_keys=True,
    )
)
PY

  AUDIT_RC=$?

  if [ "$AUDIT_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$REPORT/summary.json" <<'PY_SUMMARY' \
    > "$REPORT/compact_values.txt" \
    2>/dev/null
import json
import sys

data = json.load(
    open(
        sys.argv[1],
        encoding="utf-8",
    )
)

comparison = data.get(
    "explore01_comparison",
    {},
)

print(
    "ROOT_DIRICHLET_APPLIED_COUNT="
    + str(
        data.get(
            "root_dirichlet_applied_count"
        )
    )
)

print(
    "TERMINAL_REQUEST_COUNT="
    + str(
        data.get(
            "terminal_request_count"
        )
    )
)

print(
    "UNIQUE_CONTEXT_SEQUENCE_COUNT="
    + str(
        data.get(
            "unique_context_sequence_count"
        )
    )
)

print(
    "HISTORICALLY_EXCLUDED_REQUEST_COUNT="
    + str(
        data.get(
            "historically_excluded_request_count"
        )
    )
)

print(
    "NOVEL_REQUEST_COUNT="
    + str(
        data.get(
            "novel_request_count"
        )
    )
)

print(
    "ALL_TERMINAL_REQUESTS_HISTORICAL="
    + str(
        data.get(
            "all_terminal_requests_historical"
        )
    ).lower()
)

print(
    "ROOT_POLICY_SUPPORT_DISTRIBUTION="
    + json.dumps(
        data.get(
            "root_policy_support_distribution",
            {},
        ),
        sort_keys=True,
        separators=(",", ":"),
    )
)

print(
    "EXPLORE02_NEW_VS_EXPLORE01_COUNT="
    + str(
        comparison.get(
            "explore02_new_vs_explore01_count"
        )
    )
)
PY_SUMMARY
else
  : > "$REPORT/compact_values.txt"
fi

{
  echo "STAGE_117E_R4_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  echo "FAILED_STAGE=04_terminal_portfolio"
  echo "FAILURE_CLASS=CROSS_GENERATION_EXCLUSION_SATURATION"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/exclusion_saturation.txt"
  echo "REQUEST_AUDIT=$REPORT/terminal_request_audit.json"
  echo "ROOT_POLICY_AUDIT=$REPORT/root_policy_support.json"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
