#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R6_R1
#
# Execute the repaired weighted geometry-only SGD canary on physical GPU3.
# The repaired runner SHA is frozen by R6B.
#
# Allowed write:
#   checkpoints/packing_action_warmup_candidates/<content-sha>.pt
#   /tmp/a_x R6_R1 report/details/log
#
# Forbidden:
#   active Gen3 change, registry change, replay/ledger/Wave2 change,
#   promotion, Stage17, provider/MCTS/terminal evaluation.
#
# The runner itself owns:
#   CPU bootstrap -> GPU3 -> packing_action_* only -> TRAIN-only best epoch
#   -> frozen heldout -> candidate write only if all canary gates pass.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

RUNNER="$PROJECT/scripts/run/run_weighted_geometry_sgd_warmup_gpu3.py"
R6B_REPORT="$LOG_ROOT/120F30E_R9F_C3_R6B_repair_sgd_runner_numerical_change_validator.json"

EXPECTED_RUNNER_SHA="3016c2a0e054ec7d6145b0aa7bac587ae6ef3a55b0d334c8e30aa2bc8c7c247a"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

GEN3="$PROJECT/checkpoints/mcts_policy_value/$EXPECTED_GEN3_SHA.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$EXPECTED_LEDGER_SHA.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$EXPECTED_WAVE2_SHA.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R6_R1_weighted_geometry_only_sgd_gpu3_warmup_canary.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R6_R1_weighted_geometry_only_sgd_gpu3_warmup_canary.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R6_R1_weighted_geometry_only_sgd_gpu3_warmup_canary.log"

mkdir -p "$LOG_ROOT"
rm -f "$REPORT" "$DETAILS" "$LOG"
: > "$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R6_R1_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
[ -f "$RUNNER" ] || fail 120 "REPAIRED_RUNNER_MISSING"
[ -f "$R6B_REPORT" ] || fail 120 "R6B_REPORT_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

RUNNER_SHA="$(sha256sum "$RUNNER" | awk '{print $1}')"
[ "$RUNNER_SHA" = "$EXPECTED_RUNNER_SHA" ] || fail 120 "REPAIRED_RUNNER_SHA_DIFFERS"

# Validate exact R6B authority before GPU use.
rc=0
"$PYTHON" - "$R6B_REPORT" "$EXPECTED_RUNNER_SHA" >>"$LOG" 2>&1 <<'PY' || rc=$?
import json,sys
p,expected_runner=sys.argv[1:]
r=json.load(open(p,encoding="utf-8"))
if r.get("status")!="PASS":
    raise SystemExit("R6B_STATUS_NOT_PASS")
if r.get("classification") != (
    "SGD_RUNNER_NUMERICAL_CHANGE_VALIDATOR_REPAIRED_AND_CPU_PREFLIGHT_PASSED"
):
    raise SystemExit("R6B_CLASSIFICATION_DIFFERS")
if r.get("repaired_runner_sha256")!=expected_runner:
    raise SystemExit("R6B_RUNNER_SHA_DIFFERS")
if r.get("require_all_eight_tensors_bitwise_changed") is not False:
    raise SystemExit("R6B_VALIDATOR_AUTHORITY_DIFFERS")
if r.get("cpu_preflight_passed") is not True:
    raise SystemExit("R6B_CPU_PREFLIGHT_NOT_PASS")
if r.get("gpu_used") is not False or r.get("training_started") is not False:
    raise SystemExit("R6B_SCOPE_DIFFERS")
print("R6B_AUTHORITY_PASS")
PY
[ "$rc" -eq 0 ] || fail 120 "R6B_AUTHORITY_VALIDATION_FAILED"

check_sha() {
  local label="$1"
  local path="$2"
  local expected="$3"
  [ -f "$path" ] || fail 120 "${label}_MISSING"
  local got
  got="$(sha256sum "$path" | awk '{print $1}')"
  [ "$got" = "$expected" ] || fail 120 "${label}_SHA_DIFFERS"
}

check_sha GEN3 "$GEN3" "$EXPECTED_GEN3_SHA"
check_sha REGISTRY "$REGISTRY" "$EXPECTED_REGISTRY_SHA"
check_sha LEDGER "$LEDGER" "$EXPECTED_LEDGER_SHA"
check_sha WAVE2 "$WAVE2" "$EXPECTED_WAVE2_SHA"

# Real GPU3 canary. No external process termination is attempted.
rc=0
CUDA_VISIBLE_DEVICES=3 \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" "$RUNNER" \
  --project "$PROJECT" \
  --learning-rate 0.0002 \
  --epochs 200 \
  --patience 30 \
  --min-free-gib 1.0 \
  --report "$REPORT" \
  --details "$DETAILS" \
  >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  fail "$rc" "REPAIRED_GPU3_CANARY_RUNNER_FAILED"
fi

[ -f "$REPORT" ] || fail 120 "R6_R1_REPORT_MISSING"

# Validate result and frozen production state. Candidate may exist, but active
# authorities must remain unchanged.
rc=0
"$PYTHON" - "$REPORT" >>"$LOG" 2>&1 <<'PY' || rc=$?
import json,sys
r=json.load(open(sys.argv[1],encoding="utf-8"))

status=r.get("status")
classification=r.get("classification")

allowed={
    "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY_READY_FOR_INDEPENDENT_AUDIT",
    "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_TRAIN_SAFE_BUT_HELDOUT_OR_CONTROL_FAILED",
    "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_NO_TRAIN_PARETO_SAFE_CANDIDATE",
}
if classification not in allowed:
    raise SystemExit("R6_R1_CLASSIFICATION_UNEXPECTED:"+str(classification))

if r.get("heldout_used_for_training") is not False:
    raise SystemExit("HELDOUT_TRAINING_LEAKAGE")
if r.get("heldout_used_for_epoch_selection") is not False:
    raise SystemExit("HELDOUT_EPOCH_SELECTION_LEAKAGE")
if r.get("heldout_used_for_lr_selection") is not False:
    raise SystemExit("HELDOUT_LR_SELECTION_LEAKAGE")
if r.get("active_checkpoint_modified") is not False:
    raise SystemExit("ACTIVE_CHECKPOINT_MODIFIED")
if r.get("registry_modified") is not False:
    raise SystemExit("REGISTRY_MODIFIED")
if r.get("replay_modified") is not False:
    raise SystemExit("REPLAY_MODIFIED")
if r.get("ledger_modified") is not False:
    raise SystemExit("LEDGER_MODIFIED")
if r.get("wave2_modified") is not False:
    raise SystemExit("WAVE2_MODIFIED")
if r.get("promotion_allowed") is not False:
    raise SystemExit("PROMOTION_ALLOWED_UNEXPECTEDLY")
if r.get("production_stage17_started") is not False:
    raise SystemExit("PRODUCTION_STAGE17_STARTED")

if classification == (
    "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY_READY_FOR_INDEPENDENT_AUDIT"
):
    if status!="PASS":
        raise SystemExit("READY_CLASSIFICATION_WITHOUT_PASS")
    if r.get("candidate_written") is not True:
        raise SystemExit("READY_WITHOUT_CANDIDATE")
    if r.get("heldout_safe") is not True:
        raise SystemExit("READY_WITHOUT_HELDOUT_SAFE")
    if r.get("original_1c746_control_safe") is not True:
        raise SystemExit("READY_WITHOUT_ORIGINAL_CONTROL_SAFE")
    if r.get("nonpacking_changed_parameter_count")!=0:
        raise SystemExit("NONPACKING_PARAMETER_CHANGED")
    if r.get("all_numerically_resolvable_packing_parameters_changed") is not True:
        raise SystemExit("NUMERICALLY_RESOLVABLE_PACKING_PARAMETER_NOT_CHANGED")
    names=r.get("first_gpu_step_nonzero_gradient_names") or []
    if len(names)!=8:
        raise SystemExit("FIRST_GPU_STEP_GRADIENT_CONNECTIVITY_NOT_EIGHT")
    if r.get("require_all_eight_tensors_bitwise_changed") is not False:
        raise SystemExit("REPAIRED_VALIDATOR_NOT_ACTIVE")

print("R6_R1_RESULT_CONTRACT_PASS")
PY
[ "$rc" -eq 0 ] || fail 120 "R6_R1_RESULT_CONTRACT_FAILED"

check_sha GEN3 "$GEN3" "$EXPECTED_GEN3_SHA"
check_sha REGISTRY "$REGISTRY" "$EXPECTED_REGISTRY_SHA"
check_sha LEDGER "$LEDGER" "$EXPECTED_LEDGER_SHA"
check_sha WAVE2 "$WAVE2" "$EXPECTED_WAVE2_SHA"

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
r=json.load(open(sys.argv[1],encoding="utf-8"))
v=r.get(sys.argv[2])
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R6_R1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "RUNNER_SHA256=$RUNNER_SHA"
echo "OPTIMIZER=$(getf optimizer)"
echo "EPOCHS_COMPLETED=$(getf epochs_completed)"
echo "BEST_EPOCH=$(getf best_epoch)"
echo "BEST_TRAIN_SCORE=$(getf best_train_score)"
echo "HELDOUT_BCE_IMPROVEMENT=$(getf heldout_bce_improvement)"
echo "HELDOUT_MARGIN_IMPROVEMENT=$(getf heldout_margin_improvement)"
echo "HELDOUT_SAFE=$(getf heldout_safe)"
echo "ORIGINAL_1C746_CONTROL_SAFE=$(getf original_1c746_control_safe)"
echo "PACKING_CHANGED_PARAMETER_COUNT=$(getf packing_changed_parameter_count)"
echo "PACKING_CHANGED_PARAMETER_NAMES=$(getf packing_changed_parameter_names)"
echo "PACKING_UNCHANGED_PARAMETER_NAMES=$(getf packing_unchanged_parameter_names)"
echo "FIRST_GPU_STEP_NONZERO_GRADIENT_NAMES=$(getf first_gpu_step_nonzero_gradient_names)"
echo "NUMERICALLY_RESOLVABLE_PACKING_PARAMETER_NAMES=$(getf numerically_resolvable_packing_parameter_names)"
echo "ALL_NUMERICALLY_RESOLVABLE_PACKING_PARAMETERS_CHANGED=$(getf all_numerically_resolvable_packing_parameters_changed)"
echo "NONPACKING_CHANGED_PARAMETER_COUNT=$(getf nonpacking_changed_parameter_count)"
echo "CANDIDATE_WRITTEN=$(getf candidate_written)"
echo "CANDIDATE_SHA256=$(getf candidate_sha256)"
echo "CANDIDATE_PATH=$(getf candidate_path)"
echo "ACTIVE_CHECKPOINT_MODIFIED=$(getf active_checkpoint_modified)"
echo "REGISTRY_MODIFIED=$(getf registry_modified)"
echo "REPLAY_MODIFIED=$(getf replay_modified)"
echo "LEDGER_MODIFIED=$(getf ledger_modified)"
echo "WAVE2_MODIFIED=$(getf wave2_modified)"
echo "PROMOTION_ALLOWED=$(getf promotion_allowed)"
echo "PRODUCTION_STAGE17_STARTED=$(getf production_stage17_started)"
echo "NEXT=$(getf next_stage)"
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
