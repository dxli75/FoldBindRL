#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2B
#
# READ-ONLY CPU audit of the broader real-provider acquisition domain after
# C3_R2A proved that the STATIC-SUPPORT action space is exhausted.
#
# Architectural boundary:
#   proposal_action_mask = proposal/action domain
#   packing_action_mask  = evidence/support only
#
# This audit therefore inspects:
#   BROADER_ON_DEMAND_DOMAIN = proposal_action_mask & ~packing_action_mask
#
# It does NOT call the provider and does NOT label any unevaluated action.
#
# For every fresh root it reports:
#   - proposal-domain action count;
#   - static-support action count;
#   - broader ON_DEMAND action count;
#   - already-labeled broader actions;
#   - unevaluated broader actions;
#   - distinct positions represented;
#   - a deterministic bounded acquisition plan (max 4 actions/root), selected
#     across distinct positions first, WITHOUT policy inference.
#
# The acquisition plan is only a plan. No provider decisions are written here.
#
# Frozen:
#   src/**, checkpoints, registry, replay, ledger, Wave2, existing dataset.
#
# No GPU, provider, MCTS, terminal evaluation, native backup, or training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/7068175e6cac3037ccd0455d892c0da97337a3c501a1d4597e2245c9553d4c51.json"
R2A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2A_remaining_static_support_acquisition_space.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
OLD_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_DATASET_SHA="7068175e6cac3037ccd0455d892c0da97337a3c501a1d4597e2245c9553d4c51"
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

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2B_broader_real_provider_acquisition_domain.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2B_broader_real_provider_acquisition_domain.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2B_broader_real_provider_acquisition_domain.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2B_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R2A_REPORT" ] || fail 120 "C3_R2A_REPORT_MISSING"
R2A_SHA="$(sha256sum "$R2A_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2A_REPORT" "$R2A_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" \
"$MODEL" "$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" \
"$GEN3" "$REGISTRY" "$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_REGISTRY_SHA" "$EXPECTED_OLD_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import importlib.util
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2a_report_path=Path(sys.argv[3]).resolve()
expected_r2a_sha=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
feas_path=Path(sys.argv[9]).resolve()
mask_path=Path(sys.argv[10]).resolve()
trainer_path=Path(sys.argv[11]).resolve()
gen3_path=Path(sys.argv[12]).resolve()
registry_path=Path(sys.argv[13]).resolve()
ledger_path=Path(sys.argv[14]).resolve()
wave2_path=Path(sys.argv[15]).resolve()

expected_dataset=sys.argv[16]
expected_roots=sys.argv[17]
expected_features=sys.argv[18]
expected_model=sys.argv[19]
expected_feas=sys.argv[20]
expected_mask=sys.argv[21]
expected_trainer=sys.argv[22]
expected_gen3=sys.argv[23]
expected_registry=sys.argv[24]
expected_ledger=sys.argv[25]
expected_wave2=sys.argv[26]

report_path=Path(sys.argv[27]).resolve()
details_path=Path(sys.argv[28]).resolve()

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
MAX_PLANNED_ACTIONS_PER_ROOT=4
POSITIVE_REASON="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOMETRY_REJECT_REASON="REJECT_PROPOSED_ROTAMER_GEOMETRY"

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
    ("R2A_REPORT",r2a_report_path,expected_r2a_sha),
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

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

r2a=json.loads(r2a_report_path.read_text(encoding="utf-8"))
if r2a.get("status")!="PASS":
    raise SystemExit("C3_R2A_NOT_PASS")
if r2a.get("classification") != (
    "STATIC_SUPPORT_ACTION_SPACE_EXHAUSTED_WITHOUT_ENOUGH_GEOMETRY_CONTRAST_ROOTS"
):
    raise SystemExit("C3_R2A_CLASSIFICATION_DIFFERS")
if int(r2a.get("roots_with_remaining_static_support_count",-1))!=0:
    raise SystemExit("C3_R2A_STATIC_SUPPORT_NOT_EXHAUSTED")
if int(r2a.get("total_unevaluated_static_support_action_count",-1))!=0:
    raise SystemExit("C3_R2A_UNEVALUATED_STATIC_SUPPORT_REMAINS")

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")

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

spec=importlib.util.spec_from_file_location("r9f_c3_r2b_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

record_by_root={str(r["root_id"]):r for r in dataset["records"]}

def to_bool_array(value):
    if torch.is_tensor(value):
        value=value.detach().cpu().numpy()
    return np.asarray(value,dtype=bool)

def actions(mask):
    out=[]
    for pos in range(mask.shape[0]):
        for aa_idx in range(20):
            if bool(mask[pos,aa_idx]):
                out.append((pos,aa_idx))
    return out

def action_obj(action):
    pos,aa_idx=action
    return {
        "position":int(pos),
        "amino_acid_index":int(aa_idx),
        "amino_acid":AA20[int(aa_idx)],
    }

def has_geometry_contrast(labels):
    has_pos=any(
        x.get("feasible") is True and x.get("reason")==POSITIVE_REASON
        for x in labels
    )
    has_neg=any(
        x.get("feasible") is False
        and x.get("reason")==GEOMETRY_REJECT_REASON
        for x in labels
    )
    return has_pos and has_neg

def deterministic_position_diverse_plan(action_list, limit):
    # No policy/model score is used. We first cover distinct positions in
    # ascending position / amino-acid order, then fill remaining slots.
    by_pos=defaultdict(list)
    for action in action_list:
        by_pos[action[0]].append(action)
    plan=[]
    used=set()
    for pos in sorted(by_pos):
        candidate=sorted(by_pos[pos],key=lambda x:(x[1],x[0]))[0]
        plan.append(candidate)
        used.add(candidate)
        if len(plan)>=limit:
            return plan
    for action in sorted(action_list,key=lambda x:(x[0],x[1])):
        if action in used:
            continue
        plan.append(action)
        if len(plan)>=limit:
            break
    return plan

root_audit={}
planned_roots=[]
planned_action_count=0
total_proposal=0
total_static=0
total_broader=0
total_broader_labeled=0
total_broader_unevaluated=0
roots_with_broader=0
roots_with_unevaluated_broader=0
geometry_roots=[]

for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")

    packing=to_bool_array(raw.packing_action_mask)

    adapted=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":
                str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )
    proposal=to_bool_array(adapted.proposal_action_mask)

    if proposal.shape!=packing.shape:
        raise SystemExit(f"PROPOSAL_PACKING_SHAPE_DIFFERS:{root_id}")
    if proposal.ndim!=2 or proposal.shape[1]!=20:
        raise SystemExit(f"POLICY_AXIS_INVALID:{root_id}:{proposal.shape}")

    static_support=proposal & packing
    broader=proposal & (~packing)

    proposal_actions=actions(proposal)
    static_actions=actions(static_support)
    broader_actions=actions(broader)

    record=record_by_root.get(root_id,{"labels":[]})
    labels=list(record.get("labels",[]))
    labeled={
        (int(x["position"]),int(x["amino_acid_index"]))
        for x in labels
    }

    broader_labeled=[x for x in broader_actions if x in labeled]
    broader_unevaluated=[x for x in broader_actions if x not in labeled]

    geometry_contrast=has_geometry_contrast(labels)
    if geometry_contrast:
        geometry_roots.append(root_id)

    plan=[]
    if (not geometry_contrast) and broader_unevaluated:
        plan=deterministic_position_diverse_plan(
            broader_unevaluated,
            MAX_PLANNED_ACTIONS_PER_ROOT,
        )
        planned_roots.append(root_id)
        planned_action_count+=len(plan)

    reasons=Counter(str(x.get("reason")) for x in labels)

    total_proposal+=len(proposal_actions)
    total_static+=len(static_actions)
    total_broader+=len(broader_actions)
    total_broader_labeled+=len(broader_labeled)
    total_broader_unevaluated+=len(broader_unevaluated)
    roots_with_broader+=int(bool(broader_actions))
    roots_with_unevaluated_broader+=int(bool(broader_unevaluated))

    root_audit[root_id]={
        "proposal_action_count":len(proposal_actions),
        "static_support_action_count":len(static_actions),
        "broader_on_demand_action_count":len(broader_actions),
        "broader_labeled_action_count":len(broader_labeled),
        "broader_unevaluated_action_count":len(broader_unevaluated),
        "broader_distinct_position_count":
            len({x[0] for x in broader_actions}),
        "broader_unevaluated_distinct_position_count":
            len({x[0] for x in broader_unevaluated}),
        "dataset_label_count":len(labels),
        "dataset_reason_counts":dict(sorted(reasons.items())),
        "geometry_contrast":geometry_contrast,
        "bounded_followup_plan_action_count":len(plan),
        "bounded_followup_plan":[action_obj(x) for x in plan],
        "broader_labeled_actions":[action_obj(x) for x in broader_labeled],
        # Keep full unevaluated list in report for exact follow-up acquisition.
        "broader_unevaluated_actions":[
            action_obj(x) for x in broader_unevaluated
        ],
    }

if total_broader_unevaluated>0 and planned_action_count>0:
    classification=(
        "BROADER_ON_DEMAND_PROPOSAL_DOMAIN_CONTAINS_UNEVALUATED_ACTIONS_"
        "BOUNDED_REAL_PROVIDER_ACQUISITION_IS_JUSTIFIED"
    )
    next_stage=(
        "120F30E_R9F_C3_R2C_BOUNDED_BROADER_ON_DEMAND_REAL_PROVIDER_ACQUISITION"
    )
else:
    classification=(
        "BROADER_ON_DEMAND_PROPOSAL_DOMAIN_HAS_NO_UNEVALUATED_ACTIONS_"
        "NEW_INDEPENDENT_ROOTS_ARE_REQUIRED"
    )
    next_stage=(
        "120F30E_R9F_C3_R2C_BUILD_NEW_INDEPENDENT_ROOT_AUTHORITY"
    )

report={
    "stage":"120F30E_R9F_C3_R2B",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU",
    "classification":classification,
    "architectural_boundary":{
        "proposal_action_mask":"ACTION_DOMAIN",
        "packing_action_mask":"EVIDENCE_SUPPORT_ONLY",
        "broader_on_demand_domain":
            "proposal_action_mask AND NOT packing_action_mask",
    },
    "input_dataset_sha256":expected_dataset,
    "c3_r2a_report_sha256":expected_r2a_sha,
    "fresh_root_count":len(FRESH8),
    "geometry_contrast_root_count":len(geometry_roots),
    "geometry_contrast_roots":geometry_roots,
    "total_proposal_action_count":total_proposal,
    "total_static_support_action_count":total_static,
    "total_broader_on_demand_action_count":total_broader,
    "total_broader_labeled_action_count":total_broader_labeled,
    "total_broader_unevaluated_action_count":
        total_broader_unevaluated,
    "roots_with_broader_on_demand_count":roots_with_broader,
    "roots_with_unevaluated_broader_count":
        roots_with_unevaluated_broader,
    "bounded_plan_max_actions_per_root":
        MAX_PLANNED_ACTIONS_PER_ROOT,
    "bounded_plan_root_count":len(planned_roots),
    "bounded_plan_roots":planned_roots,
    "bounded_plan_action_count":planned_action_count,
    "bounded_plan_uses_policy_inference":False,
    "bounded_plan_selection":
        "DETERMINISTIC_POSITION_DIVERSE_ASCENDING_POSITION_THEN_AA",
    "unevaluated_actions_treated_as_negative":False,
    "root_audit":root_audit,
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
    "training_started":False,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2B BROADER REAL-PROVIDER ACQUISITION DOMAIN AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "SUMMARY",
    "-"*118,
    f"TOTAL_PROPOSAL_ACTION_COUNT={total_proposal}",
    f"TOTAL_STATIC_SUPPORT_ACTION_COUNT={total_static}",
    f"TOTAL_BROADER_ON_DEMAND_ACTION_COUNT={total_broader}",
    f"TOTAL_BROADER_UNEVALUATED_ACTION_COUNT={total_broader_unevaluated}",
    f"BOUNDED_PLAN_ROOT_COUNT={len(planned_roots)}",
    f"BOUNDED_PLAN_ACTION_COUNT={planned_action_count}",
    "",
    "ROOT AUDIT",
    "-"*118,
    json.dumps(root_audit,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(geometry_roots)))
print("GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_roots))
print("TOTAL_PROPOSAL_ACTION_COUNT="+str(total_proposal))
print("TOTAL_STATIC_SUPPORT_ACTION_COUNT="+str(total_static))
print("TOTAL_BROADER_ON_DEMAND_ACTION_COUNT="+str(total_broader))
print("TOTAL_BROADER_LABELED_ACTION_COUNT="+str(total_broader_labeled))
print("TOTAL_BROADER_UNEVALUATED_ACTION_COUNT="+str(total_broader_unevaluated))
print("ROOTS_WITH_BROADER_ON_DEMAND_COUNT="+str(roots_with_broader))
print("ROOTS_WITH_UNEVALUATED_BROADER_COUNT="+str(roots_with_unevaluated_broader))
print("BOUNDED_PLAN_ROOT_COUNT="+str(len(planned_roots)))
print("BOUNDED_PLAN_ROOTS="+json.dumps(planned_roots))
print("BOUNDED_PLAN_ACTION_COUNT="+str(planned_action_count))
print("BOUNDED_PLAN_MAX_ACTIONS_PER_ROOT="+str(MAX_PLANNED_ACTIONS_PER_ROOT))
print("BOUNDED_PLAN_USES_POLICY_INFERENCE=false")
print("UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("POLICY_VALUE_INFERENCE_USED=false")
print("MCTS_USED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2B_BROADER_DOMAIN_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2B_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "GEOMETRY_CONTRAST_ROOT_COUNT=$(getf geometry_contrast_root_count)"
echo "GEOMETRY_CONTRAST_ROOTS=$(getf geometry_contrast_roots)"
echo "TOTAL_PROPOSAL_ACTION_COUNT=$(getf total_proposal_action_count)"
echo "TOTAL_STATIC_SUPPORT_ACTION_COUNT=$(getf total_static_support_action_count)"
echo "TOTAL_BROADER_ON_DEMAND_ACTION_COUNT=$(getf total_broader_on_demand_action_count)"
echo "TOTAL_BROADER_LABELED_ACTION_COUNT=$(getf total_broader_labeled_action_count)"
echo "TOTAL_BROADER_UNEVALUATED_ACTION_COUNT=$(getf total_broader_unevaluated_action_count)"
echo "ROOTS_WITH_BROADER_ON_DEMAND_COUNT=$(getf roots_with_broader_on_demand_count)"
echo "ROOTS_WITH_UNEVALUATED_BROADER_COUNT=$(getf roots_with_unevaluated_broader_count)"
echo "BOUNDED_PLAN_ROOT_COUNT=$(getf bounded_plan_root_count)"
echo "BOUNDED_PLAN_ROOTS=$(getf bounded_plan_roots)"
echo "BOUNDED_PLAN_ACTION_COUNT=$(getf bounded_plan_action_count)"
echo "BOUNDED_PLAN_MAX_ACTIONS_PER_ROOT=$(getf bounded_plan_max_actions_per_root)"
echo 'BOUNDED_PLAN_USES_POLICY_INFERENCE=false'
echo 'UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
