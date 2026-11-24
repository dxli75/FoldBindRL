#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
LEDGER="$PROJECT/cache/generation4_native_terminal_backup_ledgers/2d2580ff08b76f9a65e7c49befd0444d42743e71a9138665413bc2918eca9109.json"
RESULT=/tmp/a_x/121R3E_backup_committed_terminal_evaluation_and_replay.json
SUMMARY=/tmp/a_x/121R3E_SUMMARY.txt
STDERR=/tmp/a_x/121R3E.stderr
LOG=/tmp/a_x/121R3E_build_backup_committed_terminal_evaluation_and_replay.log

mkdir -p /tmp/a_x
exec > >(tee "$LOG") 2>&1
set +e
"$PYTHON" - "$PROJECT" "$TERMINAL" "$LEDGER" "$RESULT" 2>"$STDERR" <<'PY'
import copy, hashlib, json, os, sys, tempfile
from pathlib import Path

project, terminal_path, ledger_path, result_path = map(Path, sys.argv[1:])

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()

def digest(value):
    return hashlib.sha256(canonical(value)).hexdigest()

def atomic_immutable(path, value):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    encoded = canonical(value) + b"\n"
    if path.exists():
        if path.read_bytes() != encoded:
            raise RuntimeError(f"immutable artifact differs: {path}")
        return False
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded); handle.flush(); os.fsync(handle.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
    return True

def atomic_result(path, value):
    path = Path(path); path.parent.mkdir(parents=True, exist_ok=True)
    encoded = canonical(value) + b"\n"
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded); handle.flush(); os.fsync(handle.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)

terminal_raw = terminal_path.read_bytes()
ledger_raw = ledger_path.read_bytes()
terminal = json.loads(terminal_raw)
ledger = json.loads(ledger_raw)

terminal_sha = hashlib.sha256(terminal_raw).hexdigest()
if terminal_sha != "4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c":
    raise RuntimeError("source terminal evaluation byte identity differs")
if ledger.get("status") != "COMMITTED" or ledger.get("ledger_fingerprint") != ledger_path.stem:
    raise RuntimeError("native backup ledger is not a committed authority")
if ledger.get("source_terminal_evaluation_sha256") != terminal_sha:
    raise RuntimeError("ledger terminal authority differs")
if ledger.get("applied_event_count") != 7 or ledger.get("native_terminal_backup_count") != 7:
    raise RuntimeError("ledger event inventory differs")
if len(ledger.get("output_snapshots") or []) != 5:
    raise RuntimeError("ledger snapshot inventory differs")
if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("source terminal evaluation is not pending ledger commit")
if terminal.get("native_terminal_tree_backup_count") != 0:
    raise RuntimeError("source terminal evaluation already reports native backup")

snapshot_by_event = {}
for item in ledger["output_snapshots"]:
    path = Path(item["path"])
    if not path.is_file() or path.stem != item["snapshot_fingerprint"]:
        raise RuntimeError("committed snapshot is absent or misnamed")
    doc = json.loads(path.read_bytes())
    if doc.get("snapshot_fingerprint") != item["snapshot_fingerprint"]:
        raise RuntimeError("committed snapshot embedded identity differs")
    if sorted(doc.get("applied_terminal_event_ids") or []) != sorted(item["applied_event_ids"]):
        raise RuntimeError("committed snapshot event inventory differs")
    for event_id in item["applied_event_ids"]:
        if event_id in snapshot_by_event:
            raise RuntimeError("event is bound to more than one output snapshot")
        snapshot_by_event[event_id] = item

receipts = ledger.get("backup_receipts") or []
receipt_by_candidate = {str(x["candidate_id"]): x for x in receipts}
if len(receipt_by_candidate) != 7 or len(snapshot_by_event) != 7:
    raise RuntimeError("candidate/event receipt inventory differs")

committed = copy.deepcopy(terminal)
committed["contract"] = "generation4-native-backup-committed-terminal-evaluation-v1"
committed["source_terminal_evaluation_sha256"] = terminal_sha
committed["native_backup_ledger_fingerprint"] = ledger["ledger_fingerprint"]
committed["native_backup_ledger_path"] = str(ledger_path)
committed["exactly_once_backup_status"] = "COMMITTED"
committed["native_terminal_tree_backup_count"] = 7
committed["backup_committed_candidate_count"] = 7
committed["backup_excluded_incomplete_evidence_candidate_count"] = int(ledger.get("excluded_incomplete_evidence_candidate_count", 0))

updated = 0
excluded = 0
for decision in committed.get("decisions") or []:
    cid = str(decision.get("candidate_id"))
    receipt = receipt_by_candidate.get(cid)
    if receipt is None:
        if decision.get("backup_ready") is False and decision.get("backup_applied") is False:
            decision["backup_commit_status"] = "EXCLUDED_INCOMPLETE_EVIDENCE"
            excluded += 1
        continue
    if decision.get("backup_ready") is not True or decision.get("backup_applied") is not False:
        raise RuntimeError("source decision backup state differs")
    event_id = receipt["event_id"]
    snap = snapshot_by_event.get(event_id)
    if snap is None:
        raise RuntimeError("receipt has no committed output snapshot")
    pending = decision.get("pending_backup_payload") or {}
    if str(decision.get("decision_fingerprint")) != str(receipt["source_terminal_decision_fingerprint"]):
        raise RuntimeError("decision fingerprint differs from committed receipt")
    if str(pending.get("source_terminal_decision_fingerprint")) != str(receipt["source_terminal_decision_fingerprint"]):
        raise RuntimeError("pending payload decision fingerprint differs")
    if str(pending.get("candidate_id")) != cid or str(pending.get("root_id")) != str(receipt["root_id"]):
        raise RuntimeError("pending payload candidate/root identity differs")
    if str(pending.get("terminal_node_id")) != str(receipt["terminal_node_id"]):
        raise RuntimeError("pending payload terminal node differs")
    if list(pending.get("search_path_node_ids") or []) != list(receipt["search_path_node_ids"]):
        raise RuntimeError("pending payload search path differs")
    if abs(float(pending.get("target_value")) - float(receipt["target_value"])) > 1e-12:
        raise RuntimeError("decision target differs from receipt")
    if abs(float(decision.get("backup_value")) - float(receipt["target_value"])) > 1e-12:
        raise RuntimeError("decision backup value differs from receipt")
    decision["backup_applied"] = True
    decision["backup_commit_status"] = "COMMITTED"
    decision["backup_event_id"] = event_id
    decision["backup_output_snapshot_fingerprint"] = snap["snapshot_fingerprint"]
    decision["backup_output_snapshot_path"] = snap["path"]
    decision["backup_receipt"] = copy.deepcopy(receipt)
    updated += 1

if updated != 7 or excluded != 1:
    raise RuntimeError("committed/excluded decision counts differ")

committed_identity_view = copy.deepcopy(committed)
for key in ("artifact_sha256", "cache_path"):
    committed_identity_view.pop(key, None)
committed_sha = digest(committed_identity_view)
committed["artifact_sha256"] = committed_sha
committed_path = project / "cache/mcts_portfolio_terminal_evaluations" / f"{committed_sha}.json"
committed["cache_path"] = str(committed_path)

records = []
for receipt in sorted(receipts, key=lambda x: x["event_id"]):
    snap = snapshot_by_event[receipt["event_id"]]
    record = {
        "contract": "generation4-native-terminal-value-replay-record-v1",
        "candidate_id": receipt["candidate_id"],
        "root_id": receipt["root_id"],
        "terminal_node_id": receipt["terminal_node_id"],
        "search_path_node_ids": receipt["search_path_node_ids"],
        "terminal_value_target": float(receipt["target_value"]),
        "backup_event_id": receipt["event_id"],
        "source_terminal_decision_fingerprint": receipt["source_terminal_decision_fingerprint"],
        "source_snapshot_fingerprint": receipt["source_snapshot_fingerprint"],
        "committed_snapshot_fingerprint": snap["snapshot_fingerprint"],
        "committed_snapshot_path": snap["path"],
        "supervision_kind": "TERMINAL_VALUE_ONLY",
        "policy_target_available": False,
    }
    record["replay_record_id"] = digest(record)
    records.append(record)

if len(records) != 7 or len({x["replay_record_id"] for x in records}) != 7:
    raise RuntimeError("replay inventory differs")

replay = {
    "contract": "generation4-native-terminal-value-replay-v1",
    "status": "PASS",
    "target_id": terminal.get("target_id"),
    "source_terminal_evaluation_sha256": terminal_sha,
    "committed_terminal_evaluation_sha256": committed_sha,
    "native_backup_ledger_fingerprint": ledger["ledger_fingerprint"],
    "record_count": 7,
    "positive_or_shaped_record_count": sum(float(x["terminal_value_target"]) > -1.0 for x in records),
    "hard_negative_record_count": sum(float(x["terminal_value_target"]) == -1.0 for x in records),
    "excluded_incomplete_evidence_count": excluded,
    "records": records,
    "policy_supervision_record_count": 0,
    "value_supervision_record_count": 7,
    "training_started": False,
    "production_rl_training_eligible": False,
    "eligibility_status": "PENDING_REPLAY_AND_PROVENANCE_AUDIT",
}
replay_sha = digest(replay)
replay["artifact_sha256"] = replay_sha
replay_path = project / "cache/generation4_native_terminal_replays" / f"{replay_sha}.json"
replay["cache_path"] = str(replay_path)

terminal_written = atomic_immutable(committed_path, committed)
replay_written = atomic_immutable(replay_path, replay)

# Full readback audit.
terminal_check = json.loads(committed_path.read_bytes())
replay_check = json.loads(replay_path.read_bytes())
if terminal_check.get("artifact_sha256") != committed_sha or terminal_check.get("exactly_once_backup_status") != "COMMITTED":
    raise RuntimeError("committed terminal evaluation roundtrip failed")
if replay_check.get("artifact_sha256") != replay_sha or replay_check.get("record_count") != 7:
    raise RuntimeError("terminal replay roundtrip failed")
if {x["backup_event_id"] for x in replay_check["records"]} != set(ledger["applied_event_ids"]):
    raise RuntimeError("replay-to-ledger event roundtrip differs")

result = {
    "status": "PASS",
    "contract": "stage121r3e-backup-committed-terminal-evaluation-and-replay-v1",
    "committed_terminal_evaluation": str(committed_path),
    "committed_terminal_evaluation_sha256": committed_sha,
    "native_terminal_replay": str(replay_path),
    "native_terminal_replay_sha256": replay_sha,
    "native_backup_ledger": str(ledger_path),
    "native_backup_ledger_fingerprint": ledger["ledger_fingerprint"],
    "committed_candidate_count": 7,
    "replay_record_count": 7,
    "positive_or_shaped_record_count": replay["positive_or_shaped_record_count"],
    "hard_negative_record_count": replay["hard_negative_record_count"],
    "excluded_incomplete_evidence_count": excluded,
    "terminal_artifact_written": terminal_written,
    "replay_artifact_written": replay_written,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3F_AUDIT_NATIVE_TERMINAL_REPLAY_AND_INSTALL_MANDATORY_PACKING_RECEIPT_PERSISTENCE",
}
atomic_result(result_path, result)
print(json.dumps(result, sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3E_STATUS=PASS\n")
    f.write("BACKUP_COMMITTED_TERMINAL_EVALUATION_READY=true\n")
    f.write("NATIVE_TERMINAL_REPLAY_READY=true\n")
    f.write(f"COMMITTED_CANDIDATE_COUNT={d['committed_candidate_count']}\n")
    f.write(f"REPLAY_RECORD_COUNT={d['replay_record_count']}\n")
    f.write(f"POSITIVE_OR_SHAPED_RECORD_COUNT={d['positive_or_shaped_record_count']}\n")
    f.write(f"HARD_NEGATIVE_RECORD_COUNT={d['hard_negative_record_count']}\n")
    f.write(f"EXCLUDED_INCOMPLETE_EVIDENCE_COUNT={d['excluded_incomplete_evidence_count']}\n")
    f.write(f"COMMITTED_TERMINAL_EVALUATION={d['committed_terminal_evaluation']}\n")
    f.write(f"NATIVE_TERMINAL_REPLAY={d['native_terminal_replay']}\n")
    f.write("MODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3E_STATUS=FAIL
RC=150
REASON=BACKUP_COMMITTED_TERMINAL_EVALUATION_OR_REPLAY_BUILD_FAILED
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
