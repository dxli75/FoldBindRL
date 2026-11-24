#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R6
# Audit Root Child-set Change, Visitation Utilization, and Terminal Collapse
#
# 背景
# ----
# Stage 117E-R5 已确认：
# - Root Dirichlet Noise 在 41/41 roots 上执行；
# - Explore01 / Explore02 的最终 terminal context+sequence 集完全相同；
# - root policy 的正 visit support 仍为 1~2；
# - PackingPUCTTree.expand 使用 maximum_branching；
# - PUCT selection 使用 child.prior；
# - terminal request 按 visits / mean_value 排序。
#
# 但 R5 尚未回答最关键的一点：
#
#   Root Dirichlet 是否改变了 expand 后真正创建的 root child action set？
#
# 因为 root_policy_target 包含 root.children 的全部 action，
# 包括 visit_count == 0 的 child，所以可以直接比较 Explore01 / Explore02：
#
# 1. full root child action set 是否变化；
# 2. visited root child action set 是否变化；
# 3. zero-visit root child 数量；
# 4. expanded node count 是否变化；
# 5. terminal request 的 first mutation（第一步突变）是否变化；
# 6. terminal mutation depth（突变深度）是否变化。
#
# 诊断逻辑
# --------
# A. full child action set 完全不变：
#      ROOT_BRANCH_CONSTRUCTION_UNCHANGED
#    => Dirichlet 没有改变 top maximum_branching 分支集合。
#
# B. full child set 有变化，但 visited child set 不变：
#      ROOT_VISITATION_COLLAPSE
#    => Dirichlet 改变了候选分支，但 PUCT 没有真正访问新分支。
#
# C. visited child set 有变化，但 terminal set 不变：
#      DOWNSTREAM_TERMINAL_COLLAPSE
#    => 根节点探索发生变化，但 deeper search / packing / terminal selection
#       又收敛回相同 terminal sequences。
#
# 本脚本只读：
# - 不运行 GPU；
# - 不修改源码；
# - 不修改 active checkpoint；
# - 不修改 reward / backup / training / promotion。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
EXPLORE01=g0002_c7d7164ba9d4_explore01
EXPLORE02=g0002_c7d7164ba9d4_explore02

CYCLE01="$PROJECT/runs/learning_cycles/$TARGET_ID/$EXPLORE01"
CYCLE02="$PROJECT/runs/learning_cycles/$TARGET_ID/$EXPLORE02"

PUCT="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
GPU_SEARCH="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r6_root_childset_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

for REQUIRED in \
  "$CYCLE01/state.json" \
  "$CYCLE02/state.json" \
  "$PUCT" \
  "$GPU_SEARCH"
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
  "$GPU_SEARCH" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import ast
import json
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
cycle01 = Path(sys.argv[2]).resolve()
cycle02 = Path(sys.argv[3]).resolve()
puct_path = Path(sys.argv[4]).resolve()
gpu_search_path = Path(sys.argv[5]).resolve()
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


def class_source(
    path: Path,
    class_name: str,
) -> str:
    source = path.read_text(
        encoding="utf-8",
        errors="replace",
    )
    tree = ast.parse(
        source,
        filename=str(path),
    )
    lines = source.splitlines()

    for node in tree.body:
        if (
            isinstance(node, ast.ClassDef)
            and node.name == class_name
        ):
            start = node.lineno
            end = getattr(
                node,
                "end_lineno",
                start,
            )
            return "\n".join(
                f"{i:5d}: {lines[i - 1]}"
                for i in range(
                    start,
                    end + 1,
                )
            )

    raise RuntimeError(
        f"class {class_name} not found"
    )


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

if not isinstance(results01, list) or not isinstance(results02, list):
    raise RuntimeError(
        "search result inventory is invalid"
    )

if not isinstance(requests01, list) or not isinstance(requests02, list):
    raise RuntimeError(
        "terminal request inventory is invalid"
    )


def root_key(row: dict[str, Any]) -> str:
    root_id = str(
        row.get(
            "root_id",
            "",
        )
    )
    if root_id:
        return root_id

    return str(
        row.get(
            "task_id",
            "",
        )
    )


def action_key(
    action: dict[str, Any],
) -> tuple[int, str]:
    return (
        int(
            action["position"]
        ),
        str(
            action["amino_acid"]
        ),
    )


def summarize_root(
    row: dict[str, Any],
) -> dict[str, Any]:
    policy = row.get(
        "root_policy_target",
        [],
    )

    if not isinstance(policy, list):
        policy = []

    full_actions = {
        action_key(action)
        for action in policy
    }

    visited_actions = {
        action_key(action)
        for action in policy
        if int(
            action.get(
                "visit_count",
                0,
            )
        ) > 0
    }

    zero_visit_actions = {
        action_key(action)
        for action in policy
        if int(
            action.get(
                "visit_count",
                0,
            )
        ) == 0
    }

    return {
        "root_id":
            root_key(row),

        "task_id":
            row.get(
                "task_id"
            ),

        "context_id":
            row.get(
                "context_id"
            ),

        "root_visit_count":
            int(
                row.get(
                    "root_visit_count",
                    0,
                )
            ),

        "expanded_node_count":
            int(
                row.get(
                    "expanded_node_count",
                    0,
                )
            ),

        "neural_forward_leaf_backup_count":
            int(
                row.get(
                    "neural_forward_leaf_backup_count",
                    0,
                )
            ),

        "inherited_terminal_fallback_backup_count":
            int(
                row.get(
                    "inherited_terminal_fallback_backup_count",
                    0,
                )
            ),

        "full_action_count":
            len(
                full_actions
            ),

        "visited_action_count":
            len(
                visited_actions
            ),

        "zero_visit_action_count":
            len(
                zero_visit_actions
            ),

        "full_actions":
            sorted(
                [
                    [
                        position,
                        amino_acid,
                    ]
                    for position, amino_acid
                    in full_actions
                ]
            ),

        "visited_actions":
            sorted(
                [
                    [
                        position,
                        amino_acid,
                    ]
                    for position, amino_acid
                    in visited_actions
                ]
            ),

        "zero_visit_actions":
            sorted(
                [
                    [
                        position,
                        amino_acid,
                    ]
                    for position, amino_acid
                    in zero_visit_actions
                ]
            ),

        "policy_rows":
            policy,
    }


root01 = {
    root_key(row):
        summarize_root(
            row
        )
    for row in results01
}

root02 = {
    root_key(row):
        summarize_root(
            row
        )
    for row in results02
}

common_roots = sorted(
    set(root01)
    & set(root02)
)

only01 = sorted(
    set(root01)
    - set(root02)
)

only02 = sorted(
    set(root02)
    - set(root01)
)

root_comparisons = []

full_changed = 0
visited_changed = 0
both_unchanged = 0

for key in common_roots:
    a = root01[key]
    b = root02[key]

    full_a = {
        tuple(value)
        for value in a[
            "full_actions"
        ]
    }

    full_b = {
        tuple(value)
        for value in b[
            "full_actions"
        ]
    }

    visited_a = {
        tuple(value)
        for value in a[
            "visited_actions"
        ]
    }

    visited_b = {
        tuple(value)
        for value in b[
            "visited_actions"
        ]
    }

    full_same = (
        full_a
        == full_b
    )

    visited_same = (
        visited_a
        == visited_b
    )

    if not full_same:
        full_changed += 1

    if not visited_same:
        visited_changed += 1

    if full_same and visited_same:
        both_unchanged += 1

    root_comparisons.append(
        {
            "root_id":
                key,

            "full_action_set_identical":
                full_same,

            "visited_action_set_identical":
                visited_same,

            "explore01_full_action_count":
                len(full_a),

            "explore02_full_action_count":
                len(full_b),

            "explore01_visited_action_count":
                len(visited_a),

            "explore02_visited_action_count":
                len(visited_b),

            "new_full_actions_explore02":
                sorted(
                    [
                        list(value)
                        for value in (
                            full_b
                            - full_a
                        )
                    ]
                ),

            "missing_full_actions_explore02":
                sorted(
                    [
                        list(value)
                        for value in (
                            full_a
                            - full_b
                        )
                    ]
                ),

            "new_visited_actions_explore02":
                sorted(
                    [
                        list(value)
                        for value in (
                            visited_b
                            - visited_a
                        )
                    ]
                ),

            "missing_visited_actions_explore02":
                sorted(
                    [
                        list(value)
                        for value in (
                            visited_a
                            - visited_b
                        )
                    ]
                ),

            "expanded_node_count_explore01":
                a[
                    "expanded_node_count"
                ],

            "expanded_node_count_explore02":
                b[
                    "expanded_node_count"
                ],

            "neural_forward_explore01":
                a[
                    "neural_forward_leaf_backup_count"
                ],

            "neural_forward_explore02":
                b[
                    "neural_forward_leaf_backup_count"
                ],

            "fallback_explore01":
                a[
                    "inherited_terminal_fallback_backup_count"
                ],

            "fallback_explore02":
                b[
                    "inherited_terminal_fallback_backup_count"
                ],
        }
    )


# ============================================================================
# Terminal request mutation-depth / first-action audit
# ============================================================================

def summarize_requests(
    requests: list[dict[str, Any]],
):
    depths = []
    first_actions_by_root = defaultdict(
        set
    )
    terminal_sequences_by_root = defaultdict(
        set
    )
    terminal_sequences_by_context = defaultdict(
        set
    )

    for row in requests:
        history = row.get(
            "mutation_history",
            [],
        )

        if not isinstance(history, list):
            history = []

        depths.append(
            len(history)
        )

        root_id = str(
            row.get(
                "root_id",
                "",
            )
        )

        context_id = str(
            row.get(
                "context_id",
                "",
            )
        )

        sequence = str(
            row.get(
                "sequence",
                "",
            )
        )

        terminal_sequences_by_root[
            root_id
        ].add(
            sequence
        )

        terminal_sequences_by_context[
            context_id
        ].add(
            sequence
        )

        if history:
            first = history[0]

            if (
                isinstance(first, list)
                and len(first) >= 3
            ):
                first_actions_by_root[
                    root_id
                ].add(
                    (
                        int(first[0]),
                        str(first[2]),
                    )
                )

    return {
        "depth_distribution":
            dict(
                sorted(
                    Counter(
                        depths
                    ).items()
                )
            ),

        "first_actions_by_root":
            {
                key:
                    sorted(
                        [
                            [
                                pos,
                                aa,
                            ]
                            for pos, aa
                            in values
                        ]
                    )
                for key, values
                in first_actions_by_root.items()
            },

        "terminal_sequences_by_root":
            {
                key:
                    sorted(values)
                for key, values
                in terminal_sequences_by_root.items()
            },

        "terminal_sequences_by_context":
            {
                key:
                    sorted(values)
                for key, values
                in terminal_sequences_by_context.items()
            },
    }


request01 = summarize_requests(
    requests01
)

request02 = summarize_requests(
    requests02
)


# ============================================================================
# Compare first mutation action sets
# ============================================================================

first_action_roots = sorted(
    set(
        request01[
            "first_actions_by_root"
        ]
    )
    | set(
        request02[
            "first_actions_by_root"
        ]
    )
)

first_action_changed_count = 0
first_action_compare = []

for root_id in first_action_roots:
    a = {
        tuple(value)
        for value in request01[
            "first_actions_by_root"
        ].get(
            root_id,
            [],
        )
    }

    b = {
        tuple(value)
        for value in request02[
            "first_actions_by_root"
        ].get(
            root_id,
            [],
        )
    }

    same = (
        a == b
    )

    if not same:
        first_action_changed_count += 1

    first_action_compare.append(
        {
            "root_id":
                root_id,
            "identical":
                same,
            "explore01":
                sorted(
                    [
                        list(value)
                        for value in a
                    ]
                ),
            "explore02":
                sorted(
                    [
                        list(value)
                        for value in b
                    ]
                ),
        }
    )


# ============================================================================
# Numeric distributions
# ============================================================================

def distribution(
    rows: dict[str, dict[str, Any]],
    field: str,
):
    values = [
        int(
            row[field]
        )
        for row in rows.values()
    ]

    return {
        "count":
            len(values),

        "min":
            min(values)
            if values
            else None,

        "max":
            max(values)
            if values
            else None,

        "mean":
            (
                statistics.mean(values)
                if values
                else None
            ),

        "distribution":
            dict(
                sorted(
                    Counter(
                        values
                    ).items()
                )
            ),
    }


full_count01 = distribution(
    root01,
    "full_action_count",
)

full_count02 = distribution(
    root02,
    "full_action_count",
)

visited_count01 = distribution(
    root01,
    "visited_action_count",
)

visited_count02 = distribution(
    root02,
    "visited_action_count",
)

zero_count01 = distribution(
    root01,
    "zero_visit_action_count",
)

zero_count02 = distribution(
    root02,
    "zero_visit_action_count",
)

expanded01 = distribution(
    root01,
    "expanded_node_count",
)

expanded02 = distribution(
    root02,
    "expanded_node_count",
)


# ============================================================================
# Diagnosis
# ============================================================================

terminal_identity01 = {
    (
        str(row["context_id"]),
        str(row["sequence"]),
    )
    for row in requests01
}

terminal_identity02 = {
    (
        str(row["context_id"]),
        str(row["sequence"]),
    )
    for row in requests02
}

terminal_same = (
    terminal_identity01
    == terminal_identity02
)

if (
    common_roots
    and full_changed == 0
    and terminal_same
):
    diagnosis = (
        "ROOT_BRANCH_CONSTRUCTION_UNCHANGED"
    )

elif (
    full_changed > 0
    and visited_changed == 0
    and terminal_same
):
    diagnosis = (
        "ROOT_VISITATION_COLLAPSE"
    )

elif (
    visited_changed > 0
    and terminal_same
):
    diagnosis = (
        "DOWNSTREAM_TERMINAL_COLLAPSE"
    )

elif not terminal_same:
    diagnosis = (
        "TERMINAL_EXPLORATION_CHANGED"
    )

else:
    diagnosis = (
        "INCONCLUSIVE"
    )


summary = {
    "status":
        "PASS",

    "diagnosis":
        diagnosis,

    "common_root_count":
        len(common_roots),

    "only_explore01_root_count":
        len(only01),

    "only_explore02_root_count":
        len(only02),

    "root_full_action_set_changed_count":
        full_changed,

    "root_visited_action_set_changed_count":
        visited_changed,

    "root_full_and_visited_unchanged_count":
        both_unchanged,

    "first_mutation_action_set_changed_root_count":
        first_action_changed_count,

    "terminal_identity_sets_identical":
        terminal_same,

    "full_child_count_explore01":
        full_count01,

    "full_child_count_explore02":
        full_count02,

    "visited_child_count_explore01":
        visited_count01,

    "visited_child_count_explore02":
        visited_count02,

    "zero_visit_child_count_explore01":
        zero_count01,

    "zero_visit_child_count_explore02":
        zero_count02,

    "expanded_node_count_explore01":
        expanded01,

    "expanded_node_count_explore02":
        expanded02,

    "terminal_mutation_depth_explore01":
        request01[
            "depth_distribution"
        ],

    "terminal_mutation_depth_explore02":
        request02[
            "depth_distribution"
        ],

    "root_dirichlet_applied_count":
        search02.get(
            "root_dirichlet_applied_count"
        ),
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

(report / "root_action_comparison.json").write_text(
    json.dumps(
        root_comparisons,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "first_mutation_comparison.json").write_text(
    json.dumps(
        first_action_compare,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "request_summary_explore01.json").write_text(
    json.dumps(
        request01,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "request_summary_explore02.json").write_text(
    json.dumps(
        request02,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)


with (
    report / "root_childset_audit.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== DIAGNOSIS ===\n"
    )

    for key in (
        "diagnosis",
        "root_dirichlet_applied_count",
        "common_root_count",
        "only_explore01_root_count",
        "only_explore02_root_count",
        "root_full_action_set_changed_count",
        "root_visited_action_set_changed_count",
        "root_full_and_visited_unchanged_count",
        "first_mutation_action_set_changed_root_count",
        "terminal_identity_sets_identical",
    ):
        handle.write(
            f"{key}={summary[key]}\n"
        )

    handle.write(
        "\n=== CHILD COUNT DISTRIBUTIONS ===\n"
    )

    for key in (
        "full_child_count_explore01",
        "full_child_count_explore02",
        "visited_child_count_explore01",
        "visited_child_count_explore02",
        "zero_visit_child_count_explore01",
        "zero_visit_child_count_explore02",
        "expanded_node_count_explore01",
        "expanded_node_count_explore02",
        "terminal_mutation_depth_explore01",
        "terminal_mutation_depth_explore02",
    ):
        handle.write(
            f"{key}="
            + json.dumps(
                summary[key],
                sort_keys=True,
            )
            + "\n"
        )

    handle.write(
        "\n=== ROOT ACTION SET COMPARISON ===\n"
    )

    for row in root_comparisons:
        handle.write(
            json.dumps(
                row,
                ensure_ascii=False,
                sort_keys=True,
            )
        )
        handle.write("\n")

    handle.write(
        "\n=== SearchNode SOURCE ===\n"
    )

    handle.write(
        class_source(
            puct_path,
            "SearchNode",
        )
    )

    handle.write(
        "\n\n=== RUNNER ROOT DIRICHLET / SEARCH LOOP HITS ===\n"
    )

    runner_lines = gpu_search_path.read_text(
        encoding="utf-8",
        errors="replace",
    ).splitlines()

    for lineno, line in enumerate(
        runner_lines,
        1,
    ):
        if any(
            token in line
            for token in (
                "select_leaf",
                "mix_root_prior_with_dirichlet",
                "tree.expand",
                "tree.backup",
                "inherited_terminal",
                "remaining_budget",
                "terminal_compatible",
            )
        ):
            handle.write(
                f"{lineno:5d}: {line}\n"
            )


print(
    json.dumps(
        {
            "status":
                "PASS",
            "diagnosis":
                diagnosis,
            "root_full_action_set_changed_count":
                full_changed,
            "root_visited_action_set_changed_count":
                visited_changed,
            "first_mutation_action_set_changed_root_count":
                first_action_changed_count,
            "terminal_identity_sets_identical":
                terminal_same,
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
    "DIAGNOSIS",
    data.get(
        "diagnosis"
    ),
)

emit(
    "ROOT_DIRICHLET_APPLIED_COUNT",
    data.get(
        "root_dirichlet_applied_count"
    ),
)

emit(
    "COMMON_ROOT_COUNT",
    data.get(
        "common_root_count"
    ),
)

emit(
    "ROOT_FULL_ACTION_SET_CHANGED_COUNT",
    data.get(
        "root_full_action_set_changed_count"
    ),
)

emit(
    "ROOT_VISITED_ACTION_SET_CHANGED_COUNT",
    data.get(
        "root_visited_action_set_changed_count"
    ),
)

emit(
    "FIRST_MUTATION_ACTION_SET_CHANGED_ROOT_COUNT",
    data.get(
        "first_mutation_action_set_changed_root_count"
    ),
)

emit(
    "TERMINAL_IDENTITY_SETS_IDENTICAL",
    data.get(
        "terminal_identity_sets_identical"
    ),
)

emit(
    "FULL_CHILD_COUNT_EXPLORE01",
    data.get(
        "full_child_count_explore01",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "FULL_CHILD_COUNT_EXPLORE02",
    data.get(
        "full_child_count_explore02",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "ZERO_VISIT_CHILD_COUNT_EXPLORE02",
    data.get(
        "zero_visit_child_count_explore02",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "TERMINAL_MUTATION_DEPTH_EXPLORE02",
    data.get(
        "terminal_mutation_depth_explore02",
        {},
    ),
)
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi


{
  echo "STAGE_117E_R6_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/root_childset_audit.txt"
  echo "ROOT_ACTION_COMPARISON=$REPORT/root_action_comparison.json"
  echo "FIRST_MUTATION_COMPARISON=$REPORT/first_mutation_comparison.json"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
