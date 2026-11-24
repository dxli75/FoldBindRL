#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R10
# Audit Existing On-demand Repacking Capability and Integration Contract
#
# 背景
# ----
# Stage 117E-R9 已确认：
#
#   CLASSIFICATION=CONTEXT_REENTRY_DOES_NOT_EXPAND
#
# 并且：
#
#   current viable support = 1~2 actions/root
#   context raw support     = 1~2 actions/root
#   safe context re-entry   = 1~2 actions/root
#
# 因此不是 root viable subset 太窄，而是整个 verified-context
# precomputed packing inventory 本身就不足以支持 MCTS sequence exploration。
#
# 现阶段不能直接解除 packing_action_mask，因为现有
# PackingConstraintTransition 只会过滤已有 packing_alternatives，
# 不会生成新 rotamer。
#
# 本阶段目标：
# 只读审计项目中是否已经存在可复用的 on-demand repacking（按需重打包）
# primitive / worker / builder / CLI。
#
# 重点回答：
#
# 1. 哪个模块生成 verified_context["packing_alternatives"]？
# 2. 是否已有 PyRosetta / rotamer / packer 运行时能力？
# 3. 是否已有固定 backbone + 固定 pose + 指定 sequence/mutation 的重打包接口？
# 4. 是否已有 run-scoped resident PyRosetta worker 可以复用？
# 5. 若已有能力，是：
#
#      A. EXISTING_ON_DEMAND_REPACKING_PRIMITIVE_READY
#      B. EXISTING_BATCH_REPACKING_ONLY_REQUIRES_ADAPTER
#      C. NO_RUNTIME_REPACKING_PRIMITIVE_FOUND
#
# 本脚本严格只读：
# - 不运行 PyRosetta
# - 不运行 GPU
# - 不修改 source/cache/config/checkpoint
# - 不改变 terminal/reward/backup/training/promotion
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r10_repacking_capability_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

if [ ! -d "$PROJECT/src/foldbindrl" ]; then
  STATUS=FAIL
  echo "MISSING_PROJECT_PACKAGE=$PROJECT/src/foldbindrl" \
    >> "$REPORT/preflight_errors.txt"
fi

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" \
    >> "$REPORT/preflight_errors.txt"
fi

if [ "$STATUS" = PASS ]; then

"$PYTHON" - \
  "$PROJECT" \
  "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import ast
import json
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
report = Path(sys.argv[2]).resolve()

roots = [
    project / "src",
    project / "scripts",
    project / "configs",
    project / "docs",
]

python_files = []
text_files = []

for root in roots:
    if not root.exists():
        continue

    for path in root.rglob("*"):
        if not path.is_file():
            continue

        if path.suffix == ".py":
            python_files.append(path)

        if path.suffix in {
            ".py",
            ".json",
            ".yaml",
            ".yml",
            ".toml",
            ".md",
            ".txt",
            ".sh",
        }:
            text_files.append(path)

python_files.sort()
text_files.sort()

TOKENS = {
    "pyrosetta": (
        "pyrosetta",
        "pose_from_pdb",
        "pose_from_file",
    ),

    "packer": (
        "packrotamers",
        "pack_rotamers",
        "packrotamersmover",
        "packermover",
        "taskfactory",
        "packer_task",
        "repack",
        "repacking",
    ),

    "rotamer": (
        "rotamer",
        "rotamer_set",
        "rotamerset",
        "rotamer library",
        "rotamer_library",
    ),

    "packing_alternative": (
        "packing_alternatives",
        "packing_fingerprint",
        "packing_score",
        "packed_position_count",
    ),

    "worker": (
        "resident",
        "worker",
        "server",
        "client",
        "port",
        "endpoint",
        "socket",
    ),

    "sequence_mutation": (
        "mutation",
        "mutate",
        "sequence",
        "amino_acid",
        "residue_index",
    ),
}


def safe_read(path: Path) -> str:
    return path.read_text(
        encoding="utf-8",
        errors="replace",
    )


def token_hits(source: str) -> dict[str, list[str]]:
    lower = source.lower()
    result = {}

    for category, tokens in TOKENS.items():
        matched = [
            token
            for token in tokens
            if token.lower() in lower
        ]

        if matched:
            result[category] = matched

    return result


inventory = []

for path in text_files:
    source = safe_read(path)
    hits = token_hits(source)

    if not hits:
        continue

    inventory.append(
        {
            "file": str(path.relative_to(project)),
            "categories": sorted(hits),
            "hits": hits,
        }
    )


# ---------------------------------------------------------------------------
# AST inventory for relevant functions/classes
# ---------------------------------------------------------------------------

FUNCTION_HINTS = (
    "pack",
    "rotamer",
    "verify",
    "mutat",
    "sequence",
    "pyrosetta",
    "worker",
    "score",
    "context",
)

relevant_defs = []

for path in python_files:
    source = safe_read(path)

    if not any(
        token in source.lower()
        for token in (
            "packing_alternatives",
            "pyrosetta",
            "rotamer",
            "packrotamers",
            "repack",
            "packing_fingerprint",
        )
    ):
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
        if isinstance(node, ast.ClassDef):
            class_name = node.name

            if any(
                hint in class_name.lower()
                for hint in FUNCTION_HINTS
            ):
                relevant_defs.append(
                    {
                        "kind": "class",
                        "file": str(path.relative_to(project)),
                        "name": class_name,
                        "line_start": node.lineno,
                        "line_end": getattr(
                            node,
                            "end_lineno",
                            node.lineno,
                        ),
                    }
                )

            for child in node.body:
                if not isinstance(
                    child,
                    (
                        ast.FunctionDef,
                        ast.AsyncFunctionDef,
                    ),
                ):
                    continue

                raw = "\n".join(
                    lines[
                        child.lineno - 1:
                        getattr(
                            child,
                            "end_lineno",
                            child.lineno,
                        )
                    ]
                ).lower()

                if any(
                    token in raw
                    for token in (
                        "packing_alternatives",
                        "pyrosetta",
                        "rotamer",
                        "packrotamers",
                        "repack",
                        "packing_fingerprint",
                    )
                ):
                    relevant_defs.append(
                        {
                            "kind": "method",
                            "file": str(path.relative_to(project)),
                            "class": class_name,
                            "name": child.name,
                            "line_start": child.lineno,
                            "line_end": getattr(
                                child,
                                "end_lineno",
                                child.lineno,
                            ),
                            "signature": ast.unparse(
                                child.args
                            ) if hasattr(ast, "unparse") else None,
                            "source": "\n".join(
                                f"{lineno:5d}: {lines[lineno - 1]}"
                                for lineno in range(
                                    child.lineno,
                                    getattr(
                                        child,
                                        "end_lineno",
                                        child.lineno,
                                    )
                                    + 1,
                                )
                            ),
                        }
                    )

        elif isinstance(
            node,
            (
                ast.FunctionDef,
                ast.AsyncFunctionDef,
            ),
        ):
            raw = "\n".join(
                lines[
                    node.lineno - 1:
                    getattr(
                        node,
                        "end_lineno",
                        node.lineno,
                    )
                ]
            ).lower()

            if any(
                token in raw
                for token in (
                    "packing_alternatives",
                    "pyrosetta",
                    "rotamer",
                    "packrotamers",
                    "repack",
                    "packing_fingerprint",
                )
            ):
                relevant_defs.append(
                    {
                        "kind": "function",
                        "file": str(path.relative_to(project)),
                        "name": node.name,
                        "line_start": node.lineno,
                        "line_end": getattr(
                            node,
                            "end_lineno",
                            node.lineno,
                        ),
                        "signature": ast.unparse(
                            node.args
                        ) if hasattr(ast, "unparse") else None,
                        "source": "\n".join(
                            f"{lineno:5d}: {lines[lineno - 1]}"
                            for lineno in range(
                                node.lineno,
                                getattr(
                                    node,
                                    "end_lineno",
                                    node.lineno,
                                )
                                + 1,
                            )
                        ),
                    }
                )


# ---------------------------------------------------------------------------
# Identify source of packing_alternatives creation
# ---------------------------------------------------------------------------

packing_writers = []

assignment_patterns = (
    r'["\']packing_alternatives["\']\s*:',
    r'packing_alternatives\s*=',
    r'\.packing_alternatives\s*=',
)

for path in python_files:
    source = safe_read(path)

    if "packing_alternatives" not in source:
        continue

    writer_like = any(
        re.search(
            pattern,
            source,
        )
        for pattern in assignment_patterns
    )

    if writer_like:
        packing_writers.append(
            str(
                path.relative_to(project)
            )
        )


# ---------------------------------------------------------------------------
# Capability heuristics
# ---------------------------------------------------------------------------

category_file_counts = Counter()

for row in inventory:
    for category in row["categories"]:
        category_file_counts[
            category
        ] += 1

pyrosetta_files = [
    row["file"]
    for row in inventory
    if "pyrosetta" in row["categories"]
]

packer_files = [
    row["file"]
    for row in inventory
    if "packer" in row["categories"]
]

rotamer_files = [
    row["file"]
    for row in inventory
    if "rotamer" in row["categories"]
]

worker_files = [
    row["file"]
    for row in inventory
    if (
        "worker" in row["categories"]
        and (
            "pyrosetta" in row["categories"]
            or "packer" in row["categories"]
            or "rotamer" in row["categories"]
        )
    )
]


def has_signature_terms(
    row: dict[str, Any],
    required_groups: tuple[tuple[str, ...], ...],
) -> bool:
    if row.get("kind") not in {
        "function",
        "method",
    }:
        return False

    text = (
        str(row.get("name", ""))
        + "\n"
        + str(row.get("signature", ""))
        + "\n"
        + str(row.get("source", ""))
    ).lower()

    return all(
        any(
            token in text
            for token in group
        )
        for group in required_groups
    )


# Strict on-demand primitive:
# sequence/mutation + packing/rotamer + structure/context.
on_demand_candidates = [
    row
    for row in relevant_defs
    if has_signature_terms(
        row,
        (
            (
                "sequence",
                "mutation",
                "amino_acid",
            ),
            (
                "pack",
                "rotamer",
                "repack",
            ),
            (
                "structure",
                "pose",
                "context",
                "scaffold",
            ),
        ),
    )
]


# Batch builder candidate:
# creates packing_alternatives but may not expose mutation-scoped interface.
batch_builder_candidates = [
    row
    for row in relevant_defs
    if (
        "packing_alternatives"
        in str(
            row.get(
                "source",
                "",
            )
        )
        or (
            "packing_fingerprint"
            in str(
                row.get(
                    "source",
                    "",
                )
            )
            and "context"
            in str(
                row.get(
                    "source",
                    "",
                )
            ).lower()
        )
    )
]


resident_worker_candidate = bool(
    worker_files
)


if on_demand_candidates:
    classification = (
        "EXISTING_ON_DEMAND_REPACKING_PRIMITIVE_READY"
    )

elif (
    batch_builder_candidates
    or packing_writers
):
    classification = (
        "EXISTING_BATCH_REPACKING_ONLY_REQUIRES_ADAPTER"
    )

else:
    classification = (
        "NO_RUNTIME_REPACKING_PRIMITIVE_FOUND"
    )


summary = {
    "status": "PASS",

    "classification":
        classification,

    "python_file_count":
        len(
            python_files
        ),

    "text_file_count":
        len(
            text_files
        ),

    "category_file_counts":
        dict(
            sorted(
                category_file_counts.items()
            )
        ),

    "packing_alternative_writer_file_count":
        len(
            packing_writers
        ),

    "packing_alternative_writer_files":
        packing_writers,

    "pyrosetta_file_count":
        len(
            pyrosetta_files
        ),

    "packer_file_count":
        len(
            packer_files
        ),

    "rotamer_file_count":
        len(
            rotamer_files
        ),

    "resident_worker_candidate":
        resident_worker_candidate,

    "resident_worker_files":
        worker_files,

    "on_demand_candidate_count":
        len(
            on_demand_candidates
        ),

    "batch_builder_candidate_count":
        len(
            batch_builder_candidates
        ),

    "on_demand_candidates":
        [
            {
                key: value
                for key, value in row.items()
                if key != "source"
            }
            for row in on_demand_candidates
        ],

    "batch_builder_candidates":
        [
            {
                key: value
                for key, value in row.items()
                if key != "source"
            }
            for row in batch_builder_candidates
        ],

    "pyrosetta_files":
        pyrosetta_files,

    "packer_files":
        packer_files,

    "rotamer_files":
        rotamer_files,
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

(report / "capability_inventory.json").write_text(
    json.dumps(
        inventory,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

(report / "relevant_definitions.json").write_text(
    json.dumps(
        relevant_defs,
        ensure_ascii=False,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)


with (
    report / "repacking_capability_audit.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    handle.write(
        "=== SUMMARY ===\n"
    )

    for key in (
        "classification",
        "python_file_count",
        "text_file_count",
        "packing_alternative_writer_file_count",
        "pyrosetta_file_count",
        "packer_file_count",
        "rotamer_file_count",
        "resident_worker_candidate",
        "on_demand_candidate_count",
        "batch_builder_candidate_count",
    ):
        handle.write(
            f"{key}={summary[key]}\n"
        )

    handle.write(
        "\n=== PACKING ALTERNATIVE WRITERS ===\n"
    )

    for value in packing_writers:
        handle.write(
            value + "\n"
        )

    handle.write(
        "\n=== RESIDENT WORKER CANDIDATES ===\n"
    )

    for value in worker_files:
        handle.write(
            value + "\n"
        )

    handle.write(
        "\n=== ON-DEMAND CANDIDATES ===\n"
    )

    for row in on_demand_candidates:
        handle.write(
            json.dumps(
                {
                    key: value
                    for key, value in row.items()
                    if key != "source"
                },
                ensure_ascii=False,
                sort_keys=True,
            )
            + "\n"
        )

    handle.write(
        "\n=== BATCH BUILDER CANDIDATES ===\n"
    )

    for row in batch_builder_candidates:
        handle.write(
            json.dumps(
                {
                    key: value
                    for key, value in row.items()
                    if key != "source"
                },
                ensure_ascii=False,
                sort_keys=True,
            )
            + "\n"
        )

    handle.write(
        "\n=== PYROSETTA FILES ===\n"
    )

    for value in pyrosetta_files:
        handle.write(
            value + "\n"
        )

    handle.write(
        "\n=== PACKER FILES ===\n"
    )

    for value in packer_files:
        handle.write(
            value + "\n"
        )

    handle.write(
        "\n=== ROTAMER FILES ===\n"
    )

    for value in rotamer_files:
        handle.write(
            value + "\n"
        )


with (
    report / "candidate_source_excerpt.txt"
).open(
    "w",
    encoding="utf-8",
) as handle:

    selected = []

    seen = set()

    for row in (
        on_demand_candidates
        + batch_builder_candidates
    ):
        identity = (
            row.get("file"),
            row.get("class"),
            row.get("name"),
            row.get("line_start"),
        )

        if identity in seen:
            continue

        seen.add(
            identity
        )

        selected.append(
            row
        )

    for row in selected[:40]:
        handle.write(
            "\n=== "
            + str(
                row.get(
                    "file"
                )
            )
            + " :: "
            + (
                (
                    str(
                        row.get(
                            "class"
                        )
                    )
                    + "."
                )
                if row.get(
                    "class"
                )
                else ""
            )
            + str(
                row.get(
                    "name"
                )
            )
            + " ===\n"
        )

        handle.write(
            str(
                row.get(
                    "source",
                    ""
                )
            )
            + "\n"
        )


print(
    json.dumps(
        {
            "status":
                "PASS",

            "classification":
                classification,

            "packing_alternative_writer_file_count":
                len(
                    packing_writers
                ),

            "on_demand_candidate_count":
                len(
                    on_demand_candidates
                ),

            "batch_builder_candidate_count":
                len(
                    batch_builder_candidates
                ),

            "resident_worker_candidate":
                resident_worker_candidate,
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


for key in (
    "classification",
    "packing_alternative_writer_file_count",
    "pyrosetta_file_count",
    "packer_file_count",
    "rotamer_file_count",
    "resident_worker_candidate",
    "on_demand_candidate_count",
    "batch_builder_candidate_count",
):
    emit(
        key.upper(),
        data.get(
            key
        ),
    )
PY_COMPACT

else
  : > "$REPORT/compact_values.txt"
fi


{
  echo "STAGE_117E_R10_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/repacking_capability_audit.txt"
  echo "CANDIDATE_SOURCE=$REPORT/candidate_source_excerpt.txt"
  echo "CAPABILITY_INVENTORY=$REPORT/capability_inventory.json"
  echo "AUDIT_ERROR=$REPORT/audit_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
