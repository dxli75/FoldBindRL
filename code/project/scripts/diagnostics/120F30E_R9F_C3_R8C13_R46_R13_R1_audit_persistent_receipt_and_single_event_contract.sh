#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_persistent_receipt_and_single_event_contract_${STAMP}"
REPORT="$OUT/r46_r13_r1_contract.json"
DETAILS="$OUT/r46_r13_r1_contract.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R13_R0="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R0_persistent_commit_contract_audit_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R12_R8="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R12_R8_single_native_backup_ephemeral_tree_smoke_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R13_R0" ] || fail 2 "R46_R13_R0_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R12_R8" ] || fail 2 "R46_R12_R8_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R0_STATUS=PASS$' "$LATEST_R13_R0" \
  || fail 2 "R46_R13_R0_NOT_PASS"
grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R12_R8_STATUS=PASS$' "$LATEST_R12_R8" \
  || fail 2 "R46_R12_R8_NOT_PASS"

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
INTERLEAVED_COMMIT_SRC="$PROJECT/src/foldbindrl/mcts/interleaved_native_backup_commit.py"
MICROBATCH_SRC="$PROJECT/src/foldbindrl/mcts/native_terminal_microbatch.py"
SNAPSHOT_SRC="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in "$COMMIT_SCRIPT" "$INTERLEAVED_COMMIT_SRC" "$MICROBATCH_SRC" "$SNAPSHOT_SRC"; do
  [ -s "$f" ] || fail 2 "REQUIRED_SOURCE_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" \
  "$COMMIT_SCRIPT" \
  "$INTERLEAVED_COMMIT_SRC" \
  "$MICROBATCH_SRC" \
  "$SNAPSHOT_SRC" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
COMMIT = pathlib.Path(sys.argv[2]).resolve()
INTERLEAVED = pathlib.Path(sys.argv[3]).resolve()
MICROBATCH = pathlib.Path(sys.argv[4]).resolve()
SNAPSHOT = pathlib.Path(sys.argv[5]).resolve()

def text(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

commit_text = text(COMMIT)
tree = ast.parse(commit_text)

# Top-level constants.
constants = {}
for node in tree.body:
    if isinstance(node, (ast.Assign, ast.AnnAssign)):
        targets = []
        value_node = None
        if isinstance(node, ast.Assign):
            targets = node.targets
            value_node = node.value
        else:
            targets = [node.target]
            value_node = node.value
        for target in targets:
            if isinstance(target, ast.Name):
                try:
                    value = ast.literal_eval(value_node)
                except Exception:
                    continue
                if isinstance(value, (str, int, float, bool, type(None))):
                    constants[target.id] = value

# Exact CLI inventory.
cli = []
for node in ast.walk(tree):
    if not isinstance(node, ast.Call):
        continue
    try:
        fn = ast.unparse(node.func)
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        continue
    if fn.endswith("add_argument"):
        option_strings = []
        for arg in node.args:
            try:
                value = ast.literal_eval(arg)
            except Exception:
                continue
            if isinstance(value, str):
                option_strings.append(value)
        cli.append({
            "line": node.lineno,
            "option_strings": option_strings,
            "source": src,
        })

cli_options = sorted({
    opt
    for row in cli
    for opt in row["option_strings"]
    if opt.startswith("--")
})

event_filter_options = [
    opt for opt in cli_options
    if any(token in opt.lower() for token in (
        "candidate", "event-id", "event_id", "decision",
        "simulation", "root-id", "terminal-id", "backup-id",
    ))
]
supports_explicit_event_subset_cli = bool(event_filter_options)

# Find _write definition and all calls.
def find_function(name: str):
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == name:
            return node
    return None

write_fn = find_function("_write")
write_fn_source = (
    ast.get_source_segment(commit_text, write_fn) or ast.unparse(write_fn)
    if write_fn else None
)

write_calls = []
for node in ast.walk(tree):
    if not isinstance(node, ast.Call):
        continue
    try:
        fn = ast.unparse(node.func)
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        continue
    if fn == "_write":
        write_calls.append({
            "line": node.lineno,
            "args": [ast.unparse(a) for a in node.args],
            "keywords": {
                kw.arg: ast.unparse(kw.value)
                for kw in node.keywords
                if kw.arg is not None
            },
            "source": src,
        })

# Find receipt_path / receipt_sha and output snapshot assignments.
assignments = []
for node in ast.walk(tree):
    if not isinstance(node, (ast.Assign, ast.AnnAssign)):
        continue
    try:
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        src = ""
    low = src.lower()
    if any(token in low for token in (
        "receipt_path", "receipt_sha", "output_path", "output_sha",
        "interleaved_native_backup_commit_contract",
        "tree_snapshot",
        "applied_terminal_event_ids",
    )):
        assignments.append({
            "line": getattr(node, "lineno", None),
            "source": src,
        })

# Find exact receipt core creation and cache write expressions.
receipt_core = []
for node in ast.walk(tree):
    try:
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        src = ""
    low = src.lower()
    if (
        "exactly_once_backup_status" in low
        or "duplicate_retry_rejected" in low
        or "source_terminal_evaluation_sha256" in low
        or "event_ids" in low and "command_fingerprints" in low
    ):
        if isinstance(node, (ast.Assign, ast.Dict, ast.Call)):
            receipt_core.append({
                "line": getattr(node, "lineno", None),
                "source": src[:12000],
            })

# Determine where commands come from and whether all terminal decisions are consumed.
command_surfaces = []
for node in ast.walk(tree):
    if isinstance(node, ast.Assign):
        try:
            src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
        except Exception:
            src = ""
        low = src.lower()
        if "commands" in low and any(token in low for token in (
            "terminal", "build", "commit_terminal", "backup",
        )):
            command_surfaces.append({
                "line": node.lineno,
                "source": src,
            })
    elif isinstance(node, ast.If):
        try:
            src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
        except Exception:
            src = ""
        low = src.lower()
        if "expected_event_count" in low or "len(commands)" in low:
            command_surfaces.append({
                "line": node.lineno,
                "source": src[:10000],
            })

# Inspect interleaved command builder.
inter_text = text(INTERLEAVED)
inter_tree = ast.parse(inter_text)
inter_functions = []
for node in inter_tree.body:
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        src = ast.get_source_segment(inter_text, node) or ast.unparse(node)
        if any(tok in node.name for tok in ("command", "commit", "terminal")):
            inter_functions.append({
                "name": node.name,
                "line": node.lineno,
                "source": src,
            })

# Receipt/commit artifact is the interleaved persistent exactly-once record iff
# it contains source terminal SHA, event IDs, native receipt, complete status,
# duplicate retry result and output snapshots.
receipt_semantic_tokens = (
    "source_terminal_evaluation_sha256",
    "event_ids",
    "native_receipt",
    "exactly_once_backup_status",
    "duplicate_retry_rejected",
    "output_tree_snapshots",
)
receipt_blob = "\n".join(row["source"] for row in receipt_core) + "\n" + commit_text
persistent_receipt_semantics_ready = all(
    token in receipt_blob
    for token in receipt_semantic_tokens
)

# Discover actual contract/cache target from _write calls involving `core`.
receipt_write_candidates = []
snapshot_write_candidates = []
for row in write_calls:
    joined = " ".join(row["args"]) + " " + " ".join(row["keywords"].values())
    low = joined.lower()
    if "interleaved_mcts_tree_snapshots" in low or "snapshot" in low and "document" in low:
        snapshot_write_candidates.append(row)
    if "core" in low or "receipt" in low:
        receipt_write_candidates.append(row)

# If write helper args are indirect, inspect main source lines around receipt_path assignment.
main = find_function("main")
main_source = ast.get_source_segment(commit_text, main) or ast.unparse(main) if main else ""

# `--write` gating.
write_flag_guarded = (
    "--write" in commit_text
    and (
        "args.write" in commit_text
        or "write=args.write" in commit_text
    )
)

# Single-event current entrypoint readiness:
# without explicit event selector, current official terminal artifact will
# produce all commands represented by that artifact. Thus direct one-event
# persistent smoke is NOT ready unless an event subset CLI exists.
direct_single_event_persistent_ready = (
    persistent_receipt_semantics_ready
    and write_flag_guarded
    and bool(snapshot_write_candidates)
    and bool(receipt_write_candidates)
    and supports_explicit_event_subset_cli
)

# A contract-preserving single-event view is likely feasible if the builder
# accepts a terminal mapping and expected-event-count is checked externally,
# but this must be built explicitly in a next stage rather than inferred here.
has_expected_event_count = "--expected-event-count" in cli_options
single_event_view_adapter_required = (
    persistent_receipt_semantics_ready
    and has_expected_event_count
    and not supports_explicit_event_subset_cli
)

result = {
    "contract":
        "r46-r13-r1-persistent-receipt-and-single-event-contract-audit-v1",
    "audit_mode": "READ_ONLY",
    "commit_script": {
        "path": str(COMMIT.relative_to(P)),
        "sha256": sha(COMMIT),
    },
    "constants": constants,
    "cli_options": cli_options,
    "event_filter_options": event_filter_options,
    "supports_explicit_event_subset_cli": supports_explicit_event_subset_cli,
    "has_expected_event_count": has_expected_event_count,
    "write_helper_source": write_fn_source,
    "write_calls": write_calls,
    "receipt_write_candidates": receipt_write_candidates,
    "snapshot_write_candidates": snapshot_write_candidates,
    "assignments": assignments,
    "receipt_core_surfaces": receipt_core,
    "command_surfaces": command_surfaces,
    "interleaved_functions": inter_functions,
    "persistent_receipt_semantics_ready": persistent_receipt_semantics_ready,
    "write_flag_guarded": write_flag_guarded,
    "direct_single_event_persistent_ready": direct_single_event_persistent_ready,
    "single_event_view_adapter_required": single_event_view_adapter_required,
    "source_modified": False,
    "cache_modified": False,
    "tree_modified": False,
    "ledger_modified": False,
    "native_backup_executed": False,
    "same_tree_continuation_started": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))

print(
    "PERSISTENT_RECEIPT_SEMANTICS_READY="
    + str(bool(d["persistent_receipt_semantics_ready"])).lower()
)
print(
    "WRITE_FLAG_GUARDED="
    + str(bool(d["write_flag_guarded"])).lower()
)
print(
    "SUPPORTS_EXPLICIT_EVENT_SUBSET_CLI="
    + str(bool(d["supports_explicit_event_subset_cli"])).lower()
)
print(
    "HAS_EXPECTED_EVENT_COUNT="
    + str(bool(d["has_expected_event_count"])).lower()
)
print(
    "DIRECT_SINGLE_EVENT_PERSISTENT_READY="
    + str(bool(d["direct_single_event_persistent_ready"])).lower()
)
print(
    "SINGLE_EVENT_VIEW_ADAPTER_REQUIRED="
    + str(bool(d["single_event_view_adapter_required"])).lower()
)
print(
    "EVENT_FILTER_OPTIONS="
    + ",".join(d["event_filter_options"])
)

for key, value in sorted(d["constants"].items()):
    if any(tok in key.lower() for tok in (
        "contract", "cache", "snapshot", "backup", "commit",
    )):
        print(f"CONSTANT name={key} value={value}")

for row in d["write_calls"]:
    print(
        "WRITE_CALL "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["assignments"]:
    print(
        "PERSISTENCE_ASSIGNMENT "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["command_surfaces"]:
    print(
        "COMMAND_SURFACE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["receipt_core_surfaces"][:30]:
    print(
        "RECEIPT_CORE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )
PY

RECEIPT_READY="$(
  grep '^PERSISTENT_RECEIPT_SEMANTICS_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
DIRECT_READY="$(
  grep '^DIRECT_SINGLE_EVENT_PERSISTENT_READY=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
ADAPTER_REQUIRED="$(
  grep '^SINGLE_EVENT_VIEW_ADAPTER_REQUIRED=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R1_PERSISTENT_RECEIPT_AND_SINGLE_EVENT_COMMIT_CONTRACT_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(PERSISTENT_RECEIPT_SEMANTICS_READY|WRITE_FLAG_GUARDED|SUPPORTS_EXPLICIT_EVENT_SUBSET_CLI|HAS_EXPECTED_EVENT_COUNT|DIRECT_SINGLE_EVENT_PERSISTENT_READY|SINGLE_EVENT_VIEW_ADAPTER_REQUIRED|EVENT_FILTER_OPTIONS|CONSTANT|WRITE_CALL|PERSISTENCE_ASSIGNMENT|COMMAND_SURFACE|RECEIPT_CORE)' \
    "$DETAILS" || true

  if [ "$RECEIPT_READY" = "true" ] && [ "$DIRECT_READY" = "true" ]; then
    echo "NEXT=R46_R13_EXECUTE_ONE_PERSISTENT_EVENT_WITH_EXISTING_ENTRYPOINT_AND_VERIFY_DUPLICATE_NOOP"
  elif [ "$RECEIPT_READY" = "true" ] && [ "$ADAPTER_REQUIRED" = "true" ]; then
    echo "NEXT=R46_R13_R2_BUILD_CONTRACT_PRESERVING_SINGLE_EVENT_TERMINAL_VIEW_AND_PREFLIGHT_EXISTING_PERSISTENT_ENTRYPOINT"
  else
    echo "NEXT=R46_R13_R2_CLOSE_PERSISTENT_RECEIPT_OR_EVENT_SELECTION_CONTRACT_GAP"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R1_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
