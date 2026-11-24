#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R12_R4"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_exact_r12_r3_failure_${STAMP}"
REPORT="$OUT/r46_r12_r4_failure_audit.json"
DETAILS="$OUT/r46_r12_r4_failure_audit.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R12_R3="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
      -name '120F30E_R9F_C3_R8C13_R46_R12_R3_single_native_backup_ephemeral_tree_smoke_*' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -n "${LATEST_R12_R3:-}" ] && [ -d "$LATEST_R12_R3" ] \
    || fail 2 "R46_R12_R3_RUN_DIR_NOT_FOUND"

STDERR="$LATEST_R12_R3/python.stderr.log"
RESULT="$LATEST_R12_R3/r46_r12_result.json"

RESTORE_SRC="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
COMMIT_SRC="$PROJECT/src/foldbindrl/mcts/interleaved_native_backup_commit.py"
TREE_SRC="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
R12_R3_SRC="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R12_R3_execute_single_native_backup_with_exact_physical_packing_provider.sh"

for f in "$RESTORE_SRC" "$COMMIT_SRC" "$TREE_SRC" "$R12_R3_SRC"; do
    [ -s "$f" ] || fail 2 "REQUIRED_SOURCE_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" \
  "$LATEST_R12_R3" \
  "$STDERR" \
  "$RESULT" \
  "$RESTORE_SRC" \
  "$COMMIT_SRC" \
  "$TREE_SRC" \
  "$R12_R3_SRC" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys

P = pathlib.Path(sys.argv[1]).resolve()
RUN = pathlib.Path(sys.argv[2]).resolve()
STDERR = pathlib.Path(sys.argv[3]).resolve()
RESULT = pathlib.Path(sys.argv[4]).resolve()
RESTORE_SRC = pathlib.Path(sys.argv[5]).resolve()
COMMIT_SRC = pathlib.Path(sys.argv[6]).resolve()
TREE_SRC = pathlib.Path(sys.argv[7]).resolve()
R12_R3_SRC = pathlib.Path(sys.argv[8]).resolve()

def read_text(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore") if path.is_file() else ""

def sha(path: pathlib.Path) -> str | None:
    return hashlib.sha256(path.read_bytes()).hexdigest() if path.is_file() else None

stderr = read_text(STDERR)
result_text = read_text(RESULT)
result_json = None
if result_text.strip():
    try:
        parsed = json.loads(result_text)
        if isinstance(parsed, dict):
            result_json = parsed
    except Exception:
        pass

trace_lines = []
for line in stderr.splitlines():
    s = line.strip()
    if (
        s.startswith("Traceback")
        or s.startswith('File "')
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):", s)
    ):
        trace_lines.append(s)

low = stderr.lower()

if "packing provider identity differs" in low:
    failure_class = "SNAPSHOT_PACKING_PROVIDER_IDENTITY_MISMATCH"
elif "on-demand tree restoration requires physical provider" in low:
    failure_class = "PHYSICAL_PACKING_PROVIDER_NOT_BOUND_AT_RESTORE"
elif "static_geometry" in low and ("required" in low or "missing" in low):
    failure_class = "RESTORE_STATIC_GEOMETRY_REQUIRED"
elif "tree snapshot workplan/checkpoint binding differs" in low:
    failure_class = "RESTORE_WORKPLAN_OR_CHECKPOINT_PROVENANCE_MISMATCH"
elif "tree snapshot task identity differs" in low:
    failure_class = "RESTORE_TASK_IDENTITY_MISMATCH"
elif "snapshot node contract differs" in low:
    failure_class = "RESTORE_NODE_CONTRACT_MISMATCH"
elif "snapshot node fingerprint differs" in low:
    failure_class = "RESTORE_NODE_FINGERPRINT_MISMATCH"
elif "restored node identity differs or is duplicated" in low:
    failure_class = "RESTORE_NODE_IDENTITY_OR_DUPLICATION_FAILURE"
elif "snapshot root edge identity differs" in low:
    failure_class = "RESTORE_ROOT_EDGE_IDENTITY_MISMATCH"
elif "snapshot parent/action edge is incomplete" in low:
    failure_class = "RESTORE_PARENT_ACTION_EDGE_INCOMPLETE"
elif "snapshot action key differs" in low:
    failure_class = "RESTORE_ACTION_KEY_MISMATCH"
elif "snapshot parent has duplicate action edges" in low:
    failure_class = "RESTORE_DUPLICATE_ACTION_EDGE"
elif "snapshot child action inventory differs" in low:
    failure_class = "RESTORE_CHILD_ACTION_INVENTORY_MISMATCH"
elif "restored tree contains a cycle" in low:
    failure_class = "RESTORE_TREE_CYCLE"
elif "restored tree contains unreachable nodes" in low:
    failure_class = "RESTORE_TREE_UNREACHABLE_NODES"
elif "snapshot root node is absent" in low:
    failure_class = "RESTORE_ROOT_NODE_ABSENT"
elif "snapshot applied terminal event ids are duplicated" in low:
    failure_class = "RESTORE_DUPLICATE_APPLIED_TERMINAL_EVENTS"
elif "restored tree does not reproduce snapshot fingerprint" in low:
    failure_class = "RESTORE_SNAPSHOT_FINGERPRINT_MISMATCH"
elif "restore_tree verified_context mode not uniquely resolved" in low:
    failure_class = "VERIFIED_CONTEXT_RESTORE_MODE_STILL_UNRESOLVED"
elif "restored tree path nodes missing" in low:
    failure_class = "RESTORED_TREE_PATH_NODE_MAPPING_FAILED"
elif "packingpucttree.backup statistic surface differs" in low:
    failure_class = "TREE_BACKUP_STATISTIC_SURFACE_MISMATCH"
elif "node statistic missing" in low:
    failure_class = "TREE_NODE_STATISTIC_FIELD_MISSING"
elif "single commit command count differs" in low:
    failure_class = "NATIVE_COMMIT_COMMAND_COUNT_MISMATCH"
elif "commit_terminal_evaluations" in low:
    failure_class = "NATIVE_COMMIT_RUNTIME_FAILURE"
elif "apply_multi_root_native_terminal_microbatch" in low:
    failure_class = "NATIVE_MICROBATCH_RUNTIME_FAILURE"
elif "backup" in low and ("error" in low or "exception" in low):
    failure_class = "NATIVE_BACKUP_RUNTIME_FAILURE"
elif stderr.strip():
    failure_class = "R12_R3_RUNTIME_FAILURE_REQUIRES_TRACE_REVIEW"
else:
    failure_class = "R12_R3_EXIT_WITHOUT_STDERR"

# Extract probe result JSON if the unique-mode RuntimeError contains it.
restore_probe_results = None
m = re.search(
    r"restore_tree verified_context mode not uniquely resolved:\s*(\[[\s\S]*\])\s*$",
    stderr,
)
if m:
    try:
        value = json.loads(m.group(1))
        if isinstance(value, list):
            restore_probe_results = value
    except Exception:
        pass

# Extract relevant current production source lines.
def extract_function(path: pathlib.Path, function_name: str):
    text = read_text(path)
    tree = ast.parse(text)
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == function_name:
            return {
                "line": node.lineno,
                "source": ast.get_source_segment(text, node) or ast.unparse(node),
            }
    return None

restore_fn = extract_function(RESTORE_SRC, "restore_tree")
commit_fn = extract_function(COMMIT_SRC, "commit_terminal_evaluations")

tree_text = read_text(TREE_SRC)
tree_ast = ast.parse(tree_text)
backup_fn = None
for node in tree_ast.body:
    if isinstance(node, ast.ClassDef) and node.name == "PackingPUCTTree":
        for sub in node.body:
            if isinstance(sub, (ast.FunctionDef, ast.AsyncFunctionDef)) and sub.name == "backup":
                backup_fn = {
                    "line": sub.lineno,
                    "source": ast.get_source_segment(tree_text, sub) or ast.unparse(sub),
                }
                break

# Determine how far R12_R3 likely progressed.
native_commit_markers = (
    "commit_terminal_evaluations(",
    "apply_multi_root_native_terminal_microbatch",
    "NativeTerminalBackupCommand",
)
native_commit_reached = any(marker.lower() in low for marker in native_commit_markers)

if result_json is not None:
    if result_json.get("native_command_count") is not None:
        native_commit_reached = True

production_mutation_proven = False

result = {
    "contract": "r46-r12-r4-exact-r12-r3-failure-audit-v1",
    "audit_mode": "READ_ONLY",
    "source_run_dir": str(RUN),
    "stderr_path": str(STDERR),
    "stderr_size": len(stderr.encode()),
    "result_path": str(RESULT),
    "result_size": len(result_text.encode()),
    "result_json_ready": isinstance(result_json, dict),
    "result_json": result_json,
    "trace_lines": trace_lines,
    "stderr_tail": "\n".join(stderr.splitlines()[-180:]),
    "failure_class": failure_class,
    "restore_probe_results": restore_probe_results,
    "native_commit_reached": native_commit_reached,
    "production_mutation_proven": production_mutation_proven,
    "restore_tree_source": restore_fn,
    "commit_terminal_evaluations_source": commit_fn,
    "packing_puct_tree_backup_source": backup_fn,
    "source_files": {
        "restore": {
            "path": str(RESTORE_SRC.relative_to(P)),
            "sha256": sha(RESTORE_SRC),
        },
        "commit": {
            "path": str(COMMIT_SRC.relative_to(P)),
            "sha256": sha(COMMIT_SRC),
        },
        "tree": {
            "path": str(TREE_SRC.relative_to(P)),
            "sha256": sha(TREE_SRC),
        },
        "r12_r3": {
            "path": str(R12_R3_SRC.relative_to(P)),
            "sha256": sha(R12_R3_SRC),
        },
    },
    "source_modified": False,
    "cache_modified": False,
    "production_tree_snapshot_modified": False,
    "production_ledger_modified": False,
    "persistent_native_backup_executed": False,
    "same_tree_continuation_started": False,
    "replay_modified": False,
    "training_started": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys

d = json.load(open(sys.argv[1]))

print("FAILURE_CLASS=" + str(d["failure_class"]))
print("STDERR_SIZE=" + str(d["stderr_size"]))
print("RESULT_SIZE=" + str(d["result_size"]))
print("RESULT_JSON_READY=" + str(bool(d["result_json_ready"])).lower())
print("NATIVE_COMMIT_REACHED=" + str(bool(d["native_commit_reached"])).lower())
print(
    "PRODUCTION_MUTATION_PROVEN="
    + str(bool(d["production_mutation_proven"])).lower()
)

for row in d.get("restore_probe_results") or []:
    print(
        "RESTORE_PROBE "
        f"mode={row.get('mode')} "
        f"status={row.get('status')} "
        f"node_count={row.get('node_count')} "
        f"missing_path_nodes={','.join(row.get('missing_path_node_ids') or [])} "
        f"error={row.get('error')}"
    )

for row in d["trace_lines"]:
    print("R12_TRACE=" + row)

print("R12_STDERR_TAIL_BEGIN")
print(d["stderr_tail"])
print("R12_STDERR_TAIL_END")

for key in (
    "restore_tree_source",
    "commit_terminal_evaluations_source",
    "packing_puct_tree_backup_source",
):
    row = d.get(key)
    if not row:
        continue
    print(f"SOURCE_BLOCK name={key} line={row.get('line')}")
    for line in str(row.get("source", "")).splitlines():
        low = line.lower()
        if any(
            token in low
            for token in (
                "packing_provider",
                "static_geometry",
                "provider_id",
                "visits",
                "value_sum",
                "backup(",
                "apply_multi_root",
                "terminal_evaluation_sha256",
                "snapshot",
                "fingerprint",
            )
        ):
            print(f"SOURCE_LINE name={key} text={line.strip()}")
PY

FAILURE="$(
    grep '^FAILURE_CLASS=' "$DETAILS" | tail -1 | cut -d= -f2-
)"
COMMIT_REACHED="$(
    grep '^NATIVE_COMMIT_REACHED=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
    echo "CLASSIFICATION=R46_R12_R4_R12_R3_FAILURE_EXACTLY_AUDITED_READ_ONLY"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "PRODUCTION_TREE_SNAPSHOT_MODIFIED=false"
    echo "PRODUCTION_LEDGER_MODIFIED=false"
    echo "PERSISTENT_NATIVE_BACKUP_EXECUTED=false"
    echo "SAME_TREE_CONTINUATION_STARTED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"

    echo "FAILURE_CLASS=$FAILURE"
    echo "NATIVE_COMMIT_REACHED=$COMMIT_REACHED"

    grep -E \
'^(RESTORE_PROBE|R12_TRACE|SOURCE_BLOCK|SOURCE_LINE)' \
      "$DETAILS" || true

    echo "NEXT=R46_R12_R5_PATCH_ONLY_THE_CONFIRMED_POST_PROVIDER_RESTORE_OR_NATIVE_BACKUP_FAILURE"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R12_R4_STATUS=PASS"
    echo "REPORT=$REPORT"
    echo "DETAILS=$DETAILS"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
