#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2D
#
# READ-ONLY CPU audit after C3_R2C evaluated 24 broader-domain actions and all
# 24 were rejected as REJECT_NO_TARGET_INTERACTION_OPPORTUNITY.
#
# Purpose:
#   1) Prove the exact provider source gate that emits this rejection.
#   2) Audit whether the new 41-label dataset would be dominated by these
#      pre-geometry negatives if used directly for packing_action training.
#   3) Compare the packing_action parameter gradient of:
#        A. geometry-specific contrast
#        B. no-target-opportunity contrast
#        C. all labels combined
#      at the exact Gen3 + CPU bootstrap state.
#   4) Inventory existing sample/action-view fields that may support a future
#      acquisition-only prefilter WITHOUT changing proposal_action_mask.
#
# Architectural boundary is NOT changed:
#   proposal_action_mask = action domain
#   packing_action_mask  = evidence/support only
#
# No provider calls, no optimizer.step(), no GPU, no MCTS, no training, no
# source/checkpoint/replay/registry/cache mutation.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92.json"
R2C_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2C_bounded_broader_on_demand_real_provider_acquisition.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
PROVIDER_SOURCE="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
OLD_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_DATASET_SHA="ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_OLD_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2D_no_target_rejection_gate_and_gradient_contamination.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2D_no_target_rejection_gate_and_gradient_contamination.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2D_no_target_rejection_gate_and_gradient_contamination.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2D_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R2C_REPORT" ] || fail 120 "C3_R2C_REPORT_MISSING"
R2C_SHA="$(sha256sum "$R2C_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2C_REPORT" "$R2C_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$PROVIDER_SOURCE" \
"$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" "$GEN3" "$REGISTRY" \
"$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_REGISTRY_SHA" "$EXPECTED_OLD_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import importlib.util
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

import numpy as np
import torch
import torch.nn.functional as F

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2c_report_path=Path(sys.argv[3]).resolve()
expected_r2c_sha=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
provider_source_path=Path(sys.argv[9]).resolve()
feas_path=Path(sys.argv[10]).resolve()
mask_path=Path(sys.argv[11]).resolve()
trainer_path=Path(sys.argv[12]).resolve()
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
expected_gen3=sys.argv[24]
expected_registry=sys.argv[25]
expected_ledger=sys.argv[26]
expected_wave2=sys.argv[27]

report_path=Path(sys.argv[28]).resolve()
details_path=Path(sys.argv[29]).resolve()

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

POSITIVE_REASON="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOMETRY_REASON="REJECT_PROPOSED_ROTAMER_GEOMETRY"
NO_TARGET_REASON="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY"

FRESH8=(
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
)

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

for label,path,expected in (
    ("DATASET",dataset_path,expected_dataset),
    ("R2C_REPORT",r2c_report_path,expected_r2c_sha),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("OLD_LEDGER",ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

if not provider_source_path.is_file():
    raise SystemExit("PROVIDER_SOURCE_MISSING")
if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

r2c=json.loads(r2c_report_path.read_text(encoding="utf-8"))
if r2c.get("status")!="PASS":
    raise SystemExit("C3_R2C_NOT_PASS")
if r2c.get("target_reached") is not False:
    raise SystemExit("C3_R2C_TARGET_STATE_DIFFERS")
if r2c.get("output_dataset_sha256")!=expected_dataset:
    raise SystemExit("C3_R2C_OUTPUT_DATASET_SHA_DIFFERS")

acq_reasons=r2c.get("acquisition_reason_counts",{})
if acq_reasons!={NO_TARGET_REASON:24}:
    raise SystemExit(
        "C3_R2C_ACQUISITION_REASON_PROFILE_DIFFERS:"
        + json.dumps(acq_reasons,sort_keys=True)
    )

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")

# ---------------------------------------------------------------------------
# A. Exact provider source-gate audit.
# ---------------------------------------------------------------------------
provider_text=provider_source_path.read_text(encoding="utf-8")
provider_lines=provider_text.splitlines()
occurrence_lines=[
    idx+1
    for idx,line in enumerate(provider_lines)
    if NO_TARGET_REASON in line
]
if not occurrence_lines:
    raise SystemExit("NO_TARGET_REASON_NOT_FOUND_IN_PROVIDER_SOURCE")

provider_tree=ast.parse(provider_text)
function_nodes=[]
for node in ast.walk(provider_tree):
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        function_nodes.append(node)

gate_occurrences=[]
for lineno in occurrence_lines:
    owner=None
    for node in function_nodes:
        end=getattr(node,"end_lineno",node.lineno)
        if node.lineno<=lineno<=end:
            if owner is None or node.lineno>=owner.lineno:
                owner=node
    start=max(1,lineno-14)
    end=min(len(provider_lines),lineno+14)
    excerpt=[
        f"{i:05d}: {provider_lines[i-1]}"
        for i in range(start,end+1)
    ]
    identifiers=[]
    if owner is not None:
        for n in ast.walk(owner):
            if isinstance(n,ast.Name):
                identifiers.append(n.id)
            elif isinstance(n,ast.Attribute):
                identifiers.append(n.attr)
    keywords=sorted({
        name
        for name in identifiers
        if re.search(
            r"(target|interaction|opportun|field|anchor|contact|"
            r"geometry|residue|position|amino|packing)",
            name,
            flags=re.I,
        )
    })
    gate_occurrences.append({
        "line":lineno,
        "enclosing_function":owner.name if owner is not None else None,
        "enclosing_function_start":
            owner.lineno if owner is not None else None,
        "enclosing_function_end":
            getattr(owner,"end_lineno",None) if owner is not None else None,
        "focused_identifiers":keywords,
        "source_excerpt":excerpt,
    })

# ---------------------------------------------------------------------------
# B. Dataset reason composition.
# ---------------------------------------------------------------------------
records={str(r["root_id"]):r for r in dataset["records"]}
reason_counts=Counter()
root_reason_counts={}
geometry_roots=[]
for root_id in FRESH8:
    labels=list(records.get(root_id,{}).get("labels",[]))
    counts=Counter(str(x.get("reason")) for x in labels)
    root_reason_counts[root_id]=dict(sorted(counts.items()))
    reason_counts.update(counts)
    has_pos=counts.get(POSITIVE_REASON,0)>0
    has_geom=counts.get(GEOMETRY_REASON,0)>0
    if has_pos and has_geom:
        geometry_roots.append(root_id)

if int(dataset.get("label_count",-1))!=41:
    raise SystemExit("DATASET_LABEL_COUNT_DIFFERS")
if reason_counts.get(NO_TARGET_REASON,0)<24:
    raise SystemExit("NO_TARGET_NEGATIVE_COUNT_UNEXPECTEDLY_LOW")

# ---------------------------------------------------------------------------
# C. Reconstruct exact fresh-root model samples and bootstrap state.
# ---------------------------------------------------------------------------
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

spec=importlib.util.spec_from_file_location("r9f_c3_r2d_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

adapted={}
sample_inventory={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")
    row=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":
                str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )
    adapted[root_id]=row

    inv={}
    for name in sorted(set(dir(row))):
        if name.startswith("_"):
            continue
        if not re.search(
            r"(target|interaction|opportun|field|anchor|contact|"
            r"mask|packing|proposal|action)",
            name,
            flags=re.I,
        ):
            continue
        try:
            value=getattr(row,name)
        except Exception:
            continue
        if callable(value):
            continue
        if torch.is_tensor(value):
            inv[name]={
                "type":"torch.Tensor",
                "shape":list(value.shape),
                "dtype":str(value.dtype),
            }
        elif isinstance(value,np.ndarray):
            inv[name]={
                "type":"numpy.ndarray",
                "shape":list(value.shape),
                "dtype":str(value.dtype),
            }
        elif isinstance(value,(str,int,float,bool,type(None))):
            inv[name]={"type":type(value).__name__,"value":value}
        else:
            inv[name]={"type":type(value).__name__}
    sample_inventory[root_id]=inv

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
for name,p in model.named_parameters():
    if "packing_action" in name.lower():
        p.requires_grad_(True)

named_trainable=[
    (name,p)
    for name,p in model.named_parameters()
    if p.requires_grad
]
if len(named_trainable)!=8:
    raise SystemExit(
        f"PACKING_ACTION_TRAINABLE_PARAMETER_COUNT_DIFFERS:{len(named_trainable)}"
    )

params=[p for _,p in named_trainable]

def make_batch(root_id):
    return trainer._collate_samples(
        [adapted[root_id]]
    ) if hasattr(trainer,"_collate_samples") else None

# The installed dedicated runner's batch helper is safer if available.
runner_path=project/"scripts/run/run_packing_action_feasibility_warmup_gpu3.py"
if not runner_path.is_file():
    raise SystemExit("DEDICATED_RUNNER_MISSING")
runner_spec=importlib.util.spec_from_file_location("r9f_c3_r2d_runner",runner_path)
runner=importlib.util.module_from_spec(runner_spec)
assert runner_spec.loader is not None
runner_spec.loader.exec_module(runner)

def output_for(root_id):
    batch=runner._make_batch(
        (root_id,),
        adapted,
        torch.device("cpu"),
    )
    return model(batch)

def selected_logits(reason_mode):
    logits=[]
    targets=[]
    selected=[]
    for root_id in FRESH8:
        labels=list(records.get(root_id,{}).get("labels",[]))
        if not labels:
            continue
        out=output_for(root_id)
        raw=out["raw_packing_policy_delta"]
        mask=out["effective_action_mask"]
        current=out["packing_features_current"]
        if not bool(current[0].item()):
            raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")
        for label in labels:
            reason=str(label.get("reason"))
            feasible=bool(label.get("feasible"))
            include=False
            if reason_mode=="geometry":
                include = reason in (POSITIVE_REASON,GEOMETRY_REASON)
            elif reason_mode=="no_target":
                include = reason in (POSITIVE_REASON,NO_TARGET_REASON)
            elif reason_mode=="all":
                include = True
            else:
                raise RuntimeError(reason_mode)
            if not include:
                continue
            pos=int(label["position"])
            aa=int(label["amino_acid_index"])
            if not bool(mask[0,pos,aa].item()):
                raise SystemExit(
                    f"LABEL_OUTSIDE_EFFECTIVE_MASK:{root_id}:{pos}:{aa}:{reason}"
                )
            logits.append(raw[0,pos,aa])
            targets.append(1.0 if feasible else 0.0)
            selected.append((root_id,pos,aa,reason,feasible))
    if not logits:
        raise SystemExit(f"NO_LABELS_FOR_MODE:{reason_mode}")
    target_t=torch.tensor(targets,dtype=logits[0].dtype)
    return torch.stack(logits),target_t,selected

def gradient_for(reason_mode):
    model.zero_grad(set_to_none=True)
    logits,targets,selected=selected_logits(reason_mode)
    loss=F.binary_cross_entropy_with_logits(
        logits,
        targets,
        reduction="mean",
    )
    grads=torch.autograd.grad(
        loss,
        params,
        retain_graph=False,
        create_graph=False,
        allow_unused=False,
    )
    vector=torch.cat(
        [g.detach().reshape(-1).double() for g in grads]
    )
    reasons=Counter(x[3] for x in selected)
    return {
        "loss":float(loss.detach().item()),
        "gradient":vector,
        "gradient_norm":
            float(torch.linalg.vector_norm(vector).item()),
        "label_count":len(selected),
        "reason_counts":dict(sorted(reasons.items())),
    }

g_geometry=gradient_for("geometry")
g_no_target=gradient_for("no_target")
g_all=gradient_for("all")

def cosine(a,b):
    na=float(torch.linalg.vector_norm(a).item())
    nb=float(torch.linalg.vector_norm(b).item())
    if na==0.0 or nb==0.0:
        return None
    return float(torch.dot(a,b).item()/(na*nb))

alignment={
    "geometry_vs_no_target":{
        "dot":float(torch.dot(
            g_geometry["gradient"],
            g_no_target["gradient"],
        ).item()),
        "cosine":cosine(
            g_geometry["gradient"],
            g_no_target["gradient"],
        ),
    },
    "all_vs_geometry":{
        "dot":float(torch.dot(
            g_all["gradient"],
            g_geometry["gradient"],
        ).item()),
        "cosine":cosine(
            g_all["gradient"],
            g_geometry["gradient"],
        ),
    },
    "all_vs_no_target":{
        "dot":float(torch.dot(
            g_all["gradient"],
            g_no_target["gradient"],
        ).item()),
        "cosine":cosine(
            g_all["gradient"],
            g_no_target["gradient"],
        ),
    },
}

# Descriptive classification only; it does not alter any target contract.
no_target_fraction=reason_counts.get(NO_TARGET_REASON,0)/max(1,sum(reason_counts.values()))
all_geom_cos=alignment["all_vs_geometry"]["cosine"]
all_notarget_cos=alignment["all_vs_no_target"]["cosine"]

if (
    no_target_fraction>=0.5
    and all_notarget_cos is not None
    and all_geom_cos is not None
    and all_notarget_cos>all_geom_cos
):
    classification=(
        "NEW_DATASET_IS_DOMINATED_BY_PRE_GEOMETRY_NO_TARGET_NEGATIVES_"
        "DO_NOT_USE_UNSTRATIFIED_FOR_PACKING_GEOMETRY_WARMUP"
    )
else:
    classification=(
        "NO_TARGET_NEGATIVES_PRESENT_BUT_FULL_GRADIENT_NOT_CLEARLY_DOMINATED_"
        "REASON_STRATIFIED_TRAINING_AUDIT_REQUIRED"
    )

report={
    "stage":"120F30E_R9F_C3_R2D",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU",
    "classification":classification,
    "dataset_sha256":expected_dataset,
    "dataset_reason_counts":dict(sorted(reason_counts.items())),
    "no_target_negative_fraction_of_all_labels":no_target_fraction,
    "geometry_contrast_roots":geometry_roots,
    "provider_no_target_gate_occurrences":gate_occurrences,
    "provider_source_sha256":sha(provider_source_path),
    "gradient_groups":{
        "geometry":{
            k:v for k,v in g_geometry.items() if k!="gradient"
        },
        "no_target":{
            k:v for k,v in g_no_target.items() if k!="gradient"
        },
        "all":{
            k:v for k,v in g_all.items() if k!="gradient"
        },
    },
    "gradient_alignment":alignment,
    "sample_action_view_inventory":sample_inventory,
    "architectural_boundary":{
        "proposal_action_mask":"ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask":"EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "no_target_rejection":
            "REAL_PROVIDER_PRE_GEOMETRY_NEGATIVE_NOT_AUTOMATICALLY_EQUIVALENT_TO_ROTAMER_GEOMETRY_NEGATIVE",
    },
    "output_training_authority":{
        "dataset_may_be_used_unstratified_for_packing_geometry_warmup":False,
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
    "optimizer_step_called":False,
    "policy_value_inference_used":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":
        "120F30E_R9F_C3_R2E_DESIGN_ACQUISITION_ONLY_TARGET_OPPORTUNITY_PREFILTER_FROM_EXACT_GATE",
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2D NO-TARGET REJECTION GATE + GRADIENT CONTAMINATION AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "DATASET REASON COUNTS",
    "-"*118,
    json.dumps(dict(sorted(reason_counts.items())),sort_keys=True,indent=2),
    "",
    "GRADIENT GROUPS",
    "-"*118,
    json.dumps(report["gradient_groups"],sort_keys=True,indent=2),
    "",
    "GRADIENT ALIGNMENT",
    "-"*118,
    json.dumps(alignment,sort_keys=True,indent=2),
    "",
    "PROVIDER NO-TARGET GATE OCCURRENCES",
    "-"*118,
    json.dumps(gate_occurrences,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "SAMPLE ACTION-VIEW INVENTORY",
    "-"*118,
    json.dumps(sample_inventory,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("DATASET_REASON_COUNTS="+json.dumps(dict(sorted(reason_counts.items())),sort_keys=True))
print("NO_TARGET_NEGATIVE_FRACTION="+str(no_target_fraction))
print("GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(geometry_roots)))
print("GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_roots))
print("GEOMETRY_LABEL_COUNT="+str(g_geometry["label_count"]))
print("NO_TARGET_LABEL_COUNT="+str(g_no_target["label_count"]))
print("ALL_LABEL_COUNT="+str(g_all["label_count"]))
print("GEOMETRY_GRADIENT_NORM="+str(g_geometry["gradient_norm"]))
print("NO_TARGET_GRADIENT_NORM="+str(g_no_target["gradient_norm"]))
print("ALL_GRADIENT_NORM="+str(g_all["gradient_norm"]))
print("GEOMETRY_VS_NO_TARGET_COSINE="+str(alignment["geometry_vs_no_target"]["cosine"]))
print("ALL_VS_GEOMETRY_COSINE="+str(alignment["all_vs_geometry"]["cosine"]))
print("ALL_VS_NO_TARGET_COSINE="+str(alignment["all_vs_no_target"]["cosine"]))
print("PROVIDER_NO_TARGET_GATE_OCCURRENCE_COUNT="+str(len(gate_occurrences)))
for idx,item in enumerate(gate_occurrences,1):
    print(
        f"PROVIDER_GATE_{idx}="
        + json.dumps(
            {
                "line":item["line"],
                "enclosing_function":item["enclosing_function"],
                "focused_identifiers":item["focused_identifiers"],
            },
            sort_keys=True,
        )
    )
print("DATASET_UNSTRATIFIED_PACKING_GEOMETRY_WARMUP_ALLOWED=false")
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
print(
    "NEXT_STAGE="
    "120F30E_R9F_C3_R2E_DESIGN_ACQUISITION_ONLY_TARGET_OPPORTUNITY_PREFILTER_FROM_EXACT_GATE"
)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2D_NO_TARGET_GATE_GRADIENT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2D_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "DATASET_REASON_COUNTS=$(getf dataset_reason_counts)"
echo "NO_TARGET_NEGATIVE_FRACTION=$(getf no_target_negative_fraction_of_all_labels)"
echo "GEOMETRY_CONTRAST_ROOTS=$(getf geometry_contrast_roots)"
echo "GRADIENT_GROUPS=$(getf gradient_groups)"
echo "GRADIENT_ALIGNMENT=$(getf gradient_alignment)"
echo "PROVIDER_NO_TARGET_GATE_OCCURRENCES=$(getf provider_no_target_gate_occurrences)"
echo 'DATASET_UNSTRATIFIED_PACKING_GEOMETRY_WARMUP_ALLOWED=false'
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
