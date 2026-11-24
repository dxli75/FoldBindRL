#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R7
#
# Independent CPU audit of the R6_R1 weighted geometry-only SGD candidate.
#
# Candidate:
#   5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd.pt
#
# This audit DOES NOT trust R6_R1 reported metrics. It independently:
#   - verifies candidate content SHA and parent Gen3 identity;
#   - reconstructs the exact Gen3 -> CPU bootstrap baseline;
#   - verifies parameter-diff scope against that baseline;
#   - independently reconstructs real root samples and reason-stratified labels;
#   - recomputes TRAIN and HELDOUT BCE + feasible-vs-geometry margin;
#   - checks original root1 PASS-vs-GEOMETRY control;
#   - verifies active checkpoint / registry / replay ledger / Wave2 remain frozen.
#
# No GPU, optimizer step, provider, MCTS, terminal evaluation, backup,
# source write, runner write, checkpoint promotion, registry/replay/ledger/Wave2
# mutation, or Stage17.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/f0c4c361ef7f3f7eed43d9be5667ce866e022b463ca99fbc06545533236261e0.json"
R3_REPORT="$LOG_ROOT/120F30E_R9F_C3_R3_reason_stratified_geometry_supervision_and_pareto_split.json"
R4A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R4A_weighted_geometry_optimizer_direction.json"
R6A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R6A_R1_sgd_float32_parameter_update_resolution.json"
R6B_REPORT="$LOG_ROOT/120F30E_R9F_C3_R6B_repair_sgd_runner_numerical_change_validator.json"
R6R1_REPORT="$LOG_ROOT/120F30E_R9F_C3_R6_R1_weighted_geometry_only_sgd_gpu3_warmup_canary.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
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
EXPECTED_SGD_RUNNER_SHA="3016c2a0e054ec7d6145b0aa7bac587ae6ef3a55b0d334c8e30aa2bc8c7c247a"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R7_STATUS=FAIL"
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
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" "$DATASET" \
"$R3_REPORT" "$R4A_REPORT" "$R6A_REPORT" "$R6B_REPORT" "$R6R1_REPORT" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$FEAS" "$MASK" "$TRAINER" \
"$BASE_RUNNER" "$SGD_RUNNER" "$GEN3" "$REGISTRY" "$LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" "$EXPECTED_PACKING_FEATURES_SHA" \
"$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" "$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" \
"$EXPECTED_BASE_RUNNER_SHA" "$EXPECTED_SGD_RUNNER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_REGISTRY_SHA" "$EXPECTED_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import math
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

project=Path(sys.argv[1]).resolve()
candidate_path=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
dataset_path=Path(sys.argv[4]).resolve()
r3_path=Path(sys.argv[5]).resolve()
r4a_path=Path(sys.argv[6]).resolve()
r6a_path=Path(sys.argv[7]).resolve()
r6b_path=Path(sys.argv[8]).resolve()
r6r1_path=Path(sys.argv[9]).resolve()
runtime_path=Path(sys.argv[10]).resolve()
packing_roots_path=Path(sys.argv[11]).resolve()
packing_features_path=Path(sys.argv[12]).resolve()
model_path=Path(sys.argv[13]).resolve()
feas_path=Path(sys.argv[14]).resolve()
mask_path=Path(sys.argv[15]).resolve()
trainer_path=Path(sys.argv[16]).resolve()
base_runner_path=Path(sys.argv[17]).resolve()
sgd_runner_path=Path(sys.argv[18]).resolve()
gen3_path=Path(sys.argv[19]).resolve()
registry_path=Path(sys.argv[20]).resolve()
ledger_path=Path(sys.argv[21]).resolve()
wave2_path=Path(sys.argv[22]).resolve()

expected_dataset=sys.argv[23]
expected_roots=sys.argv[24]
expected_features=sys.argv[25]
expected_model=sys.argv[26]
expected_feas=sys.argv[27]
expected_mask=sys.argv[28]
expected_trainer=sys.argv[29]
expected_base_runner=sys.argv[30]
expected_sgd_runner=sys.argv[31]
expected_gen3=sys.argv[32]
expected_registry=sys.argv[33]
expected_ledger=sys.argv[34]
expected_wave2=sys.argv[35]
report_path=Path(sys.argv[36]).resolve()
details_path=Path(sys.argv[37]).resolve()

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
ROOT1=TRAIN_ROOTS[0]

BOOTSTRAP_SEED=20260815
BOOTSTRAP_SCALE=1.0e-3

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

def verify(label,path,expected):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

verify("CANDIDATE",candidate_path,candidate_sha)
verify("DATASET",dataset_path,expected_dataset)
verify("PACKING_ROOTS",packing_roots_path,expected_roots)
verify("PACKING_FEATURES",packing_features_path,expected_features)
verify("MODEL",model_path,expected_model)
verify("FEAS",feas_path,expected_feas)
verify("MASK",mask_path,expected_mask)
verify("TRAINER",trainer_path,expected_trainer)
verify("BASE_RUNNER",base_runner_path,expected_base_runner)
verify("SGD_RUNNER",sgd_runner_path,expected_sgd_runner)
verify("GEN3",gen3_path,expected_gen3)
verify("REGISTRY",registry_path,expected_registry)
verify("LEDGER",ledger_path,expected_ledger)
verify("WAVE2",wave2_path,expected_wave2)

for label,path in (
    ("R3_REPORT",r3_path),
    ("R4A_REPORT",r4a_path),
    ("R6A_REPORT",r6a_path),
    ("R6B_REPORT",r6b_path),
    ("R6R1_REPORT",r6r1_path),
    ("RUNTIME",runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

# Authority reports are used only for provenance/identity, NOT metrics.
r3=json.loads(r3_path.read_text(encoding="utf-8"))
r4a=json.loads(r4a_path.read_text(encoding="utf-8"))
r6a=json.loads(r6a_path.read_text(encoding="utf-8"))
r6b=json.loads(r6b_path.read_text(encoding="utf-8"))
r6r1=json.loads(r6r1_path.read_text(encoding="utf-8"))

if r3.get("status")!="PASS":
    raise SystemExit("R3_NOT_PASS")
if r4a.get("status")!="PASS":
    raise SystemExit("R4A_NOT_PASS")
if r6a.get("status")!="PASS":
    raise SystemExit("R6A_NOT_PASS")
if r6b.get("status")!="PASS":
    raise SystemExit("R6B_NOT_PASS")
if r6r1.get("status")!="PASS":
    raise SystemExit("R6R1_NOT_PASS")
if r6r1.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R6R1_CANDIDATE_SHA_DIFFERS")
if r6r1.get("candidate_path")!=str(candidate_path):
    raise SystemExit("R6R1_CANDIDATE_PATH_DIFFERS")
if r6r1.get("heldout_used_for_training") is not False:
    raise SystemExit("R6R1_HELDOUT_TRAINING_BOUNDARY_DIFFERS")
if r6r1.get("heldout_used_for_epoch_selection") is not False:
    raise SystemExit("R6R1_HELDOUT_EPOCH_BOUNDARY_DIFFERS")
if r6r1.get("heldout_used_for_lr_selection") is not False:
    raise SystemExit("R6R1_HELDOUT_LR_BOUNDARY_DIFFERS")

candidate=torch.load(candidate_path,map_location="cpu",weights_only=False)
if candidate.get("contract")!="packing-action-geometry-sgd-warmup-candidate-v1":
    raise SystemExit("CANDIDATE_CONTRACT_DIFFERS")
if candidate.get("parent_checkpoint_sha256")!=expected_gen3:
    raise SystemExit("CANDIDATE_PARENT_SHA_DIFFERS")

optimizer=candidate.get("optimizer",{})
if optimizer.get("name")!="SGD":
    raise SystemExit("CANDIDATE_OPTIMIZER_DIFFERS")
if abs(float(optimizer.get("learning_rate"))-2e-4)>1e-12:
    raise SystemExit("CANDIDATE_LR_DIFFERS")
if float(optimizer.get("momentum"))!=0.0:
    raise SystemExit("CANDIDATE_MOMENTUM_DIFFERS")
if float(optimizer.get("weight_decay"))!=0.0:
    raise SystemExit("CANDIDATE_WEIGHT_DECAY_DIFFERS")

authority=candidate.get("training_authority",{})
if authority.get("heldout_used_for_training") is not False:
    raise SystemExit("CANDIDATE_HELDOUT_TRAINING_LEAKAGE")
if authority.get("heldout_used_for_epoch_selection") is not False:
    raise SystemExit("CANDIDATE_HELDOUT_EPOCH_LEAKAGE")
if authority.get("heldout_used_for_lr_selection") is not False:
    raise SystemExit("CANDIDATE_HELDOUT_LR_LEAKAGE")
if authority.get("best_epoch_selected_from_train_only") is not True:
    raise SystemExit("CANDIDATE_TRAIN_ONLY_SELECTION_DIFFERS")

# Build independent real samples.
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

def load_module(path,name):
    spec=importlib.util.spec_from_file_location(name,path)
    if spec is None or spec.loader is None:
        raise SystemExit(f"MODULE_LOAD_FAILED:{path}")
    mod=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

trainer=load_module(trainer_path,"r9f_c3_r7_trainer")
base_runner=load_module(base_runner_path,"r9f_c3_r7_base_runner")

adapted={}
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")
    adapted[root_id]=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")
records={str(r["root_id"]):r for r in dataset["records"]}

geometry_labels={}
for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    labels=[
        x for x in records[root_id].get("labels",[])
        if str(x.get("reason")) in (PASS,GEOM)
    ]
    pos=[x for x in labels if x.get("feasible") is True and str(x.get("reason"))==PASS]
    neg=[x for x in labels if x.get("feasible") is False and str(x.get("reason"))==GEOM]
    if not pos or not neg:
        raise SystemExit(f"ROOT_NOT_GEOMETRY_CONTRAST:{root_id}")
    geometry_labels[root_id]=labels

# Reconstruct exact independent baseline: raw Gen3 + audited bootstrap.
gen3_payload=torch.load(gen3_path,map_location="cpu",weights_only=False)
baseline=PackingAwarePolicyValueNetwork()
baseline.load_state_dict(gen3_payload["model_state_dict"],strict=True)

if not packing_action_branch_has_zero_weight_serial_path(baseline):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_PRESENT")

bootstrap=bootstrap_zero_packing_action_branch_(
    baseline,
    seed=BOOTSTRAP_SEED,
    output_scale=BOOTSTRAP_SCALE,
)
if bootstrap.get("status")!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("BOOTSTRAP_STATUS_DIFFERS")

candidate_model=PackingAwarePolicyValueNetwork()
candidate_state=candidate.get("model_state_dict")
if not isinstance(candidate_state,dict):
    raise SystemExit("CANDIDATE_MODEL_STATE_MISSING")
candidate_model.load_state_dict(candidate_state,strict=True)

baseline_state=baseline.state_dict()
candidate_state_loaded=candidate_model.state_dict()

changed=[]
unchanged=[]
for key in baseline_state:
    if torch.equal(baseline_state[key],candidate_state_loaded[key]):
        unchanged.append(key)
    else:
        changed.append(key)

packing_names=[
    name for name,_ in baseline.named_parameters()
    if "packing_action" in name.lower()
]
nonpacking_changed=[
    name for name in changed
    if name not in set(packing_names)
]
packing_changed=[
    name for name in changed
    if name in set(packing_names)
]
packing_unchanged=[
    name for name in packing_names
    if name not in set(packing_changed)
]

expected_changed={
    "packing_action_encoder.0.weight",
    "packing_action_encoder.3.weight",
    "packing_action_encoder.3.bias",
    "packing_action_head.1.bias",
    "packing_action_head.2.weight",
    "packing_action_head.2.bias",
}
expected_unchanged={
    "packing_action_encoder.0.bias",
    "packing_action_head.1.weight",
}

if set(packing_changed)!=expected_changed:
    raise SystemExit(
        "CANDIDATE_PACKING_CHANGED_SET_DIFFERS:"
        +json.dumps(sorted(packing_changed))
    )
if set(packing_unchanged)!=expected_unchanged:
    raise SystemExit(
        "CANDIDATE_PACKING_UNCHANGED_SET_DIFFERS:"
        +json.dumps(sorted(packing_unchanged))
    )
if nonpacking_changed:
    raise SystemExit(
        "CANDIDATE_NONPACKING_CHANGED:"
        +json.dumps(nonpacking_changed)
    )

def root_metrics(model,root_id):
    batch=base_runner._make_batch(
        (root_id,),
        adapted,
        torch.device("cpu"),
    )
    with torch.no_grad():
        out=model(batch)

    if not bool(out["packing_features_current"][0].item()):
        raise SystemExit(f"PACKING_FEATURES_NOT_CURRENT:{root_id}")

    raw=out["raw_packing_policy_delta"]
    effective=out["effective_action_mask"]

    logits=[]
    targets=[]
    positives=[]
    negatives=[]
    action_rows=[]

    for label in geometry_labels[root_id]:
        pos=int(label["position"])
        aa=int(label["amino_acid_index"])
        reason=str(label["reason"])
        if not bool(effective[0,pos,aa].item()):
            raise SystemExit(
                f"GEOMETRY_LABEL_OUTSIDE_EFFECTIVE_MASK:{root_id}:{pos}:{aa}:{reason}"
            )

        value=float(raw[0,pos,aa].item())
        logits.append(raw[0,pos,aa])
        target=1.0 if reason==PASS else 0.0
        targets.append(target)

        row={
            "position":pos,
            "amino_acid_index":aa,
            "amino_acid":label.get("amino_acid"),
            "reason":reason,
            "feasible":bool(label.get("feasible")),
            "raw_packing_policy_delta":value,
        }
        action_rows.append(row)

        if reason==PASS:
            positives.append(raw[0,pos,aa])
        else:
            negatives.append(raw[0,pos,aa])

    logits_t=torch.stack(logits)
    targets_t=torch.tensor(targets,dtype=logits_t.dtype)
    bce=float(
        F.binary_cross_entropy_with_logits(
            logits_t,targets_t,reduction="mean"
        ).item()
    )
    margin=float(
        (
            torch.stack(positives).mean()
            -torch.stack(negatives).mean()
        ).item()
    )
    return {
        "bce":bce,
        "margin":margin,
        "positive_count":len(positives),
        "geometry_negative_count":len(negatives),
        "actions":action_rows,
    }

root_results={}
all_train_safe=True

for root_id in TRAIN_ROOTS+(HELDOUT_ROOT,):
    b=root_metrics(baseline,root_id)
    c=root_metrics(candidate_model,root_id)

    bce_improvement=b["bce"]-c["bce"]
    margin_improvement=c["margin"]-b["margin"]
    safe=(bce_improvement>0.0 and margin_improvement>0.0)

    if root_id in TRAIN_ROOTS:
        all_train_safe=all_train_safe and safe

    root_results[root_id]={
        "baseline":b,
        "candidate":c,
        "bce_improvement":bce_improvement,
        "margin_improvement":margin_improvement,
        "safe_bce_down_margin_up":safe,
    }

heldout_safe=root_results[HELDOUT_ROOT]["safe_bce_down_margin_up"]
root1_safe=root_results[ROOT1]["safe_bce_down_margin_up"]

# Root1 is the historical 2:Q feasible vs 6:R geometry-reject control.
root1_labels=geometry_labels[ROOT1]
root1_pass=[
    x for x in root1_labels
    if str(x.get("reason"))==PASS
]
root1_geom=[
    x for x in root1_labels
    if str(x.get("reason"))==GEOM
]
if len(root1_pass)!=1 or len(root1_geom)!=1:
    raise SystemExit(
        "ROOT1_CONTROL_LABEL_CARDINALITY_DIFFERS:"
        f"pass={len(root1_pass)} geom={len(root1_geom)}"
    )

def action_identity(label):
    return {
        "position":int(label["position"]),
        "amino_acid_index":int(label["amino_acid_index"]),
        "amino_acid":label.get("amino_acid"),
        "reason":str(label.get("reason")),
    }

root1_control={
    "feasible_action":action_identity(root1_pass[0]),
    "geometry_reject_action":action_identity(root1_geom[0]),
    "baseline_margin":root_results[ROOT1]["baseline"]["margin"],
    "candidate_margin":root_results[ROOT1]["candidate"]["margin"],
    "margin_improvement":root_results[ROOT1]["margin_improvement"],
    "improved":root1_safe,
}

# Numerical authority: every >=1 ULP tensor from R6A must be changed.
per=r6a.get("per_parameter",{})
required_resolvable={
    name
    for name,row in per.items()
    if int(row.get("predicted_update_ge_one_ulp_count",-1))>0
}
all_resolvable_changed=required_resolvable.issubset(set(packing_changed))

if not all_train_safe:
    classification="CANDIDATE_FAILS_INDEPENDENT_TRAIN_GEOMETRY_AUDIT"
    next_stage="120F30E_R9F_C3_R7A_DIAGNOSE_CANDIDATE_TRAIN_METRIC_DRIFT"
elif not heldout_safe:
    classification="CANDIDATE_FAILS_INDEPENDENT_HELDOUT_GEOMETRY_AUDIT"
    next_stage="120F30E_R9F_C3_R7A_DIAGNOSE_CANDIDATE_HELDOUT_DRIFT"
elif not root1_safe:
    classification="CANDIDATE_FAILS_ORIGINAL_ROOT1_CONTROL_AUDIT"
    next_stage="120F30E_R9F_C3_R7A_DIAGNOSE_ORIGINAL_CONTROL_DRIFT"
elif not all_resolvable_changed:
    classification="CANDIDATE_FAILS_NUMERICALLY_RESOLVABLE_PARAMETER_AUDIT"
    next_stage="120F30E_R9F_C3_R7A_DIAGNOSE_PARAMETER_CHANGE_SCOPE"
else:
    classification=(
        "WEIGHTED_GEOMETRY_SGD_CANDIDATE_INDEPENDENTLY_VALIDATED_"
        "READY_FOR_FRESH_MCTS_BEHAVIORAL_CLOSURE"
    )
    next_stage=(
        "120F30E_R9F_C3_R8_BUILD_VALIDATED_REPAIRED_CHECKPOINT_AUTHORITY_"
        "AND_FRESH_MCTS_CLOSURE_PLAN"
    )

report={
    "stage":"120F30E_R9F_C3_R7",
    "status":"PASS",
    "audit_mode":"INDEPENDENT_READ_ONLY_CPU",
    "classification":classification,
    "candidate_sha256":candidate_sha,
    "candidate_path":str(candidate_path),
    "parent_checkpoint_sha256":expected_gen3,
    "candidate_contract":candidate.get("contract"),
    "optimizer":optimizer,
    "best_epoch":candidate.get("best_epoch"),
    "best_train_score_claim":candidate.get("best_train_score"),
    "independent_baseline":{
        "construction":"Gen3 exact checkpoint + CPU bootstrap",
        "bootstrap_seed":BOOTSTRAP_SEED,
        "bootstrap_scale":BOOTSTRAP_SCALE,
        "bootstrap_status":bootstrap.get("status"),
    },
    "parameter_diff":{
        "packing_parameter_count":len(packing_names),
        "packing_changed_parameter_count":len(packing_changed),
        "packing_changed_parameter_names":sorted(packing_changed),
        "packing_unchanged_parameter_names":sorted(packing_unchanged),
        "nonpacking_changed_parameter_count":len(nonpacking_changed),
        "nonpacking_changed_parameter_names":sorted(nonpacking_changed),
        "numerically_resolvable_required_names":sorted(required_resolvable),
        "all_numerically_resolvable_required_names_changed":all_resolvable_changed,
    },
    "reason_stratification":{
        "included":[PASS,GEOM],
        "excluded":[NO_TARGET,INSUFFICIENT],
        "unstratified_43_label_geometry_objective_used":False,
    },
    "split":{
        "train_roots":list(TRAIN_ROOTS),
        "heldout_root":HELDOUT_ROOT,
        "heldout_used_for_training":False,
        "heldout_used_for_epoch_selection":False,
        "heldout_used_for_lr_selection":False,
    },
    "independent_root_results":root_results,
    "all_train_roots_safe":all_train_safe,
    "heldout_safe":heldout_safe,
    "original_root1_control":root1_control,
    "original_root1_control_safe":root1_safe,
    "model_closure_authority":{
        "candidate_independent_audit_pass":
            bool(
                all_train_safe
                and heldout_safe
                and root1_safe
                and all_resolvable_changed
            ),
        "fresh_mcts_behavioral_closure_required":True,
        "candidate_may_be_used_for_fresh_mcts_closure":
            bool(
                all_train_safe
                and heldout_safe
                and root1_safe
                and all_resolvable_changed
            ),
        "promotion_allowed":False,
        "production_stage17_allowed":False,
        "multi_round_native_backup_allowed_yet":False,
    },
    "active_checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "source_modified":False,
    "runner_modified":False,
    "gpu_used":False,
    "optimizer_step_called":False,
    "provider_called":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "promotion_started":False,
    "next_stage":next_stage,
}

report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R7 INDEPENDENT WEIGHTED GEOMETRY SGD CANDIDATE AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"CANDIDATE={candidate_sha}",
    f"PACKING_CHANGED={sorted(packing_changed)}",
    f"PACKING_UNCHANGED={sorted(packing_unchanged)}",
    f"NONPACKING_CHANGED={sorted(nonpacking_changed)}",
    f"ALL_TRAIN_SAFE={all_train_safe}",
    f"HELDOUT_SAFE={heldout_safe}",
    f"ROOT1_CONTROL_SAFE={root1_safe}",
    "",
    "ROOT1 CONTROL",
    "-"*118,
    json.dumps(root1_control,sort_keys=True,indent=2),
    "",
    "INDEPENDENT ROOT RESULTS",
    "-"*118,
    json.dumps(root_results,sort_keys=True,indent=2),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+candidate_sha)
print("PARENT_CHECKPOINT_SHA256="+expected_gen3)
print("PACKING_CHANGED_PARAMETER_COUNT="+str(len(packing_changed)))
print("PACKING_CHANGED_PARAMETER_NAMES="+json.dumps(sorted(packing_changed)))
print("PACKING_UNCHANGED_PARAMETER_NAMES="+json.dumps(sorted(packing_unchanged)))
print("NONPACKING_CHANGED_PARAMETER_COUNT="+str(len(nonpacking_changed)))
print("NUMERICALLY_RESOLVABLE_REQUIRED_NAMES="+json.dumps(sorted(required_resolvable)))
print("ALL_NUMERICALLY_RESOLVABLE_REQUIRED_NAMES_CHANGED="+str(all_resolvable_changed).lower())
print("ALL_TRAIN_ROOTS_SAFE="+str(all_train_safe).lower())
print("HELDOUT_SAFE="+str(heldout_safe).lower())
print("ORIGINAL_ROOT1_CONTROL="+json.dumps(root1_control,sort_keys=True))
print("ORIGINAL_ROOT1_CONTROL_SAFE="+str(root1_safe).lower())
print("INDEPENDENT_ROOT_RESULTS="+json.dumps(root_results,sort_keys=True))
print("FRESH_MCTS_BEHAVIORAL_CLOSURE_REQUIRED=true")
print("PROMOTION_ALLOWED=false")
print("PRODUCTION_STAGE17_ALLOWED=false")
print("MULTI_ROUND_NATIVE_BACKUP_ALLOWED_YET=false")
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("MCTS_USED=false")
print("NATIVE_BACKUP_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R7_INDEPENDENT_CANDIDATE_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R7_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE_SHA256=$(getf candidate_sha256)"
echo "PARENT_CHECKPOINT_SHA256=$(getf parent_checkpoint_sha256)"
echo "PARAMETER_DIFF=$(getf parameter_diff)"
echo "ALL_TRAIN_ROOTS_SAFE=$(getf all_train_roots_safe)"
echo "HELDOUT_SAFE=$(getf heldout_safe)"
echo "ORIGINAL_ROOT1_CONTROL=$(getf original_root1_control)"
echo "ORIGINAL_ROOT1_CONTROL_SAFE=$(getf original_root1_control_safe)"
echo "MODEL_CLOSURE_AUTHORITY=$(getf model_closure_authority)"
echo 'ACTIVE_CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
