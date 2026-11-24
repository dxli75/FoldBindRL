#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R1
#
# READ-ONLY CPU audit after C3 rejected the warmup candidate because the
# original 2:Q feasible / 6:R rejected control root moved in the wrong
# direction even though 2/3 roots improved.
#
# Purpose:
#   Determine whether the exact three-root supervision set admits a common
#   first-order update direction that can simultaneously:
#     - decrease BCE on all three roots, and
#     - increase feasible-minus-rejected raw_packing_policy_delta margin
#       on all three roots.
#
# Method:
#   - reconstruct exact Gen3 + exact C2/C2C CPU bootstrap;
#   - compute each root's BCE gradient and raw-margin gradient over ONLY
#     packing_action_* parameters;
#   - search convex combinations of the three per-root BCE gradients on a
#     deterministic 0.01 simplex grid;
#   - score every combination against all three root BCE and margin criteria;
#   - independently audit the C2C candidate gradients at its trained state.
#
# No optimizer.step(), no parameter write, no GPU, no provider, no MCTS,
# no checkpoint/source/replay/cache/registry mutation.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

RUNNER="$PROJECT/scripts/run/run_packing_action_feasibility_warmup_gpu3.py"
DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520.json"
GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/15ea3d120d365d91fc03a714a4767ae6f030ce33bb7365a69c9aa7a86e61baa0.pt"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
C3_REPORT="$LOG_ROOT/120F30E_R9F_C3_independent_warmup_candidate_controls_and_branch_effect.json"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"

EXPECTED_RUNNER_SHA="788b94e10f8725764c031cb0a77989da15551c8c0716146980156f2a520c89a2"
EXPECTED_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_CANDIDATE_SHA="15ea3d120d365d91fc03a714a4767ae6f030ce33bb7365a69c9aa7a86e61baa0"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R1_three_root_pareto_gradient_feasibility.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R1_three_root_pareto_gradient_feasibility.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R1_three_root_pareto_gradient_feasibility.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R1_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$C3_REPORT" ] || fail 120 "C3_REPORT_MISSING"
C3_SHA="$(sha256sum "$C3_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$RUNNER" "$DATASET" "$GEN3" "$CANDIDATE" "$PACKING_ROOTS" "$PACKING_FEATURES" \
"$RUNTIME" "$TRAINER" "$C3_REPORT" "$REGISTRY" \
"$EXPECTED_RUNNER_SHA" "$EXPECTED_DATASET_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_CANDIDATE_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_TRAINER_SHA" \
"$EXPECTED_REGISTRY_SHA" "$C3_SHA" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import importlib.util
import json
import math
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

runner_path=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
gen3_path=Path(sys.argv[3]).resolve()
candidate_path=Path(sys.argv[4]).resolve()
packing_roots_path=Path(sys.argv[5]).resolve()
packing_features_path=Path(sys.argv[6]).resolve()
runtime_path=Path(sys.argv[7]).resolve()
trainer_path=Path(sys.argv[8]).resolve()
c3_path=Path(sys.argv[9]).resolve()
registry_path=Path(sys.argv[10]).resolve()

expected_runner=sys.argv[11]
expected_dataset=sys.argv[12]
expected_gen3=sys.argv[13]
expected_candidate=sys.argv[14]
expected_roots=sys.argv[15]
expected_features=sys.argv[16]
expected_trainer=sys.argv[17]
expected_registry=sys.argv[18]
expected_c3=sys.argv[19]

report_path=Path(sys.argv[20]).resolve()
details_path=Path(sys.argv[21]).resolve()

def sha(path:Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

for label,path,expected in (
    ("RUNNER",runner_path,expected_runner),
    ("DATASET",dataset_path,expected_dataset),
    ("GEN3",gen3_path,expected_gen3),
    ("CANDIDATE",candidate_path,expected_candidate),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("TRAINER",trainer_path,expected_trainer),
    ("REGISTRY",registry_path,expected_registry),
    ("C3_REPORT",c3_path,expected_c3),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

c3=json.loads(c3_path.read_text(encoding="utf-8"))
if c3.get("status")!="NOT_READY":
    raise SystemExit("C3_STATUS_DIFFERS")
if c3.get("production_trainer_integration_allowed") is not False:
    raise SystemExit("C3_INTEGRATION_AUTHORITY_DIFFERS")

spec=importlib.util.spec_from_file_location("r9f_c3_r1_runner",runner_path)
runner=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(runner)

dataset,supervision,adapted,batch_rows=runner._build_samples(
    dataset_path=dataset_path,
    runtime_path=runtime_path,
    packing_roots_path=packing_roots_path,
    packing_features_path=packing_features_path,
    trainer_path=trainer_path,
)

ROOTS=tuple(runner.TRAIN_ROOTS)+tuple(runner.VALID_ROOTS)
if len(ROOTS)!=3 or len(set(ROOTS))!=3:
    raise SystemExit("EXACT_THREE_ROOTS_REQUIRED")

def build_model(state):
    model=runner.PackingAwarePolicyValueNetwork()
    model.load_state_dict(state,strict=True)
    runner._set_dedicated_freeze_boundary(model)
    model.eval()
    return model

parent_payload=torch.load(gen3_path,map_location="cpu",weights_only=False)
candidate_payload=torch.load(candidate_path,map_location="cpu",weights_only=False)

bootstrap_model=build_model(parent_payload["model_state_dict"])
if not runner.packing_action_branch_has_zero_weight_serial_path(bootstrap_model):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")
bootstrap_result=runner.bootstrap_zero_packing_action_branch_(
    bootstrap_model,
    seed=20260815,
    output_scale=1.0e-3,
)
if bootstrap_result.get("status")!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("BOOTSTRAP_STATUS_DIFFERS")
runner._set_dedicated_freeze_boundary(bootstrap_model)

candidate_model=build_model(candidate_payload["model_state_dict"])

def named_trainable(model):
    return [
        (name,param)
        for name,param in model.named_parameters()
        if param.requires_grad
    ]

bootstrap_named=named_trainable(bootstrap_model)
candidate_named=named_trainable(candidate_model)
if [x[0] for x in bootstrap_named] != [x[0] for x in candidate_named]:
    raise SystemExit("TRAINABLE_SCHEMA_DIFFERS")
if len(bootstrap_named)!=8:
    raise SystemExit("PACKING_ACTION_PARAMETER_COUNT_DIFFERS")

def output_for(model,root_id):
    batch=runner._make_batch((root_id,),adapted,torch.device("cpu"))
    return model(batch)

def root_bce_and_margin(model,root_id):
    output=output_for(model,root_id)
    logits=output["raw_packing_policy_delta"]
    mask=output["effective_action_mask"]
    current=output["packing_features_current"]
    if not bool(current[0].item()):
        raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")

    selected=[]
    targets=[]
    pos=[]
    neg=[]
    for label in supervision[root_id]["labels"]:
        p=int(label["position"])
        a=int(label["amino_acid_index"])
        if not bool(mask[0,p,a].item()):
            raise SystemExit(f"LABEL_OUTSIDE_EFFECTIVE_MASK:{root_id}:{p}:{a}")
        value=logits[0,p,a]
        selected.append(value)
        target=1.0 if label["feasible"] else 0.0
        targets.append(target)
        (pos if target==1.0 else neg).append(value)
    if not pos or not neg:
        raise SystemExit(f"ROOT_LACKS_BOTH_CLASSES:{root_id}")
    targets_t=torch.tensor(targets,dtype=selected[0].dtype)
    bce=F.binary_cross_entropy_with_logits(
        torch.stack(selected),targets_t,reduction="mean"
    )
    margin=torch.stack(pos).mean()-torch.stack(neg).mean()
    return bce,margin

def vector_grad(model,scalar):
    params=[p for _,p in named_trainable(model)]
    grads=torch.autograd.grad(
        scalar,
        params,
        retain_graph=False,
        create_graph=False,
        allow_unused=False,
    )
    return torch.cat([g.detach().reshape(-1).double() for g in grads])

def root_gradients(model):
    result={}
    for root_id in ROOTS:
        model.zero_grad(set_to_none=True)
        bce,margin=root_bce_and_margin(model,root_id)
        g_bce=vector_grad(model,bce)

        # Re-forward because autograd graph was consumed above.
        model.zero_grad(set_to_none=True)
        _,margin2=root_bce_and_margin(model,root_id)
        g_margin=vector_grad(model,margin2)

        result[root_id]={
            "bce":float(bce.detach().item()),
            "margin":float(margin.detach().item()),
            "g_bce":g_bce,
            "g_margin":g_margin,
            "g_bce_norm":float(torch.linalg.vector_norm(g_bce).item()),
            "g_margin_norm":float(torch.linalg.vector_norm(g_margin).item()),
        }
    return result

bootstrap=root_gradients(bootstrap_model)
candidate=root_gradients(candidate_model)

def cos(a,b):
    na=float(torch.linalg.vector_norm(a).item())
    nb=float(torch.linalg.vector_norm(b).item())
    if na==0.0 or nb==0.0:
        return None
    return float(torch.dot(a,b).item()/(na*nb))

def pairwise(rows,key):
    out={}
    for i,a in enumerate(ROOTS):
        for b in ROOTS[i+1:]:
            va=rows[a][key]
            vb=rows[b][key]
            out[f"{a}__vs__{b}"]={
                "dot":float(torch.dot(va,vb).item()),
                "cosine":cos(va,vb),
            }
    return out

# Search convex combinations d=sum_i w_i*g_bce_i. Parameter update is -d.
# For every root i:
#   BCE change ~ - dot(g_bce_i, d), so want dot(g_bce_i,d) > 0.
#   Margin change ~ - dot(g_margin_i, d), so want dot(g_margin_i,d) < 0.
#
# Normalize each directional score by the relevant gradient norm and d norm so
# roots with larger raw gradient scale do not trivially dominate the score.

def scan_simplex(rows):
    best_all=None
    best_bce=None
    feasible_all=[]
    feasible_bce=[]
    for i in range(101):
        for j in range(101-i):
            k=100-i-j
            weights=(i/100.0,j/100.0,k/100.0)
            d=sum(
                weights[idx]*rows[root]["g_bce"]
                for idx,root in enumerate(ROOTS)
            )
            dnorm=float(torch.linalg.vector_norm(d).item())
            if dnorm==0.0:
                continue

            bce_scores={}
            margin_scores={}
            for root in ROOTS:
                gb=rows[root]["g_bce"]
                gm=rows[root]["g_margin"]
                gbn=float(torch.linalg.vector_norm(gb).item())
                gmn=float(torch.linalg.vector_norm(gm).item())
                bce_scores[root]=(
                    float(torch.dot(gb,d).item())/(gbn*dnorm)
                    if gbn>0 else 0.0
                )
                # Positive score means margin increases under update -d.
                margin_scores[root]=(
                    -float(torch.dot(gm,d).item())/(gmn*dnorm)
                    if gmn>0 else 0.0
                )

            min_bce=min(bce_scores.values())
            min_margin=min(margin_scores.values())
            min_all=min(min_bce,min_margin)
            item={
                "weights":{
                    ROOTS[0]:weights[0],
                    ROOTS[1]:weights[1],
                    ROOTS[2]:weights[2],
                },
                "minimum_normalized_bce_descent_score":min_bce,
                "minimum_normalized_margin_increase_score":min_margin,
                "minimum_joint_score":min_all,
                "per_root_bce_descent_scores":bce_scores,
                "per_root_margin_increase_scores":margin_scores,
            }

            if best_bce is None or min_bce>best_bce["minimum_normalized_bce_descent_score"]:
                best_bce=item
            if best_all is None or min_all>best_all["minimum_joint_score"]:
                best_all=item
            if min_bce>0.0:
                feasible_bce.append(item)
            if min_bce>0.0 and min_margin>0.0:
                feasible_all.append(item)

    return {
        "best_joint":best_all,
        "best_bce_only":best_bce,
        "bce_common_descent_exists":bool(feasible_bce),
        "bce_and_margin_common_direction_exists":bool(feasible_all),
        "bce_feasible_weight_count":len(feasible_bce),
        "joint_feasible_weight_count":len(feasible_all),
        "best_joint_feasible":
            max(feasible_all,key=lambda x:x["minimum_joint_score"])
            if feasible_all else None,
    }

bootstrap_scan=scan_simplex(bootstrap)
candidate_scan=scan_simplex(candidate)

def serializable_grad_summary(rows):
    return {
        root:{
            "bce":rows[root]["bce"],
            "margin":rows[root]["margin"],
            "bce_gradient_norm":rows[root]["g_bce_norm"],
            "margin_gradient_norm":rows[root]["g_margin_norm"],
        }
        for root in ROOTS
    }

if bootstrap_scan["bce_and_margin_common_direction_exists"]:
    classification=(
        "THREE_ROOT_SUPERVISION_ADMITS_COMMON_BCE_DESCENT_AND_MARGIN_INCREASE_DIRECTION_"
        "CURRENT_SPLIT_WEIGHTING_NOT_PARETO_SAFE"
    )
elif bootstrap_scan["bce_common_descent_exists"]:
    classification=(
        "THREE_ROOT_SUPERVISION_ADMITS_COMMON_BCE_DESCENT_BUT_NOT_COMMON_MARGIN_DIRECTION_"
        "OBJECTIVE_OR_FEATURE_REPAIR_REQUIRED"
    )
else:
    classification=(
        "THREE_ROOT_SUPERVISION_HAS_NO_COMMON_BCE_DESCENT_DIRECTION_"
        "MORE_REAL_PROVIDER_ROOTS_OR_REPRESENTATION_REPAIR_REQUIRED"
    )

report={
    "stage":"120F30E_R9F_C3_R1",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_GRADIENT_SIMPLEX_AUDIT",
    "classification":classification,
    "root_order":list(ROOTS),
    "bootstrap_result":bootstrap_result,
    "bootstrap_root_gradient_summary":serializable_grad_summary(bootstrap),
    "candidate_root_gradient_summary":serializable_grad_summary(candidate),
    "bootstrap_pairwise_bce_gradient_alignment":pairwise(bootstrap,"g_bce"),
    "bootstrap_pairwise_margin_gradient_alignment":pairwise(bootstrap,"g_margin"),
    "candidate_pairwise_bce_gradient_alignment":pairwise(candidate,"g_bce"),
    "candidate_pairwise_margin_gradient_alignment":pairwise(candidate,"g_margin"),
    "bootstrap_simplex_scan":bootstrap_scan,
    "candidate_simplex_scan":candidate_scan,
    "control_root":ROOTS[0],
    "c3_control_raw_margin_improvement":
        c3.get("control_raw_margin_improvement"),
    "c3_roots_with_raw_margin_improvement":
        c3.get("roots_with_raw_margin_improvement"),
    "production_trainer_integration_allowed":False,
    "promotion_allowed":False,
    "active_checkpoint_update_allowed":False,
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "optimizer_step_called":False,
    "training_started":False,
    "next_stage":(
        "120F30E_R9F_C3_R2_EXPAND_INDEPENDENT_REAL_PROVIDER_CORPUS_BEFORE_WEIGHTED_WARMUP"
        if bootstrap_scan["bce_and_margin_common_direction_exists"]
        else
        "120F30E_R9F_C3_R2_EXPAND_REAL_PROVIDER_CORPUS_AND_REASSESS_REPRESENTATION"
    ),
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R1 THREE-ROOT PARETO GRADIENT FEASIBILITY AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "BOOTSTRAP ROOT GRADIENT SUMMARY",
    "-"*118,
    json.dumps(report["bootstrap_root_gradient_summary"],sort_keys=True,indent=2),
    "",
    "BOOTSTRAP PAIRWISE BCE ALIGNMENT",
    "-"*118,
    json.dumps(report["bootstrap_pairwise_bce_gradient_alignment"],sort_keys=True,indent=2),
    "",
    "BOOTSTRAP SIMPLEX SCAN",
    "-"*118,
    json.dumps(bootstrap_scan,sort_keys=True,indent=2),
    "",
    "CANDIDATE SIMPLEX SCAN",
    "-"*118,
    json.dumps(candidate_scan,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("BOOTSTRAP_BCE_COMMON_DESCENT_EXISTS="+str(bootstrap_scan["bce_common_descent_exists"]).lower())
print("BOOTSTRAP_BCE_AND_MARGIN_COMMON_DIRECTION_EXISTS="+str(bootstrap_scan["bce_and_margin_common_direction_exists"]).lower())
print("BOOTSTRAP_BCE_FEASIBLE_WEIGHT_COUNT="+str(bootstrap_scan["bce_feasible_weight_count"]))
print("BOOTSTRAP_JOINT_FEASIBLE_WEIGHT_COUNT="+str(bootstrap_scan["joint_feasible_weight_count"]))
print("BOOTSTRAP_BEST_JOINT="+json.dumps(bootstrap_scan["best_joint"],sort_keys=True))
print("BOOTSTRAP_BEST_JOINT_FEASIBLE="+json.dumps(bootstrap_scan["best_joint_feasible"],sort_keys=True))
print("CANDIDATE_BCE_COMMON_DESCENT_EXISTS="+str(candidate_scan["bce_common_descent_exists"]).lower())
print("CANDIDATE_BCE_AND_MARGIN_COMMON_DIRECTION_EXISTS="+str(candidate_scan["bce_and_margin_common_direction_exists"]).lower())
print("CANDIDATE_BEST_JOINT="+json.dumps(candidate_scan["best_joint"],sort_keys=True))
print("PRODUCTION_TRAINER_INTEGRATION_ALLOWED=false")
print("PROMOTION_ALLOWED=false")
print("ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("OPTIMIZER_STEP_CALLED=false")
print("TRAINING_STARTED=false")
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R1_THREE_ROOT_PARETO_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "BOOTSTRAP_BCE_COMMON_DESCENT_EXISTS=$(getf bootstrap_simplex_scan)"
echo "CANDIDATE_SIMPLEX_SCAN=$(getf candidate_simplex_scan)"
echo 'PRODUCTION_TRAINER_INTEGRATION_ALLOWED=false'
echo 'PROMOTION_ALLOWED=false'
echo 'ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
