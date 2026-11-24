#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2E
#
# READ-ONLY CPU audit to design an acquisition-only target-opportunity
# prefilter from the exact provider gate:
#
#   if float(opportunity[position][aa_index]) <= 0.0:
#       REJECT_NO_TARGET_INTERACTION_OPPORTUNITY
#
# Architectural boundary remains frozen:
#   proposal_action_mask = ACTION DOMAIN
#   packing_action_mask  = EVIDENCE/SUPPORT ONLY
#
# This stage does NOT change either mask. It only asks whether the exact
# per-action opportunity field can be recovered from the existing fresh-root
# sample/context authority, validated against already-real provider outcomes,
# and then used ONLY to plan future supervision acquisition.
#
# Validation requirements for the discovered Lx20 opportunity authority:
#   - every REJECT_NO_TARGET_INTERACTION_OPPORTUNITY label -> opportunity <= 0
#   - every PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING label -> opportunity > 0
#   - every REJECT_PROPOSED_ROTAMER_GEOMETRY label -> opportunity > 0
#
# If an exact authority is found, produce a deterministic bounded plan over:
#
#   proposal_action_mask
#   AND NOT packing_action_mask
#   AND opportunity > 0
#   AND action is not already labeled
#
# Plan is position-diverse and limited to max 4 actions/root, 24 total.
# No provider call is made here.
#
# Frozen:
#   src/**, checkpoints, registry, replay, ledger, Wave2, all existing caches.
#
# No GPU, provider, optimizer.step(), MCTS, terminal evaluation, backup,
# training, or source modification.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92.json"
R2D_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2D_no_target_rejection_gate_and_gradient_contamination.json"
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

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2E_exact_target_opportunity_prefilter_plan.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2E_exact_target_opportunity_prefilter_plan.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2E_exact_target_opportunity_prefilter_plan.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2E_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R2D_REPORT" ] || fail 120 "C3_R2D_REPORT_MISSING"
R2D_SHA="$(sha256sum "$R2D_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2D_REPORT" "$R2D_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$PROVIDER_SOURCE" \
"$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" "$GEN3" "$REGISTRY" \
"$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_REGISTRY_SHA" "$EXPECTED_OLD_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import importlib.util
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2d_path=Path(sys.argv[3]).resolve()
expected_r2d_sha=sys.argv[4]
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
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    load_packing_feasibility_supervision_dataset,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)

AA20="ACDEFGHIKLMNPQRSTVWY"
NO_TARGET="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY"
PASS="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOM="REJECT_PROPOSED_ROTAMER_GEOMETRY"

MAX_PER_ROOT=4
MAX_TOTAL=24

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
    ("R2D_REPORT",r2d_path,expected_r2d_sha),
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

r2d=json.loads(r2d_path.read_text(encoding="utf-8"))
if r2d.get("status")!="PASS":
    raise SystemExit("C3_R2D_NOT_PASS")
if r2d.get("classification") != (
    "NEW_DATASET_IS_DOMINATED_BY_PRE_GEOMETRY_NO_TARGET_NEGATIVES_"
    "DO_NOT_USE_UNSTRATIFIED_FOR_PACKING_GEOMETRY_WARMUP"
):
    raise SystemExit("C3_R2D_CLASSIFICATION_DIFFERS")
if (
    r2d.get("output_training_authority",{})
    .get("dataset_may_be_used_unstratified_for_packing_geometry_warmup")
    is not False
):
    raise SystemExit("C3_R2D_TRAINING_AUTHORITY_DIFFERS")

provider_text=provider_source_path.read_text(encoding="utf-8")
if (
    "float(opportunity[request.position][aa_index]) <= 0.0"
    not in provider_text
):
    raise SystemExit("EXACT_PROVIDER_OPPORTUNITY_GATE_NOT_FOUND")
if NO_TARGET not in provider_text:
    raise SystemExit("NO_TARGET_REASON_NOT_FOUND_IN_PROVIDER_SOURCE")

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")
records={str(r["root_id"]):r for r in dataset["records"]}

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

spec=importlib.util.spec_from_file_location("r9f_c3_r2e_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

adapted={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")
    adapted[root_id]=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":
                str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )

def to_np(value):
    if torch.is_tensor(value):
        value=value.detach().cpu().numpy()
    return np.asarray(value)

def bool_mask(value):
    return np.asarray(to_np(value),dtype=bool)

# Candidate Lx20 numeric fields are searched from BOTH the raw real sample and
# the adapted action-view sample. A field becomes authority only if it exactly
# reproduces the already-observed provider gate semantics.
candidate_fields=defaultdict(dict)

def collect_numeric_lx20(prefix,obj,root_id,shape):
    for name in sorted(set(dir(obj))):
        if name.startswith("_"):
            continue
        try:
            value=getattr(obj,name)
        except Exception:
            continue
        if callable(value):
            continue
        try:
            arr=to_np(value)
        except Exception:
            continue
        if arr.shape!=shape:
            continue
        if not np.issubdtype(arr.dtype,np.number):
            continue
        # Boolean masks are not acceptable as the provider's float opportunity
        # authority; they may be derived views and would collapse magnitude.
        if arr.dtype==np.bool_:
            continue
        candidate_fields[f"{prefix}.{name}"][root_id]=arr.astype(np.float64)

root_masks={}
for root_id in FRESH8:
    raw=sample_by_root[root_id]
    row=adapted[root_id]
    proposal=bool_mask(row.proposal_action_mask)
    packing=bool_mask(raw.packing_action_mask)
    if proposal.shape!=packing.shape:
        raise SystemExit(f"MASK_SHAPE_DIFFERS:{root_id}")
    if proposal.ndim!=2 or proposal.shape[1]!=20:
        raise SystemExit(f"POLICY_AXIS_INVALID:{root_id}:{proposal.shape}")
    root_masks[root_id]=(proposal,packing)
    collect_numeric_lx20("raw",raw,root_id,proposal.shape)
    collect_numeric_lx20("adapted",row,root_id,proposal.shape)

# Only fields available for all eight roots can qualify.
candidate_fields={
    name:arrays
    for name,arrays in candidate_fields.items()
    if set(arrays)==set(FRESH8)
}

if not candidate_fields:
    classification="NO_SHARED_NUMERIC_LX20_OPPORTUNITY_AUTHORITY_FOUND"
    authority_name=None
    authority_validation=[]
    valid_authorities=[]
else:
    valid_authorities=[]
    authority_validation=[]

    for name,arrays in sorted(candidate_fields.items()):
        checks={
            "no_target_total":0,
            "no_target_correct":0,
            "pass_total":0,
            "pass_correct":0,
            "geometry_total":0,
            "geometry_correct":0,
            "other_total":0,
        }
        mismatches=[]
        for root_id in FRESH8:
            labels=list(records.get(root_id,{}).get("labels",[]))
            arr=arrays[root_id]
            for label in labels:
                pos=int(label["position"])
                aa=int(label["amino_acid_index"])
                value=float(arr[pos,aa])
                reason=str(label.get("reason"))
                if reason==NO_TARGET:
                    checks["no_target_total"]+=1
                    ok=value<=0.0
                    checks["no_target_correct"]+=int(ok)
                elif reason==PASS:
                    checks["pass_total"]+=1
                    ok=value>0.0
                    checks["pass_correct"]+=int(ok)
                elif reason==GEOM:
                    checks["geometry_total"]+=1
                    ok=value>0.0
                    checks["geometry_correct"]+=int(ok)
                else:
                    checks["other_total"]+=1
                    continue
                if not ok:
                    mismatches.append({
                        "root_id":root_id,
                        "position":pos,
                        "amino_acid_index":aa,
                        "amino_acid":AA20[aa],
                        "reason":reason,
                        "value":value,
                    })

        exact=(
            checks["no_target_total"]>0
            and checks["pass_total"]>0
            and checks["geometry_total"]>0
            and checks["no_target_correct"]==checks["no_target_total"]
            and checks["pass_correct"]==checks["pass_total"]
            and checks["geometry_correct"]==checks["geometry_total"]
        )
        record={
            "field":name,
            "checks":checks,
            "exact_provider_gate_semantics":exact,
            "mismatch_count":len(mismatches),
            "mismatches":mismatches[:20],
        }
        authority_validation.append(record)
        if exact:
            valid_authorities.append(name)

    # Prefer semantically named opportunity fields. If multiple exact aliases
    # exist, keep them all in the report but select the most explicit name.
    def authority_priority(name):
        low=name.lower()
        score=0
        if "opportun" in low:
            score+=100
        if "interaction" in low:
            score+=50
        if "target" in low:
            score+=25
        if low.startswith("raw."):
            score+=5
        return (-score,name)

    valid_authorities=sorted(valid_authorities,key=authority_priority)
    authority_name=valid_authorities[0] if valid_authorities else None
    classification=(
        "EXACT_TARGET_OPPORTUNITY_AUTHORITY_FOUND_ACQUISITION_ONLY_PREFILTER_READY"
        if authority_name is not None
        else
        "NUMERIC_LX20_FIELDS_EXIST_BUT_NONE_REPRODUCE_EXACT_PROVIDER_GATE"
    )

plan=[]
root_plan_summary={}
total_positive_broader=0
total_positive_broader_unlabeled=0

if authority_name is not None:
    arrays=candidate_fields[authority_name]

    def position_diverse(actions,limit):
        by_pos=defaultdict(list)
        for action in actions:
            by_pos[action[0]].append(action)
        chosen=[]
        used=set()
        for pos in sorted(by_pos):
            action=sorted(by_pos[pos],key=lambda x:(x[1],x[0]))[0]
            chosen.append(action)
            used.add(action)
            if len(chosen)>=limit:
                return chosen
        for action in sorted(actions,key=lambda x:(x[0],x[1])):
            if action in used:
                continue
            chosen.append(action)
            if len(chosen)>=limit:
                break
        return chosen

    for root_id in FRESH8:
        proposal,packing=root_masks[root_id]
        opportunity=arrays[root_id]
        labeled={
            (int(x["position"]),int(x["amino_acid_index"]))
            for x in records.get(root_id,{}).get("labels",[])
        }

        broader=proposal & (~packing)
        positive_opportunity=broader & (opportunity>0.0)

        positive_actions=[
            (pos,aa)
            for pos in range(positive_opportunity.shape[0])
            for aa in range(20)
            if bool(positive_opportunity[pos,aa])
        ]
        unlabeled=[
            action for action in positive_actions
            if action not in labeled
        ]

        total_positive_broader+=len(positive_actions)
        total_positive_broader_unlabeled+=len(unlabeled)

        chosen=position_diverse(unlabeled,MAX_PER_ROOT)
        # Respect global bound deterministically in fresh-root order.
        remaining=max(0,MAX_TOTAL-len(plan))
        chosen=chosen[:remaining]

        rows=[]
        for pos,aa in chosen:
            item={
                "root_id":root_id,
                "position":pos,
                "amino_acid_index":aa,
                "amino_acid":AA20[aa],
                "opportunity_value":float(opportunity[pos,aa]),
                "selection_source":
                    "ACQUISITION_ONLY_EXACT_TARGET_OPPORTUNITY_POSITIVE_BROADER_DOMAIN",
            }
            plan.append(item)
            rows.append(item)

        root_plan_summary[root_id]={
            "broader_positive_opportunity_action_count":
                len(positive_actions),
            "broader_positive_opportunity_unlabeled_action_count":
                len(unlabeled),
            "planned_action_count":len(rows),
            "planned_actions":rows,
        }

        if len(plan)>=MAX_TOTAL:
            # Still inventory later roots below without adding to plan.
            continue

prefilter_ready=(
    authority_name is not None
    and len(plan)>0
    and total_positive_broader_unlabeled>0
)

next_stage=(
    "120F30E_R9F_C3_R2F_BOUNDED_TARGET_OPPORTUNITY_POSITIVE_REAL_PROVIDER_ACQUISITION"
    if prefilter_ready
    else
    "120F30E_R9F_C3_R2F_AUDIT_DYNAMIC_CONTEXT_OPPORTUNITY_PROVENANCE"
)

report={
    "stage":"120F30E_R9F_C3_R2E",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU",
    "classification":classification,
    "exact_provider_gate":
        "float(opportunity[position][aa_index]) <= 0.0 => REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
    "candidate_shared_numeric_lx20_field_count":len(candidate_fields),
    "candidate_shared_numeric_lx20_fields":sorted(candidate_fields),
    "authority_validation":authority_validation,
    "valid_exact_opportunity_authorities":valid_authorities,
    "selected_opportunity_authority":authority_name,
    "acquisition_only_prefilter_ready":prefilter_ready,
    "prefilter_contract":{
        "scope":"FEASIBILITY_SUPERVISION_ACQUISITION_ONLY",
        "proposal_action_mask_role":"ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask_role":"EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "predicate":
            "proposal_action_mask AND NOT packing_action_mask AND opportunity > 0.0 AND not already labeled",
        "provider_truth_required_after_prefilter":True,
        "unevaluated_actions_are_negative":False,
        "policy_value_inference_used":False,
    },
    "total_broader_positive_opportunity_action_count":
        total_positive_broader,
    "total_broader_positive_opportunity_unlabeled_action_count":
        total_positive_broader_unlabeled,
    "bounded_plan_max_actions_per_root":MAX_PER_ROOT,
    "bounded_plan_max_total_actions":MAX_TOTAL,
    "bounded_plan_action_count":len(plan),
    "bounded_plan":plan,
    "root_plan_summary":root_plan_summary,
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
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2E EXACT TARGET-OPPORTUNITY ACQUISITION PREFILTER AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"SELECTED_OPPORTUNITY_AUTHORITY={authority_name}",
    f"ACQUISITION_ONLY_PREFILTER_READY={prefilter_ready}",
    f"TOTAL_BROADER_POSITIVE_OPPORTUNITY_ACTION_COUNT={total_positive_broader}",
    f"TOTAL_BROADER_POSITIVE_OPPORTUNITY_UNLABELED_ACTION_COUNT={total_positive_broader_unlabeled}",
    f"BOUNDED_PLAN_ACTION_COUNT={len(plan)}",
    "",
    "AUTHORITY VALIDATION",
    "-"*118,
    json.dumps(authority_validation,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "BOUNDED PLAN",
    "-"*118,
    json.dumps(plan,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("SELECTED_OPPORTUNITY_AUTHORITY="+str(authority_name))
print("VALID_EXACT_OPPORTUNITY_AUTHORITIES="+json.dumps(valid_authorities))
print("ACQUISITION_ONLY_PREFILTER_READY="+str(prefilter_ready).lower())
print("TOTAL_BROADER_POSITIVE_OPPORTUNITY_ACTION_COUNT="+str(total_positive_broader))
print("TOTAL_BROADER_POSITIVE_OPPORTUNITY_UNLABELED_ACTION_COUNT="+str(total_positive_broader_unlabeled))
print("BOUNDED_PLAN_ACTION_COUNT="+str(len(plan)))
print("BOUNDED_PLAN_MAX_ACTIONS_PER_ROOT="+str(MAX_PER_ROOT))
print("BOUNDED_PLAN_MAX_TOTAL_ACTIONS="+str(MAX_TOTAL))
print("PREFILTER_SCOPE=FEASIBILITY_SUPERVISION_ACQUISITION_ONLY")
print("PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED")
print("PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED")
print("UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false")
print("PROVIDER_TRUTH_REQUIRED_AFTER_PREFILTER=true")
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
  fail 120 "C3_R2E_TARGET_OPPORTUNITY_PREFILTER_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2E_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "SELECTED_OPPORTUNITY_AUTHORITY=$(getf selected_opportunity_authority)"
echo "VALID_EXACT_OPPORTUNITY_AUTHORITIES=$(getf valid_exact_opportunity_authorities)"
echo "ACQUISITION_ONLY_PREFILTER_READY=$(getf acquisition_only_prefilter_ready)"
echo "TOTAL_BROADER_POSITIVE_OPPORTUNITY_ACTION_COUNT=$(getf total_broader_positive_opportunity_action_count)"
echo "TOTAL_BROADER_POSITIVE_OPPORTUNITY_UNLABELED_ACTION_COUNT=$(getf total_broader_positive_opportunity_unlabeled_action_count)"
echo "BOUNDED_PLAN_ACTION_COUNT=$(getf bounded_plan_action_count)"
echo "BOUNDED_PLAN=$(getf bounded_plan)"
echo 'PREFILTER_SCOPE=FEASIBILITY_SUPERVISION_ACQUISITION_ONLY'
echo 'PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED'
echo 'PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED'
echo 'UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false'
echo 'PROVIDER_TRUTH_REQUIRED_AFTER_PREFILTER=true'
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
