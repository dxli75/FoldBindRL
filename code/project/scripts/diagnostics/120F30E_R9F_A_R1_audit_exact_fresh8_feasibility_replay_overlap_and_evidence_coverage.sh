#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_A_R1
#
# READ-ONLY repair of R9F_A parser.
#
# R9F_A failed because a generic "path contains root" traversal collected 19
# SHA256 values from the fresh authority, mixing:
#   - the exact 8 fresh root_ids,
#   - historical root_ids,
#   - artifact/content fingerprints.
#
# The exact fresh-8 root authority was already established by F30C/F30D.
# R9F_A_R1 therefore uses that frozen exact allowlist and requires every one of
# those root_ids to occur in the current fresh authority artifact.
#
# It then audits:
#   1) current feasibility-dataset roots vs historical Stage17 replay roots;
#   2) TRAIN / VALIDATION overlap;
#   3) persisted provider evidence/decision coverage for the exact fresh 8.
#
# No source/checkpoint/replay/cache mutation; no GPU/provider/MCTS/training.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

FEAS="$PROJECT/cache/packing_feasibility_supervision_datasets/1f78e7b888d83baf092fd611f8d8d393f69bb8a2a4e779faed98dd68e822b3d1.json"
REPLAY="$PROJECT/cache/cumulative_mcts_rl_replay_datasets/8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44.json"
FRESH_AUTH="$PROJECT/cache/fresh_corrected_canary_authorities/bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e.json"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
R5="$LOG_ROOT/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence"
DECISION_ROOT="$PROJECT/cache/on_demand_packing_decisions"

EXPECTED_FEAS_SHA="1f78e7b888d83baf092fd611f8d8d393f69bb8a2a4e779faed98dd68e822b3d1"
EXPECTED_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"
EXPECTED_FRESH_AUTH_SHA="bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"

REPORT="$LOG_ROOT/120F30E_R9F_A_R1_exact_fresh8_overlap_and_coverage.json"
DETAILS="$LOG_ROOT/120F30E_R9F_A_R1_exact_fresh8_overlap_and_coverage.txt"
LOG="$LOG_ROOT/120F30E_R9F_A_R1_exact_fresh8_overlap_and_coverage.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_A_R1_STATUS=FAIL"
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
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$FEAS" "$REPLAY" "$FRESH_AUTH" "$TRAINER" "$R5" \
"$EVIDENCE_ROOT" "$DECISION_ROOT" \
"$EXPECTED_FEAS_SHA" "$EXPECTED_REPLAY_SHA" "$EXPECTED_FRESH_AUTH_SHA" "$EXPECTED_TRAINER_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations
import hashlib, json, sys
from pathlib import Path
from typing import Any

feas_path=Path(sys.argv[1]).resolve()
replay_path=Path(sys.argv[2]).resolve()
fresh_auth_path=Path(sys.argv[3]).resolve()
trainer_path=Path(sys.argv[4]).resolve()
r5_path=Path(sys.argv[5]).resolve()
evidence_root=Path(sys.argv[6]).resolve()
decision_root=Path(sys.argv[7]).resolve()
expected_feas,expected_replay,expected_fresh,expected_trainer=sys.argv[8:12]
report_path=Path(sys.argv[12]).resolve()
details_path=Path(sys.argv[13]).resolve()

EXACT_FRESH8 = [
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
]

HISTORICAL_ROOTS = {
    "04cb2ca80b2a71d7c02d173baf65dc7b597115b61c20be0408ab8864dde0235f",
    "0d2e7c6ee9ee53f29a68064e4dba5b4289d735af7cbb45b194236160a2a6",
}
# Correct exact historical second root spelling from prior frozen authority.
HISTORICAL_ROOTS = {
    "04cb2ca80b2a71d7c02d173baf65dc7b597115b61c20be0408ab8864dde0235f",
    "0d2e7c6ee9ee53f29a68064e4dba5b4289d735af7cbb1dcb45b194236160a2a6",
}

def sha(p:Path)->str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

for label,p,e in (
    ("FEASIBILITY_DATASET",feas_path,expected_feas),
    ("HISTORICAL_REPLAY",replay_path,expected_replay),
    ("FRESH_AUTHORITY",fresh_auth_path,expected_fresh),
    ("TRAINER",trainer_path,expected_trainer),
):
    if not p.is_file() or sha(p)!=e:
        raise SystemExit(f"{label}_SHA_DIFFERS")

if not r5_path.is_file():
    raise SystemExit("R5_REPORT_MISSING")

feas=json.loads(feas_path.read_text(encoding="utf-8"))
replay=json.loads(replay_path.read_text(encoding="utf-8"))
fresh=json.loads(fresh_auth_path.read_text(encoding="utf-8"))
r5=json.loads(r5_path.read_text(encoding="utf-8"))

if feas.get("status")!="PASS" or r5.get("status")!="PASS":
    raise SystemExit("FEAS_OR_R5_NOT_PASS")

fresh_blob=json.dumps(fresh,sort_keys=True)
missing_exact=[root for root in EXACT_FRESH8 if root not in fresh_blob]
if missing_exact:
    raise SystemExit("EXACT_FRESH8_MISSING_FROM_AUTHORITY:"+json.dumps(missing_exact))
if len(EXACT_FRESH8)!=8 or len(set(EXACT_FRESH8))!=8:
    raise SystemExit("EXACT_FRESH8_INVENTORY_INVALID")
if set(EXACT_FRESH8)&HISTORICAL_ROOTS:
    raise SystemExit("EXACT_FRESH8_OVERLAPS_HISTORICAL_ROOTS")

feas_records=feas.get("records")
replay_records=replay.get("records")
if not isinstance(feas_records,list) or not isinstance(replay_records,list):
    raise SystemExit("RECORD_INVENTORY_INVALID")

feas_roots=sorted({str(x.get("root_id")) for x in feas_records if isinstance(x,dict)})
replay_roots=sorted({str(x.get("root_id")) for x in replay_records if isinstance(x,dict)})
train_roots={str(x.get("root_id")) for x in replay_records if isinstance(x,dict) and x.get("split")=="TRAIN"}
valid_roots={str(x.get("root_id")) for x in replay_records if isinstance(x,dict) and x.get("split")=="VALIDATION"}

overlap=sorted(set(feas_roots)&set(replay_roots))
train_overlap=sorted(set(feas_roots)&train_roots)
valid_overlap=sorted(set(feas_roots)&valid_roots)

# Trainer safety check: current R9D trainer computes the auxiliary loss using
# batch_rows + feasibility_by_root. No root overlap means no feasibility labels
# can enter that historical replay batch.
trainer_text=trainer_path.read_text(encoding="utf-8")
required_snippets=(
    "packing_feasibility_auxiliary_loss(",
    "output, batch_rows, feasibility_by_root",
)
for snippet in required_snippets:
    if snippet not in trainer_text:
        raise SystemExit("TRAINER_FEASIBILITY_BATCH_CONTRACT_DIFFERS")

coverage={root:{
    "provider_evidence_file_count":0,
    "persistent_decision_file_count":0,
    "feasible_true_mentions":0,
    "feasible_false_mentions":0,
    "evidence_paths":[],
    "decision_paths":[],
} for root in EXACT_FRESH8}

def scan(root_dir:Path,kind:str):
    if not root_dir.is_dir():
        return
    for p in root_dir.rglob("*.json"):
        try:
            text=p.read_text(encoding="utf-8")
        except Exception:
            continue
        hit=[root for root in EXACT_FRESH8 if root in text]
        if not hit:
            continue
        try:
            blob=json.dumps(json.loads(text),sort_keys=True)
        except Exception:
            blob=text
        for root in hit:
            if kind=="evidence":
                coverage[root]["provider_evidence_file_count"]+=1
                coverage[root]["evidence_paths"].append(str(p))
            else:
                coverage[root]["persistent_decision_file_count"]+=1
                coverage[root]["decision_paths"].append(str(p))
            coverage[root]["feasible_true_mentions"]+=blob.count('"feasible": true')
            coverage[root]["feasible_false_mentions"]+=blob.count('"feasible": false')

scan(evidence_root,"evidence")
scan(decision_root,"decision")

# R5 is exact real provider truth for the fresh control root. Add its explicit
# action labels to coverage without inferring anything for other roots.
r5_root=str(r5.get("root_id"))
if r5_root not in EXACT_FRESH8:
    raise SystemExit("R5_ROOT_NOT_IN_EXACT_FRESH8")
for action in r5.get("actions",[]):
    if not isinstance(action,dict):
        continue
    if action.get("feasible") is True:
        coverage[r5_root]["feasible_true_mentions"]+=1
    elif action.get("feasible") is False:
        coverage[r5_root]["feasible_false_mentions"]+=1

roots_any=sorted(root for root,d in coverage.items()
                 if d["provider_evidence_file_count"]>0 or d["persistent_decision_file_count"]>0)
roots_both=sorted(root for root,d in coverage.items()
                  if d["feasible_true_mentions"]>0 and d["feasible_false_mentions"]>0)

if len(overlap)==0:
    classification="CURRENT_STAGE17_REPLAY_HAS_ZERO_FEASIBILITY_ROOT_OVERLAP_DEDICATED_WARMUP_OR_FUTURE_MATCHED_REPLAY_REQUIRED"
elif len(train_overlap)==0:
    classification="FEASIBILITY_ROOTS_HAVE_NO_TRAIN_SPLIT_OVERLAP_CURRENT_STAGE17_AUXILIARY_LOSS_WOULD_BE_ZERO"
else:
    classification="CURRENT_STAGE17_REPLAY_HAS_FEASIBILITY_TRAIN_ROOT_OVERLAP"

next_stage=(
    "120F30E_R9F_B_BUILD_BOUNDED_MULTIROOT_REAL_PROVIDER_CORPUS"
    if len(roots_both)<2
    else "120F30E_R9F_B_INSTALL_DEDICATED_PACKING_ACTION_WARMUP_CANARY"
)

report={
    "stage":"120F30E_R9F_A_R1",
    "status":"PASS",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "exact_fresh_root_count":8,
    "exact_fresh_roots":EXACT_FRESH8,
    "feasibility_root_count":len(feas_roots),
    "feasibility_roots":feas_roots,
    "historical_replay_record_count":len(replay_records),
    "historical_replay_root_count":len(replay_roots),
    "feasibility_replay_root_overlap_count":len(overlap),
    "feasibility_replay_root_overlap":overlap,
    "feasibility_train_root_overlap_count":len(train_overlap),
    "feasibility_train_root_overlap":train_overlap,
    "feasibility_validation_root_overlap_count":len(valid_overlap),
    "feasibility_validation_root_overlap":valid_overlap,
    "fresh_root_provider_coverage":coverage,
    "fresh_roots_with_any_persisted_provider_evidence_count":len(roots_any),
    "fresh_roots_with_any_persisted_provider_evidence":roots_any,
    "fresh_roots_with_both_label_classes_count":len(roots_both),
    "fresh_roots_with_both_label_classes":roots_both,
    "trainer_feasibility_loss_is_batch_row_root_indexed":True,
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":next_stage,
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")
details_path.write_text(
    "\n".join([
        "F30E_R9F_A_R1 EXACT FRESH8 FEASIBILITY/REPLAY OVERLAP + COVERAGE",
        "="*118,
        "CLASSIFICATION="+classification,
        "EXACT_FRESH8="+json.dumps(EXACT_FRESH8),
        "FEASIBILITY_ROOTS="+json.dumps(feas_roots),
        "REPLAY_OVERLAP="+json.dumps(overlap),
        "TRAIN_OVERLAP="+json.dumps(train_overlap),
        "VALIDATION_OVERLAP="+json.dumps(valid_overlap),
        "",
        "FRESH ROOT PROVIDER COVERAGE",
        "-"*118,
        json.dumps(coverage,ensure_ascii=False,sort_keys=True,indent=2),
    ])+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("EXACT_FRESH_ROOT_COUNT=8")
print("FEASIBILITY_ROOT_COUNT="+str(len(feas_roots)))
print("HISTORICAL_REPLAY_ROOT_COUNT="+str(len(replay_roots)))
print("FEASIBILITY_REPLAY_ROOT_OVERLAP_COUNT="+str(len(overlap)))
print("FEASIBILITY_TRAIN_ROOT_OVERLAP_COUNT="+str(len(train_overlap)))
print("FEASIBILITY_VALIDATION_ROOT_OVERLAP_COUNT="+str(len(valid_overlap)))
print("FRESH_ROOTS_WITH_ANY_PERSISTED_PROVIDER_EVIDENCE_COUNT="+str(len(roots_any)))
print("FRESH_ROOTS_WITH_BOTH_LABEL_CLASSES_COUNT="+str(len(roots_both)))
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R9F_A_R1_EXACT_FRESH8_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_A_R1_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "EXACT_FRESH_ROOT_COUNT=$(getf exact_fresh_root_count)"
echo "FEASIBILITY_ROOT_COUNT=$(getf feasibility_root_count)"
echo "HISTORICAL_REPLAY_ROOT_COUNT=$(getf historical_replay_root_count)"
echo "FEASIBILITY_REPLAY_ROOT_OVERLAP_COUNT=$(getf feasibility_replay_root_overlap_count)"
echo "FEASIBILITY_TRAIN_ROOT_OVERLAP_COUNT=$(getf feasibility_train_root_overlap_count)"
echo "FEASIBILITY_VALIDATION_ROOT_OVERLAP_COUNT=$(getf feasibility_validation_root_overlap_count)"
echo "FRESH_ROOTS_WITH_ANY_PERSISTED_PROVIDER_EVIDENCE_COUNT=$(getf fresh_roots_with_any_persisted_provider_evidence_count)"
echo "FRESH_ROOTS_WITH_BOTH_LABEL_CLASSES_COUNT=$(getf fresh_roots_with_both_label_classes_count)"
echo 'TRAINER_FEASIBILITY_LOSS_IS_BATCH_ROW_ROOT_INDEXED=true'
echo 'SOURCE_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
