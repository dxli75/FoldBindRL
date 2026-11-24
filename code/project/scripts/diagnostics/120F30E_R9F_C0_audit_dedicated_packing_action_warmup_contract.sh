#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C0
#
# READ-ONLY preflight before installing/running any dedicated GPU3
# packing-action feasibility warmup.
#
# B1 produced a 3-root, 7-label REAL provider feasibility corpus.
# This audit resolves the exact warmup contract:
#   1) per-root positive/negative label inventory and deterministic train/valid
#      split feasibility;
#   2) exact model packing_action parameter names and forward outputs;
#   3) exact safe bootstrap helper contract;
#   4) exact Stage17 _record_sample() ON_DEMAND adapter contract;
#   5) whether the current Stage17 trainer constructs/moves the model to GPU
#      before the CPU-only bootstrap (unsafe for feasibility-enabled training);
#   6) exact parameter-freeze boundary for a dedicated warmup runner.
#
# No source/checkpoint/replay/cache mutation; no GPU/provider/MCTS/training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520.json"
B1_REPORT="$LOG_ROOT/120F30E_R9F_B1_bounded_multiroot_real_provider_corpus.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
R1_RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

EXPECTED_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_MODULE_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"

REPORT="$LOG_ROOT/120F30E_R9F_C0_dedicated_packing_action_warmup_contract.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C0_dedicated_packing_action_warmup_contract.txt"
LOG="$LOG_ROOT/120F30E_R9F_C0_dedicated_packing_action_warmup_contract.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
    local rc="${1:-120}"
    local reason="${2:-UNKNOWN}"
    echo "STAGE_120F30E_R9F_C0_STATUS=FAIL"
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
"$PROJECT" "$DATASET" "$B1_REPORT" "$MODEL" "$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" \
"$GEN3" "$PACKING_ROOTS" "$PACKING_FEATURES" "$R1_RUNTIME" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_MODULE_SHA" \
"$EXPECTED_MASK_AUTHORITY_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_PACKING_ROOTS_SHA" "$EXPECTED_PACKING_FEATURES_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import sys
from pathlib import Path
from typing import Any

import torch

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
b1_report_path=Path(sys.argv[3]).resolve()
model_path=Path(sys.argv[4]).resolve()
feas_module_path=Path(sys.argv[5]).resolve()
mask_path=Path(sys.argv[6]).resolve()
trainer_path=Path(sys.argv[7]).resolve()
gen3_path=Path(sys.argv[8]).resolve()
packing_roots_path=Path(sys.argv[9]).resolve()
packing_features_path=Path(sys.argv[10]).resolve()
runtime_path=Path(sys.argv[11]).resolve()
expected_dataset,expected_model,expected_feas,expected_mask,expected_trainer,expected_gen3,expected_roots,expected_features=sys.argv[12:20]
report_path=Path(sys.argv[20]).resolve()
details_path=Path(sys.argv[21]).resolve()

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
)
from foldbindrl.training.packing_feasibility_supervision import (
    bootstrap_zero_packing_action_branch_,
    packing_action_branch_has_zero_weight_serial_path,
    validate_packing_feasibility_supervision_dataset,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)

def sha(path:Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

for label,path,expected in (
    ("DATASET",dataset_path,expected_dataset),
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_module_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("GEN3",gen3_path,expected_gen3),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
):
    if not path.is_file() or sha(path)!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

for label,path in (("B1_REPORT",b1_report_path),("R1_RUNTIME",runtime_path)):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING")

dataset=json.loads(dataset_path.read_text(encoding="utf-8"))
b1=json.loads(b1_report_path.read_text(encoding="utf-8"))
runtime=json.loads(runtime_path.read_text(encoding="utf-8"))

validate_packing_feasibility_supervision_dataset(dataset)
if b1.get("status")!="PASS" or b1.get("target_reached") is not True:
    raise SystemExit("B1_NOT_READY")
if int(b1.get("both_class_root_count",-1))<3:
    raise SystemExit("B1_BOTH_CLASS_ROOT_COUNT_TOO_SMALL")
if ON_DEMAND_RUNTIME_PACKING!="ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS":
    raise SystemExit("ON_DEMAND_RUNTIME_LITERAL_DIFFERS")

records=dataset.get("records")
if not isinstance(records,list) or len(records)<3:
    raise SystemExit("DATASET_RECORD_COUNT_TOO_SMALL")

# Per-root label inventory.
root_rows=[]
for record in records:
    labels=record.get("labels",[])
    if not isinstance(labels,list) or not labels:
        raise SystemExit("EMPTY_LABEL_RECORD")
    pos=sum(1 for x in labels if isinstance(x,dict) and x.get("feasible") is True)
    neg=sum(1 for x in labels if isinstance(x,dict) and x.get("feasible") is False)
    root_rows.append({
        "root_id":str(record.get("root_id")),
        "label_count":len(labels),
        "positive_label_count":pos,
        "negative_label_count":neg,
        "has_both_classes":pos>0 and neg>0,
        "packing_feature_fingerprint":record.get("packing_feature_fingerprint"),
        "policy_action_view_fingerprint":record.get("policy_action_view_fingerprint"),
    })

if sum(1 for r in root_rows if r["has_both_classes"])<3:
    raise SystemExit("THREE_BOTH_CLASS_ROOTS_NOT_PRESENT")

# Deterministic tiny-corpus split proposal:
# choose lexicographically last root as VALID, others TRAIN. Require both classes
# in each side. This is only a canary split, not a production promotion split.
sorted_roots=sorted(r["root_id"] for r in root_rows if r["has_both_classes"])
valid_root=sorted_roots[-1]
train_roots=sorted_roots[:-1]
if len(train_roots)<2:
    raise SystemExit("TRAIN_ROOT_COUNT_TOO_SMALL")

root_map={r["root_id"]:r for r in root_rows}
if not root_map[valid_root]["has_both_classes"]:
    raise SystemExit("VALID_ROOT_LACKS_BOTH_CLASSES")
if not all(root_map[r]["has_both_classes"] for r in train_roots):
    raise SystemExit("TRAIN_ROOT_LACKS_BOTH_CLASSES")

# Exact model state_dict / packing_action parameter inventory.
payload=torch.load(gen3_path,map_location="cpu")
model=PackingAwarePolicyValueNetwork()
model.load_state_dict(payload["model_state_dict"],strict=True)

packing_params=[]
for name,param in model.named_parameters():
    if "packing_action" in name.lower():
        packing_params.append({
            "name":name,
            "shape":list(param.shape),
            "numel":int(param.numel()),
            "requires_grad":bool(param.requires_grad),
            "nonzero_count":int(torch.count_nonzero(param).item()),
            "l2":float(torch.linalg.vector_norm(param).item()),
        })

if len(packing_params)!=8:
    raise SystemExit(f"PACKING_ACTION_PARAMETER_COUNT_DIFFERS:{len(packing_params)}")

zero_serial=packing_action_branch_has_zero_weight_serial_path(model)
if zero_serial is not True:
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

# Verify bootstrap is CPU-only and breaks the serial path in an isolated model.
bootstrap_model=PackingAwarePolicyValueNetwork()
bootstrap_model.load_state_dict(payload["model_state_dict"],strict=True)
bootstrap_result=bootstrap_zero_packing_action_branch_(
    bootstrap_model,
    seed=20260815,
    output_scale=1.0e-3,
)
if bootstrap_result.get("status")!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("CPU_BOOTSTRAP_DID_NOT_TRIGGER")
if packing_action_branch_has_zero_weight_serial_path(bootstrap_model):
    raise SystemExit("CPU_BOOTSTRAP_DID_NOT_BREAK_ZERO_SERIAL_PATH")

# Source audit: exact trainer ordering and helper interfaces.
trainer_text=trainer_path.read_text(encoding="utf-8")
trainer_tree=ast.parse(trainer_text)
main_source=""
record_sample_source=""
for node in trainer_tree.body:
    if isinstance(node,ast.FunctionDef):
        seg=ast.get_source_segment(trainer_text,node) or ""
        if node.name=="main":
            main_source=seg
        elif node.name=="_record_sample":
            record_sample_source=seg

if not main_source or not record_sample_source:
    raise SystemExit("TRAINER_SOURCE_HELPERS_NOT_RESOLVED")

# Detect the dangerous ordering using source positions.
model_ctor_pos=main_source.find("PackingAwarePolicyValueNetwork()")
to_device_pos=main_source.find(".to(device)")
load_pos=main_source.find("load_state_dict")
bootstrap_pos=main_source.find("bootstrap_zero_packing_action_branch_")

if min(model_ctor_pos,to_device_pos,load_pos,bootstrap_pos)<0:
    trainer_order_classification="TRAINER_ORDER_REQUIRES_MANUAL_INSPECTION"
    trainer_gpu_before_bootstrap=None
else:
    trainer_gpu_before_bootstrap=to_device_pos < bootstrap_pos
    trainer_order_classification=(
        "CURRENT_STAGE17_MOVES_MODEL_TO_GPU_BEFORE_CPU_ONLY_BOOTSTRAP"
        if trainer_gpu_before_bootstrap
        else "CURRENT_STAGE17_BOOTSTRAPS_BEFORE_GPU_MOVE"
    )

# Exact feasibility helper source.
feas_text=feas_module_path.read_text(encoding="utf-8")
feas_tree=ast.parse(feas_text)
feas_functions={}
for node in feas_tree.body:
    if isinstance(node,ast.FunctionDef) and node.name in (
        "packing_action_branch_has_zero_weight_serial_path",
        "bootstrap_zero_packing_action_branch_",
        "packing_feasibility_auxiliary_loss",
        "load_packing_feasibility_supervision_dataset",
        "index_packing_feasibility_supervision_by_root",
    ):
        feas_functions[node.name]=ast.get_source_segment(feas_text,node) or ""

required_helpers={
    "packing_action_branch_has_zero_weight_serial_path",
    "bootstrap_zero_packing_action_branch_",
    "packing_feasibility_auxiliary_loss",
}
if not required_helpers.issubset(feas_functions):
    raise SystemExit(
        "REQUIRED_FEASIBILITY_HELPER_MISSING:"
        + json.dumps(sorted(required_helpers-set(feas_functions)))
    )

# Dedicated warmup freeze boundary:
# only parameters whose names contain packing_action are trainable.
trainable_names=[x["name"] for x in packing_params]
all_names=[name for name,_ in model.named_parameters()]
frozen_names=[name for name in all_names if name not in set(trainable_names)]
if not trainable_names or not frozen_names:
    raise SystemExit("DEDICATED_WARMUP_FREEZE_BOUNDARY_INVALID")

# Runtime assets required to reconstruct the three exact samples.
required_runtime=(
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "scaffold_root",
)
runtime_assets={}
for key in required_runtime:
    value=runtime.get(key)
    if not isinstance(value,str) or not value:
        raise SystemExit(f"RUNTIME_ASSET_MISSING:{key}")
    path=Path(value).resolve()
    if not path.exists():
        raise SystemExit(f"RUNTIME_ASSET_PATH_MISSING:{key}:{path}")
    runtime_assets[key]=str(path)

classification=(
    "DEDICATED_PACKING_ACTION_WARMUP_CONTRACT_READY_"
    + (
        "AND_CURRENT_STAGE17_GPU_BEFORE_BOOTSTRAP_BUG_CONFIRMED"
        if trainer_gpu_before_bootstrap is True
        else "WITH_STAGE17_ORDER_REQUIRING_FURTHER_REVIEW"
    )
)

report={
    "stage":"120F30E_R9F_C0",
    "status":"PASS",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "dataset_sha256":sha(dataset_path),
    "dataset_record_count":len(records),
    "dataset_label_count":int(dataset.get("label_count",-1)),
    "root_inventory":root_rows,
    "dedicated_warmup_split":{
        "train_roots":train_roots,
        "validation_roots":[valid_root],
        "split_policy":"LEXICOGRAPHIC_LAST_BOTH_CLASS_ROOT_AS_VALIDATION_CANARY_ONLY",
    },
    "packing_action_parameter_count":len(packing_params),
    "packing_action_parameters":packing_params,
    "dedicated_warmup_trainable_parameter_names":trainable_names,
    "dedicated_warmup_frozen_parameter_count":len(frozen_names),
    "gen3_zero_weight_serial_path_present":zero_serial,
    "cpu_bootstrap_result":bootstrap_result,
    "trainer_order_classification":trainer_order_classification,
    "trainer_gpu_before_bootstrap":trainer_gpu_before_bootstrap,
    "trainer_record_sample_source":record_sample_source,
    "trainer_main_source":main_source,
    "feasibility_helper_sources":feas_functions,
    "runtime_assets":runtime_assets,
    "recommended_warmup_contract":{
        "parent_checkpoint_sha256":expected_gen3,
        "load_parent_on_cpu":True,
        "verify_parent_before_bootstrap":True,
        "bootstrap_on_cpu":True,
        "move_to_cuda_after_bootstrap":True,
        "cuda_visible_devices":"3",
        "trainable_scope":"packing_action_* only",
        "frozen_scope":"all non-packing_action parameters",
        "objective":"sparse real-provider feasibility BCE on raw_packing_policy_delta",
        "policy_value_loss_used":False,
        "historical_replay_used":False,
        "promotion_allowed":False,
        "active_checkpoint_update_allowed":False,
        "canary_only":True,
    },
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":"120F30E_R9F_C1_INSTALL_DEDICATED_PACKING_ACTION_WARMUP_CANARY_RUNNER",
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C0 DEDICATED PACKING-ACTION WARMUP CONTRACT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "ROOT INVENTORY",
    "-"*118,
    json.dumps(root_rows,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "CANARY SPLIT",
    "-"*118,
    json.dumps(report["dedicated_warmup_split"],sort_keys=True,indent=2),
    "",
    "PACKING ACTION PARAMETERS",
    "-"*118,
    json.dumps(packing_params,sort_keys=True,indent=2),
    "",
    "TRAINER ORDER",
    "-"*118,
    f"TRAINER_ORDER_CLASSIFICATION={trainer_order_classification}",
    f"TRAINER_GPU_BEFORE_BOOTSTRAP={trainer_gpu_before_bootstrap}",
    "",
    "RECOMMENDED WARMUP CONTRACT",
    "-"*118,
    json.dumps(report["recommended_warmup_contract"],sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("DATASET_RECORD_COUNT="+str(len(records)))
print("DATASET_LABEL_COUNT="+str(dataset.get("label_count")))
print("BOTH_CLASS_ROOT_COUNT="+str(sum(1 for r in root_rows if r["has_both_classes"])))
print("TRAIN_ROOT_COUNT="+str(len(train_roots)))
print("VALIDATION_ROOT_COUNT=1")
print("PACKING_ACTION_PARAMETER_COUNT="+str(len(packing_params)))
print("GEN3_ZERO_WEIGHT_SERIAL_PATH_PRESENT="+str(zero_serial).lower())
print("CPU_BOOTSTRAP_STATUS="+str(bootstrap_result.get("status")))
print("TRAINER_ORDER_CLASSIFICATION="+trainer_order_classification)
print("TRAINER_GPU_BEFORE_BOOTSTRAP="+str(trainer_gpu_before_bootstrap).lower())
print("DEDICATED_WARMUP_TRAINABLE_SCOPE=packing_action_*_only")
print("HISTORICAL_REPLAY_USED=false")
print("PROMOTION_ALLOWED=false")
print("ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false")
PY

if [ "$rc" -ne 0 ]; then
    fail 120 "R9F_C0_DEDICATED_WARMUP_CONTRACT_AUDIT_FAILED"
fi

getf() {
    "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C0_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "DATASET_RECORD_COUNT=$(getf dataset_record_count)"
echo "DATASET_LABEL_COUNT=$(getf dataset_label_count)"
echo "TRAIN_ROOTS=$(getf dedicated_warmup_split)"
echo "PACKING_ACTION_PARAMETER_COUNT=$(getf packing_action_parameter_count)"
echo "GEN3_ZERO_WEIGHT_SERIAL_PATH_PRESENT=$(getf gen3_zero_weight_serial_path_present)"
echo "TRAINER_ORDER_CLASSIFICATION=$(getf trainer_order_classification)"
echo "TRAINER_GPU_BEFORE_BOOTSTRAP=$(getf trainer_gpu_before_bootstrap)"
echo 'DEDICATED_WARMUP_TRAINABLE_SCOPE=packing_action_*_only'
echo 'HISTORICAL_REPLAY_USED=false'
echo 'PROMOTION_ALLOWED=false'
echo 'ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo 'NEXT=120F30E_R9F_C1_INSTALL_DEDICATED_PACKING_ACTION_WARMUP_CANARY_RUNNER'
