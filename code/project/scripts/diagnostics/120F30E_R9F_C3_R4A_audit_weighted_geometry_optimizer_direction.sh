#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R4A
#
# READ-ONLY CPU optimizer-direction audit.
#
# C3_R3 proved that the TRAIN-weighted RAW geometry-BCE gradient admits a
# common first-order direction:
#   BCE decreases on every TRAIN root;
#   feasible-vs-geometry-reject margin increases on every TRAIN root;
#   independent HELDOUT is aligned.
#
# C3_R4 then proved that no tested AdamW step, even down to 1e-6, improves
# BCE + margin on every TRAIN root.
#
# This stage diagnoses the discrepancy at the optimizer geometry level.
#
# Exact hypotheses tested:
#   A. RAW gradient / SGD direction remains Pareto-safe.
#   B. Adam first-step adaptive normalization g/(|g|+eps) rotates the update
#      away from the Pareto-safe RAW-gradient direction.
#   C. AdamW decoupled weight decay is or is not the main cause.
#
# It computes exact directional derivatives for:
#   - SGD_RAW              : d = -g
#   - SGD_WITH_L2_1E4      : d = -(g + wd*theta)
#   - ADAM_FIRST_STEP      : d = -g/(|g|+eps)
#   - ADAMW_FIRST_STEP     : d = -(g/(|g|+eps) + wd*theta)
#
# It also runs fresh in-memory ONE-STEP SGD trials with TRAIN-only LR
# selection. HELDOUT is evaluated only after the TRAIN-selected LR is frozen.
#
# Geometry supervision remains reason-stratified:
#   INCLUDE:
#     PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING
#     REJECT_PROPOSED_ROTAMER_GEOMETRY
#   EXCLUDE:
#     REJECT_NO_TARGET_INTERACTION_OPPORTUNITY
#     REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS
#
# No checkpoint is saved. No production model is mutated.
# No GPU, provider, MCTS, terminal evaluation, native backup, production
# training job, source change, registry/replay/ledger/Wave2/cache mutation.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0.json"
R3_REPORT="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json"
R4_REPORT="$LOG_ROOT/120F30E_R9F_C3_R4_weighted_geometry_only_adamw_step_size.json"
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

REPORT="$LOG_ROOT/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R4A_STATUS=FAIL"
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
[ -f "$R4_REPORT" ] || fail 120 "C3_R4_REPORT_MISSING"

R3_SHA="$(sha256sum "$R3_REPORT" | awk '{print $1}')"
R4_SHA="$(sha256sum "$R4_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" \
"$R3_REPORT" "$R3_SHA" "$R4_REPORT" "$R4_SHA" "$RUNTIME" \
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
r4_path=Path(sys.argv[5]).resolve()
expected_r4_sha=sys.argv[6]
runtime_path=Path(sys.argv[7]).resolve()
packing_roots_path=Path(sys.argv[8]).resolve()
packing_features_path=Path(sys.argv[9]).resolve()
model_path=Path(sys.argv[10]).resolve()
feas_path=Path(sys.argv[11]).resolve()
mask_path=Path(sys.argv[12]).resolve()
trainer_path=Path(sys.argv[13]).resolve()
runner_path=Path(sys.argv[14]).resolve()
gen3_path=Path(sys.argv[15]).resolve()
registry_path=Path(sys.argv[16]).resolve()
ledger_path=Path(sys.argv[17]).resolve()
wave2_path=Path(sys.argv[18]).resolve()

expected_dataset=sys.argv[19]
expected_roots=sys.argv[20]
expected_features=sys.argv[21]
expected_model=sys.argv[22]
expected_feas=sys.argv[23]
expected_mask=sys.argv[24]
expected_trainer=sys.argv[25]
expected_runner=sys.argv[26]
expected_gen3=sys.argv[27]
expected_registry=sys.argv[28]
expected_ledger=sys.argv[29]
expected_wave2=sys.argv[30]

report_path=Path(sys.argv[31]).resolve()
details_path=Path(sys.argv[32]).resolve()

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

WEIGHTS={
    TRAIN_ROOTS[0]:0.46,
    TRAIN_ROOTS[1]:0.02,
    TRAIN_ROOTS[2]:0.52,
}

BOOTSTRAP_SEED=20260815
BOOTSTRAP_SCALE=1.0e-3
ADAM_EPS=1.0e-8
WEIGHT_DECAY=1.0e-4

SGD_TEST_LRS=(
    1.0e-6,
    3.0e-6,
    1.0e-5,
    3.0e-5,
    1.0e-4,
    2.0e-4,
    3.0e-4,
    5.0e-4,
    1.0e-3,
    2.0e-3,
    3.0e-3,
)
PREFERRED_SGD_LR=1.0e-4

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

for label,path,expected in (
    ("DATASET",dataset_path,expected_dataset),
    ("R3_REPORT",r3_path,expected_r3_sha),
    ("R4_REPORT",r4_path,expected_r4_sha),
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
r4=json.loads(r4_path.read_text(encoding="utf-8"))

if r3.get("status")!="PASS":
    raise SystemExit("R3_NOT_PASS")
if r3.get("classification") != (
    "REASON_STRATIFIED_GEOMETRY_SUPERVISION_HAS_TRAIN_ONLY_PARETO_DIRECTION_"
    "WITH_INDEPENDENT_HELDOUT_ALIGNMENT"
):
    raise SystemExit("R3_CLASSIFICATION_DIFFERS")

if r4.get("status")!="PASS":
    raise SystemExit("R4_NOT_PASS")
if r4.get("classification") != (
    "NO_CONSERVATIVE_ADAMW_STEP_AT_OR_BELOW_1E4_IMPROVES_ALL_TRAIN_ROOTS"
):
    raise SystemExit("R4_CLASSIFICATION_DIFFERS")
if r4.get("train_safe_learning_rates") != []:
    raise SystemExit("R4_TRAIN_SAFE_LR_PROFILE_DIFFERS")
if r4.get("selected_train_only_learning_rate") is not None:
    raise SystemExit("R4_SELECTED_LR_SHOULD_BE_NONE")

r3_weights=r3.get("weight_search",{}).get("best_train_only_weights",{})
for root_id,expected in WEIGHTS.items():
    got=float(r3_weights.get(root_id,float("nan")))
    if not math.isfinite(got) or abs(got-expected)>1e-12:
        raise SystemExit(
            f"R3_WEIGHT_DIFFERS:{root_id}:{got}:expected={expected}"
        )

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")

records={str(r["root_id"]):r for r in dataset["records"]}

geometry_labels={}
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    labels=[
        x for x in records[root_id].get("labels",[])
        if str(x.get("reason")) in (PASS,GEOM)
    ]
    pos=sum(
        1 for x in labels
        if x.get("feasible") is True and str(x.get("reason"))==PASS
    )
    neg=sum(
        1 for x in labels
        if x.get("feasible") is False and str(x.get("reason"))==GEOM
    )
    if pos<1 or neg<1:
        raise SystemExit(f"ROOT_NOT_GEOMETRY_CONTRAST:{root_id}")
    geometry_labels[root_id]=labels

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

trainer_spec=importlib.util.spec_from_file_location("r9f_c3_r4a_trainer",trainer_path)
trainer=importlib.util.module_from_spec(trainer_spec)
assert trainer_spec.loader is not None
trainer_spec.loader.exec_module(trainer)

runner_spec=importlib.util.spec_from_file_location("r9f_c3_r4a_runner",runner_path)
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

def new_model():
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

def root_objectives(model,root_id):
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

    logits=[]
    targets=[]
    pos_logits=[]
    neg_logits=[]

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
        logits.append(logit)

        if reason==PASS:
            targets.append(1.0)
            pos_logits.append(logit)
        elif reason==GEOM:
            targets.append(0.0)
            neg_logits.append(logit)
        else:
            raise RuntimeError(reason)

    logits_t=torch.stack(logits)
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

    return bce,margin,{
        "bce":float(bce.detach().item()),
        "margin":float(margin.detach().item()),
        "positive_count":len(pos_logits),
        "geometry_negative_count":len(neg_logits),
    }

def flatten_tensors(tensors):
    return torch.cat(
        [x.detach().reshape(-1).double() for x in tensors]
    )

def safe_norm(v):
    return float(torch.linalg.vector_norm(v).item())

def cosine(a,b):
    na=safe_norm(a)
    nb=safe_norm(b)
    if na==0.0 or nb==0.0:
        return None
    return float(torch.dot(a,b).item()/(na*nb))

# -------------------------------------------------------------------------
# A. Exact RAW weighted gradient and each root's objective gradients.
# -------------------------------------------------------------------------
model,named,bootstrap=new_model()
params=[p for _,p in named]

root_grad={}
root_metrics={}

for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    model.zero_grad(set_to_none=True)
    bce,margin,metrics=root_objectives(model,root_id)

    gb=torch.autograd.grad(
        bce,
        params,
        retain_graph=True,
        create_graph=False,
        allow_unused=False,
    )
    gm=torch.autograd.grad(
        margin,
        params,
        retain_graph=False,
        create_graph=False,
        allow_unused=False,
    )

    root_grad[root_id]={
        "bce":flatten_tensors(gb),
        "margin":flatten_tensors(gm),
    }
    root_metrics[root_id]=metrics

# Recompute exact weighted TRAIN loss gradient from one graph.
model.zero_grad(set_to_none=True)
weighted_loss=None
for root_id in TRAIN_ROOTS:
    bce,_,_=root_objectives(model,root_id)
    term=WEIGHTS[root_id]*bce
    weighted_loss=term if weighted_loss is None else weighted_loss+term

weighted_loss.backward()

g_parts=[]
theta_parts=[]
per_parameter_gradient={}
for name,p in named:
    if p.grad is None:
        raise SystemExit(f"WEIGHTED_GRADIENT_MISSING:{name}")
    g=p.grad.detach().double()
    theta=p.detach().double()
    g_parts.append(g.reshape(-1))
    theta_parts.append(theta.reshape(-1))
    per_parameter_gradient[name]={
        "numel":p.numel(),
        "gradient_norm":float(torch.linalg.vector_norm(g).item()),
        "gradient_nonzero_count":int(torch.count_nonzero(g).item()),
        "parameter_norm":float(torch.linalg.vector_norm(theta).item()),
    }

G=torch.cat(g_parts)
THETA=torch.cat(theta_parts)

if safe_norm(G)==0.0:
    raise SystemExit("WEIGHTED_GRADIENT_IS_ZERO")

# -------------------------------------------------------------------------
# B. Optimizer directions.
# -------------------------------------------------------------------------
directions={
    "SGD_RAW":-G,
    "SGD_WITH_L2_1E4":-(G + WEIGHT_DECAY*THETA),
    "ADAM_FIRST_STEP":-(G/(torch.abs(G)+ADAM_EPS)),
    "ADAMW_FIRST_STEP":-(
        G/(torch.abs(G)+ADAM_EPS)
        + WEIGHT_DECAY*THETA
    ),
}

direction_metrics={}

for name,d in directions.items():
    d_norm=safe_norm(d)
    root_scores={}

    for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
        gb=root_grad[root_id]["bce"]
        gm=root_grad[root_id]["margin"]

        bce_derivative=float(torch.dot(gb,d).item())
        margin_derivative=float(torch.dot(gm,d).item())

        bce_norm=safe_norm(gb)
        margin_norm=safe_norm(gm)

        bce_score=(
            -bce_derivative/(bce_norm*d_norm)
            if bce_norm>0 and d_norm>0 else None
        )
        margin_score=(
            margin_derivative/(margin_norm*d_norm)
            if margin_norm>0 and d_norm>0 else None
        )

        root_scores[root_id]={
            "bce_directional_derivative":bce_derivative,
            "margin_directional_derivative":margin_derivative,
            "normalized_bce_descent_score":bce_score,
            "normalized_margin_increase_score":margin_score,
            "safe_bce_down_margin_up":
                bool(
                    bce_derivative<0.0
                    and margin_derivative>0.0
                ),
        }

    direction_metrics[name]={
        "direction_norm":d_norm,
        "cosine_to_sgd_raw":
            cosine(d,directions["SGD_RAW"])
            if name!="SGD_RAW"
            else 1.0,
        "train_all_safe":
            all(
                root_scores[r]["safe_bce_down_margin_up"]
                for r in TRAIN_ROOTS
            ),
        "heldout_safe":
            root_scores[HELDOUT_ROOT]
            ["safe_bce_down_margin_up"],
        "root_scores":root_scores,
    }

raw_safe=direction_metrics["SGD_RAW"]["train_all_safe"]
adam_safe=direction_metrics["ADAM_FIRST_STEP"]["train_all_safe"]
adamw_safe=direction_metrics["ADAMW_FIRST_STEP"]["train_all_safe"]
sgd_l2_safe=direction_metrics["SGD_WITH_L2_1E4"]["train_all_safe"]

# -------------------------------------------------------------------------
# C. Validate analytical AdamW first-step direction against an actual
#    in-memory AdamW parameter delta. This is diagnostic only.
# -------------------------------------------------------------------------
aw_model,aw_named,_=new_model()
aw_params=[p for _,p in aw_named]

aw_model.zero_grad(set_to_none=True)
aw_loss=None
for root_id in TRAIN_ROOTS:
    bce,_,_=root_objectives(aw_model,root_id)
    term=WEIGHTS[root_id]*bce
    aw_loss=term if aw_loss is None else aw_loss+term
aw_loss.backward()

before_aw={
    name:p.detach().clone()
    for name,p in aw_named
}

aw_lr=1.0e-6
aw_opt=torch.optim.AdamW(
    aw_params,
    lr=aw_lr,
    weight_decay=WEIGHT_DECAY,
)
aw_opt.step()

actual_delta=torch.cat([
    (
        dict(aw_model.named_parameters())[name].detach()
        - before_aw[name]
    ).reshape(-1).double()
    for name,_ in aw_named
])
actual_aw_direction=actual_delta/aw_lr

adamw_formula_cosine=cosine(
    actual_aw_direction,
    directions["ADAMW_FIRST_STEP"],
)

if (
    adamw_formula_cosine is None
    or adamw_formula_cosine<0.999
):
    raise SystemExit(
        "ADAMW_ANALYTICAL_DIRECTION_DOES_NOT_MATCH_ACTUAL_FIRST_STEP:"
        + str(adamw_formula_cosine)
    )

# -------------------------------------------------------------------------
# D. Fresh in-memory one-step SGD trials, TRAIN-only LR selection.
# -------------------------------------------------------------------------
base_model,base_named,_=new_model()
base_state=copy.deepcopy(base_model.state_dict())

def evaluate_all(model):
    out={}
    with torch.no_grad():
        for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
            _,_,m=root_objectives(model,root_id)
            out[root_id]=m
    return out

base_all=evaluate_all(base_model)

sgd_trials=[]

for lr in SGD_TEST_LRS:
    trial_model,trial_named,_=new_model()
    trial_params=[p for _,p in trial_named]

    # Exact same start state.
    for key,value in base_state.items():
        if not torch.equal(
            trial_model.state_dict()[key],
            value,
        ):
            raise SystemExit(
                f"SGD_TRIAL_START_STATE_DIFFERS:{lr}:{key}"
            )

    trial_model.zero_grad(set_to_none=True)
    loss=None
    for root_id in TRAIN_ROOTS:
        bce,_,_=root_objectives(trial_model,root_id)
        term=WEIGHTS[root_id]*bce
        loss=term if loss is None else loss+term

    loss_before=float(loss.detach().item())
    loss.backward()

    opt=torch.optim.SGD(
        trial_params,
        lr=lr,
        momentum=0.0,
        weight_decay=0.0,
    )
    opt.step()

    after=evaluate_all(trial_model)

    train_root_results={}
    train_safe=True

    for root_id in TRAIN_ROOTS:
        before=base_all[root_id]
        now=after[root_id]
        bce_delta=now["bce"]-before["bce"]
        margin_delta=now["margin"]-before["margin"]
        safe=(bce_delta<0.0 and margin_delta>0.0)
        train_safe=train_safe and safe
        train_root_results[root_id]={
            "before":before,
            "after":now,
            "bce_delta":bce_delta,
            "margin_delta":margin_delta,
            "safe_bce_down_margin_up":safe,
        }

    hb=base_all[HELDOUT_ROOT]
    ha=after[HELDOUT_ROOT]
    hbce=ha["bce"]-hb["bce"]
    hmargin=ha["margin"]-hb["margin"]
    hsafe=(hbce<0.0 and hmargin>0.0)

    # Only packing_action_* may change.
    trial_state=trial_model.state_dict()
    packing_names=[name for name,_ in trial_named]
    nonpacking_changed=[
        key
        for key in trial_state
        if key not in packing_names
        and not torch.equal(
            trial_state[key],
            base_state[key],
        )
    ]
    packing_changed=[
        key
        for key in packing_names
        if not torch.equal(
            trial_state[key],
            base_state[key],
        )
    ]

    if nonpacking_changed:
        raise SystemExit(
            f"SGD_NONPACKING_PARAMETER_CHANGED:{lr}:"
            + json.dumps(nonpacking_changed)
        )
    if not packing_changed:
        # Extremely tiny LR can round to zero in float32. Keep that trial as
        # non-effective rather than treating it as safe.
        train_safe=False
        hsafe=False

    sgd_trials.append({
        "learning_rate":lr,
        "weighted_train_loss_before":loss_before,
        "packing_changed_parameter_count":
            len(packing_changed),
        "nonpacking_changed_parameter_count":0,
        "train_safe_all_roots":train_safe,
        "train_root_results":train_root_results,
        "heldout_result":{
            "before":hb,
            "after":ha,
            "bce_delta":hbce,
            "margin_delta":hmargin,
            "safe_bce_down_margin_up":hsafe,
        },
    })

safe_sgd_lrs=sorted(
    row["learning_rate"]
    for row in sgd_trials
    if row["train_safe_all_roots"]
)

# TRAIN-only rule; heldout is not consulted.
if PREFERRED_SGD_LR in safe_sgd_lrs:
    selected_sgd_lr=PREFERRED_SGD_LR
    selected_rule="PREFERRED_1E4_SGD_IS_TRAIN_SAFE"
else:
    below=[
        lr for lr in safe_sgd_lrs
        if lr<PREFERRED_SGD_LR
    ]
    if below:
        selected_sgd_lr=max(below)
        selected_rule="LARGEST_TRAIN_SAFE_SGD_LR_BELOW_1E4"
    elif safe_sgd_lrs:
        selected_sgd_lr=min(safe_sgd_lrs)
        selected_rule="SMALLEST_AVAILABLE_TRAIN_SAFE_SGD_LR_ABOVE_1E4"
    else:
        selected_sgd_lr=None
        selected_rule="NO_TRAIN_SAFE_SGD_LR"

sgd_by_lr={
    float(row["learning_rate"]):row
    for row in sgd_trials
}
selected_sgd_trial=(
    sgd_by_lr[selected_sgd_lr]
    if selected_sgd_lr is not None
    else None
)

selected_sgd_heldout_safe=(
    bool(
        selected_sgd_trial["heldout_result"]
        ["safe_bce_down_margin_up"]
    )
    if selected_sgd_trial is not None
    else False
)

selected_original_control_safe=False
if selected_sgd_trial is not None:
    control=selected_sgd_trial["train_root_results"][TRAIN_ROOTS[0]]
    selected_original_control_safe=(
        control["bce_delta"]<0.0
        and control["margin_delta"]>0.0
    )

# -------------------------------------------------------------------------
# E. Cause classification.
# -------------------------------------------------------------------------
if (
    raw_safe
    and not adam_safe
    and not adamw_safe
    and selected_sgd_lr is not None
    and selected_sgd_heldout_safe
    and selected_original_control_safe
):
    classification=(
        "ADAPTIVE_FIRST_STEP_NORMALIZATION_BREAKS_PARETO_DIRECTION_"
        "PLAIN_SGD_RESTORES_TRAIN_AND_INDEPENDENT_HELDOUT_IMPROVEMENT"
    )
    next_stage=(
        "120F30E_R9F_C3_R5_INSTALL_WEIGHTED_GEOMETRY_ONLY_SGD_GPU3_WARMUP_CANARY_RUNNER"
    )
elif (
    raw_safe
    and adam_safe
    and not adamw_safe
):
    classification=(
        "ADAM_DIRECTION_IS_PARETO_SAFE_BUT_ADAMW_WEIGHT_DECAY_BREAKS_DIRECTION"
    )
    next_stage=(
        "120F30E_R9F_C3_R4B_AUDIT_ADAM_NO_DECAY_STEP_SIZE"
    )
elif raw_safe and selected_sgd_lr is None:
    classification=(
        "RAW_GRADIENT_IS_FIRST_ORDER_PARETO_SAFE_BUT_NO_TESTED_FLOAT32_SGD_STEP_IS_SAFE"
    )
    next_stage=(
        "120F30E_R9F_C3_R4B_AUDIT_SGD_NUMERICAL_STEP_RESOLUTION"
    )
else:
    classification=(
        "OPTIMIZER_DIRECTION_DISCREPANCY_NOT_EXPLAINED_BY_ADAPTIVE_NORMALIZATION_ALONE"
    )
    next_stage=(
        "120F30E_R9F_C3_R4B_AUDIT_PARAMETER_BLOCK_CONFLICT_AND_PRECONDITIONING"
    )

report={
    "stage":"120F30E_R9F_C3_R4A",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_IN_MEMORY_OPTIMIZER_DIAGNOSTIC",
    "classification":classification,
    "authoritative_dataset_sha256":expected_dataset,
    "r3_report_sha256":expected_r3_sha,
    "r4_report_sha256":expected_r4_sha,
    "geometry_supervision":{
        "included_reasons":[PASS,GEOM],
        "excluded_reasons":[NO_TARGET,INSUFFICIENT],
        "unstratified_dataset_used":False,
    },
    "split":{
        "train_roots":list(TRAIN_ROOTS),
        "heldout_root":HELDOUT_ROOT,
        "heldout_used_for_optimizer_or_lr_selection":False,
    },
    "train_weights":WEIGHTS,
    "bootstrap":{
        "seed":BOOTSTRAP_SEED,
        "output_scale":BOOTSTRAP_SCALE,
        "status":bootstrap.get("status"),
    },
    "weighted_gradient":{
        "norm":safe_norm(G),
        "nonzero_element_count":
            int(torch.count_nonzero(G).item()),
        "total_element_count":int(G.numel()),
        "per_parameter":per_parameter_gradient,
    },
    "optimizer_direction_parameters":{
        "adam_epsilon":ADAM_EPS,
        "weight_decay":WEIGHT_DECAY,
    },
    "direction_metrics":direction_metrics,
    "adamw_formula_vs_actual_first_step_cosine":
        adamw_formula_cosine,
    "r4_empirical_adamw_train_safe_learning_rates":
        r4.get("train_safe_learning_rates"),
    "sgd_trials":sgd_trials,
    "train_safe_sgd_learning_rates":
        safe_sgd_lrs,
    "selected_train_only_sgd_learning_rate":
        selected_sgd_lr,
    "selected_sgd_learning_rate_rule":
        selected_rule,
    "selected_sgd_trial":
        selected_sgd_trial,
    "selected_sgd_heldout_safe":
        selected_sgd_heldout_safe,
    "selected_sgd_original_1c746_control_safe":
        selected_original_control_safe,
    "training_authority":{
        "gpu_sgd_warmup_allowed":
            bool(
                classification.startswith(
                    "ADAPTIVE_FIRST_STEP_NORMALIZATION_BREAKS_PARETO_DIRECTION"
                )
                and selected_sgd_lr is not None
                and selected_sgd_heldout_safe
                and selected_original_control_safe
            ),
        "gpu_sgd_warmup_learning_rate":
            selected_sgd_lr
            if (
                classification.startswith(
                    "ADAPTIVE_FIRST_STEP_NORMALIZATION_BREAKS_PARETO_DIRECTION"
                )
                and selected_sgd_lr is not None
                and selected_sgd_heldout_safe
                and selected_original_control_safe
            )
            else None,
        "adamw_warmup_allowed":False,
        "heldout_may_select_optimizer":False,
        "heldout_may_select_learning_rate":False,
        "promotion_allowed":False,
        "active_checkpoint_update_allowed":False,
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
    "in_memory_optimizer_steps_called":True,
    "optimizer_step_on_production_model":False,
    "production_training_job_started":False,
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
    "F30E_R9F_C3_R4A WEIGHTED GEOMETRY OPTIMIZER-DIRECTION AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"RAW_SGD_TRAIN_SAFE={raw_safe}",
    f"ADAM_FIRST_STEP_TRAIN_SAFE={adam_safe}",
    f"ADAMW_FIRST_STEP_TRAIN_SAFE={adamw_safe}",
    f"SGD_L2_TRAIN_SAFE={sgd_l2_safe}",
    f"ADAMW_FORMULA_ACTUAL_COSINE={adamw_formula_cosine}",
    f"TRAIN_SAFE_SGD_LRS={safe_sgd_lrs}",
    f"SELECTED_TRAIN_ONLY_SGD_LR={selected_sgd_lr}",
    f"SELECTED_SGD_HELDOUT_SAFE={selected_sgd_heldout_safe}",
    "",
    "DIRECTION METRICS",
    "-"*118,
    json.dumps(
        direction_metrics,
        sort_keys=True,
        indent=2,
    ),
    "",
    "SGD TRIALS",
    "-"*118,
    json.dumps(
        sgd_trials,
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
print("WEIGHTED_GRADIENT_NORM="+str(safe_norm(G)))
print("WEIGHTED_GRADIENT_NONZERO_ELEMENT_COUNT="+str(int(torch.count_nonzero(G).item())))
print("SGD_RAW_TRAIN_ALL_SAFE="+str(raw_safe).lower())
print("SGD_L2_1E4_TRAIN_ALL_SAFE="+str(sgd_l2_safe).lower())
print("ADAM_FIRST_STEP_TRAIN_ALL_SAFE="+str(adam_safe).lower())
print("ADAMW_FIRST_STEP_TRAIN_ALL_SAFE="+str(adamw_safe).lower())
print("ADAMW_FORMULA_VS_ACTUAL_FIRST_STEP_COSINE="+str(adamw_formula_cosine))
print("SGD_RAW_DIRECTION_METRICS="+json.dumps(direction_metrics["SGD_RAW"],sort_keys=True))
print("ADAM_FIRST_STEP_DIRECTION_METRICS="+json.dumps(direction_metrics["ADAM_FIRST_STEP"],sort_keys=True))
print("ADAMW_FIRST_STEP_DIRECTION_METRICS="+json.dumps(direction_metrics["ADAMW_FIRST_STEP"],sort_keys=True))
print("TESTED_SGD_LEARNING_RATES="+json.dumps(list(SGD_TEST_LRS)))
print("TRAIN_SAFE_SGD_LEARNING_RATES="+json.dumps(safe_sgd_lrs))
print("SELECTED_TRAIN_ONLY_SGD_LEARNING_RATE="+str(selected_sgd_lr))
print("SELECTED_SGD_LEARNING_RATE_RULE="+selected_rule)
print("HELDOUT_USED_FOR_OPTIMIZER_OR_LR_SELECTION=false")
print("SELECTED_SGD_HELDOUT_SAFE="+str(selected_sgd_heldout_safe).lower())
print("SELECTED_SGD_ORIGINAL_1C746_CONTROL_SAFE="+str(selected_original_control_safe).lower())
print("GPU_SGD_WARMUP_ALLOWED="+str(report["training_authority"]["gpu_sgd_warmup_allowed"]).lower())
print("GPU_SGD_WARMUP_LEARNING_RATE="+str(report["training_authority"]["gpu_sgd_warmup_learning_rate"]))
print("ADAMW_WARMUP_ALLOWED=false")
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
print("IN_MEMORY_OPTIMIZER_STEPS_CALLED=true")
print("OPTIMIZER_STEP_ON_PRODUCTION_MODEL=false")
print("PRODUCTION_TRAINING_JOB_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R4A_WEIGHTED_GEOMETRY_OPTIMIZER_DIRECTION_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R4A_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "AUTHORITATIVE_DATASET_SHA256=$(getf authoritative_dataset_sha256)"
echo "WEIGHTED_GRADIENT=$(getf weighted_gradient)"
echo "DIRECTION_METRICS=$(getf direction_metrics)"
echo "ADAMW_FORMULA_VS_ACTUAL_FIRST_STEP_COSINE=$(getf adamw_formula_vs_actual_first_step_cosine)"
echo "TRAIN_SAFE_SGD_LEARNING_RATES=$(getf train_safe_sgd_learning_rates)"
echo "SELECTED_TRAIN_ONLY_SGD_LEARNING_RATE=$(getf selected_train_only_sgd_learning_rate)"
echo "SELECTED_SGD_LEARNING_RATE_RULE=$(getf selected_sgd_learning_rate_rule)"
echo "SELECTED_SGD_HELDOUT_SAFE=$(getf selected_sgd_heldout_safe)"
echo "SELECTED_SGD_ORIGINAL_1C746_CONTROL_SAFE=$(getf selected_sgd_original_1c746_control_safe)"
echo "TRAINING_AUTHORITY=$(getf training_authority)"
echo 'HELDOUT_USED_FOR_OPTIMIZER_OR_LR_SELECTION=false'
echo 'ADAMW_WARMUP_ALLOWED=false'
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
echo 'IN_MEMORY_OPTIMIZER_STEPS_CALLED=true'
echo 'OPTIMIZER_STEP_ON_PRODUCTION_MODEL=false'
echo 'PRODUCTION_TRAINING_JOB_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
