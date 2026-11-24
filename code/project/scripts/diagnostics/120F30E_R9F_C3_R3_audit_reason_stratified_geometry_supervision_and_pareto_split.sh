#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R3
#
# READ-ONLY CPU audit after R2I reached four independent geometry-contrast roots.
#
# Goal:
#   Build a REASON-STRATIFIED geometry-supervision VIEW from the authoritative
#   real-provider dataset, without modifying that dataset:
#
#     INCLUDED for packing-geometry BCE:
#       PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING
#       REJECT_PROPOSED_ROTAMER_GEOMETRY
#
#     PRESERVED AS REAL EVIDENCE BUT EXCLUDED from geometry BCE:
#       REJECT_NO_TARGET_INTERACTION_OPPORTUNITY
#       REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS
#       any other pre/post-geometry reasons unless explicitly audited later
#
# Independent split:
#   TRAIN geometry-contrast roots:
#       1c746...
#       205e78...
#       23087...
#
#   HELDOUT geometry-contrast root:
#       613a736...
#
# Rationale:
#   613a736 is newly acquired in R2I and has not participated in the previous
#   C2/C3 warmup candidate or the C3_R1 weight search. It is therefore reserved
#   as an independent heldout control for the next candidate.
#
# Weight selection is TRAIN-ONLY:
#   - exact Gen3 checkpoint;
#   - exact CPU bootstrap;
#   - packing_action_* parameters only;
#   - grid-search convex weights over the three TRAIN roots;
#   - optimize the minimum normalized first-order score across:
#       * BCE decrease on every TRAIN root;
#       * feasible-vs-geometry-reject margin increase on every TRAIN root.
#
# After weights are frozen from TRAIN roots only, evaluate their first-order
# direction on HELDOUT. HELDOUT is never used to select weights.
#
# No optimizer.step(), no GPU, no provider call, no MCTS, no training, no cache
# write, and no source/checkpoint/registry/replay/ledger/Wave2 modification.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0.json"
R2I_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2I_context_active_exact_opportunity_real_provider_acquisition.json"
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

REPORT="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R3_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ -f "$R2I_REPORT" ] || fail 120 "C3_R2I_REPORT_MISSING"

R2I_SHA="$(sha256sum "$R2I_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2I_REPORT" "$R2I_SHA" "$RUNTIME" \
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

import hashlib
import importlib.util
import json
import math
import sys
from collections import Counter
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2i_path=Path(sys.argv[3]).resolve()
expected_r2i_sha=sys.argv[4]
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

EXPECTED_CONTRAST_ROOTS=set(TRAIN_ROOTS+(HELDOUT_ROOT,))

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

for label,path,expected in (
    ("DATASET",dataset_path,expected_dataset),
    ("R2I_REPORT",r2i_path,expected_r2i_sha),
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

r2i=json.loads(r2i_path.read_text(encoding="utf-8"))
if r2i.get("status")!="PASS":
    raise SystemExit("R2I_NOT_PASS")
if r2i.get("target_reached") is not True:
    raise SystemExit("R2I_TARGET_NOT_REACHED")
if r2i.get("output_dataset_sha256")!=expected_dataset:
    raise SystemExit("R2I_OUTPUT_DATASET_SHA_DIFFERS")

r2i_contrast=set(r2i.get("final_geometry_contrast_roots",[]))
if r2i_contrast!=EXPECTED_CONTRAST_ROOTS:
    raise SystemExit(
        "R2I_CONTRAST_ROOT_SET_DIFFERS:"
        + json.dumps(sorted(r2i_contrast))
    )

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")

records={str(r["root_id"]):r for r in dataset["records"]}

# -------------------------------------------------------------------------
# A. Reason-stratified supervision VIEW. No dataset write.
# -------------------------------------------------------------------------
reason_counts=Counter()
geometry_view={}
excluded_view={}

for root_id,record in records.items():
    included=[]
    excluded=[]
    for label in record.get("labels",[]):
        reason=str(label.get("reason"))
        reason_counts[reason]+=1
        if reason in (PASS,GEOM):
            included.append(label)
        else:
            excluded.append(label)
    geometry_view[root_id]=included
    excluded_view[root_id]=excluded

contrast_roots=[]
root_geometry_summary={}

for root_id in records:
    included=geometry_view[root_id]
    pass_labels=[
        x for x in included
        if x.get("feasible") is True
        and str(x.get("reason"))==PASS
    ]
    geom_labels=[
        x for x in included
        if x.get("feasible") is False
        and str(x.get("reason"))==GEOM
    ]
    if pass_labels and geom_labels:
        contrast_roots.append(root_id)

    excluded_reasons=Counter(
        str(x.get("reason"))
        for x in excluded_view[root_id]
    )
    root_geometry_summary[root_id]={
        "geometry_included_label_count":len(included),
        "pass_label_count":len(pass_labels),
        "geometry_reject_label_count":len(geom_labels),
        "excluded_label_count":len(excluded_view[root_id]),
        "excluded_reason_counts":dict(sorted(excluded_reasons.items())),
        "is_geometry_contrast_root":
            bool(pass_labels and geom_labels),
    }

if set(contrast_roots)!=EXPECTED_CONTRAST_ROOTS:
    raise SystemExit(
        "DATASET_GEOMETRY_CONTRAST_ROOT_SET_DIFFERS:"
        + json.dumps(sorted(contrast_roots))
    )

for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    summary=root_geometry_summary[root_id]
    if summary["pass_label_count"]<1:
        raise SystemExit(f"ROOT_MISSING_GEOMETRY_POSITIVE:{root_id}")
    if summary["geometry_reject_label_count"]<1:
        raise SystemExit(f"ROOT_MISSING_GEOMETRY_NEGATIVE:{root_id}")

# The 25 NO_TARGET and 2 INSUFFICIENT labels remain real evidence, but must not
# enter the geometry BCE view.
if reason_counts.get(NO_TARGET,0)!=25:
    raise SystemExit("NO_TARGET_COUNT_DIFFERS")
if reason_counts.get(INSUFFICIENT,0)!=2:
    raise SystemExit("INSUFFICIENT_COUNT_DIFFERS")
if reason_counts.get(GEOM,0)!=4:
    raise SystemExit("GEOMETRY_REJECT_COUNT_DIFFERS")
if reason_counts.get(PASS,0)!=12:
    raise SystemExit("PASS_COUNT_DIFFERS")

# -------------------------------------------------------------------------
# B. Reconstruct exact fresh-root model samples.
# -------------------------------------------------------------------------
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

trainer_spec=importlib.util.spec_from_file_location("r9f_c3_r3_trainer",trainer_path)
trainer=importlib.util.module_from_spec(trainer_spec)
assert trainer_spec.loader is not None
trainer_spec.loader.exec_module(trainer)

runner_spec=importlib.util.spec_from_file_location("r9f_c3_r3_runner",runner_path)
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

# -------------------------------------------------------------------------
# C. Exact Gen3 + CPU bootstrap. Only packing_action_* gradients are enabled.
# -------------------------------------------------------------------------
payload=torch.load(gen3_path,map_location="cpu",weights_only=False)
model=PackingAwarePolicyValueNetwork()
model.load_state_dict(payload["model_state_dict"],strict=True)

if not packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

bootstrap=bootstrap_zero_packing_action_branch_(
    model,
    seed=20260815,
    output_scale=1.0e-3,
)
if bootstrap.get("status")!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("BOOTSTRAP_STATUS_DIFFERS")

for p in model.parameters():
    p.requires_grad_(False)

named_params=[]
for name,p in model.named_parameters():
    if "packing_action" in name.lower():
        p.requires_grad_(True)
        named_params.append((name,p))

if len(named_params)!=8:
    raise SystemExit(
        f"PACKING_ACTION_PARAMETER_COUNT_DIFFERS:{len(named_params)}"
    )

params=[p for _,p in named_params]

def root_output(root_id):
    batch=runner._make_batch(
        (root_id,),
        adapted,
        torch.device("cpu"),
    )
    out=model(batch)
    required=("raw_packing_policy_delta","effective_action_mask","packing_features_current")
    for key in required:
        if key not in out:
            raise SystemExit(f"MODEL_OUTPUT_MISSING:{key}")
    if not bool(out["packing_features_current"][0].item()):
        raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")
    return out

def root_objectives(root_id):
    labels=geometry_view[root_id]
    out=root_output(root_id)
    raw=out["raw_packing_policy_delta"]
    effective=out["effective_action_mask"]

    pos_logits=[]
    neg_logits=[]
    all_logits=[]
    targets=[]

    for label in labels:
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
            targets.append(1.0)
            pos_logits.append(logit)
        elif reason==GEOM:
            targets.append(0.0)
            neg_logits.append(logit)
        else:
            raise RuntimeError(reason)

    if not pos_logits or not neg_logits:
        raise SystemExit(f"ROOT_NOT_GEOMETRY_CONTRAST:{root_id}")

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

    return bce,margin,{
        "included_label_count":len(labels),
        "positive_count":len(pos_logits),
        "geometry_negative_count":len(neg_logits),
        "bce":float(bce.detach().item()),
        "margin":float(margin.detach().item()),
    }

def grad_vector(scalar):
    grads=torch.autograd.grad(
        scalar,
        params,
        retain_graph=True,
        create_graph=False,
        allow_unused=False,
    )
    return torch.cat(
        [g.detach().reshape(-1).double() for g in grads]
    )

root_metrics={}
bce_grad={}
margin_grad={}

# One forward/objective graph per root; compute both gradients while retaining
# the graph for the second derivative request only.
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    model.zero_grad(set_to_none=True)
    bce,margin,metrics=root_objectives(root_id)
    g_bce=torch.autograd.grad(
        bce,
        params,
        retain_graph=True,
        create_graph=False,
        allow_unused=False,
    )
    g_margin=torch.autograd.grad(
        margin,
        params,
        retain_graph=False,
        create_graph=False,
        allow_unused=False,
    )

    bce_vec=torch.cat(
        [g.detach().reshape(-1).double() for g in g_bce]
    )
    margin_vec=torch.cat(
        [g.detach().reshape(-1).double() for g in g_margin]
    )

    bce_grad[root_id]=bce_vec
    margin_grad[root_id]=margin_vec

    metrics.update({
        "bce_gradient_norm":
            float(torch.linalg.vector_norm(bce_vec).item()),
        "margin_gradient_norm":
            float(torch.linalg.vector_norm(margin_vec).item()),
    })
    root_metrics[root_id]=metrics

def safe_norm(v):
    return float(torch.linalg.vector_norm(v).item())

def cosine(a,b):
    na=safe_norm(a)
    nb=safe_norm(b)
    if na==0.0 or nb==0.0:
        return None
    return float(torch.dot(a,b).item()/(na*nb))

pairwise_bce_cosine={}
pairwise_margin_cosine={}
all_roots=TRAIN_ROOTS+(HELDOUT_ROOT,)

for i,a in enumerate(all_roots):
    for b in all_roots[i+1:]:
        key=f"{a}__{b}"
        pairwise_bce_cosine[key]=cosine(
            bce_grad[a],
            bce_grad[b],
        )
        pairwise_margin_cosine[key]=cosine(
            margin_grad[a],
            margin_grad[b],
        )

# -------------------------------------------------------------------------
# D. TRAIN-ONLY convex weight search.
#
# Update direction d = -G, where G=sum_i w_i * grad(BCE_i).
#
# For each TRAIN root r:
#   BCE decrease first order:
#       grad(BCE_r) dot d < 0
#       => grad(BCE_r) dot G > 0
#
#   Margin increase first order:
#       grad(margin_r) dot d > 0
#       => -grad(margin_r) dot G > 0
#
# Normalize by vector norms to make root scores comparable.
# -------------------------------------------------------------------------
GRID_STEP=0.01
steps=int(round(1.0/GRID_STEP))

train_norm_bce={
    r:safe_norm(bce_grad[r])
    for r in TRAIN_ROOTS
}
train_norm_margin={
    r:safe_norm(margin_grad[r])
    for r in TRAIN_ROOTS
}

feasible_bce=[]
feasible_joint=[]
best_joint=None

for ia in range(steps+1):
    for ib in range(steps+1-ia):
        ic=steps-ia-ib
        weights=(
            ia/steps,
            ib/steps,
            ic/steps,
        )

        if abs(sum(weights)-1.0)>1e-12:
            raise RuntimeError("WEIGHT_GRID_SUM_DIFFERS")

        G=sum(
            weights[idx]*bce_grad[root_id]
            for idx,root_id in enumerate(TRAIN_ROOTS)
        )
        G_norm=safe_norm(G)
        if G_norm==0.0:
            continue

        bce_scores={}
        margin_scores={}

        for root_id in TRAIN_ROOTS:
            bce_denom=train_norm_bce[root_id]*G_norm
            margin_denom=train_norm_margin[root_id]*G_norm

            bce_score=(
                float(torch.dot(bce_grad[root_id],G).item())
                / bce_denom
                if bce_denom>0 else -float("inf")
            )
            margin_score=(
                -float(torch.dot(margin_grad[root_id],G).item())
                / margin_denom
                if margin_denom>0 else -float("inf")
            )

            bce_scores[root_id]=bce_score
            margin_scores[root_id]=margin_score

        min_bce=min(bce_scores.values())
        min_margin=min(margin_scores.values())

        if min_bce>0.0:
            feasible_bce.append({
                "weights":weights,
                "minimum_bce_descent_score":min_bce,
            })

        if min_bce>0.0 and min_margin>0.0:
            row={
                "weights":weights,
                "minimum_bce_descent_score":min_bce,
                "minimum_margin_increase_score":min_margin,
                "minimum_joint_score":
                    min(min_bce,min_margin),
                "bce_scores":bce_scores,
                "margin_scores":margin_scores,
                "gradient_norm":G_norm,
            }
            feasible_joint.append(row)

            if (
                best_joint is None
                or row["minimum_joint_score"]
                    > best_joint["minimum_joint_score"]+1e-15
                or (
                    abs(
                        row["minimum_joint_score"]
                        - best_joint["minimum_joint_score"]
                    )<=1e-15
                    and row["minimum_bce_descent_score"]
                        > best_joint["minimum_bce_descent_score"]+1e-15
                )
            ):
                best_joint=row

train_common_bce_exists=bool(feasible_bce)
train_common_joint_exists=bool(feasible_joint)

heldout_evaluation=None
heldout_aligned=False

if best_joint is not None:
    weights=best_joint["weights"]
    G=sum(
        weights[idx]*bce_grad[root_id]
        for idx,root_id in enumerate(TRAIN_ROOTS)
    )
    G_norm=safe_norm(G)

    h_bce=bce_grad[HELDOUT_ROOT]
    h_margin=margin_grad[HELDOUT_ROOT]
    h_bce_norm=safe_norm(h_bce)
    h_margin_norm=safe_norm(h_margin)

    heldout_bce_score=(
        float(torch.dot(h_bce,G).item())
        /(h_bce_norm*G_norm)
        if h_bce_norm>0 and G_norm>0
        else None
    )
    heldout_margin_score=(
        -float(torch.dot(h_margin,G).item())
        /(h_margin_norm*G_norm)
        if h_margin_norm>0 and G_norm>0
        else None
    )

    heldout_evaluation={
        "root_id":HELDOUT_ROOT,
        "weight_selection_used_heldout":False,
        "normalized_bce_descent_score":
            heldout_bce_score,
        "normalized_margin_increase_score":
            heldout_margin_score,
        "predicted_bce_direction":
            "DECREASE"
            if heldout_bce_score is not None and heldout_bce_score>0
            else "INCREASE_OR_FLAT",
        "predicted_margin_direction":
            "INCREASE"
            if heldout_margin_score is not None and heldout_margin_score>0
            else "DECREASE_OR_FLAT",
    }

    heldout_aligned=(
        heldout_bce_score is not None
        and heldout_margin_score is not None
        and heldout_bce_score>0.0
        and heldout_margin_score>0.0
    )

if train_common_joint_exists and heldout_aligned:
    classification=(
        "REASON_STRATIFIED_GEOMETRY_SUPERVISION_HAS_TRAIN_ONLY_PARETO_DIRECTION_"
        "WITH_INDEPENDENT_HELDOUT_ALIGNMENT"
    )
    next_stage=(
        "120F30E_R9F_C3_R4_AUDIT_WEIGHTED_GEOMETRY_ONLY_ADAMW_STEP_SIZE_WITH_HELDOUT_FROZEN"
    )
elif train_common_joint_exists:
    classification=(
        "TRAIN_ONLY_GEOMETRY_PARETO_DIRECTION_EXISTS_"
        "BUT_INDEPENDENT_HELDOUT_CONFLICT_REMAINS"
    )
    next_stage=(
        "120F30E_R9F_C3_R3A_AUDIT_GEOMETRY_ROOT_FEATURE_AND_LABEL_CONFLICT"
    )
else:
    classification=(
        "THREE_ROOT_GEOMETRY_TRAIN_SET_HAS_NO_COMMON_BCE_AND_MARGIN_DIRECTION"
    )
    next_stage=(
        "120F30E_R9F_C3_R3A_AUDIT_GEOMETRY_SUPERVISION_PARAMETERIZATION"
    )

best_weights=None
if best_joint is not None:
    best_weights={
        root_id:float(best_joint["weights"][idx])
        for idx,root_id in enumerate(TRAIN_ROOTS)
    }

report={
    "stage":"120F30E_R9F_C3_R3",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_FIRST_ORDER",
    "classification":classification,
    "authoritative_dataset_sha256":expected_dataset,
    "reason_stratification":{
        "geometry_bce_included_reasons":[PASS,GEOM],
        "geometry_bce_excluded_reasons":[
            NO_TARGET,
            INSUFFICIENT,
        ],
        "excluded_labels_remain_real_evidence":True,
        "historical_dataset_modified":False,
        "dataset_reason_counts":
            dict(sorted(reason_counts.items())),
    },
    "root_geometry_summary":root_geometry_summary,
    "geometry_contrast_roots":
        sorted(contrast_roots),
    "split":{
        "train_roots":list(TRAIN_ROOTS),
        "heldout_root":HELDOUT_ROOT,
        "heldout_used_for_weight_selection":False,
        "heldout_independence_rationale":
            "R2I-new geometry-contrast root; excluded from previous C2/C3 warmup and C3_R1 weight search",
    },
    "bootstrap":{
        "seed":20260815,
        "output_scale":1.0e-3,
        "status":bootstrap.get("status"),
    },
    "trainable_parameter_names":
        [name for name,_ in named_params],
    "trainable_parameter_count":
        len(named_params),
    "root_metrics":root_metrics,
    "pairwise_bce_gradient_cosine":
        pairwise_bce_cosine,
    "pairwise_margin_gradient_cosine":
        pairwise_margin_cosine,
    "weight_search":{
        "grid_step":GRID_STEP,
        "candidate_weight_count":
            (steps+1)*(steps+2)//2,
        "train_common_bce_descent_exists":
            train_common_bce_exists,
        "train_common_bce_and_margin_direction_exists":
            train_common_joint_exists,
        "bce_feasible_weight_count":
            len(feasible_bce),
        "joint_feasible_weight_count":
            len(feasible_joint),
        "best_train_only_weights":
            best_weights,
        "best_train_only_result":
            best_joint,
    },
    "heldout_evaluation":
        heldout_evaluation,
    "heldout_aligned_with_train_selected_direction":
        heldout_aligned,
    "training_authority":{
        "use_unstratified_43_label_dataset_for_geometry_warmup":
            False,
        "use_no_target_as_geometry_negative":
            False,
        "use_insufficient_as_geometry_negative":
            False,
        "weights_may_be_selected_from_heldout":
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
    "optimizer_step_called":False,
    "policy_value_inference_used":False,
    "mcts_used":False,
    "training_started":False,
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
    "F30E_R9F_C3_R3 REASON-STRATIFIED GEOMETRY SUPERVISION + PARETO SPLIT AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "REASON STRATIFICATION",
    "-"*118,
    json.dumps(
        report["reason_stratification"],
        sort_keys=True,
        indent=2,
    ),
    "",
    "SPLIT",
    "-"*118,
    json.dumps(
        report["split"],
        sort_keys=True,
        indent=2,
    ),
    "",
    "ROOT METRICS",
    "-"*118,
    json.dumps(
        root_metrics,
        sort_keys=True,
        indent=2,
    ),
    "",
    "WEIGHT SEARCH",
    "-"*118,
    json.dumps(
        report["weight_search"],
        sort_keys=True,
        indent=2,
    ),
    "",
    "HELDOUT EVALUATION",
    "-"*118,
    json.dumps(
        heldout_evaluation,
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
print("GEOMETRY_INCLUDED_REASONS="+json.dumps([PASS,GEOM]))
print("GEOMETRY_EXCLUDED_REASONS="+json.dumps([NO_TARGET,INSUFFICIENT]))
print("TRAIN_ROOTS="+json.dumps(list(TRAIN_ROOTS)))
print("HELDOUT_ROOT="+HELDOUT_ROOT)
print("HELDOUT_USED_FOR_WEIGHT_SELECTION=false")
print("TRAIN_COMMON_BCE_DESCENT_EXISTS="+str(train_common_bce_exists).lower())
print("TRAIN_COMMON_BCE_AND_MARGIN_DIRECTION_EXISTS="+str(train_common_joint_exists).lower())
print("BCE_FEASIBLE_WEIGHT_COUNT="+str(len(feasible_bce)))
print("JOINT_FEASIBLE_WEIGHT_COUNT="+str(len(feasible_joint)))
print("BEST_TRAIN_ONLY_WEIGHTS="+json.dumps(best_weights,sort_keys=True))
if best_joint is not None:
    print("BEST_MINIMUM_BCE_DESCENT_SCORE="+str(best_joint["minimum_bce_descent_score"]))
    print("BEST_MINIMUM_MARGIN_INCREASE_SCORE="+str(best_joint["minimum_margin_increase_score"]))
    print("BEST_MINIMUM_JOINT_SCORE="+str(best_joint["minimum_joint_score"]))
else:
    print("BEST_MINIMUM_BCE_DESCENT_SCORE=None")
    print("BEST_MINIMUM_MARGIN_INCREASE_SCORE=None")
    print("BEST_MINIMUM_JOINT_SCORE=None")
print("HELDOUT_EVALUATION="+json.dumps(heldout_evaluation,sort_keys=True))
print("HELDOUT_ALIGNED_WITH_TRAIN_SELECTED_DIRECTION="+str(heldout_aligned).lower())
print("UNSTRATIFIED_43_LABEL_GEOMETRY_WARMUP_ALLOWED=false")
print("NO_TARGET_AS_GEOMETRY_NEGATIVE_ALLOWED=false")
print("INSUFFICIENT_AS_GEOMETRY_NEGATIVE_ALLOWED=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("OPTIMIZER_STEP_CALLED=false")
print("POLICY_VALUE_INFERENCE_USED=false")
print("MCTS_USED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R3_REASON_STRATIFIED_GEOMETRY_PARETO_SPLIT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R3_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "AUTHORITATIVE_DATASET_SHA256=$(getf authoritative_dataset_sha256)"
echo "REASON_STRATIFICATION=$(getf reason_stratification)"
echo "ROOT_GEOMETRY_SUMMARY=$(getf root_geometry_summary)"
echo "TRAIN_ROOTS=$(getf split)"
echo "ROOT_METRICS=$(getf root_metrics)"
echo "PAIRWISE_BCE_GRADIENT_COSINE=$(getf pairwise_bce_gradient_cosine)"
echo "PAIRWISE_MARGIN_GRADIENT_COSINE=$(getf pairwise_margin_gradient_cosine)"
echo "WEIGHT_SEARCH=$(getf weight_search)"
echo "HELDOUT_EVALUATION=$(getf heldout_evaluation)"
echo "HELDOUT_ALIGNED_WITH_TRAIN_SELECTED_DIRECTION=$(getf heldout_aligned_with_train_selected_direction)"
echo 'UNSTRATIFIED_43_LABEL_GEOMETRY_WARMUP_ALLOWED=false'
echo 'NO_TARGET_AS_GEOMETRY_NEGATIVE_ALLOWED=false'
echo 'INSUFFICIENT_AS_GEOMETRY_NEGATIVE_ALLOWED=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
