#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R7
# Audit Effective Action Mask Bottleneck at the MCTS Root
#
# 背景
# ----
# Stage 117E-R6 已确认：
#
#   ROOT_BRANCH_CONSTRUCTION_UNCHANGED
#   Root Dirichlet applied = 41/41
#   root child count = 1 or 2
#   zero-visit root child count = 0
#   Explore01 / Explore02 terminal identities identical
#
# Root Dirichlet Noise 对 ALL LEGAL EFFECTIVE ACTIONS 产生严格正概率；
# PackingPUCTTree.expand 又会把所有 probability > 0 且 != parent residue
# 的动作加入 candidates，再最多截断到 maximum_branching=16。
#
# 因此，如果一个 root 最终只有 1~2 个 child，
# 则真正送进 Root Dirichlet 的 Effective Action Mask
# 在“非当前残基 mutation action”层面本身极可能只有 1~2 个动作。
#
# 本阶段只读审计：
#
# 1. packing_action_mask 每个 root 有多少 mutation actions；
# 2. legal_action_mask 每个 context 有多少 mutation actions；
# 3. legal AND packing 的 mutation-action 数量；
# 4. 是否与 root child count 精确一致；
# 5. 哪一层 hard mask（硬掩码）是真正的 exploration bottleneck（探索瓶颈）；
# 6. 输出每个 root 被允许的 position / amino-acid mutation。
#
# 本脚本：
# - 不运行 GPU；
# - 不修改任何源码；
# - 不修改 cache/artifact；
# - 不修改 checkpoint/reward/training/promotion。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r7_effective_mask_bottleneck_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

for REQUIRED in \
  "$CYCLE/state.json" \
  "$CYCLE/03_gpu3_mcts_search.json" \
  "$PROJECT/src/foldbindrl/model/policy_value_input.py" \
  "$PROJECT/src/foldbindrl/model/packing_policy_features.py" \
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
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
  "$CYCLE" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import json
import statistics
import sys
from collections import Counter
from pathlib import Path
from typing import Any

import numpy as np

from foldbindrl.model.policy_value_input import AMINO_ACID_ORDER


project = Path(sys.argv[1]).resolve()
cycle = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

aa_order = tuple(
    AMINO_ACID_ORDER
)

aa_to_index = {
    aa: index
    for index, aa
    in enumerate(aa_order)
}


def load(path: Path) -> Any:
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

    raw = result.get(
        "cache_path"
    )

    if not raw:
        raise RuntimeError(
            f"{step_name} has no cache_path"
        )

    path = Path(
        str(raw)
    ).resolve()

    if not path.is_file():
        raise RuntimeError(
            f"{step_name} artifact is absent: {path}"
        )

    return path


def command_value(
    state: dict[str, Any],
    step_name: str,
    flag: str,
) -> str:
    command = (
        state.get("steps", {})
        .get(step_name, {})
        .get("command", [])
    )

    if not isinstance(command, list):
        raise RuntimeError(
            f"{step_name} command is invalid"
        )

    try:
        index = command.index(
            flag
        )
    except ValueError as error:
        raise RuntimeError(
            f"{flag} absent from {step_name} command"
        ) from error

    if index + 1 >= len(command):
        raise RuntimeError(
            f"{flag} has no value"
        )

    return str(
        command[index + 1]
    )


def walk_dicts(
    value: Any,
):
    if isinstance(value, dict):
        yield value
        for child in value.values():
            yield from walk_dicts(
                child
            )
    elif isinstance(value, list):
        for child in value:
            yield from walk_dicts(
                child
            )


def mask_array(
    value: Any,
    *,
    label: str,
) -> np.ndarray:
    array = np.asarray(
        value,
        dtype=bool,
    )

    if (
        array.ndim != 2
        or array.shape[1] != 20
    ):
        raise RuntimeError(
            f"{label} is not Lx20: {array.shape}"
        )

    return array


def reconstruct_root_sequence(
    request: dict[str, Any],
) -> str:
    sequence = list(
        str(
            request["sequence"]
        )
    )

    history = request.get(
        "mutation_history",
        [],
    )

    if not isinstance(history, list):
        raise RuntimeError(
            "mutation_history is invalid"
        )

    for mutation in reversed(
        history
    ):
        if (
            not isinstance(
                mutation,
                list,
            )
            or len(mutation) < 3
        ):
            raise RuntimeError(
                "mutation history record is invalid"
            )

        position = int(
            mutation[0]
        )
        previous = str(
            mutation[1]
        )
        new = str(
            mutation[2]
        )

        if (
            position < 0
            or position >= len(sequence)
        ):
            raise RuntimeError(
                "mutation position is outside sequence"
            )

        if sequence[position] != new:
            raise RuntimeError(
                "terminal sequence and mutation history differ"
            )

        sequence[position] = previous

    return "".join(
        sequence
    )


def mutation_support(
    mask: np.ndarray,
    sequence: str,
) -> tuple[
    int,
    list[dict[str, Any]],
]:
    if mask.shape[0] != len(
        sequence
    ):
        raise RuntimeError(
            "mask and sequence length differ"
        )

    actions = []

    for position, residue in enumerate(
        sequence
    ):
        if residue not in aa_to_index:
            raise RuntimeError(
                f"unsupported root residue: {residue}"
            )

        for column, amino_acid in enumerate(
            aa_order
        ):
            if (
                bool(
                    mask[
                        position,
                        column,
                    ]
                )
                and amino_acid != residue
            ):
                actions.append(
                    {
                        "position":
                            position,
                        "from":
                            residue,
                        "to":
                            amino_acid,
                    }
                )

    return (
        len(actions),
        actions,
    )


state = load(
    cycle / "state.json"
)

search_path = step_artifact(
    state,
    "03_gpu3_mcts_search",
)

search = load(
    search_path
)

packing_feature_path = Path(
    command_value(
        state,
        "03_gpu3_mcts_search",
        "--packing-feature-artifact",
    )
).resolve()

context_path = Path(
    command_value(
        state,
        "03_gpu3_mcts_search",
        "--context-artifact",
    )
).resolve()

verified_context_path = Path(
    command_value(
        state,
        "03_gpu3_mcts_search",
        "--verified-context-artifact",
    )
).resolve()

if not packing_feature_path.is_file():
    raise RuntimeError(
        "packing feature artifact is absent"
    )

if not context_path.is_file():
    raise RuntimeError(
        "context artifact is absent"
    )

if not verified_context_path.is_file():
    raise RuntimeError(
        "verified context artifact is absent"
    )

packing_doc = load(
    packing_feature_path
)

context_doc = load(
    context_path
)

verified_doc = load(
    verified_context_path
)

results = search.get(
    "results",
    [],
)

requests = search.get(
    "terminal_requests",
    [],
)

if not isinstance(
    results,
    list,
):
    raise RuntimeError(
        "search results are invalid"
    )

if not isinstance(
    requests,
    list,
):
    raise RuntimeError(
        "terminal requests are invalid"
    )


# ============================================================================
# 1. Reconstruct root sequence from terminal request + mutation history
# ============================================================================

requests_by_root: dict[
    str,
    list[dict[str, Any]],
] = {}

for request in requests:
    root_id = str(
        request.get(
            "root_id",
            "",
        )
    )

    requests_by_root.setdefault(
        root_id,
        [],
    ).append(
        request
    )

root_sequence: dict[
    str,
    str,
] = {}

for root_id, rows in requests_by_root.items():
    reconstructed = {
        reconstruct_root_sequence(
            row
        )
        for row in rows
    }

    if len(reconstructed) != 1:
        raise RuntimeError(
            "one root reconstructs to multiple initial sequences"
        )

    root_sequence[
        root_id
    ] = next(
        iter(
            reconstructed
        )
    )


# ============================================================================
# 2. Collect root -> context and actual child count
# ============================================================================

root_context: dict[
    str,
    str,
] = {}

root_child_count: dict[
    str,
    int,
] = {}

for result in results:
    root_id = str(
        result.get(
            "root_id",
            "",
        )
    )

    context_id = str(
        result.get(
            "context_id",
            "",
        )
    )

    if not context_id:
        source_requests = requests_by_root.get(
            root_id,
            [],
        )

        if source_requests:
            context_id = str(
                source_requests[0].get(
                    "context_id",
                    "",
                )
            )

    root_context[
        root_id
    ] = context_id

    policy = result.get(
        "root_policy_target",
        [],
    )

    if not isinstance(
        policy,
        list,
    ):
        raise RuntimeError(
            "root_policy_target is invalid"
        )

    root_child_count[
        root_id
    ] = len(
        policy
    )


# ============================================================================
# 3. Packing masks keyed by root_id
# ============================================================================

packing_masks: dict[
    str,
    np.ndarray,
] = {}

packing_record_keys: dict[
    str,
    list[str],
] = {}

for row in walk_dicts(
    packing_doc
):
    if (
        "root_id" in row
        and "packing_action_mask" in row
    ):
        root_id = str(
            row["root_id"]
        )

        array = mask_array(
            row[
                "packing_action_mask"
            ],
            label=(
                "packing_action_mask:"
                + root_id
            ),
        )

        if (
            root_id in packing_masks
            and not np.array_equal(
                packing_masks[
                    root_id
                ],
                array,
            )
        ):
            raise RuntimeError(
                "one root has conflicting packing masks"
            )

        packing_masks[
            root_id
        ] = array

        packing_record_keys[
            root_id
        ] = sorted(
            row.keys()
        )


# ============================================================================
# 4. Legal masks keyed by context_id
#
# Search both generalized context artifact and verified-context artifact.
# Use only records where a context_id and legal_action_mask can be bound.
# ============================================================================

legal_masks: dict[
    str,
    np.ndarray,
] = {}

legal_source: dict[
    str,
    str,
] = {}

for source_name, document in (
    (
        "generalized_context",
        context_doc,
    ),
    (
        "verified_context",
        verified_doc,
    ),
):
    for row in walk_dicts(
        document
    ):
        if (
            "context_id" in row
            and "legal_action_mask" in row
        ):
            context_id = str(
                row["context_id"]
            )

            try:
                array = mask_array(
                    row[
                        "legal_action_mask"
                    ],
                    label=(
                        "legal_action_mask:"
                        + context_id
                    ),
                )
            except Exception:
                continue

            if (
                context_id in legal_masks
                and not np.array_equal(
                    legal_masks[
                        context_id
                    ],
                    array,
                )
            ):
                # Keep the first but record conflict for diagnostics.
                legal_source[
                    context_id
                ] += (
                    "|CONFLICT:"
                    + source_name
                )
                continue

            legal_masks[
                context_id
            ] = array

            legal_source[
                context_id
            ] = source_name


# ============================================================================
# 5. Per-root support decomposition
# ============================================================================

rows = []

packing_support_equals_child_count = 0
effective_support_equals_child_count = 0
legal_support_resolved_count = 0

for root_id in sorted(
    root_child_count
):
    sequence = root_sequence.get(
        root_id
    )

    if sequence is None:
        raise RuntimeError(
            f"root sequence unresolved: {root_id}"
        )

    packing = packing_masks.get(
        root_id
    )

    if packing is None:
        raise RuntimeError(
            f"packing mask unresolved: {root_id}"
        )

    packing_count, packing_actions = (
        mutation_support(
            packing,
            sequence,
        )
    )

    child_count = int(
        root_child_count[
            root_id
        ]
    )

    if packing_count == child_count:
        packing_support_equals_child_count += 1

    context_id = root_context.get(
        root_id,
        "",
    )

    legal = legal_masks.get(
        context_id
    )

    legal_count = None
    legal_actions = None
    effective_count = None
    effective_actions = None

    if (
        legal is not None
        and legal.shape == packing.shape
    ):
        legal_support_resolved_count += 1

        legal_count, legal_actions = (
            mutation_support(
                legal,
                sequence,
            )
        )

        effective = (
            legal
            & packing
        )

        (
            effective_count,
            effective_actions,
        ) = mutation_support(
            effective,
            sequence,
        )

        if effective_count == child_count:
            effective_support_equals_child_count += 1

    rows.append(
        {
            "root_id":
                root_id,

            "context_id":
                context_id,

            "sequence_length":
                len(sequence),

            "child_count":
                child_count,

            "packing_mutation_support_count":
                packing_count,

            "packing_mutation_actions":
                packing_actions,

            "legal_mutation_support_count":
                legal_count,

            "legal_mutation_actions":
                legal_actions,

            "effective_legal_and_packing_mutation_support_count":
                effective_count,

            "effective_mutation_actions":
                effective_actions,

            "packing_support_equals_child_count":
                packing_count
                == child_count,

            "effective_support_equals_child_count":
                (
                    effective_count
                    == child_count
                    if effective_count
                    is not None
                    else None
                ),

            "legal_mask_source":
                legal_source.get(
                    context_id
                ),

            "packing_record_keys":
                packing_record_keys.get(
                    root_id,
                    [],
                ),
        }
    )


# ============================================================================
# 6. Aggregate diagnosis
# ============================================================================

packing_counts = [
    row[
        "packing_mutation_support_count"
    ]
    for row in rows
]

legal_counts = [
    row[
        "legal_mutation_support_count"
    ]
    for row in rows
    if row[
        "legal_mutation_support_count"
    ] is not None
]

effective_counts = [
    row[
        "effective_legal_and_packing_mutation_support_count"
    ]
    for row in rows
    if row[
        "effective_legal_and_packing_mutation_support_count"
    ] is not None
]

child_counts = [
    row[
        "child_count"
    ]
    for row in rows
]

root_count = len(
    rows
)

packing_bottleneck_confirmed = (
    root_count > 0
    and packing_support_equals_child_count
    == root_count
)

effective_match_confirmed = (
    legal_support_resolved_count > 0
    and effective_support_equals_child_count
    == legal_support_resolved_count
)

if (
    packing_bottleneck_confirmed
    and (
        not legal_counts
        or (
            statistics.mean(
                legal_counts
            )
            > statistics.mean(
                packing_counts
            )
        )
    )
):
    diagnosis = (
        "PACKING_ACTION_MASK_IS_ROOT_EXPLORATION_BOTTLENECK"
    )

elif effective_match_confirmed:
    diagnosis = (
        "EFFECTIVE_HARD_MASK_LIMITS_ROOT_EXPLORATION"
    )

else:
    diagnosis = (
        "MASK_BOTTLENECK_NOT_FULLY_RESOLVED"
    )


def dist(
    values: list[int],
):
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
                statistics.mean(
                    values
                )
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


summary = {
    "status":
        "PASS",

    "diagnosis":
        diagnosis,

    "root_count":
        root_count,

    "packing_mask_root_count":
        len(
            packing_masks
        ),

    "legal_mask_context_count":
        len(
            legal_masks
        ),

    "legal_support_resolved_root_count":
        legal_support_resolved_count,

    "packing_support_equals_child_count_root_count":
        packing_support_equals_child_count,

    "effective_support_equals_child_count_root_count":
        effective_support_equals_child_count,

    "packing_bottleneck_confirmed":
        packing_bottleneck_confirmed,

    "effective_support_match_confirmed":
        effective_match_confirmed,

    "root_child_count":
        dist(
            child_counts
        ),

    "packing_mutation_support_count":
        dist(
            packing_counts
        ),

    "legal_mutation_support_count":
        dist(
            legal_counts
        ),

    "effective_mutation_support_count":
        dist(
            effective_counts
        ),

    "packing_feature_artifact":
        str(
            packing_feature_path
        ),

    "context_artifact":
        str(
            context_path
        ),

    "verified_context_artifact":
        str(
            verified_context_path
        ),

    "search_artifact":
        str(
            search_path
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

(report / "per_root_mask_support.json").write_text(
    json.dumps(
        rows,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)


with (
    report
    / "effective_mask_bottleneck.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== DIAGNOSIS ===\n"
    )

    for key in (
        "diagnosis",
        "root_count",
        "packing_mask_root_count",
        "legal_mask_context_count",
        "legal_support_resolved_root_count",
        "packing_support_equals_child_count_root_count",
        "effective_support_equals_child_count_root_count",
        "packing_bottleneck_confirmed",
        "effective_support_match_confirmed",
    ):
        handle.write(
            f"{key}={summary[key]}\n"
        )

    handle.write(
        "\n=== SUPPORT DISTRIBUTIONS ===\n"
    )

    for key in (
        "root_child_count",
        "packing_mutation_support_count",
        "legal_mutation_support_count",
        "effective_mutation_support_count",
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
        "\n=== PER ROOT ===\n"
    )

    for row in rows:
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
            "status":
                "PASS",
            "diagnosis":
                diagnosis,
            "root_count":
                root_count,
            "packing_support_equals_child_count_root_count":
                packing_support_equals_child_count,
            "legal_support_resolved_root_count":
                legal_support_resolved_count,
            "effective_support_equals_child_count_root_count":
                effective_support_equals_child_count,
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
    "ROOT_COUNT",
    data.get(
        "root_count"
    ),
)

emit(
    "PACKING_SUPPORT_EQUALS_CHILD_COUNT_ROOT_COUNT",
    data.get(
        "packing_support_equals_child_count_root_count"
    ),
)

emit(
    "LEGAL_SUPPORT_RESOLVED_ROOT_COUNT",
    data.get(
        "legal_support_resolved_root_count"
    ),
)

emit(
    "EFFECTIVE_SUPPORT_EQUALS_CHILD_COUNT_ROOT_COUNT",
    data.get(
        "effective_support_equals_child_count_root_count"
    ),
)

emit(
    "ROOT_CHILD_COUNT",
    data.get(
        "root_child_count",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "PACKING_MUTATION_SUPPORT_COUNT",
    data.get(
        "packing_mutation_support_count",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "LEGAL_MUTATION_SUPPORT_COUNT",
    data.get(
        "legal_mutation_support_count",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "EFFECTIVE_MUTATION_SUPPORT_COUNT",
    data.get(
        "effective_mutation_support_count",
        {},
    ).get(
        "distribution",
        {},
    ),
)
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi


{
  echo "STAGE_117E_R7_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/effective_mask_bottleneck.txt"
  echo "PER_ROOT_MASK_SUPPORT=$REPORT/per_root_mask_support.json"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
