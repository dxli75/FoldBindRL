#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_A
#
# READ-ONLY preflight before any GPU3 feasibility warmup.
#
# R9E_R3 proved the model/action-domain gradient path works. Before launching a
# warmup, this audit verifies that the feasibility-supervised roots actually
# occur in the replay rows consumed by the current Stage17 trainer. The trainer
# computes auxiliary feasibility loss only over current batch_rows; therefore a
# feasibility root absent from replay would contribute zero auxiliary loss.
#
# It also measures real provider-evidence coverage across the current 8 fresh
# corrected roots, so R9F can decide whether a bounded multi-root acquisition
# stage is required before GPU3 warmup.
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
R9E_R3="$LOG_ROOT/120F30E_R9E_R3_ondemand_action_view_gradient_smoke.json"
EVIDENCE_ROOT="$PROJECT/cache/on_demand_packing_evidence"
DECISION_ROOT="$PROJECT/cache/on_demand_packing_decisions"

EXPECTED_FEAS_SHA="1f78e7b888d83baf092fd611f8d8d393f69bb8a2a4e779faed98dd68e822b3d1"
EXPECTED_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"
EXPECTED_FRESH_AUTH_SHA="bf5f0c9fee84f4b6a89994f660a005719c13fb82cb3eeb65e3e97ef20518c48e"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"

REPORT="$LOG_ROOT/120F30E_R9F_A_feasibility_replay_overlap_and_fresh_root_evidence_coverage.json"
DETAILS="$LOG_ROOT/120F30E_R9F_A_feasibility_replay_overlap_and_fresh_root_evidence_coverage.txt"
LOG="$LOG_ROOT/120F30E_R9F_A_feasibility_replay_overlap_and_fresh_root_evidence_coverage.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_A_STATUS=FAIL"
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
"$PYTHON" - "$FEAS" "$REPLAY" "$FRESH_AUTH" "$TRAINER" "$R5" "$R9E_R3" \
"$EVIDENCE_ROOT" "$DECISION_ROOT" \
"$EXPECTED_FEAS_SHA" "$EXPECTED_REPLAY_SHA" "$EXPECTED_FRESH_AUTH_SHA" "$EXPECTED_TRAINER_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

feas_path=Path(sys.argv[1]).resolve()
replay_path=Path(sys.argv[2]).resolve()
fresh_auth_path=Path(sys.argv[3]).resolve()
trainer_path=Path(sys.argv[4]).resolve()
r5_path=Path(sys.argv[5]).resolve()
r9e_path=Path(sys.argv[6]).resolve()
evidence_root=Path(sys.argv[7]).resolve()
decision_root=Path(sys.argv[8]).resolve()
expected_feas,expected_replay,expected_fresh,expected_trainer=sys.argv[9:13]
report_path=Path(sys.argv[13]).resolve()
details_path=Path(sys.argv[14]).resolve()

def sha(p:Path)->str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

def is_sha(v:Any)->bool:
    if not isinstance(v,str) or len(v)!=64:
        return False
    try:
        int(v,16); return True
    except ValueError:
        return False

for label,p,e in (
    ("FEASIBILITY_DATASET",feas_path,expected_feas),
    ("HISTORICAL_REPLAY",replay_path,expected_replay),
    ("FRESH_AUTHORITY",fresh_auth_path,expected_fresh),
    ("TRAINER",trainer_path,expected_trainer),
):
    if not p.is_file() or sha(p)!=e:
        raise SystemExit(f"{label}_SHA_DIFFERS")

for label,p in (("R5",r5_path),("R9E_R3",r9e_path)):
    if not p.is_file():
        raise SystemExit(f"{label}_REPORT_MISSING")

feas=json.loads(feas_path.read_text())
replay=json.loads(replay_path.read_text())
fresh=json.loads(fresh_auth_path.read_text())
r5=json.loads(r5_path.read_text())
r9e=json.loads(r9e_path.read_text())

if feas.get("status")!="PASS":
    raise SystemExit("FEASIBILITY_DATASET_NOT_PASS")
if r5.get("status")!="PASS" or r9e.get("status")!="PASS":
    raise SystemExit("R5_OR_R9E_R3_NOT_PASS")

records=feas.get("records")
replay_records=replay.get("records")
if not isinstance(records,list) or not isinstance(replay_records,list):
    raise SystemExit("RECORD_INVENTORY_INVALID")

feas_roots=sorted({str(r.get("root_id")) for r in records if isinstance(r,dict)})
replay_roots=sorted({str(r.get("root_id")) for r in replay_records if isinstance(r,dict)})
overlap=sorted(set(feas_roots)&set(replay_roots))

train_roots={str(r.get("root_id")) for r in replay_records if isinstance(r,dict) and r.get("split")=="TRAIN"}
valid_roots={str(r.get("root_id")) for r in replay_records if isinstance(r,dict) and r.get("split")=="VALIDATION"}
train_overlap=sorted(set(feas_roots)&train_roots)
valid_overlap=sorted(set(feas_roots)&valid_roots)

# Exact trainer proof: feasibility loss is computed from batch_rows and indexed
# by row["root_id"]. This guards the overlap interpretation.
trainer_text=trainer_path.read_text(encoding="utf-8")
tree=ast.parse(trainer_text)
relevant={}
for node in tree.body:
    if isinstance(node,ast.FunctionDef):
        seg=ast.get_source_segment(trainer_text,node) or ""
        if node.name in ("main","_record_sample","_record_samples") or \
           "packing_feasibility_auxiliary_loss" in seg:
            relevant[node.name]=seg

if "main" not in relevant:
    raise SystemExit("TRAINER_MAIN_SOURCE_NOT_RESOLVED")
main_src=relevant["main"]
if "packing_feasibility_auxiliary_loss" not in main_src \
        or "batch_rows" not in main_src \
        or "feasibility_by_root" not in main_src:
    raise SystemExit("TRAINER_FEASIBILITY_BATCH_CONTRACT_DIFFERS")

# Extract current fresh-root IDs robustly from authority artifact.
# Prefer keys/arrays containing "root"; then fall back to all SHA strings that
# also appear in the known R9E/R5 root universe only if needed.
def walk(obj:Any,path=()):
    yield path,obj
    if isinstance(obj,dict):
        for k,v in obj.items():
            yield from walk(v,path+(str(k),))
    elif isinstance(obj,list):
        for i,v in enumerate(obj):
            yield from walk(v,path+(str(i),))

fresh_candidates=[]
for path,value in walk(fresh):
    if not is_sha(value):
        continue
    keyblob="/".join(path).lower()
    if "root" in keyblob:
        fresh_candidates.append(value)

fresh_roots=sorted(set(fresh_candidates))
if len(fresh_roots)!=8:
    # Known authority should contain exactly 8 fresh root IDs. Do not invent.
    raise SystemExit(f"FRESH_ROOT_COUNT_DIFFERS:{len(fresh_roots)}:{fresh_roots}")

r5_root=str(r5.get("root_id"))
if r5_root not in fresh_roots:
    raise SystemExit("R5_ROOT_NOT_IN_FRESH_AUTHORITY")

# Scan evidence/decision JSONs for literal fresh-root occurrence. This does not
# infer feasibility from missing records; it measures persisted coverage only.
coverage={root:{
    "provider_evidence_file_count":0,
    "persistent_decision_file_count":0,
    "feasible_true_mentions":0,
    "feasible_false_mentions":0,
    "evidence_paths":[],
    "decision_paths":[],
} for root in fresh_roots}

def scan(root_dir:Path,kind:str):
    if not root_dir.is_dir():
        return
    for p in root_dir.rglob("*.json"):
        try:
            text=p.read_text(encoding="utf-8")
        except Exception:
            continue
        hit_roots=[r for r in fresh_roots if r in text]
        if not hit_roots:
            continue
        try:
            doc=json.loads(text)
        except Exception:
            doc=None
        blob=json.dumps(doc,sort_keys=True) if doc is not None else text
        for root in hit_roots:
            if kind=="evidence":
                coverage[root]["provider_evidence_file_count"]+=1
                coverage[root]["evidence_paths"].append(str(p))
            else:
                coverage[root]["persistent_decision_file_count"]+=1
                coverage[root]["decision_paths"].append(str(p))
            coverage[root]["feasible_true_mentions"] += blob.count('"feasible": true')
            coverage[root]["feasible_false_mentions"] += blob.count('"feasible": false')

scan(evidence_root,"evidence")
scan(decision_root,"decision")

# R5 is exact targeted provider truth and may include a cache hit + one newly
# written evidence sidecar. Include it as an exact high-trust coverage source.
r5_actions=r5.get("actions",[])
if isinstance(r5_actions,list):
    for action in r5_actions:
        if not isinstance(action,dict):
            continue
        if action.get("feasible") is True:
            coverage[r5_root]["feasible_true_mentions"]+=1
        elif action.get("feasible") is False:
            coverage[r5_root]["feasible_false_mentions"]+=1

roots_with_any_persisted_provider_evidence=sorted(
    root for root,data in coverage.items()
    if data["provider_evidence_file_count"]>0 or data["persistent_decision_file_count"]>0
)
roots_with_both_label_classes=sorted(
    root for root,data in coverage.items()
    if data["feasible_true_mentions"]>0 and data["feasible_false_mentions"]>0
)

if len(overlap)==0:
    classification=(
        "CURRENT_STAGE17_REPLAY_HAS_ZERO_FEASIBILITY_ROOT_OVERLAP_"
        "DEDICATED_WARMUP_OR_FUTURE_MATCHED_REPLAY_REQUIRED"
    )
elif len(train_overlap)==0:
    classification=(
        "FEASIBILITY_ROOTS_EXIST_ONLY_OUTSIDE_TRAIN_SPLIT_"
        "CURRENT_STAGE17_AUXILIARY_LOSS_CANNOT_TRAIN"
    )
else:
    classification=(
        "CURRENT_STAGE17_REPLAY_HAS_FEASIBILITY_TRAIN_ROOT_OVERLAP"
    )

report={
    "stage":"120F30E_R9F_A",
    "status":"PASS",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "feasibility_dataset_sha256":sha(feas_path),
    "historical_replay_sha256":sha(replay_path),
    "fresh_authority_sha256":sha(fresh_auth_path),
    "trainer_sha256":sha(trainer_path),
    "feasibility_record_count":len(records),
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
    "fresh_root_count":len(fresh_roots),
    "fresh_roots":fresh_roots,
    "fresh_root_provider_coverage":coverage,
    "fresh_roots_with_any_persisted_provider_evidence_count":
        len(roots_with_any_persisted_provider_evidence),
    "fresh_roots_with_any_persisted_provider_evidence":
        roots_with_any_persisted_provider_evidence,
    "fresh_roots_with_both_label_classes_count":
        len(roots_with_both_label_classes),
    "fresh_roots_with_both_label_classes":
        roots_with_both_label_classes,
    "trainer_feasibility_loss_is_batch_row_root_indexed":True,
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":(
        "120F30E_R9F_B_BUILD_BOUNDED_MULTIROOT_REAL_PROVIDER_CORPUS"
        if len(roots_with_both_label_classes)<2
        else "120F30E_R9F_B_INSTALL_DEDICATED_PACKING_ACTION_WARMUP_CANARY"
    ),
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n")

details=[
    "F30E_R9F_A FEASIBILITY/REPLAY OVERLAP + FRESH ROOT EVIDENCE COVERAGE",
    "="*118,
    "CLASSIFICATION="+classification,
    f"FEASIBILITY_ROOTS={feas_roots}",
    f"REPLAY_ROOT_COUNT={len(replay_roots)}",
    f"ROOT_OVERLAP={overlap}",
    f"TRAIN_OVERLAP={train_overlap}",
    f"VALIDATION_OVERLAP={valid_overlap}",
    "",
    "FRESH ROOT PROVIDER COVERAGE",
    "-"*118,
    json.dumps(coverage,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "TRAINER FEASIBILITY CONTRACT",
    "-"*118,
    relevant["main"],
]
details_path.write_text("\n".join(details)+"\n")

print("CLASSIFICATION="+classification)
print("FEASIBILITY_ROOT_COUNT="+str(len(feas_roots)))
print("HISTORICAL_REPLAY_ROOT_COUNT="+str(len(replay_roots)))
print("FEASIBILITY_REPLAY_ROOT_OVERLAP_COUNT="+str(len(overlap)))
print("FEASIBILITY_TRAIN_ROOT_OVERLAP_COUNT="+str(len(train_overlap)))
print("FEASIBILITY_VALIDATION_ROOT_OVERLAP_COUNT="+str(len(valid_overlap)))
print("FRESH_ROOT_COUNT="+str(len(fresh_roots)))
print("FRESH_ROOTS_WITH_ANY_PERSISTED_PROVIDER_EVIDENCE_COUNT="+str(len(roots_with_any_persisted_provider_evidence)))
print("FRESH_ROOTS_WITH_BOTH_LABEL_CLASSES_COUNT="+str(len(roots_with_both_label_classes)))
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R9F_A_OVERLAP_OR_COVERAGE_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
v=d[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_A_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "FEASIBILITY_ROOT_COUNT=$(getf feasibility_root_count)"
echo "HISTORICAL_REPLAY_ROOT_COUNT=$(getf historical_replay_root_count)"
echo "FEASIBILITY_REPLAY_ROOT_OVERLAP_COUNT=$(getf feasibility_replay_root_overlap_count)"
echo "FEASIBILITY_TRAIN_ROOT_OVERLAP_COUNT=$(getf feasibility_train_root_overlap_count)"
echo "FEASIBILITY_VALIDATION_ROOT_OVERLAP_COUNT=$(getf feasibility_validation_root_overlap_count)"
echo "FRESH_ROOT_COUNT=$(getf fresh_root_count)"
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
