#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R4
#
# READ-ONLY CPU AdamW step-size audit after C3_R3 established:
#   - reason-stratified geometry supervision;
#   - TRAIN roots:
#       1c746..., 205e78..., 23087...
#   - independent HELDOUT root:
#       613a736...
#   - TRAIN-only Pareto weights:
#       0.46, 0.02, 0.52
#   - HELDOUT aligns first-order with the TRAIN-selected direction.
#
# This stage tests ACTUAL one-step AdamW behavior from the exact:
#   Gen3 checkpoint -> CPU bootstrap -> packing_action_* only
#
# Geometry BCE consumes ONLY:
#   PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING
#   REJECT_PROPOSED_ROTAMER_GEOMETRY
#
# HELDOUT is never used to select a learning rate.
#
# Predeclared TRAIN-only learning-rate rule:
#   1) prefer 1e-4 if it improves BCE and feasible-vs-geometry margin on
#      EVERY TRAIN root;
#   2) otherwise choose the largest tested safe LR below 1e-4;
#   3) otherwise report no conservative TRAIN-only LR.
#
# After that LR is selected using TRAIN only, evaluate HELDOUT exactly once
# for decision authority.
#
# No checkpoint is saved. No optimizer step touches any production model.
# Every LR trial uses a fresh in-memory model clone.
#
# No GPU, provider, MCTS, terminal evaluation, backup, training job, source
# modification, registry/replay/ledger/Wave2/cache mutation.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0.json"
R3_REPORT="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_SOURCE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_SOURCE="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
WARMUP_RUNNER="$PROJECT/scripts/run/run_packing_action_feasibility_warmup_gpu3.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_DATASET_SHA="f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_WARMUP_RUNNER_SHA="788b94e10f8725764c031cb0a77989da15551c8c0716146980156f2a520c89a2"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R4_weighted_geometry_only_adamw_step_size.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R4_weighted_geometry_only_adamw_step_size.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R4_weighted_geometry_only_adamw_step_size.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R4_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ -f "$R3_REPORT" ] || fail 120 "C3_R3_REPORT_MISSING"

R3_SHA="$(sha256sum "$R3_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R3_REPORT" "$R3_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$FEAS_SOURCE" \
"$MASK_SOURCE" "$TRAINER" "$WARMUP_RUNNER" "$GEN3" "$REGISTRY" \
"$LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" \
"$EXPECTED_FEAS_SHA" "$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" \
"$EXPECTED_WARMUP_RUNNER_SHA" "$EXPECTED_GEN3_SHA" "$EXPECTED_REGISTRY_SHA" \
"$EXPECTED_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import math
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r3_path=Path(sys.argv[3]).resolve()
expected_r3_sha=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
feas_path=Path(sys.argv[9]).resolve()
mask_path=Path(sys.argv[10]).resolve()
trainer_path=Path(sys.argv[11]).resolve()
runner_path=Path(sys.argv[12]).resolve()
gen3_path=Path(sys.argv[13]).resolve()
registry_path=Path(sys.argv[14]).resolve()
ledger_path=Path(sys.argv[15]).resolve()
wave2_path=Path(sys.argv[16]).resolve()

expected_dataset=sys.argv[17]
expected_roots=sys.argv[18]
expected_features=sys.argv[19]
expected_model=sys.argv[20]
expected_feas=sys.argv[21]
expected_mask=sys.argv[22]
expected_trainer=sys.argv[23]
expected_runner=sys.argv[24]
expected_gen3=sys.argv[25]
expected_registry=sys.argv[26]
expected_ledger=sys.argv[27]
expected_wave2=sys.argv[28]

report_path=Path(sys.argv[29]).resolve()
details_path=Path(sys.argv[30]).resolve()

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    load_packing_feasibility_supervision_dataset,
    packing_action_branch_has_zero_weight_serial_path,
    bootstrap_zero_packing_action_branch_,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)

PASS="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOM="REJECT_PROPOSED_ROTAMER_GEOMETRY"
NO_TARGET="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY"
INSUFFICIENT="REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS"

TRAIN_ROOTS=(
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
)
HELDOUT_ROOT="613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7"

EXPECTED_WEIGHTS={
    TRAIN_ROOTS[0]:0.46,
    TRAIN_ROOTS[1]:0.02,
    TRAIN_ROOTS[2]:0.52,
}

TEST_LRS=(
    1.0e-6,
    3.0e-6,
    1.0e-5,
    3.0e-5,
    1.0e-4,
    2.0e-4,
    3.0e-4,
    5.0e-4,
    1.0e-3,
)
PREFERRED_LR=1.0e-4
WEIGHT_DECAY=1.0e-4
BOOTSTRAP_SEED=20260815
BOOTSTRAP_SCALE=1.0e-3

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

for label,path,expected in (
    ("DATASET",dataset_path,expected_dataset),
    ("R3_REPORT",r3_path,expected_r3_sha),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("WARMUP_RUNNER",runner_path,expected_runner),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("LEDGER",ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

r3=json.loads(r3_path.read_text(encoding="utf-8"))
if r3.get("status")!="PASS":
    raise SystemExit("R3_NOT_PASS")
if r3.get("classification") != (
    "REASON_STRATIFIED_GEOMETRY_SUPERVISION_HAS_TRAIN_ONLY_PARETO_DIRECTION_"
    "WITH_INDEPENDENT_HELDOUT_ALIGNMENT"
):
    raise SystemExit("R3_CLASSIFICATION_DIFFERS")
if r3.get("heldout_aligned_with_train_selected_direction") is not True:
    raise SystemExit("R3_HELDOUT_ALIGNMENT_DIFFERS")

split=r3.get("split",{})
if tuple(split.get("train_roots",[]))!=TRAIN_ROOTS:
    raise SystemExit("R3_TRAIN_ROOTS_DIFFER")
if split.get("heldout_root")!=HELDOUT_ROOT:
    raise SystemExit("R3_HELDOUT_ROOT_DIFFERS")
if split.get("heldout_used_for_weight_selection") is not False:
    raise SystemExit("R3_HELDOUT_SELECTION_BOUNDARY_DIFFERS")

observed_weights=r3.get("weight_search",{}).get("best_train_only_weights")
if not isinstance(observed_weights,dict):
    raise SystemExit("R3_BEST_WEIGHTS_MISSING")
for root_id,expected in EXPECTED_WEIGHTS.items():
    got=float(observed_weights.get(root_id,float("nan")))
    if not math.isfinite(got) or abs(got-expected)>1e-12:
        raise SystemExit(
            f"R3_WEIGHT_DIFFERS:{root_id}:{got}:expected={expected}"
        )

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")
records={str(r["root_id"]):r for r in dataset["records"]}

# Reason-stratified geometry view only.
geometry_labels={}
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    labels=[
        x for x in records[root_id].get("labels",[])
        if str(x.get("reason")) in (PASS,GEOM)
    ]
    pass_count=sum(
        1 for x in labels
        if x.get("feasible") is True and str(x.get("reason"))==PASS
    )
    geom_count=sum(
        1 for x in labels
        if x.get("feasible") is False and str(x.get("reason"))==GEOM
    )
    if pass_count<1 or geom_count<1:
        raise SystemExit(f"ROOT_NOT_GEOMETRY_CONTRAST:{root_id}")
    geometry_labels[root_id]=labels

# Ensure excluded labels cannot enter this stage.
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    for label in geometry_labels[root_id]:
        if str(label.get("reason")) not in (PASS,GEOM):
            raise SystemExit("GEOMETRY_VIEW_REASON_LEAKAGE")

runtime=json.loads(runtime_path.read_text(encoding="utf-8"))
for key in (
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "scaffold_root",
):
    value=runtime.get(key)
    if not isinstance(value,str) or not value:
        raise SystemExit(f"RUNTIME_ASSET_MISSING:{key}")
    if not Path(value).resolve().exists():
        raise SystemExit(f"RUNTIME_ASSET_PATH_MISSING:{key}:{value}")

samples=load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
)
sample_by_root={str(x.base.root_id):x for x in samples}

trainer_spec=importlib.util.spec_from_file_location("r9f_c3_r4_trainer",trainer_path)
trainer=importlib.util.module_from_spec(trainer_spec)
assert trainer_spec.loader is not None
trainer_spec.loader.exec_module(trainer)

runner_spec=importlib.util.spec_from_file_location("r9f_c3_r4_runner",runner_path)
runner=importlib.util.module_from_spec(runner_spec)
assert runner_spec.loader is not None
runner_spec.loader.exec_module(runner)

if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")
if not hasattr(runner,"_make_batch"):
    raise SystemExit("WARMUP_RUNNER_BATCH_HELPER_MISSING")

adapted={}
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")
    adapted[root_id]=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":
                str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":
                ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )

payload=torch.load(gen3_path,map_location="cpu",weights_only=False)

def new_bootstrapped_model():
    model=PackingAwarePolicyValueNetwork()
    model.load_state_dict(payload["model_state_dict"],strict=True)

    if not packing_action_branch_has_zero_weight_serial_path(model):
        raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

    bootstrap=bootstrap_zero_packing_action_branch_(
        model,
        seed=BOOTSTRAP_SEED,
        output_scale=BOOTSTRAP_SCALE,
    )
    if bootstrap.get("status")!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
        raise SystemExit("BOOTSTRAP_STATUS_DIFFERS")

    for p in model.parameters():
        p.requires_grad_(False)

    named=[]
    for name,p in model.named_parameters():
        if "packing_action" in name.lower():
            p.requires_grad_(True)
            named.append((name,p))

    if len(named)!=8:
        raise SystemExit(
            f"PACKING_ACTION_PARAMETER_COUNT_DIFFERS:{len(named)}"
        )

    return model,named,bootstrap

def root_metrics(model,root_id,require_grad=False):
    batch=runner._make_batch(
        (root_id,),
        adapted,
        torch.device("cpu"),
    )
    out=model(batch)

    if not bool(out["packing_features_current"][0].item()):
        raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")

    raw=out["raw_packing_policy_delta"]
    effective=out["effective_action_mask"]

    pos_logits=[]
    neg_logits=[]
    all_logits=[]
    targets=[]

    for label in geometry_labels[root_id]:
        pos=int(label["position"])
        aa=int(label["amino_acid_index"])
        reason=str(label["reason"])

        if not bool(effective[0,pos,aa].item()):
            raise SystemExit(
                f"GEOMETRY_LABEL_OUTSIDE_EFFECTIVE_MASK:"
                f"{root_id}:{pos}:{aa}:{reason}"
            )

        logit=raw[0,pos,aa]
        all_logits.append(logit)

        if reason==PASS:
            pos_logits.append(logit)
            targets.append(1.0)
        elif reason==GEOM:
            neg_logits.append(logit)
            targets.append(0.0)
        else:
            raise RuntimeError(reason)

    logits_t=torch.stack(all_logits)
    targets_t=torch.tensor(
        targets,
        dtype=logits_t.dtype,
    )

    bce=F.binary_cross_entropy_with_logits(
        logits_t,
        targets_t,
        reduction="mean",
    )
    margin=(
        torch.stack(pos_logits).mean()
        -
        torch.stack(neg_logits).mean()
    )

    metrics={
        "bce":float(bce.detach().item()),
        "margin":float(margin.detach().item()),
        "positive_count":len(pos_logits),
        "geometry_negative_count":len(neg_logits),
    }
    return bce,margin,metrics

def evaluate_all(model):
    out={}
    with torch.no_grad():
        for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
            _,_,metrics=root_metrics(model,root_id)
            out[root_id]=metrics
    return out

base_model,base_named,bootstrap=new_bootstrapped_model()
base_state=copy.deepcopy(base_model.state_dict())
base_metrics=evaluate_all(base_model)

# Record exact parameter identities and verify non-packing parameters never
# change in any trial.
packing_param_names=[name for name,_ in base_named]
all_param_names=[name for name,_ in base_model.named_parameters()]
nonpacking_names=[
    name for name in all_param_names
    if name not in packing_param_names
]

trial_results=[]

for lr in TEST_LRS:
    model,named,_=new_bootstrapped_model()

    # Fail closed on exact in-memory starting state.
    state=model.state_dict()
    for key,value in base_state.items():
        if not torch.equal(state[key],value):
            raise SystemExit(
                f"TRIAL_START_STATE_DIFFERS:{lr}:{key}"
            )

    optimizer=torch.optim.AdamW(
        [p for _,p in named],
        lr=lr,
        weight_decay=WEIGHT_DECAY,
    )

    optimizer.zero_grad(set_to_none=True)

    weighted_loss=None
    train_before={}
    for root_id in TRAIN_ROOTS:
        bce,margin,metrics=root_metrics(model,root_id)
        train_before[root_id]=metrics
        term=EXPECTED_WEIGHTS[root_id]*bce
        weighted_loss=term if weighted_loss is None else weighted_loss+term

    if weighted_loss is None:
        raise SystemExit("WEIGHTED_LOSS_EMPTY")

    weighted_loss_before=float(weighted_loss.detach().item())
    weighted_loss.backward()

    # Gradient must be confined to packing_action_*.
    gradient_nonzero_count=0
    for name,p in named:
        if p.grad is None:
            raise SystemExit(f"PACKING_ACTION_GRADIENT_MISSING:{name}")
        if torch.count_nonzero(p.grad.detach()).item()>0:
            gradient_nonzero_count+=1

    if gradient_nonzero_count<1:
        raise SystemExit(f"NO_NONZERO_PACKING_GRADIENT:{lr}")

    optimizer.step()

    after_metrics=evaluate_all(model)

    train_root_results={}
    train_safe=True

    for root_id in TRAIN_ROOTS:
        before=base_metrics[root_id]
        after=after_metrics[root_id]

        bce_delta=after["bce"]-before["bce"]
        margin_delta=after["margin"]-before["margin"]

        root_safe=(bce_delta<0.0 and margin_delta>0.0)
        train_safe=train_safe and root_safe

        train_root_results[root_id]={
            "before":before,
            "after":after,
            "bce_delta":bce_delta,
            "margin_delta":margin_delta,
            "safe_bce_down_margin_up":root_safe,
        }

    h_before=base_metrics[HELDOUT_ROOT]
    h_after=after_metrics[HELDOUT_ROOT]
    heldout_bce_delta=h_after["bce"]-h_before["bce"]
    heldout_margin_delta=h_after["margin"]-h_before["margin"]
    heldout_safe=(
        heldout_bce_delta<0.0
        and heldout_margin_delta>0.0
    )

    # Frozen parameter integrity.
    after_state=model.state_dict()
    nonpacking_changed=[
        key
        for key in nonpacking_names
        if not torch.equal(
            after_state[key],
            base_state[key],
        )
    ]
    packing_changed=[
        key
        for key in packing_param_names
        if not torch.equal(
            after_state[key],
            base_state[key],
        )
    ]

    if nonpacking_changed:
        raise SystemExit(
            f"NONPACKING_PARAMETER_CHANGED:{lr}:"
            + json.dumps(nonpacking_changed)
        )
    if not packing_changed:
        raise SystemExit(f"NO_PACKING_PARAMETER_CHANGED:{lr}")

    trial_results.append({
        "learning_rate":lr,
        "weight_decay":WEIGHT_DECAY,
        "weighted_train_loss_before":
            weighted_loss_before,
        "nonzero_gradient_parameter_count":
            gradient_nonzero_count,
        "packing_changed_parameter_count":
            len(packing_changed),
        "nonpacking_changed_parameter_count":0,
        "train_safe_all_roots":train_safe,
        "train_root_results":train_root_results,
        "heldout_result":{
            "root_id":HELDOUT_ROOT,
            "before":h_before,
            "after":h_after,
            "bce_delta":heldout_bce_delta,
            "margin_delta":heldout_margin_delta,
            "safe_bce_down_margin_up":
                heldout_safe,
        },
    })

trial_by_lr={
    float(row["learning_rate"]):row
    for row in trial_results
}

safe_train_lrs=sorted(
    float(row["learning_rate"])
    for row in trial_results
    if row["train_safe_all_roots"]
)

# TRAIN-only conservative rule. HELDOUT is NOT consulted here.
if PREFERRED_LR in safe_train_lrs:
    selected_lr=PREFERRED_LR
    selected_rule="PREFERRED_1E4_IS_TRAIN_SAFE"
else:
    lower=[
        lr for lr in safe_train_lrs
        if lr<PREFERRED_LR
    ]
    if lower:
        selected_lr=max(lower)
        selected_rule="LARGEST_TRAIN_SAFE_LR_BELOW_1E4"
    else:
        selected_lr=None
        selected_rule="NO_CONSERVATIVE_TRAIN_SAFE_LR_AT_OR_BELOW_1E4"

selected_trial=(
    trial_by_lr[selected_lr]
    if selected_lr is not None
    else None
)

selected_heldout_safe=(
    bool(
        selected_trial["heldout_result"]
        ["safe_bce_down_margin_up"]
    )
    if selected_trial is not None
    else False
)

original_control_safe=False
if selected_trial is not None:
    root=TRAIN_ROOTS[0]
    result=selected_trial["train_root_results"][root]
    original_control_safe=(
        result["bce_delta"]<0.0
        and result["margin_delta"]>0.0
        and result["after"]["margin"]>result["before"]["margin"]
    )

if (
    selected_lr is not None
    and selected_heldout_safe
    and original_control_safe
):
    classification=(
        "WEIGHTED_GEOMETRY_ONLY_ADAMW_HAS_CONSERVATIVE_TRAIN_SELECTED_STEP_"
        "WITH_INDEPENDENT_HELDOUT_IMPROVEMENT"
    )
    next_stage=(
        "120F30E_R9F_C3_R5_INSTALL_WEIGHTED_GEOMETRY_ONLY_GPU3_WARMUP_CANARY_RUNNER"
    )
elif selected_lr is not None:
    classification=(
        "TRAIN_SELECTED_ADAMW_STEP_IS_SAFE_ON_ALL_TRAIN_ROOTS_"
        "BUT_INDEPENDENT_HELDOUT_ONE_STEP_DOES_NOT_IMPROVE"
    )
    next_stage=(
        "120F30E_R9F_C3_R4A_AUDIT_SECOND_ORDER_HELDOUT_STEP_BEHAVIOR"
    )
else:
    classification=(
        "NO_CONSERVATIVE_ADAMW_STEP_AT_OR_BELOW_1E4_IMPROVES_ALL_TRAIN_ROOTS"
    )
    next_stage=(
        "120F30E_R9F_C3_R4A_AUDIT_WEIGHTED_GEOMETRY_OPTIMIZER_DIRECTION"
    )

report={
    "stage":"120F30E_R9F_C3_R4",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_IN_MEMORY_ADAMW",
    "classification":classification,
    "authoritative_dataset_sha256":
        expected_dataset,
    "r3_report_sha256":
        expected_r3_sha,
    "geometry_supervision":{
        "included_reasons":[PASS,GEOM],
        "excluded_reasons":[NO_TARGET,INSUFFICIENT],
        "excluded_labels_remain_real_evidence":True,
        "unstratified_dataset_used":False,
    },
    "split":{
        "train_roots":list(TRAIN_ROOTS),
        "heldout_root":HELDOUT_ROOT,
        "heldout_used_for_lr_selection":False,
    },
    "train_weights":EXPECTED_WEIGHTS,
    "optimizer":{
        "name":"AdamW",
        "weight_decay":WEIGHT_DECAY,
        "tested_learning_rates":
            list(TEST_LRS),
        "preferred_learning_rate":
            PREFERRED_LR,
        "learning_rate_selection_rule":
            "prefer 1e-4 if all TRAIN roots BCE down and margin up; else largest safe LR below 1e-4; HELDOUT never used",
    },
    "bootstrap":{
        "seed":BOOTSTRAP_SEED,
        "output_scale":BOOTSTRAP_SCALE,
        "status":bootstrap.get("status"),
    },
    "packing_action_parameter_names":
        packing_param_names,
    "packing_action_parameter_count":
        len(packing_param_names),
    "base_root_metrics":
        base_metrics,
    "trials":
        trial_results,
    "train_safe_learning_rates":
        safe_train_lrs,
    "selected_train_only_learning_rate":
        selected_lr,
    "selected_learning_rate_rule":
        selected_rule,
    "selected_trial":
        selected_trial,
    "selected_lr_heldout_safe":
        selected_heldout_safe,
    "selected_lr_original_1c746_control_safe":
        original_control_safe,
    "training_authority":{
        "gpu_warmup_allowed":
            bool(
                selected_lr is not None
                and selected_heldout_safe
                and original_control_safe
            ),
        "gpu_warmup_learning_rate":
            selected_lr
            if (
                selected_lr is not None
                and selected_heldout_safe
                and original_control_safe
            )
            else None,
        "heldout_may_select_learning_rate":
            False,
        "promotion_allowed":
            False,
        "active_checkpoint_update_allowed":
            False,
    },
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "policy_value_inference_used":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "production_checkpoint_written":False,
    "optimizer_step_on_production_model":False,
    "training_job_started":False,
    "next_stage":next_stage,
}

report_path.write_text(
    json.dumps(
        report,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    )+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R4 WEIGHTED GEOMETRY-ONLY ADAMW STEP-SIZE AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"TRAIN_SAFE_LRS={safe_train_lrs}",
    f"SELECTED_TRAIN_ONLY_LR={selected_lr}",
    f"SELECTED_RULE={selected_rule}",
    f"SELECTED_HELDOUT_SAFE={selected_heldout_safe}",
    f"ORIGINAL_1C746_CONTROL_SAFE={original_control_safe}",
    "",
    "BASE ROOT METRICS",
    "-"*118,
    json.dumps(
        base_metrics,
        sort_keys=True,
        indent=2,
    ),
    "",
    "TRIALS",
    "-"*118,
    json.dumps(
        trial_results,
        sort_keys=True,
        indent=2,
    ),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("AUTHORITATIVE_DATASET_SHA256="+expected_dataset)
print("TRAIN_WEIGHTS="+json.dumps(EXPECTED_WEIGHTS,sort_keys=True))
print("TESTED_LEARNING_RATES="+json.dumps(list(TEST_LRS)))
print("TRAIN_SAFE_LEARNING_RATES="+json.dumps(safe_train_lrs))
print("SELECTED_TRAIN_ONLY_LEARNING_RATE="+str(selected_lr))
print("SELECTED_LEARNING_RATE_RULE="+selected_rule)
print("HELDOUT_USED_FOR_LR_SELECTION=false")
print("SELECTED_LR_HELDOUT_SAFE="+str(selected_heldout_safe).lower())
print("SELECTED_LR_ORIGINAL_1C746_CONTROL_SAFE="+str(original_control_safe).lower())
if selected_trial is not None:
    print("SELECTED_TRIAL="+json.dumps(selected_trial,sort_keys=True))
else:
    print("SELECTED_TRIAL=null")
print("GPU_WARMUP_ALLOWED="+str(report["training_authority"]["gpu_warmup_allowed"]).lower())
print("GPU_WARMUP_LEARNING_RATE="+str(report["training_authority"]["gpu_warmup_learning_rate"]))
print("UNSTRATIFIED_DATASET_USED=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("MCTS_USED=false")
print("PRODUCTION_CHECKPOINT_WRITTEN=false")
print("OPTIMIZER_STEP_ON_PRODUCTION_MODEL=false")
print("TRAINING_JOB_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R4_WEIGHTED_GEOMETRY_ADAMW_STEP_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R4_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "AUTHORITATIVE_DATASET_SHA256=$(getf authoritative_dataset_sha256)"
echo "TRAIN_WEIGHTS=$(getf train_weights)"
echo "OPTIMIZER=$(getf optimizer)"
echo "TRAIN_SAFE_LEARNING_RATES=$(getf train_safe_learning_rates)"
echo "SELECTED_TRAIN_ONLY_LEARNING_RATE=$(getf selected_train_only_learning_rate)"
echo "SELECTED_LEARNING_RATE_RULE=$(getf selected_learning_rate_rule)"
echo "SELECTED_LR_HELDOUT_SAFE=$(getf selected_lr_heldout_safe)"
echo "SELECTED_LR_ORIGINAL_1C746_CONTROL_SAFE=$(getf selected_lr_original_1c746_control_safe)"
echo "TRAINING_AUTHORITY=$(getf training_authority)"
echo "SELECTED_TRIAL=$(getf selected_trial)"
echo 'HELDOUT_USED_FOR_LR_SELECTION=false'
echo 'UNSTRATIFIED_DATASET_USED=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'PRODUCTION_CHECKPOINT_WRITTEN=false'
echo 'OPTIMIZER_STEP_ON_PRODUCTION_MODEL=false'
echo 'TRAINING_JOB_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
