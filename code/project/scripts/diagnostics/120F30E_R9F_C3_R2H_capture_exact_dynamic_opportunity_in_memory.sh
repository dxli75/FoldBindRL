#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2H
#
# READ-ONLY CPU diagnostic.
#
# R2G resolved the exact provider call chain:
#
#   verified, source, static = self._documents(request)
#   opportunity = source.get("interaction_opportunity")
#   legal_mask  = static.get("legal_action_mask")
#
# This stage therefore captures the exact in-memory Lx20 opportunity authority
# by calling ONLY BBDepOnDemandPackingProvider._documents(request).
#
# It DOES NOT call provider.evaluate().
# It DOES NOT use the Persistent provider wrapper.
# It DOES NOT write provider decisions/evidence/cache.
#
# The captured opportunity matrix is accepted only if it exactly reproduces
# already-observed real-provider gate semantics:
#
#   REJECT_NO_TARGET_INTERACTION_OPPORTUNITY -> opportunity <= 0
#   every observed later-stage result         -> opportunity > 0
#
# where later-stage results currently include:
#   PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING
#   REJECT_PROPOSED_ROTAMER_GEOMETRY
#   REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS
#
# If validated, build an acquisition-only bounded plan over:
#
#   proposal_action_mask
#   AND NOT packing_action_mask
#   AND opportunity > 0
#   AND not already labeled
#
# Priority:
#   non-geometry-contrast roots that already have a real PASS first,
#   because one geometry rejection can complete an independent contrast root.
#
# Within each root:
#   deterministic position-diverse selection, max 4 actions/root.
# Global maximum: 24 actions.
#
# Architectural boundary remains frozen:
#   proposal_action_mask = ACTION DOMAIN
#   packing_action_mask  = EVIDENCE/SUPPORT ONLY
#
# No GPU, no optimizer.step(), no MCTS, no terminal evaluation, no backup,
# no training, and no source/checkpoint/registry/replay/ledger/Wave2/cache
# modification.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92.json"
R2G_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2G_provider_dynamic_context_builder_call_chain.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
PROVIDER_SOURCE="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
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
EXPECTED_FEAS_SHA="187f02040189cbbb069370b48b36f97d95a2f3a9f8a9506b56384cb383bb182f"
EXPECTED_MASK_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
EXPECTED_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
EXPECTED_PROVIDER_ID="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2H_exact_dynamic_opportunity_in_memory.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2H_exact_dynamic_opportunity_in_memory.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2H_exact_dynamic_opportunity_in_memory.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2H_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ -f "$R2G_REPORT" ] || fail 120 "C3_R2G_REPORT_MISSING"

R2G_SHA="$(sha256sum "$R2G_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2G_REPORT" "$R2G_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$PROVIDER_SOURCE" \
"$FEAS_SOURCE" "$MASK_SOURCE" "$TRAINER" "$GEN3" "$REGISTRY" \
"$LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_REGISTRY_SHA" "$EXPECTED_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$EXPECTED_PROVIDER_ID" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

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
r2g_path=Path(sys.argv[3]).resolve()
expected_r2g_sha=sys.argv[4]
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
expected_provider_id=sys.argv[28]

report_path=Path(sys.argv[29]).resolve()
details_path=Path(sys.argv[30]).resolve()

from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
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
    ("R2G_REPORT",r2g_path,expected_r2g_sha),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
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

for label,path in (
    ("PROVIDER_SOURCE",provider_source_path),
    ("RUNTIME",runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r2g=json.loads(r2g_path.read_text(encoding="utf-8"))
if r2g.get("status")!="PASS":
    raise SystemExit("R2G_NOT_PASS")
if r2g.get("classification") != (
    "DYNAMIC_CONTEXT_BUILDER_CALL_CHAIN_STATICALLY_RESOLVED_"
    "CONTROLLED_RUNTIME_CAPTURE_CAN_TARGET_EXACT_BOUNDARY"
):
    raise SystemExit("R2G_CLASSIFICATION_DIFFERS")
if r2g.get("provider_evaluate_called") is not False:
    raise SystemExit("R2G_PROVIDER_CALL_BOUNDARY_DIFFERS")

# Fail closed if the provider source has changed since the R2G audit.
r2g_provider_sha=str(r2g.get("provider_source_sha256",""))
if len(r2g_provider_sha)!=64:
    raise SystemExit("R2G_PROVIDER_SOURCE_SHA_MISSING")
if sha(provider_source_path)!=r2g_provider_sha:
    raise SystemExit("PROVIDER_SOURCE_CHANGED_AFTER_R2G")

target_statements={
    row.get("statement")
    for row in r2g.get("target_assignments",[])
}
required_statements={
    'legal_mask = static.get("legal_action_mask")',
    'opportunity = source.get("interaction_opportunity")',
    'labels = source.get("residue_labels")',
}
if not required_statements.issubset(target_statements):
    raise SystemExit("R2G_TARGET_ASSIGNMENT_CONTRACT_DIFFERS")

resolved,dataset=load_packing_feasibility_supervision_dataset(dataset_path)
if resolved!=dataset_path:
    raise SystemExit("DATASET_RESOLVED_PATH_DIFFERS")
records={str(r["root_id"]):r for r in dataset["records"]}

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
# Root identity metadata.
# -------------------------------------------------------------------------
packing_root_doc=json.loads(packing_roots_path.read_text(encoding="utf-8"))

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
        if isinstance(value,dict) and str(value.get("root_id",""))==root_id:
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
# Reconstruct exact proposal_action_mask and packing_action_mask.
# -------------------------------------------------------------------------
samples=load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
)
sample_by_root={str(x.base.root_id):x for x in samples}

spec=importlib.util.spec_from_file_location("r9f_c3_r2h_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

root_masks={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")
    adapted=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":
                str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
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
        raise SystemExit(f"POLICY_AXIS_INVALID:{root_id}:{proposal.shape}")
    if proposal.shape[0]!=len(meta[root_id]["sequence"]):
        raise SystemExit(f"SEQUENCE_MASK_LENGTH_DIFFERS:{root_id}")
    root_masks[root_id]=(proposal,packing)

# -------------------------------------------------------------------------
# Instantiate RAW provider only. No persistent wrapper, no evaluate().
# -------------------------------------------------------------------------
resolver=StaticGeometryResolver(
    project_root=project,
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
    receptor_path=Path(runtime["receptor"]).resolve(),
)
provider=BBDepOnDemandPackingProvider(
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
if str(provider.provider_id)!=expected_provider_id:
    raise SystemExit(
        "PROVIDER_ID_DIFFERS:"
        + str(provider.provider_id)
        + ":expected="+expected_provider_id
    )
if not hasattr(provider,"_documents"):
    raise SystemExit("PROVIDER_DOCUMENTS_HELPER_MISSING")

# -------------------------------------------------------------------------
# Exact in-memory capture from _documents(request).
# We use an already-real labeled action for each root to construct a request,
# but _documents() itself only resolves identity-bound documents.
# -------------------------------------------------------------------------
opportunity_by_root={}
document_capture={}
validation_rows=[]
validation_failure_count=0

for root_id in FRESH8:
    labels=list(records.get(root_id,{}).get("labels",[]))
    if not labels:
        raise SystemExit(f"ROOT_HAS_NO_REAL_LABEL_FOR_CAPTURE_REQUEST:{root_id}")

    seed_label=labels[0]
    pos=int(seed_label["position"])
    aa=str(seed_label["amino_acid"])
    if aa not in AA20:
        raise SystemExit(f"CAPTURE_REQUEST_AA_INVALID:{root_id}:{aa}")

    request=OnDemandPackingRequest.create(
        context_id=meta[root_id]["context_id"],
        scaffold_id=meta[root_id]["scaffold_id"],
        pose_id=meta[root_id]["pose_id"],
        current_sequence=meta[root_id]["sequence"],
        position=pos,
        target_amino_acid=aa,
        remaining_budget=12,
        mutation_history=(),
    )

    verified,source,static=provider._documents(request)

    opportunity=source.get("interaction_opportunity")
    legal_mask=static.get("legal_action_mask")
    labels_doc=source.get("residue_labels")
    order=str(static.get("amino_acid_order",""))
    length=int(static.get("length",-1))

    if order!=AA20:
        raise SystemExit(f"AA_ORDER_DIFFERS:{root_id}:{order}")
    if length!=len(meta[root_id]["sequence"]):
        raise SystemExit(f"STATIC_LENGTH_DIFFERS:{root_id}:{length}")
    if not isinstance(opportunity,list):
        raise SystemExit(f"OPPORTUNITY_NOT_LIST:{root_id}")
    if not isinstance(legal_mask,list):
        raise SystemExit(f"LEGAL_MASK_NOT_LIST:{root_id}")
    if not isinstance(labels_doc,list):
        raise SystemExit(f"RESIDUE_LABELS_NOT_LIST:{root_id}")

    opp=np.asarray(opportunity,dtype=np.float64)
    legal=np.asarray(legal_mask,dtype=bool)
    if opp.shape!=root_masks[root_id][0].shape:
        raise SystemExit(
            f"OPPORTUNITY_SHAPE_DIFFERS:{root_id}:"
            f"{opp.shape}:{root_masks[root_id][0].shape}"
        )
    if legal.shape!=opp.shape:
        raise SystemExit(f"LEGAL_OPPORTUNITY_SHAPE_DIFFERS:{root_id}")

    opportunity_by_root[root_id]=opp
    document_capture[root_id]={
        "verified_context_id":str(
            verified.get("context_id",request.context_id)
        ),
        "source_context_id":str(
            verified.get("source_context_id","")
        ),
        "source_scaffold_id":str(source.get("scaffold_id","")),
        "source_pose_id":str(source.get("pose_id","")),
        "static_scaffold_id":str(source.get("scaffold_static_id","")),
        "length":length,
        "amino_acid_order":order,
        "opportunity_shape":list(opp.shape),
        "opportunity_positive_count":int(np.count_nonzero(opp>0.0)),
        "opportunity_nonpositive_count":int(np.count_nonzero(opp<=0.0)),
        "opportunity_min":float(np.min(opp)),
        "opportunity_max":float(np.max(opp)),
    }

    for label in labels:
        p=int(label["position"])
        a=int(label["amino_acid_index"])
        reason=str(label.get("reason"))
        value=float(opp[p,a])

        if reason==NO_TARGET:
            expected_positive=False
        else:
            # Every other currently observed provider result is downstream
            # of the exact opportunity<=0 rejection gate.
            expected_positive=True

        observed_positive=value>0.0
        ok=(observed_positive==expected_positive)
        validation_failure_count+=int(not ok)
        validation_rows.append({
            "root_id":root_id,
            "position":p,
            "amino_acid_index":a,
            "amino_acid":AA20[a],
            "reason":reason,
            "opportunity_value":value,
            "expected_opportunity_positive":expected_positive,
            "observed_opportunity_positive":observed_positive,
            "exact_gate_match":ok,
        })

if validation_failure_count!=0:
    raise SystemExit(
        f"EXACT_OPPORTUNITY_GATE_VALIDATION_FAILED:{validation_failure_count}"
    )

validation_reason_counts=Counter(
    row["reason"] for row in validation_rows
)
if validation_reason_counts.get(NO_TARGET,0)!=25:
    raise SystemExit(
        "NO_TARGET_VALIDATION_COUNT_DIFFERS:"
        + str(validation_reason_counts.get(NO_TARGET,0))
    )
if validation_reason_counts.get(PASS,0)!=12:
    raise SystemExit(
        "PASS_VALIDATION_COUNT_DIFFERS:"
        + str(validation_reason_counts.get(PASS,0))
    )
if validation_reason_counts.get(GEOM,0)!=2:
    raise SystemExit(
        "GEOMETRY_VALIDATION_COUNT_DIFFERS:"
        + str(validation_reason_counts.get(GEOM,0))
    )

# -------------------------------------------------------------------------
# Build acquisition-only opportunity-positive broader-domain plan.
# -------------------------------------------------------------------------
def has_geometry_contrast(root_id):
    root_labels=list(records.get(root_id,{}).get("labels",[]))
    has_pass=any(
        x.get("feasible") is True and str(x.get("reason"))==PASS
        for x in root_labels
    )
    has_geom=any(
        x.get("feasible") is False and str(x.get("reason"))==GEOM
        for x in root_labels
    )
    return has_pass and has_geom

def has_real_pass(root_id):
    return any(
        x.get("feasible") is True and str(x.get("reason"))==PASS
        for x in records.get(root_id,{}).get("labels",[])
    )

def position_diverse(actions,limit):
    by_pos=defaultdict(list)
    for action in actions:
        by_pos[action[0]].append(action)
    chosen=[]
    used=set()

    for pos in sorted(by_pos):
        action=sorted(
            by_pos[pos],
            key=lambda x:(x[1],x[0]),
        )[0]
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

geometry_roots=[
    root_id for root_id in FRESH8
    if has_geometry_contrast(root_id)
]

noncontrast=[
    root_id for root_id in FRESH8
    if root_id not in geometry_roots
]

# Roots with an existing real PASS are acquisition-efficient for building
# independent geometry contrasts, but this ordering never changes model masks
# or labels.
priority_roots=sorted(
    noncontrast,
    key=lambda root_id:(
        0 if has_real_pass(root_id) else 1,
        FRESH8.index(root_id),
    ),
)

plan=[]
root_plan={}
total_positive_broader=0
total_unlabeled_positive_broader=0

for root_id in priority_roots:
    proposal,packing=root_masks[root_id]
    opportunity=opportunity_by_root[root_id]
    labeled={
        (int(x["position"]),int(x["amino_acid_index"]))
        for x in records.get(root_id,{}).get("labels",[])
    }

    domain=proposal & (~packing) & (opportunity>0.0)

    all_actions=[
        (p,a)
        for p in range(domain.shape[0])
        for a in range(20)
        if bool(domain[p,a])
    ]
    unlabeled=[
        action for action in all_actions
        if action not in labeled
    ]

    total_positive_broader+=len(all_actions)
    total_unlabeled_positive_broader+=len(unlabeled)

    remaining=max(0,MAX_TOTAL-len(plan))
    chosen=position_diverse(
        unlabeled,
        min(MAX_PER_ROOT,remaining),
    )

    rows=[]
    for p,a in chosen:
        item={
            "root_id":root_id,
            "position":p,
            "amino_acid_index":a,
            "amino_acid":AA20[a],
            "opportunity_value":float(opportunity[p,a]),
            "root_already_has_real_pass":has_real_pass(root_id),
            "selection_source":
                "EXACT_PROVIDER_DOCUMENT_INTERACTION_OPPORTUNITY_POSITIVE_BROADER_DOMAIN",
        }
        rows.append(item)
        plan.append(item)

    root_plan[root_id]={
        "root_already_has_real_pass":has_real_pass(root_id),
        "geometry_contrast_before_acquisition":
            has_geometry_contrast(root_id),
        "positive_broader_action_count":len(all_actions),
        "unlabeled_positive_broader_action_count":len(unlabeled),
        "planned_action_count":len(rows),
        "planned_actions":rows,
    }

    if len(plan)>=MAX_TOTAL:
        break

capture_ready=(
    validation_failure_count==0
    and len(plan)>0
    and total_unlabeled_positive_broader>0
)

if capture_ready:
    classification=(
        "EXACT_PROVIDER_DOCUMENT_INTERACTION_OPPORTUNITY_CAPTURED_AND_VALIDATED_"
        "BOUNDED_ACQUISITION_PLAN_READY"
    )
    next_stage=(
        "120F30E_R9F_C3_R2I_BOUNDED_EXACT_OPPORTUNITY_POSITIVE_REAL_PROVIDER_ACQUISITION"
    )
else:
    classification=(
        "EXACT_PROVIDER_DOCUMENT_INTERACTION_OPPORTUNITY_VALIDATED_"
        "BUT_NO_UNLABELED_POSITIVE_BROADER_ACTIONS_REMAIN"
    )
    next_stage=(
        "120F30E_R9F_C3_R2I_BUILD_NEW_INDEPENDENT_FRESH_ROOT_AUTHORITY"
    )

report={
    "stage":"120F30E_R9F_C3_R2H",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU_IN_MEMORY_DOCUMENT_CAPTURE",
    "classification":classification,
    "provider_id":str(provider.provider_id),
    "provider_evaluate_called":False,
    "provider_documents_helper_called":True,
    "opportunity_authority":
        'BBDepOnDemandPackingProvider._documents(request)[1]["interaction_opportunity"]',
    "opportunity_gate":
        "float(opportunity[position][aa_index]) <= 0.0 => REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
    "document_capture":document_capture,
    "validation_label_count":len(validation_rows),
    "validation_reason_counts":
        dict(sorted(validation_reason_counts.items())),
    "validation_failure_count":validation_failure_count,
    "validation_rows":validation_rows,
    "geometry_contrast_root_count":len(geometry_roots),
    "geometry_contrast_roots":geometry_roots,
    "priority_noncontrast_roots":priority_roots,
    "acquisition_only_prefilter_ready":capture_ready,
    "prefilter_contract":{
        "scope":"FEASIBILITY_SUPERVISION_ACQUISITION_ONLY",
        "predicate":
            "proposal_action_mask AND NOT packing_action_mask AND interaction_opportunity > 0.0 AND not already labeled",
        "proposal_action_mask_role":"ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask_role":"EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "provider_truth_required_after_prefilter":True,
        "unevaluated_actions_are_negative":False,
        "policy_value_inference_used":False,
    },
    "total_positive_broader_action_count":
        total_positive_broader,
    "total_unlabeled_positive_broader_action_count":
        total_unlabeled_positive_broader,
    "bounded_plan_max_actions_per_root":MAX_PER_ROOT,
    "bounded_plan_max_total_actions":MAX_TOTAL,
    "bounded_plan_action_count":len(plan),
    "bounded_plan":plan,
    "root_plan_summary":root_plan,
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
    )+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2H EXACT DYNAMIC OPPORTUNITY IN-MEMORY CAPTURE",
    "="*118,
    "CLASSIFICATION="+classification,
    f"OPPORTUNITY_AUTHORITY={report['opportunity_authority']}",
    f"VALIDATION_LABEL_COUNT={len(validation_rows)}",
    f"VALIDATION_FAILURE_COUNT={validation_failure_count}",
    f"GEOMETRY_CONTRAST_ROOT_COUNT={len(geometry_roots)}",
    f"BOUNDED_PLAN_ACTION_COUNT={len(plan)}",
    "",
    "DOCUMENT CAPTURE",
    "-"*118,
    json.dumps(
        document_capture,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ),
    "",
    "VALIDATION",
    "-"*118,
    json.dumps(
        validation_rows,
        ensure_ascii=False,
        sort_keys=True,
        indent=2,
    ),
    "",
    "BOUNDED PLAN",
    "-"*118,
    json.dumps(
        plan,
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
print("PROVIDER_ID="+str(provider.provider_id))
print("PROVIDER_DOCUMENTS_HELPER_CALLED=true")
print("PROVIDER_EVALUATE_CALLED=false")
print("OPPORTUNITY_AUTHORITY="+report["opportunity_authority"])
print("VALIDATION_LABEL_COUNT="+str(len(validation_rows)))
print("VALIDATION_REASON_COUNTS="+json.dumps(dict(sorted(validation_reason_counts.items())),sort_keys=True))
print("VALIDATION_FAILURE_COUNT="+str(validation_failure_count))
print("GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(geometry_roots)))
print("GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_roots))
print("PRIORITY_NONCONTRAST_ROOTS="+json.dumps(priority_roots))
print("ACQUISITION_ONLY_PREFILTER_READY="+str(capture_ready).lower())
print("TOTAL_POSITIVE_BROADER_ACTION_COUNT="+str(total_positive_broader))
print("TOTAL_UNLABELED_POSITIVE_BROADER_ACTION_COUNT="+str(total_unlabeled_positive_broader))
print("BOUNDED_PLAN_ACTION_COUNT="+str(len(plan)))
print("BOUNDED_PLAN_MAX_ACTIONS_PER_ROOT="+str(MAX_PER_ROOT))
print("BOUNDED_PLAN_MAX_TOTAL_ACTIONS="+str(MAX_TOTAL))
print("PREFILTER_SCOPE=FEASIBILITY_SUPERVISION_ACQUISITION_ONLY")
print("PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED")
print("PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED")
print("PROVIDER_TRUTH_REQUIRED_AFTER_PREFILTER=true")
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
print("OPTIMIZER_STEP_CALLED=false")
print("POLICY_VALUE_INFERENCE_USED=false")
print("MCTS_USED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2H_EXACT_DYNAMIC_OPPORTUNITY_CAPTURE_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2H_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "PROVIDER_ID=$(getf provider_id)"
echo "OPPORTUNITY_AUTHORITY=$(getf opportunity_authority)"
echo "VALIDATION_LABEL_COUNT=$(getf validation_label_count)"
echo "VALIDATION_REASON_COUNTS=$(getf validation_reason_counts)"
echo "VALIDATION_FAILURE_COUNT=$(getf validation_failure_count)"
echo "GEOMETRY_CONTRAST_ROOT_COUNT=$(getf geometry_contrast_root_count)"
echo "GEOMETRY_CONTRAST_ROOTS=$(getf geometry_contrast_roots)"
echo "PRIORITY_NONCONTRAST_ROOTS=$(getf priority_noncontrast_roots)"
echo "ACQUISITION_ONLY_PREFILTER_READY=$(getf acquisition_only_prefilter_ready)"
echo "TOTAL_POSITIVE_BROADER_ACTION_COUNT=$(getf total_positive_broader_action_count)"
echo "TOTAL_UNLABELED_POSITIVE_BROADER_ACTION_COUNT=$(getf total_unlabeled_positive_broader_action_count)"
echo "BOUNDED_PLAN_ACTION_COUNT=$(getf bounded_plan_action_count)"
echo "BOUNDED_PLAN=$(getf bounded_plan)"
echo 'PROVIDER_DOCUMENTS_HELPER_CALLED=true'
echo 'PROVIDER_EVALUATE_CALLED=false'
echo 'PREFILTER_SCOPE=FEASIBILITY_SUPERVISION_ACQUISITION_ONLY'
echo 'PROPOSAL_ACTION_MASK_ROLE=ACTION_DOMAIN_UNCHANGED'
echo 'PACKING_ACTION_MASK_ROLE=EVIDENCE_SUPPORT_ONLY_UNCHANGED'
echo 'PROVIDER_TRUTH_REQUIRED_AFTER_PREFILTER=true'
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
echo 'OPTIMIZER_STEP_CALLED=false'
echo 'POLICY_VALUE_INFERENCE_USED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
