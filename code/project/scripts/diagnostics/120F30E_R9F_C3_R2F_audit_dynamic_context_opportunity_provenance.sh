#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2F
#
# READ-ONLY CPU audit after R2E proved that the exact Lx20 `opportunity`
# authority is not exposed on the current raw/adapted policy-value samples.
#
# Goal:
#   Trace the exact runtime provenance of the provider's
#
#       opportunity[request.position][aa_index]
#
#   without modifying proposal_action_mask, packing_action_mask, provider,
#   model, trainer, caches, or checkpoints.
#
# This stage:
#   1) extracts the exact BBDepOnDemandPackingProvider.evaluate source slice
#      containing dynamic context / order / legal_mask / opportunity / labels;
#   2) scans the exact runtime context/verified-context/field artifacts for
#      context-bound numeric Lx20 matrices;
#   3) instantiates the RAW provider (no Persistent wrapper, no evaluate call)
#      and scans its in-memory constructor-loaded state for context-bound Lx20
#      matrices;
#   4) validates every discovered candidate against existing REAL provider
#      labels:
#         NO_TARGET -> value <= 0
#         PASS      -> value > 0
#         GEOMETRY  -> value > 0
#   5) if an exact authority is found, builds a bounded acquisition-only plan:
#
#         proposal_action_mask
#         AND NOT packing_action_mask
#         AND opportunity > 0
#         AND not already labeled
#
#      max 4 actions/root, max 24 total.
#
# No provider.evaluate(), no GPU, no optimizer.step(), no MCTS, no terminal
# evaluation, no training, and no persistent writes.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/ef24690035960773c8162790184491574bcb3a167567aaac5962a5d89cd9ce92.json"
R2E_REPORT="$LOG_ROOT/120F30E_R9F_C3_R2E_exact_target_opportunity_prefilter_plan.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
PROVIDER_SOURCE="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
RESOLVER_SOURCE="$PROJECT/src/foldbindrl/runtime/static_geometry_resolver.py"

GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
OLD_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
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
EXPECTED_OLD_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
EXPECTED_WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
EXPECTED_PROVIDER_ID="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R2F_dynamic_context_opportunity_provenance.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2F_dynamic_context_opportunity_provenance.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2F_dynamic_context_opportunity_provenance.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2F_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ -f "$R2E_REPORT" ] || fail 120 "C3_R2E_REPORT_MISSING"

R2E_SHA="$(sha256sum "$R2E_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$DATASET" "$R2E_REPORT" "$R2E_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" "$MODEL" "$PROVIDER_SOURCE" \
"$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" "$RESOLVER_SOURCE" \
"$GEN3" "$REGISTRY" "$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_GEN3_SHA" \
"$EXPECTED_REGISTRY_SHA" "$EXPECTED_OLD_LEDGER_SHA" "$EXPECTED_WAVE2_SHA" \
"$EXPECTED_PROVIDER_ID" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import importlib.util
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
dataset_path=Path(sys.argv[2]).resolve()
r2e_path=Path(sys.argv[3]).resolve()
expected_r2e_sha=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
provider_source_path=Path(sys.argv[9]).resolve()
feas_path=Path(sys.argv[10]).resolve()
mask_path=Path(sys.argv[11]).resolve()
trainer_path=Path(sys.argv[12]).resolve()
resolver_source_path=Path(sys.argv[13]).resolve()
gen3_path=Path(sys.argv[14]).resolve()
registry_path=Path(sys.argv[15]).resolve()
ledger_path=Path(sys.argv[16]).resolve()
wave2_path=Path(sys.argv[17]).resolve()

expected_dataset=sys.argv[18]
expected_roots=sys.argv[19]
expected_features=sys.argv[20]
expected_model=sys.argv[21]
expected_feas=sys.argv[22]
expected_mask=sys.argv[23]
expected_trainer=sys.argv[24]
expected_gen3=sys.argv[25]
expected_registry=sys.argv[26]
expected_ledger=sys.argv[27]
expected_wave2=sys.argv[28]
expected_provider_id=sys.argv[29]

report_path=Path(sys.argv[30]).resolve()
details_path=Path(sys.argv[31]).resolve()

from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.packing_feasibility_supervision import (
    load_packing_feasibility_supervision_dataset,
)
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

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
    ("R2E_REPORT",r2e_path,expected_r2e_sha),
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

for label,path in (
    ("PROVIDER_SOURCE",provider_source_path),
    ("RESOLVER_SOURCE",resolver_source_path),
    ("RUNTIME",runtime_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r2e=json.loads(r2e_path.read_text(encoding="utf-8"))
if r2e.get("status")!="PASS":
    raise SystemExit("C3_R2E_NOT_PASS")
if r2e.get("classification")!="NO_SHARED_NUMERIC_LX20_OPPORTUNITY_AUTHORITY_FOUND":
    raise SystemExit("C3_R2E_CLASSIFICATION_DIFFERS")
if r2e.get("acquisition_only_prefilter_ready") is not False:
    raise SystemExit("C3_R2E_PREFILTER_AUTHORITY_DIFFERS")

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

# ---------------------------------------------------------------------------
# A. Exact provider source provenance around the opportunity assignment/gate.
# ---------------------------------------------------------------------------
provider_text=provider_source_path.read_text(encoding="utf-8")
provider_lines=provider_text.splitlines()
tree=ast.parse(provider_text)

evaluate_node=None
for node in ast.walk(tree):
    if (
        isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef))
        and node.name=="evaluate"
    ):
        # choose the evaluate containing our rejection literal
        source_segment=ast.get_source_segment(provider_text,node) or ""
        if NO_TARGET in source_segment:
            evaluate_node=node
            break
if evaluate_node is None:
    raise SystemExit("PROVIDER_EVALUATE_WITH_NO_TARGET_GATE_NOT_FOUND")

focus_lines=set()
for node in ast.walk(evaluate_node):
    if isinstance(node,(ast.Assign,ast.AnnAssign,ast.AugAssign)):
        text=ast.get_source_segment(provider_text,node) or ""
        if re.search(r"\b(opportunity|legal_mask|labels|order)\b",text):
            for line in range(node.lineno,getattr(node,"end_lineno",node.lineno)+1):
                focus_lines.add(line)
    if isinstance(node,ast.If):
        text=ast.get_source_segment(provider_text,node.test) or ""
        if "opportunity" in text:
            for line in range(node.lineno,min(getattr(node,"end_lineno",node.lineno),node.lineno+10)+1):
                focus_lines.add(line)

if not focus_lines:
    raise SystemExit("PROVIDER_OPPORTUNITY_PROVENANCE_LINES_NOT_FOUND")

source_start=max(evaluate_node.lineno,min(focus_lines)-12)
source_end=min(getattr(evaluate_node,"end_lineno",len(provider_lines)),max(focus_lines)+18)
evaluate_excerpt=[
    f"{i:05d}: {provider_lines[i-1]}"
    for i in range(source_start,source_end+1)
]

# ---------------------------------------------------------------------------
# B. Fresh-root metadata and proposal/packing domains.
# ---------------------------------------------------------------------------
packing_root_doc=json.loads(packing_roots_path.read_text(encoding="utf-8"))

def walk(obj,path="$",depth=0,max_depth=18):
    yield path,obj
    if depth>=max_depth:
        return
    if isinstance(obj,dict):
        for key,value in obj.items():
            yield from walk(value,f"{path}.{key}",depth+1,max_depth)
    elif isinstance(obj,list):
        for idx,value in enumerate(obj):
            yield from walk(value,f"{path}[{idx}]",depth+1,max_depth)

def root_record(root_id):
    hits=[]
    for _,value in walk(packing_root_doc,max_depth=12):
        if isinstance(value,dict) and str(value.get("root_id",""))==root_id:
            hits.append(value)
    if not hits:
        raise SystemExit(f"ROOT_RECORD_NOT_FOUND:{root_id}")
    def score(x):
        return sum(
            1 for key in ("sequence","context_id","scaffold_id","pose_id")
            if isinstance(x.get(key),str) and x.get(key)
        )
    hits.sort(key=score,reverse=True)
    if score(hits[0])<4:
        raise SystemExit(f"ROOT_RECORD_METADATA_INCOMPLETE:{root_id}")
    return hits[0]

root_meta={root_id:root_record(root_id) for root_id in FRESH8}
context_by_root={r:str(root_meta[r]["context_id"]) for r in FRESH8}
roots_by_context=defaultdict(list)
for root_id,context_id in context_by_root.items():
    roots_by_context[context_id].append(root_id)

samples=load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
)
sample_by_root={str(x.base.root_id):x for x in samples}

spec=importlib.util.spec_from_file_location("r9f_c3_r2f_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)

adapted={}
root_shapes={}
root_masks={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"ROOT_SAMPLE_MISSING:{root_id}")
    row=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":str(raw.packing_feature_fingerprint),
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )
    adapted[root_id]=row
    proposal=np.asarray(
        row.proposal_action_mask.detach().cpu().numpy()
        if torch.is_tensor(row.proposal_action_mask)
        else row.proposal_action_mask,
        dtype=bool,
    )
    packing=np.asarray(
        raw.packing_action_mask.detach().cpu().numpy()
        if torch.is_tensor(raw.packing_action_mask)
        else raw.packing_action_mask,
        dtype=bool,
    )
    if proposal.shape!=packing.shape or proposal.ndim!=2 or proposal.shape[1]!=20:
        raise SystemExit(f"ACTION_MASK_SHAPE_INVALID:{root_id}:{proposal.shape}:{packing.shape}")
    root_shapes[root_id]=proposal.shape
    root_masks[root_id]=(proposal,packing)

# ---------------------------------------------------------------------------
# C. Scan exact runtime JSON artifacts for context-bound Lx20 numeric arrays.
# ---------------------------------------------------------------------------
def load_json(path:Path):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None

artifact_docs={}
for key in ("context_artifact","verified_context_artifact","field_artifact"):
    path=Path(runtime[key]).resolve()
    doc=load_json(path)
    artifact_docs[key]=(path,doc)

candidates=defaultdict(dict)  # candidate_name -> root_id -> np array
candidate_meta={}

def numeric_lx20(value,shape):
    try:
        arr=np.asarray(value)
    except Exception:
        return None
    if arr.shape!=shape:
        return None
    if arr.dtype==np.bool_:
        return None
    if not np.issubdtype(arr.dtype,np.number):
        return None
    return arr.astype(np.float64)

def collect_from_context_dict(source_name,base_path,obj,context_id,root_ids):
    for path,value in walk(obj,base_path,max_depth=18):
        if not isinstance(value,dict):
            continue
        # Context match can be direct id fields or a mapping key embedded in path.
        direct_ids={
            str(value.get(k))
            for k in ("context_id","id","context")
            if value.get(k) is not None
        }
        context_match=(context_id in direct_ids) or (context_id in path)
        if not context_match:
            continue
        for subpath,subvalue in walk(value,path,max_depth=8):
            for root_id in root_ids:
                arr=numeric_lx20(subvalue,root_shapes[root_id])
                if arr is None:
                    continue
                name=f"{source_name}:{subpath}"
                candidates[name][root_id]=arr
                candidate_meta[name]={
                    "source":source_name,
                    "path":subpath,
                    "context_bound":True,
                }

for source_name,(path,doc) in artifact_docs.items():
    if doc is None:
        continue
    for context_id,root_ids in roots_by_context.items():
        collect_from_context_dict(
            source_name,
            f"${{{source_name}}}",
            doc,
            context_id,
            root_ids,
        )

# ---------------------------------------------------------------------------
# D. Instantiate RAW provider only and scan constructor-loaded in-memory state.
#    No Persistent wrapper; no evaluate().
# ---------------------------------------------------------------------------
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

provider_state=vars(provider)

def safe_walk_provider(obj,path="$provider",depth=0,seen=None):
    if seen is None:
        seen=set()
    if depth>10:
        return
    oid=id(obj)
    if oid in seen:
        return
    if isinstance(obj,(dict,list,tuple)) or hasattr(obj,"__dict__"):
        seen.add(oid)
    yield path,obj
    if isinstance(obj,dict):
        for key,value in obj.items():
            if isinstance(key,(str,int)):
                yield from safe_walk_provider(value,f"{path}.{key}",depth+1,seen)
    elif isinstance(obj,(list,tuple)):
        if len(obj)>5000:
            return
        for idx,value in enumerate(obj):
            yield from safe_walk_provider(value,f"{path}[{idx}]",depth+1,seen)
    elif hasattr(obj,"__dict__") and obj is not provider:
        for key,value in vars(obj).items():
            yield from safe_walk_provider(value,f"{path}.{key}",depth+1,seen)

for context_id,root_ids in roots_by_context.items():
    for path,value in safe_walk_provider(provider_state):
        context_match=context_id in path
        if isinstance(value,dict):
            for k in ("context_id","id","context"):
                if str(value.get(k,""))==context_id:
                    context_match=True
        if not context_match:
            continue
        for root_id in root_ids:
            arr=numeric_lx20(value,root_shapes[root_id])
            if arr is None:
                continue
            name=f"provider_state:{path}"
            candidates[name][root_id]=arr
            candidate_meta[name]={
                "source":"provider_state",
                "path":path,
                "context_bound":True,
            }

# Also catch provider maps directly keyed by context_id where the Lx20 sits one
# or several levels below the keyed value.
for path,value in safe_walk_provider(provider_state):
    if not isinstance(value,dict):
        continue
    for context_id,root_ids in roots_by_context.items():
        if context_id not in value:
            continue
        context_obj=value[context_id]
        for subpath,subvalue in safe_walk_provider(
            context_obj,
            f"{path}[{context_id}]",
        ):
            for root_id in root_ids:
                arr=numeric_lx20(subvalue,root_shapes[root_id])
                if arr is None:
                    continue
                name=f"provider_state:{subpath}"
                candidates[name][root_id]=arr
                candidate_meta[name]={
                    "source":"provider_state",
                    "path":subpath,
                    "context_bound":True,
                }

# Keep authorities that cover all roots sharing each needed context/root.
candidate_validation=[]
valid=[]

for name,arrays in sorted(candidates.items()):
    # We require coverage of all fresh roots so one acquisition rule is exact.
    if set(arrays)!=set(FRESH8):
        continue
    checks={
        "no_target_total":0,
        "no_target_correct":0,
        "pass_total":0,
        "pass_correct":0,
        "geometry_total":0,
        "geometry_correct":0,
    }
    mismatches=[]
    for root_id in FRESH8:
        arr=arrays[root_id]
        for label in records.get(root_id,{}).get("labels",[]):
            reason=str(label.get("reason"))
            if reason not in (NO_TARGET,PASS,GEOM):
                continue
            pos=int(label["position"])
            aa=int(label["amino_acid_index"])
            value=float(arr[pos,aa])
            if reason==NO_TARGET:
                checks["no_target_total"]+=1
                ok=value<=0.0
                checks["no_target_correct"]+=int(ok)
            elif reason==PASS:
                checks["pass_total"]+=1
                ok=value>0.0
                checks["pass_correct"]+=int(ok)
            else:
                checks["geometry_total"]+=1
                ok=value>0.0
                checks["geometry_correct"]+=int(ok)
            if not ok:
                mismatches.append({
                    "root_id":root_id,
                    "position":pos,
                    "amino_acid_index":aa,
                    "amino_acid":AA20[aa],
                    "reason":reason,
                    "value":value,
                })
    exact=(
        checks["no_target_total"]>0
        and checks["pass_total"]>0
        and checks["geometry_total"]>0
        and checks["no_target_correct"]==checks["no_target_total"]
        and checks["pass_correct"]==checks["pass_total"]
        and checks["geometry_correct"]==checks["geometry_total"]
    )
    row={
        "candidate":name,
        "meta":candidate_meta.get(name,{}),
        "checks":checks,
        "exact_provider_gate_semantics":exact,
        "mismatch_count":len(mismatches),
        "mismatches":mismatches[:20],
    }
    candidate_validation.append(row)
    if exact:
        valid.append(name)

def priority(name):
    low=name.lower()
    score=0
    if "opportun" in low:
        score+=100
    if "interaction" in low:
        score+=50
    if "field" in low:
        score+=20
    if "provider_state" in low:
        score+=10
    return (-score,name)

valid=sorted(valid,key=priority)
selected=valid[0] if valid else None

# ---------------------------------------------------------------------------
# E. If exact authority found, build bounded acquisition-only plan.
# ---------------------------------------------------------------------------
plan=[]
root_plan={}
total_positive_broader=0
total_unlabeled_positive_broader=0

def position_diverse(actions,limit):
    by_pos=defaultdict(list)
    for action in actions:
        by_pos[action[0]].append(action)
    chosen=[]
    used=set()
    for pos in sorted(by_pos):
        x=sorted(by_pos[pos],key=lambda a:(a[1],a[0]))[0]
        chosen.append(x)
        used.add(x)
        if len(chosen)>=limit:
            return chosen
    for x in sorted(actions,key=lambda a:(a[0],a[1])):
        if x in used:
            continue
        chosen.append(x)
        if len(chosen)>=limit:
            break
    return chosen

if selected is not None:
    arrays=candidates[selected]
    for root_id in FRESH8:
        proposal,packing=root_masks[root_id]
        opportunity=arrays[root_id]
        labeled={
            (int(x["position"]),int(x["amino_acid_index"]))
            for x in records.get(root_id,{}).get("labels",[])
        }
        broader_positive=proposal & (~packing) & (opportunity>0.0)
        all_actions=[
            (pos,aa)
            for pos in range(broader_positive.shape[0])
            for aa in range(20)
            if bool(broader_positive[pos,aa])
        ]
        unlabeled=[x for x in all_actions if x not in labeled]
        total_positive_broader+=len(all_actions)
        total_unlabeled_positive_broader+=len(unlabeled)
        chosen=position_diverse(unlabeled,MAX_PER_ROOT)
        remaining=max(0,MAX_TOTAL-len(plan))
        chosen=chosen[:remaining]
        root_rows=[]
        for pos,aa in chosen:
            item={
                "root_id":root_id,
                "position":pos,
                "amino_acid_index":aa,
                "amino_acid":AA20[aa],
                "opportunity_value":float(opportunity[pos,aa]),
                "selection_source":
                    "EXACT_DYNAMIC_CONTEXT_OPPORTUNITY_POSITIVE_ACQUISITION_ONLY",
            }
            root_rows.append(item)
            plan.append(item)
        root_plan[root_id]={
            "positive_broader_action_count":len(all_actions),
            "unlabeled_positive_broader_action_count":len(unlabeled),
            "planned_action_count":len(root_rows),
            "planned_actions":root_rows,
        }

prefilter_ready=selected is not None and len(plan)>0

if prefilter_ready:
    classification=(
        "EXACT_DYNAMIC_CONTEXT_OPPORTUNITY_PROVENANCE_RESOLVED_"
        "ACQUISITION_ONLY_PREFILTER_READY"
    )
    next_stage=(
        "120F30E_R9F_C3_R2G_BOUNDED_EXACT_OPPORTUNITY_POSITIVE_REAL_PROVIDER_ACQUISITION"
    )
elif candidates:
    classification=(
        "DYNAMIC_CONTEXT_LX20_CANDIDATES_FOUND_BUT_NONE_MATCH_EXACT_PROVIDER_GATE"
    )
    next_stage=(
        "120F30E_R9F_C3_R2G_AUDIT_PROVIDER_DYNAMIC_CONTEXT_TRANSFORMATION"
    )
else:
    classification=(
        "NO_CONTEXT_BOUND_LX20_MATRIX_FOUND_IN_RUNTIME_ARTIFACTS_OR_PROVIDER_STATE"
    )
    next_stage=(
        "120F30E_R9F_C3_R2G_AUDIT_PROVIDER_DYNAMIC_CONTEXT_BUILDER_CALL_CHAIN"
    )

report={
    "stage":"120F30E_R9F_C3_R2F",
    "status":"PASS",
    "audit_mode":"READ_ONLY_CPU",
    "classification":classification,
    "provider_source_sha256":sha(provider_source_path),
    "resolver_source_sha256":sha(resolver_source_path),
    "provider_evaluate_excerpt":evaluate_excerpt,
    "runtime_artifacts":{
        key:{
            "path":str(path),
            "sha256":sha(path) if path.is_file() else None,
            "json_loaded":doc is not None,
        }
        for key,(path,doc) in artifact_docs.items()
    },
    "fresh_root_context_ids":context_by_root,
    "provider_id":str(provider.provider_id),
    "provider_evaluate_called":False,
    "candidate_context_bound_lx20_count":len(candidate_validation),
    "candidate_validation":candidate_validation,
    "valid_exact_opportunity_authorities":valid,
    "selected_opportunity_authority":selected,
    "acquisition_only_prefilter_ready":prefilter_ready,
    "prefilter_contract":{
        "scope":"FEASIBILITY_SUPERVISION_ACQUISITION_ONLY",
        "predicate":
            "proposal_action_mask AND NOT packing_action_mask AND opportunity > 0.0 AND not already labeled",
        "proposal_action_mask_role":"ACTION_DOMAIN_UNCHANGED",
        "packing_action_mask_role":"EVIDENCE_SUPPORT_ONLY_UNCHANGED",
        "provider_truth_required_after_prefilter":True,
        "unevaluated_actions_are_negative":False,
    },
    "total_broader_positive_opportunity_action_count":
        total_positive_broader,
    "total_broader_positive_opportunity_unlabeled_action_count":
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
    "training_started":False,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2F DYNAMIC CONTEXT OPPORTUNITY PROVENANCE AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"SELECTED_OPPORTUNITY_AUTHORITY={selected}",
    f"ACQUISITION_ONLY_PREFILTER_READY={prefilter_ready}",
    f"CANDIDATE_CONTEXT_BOUND_LX20_COUNT={len(candidate_validation)}",
    f"BOUNDED_PLAN_ACTION_COUNT={len(plan)}",
    "",
    "EXACT PROVIDER EVALUATE EXCERPT",
    "-"*118,
    *evaluate_excerpt,
    "",
    "CANDIDATE VALIDATION",
    "-"*118,
    json.dumps(candidate_validation,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "BOUNDED PLAN",
    "-"*118,
    json.dumps(plan,ensure_ascii=False,sort_keys=True,indent=2),
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("PROVIDER_ID="+str(provider.provider_id))
print("PROVIDER_EVALUATE_CALLED=false")
print("CANDIDATE_CONTEXT_BOUND_LX20_COUNT="+str(len(candidate_validation)))
print("VALID_EXACT_OPPORTUNITY_AUTHORITIES="+json.dumps(valid))
print("SELECTED_OPPORTUNITY_AUTHORITY="+str(selected))
print("ACQUISITION_ONLY_PREFILTER_READY="+str(prefilter_ready).lower())
print("TOTAL_BROADER_POSITIVE_OPPORTUNITY_ACTION_COUNT="+str(total_positive_broader))
print("TOTAL_BROADER_POSITIVE_OPPORTUNITY_UNLABELED_ACTION_COUNT="+str(total_unlabeled_positive_broader))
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
print("REPORT="+str(report_path))
print("DETAILS="+str(details_path))
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2F_DYNAMIC_CONTEXT_OPPORTUNITY_PROVENANCE_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2F_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "PROVIDER_ID=$(getf provider_id)"
echo "CANDIDATE_CONTEXT_BOUND_LX20_COUNT=$(getf candidate_context_bound_lx20_count)"
echo "VALID_EXACT_OPPORTUNITY_AUTHORITIES=$(getf valid_exact_opportunity_authorities)"
echo "SELECTED_OPPORTUNITY_AUTHORITY=$(getf selected_opportunity_authority)"
echo "ACQUISITION_ONLY_PREFILTER_READY=$(getf acquisition_only_prefilter_ready)"
echo "TOTAL_BROADER_POSITIVE_OPPORTUNITY_ACTION_COUNT=$(getf total_broader_positive_opportunity_action_count)"
echo "TOTAL_BROADER_POSITIVE_OPPORTUNITY_UNLABELED_ACTION_COUNT=$(getf total_broader_positive_opportunity_unlabeled_action_count)"
echo "BOUNDED_PLAN_ACTION_COUNT=$(getf bounded_plan_action_count)"
echo "BOUNDED_PLAN=$(getf bounded_plan)"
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
