#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R11_R2"
BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json"
RUNNER="$TMP_ROOT/121R3G_B_B_R11_snapshot_roundtrip_runner.py"
EXECUTOR="$TMP_ROOT/121R3G_B_B_R11_execute_and_audit.py"
R9="$TMP_ROOT/121R3G_B_B_R9_core_activation_wiring.json"
STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_snapshot_roundtrip_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
LOG="$TMP_ROOT/${STAGE}_bind_authoritative_tree_identity_and_resume.log"
mkdir -p "$TMP_ROOT" "$STORE"
exec > >(tee "$LOG") 2>&1
fail(){
  printf 'STAGE_121R3G_B_B_R11_R2_LAUNCH_STATUS=FAIL\nRC=15232\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$1" | tee "$SUMMARY"
  exit 152
}
for path in "$BINDING" "$RUNNER" "$EXECUTOR" "$R9"; do
  [[ -f "$path" ]] || fail "MISSING_REQUIRED_AUTHORITY:$path"
done
R6_AUTHORITATIVE_TREE_ID="$($PYTHON - "$BINDING" <<'PY'
import json,sys
doc=json.load(open(sys.argv[1]))
assert doc.get("status")=="PASS", "authoritative tree binding is not PASS"
tree_id=str(doc.get("tree_id", ""))
root_id=str(doc.get("root_id", ""))
assert tree_id and root_id, "authoritative tree/root identity is incomplete"
print(tree_id)
PY
)" || fail AUTHORITATIVE_TREE_IDENTITY_RESOLUTION_FAILED
export PROJECT PYTHON PHYSICAL_GPU_ID R6_AUTHORITATIVE_TREE_ID
"$PYTHON" -m py_compile "$RUNNER" "$EXECUTOR" 2>"$STDERR" || fail ROUNDTRIP_RUNTIME_COMPILE_FAILED
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$STORE" "$R9" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 &
pid=$!
printf '%s\n' "$pid" > "$PID_FILE"
printf 'STAGE_121R3G_B_B_R11_R2_LAUNCH_STATUS=PASS\nAUTHORITATIVE_TREE_IDENTITY_BOUND=true\nAUTHORITATIVE_TREE_ID=%s\nLEGACY_INTERNAL_FINGERPRINT_REPRODUCTION_ALLOWED=true\nNEW_SNAPSHOT_IDENTITY_REQUIREMENT_PRESERVED=true\nBACKGROUND_ACTIVATED_SNAPSHOT_ROUNDTRIP_CANARY_RELAUNCHED=true\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nRESULT=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE_AFTER_PASS=121R3G_B_B_R12_RUN_BOUNDED_PRODUCTION_WAVE_CANARY\n' "$R6_AUTHORITATIVE_TREE_ID" "$pid" "$PID_FILE" "$NOHUP_LOG" "$RESULT" | tee "$SUMMARY"
