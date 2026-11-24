#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R9
# Audit Safe Context-wide Packing Re-entry Capacity
#
# 背景
# ----
# Stage 117E-R8-R1 已确认：
#
#   PACKING_MASK_HARD_CLIPS_BROADER_STATE_ACTION_SPACE
#   state/legal mutation support ≈ 862-942 / root
#   current packing mutation support = 1-2 / root
#   PackingConstraintTransition 只过滤 precomputed packing inventory
#   transition 不生成新 rotamer
#
# 因此不能直接移除 packing_action_mask：
# transition 对 inventory 外动作会直接拒绝。
#
# 但在实现真正的 on-demand repacking（按需重打包）之前，
# 还需要回答一个更窄的问题：
#
#   当前 root 的 viable_packing_fingerprints 很窄，
#   但 verified context 本身的全部 packing_alternatives
#   是否已经包含大量“与当前序列其余位置兼容”的候选？
#
# 如果有，那么可以先做：
#
#   current viable inventory
#       -> context-wide safe re-entry
#       -> transition-time exact compatibility filter
#
# 而不必立即引入新的 rotamer generator。
#
# 本阶段只读审计三层 action support：
#
# 1. CURRENT_VIABLE_SUPPORT
#    当前 root.viable_packing_fingerprints 支持的动作。
#
# 2. CONTEXT_RAW_SUPPORT
#    verified context 全部 packing alternatives 中，
#    任何 alternative 曾显式赋值过的合法 mutation。
#
# 3. SAFE_CONTEXT_REENTRY_SUPPORT
#    对一个候选 mutation (position -> amino_acid)，
#    至少存在一个 context packing alternative：
#
#      a) 该 alternative 在 position 上赋值为目标 amino acid；
#      b) alternative 的其它已赋值位置全部与当前 sequence 一致；
#      c) position 不是 committed rotamer position；
#      d) action 仍满足 state_action_mask。
#
# 这相当于“单步 mutation 后可安全重新进入的预计算 packing inventory”。
#
# 分类：
#
# CONTEXT_REENTRY_EXPANDS_ALL_ROOTS
# CONTEXT_REENTRY_EXPANDS_PARTIAL_ROOTS
# CONTEXT_REENTRY_DOES_NOT_EXPAND
#
# 安全：
# - READ ONLY
# - CPU only
# - 不修改 production source
# - 不修改 cache/artifact
# - 不修改 checkpoint/reward/backup/training/promotion
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r9_context_reentry_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

for REQUIRED in \
  "$CYCLE/state.json" \
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py" \
  "$PROJECT/src/foldbindrl/context/rotamer_verified.py"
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

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$CYCLE" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import json
import math
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

import numpy as np

from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.model.policy_value_input import AMINO_ACID_ORDER


project = Path(sys.argv[1]).resolve()
cycle = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

aa_order = tuple(AMINO_ACID_ORDER)


def load(path: Path) -> Any:
    return json.loads(
        path.read_text(
            encoding="utf-8",
        )
    )


def command_map(
    state: dict[str, Any],
    step_name: str,
) -> dict[str, str]:
    command = (
        state.get("steps", {})
        .get(step_name, {})
        .get("command", [])
    )

    if not isinstance(command, list):
        raise RuntimeError(
            f"{step_name} command is invalid"
        )

    result: dict[str, str] = {}

    index = 0

    while index < len(command):
        token = str(command[index])

        if token.startswith("--") and index + 1 < len(command):
            value = str(command[index + 1])

            if not value.startswith("--"):
                result[token] = value
                index += 2
                continue

        index += 1

    return result


def assignment_map(
    alternative: dict[str, Any],
    length: int,
) -> dict[int, str]:
    values = alternative.get(
        "assignments",
        [],
    )

    if not isinstance(values, list):
        raise RuntimeError(
            "packing alternative assignments are invalid"
        )

    result: dict[int, str] = {}

    for value in values:
        position = int(
            value["residue_index_zero_based"]
        )
        amino_acid = str(
            value["amino_acid"]
        )

        if (
            position < 0
            or position >= length
            or amino_acid not in aa_order
        ):
            raise RuntimeError(
                "packing assignment is outside sequence contract"
            )

        if (
            position in result
            and result[position] != amino_acid
        ):
            raise RuntimeError(
                "packing alternative assigns one position twice"
            )

        result[position] = amino_acid

    return result


def mask_action_set(
    mask: np.ndarray,
    sequence: str,
    committed_positions: set[int],
) -> set[tuple[int, str]]:
    if (
        mask.ndim != 2
        or mask.shape != (
            len(sequence),
            20,
        )
    ):
        raise RuntimeError(
            "action mask shape differs from sequence"
        )

    result = set()

    for position, current in enumerate(sequence):
        if position in committed_positions:
            continue

        for column, amino_acid in enumerate(aa_order):
            if (
                bool(mask[position, column])
                and amino_acid != current
            ):
                result.add(
                    (
                        position,
                        amino_acid,
                    )
                )

    return result


def distribution(
    values: list[int],
) -> dict[str, Any]:
    if not values:
        return {
            "count": 0,
            "min": None,
            "max": None,
            "mean": None,
            "distribution": {},
        }

    return {
        "count": len(values),
        "min": min(values),
        "max": max(values),
        "mean": statistics.mean(values),
        "distribution": dict(
            sorted(
                Counter(values).items()
            )
        ),
    }


state = load(
    cycle / "state.json"
)

args = command_map(
    state,
    "03_gpu3_mcts_search",
)

required_flags = (
    "--context-artifact",
    "--verified-context-artifact",
    "--packing-root-artifact",
    "--packing-feature-artifact",
    "--field-artifact",
    "--scaffold-root",
)

missing = [
    flag
    for flag in required_flags
    if flag not in args
]

if missing:
    raise RuntimeError(
        "Stage03 command missing flags: "
        + ",".join(missing)
    )


samples = load_real_packing_policy_value_samples(
    context_artifact=Path(
        args["--context-artifact"]
    ),
    verified_context_artifact=Path(
        args["--verified-context-artifact"]
    ),
    packing_seed_root_artifact=Path(
        args["--packing-root-artifact"]
    ),
    packing_feature_artifact=Path(
        args["--packing-feature-artifact"]
    ),
    field_artifact=Path(
        args["--field-artifact"]
    ),
    scaffold_root=Path(
        args["--scaffold-root"]
    ),
    sample_limit=0,
)

if not samples:
    raise RuntimeError(
        "production loader returned no samples"
    )


verified_doc = load(
    Path(
        args["--verified-context-artifact"]
    ).resolve()
)

verified_contexts = verified_doc.get(
    "contexts",
    [],
)

if not isinstance(
    verified_contexts,
    list,
):
    raise RuntimeError(
        "verified context inventory is invalid"
    )

verified_by_id = {
    str(value["context_id"]):
        value
    for value in verified_contexts
}

if len(verified_by_id) != len(verified_contexts):
    raise RuntimeError(
        "verified context IDs are not unique"
    )


packing_feature_doc = load(
    Path(
        args["--packing-feature-artifact"]
    ).resolve()
)

records = packing_feature_doc.get(
    "records",
    [],
)

if not isinstance(records, list):
    raise RuntimeError(
        "packing feature record inventory is invalid"
    )

record_by_root = {
    str(value["root_id"]):
        value
    for value in records
}

if len(record_by_root) != len(records):
    raise RuntimeError(
        "packing feature root IDs are not unique"
    )


rows = []

for sample in samples:
    root_id = str(
        sample.base.root_id
    )

    context_id = str(
        sample.base.context_id
    )

    record = record_by_root.get(
        root_id
    )

    context = verified_by_id.get(
        context_id
    )

    if record is None:
        raise RuntimeError(
            f"packing feature record missing for root {root_id}"
        )

    if context is None:
        raise RuntimeError(
            f"verified context missing for root {root_id}"
        )

    sequence = str(
        record["sequence"]
    )

    length = len(sequence)

    state_mask = np.asarray(
        sample.base.encoded.state_action_mask,
        dtype=bool,
    )

    current_packing_mask = np.asarray(
        sample.packing_action_mask,
        dtype=bool,
    )

    if (
        state_mask.shape != (length, 20)
        or current_packing_mask.shape != (length, 20)
    ):
        raise RuntimeError(
            f"root {root_id} mask axes differ"
        )

    committed_positions = {
        int(value[0])
        for value in record.get(
            "rotamer_assignments",
            [],
        )
    }

    state_actions = mask_action_set(
        state_mask,
        sequence,
        committed_positions,
    )

    current_actions = mask_action_set(
        current_packing_mask,
        sequence,
        committed_positions,
    )

    alternatives = context.get(
        "packing_alternatives",
        [],
    )

    if not isinstance(
        alternatives,
        list,
    ) or not alternatives:
        raise RuntimeError(
            f"context {context_id} has no packing alternatives"
        )

    alternative_maps = {}

    for alternative in alternatives:
        fingerprint = str(
            alternative["packing_fingerprint"]
        )

        if fingerprint in alternative_maps:
            raise RuntimeError(
                f"context {context_id} has duplicate packing fingerprint"
            )

        alternative_maps[
            fingerprint
        ] = assignment_map(
            alternative,
            length,
        )

    current_viable = tuple(
        str(value)
        for value in record[
            "viable_packing_fingerprints"
        ]
    )

    if any(
        fingerprint not in alternative_maps
        for fingerprint in current_viable
    ):
        raise RuntimeError(
            f"root {root_id} viable packing escapes verified context"
        )

    # -----------------------------------------------------------------------
    # Context raw support:
    # any precomputed context alternative explicitly assigns target AA at pos.
    # -----------------------------------------------------------------------

    raw_supporting: dict[
        tuple[int, str],
        set[str],
    ] = defaultdict(set)

    # -----------------------------------------------------------------------
    # Safe re-entry support:
    # the target position may change, but every OTHER assigned residue in the
    # alternative must already agree with the current sequence.
    # -----------------------------------------------------------------------

    safe_supporting: dict[
        tuple[int, str],
        set[str],
    ] = defaultdict(set)

    for fingerprint, assignments in alternative_maps.items():
        for position, amino_acid in assignments.items():
            if position in committed_positions:
                continue

            action = (
                position,
                amino_acid,
            )

            if action not in state_actions:
                continue

            raw_supporting[
                action
            ].add(
                fingerprint
            )

            compatible_elsewhere = all(
                (
                    index == position
                    or sequence[index] == expected
                )
                for index, expected
                in assignments.items()
            )

            if compatible_elsewhere:
                safe_supporting[
                    action
                ].add(
                    fingerprint
                )

    raw_actions = set(
        raw_supporting
    )

    safe_actions = set(
        safe_supporting
    )

    if not current_actions.issubset(
        safe_actions
    ):
        missing_current = sorted(
            current_actions
            - safe_actions
        )

        raise RuntimeError(
            "current viable packing actions are not a subset "
            f"of safe context re-entry actions for root {root_id}: "
            f"{missing_current[:5]}"
        )

    newly_recoverable = (
        safe_actions
        - current_actions
    )

    support_factor = (
        len(safe_actions)
        / len(current_actions)
        if current_actions
        else math.inf
    )

    state_coverage = (
        len(safe_actions)
        / len(state_actions)
        if state_actions
        else 0.0
    )

    rows.append(
        {
            "root_id":
                root_id,

            "context_id":
                context_id,

            "scaffold_id":
                sample.base.scaffold_id,

            "pose_id":
                sample.base.pose_id,

            "sequence_length":
                length,

            "context_packing_alternative_count":
                len(
                    alternative_maps
                ),

            "current_viable_packing_count":
                len(
                    current_viable
                ),

            "committed_position_count":
                len(
                    committed_positions
                ),

            "state_action_support_count":
                len(
                    state_actions
                ),

            "current_viable_support_count":
                len(
                    current_actions
                ),

            "context_raw_support_count":
                len(
                    raw_actions
                ),

            "safe_context_reentry_support_count":
                len(
                    safe_actions
                ),

            "newly_recoverable_action_count":
                len(
                    newly_recoverable
                ),

            "safe_reentry_to_current_factor":
                support_factor,

            "safe_reentry_to_state_coverage":
                state_coverage,

            "safe_reentry_ge_16":
                len(
                    safe_actions
                ) >= 16,

            "safe_reentry_expands_current":
                len(
                    safe_actions
                ) > len(
                    current_actions
                ),

            "newly_recoverable_examples":
                [
                    {
                        "position":
                            position,
                        "from":
                            sequence[position],
                        "to":
                            amino_acid,

                        "supporting_fingerprint_count":
                            len(
                                safe_supporting[
                                    (
                                        position,
                                        amino_acid,
                                    )
                                ]
                            ),
                    }
                    for position, amino_acid
                    in sorted(
                        newly_recoverable
                    )[:20]
                ],
        }
    )


root_count = len(
    rows
)

expanded_root_count = sum(
    int(
        row[
            "safe_reentry_expands_current"
        ]
    )
    for row in rows
)

ge16_root_count = sum(
    int(
        row[
            "safe_reentry_ge_16"
        ]
    )
    for row in rows
)

current_counts = [
    int(
        row[
            "current_viable_support_count"
        ]
    )
    for row in rows
]

raw_counts = [
    int(
        row[
            "context_raw_support_count"
        ]
    )
    for row in rows
]

safe_counts = [
    int(
        row[
            "safe_context_reentry_support_count"
        ]
    )
    for row in rows
]

recovered_counts = [
    int(
        row[
            "newly_recoverable_action_count"
        ]
    )
    for row in rows
]

factors = [
    float(
        row[
            "safe_reentry_to_current_factor"
        ]
    )
    for row in rows
    if math.isfinite(
        float(
            row[
                "safe_reentry_to_current_factor"
            ]
        )
    )
]

coverages = [
    float(
        row[
            "safe_reentry_to_state_coverage"
        ]
    )
    for row in rows
]


if root_count > 0 and expanded_root_count == root_count:
    classification = (
        "CONTEXT_REENTRY_EXPANDS_ALL_ROOTS"
    )

elif expanded_root_count > 0:
    classification = (
        "CONTEXT_REENTRY_EXPANDS_PARTIAL_ROOTS"
    )

else:
    classification = (
        "CONTEXT_REENTRY_DOES_NOT_EXPAND"
    )


summary = {
    "status":
        "PASS",

    "classification":
        classification,

    "root_count":
        root_count,

    "expanded_root_count":
        expanded_root_count,

    "safe_reentry_ge_16_root_count":
        ge16_root_count,

    "current_viable_support":
        distribution(
            current_counts
        ),

    "context_raw_support":
        distribution(
            raw_counts
        ),

    "safe_context_reentry_support":
        distribution(
            safe_counts
        ),

    "newly_recoverable_action_count":
        distribution(
            recovered_counts
        ),

    "mean_safe_reentry_to_current_factor":
        (
            statistics.mean(
                factors
            )
            if factors
            else None
        ),

    "mean_safe_reentry_to_state_coverage":
        (
            statistics.mean(
                coverages
            )
            if coverages
            else None
        ),

    "maximum_branching_reference":
        16,

    "safe_reentry_semantics":
        (
            "ACTION_IS_STATE_LEGAL_AND_NOT_COMMITTED_AND_AT_LEAST_ONE_"
            "CONTEXT_PACKING_ALTERNATIVE_ASSIGNS_TARGET_AA_WHILE_ALL_"
            "OTHER_ASSIGNED_POSITIONS_MATCH_CURRENT_SEQUENCE"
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

(report / "per_root_context_reentry.json").write_text(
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
    / "context_reentry_audit.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== SUMMARY ===\n"
    )

    for key in (
        "classification",
        "root_count",
        "expanded_root_count",
        "safe_reentry_ge_16_root_count",
        "mean_safe_reentry_to_current_factor",
        "mean_safe_reentry_to_state_coverage",
        "maximum_branching_reference",
        "safe_reentry_semantics",
    ):
        handle.write(
            f"{key}={summary[key]}\n"
        )

    handle.write(
        "\n=== SUPPORT DISTRIBUTIONS ===\n"
    )

    for key in (
        "current_viable_support",
        "context_raw_support",
        "safe_context_reentry_support",
        "newly_recoverable_action_count",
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

            "classification":
                classification,

            "root_count":
                root_count,

            "expanded_root_count":
                expanded_root_count,

            "safe_reentry_ge_16_root_count":
                ge16_root_count,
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


def emit(
    key,
    value,
):
    if isinstance(
        value,
        bool,
    ):
        value = str(
            value
        ).lower()

    elif isinstance(
        value,
        dict,
    ):
        value = json.dumps(
            value,
            sort_keys=True,
            separators=(",", ":"),
        )

    print(
        f"{key}={value}"
    )


emit(
    "CLASSIFICATION",
    data.get(
        "classification"
    ),
)

emit(
    "ROOT_COUNT",
    data.get(
        "root_count"
    ),
)

emit(
    "EXPANDED_ROOT_COUNT",
    data.get(
        "expanded_root_count"
    ),
)

emit(
    "SAFE_REENTRY_GE_16_ROOT_COUNT",
    data.get(
        "safe_reentry_ge_16_root_count"
    ),
)

emit(
    "CURRENT_VIABLE_SUPPORT",
    data.get(
        "current_viable_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "CONTEXT_RAW_SUPPORT",
    data.get(
        "context_raw_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "SAFE_CONTEXT_REENTRY_SUPPORT",
    data.get(
        "safe_context_reentry_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "NEWLY_RECOVERABLE_ACTION_COUNT",
    data.get(
        "newly_recoverable_action_count",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "MEAN_SAFE_REENTRY_TO_CURRENT_FACTOR",
    data.get(
        "mean_safe_reentry_to_current_factor"
    ),
)

emit(
    "MEAN_SAFE_REENTRY_TO_STATE_COVERAGE",
    data.get(
        "mean_safe_reentry_to_state_coverage"
    ),
)
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi


{
  echo "STAGE_117E_R9_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/context_reentry_audit.txt"
  echo "PER_ROOT_REENTRY=$REPORT/per_root_context_reentry.json"
  echo "AUDIT_ERROR=$REPORT/audit_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
