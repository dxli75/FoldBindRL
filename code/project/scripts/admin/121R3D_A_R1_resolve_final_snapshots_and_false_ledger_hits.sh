#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
SOURCE="$TMP/121R3D_A_exactly_once_native_backup_preflight_workplan.json"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
RESULT="$TMP/121R3D_A_R1_resolved_exactly_once_native_backup_workplan.json"
SUMMARY="$TMP/121R3D_A_R1_SUMMARY.txt"
STDERR="$TMP/121R3D_A_R1.stderr"
LOG="$TMP/121R3D_A_R1_resolve_final_snapshots_and_false_ledger_hits.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$PROJECT" "$SOURCE" "$TERMINAL" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile
from pathlib import Path

project, source_path, terminal_path, result_path = sys.argv[1:]
project = Path(project)
with open(source_path, encoding="utf-8") as fh:
    source = json.load(fh)
with open(terminal_path, "rb") as fh:
    terminal_raw = fh.read()
terminal = json.loads(terminal_raw)

terminal_sha = hashlib.sha256(terminal_raw).hexdigest()
if terminal_sha != "4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c":
    raise RuntimeError("terminal evaluation authority changed")
if source.get("status") != "PASS" or source.get("backup_task_count") != 7:
    raise RuntimeError("R3D_A source workplan differs")
if source.get("native_backup_executed") is not False:
    raise RuntimeError("source workplan reports native backup execution")
if terminal.get("native_terminal_tree_backup_count") != 0:
    raise RuntimeError("terminal evaluation reports existing native backups")
if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal evaluation is not pending ledger commit")

# Terminal-evaluation artifacts declare future backup payloads. They are not
# commit ledgers and must not count as duplicate execution evidence.
declaration_root = (project / "cache/mcts_portfolio_terminal_evaluations").resolve()

ledger_roots = []
for path in (project / "cache").iterdir():
    if not path.is_dir() or path.resolve() == declaration_root:
        continue
    name = path.name.lower()
    if "ledger" in name or "terminal_backup" in name or "backup_receipt" in name:
        ledger_roots.append(path)
ledger_files = []
for root in ledger_roots:
    ledger_files.extend(sorted(root.rglob("*.json")))

resolved = []
false_declaration_hit_count = 0
actual_duplicate_count = 0
for task in source.get("tasks") or []:
    declaration_hits = task.get("existing_ledger_hits") or []
    if not declaration_hits or any("/mcts_portfolio_terminal_evaluations/" not in x for x in declaration_hits):
        raise RuntimeError(f"unexpected R3D_A duplicate-hit class for {task.get('candidate_id')}")
    false_declaration_hit_count += len(declaration_hits)

    candidates = task.get("snapshot_candidates") or []
    if not candidates:
        raise RuntimeError(f"no snapshot contains terminal node for {task.get('candidate_id')}")
    max_nodes = max(int(x.get("node_count", -1)) for x in candidates)
    finalists = [x for x in candidates if int(x.get("node_count", -1)) == max_nodes]
    if len(finalists) != 1:
        raise RuntimeError(f"final snapshot is not unique for {task.get('candidate_id')}: {len(finalists)}")
    final = finalists[0]
    path = Path(final["path"])
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != final["file_sha256"]:
        raise RuntimeError(f"snapshot changed: {path}")
    snapshot = json.loads(raw)
    if str(snapshot.get("root_id")) != str(task["root_id"]):
        raise RuntimeError("snapshot root binding differs")
    nodes = snapshot.get("nodes") or []
    if isinstance(nodes, list):
        node_ids = {str(x.get("node_id")) for x in nodes if isinstance(x, dict)}
    elif isinstance(nodes, dict):
        node_ids = set(map(str, nodes.keys()))
    else:
        node_ids = set()
    if str(task["terminal_node_id"]) not in node_ids:
        raise RuntimeError("terminal node is absent from selected final snapshot")
    if task["event_id"] in set(map(str, snapshot.get("applied_terminal_event_ids") or [])):
        raise RuntimeError("event already exists in selected snapshot")

    actual_hits = []
    for ledger in ledger_files:
        try:
            text = ledger.read_text(encoding="utf-8")
        except Exception:
            continue
        if task["event_id"] in text:
            actual_hits.append(str(ledger))
    actual_duplicate_count += int(bool(actual_hits))
    resolved.append({
        "candidate_id": task["candidate_id"],
        "root_id": task["root_id"],
        "task_id": task["task_id"],
        "terminal_node_id": task["terminal_node_id"],
        "path_fingerprint": task["path_fingerprint"],
        "source_terminal_decision_fingerprint": task["source_terminal_decision_fingerprint"],
        "target_value": float(task["target_value"]),
        "event_id": task["event_id"],
        "selected_snapshot_path": str(path),
        "selected_snapshot_fingerprint": final.get("snapshot_fingerprint"),
        "selected_snapshot_file_sha256": final["file_sha256"],
        "selected_snapshot_node_count": max_nodes,
        "snapshot_selection_rule": "UNIQUE_MAXIMUM_NODE_COUNT_CONTAINING_TERMINAL_NODE",
        "declaration_hits_reclassified_as_non_commit_evidence": declaration_hits,
        "actual_ledger_hits": actual_hits,
        "execution_ready": not actual_hits,
    })

ready_count = sum(x["execution_ready"] for x in resolved)
if len(resolved) != 7:
    raise RuntimeError("resolved task count differs")
doc = {
    "contract": "stage121r3d-a-r1-resolved-exactly-once-native-backup-workplan-v1",
    "status": "PASS",
    "source_workplan_fingerprint": source.get("workplan_fingerprint"),
    "terminal_evaluation_sha256": terminal_sha,
    "backup_task_count": 7,
    "unique_final_snapshot_task_count": len(resolved),
    "false_declaration_hit_count": false_declaration_hit_count,
    "actual_duplicate_event_count": actual_duplicate_count,
    "execution_ready_task_count": ready_count,
    "all_tasks_execution_ready": ready_count == 7,
    "ledger_file_count_scanned": len(ledger_files),
    "tasks": resolved,
    "source_artifacts_changed": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_B_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP" if ready_count == 7 else "121R3D_A_R2_AUDIT_ACTUAL_LEDGER_DUPLICATES",
}
canonical = json.dumps(doc, sort_keys=True, separators=(",", ":")).encode()
doc["workplan_fingerprint"] = hashlib.sha256(canonical).hexdigest()
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r3dar1.", dir=os.path.dirname(result_path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(doc, fh, sort_keys=True, separators=(",", ":"))
        fh.write("\n")
    os.replace(tmp, result_path)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
print(json.dumps(doc, sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3D_A_R1_STATUS=PASS\n")
    f.write("FINAL_SNAPSHOT_BINDINGS_RESOLVED=true\n")
    f.write("TERMINAL_EVALUATION_DECLARATIONS_ARE_NOT_LEDGER_COMMITS=true\n")
    f.write(f"BACKUP_TASK_COUNT={d['backup_task_count']}\n")
    f.write(f"UNIQUE_FINAL_SNAPSHOT_TASK_COUNT={d['unique_final_snapshot_task_count']}\n")
    f.write(f"FALSE_DECLARATION_HIT_COUNT={d['false_declaration_hit_count']}\n")
    f.write(f"ACTUAL_DUPLICATE_EVENT_COUNT={d['actual_duplicate_event_count']}\n")
    f.write(f"EXECUTION_READY_TASK_COUNT={d['execution_ready_task_count']}\n")
    f.write(f"ALL_TASKS_EXECUTION_READY={str(d['all_tasks_execution_ready']).lower()}\n")
    f.write("SOURCE_ARTIFACTS_CHANGED=false\nNATIVE_BACKUP_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3D_A_R1_STATUS=FAIL
RC=149011
REASON=FINAL_SNAPSHOT_OR_LEDGER_RESOLUTION_FAILED
SOURCE_ARTIFACTS_CHANGED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
