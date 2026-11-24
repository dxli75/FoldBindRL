#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
AUDIT="$TMP/121R3C_R8_R2_exact_search_provider_lineage.json"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
RESULT="$TMP/121R3C_R8_R3_unrecoverable_tier_a_evidence_closure.json"
SUMMARY="$TMP/121R3C_R8_R3_SUMMARY.txt"
STDERR="$TMP/121R3C_R8_R3.stderr"
LOG="$TMP/121R3C_R8_R3_close_unrecoverable_tier_a_evidence_and_advance.log"

mkdir -p "$TMP"
: >"$LOG"
: >"$STDERR"

set +e
"$PYTHON" - "$AUDIT" "$TERMINAL" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile

audit_path, terminal_path, result_path = sys.argv[1:]
candidate_id = "196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce"

with open(audit_path, encoding="utf-8") as fh:
    audit = json.load(fh)
with open(terminal_path, encoding="utf-8") as fh:
    terminal = json.load(fh)

if audit.get("status") != "PASS" or audit.get("candidate_id") != candidate_id:
    raise RuntimeError("exact-search lineage audit is absent or identifies another candidate")
if audit.get("persistent_evidence_hit_count") != 0:
    raise RuntimeError("persistent evidence now exists; deterministic recovery must be attempted instead of closure")
if audit.get("first_tier_replay_status") != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise RuntimeError("first-tier replay status differs from audited failure")
if audit.get("second_tier_replay_status") != "FEASIBLE_BUT_FINGERPRINT_MISMATCH":
    raise RuntimeError("second-tier replay status differs from audited mismatch")
expected = sorted(audit.get("expected_packing_fingerprints") or [])
if len(expected) != 2:
    raise RuntimeError("expected exactly two unresolved historical packing fingerprints")

records = terminal.get("candidates") or terminal.get("records") or terminal.get("evaluations")
if not isinstance(records, list):
    raise RuntimeError("terminal evaluation candidate records are unavailable")
record = next((x for x in records if str(x.get("candidate_id")) == candidate_id), None)
if record is None:
    raise RuntimeError("unrecoverable candidate is absent from terminal evaluation")

reward = record.get("terminal_reward", record.get("reward"))
if reward is None or float(reward) != 0.0:
    raise RuntimeError("incomplete-evidence candidate does not have frozen zero reward")
backup_ready = record.get("backup_ready")
if backup_ready is not False:
    raise RuntimeError("incomplete-evidence candidate is not explicitly excluded from native backup")

ready = [x for x in records if x.get("backup_ready") is True]
if len(records) != 8 or len(ready) != 7:
    raise RuntimeError(f"terminal inventory differs: candidates={len(records)} backup_ready={len(ready)}")

doc = {
    "contract": "stage121r3c-r8-r3-unrecoverable-tier-a-evidence-closure-v1",
    "status": "PASS",
    "candidate_id": candidate_id,
    "root_id": audit.get("root_id"),
    "source_snapshot_fingerprint": audit.get("source_snapshot_fingerprint"),
    "historical_packing_provider_id": (audit.get("snapshot_provider_metadata") or {}).get("packing_provider_id"),
    "unresolved_packing_fingerprints": expected,
    "persistent_evidence_hit_count": 0,
    "first_tier_replay_status": audit.get("first_tier_replay_status"),
    "second_tier_replay_status": audit.get("second_tier_replay_status"),
    "closure_reason": "HISTORICAL_PROVIDER_CONSTRUCTION_AND_PACKING_ASSIGNMENTS_NOT_PERSISTED",
    "terminal_status": "UNRECOVERABLE_INCOMPLETE_EVIDENCE",
    "terminal_reward": 0.0,
    "native_backup_ready": False,
    "candidate_retained_for_audit": True,
    "historical_snapshot_changed": False,
    "physical_labels_fabricated": False,
    "total_candidate_count": len(records),
    "backup_ready_count": len(ready),
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP",
}
payload = json.dumps(doc, sort_keys=True, separators=(",", ":")).encode()
doc["closure_fingerprint"] = hashlib.sha256(payload).hexdigest()
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r8r3.", dir=os.path.dirname(result_path))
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
  cat >"$SUMMARY" <<EOF
STAGE_121R3C_R8_R3_STATUS=PASS
UNRECOVERABLE_TIER_A_EVIDENCE_CLOSURE_COMPLETE=true
UNRECOVERABLE_CANDIDATE_COUNT=1
CANDIDATE_RETAINED_FOR_AUDIT=true
TERMINAL_REWARD=0.0
NATIVE_BACKUP_READY=false
TOTAL_CANDIDATE_COUNT=8
BACKUP_READY_COUNT=7
HISTORICAL_SNAPSHOT_CHANGED=false
PHYSICAL_LABELS_FABRICATED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP
RESULT=$RESULT
LOG=$LOG
EOF
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3C_R8_R3_STATUS=FAIL
RC=14883
REASON=UNRECOVERABLE_EVIDENCE_CLOSURE_PREFLIGHT_FAILED
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
