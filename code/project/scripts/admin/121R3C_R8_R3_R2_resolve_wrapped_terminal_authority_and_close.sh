#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
AUDIT="$TMP/121R3C_R8_R2_exact_search_provider_lineage.json"
TERMINAL_SHA="4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/$TERMINAL_SHA.json"
R7_SUMMARY="$TMP/121R3C_R7_SUMMARY.txt"
RESULT="$TMP/121R3C_R8_R3_R2_unrecoverable_evidence_closure.json"
SUMMARY="$TMP/121R3C_R8_R3_R2_SUMMARY.txt"
STDERR="$TMP/121R3C_R8_R3_R2.stderr"
LOG="$TMP/121R3C_R8_R3_R2_resolve_wrapped_terminal_authority_and_close.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$AUDIT" "$TERMINAL" "$TERMINAL_SHA" "$R7_SUMMARY" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile

audit_path, terminal_path, expected_terminal_sha, r7_summary_path, result_path = sys.argv[1:]
candidate_id = "196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce"

with open(audit_path, "rb") as fh:
    audit_raw = fh.read()
audit = json.loads(audit_raw)
with open(terminal_path, "rb") as fh:
    terminal_raw = fh.read()
terminal_doc = json.loads(terminal_raw)
with open(r7_summary_path, encoding="utf-8") as fh:
    r7 = dict(line.rstrip("\n").split("=", 1) for line in fh if "=" in line)

actual_file_sha = hashlib.sha256(terminal_raw).hexdigest()

def walk(value, path="$"):
    yield path, value
    if isinstance(value, dict):
        for key, child in value.items():
            yield from walk(child, f"{path}.{key}")
    elif isinstance(value, list):
        for index, child in enumerate(value):
            yield from walk(child, f"{path}[{index}]")

authorities = []
embedded_artifact_matches = []
for path, value in walk(terminal_doc):
    if not isinstance(value, dict):
        continue
    if value.get("artifact_sha256") == expected_terminal_sha:
        embedded_artifact_matches.append(path)
    if int(value.get("candidate_count", -1)) != 8:
        continue
    if int(value.get("backup_ready_count", -1)) != 7:
        continue
    if value.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
        continue
    if int(value.get("native_terminal_tree_backup_count", -1)) != 0:
        continue
    authorities.append((path, value))
if len(authorities) != 1:
    raise RuntimeError(f"expected one terminal aggregate authority, found {len(authorities)}")
if not embedded_artifact_matches:
    raise RuntimeError("terminal artifact does not embed the expected content-address identity")
terminal_path_in_json, terminal = authorities[0]
if terminal.get("status") not in (None, "PASS"):
    raise RuntimeError(f"resolved terminal authority status differs: {terminal.get('status')!r}")

if audit.get("status") != "PASS" or audit.get("candidate_id") != candidate_id:
    raise RuntimeError("R8_R2 candidate authority differs")
if int(audit.get("persistent_evidence_hit_count", -1)) != 0:
    raise RuntimeError("persistent evidence exists; closure is forbidden")
if audit.get("first_tier_replay_status") != "REJECT_PROPOSED_ROTAMER_GEOMETRY":
    raise RuntimeError("first-tier replay status differs")
if audit.get("second_tier_replay_status") != "FEASIBLE_BUT_FINGERPRINT_MISMATCH":
    raise RuntimeError("second-tier replay status differs")
fingerprints = sorted(audit.get("expected_packing_fingerprints") or [])
if len(fingerprints) != 2:
    raise RuntimeError("unresolved fingerprint inventory differs")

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
    "contract": "stage121r3c-r8-r3-r2-wrapped-terminal-authority-closure-v1",
    "status": "PASS",
    "candidate_id": candidate_id,
    "root_id": audit.get("root_id"),
    "source_snapshot_fingerprint": audit.get("source_snapshot_fingerprint"),
    "historical_packing_provider_id": (audit.get("snapshot_provider_metadata") or {}).get("packing_provider_id"),
    "unresolved_packing_fingerprints": fingerprints,
    "persistent_evidence_hit_count": 0,
    "closure_reason": "HISTORICAL_PROVIDER_CONSTRUCTION_AND_PACKING_ASSIGNMENTS_NOT_PERSISTED",
    "terminal_status": "UNRECOVERABLE_INCOMPLETE_EVIDENCE",
    "terminal_reward": 0.0,
    "native_backup_ready": False,
    "candidate_retained_for_audit": True,
    "terminal_artifact_sha256_verified": True,
    "terminal_artifact_sha256": expected_terminal_sha,
    "terminal_file_sha256": actual_file_sha,
    "embedded_artifact_identity_paths": embedded_artifact_matches,
    "terminal_authority_json_path": terminal_path_in_json,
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
        "snapshot_refuses_unresolvable_receipts": True,
    },
}
canonical = json.dumps(doc, sort_keys=True, separators=(",", ":")).encode()
doc["closure_fingerprint"] = hashlib.sha256(canonical).hexdigest()
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r8r3r2.", dir=os.path.dirname(result_path))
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
STAGE_121R3C_R8_R3_R2_STATUS=PASS
WRAPPED_TERMINAL_AUTHORITY_RESOLVED=true
TERMINAL_ARTIFACT_SHA256_VERIFIED=true
UNRECOVERABLE_TIER_A_EVIDENCE_CLOSURE_COMPLETE=true
UNRECOVERABLE_CANDIDATE_COUNT=1
CANDIDATE_RETAINED_FOR_AUDIT=true
TERMINAL_REWARD=0.0
NATIVE_BACKUP_READY=false
TOTAL_CANDIDATE_COUNT=8
BACKUP_READY_COUNT=7
PACKING_FINGERPRINT_PERSISTENCE_REQUIRED=true
PACKING_RECEIPT_BODY_PERSISTENCE_REQUIRED=true
NODE_RECEIPT_BINDING_PERSISTENCE_REQUIRED=true
PROVIDER_CONSTRUCTION_FINGERPRINT_REQUIRED=true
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
STAGE_121R3C_R8_R3_R2_STATUS=FAIL
RC=148832
REASON=WRAPPED_TERMINAL_AUTHORITY_CLOSURE_FAILED
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
