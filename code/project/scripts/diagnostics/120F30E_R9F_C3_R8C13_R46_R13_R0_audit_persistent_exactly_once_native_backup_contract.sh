#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R0"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_persistent_commit_contract_audit_${STAMP}"
REPORT="$OUT/r46_r13_r0_persistent_commit_contract.json"
DETAILS="$OUT/r46_r13_r0_persistent_commit_contract.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R12_R8="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R12_R8_single_native_backup_ephemeral_tree_smoke_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R12_R8" ] || fail 2 "R46_R12_R8_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R12_R8_STATUS=PASS$' "$LATEST_R12_R8" \
  || fail 2 "R46_R12_R8_NOT_PASS"

grep -q '^R46_R13_PERSISTENT_EXACTLY_ONCE_COMMIT_INPUT_READY=true$' "$LATEST_R12_R8" \
  || fail 2 "R46_R13_INPUT_NOT_READY"

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
NATIVE_BACKUP_SRC="$PROJECT/src/foldbindrl/mcts/native_terminal_backup.py"
MICROBATCH_SRC="$PROJECT/src/foldbindrl/mcts/native_terminal_microbatch.py"
INTERLEAVED_COMMIT_SRC="$PROJECT/src/foldbindrl/mcts/interleaved_native_backup_commit.py"
SNAPSHOT_SRC="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"

for f in \
  "$COMMIT_SCRIPT" \
  "$NATIVE_BACKUP_SRC" \
  "$MICROBATCH_SRC" \
  "$INTERLEAVED_COMMIT_SRC" \
  "$SNAPSHOT_SRC"
do
  [ -s "$f" ] || fail 2 "REQUIRED_SOURCE_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" \
  "$COMMIT_SCRIPT" \
  "$NATIVE_BACKUP_SRC" \
  "$MICROBATCH_SRC" \
  "$INTERLEAVED_COMMIT_SRC" \
  "$SNAPSHOT_SRC" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
COMMIT_SCRIPT = pathlib.Path(sys.argv[2]).resolve()
NATIVE_BACKUP_SRC = pathlib.Path(sys.argv[3]).resolve()
MICROBATCH_SRC = pathlib.Path(sys.argv[4]).resolve()
INTERLEAVED_COMMIT_SRC = pathlib.Path(sys.argv[5]).resolve()
SNAPSHOT_SRC = pathlib.Path(sys.argv[6]).resolve()

def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

def sha(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def function_records(path: pathlib.Path):
    text = read(path)
    tree = ast.parse(text)
    rows = []
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            src = ast.get_source_segment(text, node) or ast.unparse(node)
            rows.append({
                "name": node.name,
                "line": node.lineno,
                "source": src,
            })
    return rows

commit_text = read(COMMIT_SCRIPT)
commit_tree = ast.parse(commit_text)

# Exact CLI.
cli = []
for node in ast.walk(commit_tree):
    if not isinstance(node, ast.Call):
        continue
    try:
        fn = ast.unparse(node.func)
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        continue
    if fn.endswith("add_argument"):
        cli.append({
            "line": getattr(node, "lineno", None),
            "source": src,
        })

# Main control flow / cache and persistence writes.
main_source = None
writes = []
duplicate_logic = []
for node in commit_tree.body:
    if isinstance(node, ast.FunctionDef) and node.name == "main":
        main_source = ast.get_source_segment(commit_text, node) or ast.unparse(node)
        for sub in ast.walk(node):
            try:
                src = ast.get_source_segment(commit_text, sub) or ast.unparse(sub)
            except Exception:
                src = ""
            low = src.lower()
            if isinstance(sub, ast.Call):
                if any(tok in low for tok in (
                    "write_text(",
                    "write_bytes(",
                    "content_addressed",
                    "cache_path",
                    "snapshot",
                    "ledger",
                    "receipt",
                )):
                    writes.append({
                        "line": getattr(sub, "lineno", None),
                        "source": src[:5000],
                    })
            if any(tok in low for tok in (
                "duplicate",
                "already",
                "applied_terminal_event",
                "backup_key",
                "decision_fingerprint",
                "terminal_event_id",
                "exactly_once",
                "no-op",
                "noop",
            )):
                if isinstance(sub, (ast.If, ast.Raise, ast.Assign, ast.Call, ast.Compare)):
                    duplicate_logic.append({
                        "line": getattr(sub, "lineno", None),
                        "source": src[:5000],
                    })
        break

# Source functions relevant to persistent exactly-once identity and snapshot write.
source_rows = {}
for path in (
    NATIVE_BACKUP_SRC,
    MICROBATCH_SRC,
    INTERLEAVED_COMMIT_SRC,
    SNAPSHOT_SRC,
):
    rel = str(path.relative_to(P))
    source_rows[rel] = function_records(path)

important = []
keywords = (
    "build_native_terminal_backup_ledger",
    "apply_multi_root_native_terminal_microbatch",
    "commit_terminal_evaluations",
    "snapshot_tree",
    "restore_tree",
    "backup",
    "receipt",
)
for rel, rows in source_rows.items():
    for row in rows:
        if any(k in row["name"] for k in keywords):
            important.append({
                "path": rel,
                **row,
            })

# Inspect output/cache directories hard-coded or derived in commit script.
path_literals = []
for node in ast.walk(commit_tree):
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        s = node.value
        if any(tok in s.lower() for tok in (
            "snapshot",
            "backup",
            "ledger",
            "cache",
            "interleaved",
        )):
            path_literals.append({
                "line": getattr(node, "lineno", None),
                "value": s,
            })

# Determine if script itself appears to be the intended persistent commit entrypoint.
has_snapshot_write = any(
    "snapshot" in row["source"].lower()
    for row in writes
)
has_ledger_write = any(
    "ledger" in row["source"].lower()
    for row in writes
)
has_duplicate_guard = bool(duplicate_logic)

ready = (
    main_source is not None
    and bool(cli)
    and has_snapshot_write
    and has_ledger_write
    and has_duplicate_guard
)

result = {
    "contract": "r46-r13-r0-persistent-native-backup-contract-audit-v1",
    "audit_mode": "READ_ONLY",
    "commit_script": {
        "path": str(COMMIT_SCRIPT.relative_to(P)),
        "sha256": sha(COMMIT_SCRIPT),
    },
    "cli": cli,
    "main_source": main_source,
    "write_surfaces": writes,
    "duplicate_guard_surfaces": duplicate_logic,
    "path_literals": path_literals,
    "important_source_functions": important,
    "persistent_entrypoint_snapshot_write_discovered": has_snapshot_write,
    "persistent_entrypoint_ledger_write_discovered": has_ledger_write,
    "persistent_duplicate_guard_discovered": has_duplicate_guard,
    "r46_r13_single_persistent_commit_input_ready": ready,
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
    "PERSISTENT_ENTRYPOINT_SNAPSHOT_WRITE_DISCOVERED="
    + str(bool(d["persistent_entrypoint_snapshot_write_discovered"])).lower()
)
print(
    "PERSISTENT_ENTRYPOINT_LEDGER_WRITE_DISCOVERED="
    + str(bool(d["persistent_entrypoint_ledger_write_discovered"])).lower()
)
print(
    "PERSISTENT_DUPLICATE_GUARD_DISCOVERED="
    + str(bool(d["persistent_duplicate_guard_discovered"])).lower()
)
print(
    "R46_R13_SINGLE_PERSISTENT_COMMIT_INPUT_READY="
    + str(bool(d["r46_r13_single_persistent_commit_input_ready"])).lower()
)

for row in d["cli"]:
    print(
        "CLI_ARGUMENT "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["write_surfaces"][:40]:
    print(
        "PERSISTENCE_WRITE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["duplicate_guard_surfaces"][:40]:
    print(
        "DUPLICATE_GUARD "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["important_source_functions"]:
    print(
        "IMPORTANT_FUNCTION "
        f"path={row['path']} "
        f"line={row['line']} "
        f"name={row['name']}"
    )
    for line in row["source"].splitlines():
        low = line.lower()
        if any(tok in low for tok in (
            "backup_key",
            "decision_fingerprint",
            "terminal_event",
            "applied_terminal_event",
            "ledger",
            "receipt",
            "snapshot",
            "write",
            "duplicate",
            "visits",
            "value_sum",
        )):
            print(
                "IMPORTANT_FUNCTION_SOURCE "
                f"path={row['path']} "
                f"name={row['name']} "
                f"text={line.strip()}"
            )
PY

READY="$(
  grep '^R46_R13_SINGLE_PERSISTENT_COMMIT_INPUT_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R0_PERSISTENT_EXACTLY_ONCE_NATIVE_BACKUP_CONTRACT_AUDITED_READ_ONLY"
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
'^(PERSISTENT_ENTRYPOINT_SNAPSHOT_WRITE_DISCOVERED|PERSISTENT_ENTRYPOINT_LEDGER_WRITE_DISCOVERED|PERSISTENT_DUPLICATE_GUARD_DISCOVERED|R46_R13_SINGLE_PERSISTENT_COMMIT_INPUT_READY|CLI_ARGUMENT|PERSISTENCE_WRITE|DUPLICATE_GUARD|IMPORTANT_FUNCTION|IMPORTANT_FUNCTION_SOURCE)' \
    "$DETAILS" || true

  if [ "$READY" = "true" ]; then
    echo "NEXT=R46_R13_EXECUTE_ONE_PERSISTENT_LEDGER_GUARDED_NATIVE_BACKUP_AND_VERIFY_DUPLICATE_NOOP"
  else
    echo "NEXT=R46_R13_R1_CLOSE_PERSISTENT_COMMIT_ENTRYPOINT_GAP"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R0_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
