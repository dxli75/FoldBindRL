#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R8
# Audit Legal-mask Provenance and Packing-mask Semantics
#
# 目的
# ----
# Stage 117E-R7 已确认：
#
#   PACKING_ACTION_MASK_IS_ROOT_EXPLORATION_BOTTLENECK
#   41/41 root 的 packing mutation support 与 root child count 完全一致
#   每个 root 仅 1-2 个 mutation actions
#
# 但 R7 没有解析出 legal_action_mask 的真实来源：
#
#   LEGAL_SUPPORT_RESOLVED_ROOT_COUNT=0
#
# 因此现在不能直接放宽 packing_action_mask。
# 必须先确认 production runtime（生产运行时）中的：
#
#   legal_action_mask
#       -> state_action_mask
#       -> packing_action_mask
#       -> effective_action_mask
#
# 的真实 provenance（来源）和语义。
#
# 本脚本做两层审计：
#
# A. Static provenance audit（静态来源审计）
#    - PolicyValueInput / PolicyValueInputEncoder
#    - load_real_packing_policy_value_samples
#    - PackingPolicyFeatureEncoder
#    - DynamicPackingSampleEncoder / packing transition
#    - 所有 legal/state/packing mask 相关函数
#
# B. Runtime sample audit（运行时样本审计，CPU-only）
#    - 用 Stage03 同一组 artifact 重建真实 PackingAwarePolicyValueSample
#    - 直接读取：
#        sample.base.encoded.state_action_mask
#        sample.packing_action_mask
#        sample.base.encoded.binder_valid_mask
#    - 尽可能恢复 root sequence
#    - 统计 mutation support
#
# 安全：
# - READ ONLY（只读）
# - 不运行 GPU
# - 不修改 production source
# - 不修改 cache / artifact
# - 不修改 checkpoint / reward / backup / training / promotion
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r8_mask_semantics_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
STATIC_RC=-1
RUNTIME_RC=-1

for REQUIRED in \
  "$CYCLE/state.json" \
  "$PROJECT/src/foldbindrl/model/policy_value_input.py" \
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py" \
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


# ============================================================================
# A. Static provenance audit
# ============================================================================

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$REPORT" <<'PY_STATIC' \
  > "$REPORT/static_stdout.log" \
  2> "$REPORT/static_stderr.log"

from __future__ import annotations

import ast
import json
import sys
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
report = Path(sys.argv[2]).resolve()

files = {
    "policy_value_input":
        project / "src/foldbindrl/model/policy_value_input.py",

    "packing_aware_policy_value":
        project / "src/foldbindrl/model/packing_aware_policy_value.py",

    "packing_policy_features":
        project / "src/foldbindrl/model/packing_policy_features.py",

    "packing_puct_executor":
        project / "src/foldbindrl/mcts/packing_puct_executor.py",
}

tokens = (
    "legal_action_mask",
    "state_action_mask",
    "packing_action_mask",
    "effective_mask",
    "binder_valid_mask",
    "packing_supported_action_count",
    "viable_packing_fingerprints",
    "terminal_compatible_packing_fingerprints",
    "rotamer_assignments",
    "packing alternatives",
    "packing_alternatives",
    "transition(",
)


def relevant_functions(
    path: Path,
) -> list[dict[str, Any]]:
    source = path.read_text(
        encoding="utf-8",
        errors="replace",
    )

    lines = source.splitlines()

    tree = ast.parse(
        source,
        filename=str(path),
    )

    parents: dict[int, str] = {}

    for node in tree.body:
        if isinstance(node, ast.ClassDef):
            for child in node.body:
                if isinstance(
                    child,
                    (
                        ast.FunctionDef,
                        ast.AsyncFunctionDef,
                    ),
                ):
                    parents[id(child)] = node.name

    rows = []

    for node in ast.walk(tree):
        if not isinstance(
            node,
            (
                ast.FunctionDef,
                ast.AsyncFunctionDef,
            ),
        ):
            continue

        start = node.lineno
        end = getattr(
            node,
            "end_lineno",
            start,
        )

        raw = "\n".join(
            lines[
                start - 1:end
            ]
        )

        matched = [
            token
            for token in tokens
            if token.lower()
            in raw.lower()
        ]

        if not matched:
            continue

        rows.append(
            {
                "class":
                    parents.get(
                        id(node)
                    ),

                "function":
                    node.name,

                "line_start":
                    start,

                "line_end":
                    end,

                "matched_tokens":
                    matched,

                "source":
                    "\n".join(
                        f"{lineno:5d}: {lines[lineno - 1]}"
                        for lineno
                        in range(
                            start,
                            end + 1,
                        )
                    ),
            }
        )

    rows.sort(
        key=lambda row: (
            row["line_start"],
            row["function"],
        )
    )

    return rows


inventory = {
    name:
        relevant_functions(
            path
        )
    for name, path
    in files.items()
}

document = {
    "status":
        "PASS",

    "files":
        {
            key:
                str(
                    value.relative_to(
                        project
                    )
                )
            for key, value
            in files.items()
        },

    "relevant_functions":
        inventory,
}

(report / "static_provenance.json").write_text(
    json.dumps(
        document,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

with (
    report / "static_provenance.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== MASK PROVENANCE SOURCE ===\n"
    )

    for name in (
        "policy_value_input",
        "packing_aware_policy_value",
        "packing_policy_features",
        "packing_puct_executor",
    ):
        handle.write(
            f"\n=== {name} ===\n"
        )

        for row in inventory[name]:
            handle.write(
                "\n"
                + row["source"]
                + "\n"
            )


print(
    json.dumps(
        {
            "status":
                "PASS",

            "function_hit_counts":
                {
                    key:
                        len(value)
                    for key, value
                    in inventory.items()
                },
        },
        ensure_ascii=False,
        sort_keys=True,
    )
)
PY_STATIC

  STATIC_RC=$?

  if [ "$STATIC_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi


# ============================================================================
# B. Runtime sample audit
# ============================================================================

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$CYCLE" \
  "$REPORT" <<'PY_RUNTIME' \
  > "$REPORT/runtime_stdout.log" \
  2> "$REPORT/runtime_stderr.log"

from __future__ import annotations

import dataclasses
import inspect
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

import numpy as np

from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.model.policy_value_input import (
    AMINO_ACID_ORDER,
)

project = Path(sys.argv[1]).resolve()
cycle = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

aa_order = tuple(
    AMINO_ACID_ORDER
)

aa_to_index = {
    amino_acid:
        index
    for index, amino_acid
    in enumerate(
        aa_order
    )
}


def load(
    path: Path,
) -> Any:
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

    if not isinstance(
        command,
        list,
    ):
        raise RuntimeError(
            "Stage03 command is invalid"
        )

    result = {}

    index = 0

    while index < len(
        command
    ):
        token = str(
            command[index]
        )

        if (
            token.startswith("--")
            and index + 1
            < len(command)
        ):
            value = str(
                command[
                    index + 1
                ]
            )

            if not value.startswith(
                "--"
            ):
                result[token] = value
                index += 2
                continue

        index += 1

    return result


def walk_dicts(
    value: Any,
):
    if isinstance(
        value,
        dict,
    ):
        yield value

        for child in value.values():
            yield from walk_dicts(
                child
            )

    elif isinstance(
        value,
        list,
    ):
        for child in value:
            yield from walk_dicts(
                child
            )


def object_children(
    value: Any,
):
    if dataclasses.is_dataclass(
        value
    ):
        for field in dataclasses.fields(
            value
        ):
            try:
                yield (
                    field.name,
                    getattr(
                        value,
                        field.name,
                    ),
                )
            except Exception:
                pass

    if isinstance(
        value,
        dict,
    ):
        for key, child in value.items():
            yield (
                str(key),
                child,
            )

    slots = getattr(
        type(value),
        "__slots__",
        (),
    )

    if isinstance(
        slots,
        str,
    ):
        slots = (
            slots,
        )

    for name in slots:
        try:
            yield (
                str(name),
                getattr(
                    value,
                    name,
                ),
            )
        except Exception:
            pass


def find_named_strings(
    root: Any,
    target_fragments: tuple[str, ...],
    *,
    max_depth: int = 5,
) -> list[
    tuple[str, str]
]:
    found = []
    seen = set()

    def recurse(
        value: Any,
        path: str,
        depth: int,
    ):
        if depth > max_depth:
            return

        identity = id(
            value
        )

        if identity in seen:
            return

        if isinstance(
            value,
            (
                str,
                bytes,
                int,
                float,
                bool,
                type(None),
            ),
        ):
            return

        seen.add(
            identity
        )

        for name, child in object_children(
            value
        ):
            child_path = (
                f"{path}.{name}"
                if path
                else name
            )

            lower = name.lower()

            if (
                isinstance(
                    child,
                    str,
                )
                and any(
                    fragment
                    in lower
                    for fragment
                    in target_fragments
                )
            ):
                found.append(
                    (
                        child_path,
                        child,
                    )
                )

            recurse(
                child,
                child_path,
                depth + 1,
            )

    recurse(
        root,
        "",
        0,
    )

    return found


def find_sequence(
    sample: Any,
    length: int,
) -> str | None:
    pattern = re.compile(
        r"^[ACDEFGHIKLMNPQRSTVWY]+$"
    )

    seen = set()

    def recurse(
        value: Any,
        depth: int,
    ) -> str | None:
        if depth > 5:
            return None

        if isinstance(
            value,
            str,
        ):
            if (
                len(value) == length
                and pattern.fullmatch(
                    value
                )
            ):
                return value

            return None

        if isinstance(
            value,
            (
                bytes,
                int,
                float,
                bool,
                type(None),
            ),
        ):
            return None

        identity = id(
            value
        )

        if identity in seen:
            return None

        seen.add(
            identity
        )

        for _, child in object_children(
            value
        ):
            result = recurse(
                child,
                depth + 1,
            )

            if result is not None:
                return result

        return None

    return recurse(
        sample,
        0,
    )


def mutation_support(
    mask: np.ndarray,
    sequence: str,
) -> int:
    if (
        mask.ndim != 2
        or mask.shape[1] != 20
        or mask.shape[0]
        != len(sequence)
    ):
        raise RuntimeError(
            "mask/sequence axes differ"
        )

    count = 0

    for position, residue in enumerate(
        sequence
    ):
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
                and amino_acid
                != residue
            ):
                count += 1

    return count


state = load(
    cycle / "state.json"
)

args = command_map(
    state,
    "03_gpu3_mcts_search",
)

signature = inspect.signature(
    load_real_packing_policy_value_samples
)

signature_text = str(
    signature
)

parameter_names = list(
    signature.parameters
)

command_aliases = {
    "project_root":
        project,

    "context_artifact":
        args.get(
            "--context-artifact"
        ),

    "source_context_artifact":
        args.get(
            "--context-artifact"
        ),

    "verified_context_artifact":
        args.get(
            "--verified-context-artifact"
        ),

    "packing_root_artifact":
        args.get(
            "--packing-root-artifact"
        ),

    "packing_feature_artifact":
        args.get(
            "--packing-feature-artifact"
        ),

    "field_artifact":
        args.get(
            "--field-artifact"
        ),

    "scaffold_root":
        args.get(
            "--scaffold-root"
        ),
}

kwargs = {}
unresolved_required = []

for name, parameter in signature.parameters.items():
    if name in command_aliases:
        raw = command_aliases[
            name
        ]

        if raw is None:
            unresolved_required.append(
                name
            )
            continue

        if name == "project_root":
            kwargs[name] = Path(
                raw
            )
        else:
            kwargs[name] = Path(
                str(raw)
            )

        continue

    if name == "sample_limit":
        # Use all root samples.
        kwargs[name] = 0
        continue

    if parameter.default is not inspect.Parameter.empty:
        continue

    if parameter.kind in (
        inspect.Parameter.VAR_POSITIONAL,
        inspect.Parameter.VAR_KEYWORD,
    ):
        continue

    unresolved_required.append(
        name
    )

if unresolved_required:
    raise RuntimeError(
        "runtime loader has unresolved required parameters: "
        + ",".join(
            unresolved_required
        )
        + " signature="
        + signature_text
    )

samples = load_real_packing_policy_value_samples(
    **kwargs
)

if not samples:
    raise RuntimeError(
        "runtime loader returned no samples"
    )


# Load packing feature records so root_id -> sequence can be used
# as a fallback when raw sample object does not retain the sequence string.
packing_path = Path(
    args[
        "--packing-feature-artifact"
    ]
).resolve()

packing_doc = load(
    packing_path
)

packing_record_by_root = {}

for row in walk_dicts(
    packing_doc
):
    if (
        "root_id" in row
        and "sequence" in row
        and "packing_action_mask" in row
    ):
        packing_record_by_root[
            str(
                row["root_id"]
            )
        ] = row


rows = []

for index, sample in enumerate(
    samples
):
    state_mask = np.asarray(
        sample.base.encoded.state_action_mask,
        dtype=bool,
    )

    packing_mask = np.asarray(
        sample.packing_action_mask,
        dtype=bool,
    )

    binder_valid = np.asarray(
        sample.base.encoded.binder_valid_mask,
        dtype=bool,
    )

    if state_mask.shape != packing_mask.shape:
        raise RuntimeError(
            "state and packing mask shapes differ"
        )

    if (
        state_mask.ndim != 2
        or state_mask.shape[1] != 20
    ):
        raise RuntimeError(
            "runtime action mask is not Lx20"
        )

    if binder_valid.shape != (
        state_mask.shape[0],
    ):
        raise RuntimeError(
            "binder-valid shape differs"
        )

    length = int(
        state_mask.shape[0]
    )

    effective_mask = (
        state_mask
        & packing_mask
        & binder_valid[
            :,
            None,
        ]
    )

    sequence = find_sequence(
        sample,
        length,
    )

    root_candidates = find_named_strings(
        sample,
        (
            "root_id",
            "rootid",
        ),
    )

    root_id = None

    for _, value in root_candidates:
        if (
            len(value) == 64
            and all(
                char
                in "0123456789abcdef"
                for char in value.lower()
            )
        ):
            root_id = value
            break

    if (
        sequence is None
        and root_id is not None
        and root_id
        in packing_record_by_root
    ):
        candidate = str(
            packing_record_by_root[
                root_id
            ]["sequence"]
        )

        if len(candidate) == length:
            sequence = candidate

    row = {
        "sample_index":
            index,

        "length":
            length,

        "root_id":
            root_id,

        "root_id_candidates":
            root_candidates,

        "sequence_resolved":
            sequence is not None,

        "state_true_count":
            int(
                state_mask.sum()
            ),

        "packing_true_count":
            int(
                packing_mask.sum()
            ),

        "effective_true_count":
            int(
                effective_mask.sum()
            ),

        "binder_valid_count":
            int(
                binder_valid.sum()
            ),
    }

    if sequence is not None:
        row.update(
            {
                "state_mutation_support_count":
                    mutation_support(
                        state_mask,
                        sequence,
                    ),

                "packing_mutation_support_count":
                    mutation_support(
                        packing_mask,
                        sequence,
                    ),

                "effective_mutation_support_count":
                    mutation_support(
                        effective_mask,
                        sequence,
                    ),
            }
        )

    rows.append(
        row
    )


resolved_rows = [
    row
    for row in rows
    if row[
        "sequence_resolved"
    ]
]

state_mutation_counts = [
    row[
        "state_mutation_support_count"
    ]
    for row in resolved_rows
]

packing_mutation_counts = [
    row[
        "packing_mutation_support_count"
    ]
    for row in resolved_rows
]

effective_mutation_counts = [
    row[
        "effective_mutation_support_count"
    ]
    for row in resolved_rows
]


def distribution(
    values: list[int],
):
    if not values:
        return {
            "count":
                0,

            "min":
                None,

            "max":
                None,

            "mean":
                None,

            "distribution":
                {},
        }

    return {
        "count":
            len(values),

        "min":
            min(
                values
            ),

        "max":
            max(
                values
            ),

        "mean":
            sum(
                values
            )
            / len(
                values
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


broader_state_root_count = sum(
    1
    for row in resolved_rows
    if (
        row[
            "state_mutation_support_count"
        ]
        >
        row[
            "packing_mutation_support_count"
        ]
    )
)

packing_equals_effective_root_count = sum(
    1
    for row in resolved_rows
    if (
        row[
            "packing_mutation_support_count"
        ]
        ==
        row[
            "effective_mutation_support_count"
        ]
    )
)

if (
    resolved_rows
    and broader_state_root_count
    == len(
        resolved_rows
    )
):
    diagnosis = (
        "STATE_ACTION_SPACE_IS_BROADER_THAN_PACKING_MASK"
    )

elif resolved_rows:
    diagnosis = (
        "STATE_AND_PACKING_SUPPORT_RELATION_MIXED"
    )

else:
    diagnosis = (
        "RUNTIME_SEQUENCE_MAPPING_UNRESOLVED"
    )

summary = {
    "status":
        "PASS",

    "diagnosis":
        diagnosis,

    "loader_signature":
        signature_text,

    "loader_parameter_names":
        parameter_names,

    "sample_count":
        len(
            samples
        ),

    "sequence_resolved_sample_count":
        len(
            resolved_rows
        ),

    "broader_state_root_count":
        broader_state_root_count,

    "packing_equals_effective_root_count":
        packing_equals_effective_root_count,

    "state_mutation_support":
        distribution(
            state_mutation_counts
        ),

    "packing_mutation_support":
        distribution(
            packing_mutation_counts
        ),

    "effective_mutation_support":
        distribution(
            effective_mutation_counts
        ),
}

(report / "runtime_summary.json").write_text(
    json.dumps(
        summary,
        ensure_ascii=False,
        indent=2,
        sort_keys=True,
    )
    + "\n",
    encoding="utf-8",
)

(report / "runtime_samples.json").write_text(
    json.dumps(
        rows,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

with (
    report / "runtime_mask_audit.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== RUNTIME SUMMARY ===\n"
    )

    for key in (
        "diagnosis",
        "loader_signature",
        "sample_count",
        "sequence_resolved_sample_count",
        "broader_state_root_count",
        "packing_equals_effective_root_count",
        "state_mutation_support",
        "packing_mutation_support",
        "effective_mutation_support",
    ):
        handle.write(
            f"{key}="
            + (
                json.dumps(
                    summary[key],
                    sort_keys=True,
                )
                if isinstance(
                    summary[key],
                    dict,
                )
                else str(
                    summary[key]
                )
            )
            + "\n"
        )

    handle.write(
        "\n=== FIRST 41 RUNTIME SAMPLES ===\n"
    )

    for row in rows[:41]:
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

            "sample_count":
                len(
                    samples
                ),

            "sequence_resolved_sample_count":
                len(
                    resolved_rows
                ),

            "broader_state_root_count":
                broader_state_root_count,
        },
        ensure_ascii=False,
        sort_keys=True,
    )
)
PY_RUNTIME

  RUNTIME_RC=$?

  # Runtime audit failure does NOT mean static audit is invalid.
  # Keep STATUS=PASS_STATIC_ONLY so the user can send the runtime error report.
  if [ "$RUNTIME_RC" -ne 0 ]; then
    STATUS=PASS_STATIC_ONLY
  fi
fi


# ============================================================================
# Compact summary
# ============================================================================

if [ "$RUNTIME_RC" -eq 0 ]; then

"$PYTHON" - \
  "$REPORT/runtime_summary.json" <<'PY_COMPACT' \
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
    "RUNTIME_DIAGNOSIS",
    data.get(
        "diagnosis"
    ),
)

emit(
    "RUNTIME_SAMPLE_COUNT",
    data.get(
        "sample_count"
    ),
)

emit(
    "SEQUENCE_RESOLVED_SAMPLE_COUNT",
    data.get(
        "sequence_resolved_sample_count"
    ),
)

emit(
    "BROADER_STATE_ROOT_COUNT",
    data.get(
        "broader_state_root_count"
    ),
)

emit(
    "PACKING_EQUALS_EFFECTIVE_ROOT_COUNT",
    data.get(
        "packing_equals_effective_root_count"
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
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi


{
  echo "STAGE_117E_R8_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  echo "STATIC_PROVENANCE_RC=$STATIC_RC"
  echo "RUNTIME_SAMPLE_AUDIT_RC=$RUNTIME_RC"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "STATIC_REPORT=$REPORT/static_provenance.txt"
  echo "RUNTIME_REPORT=$REPORT/runtime_mask_audit.txt"
  echo "RUNTIME_ERROR=$REPORT/runtime_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
