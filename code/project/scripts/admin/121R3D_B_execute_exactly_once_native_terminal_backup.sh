#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
WORKPLAN="$TMP/121R3D_A_R1_resolved_exactly_once_native_backup_workplan.json"
SCHEMA="$TMP/121R3D_B_A_native_backup_snapshot_schema.json"
FP_AUDIT="$TMP/121R3D_B_B_snapshot_fingerprint_algorithms.json"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
RESULT="$TMP/121R3D_B_exactly_once_native_terminal_backup.json"
SUMMARY="$TMP/121R3D_B_SUMMARY.txt"
STDERR="$TMP/121R3D_B.stderr"
LOG="$TMP/121R3D_B_execute_exactly_once_native_terminal_backup.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$PROJECT" "$WORKPLAN" "$SCHEMA" "$FP_AUDIT" "$TERMINAL" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import copy, hashlib, json, os, sys, tempfile
from pathlib import Path

project, workplan_path, schema_path, fp_path, terminal_path, result_path = sys.argv[1:]
project = Path(project)
snapshot_root = project / "cache/generation4_resumable_puct_tree_snapshots"
ledger_root = project / "cache/generation4_native_terminal_backup_ledgers"
snapshot_root.mkdir(parents=True, exist_ok=True)
ledger_root.mkdir(parents=True, exist_ok=True)

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()

def fingerprint(value, excluded_key):
    payload = {k:v for k,v in value.items() if k != excluded_key}
    return hashlib.sha256(canonical(payload)).hexdigest()

def atomic_write_json(path, value):
    path = Path(path)
    encoded = canonical(value) + b"\n"
    if path.exists():
        if path.read_bytes() != encoded:
            raise RuntimeError(f"content-address collision: {path}")
        return False
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(encoded)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
    if path.read_bytes() != encoded:
        raise RuntimeError(f"roundtrip differs: {path}")
    return True

def atomic_replace_json(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    encoded = canonical(value) + b"\n"
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as fh:
            fh.write(encoded)
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)

with open(workplan_path, encoding="utf-8") as fh:
    workplan = json.load(fh)
with open(schema_path, encoding="utf-8") as fh:
    schema = json.load(fh)
with open(fp_path, encoding="utf-8") as fh:
    fp_audit = json.load(fh)
with open(terminal_path, "rb") as fh:
    terminal_raw = fh.read()
terminal = json.loads(terminal_raw)

terminal_sha = hashlib.sha256(terminal_raw).hexdigest()
if terminal_sha != "4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c":
    raise RuntimeError("terminal evaluation changed")
if workplan.get("status") != "PASS" or workplan.get("all_tasks_execution_ready") is not True:
    raise RuntimeError("resolved workplan is not execution-ready")
if workplan.get("actual_duplicate_event_count") != 0 or workplan.get("backup_task_count") != 7:
    raise RuntimeError("resolved workplan inventory differs")
if schema.get("status") != "PASS" or schema.get("backup_task_count") != 7 or schema.get("snapshot_count") != 5:
    raise RuntimeError("snapshot schema authority differs")
if fp_audit.get("status") != "PASS":
    raise RuntimeError("fingerprint audit is unavailable")
if fp_audit.get("valid_node_algorithms") != ["EXCLUDE_NODE_RECORD_FINGERPRINT"]:
    raise RuntimeError("node fingerprint algorithm differs")
if fp_audit.get("valid_snapshot_algorithms") != ["EXCLUDE_SNAPSHOT_FINGERPRINT"]:
    raise RuntimeError("snapshot fingerprint algorithm differs")
if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT" or terminal.get("native_terminal_tree_backup_count") != 0:
    raise RuntimeError("terminal evaluation is not pending first commit")

task_events = sorted(str(x["event_id"]) for x in workplan["tasks"])
if len(task_events) != 7 or len(set(task_events)) != 7:
    raise RuntimeError("event inventory is not seven unique events")
ledger_identity_payload = {
    "contract": "generation4-native-terminal-backup-ledger-v1",
    "source_terminal_evaluation_sha256": terminal_sha,
    "source_workplan_fingerprint": workplan.get("workplan_fingerprint"),
    "event_ids": task_events,
}
ledger_identity = hashlib.sha256(canonical(ledger_identity_payload)).hexdigest()
ledger_path = ledger_root / f"{ledger_identity}.json"

# Idempotent success path: a committed, roundtrip-valid ledger is authoritative.
if ledger_path.exists():
    existing = json.loads(ledger_path.read_bytes())
    if existing.get("ledger_fingerprint") != ledger_identity or existing.get("status") != "COMMITTED":
        raise RuntimeError("existing ledger identity or status differs")
    if sorted(existing.get("applied_event_ids") or []) != task_events:
        raise RuntimeError("existing ledger event inventory differs")
    for item in existing.get("output_snapshots") or []:
        path = Path(item["path"])
        doc = json.loads(path.read_bytes())
        if doc.get("snapshot_fingerprint") != item["snapshot_fingerprint"] or path.stem != item["snapshot_fingerprint"]:
            raise RuntimeError("existing committed snapshot identity differs")
        if fingerprint(doc, "snapshot_fingerprint") != item["snapshot_fingerprint"]:
            raise RuntimeError("existing committed snapshot fingerprint fails roundtrip")
    result = dict(existing)
    result["ledger_path"] = str(ledger_path)
    result["idempotent_reentry"] = True
    atomic_replace_json(result_path, result)
    print(json.dumps(result, sort_keys=True))
    raise SystemExit(0)

decision_by_candidate = {x["candidate_id"]: x for x in terminal.get("decisions") or []}
tasks_by_snapshot = {}
for task in workplan["tasks"]:
    if task.get("execution_ready") is not True or task.get("actual_ledger_hits"):
        raise RuntimeError("workplan task is not clean for execution")
    decision = decision_by_candidate.get(task["candidate_id"])
    if not decision or decision.get("backup_ready") is not True or decision.get("backup_applied") is not False:
        raise RuntimeError("terminal decision is not pending backup")
    payload = decision.get("pending_backup_payload")
    if not isinstance(payload, dict):
        raise RuntimeError("pending backup payload absent")
    if payload.get("source_terminal_decision_fingerprint") != task["source_terminal_decision_fingerprint"]:
        raise RuntimeError("decision fingerprint binding differs")
    if float(payload.get("target_value")) != float(task["target_value"]):
        raise RuntimeError("target value binding differs")
    path_ids = list(map(str, payload.get("search_path_node_ids") or []))
    if not path_ids or path_ids[-1] != str(task["terminal_node_id"]):
        raise RuntimeError("terminal path binding differs")
    enriched = dict(task)
    enriched["search_path_node_ids"] = path_ids
    tasks_by_snapshot.setdefault(task["selected_snapshot_path"], []).append(enriched)

if len(tasks_by_snapshot) != 5:
    raise RuntimeError("expected five source snapshots")

output_snapshots = []
receipts = []
staged_documents = []
for source_path_string, tasks in sorted(tasks_by_snapshot.items()):
    source_path = Path(source_path_string)
    source_raw = source_path.read_bytes()
    expected_sha = tasks[0]["selected_snapshot_file_sha256"]
    if hashlib.sha256(source_raw).hexdigest() != expected_sha:
        raise RuntimeError(f"source snapshot changed: {source_path}")
    source = json.loads(source_raw)
    if source.get("snapshot_fingerprint") != tasks[0]["selected_snapshot_fingerprint"]:
        raise RuntimeError("source snapshot fingerprint binding differs")
    if fingerprint(source, "snapshot_fingerprint") != source.get("snapshot_fingerprint"):
        raise RuntimeError("source snapshot fingerprint is invalid")
    doc = copy.deepcopy(source)
    nodes = doc.get("nodes")
    if not isinstance(nodes, list):
        raise RuntimeError("snapshot nodes are not LIST")
    node_by_id = {str(x.get("node_id")): x for x in nodes if isinstance(x, dict)}
    before = {node_id: {"visits": node["visits"], "value_sum": node["value_sum"]} for node_id,node in node_by_id.items()}
    applied = list(map(str, doc.get("applied_terminal_event_ids") or []))
    counters = doc.get("counters")
    if not isinstance(counters, dict):
        raise RuntimeError("snapshot counters absent")
    before_native = int(counters.get("native_terminal_backup_count", 0))
    before_total = int(counters.get("total_leaf_backup_count", 0))
    for task in sorted(tasks, key=lambda x: x["event_id"]):
        if task["event_id"] in applied:
            raise RuntimeError("event already applied in source snapshot")
        target = float(task["target_value"])
        for node_id in task["search_path_node_ids"]:
            node = node_by_id.get(node_id)
            if node is None:
                raise RuntimeError(f"path node absent: {node_id}")
            node["visits"] = int(node["visits"]) + 1
            node["value_sum"] = float(node["value_sum"]) + target
            node["node_record_fingerprint"] = fingerprint(node, "node_record_fingerprint")
        applied.append(task["event_id"])
        counters["native_terminal_backup_count"] = int(counters.get("native_terminal_backup_count", 0)) + 1
        counters["total_leaf_backup_count"] = int(counters.get("total_leaf_backup_count", 0)) + 1
        receipts.append({
            "event_id": task["event_id"],
            "candidate_id": task["candidate_id"],
            "root_id": task["root_id"],
            "terminal_node_id": task["terminal_node_id"],
            "search_path_node_ids": task["search_path_node_ids"],
            "target_value": target,
            "source_terminal_decision_fingerprint": task["source_terminal_decision_fingerprint"],
            "source_snapshot_fingerprint": source.get("snapshot_fingerprint"),
        })
    doc["applied_terminal_event_ids"] = applied
    doc["snapshot_fingerprint"] = fingerprint(doc, "snapshot_fingerprint")
    output_path = snapshot_root / f"{doc['snapshot_fingerprint']}.json"
    # Full roundtrip validation before anything is committed.
    if len(applied) != len(tasks):
        raise RuntimeError("applied event count differs")
    if counters["native_terminal_backup_count"] != before_native + len(tasks):
        raise RuntimeError("native backup counter differs")
    if counters["total_leaf_backup_count"] != before_total + len(tasks):
        raise RuntimeError("total leaf backup counter differs")
    for node in nodes:
        if fingerprint(node, "node_record_fingerprint") != node.get("node_record_fingerprint"):
            raise RuntimeError("node fingerprint verification failed")
    if fingerprint(doc, "snapshot_fingerprint") != doc["snapshot_fingerprint"]:
        raise RuntimeError("output snapshot fingerprint verification failed")
    changes = []
    for node_id, old in before.items():
        node = node_by_id[node_id]
        if node["visits"] != old["visits"] or node["value_sum"] != old["value_sum"]:
            changes.append({"node_id":node_id,"visits_before":old["visits"],"visits_after":node["visits"],"value_sum_before":old["value_sum"],"value_sum_after":node["value_sum"]})
    staged_documents.append((output_path, doc))
    output_snapshots.append({
        "root_id": doc["root_id"],
        "source_snapshot_path": str(source_path),
        "source_snapshot_fingerprint": source["snapshot_fingerprint"],
        "path": str(output_path),
        "snapshot_fingerprint": doc["snapshot_fingerprint"],
        "applied_event_ids": sorted(x["event_id"] for x in tasks),
        "native_terminal_backup_count_before": before_native,
        "native_terminal_backup_count_after": counters["native_terminal_backup_count"],
        "total_leaf_backup_count_before": before_total,
        "total_leaf_backup_count_after": counters["total_leaf_backup_count"],
        "changed_nodes": changes,
    })

if len(receipts) != 7 or len(output_snapshots) != 5:
    raise RuntimeError("staged output inventory differs")

# Materialize immutable snapshots first. They are unreachable until the ledger
# is committed, so an interruption cannot create a partial authoritative run.
new_snapshot_write_count = 0
for path, doc in staged_documents:
    new_snapshot_write_count += int(atomic_write_json(path, doc))

ledger = {
    **ledger_identity_payload,
    "ledger_fingerprint": ledger_identity,
    "status": "COMMITTED",
    "applied_event_count": 7,
    "applied_event_ids": task_events,
    "source_snapshot_count": 5,
    "output_snapshot_count": 5,
    "output_snapshots": output_snapshots,
    "backup_receipts": sorted(receipts, key=lambda x:x["event_id"]),
    "excluded_incomplete_evidence_candidate_count": 1,
    "native_terminal_backup_count": 7,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3E_BUILD_NATIVE_BACKUP_COMMITTED_TERMINAL_EVALUATION_AND_REPLAY",
}
new_ledger_write = atomic_write_json(ledger_path, ledger)

# Commit roundtrip.
committed = json.loads(ledger_path.read_bytes())
if committed.get("ledger_fingerprint") != ledger_identity or committed.get("status") != "COMMITTED":
    raise RuntimeError("ledger commit roundtrip failed")
for item in output_snapshots:
    doc = json.loads(Path(item["path"]).read_bytes())
    if fingerprint(doc, "snapshot_fingerprint") != item["snapshot_fingerprint"]:
        raise RuntimeError("committed snapshot roundtrip failed")
    if sorted(doc.get("applied_terminal_event_ids") or []) != sorted(item["applied_event_ids"]):
        raise RuntimeError("committed snapshot event roundtrip failed")

result = dict(ledger)
result.update({
    "ledger_path": str(ledger_path),
    "new_snapshot_write_count": new_snapshot_write_count,
    "new_ledger_write": bool(new_ledger_write),
    "idempotent_reentry": False,
})
atomic_replace_json(result_path, result)
print(json.dumps(result, sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3D_B_STATUS=PASS\n")
    f.write("EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP_COMMITTED=true\n")
    f.write(f"APPLIED_EVENT_COUNT={d['applied_event_count']}\n")
    f.write(f"SOURCE_SNAPSHOT_COUNT={d['source_snapshot_count']}\n")
    f.write(f"OUTPUT_SNAPSHOT_COUNT={d['output_snapshot_count']}\n")
    f.write(f"NATIVE_TERMINAL_BACKUP_COUNT={d['native_terminal_backup_count']}\n")
    f.write(f"IDEMPOTENT_REENTRY={str(d.get('idempotent_reentry',False)).lower()}\n")
    f.write(f"LEDGER={d.get('ledger_path','')}\n")
    f.write("MODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3D_B_STATUS=FAIL
RC=1491
REASON=EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP_FAILED
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
