#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R2
#
# Expand the real-provider feasibility corpus using ONLY bounded STATIC-SUPPORT
# actions on the remaining fresh roots.
#
# Motivation from C3_R1:
#   - the current 3-root supervision admits a Pareto-safe common first-order
#     direction at bootstrap;
#   - the previous 2-train/1-valid weighting was not Pareto-safe;
#   - before any weighted warmup, we need additional independent roots so the
#     existing roots can be used for training without destroying held-out audit.
#
# Target:
#   obtain >=4 independent fresh roots that each contain BOTH:
#     positive: PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING
#     negative: REJECT_PROPOSED_ROTAMER_GEOMETRY
#
# Existing corpus already contains two such geometry-contrast roots:
#   1c746f... and 23087c...
#
# Acquisition:
#   - only the remaining fresh-8 roots are considered;
#   - only packing_action_mask ∩ proposal_action_mask actions are evaluated;
#   - at most 8 static-support actions per root;
#   - no legal-nonsupport fallback;
#   - unevaluated actions remain UNKNOWN;
#   - stop as soon as total geometry-contrast root count >=4.
#
# Side effects allowed:
#   cache/on_demand_packing_decisions/**
#   cache/on_demand_packing_evidence/**
#   cache/packing_feasibility_supervision_datasets/**
#
# No src/checkpoint/replay/ledger/wave/registry mutation.
# No GPU/policy inference/MCTS/terminal/native backup/training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

INPUT_DATASET="$PROJECT/cache/packing_feasibility_supervision_datasets/94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520.json"
C3R1_REPORT="$LOG_ROOT/120F30E_R9F_C3_R1_three_root_pareto_gradient_feasibility.json"
RUNTIME="$LOG_ROOT/120F30E_R1_runtime_assets.json"

PACKING_ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
PACKING_FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
FEAS_MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
MASK_AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
PERSISTENT_CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
GEN3="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
OLD_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"

EXPECTED_INPUT_DATASET_SHA="94e16720cc3086f4daf0003afd0d779e415302bf75f2881e47efaa86752d2520"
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

CACHE_ROOT="$PROJECT/cache/packing_feasibility_supervision_datasets"
REPORT="$LOG_ROOT/120F30E_R9F_C3_R2_independent_geometry_contrast_real_provider_corpus.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R2_independent_geometry_contrast_real_provider_corpus.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R2_independent_geometry_contrast_real_provider_corpus.log"

mkdir -p "$LOG_ROOT" "$CACHE_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R2_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"
[ -f "$C3R1_REPORT" ] || fail 120 "C3_R1_REPORT_MISSING"
C3R1_SHA="$(sha256sum "$C3R1_REPORT" | awk '{print $1}')"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$INPUT_DATASET" "$C3R1_REPORT" "$C3R1_SHA" "$RUNTIME" \
"$PACKING_ROOTS" "$PACKING_FEATURES" \
"$MODEL" "$FEAS_MODULE" "$MASK_AUTHORITY" "$TRAINER" "$PERSISTENT_CACHE" \
"$GEN3" "$REGISTRY" "$OLD_LEDGER" "$WAVE2" \
"$EXPECTED_INPUT_DATASET_SHA" "$EXPECTED_PACKING_ROOTS_SHA" \
"$EXPECTED_PACKING_FEATURES_SHA" "$EXPECTED_MODEL_SHA" "$EXPECTED_FEAS_SHA" \
"$EXPECTED_MASK_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_PCACHE_SHA" \
"$EXPECTED_GEN3_SHA" "$EXPECTED_REGISTRY_SHA" "$EXPECTED_OLD_LEDGER_SHA" \
"$EXPECTED_WAVE2_SHA" "$EXPECTED_PROVIDER_ID" \
"$CACHE_ROOT" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import copy
import hashlib
import importlib.util
import json
import sys
from pathlib import Path
from typing import Any

import numpy as np
import torch

project=Path(sys.argv[1]).resolve()
input_dataset_path=Path(sys.argv[2]).resolve()
c3r1_path=Path(sys.argv[3]).resolve()
expected_c3r1=sys.argv[4]
runtime_path=Path(sys.argv[5]).resolve()
packing_roots_path=Path(sys.argv[6]).resolve()
packing_features_path=Path(sys.argv[7]).resolve()
model_path=Path(sys.argv[8]).resolve()
feas_path=Path(sys.argv[9]).resolve()
mask_path=Path(sys.argv[10]).resolve()
trainer_path=Path(sys.argv[11]).resolve()
pcache_path=Path(sys.argv[12]).resolve()
gen3_path=Path(sys.argv[13]).resolve()
registry_path=Path(sys.argv[14]).resolve()
old_ledger_path=Path(sys.argv[15]).resolve()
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

cache_root=Path(sys.argv[30]).resolve()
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

TARGET_GEOMETRY_CONTRAST_ROOT_COUNT=4
MAX_STATIC_SUPPORT_ACTIONS_PER_ROOT=8
POSITIVE_REASON="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING"
GEOMETRY_REJECT_REASON="REJECT_PROPOSED_ROTAMER_GEOMETRY"

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

def canonical(obj:Any)->bytes:
    return (
        json.dumps(obj,ensure_ascii=False,sort_keys=True,separators=(",",":"))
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
    ("C3_R1_REPORT",c3r1_path,expected_c3r1),
    ("PACKING_ROOTS",packing_roots_path,expected_roots),
    ("PACKING_FEATURES",packing_features_path,expected_features),
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("PERSISTENT_CACHE_SOURCE",pcache_path,expected_pcache),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("OLD_LEDGER",old_ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

if not runtime_path.is_file():
    raise SystemExit("RUNTIME_ASSETS_MISSING")

c3r1=json.loads(c3r1_path.read_text(encoding="utf-8"))
if c3r1.get("status")!="PASS":
    raise SystemExit("C3_R1_NOT_PASS")
if c3r1.get("classification") != (
    "THREE_ROOT_SUPERVISION_ADMITS_COMMON_BCE_DESCENT_AND_MARGIN_INCREASE_DIRECTION_"
    "CURRENT_SPLIT_WEIGHTING_NOT_PARETO_SAFE"
):
    raise SystemExit("C3_R1_CLASSIFICATION_DIFFERS")
if c3r1.get("production_trainer_integration_allowed") is not False:
    raise SystemExit("C3_R1_INTEGRATION_AUTHORITY_DIFFERS")

resolved_dataset,input_dataset=load_packing_feasibility_supervision_dataset(
    input_dataset_path
)
if resolved_dataset!=input_dataset_path:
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

samples=load_real_packing_policy_value_samples(
    context_artifact=Path(runtime["context_artifact"]).resolve(),
    verified_context_artifact=Path(runtime["verified_context_artifact"]).resolve(),
    packing_seed_root_artifact=packing_roots_path,
    packing_feature_artifact=packing_features_path,
    field_artifact=Path(runtime["field_artifact"]).resolve(),
    scaffold_root=Path(runtime["scaffold_root"]).resolve(),
)
sample_by_root={str(x.base.root_id):x for x in samples}

spec=importlib.util.spec_from_file_location("r9f_c3_r2_trainer",trainer_path)
trainer=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(trainer)
if not hasattr(trainer,"_record_sample"):
    raise SystemExit("TRAINER_RECORD_SAMPLE_HELPER_MISSING")

metadata={}
for root_id in FRESH8:
    raw=sample_by_root.get(root_id)
    if raw is None:
        raise SystemExit(f"FRESH_ROOT_SAMPLE_MISSING:{root_id}")
    packing_fp=str(raw.packing_feature_fingerprint)
    adapted=trainer._record_sample(
        {
            "root_id":root_id,
            "packing_feature_fingerprint":packing_fp,
            "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        },
        sample_by_root,
    )
    view_fp=str(getattr(adapted,"policy_action_view_fingerprint",""))
    if not is_sha(view_fp):
        raise SystemExit(f"ACTION_VIEW_FINGERPRINT_INVALID:{root_id}")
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
    if proposal.shape!=packing.shape or proposal.ndim!=2 or proposal.shape[1]!=20:
        raise SystemExit(f"ACTION_MASK_SHAPE_INVALID:{root_id}")
    record=root_record(root_id)
    metadata[root_id]={
        "root_id":root_id,
        "context_id":str(record["context_id"]),
        "sequence":str(record["sequence"]),
        "scaffold_id":str(record["scaffold_id"]),
        "pose_id":str(record["pose_id"]),
        "packing_feature_fingerprint":packing_fp,
        "policy_action_view_fingerprint":view_fp,
        "static_support_mask":packing & proposal,
    }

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
        + str(provider.provider_id)+":expected="+expected_provider_id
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

before=snapshot_cache()
stats_before=provider.statistics()

records_by_root={
    str(record["root_id"]):copy.deepcopy(record)
    for record in input_dataset["records"]
}

def geometry_contrast(record):
    labels=record.get("labels",[])
    has_pos=any(
        x.get("feasible") is True and x.get("reason")==POSITIVE_REASON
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
        root for root in FRESH8
        if root in records_by_root and geometry_contrast(records_by_root[root])
    ]

def refresh_record_fp(record):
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

def ensure_record(root_id):
    if root_id in records_by_root:
        return records_by_root[root_id]
    meta=metadata[root_id]
    rec={
        "root_id":root_id,
        "context_id":meta["context_id"],
        "packing_feature_fingerprint":meta["packing_feature_fingerprint"],
        "policy_action_view_fingerprint":meta["policy_action_view_fingerprint"],
        "labels":[],
    }
    refresh_record_fp(rec)
    records_by_root[root_id]=rec
    return rec

def support_actions(mask):
    out=[]
    for pos in range(mask.shape[0]):
        for aa_idx in range(20):
            if bool(mask[pos,aa_idx]):
                out.append((pos,aa_idx))
    return out

acquisition=[]
initial_geometry_roots=geometry_roots()

for root_id in FRESH8:
    if len(geometry_roots())>=TARGET_GEOMETRY_CONTRAST_ROOT_COUNT:
        break
    if root_id in initial_geometry_roots:
        continue

    meta=metadata[root_id]
    actions=support_actions(meta["static_support_mask"])
    if not actions:
        acquisition.append({
            "root_id":root_id,
            "skipped":True,
            "reason":"NO_STATIC_SUPPORT_ACTIONS",
        })
        continue

    record=ensure_record(root_id)
    existing={
        (int(x["position"]),int(x["amino_acid_index"]))
        for x in record.get("labels",[])
    }

    geometry=resolver.resolve(meta["context_id"])
    geometry_fp=str(getattr(geometry,"geometry_fingerprint",""))
    if not is_sha(geometry_fp):
        raise SystemExit(f"GEOMETRY_FINGERPRINT_INVALID:{root_id}")

    for pos,aa_idx in actions[:MAX_STATIC_SUPPORT_ACTIONS_PER_ROOT]:
        if geometry_contrast(record):
            break
        if (pos,aa_idx) in existing:
            continue

        aa=AA20[aa_idx]
        request=OnDemandPackingRequest.create(
            context_id=meta["context_id"],
            scaffold_id=meta["scaffold_id"],
            pose_id=meta["pose_id"],
            current_sequence=meta["sequence"],
            position=int(pos),
            target_amino_acid=aa,
            remaining_budget=12,
            mutation_history=(),
        )
        decision=provider.evaluate(request,geometry)
        if str(decision.provider_id)!=expected_provider_id:
            raise SystemExit(f"DECISION_PROVIDER_ID_DIFFERS:{root_id}:{pos}:{aa}")

        row={
            "root_id":root_id,
            "position":pos,
            "amino_acid_index":aa_idx,
            "amino_acid":aa,
            "feasible":bool(decision.feasible),
            "reason":str(decision.reason),
            "request_fingerprint":str(request.request_fingerprint),
            "decision_fingerprint":str(decision.decision_fingerprint),
            "provider_id":str(decision.provider_id),
            "evaluated_candidate_count":int(decision.evaluated_candidate_count),
            "packing_fingerprints":list(decision.packing_fingerprints),
            "geometry_fingerprint":geometry_fp,
            "selection_source":"STATIC_PACKING_SUPPORT_GEOMETRY_CONTRAST_ACQUISITION",
        }
        if row["feasible"] and not row["packing_fingerprints"]:
            raise SystemExit(f"FEASIBLE_WITHOUT_PACKING_FP:{root_id}:{pos}:{aa}")
        if (not row["feasible"]) and row["packing_fingerprints"]:
            raise SystemExit(f"REJECTED_WITH_PACKING_FP:{root_id}:{pos}:{aa}")

        record["labels"].append({
            "position":pos,
            "amino_acid_index":aa_idx,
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
                "120F30E_R9F_C3_R2_REAL_PROVIDER_STATIC_SUPPORT_ACTION",
            "selection_source":row["selection_source"],
            "geometry_fingerprint":geometry_fp,
        })
        refresh_record_fp(record)
        existing.add((pos,aa_idx))
        acquisition.append(row)

after=snapshot_cache()
stats_after=provider.statistics()
new_decisions=sorted(after["decisions"]-before["decisions"])
new_evidence=sorted(after["evidence"]-before["evidence"])

# Keep only non-empty records in fresh8 order.
records=[
    records_by_root[root]
    for root in FRESH8
    if root in records_by_root and records_by_root[root].get("labels")
]
label_count=sum(len(r["labels"]) for r in records)
positive_count=sum(
    1 for r in records for x in r["labels"] if x.get("feasible") is True
)
negative_count=sum(
    1 for r in records for x in r["labels"] if x.get("feasible") is False
)
geometry_contrast_roots=[
    r["root_id"] for r in records if geometry_contrast(r)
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
        "source_stage":"120F30E_R9F_C3_R2",
        "parent_dataset_sha256":expected_input,
        "policy_action_mask_semantics":ON_DEMAND_RUNTIME_PACKING,
        "provider_id":expected_provider_id,
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
        "target_geometry_contrast_root_count":
            TARGET_GEOMETRY_CONTRAST_ROOT_COUNT,
        "maximum_static_support_actions_per_root":
            MAX_STATIC_SUPPORT_ACTIONS_PER_ROOT,
        "positive_geometry_contrast_reason":POSITIVE_REASON,
        "negative_geometry_contrast_reason":GEOMETRY_REJECT_REASON,
        "legal_nonsupport_fallback_used":False,
        "unevaluated_actions_are_negative":False,
    },
    "source_artifacts":{
        "parent_dataset_sha256":expected_input,
        "c3_r1_report_sha256":expected_c3r1,
        "packing_root_artifact_sha256":expected_roots,
        "packing_feature_artifact_sha256":expected_features,
        "runtime_assets_report_sha256":sha(runtime_path),
    },
}
validate_packing_feasibility_supervision_dataset(dataset)

payload=canonical(dataset)
dataset_sha=hashlib.sha256(payload).hexdigest()
dataset_path=cache_root/f"{dataset_sha}.json"
if dataset_path.exists():
    if dataset_path.read_bytes()!=payload:
        raise SystemExit("DATASET_CONTENT_ADDRESS_COLLISION")
else:
    dataset_path.write_bytes(payload)
if sha(dataset_path)!=dataset_sha:
    raise SystemExit("DATASET_ROUNDTRIP_SHA_DIFFERS")

target_reached=(
    len(geometry_contrast_roots)>=TARGET_GEOMETRY_CONTRAST_ROOT_COUNT
)

classification=(
    "INDEPENDENT_GEOMETRY_CONTRAST_REAL_PROVIDER_CORPUS_READY"
    if target_reached
    else
    "BOUNDED_STATIC_SUPPORT_ACQUISITION_COMPLETED_BUT_GEOMETRY_CONTRAST_TARGET_NOT_REACHED"
)
next_stage=(
    "120F30E_R9F_C3_R3_REAUDIT_PARETO_SPLIT_WITH_INDEPENDENT_GEOMETRY_CONTRAST_ROOTS"
    if target_reached
    else
    "120F30E_R9F_C3_R2A_AUDIT_REMAINING_ROOT_ACTION_ACQUISITION_OPTIONS"
)

# Frozen authority after provider/cache writes.
for label,path,expected in (
    ("MODEL",model_path,expected_model),
    ("FEAS_MODULE",feas_path,expected_feas),
    ("MASK_AUTHORITY",mask_path,expected_mask),
    ("TRAINER",trainer_path,expected_trainer),
    ("PERSISTENT_CACHE_SOURCE",pcache_path,expected_pcache),
    ("GEN3",gen3_path,expected_gen3),
    ("REGISTRY",registry_path,expected_registry),
    ("OLD_LEDGER",old_ledger_path,expected_ledger),
    ("WAVE2",wave2_path,expected_wave2),
):
    if sha(path)!=expected:
        raise SystemExit(f"{label}_CHANGED_DURING_C3_R2")

report={
    "stage":"120F30E_R9F_C3_R2",
    "status":"PASS",
    "classification":classification,
    "target_reached":target_reached,
    "input_dataset_sha256":expected_input,
    "output_dataset_sha256":dataset_sha,
    "output_dataset_path":str(dataset_path),
    "record_count":len(records),
    "label_count":label_count,
    "positive_label_count":positive_count,
    "negative_label_count":negative_count,
    "initial_geometry_contrast_roots":initial_geometry_roots,
    "geometry_contrast_root_count":len(geometry_contrast_roots),
    "geometry_contrast_roots":geometry_contrast_roots,
    "target_geometry_contrast_root_count":
        TARGET_GEOMETRY_CONTRAST_ROOT_COUNT,
    "acquisition_evaluated_action_count":
        sum(1 for x in acquisition if not x.get("skipped")),
    "acquisition_rows":acquisition,
    "new_persistent_decision_file_count":len(new_decisions),
    "new_persistent_decision_files":new_decisions,
    "new_provider_evidence_file_count":len(new_evidence),
    "new_provider_evidence_files":new_evidence,
    "provider_statistics_before":stats_before,
    "provider_statistics_after":stats_after,
    "provider_id":str(provider.provider_id),
    "provider_config":{
        "maximum_candidates_per_amino_acid":8,
        "cumulative_probability":0.95,
    },
    "only_static_support_actions_evaluated":True,
    "legal_nonsupport_fallback_used":False,
    "unevaluated_actions_treated_as_negative":False,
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
    "training_started":False,
    "next_stage":next_stage,
}
report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R2 INDEPENDENT GEOMETRY-CONTRAST REAL PROVIDER CORPUS",
    "="*118,
    "CLASSIFICATION="+classification,
    f"TARGET_REACHED={target_reached}",
    f"OUTPUT_DATASET_SHA256={dataset_sha}",
    f"GEOMETRY_CONTRAST_ROOT_COUNT={len(geometry_contrast_roots)}",
    "GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_contrast_roots),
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
]
details_path.write_text("\n".join(details)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("TARGET_REACHED="+str(target_reached).lower())
print("OUTPUT_DATASET_SHA256="+dataset_sha)
print("OUTPUT_DATASET_PATH="+str(dataset_path))
print("RECORD_COUNT="+str(len(records)))
print("LABEL_COUNT="+str(label_count))
print("POSITIVE_LABEL_COUNT="+str(positive_count))
print("NEGATIVE_LABEL_COUNT="+str(negative_count))
print("INITIAL_GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(initial_geometry_roots)))
print("GEOMETRY_CONTRAST_ROOT_COUNT="+str(len(geometry_contrast_roots)))
print("GEOMETRY_CONTRAST_ROOTS="+json.dumps(geometry_contrast_roots))
print("ACQUISITION_EVALUATED_ACTION_COUNT="+str(sum(1 for x in acquisition if not x.get("skipped"))))
print("NEW_PERSISTENT_DECISION_FILE_COUNT="+str(len(new_decisions)))
print("NEW_PROVIDER_EVIDENCE_FILE_COUNT="+str(len(new_evidence)))
print("ONLY_STATIC_SUPPORT_ACTIONS_EVALUATED=true")
print("LEGAL_NONSUPPORT_FALLBACK_USED=false")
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
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R2_GEOMETRY_CONTRAST_CORPUS_ACQUISITION_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R2_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "TARGET_REACHED=$(getf target_reached)"
echo "OUTPUT_DATASET_SHA256=$(getf output_dataset_sha256)"
echo "OUTPUT_DATASET_PATH=$(getf output_dataset_path)"
echo "RECORD_COUNT=$(getf record_count)"
echo "LABEL_COUNT=$(getf label_count)"
echo "POSITIVE_LABEL_COUNT=$(getf positive_label_count)"
echo "NEGATIVE_LABEL_COUNT=$(getf negative_label_count)"
echo "INITIAL_GEOMETRY_CONTRAST_ROOTS=$(getf initial_geometry_contrast_roots)"
echo "GEOMETRY_CONTRAST_ROOT_COUNT=$(getf geometry_contrast_root_count)"
echo "GEOMETRY_CONTRAST_ROOTS=$(getf geometry_contrast_roots)"
echo "ACQUISITION_EVALUATED_ACTION_COUNT=$(getf acquisition_evaluated_action_count)"
echo "NEW_PERSISTENT_DECISION_FILE_COUNT=$(getf new_persistent_decision_file_count)"
echo "NEW_PROVIDER_EVIDENCE_FILE_COUNT=$(getf new_provider_evidence_file_count)"
echo 'ONLY_STATIC_SUPPORT_ACTIONS_EVALUATED=true'
echo 'LEGAL_NONSUPPORT_FALLBACK_USED=false'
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
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
