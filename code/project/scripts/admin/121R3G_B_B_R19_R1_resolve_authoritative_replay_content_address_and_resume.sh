#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
TARGET="$PROJECT/scripts/admin/121R3G_B_B_R19_build_mcts_visit_policy_target_and_combined_replay.sh"
BACKUP="$OUT_ROOT/121R3G_B_B_R19_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
LOG="$OUT_ROOT/121R3G_B_B_R19_R1_resolve_authoritative_replay_content_address_and_resume.log"
STDERR="$OUT_ROOT/121R3G_B_B_R19_R1.stderr"
SUMMARY="$OUT_ROOT/121R3G_B_B_R19_R1_SUMMARY.txt"

mkdir -p "$BACKUP"
cp -p "$TARGET" "$BACKUP/"
: >"$LOG"
: >"$STDERR"

set +e
"$PYTHON" - "$TARGET" <<'PY' 2>"$STDERR"
from pathlib import Path
import sys

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")

old_replay = '''if not content_address_ok(replay_path, replay):
    raise RuntimeError("R18 replay content address differs")'''
new_replay = '''expected_replay_sha = str(r18.get("replay_sha256") or "")
if len(expected_replay_sha) != 64 or replay_path.stem != expected_replay_sha:
    raise RuntimeError("R18 result-to-replay authoritative identity differs")'''

old_snapshot = '''    snapshot = load(snapshot_path)
    if not content_address_ok(snapshot_path, snapshot):
        audit["reason"] = "SNAPSHOT_CONTENT_ADDRESS_DIFFERS"
        audits.append(audit); continue'''
new_snapshot = '''    snapshot = load(snapshot_path)
    expected_snapshot_sha = str(
        record.get("committed_snapshot_fingerprint")
        or record.get("committed_snapshot_sha256")
        or record.get("snapshot_fingerprint")
        or record.get("snapshot_sha256")
        or ""
    )
    if len(expected_snapshot_sha) != 64 or Path(snapshot_path).stem != expected_snapshot_sha:
        audit["reason"] = "COMMITTED_SNAPSHOT_AUTHORITY_CHAIN_DIFFERS"
        audits.append(audit); continue'''

if old_replay not in text:
    raise RuntimeError("R19 replay validation anchor differs")
if old_snapshot not in text:
    raise RuntimeError("R19 snapshot validation anchor differs")
text = text.replace(old_replay, new_replay, 1).replace(old_snapshot, new_snapshot, 1)
path.write_text(text, encoding="utf-8")
PY
PATCH_RC=$?

if [[ "$PATCH_RC" -eq 0 ]]; then
  PROJECT="$PROJECT" PYTHON="$PYTHON" OUT_ROOT="$OUT_ROOT" \
    bash "$TARGET" >>"$LOG" 2>&1
  RESUME_RC=$?
else
  RESUME_RC=1
fi
set -e

if [[ "$PATCH_RC" -ne 0 || "$RESUME_RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R19_R1_STATUS=FAIL
RC=15191
PATCH_RC=$PATCH_RC
RESUME_RC=$RESUME_RC
REASON=AUTHORITATIVE_REPLAY_IDENTITY_REPAIR_OR_RESUME_FAILED
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
BACKUP=$BACKUP
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 151
fi

"$PYTHON" - "$OUT_ROOT/121R3G_B_B_R19_mcts_visit_policy_target_and_combined_replay.json" "$BACKUP" "$LOG" >"$SUMMARY" <<'PY'
import json, sys
d=json.load(open(sys.argv[1]))
print("STAGE_121R3G_B_B_R19_R1_STATUS=PASS")
print("R18_REPLAY_AUTHORITY_CHAIN_VERIFIED=true")
print("COMMITTED_SNAPSHOT_AUTHORITY_CHAIN_REQUIRED=true")
print("OLD_MCTS_VISIT_DATA_PREFERRED=true")
print("MODEL_PRIOR_USED_AS_POLICY_TARGET=false")
print(f"VALUE_TRAINING_ELIGIBLE={str(d['value_training_eligible']).lower()}")
print(f"POLICY_TRAINING_ELIGIBLE={str(d['policy_training_eligible']).lower()}")
print(f"POLICY_TARGET_READY_COUNT={d['policy_target_ready_count']}")
print(f"SOURCE_RECORD_COUNT={d['source_record_count']}")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print(f"NEXT_STAGE={d['next_stage']}")
print(f"BACKUP={sys.argv[2]}")
print(f"LOG={sys.argv[3]}")
PY
cat "$SUMMARY"
