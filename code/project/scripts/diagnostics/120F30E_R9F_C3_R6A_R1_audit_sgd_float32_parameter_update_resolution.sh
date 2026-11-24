#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R6A_R1
#
# READ-ONLY CPU audit for the R6 failure:
#
#   NOT_ALL_PACKING_ACTION_PARAMETERS_CHANGED:
#     packing_action_encoder.0.weight
#     packing_action_encoder.3.weight
#     packing_action_encoder.3.bias
#     packing_action_head.1.bias
#     packing_action_head.2.weight
#     packing_action_head.2.bias
#
# The failed validator required all 8 packing_action parameter tensors to be
# bitwise different after SGD. R4A had already shown that all 8 tensors receive
# gradients, but two of them have extremely small gradient norms:
#
#   packing_action_encoder.0.bias
#   packing_action_head.1.weight
#
# At lr=2e-4 their expected float32 updates may be below local ULP resolution.
#
# This stage proves/disproves that hypothesis without changing the runner.
#
# It reconstructs:
#   Gen3 -> exact CPU bootstrap -> weighted geometry-only loss -> one SGD step
#
# Then, per packing_action tensor, it reports:
#   - gradient norm / max abs gradient
#   - predicted update norm / max abs update
#   - parameter magnitude
#   - local float32 ULP scale
#   - elements whose predicted update exceeds 0.5 ULP / 1.0 ULP
#   - actual bitwise changed element count after the SGD step
#   - actual max abs parameter delta
#
# Classification:
#   FLOAT32_RESOLUTION_EXPLAINS_PARTIAL_PARAMETER_NONCHANGE
# only if:
#   - all 8 parameter tensors have nonzero gradients;
#   - exactly the R6 two missing tensors have zero changed elements;
#   - those tensors have no predicted update >= 0.5 local ULP;
#   - every tensor with at least one predicted update >= 1 local ULP changes.
#
# No src/** or scripts/run modification.
# No GPU, provider, MCTS, checkpoint write, registry/replay/ledger/Wave2/cache
# mutation, optimizer step on production model, or training job.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0.json"
R3_REPORT="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json"
R4A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json"
R6_LOG="$LOG_ROOT/120F30E_R9F_C3_R6_weighted_geometry_only_sgd_gpu3_warmup_canary.log"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_SOURCE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_SOURCE="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
BASE_RUNNER="$PROJECT/scripts/run/run_packing_action_feasibility_warmup_gpu3.py"
SGD_RUNNER="$PROJECT/scripts/run/run_weighted_geometry_sgd_warmup_gpu3.py"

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
EXPECTED_BASE_RUNNER_SHA="788b94e10f8725764c031cb0a77989da15551c8c0716146980156f2a520c89a2"
EXPECTED_SGD_RUNNER_SHA="c6423c46df23d4d86877855a199c35531916600e79a476d1caf478d1cfe28119"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R6A_R1_sgd_float32_parameter_update_resolution.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R6A_R1_sgd_float32_parameter_update_resolution.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R6A_R1_sgd_float32_parameter_update_resolution.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R6A_R1_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R3_REPORT" ] || fail 120 "R3_REPORT_MISSING"
[ -f "$R4A_REPORT" ] || fail 120 "R4A_REPORT_MISSING"
[ -f "$R6_LOG" ] || fail 120 "R6_LOG_MISSING"

R3_SHA="$(sha256sum "$R3_REPORT" | awk '{print $1}')"
R4A_SHA="$(sha256sum "$R4A_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" \
"$R3_REPORT" "$R3_SHA" "$R4A_REPORT" "$R4A_SHA" "$R6_LOG" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$FEAS_SOURCE" \
"$MASK_SOURCE" "$TRAINER" "$BASE_RUNNER" "$SGD_RUNNER" \
"$GEN3" "$REGISTRY" "$LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" \
"$EXPECTED_FEAS_SHA" "$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" \
"$EXPECTED_BASE_RUNNER_SHA" "$EXPECTED_SGD_RUNNER_SHA" \
"$EXPECTED_GEN3_SHA" "$EXPECTED_REGISTRY_SHA" "$EXPECTED_LEDGER_SHA" \
"$EXPECTED_WAVE2_SHA" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import math
import re
import sys
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r3_path=Path(sys.argv[3]).resolve()
expected_r3_sha=sys.argv[4]
r4a_path=Path(sys.argv[5]).resolve()
expected_r4a_sha=sys.argv[6]
r6_log_path=Path(sys.argv[7]).resolve()
runtime_path=Path(sys.argv[8]).resolve()
packing_roots_path=Path(sys.argv[9]).resolve()
packing_features_path=Path(sys.argv[10]).resolve()
model_path=Path(sys.argv[11]).resolve()
feas_path=Path(sys.argv[12]).resolve()
mask_path=Path(sys.argv[13]).resolve()
trainer_path=Path(sys.argv[14]).resolve()
base_runner_path=Path(sys.argv[15]).resolve()
sgd_runner_path=Path(sys.argv[16]).resolve()
gen3_path=Path(sys.argv[17]).resolve()
registry_path=Path(sys.argv[18]).resolve()
ledger_path=Path(sys.argv[19]).resolve()
wave2_path=Path(sys.argv[20]).resolve()

expected_dataset=sys.argv[21]
expected_roots=sys.argv[22]
expected_features=sys.argv[23]
expected_model=sys.argv[24]
expected_feas=sys.argv[25]
expected_mask=sys.argv[26]
expected_trainer=sys.argv[27]
expected_base_runner=sys.argv[28]
expected_sgd_runner=sys.argv[29]
expected_gen3=sys.argv[30]
expected_registry=sys.argv[31]
expected_ledger=sys.argv[32]
expected_wave2=sys.argv[33]
report_path=Path(sys.argv[34]).resolve()
details_path=Path(sys.argv[35]).resolve()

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

TRAIN_ROOTS=(
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
)
TRAIN_WEIGHTS={
    TRAIN_ROOTS[0]:0.46,
    TRAIN_ROOTS[1]:0.02,
    TRAIN_ROOTS[2]:0.52,
}
LR=2.0e-4
BOOTSTRAP_SEED=20260815
BOOTSTRAP_SCALE=1.0e-3

EXPECTED_R6_CHANGED={
    "packing_action_encoder.0.weight",
    "packing_action_encoder.3.weight",
    "packing_action_encoder.3.bias",
    "packing_action_head.1.bias",
    "packing_action_head.2.weight",
    "packing_action_head.2.bias",
}
EXPECTED_R6_UNCHANGED={
    "packing_action_encoder.0.bias",
    "packing_action_head.1.weight",
}

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

for label,path,expected in (
    ("DATASET",dataset_path,expected_dataset),
    ("R3_REPORT",r3_path,expected_r3_sha),
    ("R4A_REPORT",r4a_path,expected_r4a_sha),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("BASE_RUNNER",base_runner_path,expected_base_runner),
    ("SGD_RUNNER",sgd_runner_path,expected_sgd_runner),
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
r4a=json.loads(r4a_path.read_text(encoding="utf-8"))

if r3.get("status")!="PASS":
    raise SystemExit("R3_NOT_PASS")
if r4a.get("status")!="PASS":
    raise SystemExit("R4A_NOT_PASS")
if r4a.get("classification") != (
    "ADAPTIVE_FIRST_STEP_NORMALIZATION_BREAKS_PARETO_DIRECTION_"
    "PLAIN_SGD_RESTORES_TRAIN_AND_INDEPENDENT_HELDOUT_IMPROVEMENT"
):
    raise SystemExit("R4A_CLASSIFICATION_DIFFERS")
if float(r4a.get("selected_train_only_sgd_learning_rate"))!=LR:
    raise SystemExit("R4A_SELECTED_SGD_LR_DIFFERS")

r6_text=r6_log_path.read_text(encoding="utf-8",errors="replace")
signature="NOT_ALL_PACKING_ACTION_PARAMETERS_CHANGED:"
parsed_change_sets=[]
parse_sources=[]

# R6 writes the same failure twice:
#   1) a JSON error record where the embedded list quotes are escaped;
#   2) a raw RuntimeError traceback line.
#
# The original R6A regex matched the JSON-escaped representation and retained
# the backslashes in parameter names. R6A_R1 decodes structured JSON first and
# parses the list payload as JSON. It also accepts the raw traceback form.
for line_no,line in enumerate(r6_text.splitlines(),1):
    candidates=[]

    stripped=line.strip()
    if stripped.startswith("{") and signature in stripped:
        try:
            obj=json.loads(stripped)
        except Exception:
            obj=None
        if isinstance(obj,dict):
            err=obj.get("error")
            if isinstance(err,str) and signature in err:
                candidates.append(("json_error_field",err))

    if signature in line:
        candidates.append(("raw_line",line))

    for source_kind,candidate in candidates:
        tail=candidate.split(signature,1)[1].strip()
        start=tail.find("[")
        end=tail.rfind("]")
        if start<0 or end<start:
            continue
        payload=tail[start:end+1]
        try:
            values=json.loads(payload)
        except Exception:
            continue
        if (
            isinstance(values,list)
            and values
            and all(isinstance(x,str) for x in values)
        ):
            parsed_change_sets.append(set(values))
            parse_sources.append({
                "line_no":line_no,
                "source_kind":source_kind,
                "values":values,
            })

if not parsed_change_sets:
    raise SystemExit("R6_EXPECTED_FAILURE_SIGNATURE_NOT_FOUND_OR_UNPARSABLE")

# Every independently parsed representation must agree.
first=parsed_change_sets[0]
if any(values!=first for values in parsed_change_sets[1:]):
    raise SystemExit(
        "R6_FAILURE_REPRESENTATIONS_DISAGREE:"
        + json.dumps(parse_sources,sort_keys=True)
    )

r6_changed=first
if r6_changed != EXPECTED_R6_CHANGED:
    raise SystemExit(
        "R6_CHANGED_PARAMETER_SET_DIFFERS:"
        + json.dumps(sorted(r6_changed))
    )

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")
records={str(r["root_id"]):r for r in dataset["records"]}

geometry_labels={}
for root_id in TRAIN_ROOTS:
    labels=[
        x for x in records[root_id].get("labels",[])
        if str(x.get("reason")) in (PASS,GEOM)
    ]
    if not any(str(x.get("reason"))==PASS for x in labels):
        raise SystemExit(f"ROOT_MISSING_PASS:{root_id}")
    if not any(str(x.get("reason"))==GEOM for x in labels):
        raise SystemExit(f"ROOT_MISSING_GEOMETRY_REJECT:{root_id}")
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

def load_module(path:Path,name:str):
    spec=importlib.util.spec_from_file_location(name,path)
    if spec is None or spec.loader is None:
        raise SystemExit(f"MODULE_LOAD_FAILED:{path}")
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

trainer=load_module(trainer_path,"r9f_c3_r6a_trainer")
base_runner=load_module(base_runner_path,"r9f_c3_r6a_base_runner")

adapted={}
for root_id in TRAIN_ROOTS:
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
    raise SystemExit(f"PACKING_ACTION_PARAMETER_COUNT_DIFFERS:{len(named)}")

packing_names={name for name,_ in named}
if packing_names != EXPECTED_R6_CHANGED | EXPECTED_R6_UNCHANGED:
    raise SystemExit(
        "PACKING_PARAMETER_SET_DIFFERS:"
        + json.dumps(sorted(packing_names))
    )

def root_bce(root_id):
    batch=base_runner._make_batch(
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
    for label in geometry_labels[root_id]:
        pos=int(label["position"])
        aa=int(label["amino_acid_index"])
        reason=str(label["reason"])
        if not bool(effective[0,pos,aa].item()):
            raise SystemExit(
                f"GEOMETRY_LABEL_OUTSIDE_EFFECTIVE_MASK:{root_id}:{pos}:{aa}:{reason}"
            )
        logits.append(raw[0,pos,aa])
        targets.append(1.0 if reason==PASS else 0.0)
    logits_t=torch.stack(logits)
    targets_t=torch.tensor(targets,dtype=logits_t.dtype)
    return F.binary_cross_entropy_with_logits(
        logits_t,
        targets_t,
        reduction="mean",
    )

model.zero_grad(set_to_none=True)
loss=None
for root_id in TRAIN_ROOTS:
    term=TRAIN_WEIGHTS[root_id]*root_bce(root_id)
    loss=term if loss is None else loss+term
if loss is None:
    raise SystemExit("WEIGHTED_LOSS_EMPTY")
loss.backward()

before={
    name:p.detach().clone()
    for name,p in named
}

# Predict float32 update resolution BEFORE optimizer.step.
per_param={}
for name,p in named:
    if p.grad is None:
        raise SystemExit(f"GRADIENT_MISSING:{name}")

    param=p.detach().clone()
    grad=p.grad.detach().clone()
    update=(-LR*grad).to(dtype=param.dtype)

    # Local float32 spacing toward +/- infinity. The smaller of the two
    # neighboring spacings is a conservative estimate of representable ULP.
    pos_inf=torch.full_like(param,float("inf"))
    neg_inf=torch.full_like(param,float("-inf"))
    next_up=torch.nextafter(param,pos_inf)
    next_down=torch.nextafter(param,neg_inf)
    ulp_up=torch.abs(next_up-param)
    ulp_down=torch.abs(param-next_down)
    ulp=torch.minimum(ulp_up,ulp_down)

    abs_update=torch.abs(update)
    half_ulp_count=int(torch.count_nonzero(abs_update >= 0.5*ulp).item())
    one_ulp_count=int(torch.count_nonzero(abs_update >= ulp).item())

    per_param[name]={
        "numel":int(param.numel()),
        "dtype":str(param.dtype),
        "parameter_norm":float(torch.linalg.vector_norm(param.double()).item()),
        "parameter_max_abs":float(torch.max(torch.abs(param.double())).item()),
        "gradient_norm":float(torch.linalg.vector_norm(grad.double()).item()),
        "gradient_max_abs":float(torch.max(torch.abs(grad.double())).item()),
        "gradient_nonzero_count":int(torch.count_nonzero(grad).item()),
        "predicted_update_norm":float(torch.linalg.vector_norm(update.double()).item()),
        "predicted_update_max_abs":float(torch.max(abs_update.double()).item()),
        "ulp_min":float(torch.min(ulp.double()).item()),
        "ulp_median":float(torch.median(ulp.double()).item()),
        "ulp_max":float(torch.max(ulp.double()).item()),
        "predicted_update_ge_half_ulp_count":half_ulp_count,
        "predicted_update_ge_one_ulp_count":one_ulp_count,
    }

optimizer=torch.optim.SGD(
    [p for _,p in named],
    lr=LR,
    momentum=0.0,
    weight_decay=0.0,
)
optimizer.step()

actual_changed=set()
actual_unchanged=set()

for name,p in named:
    after=p.detach()
    delta=after-before[name]
    changed_count=int(torch.count_nonzero(delta).item())
    max_delta=float(torch.max(torch.abs(delta.double())).item())
    norm_delta=float(torch.linalg.vector_norm(delta.double()).item())

    per_param[name].update({
        "actual_changed_element_count":changed_count,
        "actual_unchanged_element_count":int(delta.numel()-changed_count),
        "actual_delta_norm":norm_delta,
        "actual_delta_max_abs":max_delta,
        "tensor_bitwise_changed":changed_count>0,
        "was_reported_changed_by_r6":name in r6_changed,
    })

    if changed_count>0:
        actual_changed.add(name)
    else:
        actual_unchanged.add(name)

all_nonzero_grad=all(
    row["gradient_nonzero_count"]>0
    for row in per_param.values()
)

r6_pattern_reproduced=(
    actual_changed==EXPECTED_R6_CHANGED
    and actual_unchanged==EXPECTED_R6_UNCHANGED
)

unchanged_below_half_ulp=all(
    per_param[name]["predicted_update_ge_half_ulp_count"]==0
    for name in EXPECTED_R6_UNCHANGED
)

all_one_ulp_predictors_changed=all(
    (
        row["predicted_update_ge_one_ulp_count"]==0
        or row["actual_changed_element_count"]>0
    )
    for row in per_param.values()
)

if (
    all_nonzero_grad
    and r6_pattern_reproduced
    and unchanged_below_half_ulp
    and all_one_ulp_predictors_changed
):
    classification=(
        "FLOAT32_RESOLUTION_EXPLAINS_PARTIAL_PARAMETER_NONCHANGE_"
        "R6_ALL_EIGHT_CHANGED_VALIDATOR_IS_TOO_STRICT"
    )
    next_stage=(
        "120F30E_R9F_C3_R6B_REPAIR_SGD_RUNNER_NUMERICAL_CHANGE_VALIDATOR"
    )
else:
    classification=(
        "PARTIAL_PARAMETER_NONCHANGE_NOT_FULLY_EXPLAINED_BY_FLOAT32_RESOLUTION"
    )
    next_stage=(
        "120F30E_R9F_C3_R6B_AUDIT_PACKING_PARAMETER_PATH_AND_GRADIENT_CONNECTIVITY"
    )

report={
    "stage":"120F30E_R9F_C3_R6A_R1",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_NUMERICAL_RESOLUTION",
    "classification":classification,
    "authoritative_dataset_sha256":expected_dataset,
    "sgd_runner_sha256":expected_sgd_runner,
    "learning_rate":LR,
    "bootstrap":{
        "seed":BOOTSTRAP_SEED,
        "output_scale":BOOTSTRAP_SCALE,
        "status":bootstrap.get("status"),
    },
    "weighted_train_loss":float(loss.detach().item()),
    "r6_failure_parse_sources":
        parse_sources,
    "r6_reported_changed_parameter_names":
        sorted(r6_changed),
    "r6_inferred_unchanged_parameter_names":
        sorted(packing_names-r6_changed),
    "actual_changed_parameter_names":
        sorted(actual_changed),
    "actual_unchanged_parameter_names":
        sorted(actual_unchanged),
    "all_eight_have_nonzero_gradient":
        all_nonzero_grad,
    "r6_change_pattern_reproduced":
        r6_pattern_reproduced,
    "unchanged_tensors_have_no_update_ge_half_ulp":
        unchanged_below_half_ulp,
    "every_tensor_with_update_ge_one_ulp_changes":
        all_one_ulp_predictors_changed,
    "per_parameter":per_param,
    "validator_authority":{
        "require_all_eight_tensors_bitwise_changed":
            False if classification.startswith("FLOAT32_RESOLUTION_EXPLAINS") else None,
        "require_all_eight_tensors_have_nonzero_gradient":
            True,
        "require_nonpacking_parameters_unchanged":
            True,
        "require_numerically_resolvable_packing_updates_change":
            True,
        "minimum_useful_changed_parameter_count":
            None,
        "repair_allowed":
            classification.startswith("FLOAT32_RESOLUTION_EXPLAINS"),
    },
    "source_modified":False,
    "runner_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "optimizer_step_on_production_model":False,
    "production_training_job_started":False,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R6A_R1 SGD FLOAT32 PARAMETER-UPDATE RESOLUTION AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"R6_PATTERN_REPRODUCED={r6_pattern_reproduced}",
    f"ALL_EIGHT_HAVE_NONZERO_GRADIENT={all_nonzero_grad}",
    f"UNCHANGED_BELOW_HALF_ULP={unchanged_below_half_ulp}",
    f"ALL_ONE_ULP_PREDICTORS_CHANGED={all_one_ulp_predictors_changed}",
    "",
    "PER PARAMETER",
    "-"*118,
    json.dumps(per_param,sort_keys=True,indent=2),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("LEARNING_RATE="+str(LR))
print("R6_FAILURE_PARSE_SOURCES="+json.dumps(parse_sources,sort_keys=True))
print("R6_REPORTED_CHANGED_PARAMETERS="+json.dumps(sorted(r6_changed)))
print("R6_INFERRED_UNCHANGED_PARAMETERS="+json.dumps(sorted(packing_names-r6_changed)))
print("ACTUAL_CHANGED_PARAMETERS="+json.dumps(sorted(actual_changed)))
print("ACTUAL_UNCHANGED_PARAMETERS="+json.dumps(sorted(actual_unchanged)))
print("ALL_EIGHT_HAVE_NONZERO_GRADIENT="+str(all_nonzero_grad).lower())
print("R6_CHANGE_PATTERN_REPRODUCED="+str(r6_pattern_reproduced).lower())
print("UNCHANGED_TENSORS_HAVE_NO_UPDATE_GE_HALF_ULP="+str(unchanged_below_half_ulp).lower())
print("EVERY_TENSOR_WITH_UPDATE_GE_ONE_ULP_CHANGES="+str(all_one_ulp_predictors_changed).lower())
print("PER_PARAMETER="+json.dumps(per_param,sort_keys=True))
print("R6_ALL_EIGHT_BITWISE_CHANGED_VALIDATOR_ALLOWED=false")
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("MCTS_USED=false")
print("OPTIMIZER_STEP_ON_PRODUCTION_MODEL=false")
print("PRODUCTION_TRAINING_JOB_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R6A_R1_SGD_FLOAT32_UPDATE_RESOLUTION_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R6A_R1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "LEARNING_RATE=$(getf learning_rate)"
echo "R6_FAILURE_PARSE_SOURCES=$(getf r6_failure_parse_sources)"
echo "R6_REPORTED_CHANGED_PARAMETERS=$(getf r6_reported_changed_parameter_names)"
echo "R6_INFERRED_UNCHANGED_PARAMETERS=$(getf r6_inferred_unchanged_parameter_names)"
echo "ACTUAL_CHANGED_PARAMETERS=$(getf actual_changed_parameter_names)"
echo "ACTUAL_UNCHANGED_PARAMETERS=$(getf actual_unchanged_parameter_names)"
echo "ALL_EIGHT_HAVE_NONZERO_GRADIENT=$(getf all_eight_have_nonzero_gradient)"
echo "R6_CHANGE_PATTERN_REPRODUCED=$(getf r6_change_pattern_reproduced)"
echo "UNCHANGED_TENSORS_HAVE_NO_UPDATE_GE_HALF_ULP=$(getf unchanged_tensors_have_no_update_ge_half_ulp)"
echo "EVERY_TENSOR_WITH_UPDATE_GE_ONE_ULP_CHANGES=$(getf every_tensor_with_update_ge_one_ulp_changes)"
echo "PER_PARAMETER=$(getf per_parameter)"
echo "VALIDATOR_AUTHORITY=$(getf validator_authority)"
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'OPTIMIZER_STEP_ON_PRODUCTION_MODEL=false'
echo 'PRODUCTION_TRAINING_JOB_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
