#!/usr/bin/env bash
set -uo pipefail

# Exact R9E_R2A contract:
#   ON_DEMAND_RUNTIME_PACKING = "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS"
# R9E_R3 imports the constant from policy_action_mask_authority.py rather than
# hard-coding a guessed semantics literal. All other model/evidence/gradient
# checks remain the same as R9E_R2.
#
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

R9D_R1="$LOG_ROOT/120F30E_R9D_R1_bootstrap_predicate_repair.json"
R5="$LOG_ROOT/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
R6="$LOG_ROOT/120F30E_R6_exact_gen3_rank_of_feasible_2Q.json"

ROOT_ID="1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b"
CONTEXT_ID="fbe21576ada8925839af5999906e9d961e071bc42fa59aa921390882badda93b"
GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
MODULE_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
MASK_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
HIST_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"

CACHE_ROOT="$PROJECT/cache/packing_feasibility_supervision_datasets"
REPORT="$LOG_ROOT/120F30E_R9E_R3_ondemand_action_view_gradient_smoke.json"
DETAILS="$LOG_ROOT/120F30E_R9E_R3_ondemand_action_view_gradient_smoke.txt"
LOG="$LOG_ROOT/120F30E_R9E_R3_ondemand_action_view_gradient_smoke.log"

mkdir -p "$LOG_ROOT" "$CACHE_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9E_R3_STATUS=FAIL"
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
CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$R9D_R1" "$R5" "$R6" "$ROOT_ID" "$CONTEXT_ID" "$GEN3_SHA" \
"$MODULE_SHA" "$TRAINER_SHA" "$MODEL_SHA" "$MASK_AUTHORITY_SHA" "$HIST_REPLAY_SHA" \
"$CONTEXT" "$VERIFIED" "$PACKING_ROOTS" "$PACKING_FEATURES" "$FIELD" "$SCAFFOLD_ROOT" \
"$CACHE_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations
import copy, hashlib, importlib.util, inspect, json, math, sys
from pathlib import Path
from typing import Any
import torch

project=Path(sys.argv[1]); r9d_path=Path(sys.argv[2]); r5_path=Path(sys.argv[3]); r6_path=Path(sys.argv[4])
root_id=sys.argv[5]; context_id=sys.argv[6]; gen3_sha=sys.argv[7]
module_sha,trainer_sha,model_sha,mask_authority_sha,hist_replay_sha=sys.argv[8:13]
context_path=Path(sys.argv[13]); verified_path=Path(sys.argv[14]); packing_roots_path=Path(sys.argv[15])
packing_features_path=Path(sys.argv[16]); field_path=Path(sys.argv[17]); scaffold_root=Path(sys.argv[18])
cache_root=Path(sys.argv[19]); report_path=Path(sys.argv[20]); details_path=Path(sys.argv[21])

from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork, collate_packing_policy_value_inputs, load_real_packing_policy_value_samples
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)
from foldbindrl.training.packing_feasibility_supervision import (
    PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,
    PACKING_FEASIBILITY_TARGET_SOURCE,
    bootstrap_zero_packing_action_branch_,
    packing_action_branch_has_zero_weight_serial_path,
    packing_feasibility_auxiliary_loss,
    validate_packing_feasibility_supervision_dataset,
)

AA20="ACDEFGHIKLMNPQRSTVWY"
AA_TO_INDEX={aa:i for i,aa in enumerate(AA20)}

def sha_file(p:Path)->str:
    h=hashlib.sha256()
    with p.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""): h.update(chunk)
    return h.hexdigest()

def is_sha(v:Any)->bool:
    if not isinstance(v,str) or len(v)!=64: return False
    try: int(v,16); return True
    except ValueError: return False

def canonical(o:Any)->bytes:
    return (json.dumps(o,ensure_ascii=False,sort_keys=True,separators=(",",":"))+"\n").encode()

def semantic_sha(o:Any)->str: return hashlib.sha256(canonical(o)).hexdigest()

for label,p in (("R9D_R1",r9d_path),("R5",r5_path),("R6",r6_path)):
    if not p.is_file(): raise SystemExit(f"{label}_REPORT_MISSING")
r9d=json.loads(r9d_path.read_text()); r5=json.loads(r5_path.read_text()); r6=json.loads(r6_path.read_text())
if r9d.get("status")!="PASS": raise SystemExit("R9D_R1_NOT_PASS")
if r5.get("status")!="PASS" or r6.get("status")!="PASS": raise SystemExit("R5_OR_R6_NOT_PASS")
if r5.get("root_id")!=root_id or r5.get("context_id")!=context_id: raise SystemExit("R5_ROOT_OR_CONTEXT_DIFFERS")

module_path=project/"src/foldbindrl/training/packing_feasibility_supervision.py"
trainer_path=project/"scripts/run/train_mcts_policy_value_gpu3.py"
model_path=project/"src/foldbindrl/model/packing_aware_policy_value.py"
mask_path=project/"src/foldbindrl/training/policy_action_mask_authority.py"
gen3_path=project/"checkpoints/mcts_policy_value"/f"{gen3_sha}.pt"
hist_replay=project/"cache/cumulative_mcts_rl_replay_datasets"/f"{hist_replay_sha}.json"

for label,p,e in (
    ("R9D_MODULE",module_path,module_sha),("TRAINER",trainer_path,trainer_sha),("MODEL",model_path,model_sha),
    ("MASK_AUTHORITY",mask_path,mask_authority_sha),("GEN3",gen3_path,gen3_sha),("HIST_REPLAY",hist_replay,hist_replay_sha),
):
    if not p.is_file() or sha_file(p)!=e: raise SystemExit(f"{label}_SHA_DIFFERS")

if ON_DEMAND_RUNTIME_PACKING != "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS":
    raise SystemExit(
        "ON_DEMAND_RUNTIME_PACKING_LITERAL_DIFFERS:"
        f"{ON_DEMAND_RUNTIME_PACKING!r}"
    )

actions=r5.get("actions")
if not isinstance(actions,list): raise SystemExit("R5_ACTIONS_MISSING")
by_action={str(x.get("action")):copy.deepcopy(x) for x in actions}
if set(by_action)!={"2:Q","6:R"}: raise SystemExit("R5_ACTION_SET_DIFFERS")
two_q,six_r=by_action["2:Q"],by_action["6:R"]
for row,pos,aa,feas,reason in (
    (two_q,2,"Q",True,"PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"),
    (six_r,6,"R",False,"REJECT_PROPOSED_ROTAMER_GEOMETRY"),
):
    if row.get("position")!=pos or row.get("amino_acid")!=aa: raise SystemExit(f"R5_ACTION_IDENTITY_DIFFERS:{pos}:{aa}")
    if row.get("feasible") is not feas or row.get("reason")!=reason: raise SystemExit(f"R5_DECISION_DIFFERS:{pos}:{aa}")
    if not is_sha(row.get("decision_fingerprint")) or not is_sha(row.get("request_fingerprint")):
        raise SystemExit(f"R5_FINGERPRINT_INVALID:{pos}:{aa}")

samples=load_real_packing_policy_value_samples(
    context_artifact=context_path, verified_context_artifact=verified_path,
    packing_seed_root_artifact=packing_roots_path, packing_feature_artifact=packing_features_path,
    field_artifact=field_path, scaffold_root=scaffold_root,
)
sample_by_root={str(x.base.root_id):x for x in samples}
raw_sample=sample_by_root.get(root_id)
if raw_sample is None: raise SystemExit("EXACT_ROOT_SAMPLE_NOT_RESOLVABLE")
if str(raw_sample.base.context_id)!=context_id: raise SystemExit("RAW_SAMPLE_CONTEXT_DIFFERS")
packing_fp=str(raw_sample.packing_feature_fingerprint)
if not is_sha(packing_fp): raise SystemExit("RAW_SAMPLE_PACKING_FINGERPRINT_INVALID")
raw_view=getattr(raw_sample,"policy_action_view_fingerprint",None)

spec=importlib.util.spec_from_file_location("r9e_r2_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec); spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"): raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")
sig=str(inspect.signature(trainer._record_sample))
src=inspect.getsource(trainer._record_sample)

synthetic_record={
    "root_id":root_id,
    "packing_feature_fingerprint":packing_fp,
    "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
}
try:
    adapted=trainer._record_sample(synthetic_record,sample_by_root)
except Exception as exc:
    raise SystemExit(f"ON_DEMAND_RECORD_ADAPTER_FAILED:{type(exc).__name__}:{exc}") from exc

if str(adapted.base.root_id)!=root_id: raise SystemExit("ADAPTED_ROOT_DIFFERS")
if str(adapted.packing_feature_fingerprint)!=packing_fp: raise SystemExit("ADAPTER_CHANGED_PACKING_FINGERPRINT")
policy_view_fp=getattr(adapted,"policy_action_view_fingerprint",None)
if not is_sha(policy_view_fp): raise SystemExit(f"ADAPTED_POLICY_ACTION_VIEW_FINGERPRINT_INVALID:{policy_view_fp!r}")
if getattr(adapted,"proposal_action_mask",None) is None: raise SystemExit("ADAPTED_PROPOSAL_MASK_MISSING")
if getattr(adapted,"packing_features_current",None) is None: raise SystemExit("ADAPTED_PACKING_FEATURES_CURRENT_MISSING")

two_q_index=AA_TO_INDEX["Q"]; six_r_index=AA_TO_INDEX["R"]
labels=[]
for row,idx in ((two_q,two_q_index),(six_r,six_r_index)):
    labels.append({
        "position":int(row["position"]),"amino_acid_index":idx,"amino_acid":row["amino_acid"],
        "feasible":bool(row["feasible"]),"reason":row["reason"],
        "provider_evidence_fingerprint":row["decision_fingerprint"],
        "provider_decision_fingerprint":row["decision_fingerprint"],
        "provider_request_fingerprint":row["request_fingerprint"],
        "provider_id":row["provider_id"],"evaluated_candidate_count":int(row["evaluated_candidate_count"]),
        "packing_fingerprints":list(row["packing_fingerprints"]),
        "target_source":PACKING_FEASIBILITY_TARGET_SOURCE,
        "provenance_authority":"120F30E_R5_EXACT_REAL_TARGETED_PROVIDER_DECISION_RECORD",
    })

record_core={"root_id":root_id,"context_id":context_id,"packing_feature_fingerprint":packing_fp,
             "policy_action_view_fingerprint":policy_view_fp,"labels":labels}
record={**record_core,"record_fingerprint":semantic_sha({"contract":"packing-feasibility-supervision-record-v1",**record_core})}
dataset={
    "contract":PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,"status":"PASS","target_id":"pdl1_generic_v1",
    "record_count":1,"label_count":2,"positive_label_count":1,"negative_label_count":1,"records":[record],
    "config":{"seed":20260815,"source_stage":"120F30E_R9E_R3","policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
              "provider_evidence_policy":"R5_REAL_EVALUATED_PROVIDER_DECISIONS_ONLY_NO_UNEVALUATED_NEGATIVES",
              "action_control_set":["2:Q","6:R"],"maximum_candidates_per_amino_acid":8,"cumulative_probability":0.95},
}
validate_packing_feasibility_supervision_dataset(dataset)
db=canonical(dataset); dsha=hashlib.sha256(db).hexdigest(); dpath=cache_root/f"{dsha}.json"
if dpath.exists() and dpath.read_bytes()!=db: raise SystemExit("FEASIBILITY_DATASET_COLLISION")
if not dpath.exists(): dpath.write_bytes(db)
if sha_file(dpath)!=dsha: raise SystemExit("FEASIBILITY_DATASET_ROUNDTRIP_DIFFERS")

payload=torch.load(gen3_path,map_location="cpu")
model=PackingAwarePolicyValueNetwork(); model.load_state_dict(payload["model_state_dict"],strict=True)
if not packing_action_branch_has_zero_weight_serial_path(model): raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_FOUND")
bootstrap=bootstrap_zero_packing_action_branch_(model,seed=20260815,output_scale=1e-3)
if bootstrap["status"]!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH": raise SystemExit("SAFE_BOOTSTRAP_DID_NOT_TRIGGER")

batch=collate_packing_policy_value_inputs([adapted]).to(torch.device("cpu"))
out=model(batch)
for pos,idx,name in ((2,two_q_index,"2:Q"),(6,six_r_index,"6:R")):
    if not bool(out["effective_action_mask"][0,pos,idx].item()):
        raise SystemExit(f"CONTROL_OUTSIDE_ADAPTED_EFFECTIVE_MASK:{name}")

loss,n,posn,negn=packing_feasibility_auxiliary_loss(
    out,[{"root_id":root_id,"packing_feature_fingerprint":packing_fp}],{root_id:record}
)
if (n,posn,negn)!=(2,1,1): raise SystemExit("AUXILIARY_LABEL_COUNTS_DIFFER")
model.zero_grad(set_to_none=True); loss.backward()

grad_rows=[]; useful=0
for name,p in model.named_parameters():
    if "packing_action" not in name.lower(): continue
    g=p.grad; nz=0 if g is None else int(torch.count_nonzero(g).item())
    l2=0.0 if g is None else float(torch.linalg.vector_norm(g).item())
    grad_rows.append({"name":name,"gradient_nonzero_count":nz,"gradient_l2":l2})
    if name.endswith(".weight") and nz>0: useful+=1
if useful<1: raise SystemExit("NO_USEFUL_PACKING_ACTION_WEIGHT_RECEIVED_GRADIENT")

fb=float(out["raw_packing_policy_delta"][0,2,two_q_index].detach().item())
rb=float(out["raw_packing_policy_delta"][0,6,six_r_index].detach().item())
mb=fb-rb
params=[p for name,p in model.named_parameters() if "packing_action" in name.lower() and p.requires_grad]
opt=torch.optim.SGD(params,lr=1e-2); opt.step()
with torch.no_grad(): out2=model(batch)
fa=float(out2["raw_packing_policy_delta"][0,2,two_q_index].item())
ra=float(out2["raw_packing_policy_delta"][0,6,six_r_index].item())
ma=fa-ra
if not math.isfinite(mb) or not math.isfinite(ma): raise SystemExit("NONFINITE_MARGIN")
if ma<=mb: raise SystemExit(f"FEASIBILITY_MARGIN_DID_NOT_IMPROVE:{mb}:{ma}")

for label,p,e in (
    ("R9D_MODULE",module_path,module_sha),("TRAINER",trainer_path,trainer_sha),("MODEL",model_path,model_sha),
    ("MASK_AUTHORITY",mask_path,mask_authority_sha),("GEN3",gen3_path,gen3_sha),("HIST_REPLAY",hist_replay,hist_replay_sha),
):
    if sha_file(p)!=e: raise SystemExit(f"{label}_CHANGED")

report={
    "stage":"120F30E_R9E_R3","status":"PASS",
    "classification":"RECORD_LEVEL_ON_DEMAND_ACTION_VIEW_RESOLVED_AND_REAL_PROVIDER_FEASIBILITY_GRADIENT_DIRECTION_CONFIRMED",
    "root_id":root_id,"context_id":context_id,
    "raw_sample_policy_action_view_fingerprint":raw_view,
    "adapted_policy_action_view_fingerprint":policy_view_fp,
    "record_sample_signature":sig,"record_sample_source":src,
    "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
    "dataset_sha256":dsha,"dataset_path":str(dpath),"dataset_record_count":1,"dataset_label_count":2,
    "auxiliary_loss":float(loss.detach().item()),
    "useful_packing_action_weight_nonzero_gradient_count":useful,
    "gradient_rows":grad_rows,
    "feasible_minus_rejected_margin_before":mb,
    "feasible_minus_rejected_margin_after_one_step":ma,
    "margin_improvement":ma-mb,
    "source_modified":False,"checkpoint_modified":False,"historical_replay_modified":False,
    "gpu_used":False,"provider_called":False,"mcts_used":False,"training_started":False,
    "next_stage":"120F30E_R9F_BUILD_BOUNDED_MULTIROOT_FEASIBILITY_CORPUS_AND_GPU3_PACKING_ACTION_WARMUP_CANARY",
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n")
details_path.write_text(
    "\n".join([
        "F30E_R9E_R3 RECORD-LEVEL ON_DEMAND ACTION VIEW + CPU GRADIENT SMOKE",
        f"RAW_VIEW={raw_view!r}",f"ADAPTED_VIEW={policy_view_fp}",f"RECORD_SAMPLE_SIGNATURE={sig}",
        f"DATASET_SHA256={dsha}",f"AUXILIARY_LOSS={float(loss.detach().item())}",
        f"USEFUL_WEIGHT_GRADIENT_COUNT={useful}",f"MARGIN_BEFORE={mb}",f"MARGIN_AFTER={ma}",
        f"MARGIN_IMPROVEMENT={ma-mb}",
    ])+"\n"
)
print("RECORD_LEVEL_ON_DEMAND_ACTION_VIEW_RESOLVED=true")
print("ADAPTED_POLICY_ACTION_VIEW_FINGERPRINT="+policy_view_fp)
print("FEASIBILITY_DATASET_SHA256="+dsha)
print("FEASIBILITY_DATASET_PATH="+str(dpath))
print("AUXILIARY_LOSS="+str(float(loss.detach().item())))
print("USEFUL_PACKING_ACTION_WEIGHT_NONZERO_GRADIENT_COUNT="+str(useful))
print("MARGIN_IMPROVEMENT="+str(ma-mb))
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R9E_R3_ONDEMAND_ACTION_VIEW_OR_GRADIENT_SMOKE_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
print(json.load(open(sys.argv[1]))[sys.argv[2]])
PY
}

echo 'STAGE_120F30E_R9E_R3_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo 'RECORD_LEVEL_ON_DEMAND_ACTION_VIEW_RESOLVED=true'
echo 'POLICY_ACTION_MASK_SEMANTICS=ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS'
echo "ADAPTED_POLICY_ACTION_VIEW_FINGERPRINT=$(getf adapted_policy_action_view_fingerprint)"
echo "FEASIBILITY_DATASET_SHA256=$(getf dataset_sha256)"
echo "FEASIBILITY_DATASET_PATH=$(getf dataset_path)"
echo "AUXILIARY_LOSS=$(getf auxiliary_loss)"
echo "USEFUL_PACKING_ACTION_WEIGHT_NONZERO_GRADIENT_COUNT=$(getf useful_packing_action_weight_nonzero_gradient_count)"
echo "MARGIN_IMPROVEMENT=$(getf margin_improvement)"
echo 'GEN3_CHECKPOINT_UNCHANGED=true'
echo 'HISTORICAL_REPLAY_MODIFIED=false'
echo 'SOURCE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
