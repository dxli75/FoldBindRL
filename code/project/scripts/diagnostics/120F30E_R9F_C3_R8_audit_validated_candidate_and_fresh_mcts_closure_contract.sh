#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8
#
# READ-ONLY contract audit and closure plan after R7 independent validation.
#
# Important:
# R7 proves the candidate is safe enough to ENTER fresh MCTS behavioral
# closure. It does NOT prove the model problem is closed.
#
# In particular, historical root1:
#   2:Q = real provider PASS
#   6:R = real provider geometry reject
#
# improved from:
#   baseline margin  = -1.029129489324987e-4
# to:
#   candidate margin = -6.656534969806671e-5
#
# but the margin is STILL NEGATIVE. Therefore the next fresh MCTS closure
# must use a stricter behavioral gate than "margin improved":
#
#   - fresh tree only; never resume old Wave2;
#   - candidate checkpoint frozen throughout the run;
#   - live on-demand side-chain packing remains enabled;
#   - provider proposal cap=8, cumulative probability=0.95, branch cap=4;
#   - root1 exact control must be checked in actual proposal/packing behavior;
#   - multiple independent roots must show behavior consistent with real
#     feasible-vs-geometry evidence;
#   - no promotion / Stage17 / native backup in the closure canary itself.
#
# This stage scans the exact current source/runtime contracts and writes only
# /tmp/a_x audit artifacts. It does NOT modify production files or caches.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"

R7_REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
R6B_REPORT="$LOG_ROOT/120F30E_R9F_C3_R6B_repair_sgd_runner_numerical_change_validator.json"

ACTIVE_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE_GEN3="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_GEN3_SHA.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"

WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R8_validated_candidate_and_fresh_mcts_closure_contract.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8_validated_candidate_and_fresh_mcts_closure_contract.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8_validated_candidate_and_fresh_mcts_closure_contract.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R8_STATUS=FAIL"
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
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" "$R7_REPORT" "$R6B_REPORT" \
"$ACTIVE_GEN3" "$ACTIVE_GEN3_SHA" "$REGISTRY" "$EXPECTED_REGISTRY_SHA" \
"$LEDGER" "$LEDGER_SHA" "$WAVE2" "$WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from pathlib import Path

project=Path(sys.argv[1]).resolve()
candidate_path=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
r7_path=Path(sys.argv[4]).resolve()
r6b_path=Path(sys.argv[5]).resolve()
active_path=Path(sys.argv[6]).resolve()
active_sha=sys.argv[7]
registry_path=Path(sys.argv[8]).resolve()
registry_sha=sys.argv[9]
ledger_path=Path(sys.argv[10]).resolve()
ledger_sha=sys.argv[11]
wave2_path=Path(sys.argv[12]).resolve()
wave2_sha=sys.argv[13]
report_path=Path(sys.argv[14]).resolve()
details_path=Path(sys.argv[15]).resolve()

FRESH_ROOTS=[
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
]

CONTRAST_ROOTS=FRESH_ROOTS[:4]
ROOT1=FRESH_ROOTS[0]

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
verify("ACTIVE_GEN3",active_path,active_sha)
verify("REGISTRY",registry_path,registry_sha)
verify("LEDGER",ledger_path,ledger_sha)
verify("WAVE2",wave2_path,wave2_sha)

for label,path in (("R7_REPORT",r7_path),("R6B_REPORT",r6b_path)):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r7=json.loads(r7_path.read_text(encoding="utf-8"))
r6b=json.loads(r6b_path.read_text(encoding="utf-8"))

if r7.get("status")!="PASS":
    raise SystemExit("R7_NOT_PASS")
if r7.get("classification") != (
    "WEIGHTED_GEOMETRY_SGD_CANDIDATE_INDEPENDENTLY_VALIDATED_"
    "READY_FOR_FRESH_MCTS_BEHAVIORAL_CLOSURE"
):
    raise SystemExit("R7_CLASSIFICATION_DIFFERS")
if r7.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R7_CANDIDATE_SHA_DIFFERS")
if r7.get("parent_checkpoint_sha256")!=active_sha:
    raise SystemExit("R7_PARENT_SHA_DIFFERS")

authority=r7.get("model_closure_authority",{})
if authority.get("candidate_independent_audit_pass") is not True:
    raise SystemExit("R7_CANDIDATE_AUDIT_AUTHORITY_FALSE")
if authority.get("fresh_mcts_behavioral_closure_required") is not True:
    raise SystemExit("R7_FRESH_MCTS_REQUIREMENT_FALSE")
if authority.get("candidate_may_be_used_for_fresh_mcts_closure") is not True:
    raise SystemExit("R7_CANDIDATE_NOT_AUTHORIZED_FOR_FRESH_MCTS")
if authority.get("multi_round_native_backup_allowed_yet") is not False:
    raise SystemExit("R7_MULTI_BACKUP_BOUNDARY_DIFFERS")

root1_control=r7.get("original_root1_control",{})
baseline_margin=float(root1_control["baseline_margin"])
candidate_margin=float(root1_control["candidate_margin"])
margin_improvement=float(root1_control["margin_improvement"])

if not (margin_improvement>0.0):
    raise SystemExit("R7_ROOT1_MARGIN_DID_NOT_IMPROVE")
if not (candidate_margin<0.0):
    # This stage is specifically written for the still-negative control.
    raise SystemExit("ROOT1_MARGIN_NO_LONGER_NEGATIVE_R8_PLAN_STALE")

# ------------------------------------------------------------------
# Static exact-contract discovery.
# ------------------------------------------------------------------
search_roots=[
    project/"src/foldbindrl",
    project/"scripts/run",
    project/"scripts/diagnostics",
]

needles={
    "packing_executor":[
        "PackingPUCTTree",
        "maximum_branching",
        "expand(",
    ],
    "provider":[
        "BBDepOnDemandPackingProvider",
        "PersistentOnDemandPackingProvider",
        "OnDemandPackingRequest",
    ],
    "proposal_semantics":[
        "proposal_action_mask",
        "packing_action_mask",
        "packing_features_current",
    ],
    "fresh_authority":[
        "fresh_corrected_canary_authority",
        "FreshCorrectedCanaryAuthority",
    ],
    "wave_runtime":[
        "gpu3_wave_runtime",
        "resumable_search_wave",
    ],
    "candidate_limit":[
        "maximum_on_demand_proposals",
        "cumulative_probability",
    ],
    "checkpoint_loading":[
        "load_state_dict",
        "checkpoint",
    ],
}

matches={key:[] for key in needles}
scanned_python_files=0

for root in search_roots:
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        try:
            text=path.read_text(encoding="utf-8")
        except Exception:
            continue
        scanned_python_files+=1
        rel=str(path.relative_to(project))
        for group,tokens in needles.items():
            hits=[token for token in tokens if token in text]
            if hits:
                matches[group].append({
                    "path":rel,
                    "hits":hits,
                    "sha256":sha(path),
                })

# Strong candidates: files that bind several required semantics together.
score_by_path={}
groups_by_path={}
for group,rows in matches.items():
    for row in rows:
        p=row["path"]
        score_by_path[p]=score_by_path.get(p,0)+1
        groups_by_path.setdefault(p,[]).append(group)

ranked_contract_files=[
    {
        "path":p,
        "group_count":score_by_path[p],
        "groups":sorted(groups_by_path[p]),
    }
    for p in sorted(score_by_path,key=lambda x:(-score_by_path[x],x))
]

# Exact known architectural source files should be present.
expected_source_suffixes={
    "packing_puct_executor.py",
    "resumable_search_wave.py",
    "gpu3_wave_runtime.py",
    "fresh_corrected_canary_authority.py",
    "persistent_on_demand_packing_cache.py",
}
resolved_expected={}
for suffix in expected_source_suffixes:
    hits=[
        str(p.relative_to(project))
        for p in (project/"src/foldbindrl").rglob(suffix)
    ]
    resolved_expected[suffix]=hits

missing_expected=[
    suffix for suffix,hits in resolved_expected.items()
    if not hits
]

provider_ready=bool(matches["provider"])
proposal_ready=bool(matches["proposal_semantics"])
fresh_authority_ready=bool(matches["fresh_authority"])
wave_runtime_ready=bool(matches["wave_runtime"])
candidate_limit_ready=bool(matches["candidate_limit"])
checkpoint_loading_ready=bool(matches["checkpoint_loading"])

static_chain_ready=(
    not missing_expected
    and provider_ready
    and proposal_ready
    and fresh_authority_ready
    and wave_runtime_ready
    and candidate_limit_ready
    and checkpoint_loading_ready
)

# This stage intentionally does NOT claim that checkpoint injection into the
# fresh MCTS entrypoint is already safe merely because "checkpoint" strings
# exist. That exact runtime binding will be audited next.
if static_chain_ready:
    classification=(
        "R7_CANDIDATE_VALIDATED_FRESH_MCTS_STATIC_CHAIN_READY_"
        "EXACT_CANDIDATE_CHECKPOINT_INJECTION_REQUIRES_RUNTIME_BINDING_AUDIT"
    )
    next_stage=(
        "120F30E_R9F_C3_R8A_AUDIT_EXACT_FRESH_MCTS_CANDIDATE_"
        "CHECKPOINT_BINDING_AND_SEARCH_ONLY_ENTRYPOINT"
    )
else:
    classification=(
        "FRESH_MCTS_STATIC_CHAIN_INCOMPLETE_REQUIRES_CONTRACT_RESOLUTION"
    )
    next_stage=(
        "120F30E_R9F_C3_R8A_RESOLVE_MISSING_FRESH_MCTS_STATIC_CONTRACTS"
    )

closure_plan={
    "purpose":
        "behaviorally close the repaired packing-aware policy before multi-round native backup",
    "checkpoint":{
        "sha256":candidate_sha,
        "path":str(candidate_path),
        "must_remain_frozen_within_run":True,
        "active_registry_promotion_before_closure":False,
    },
    "tree":{
        "must_be_fresh":True,
        "resume_old_wave2_allowed":False,
        "old_wave2_sha256":wave2_sha,
    },
    "roots":{
        "root_count":8,
        "root_ids":FRESH_ROOTS,
        "known_geometry_contrast_roots":CONTRAST_ROOTS,
    },
    "search_config":{
        "simulations_per_root":32,
        "root_count":8,
        "maximum_branching":4,
        "maximum_on_demand_proposals":8,
        "cumulative_probability":0.95,
        "c_puct":2.5,
        "dirichlet_alpha":0.3,
        "dirichlet_fraction":0.25,
        "seed":20260812,
    },
    "packing":{
        "live_on_demand_sidechain_matching_required":True,
        "bbdep2010_required":True,
        "persistent_provider_cache_allowed":True,
        "packing_action_mask_is_evidence_not_proposal_domain":True,
        "proposal_action_mask_is_action_domain":True,
        "internal_node_stale_packing_evidence_must_not_be_reused_as_current":True,
    },
    "closure_gates":{
        "root1_exact_control":{
            "feasible_action":{"position":2,"amino_acid":"Q","amino_acid_index":13},
            "geometry_reject_action":{"position":6,"amino_acid":"R","amino_acid_index":14},
            "r7_baseline_raw_packing_margin":baseline_margin,
            "r7_candidate_raw_packing_margin":candidate_margin,
            "r7_margin_improvement":margin_improvement,
            "important_note":
                "candidate raw packing margin is improved but remains negative; R7 is not model closure",
            "fresh_behavior_requirement":[
                "2Q must materially improve relative to 6R in actual proposal ordering / expansion behavior",
                "2Q must enter the bounded proposal/provider opportunity sufficiently early to be testable",
                "if 6R is provider-called it must remain geometry-reject and must not become a feasible child",
                "closure cannot be declared solely from a less-negative neural margin",
            ],
        },
        "multi_root_requirement":{
            "minimum_independent_geometry_contrast_roots_to_audit":4,
            "require_real_provider_reason_consistency":True,
            "require_feasible_actions_not_systematically_suppressed_by_policy":True,
        },
        "search_integrity":[
            "fresh tree",
            "same candidate checkpoint for all 8 roots",
            "online provider enabled",
            "branch cap 4 unchanged",
            "proposal cap 8 unchanged",
            "cumulative probability 0.95 unchanged",
            "no threshold lowering",
        ],
    },
    "closure_canary_scope":{
        "terminal_esmfold_boltz_pyrosetta_required":False,
        "native_backup_required":False,
        "replay_training_required":False,
        "promotion_allowed":False,
        "goal":"test repaired policy -> PUCT -> real on-demand packing behavior only",
    },
    "after_closure_pass":[
        "freeze validated repaired checkpoint authority",
        "implement/validate same-tree multi-round native terminal backup",
        "run fresh MCTS with multi-round terminal evaluation and exactly-once backups",
        "build fresh-generation RL replay",
        "train next generation after the MCTS run ends",
    ],
}

report={
    "stage":"120F30E_R9F_C3_R8",
    "status":"PASS",
    "audit_mode":"READ_ONLY_STATIC_CONTRACT_AND_PLAN",
    "classification":classification,
    "candidate_sha256":candidate_sha,
    "candidate_path":str(candidate_path),
    "parent_active_gen3_sha256":active_sha,
    "r7_root1_control":{
        "baseline_margin":baseline_margin,
        "candidate_margin":candidate_margin,
        "margin_improvement":margin_improvement,
        "candidate_margin_still_negative":candidate_margin<0.0,
    },
    "scanned_python_file_count":scanned_python_files,
    "static_contract_matches":matches,
    "ranked_contract_files":ranked_contract_files[:30],
    "resolved_expected_sources":resolved_expected,
    "missing_expected_sources":missing_expected,
    "static_chain":{
        "provider_ready":provider_ready,
        "proposal_semantics_ready":proposal_ready,
        "fresh_authority_ready":fresh_authority_ready,
        "wave_runtime_ready":wave_runtime_ready,
        "candidate_limit_ready":candidate_limit_ready,
        "checkpoint_loading_symbols_present":checkpoint_loading_ready,
        "static_chain_ready":static_chain_ready,
        "exact_candidate_checkpoint_runtime_binding_proven":False,
        "search_only_entrypoint_proven":False,
    },
    "fresh_mcts_closure_plan":closure_plan,
    "model_status":{
        "candidate_parameter_level_validated":True,
        "model_problem_closed":False,
        "fresh_mcts_behavioral_closure_required":True,
        "multi_round_native_backup_allowed_yet":False,
    },
    "source_modified":False,
    "runner_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "training_started":False,
    "promotion_started":False,
    "next_stage":next_stage,
}

report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R8 VALIDATED CANDIDATE + FRESH MCTS CLOSURE CONTRACT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"CANDIDATE={candidate_sha}",
    f"R7_ROOT1_BASELINE_MARGIN={baseline_margin}",
    f"R7_ROOT1_CANDIDATE_MARGIN={candidate_margin}",
    f"R7_ROOT1_MARGIN_IMPROVEMENT={margin_improvement}",
    "ROOT1_MARGIN_STILL_NEGATIVE=true",
    f"STATIC_CHAIN_READY={static_chain_ready}",
    "",
    "RESOLVED EXPECTED SOURCES",
    "-"*118,
    json.dumps(resolved_expected,sort_keys=True,indent=2),
    "",
    "RANKED CONTRACT FILES",
    "-"*118,
    json.dumps(ranked_contract_files[:30],sort_keys=True,indent=2),
    "",
    "FRESH MCTS CLOSURE PLAN",
    "-"*118,
    json.dumps(closure_plan,sort_keys=True,indent=2),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+candidate_sha)
print("R7_ROOT1_BASELINE_MARGIN="+str(baseline_margin))
print("R7_ROOT1_CANDIDATE_MARGIN="+str(candidate_margin))
print("R7_ROOT1_MARGIN_IMPROVEMENT="+str(margin_improvement))
print("ROOT1_CANDIDATE_MARGIN_STILL_NEGATIVE="+str(candidate_margin<0.0).lower())
print("SCANNED_PYTHON_FILE_COUNT="+str(scanned_python_files))
print("STATIC_CHAIN="+json.dumps(report["static_chain"],sort_keys=True))
print("RESOLVED_EXPECTED_SOURCES="+json.dumps(resolved_expected,sort_keys=True))
print("MISSING_EXPECTED_SOURCES="+json.dumps(missing_expected))
print("TOP_CONTRACT_FILES="+json.dumps(ranked_contract_files[:15],sort_keys=True))
print("FRESH_MCTS_CLOSURE_PLAN="+json.dumps(closure_plan,sort_keys=True))
print("MODEL_PROBLEM_CLOSED=false")
print("MULTI_ROUND_NATIVE_BACKUP_ALLOWED_YET=false")
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("MCTS_USED=false")
print("NATIVE_BACKUP_STARTED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R8_VALIDATED_CANDIDATE_FRESH_MCTS_CONTRACT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE_SHA256=$(getf candidate_sha256)"
echo "R7_ROOT1_CONTROL=$(getf r7_root1_control)"
echo "STATIC_CHAIN=$(getf static_chain)"
echo "RESOLVED_EXPECTED_SOURCES=$(getf resolved_expected_sources)"
echo "MISSING_EXPECTED_SOURCES=$(getf missing_expected_sources)"
echo "MODEL_STATUS=$(getf model_status)"
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
