#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
WORKPLAN="$TMP/121R3D_A_R1_resolved_exactly_once_native_backup_workplan.json"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
RESULT="$TMP/121R3D_B_A_native_backup_snapshot_schema.json"
SUMMARY="$TMP/121R3D_B_A_SUMMARY.txt"
STDERR="$TMP/121R3D_B_A.stderr"
LOG="$TMP/121R3D_B_A_audit_native_backup_snapshot_schema.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$WORKPLAN" "$TERMINAL" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile
from pathlib import Path

workplan_path, terminal_path, result_path = sys.argv[1:]
with open(workplan_path, encoding="utf-8") as fh:
    workplan = json.load(fh)
with open(terminal_path, "rb") as fh:
    terminal_raw = fh.read()
terminal = json.loads(terminal_raw)

if workplan.get("status") != "PASS" or workplan.get("all_tasks_execution_ready") is not True:
    raise RuntimeError("resolved backup workplan is not execution-ready")
if workplan.get("actual_duplicate_event_count") != 0 or workplan.get("backup_task_count") != 7:
    raise RuntimeError("resolved backup workplan inventory differs")
if hashlib.sha256(terminal_raw).hexdigest() != workplan.get("terminal_evaluation_sha256"):
    raise RuntimeError("terminal evaluation changed after workplan resolution")

decision_by_candidate = {x["candidate_id"]: x for x in terminal.get("decisions") or []}
snapshot_groups = {}
for task in workplan["tasks"]:
    decision = decision_by_candidate.get(task["candidate_id"])
    if not decision or decision.get("backup_ready") is not True:
        raise RuntimeError("workplan candidate is not backup-ready in terminal authority")
    payload = decision.get("pending_backup_payload")
    if not isinstance(payload, dict):
        raise RuntimeError("backup-ready decision lacks payload")
    path_ids = list(map(str, payload.get("search_path_node_ids") or []))
    if not path_ids or path_ids[-1] != str(task["terminal_node_id"]):
        raise RuntimeError("search path does not terminate at bound terminal node")
    key = task["selected_snapshot_path"]
    snapshot_groups.setdefault(key, []).append({
        "candidate_id": task["candidate_id"],
        "event_id": task["event_id"],
        "target_value": task["target_value"],
        "search_path_node_ids": path_ids,
        "source_terminal_decision_fingerprint": task["source_terminal_decision_fingerprint"],
    })

def scalar_projection(mapping):
    return {str(k): v for k, v in mapping.items() if v is None or isinstance(v, (str, int, float, bool))}

snapshots = []
all_path_node_fields = set()
for path_string, tasks in sorted(snapshot_groups.items()):
    path = Path(path_string)
    raw = path.read_bytes()
    expected = next(x["selected_snapshot_file_sha256"] for x in workplan["tasks"] if x["selected_snapshot_path"] == path_string)
    if hashlib.sha256(raw).hexdigest() != expected:
        raise RuntimeError(f"snapshot changed: {path}")
    doc = json.loads(raw)
    nodes_raw = doc.get("nodes")
    if isinstance(nodes_raw, list):
        nodes = {str(x.get("node_id")): x for x in nodes_raw if isinstance(x, dict) and x.get("node_id")}
        representation = "LIST"
    elif isinstance(nodes_raw, dict):
        nodes = {str(k): v for k, v in nodes_raw.items() if isinstance(v, dict)}
        representation = "DICT"
    else:
        raise RuntimeError("unsupported snapshot node representation")
    relevant_ids = []
    for task in tasks:
        for node_id in task["search_path_node_ids"]:
            if node_id not in nodes:
                raise RuntimeError(f"path node absent from snapshot: {node_id}")
            if node_id not in relevant_ids:
                relevant_ids.append(node_id)
    node_docs = []
    for node_id in relevant_ids:
        node = nodes[node_id]
        all_path_node_fields.update(node.keys())
        nested_shapes = {}
        for key, value in node.items():
            if isinstance(value, dict):
                nested_shapes[str(key)] = {"type": "dict", "keys": sorted(map(str, value.keys())), "scalar_fields": scalar_projection(value)}
            elif isinstance(value, list):
                nested_shapes[str(key)] = {"type": "list", "length": len(value)}
        node_docs.append({
            "node_id": node_id,
            "keys": sorted(map(str, node.keys())),
            "scalar_fields": scalar_projection(node),
            "nested_shapes": nested_shapes,
        })
    snapshots.append({
        "path": path_string,
        "file_sha256": hashlib.sha256(raw).hexdigest(),
        "snapshot_fingerprint": doc.get("snapshot_fingerprint"),
        "root_id": doc.get("root_id"),
        "top_level_keys": sorted(map(str, doc.keys())),
        "top_level_scalar_fields": scalar_projection(doc),
        "counters": doc.get("counters"),
        "applied_terminal_event_ids": doc.get("applied_terminal_event_ids"),
        "nodes_representation": representation,
        "relevant_nodes": node_docs,
        "pending_tasks": tasks,
    })

out = {
    "contract": "stage121r3d-b-a-native-backup-snapshot-schema-audit-v1",
    "status": "PASS",
    "backup_task_count": 7,
    "snapshot_count": len(snapshots),
    "all_path_node_fields": sorted(map(str, all_path_node_fields)),
    "snapshots": snapshots,
    "source_artifacts_changed": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_B_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP_FROM_OBSERVED_SCHEMA",
}
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r3dba.", dir=os.path.dirname(result_path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(out, fh, sort_keys=True, separators=(",", ":"))
        fh.write("\n")
    os.replace(tmp, result_path)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
print(json.dumps(out, sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3D_B_A_STATUS=PASS\n")
    f.write("NATIVE_BACKUP_SNAPSHOT_SCHEMA_AUDIT_COMPLETE=true\n")
    f.write(f"BACKUP_TASK_COUNT={d['backup_task_count']}\n")
    f.write(f"SNAPSHOT_COUNT={d['snapshot_count']}\n")
    f.write("SOURCE_ARTIFACTS_CHANGED=false\nNATIVE_BACKUP_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3D_B_A_STATUS=FAIL
RC=14910
REASON=NATIVE_BACKUP_SNAPSHOT_SCHEMA_AUDIT_FAILED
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
