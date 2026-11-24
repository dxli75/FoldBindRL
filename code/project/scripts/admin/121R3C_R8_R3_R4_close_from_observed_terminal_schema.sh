#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
TERMINAL_SHA="4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/$TERMINAL_SHA.json"
AUDIT="$TMP/121R3C_R8_R2_exact_search_provider_lineage.json"
STRUCTURE="$TMP/121R3C_R8_R3_R3_actual_terminal_artifact_structure.json"
R7_SUMMARY="$TMP/121R3C_R7_SUMMARY.txt"
RESULT="$TMP/121R3C_R8_R3_R4_unrecoverable_evidence_closure.json"
SUMMARY="$TMP/121R3C_R8_R3_R4_SUMMARY.txt"
STDERR="$TMP/121R3C_R8_R3_R4.stderr"
LOG="$TMP/121R3C_R8_R3_R4_close_from_observed_terminal_schema.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$TERMINAL" "$TERMINAL_SHA" "$AUDIT" "$STRUCTURE" "$R7_SUMMARY" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile

terminal_path, terminal_sha, audit_path, structure_path, r7_path, result_path = sys.argv[1:]
candidate_id = "196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce"
expected_fps = sorted([
    "7e10ccc7e76df56785f79a20f381af4d2ce300b876d4c97229265daf5f6487ca",
    "813040c4c376a6df2e5c417349895ea5c0a7b7e6c30dc67743891167070630ea",
])

with open(terminal_path, "rb") as fh:
    terminal_raw = fh.read()
terminal = json.loads(terminal_raw)
with open(audit_path, encoding="utf-8") as fh:
    audit = json.load(fh)
with open(structure_path, encoding="utf-8") as fh:
    structure = json.load(fh)
with open(r7_path, encoding="utf-8") as fh:
    r7 = dict(line.rstrip("\n").split("=", 1) for line in fh if "=" in line)

actual_sha = hashlib.sha256(terminal_raw).hexdigest()
if actual_sha != terminal_sha:
    raise RuntimeError(f"terminal evaluation content changed: {actual_sha}")
if structure.get("status") != "PASS" or structure.get("terminal_file_sha256") != terminal_sha:
    raise RuntimeError("observed terminal-schema audit is unavailable or stale")
if structure.get("target_candidate_occurrences") != ["$.decisions[2].candidate_id"]:
    raise RuntimeError("candidate location differs from observed schema")

if terminal.get("contract") != "mcts-portfolio-terminal-evaluation-v1":
    raise RuntimeError("terminal evaluation contract differs")
if terminal.get("candidate_count") != 8 or terminal.get("backup_ready_count") != 7:
    raise RuntimeError("terminal aggregate inventory differs")
if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal backup ledger is not pending")
if terminal.get("native_terminal_tree_backup_count") != 0:
    raise RuntimeError("native terminal backup has already executed")
decisions = terminal.get("decisions")
if not isinstance(decisions, list) or len(decisions) != 8:
    raise RuntimeError("terminal decisions inventory differs")
matches = [(i, x) for i, x in enumerate(decisions) if x.get("candidate_id") == candidate_id]
if len(matches) != 1 or matches[0][0] != 2:
    raise RuntimeError("unrecoverable candidate is not uniquely located at decisions[2]")
index, decision = matches[0]
if decision.get("contract") != "mcts-portfolio-terminal-decision-v1":
    raise RuntimeError("candidate decision contract differs")
if decision.get("backup_ready") is not False:
    raise RuntimeError("incomplete candidate remains backup-ready")
if decision.get("backup_applied") is not False:
    raise RuntimeError("incomplete candidate backup was applied")
if decision.get("pending_backup_payload") is not None:
    raise RuntimeError("incomplete candidate has a pending backup payload")
if float(decision.get("terminal_reward")) != 0.0:
    raise RuntimeError("incomplete candidate reward is not zero")
if decision.get("native_terminal_tree_backup_count") != 0:
    raise RuntimeError("incomplete candidate has native terminal backups")
if sorted(decision.get("terminal_compatible_packing_fingerprints") or []) != expected_fps:
    raise RuntimeError("candidate packing fingerprint inventory differs")

if audit.get("status") != "PASS" or audit.get("candidate_id") != candidate_id:
    raise RuntimeError("candidate-level lineage authority differs")
if sorted(audit.get("expected_packing_fingerprints") or []) != expected_fps:
    raise RuntimeError("lineage and terminal packing fingerprints differ")
if audit.get("persistent_evidence_hit_count") != 0:
    raise RuntimeError("persistent evidence now exists; closure is forbidden")
if audit.get("first_tier_replay_status") != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise RuntimeError("first-tier replay audit differs")
if audit.get("second_tier_replay_status") != "FEASIBLE_BUT_FINGERPRINT_MISMATCH":
    raise RuntimeError("second-tier replay audit differs")

required_r7 = {
    "STAGE_121R3C_R7_STATUS": "PASS",
    "INCOMPLETE_EVIDENCE_BACKUP_EXCLUDED": "true",
    "EVIDENCE_INCOMPLETE_BACKUP_READY_COUNT": "0",
    "TOTAL_BACKUP_READY_COUNT": "7",
    "NATIVE_BACKUP_EXECUTED": "false",
}
for key, expected in required_r7.items():
    if r7.get(key) != expected:
        raise RuntimeError(f"R7 exclusion authority differs: {key}={r7.get(key)!r}")

if sum(x.get("backup_ready") is True for x in decisions) != 7:
    raise RuntimeError("per-decision backup-ready count differs from aggregate")
if sum(x.get("backup_applied") is True for x in decisions) != 0:
    raise RuntimeError("a terminal backup was unexpectedly applied")

closure = {
    "contract": "stage121r3c-r8-r3-r4-observed-terminal-schema-closure-v1",
    "status": "PASS",
    "candidate_id": candidate_id,
    "decision_index": index,
    "decision_fingerprint": decision.get("decision_fingerprint"),
    "root_id": decision.get("root_id"),
    "path_fingerprint": decision.get("path_fingerprint"),
    "source_snapshot_fingerprint": audit.get("source_snapshot_fingerprint"),
    "historical_packing_provider_id": (audit.get("snapshot_provider_metadata") or {}).get("packing_provider_id"),
    "unresolved_packing_fingerprints": expected_fps,
    "closure_reason": "PACKING_FINGERPRINTS_RECORDED_BUT_RECEIPT_BODIES_NOT_PERSISTED",
    "terminal_status": "UNRECOVERABLE_INCOMPLETE_EVIDENCE",
    "terminal_reward": 0.0,
    "native_backup_ready": False,
    "pending_backup_payload": None,
    "candidate_retained_for_audit": True,
    "terminal_artifact_sha256_verified": True,
    "terminal_artifact_sha256": actual_sha,
    "terminal_candidate_count": 8,
    "terminal_backup_ready_count": 7,
    "historical_snapshot_changed": False,
    "source_terminal_evaluation_changed": False,
    "physical_labels_fabricated": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP",
    "required_before_next_mcts_wave": {
        "packing_fingerprint_recorded": True,
        "packing_receipt_body_persisted": True,
        "node_to_receipt_binding_persisted": True,
        "provider_construction_fingerprint_persisted": True,
        "snapshot_write_requires_receipt_roundtrip": True,
    },
}
canonical = json.dumps(closure, sort_keys=True, separators=(",", ":")).encode()
closure["closure_fingerprint"] = hashlib.sha256(canonical).hexdigest()
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r8r3r4.", dir=os.path.dirname(result_path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(closure, fh, sort_keys=True, separators=(",", ":"))
        fh.write("\n")
    os.replace(tmp, result_path)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
print(json.dumps(closure, sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3C_R8_R3_R4_STATUS=PASS
OBSERVED_TERMINAL_SCHEMA_VERIFIED=true
TERMINAL_ARTIFACT_SHA256_VERIFIED=true
UNRECOVERABLE_TIER_A_EVIDENCE_CLOSURE_COMPLETE=true
DECISION_INDEX=2
UNRECOVERABLE_CANDIDATE_COUNT=1
CANDIDATE_RETAINED_FOR_AUDIT=true
TERMINAL_REWARD=0.0
NATIVE_BACKUP_READY=false
PENDING_BACKUP_PAYLOAD=false
TOTAL_CANDIDATE_COUNT=8
BACKUP_READY_COUNT=7
PACKING_FINGERPRINT_RECORDED=true
PACKING_RECEIPT_BODY_MISSING=true
PACKING_RECEIPT_PERSISTENCE_REQUIRED_BEFORE_NEXT_WAVE=true
HISTORICAL_SNAPSHOT_CHANGED=false
SOURCE_TERMINAL_EVALUATION_CHANGED=false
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
STAGE_121R3C_R8_R3_R4_STATUS=FAIL
RC=148834
REASON=OBSERVED_TERMINAL_SCHEMA_CLOSURE_FAILED
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
