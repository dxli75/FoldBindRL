#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R5
# Root Branch Utilization and Terminal Selection Audit
#
# 目的：
# R4 已确认：
#   Root Dirichlet applied = 41/41 roots
#   Explore02 terminal requests = 106
#   unique context+sequence = 42
#   Explore02 vs Explore01 new identities = 0
#   root policy support = 1~2 actions/root
#
# 因此现在要判断 Root Dirichlet Noise（根节点狄利克雷噪声）
# 为什么没有转化成新的 terminal sequence（终端序列）。
#
# 本审计回答：
# 1. PackingPUCTTree.expand 是否存在 maximum_branching 截断；
# 2. root_policy_target 是否只记录 visited children（已访问子节点）；
# 3. zero-visit children（零访问子节点）是否被隐藏；
# 4. terminal request 是否按 visit count / mean value 排序；
# 5. Explore01/02 每个 root/context 的 terminal sequence 集是否完全一致；
# 6. same context+sequence 是否在不同 root_id 之间重复出现；
# 7. 当前问题更像：
#      a) root candidate-set 没变；
#      b) child utilization（子节点利用）坍缩；
#      c) terminal selection（终端选择）把新路径过滤掉。
#
# 本脚本只读，不运行 GPU，不修改任何生产代码。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
EXPLORE02=g0002_c7d7164ba9d4_explore02
EXPLORE01=g0002_c7d7164ba9d4_explore01

CYCLE02="$PROJECT/runs/learning_cycles/$TARGET_ID/$EXPLORE02"
CYCLE01="$PROJECT/runs/learning_cycles/$TARGET_ID/$EXPLORE01"

PUCT="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
PORTFOLIO="$PROJECT/src/foldbindrl/mcts/terminal_candidate_portfolio.py"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r5_root_branch_utilization_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

for REQUIRED in \
  "$CYCLE02/state.json" \
  "$CYCLE01/state.json" \
  "$PUCT" \
  "$PORTFOLIO"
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
  "$CYCLE01" \
  "$CYCLE02" \
  "$PUCT" \
  "$PORTFOLIO" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import ast
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
cycle01 = Path(sys.argv[2]).resolve()
cycle02 = Path(sys.argv[3]).resolve()
puct_path = Path(sys.argv[4]).resolve()
portfolio_path = Path(sys.argv[5]).resolve()
report = Path(sys.argv[6]).resolve()


def load(path: Path) -> dict[str, Any]:
    return json.loads(
        path.read_text(
            encoding="utf-8",
        )
    )


def step_artifact(
    state: dict[str, Any],
    step_name: str,
) -> Path:
    step = (
        state.get("steps", {})
        .get(step_name, {})
    )

    result = step.get("result")

    if not isinstance(result, dict):
        raise RuntimeError(
            f"{step_name} has no result"
        )

    path = Path(
        str(
            result.get(
                "cache_path",
                "",
            )
        )
    ).resolve()

    if not path.is_file():
        raise RuntimeError(
            f"{step_name} artifact is absent"
        )

    return path


def function_source(
    path: Path,
    class_name: str | None,
    function_name: str,
) -> dict[str, Any]:
    source = path.read_text(
        encoding="utf-8",
        errors="replace",
    )

    tree = ast.parse(
        source,
        filename=str(path),
    )

    lines = source.splitlines()

    target = None

    if class_name is None:
        for node in tree.body:
            if (
                isinstance(
                    node,
                    (
                        ast.FunctionDef,
                        ast.AsyncFunctionDef,
                    ),
                )
                and node.name == function_name
            ):
                target = node
                break
    else:
        for node in tree.body:
            if (
                isinstance(node, ast.ClassDef)
                and node.name == class_name
            ):
                for child in node.body:
                    if (
                        isinstance(
                            child,
                            (
                                ast.FunctionDef,
                                ast.AsyncFunctionDef,
                            ),
                        )
                        and child.name == function_name
                    ):
                        target = child
                        break

    if target is None:
        raise RuntimeError(
            f"cannot locate {class_name}.{function_name}"
        )

    start = target.lineno
    end = getattr(
        target,
        "end_lineno",
        target.lineno,
    )

    return {
        "line_start": start,
        "line_end": end,
        "source": "\n".join(
            f"{lineno:5d}: {lines[lineno - 1]}"
            for lineno in range(
                start,
                end + 1,
            )
        ),
        "raw": "\n".join(
            lines[
                start - 1:end
            ]
        ),
    }


state01 = load(
    cycle01 / "state.json"
)

state02 = load(
    cycle02 / "state.json"
)

search01_path = step_artifact(
    state01,
    "03_gpu3_mcts_search",
)

search02_path = step_artifact(
    state02,
    "03_gpu3_mcts_search",
)

search01 = load(
    search01_path
)

search02 = load(
    search02_path
)

results01 = search01.get(
    "results",
    [],
)

results02 = search02.get(
    "results",
    [],
)

requests01 = search01.get(
    "terminal_requests",
    [],
)

requests02 = search02.get(
    "terminal_requests",
    [],
)


# ============================================================================
# A. Source-contract audit
# ============================================================================

select_leaf = function_source(
    puct_path,
    "PackingPUCTTree",
    "select_leaf",
)

expand = function_source(
    puct_path,
    "PackingPUCTTree",
    "expand",
)

result_fn = function_source(
    puct_path,
    "PackingPUCTTree",
    "result",
)

build_portfolio = function_source(
    portfolio_path,
    None,
    "build_terminal_candidate_portfolio",
)

expand_raw = expand["raw"]
result_raw = result_fn["raw"]
portfolio_raw = build_portfolio["raw"]
select_raw = select_leaf["raw"]

source_flags = {
    "maximum_branching_used_in_expand":
        "maximum_branching"
        in expand_raw,

    "candidate_sort_present_in_expand":
        (
            "sorted("
            in expand_raw
            or ".sort("
            in expand_raw
        ),

    "candidate_slice_present_in_expand":
        bool(
            re.search(
                r"\[:\s*self\.maximum_branching\s*\]",
                expand_raw,
            )
        )
        or "self.maximum_branching" in expand_raw,

    "puct_prior_drives_selection":
        "child.prior"
        in select_raw
        and "self.c_puct"
        in select_raw,

    "root_policy_target_present":
        "root_policy_target"
        in result_raw,

    "policy_target_visit_count_present":
        "visit_count"
        in result_raw,

    "policy_target_visit_probability_present":
        "visit_probability"
        in result_raw,

    "terminal_request_visit_rank_present":
        "node_visit_count"
        in result_raw
        or "node_visit_count"
        in portfolio_raw,

    "portfolio_sequence_dedup_present":
        'request["sequence"]'
        in portfolio_raw
        and 'request["context_id"]'
        in portfolio_raw,

    "portfolio_root_cap_present":
        "maximum_candidates_per_root"
        in portfolio_raw,

    "portfolio_context_cap_present":
        "maximum_candidates_per_context"
        in portfolio_raw,
}


# ============================================================================
# B. Result inventory
# ============================================================================

def root_result_summary(
    rows: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    summaries = []

    for row in rows:
        policy = row.get(
            "root_policy_target",
            [],
        )

        if not isinstance(
            policy,
            list,
        ):
            policy = []

        visits = [
            int(
                action.get(
                    "visit_count",
                    0,
                )
            )
            for action in policy
        ]

        probs = [
            float(
                action.get(
                    "visit_probability",
                    0.0,
                )
            )
            for action in policy
        ]

        summaries.append(
            {
                "task_id":
                    row.get(
                        "task_id"
                    ),
                "root_id":
                    row.get(
                        "root_id"
                    ),
                "root_visit_count":
                    row.get(
                        "root_visit_count"
                    ),
                "policy_support_count":
                    len(
                        [
                            value
                            for value in visits
                            if value > 0
                        ]
                    ),
                "policy_row_count":
                    len(policy),
                "visit_counts":
                    visits,
                "visit_probabilities":
                    probs,
                "result_keys":
                    sorted(
                        row.keys()
                    ),
            }
        )

    return summaries


root01 = root_result_summary(
    results01
)

root02 = root_result_summary(
    results02
)


# ============================================================================
# C. Terminal-request equality by context/root
# ============================================================================

def sequence_sets_by(
    requests: list[dict[str, Any]],
    key: str,
) -> dict[str, set[str]]:
    mapping = defaultdict(set)

    for row in requests:
        mapping[
            str(
                row.get(
                    key,
                    "",
                )
            )
        ].add(
            str(
                row["sequence"]
            )
        )

    return mapping


context01 = sequence_sets_by(
    requests01,
    "context_id",
)

context02 = sequence_sets_by(
    requests02,
    "context_id",
)

root_req01 = sequence_sets_by(
    requests01,
    "root_id",
)

root_req02 = sequence_sets_by(
    requests02,
    "root_id",
)

all_contexts = sorted(
    set(context01)
    | set(context02)
)

context_comparison = []

for context_id in all_contexts:
    seq01 = context01.get(
        context_id,
        set(),
    )

    seq02 = context02.get(
        context_id,
        set(),
    )

    context_comparison.append(
        {
            "context_id":
                context_id,
            "explore01_count":
                len(seq01),
            "explore02_count":
                len(seq02),
            "identical":
                seq01 == seq02,
            "new_in_explore02":
                sorted(
                    seq02 - seq01
                ),
            "missing_in_explore02":
                sorted(
                    seq01 - seq02
                ),
        }
    )


# ============================================================================
# D. Same context+sequence appearing under different roots
# ============================================================================

identity_roots = defaultdict(
    set
)

for row in requests02:
    key = (
        str(
            row["context_id"]
        ),
        str(
            row["sequence"]
        ),
    )

    identity_roots[
        key
    ].add(
        str(
            row.get(
                "root_id",
                "",
            )
        )
    )

cross_root_duplicate_count = sum(
    1
    for roots in identity_roots.values()
    if len(roots) > 1
)

cross_root_duplicate_examples = []

for (
    context_id,
    sequence,
), roots in identity_roots.items():
    if len(roots) <= 1:
        continue

    cross_root_duplicate_examples.append(
        {
            "context_id":
                context_id,
            "sequence":
                sequence,
            "root_ids":
                sorted(roots),
        }
    )

    if (
        len(
            cross_root_duplicate_examples
        )
        >= 20
    ):
        break


# ============================================================================
# E. Policy-support equality
# ============================================================================

support01 = [
    value[
        "policy_support_count"
    ]
    for value in root01
]

support02 = [
    value[
        "policy_support_count"
    ]
    for value in root02
]

support_dist01 = dict(
    sorted(
        Counter(
            support01
        ).items()
    )
)

support_dist02 = dict(
    sorted(
        Counter(
            support02
        ).items()
    )
)


# ============================================================================
# F. High-level diagnosis flags
# ============================================================================

contexts_identical_count = sum(
    1
    for row in context_comparison
    if row["identical"]
)

all_context_sequence_sets_identical = (
    bool(
        context_comparison
    )
    and contexts_identical_count
    == len(
        context_comparison
    )
)

terminal_identity_set01 = {
    (
        str(row["context_id"]),
        str(row["sequence"]),
    )
    for row in requests01
}

terminal_identity_set02 = {
    (
        str(row["context_id"]),
        str(row["sequence"]),
    )
    for row in requests02
}

terminal_identity_sets_identical = (
    terminal_identity_set01
    == terminal_identity_set02
)

support_distribution_identical = (
    support_dist01
    == support_dist02
)

summary = {
    "status": "PASS",

    "explore01_search_artifact":
        str(
            search01_path
        ),

    "explore02_search_artifact":
        str(
            search02_path
        ),

    "root_dirichlet_applied_count":
        search02.get(
            "root_dirichlet_applied_count"
        ),

    "root_result_count_explore01":
        len(
            results01
        ),

    "root_result_count_explore02":
        len(
            results02
        ),

    "terminal_request_count_explore01":
        len(
            requests01
        ),

    "terminal_request_count_explore02":
        len(
            requests02
        ),

    "terminal_identity_sets_identical":
        terminal_identity_sets_identical,

    "all_context_sequence_sets_identical":
        all_context_sequence_sets_identical,

    "context_count_compared":
        len(
            context_comparison
        ),

    "identical_context_count":
        contexts_identical_count,

    "root_policy_support_distribution_explore01":
        support_dist01,

    "root_policy_support_distribution_explore02":
        support_dist02,

    "root_policy_support_distribution_identical":
        support_distribution_identical,

    "cross_root_duplicate_identity_count_explore02":
        cross_root_duplicate_count,

    "source_contract_flags":
        source_flags,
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

(report / "root_result_audit.json").write_text(
    json.dumps(
        {
            "explore01":
                root01,
            "explore02":
                root02,
        },
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "context_sequence_comparison.json").write_text(
    json.dumps(
        context_comparison,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "cross_root_duplicates.json").write_text(
    json.dumps(
        cross_root_duplicate_examples,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

with (
    report
    / "root_branch_utilization.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== HIGH-LEVEL SUMMARY ===\n"
    )

    for key in (
        "root_dirichlet_applied_count",
        "root_result_count_explore01",
        "root_result_count_explore02",
        "terminal_request_count_explore01",
        "terminal_request_count_explore02",
        "terminal_identity_sets_identical",
        "all_context_sequence_sets_identical",
        "context_count_compared",
        "identical_context_count",
        "root_policy_support_distribution_explore01",
        "root_policy_support_distribution_explore02",
        "root_policy_support_distribution_identical",
        "cross_root_duplicate_identity_count_explore02",
    ):
        handle.write(
            f"{key}={summary[key]}\n"
        )

    handle.write(
        "\n=== SOURCE CONTRACT FLAGS ===\n"
    )

    for key, value in sorted(
        source_flags.items()
    ):
        handle.write(
            f"{key}={value}\n"
        )

    handle.write(
        "\n=== PackingPUCTTree.select_leaf ===\n"
    )
    handle.write(
        select_leaf["source"]
    )
    handle.write("\n")

    handle.write(
        "\n=== PackingPUCTTree.expand ===\n"
    )
    handle.write(
        expand["source"]
    )
    handle.write("\n")

    handle.write(
        "\n=== PackingPUCTTree.result ===\n"
    )
    handle.write(
        result_fn["source"]
    )
    handle.write("\n")

    handle.write(
        "\n=== build_terminal_candidate_portfolio ===\n"
    )
    handle.write(
        build_portfolio["source"]
    )
    handle.write("\n")

    handle.write(
        "\n=== CONTEXT COMPARISON ===\n"
    )

    for row in context_comparison:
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
            "terminal_identity_sets_identical":
                terminal_identity_sets_identical,
            "root_policy_support_distribution_identical":
                support_distribution_identical,
            "maximum_branching_used_in_expand":
                source_flags[
                    "maximum_branching_used_in_expand"
                ],
            "cross_root_duplicate_identity_count_explore02":
                cross_root_duplicate_count,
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

"$PYTHON" - \
  "$REPORT/summary.json" <<'PY_COMPACT' \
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

flags = data.get(
    "source_contract_flags",
    {},
)

def emit(key, value):
    if isinstance(value, bool):
        value = str(value).lower()
    elif isinstance(value, dict):
        value = json.dumps(
            value,
            sort_keys=True,
            separators=(",", ":"),
        )
    print(
        f"{key}={value}"
    )

emit(
    "ROOT_DIRICHLET_APPLIED_COUNT",
    data.get(
        "root_dirichlet_applied_count"
    ),
)

emit(
    "TERMINAL_IDENTITY_SETS_IDENTICAL",
    data.get(
        "terminal_identity_sets_identical"
    ),
)

emit(
    "ALL_CONTEXT_SEQUENCE_SETS_IDENTICAL",
    data.get(
        "all_context_sequence_sets_identical"
    ),
)

emit(
    "ROOT_POLICY_SUPPORT_EXPLORE01",
    data.get(
        "root_policy_support_distribution_explore01",
        {},
    ),
)

emit(
    "ROOT_POLICY_SUPPORT_EXPLORE02",
    data.get(
        "root_policy_support_distribution_explore02",
        {},
    ),
)

emit(
    "ROOT_POLICY_SUPPORT_DISTRIBUTION_IDENTICAL",
    data.get(
        "root_policy_support_distribution_identical"
    ),
)

emit(
    "MAXIMUM_BRANCHING_USED_IN_EXPAND",
    flags.get(
        "maximum_branching_used_in_expand"
    ),
)

emit(
    "PUCT_PRIOR_DRIVES_SELECTION",
    flags.get(
        "puct_prior_drives_selection"
    ),
)

emit(
    "TERMINAL_REQUEST_VISIT_RANK_PRESENT",
    flags.get(
        "terminal_request_visit_rank_present"
    ),
)

emit(
    "CROSS_ROOT_DUPLICATE_IDENTITY_COUNT",
    data.get(
        "cross_root_duplicate_identity_count_explore02"
    ),
)
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi

{
  echo "STAGE_117E_R5_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/root_branch_utilization.txt"
  echo "ROOT_RESULT_AUDIT=$REPORT/root_result_audit.json"
  echo "CONTEXT_COMPARISON=$REPORT/context_sequence_comparison.json"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
