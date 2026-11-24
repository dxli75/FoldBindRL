#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R19_RESULT="${R19_RESULT:-$OUT_ROOT/121R3G_B_B_R19_mcts_visit_policy_target_and_combined_replay.json}"
RESULT="$OUT_ROOT/121R3G_B_B_R20_policy_value_training_qualification.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_qualify_combined_replay_for_policy_value_training_canary.log"

: >"$STDERR"
: >"$LOG"
set +e
"$PYTHON" - "$R19_RESULT" "$RESULT" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import hashlib, json, math, sys
from pathlib import Path

r19_path, result_path = map(Path, sys.argv[1:])
r19 = json.load(r19_path.open(encoding="utf-8"))
if r19.get("status") != "PASS" \
        or r19.get("combined_policy_value_training_eligible") is not True \
        or not r19.get("combined_replay"):
    raise RuntimeError("R19 combined replay authority is not PASS")

replay_path = Path(r19["combined_replay"])
if replay_path.stem != str(r19.get("combined_replay_sha256", "")):
    raise RuntimeError("R19 result-to-combined-replay identity differs")
replay = json.load(replay_path.open(encoding="utf-8"))
records = replay.get("records")
if not isinstance(records, list) or len(records) != int(replay.get("record_count", -1)):
    raise RuntimeError("combined replay record inventory differs")

event_ids, roots, scaffolds = set(), set(), set()
policy_valid = value_valid = True
for row in records:
    event = row.get("terminal_event_id") or row.get("event_id") \
        or (row.get("terminal_event") or {}).get("terminal_event_id")
    root = row.get("root_id")
    scaffold = row.get("scaffold_id") or (row.get("terminal_event") or {}).get("scaffold_id")
    if event: event_ids.add(str(event))
    if root: roots.add(str(root))
    if scaffold: scaffolds.add(str(scaffold))
    target = row.get("policy_target") or {}
    actions = target.get("actions")
    if not isinstance(actions, list) or not actions:
        policy_valid = False
    else:
        total_p = sum(float(x.get("probability", -1)) for x in actions)
        total_n = sum(int(x.get("visit_count", -1)) for x in actions)
        if not math.isfinite(total_p) or abs(total_p - 1.0) > 1e-8 or total_n < 1:
            policy_valid = False
    value = row.get("terminal_value_target", row.get("value_target"))
    if not isinstance(value, (int, float)) or isinstance(value, bool) \
            or not math.isfinite(float(value)) or not -1.0 <= float(value) <= 1.0:
        value_valid = False

record_count = len(records)
# Existing production trainer requires at least two records and an independent
# grouped train/validation split. One committed event may validate the contract,
# but must never update or promote a checkpoint.
minimum_record_count = 2
independent_split_ready = record_count >= minimum_record_count and len(scaffolds) >= 2
training_ready = policy_valid and value_valid and independent_split_ready

out = {
    "contract": "stage121r3g-b-b-r20-policy-value-training-qualification-v1",
    "status": "PASS",
    "combined_replay_sha256": replay_path.stem,
    "record_count": record_count,
    "unique_terminal_event_count": len(event_ids),
    "unique_root_count": len(roots),
    "unique_scaffold_count": len(scaffolds),
    "minimum_record_count": minimum_record_count,
    "policy_target_semantics_verified": policy_valid,
    "value_target_semantics_verified": value_valid,
    "independent_train_validation_split_ready": independent_split_ready,
    "isolated_policy_value_training_canary_eligible": training_ready,
    "production_rl_training_eligible": False,
    "training_executed": False,
    "candidate_checkpoint_written": False,
    "active_checkpoint_changed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "reason": None if training_ready else "INSUFFICIENT_INDEPENDENT_REAL_COMMITTED_EVENTS",
    "next_stage": (
        "121R3G_B_B_R20_R1_RUN_NON_PROMOTING_POLICY_VALUE_TRAINING_CANARY"
        if training_ready else
        "121R3G_B_B_R20_R1_COLLECT_ADDITIONAL_DISTINCT_COMMITTED_EVENTS"
    ),
}
Path(result_path).write_text(json.dumps(out, sort_keys=True, separators=(",", ":")) + "\n", encoding="utf-8")
print(json.dumps(out, sort_keys=True))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_STATUS=FAIL
RC=1520
REASON=COMBINED_REPLAY_TRAINING_QUALIFICATION_FAILED
TRAINING_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 152
fi

"$PYTHON" - "$RESULT" >"$SUMMARY" <<'PY'
import json, sys
d=json.load(open(sys.argv[1]))
print("STAGE_121R3G_B_B_R20_STATUS=PASS")
print(f"RECORD_COUNT={d['record_count']}")
print(f"UNIQUE_TERMINAL_EVENT_COUNT={d['unique_terminal_event_count']}")
print(f"UNIQUE_SCAFFOLD_COUNT={d['unique_scaffold_count']}")
print(f"POLICY_TARGET_SEMANTICS_VERIFIED={str(d['policy_target_semantics_verified']).lower()}")
print(f"VALUE_TARGET_SEMANTICS_VERIFIED={str(d['value_target_semantics_verified']).lower()}")
print(f"INDEPENDENT_TRAIN_VALIDATION_SPLIT_READY={str(d['independent_train_validation_split_ready']).lower()}")
print(f"ISOLATED_POLICY_VALUE_TRAINING_CANARY_ELIGIBLE={str(d['isolated_policy_value_training_canary_eligible']).lower()}")
print("PRODUCTION_RL_TRAINING_ELIGIBLE=false")
print("TRAINING_EXECUTED=false")
print("CANDIDATE_CHECKPOINT_WRITTEN=false")
print("ACTIVE_CHECKPOINT_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print(f"REASON={d['reason'] or ''}")
print(f"NEXT_STAGE={d['next_stage']}")
PY
cat "$SUMMARY"
