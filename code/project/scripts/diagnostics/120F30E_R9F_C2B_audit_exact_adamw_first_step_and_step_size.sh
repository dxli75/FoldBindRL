#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C2B
#
# READ-ONLY CPU audit after C2A.
#
# C2A showed:
#   raw TRAIN BCE gradient · held-out VALID gradient > 0
#   => infinitesimal plain gradient descent predicts held-out BCE decrease.
# But the actual first AdamW step at lr=1e-3 increased held-out BCE.
#
# This audit resolves that discrepancy without training or writing a checkpoint:
#   1) reconstruct exact Gen3 + exact C2 bootstrap;
#   2) compute exact first-step AdamW parameter delta for packing_action_* only
#      using PyTorch AdamW defaults (beta1=.9,beta2=.999,eps=1e-8) and
#      C2 weight_decay=1e-4;
#   3) compare raw-gradient vs AdamW-step alignment to validation gradient;
#   4) apply ONLY in-memory hypothetical parameter deltas over a bounded LR grid;
#   5) verify whether the exact lr=1e-3 hypothetical AdamW step reproduces
#      C2 epoch-0 train/validation metrics.
#
# No optimizer.step(), no GPU, no provider, no MCTS, no source/checkpoint/cache
# write, no replay mutation.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

RUNNER="$PROJECT/scripts/run/run_packing_action_feasibility_warmup_gpu3.py"
DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520.json"
GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
C2_REPORT="$LOG_ROOT/120F30E_R9F_C2_packing_action_warmup_gpu3_canary.json"
C2A_REPORT="$LOG_ROOT/120F30E_R9F_C2A_root_gradient_conflict_and_rejection_semantics.json"

EXPECTED_RUNNER_SHA="788b94e10f8725764c031cb0a77989da15551c8c0716146980156f2a520c89a2"
EXPECTED_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_C2_REPORT_SHA="3869c6c1c659c577056d4171971f5e3b8abc8e5f8e4c2e8d32191416b4204615"
EXPECTED_C2A_REPORT_SHA=""

REPORT="$LOG_ROOT/120F30E_R9F_C2B_exact_adamw_first_step_and_step_size.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C2B_exact_adamw_first_step_and_step_size.txt"
LOG="$LOG_ROOT/120F30E_R9F_C2B_exact_adamw_first_step_and_step_size.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C2B_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

# Resolve C2A report SHA at runtime because it is a diagnostic report, while all
# model/data authorities remain hard-frozen above.
[ -f "$C2A_REPORT" ] || fail 120 "C2A_REPORT_MISSING"
C2A_SHA="$(sha256sum "$C2A_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$RUNNER" "$DATASET" "$GEN3" "$PACKING_ROOTS" "$PACKING_FEATURES" \
"$RUNTIME" "$TRAINER" "$C2_REPORT" "$C2A_REPORT" \
"$EXPECTED_RUNNER_SHA" "$EXPECTED_DATASET_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_PACKING_ROOTS_SHA" "$EXPECTED_PACKING_FEATURES_SHA" \
"$EXPECTED_TRAINER_SHA" "$EXPECTED_C2_REPORT_SHA" "$C2A_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import importlib.util
import json
import math
import sys
from pathlib import Path

import torch

runner_path=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
gen3_path=Path(sys.argv[3]).resolve()
packing_roots_path=Path(sys.argv[4]).resolve()
packing_features_path=Path(sys.argv[5]).resolve()
runtime_path=Path(sys.argv[6]).resolve()
trainer_path=Path(sys.argv[7]).resolve()
c2_path=Path(sys.argv[8]).resolve()
c2a_path=Path(sys.argv[9]).resolve()

expected_runner=sys.argv[10]
expected_dataset=sys.argv[11]
expected_gen3=sys.argv[12]
expected_roots=sys.argv[13]
expected_features=sys.argv[14]
expected_trainer=sys.argv[15]
expected_c2=sys.argv[16]
expected_c2a=sys.argv[17]

report_path=Path(sys.argv[18]).resolve()
details_path=Path(sys.argv[19]).resolve()

def sha(path:Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

for label,path,expected in (
    ("RUNNER",runner_path,expected_runner),
    ("DATASET",dataset_path,expected_dataset),
    ("GEN3",gen3_path,expected_gen3),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("TRAINER",trainer_path,expected_trainer),
    ("C2_REPORT",c2_path,expected_c2),
    ("C2A_REPORT",c2a_path,expected_c2a),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

spec=importlib.util.spec_from_file_location("r9f_c2b_runner",runner_path)
runner=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(runner)

c2=json.loads(c2_path.read_text(encoding="utf-8"))
c2a=json.loads(c2a_path.read_text(encoding="utf-8"))

if c2.get("status")!="CANARY_NOT_READY":
    raise SystemExit("C2_STATUS_DIFFERS")
if c2a.get("status")!="PASS":
    raise SystemExit("C2A_NOT_PASS")
if c2a.get("classification") != (
    "FIRST_ORDER_TRAIN_GRADIENT_ALIGNS_WITH_HELDOUT_ROOT_"
    "C2_FAILURE_REQUIRES_NONLINEAR_OR_CALIBRATION_AUDIT"
):
    raise SystemExit("C2A_CLASSIFICATION_DIFFERS")

dataset,supervision,adapted,batch_rows=runner._build_samples(
    dataset_path=dataset_path,
    runtime_path=runtime_path,
    packing_roots_path=packing_roots_path,
    packing_features_path=packing_features_path,
    trainer_path=trainer_path,
)

parent=torch.load(gen3_path,map_location="cpu",weights_only=False)
model=runner.PackingAwarePolicyValueNetwork()
model.load_state_dict(parent["model_state_dict"],strict=True)

if not runner.packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

bootstrap=runner.bootstrap_zero_packing_action_branch_(
    model,
    seed=20260815,
    output_scale=1.0e-3,
)
if bootstrap.get("status")!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("BOOTSTRAP_STATUS_DIFFERS")

trainable_names,_=runner._set_dedicated_freeze_boundary(model)
named_trainable=[
    (name,param)
    for name,param in model.named_parameters()
    if param.requires_grad
]
if [name for name,_ in named_trainable] != trainable_names:
    raise SystemExit("TRAINABLE_PARAMETER_INVENTORY_DIFFERS")

TRAIN_ROOTS=tuple(runner.TRAIN_ROOTS)
VALID_ROOTS=tuple(runner.VALID_ROOTS)

baseline_train=runner._evaluate(
    model,TRAIN_ROOTS,adapted,batch_rows,supervision,torch.device("cpu")
)
baseline_valid=runner._evaluate(
    model,VALID_ROOTS,adapted,batch_rows,supervision,torch.device("cpu")
)

# Exact TRAIN gradient.
model.zero_grad(set_to_none=True)
train_loss,_,_,_,_=runner._loss(
    model,TRAIN_ROOTS,adapted,batch_rows,supervision,torch.device("cpu")
)
train_loss.backward()

train_grads={}
for name,param in named_trainable:
    if param.grad is None:
        raise SystemExit(f"TRAINABLE_GRADIENT_MISSING:{name}")
    train_grads[name]=param.grad.detach().clone()

# Exact held-out validation gradient.
model.zero_grad(set_to_none=True)
valid_loss,_,_,_,_=runner._loss(
    model,VALID_ROOTS,adapted,batch_rows,supervision,torch.device("cpu")
)
valid_grads=torch.autograd.grad(
    valid_loss,
    [param for _,param in named_trainable],
    retain_graph=False,
    create_graph=False,
)
valid_grads={
    name:grad.detach().clone()
    for (name,_),grad in zip(named_trainable,valid_grads)
}

base_params={
    name:param.detach().clone()
    for name,param in named_trainable
}
full_base_state=runner._state_cpu(model)

def flatten(mapping):
    return torch.cat(
        [mapping[name].reshape(-1).double() for name,_ in named_trainable]
    )

g_train=flatten(train_grads)
g_valid=flatten(valid_grads)

raw_dot=float(torch.dot(g_train,g_valid).item())
raw_cos=float(
    raw_dot
    / (
        torch.linalg.vector_norm(g_train).item()
        * torch.linalg.vector_norm(g_valid).item()
    )
)

# First AdamW step is exact at t=1:
#   p_decay = p * (1 - lr*weight_decay)
#   m_hat = g
#   v_hat = g^2
#   p_new = p_decay - lr * g/(|g|+eps)
# so delta/lr is LR-independent at the first step.
EPS=1.0e-8
WEIGHT_DECAY=1.0e-4

adamw_delta_per_lr={}
sgd_delta_per_lr={}
for name,_ in named_trainable:
    p=base_params[name]
    g=train_grads[name]
    adamw_delta_per_lr[name]=(
        -WEIGHT_DECAY*p
        - g/(g.abs()+EPS)
    )
    sgd_delta_per_lr[name]=-g

adamw_direction=flatten(adamw_delta_per_lr)
sgd_direction=flatten(sgd_delta_per_lr)

# First-order validation change per positive lr is g_valid dot delta_per_lr.
adamw_valid_change_per_lr=float(torch.dot(g_valid,adamw_direction).item())
sgd_valid_change_per_lr=float(torch.dot(g_valid,sgd_direction).item())

def cosine(a,b):
    na=float(torch.linalg.vector_norm(a).item())
    nb=float(torch.linalg.vector_norm(b).item())
    if na==0.0 or nb==0.0:
        return None
    return float(torch.dot(a,b).item()/(na*nb))

adamw_delta_valid_cos=cosine(adamw_direction,g_valid)
sgd_delta_valid_cos=cosine(sgd_direction,g_valid)

def restore_base():
    model.load_state_dict(full_base_state,strict=True)
    runner._set_dedicated_freeze_boundary(model)

def apply_delta(delta_per_lr,lr):
    with torch.no_grad():
        current=dict(model.named_parameters())
        for name,_ in named_trainable:
            current[name].copy_(
                base_params[name] + float(lr)*delta_per_lr[name]
            )

def eval_direction(delta_per_lr,lr):
    restore_base()
    apply_delta(delta_per_lr,lr)
    train=runner._evaluate(
        model,TRAIN_ROOTS,adapted,batch_rows,supervision,torch.device("cpu")
    )
    valid=runner._evaluate(
        model,VALID_ROOTS,adapted,batch_rows,supervision,torch.device("cpu")
    )
    return {
        "learning_rate":lr,
        "train_loss":train["loss"],
        "train_loss_delta":train["loss"]-baseline_train["loss"],
        "train_mean_margin":train["mean_margin"],
        "train_margin_delta":
            train["mean_margin"]-baseline_train["mean_margin"],
        "valid_loss":valid["loss"],
        "valid_loss_delta":valid["loss"]-baseline_valid["loss"],
        "valid_mean_margin":valid["mean_margin"],
        "valid_margin_delta":
            valid["mean_margin"]-baseline_valid["mean_margin"],
        "valid_root_margins":valid["root_margins"],
    }

LR_GRID=(
    1.0e-7,
    3.0e-7,
    1.0e-6,
    3.0e-6,
    1.0e-5,
    3.0e-5,
    1.0e-4,
    3.0e-4,
    1.0e-3,
)

adamw_scan=[eval_direction(adamw_delta_per_lr,lr) for lr in LR_GRID]
sgd_scan=[eval_direction(sgd_delta_per_lr,lr) for lr in LR_GRID]

# Exact-C2 epoch0 reproduction check.
adamw_1e3=next(x for x in adamw_scan if x["learning_rate"]==1.0e-3)
c2_epoch0=c2["history"][0]

train_loss_error=abs(
    adamw_1e3["train_loss"] - float(c2_epoch0["train_loss"])
)
valid_loss_error=abs(
    adamw_1e3["valid_loss"] - float(c2_epoch0["valid_loss"])
)
train_margin_error=abs(
    adamw_1e3["train_mean_margin"]
    - float(c2_epoch0["train_mean_margin"])
)
valid_margin_error=abs(
    adamw_1e3["valid_mean_margin"]
    - float(c2_epoch0["valid_mean_margin"])
)

cpu_reproduces_c2=(
    train_loss_error < 5.0e-6
    and valid_loss_error < 5.0e-6
    and train_margin_error < 5.0e-6
    and valid_margin_error < 5.0e-6
)

adamw_improving=[
    row["learning_rate"]
    for row in adamw_scan
    if row["valid_loss_delta"] < 0.0
]
sgd_improving=[
    row["learning_rate"]
    for row in sgd_scan
    if row["valid_loss_delta"] < 0.0
]

if adamw_valid_change_per_lr > 0.0:
    classification=(
        "ADAMW_FIRST_STEP_PRECONDITIONER_REVERSES_RAW_GRADIENT_VALIDATION_ALIGNMENT"
    )
elif adamw_improving and 1.0e-3 not in adamw_improving:
    classification=(
        "ADAMW_DIRECTION_IS_LOCALLY_VALID_BUT_C2_LEARNING_RATE_IS_TOO_LARGE"
    )
elif not adamw_improving and sgd_improving:
    classification=(
        "ADAMW_PRECONDITIONING_BLOCKS_VALIDATION_IMPROVEMENT_PLAIN_GRADIENT_DIRECTION_WORKS"
    )
elif adamw_improving:
    classification=(
        "ADAMW_HAS_VALIDATION_IMPROVING_STEP_RANGE_REQUIRING_BOUNDED_CANARY"
    )
else:
    classification=(
        "NO_TESTED_FIRST_STEP_RANGE_IMPROVES_VALIDATION_MORE_DATA_OR_OBJECTIVE_REPAIR_REQUIRED"
    )

report={
    "stage":"120F30E_R9F_C2B",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_IN_MEMORY_LINE_SCAN",
    "classification":classification,
    "raw_train_gradient_dot_valid_gradient":raw_dot,
    "raw_train_gradient_cosine_valid_gradient":raw_cos,
    "raw_sgd_delta_valid_change_per_unit_lr":sgd_valid_change_per_lr,
    "raw_sgd_delta_cosine_valid_gradient":sgd_delta_valid_cos,
    "adamw_first_step_delta_valid_change_per_unit_lr":
        adamw_valid_change_per_lr,
    "adamw_first_step_delta_cosine_valid_gradient":
        adamw_delta_valid_cos,
    "adamw_first_step_hyperparameters":{
        "weight_decay":WEIGHT_DECAY,
        "eps":EPS,
        "beta1":0.9,
        "beta2":0.999,
        "amsgrad":False,
    },
    "baseline_train":baseline_train,
    "baseline_validation":baseline_valid,
    "adamw_lr_scan":adamw_scan,
    "sgd_lr_scan":sgd_scan,
    "adamw_validation_improving_learning_rates":adamw_improving,
    "sgd_validation_improving_learning_rates":sgd_improving,
    "c2_epoch0_reproduction":{
        "cpu_manual_adamw_1e3":adamw_1e3,
        "gpu_c2_epoch0":c2_epoch0,
        "train_loss_abs_error":train_loss_error,
        "valid_loss_abs_error":valid_loss_error,
        "train_margin_abs_error":train_margin_error,
        "valid_margin_abs_error":valid_margin_error,
        "reproduced_within_5e_6":cpu_reproduces_c2,
    },
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "optimizer_step_called":False,
    "hypothetical_parameter_updates_in_memory_only":True,
    "training_started":False,
    "next_stage":"120F30E_R9F_C2C_DECIDE_BOUNDED_WARMUP_REPAIR_FROM_EXACT_STEP_AUDIT",
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C2B EXACT ADAMW FIRST-STEP + STEP-SIZE AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "FIRST-ORDER ALIGNMENT",
    "-"*118,
    f"RAW_GRAD_DOT_VALID_GRAD={raw_dot}",
    f"RAW_GRAD_COS_VALID_GRAD={raw_cos}",
    f"SGD_DELTA_VALID_CHANGE_PER_UNIT_LR={sgd_valid_change_per_lr}",
    f"ADAMW_DELTA_VALID_CHANGE_PER_UNIT_LR={adamw_valid_change_per_lr}",
    f"ADAMW_DELTA_COS_VALID_GRAD={adamw_delta_valid_cos}",
    "",
    "ADAMW LR SCAN",
    "-"*118,
    json.dumps(adamw_scan,sort_keys=True,indent=2),
    "",
    "SGD LR SCAN",
    "-"*118,
    json.dumps(sgd_scan,sort_keys=True,indent=2),
    "",
    "C2 EPOCH0 REPRODUCTION",
    "-"*118,
    json.dumps(report["c2_epoch0_reproduction"],sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("RAW_TRAIN_GRAD_DOT_VALID_GRAD="+str(raw_dot))
print("RAW_TRAIN_GRAD_COS_VALID_GRAD="+str(raw_cos))
print("SGD_DELTA_VALID_CHANGE_PER_UNIT_LR="+str(sgd_valid_change_per_lr))
print("ADAMW_DELTA_VALID_CHANGE_PER_UNIT_LR="+str(adamw_valid_change_per_lr))
print("ADAMW_DELTA_COS_VALID_GRAD="+str(adamw_delta_valid_cos))
print("ADAMW_VALIDATION_IMPROVING_LRS="+json.dumps(adamw_improving))
print("SGD_VALIDATION_IMPROVING_LRS="+json.dumps(sgd_improving))
print("CPU_MANUAL_ADAMW_1E3_REPRODUCES_C2_EPOCH0="+str(cpu_reproduces_c2).lower())
print("C2_EPOCH0_VALID_LOSS_ABS_ERROR="+str(valid_loss_error))
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("OPTIMIZER_STEP_CALLED=false")
print("HYPOTHETICAL_PARAMETER_UPDATES_IN_MEMORY_ONLY=true")
print("TRAINING_STARTED=false")
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C2B_EXACT_ADAMW_STEP_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C2B_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "RAW_TRAIN_GRAD_DOT_VALID_GRAD=$(getf raw_train_gradient_dot_valid_gradient)"
echo "RAW_TRAIN_GRAD_COS_VALID_GRAD=$(getf raw_train_gradient_cosine_valid_gradient)"
echo "ADAMW_FIRST_STEP_DELTA_VALID_CHANGE_PER_UNIT_LR=$(getf adamw_first_step_delta_valid_change_per_unit_lr)"
echo "ADAMW_FIRST_STEP_DELTA_COS_VALID_GRAD=$(getf adamw_first_step_delta_cosine_valid_gradient)"
echo "ADAMW_VALIDATION_IMPROVING_LRS=$(getf adamw_validation_improving_learning_rates)"
echo "SGD_VALIDATION_IMPROVING_LRS=$(getf sgd_validation_improving_learning_rates)"
echo "C2_EPOCH0_REPRODUCTION=$(getf c2_epoch0_reproduction)"
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'HYPOTHETICAL_PARAMETER_UPDATES_IN_MEMORY_ONLY=true'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo 'NEXT=120F30E_R9F_C2C_DECIDE_BOUNDED_WARMUP_REPAIR_FROM_EXACT_STEP_AUDIT'
