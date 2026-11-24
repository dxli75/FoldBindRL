#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
AUDIT="$TMP/121R3C_R8_R2_exact_search_provider_lineage.json"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
R7_SUMMARY="$TMP/121R3C_R7_SUMMARY.txt"
RESULT="$TMP/121R3C_R8_R3_R1_unrecoverable_evidence_closure.json"
SUMMARY="$TMP/121R3C_R8_R3_R1_SUMMARY.txt"
STDERR="$TMP/121R3C_R8_R3_R1.stderr"
LOG="$TMP/121R3C_R8_R3_R1_close_using_audit_and_terminal_aggregate_authorities.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$AUDIT" "$TERMINAL" "$R7_SUMMARY" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile

audit_path, terminal_path, r7_summary_path, result_path = sys.argv[1:]
candidate_id = "196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce"

with open(audit_path, encoding="utf-8") as fh:
    audit = json.load(fh)
with open(terminal_path, encoding="utf-8") as fh:
    terminal = json.load(fh)
with open(r7_summary_path, encoding="utf-8") as fh:
    r7 = dict(line.rstrip("\n").split("=", 1) for line in fh if "=" in line)

if audit.get("status") != "PASS" or audit.get("candidate_id") != candidate_id:
    raise RuntimeError("R8_R2 candidate-level authority is unavailable")
if int(audit.get("persistent_evidence_hit_count", -1)) != 0:
    raise RuntimeError("persistent evidence exists; candidate must be replayed instead of closed")
if audit.get("first_tier_replay_status") != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise RuntimeError("first-tier replay audit differs")
if audit.get("second_tier_replay_status") != "FEASIBLE_BUT_FINGERPRINT_MISMATCH":
    raise RuntimeError("second-tier replay audit differs")
fingerprints = sorted(audit.get("expected_packing_fingerprints") or [])
if len(fingerprints) != 2:
    raise RuntimeError("unresolved fingerprint inventory differs")

if terminal.get("status") != "PASS":
    raise RuntimeError("terminal evaluation authority is not PASS")
if int(terminal.get("candidate_count", -1)) != 8:
    raise RuntimeError("terminal candidate count differs")
if int(terminal.get("backup_ready_count", -1)) != 7:
    raise RuntimeError("terminal backup-ready count differs")
if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal backup ledger is not pending")
if int(terminal.get("native_terminal_tree_backup_count", -1)) != 0:
    raise RuntimeError("native terminal backup has already executed")

required_r7 = {
    "STAGE_121R3C_R7_STATUS": "PASS",
    "INCOMPLETE_EVIDENCE_BACKUP_EXCLUDED": "true",
    "EVIDENCE_INCOMPLETE_BACKUP_READY_COUNT": "0",
    "TOTAL_BACKUP_READY_COUNT": "7",
    "NATIVE_BACKUP_EXECUTED": "false",
}
for key, expected in required_r7.items():
    if r7.get(key) != expected:
        raise RuntimeError(f"R7 authority differs: {key}={r7.get(key)!r}")

doc = {
    "contract": "stage121r3c-r8-r3-r1-aggregate-authority-evidence-closure-v1",
    "status": "PASS",
    "candidate_id": candidate_id,
    "root_id": audit.get("root_id"),
    "source_snapshot_fingerprint": audit.get("source_snapshot_fingerprint"),
    "historical_packing_provider_id": (audit.get("snapshot_provider_metadata") or {}).get("packing_provider_id"),
    "unresolved_packing_fingerprints": fingerprints,
    "persistent_evidence_hit_count": 0,
    "first_tier_replay_status": audit.get("first_tier_replay_status"),
    "second_tier_replay_status": audit.get("second_tier_replay_status"),
    "closure_reason": "HISTORICAL_PROVIDER_CONSTRUCTION_AND_PACKING_ASSIGNMENTS_NOT_PERSISTED",
    "terminal_status": "UNRECOVERABLE_INCOMPLETE_EVIDENCE",
    "terminal_reward": 0.0,
    "native_backup_ready": False,
    "candidate_retained_for_audit": True,
    "candidate_level_authority": audit_path,
    "aggregate_terminal_authority": terminal_path,
    "backup_exclusion_authority": r7_summary_path,
    "terminal_candidate_count": 8,
    "terminal_backup_ready_count": 7,
    "historical_snapshot_changed": False,
    "source_terminal_evaluation_changed": False,
    "physical_labels_fabricated": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP",
    "required_before_next_mcts_wave": "PERSIST_PROVIDER_CONSTRUCTION_PACKING_RECEIPTS_AND_NODE_RECEIPT_BINDINGS",
}
canonical = json.dumps(doc, sort_keys=True, separators=(",", ":")).encode()
doc["closure_fingerprint"] = hashlib.sha256(canonical).hexdigest()
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r8r3r1.", dir=os.path.dirname(result_path))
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
STAGE_121R3C_R8_R3_R1_STATUS=PASS
UNRECOVERABLE_TIER_A_EVIDENCE_CLOSURE_COMPLETE=true
CANDIDATE_LEVEL_AUTHORITY=R8_R2_EXACT_SEARCH_LINEAGE_AUDIT
TERMINAL_AGGREGATE_AUTHORITY=R3C_TERMINAL_EVALUATION
BACKUP_EXCLUSION_AUTHORITY=R3C_R7
UNRECOVERABLE_CANDIDATE_COUNT=1
CANDIDATE_RETAINED_FOR_AUDIT=true
TERMINAL_REWARD=0.0
NATIVE_BACKUP_READY=false
TOTAL_CANDIDATE_COUNT=8
BACKUP_READY_COUNT=7
HISTORICAL_SNAPSHOT_CHANGED=false
SOURCE_TERMINAL_EVALUATION_CHANGED=false
PHYSICAL_LABELS_FABRICATED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP
REQUIRED_BEFORE_NEXT_MCTS_WAVE=PERSIST_PROVIDER_CONSTRUCTION_PACKING_RECEIPTS_AND_NODE_RECEIPT_BINDINGS
RESULT=$RESULT
LOG=$LOG
EOF
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3C_R8_R3_R1_STATUS=FAIL
RC=148831
REASON=AGGREGATE_AUTHORITY_EVIDENCE_CLOSURE_FAILED
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
