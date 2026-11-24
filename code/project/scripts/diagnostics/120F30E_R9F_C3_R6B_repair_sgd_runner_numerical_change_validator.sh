#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R6B
#
# Repair ONLY:
#   scripts/run/run_weighted_geometry_sgd_warmup_gpu3.py
#
# R6A_R1 proved that the previous validator requiring all 8 packing_action
# tensors to be bitwise changed is invalid for float32 SGD at lr=2e-4.
#
# New fail-closed validator:
#   1) exact R6A_R1 numerical authority must PASS;
#   2) all 8 packing_action tensors must have nonzero first-step GPU gradients;
#   3) non-packing tensors remain bitwise unchanged;
#   4) every packing tensor with an audited >=1 local-ULP update must change;
#   5) all-8 bitwise-change is no longer required.
#
# No src/foldbindrl/** changes.
# No checkpoint/registry/replay/ledger/Wave2 changes.
# Installer performs CPU-only preflight; it does NOT launch R6 training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

TARGET="$PROJECT/scripts/run/run_weighted_geometry_sgd_warmup_gpu3.py"
R6A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R6A_R1_sgd_float32_parameter_update_resolution.json"

EXPECTED_PREDECESSOR_RUNNER_SHA="c6423c46df23d4d86877855a199c35531916600e79a476d1caf478d1cfe28119"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

BACKUP_ROOT="$LOG_ROOT/120F30E_R9F_C3_R6B_backup"
REPORT="$LOG_ROOT/120F30E_R9F_C3_R6B_repair_sgd_runner_numerical_change_validator.json"
LOG="$LOG_ROOT/120F30E_R9F_C3_R6B_repair_sgd_runner_numerical_change_validator.log"

mkdir -p "$BACKUP_ROOT" "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R6B_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$TARGET" ] || fail 120 "TARGET_RUNNER_MISSING"
[ -f "$R6A_REPORT" ] || fail 120 "R6A_R1_REPORT_MISSING"

TARGET_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"
[ "$TARGET_SHA" = "$EXPECTED_PREDECESSOR_RUNNER_SHA" ] \
  || fail 120 "TARGET_RUNNER_SHA_DIFFERS"

check_sha() {
  local label="$1"
  local path="$2"
  local expected="$3"
  [ -f "$path" ] || fail 120 "${label}_MISSING"
  local got
  got="$(sha256sum "$path" | awk '{print $1}')"
  [ "$got" = "$expected" ] || fail 120 "${label}_SHA_DIFFERS"
}

check_sha MODEL "$MODEL" "$EXPECTED_MODEL_SHA"
check_sha FEAS "$FEAS" "$EXPECTED_FEAS_SHA"
check_sha MASK "$MASK" "$EXPECTED_MASK_SHA"
check_sha TRAINER "$TRAINER" "$EXPECTED_TRAINER_SHA"
check_sha GEN3 "$GEN3" "$EXPECTED_GEN3_SHA"
check_sha REGISTRY "$REGISTRY" "$EXPECTED_REGISTRY_SHA"
check_sha LEDGER "$LEDGER" "$EXPECTED_LEDGER_SHA"
check_sha WAVE2 "$WAVE2" "$EXPECTED_WAVE2_SHA"

# Validate R6A_R1 authority before any file modification.
rc=0
"$PYTHON" - "$R6A_REPORT" "$EXPECTED_PREDECESSOR_RUNNER_SHA" >>"$LOG" 2>&1 <<'PY' || rc=$?
import json,sys
p,expected_runner=sys.argv[1:]
r=json.load(open(p,encoding="utf-8"))

if r.get("status")!="PASS":
    raise SystemExit("R6A_R1_STATUS_NOT_PASS")
if r.get("classification") != (
    "FLOAT32_RESOLUTION_EXPLAINS_PARTIAL_PARAMETER_NONCHANGE_"
    "R6_ALL_EIGHT_CHANGED_VALIDATOR_IS_TOO_STRICT"
):
    raise SystemExit("R6A_R1_CLASSIFICATION_DIFFERS")
if r.get("sgd_runner_sha256")!=expected_runner:
    raise SystemExit("R6A_R1_PREDECESSOR_RUNNER_SHA_DIFFERS")
if abs(float(r.get("learning_rate"))-2e-4)>1e-12:
    raise SystemExit("R6A_R1_LEARNING_RATE_DIFFERS")
if r.get("all_eight_have_nonzero_gradient") is not True:
    raise SystemExit("R6A_R1_GRADIENT_CONNECTIVITY_NOT_READY")
if r.get("r6_change_pattern_reproduced") is not True:
    raise SystemExit("R6A_R1_CHANGE_PATTERN_NOT_REPRODUCED")
if r.get("unchanged_tensors_have_no_update_ge_half_ulp") is not True:
    raise SystemExit("R6A_R1_UNCHANGED_NOT_BELOW_HALF_ULP")
if r.get("every_tensor_with_update_ge_one_ulp_changes") is not True:
    raise SystemExit("R6A_R1_ONE_ULP_CHANGE_CONTRACT_NOT_READY")

per=r.get("per_parameter")
if not isinstance(per,dict) or len(per)!=8:
    raise SystemExit("R6A_R1_PARAMETER_AUDIT_COUNT_DIFFERS")

required={
    name
    for name,row in per.items()
    if int(row.get("predicted_update_ge_one_ulp_count",-1))>0
}
expected_required={
    "packing_action_encoder.3.bias",
    "packing_action_encoder.3.weight",
    "packing_action_head.1.bias",
    "packing_action_head.2.bias",
    "packing_action_head.2.weight",
}
if required!=expected_required:
    raise SystemExit(
        "R6A_R1_RESOLVABLE_PARAMETER_SET_DIFFERS:"
        + json.dumps(sorted(required))
    )
print("R6A_R1_AUTHORITY_PASS")
PY

[ "$rc" -eq 0 ] || fail 120 "R6A_R1_AUTHORITY_VALIDATION_FAILED"

R6A_SHA="$(sha256sum "$R6A_REPORT" | awk '{print $1}')"
ts="$(date +%Y%m%d_%H%M%S)"
BACKUP="$BACKUP_ROOT/run_weighted_geometry_sgd_warmup_gpu3.py.$ts.bak"
cp -a "$TARGET" "$BACKUP" || fail 120 "BACKUP_FAILED"

tmp="$TARGET.tmp.$$"
trap 'rm -f "$tmp"' EXIT
cp -a "$TARGET" "$tmp"

# Exact patch.
rc=0
"$PYTHON" - "$tmp" >>"$LOG" 2>&1 <<'PY' || rc=$?
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text(encoding="utf-8")

replacements=[]

replacements.append((
'''    p.add_argument(
        "--r4a-report",
        default="/tmp/a_x/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json",
    )
    p.add_argument(
        "--runtime-assets",
''',
'''    p.add_argument(
        "--r4a-report",
        default="/tmp/a_x/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json",
    )
    p.add_argument(
        "--r6a-report",
        default="/tmp/a_x/120F30E_R9F_C3_R6A_R1_sgd_float32_parameter_update_resolution.json",
    )
    p.add_argument(
        "--runtime-assets",
'''
))

replacements.append((
'''        "r4a": Path(args.r4a_report).resolve(),
        "runtime": Path(args.runtime_assets).resolve(),
''',
'''        "r4a": Path(args.r4a_report).resolve(),
        "r6a": Path(args.r6a_report).resolve(),
        "runtime": Path(args.runtime_assets).resolve(),
'''
))

replacements.append((
'''def gpu_free_gib(device_index: int = 0) -> float:
''',
'''def verify_numerical_change_validator_authority(
    paths: dict[str, Path],
) -> tuple[dict, set[str]]:
    if not paths["r6a"].is_file():
        raise RuntimeError("R6A_R1_REPORT_MISSING")

    r6a = json.loads(paths["r6a"].read_text(encoding="utf-8"))
    if r6a.get("status") != "PASS":
        raise RuntimeError("R6A_R1_STATUS_NOT_PASS")
    if r6a.get("classification") != (
        "FLOAT32_RESOLUTION_EXPLAINS_PARTIAL_PARAMETER_NONCHANGE_"
        "R6_ALL_EIGHT_CHANGED_VALIDATOR_IS_TOO_STRICT"
    ):
        raise RuntimeError("R6A_R1_CLASSIFICATION_DIFFERS")
    if r6a.get("sgd_runner_sha256") != (
        "c6423c46df23d4d86877855a199c35531916600e79a476d1caf478d1cfe28119"
    ):
        raise RuntimeError("R6A_R1_PREDECESSOR_RUNNER_SHA_DIFFERS")
    if abs(float(r6a.get("learning_rate")) - EXPECTED_SGD_LR) > 1e-12:
        raise RuntimeError("R6A_R1_LEARNING_RATE_DIFFERS")
    if r6a.get("all_eight_have_nonzero_gradient") is not True:
        raise RuntimeError("R6A_R1_GRADIENT_CONNECTIVITY_NOT_READY")
    if r6a.get("r6_change_pattern_reproduced") is not True:
        raise RuntimeError("R6A_R1_CHANGE_PATTERN_NOT_REPRODUCED")
    if r6a.get("unchanged_tensors_have_no_update_ge_half_ulp") is not True:
        raise RuntimeError("R6A_R1_UNCHANGED_NOT_BELOW_HALF_ULP")
    if r6a.get("every_tensor_with_update_ge_one_ulp_changes") is not True:
        raise RuntimeError("R6A_R1_ONE_ULP_CONTRACT_NOT_READY")

    per = r6a.get("per_parameter")
    if not isinstance(per, dict) or len(per) != 8:
        raise RuntimeError("R6A_R1_PARAMETER_AUDIT_COUNT_DIFFERS")

    required = {
        name
        for name, row in per.items()
        if int(row.get("predicted_update_ge_one_ulp_count", -1)) > 0
    }
    if not required:
        raise RuntimeError("R6A_R1_NO_RESOLVABLE_PARAMETERS")
    return r6a, required


def gpu_free_gib(device_index: int = 0) -> float:
'''
))

replacements.append((
'''    verify_frozen(paths)
    r3, r4a = verify_authority(paths, args.learning_rate)

    if not paths["runtime"].is_file():
''',
'''    verify_frozen(paths)
    r3, r4a = verify_authority(paths, args.learning_rate)
    r6a, numerically_resolvable_packing_names = (
        verify_numerical_change_validator_authority(paths)
    )

    if not paths["runtime"].is_file():
'''
))

replacements.append((
'''            "trainable_parameter_count": len(cpu_named),
            "bootstrap_status": bootstrap.get("status"),
            "cpu_bootstrap_before_gpu_move": True,
''',
'''            "trainable_parameter_count": len(cpu_named),
            "bootstrap_status": bootstrap.get("status"),
            "numerical_validator_authority": {
                "r6a_report_sha256": sha256_file(paths["r6a"]),
                "all_eight_have_nonzero_gradient": True,
                "required_numerically_resolvable_packing_names":
                    sorted(numerically_resolvable_packing_names),
                "require_all_eight_tensors_bitwise_changed": False,
            },
            "cpu_bootstrap_before_gpu_move": True,
'''
))

replacements.append((
'''    history = []

    for epoch in range(1, args.epochs + 1):
''',
'''    history = []
    first_step_nonzero_gradient_names: set[str] = set()

    for epoch in range(1, args.epochs + 1):
'''
))

replacements.append((
'''        for name, p in named_params:
            if p.grad is None:
                raise RuntimeError(f"PACKING_ACTION_GRADIENT_MISSING:{name}")
            if not torch.isfinite(p.grad).all():
                raise RuntimeError(f"PACKING_ACTION_GRADIENT_NONFINITE:{name}")

        optimizer.step()
''',
'''        for name, p in named_params:
            if p.grad is None:
                raise RuntimeError(f"PACKING_ACTION_GRADIENT_MISSING:{name}")
            if not torch.isfinite(p.grad).all():
                raise RuntimeError(f"PACKING_ACTION_GRADIENT_NONFINITE:{name}")
            if epoch == 1 and torch.count_nonzero(p.grad.detach()).item() > 0:
                first_step_nonzero_gradient_names.add(name)

        if epoch == 1:
            expected_first_step_names = {name for name, _ in named_params}
            if first_step_nonzero_gradient_names != expected_first_step_names:
                raise RuntimeError(
                    "FIRST_GPU_STEP_GRADIENT_CONNECTIVITY_DIFFERS:"
                    + json.dumps(sorted(first_step_nonzero_gradient_names))
                )

        optimizer.step()
'''
))

replacements.append((
'''    if nonpacking_changed:
        raise RuntimeError(
            "NONPACKING_PARAMETER_CHANGED:"
            + json.dumps(nonpacking_changed)
        )
    if len(packing_changed) != len(packing_names):
        raise RuntimeError(
            "NOT_ALL_PACKING_ACTION_PARAMETERS_CHANGED:"
            + json.dumps(packing_changed)
        )

    candidate_allowed = (
''',
'''    if nonpacking_changed:
        raise RuntimeError(
            "NONPACKING_PARAMETER_CHANGED:"
            + json.dumps(nonpacking_changed)
        )

    changed_set = set(packing_changed)
    missing_resolvable = sorted(
        numerically_resolvable_packing_names - changed_set
    )
    if missing_resolvable:
        raise RuntimeError(
            "NUMERICALLY_RESOLVABLE_PACKING_PARAMETERS_DID_NOT_CHANGE:"
            + json.dumps(missing_resolvable)
        )

    if first_step_nonzero_gradient_names != set(packing_names):
        raise RuntimeError(
            "FIRST_GPU_STEP_GRADIENT_CONNECTIVITY_NOT_ALL_EIGHT:"
            + json.dumps(sorted(first_step_nonzero_gradient_names))
        )

    candidate_allowed = (
'''
))

replacements.append((
'''                "r4a_report_sha256": sha256_file(paths["r4a"]),
                "dataset_sha256": EXPECTED_DATASET_SHA,
''',
'''                "r4a_report_sha256": sha256_file(paths["r4a"]),
                "r6a_report_sha256": sha256_file(paths["r6a"]),
                "dataset_sha256": EXPECTED_DATASET_SHA,
'''
))

replacements.append((
'''                "best_epoch_selected_from_train_only": True,
            },
''',
'''                "best_epoch_selected_from_train_only": True,
                "numerical_change_validator": {
                    "all_eight_first_step_gradients_nonzero": True,
                    "required_numerically_resolvable_packing_names":
                        sorted(numerically_resolvable_packing_names),
                    "require_all_eight_tensors_bitwise_changed": False,
                    "nonpacking_parameters_must_remain_unchanged": True,
                },
            },
'''
))

replacements.append((
'''        "packing_changed_parameter_count": len(packing_changed),
        "nonpacking_changed_parameter_count": len(nonpacking_changed),
        "packing_changed_parameter_names": packing_changed,
''',
'''        "packing_changed_parameter_count": len(packing_changed),
        "nonpacking_changed_parameter_count": len(nonpacking_changed),
        "packing_changed_parameter_names": packing_changed,
        "packing_unchanged_parameter_names":
            sorted(set(packing_names) - set(packing_changed)),
        "first_gpu_step_nonzero_gradient_names":
            sorted(first_step_nonzero_gradient_names),
        "numerically_resolvable_packing_parameter_names":
            sorted(numerically_resolvable_packing_names),
        "all_numerically_resolvable_packing_parameters_changed":
            not bool(
                numerically_resolvable_packing_names - set(packing_changed)
            ),
        "require_all_eight_tensors_bitwise_changed": False,
        "r6a_report_sha256": sha256_file(paths["r6a"]),
'''
))

for index,(old,new) in enumerate(replacements,1):
    count=text.count(old)
    if count!=1:
        raise SystemExit(f"PATCH_POINT_{index}_COUNT_DIFFERS:{count}")
    text=text.replace(old,new,1)

path.write_text(text,encoding="utf-8")
print("PATCH_PASS")
PY

if [ "$rc" -ne 0 ]; then
  cp -a "$BACKUP" "$TARGET"
  fail 120 "RUNNER_EXACT_PATCH_FAILED_ROLLED_BACK"
fi

chmod 750 "$tmp"

"$PYTHON" -m py_compile "$tmp" >>"$LOG" 2>&1 || {
  cp -a "$BACKUP" "$TARGET"
  fail 120 "PATCHED_RUNNER_PY_COMPILE_FAILED_ROLLED_BACK"
}

rc=0
"$PYTHON" - "$tmp" >>"$LOG" 2>&1 <<'PY' || rc=$?
import ast,sys
p=sys.argv[1]
ast.parse(open(p,"r",encoding="utf-8").read(),filename=p)
print("AST_PASS")
PY

if [ "$rc" -ne 0 ]; then
  cp -a "$BACKUP" "$TARGET"
  fail 120 "PATCHED_RUNNER_AST_FAILED_ROLLED_BACK"
fi

mv "$tmp" "$TARGET"
chmod 750 "$TARGET"

NEW_SHA="$(sha256sum "$TARGET" | awk '{print $1}')"
if [ "$NEW_SHA" = "$EXPECTED_PREDECESSOR_RUNNER_SHA" ]; then
  cp -a "$BACKUP" "$TARGET"
  fail 120 "PATCH_DID_NOT_CHANGE_RUNNER_ROLLED_BACK"
fi

rc=0
PREFLIGHT="$(
  CUDA_VISIBLE_DEVICES="" \
  PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
  "$PYTHON" "$TARGET" \
    --project "$PROJECT" \
    --learning-rate 0.0002 \
    --preflight-only 2>>"$LOG"
)" || rc=$?

if [ "$rc" -ne 0 ]; then
  cp -a "$BACKUP" "$TARGET"
  fail 120 "REPAIRED_RUNNER_CPU_PREFLIGHT_FAILED_ROLLED_BACK"
fi

rc=0
"$PYTHON" - \
  "$REPORT" "$TARGET" "$EXPECTED_PREDECESSOR_RUNNER_SHA" "$NEW_SHA" \
  "$BACKUP" "$R6A_REPORT" "$R6A_SHA" "$PREFLIGHT" >>"$LOG" 2>&1 <<'PY' || rc=$?
import json,sys

(
    report_path,target,old_sha,new_sha,backup,
    r6a_path,r6a_sha,raw_preflight
)=sys.argv[1:]

pre=json.loads(raw_preflight)
if pre.get("status")!="PASS":
    raise SystemExit("PREFLIGHT_STATUS_NOT_PASS")
if pre.get("classification") != (
    "WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_RUNNER_PREFLIGHT_READY"
):
    raise SystemExit("PREFLIGHT_CLASSIFICATION_DIFFERS")
if pre.get("optimizer")!="SGD":
    raise SystemExit("PREFLIGHT_OPTIMIZER_DIFFERS")
if abs(float(pre.get("learning_rate"))-2e-4)>1e-12:
    raise SystemExit("PREFLIGHT_LR_DIFFERS")
if pre.get("cpu_bootstrap_before_gpu_move") is not True:
    raise SystemExit("PREFLIGHT_BOOTSTRAP_ORDER_DIFFERS")
if pre.get("heldout_used_for_training") is not False:
    raise SystemExit("PREFLIGHT_HELDOUT_TRAIN_BOUNDARY_DIFFERS")
if pre.get("heldout_used_for_epoch_selection") is not False:
    raise SystemExit("PREFLIGHT_HELDOUT_EPOCH_BOUNDARY_DIFFERS")
if pre.get("heldout_used_for_lr_selection") is not False:
    raise SystemExit("PREFLIGHT_HELDOUT_LR_BOUNDARY_DIFFERS")

nv=pre.get("numerical_validator_authority")
if not isinstance(nv,dict):
    raise SystemExit("PREFLIGHT_NUMERICAL_VALIDATOR_MISSING")
if nv.get("all_eight_have_nonzero_gradient") is not True:
    raise SystemExit("PREFLIGHT_GRADIENT_AUTHORITY_DIFFERS")
if nv.get("require_all_eight_tensors_bitwise_changed") is not False:
    raise SystemExit("PREFLIGHT_ALL_EIGHT_VALIDATOR_NOT_REMOVED")

expected=[
    "packing_action_encoder.3.bias",
    "packing_action_encoder.3.weight",
    "packing_action_head.1.bias",
    "packing_action_head.2.bias",
    "packing_action_head.2.weight",
]
if sorted(nv.get("required_numerically_resolvable_packing_names") or [])!=expected:
    raise SystemExit("PREFLIGHT_RESOLVABLE_PARAMETER_SET_DIFFERS")

report={
    "stage":"120F30E_R9F_C3_R6B",
    "status":"PASS",
    "classification":
        "SGD_RUNNER_NUMERICAL_CHANGE_VALIDATOR_REPAIRED_AND_CPU_PREFLIGHT_PASSED",
    "runner_path":target,
    "predecessor_runner_sha256":old_sha,
    "repaired_runner_sha256":new_sha,
    "backup_path":backup,
    "r6a_r1_report_path":r6a_path,
    "r6a_r1_report_sha256":r6a_sha,
    "required_numerically_resolvable_packing_names":expected,
    "require_all_eight_tensors_bitwise_changed":False,
    "cpu_preflight_passed":True,
    "source_modified":False,
    "runner_modified":True,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "gpu_used":False,
    "training_started":False,
    "promotion_allowed":False,
    "next_stage":
        "120F30E_R9F_C3_R6_R1_RUN_REPAIRED_WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY",
}
open(report_path,"w",encoding="utf-8").write(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n"
)
print(json.dumps(report,sort_keys=True))
PY

if [ "$rc" -ne 0 ]; then
  cp -a "$BACKUP" "$TARGET"
  fail 120 "REPAIRED_RUNNER_PREFLIGHT_CONTRACT_FAILED_ROLLED_BACK"
fi

check_sha MODEL "$MODEL" "$EXPECTED_MODEL_SHA"
check_sha FEAS "$FEAS" "$EXPECTED_FEAS_SHA"
check_sha MASK "$MASK" "$EXPECTED_MASK_SHA"
check_sha TRAINER "$TRAINER" "$EXPECTED_TRAINER_SHA"
check_sha GEN3 "$GEN3" "$EXPECTED_GEN3_SHA"
check_sha REGISTRY "$REGISTRY" "$EXPECTED_REGISTRY_SHA"
check_sha LEDGER "$LEDGER" "$EXPECTED_LEDGER_SHA"
check_sha WAVE2 "$WAVE2" "$EXPECTED_WAVE2_SHA"

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R6B_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "RUNNER_PATH=$(getf runner_path)"
echo "PREDECESSOR_RUNNER_SHA256=$(getf predecessor_runner_sha256)"
echo "REPAIRED_RUNNER_SHA256=$(getf repaired_runner_sha256)"
echo "BACKUP_PATH=$(getf backup_path)"
echo "R6A_R1_REPORT_SHA256=$(getf r6a_r1_report_sha256)"
echo "REQUIRED_NUMERICALLY_RESOLVABLE_PACKING_NAMES=$(getf required_numerically_resolvable_packing_names)"
echo "REQUIRE_ALL_EIGHT_TENSORS_BITWISE_CHANGED=$(getf require_all_eight_tensors_bitwise_changed)"
echo "CPU_PREFLIGHT_PASSED=$(getf cpu_preflight_passed)"
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=true'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'GPU_USED=false'
echo 'TRAINING_STARTED=false'
echo 'PROMOTION_ALLOWED=false'
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
