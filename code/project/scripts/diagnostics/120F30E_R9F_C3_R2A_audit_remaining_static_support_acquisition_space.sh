#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2A
#
# READ-ONLY audit after C3_R2 failed to reach four geometry-contrast roots.
#
# Purpose:
#   Determine whether the remaining fresh roots still contain unevaluated
#   STATIC-SUPPORT actions under the exact current ON_DEMAND proposal view,
#   and whether C3_R2's per-root cap / lexicographic action order prevented
#   further real-provider acquisition.
#
# It does NOT call the provider.
#
# For every fresh root it reports:
#   - total static-support action count;
#   - all currently labeled actions and reason distribution;
#   - static-support labeled vs unevaluated counts;
#   - unevaluated actions inside the first-8 lexicographic support window;
#   - unevaluated actions beyond that first-8 window;
#   - whether the root already has a true geometry-contrast pair;
#   - whether another bounded static-support provider pass can add evidence.
#
# No GPU, provider, MCTS, terminal evaluation, backup, training, source edits,
# checkpoint edits, replay edits, ledger edits, cache writes, or registry edits.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/7068175e6cac3037ccd0455d892c0da97337a3c501a1d4597e2245c9553d4c51.json"
R2_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2_independent_geometry_contrast_real_provider_corpus.json"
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

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2A_remaining_static_support_acquisition_space.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2A_remaining_static_support_acquisition_space.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2A_remaining_static_support_acquisition_space.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2A_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R2_REPORT" ] || fail 120 "C3_R2_REPORT_MISSING"
R2_REPORT_SHA="$(sha256sum "$R2_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2_REPORT" "$R2_REPORT_SHA" "$RUNTIME" \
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
from collections import Counter
from pathlib import Path
from typing import Any

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2_report_path=Path(sys.argv[3]).resolve()
expected_r2_report_sha=sys.argv[4]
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
POSITIVE_REASON="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOMETRY_REJECT_REASON="REJECT_PROPOSED_ROTAMER_GEOMETRY"
FIRST_WINDOW=8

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
    ("R2_REPORT",r2_report_path,expected_r2_report_sha),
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

r2=json.loads(r2_report_path.read_text(encoding="utf-8"))
if r2.get("status")!="PASS":
    raise SystemExit("C3_R2_NOT_PASS")
if r2.get("target_reached") is not False:
    raise SystemExit("C3_R2_TARGET_STATE_DIFFERS")
if r2.get("output_dataset_sha256")!=expected_dataset:
    raise SystemExit("C3_R2_OUTPUT_DATASET_SHA_DIFFERS")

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

spec=importlib.util.spec_from_file_location("r9f_c3_r2a_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

record_by_root={str(r["root_id"]):r for r in dataset["records"]}
acquisition_rows=[
    row for row in r2.get("acquisition_rows",[])
    if isinstance(row,dict) and not row.get("skipped")
]
acquisition_by_root={}
for row in acquisition_rows:
    acquisition_by_root.setdefault(str(row["root_id"]),[]).append(row)

def to_bool_array(value):
    if torch.is_tensor(value):
        value=value.detach().cpu().numpy()
    return np.asarray(value,dtype=bool)

def action_list(mask):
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

root_audit={}
total_unevaluated=0
total_beyond_first8=0
roots_with_remaining=0
roots_with_remaining_beyond_first8=0
roots_with_only_positive_static_labels=0
roots_with_non_geometry_negative_only=0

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

    if packing.shape!=proposal.shape:
        raise SystemExit(f"MASK_SHAPE_DIFFERS:{root_id}")

    static_support=packing & proposal
    support_actions=action_list(static_support)
    first8=support_actions[:FIRST_WINDOW]
    after8=support_actions[FIRST_WINDOW:]

    record=record_by_root.get(root_id,{"labels":[]})
    labels=list(record.get("labels",[]))
    labeled_actions={
        (int(x["position"]),int(x["amino_acid_index"]))
        for x in labels
    }
    static_labeled=[a for a in support_actions if a in labeled_actions]
    unevaluated=[a for a in support_actions if a not in labeled_actions]
    unevaluated_first8=[a for a in first8 if a not in labeled_actions]
    unevaluated_after8=[a for a in after8 if a not in labeled_actions]

    positive=[
        x for x in labels
        if x.get("feasible") is True
    ]
    negatives=[
        x for x in labels
        if x.get("feasible") is False
    ]
    geometry_neg=[
        x for x in negatives
        if x.get("reason")==GEOMETRY_REJECT_REASON
    ]
    real_positive=[
        x for x in positive
        if x.get("reason")==POSITIVE_REASON
    ]
    geometry_contrast=bool(real_positive and geometry_neg)
    reasons=Counter(str(x.get("reason")) for x in labels)

    acq=acquisition_by_root.get(root_id,[])
    acq_reasons=Counter(str(x.get("reason")) for x in acq)

    if unevaluated:
        roots_with_remaining+=1
        total_unevaluated+=len(unevaluated)
    if unevaluated_after8:
        roots_with_remaining_beyond_first8+=1
        total_beyond_first8+=len(unevaluated_after8)
    if static_labeled and real_positive and not negatives:
        roots_with_only_positive_static_labels+=1
    if negatives and not geometry_neg:
        roots_with_non_geometry_negative_only+=1

    root_audit[root_id]={
        "static_support_action_count":len(support_actions),
        "first8_static_support_actions":[action_obj(x) for x in first8],
        "static_support_labeled_action_count":len(static_labeled),
        "static_support_unevaluated_action_count":len(unevaluated),
        "static_support_unevaluated_actions":[action_obj(x) for x in unevaluated],
        "unevaluated_inside_first8_count":len(unevaluated_first8),
        "unevaluated_inside_first8":[action_obj(x) for x in unevaluated_first8],
        "unevaluated_beyond_first8_count":len(unevaluated_after8),
        "unevaluated_beyond_first8":[action_obj(x) for x in unevaluated_after8],
        "dataset_label_count":len(labels),
        "positive_label_count":len(positive),
        "negative_label_count":len(negatives),
        "geometry_reject_label_count":len(geometry_neg),
        "geometry_contrast":geometry_contrast,
        "dataset_reason_counts":dict(sorted(reasons.items())),
        "c3_r2_acquisition_evaluated_count":len(acq),
        "c3_r2_acquisition_reason_counts":
            dict(sorted(acq_reasons.items())),
        "bounded_static_support_followup_possible":
            (not geometry_contrast) and bool(unevaluated),
        "cap_or_order_left_actions_beyond_first8":
            bool(unevaluated_after8),
    }

geometry_roots=[
    root for root,row in root_audit.items()
    if row["geometry_contrast"]
]
followup_roots=[
    root for root,row in root_audit.items()
    if row["bounded_static_support_followup_possible"]
]
beyond8_roots=[
    root for root,row in root_audit.items()
    if row["cap_or_order_left_actions_beyond_first8"]
]

if len(geometry_roots)>=4:
    classification="GEOMETRY_CONTRAST_TARGET_ALREADY_REACHED_UNEXPECTED"
    next_stage="120F30E_R9F_C3_R3_REAUDIT_PARETO_SPLIT"
elif followup_roots and beyond8_roots:
    classification=(
        "UNEVALUATED_STATIC_SUPPORT_ACTIONS_REMAIN_"
        "C3_R2_CAP_OR_LEXICOGRAPHIC_WINDOW_LIMITED_ACQUISITION"
    )
    next_stage=(
        "120F30E_R9F_C3_R2B_BOUNDED_SECOND_STATIC_SUPPORT_PROVIDER_PASS"
    )
elif followup_roots:
    classification=(
        "UNEVALUATED_STATIC_SUPPORT_ACTIONS_REMAIN_INSIDE_EXISTING_WINDOW_"
        "SECOND_BOUNDED_PROVIDER_PASS_JUSTIFIED"
    )
    next_stage=(
        "120F30E_R9F_C3_R2B_BOUNDED_SECOND_STATIC_SUPPORT_PROVIDER_PASS"
    )
else:
    classification=(
        "STATIC_SUPPORT_ACTION_SPACE_EXHAUSTED_WITHOUT_ENOUGH_GEOMETRY_CONTRAST_ROOTS"
    )
    next_stage=(
        "120F30E_R9F_C3_R2B_AUDIT_BROADER_REAL_PROVIDER_ACQUISITION_DOMAIN"
    )

report={
    "stage":"120F30E_R9F_C3_R2A",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU",
    "classification":classification,
    "input_dataset_sha256":expected_dataset,
    "c3_r2_report_sha256":expected_r2_report_sha,
    "geometry_contrast_root_count":len(geometry_roots),
    "geometry_contrast_roots":geometry_roots,
    "roots_with_remaining_static_support_count":roots_with_remaining,
    "roots_with_remaining_static_support":followup_roots,
    "roots_with_remaining_beyond_first8_count":
        roots_with_remaining_beyond_first8,
    "roots_with_remaining_beyond_first8":beyond8_roots,
    "total_unevaluated_static_support_action_count":total_unevaluated,
    "total_unevaluated_beyond_first8_count":total_beyond_first8,
    "roots_with_only_positive_static_labels":
        roots_with_only_positive_static_labels,
    "roots_with_non_geometry_negative_only":
        roots_with_non_geometry_negative_only,
    "root_audit":root_audit,
    "provider_call_required_for_audit":False,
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
    "F30E_R9F_C3_R2A REMAINING STATIC-SUPPORT ACQUISITION SPACE AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"GEOMETRY_CONTRAST_ROOT_COUNT={len(geometry_roots)}",
    f"ROOTS_WITH_REMAINING_STATIC_SUPPORT={len(followup_roots)}",
    f"TOTAL_UNEVALUATED_STATIC_SUPPORT_ACTION_COUNT={total_unevaluated}",
    f"ROOTS_WITH_REMAINING_BEYOND_FIRST8={len(beyond8_roots)}",
    f"TOTAL_UNEVALUATED_BEYOND_FIRST8_COUNT={total_beyond_first8}",
    "",
    "ROOT AUDIT",
    "-"*118,
    json.dumps(root_audit,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(geometry_roots)))
print("GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_roots))
print("ROOTS_WITH_REMAINING_STATIC_SUPPORT_COUNT="+str(len(followup_roots)))
print("ROOTS_WITH_REMAINING_STATIC_SUPPORT="+json.dumps(followup_roots))
print("ROOTS_WITH_REMAINING_BEYOND_FIRST8_COUNT="+str(len(beyond8_roots)))
print("ROOTS_WITH_REMAINING_BEYOND_FIRST8="+json.dumps(beyond8_roots))
print("TOTAL_UNEVALUATED_STATIC_SUPPORT_ACTION_COUNT="+str(total_unevaluated))
print("TOTAL_UNEVALUATED_BEYOND_FIRST8_COUNT="+str(total_beyond_first8))
print("ROOTS_WITH_ONLY_POSITIVE_STATIC_LABELS="+str(roots_with_only_positive_static_labels))
print("ROOTS_WITH_NON_GEOMETRY_NEGATIVE_ONLY="+str(roots_with_non_geometry_negative_only))
print("PROVIDER_CALL_REQUIRED_FOR_AUDIT=false")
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
  fail 120 "C3_R2A_REMAINING_STATIC_SUPPORT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2A_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "GEOMETRY_CONTRAST_ROOT_COUNT=$(getf geometry_contrast_root_count)"
echo "GEOMETRY_CONTRAST_ROOTS=$(getf geometry_contrast_roots)"
echo "ROOTS_WITH_REMAINING_STATIC_SUPPORT_COUNT=$(getf roots_with_remaining_static_support_count)"
echo "ROOTS_WITH_REMAINING_STATIC_SUPPORT=$(getf roots_with_remaining_static_support)"
echo "ROOTS_WITH_REMAINING_BEYOND_FIRST8_COUNT=$(getf roots_with_remaining_beyond_first8_count)"
echo "ROOTS_WITH_REMAINING_BEYOND_FIRST8=$(getf roots_with_remaining_beyond_first8)"
echo "TOTAL_UNEVALUATED_STATIC_SUPPORT_ACTION_COUNT=$(getf total_unevaluated_static_support_action_count)"
echo "TOTAL_UNEVALUATED_BEYOND_FIRST8_COUNT=$(getf total_unevaluated_beyond_first8_count)"
echo "ROOTS_WITH_ONLY_POSITIVE_STATIC_LABELS=$(getf roots_with_only_positive_static_labels)"
echo "ROOTS_WITH_NON_GEOMETRY_NEGATIVE_ONLY=$(getf roots_with_non_geometry_negative_only)"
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
