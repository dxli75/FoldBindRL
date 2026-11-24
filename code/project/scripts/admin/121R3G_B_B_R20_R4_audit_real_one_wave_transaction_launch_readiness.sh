#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
R3_RESULT="${R3_RESULT:-$OUT_ROOT/121R3G_B_B_R20_R3_real_wave_stage_adapter_manifest.json}"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_real_one_wave_launch_readiness.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R4.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R4_audit_real_one_wave_transaction_launch_readiness.log"

: >"$STDERR"
: >"$LOG"
set +e
"$PYTHON" - "$PROJECT" "$R3_RESULT" "$RESULT" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import ast, hashlib, json, sys
from pathlib import Path

project, r3_path, result_path = map(Path, sys.argv[1:])
r3=json.load(r3_path.open(encoding="utf-8"))
if r3.get("status") != "PASS" or r3.get("real_wave_stage_adapters_bound") is not True:
    raise RuntimeError("R20_R3 real adapter authority is not PASS")
manifest_path=Path(r3["manifest"])
if manifest_path.stem != str(r3.get("manifest_sha256", "")):
    raise RuntimeError("R20_R3 manifest authority differs")
manifest=json.load(manifest_path.open(encoding="utf-8"))

runner_candidates=[
    project/"scripts/run/run_production_learning_cycle.py",
    project/"scripts/run/run_resumable_production_learning_cycle.py",
]
runner=next((p for p in runner_candidates if p.is_file()), None)
if runner is None:
    raise RuntimeError("production learning-cycle runner is unavailable")
source=runner.read_text(encoding="utf-8")
ast.parse(source)

markers={
    "search":"03_gpu3_mcts_search",
    "esmfold":"06_gpu3_esmfold",
    "boltz2":"09_gpu3_boltz2",
    "terminal_reward":"14_terminal_evaluation",
    "exactly_once_backup":"15_exactly_once_backup",
    "replay_commit":"16_rl_replay",
    "training":"17_gpu3_policy_value_training",
    "promotion":"18_checkpoint_audit_promotion",
}
present={key:(token in source) for key,token in markers.items()}
if not all(present.values()):
    raise RuntimeError("production cycle stage inventory differs")
positions={key:source.index(token) for key,token in markers.items()}
order=["search","esmfold","boltz2","terminal_reward","exactly_once_backup",
       "replay_commit","training","promotion"]
phase_order_verified=all(positions[a] < positions[b] for a,b in zip(order,order[1:]))
if not phase_order_verified:
    raise RuntimeError("production cycle phase order differs")

stop_before_training = any(token in source for token in (
    "--stop-after-replay", "--stop-before-training", "stop_after_replay"
))
transaction_hook = "WaveTerminalTransaction" in source or "wave_terminal_transaction" in source
rewarded_snapshot_hook = (
    "commit_output_snapshot" in source
    or "REWARDED_SNAPSHOT_COMMIT" in source
    or "rewarded_snapshot" in source
)
launch_ready = stop_before_training and transaction_hook and rewarded_snapshot_hook

out={
    "contract":"stage121r3g-b-b-r20-r4-real-one-wave-launch-readiness-v1",
    "status":"PASS",
    "runner":str(runner),
    "runner_source_sha256":hashlib.sha256(runner.read_bytes()).hexdigest(),
    "adapter_manifest_sha256":manifest_path.stem,
    "real_terminal_chain_order_verified":phase_order_verified,
    "search_through_replay_entrypoints_present":True,
    "training_and_promotion_follow_replay":True,
    "stop_before_training_hook_present":stop_before_training,
    "wave_terminal_transaction_hook_present":transaction_hook,
    "rewarded_snapshot_commit_hook_present":rewarded_snapshot_hook,
    "real_one_wave_transaction_launch_ready":launch_ready,
    "real_wave_executed":False,
    "training_executed":False,
    "checkpoint_promotion_executed":False,
    "model_and_checkpoint_changed":False,
    "training_resumed":False,
    "reason":None if launch_ready else "PRODUCTION_RUNNER_REQUIRES_TRANSACTION_AND_STOP_BOUNDARY_PATCH",
    "next_stage":(
        "121R3G_B_B_R20_R5_LAUNCH_ONE_REAL_WAVE_TRANSACTION_CANARY" if launch_ready else
        "121R3G_B_B_R20_R4_R1_PATCH_PRODUCTION_RUNNER_TRANSACTION_AND_STOP_BOUNDARY"
    ),
}
Path(result_path).write_text(json.dumps(out,sort_keys=True,separators=(",",":"))+"\n")
print(json.dumps(out,sort_keys=True))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R4_STATUS=FAIL
RC=1524
REASON=REAL_ONE_WAVE_LAUNCH_READINESS_AUDIT_FAILED
REAL_WAVE_EXECUTED=false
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
import json,sys
d=json.load(open(sys.argv[1]))
print("STAGE_121R3G_B_B_R20_R4_STATUS=PASS")
print("REAL_TERMINAL_CHAIN_ORDER_VERIFIED=true")
print("SEARCH_THROUGH_REPLAY_ENTRYPOINTS_PRESENT=true")
print("TRAINING_AND_PROMOTION_FOLLOW_REPLAY=true")
print(f"STOP_BEFORE_TRAINING_HOOK_PRESENT={str(d['stop_before_training_hook_present']).lower()}")
print(f"WAVE_TERMINAL_TRANSACTION_HOOK_PRESENT={str(d['wave_terminal_transaction_hook_present']).lower()}")
print(f"REWARDED_SNAPSHOT_COMMIT_HOOK_PRESENT={str(d['rewarded_snapshot_commit_hook_present']).lower()}")
print(f"REAL_ONE_WAVE_TRANSACTION_LAUNCH_READY={str(d['real_one_wave_transaction_launch_ready']).lower()}")
print("REAL_WAVE_EXECUTED=false")
print("TRAINING_EXECUTED=false")
print("CHECKPOINT_PROMOTION_EXECUTED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print(f"REASON={d['reason'] or ''}")
print(f"RUNNER={d['runner']}")
print(f"NEXT_STAGE={d['next_stage']}")
PY
cat "$SUMMARY"
