#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_B1
#
# Build a bounded multi-root REAL on-demand packing feasibility corpus.
#
# Exact provider contract is copied from the already-PASS R5 canary:
#   StaticGeometryResolver(...)
#   BBDepOnDemandPackingProvider(
#       project_root=...,
#       resolver=...,
#       context_artifact=...,
#       verified_context_artifact=...,
#       index_artifact=...,
#       geometry_audit_artifact=...,
#       config=OnDemandRotamerPackingConfig(
#           maximum_candidates_per_amino_acid=8,
#           cumulative_probability=0.95,
#       ),
#   )
#   PersistentOnDemandPackingProvider(...decision cache...)
#   provider.evaluate(OnDemandPackingRequest.create(...), geometry)
#
# Acquisition policy:
#   - exact frozen fresh-8 root authority;
#   - existing R5 2:Q feasible / 6:R rejected record is retained;
#   - for other roots, evaluate at most 4 static-support actions;
#   - if a root has a feasible label but no rejection, evaluate at most
#     2 legal non-support controls;
#   - stop early once >=3 independent fresh roots each contain both
#     feasible and rejected REAL labels;
#   - unevaluated actions remain UNKNOWN and are NEVER converted to negatives.
#
# This stage MAY grow only:
#   cache/on_demand_packing_decisions/**
#   cache/on_demand_packing_evidence/**
#   cache/packing_feasibility_supervision_datasets/**
#
# It does NOT modify source/checkpoints/historical replay/ledger/wave2 and does
# NOT run GPU inference, MCTS, terminal evaluation, native backup, or training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

R5_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R5_run_targeted_two_support_action_feasibility_canary.sh"
R5_REPORT="$LOG_ROOT/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
R9F_A_R1="$LOG_ROOT/120F30E_R9F_A_R1_exact_fresh8_overlap_and_coverage.json"
R9E_R3_DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/1f78e7b888d83baf092fd611f8d8d393f69bb8a2a4e779faed98dd68e822b3d1.json"
R1_RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

EXPECTED_R5_SCRIPT_SHA="6fe44e38682b790d3bb00327105f1a291eb50a008a60273306ef70357a7fcb8e"
EXPECTED_R9E_R3_DATASET_SHA="1f78e7b888d83baf092fd611f8d8d393f69bb8a2a4e779faed98dd68e822b3d1"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_PROVIDER_ID="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
PERSISTENT_CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"

EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_MASK_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_FEAS_MODULE_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_PERSISTENT_CACHE_SHA="0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
HIST_REPLAY="$PROJECT/cache/cumulative_mcts_rl_replay_datasets/8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44.json"
OLD_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_HIST_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"
EXPECTED_OLD_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"

CACHE_ROOT="$PROJECT/cache/packing_feasibility_supervision_datasets"
REPORT="$LOG_ROOT/120F30E_R9F_B1_bounded_multiroot_real_provider_corpus.json"
DETAILS="$LOG_ROOT/120F30E_R9F_B1_bounded_multiroot_real_provider_corpus.txt"
LOG="$LOG_ROOT/120F30E_R9F_B1_bounded_multiroot_real_provider_corpus.log"

mkdir -p "$LOG_ROOT" "$CACHE_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_B1_STATUS=FAIL"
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
"$PROJECT" "$R5_SCRIPT" "$R5_REPORT" "$R9F_A_R1" "$R9E_R3_DATASET" "$R1_RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" \
"$EXPECTED_R5_SCRIPT_SHA" "$EXPECTED_R9E_R3_DATASET_SHA" \
"$EXPECTED_PACKING_ROOTS_SHA" "$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_PROVIDER_ID" \
"$MODEL" "$MASK_AUTHORITY" "$FEAS_MODULE" "$TRAINER" "$EXECUTOR" "$PERSISTENT_CACHE" \
"$EXPECTED_MODEL_SHA" "$EXPECTED_MASK_AUTHORITY_SHA" "$EXPECTED_FEAS_MODULE_SHA" \
"$EXPECTED_TRAINER_SHA" "$EXPECTED_EXECUTOR_SHA" "$EXPECTED_PERSISTENT_CACHE_SHA" \
"$GEN3" "$HIST_REPLAY" "$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_GEN3_SHA" "$EXPECTED_HIST_REPLAY_SHA" "$EXPECTED_OLD_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$CACHE_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import math
import sys
from pathlib import Path
from typing import Any

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
r5_script=Path(sys.argv[2]).resolve()
r5_report_path=Path(sys.argv[3]).resolve()
r9f_path=Path(sys.argv[4]).resolve()
r9e_dataset_path=Path(sys.argv[5]).resolve()
runtime_path=Path(sys.argv[6]).resolve()
packing_roots_path=Path(sys.argv[7]).resolve()
packing_features_path=Path(sys.argv[8]).resolve()
expected_r5_script=sys.argv[9]
expected_r9e_dataset=sys.argv[10]
expected_packing_roots=sys.argv[11]
expected_packing_features=sys.argv[12]
expected_provider_id=sys.argv[13]
model_path=Path(sys.argv[14]).resolve()
mask_path=Path(sys.argv[15]).resolve()
feas_module_path=Path(sys.argv[16]).resolve()
trainer_path=Path(sys.argv[17]).resolve()
executor_path=Path(sys.argv[18]).resolve()
persistent_cache_path=Path(sys.argv[19]).resolve()
expected_model,expected_mask,expected_feas_module,expected_trainer,expected_executor,expected_pcache=sys.argv[20:26]
gen3_path=Path(sys.argv[26]).resolve()
hist_replay_path=Path(sys.argv[27]).resolve()
old_ledger_path=Path(sys.argv[28]).resolve()
wave2_path=Path(sys.argv[29]).resolve()
expected_gen3,expected_hist_replay,expected_old_ledger,expected_wave2=sys.argv[30:34]
cache_root=Path(sys.argv[34]).resolve()
report_path=Path(sys.argv[35]).resolve()
details_path=Path(sys.argv[36]).resolve()

from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)
from foldbindrl.training.packing_feasibility_supervision import (
    PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,
    PACKING_FEASIBILITY_TARGET_SOURCE,
    validate_packing_feasibility_supervision_dataset,
)

AA20="ACDEFGHIKLMNPQRSTVWY"

EXACT_FRESH8=[
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
]
TARGET_BOTH_CLASS_ROOTS=3
MAX_STATIC_SUPPORT_ACTIONS_PER_ROOT=4
MAX_LEGAL_NONSUPPORT_CONTROLS_PER_ROOT=2

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

def is_sha(v:Any)->bool:
    if not isinstance(v,str) or len(v)!=64: return False
    try:
        int(v,16); return True
    except ValueError:
        return False

def canonical(obj:Any)->bytes:
    return (
        json.dumps(obj,ensure_ascii=False,sort_keys=True,separators=(",",":"))
        + "\n"
    ).encode("utf-8")

def semantic_sha(obj:Any)->str:
    return hashlib.sha256(canonical(obj)).hexdigest()

def as_bool_array(value:Any)->np.ndarray:
    if torch.is_tensor(value):
        value=value.detach().cpu().numpy()
    arr=np.asarray(value)
    if arr.dtype!=np.bool_:
        arr=arr.astype(bool)
    return arr

def walk(obj:Any):
    yield obj
    if isinstance(obj,dict):
        for value in obj.values():
            yield from walk(value)
    elif isinstance(obj,list):
        for value in obj:
            yield from walk(value)

def root_record(root_id:str, artifact:Any)->dict:
    hits=[]
    for value in walk(artifact):
        if isinstance(value,dict) and str(value.get("root_id",""))==root_id:
            hits.append(value)
    if not hits:
        raise SystemExit(f"ROOT_RECORD_NOT_FOUND:{root_id}")
    # Prefer record carrying sequence + context + scaffold + pose.
    def score(x):
        return sum(
            1 for key in ("sequence","context_id","scaffold_id","pose_id")
            if isinstance(x.get(key),str) and x.get(key)
        )
    hits=sorted(hits,key=score,reverse=True)
    if score(hits[0])<4:
        raise SystemExit(
            "ROOT_RECORD_METADATA_INCOMPLETE:"
            + root_id + ":" + json.dumps(sorted(hits[0].keys()))
        )
    return hits[0]

def action_rows(mask:np.ndarray)->list[tuple[int,int]]:
    if mask.ndim!=2 or mask.shape[1]!=20:
        raise SystemExit(f"ACTION_MASK_SHAPE_INVALID:{mask.shape}")
    out=[]
    for pos in range(mask.shape[0]):
        for aa_idx in range(20):
            if bool(mask[pos,aa_idx]):
                out.append((pos,aa_idx))
    return out

# ------------------------------------------------------------------
# Exact frozen preflight.
# ------------------------------------------------------------------
for label,path,expected in (
    ("R5_SCRIPT",r5_script,expected_r5_script),
    ("R9E_R3_DATASET",r9e_dataset_path,expected_r9e_dataset),
    ("PACKING_ROOTS",packing_roots_path,expected_packing_roots),
    ("PACKING_FEATURES",packing_features_path,expected_packing_features),
    ("MODEL",model_path,expected_model),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("FEAS_MODULE",feas_module_path,expected_feas_module),
    ("TRAINER",trainer_path,expected_trainer),
    ("EXECUTOR",executor_path,expected_executor),
    ("PERSISTENT_CACHE",persistent_cache_path,expected_pcache),
    ("GEN3",gen3_path,expected_gen3),
    ("HIST_REPLAY",hist_replay_path,expected_hist_replay),
    ("OLD_LEDGER",old_ledger_path,expected_old_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if not path.is_file() or sha(path)!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

for label,path in (
    ("R5_REPORT",r5_report_path),
    ("R9F_A_R1",r9f_path),
    ("R1_RUNTIME",runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING")

r5=json.loads(r5_report_path.read_text(encoding="utf-8"))
r9f=json.loads(r9f_path.read_text(encoding="utf-8"))
existing_dataset=json.loads(r9e_dataset_path.read_text(encoding="utf-8"))
runtime=json.loads(runtime_path.read_text(encoding="utf-8"))
packing_root_doc=json.loads(packing_roots_path.read_text(encoding="utf-8"))

if r5.get("status")!="PASS" or r9f.get("status")!="PASS":
    raise SystemExit("PRIOR_STAGE_NOT_PASS")
if int(r9f.get("feasibility_train_root_overlap_count",-1))!=0:
    raise SystemExit("TRAIN_OVERLAP_NO_LONGER_ZERO")
if int(r9f.get("fresh_roots_with_both_label_classes_count",-1))!=1:
    raise SystemExit("PRIOR_BOTH_CLASS_ROOT_COUNT_DIFFERS")
if existing_dataset.get("status")!="PASS":
    raise SystemExit("EXISTING_R9E_DATASET_NOT_PASS")
if ON_DEMAND_RUNTIME_PACKING!="ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS":
    raise SystemExit("ON_DEMAND_RUNTIME_PACKING_LITERAL_DIFFERS")

required_runtime=(
    "context_artifact",
    "verified_context_artifact",
    "field_artifact",
    "scaffold_root",
    "rotamer_index_artifact",
    "geometry_audit",
    "receptor",
)
for key in required_runtime:
    value=runtime.get(key)
    if not isinstance(value,str) or not value:
        raise SystemExit(f"RUNTIME_ASSET_MISSING:{key}")
    if not Path(value).resolve().exists():
        raise SystemExit(f"RUNTIME_ASSET_PATH_MISSING:{key}:{value}")

if int(runtime.get("search_candidate_limit",-1))!=8:
    raise SystemExit("SEARCH_CANDIDATE_LIMIT_DIFFERS")
if abs(float(runtime.get("search_cumulative_probability",float("nan")))-0.95)>1e-12:
    raise SystemExit("SEARCH_CUMULATIVE_PROBABILITY_DIFFERS")

# ------------------------------------------------------------------
# Load exact real raw samples and adapt them through the current Stage17
# record-level ON_DEMAND action-view authority.
# ------------------------------------------------------------------
samples=load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
)
sample_by_root={str(x.base.root_id):x for x in samples}

missing_samples=[root for root in EXACT_FRESH8 if root not in sample_by_root]
if missing_samples:
    raise SystemExit("FRESH_ROOT_SAMPLE_MISSING:"+json.dumps(missing_samples))

spec=importlib.util.spec_from_file_location("r9f_b1_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

adapted_by_root={}
metadata_by_root={}
for root_id in EXACT_FRESH8:
    raw=sample_by_root[root_id]
    packing_fp=str(raw.packing_feature_fingerprint)
    if not is_sha(packing_fp):
        raise SystemExit(f"PACKING_FEATURE_FINGERPRINT_INVALID:{root_id}")
    adapted=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":packing_fp,
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )
    view_fp=getattr(adapted,"policy_action_view_fingerprint",None)
    if not is_sha(view_fp):
        raise SystemExit(f"POLICY_ACTION_VIEW_FINGERPRINT_INVALID:{root_id}:{view_fp!r}")
    proposal=getattr(adapted,"proposal_action_mask",None)
    if proposal is None:
        raise SystemExit(f"PROPOSAL_ACTION_MASK_MISSING:{root_id}")
    packing_mask=getattr(raw,"packing_action_mask",None)
    if packing_mask is None:
        raise SystemExit(f"PACKING_ACTION_MASK_MISSING:{root_id}")
    p_mask=as_bool_array(packing_mask)
    q_mask=as_bool_array(proposal)
    if p_mask.shape!=q_mask.shape:
        raise SystemExit(f"PACKING_PROPOSAL_MASK_SHAPE_DIFFERS:{root_id}:{p_mask.shape}:{q_mask.shape}")
    if p_mask.ndim!=2 or p_mask.shape[1]!=20:
        raise SystemExit(f"ACTION_MASK_SHAPE_INVALID:{root_id}:{p_mask.shape}")

    record=root_record(root_id,packing_root_doc)
    sequence=str(record["sequence"])
    context_id=str(record["context_id"])
    scaffold_id=str(record["scaffold_id"])
    pose_id=str(record["pose_id"])

    if str(raw.base.context_id)!=context_id:
        raise SystemExit(f"ROOT_CONTEXT_DIFFERS:{root_id}")

    adapted_by_root[root_id]=adapted
    metadata_by_root[root_id]={
        "root_id":root_id,
        "sequence":sequence,
        "context_id":context_id,
        "scaffold_id":scaffold_id,
        "pose_id":pose_id,
        "packing_feature_fingerprint":packing_fp,
        "policy_action_view_fingerprint":str(view_fp),
        "packing_mask":p_mask,
        "proposal_mask":q_mask,
    }

# ------------------------------------------------------------------
# Exact provider construction copied from R5.
# ------------------------------------------------------------------
resolver=StaticGeometryResolver(
    project_root=project,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
    receptor_path=Path(runtime["receptor"]).resolve(),
)
raw_provider=BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    index_artifact=Path(runtime["rotamer_index_artifact"]).resolve(),
    geometry_audit_artifact=Path(runtime["geometry_audit"]).resolve(),
    config=OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=8,
        cumulative_probability=0.95,
    ),
)
provider=PersistentOnDemandPackingProvider(
    raw_provider,
    cache_root=project/"cache"/"on_demand_packing_decisions",
)
if str(provider.provider_id)!=expected_provider_id:
    raise SystemExit(
        "PROVIDER_ID_DIFFERS:"
        + str(provider.provider_id) + ":expected=" + expected_provider_id
    )

def snapshot_cache():
    out={}
    for name,root in (
        ("decisions",project/"cache/on_demand_packing_decisions"),
        ("evidence",project/"cache/on_demand_packing_evidence"),
    ):
        files=set()
        if root.is_dir():
            files={str(p.resolve()) for p in root.rglob("*.json")}
        out[name]=files
    return out

before_cache=snapshot_cache()
stats_before=provider.statistics()

# ------------------------------------------------------------------
# Seed corpus with the already-proven R9E_R3 record.
# ------------------------------------------------------------------
records_by_root={}
for record in existing_dataset.get("records",[]):
    if not isinstance(record,dict):
        continue
    rid=str(record.get("root_id",""))
    if rid:
        records_by_root[rid]=copy.deepcopy(record)

r5_root=str(r5.get("root_id"))
if r5_root not in records_by_root:
    raise SystemExit("R5_ROOT_MISSING_FROM_EXISTING_FEASIBILITY_DATASET")

acquisition=[]

def label_classes(record:dict)->tuple[bool,bool]:
    labels=record.get("labels",[])
    has_pos=any(isinstance(x,dict) and x.get("feasible") is True for x in labels)
    has_neg=any(isinstance(x,dict) and x.get("feasible") is False for x in labels)
    return has_pos,has_neg

def both_class_count()->int:
    return sum(
        1 for rid,rec in records_by_root.items()
        if rid in EXACT_FRESH8 and all(label_classes(rec))
    )

def ensure_record(root_id:str)->dict:
    if root_id in records_by_root:
        return records_by_root[root_id]
    meta=metadata_by_root[root_id]
    core={
        "root_id":root_id,
        "context_id":meta["context_id"],
        "packing_feature_fingerprint":meta["packing_feature_fingerprint"],
        "policy_action_view_fingerprint":meta["policy_action_view_fingerprint"],
        "labels":[],
    }
    rec={
        **core,
        "record_fingerprint":semantic_sha({
            "contract":"packing-feasibility-supervision-record-v1",
            **core,
        }),
    }
    records_by_root[root_id]=rec
    return rec

def refresh_record_fingerprint(record:dict):
    core={
        "root_id":record["root_id"],
        "context_id":record["context_id"],
        "packing_feature_fingerprint":record["packing_feature_fingerprint"],
        "policy_action_view_fingerprint":record["policy_action_view_fingerprint"],
        "labels":record["labels"],
    }
    record["record_fingerprint"]=semantic_sha({
        "contract":"packing-feasibility-supervision-record-v1",
        **core,
    })

def evaluate_action(root_id:str,pos:int,aa_idx:int,selection_source:str):
    meta=metadata_by_root[root_id]
    aa=AA20[aa_idx]
    geometry=resolver.resolve(meta["context_id"])
    geometry_fp=str(getattr(geometry,"geometry_fingerprint",""))
    if not is_sha(geometry_fp):
        raise SystemExit(f"GEOMETRY_FINGERPRINT_INVALID:{root_id}")

    request=OnDemandPackingRequest.create(
        context_id=meta["context_id"],
        scaffold_id=meta["scaffold_id"],
        pose_id=meta["pose_id"],
        current_sequence=meta["sequence"],
        position=int(pos),
        target_amino_acid=str(aa),
        remaining_budget=12,
        mutation_history=(),
    )
    decision=provider.evaluate(request,geometry)

    row={
        "root_id":root_id,
        "context_id":meta["context_id"],
        "action":f"{pos}:{aa}",
        "position":int(pos),
        "amino_acid":aa,
        "amino_acid_index":int(aa_idx),
        "selection_source":selection_source,
        "request_fingerprint":str(request.request_fingerprint),
        "provider_id":str(decision.provider_id),
        "feasible":bool(decision.feasible),
        "reason":str(decision.reason),
        "packing_fingerprints":list(decision.packing_fingerprints),
        "evaluated_candidate_count":int(decision.evaluated_candidate_count),
        "decision_fingerprint":str(decision.decision_fingerprint),
        "geometry_fingerprint":geometry_fp,
    }
    if row["provider_id"]!=expected_provider_id:
        raise SystemExit(f"DECISION_PROVIDER_ID_DIFFERS:{root_id}:{row['action']}")
    if not is_sha(row["request_fingerprint"]) or not is_sha(row["decision_fingerprint"]):
        raise SystemExit(f"PROVIDER_FINGERPRINT_INVALID:{root_id}:{row['action']}")
    if row["feasible"] and not row["packing_fingerprints"]:
        raise SystemExit(f"FEASIBLE_WITHOUT_PACKING_FINGERPRINT:{root_id}:{row['action']}")
    if (not row["feasible"]) and row["packing_fingerprints"]:
        raise SystemExit(f"REJECTED_WITH_PACKING_FINGERPRINT:{root_id}:{row['action']}")

    record=ensure_record(root_id)
    existing_actions={
        (int(x["position"]),int(x["amino_acid_index"]))
        for x in record.get("labels",[])
        if isinstance(x,dict)
        and "position" in x and "amino_acid_index" in x
    }
    if (pos,aa_idx) not in existing_actions:
        record["labels"].append({
            "position":int(pos),
            "amino_acid_index":int(aa_idx),
            "amino_acid":aa,
            "feasible":row["feasible"],
            "reason":row["reason"],
            "provider_evidence_fingerprint":row["decision_fingerprint"],
            "provider_decision_fingerprint":row["decision_fingerprint"],
            "provider_request_fingerprint":row["request_fingerprint"],
            "provider_id":row["provider_id"],
            "evaluated_candidate_count":row["evaluated_candidate_count"],
            "packing_fingerprints":row["packing_fingerprints"],
            "target_source":PACKING_FEASIBILITY_TARGET_SOURCE,
            "provenance_authority":
                "120F30E_R9F_B1_REAL_PROVIDER_EVALUATED_ACTION",
            "selection_source":selection_source,
            "geometry_fingerprint":geometry_fp,
        })
        refresh_record_fingerprint(record)

    acquisition.append(row)
    return row

# ------------------------------------------------------------------
# Bounded acquisition.
# ------------------------------------------------------------------
for root_id in EXACT_FRESH8:
    if both_class_count()>=TARGET_BOTH_CLASS_ROOTS:
        break
    if root_id==r5_root:
        continue

    meta=metadata_by_root[root_id]
    packing_mask=meta["packing_mask"]
    proposal_mask=meta["proposal_mask"]

    supported=action_rows(packing_mask & proposal_mask)
    unsupported_legal=action_rows((~packing_mask) & proposal_mask)

    supported=supported[:MAX_STATIC_SUPPORT_ACTIONS_PER_ROOT]

    if not supported:
        acquisition.append({
            "root_id":root_id,
            "selection_source":"NO_STATIC_SUPPORT_ACTION_AVAILABLE",
            "skipped":True,
        })
        continue

    for pos,aa_idx in supported:
        evaluate_action(root_id,pos,aa_idx,"STATIC_PACKING_SUPPORT")
        has_pos,has_neg=label_classes(records_by_root[root_id])
        if has_pos and has_neg:
            break

    has_pos,has_neg=label_classes(records_by_root[root_id])

    # If support actions produced a positive but not a negative, acquire a small
    # number of legal non-support controls. If support actions are all rejected,
    # do NOT brute-force unsupported actions searching for a positive.
    if has_pos and not has_neg:
        for pos,aa_idx in unsupported_legal[:MAX_LEGAL_NONSUPPORT_CONTROLS_PER_ROOT]:
            evaluate_action(root_id,pos,aa_idx,"LEGAL_NONSUPPORT_CONTROL")
            has_pos,has_neg=label_classes(records_by_root[root_id])
            if has_pos and has_neg:
                break

after_cache=snapshot_cache()
stats_after=provider.statistics()

new_decisions=sorted(after_cache["decisions"]-before_cache["decisions"])
new_evidence=sorted(after_cache["evidence"]-before_cache["evidence"])

# ------------------------------------------------------------------
# Build one content-addressed multi-root dataset from ONLY real evaluated labels.
# ------------------------------------------------------------------
records=[
    records_by_root[root]
    for root in EXACT_FRESH8
    if root in records_by_root and records_by_root[root].get("labels")
]
label_count=sum(len(x["labels"]) for x in records)
positive_count=sum(
    1 for r in records for x in r["labels"] if x.get("feasible") is True
)
negative_count=sum(
    1 for r in records for x in r["labels"] if x.get("feasible") is False
)
both_roots=[
    r["root_id"] for r in records
    if all(label_classes(r))
]

dataset={
    "contract":PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,
    "status":"PASS",
    "target_id":"pdl1_generic_v1",
    "record_count":len(records),
    "label_count":label_count,
    "positive_label_count":positive_count,
    "negative_label_count":negative_count,
    "records":records,
    "config":{
        "seed":20260815,
        "source_stage":"120F30E_R9F_B1",
        "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        "provider_id":expected_provider_id,
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
        "target_both_class_root_count":TARGET_BOTH_CLASS_ROOTS,
        "maximum_static_support_actions_per_root":
            MAX_STATIC_SUPPORT_ACTIONS_PER_ROOT,
        "maximum_legal_nonsupport_controls_per_root":
            MAX_LEGAL_NONSUPPORT_CONTROLS_PER_ROOT,
        "unevaluated_actions_are_negative":False,
        "acquisition_policy":
            "STATIC_SUPPORT_FIRST_THEN_BOUNDED_LEGAL_NONSUPPORT_NEGATIVE_CONTROL",
    },
    "source_artifacts":{
        "r5_report_sha256":sha(r5_report_path),
        "r5_script_sha256":sha(r5_script),
        "r9e_r3_dataset_sha256":sha(r9e_dataset_path),
        "r9f_a_r1_report_sha256":sha(r9f_path),
        "packing_root_artifact_sha256":sha(packing_roots_path),
        "packing_feature_artifact_sha256":sha(packing_features_path),
        "runtime_asset_report_sha256":sha(runtime_path),
    },
}
validate_packing_feasibility_supervision_dataset(dataset)

dataset_bytes=canonical(dataset)
dataset_sha=hashlib.sha256(dataset_bytes).hexdigest()
dataset_path=cache_root/f"{dataset_sha}.json"
if dataset_path.exists():
    if dataset_path.read_bytes()!=dataset_bytes:
        raise SystemExit("DATASET_CONTENT_ADDRESS_COLLISION")
else:
    dataset_path.write_bytes(dataset_bytes)
if sha(dataset_path)!=dataset_sha:
    raise SystemExit("DATASET_ROUNDTRIP_SHA_DIFFERS")

target_reached=len(both_roots)>=TARGET_BOTH_CLASS_ROOTS
classification=(
    "BOUNDED_MULTIROOT_REAL_PROVIDER_CORPUS_READY_FOR_DEDICATED_PACKING_ACTION_WARMUP"
    if target_reached
    else
    "BOUNDED_REAL_PROVIDER_CORPUS_BUILT_BUT_MULTIROOT_BOTH_CLASS_TARGET_NOT_REACHED"
)
next_stage=(
    "120F30E_R9F_C_AUDIT_AND_INSTALL_DEDICATED_PACKING_ACTION_WARMUP_CANARY"
    if target_reached
    else
    "120F30E_R9F_B2_EXPAND_BOUNDED_PROVIDER_ACQUISITION_STRATEGY"
)

# Frozen-state verification after provider/cache writes.
for label,path,expected in (
    ("MODEL",model_path,expected_model),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("FEAS_MODULE",feas_module_path,expected_feas_module),
    ("TRAINER",trainer_path,expected_trainer),
    ("EXECUTOR",executor_path,expected_executor),
    ("PERSISTENT_CACHE_SOURCE",persistent_cache_path,expected_pcache),
    ("GEN3",gen3_path,expected_gen3),
    ("HIST_REPLAY",hist_replay_path,expected_hist_replay),
    ("OLD_LEDGER",old_ledger_path,expected_old_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if sha(path)!=expected:
        raise SystemExit(f"{label}_CHANGED_DURING_B1")

report={
    "stage":"120F30E_R9F_B1",
    "status":"PASS",
    "classification":classification,
    "target_both_class_root_count":TARGET_BOTH_CLASS_ROOTS,
    "target_reached":target_reached,
    "dataset_sha256":dataset_sha,
    "dataset_path":str(dataset_path),
    "dataset_record_count":len(records),
    "dataset_label_count":label_count,
    "positive_label_count":positive_count,
    "negative_label_count":negative_count,
    "both_class_root_count":len(both_roots),
    "both_class_roots":both_roots,
    "acquisition_evaluated_action_count":
        sum(1 for x in acquisition if not x.get("skipped")),
    "acquisition_rows":acquisition,
    "provider_id":str(provider.provider_id),
    "provider_config":{
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
    },
    "provider_statistics_before":stats_before,
    "provider_statistics_after":stats_after,
    "new_persistent_decision_file_count":len(new_decisions),
    "new_persistent_decision_files":new_decisions,
    "new_provider_evidence_file_count":len(new_evidence),
    "new_provider_evidence_files":new_evidence,
    "source_modified":False,
    "checkpoint_modified":False,
    "historical_replay_modified":False,
    "old_ledger_modified":False,
    "wave2_modified":False,
    "gpu_used":False,
    "policy_value_inference_used":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "training_started":False,
    "packing_decision_cache_may_grow":True,
    "provider_evidence_cache_may_grow":True,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_B1 BOUNDED MULTIROOT REAL PROVIDER CORPUS",
    "="*118,
    "CLASSIFICATION="+classification,
    f"TARGET_REACHED={target_reached}",
    f"DATASET_SHA256={dataset_sha}",
    f"DATASET_PATH={dataset_path}",
    f"RECORD_COUNT={len(records)}",
    f"LABEL_COUNT={label_count}",
    f"POSITIVE_LABEL_COUNT={positive_count}",
    f"NEGATIVE_LABEL_COUNT={negative_count}",
    f"BOTH_CLASS_ROOT_COUNT={len(both_roots)}",
    "BOTH_CLASS_ROOTS="+json.dumps(both_roots),
    "",
    "ACQUISITION",
    "-"*118,
    json.dumps(acquisition,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "NEW PERSISTENT DECISIONS",
    "-"*118,
    *new_decisions,
    "",
    "NEW PROVIDER EVIDENCE",
    "-"*118,
    *new_evidence,
    "",
    "PROVIDER STATISTICS BEFORE",
    "-"*118,
    json.dumps(stats_before,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "PROVIDER STATISTICS AFTER",
    "-"*118,
    json.dumps(stats_after,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("TARGET_REACHED="+str(target_reached).lower())
print("FEASIBILITY_DATASET_SHA256="+dataset_sha)
print("FEASIBILITY_DATASET_PATH="+str(dataset_path))
print("DATASET_RECORD_COUNT="+str(len(records)))
print("DATASET_LABEL_COUNT="+str(label_count))
print("POSITIVE_LABEL_COUNT="+str(positive_count))
print("NEGATIVE_LABEL_COUNT="+str(negative_count))
print("BOTH_CLASS_ROOT_COUNT="+str(len(both_roots)))
print("ACQUISITION_EVALUATED_ACTION_COUNT="+str(sum(1 for x in acquisition if not x.get("skipped"))))
print("NEW_PERSISTENT_DECISION_FILE_COUNT="+str(len(new_decisions)))
print("NEW_PROVIDER_EVIDENCE_FILE_COUNT="+str(len(new_evidence)))
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R9F_B1_BOUNDED_MULTIROOT_PROVIDER_CORPUS_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_B1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "TARGET_REACHED=$(getf target_reached)"
echo "FEASIBILITY_DATASET_SHA256=$(getf dataset_sha256)"
echo "FEASIBILITY_DATASET_PATH=$(getf dataset_path)"
echo "DATASET_RECORD_COUNT=$(getf dataset_record_count)"
echo "DATASET_LABEL_COUNT=$(getf dataset_label_count)"
echo "POSITIVE_LABEL_COUNT=$(getf positive_label_count)"
echo "NEGATIVE_LABEL_COUNT=$(getf negative_label_count)"
echo "BOTH_CLASS_ROOT_COUNT=$(getf both_class_root_count)"
echo "BOTH_CLASS_ROOTS=$(getf both_class_roots)"
echo "ACQUISITION_EVALUATED_ACTION_COUNT=$(getf acquisition_evaluated_action_count)"
echo "NEW_PERSISTENT_DECISION_FILE_COUNT=$(getf new_persistent_decision_file_count)"
echo "NEW_PROVIDER_EVIDENCE_FILE_COUNT=$(getf new_provider_evidence_file_count)"
echo 'PROVIDER_CONFIG_MAXIMUM_CANDIDATES_PER_AMINO_ACID=8'
echo 'PROVIDER_CONFIG_CUMULATIVE_PROBABILITY=0.95'
echo 'UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false'
echo 'SOURCE_MODIFIED=false'
echo 'GEN3_CHECKPOINT_UNCHANGED=true'
echo 'HISTORICAL_REPLAY_MODIFIED=false'
echo 'OLD_LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'GPU_USED=false'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'MCTS_USED=false'
echo 'TERMINAL_EVALUATION_STARTED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo 'TRAINING_STARTED=false'
echo 'PACKING_DECISION_CACHE_MAY_GROW=true'
echo 'PROVIDER_EVIDENCE_CACHE_MAY_GROW=true'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
