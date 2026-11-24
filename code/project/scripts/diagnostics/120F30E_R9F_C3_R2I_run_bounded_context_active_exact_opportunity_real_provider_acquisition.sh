#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2I
#
# BOUNDED real-provider acquisition after R2H resolved the exact
# interaction_opportunity authority.
#
# IMPORTANT refinement from the exact provider source:
#   opportunity > 0 is necessary but not sufficient to enter rotamer geometry.
#   BBDepOnDemandPackingProvider.evaluate() also excludes terminal positions:
#
#       if position <= 0 or position >= length - 1:
#           continue
#
#   and then rejects the proposal as REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE.
#
# Therefore this stage DOES NOT blindly execute the raw R2H 24-action plan
# (which contains some position-0 actions). It rebuilds a fail-closed,
# acquisition-only plan from the exact provider documents with ALL known
# pre-geometry gates:
#
#   proposal_action_mask
#   AND NOT packing_action_mask
#   AND static legal_action_mask
#   AND interaction_opportunity > 0
#   AND 0 < position < length-1
#   AND action not already labeled
#
# None of these predicates changes the MCTS action domain. They are used only
# to avoid wasting real-provider supervision acquisition on known pre-geometry
# rejects.
#
# Acquisition policy:
#   - prioritize non-contrast roots that already have a real PASS;
#   - deterministic position-diverse actions;
#   - max 4 actions/root;
#   - max 24 actions total;
#   - stop evaluating remaining actions for a root once it acquires
#     REJECT_PROPOSED_ROTAMER_GEOMETRY;
#   - stop globally once geometry-contrast root count reaches 4.
#
# Allowed writes:
#   cache/on_demand_packing_decisions/**
#   cache/on_demand_packing_evidence/**
#   cache/packing_feasibility_supervision_datasets/**
#   /tmp/a_x reports/logs
#
# Frozen:
#   src/**, checkpoint, active registry, replay, old ledger, Wave2.
#
# No GPU, policy/value inference, MCTS, terminal evaluation, native backup,
# optimizer.step(), or training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

INPUT_DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92.json"
R2H_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2H_exact_dynamic_opportunity_in_memory.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
PROVIDER_SOURCE="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
PCACHE_SOURCE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
FEAS_SOURCE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_SOURCE="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_DATASET_SHA="ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92"
EXPECTED_PACKING_ROOTS_SHA="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
EXPECTED_PACKING_FEATURES_SHA="5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_PCACHE_SHA="0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48"
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
EXPECTED_PROVIDER_ID="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"

DATASET_ROOT="$PROJECT/cache/packing_feasibility_supervision_datasets"
REPORT="$LOG_ROOT/120F30E_R9F_C3_R2I_context_active_exact_opportunity_real_provider_acquisition.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2I_context_active_exact_opportunity_real_provider_acquisition.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2I_context_active_exact_opportunity_real_provider_acquisition.log"

mkdir -p "$LOG_ROOT" "$DATASET_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2I_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ -f "$R2H_REPORT" ] || fail 120 "C3_R2H_REPORT_MISSING"

R2H_SHA="$(sha256sum "$R2H_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$INPUT_DATASET" "$R2H_REPORT" "$R2H_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$PROVIDER_SOURCE" \
"$PCACHE_SOURCE" "$FEAS_SOURCE" "$MASK_SOURCE" "$TRAINER" \
"$GEN3" "$REGISTRY" "$LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" \
"$EXPECTED_PCACHE_SHA" "$EXPECTED_FEAS_SHA" "$EXPECTED_MASK_SHA" \
"$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" "$EXPECTED_REGISTRY_SHA" \
"$EXPECTED_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" "$EXPECTED_PROVIDER_ID" \
"$DATASET_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2h_path=Path(sys.argv[3]).resolve()
expected_r2h_sha=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
provider_source_path=Path(sys.argv[9]).resolve()
pcache_source_path=Path(sys.argv[10]).resolve()
feas_path=Path(sys.argv[11]).resolve()
mask_path=Path(sys.argv[12]).resolve()
trainer_path=Path(sys.argv[13]).resolve()
gen3_path=Path(sys.argv[14]).resolve()
registry_path=Path(sys.argv[15]).resolve()
ledger_path=Path(sys.argv[16]).resolve()
wave2_path=Path(sys.argv[17]).resolve()

expected_dataset=sys.argv[18]
expected_roots=sys.argv[19]
expected_features=sys.argv[20]
expected_model=sys.argv[21]
expected_pcache=sys.argv[22]
expected_feas=sys.argv[23]
expected_mask=sys.argv[24]
expected_trainer=sys.argv[25]
expected_gen3=sys.argv[26]
expected_registry=sys.argv[27]
expected_ledger=sys.argv[28]
expected_wave2=sys.argv[29]
expected_provider_id=sys.argv[30]

dataset_root=Path(sys.argv[31]).resolve()
report_path=Path(sys.argv[32]).resolve()
details_path=Path(sys.argv[33]).resolve()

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

PASS="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOM="REJECT_PROPOSED_ROTAMER_GEOMETRY"
NO_TARGET="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY"
NOT_ACTIVE="REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE"
TOPOLOGY="REJECT_TOPOLOGY_LEGAL_MASK"

TARGET_CONTRAST_ROOT_COUNT=4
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

def canonical(obj:Any)->bytes:
    return (
        json.dumps(
            obj,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",",":"),
        )+"\n"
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
    ("INPUT_DATASET",dataset_path,expected_dataset),
    ("R2H_REPORT",r2h_path,expected_r2h_sha),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
    ("PERSISTENT_CACHE_SOURCE",pcache_source_path,expected_pcache),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("LEDGER",ledger_path,expected_ledger),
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
    raise SystemExit("RUNTIME_MISSING")

r2h=json.loads(r2h_path.read_text(encoding="utf-8"))
if r2h.get("status")!="PASS":
    raise SystemExit("R2H_NOT_PASS")
if r2h.get("classification") != (
    "EXACT_PROVIDER_DOCUMENT_INTERACTION_OPPORTUNITY_CAPTURED_AND_VALIDATED_"
    "BOUNDED_ACQUISITION_PLAN_READY"
):
    raise SystemExit("R2H_CLASSIFICATION_DIFFERS")
if int(r2h.get("validation_failure_count",-1))!=0:
    raise SystemExit("R2H_VALIDATION_NOT_EXACT")
if r2h.get("acquisition_only_prefilter_ready") is not True:
    raise SystemExit("R2H_PREFILTER_NOT_READY")

# Fail closed on exact provider pre-geometry gates that motivated this refined
# acquisition plan.
provider_text=provider_source_path.read_text(encoding="utf-8")
required_provider_fragments=(
    'legal_mask = static.get("legal_action_mask")',
    'opportunity = source.get("interaction_opportunity")',
    'if position <= 0 or position >= length - 1:',
    'reason="REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE"',
    'reason="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY"',
    'reason="REJECT_PROPOSED_ROTAMER_GEOMETRY"',
)
for fragment in required_provider_fragments:
    if fragment not in provider_text:
        raise SystemExit(
            "PROVIDER_PRE_GEOMETRY_CONTRACT_DIFFERS:"
            + fragment
        )

resolved,input_dataset=load_packing_feasibility_supervision_dataset(
    dataset_path
)
if resolved!=dataset_path:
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

# -------------------------------------------------------------------------
# Root metadata.
# -------------------------------------------------------------------------
packing_root_doc=json.loads(
    packing_roots_path.read_text(encoding="utf-8")
)

def walk(obj,depth=0,max_depth=14):
    yield obj
    if depth>=max_depth:
        return
    if isinstance(obj,dict):
        for value in obj.values():
            yield from walk(value,depth+1,max_depth)
    elif isinstance(obj,list):
        for value in obj:
            yield from walk(value,depth+1,max_depth)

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
        raise SystemExit(
            f"ROOT_RECORD_METADATA_INCOMPLETE:{root_id}"
        )
    return hits[0]

meta={}
for root_id in FRESH8:
    rec=root_record(root_id)
    meta[root_id]={
        "sequence":str(rec["sequence"]),
        "context_id":str(rec["context_id"]),
        "scaffold_id":str(rec["scaffold_id"]),
        "pose_id":str(rec["pose_id"]),
    }

# -------------------------------------------------------------------------
# Exact policy action domain + packing support masks.
# -------------------------------------------------------------------------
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
    "r9f_c3_r2i_trainer",
    trainer_path,
)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)

if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

root_masks={}
root_action_view_fp={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")

    adapted=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":
                str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":
                ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )

    proposal=np.asarray(
        adapted.proposal_action_mask.detach().cpu().numpy()
        if torch.is_tensor(adapted.proposal_action_mask)
        else adapted.proposal_action_mask,
        dtype=bool,
    )
    packing=np.asarray(
        raw.packing_action_mask.detach().cpu().numpy()
        if torch.is_tensor(raw.packing_action_mask)
        else raw.packing_action_mask,
        dtype=bool,
    )
    if proposal.shape!=packing.shape:
        raise SystemExit(f"MASK_SHAPE_DIFFERS:{root_id}")
    if proposal.ndim!=2 or proposal.shape[1]!=20:
        raise SystemExit(
            f"POLICY_AXIS_INVALID:{root_id}:{proposal.shape}"
        )
    if proposal.shape[0]!=len(meta[root_id]["sequence"]):
        raise SystemExit(
            f"SEQUENCE_MASK_LENGTH_DIFFERS:{root_id}"
        )

    view_fp=str(
        getattr(adapted,"policy_action_view_fingerprint","")
    )
    if not is_sha(view_fp):
        raise SystemExit(
            f"ACTION_VIEW_FINGERPRINT_INVALID:{root_id}"
        )

    root_masks[root_id]=(proposal,packing)
    root_action_view_fp[root_id]=view_fp

# -------------------------------------------------------------------------
# Provider construction: exact raw provider + persistent wrapper.
# -------------------------------------------------------------------------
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
        + ":expected="+expected_provider_id
    )

# -------------------------------------------------------------------------
# Mutable in-memory dataset copy + helpers.
# -------------------------------------------------------------------------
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
            "contract":
                "packing-feasibility-supervision-record-v1",
            **core,
        }
    )

def geometry_contrast(root_id):
    labels=records_by_root.get(
        root_id,{}
    ).get("labels",[])
    has_pass=any(
        x.get("feasible") is True
        and str(x.get("reason"))==PASS
        for x in labels
    )
    has_geom=any(
        x.get("feasible") is False
        and str(x.get("reason"))==GEOM
        for x in labels
    )
    return has_pass and has_geom

def has_real_pass(root_id):
    return any(
        x.get("feasible") is True
        and str(x.get("reason"))==PASS
        for x in records_by_root.get(
            root_id,{}
        ).get("labels",[])
    )

def contrast_roots():
    return [
        root_id
        for root_id in FRESH8
        if geometry_contrast(root_id)
    ]

initial_contrast_roots=contrast_roots()

# -------------------------------------------------------------------------
# Exact acquisition-only plan.
# -------------------------------------------------------------------------
def position_diverse(actions,limit):
    by_pos=defaultdict(list)
    for action in actions:
        by_pos[action[0]].append(action)

    chosen=[]
    used=set()

    for pos in sorted(by_pos):
        # Deterministic; no model/policy score.
        action=sorted(
            by_pos[pos],
            key=lambda x:(x[1],x[0]),
        )[0]
        chosen.append(action)
        used.add(action)
        if len(chosen)>=limit:
            return chosen

    for action in sorted(
        actions,
        key=lambda x:(x[0],x[1]),
    ):
        if action in used:
            continue
        chosen.append(action)
        if len(chosen)>=limit:
            break

    return chosen

priority_roots=sorted(
    [
        root_id
        for root_id in FRESH8
        if not geometry_contrast(root_id)
    ],
    key=lambda root_id:(
        0 if has_real_pass(root_id) else 1,
        FRESH8.index(root_id),
    ),
)

plan=[]
plan_by_root={}
preflight_counts={}

for root_id in priority_roots:
    m=meta[root_id]
    sequence=m["sequence"]
    seed_labels=records_by_root.get(
        root_id,{}
    ).get("labels",[])
    if not seed_labels:
        raise SystemExit(
            f"ROOT_WITHOUT_EXISTING_REAL_LABEL:{root_id}"
        )

    # _documents() only resolves identity-bound documents.
    seed=seed_labels[0]
    request=OnDemandPackingRequest.create(
        context_id=m["context_id"],
        scaffold_id=m["scaffold_id"],
        pose_id=m["pose_id"],
        current_sequence=sequence,
        position=int(seed["position"]),
        target_amino_acid=str(seed["amino_acid"]),
        remaining_budget=12,
        mutation_history=(),
    )

    _,source,static=raw_provider._documents(request)

    opportunity=np.asarray(
        source.get("interaction_opportunity"),
        dtype=np.float64,
    )
    legal=np.asarray(
        static.get("legal_action_mask"),
        dtype=bool,
    )
    order=str(static.get("amino_acid_order",""))
    length=int(static.get("length",-1))

    proposal,packing=root_masks[root_id]

    if order!=AA20:
        raise SystemExit(f"AA_ORDER_DIFFERS:{root_id}")
    if length!=len(sequence):
        raise SystemExit(f"LENGTH_DIFFERS:{root_id}")
    if opportunity.shape!=proposal.shape:
        raise SystemExit(
            f"OPPORTUNITY_SHAPE_DIFFERS:{root_id}"
        )
    if legal.shape!=proposal.shape:
        raise SystemExit(
            f"LEGAL_MASK_SHAPE_DIFFERS:{root_id}"
        )

    labeled={
        (
            int(label["position"]),
            int(label["amino_acid_index"]),
        )
        for label in seed_labels
    }

    domain=(
        proposal
        & (~packing)
        & legal
        & (opportunity>0.0)
    )

    # Exact REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE prefilter.
    if length>=1:
        domain[0,:]=False
    if length>=2:
        domain[length-1,:]=False

    actions=[
        (pos,aa)
        for pos in range(length)
        for aa in range(20)
        if bool(domain[pos,aa])
        and (pos,aa) not in labeled
    ]

    remaining=max(0,MAX_TOTAL-len(plan))
    chosen=position_diverse(
        actions,
        min(MAX_PER_ROOT,remaining),
    )

    rows=[]
    for pos,aa in chosen:
        item={
            "root_id":root_id,
            "position":pos,
            "amino_acid_index":aa,
            "amino_acid":AA20[aa],
            "opportunity_value":
                float(opportunity[pos,aa]),
            "root_already_has_real_pass":
                has_real_pass(root_id),
            "selection_source":
                "EXACT_PROVIDER_PRE_GEOMETRY_GATES_CONTEXT_ACTIVE_OPPORTUNITY_POSITIVE_BROADER_DOMAIN",
        }
        rows.append(item)
        plan.append(item)

    plan_by_root[root_id]=rows
    preflight_counts[root_id]={
        "length":length,
        "candidate_count_after_exact_pre_geometry_prefilters":
            len(actions),
        "planned_action_count":len(rows),
        "root_already_has_real_pass":
            has_real_pass(root_id),
    }

    if len(plan)>=MAX_TOTAL:
        break

if not plan:
    raise SystemExit(
        "NO_CONTEXT_ACTIVE_OPPORTUNITY_POSITIVE_UNLABELED_ACTIONS"
    )

if len(plan)>MAX_TOTAL:
    raise SystemExit("PLAN_TOTAL_BOUND_EXCEEDED")
for root_id,rows in plan_by_root.items():
    if len(rows)>MAX_PER_ROOT:
        raise SystemExit(
            f"PLAN_ROOT_BOUND_EXCEEDED:{root_id}"
        )

# -------------------------------------------------------------------------
# Persistent cache/evidence snapshots before actual provider calls.
# -------------------------------------------------------------------------
def snapshot_cache():
    out={}
    for name,root in (
        (
            "decisions",
            project/"cache/on_demand_packing_decisions",
        ),
        (
            "evidence",
            project/"cache/on_demand_packing_evidence",
        ),
    ):
        files=set()
        if root.is_dir():
            files={
                str(p.resolve())
                for p in root.rglob("*.json")
            }
        out[name]=files
    return out

before=snapshot_cache()
stats_before=provider.statistics()

acquisition=[]
per_root_provider_calls=Counter()

for root_id in priority_roots:
    if (
        len(contrast_roots())
        >= TARGET_CONTRAST_ROOT_COUNT
    ):
        break

    if geometry_contrast(root_id):
        continue

    m=meta[root_id]
    geometry=resolver.resolve(m["context_id"])
    geometry_fp=str(
        getattr(geometry,"geometry_fingerprint","")
    )
    if not is_sha(geometry_fp):
        raise SystemExit(
            f"GEOMETRY_FINGERPRINT_INVALID:{root_id}"
        )

    for planned in plan_by_root.get(root_id,[]):
        if (
            len(contrast_roots())
            >= TARGET_CONTRAST_ROOT_COUNT
        ):
            break
        if geometry_contrast(root_id):
            break

        pos=int(planned["position"])
        aa_idx=int(planned["amino_acid_index"])
        aa=str(planned["amino_acid"])

        # Re-resolve exact documents immediately before provider call and
        # fail closed if any acquisition prefilter changed.
        probe=OnDemandPackingRequest.create(
            context_id=m["context_id"],
            scaffold_id=m["scaffold_id"],
            pose_id=m["pose_id"],
            current_sequence=m["sequence"],
            position=pos,
            target_amino_acid=aa,
            remaining_budget=12,
            mutation_history=(),
        )

        _,source,static=raw_provider._documents(probe)

        opportunity=np.asarray(
            source.get("interaction_opportunity"),
            dtype=np.float64,
        )
        legal=np.asarray(
            static.get("legal_action_mask"),
            dtype=bool,
        )
        proposal,packing=root_masks[root_id]
        length=int(static.get("length",-1))

        if not bool(proposal[pos,aa_idx]):
            raise SystemExit(
                f"PRECALL_PROPOSAL_DOMAIN_DIFFERS:"
                f"{root_id}:{pos}:{aa}"
            )
        if bool(packing[pos,aa_idx]):
            raise SystemExit(
                f"PRECALL_PACKING_SUPPORT_DIFFERS:"
                f"{root_id}:{pos}:{aa}"
            )
        if not bool(legal[pos,aa_idx]):
            raise SystemExit(
                f"PRECALL_TOPOLOGY_LEGAL_DIFFERS:"
                f"{root_id}:{pos}:{aa}"
            )
        if float(opportunity[pos,aa_idx])<=0.0:
            raise SystemExit(
                f"PRECALL_OPPORTUNITY_NOT_POSITIVE:"
                f"{root_id}:{pos}:{aa}"
            )
        if pos<=0 or pos>=length-1:
            raise SystemExit(
                f"PRECALL_CONTEXT_ACTIVE_POSITION_DIFFERS:"
                f"{root_id}:{pos}:{length}"
            )

        decision=provider.evaluate(
            probe,
            geometry,
        )
        per_root_provider_calls[root_id]+=1

        if str(decision.provider_id)!=expected_provider_id:
            raise SystemExit(
                f"DECISION_PROVIDER_ID_DIFFERS:"
                f"{root_id}:{pos}:{aa}"
            )

        request_fp=str(probe.request_fingerprint)
        decision_fp=str(
            decision.decision_fingerprint
        )

        if not is_sha(request_fp) or not is_sha(decision_fp):
            raise SystemExit(
                f"PROVIDER_FINGERPRINT_INVALID:"
                f"{root_id}:{pos}:{aa}"
            )

        row={
            **planned,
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
        }

        # These are exact gates we filtered out. If any still occur, our
        # acquisition prefilter contract is invalid and the stage must fail
        # rather than silently training on them.
        if row["reason"] in {
            NO_TARGET,
            NOT_ACTIVE,
            TOPOLOGY,
        }:
            raise SystemExit(
                "PRE_GEOMETRY_REJECTION_ESCAPED_PREFILTER:"
                + json.dumps(
                    {
                        "root_id":root_id,
                        "position":pos,
                        "amino_acid":aa,
                        "reason":row["reason"],
                    },
                    sort_keys=True,
                )
            )

        if row["feasible"] and not row["packing_fingerprints"]:
            raise SystemExit(
                f"FEASIBLE_WITHOUT_PACKING_FP:"
                f"{root_id}:{pos}:{aa}"
            )
        if (
            not row["feasible"]
            and row["packing_fingerprints"]
        ):
            raise SystemExit(
                f"REJECTED_WITH_PACKING_FP:"
                f"{root_id}:{pos}:{aa}"
            )

        record=records_by_root[root_id]
        existing={
            (
                int(x["position"]),
                int(x["amino_acid_index"]),
            )
            for x in record["labels"]
        }
        if (pos,aa_idx) in existing:
            raise SystemExit(
                f"PLANNED_ACTION_ALREADY_LABELED:"
                f"{root_id}:{pos}:{aa}"
            )

        record["labels"].append(
            {
                "position":pos,
                "amino_acid_index":aa_idx,
                "amino_acid":aa,
                "feasible":row["feasible"],
                "reason":row["reason"],
                "provider_evidence_fingerprint":
                    decision_fp,
                "provider_decision_fingerprint":
                    decision_fp,
                "provider_request_fingerprint":
                    request_fp,
                "provider_id":row["provider_id"],
                "evaluated_candidate_count":
                    row["evaluated_candidate_count"],
                "packing_fingerprints":
                    row["packing_fingerprints"],
                "target_source":
                    PACKING_FEASIBILITY_TARGET_SOURCE,
                "provenance_authority":
                    "120F30E_R9F_C3_R2I_CONTEXT_ACTIVE_EXACT_OPPORTUNITY_REAL_PROVIDER",
                "selection_source":
                    row["selection_source"],
                "geometry_fingerprint":
                    geometry_fp,
            }
        )
        refresh_record_fp(record)
        acquisition.append(row)

        # One true geometry reject is sufficient to complete this already-PASS
        # root as an independent geometry-contrast root.
        if row["reason"]==GEOM and has_real_pass(root_id):
            break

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

reason_counts=Counter(
    str(label.get("reason"))
    for record in records
    for label in record["labels"]
)
acquisition_reason_counts=Counter(
    str(row["reason"])
    for row in acquisition
)

label_count=sum(
    len(record["labels"])
    for record in records
)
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

final_contrast_roots=contrast_roots()
new_contrast_roots=[
    root_id
    for root_id in final_contrast_roots
    if root_id not in initial_contrast_roots
]

target_reached=(
    len(final_contrast_roots)
    >= TARGET_CONTRAST_ROOT_COUNT
)

dataset={
    "contract":
        PACKING_FEASIBILITY_SUPERVISION_DATASET_CONTRACT,
    "status":"PASS",
    "target_id":"pdl1_generic_v1",
    "record_count":len(records),
    "label_count":label_count,
    "positive_label_count":positive_count,
    "negative_label_count":negative_count,
    "records":records,
    "config":{
        "source_stage":"120F30E_R9F_C3_R2I",
        "parent_dataset_sha256":expected_dataset,
        "policy_action_mask_semantics":
            ON_DEMAND_RUNTIME_PACKING,
        "provider_id":expected_provider_id,
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
        "target_geometry_contrast_root_count":
            TARGET_CONTRAST_ROOT_COUNT,
        "maximum_actions_per_root":
            MAX_PER_ROOT,
        "maximum_total_actions":
            MAX_TOTAL,
        "acquisition_only_prefilters":[
            "proposal_action_mask",
            "NOT packing_action_mask",
            "static legal_action_mask",
            "interaction_opportunity > 0.0",
            "0 < position < length-1",
            "action not already labeled",
        ],
        "proposal_action_mask_role":
            "ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask_role":
            "EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "policy_value_inference_used":False,
        "unevaluated_actions_are_negative":False,
        "pre_geometry_rejects_are_geometry_negatives":False,
    },
    "source_artifacts":{
        "parent_dataset_sha256":expected_dataset,
        "r2h_report_sha256":expected_r2h_sha,
        "packing_root_artifact_sha256":
            expected_roots,
        "packing_feature_artifact_sha256":
            expected_features,
        "runtime_assets_report_sha256":
            sha(runtime_path),
        "provider_source_sha256":
            sha(provider_source_path),
    },
}

validate_packing_feasibility_supervision_dataset(
    dataset
)

payload=canonical(dataset)
dataset_sha=hashlib.sha256(payload).hexdigest()
output_dataset_path=(
    dataset_root/f"{dataset_sha}.json"
)

if output_dataset_path.exists():
    if output_dataset_path.read_bytes()!=payload:
        raise SystemExit(
            "DATASET_CONTENT_ADDRESS_COLLISION"
        )
else:
    output_dataset_path.write_bytes(payload)

if sha(output_dataset_path)!=dataset_sha:
    raise SystemExit(
        "DATASET_ROUNDTRIP_SHA_DIFFERS"
    )

if target_reached:
    classification=(
        "CONTEXT_ACTIVE_EXACT_OPPORTUNITY_REAL_PROVIDER_ACQUISITION_"
        "REACHED_FOUR_GEOMETRY_CONTRAST_ROOTS"
    )
    next_stage=(
        "120F30E_R9F_C3_R3_BUILD_REASON_STRATIFIED_GEOMETRY_SUPERVISION_AND_PARETO_SPLIT_AUDIT"
    )
else:
    classification=(
        "CONTEXT_ACTIVE_EXACT_OPPORTUNITY_REAL_PROVIDER_ACQUISITION_"
        "COMPLETED_BUT_FOUR_GEOMETRY_CONTRAST_ROOTS_NOT_REACHED"
    )
    next_stage=(
        "120F30E_R9F_C3_R2J_AUDIT_CONTEXT_ACTIVE_ACQUISITION_OUTCOMES"
    )

# Frozen authority verification after allowed cache writes.
for label,path,expected in (
    ("MODEL",model_path,expected_model),
    ("PERSISTENT_CACHE_SOURCE",pcache_source_path,expected_pcache),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("LEDGER",ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if sha(path)!=expected:
        raise SystemExit(
            f"{label}_CHANGED_DURING_R2I"
        )

report={
    "stage":"120F30E_R9F_C3_R2I",
    "status":"PASS",
    "classification":classification,
    "target_reached":target_reached,
    "input_dataset_sha256":expected_dataset,
    "output_dataset_sha256":dataset_sha,
    "output_dataset_path":
        str(output_dataset_path),
    "initial_geometry_contrast_root_count":
        len(initial_contrast_roots),
    "initial_geometry_contrast_roots":
        initial_contrast_roots,
    "final_geometry_contrast_root_count":
        len(final_contrast_roots),
    "final_geometry_contrast_roots":
        final_contrast_roots,
    "new_geometry_contrast_root_count":
        len(new_contrast_roots),
    "new_geometry_contrast_roots":
        new_contrast_roots,
    "target_geometry_contrast_root_count":
        TARGET_CONTRAST_ROOT_COUNT,
    "priority_roots":priority_roots,
    "preflight_candidate_counts":
        preflight_counts,
    "bounded_plan_action_count":
        len(plan),
    "bounded_plan":plan,
    "provider_evaluated_action_count":
        len(acquisition),
    "provider_calls_by_root":
        dict(sorted(per_root_provider_calls.items())),
    "acquisition_reason_counts":
        dict(sorted(acquisition_reason_counts.items())),
    "acquisition_rows":acquisition,
    "dataset_reason_counts":
        dict(sorted(reason_counts.items())),
    "record_count":len(records),
    "label_count":label_count,
    "positive_label_count":positive_count,
    "negative_label_count":negative_count,
    "new_persistent_decision_file_count":
        len(new_decisions),
    "new_persistent_decision_files":
        new_decisions,
    "new_provider_evidence_file_count":
        len(new_evidence),
    "new_provider_evidence_files":
        new_evidence,
    "provider_statistics_before":
        stats_before,
    "provider_statistics_after":
        stats_after,
    "provider_id":str(provider.provider_id),
    "acquisition_only_prefilter_contract":{
        "proposal_action_mask":
            "ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask":
            "EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "static_legal_action_mask":
            "ACQUISITION_PREFILTER_ONLY",
        "interaction_opportunity_positive":
            "ACQUISITION_PREFILTER_ONLY",
        "interior_position":
            "ACQUISITION_PREFILTER_ONLY",
        "provider_truth_required":
            True,
        "unevaluated_actions_are_negative":
            False,
    },
    "source_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "gpu_used":False,
    "policy_value_inference_used":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "optimizer_step_called":False,
    "training_started":False,
    "next_stage":next_stage,
}

report_path.write_text(
    json.dumps(
        report,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    )+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2I CONTEXT-ACTIVE EXACT-OPPORTUNITY REAL-PROVIDER ACQUISITION",
    "="*118,
    "CLASSIFICATION="+classification,
    f"TARGET_REACHED={target_reached}",
    f"OUTPUT_DATASET_SHA256={dataset_sha}",
    f"INITIAL_GEOMETRY_CONTRAST_ROOT_COUNT={len(initial_contrast_roots)}",
    f"FINAL_GEOMETRY_CONTRAST_ROOT_COUNT={len(final_contrast_roots)}",
    f"NEW_GEOMETRY_CONTRAST_ROOTS={json.dumps(new_contrast_roots)}",
    f"BOUNDED_PLAN_ACTION_COUNT={len(plan)}",
    f"PROVIDER_EVALUATED_ACTION_COUNT={len(acquisition)}",
    "",
    "ACQUISITION REASON COUNTS",
    "-"*118,
    json.dumps(
        dict(sorted(acquisition_reason_counts.items())),
        sort_keys=True,
        indent=2,
    ),
    "",
    "PREFLIGHT CANDIDATE COUNTS",
    "-"*118,
    json.dumps(
        preflight_counts,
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
print("OUTPUT_DATASET_PATH="+str(output_dataset_path))
print("INITIAL_GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(initial_contrast_roots)))
print("INITIAL_GEOMETRY_CONTRAST_ROOTS="+json.dumps(initial_contrast_roots))
print("FINAL_GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(final_contrast_roots)))
print("FINAL_GEOMETRY_CONTRAST_ROOTS="+json.dumps(final_contrast_roots))
print("NEW_GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(new_contrast_roots)))
print("NEW_GEOMETRY_CONTRAST_ROOTS="+json.dumps(new_contrast_roots))
print("BOUNDED_PLAN_ACTION_COUNT="+str(len(plan)))
print("PROVIDER_EVALUATED_ACTION_COUNT="+str(len(acquisition)))
print("PROVIDER_CALLS_BY_ROOT="+json.dumps(dict(sorted(per_root_provider_calls.items())),sort_keys=True))
print("ACQUISITION_REASON_COUNTS="+json.dumps(dict(sorted(acquisition_reason_counts.items())),sort_keys=True))
print("RECORD_COUNT="+str(len(records)))
print("LABEL_COUNT="+str(label_count))
print("POSITIVE_LABEL_COUNT="+str(positive_count))
print("NEGATIVE_LABEL_COUNT="+str(negative_count))
print("NEW_PERSISTENT_DECISION_FILE_COUNT="+str(len(new_decisions)))
print("NEW_PROVIDER_EVIDENCE_FILE_COUNT="+str(len(new_evidence)))
print("PRE_GEOMETRY_NO_TARGET_REJECT_ALLOWED=false")
print("PRE_GEOMETRY_NOT_CONTEXT_ACTIVE_REJECT_ALLOWED=false")
print("PRE_GEOMETRY_TOPOLOGY_REJECT_ALLOWED=false")
print("PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED")
print("PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED")
print("UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false")
print("SOURCE_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("GPU_USED=false")
print("POLICY_VALUE_INFERENCE_USED=false")
print("MCTS_USED=false")
print("OPTIMIZER_STEP_CALLED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2I_CONTEXT_ACTIVE_EXACT_OPPORTUNITY_PROVIDER_ACQUISITION_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2I_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "TARGET_REACHED=$(getf target_reached)"
echo "OUTPUT_DATASET_SHA256=$(getf output_dataset_sha256)"
echo "OUTPUT_DATASET_PATH=$(getf output_dataset_path)"
echo "INITIAL_GEOMETRY_CONTRAST_ROOT_COUNT=$(getf initial_geometry_contrast_root_count)"
echo "INITIAL_GEOMETRY_CONTRAST_ROOTS=$(getf initial_geometry_contrast_roots)"
echo "FINAL_GEOMETRY_CONTRAST_ROOT_COUNT=$(getf final_geometry_contrast_root_count)"
echo "FINAL_GEOMETRY_CONTRAST_ROOTS=$(getf final_geometry_contrast_roots)"
echo "NEW_GEOMETRY_CONTRAST_ROOT_COUNT=$(getf new_geometry_contrast_root_count)"
echo "NEW_GEOMETRY_CONTRAST_ROOTS=$(getf new_geometry_contrast_roots)"
echo "BOUNDED_PLAN_ACTION_COUNT=$(getf bounded_plan_action_count)"
echo "PROVIDER_EVALUATED_ACTION_COUNT=$(getf provider_evaluated_action_count)"
echo "PROVIDER_CALLS_BY_ROOT=$(getf provider_calls_by_root)"
echo "ACQUISITION_REASON_COUNTS=$(getf acquisition_reason_counts)"
echo "DATASET_REASON_COUNTS=$(getf dataset_reason_counts)"
echo "RECORD_COUNT=$(getf record_count)"
echo "LABEL_COUNT=$(getf label_count)"
echo "POSITIVE_LABEL_COUNT=$(getf positive_label_count)"
echo "NEGATIVE_LABEL_COUNT=$(getf negative_label_count)"
echo "NEW_PERSISTENT_DECISION_FILE_COUNT=$(getf new_persistent_decision_file_count)"
echo "NEW_PROVIDER_EVIDENCE_FILE_COUNT=$(getf new_provider_evidence_file_count)"
echo 'PRE_GEOMETRY_NO_TARGET_REJECT_ALLOWED=false'
echo 'PRE_GEOMETRY_NOT_CONTEXT_ACTIVE_REJECT_ALLOWED=false'
echo 'PRE_GEOMETRY_TOPOLOGY_REJECT_ALLOWED=false'
echo 'PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED'
echo 'PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED'
echo 'UNEVALUATED_ACTIONS_TREATED_AS_NEGATIVE=false'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'GPU_USED=false'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'MCTS_USED=false'
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
