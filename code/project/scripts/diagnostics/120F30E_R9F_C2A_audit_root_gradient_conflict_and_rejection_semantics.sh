#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C2A
#
# READ-ONLY CPU audit after C2 CANARY_NOT_READY.
#
# Purpose:
#   C2 proved the packing_action branch can learn, but held-out BCE never beat
#   the bootstrap baseline. This audit determines whether the current 2-root
#   training objective is gradient-conflicted across roots / rejection reasons.
#
# It computes, at the exact Gen3 + exact C2 bootstrap state:
#   - per-label raw_packing_policy_delta and sigmoid probability;
#   - per-root feasibility BCE gradients over packing_action_* parameters;
#   - current combined TRAIN gradient (label-count-weighted BCE);
#   - root-balanced TRAIN gradient;
#   - pairwise gradient cosine/dot products;
#   - first-order held-out validation direction under each training objective.
#
# Interpretation:
#   For gradient descent on train objective g_train, validation loss changes
#   to first order by -lr * dot(g_valid, g_train).
#     dot > 0  => predicted validation loss decrease
#     dot < 0  => predicted validation loss increase
#
# No optimizer.step(), no GPU, no provider, no MCTS, no checkpoint write,
# no source/replay/cache mutation.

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

EXPECTED_RUNNER_SHA="788b94e10f8725764c031cb0a77989da15551c8c0716146980156f2a520c89a2"
EXPECTED_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_C2_REPORT_SHA="3869c6c1c659c577056d4171971f5e3b8abc8e5f8e4c2e8d32191416b4204615"

REPORT="$LOG_ROOT/120F30E_R9F_C2A_root_gradient_conflict_and_rejection_semantics.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C2A_root_gradient_conflict_and_rejection_semantics.txt"
LOG="$LOG_ROOT/120F30E_R9F_C2A_root_gradient_conflict_and_rejection_semantics.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C2A_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$RUNNER" "$DATASET" "$GEN3" "$PACKING_ROOTS" "$PACKING_FEATURES" \
"$RUNTIME" "$TRAINER" "$C2_REPORT" \
"$EXPECTED_RUNNER_SHA" "$EXPECTED_DATASET_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_PACKING_ROOTS_SHA" "$EXPECTED_PACKING_FEATURES_SHA" \
"$EXPECTED_TRAINER_SHA" "$EXPECTED_C2_REPORT_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import importlib.util
import json
import math
import sys
from collections import Counter
from pathlib import Path
from typing import Any

import torch
import torch.nn.functional as F

runner_path=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
gen3_path=Path(sys.argv[3]).resolve()
packing_roots_path=Path(sys.argv[4]).resolve()
packing_features_path=Path(sys.argv[5]).resolve()
runtime_path=Path(sys.argv[6]).resolve()
trainer_path=Path(sys.argv[7]).resolve()
c2_report_path=Path(sys.argv[8]).resolve()

expected_runner=sys.argv[9]
expected_dataset=sys.argv[10]
expected_gen3=sys.argv[11]
expected_roots=sys.argv[12]
expected_features=sys.argv[13]
expected_trainer=sys.argv[14]
expected_c2=sys.argv[15]

report_path=Path(sys.argv[16]).resolve()
details_path=Path(sys.argv[17]).resolve()

def sha(path:Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

for label,path,expected in (
    ("RUNNER",runner_path,expected_runner),
    ("DATASET",dataset_path,expected_dataset),
    ("GEN3",gen3_path,expected_gen3),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("TRAINER",trainer_path,expected_trainer),
    ("C2_REPORT",c2_report_path,expected_c2),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    observed=sha(path)
    if observed!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{observed}:expected={expected}")

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

# Import the exact installed C1_R1 runner to reuse its already-preflighted
# sample reconstruction and record-level ON_DEMAND adapter.
spec=importlib.util.spec_from_file_location("r9f_c2a_runner",runner_path)
runner=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(runner)

c2=json.loads(c2_report_path.read_text(encoding="utf-8"))
if c2.get("status")!="CANARY_NOT_READY":
    raise SystemExit("C2_STATUS_DIFFERS")
if c2.get("classification")!="DEDICATED_PACKING_ACTION_GPU3_WARMUP_DID_NOT_GENERALIZE":
    raise SystemExit("C2_CLASSIFICATION_DIFFERS")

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

trainable_names,frozen_names=runner._set_dedicated_freeze_boundary(model)

named_trainable=[
    (name,param)
    for name,param in model.named_parameters()
    if param.requires_grad
]
if [name for name,_ in named_trainable] != trainable_names:
    raise SystemExit("TRAINABLE_PARAMETER_INVENTORY_DIFFERS")

params=[param for _,param in named_trainable]

TRAIN_ROOTS=tuple(runner.TRAIN_ROOTS)
VALID_ROOTS=tuple(runner.VALID_ROOTS)
if len(TRAIN_ROOTS)!=2 or len(VALID_ROOTS)!=1:
    raise SystemExit("ROOT_SPLIT_DIFFERS")

def forward_roots(roots):
    batch=runner._make_batch(tuple(roots),adapted,torch.device("cpu"))
    return model(batch)

def labels_for(root_id):
    return supervision[root_id]["labels"]

def manual_loss(roots, *, per_root_equal=False, label_filter=None):
    output=forward_roots(roots)
    logits=output["raw_packing_policy_delta"]
    effective=output["effective_action_mask"]
    current=output["packing_features_current"]
    root_losses=[]
    all_logits=[]
    all_targets=[]
    selected_rows=[]

    for bi,root_id in enumerate(roots):
        if not bool(current[bi].item()):
            raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")
        root_logits=[]
        root_targets=[]
        for label in labels_for(root_id):
            if label_filter is not None and not label_filter(root_id,label):
                continue
            pos=int(label["position"])
            aa=int(label["amino_acid_index"])
            if not bool(effective[bi,pos,aa].item()):
                raise SystemExit(f"LABEL_OUTSIDE_EFFECTIVE_MASK:{root_id}:{pos}:{aa}")
            logit=logits[bi,pos,aa]
            target=1.0 if label["feasible"] is True else 0.0
            root_logits.append(logit)
            root_targets.append(target)
            all_logits.append(logit)
            all_targets.append(target)
            selected_rows.append((root_id,label))

        if root_logits:
            rt=torch.tensor(
                root_targets,
                dtype=root_logits[0].dtype,
                device=root_logits[0].device,
            )
            root_losses.append(
                F.binary_cross_entropy_with_logits(
                    torch.stack(root_logits),rt,reduction="mean"
                )
            )

    if not all_logits:
        raise SystemExit("NO_LABELS_SELECTED")

    if per_root_equal:
        loss=torch.stack(root_losses).mean()
    else:
        targets=torch.tensor(
            all_targets,
            dtype=all_logits[0].dtype,
            device=all_logits[0].device,
        )
        loss=F.binary_cross_entropy_with_logits(
            torch.stack(all_logits),targets,reduction="mean"
        )
    return loss,selected_rows

def gradient_for(roots, *, per_root_equal=False, label_filter=None):
    model.zero_grad(set_to_none=True)
    loss,selected=manual_loss(
        roots,
        per_root_equal=per_root_equal,
        label_filter=label_filter,
    )
    grads=torch.autograd.grad(
        loss,
        params,
        retain_graph=False,
        create_graph=False,
        allow_unused=True,
    )
    pieces=[]
    nonzero_param_count=0
    for param,grad in zip(params,grads):
        if grad is None:
            pieces.append(torch.zeros_like(param).reshape(-1))
        else:
            pieces.append(grad.detach().reshape(-1))
            nonzero_param_count += int(torch.count_nonzero(grad).item()>0)
    vector=torch.cat(pieces).double()
    return {
        "loss":float(loss.detach().item()),
        "gradient":vector,
        "gradient_norm":float(torch.linalg.vector_norm(vector).item()),
        "nonzero_parameter_gradient_count":nonzero_param_count,
        "selected_label_count":len(selected),
    }

def cosine(a,b):
    na=torch.linalg.vector_norm(a)
    nb=torch.linalg.vector_norm(b)
    if float(na.item())==0.0 or float(nb.item())==0.0:
        return None
    return float(torch.dot(a,b).item()/(na.item()*nb.item()))

def dot(a,b):
    return float(torch.dot(a,b).item())

def direction(train_grad,valid_grad):
    d=dot(train_grad,valid_grad)
    return {
        "dot_train_valid":d,
        "cosine_train_valid":cosine(train_grad,valid_grad),
        "predicted_validation_loss_direction":
            "DECREASE" if d>0 else ("INCREASE" if d<0 else "FLAT"),
        "first_order_descent_coefficient_minus_dot":-d,
    }

# Baseline label logits/probabilities at exact C2 bootstrap state.
label_inventory=[]
reason_counts=Counter()
selection_counts=Counter()

for root_id in (*TRAIN_ROOTS,*VALID_ROOTS):
    output=forward_roots((root_id,))
    logits=output["raw_packing_policy_delta"].detach()
    effective=output["effective_action_mask"].detach()
    current=output["packing_features_current"].detach()
    if not bool(current[0].item()):
        raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")
    for label in labels_for(root_id):
        pos=int(label["position"])
        aa=int(label["amino_acid_index"])
        if not bool(effective[0,pos,aa].item()):
            raise SystemExit(f"LABEL_OUTSIDE_EFFECTIVE_MASK:{root_id}:{pos}:{aa}")
        value=float(logits[0,pos,aa].item())
        reason=str(label["reason"])
        selection=label.get("selection_source")
        reason_counts[reason]+=1
        selection_counts[str(selection)]+=1
        label_inventory.append({
            "root_id":root_id,
            "split":"TRAIN" if root_id in TRAIN_ROOTS else "VALIDATION",
            "position":pos,
            "amino_acid_index":aa,
            "amino_acid":label.get("amino_acid"),
            "feasible":bool(label["feasible"]),
            "reason":reason,
            "selection_source":selection,
            "bootstrap_logit":value,
            "bootstrap_probability":float(torch.sigmoid(torch.tensor(value)).item()),
        })

# Exact per-root and combined gradients.
g_root={}
for root_id in (*TRAIN_ROOTS,*VALID_ROOTS):
    g_root[root_id]=gradient_for((root_id,))

g_train_current=gradient_for(TRAIN_ROOTS,per_root_equal=False)
g_train_root_balanced=gradient_for(TRAIN_ROOTS,per_root_equal=True)
valid_root=VALID_ROOTS[0]
g_valid=g_root[valid_root]

# Geometry-contrast training root(s): require each selected root to contain both
# a real feasible decision and a REJECT_PROPOSED_ROTAMER_GEOMETRY decision.
geometry_contrast_roots=[]
for root_id in TRAIN_ROOTS:
    labels=labels_for(root_id)
    has_pos=any(x.get("feasible") is True for x in labels)
    has_geom_neg=any(
        x.get("feasible") is False
        and x.get("reason")=="REJECT_PROPOSED_ROTAMER_GEOMETRY"
        for x in labels
    )
    if has_pos and has_geom_neg:
        geometry_contrast_roots.append(root_id)

geometry_contrast=None
if geometry_contrast_roots:
    geometry_contrast=gradient_for(
        tuple(geometry_contrast_roots),
        per_root_equal=True,
        label_filter=lambda root,label: (
            label.get("feasible") is True
            or label.get("reason")=="REJECT_PROPOSED_ROTAMER_GEOMETRY"
        ),
    )

pairwise={}
all_roots=(*TRAIN_ROOTS,*VALID_ROOTS)
for i,a in enumerate(all_roots):
    for b in all_roots[i+1:]:
        pairwise[f"{a}__vs__{b}"]={
            "dot":dot(g_root[a]["gradient"],g_root[b]["gradient"]),
            "cosine":cosine(g_root[a]["gradient"],g_root[b]["gradient"]),
        }

objectives={
    "current_label_weighted_train":{
        "loss":g_train_current["loss"],
        "gradient_norm":g_train_current["gradient_norm"],
        **direction(g_train_current["gradient"],g_valid["gradient"]),
    },
    "root_balanced_train":{
        "loss":g_train_root_balanced["loss"],
        "gradient_norm":g_train_root_balanced["gradient_norm"],
        **direction(g_train_root_balanced["gradient"],g_valid["gradient"]),
    },
}
if geometry_contrast is not None:
    objectives["geometry_contrast_train"]={
        "roots":geometry_contrast_roots,
        "loss":geometry_contrast["loss"],
        "gradient_norm":geometry_contrast["gradient_norm"],
        **direction(geometry_contrast["gradient"],g_valid["gradient"]),
    }

# High-value classification, deliberately descriptive rather than changing any
# training rule.
current_dir=objectives["current_label_weighted_train"]["predicted_validation_loss_direction"]
balanced_dir=objectives["root_balanced_train"]["predicted_validation_loss_direction"]
geom_dir=(
    objectives.get("geometry_contrast_train",{})
    .get("predicted_validation_loss_direction")
)

if current_dir=="INCREASE" and geom_dir=="DECREASE":
    classification=(
        "CURRENT_TRAIN_GRADIENT_CONFLICTS_WITH_HELDOUT_ROOT_"
        "GEOMETRY_CONTRAST_GRADIENT_IS_ALIGNED"
    )
elif current_dir=="INCREASE" and balanced_dir=="DECREASE":
    classification=(
        "CURRENT_LABEL_COUNT_WEIGHTING_CONFLICTS_WITH_HELDOUT_ROOT_"
        "ROOT_BALANCING_RESTORES_ALIGNMENT"
    )
elif current_dir=="INCREASE":
    classification=(
        "CURRENT_TRAIN_GRADIENT_CONFLICTS_WITH_HELDOUT_ROOT_"
        "MORE_HOMOGENEOUS_REAL_PROVIDER_CORPUS_REQUIRED"
    )
else:
    classification=(
        "FIRST_ORDER_TRAIN_GRADIENT_ALIGNS_WITH_HELDOUT_ROOT_"
        "C2_FAILURE_REQUIRES_NONLINEAR_OR_CALIBRATION_AUDIT"
    )

report={
    "stage":"120F30E_R9F_C2A",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU",
    "classification":classification,
    "dataset_sha256":sha(dataset_path),
    "runner_sha256":sha(runner_path),
    "gen3_checkpoint_sha256":sha(gen3_path),
    "c2_report_sha256":sha(c2_report_path),
    "train_roots":list(TRAIN_ROOTS),
    "validation_roots":list(VALID_ROOTS),
    "label_inventory":label_inventory,
    "reason_counts":dict(sorted(reason_counts.items())),
    "selection_source_counts":dict(sorted(selection_counts.items())),
    "per_root_gradients":{
        root:{
            "loss":g_root[root]["loss"],
            "gradient_norm":g_root[root]["gradient_norm"],
            "nonzero_parameter_gradient_count":
                g_root[root]["nonzero_parameter_gradient_count"],
            "selected_label_count":g_root[root]["selected_label_count"],
        }
        for root in all_roots
    },
    "pairwise_root_gradient_alignment":pairwise,
    "training_objective_alignment_to_validation":objectives,
    "geometry_contrast_train_roots":geometry_contrast_roots,
    "c2_observation":{
        "best_epoch":c2.get("best_epoch"),
        "epochs_completed":c2.get("epochs_completed"),
        "any_trained_epoch_beats_bootstrap_validation_baseline":False,
        "before_validation_loss":c2["before_validation"]["loss"],
        "after_validation_loss":c2["after_validation"]["loss"],
        "before_validation_margin":c2["before_validation"]["mean_margin"],
        "after_validation_margin":c2["after_validation"]["mean_margin"],
        "train_root_margins_before":c2["before_train"]["root_margins"],
        "train_root_margins_after":c2["after_train"]["root_margins"],
    },
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "optimizer_step_called":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":"120F30E_R9F_C2B_DECIDE_CORPUS_REPAIR_FROM_GRADIENT_ALIGNMENT",
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C2A ROOT GRADIENT CONFLICT + REJECTION SEMANTICS AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "LABEL INVENTORY",
    "-"*118,
    json.dumps(label_inventory,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "REASON COUNTS",
    "-"*118,
    json.dumps(dict(sorted(reason_counts.items())),sort_keys=True,indent=2),
    "",
    "PAIRWISE ROOT GRADIENT ALIGNMENT",
    "-"*118,
    json.dumps(pairwise,sort_keys=True,indent=2),
    "",
    "TRAINING OBJECTIVE ALIGNMENT TO HELD-OUT VALIDATION",
    "-"*118,
    json.dumps(objectives,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("TRAIN_ROOT_1="+TRAIN_ROOTS[0])
print("TRAIN_ROOT_2="+TRAIN_ROOTS[1])
print("VALIDATION_ROOT="+VALID_ROOTS[0])
print("REJECTION_REASON_COUNTS="+json.dumps(dict(sorted(reason_counts.items())),sort_keys=True))
print("CURRENT_TRAIN_TO_VALID_DOT="+str(objectives["current_label_weighted_train"]["dot_train_valid"]))
print("CURRENT_TRAIN_TO_VALID_COSINE="+str(objectives["current_label_weighted_train"]["cosine_train_valid"]))
print("CURRENT_TRAIN_PREDICTED_VALID_DIRECTION="+objectives["current_label_weighted_train"]["predicted_validation_loss_direction"])
print("ROOT_BALANCED_TO_VALID_DOT="+str(objectives["root_balanced_train"]["dot_train_valid"]))
print("ROOT_BALANCED_TO_VALID_COSINE="+str(objectives["root_balanced_train"]["cosine_train_valid"]))
print("ROOT_BALANCED_PREDICTED_VALID_DIRECTION="+objectives["root_balanced_train"]["predicted_validation_loss_direction"])
if "geometry_contrast_train" in objectives:
    print("GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_contrast_roots))
    print("GEOMETRY_CONTRAST_TO_VALID_DOT="+str(objectives["geometry_contrast_train"]["dot_train_valid"]))
    print("GEOMETRY_CONTRAST_TO_VALID_COSINE="+str(objectives["geometry_contrast_train"]["cosine_train_valid"]))
    print("GEOMETRY_CONTRAST_PREDICTED_VALID_DIRECTION="+objectives["geometry_contrast_train"]["predicted_validation_loss_direction"])
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("OPTIMIZER_STEP_CALLED=false")
print("TRAINING_STARTED=false")
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C2A_ROOT_GRADIENT_CONFLICT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C2A_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "REASON_COUNTS=$(getf reason_counts)"
echo "TRAINING_OBJECTIVE_ALIGNMENT=$(getf training_objective_alignment_to_validation)"
echo "PAIRWISE_ROOT_GRADIENT_ALIGNMENT=$(getf pairwise_root_gradient_alignment)"
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo 'NEXT=120F30E_R9F_C2B_DECIDE_CORPUS_REPAIR_FROM_GRADIENT_ALIGNMENT'
