#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3
#
# Independent READ-ONLY audit of the C2C packing-action warmup candidate.
#
# Goals:
#   1) Verify candidate provenance and content addressing.
#   2) Strict-load Gen3 parent and candidate with identical model schema.
#   3) Prove only packing_action_* parameters changed.
#   4) Reconstruct the exact 3-root real-provider supervision samples.
#   5) Compare Gen3 vs candidate raw_packing_policy_delta on every labeled
#      feasible/rejected action.
#   6) Run packing_features_current ON/OFF ablation for both models.
#   7) Re-audit the original control root:
#          2:Q = real feasible
#          6:R = real geometry rejected
#      and quantify branch-induced rank/margin correction.
#
# No GPU, provider, MCTS, terminal evaluation, backup, training, source edits,
# replay edits, checkpoint edits, registry edits, or promotion.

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
C2C_REPORT="$LOG_ROOT/120F30E_R9F_C2C_packing_action_warmup_lr1e4_gpu3.json"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"

EXPECTED_RUNNER_SHA="788b94e10f8725764c031cb0a77989da15551c8c0716146980156f2a520c89a2"
EXPECTED_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_CANDIDATE_SHA="15ea3d120d365d91fc03a714a4767ae6f030ce33bb7365a69c9aa7a86e61baa0"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_C2C_REPORT_SHA="5d526b17da1de4d210653f342cb543f6ffe8198ea431709da701c1a0dd6d732f"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

CONTROL_ROOT="1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b"

REPORT="$LOG_ROOT/120F30E_R9F_C3_independent_warmup_candidate_controls_and_branch_effect.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_independent_warmup_candidate_controls_and_branch_effect.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_independent_warmup_candidate_controls_and_branch_effect.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_STATUS=FAIL"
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
"$RUNNER" "$DATASET" "$GEN3" "$CANDIDATE" "$PACKING_ROOTS" "$PACKING_FEATURES" \
"$RUNTIME" "$TRAINER" "$C2C_REPORT" "$REGISTRY" "$CONTROL_ROOT" \
"$EXPECTED_RUNNER_SHA" "$EXPECTED_DATASET_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_CANDIDATE_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_TRAINER_SHA" \
"$EXPECTED_C2C_REPORT_SHA" "$EXPECTED_REGISTRY_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import dataclasses
import hashlib
import importlib.util
import json
import sys
from pathlib import Path
from typing import Any

import torch

runner_path=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
gen3_path=Path(sys.argv[3]).resolve()
candidate_path=Path(sys.argv[4]).resolve()
packing_roots_path=Path(sys.argv[5]).resolve()
packing_features_path=Path(sys.argv[6]).resolve()
runtime_path=Path(sys.argv[7]).resolve()
trainer_path=Path(sys.argv[8]).resolve()
c2c_path=Path(sys.argv[9]).resolve()
registry_path=Path(sys.argv[10]).resolve()
control_root=sys.argv[11]

expected_runner=sys.argv[12]
expected_dataset=sys.argv[13]
expected_gen3=sys.argv[14]
expected_candidate=sys.argv[15]
expected_roots=sys.argv[16]
expected_features=sys.argv[17]
expected_trainer=sys.argv[18]
expected_c2c=sys.argv[19]
expected_registry=sys.argv[20]

report_path=Path(sys.argv[21]).resolve()
details_path=Path(sys.argv[22]).resolve()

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
    ("C2C_REPORT",c2c_path,expected_c2c),
    ("REGISTRY",registry_path,expected_registry),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    observed=sha(path)
    if observed!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{observed}:expected={expected}")

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

spec=importlib.util.spec_from_file_location("r9f_c3_runner",runner_path)
runner=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(runner)

c2c=json.loads(c2c_path.read_text(encoding="utf-8"))
if c2c.get("status")!="PASS":
    raise SystemExit("C2C_NOT_PASS")
if c2c.get("classification")!="DEDICATED_PACKING_ACTION_GPU3_WARMUP_CANARY_PASS":
    raise SystemExit("C2C_CLASSIFICATION_DIFFERS")
if c2c.get("candidate_checkpoint_sha256")!=expected_candidate:
    raise SystemExit("C2C_CANDIDATE_SHA_DIFFERS")
if c2c.get("active_checkpoint_update_allowed") is not False:
    raise SystemExit("C2C_ACTIVE_UPDATE_AUTHORITY_DIFFERS")
if c2c.get("promotion_allowed") is not False:
    raise SystemExit("C2C_PROMOTION_AUTHORITY_DIFFERS")

dataset,supervision,adapted,batch_rows=runner._build_samples(
    dataset_path=dataset_path,
    runtime_path=runtime_path,
    packing_roots_path=packing_roots_path,
    packing_features_path=packing_features_path,
    trainer_path=trainer_path,
)

parent_payload=torch.load(gen3_path,map_location="cpu",weights_only=False)
candidate_payload=torch.load(candidate_path,map_location="cpu",weights_only=False)

if candidate_payload.get("contract")!="packing-action-feasibility-warmup-candidate-v1":
    raise SystemExit("CANDIDATE_CONTRACT_DIFFERS")
if candidate_payload.get("parent_checkpoint_sha256")!=expected_gen3:
    raise SystemExit("CANDIDATE_PARENT_SHA_DIFFERS")

warmup_meta=candidate_payload.get("warmup_metadata")
if not isinstance(warmup_meta,dict):
    raise SystemExit("CANDIDATE_WARMUP_METADATA_MISSING")
if warmup_meta.get("dataset_sha256")!=expected_dataset:
    raise SystemExit("CANDIDATE_DATASET_SHA_DIFFERS")
if warmup_meta.get("canary_pass") is not True:
    raise SystemExit("CANDIDATE_CANARY_PASS_MISSING")
if warmup_meta.get("active_checkpoint_update_allowed") is not False:
    raise SystemExit("CANDIDATE_ACTIVE_UPDATE_AUTHORITY_DIFFERS")
if warmup_meta.get("promotion_allowed") is not False:
    raise SystemExit("CANDIDATE_PROMOTION_AUTHORITY_DIFFERS")

parent_state=parent_payload["model_state_dict"]
candidate_state=candidate_payload["model_state_dict"]
if set(parent_state)!=set(candidate_state):
    raise SystemExit("CANDIDATE_STATE_DICT_SCHEMA_DIFFERS")

changed=[]
nonpacking_changed=[]
packing_changed=[]
for name in sorted(parent_state):
    if not torch.equal(parent_state[name].cpu(),candidate_state[name].cpu()):
        changed.append(name)
        if "packing_action" in name.lower():
            packing_changed.append(name)
        else:
            nonpacking_changed.append(name)

if nonpacking_changed:
    raise SystemExit(
        "NON_PACKING_PARAMETER_CHANGED:"
        + json.dumps(nonpacking_changed)
    )
if len(packing_changed)!=8:
    raise SystemExit(
        f"PACKING_ACTION_CHANGED_PARAMETER_COUNT_DIFFERS:{len(packing_changed)}"
    )

parent_model=runner.PackingAwarePolicyValueNetwork()
candidate_model=runner.PackingAwarePolicyValueNetwork()
parent_model.load_state_dict(parent_state,strict=True)
candidate_model.load_state_dict(candidate_state,strict=True)
parent_model.eval()
candidate_model.eval()

ALL_ROOTS=tuple(runner.TRAIN_ROOTS)+tuple(runner.VALID_ROOTS)
if control_root not in ALL_ROOTS:
    raise SystemExit("CONTROL_ROOT_NOT_IN_CORPUS")

def batch_for(root_id):
    return runner._make_batch(
        (root_id,),
        adapted,
        torch.device("cpu"),
    )

def batch_with_packing_current(batch,flag:bool):
    value=torch.tensor(
        [bool(flag)],
        dtype=torch.bool,
        device=batch.packing_features_current.device,
    )
    if dataclasses.is_dataclass(batch):
        return dataclasses.replace(batch,packing_features_current=value)
    clone=copy.copy(batch)
    try:
        setattr(clone,"packing_features_current",value)
    except Exception as error:
        raise SystemExit(
            "PACKING_CURRENT_ABLATION_INPUT_NOT_REPLACEABLE:"
            + repr(error)
        )
    return clone

def infer(model,root_id,packing_current:bool):
    batch=batch_for(root_id)
    batch=batch_with_packing_current(batch,packing_current)
    with torch.no_grad():
        output=model(batch)
    required=(
        "raw_packing_policy_delta",
        "packing_policy_delta",
        "policy_logits",
        "effective_action_mask",
        "packing_features_current",
    )
    for key in required:
        if output.get(key) is None:
            raise SystemExit(f"MODEL_OUTPUT_MISSING:{key}")
    return output

def rank_in_effective(logits,mask,pos,aa):
    row=logits[0].detach().cpu()
    legal=mask[0].detach().cpu().bool()
    if not bool(legal[pos,aa].item()):
        raise SystemExit(f"LABELED_ACTION_OUTSIDE_EFFECTIVE_MASK:{pos}:{aa}")
    target=float(row[pos,aa].item())
    values=row[legal]
    # Competition rank: 1 + strictly greater logits.
    rank=1+int(torch.sum(values>target).item())
    return rank,target,int(values.numel())

def action_metrics(model,root_id,packing_current):
    output=infer(model,root_id,packing_current)
    raw=output["raw_packing_policy_delta"]
    packed=output["packing_policy_delta"]
    logits=output["policy_logits"]
    mask=output["effective_action_mask"]
    rows=[]
    for label in supervision[root_id]["labels"]:
        pos=int(label["position"])
        aa=int(label["amino_acid_index"])
        rank,logit,domain_count=rank_in_effective(logits,mask,pos,aa)
        rows.append({
            "position":pos,
            "amino_acid_index":aa,
            "amino_acid":label.get("amino_acid"),
            "feasible":bool(label["feasible"]),
            "reason":label["reason"],
            "raw_packing_policy_delta":float(raw[0,pos,aa].item()),
            "packing_policy_delta":float(packed[0,pos,aa].item()),
            "full_policy_logit":logit,
            "effective_domain_rank":rank,
            "effective_domain_action_count":domain_count,
        })
    return rows

def summarize(rows):
    pos=[r for r in rows if r["feasible"]]
    neg=[r for r in rows if not r["feasible"]]
    if not pos or not neg:
        raise SystemExit("ROOT_LACKS_BOTH_CLASSES")
    mean_pos_raw=sum(r["raw_packing_policy_delta"] for r in pos)/len(pos)
    mean_neg_raw=sum(r["raw_packing_policy_delta"] for r in neg)/len(neg)
    mean_pos_policy=sum(r["full_policy_logit"] for r in pos)/len(pos)
    mean_neg_policy=sum(r["full_policy_logit"] for r in neg)/len(neg)
    return {
        "mean_feasible_raw_packing_delta":mean_pos_raw,
        "mean_rejected_raw_packing_delta":mean_neg_raw,
        "raw_packing_margin":mean_pos_raw-mean_neg_raw,
        "mean_feasible_policy_logit":mean_pos_policy,
        "mean_rejected_policy_logit":mean_neg_policy,
        "policy_logit_margin":mean_pos_policy-mean_neg_policy,
    }

audit={}
for root_id in ALL_ROOTS:
    parent_on=action_metrics(parent_model,root_id,True)
    parent_off=action_metrics(parent_model,root_id,False)
    candidate_on=action_metrics(candidate_model,root_id,True)
    candidate_off=action_metrics(candidate_model,root_id,False)

    p_on_s=summarize(parent_on)
    p_off_s=summarize(parent_off)
    c_on_s=summarize(candidate_on)
    c_off_s=summarize(candidate_off)

    audit[root_id]={
        "parent_on":parent_on,
        "parent_off":parent_off,
        "candidate_on":candidate_on,
        "candidate_off":candidate_off,
        "parent_on_summary":p_on_s,
        "parent_off_summary":p_off_s,
        "candidate_on_summary":c_on_s,
        "candidate_off_summary":c_off_s,
        "candidate_vs_parent_raw_margin_change":
            c_on_s["raw_packing_margin"]-p_on_s["raw_packing_margin"],
        "candidate_branch_on_minus_off_policy_margin":
            c_on_s["policy_logit_margin"]-c_off_s["policy_logit_margin"],
        "parent_branch_on_minus_off_policy_margin":
            p_on_s["policy_logit_margin"]-p_off_s["policy_logit_margin"],
    }

# Original R5/R6/R7 control: 2:Q feasible, 6:R rejected.
control=audit[control_root]
control_parent={f"{r['position']}:{r['amino_acid']}":r for r in control["parent_on"]}
control_candidate={f"{r['position']}:{r['amino_acid']}":r for r in control["candidate_on"]}
control_candidate_off={f"{r['position']}:{r['amino_acid']}":r for r in control["candidate_off"]}

if set(control_parent)!={"2:Q","6:R"}:
    raise SystemExit(
        "CONTROL_ACTION_SET_DIFFERS:"
        + json.dumps(sorted(control_parent))
    )
if control_parent["2:Q"]["feasible"] is not True:
    raise SystemExit("CONTROL_2Q_NOT_FEASIBLE")
if control_parent["6:R"]["feasible"] is not False:
    raise SystemExit("CONTROL_6R_NOT_REJECTED")

parent_control_raw_margin=(
    control_parent["2:Q"]["raw_packing_policy_delta"]
    - control_parent["6:R"]["raw_packing_policy_delta"]
)
candidate_control_raw_margin=(
    control_candidate["2:Q"]["raw_packing_policy_delta"]
    - control_candidate["6:R"]["raw_packing_policy_delta"]
)
candidate_control_branch_policy_margin=(
    (
        control_candidate["2:Q"]["full_policy_logit"]
        - control_candidate["6:R"]["full_policy_logit"]
    )
    -
    (
        control_candidate_off["2:Q"]["full_policy_logit"]
        - control_candidate_off["6:R"]["full_policy_logit"]
    )
)

candidate_branch_nonzero=any(
    abs(r["packing_policy_delta"])>1.0e-10
    for root in audit.values()
    for r in root["candidate_on"]
)
parent_branch_effect_max=max(
    abs(r["packing_policy_delta"])
    for root in audit.values()
    for r in root["parent_on"]
)
candidate_branch_effect_max=max(
    abs(r["packing_policy_delta"])
    for root in audit.values()
    for r in root["candidate_on"]
)

roots_with_raw_margin_improvement=sum(
    int(row["candidate_vs_parent_raw_margin_change"]>0.0)
    for row in audit.values()
)
roots_with_positive_candidate_raw_margin=sum(
    int(row["candidate_on_summary"]["raw_packing_margin"]>0.0)
    for row in audit.values()
)

# Strict independent candidate acceptance for proceeding to production trainer
# integration audit. This is NOT model promotion.
criteria={
    "candidate_content_addressed":sha(candidate_path)==expected_candidate,
    "strict_schema_compatible":set(parent_state)==set(candidate_state),
    "only_packing_action_parameters_changed":not nonpacking_changed and len(packing_changed)==8,
    "candidate_branch_nonzero":candidate_branch_nonzero,
    "control_2q_vs_6r_raw_margin_improved":
        candidate_control_raw_margin>parent_control_raw_margin,
    "control_branch_contributes_positive_2q_vs_6r_policy_margin":
        candidate_control_branch_policy_margin>0.0,
    "at_least_two_of_three_roots_raw_margin_improved":
        roots_with_raw_margin_improvement>=2,
    "at_least_two_of_three_roots_candidate_raw_margin_positive":
        roots_with_positive_candidate_raw_margin>=2,
    "active_registry_unchanged":sha(registry_path)==expected_registry,
    "active_gen3_unchanged":sha(gen3_path)==expected_gen3,
}
audit_pass=all(criteria.values())

classification=(
    "WARMUP_CANDIDATE_INDEPENDENT_CONTROL_AND_BRANCH_EFFECT_AUDIT_PASS"
    if audit_pass
    else
    "WARMUP_CANDIDATE_REQUIRES_FURTHER_REPAIR_BEFORE_PRODUCTION_TRAINER_INTEGRATION"
)

report={
    "stage":"120F30E_R9F_C3",
    "status":"PASS" if audit_pass else "NOT_READY",
    "audit_mode":"READ_ONLY_CPU_INDEPENDENT_CANDIDATE_AUDIT",
    "classification":classification,
    "parent_checkpoint_sha256":sha(gen3_path),
    "candidate_checkpoint_sha256":sha(candidate_path),
    "dataset_sha256":sha(dataset_path),
    "registry_sha256":sha(registry_path),
    "changed_parameter_names":changed,
    "packing_action_changed_parameter_names":packing_changed,
    "nonpacking_changed_parameter_names":nonpacking_changed,
    "root_audit":audit,
    "control_root_id":control_root,
    "control_parent_raw_margin_2q_minus_6r":parent_control_raw_margin,
    "control_candidate_raw_margin_2q_minus_6r":candidate_control_raw_margin,
    "control_raw_margin_improvement":
        candidate_control_raw_margin-parent_control_raw_margin,
    "control_candidate_branch_policy_margin_2q_minus_6r":
        candidate_control_branch_policy_margin,
    "parent_branch_effect_max_abs":parent_branch_effect_max,
    "candidate_branch_effect_max_abs":candidate_branch_effect_max,
    "candidate_branch_nonzero":candidate_branch_nonzero,
    "roots_with_raw_margin_improvement":roots_with_raw_margin_improvement,
    "roots_with_positive_candidate_raw_margin":
        roots_with_positive_candidate_raw_margin,
    "criteria":criteria,
    "production_trainer_integration_allowed":audit_pass,
    "promotion_allowed":False,
    "active_checkpoint_update_allowed":False,
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "training_started":False,
    "next_stage":(
        "120F30E_R9F_C4_AUDIT_AND_REPAIR_PRODUCTION_STAGE17_FEASIBILITY_INTEGRATION"
        if audit_pass
        else
        "120F30E_R9F_C3_R1_DIAGNOSE_FAILED_CANDIDATE_CONTROL"
    ),
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3 INDEPENDENT WARMUP CANDIDATE CONTROL + BRANCH EFFECT AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "CRITERIA",
    "-"*118,
    json.dumps(criteria,sort_keys=True,indent=2),
    "",
    "CONTROL ROOT",
    "-"*118,
    f"ROOT_ID={control_root}",
    f"PARENT_RAW_MARGIN_2Q_MINUS_6R={parent_control_raw_margin}",
    f"CANDIDATE_RAW_MARGIN_2Q_MINUS_6R={candidate_control_raw_margin}",
    f"RAW_MARGIN_IMPROVEMENT={candidate_control_raw_margin-parent_control_raw_margin}",
    f"CANDIDATE_BRANCH_POLICY_MARGIN_2Q_MINUS_6R={candidate_control_branch_policy_margin}",
    "",
    "ROOT AUDIT",
    "-"*118,
    json.dumps(audit,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+sha(candidate_path))
print("CHANGED_PARAMETER_COUNT="+str(len(changed)))
print("PACKING_ACTION_CHANGED_PARAMETER_COUNT="+str(len(packing_changed)))
print("NONPACKING_CHANGED_PARAMETER_COUNT="+str(len(nonpacking_changed)))
print("PARENT_BRANCH_EFFECT_MAX_ABS="+str(parent_branch_effect_max))
print("CANDIDATE_BRANCH_EFFECT_MAX_ABS="+str(candidate_branch_effect_max))
print("CANDIDATE_BRANCH_NONZERO="+str(candidate_branch_nonzero).lower())
print("CONTROL_PARENT_RAW_MARGIN_2Q_MINUS_6R="+str(parent_control_raw_margin))
print("CONTROL_CANDIDATE_RAW_MARGIN_2Q_MINUS_6R="+str(candidate_control_raw_margin))
print("CONTROL_RAW_MARGIN_IMPROVEMENT="+str(candidate_control_raw_margin-parent_control_raw_margin))
print("CONTROL_CANDIDATE_BRANCH_POLICY_MARGIN_2Q_MINUS_6R="+str(candidate_control_branch_policy_margin))
print("ROOTS_WITH_RAW_MARGIN_IMPROVEMENT="+str(roots_with_raw_margin_improvement))
print("ROOTS_WITH_POSITIVE_CANDIDATE_RAW_MARGIN="+str(roots_with_positive_candidate_raw_margin))
print("CRITERIA="+json.dumps(criteria,sort_keys=True))
print("PRODUCTION_TRAINER_INTEGRATION_ALLOWED="+str(audit_pass).lower())
print("PROMOTION_ALLOWED=false")
print("ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("TRAINING_STARTED=false")
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_INDEPENDENT_CANDIDATE_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo "STAGE_120F30E_R9F_C3_STATUS=$(getf status)"
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE_CHECKPOINT_SHA256=$(getf candidate_checkpoint_sha256)"
echo "PACKING_ACTION_CHANGED_PARAMETER_NAMES=$(getf packing_action_changed_parameter_names)"
echo "NONPACKING_CHANGED_PARAMETER_NAMES=$(getf nonpacking_changed_parameter_names)"
echo "PARENT_BRANCH_EFFECT_MAX_ABS=$(getf parent_branch_effect_max_abs)"
echo "CANDIDATE_BRANCH_EFFECT_MAX_ABS=$(getf candidate_branch_effect_max_abs)"
echo "CONTROL_PARENT_RAW_MARGIN_2Q_MINUS_6R=$(getf control_parent_raw_margin_2q_minus_6r)"
echo "CONTROL_CANDIDATE_RAW_MARGIN_2Q_MINUS_6R=$(getf control_candidate_raw_margin_2q_minus_6r)"
echo "CONTROL_RAW_MARGIN_IMPROVEMENT=$(getf control_raw_margin_improvement)"
echo "CONTROL_CANDIDATE_BRANCH_POLICY_MARGIN_2Q_MINUS_6R=$(getf control_candidate_branch_policy_margin_2q_minus_6r)"
echo "ROOTS_WITH_RAW_MARGIN_IMPROVEMENT=$(getf roots_with_raw_margin_improvement)"
echo "ROOTS_WITH_POSITIVE_CANDIDATE_RAW_MARGIN=$(getf roots_with_positive_candidate_raw_margin)"
echo "CRITERIA=$(getf criteria)"
echo "PRODUCTION_TRAINER_INTEGRATION_ALLOWED=$(getf production_trainer_integration_allowed)"
echo 'PROMOTION_ALLOWED=false'
echo 'ACTIVE_CHECKPOINT_UPDATE_ALLOWED=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
