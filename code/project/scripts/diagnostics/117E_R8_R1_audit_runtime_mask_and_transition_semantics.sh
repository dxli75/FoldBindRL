#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R8-R1
# Runtime Legal/State/Packing Mask Audit + Packing Transition Semantics
#
# 背景
# ----
# 117E-R8 static audit PASS，但 runtime audit 因参数别名未对齐失败。
#
# 真实 loader 参数为：
#
#   packing_seed_root_artifact
#
# 而 Stage03 命令行参数是：
#
#   --packing-root-artifact
#
# R8 初版没有把这两个名称映射起来。
#
# 本脚本修正该审计错误，并直接用 production loader 重建 41 个
# PackingAwarePolicyValueSample。
#
# 同时审计 PackingConstraintTransition.transition：
# 判断它是“真正动态产生新的 packing”还是“仅在已有 packing_alternatives
# 中筛选 next viable packing”。
#
# 本脚本只读：
# - 不运行 GPU
# - 不修改源码
# - 不修改 cache/artifact
# - 不修改 checkpoint / reward / backup / training / promotion
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r8_r1_runtime_mask_semantics_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

for REQUIRED in \
  "$CYCLE/state.json" \
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py" \
  "$PROJECT/src/foldbindrl/model/policy_value_input.py" \
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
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

import ast
import inspect
import json
import statistics
import sys
from collections import Counter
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


def step_artifact(
    state: dict[str, Any],
    step_name: str,
) -> Path:
    result = (
        state.get("steps", {})
        .get(step_name, {})
        .get("result")
    )

    if not isinstance(result, dict):
        raise RuntimeError(
            f"{step_name} has no result"
        )

    raw = result.get("cache_path")

    if not raw:
        raise RuntimeError(
            f"{step_name} has no cache_path"
        )

    path = Path(str(raw)).resolve()

    if not path.is_file():
        raise RuntimeError(
            f"{step_name} artifact absent: {path}"
        )

    return path


def mutation_support(
    mask: np.ndarray,
    sequence: str,
) -> tuple[int, list[dict[str, Any]]]:
    if (
        mask.ndim != 2
        or mask.shape[1] != 20
        or mask.shape[0] != len(sequence)
    ):
        raise RuntimeError(
            f"mask/sequence axes differ: {mask.shape} vs {len(sequence)}"
        )

    actions = []

    for position, current in enumerate(sequence):
        for column, amino_acid in enumerate(aa_order):
            if bool(mask[position, column]) and amino_acid != current:
                actions.append(
                    {
                        "position": position,
                        "from": current,
                        "to": amino_acid,
                    }
                )

    return len(actions), actions


def distribution(values: list[int]) -> dict[str, Any]:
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


def find_transition_source(
    root: Path,
) -> dict[str, Any]:
    matches = []

    for path in sorted(
        (root / "src/foldbindrl").rglob("*.py")
    ):
        source = path.read_text(
            encoding="utf-8",
            errors="replace",
        )

        if "PackingConstraintTransition" not in source:
            continue

        try:
            tree = ast.parse(
                source,
                filename=str(path),
            )
        except SyntaxError:
            continue

        lines = source.splitlines()

        for node in tree.body:
            if not (
                isinstance(node, ast.ClassDef)
                and node.name == "PackingConstraintTransition"
            ):
                continue

            class_start = node.lineno
            class_end = getattr(node, "end_lineno", class_start)

            transition_node = None

            for child in node.body:
                if (
                    isinstance(
                        child,
                        (
                            ast.FunctionDef,
                            ast.AsyncFunctionDef,
                        ),
                    )
                    and child.name == "transition"
                ):
                    transition_node = child
                    break

            transition_source = None

            if transition_node is not None:
                start = transition_node.lineno
                end = getattr(
                    transition_node,
                    "end_lineno",
                    start,
                )

                transition_source = "\n".join(
                    f"{lineno:5d}: {lines[lineno - 1]}"
                    for lineno in range(start, end + 1)
                )

            matches.append(
                {
                    "file": str(path.relative_to(root)),
                    "class_line_start": class_start,
                    "class_line_end": class_end,
                    "transition_source": transition_source,
                }
            )

    if len(matches) != 1:
        raise RuntimeError(
            "expected exactly one PackingConstraintTransition class; "
            f"found {len(matches)}"
        )

    return matches[0]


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

missing_flags = [
    flag
    for flag in required_flags
    if flag not in args
]

if missing_flags:
    raise RuntimeError(
        "Stage03 command missing flags: "
        + ",".join(missing_flags)
    )

loader_signature = inspect.signature(
    load_real_packing_policy_value_samples
)

samples = load_real_packing_policy_value_samples(
    context_artifact=Path(
        args["--context-artifact"]
    ),
    verified_context_artifact=Path(
        args["--verified-context-artifact"]
    ),
    # R8-R1 fix:
    # loader 参数名是 packing_seed_root_artifact，
    # Stage03 CLI 参数名是 --packing-root-artifact。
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


# ---------------------------------------------------------------------------
# Source root sequences and cached packing counts
# ---------------------------------------------------------------------------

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
        "packing feature records invalid"
    )

record_by_root = {
    str(record["root_id"]): record
    for record in records
}

if len(record_by_root) != len(records):
    raise RuntimeError(
        "packing feature root IDs are not unique"
    )


# ---------------------------------------------------------------------------
# Actual Stage03 root child counts
# ---------------------------------------------------------------------------

search_path = step_artifact(
    state,
    "03_gpu3_mcts_search",
)

search = load(search_path)

results = search.get(
    "results",
    [],
)

if not isinstance(results, list):
    raise RuntimeError(
        "Stage03 result inventory invalid"
    )

child_count_by_root = {}

for result in results:
    root_id = str(
        result["root_id"]
    )

    policy = result.get(
        "root_policy_target",
        [],
    )

    if not isinstance(policy, list):
        raise RuntimeError(
            "root_policy_target invalid"
        )

    child_count_by_root[
        root_id
    ] = len(policy)


# ---------------------------------------------------------------------------
# Runtime masks
# ---------------------------------------------------------------------------

rows = []

for sample in samples:
    root_id = str(
        sample.base.root_id
    )

    record = record_by_root.get(
        root_id
    )

    if record is None:
        raise RuntimeError(
            f"packing record absent for root {root_id}"
        )

    sequence = str(
        record["sequence"]
    )

    legal = np.asarray(
        sample.base.encoded.legal_action_mask,
        dtype=bool,
    )

    state_mask = np.asarray(
        sample.base.encoded.state_action_mask,
        dtype=bool,
    )

    packing = np.asarray(
        sample.packing_action_mask,
        dtype=bool,
    )

    binder_valid = np.asarray(
        sample.base.encoded.binder_valid_mask,
        dtype=bool,
    )

    if (
        legal.shape != state_mask.shape
        or legal.shape != packing.shape
    ):
        raise RuntimeError(
            f"mask axes differ for root {root_id}"
        )

    if binder_valid.shape != (
        legal.shape[0],
    ):
        raise RuntimeError(
            f"binder-valid axes differ for root {root_id}"
        )

    effective = (
        state_mask
        & packing
        & binder_valid[:, None]
    )

    legal_count, legal_actions = mutation_support(
        legal,
        sequence,
    )

    state_count, state_actions = mutation_support(
        state_mask,
        sequence,
    )

    packing_count, packing_actions = mutation_support(
        packing,
        sequence,
    )

    effective_count, effective_actions = mutation_support(
        effective,
        sequence,
    )

    current_columns = [
        aa_order.index(residue)
        for residue in sequence
    ]

    legal_current_true_count = sum(
        int(
            legal[position, column]
        )
        for position, column
        in enumerate(current_columns)
    )

    state_current_false_count = sum(
        int(
            not state_mask[position, column]
        )
        for position, column
        in enumerate(current_columns)
    )

    child_count = child_count_by_root.get(
        root_id
    )

    rows.append(
        {
            "root_id": root_id,
            "context_id": sample.base.context_id,
            "scaffold_id": sample.base.scaffold_id,
            "pose_id": sample.base.pose_id,
            "sequence_length": len(sequence),

            "legal_mutation_support_count":
                legal_count,

            "state_mutation_support_count":
                state_count,

            "packing_mutation_support_count":
                packing_count,

            "effective_mutation_support_count":
                effective_count,

            "stage03_root_child_count":
                child_count,

            "legal_current_residue_true_count":
                legal_current_true_count,

            "state_current_residue_false_count":
                state_current_false_count,

            "state_equals_legal_minus_current":
                (
                    state_count
                    == legal_count
                    and state_current_false_count
                    == len(sequence)
                ),

            "packing_equals_stage03_child_count":
                (
                    child_count is not None
                    and packing_count == child_count
                ),

            "effective_equals_stage03_child_count":
                (
                    child_count is not None
                    and effective_count == child_count
                ),

            "packing_to_state_support_fraction":
                (
                    packing_count / state_count
                    if state_count
                    else None
                ),

            "legal_actions":
                legal_actions,

            "state_actions":
                state_actions,

            "packing_actions":
                packing_actions,

            "effective_actions":
                effective_actions,
        }
    )


root_count = len(rows)

legal_counts = [
    row["legal_mutation_support_count"]
    for row in rows
]

state_counts = [
    row["state_mutation_support_count"]
    for row in rows
]

packing_counts = [
    row["packing_mutation_support_count"]
    for row in rows
]

effective_counts = [
    row["effective_mutation_support_count"]
    for row in rows
]

broader_state_root_count = sum(
    1
    for row in rows
    if (
        row["state_mutation_support_count"]
        >
        row["packing_mutation_support_count"]
    )
)

packing_equals_child_count = sum(
    1
    for row in rows
    if row[
        "packing_equals_stage03_child_count"
    ]
)

effective_equals_child_count = sum(
    1
    for row in rows
    if row[
        "effective_equals_stage03_child_count"
    ]
)

state_semantics_verified_count = sum(
    1
    for row in rows
    if row[
        "state_equals_legal_minus_current"
    ]
)

mean_support_fraction = statistics.mean(
    row["packing_to_state_support_fraction"]
    for row in rows
    if row["packing_to_state_support_fraction"]
    is not None
)


# ---------------------------------------------------------------------------
# PackingConstraintTransition semantics
# ---------------------------------------------------------------------------

transition = find_transition_source(
    project
)

transition_source = (
    transition.get(
        "transition_source"
    )
    or ""
)

lower_transition = (
    transition_source.lower()
)

transition_uses_existing_packing_inventory = any(
    token in lower_transition
    for token in (
        "packing_alternatives",
        "viable_packing",
        "packing_fingerprint",
    )
)

transition_rejects_unsupported_action = any(
    token in lower_transition
    for token in (
        "raise",
        "not ",
        "if not",
    )
)

transition_generates_new_rotamers = any(
    token in lower_transition
    for token in (
        "pyrosetta",
        "rotamer library",
        "rotamer_library",
        "repack",
        "packrotamers",
        "generate_rotamer",
    )
)


# ---------------------------------------------------------------------------
# Diagnosis
# ---------------------------------------------------------------------------

if (
    root_count > 0
    and broader_state_root_count == root_count
    and packing_equals_child_count == root_count
    and effective_equals_child_count == root_count
):
    diagnosis = (
        "PACKING_MASK_HARD_CLIPS_BROADER_STATE_ACTION_SPACE"
    )

elif (
    root_count > 0
    and packing_equals_child_count == root_count
):
    diagnosis = (
        "PACKING_MASK_DIRECTLY_DETERMINES_ROOT_BRANCHING"
    )

else:
    diagnosis = (
        "MASK_RELATION_MIXED"
    )


if transition_generates_new_rotamers:
    transition_classification = (
        "DYNAMIC_REPACKING_CAPABLE"
    )

elif transition_uses_existing_packing_inventory:
    transition_classification = (
        "FILTERS_PRECOMPUTED_PACKING_INVENTORY"
    )

else:
    transition_classification = (
        "TRANSITION_SEMANTICS_INCONCLUSIVE"
    )


summary = {
    "status": "PASS",

    "diagnosis":
        diagnosis,

    "transition_classification":
        transition_classification,

    "loader_signature":
        str(loader_signature),

    "runtime_sample_count":
        root_count,

    "broader_state_root_count":
        broader_state_root_count,

    "state_semantics_verified_root_count":
        state_semantics_verified_count,

    "packing_equals_stage03_child_count_root_count":
        packing_equals_child_count,

    "effective_equals_stage03_child_count_root_count":
        effective_equals_child_count,

    "mean_packing_to_state_support_fraction":
        mean_support_fraction,

    "legal_mutation_support":
        distribution(
            legal_counts
        ),

    "state_mutation_support":
        distribution(
            state_counts
        ),

    "packing_mutation_support":
        distribution(
            packing_counts
        ),

    "effective_mutation_support":
        distribution(
            effective_counts
        ),

    "transition_file":
        transition["file"],

    "transition_uses_existing_packing_inventory":
        transition_uses_existing_packing_inventory,

    "transition_rejects_unsupported_action":
        transition_rejects_unsupported_action,

    "transition_generates_new_rotamers":
        transition_generates_new_rotamers,

    "search_artifact":
        str(search_path),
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

(report / "per_root_runtime_masks.json").write_text(
    json.dumps(
        rows,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "packing_transition_source.txt").write_text(
    (
        "FILE="
        + str(
            transition["file"]
        )
        + "\n\n"
        + transition_source
        + "\n"
    ),
    encoding="utf-8",
)

with (
    report
    / "runtime_mask_semantics.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== DIAGNOSIS ===\n"
    )

    for key in (
        "diagnosis",
        "transition_classification",
        "runtime_sample_count",
        "broader_state_root_count",
        "state_semantics_verified_root_count",
        "packing_equals_stage03_child_count_root_count",
        "effective_equals_stage03_child_count_root_count",
        "mean_packing_to_state_support_fraction",
        "transition_file",
        "transition_uses_existing_packing_inventory",
        "transition_rejects_unsupported_action",
        "transition_generates_new_rotamers",
    ):
        handle.write(
            f"{key}={summary[key]}\n"
        )

    handle.write(
        "\n=== SUPPORT DISTRIBUTIONS ===\n"
    )

    for key in (
        "legal_mutation_support",
        "state_mutation_support",
        "packing_mutation_support",
        "effective_mutation_support",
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
        "\n=== FIRST 41 ROOTS ===\n"
    )

    for row in rows[:41]:
        compact = {
            key: value
            for key, value in row.items()
            if key not in (
                "legal_actions",
                "state_actions",
                "packing_actions",
                "effective_actions",
            )
        }

        handle.write(
            json.dumps(
                compact,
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

            "transition_classification":
                transition_classification,

            "runtime_sample_count":
                root_count,

            "broader_state_root_count":
                broader_state_root_count,

            "packing_equals_stage03_child_count_root_count":
                packing_equals_child_count,

            "effective_equals_stage03_child_count_root_count":
                effective_equals_child_count,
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
    "TRANSITION_CLASSIFICATION",
    data.get(
        "transition_classification"
    ),
)

emit(
    "RUNTIME_SAMPLE_COUNT",
    data.get(
        "runtime_sample_count"
    ),
)

emit(
    "BROADER_STATE_ROOT_COUNT",
    data.get(
        "broader_state_root_count"
    ),
)

emit(
    "STATE_SEMANTICS_VERIFIED_ROOT_COUNT",
    data.get(
        "state_semantics_verified_root_count"
    ),
)

emit(
    "PACKING_EQUALS_STAGE03_CHILD_COUNT_ROOT_COUNT",
    data.get(
        "packing_equals_stage03_child_count_root_count"
    ),
)

emit(
    "EFFECTIVE_EQUALS_STAGE03_CHILD_COUNT_ROOT_COUNT",
    data.get(
        "effective_equals_stage03_child_count_root_count"
    ),
)

emit(
    "MEAN_PACKING_TO_STATE_SUPPORT_FRACTION",
    data.get(
        "mean_packing_to_state_support_fraction"
    ),
)

emit(
    "LEGAL_MUTATION_SUPPORT",
    data.get(
        "legal_mutation_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "STATE_MUTATION_SUPPORT",
    data.get(
        "state_mutation_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "PACKING_MUTATION_SUPPORT",
    data.get(
        "packing_mutation_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "EFFECTIVE_MUTATION_SUPPORT",
    data.get(
        "effective_mutation_support",
        {},
    ).get(
        "distribution",
        {},
    ),
)

emit(
    "TRANSITION_GENERATES_NEW_ROTAMERS",
    data.get(
        "transition_generates_new_rotamers"
    ),
)
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi


{
  echo "STAGE_117E_R8_R1_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/runtime_mask_semantics.txt"
  echo "PER_ROOT_MASKS=$REPORT/per_root_runtime_masks.json"
  echo "TRANSITION_SOURCE=$REPORT/packing_transition_source.txt"
  echo "AUDIT_ERROR=$REPORT/audit_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
