#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2C
#
# BOUNDED real-provider acquisition over the broader ON_DEMAND proposal domain
# identified by C3_R2B.
#
# Architectural boundary remains frozen:
#   proposal_action_mask = action/proposal domain
#   packing_action_mask  = evidence/support only
#
# This stage evaluates ONLY the exact bounded plan written by the C3_R2B
# read-only audit:
#   - max 4 planned broader actions per root;
#   - max 24 planned actions total;
#   - no policy/value inference;
#   - no Lx20 brute force;
#   - unevaluated actions remain UNKNOWN;
#   - stop early once total geometry-contrast root count reaches 4.
#
# A geometry-contrast root must contain BOTH:
#   positive: PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING
#   negative: REJECT_PROPOSED_ROTAMER_GEOMETRY
#
# Allowed writes:
#   cache/on_demand_packing_decisions/**
#   cache/on_demand_packing_evidence/**
#   cache/packing_feasibility_supervision_datasets/**
#   /tmp/a_x reports/logs
#
# Frozen:
#   src/**, checkpoints, active registry, replay, old ledger, Wave2.
#
# No GPU, MCTS, terminal evaluation, native backup, or training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

INPUT_DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/7068175e6cac3037ccd0455d892c0da97337a3c501a1d4597e2245c9553d4c51.json"
R2B_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2B_broader_real_provider_acquisition_domain.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
PCACHE_SOURCE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
OLD_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_INPUT_DATASET_SHA="7068175e6cac3037ccd0455d892c0da97337a3c501a1d4597e2245c9553d4c51"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_PCACHE_SHA="0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_OLD_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
EXPECTED_PROVIDER_ID="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"

DATASET_ROOT="$PROJECT/cache/packing_feasibility_supervision_datasets"
REPORT="$LOG_ROOT/120F30E_R9F_C3_R2C_bounded_broader_on_demand_real_provider_acquisition.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2C_bounded_broader_on_demand_real_provider_acquisition.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2C_bounded_broader_on_demand_real_provider_acquisition.log"

mkdir -p "$LOG_ROOT" "$DATASET_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2C_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

[ -f "$R2B_REPORT" ] || fail 120 "C3_R2B_REPORT_MISSING"
R2B_SHA="$(sha256sum "$R2B_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$INPUT_DATASET" "$R2B_REPORT" "$R2B_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" \
"$MODEL" "$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" "$PCACHE_SOURCE" \
"$GEN3" "$REGISTRY" "$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_INPUT_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_PCACHE_SHA" \
"$EXPECTED_GEN3_SHA" "$EXPECTED_REGISTRY_SHA" "$EXPECTED_OLD_LEDGER_SHA" \
"$EXPECTED_WAVE2_SHA" "$EXPECTED_PROVIDER_ID" \
"$DATASET_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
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
input_dataset_path=Path(sys.argv[2]).resolve()
r2b_report_path=Path(sys.argv[3]).resolve()
expected_r2b_sha=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
feas_path=Path(sys.argv[9]).resolve()
mask_path=Path(sys.argv[10]).resolve()
trainer_path=Path(sys.argv[11]).resolve()
pcache_source_path=Path(sys.argv[12]).resolve()
gen3_path=Path(sys.argv[13]).resolve()
registry_path=Path(sys.argv[14]).resolve()
ledger_path=Path(sys.argv[15]).resolve()
wave2_path=Path(sys.argv[16]).resolve()

expected_input=sys.argv[17]
expected_roots=sys.argv[18]
expected_features=sys.argv[19]
expected_model=sys.argv[20]
expected_feas=sys.argv[21]
expected_mask=sys.argv[22]
expected_trainer=sys.argv[23]
expected_pcache=sys.argv[24]
expected_gen3=sys.argv[25]
expected_registry=sys.argv[26]
expected_ledger=sys.argv[27]
expected_wave2=sys.argv[28]
expected_provider_id=sys.argv[29]

dataset_root=Path(sys.argv[30]).resolve()
report_path=Path(sys.argv[31]).resolve()
details_path=Path(sys.argv[32]).resolve()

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
    load_packing_feasibility_supervision_dataset,
    validate_packing_feasibility_supervision_dataset,
)

AA20="ACDEFGHIKLMNPQRSTVWY"
POSITIVE_REASON="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOMETRY_REJECT_REASON="REJECT_PROPOSED_ROTAMER_GEOMETRY"
TARGET_GEOMETRY_CONTRAST_ROOT_COUNT=4
MAX_PLANNED_ACTIONS_PER_ROOT=4
MAX_TOTAL_PLANNED_ACTIONS=24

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

def canonical(obj:Any)->bytes:
    return (
        json.dumps(
            obj,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",",":"),
        )
        + "\n"
    ).encode("utf-8")

def semantic_sha(obj:Any)->str:
    return hashlib.sha256(canonical(obj)).hexdigest()

def is_sha(value:Any)->bool:
    if not isinstance(value,str) or len(value)!=64:
        return False
    try:
        int(value,16)
        return True
    except ValueError:
        return False

for label,path,expected in (
    ("INPUT_DATASET",input_dataset_path,expected_input),
    ("R2B_REPORT",r2b_report_path,expected_r2b_sha),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("PERSISTENT_CACHE_SOURCE",pcache_source_path,expected_pcache),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("OLD_LEDGER",ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    observed=sha(path)
    if observed!=expected:
        raise SystemExit(
            f"{label}_SHA_DIFFERS:{observed}:expected={expected}"
        )

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

r2b=json.loads(r2b_report_path.read_text(encoding="utf-8"))
if r2b.get("status")!="PASS":
    raise SystemExit("C3_R2B_NOT_PASS")
if r2b.get("classification") != (
    "BROADER_ON_DEMAND_PROPOSAL_DOMAIN_CONTAINS_UNEVALUATED_ACTIONS_"
    "BOUNDED_REAL_PROVIDER_ACQUISITION_IS_JUSTIFIED"
):
    raise SystemExit("C3_R2B_CLASSIFICATION_DIFFERS")
if int(r2b.get("bounded_plan_action_count",-1))<1:
    raise SystemExit("C3_R2B_PLAN_EMPTY")
if int(r2b.get("bounded_plan_action_count",-1))>MAX_TOTAL_PLANNED_ACTIONS:
    raise SystemExit("C3_R2B_PLAN_EXCEEDS_TOTAL_BOUND")
if int(r2b.get("bounded_plan_max_actions_per_root",-1))!=MAX_PLANNED_ACTIONS_PER_ROOT:
    raise SystemExit("C3_R2B_PER_ROOT_BOUND_DIFFERS")
if r2b.get("bounded_plan_uses_policy_inference") is not False:
    raise SystemExit("C3_R2B_POLICY_INFERENCE_BOUNDARY_DIFFERS")
if r2b.get("unevaluated_actions_treated_as_negative") is not False:
    raise SystemExit("C3_R2B_UNKNOWN_ACTION_BOUNDARY_DIFFERS")

resolved,input_dataset=load_packing_feasibility_supervision_dataset(
    input_dataset_path
)
if resolved!=input_dataset_path:
    raise SystemExit("INPUT_DATASET_RESOLVED_PATH_DIFFERS")

runtime=json.loads(runtime_path.read_text(encoding="utf-8"))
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
if abs(float(runtime.get("search_cumulative_probability",-1.0))-0.95)>1e-12:
    raise SystemExit("SEARCH_CUMULATIVE_PROBABILITY_DIFFERS")

packing_root_doc=json.loads(packing_roots_path.read_text(encoding="utf-8"))

def walk(obj):
    yield obj
    if isinstance(obj,dict):
        for value in obj.values():
            yield from walk(value)
    elif isinstance(obj,list):
        for value in obj:
            yield from walk(value)

def root_record(root_id):
    hits=[]
    for value in walk(packing_root_doc):
        if (
            isinstance(value,dict)
            and str(value.get("root_id",""))==root_id
        ):
            hits.append(value)
    if not hits:
        raise SystemExit(f"ROOT_RECORD_NOT_FOUND:{root_id}")
    def score(x):
        return sum(
            1
            for key in ("sequence","context_id","scaffold_id","pose_id")
            if isinstance(x.get(key),str) and x.get(key)
        )
    hits.sort(key=score,reverse=True)
    if score(hits[0])<4:
        raise SystemExit(f"ROOT_RECORD_METADATA_INCOMPLETE:{root_id}")
    return hits[0]

samples=load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(
        runtime["verified_context_artifact"]
    ).resolve(),
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
)
sample_by_root={str(x.base.root_id):x for x in samples}

spec=importlib.util.spec_from_file_location(
    "r9f_c3_r2c_trainer",
    trainer_path,
)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

def to_bool_array(value):
    if torch.is_tensor(value):
        value=value.detach().cpu().numpy()
    return np.asarray(value,dtype=bool)

metadata={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"FRESH_ROOT_SAMPLE_MISSING:{root_id}")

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
        raise SystemExit(f"MASK_SHAPE_DIFFERS:{root_id}")

    view_fp=str(
        getattr(adapted,"policy_action_view_fingerprint","")
    )
    if not is_sha(view_fp):
        raise SystemExit(
            f"ACTION_VIEW_FINGERPRINT_INVALID:{root_id}"
        )

    rec=root_record(root_id)
    metadata[root_id]={
        "context_id":str(rec["context_id"]),
        "sequence":str(rec["sequence"]),
        "scaffold_id":str(rec["scaffold_id"]),
        "pose_id":str(rec["pose_id"]),
        "packing_feature_fingerprint":
            str(raw.packing_feature_fingerprint),
        "policy_action_view_fingerprint":view_fp,
        "proposal_mask":proposal,
        "packing_mask":packing,
    }

# Exact bounded plan is taken from the R2B artifact, then independently
# revalidated against proposal & ~packing before any provider call.
plan=[]
root_audit=r2b.get("root_audit",{})
for root_id in r2b.get("bounded_plan_roots",[]):
    if root_id not in FRESH8:
        raise SystemExit(f"PLAN_ROOT_OUTSIDE_FRESH8:{root_id}")
    root_plan=root_audit.get(root_id,{}).get(
        "bounded_followup_plan",[]
    )
    if len(root_plan)>MAX_PLANNED_ACTIONS_PER_ROOT:
        raise SystemExit(
            f"PLAN_ROOT_EXCEEDS_BOUND:{root_id}:{len(root_plan)}"
        )
    seen=set()
    for item in root_plan:
        position=int(item["position"])
        aa_idx=int(item["amino_acid_index"])
        aa=str(item["amino_acid"])
        if not (0<=aa_idx<20) or AA20[aa_idx]!=aa:
            raise SystemExit(
                f"PLAN_AA_AXIS_INVALID:{root_id}:{position}:{aa_idx}:{aa}"
            )
        action=(position,aa_idx)
        if action in seen:
            raise SystemExit(
                f"PLAN_DUPLICATE_ACTION:{root_id}:{position}:{aa}"
            )
        seen.add(action)

        meta=metadata[root_id]
        if position<0 or position>=meta["proposal_mask"].shape[0]:
            raise SystemExit(
                f"PLAN_POSITION_OUT_OF_RANGE:{root_id}:{position}"
            )
        if not bool(meta["proposal_mask"][position,aa_idx]):
            raise SystemExit(
                f"PLAN_ACTION_OUTSIDE_PROPOSAL_DOMAIN:"
                f"{root_id}:{position}:{aa}"
            )
        if bool(meta["packing_mask"][position,aa_idx]):
            raise SystemExit(
                f"PLAN_ACTION_IS_STATIC_SUPPORT_NOT_BROADER:"
                f"{root_id}:{position}:{aa}"
            )
        plan.append(
            {
                "root_id":root_id,
                "position":position,
                "amino_acid_index":aa_idx,
                "amino_acid":aa,
            }
        )

if len(plan)!=int(r2b["bounded_plan_action_count"]):
    raise SystemExit(
        f"PLAN_ACTION_COUNT_DIFFERS:{len(plan)}:"
        f"expected={r2b['bounded_plan_action_count']}"
    )
if len(plan)>MAX_TOTAL_PLANNED_ACTIONS:
    raise SystemExit("PLAN_EXCEEDS_TOTAL_BOUND")

resolver=StaticGeometryResolver(
    project_root=project,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(
        runtime["verified_context_artifact"]
    ).resolve(),
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
    receptor_path=Path(runtime["receptor"]).resolve(),
)
raw_provider=BBDepOnDemandPackingProvider(
    project_root=project,
    resolver=resolver,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(
        runtime["verified_context_artifact"]
    ).resolve(),
    index_artifact=Path(
        runtime["rotamer_index_artifact"]
    ).resolve(),
    geometry_audit_artifact=Path(
        runtime["geometry_audit"]
    ).resolve(),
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
        + str(provider.provider_id)
        + ":expected="
        + expected_provider_id
    )

def snapshot_cache():
    result={}
    for name,root in (
        ("decisions",project/"cache/on_demand_packing_decisions"),
        ("evidence",project/"cache/on_demand_packing_evidence"),
    ):
        files=set()
        if root.is_dir():
            files={str(p.resolve()) for p in root.rglob("*.json")}
        result[name]=files
    return result

before=snapshot_cache()
stats_before=provider.statistics()

records_by_root={
    str(record["root_id"]):copy.deepcopy(record)
    for record in input_dataset["records"]
}

def refresh_record_fp(record):
    core={
        "root_id":record["root_id"],
        "context_id":record["context_id"],
        "packing_feature_fingerprint":
            record["packing_feature_fingerprint"],
        "policy_action_view_fingerprint":
            record["policy_action_view_fingerprint"],
        "labels":record["labels"],
    }
    record["record_fingerprint"]=semantic_sha(
        {
            "contract":"packing-feasibility-supervision-record-v1",
            **core,
        }
    )

def ensure_record(root_id):
    if root_id in records_by_root:
        rec=records_by_root[root_id]
        meta=metadata[root_id]
        if (
            rec["packing_feature_fingerprint"]
            != meta["packing_feature_fingerprint"]
        ):
            raise SystemExit(
                f"EXISTING_RECORD_PACKING_FP_DIFFERS:{root_id}"
            )
        if (
            rec["policy_action_view_fingerprint"]
            != meta["policy_action_view_fingerprint"]
        ):
            raise SystemExit(
                f"EXISTING_RECORD_ACTION_VIEW_FP_DIFFERS:{root_id}"
            )
        return rec

    meta=metadata[root_id]
    rec={
        "root_id":root_id,
        "context_id":meta["context_id"],
        "packing_feature_fingerprint":
            meta["packing_feature_fingerprint"],
        "policy_action_view_fingerprint":
            meta["policy_action_view_fingerprint"],
        "labels":[],
    }
    refresh_record_fp(rec)
    records_by_root[root_id]=rec
    return rec

def geometry_contrast(record):
    labels=record.get("labels",[])
    has_pos=any(
        x.get("feasible") is True
        and x.get("reason")==POSITIVE_REASON
        for x in labels
    )
    has_geom_neg=any(
        x.get("feasible") is False
        and x.get("reason")==GEOMETRY_REJECT_REASON
        for x in labels
    )
    return has_pos and has_geom_neg

def geometry_roots():
    return [
        root_id
        for root_id in FRESH8
        if (
            root_id in records_by_root
            and geometry_contrast(records_by_root[root_id])
        )
    ]

initial_geometry_roots=geometry_roots()
acquisition=[]

for planned in plan:
    if len(geometry_roots())>=TARGET_GEOMETRY_CONTRAST_ROOT_COUNT:
        break

    root_id=planned["root_id"]
    record=ensure_record(root_id)
    action=(
        int(planned["position"]),
        int(planned["amino_acid_index"]),
    )
    existing={
        (int(x["position"]),int(x["amino_acid_index"]))
        for x in record.get("labels",[])
    }
    if action in existing:
        acquisition.append(
            {
                **planned,
                "skipped":True,
                "skip_reason":"ALREADY_LABELED_IN_INPUT_DATASET",
            }
        )
        continue

    meta=metadata[root_id]
    geometry=resolver.resolve(meta["context_id"])
    geometry_fp=str(
        getattr(geometry,"geometry_fingerprint","")
    )
    if not is_sha(geometry_fp):
        raise SystemExit(
            f"GEOMETRY_FINGERPRINT_INVALID:{root_id}"
        )

    request=OnDemandPackingRequest.create(
        context_id=meta["context_id"],
        scaffold_id=meta["scaffold_id"],
        pose_id=meta["pose_id"],
        current_sequence=meta["sequence"],
        position=action[0],
        target_amino_acid=AA20[action[1]],
        remaining_budget=12,
        mutation_history=(),
    )
    decision=provider.evaluate(request,geometry)

    if str(decision.provider_id)!=expected_provider_id:
        raise SystemExit(
            f"DECISION_PROVIDER_ID_DIFFERS:{root_id}:"
            f"{action[0]}:{AA20[action[1]]}"
        )

    decision_fp=str(decision.decision_fingerprint)
    request_fp=str(request.request_fingerprint)
    if not is_sha(decision_fp) or not is_sha(request_fp):
        raise SystemExit(
            f"PROVIDER_FINGERPRINT_INVALID:{root_id}:"
            f"{action[0]}:{AA20[action[1]]}"
        )

    row={
        **planned,
        "skipped":False,
        "feasible":bool(decision.feasible),
        "reason":str(decision.reason),
        "request_fingerprint":request_fp,
        "decision_fingerprint":decision_fp,
        "provider_id":str(decision.provider_id),
        "evaluated_candidate_count":
            int(decision.evaluated_candidate_count),
        "packing_fingerprints":
            list(decision.packing_fingerprints),
        "geometry_fingerprint":geometry_fp,
        "selection_source":
            "BROADER_ON_DEMAND_PROPOSAL_DOMAIN_BOUNDED_PLAN",
    }

    if row["feasible"] and not row["packing_fingerprints"]:
        raise SystemExit(
            f"FEASIBLE_WITHOUT_PACKING_FP:{root_id}:"
            f"{action[0]}:{AA20[action[1]]}"
        )
    if (not row["feasible"]) and row["packing_fingerprints"]:
        raise SystemExit(
            f"REJECTED_WITH_PACKING_FP:{root_id}:"
            f"{action[0]}:{AA20[action[1]]}"
        )

    record["labels"].append(
        {
            "position":action[0],
            "amino_acid_index":action[1],
            "amino_acid":AA20[action[1]],
            "feasible":row["feasible"],
            "reason":row["reason"],
            "provider_evidence_fingerprint":decision_fp,
            "provider_decision_fingerprint":decision_fp,
            "provider_request_fingerprint":request_fp,
            "provider_id":row["provider_id"],
            "evaluated_candidate_count":
                row["evaluated_candidate_count"],
            "packing_fingerprints":
                row["packing_fingerprints"],
            "target_source":PACKING_FEASIBILITY_TARGET_SOURCE,
            "provenance_authority":
                "120F30E_R9F_C3_R2C_BROADER_ON_DEMAND_REAL_PROVIDER",
            "selection_source":row["selection_source"],
            "geometry_fingerprint":geometry_fp,
        }
    )
    refresh_record_fp(record)
    acquisition.append(row)

after=snapshot_cache()
stats_after=provider.statistics()
new_decisions=sorted(
    after["decisions"]-before["decisions"]
)
new_evidence=sorted(
    after["evidence"]-before["evidence"]
)

records=[
    records_by_root[root_id]
    for root_id in FRESH8
    if (
        root_id in records_by_root
        and records_by_root[root_id].get("labels")
    )
]

label_count=sum(len(record["labels"]) for record in records)
positive_count=sum(
    1
    for record in records
    for label in record["labels"]
    if label.get("feasible") is True
)
negative_count=sum(
    1
    for record in records
    for label in record["labels"]
    if label.get("feasible") is False
)
final_geometry_roots=[
    record["root_id"]
    for record in records
    if geometry_contrast(record)
]

reason_counts=Counter(
    str(label.get("reason"))
    for record in records
    for label in record["labels"]
)
acquisition_reason_counts=Counter(
    str(row.get("reason"))
    for row in acquisition
    if not row.get("skipped")
)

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
        "source_stage":"120F30E_R9F_C3_R2C",
        "parent_dataset_sha256":expected_input,
        "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        "provider_id":expected_provider_id,
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
        "target_geometry_contrast_root_count":
            TARGET_GEOMETRY_CONTRAST_ROOT_COUNT,
        "maximum_planned_actions_per_root":
            MAX_PLANNED_ACTIONS_PER_ROOT,
        "maximum_total_planned_actions":
            MAX_TOTAL_PLANNED_ACTIONS,
        "acquisition_domain":
            "proposal_action_mask AND NOT packing_action_mask",
        "packing_action_mask_role":"EVIDENCE_SUPPORT_ONLY",
        "proposal_action_mask_role":"ACTION_DOMAIN",
        "policy_value_inference_used":False,
        "unevaluated_actions_are_negative":False,
    },
    "source_artifacts":{
        "parent_dataset_sha256":expected_input,
        "c3_r2b_report_sha256":expected_r2b_sha,
        "packing_root_artifact_sha256":expected_roots,
        "packing_feature_artifact_sha256":expected_features,
        "runtime_assets_report_sha256":sha(runtime_path),
    },
}

validate_packing_feasibility_supervision_dataset(dataset)

payload=canonical(dataset)
dataset_sha=hashlib.sha256(payload).hexdigest()
dataset_path=dataset_root/f"{dataset_sha}.json"

if dataset_path.exists():
    if dataset_path.read_bytes()!=payload:
        raise SystemExit("DATASET_CONTENT_ADDRESS_COLLISION")
else:
    dataset_path.write_bytes(payload)

if sha(dataset_path)!=dataset_sha:
    raise SystemExit("DATASET_ROUNDTRIP_SHA_DIFFERS")

target_reached=(
    len(final_geometry_roots)
    >= TARGET_GEOMETRY_CONTRAST_ROOT_COUNT
)

if target_reached:
    classification=(
        "BOUNDED_BROADER_ON_DEMAND_REAL_PROVIDER_ACQUISITION_REACHED_"
        "INDEPENDENT_GEOMETRY_CONTRAST_TARGET"
    )
    next_stage=(
        "120F30E_R9F_C3_R3_REAUDIT_PARETO_SAFE_TRAIN_VALID_SPLIT"
    )
else:
    classification=(
        "BOUNDED_BROADER_ON_DEMAND_REAL_PROVIDER_ACQUISITION_COMPLETED_"
        "GEOMETRY_CONTRAST_TARGET_NOT_REACHED"
    )
    next_stage=(
        "120F30E_R9F_C3_R2D_AUDIT_ACQUISITION_OUTCOMES_AND_NEXT_DOMAIN"
    )

# Frozen-authority verification after allowed cache writes.
for label,path,expected in (
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("PERSISTENT_CACHE_SOURCE",pcache_source_path,expected_pcache),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("OLD_LEDGER",ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if sha(path)!=expected:
        raise SystemExit(
            f"{label}_CHANGED_DURING_C3_R2C"
        )

report={
    "stage":"120F30E_R9F_C3_R2C",
    "status":"PASS",
    "classification":classification,
    "target_reached":target_reached,
    "input_dataset_sha256":expected_input,
    "output_dataset_sha256":dataset_sha,
    "output_dataset_path":str(dataset_path),
    "planned_action_count":len(plan),
    "evaluated_action_count":
        sum(1 for row in acquisition if not row.get("skipped")),
    "skipped_action_count":
        sum(1 for row in acquisition if row.get("skipped")),
    "acquisition_rows":acquisition,
    "acquisition_reason_counts":
        dict(sorted(acquisition_reason_counts.items())),
    "dataset_reason_counts":
        dict(sorted(reason_counts.items())),
    "record_count":len(records),
    "label_count":label_count,
    "positive_label_count":positive_count,
    "negative_label_count":negative_count,
    "initial_geometry_contrast_root_count":
        len(initial_geometry_roots),
    "initial_geometry_contrast_roots":
        initial_geometry_roots,
    "final_geometry_contrast_root_count":
        len(final_geometry_roots),
    "final_geometry_contrast_roots":
        final_geometry_roots,
    "target_geometry_contrast_root_count":
        TARGET_GEOMETRY_CONTRAST_ROOT_COUNT,
    "new_persistent_decision_file_count":
        len(new_decisions),
    "new_persistent_decision_files":
        new_decisions,
    "new_provider_evidence_file_count":
        len(new_evidence),
    "new_provider_evidence_files":
        new_evidence,
    "provider_statistics_before":stats_before,
    "provider_statistics_after":stats_after,
    "provider_id":str(provider.provider_id),
    "provider_config":{
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
    },
    "acquisition_domain":
        "proposal_action_mask AND NOT packing_action_mask",
    "only_r2b_planned_actions_evaluated":True,
    "policy_value_inference_used":False,
    "unevaluated_actions_treated_as_negative":False,
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "gpu_used":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "training_started":False,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(
        report,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    )
    + "\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2C BOUNDED BROADER ON_DEMAND REAL-PROVIDER ACQUISITION",
    "="*118,
    "CLASSIFICATION="+classification,
    f"TARGET_REACHED={target_reached}",
    f"OUTPUT_DATASET_SHA256={dataset_sha}",
    f"PLANNED_ACTION_COUNT={len(plan)}",
    f"EVALUATED_ACTION_COUNT={report['evaluated_action_count']}",
    f"FINAL_GEOMETRY_CONTRAST_ROOT_COUNT={len(final_geometry_roots)}",
    "FINAL_GEOMETRY_CONTRAST_ROOTS="
        + json.dumps(final_geometry_roots),
    "",
    "ACQUISITION REASON COUNTS",
    "-"*118,
    json.dumps(
        dict(sorted(acquisition_reason_counts.items())),
        sort_keys=True,
        indent=2,
    ),
    "",
    "ACQUISITION ROWS",
    "-"*118,
    json.dumps(
        acquisition,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("TARGET_REACHED="+str(target_reached).lower())
print("OUTPUT_DATASET_SHA256="+dataset_sha)
print("OUTPUT_DATASET_PATH="+str(dataset_path))
print("PLANNED_ACTION_COUNT="+str(len(plan)))
print(
    "EVALUATED_ACTION_COUNT="
    + str(report["evaluated_action_count"])
)
print(
    "SKIPPED_ACTION_COUNT="
    + str(report["skipped_action_count"])
)
print(
    "ACQUISITION_REASON_COUNTS="
    + json.dumps(
        dict(sorted(acquisition_reason_counts.items())),
        sort_keys=True,
    )
)
print("RECORD_COUNT="+str(len(records)))
print("LABEL_COUNT="+str(label_count))
print("POSITIVE_LABEL_COUNT="+str(positive_count))
print("NEGATIVE_LABEL_COUNT="+str(negative_count))
print(
    "INITIAL_GEOMETRY_CONTRAST_ROOT_COUNT="
    + str(len(initial_geometry_roots))
)
print(
    "FINAL_GEOMETRY_CONTRAST_ROOT_COUNT="
    + str(len(final_geometry_roots))
)
print(
    "FINAL_GEOMETRY_CONTRAST_ROOTS="
    + json.dumps(final_geometry_roots)
)
print(
    "NEW_PERSISTENT_DECISION_FILE_COUNT="
    + str(len(new_decisions))
)
print(
    "NEW_PROVIDER_EVIDENCE_FILE_COUNT="
    + str(len(new_evidence))
)
print(
    "ACQUISITION_DOMAIN="
    "proposal_action_mask_AND_NOT_packing_action_mask"
)
print("ONLY_R2B_PLANNED_ACTIONS_EVALUATED=true")
print("POLICY_VALUE_INFERENCE_USED=false")
print("UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("GPU_USED=false")
print("MCTS_USED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2C_BOUNDED_BROADER_PROVIDER_ACQUISITION_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2C_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "TARGET_REACHED=$(getf target_reached)"
echo "OUTPUT_DATASET_SHA256=$(getf output_dataset_sha256)"
echo "OUTPUT_DATASET_PATH=$(getf output_dataset_path)"
echo "PLANNED_ACTION_COUNT=$(getf planned_action_count)"
echo "EVALUATED_ACTION_COUNT=$(getf evaluated_action_count)"
echo "SKIPPED_ACTION_COUNT=$(getf skipped_action_count)"
echo "ACQUISITION_REASON_COUNTS=$(getf acquisition_reason_counts)"
echo "RECORD_COUNT=$(getf record_count)"
echo "LABEL_COUNT=$(getf label_count)"
echo "POSITIVE_LABEL_COUNT=$(getf positive_label_count)"
echo "NEGATIVE_LABEL_COUNT=$(getf negative_label_count)"
echo "INITIAL_GEOMETRY_CONTRAST_ROOT_COUNT=$(getf initial_geometry_contrast_root_count)"
echo "INITIAL_GEOMETRY_CONTRAST_ROOTS=$(getf initial_geometry_contrast_roots)"
echo "FINAL_GEOMETRY_CONTRAST_ROOT_COUNT=$(getf final_geometry_contrast_root_count)"
echo "FINAL_GEOMETRY_CONTRAST_ROOTS=$(getf final_geometry_contrast_roots)"
echo "NEW_PERSISTENT_DECISION_FILE_COUNT=$(getf new_persistent_decision_file_count)"
echo "NEW_PROVIDER_EVIDENCE_FILE_COUNT=$(getf new_provider_evidence_file_count)"
echo 'ACQUISITION_DOMAIN=proposal_action_mask_AND_NOT_packing_action_mask'
echo 'ONLY_R2B_PLANNED_ACTIONS_EVALUATED=true'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'GPU_USED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
