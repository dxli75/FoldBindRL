#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
CLOSURE="$TMP/121R3C_R8_R3_R4_unrecoverable_evidence_closure.json"
RESULT="$TMP/121R3D_A_exactly_once_native_backup_preflight_workplan.json"
SUMMARY="$TMP/121R3D_A_SUMMARY.txt"
STDERR="$TMP/121R3D_A.stderr"
LOG="$TMP/121R3D_A_build_exactly_once_native_backup_preflight_workplan.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$PROJECT" "$TERMINAL" "$CLOSURE" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile
from pathlib import Path

project, terminal_path, closure_path, result_path = sys.argv[1:]
project = Path(project)
excluded_candidate = "196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce"

with open(terminal_path, "rb") as fh:
    terminal_raw = fh.read()
terminal = json.loads(terminal_raw)
with open(closure_path, encoding="utf-8") as fh:
    closure = json.load(fh)

if hashlib.sha256(terminal_raw).hexdigest() != "4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c":
    raise RuntimeError("terminal evaluation authority changed")
if closure.get("status") != "PASS" or closure.get("candidate_id") != excluded_candidate:
    raise RuntimeError("incomplete-evidence closure is absent")
if terminal.get("candidate_count") != 8 or terminal.get("backup_ready_count") != 7:
    raise RuntimeError("terminal inventory differs")
if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal backup ledger status differs")
if terminal.get("native_terminal_tree_backup_count") != 0:
    raise RuntimeError("native backup already executed")

decisions = terminal.get("decisions")
if not isinstance(decisions, list) or len(decisions) != 8:
    raise RuntimeError("terminal decisions inventory differs")
excluded = [x for x in decisions if x.get("candidate_id") == excluded_candidate]
if len(excluded) != 1 or excluded[0].get("backup_ready") is not False or excluded[0].get("pending_backup_payload") is not None:
    raise RuntimeError("excluded candidate state differs")
ready = [x for x in decisions if x.get("backup_ready") is True]
if len(ready) != 7:
    raise RuntimeError("per-decision backup-ready inventory differs")

snapshot_roots = [
    project / "cache/generation4_resumable_puct_tree_snapshots",
    project / "cache/generation4_resumable_tree_snapshots",
]
snapshot_files = []
for root in snapshot_roots:
    if root.is_dir():
        snapshot_files.extend(sorted(root.glob("*.json")))

snapshot_index = []
parse_failures = []
for path in snapshot_files:
    try:
        raw = path.read_bytes()
        doc = json.loads(raw)
        nodes = doc.get("nodes") or []
        node_ids = set()
        if isinstance(nodes, list):
            node_ids = {str(x.get("node_id")) for x in nodes if isinstance(x, dict) and x.get("node_id")}
        elif isinstance(nodes, dict):
            node_ids = set(map(str, nodes.keys()))
        snapshot_index.append({
            "path": str(path),
            "file_sha256": hashlib.sha256(raw).hexdigest(),
            "snapshot_fingerprint": doc.get("snapshot_fingerprint"),
            "root_id": str(doc.get("root_id")),
            "root_node_id": doc.get("root_node_id"),
            "node_ids": node_ids,
            "node_count": doc.get("node_count", len(node_ids)),
            "wave_index": doc.get("wave_index"),
            "applied_terminal_event_ids": sorted(map(str, doc.get("applied_terminal_event_ids") or [])),
            "total_backups": (doc.get("counters") or {}).get("total_backups") if isinstance(doc.get("counters"), dict) else None,
        })
    except Exception as exc:
        parse_failures.append({"path": str(path), "reason": type(exc).__name__})

ledger_roots = [p for p in (project / "cache").glob("*") if p.is_dir() and any(k in p.name.lower() for k in ("ledger", "backup", "terminal"))]
ledger_files = []
for root in ledger_roots:
    ledger_files.extend(root.rglob("*.json"))

tasks = []
duplicate_event_count = 0
unique_snapshot_count = 0
for decision in ready:
    payload = decision.get("pending_backup_payload")
    if not isinstance(payload, dict):
        raise RuntimeError(f"ready decision lacks pending payload: {decision.get('candidate_id')}")
    required = ("candidate_id", "root_id", "task_id", "terminal_node_id", "source_terminal_decision_fingerprint", "target_value", "path_fingerprint")
    missing = [key for key in required if payload.get(key) is None]
    if missing:
        raise RuntimeError(f"pending payload fields missing for {decision.get('candidate_id')}: {missing}")
    if payload.get("candidate_id") != decision.get("candidate_id") or payload.get("root_id") != decision.get("root_id"):
        raise RuntimeError("decision/payload identity differs")
    if payload.get("source_terminal_decision_fingerprint") != decision.get("decision_fingerprint"):
        raise RuntimeError("decision fingerprint binding differs")
    if float(payload.get("target_value")) != float(decision.get("backup_value")):
        raise RuntimeError("backup value binding differs")
    root_id = str(payload["root_id"])
    terminal_node_id = str(payload["terminal_node_id"])
    candidates = [x for x in snapshot_index if x["root_id"] == root_id and terminal_node_id in x["node_ids"]]
    event_id = hashlib.sha256(json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    embedded_hits = [x["path"] for x in snapshot_index if event_id in x["applied_terminal_event_ids"]]
    text_hits = []
    for ledger in ledger_files:
        try:
            text = ledger.read_text(encoding="utf-8")
        except Exception:
            continue
        if event_id in text or str(payload["source_terminal_decision_fingerprint"]) in text:
            text_hits.append(str(ledger))
    duplicate = bool(embedded_hits or text_hits)
    duplicate_event_count += int(duplicate)
    unique_snapshot_count += int(len(candidates) == 1)
    tasks.append({
        "candidate_id": payload["candidate_id"],
        "root_id": root_id,
        "task_id": payload["task_id"],
        "terminal_node_id": terminal_node_id,
        "path_fingerprint": payload["path_fingerprint"],
        "source_terminal_decision_fingerprint": payload["source_terminal_decision_fingerprint"],
        "target_value": float(payload["target_value"]),
        "event_id": event_id,
        "snapshot_candidate_count": len(candidates),
        "snapshot_candidates": [{k: v for k, v in x.items() if k != "node_ids"} for x in candidates],
        "existing_snapshot_event_hits": embedded_hits,
        "existing_ledger_hits": text_hits,
        "duplicate_event_detected": duplicate,
        "execution_ready": len(candidates) == 1 and not duplicate,
    })

execution_ready_count = sum(x["execution_ready"] for x in tasks)
doc = {
    "contract": "stage121r3d-a-exactly-once-native-backup-preflight-workplan-v1",
    "status": "PASS",
    "terminal_evaluation_sha256": hashlib.sha256(terminal_raw).hexdigest(),
    "candidate_count": 8,
    "excluded_incomplete_evidence_count": 1,
    "backup_task_count": len(tasks),
    "unique_snapshot_task_count": unique_snapshot_count,
    "duplicate_event_count": duplicate_event_count,
    "execution_ready_task_count": execution_ready_count,
    "all_tasks_execution_ready": execution_ready_count == 7,
    "snapshot_file_count_scanned": len(snapshot_index),
    "snapshot_parse_failure_count": len(parse_failures),
    "snapshot_parse_failures": parse_failures,
    "ledger_file_count_scanned": len(ledger_files),
    "tasks": tasks,
    "source_artifacts_changed": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_B_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP" if execution_ready_count == 7 else "121R3D_A_R1_RESOLVE_SNAPSHOT_OR_LEDGER_AMBIGUITY",
}
canonical = json.dumps(doc, sort_keys=True, separators=(",", ":")).encode()
doc["workplan_fingerprint"] = hashlib.sha256(canonical).hexdigest()
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r3da.", dir=os.path.dirname(result_path))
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
import json, sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3D_A_STATUS=PASS\n")
    f.write("EXACTLY_ONCE_NATIVE_BACKUP_PREFLIGHT_COMPLETE=true\n")
    f.write(f"BACKUP_TASK_COUNT={d['backup_task_count']}\n")
    f.write(f"UNIQUE_SNAPSHOT_TASK_COUNT={d['unique_snapshot_task_count']}\n")
    f.write(f"DUPLICATE_EVENT_COUNT={d['duplicate_event_count']}\n")
    f.write(f"EXECUTION_READY_TASK_COUNT={d['execution_ready_task_count']}\n")
    f.write(f"ALL_TASKS_EXECUTION_READY={str(d['all_tasks_execution_ready']).lower()}\n")
    f.write("SOURCE_ARTIFACTS_CHANGED=false\nNATIVE_BACKUP_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3D_A_STATUS=FAIL
RC=14901
REASON=EXACTLY_ONCE_NATIVE_BACKUP_PREFLIGHT_FAILED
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
