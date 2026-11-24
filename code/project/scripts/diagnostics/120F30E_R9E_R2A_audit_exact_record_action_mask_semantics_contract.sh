#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
REPLAY="$PROJECT/cache/cumulative_mcts_rl_replay_datasets/8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44.json"

EXPECTED_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"

REPORT="$LOG_ROOT/120F30E_R9E_R2A_exact_record_action_mask_semantics_contract.json"
DETAILS="$LOG_ROOT/120F30E_R9E_R2A_exact_record_action_mask_semantics_contract.txt"
LOG="$LOG_ROOT/120F30E_R9E_R2A_exact_record_action_mask_semantics_contract.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9E_R2A_STATUS=FAIL"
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
"$PYTHON" - "$AUTHORITY" "$TRAINER" "$REPLAY" \
"$EXPECTED_AUTHORITY_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_REPLAY_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations
import ast, hashlib, importlib.util, inspect, json, sys
from collections import Counter
from pathlib import Path

authority_path=Path(sys.argv[1]).resolve()
trainer_path=Path(sys.argv[2]).resolve()
replay_path=Path(sys.argv[3]).resolve()
expected_authority,expected_trainer,expected_replay=sys.argv[4:7]
report_path=Path(sys.argv[7]).resolve()
details_path=Path(sys.argv[8]).resolve()

def sha(p:Path)->str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

for label,p,e in (
    ("AUTHORITY",authority_path,expected_authority),
    ("TRAINER",trainer_path,expected_trainer),
    ("REPLAY",replay_path,expected_replay),
):
    if not p.is_file() or sha(p)!=e:
        raise SystemExit(f"{label}_SHA_DIFFERS")

authority_text=authority_path.read_text(encoding="utf-8")
trainer_text=trainer_path.read_text(encoding="utf-8")
authority_tree=ast.parse(authority_text)
trainer_tree=ast.parse(trainer_text)

# String literals relevant to the semantic contract.
semantic_literals=sorted({
    node.value for node in ast.walk(authority_tree)
    if isinstance(node,ast.Constant)
    and isinstance(node.value,str)
    and any(term in node.value.upper() for term in ("DEMAND","PRECOMPUT","PACKING","SEMANTIC"))
})

# Module-level constants relevant to semantics.
module_constants={}
for node in authority_tree.body:
    if isinstance(node,(ast.Assign,ast.AnnAssign)):
        names=[]
        value=None
        if isinstance(node,ast.Assign):
            names=[t.id for t in node.targets if isinstance(t,ast.Name)]
            value=node.value
        else:
            if isinstance(node.target,ast.Name): names=[node.target.id]
            value=node.value
        if names and isinstance(value,ast.Constant) and isinstance(value.value,(str,int,float,bool,type(None))):
            for name in names:
                if any(term in name.upper() for term in ("SEMANTIC","DEMAND","PRECOMPUT","PACKING")):
                    module_constants[name]=value.value

# Exact functions mentioning semantics or action view.
functions={}
for node in authority_tree.body:
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        segment=ast.get_source_segment(authority_text,node) or ""
        if any(term in segment for term in (
            "policy_action_mask_semantics","proposal_action_mask",
            "packing_features_current","policy_action_view_fingerprint",
            "unsupported replay record action-mask semantics",
        )):
            functions[node.name]=segment

trainer_functions={}
for node in trainer_tree.body:
    if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
        segment=ast.get_source_segment(trainer_text,node) or ""
        if node.name in ("_record_sample","_record_samples","_record_semantics_counts") \
                or "policy_action_mask_semantics" in segment:
            trainer_functions[node.name]=segment

replay=json.loads(replay_path.read_text(encoding="utf-8"))
records=replay.get("records")
if not isinstance(records,list):
    raise SystemExit("REPLAY_RECORDS_INVALID")

explicit=[]
missing=0
for idx,row in enumerate(records):
    if not isinstance(row,dict):
        continue
    if "policy_action_mask_semantics" in row:
        explicit.append({
            "index":idx,
            "root_id":row.get("root_id"),
            "policy_action_mask_semantics":row.get("policy_action_mask_semantics"),
            "packing_feature_fingerprint":row.get("packing_feature_fingerprint"),
        })
    else:
        missing+=1

explicit_counts=Counter(str(x["policy_action_mask_semantics"]) for x in explicit)

# Import authority to expose public string constants and callable names without
# invoking any adapter.
spec=importlib.util.spec_from_file_location("r9e_r2a_authority",authority_path)
mod=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(mod)
runtime_constants={}
for name in dir(mod):
    if any(term in name.upper() for term in ("SEMANTIC","DEMAND","PRECOMPUT","PACKING")):
        value=getattr(mod,name)
        if isinstance(value,(str,int,float,bool,type(None),tuple,list,set)):
            try:
                runtime_constants[name]=list(value) if isinstance(value,set) else value
            except Exception:
                pass

classification="EXACT_RECORD_ACTION_MASK_SEMANTICS_CONTRACT_RESOLVED"
if not functions or not trainer_functions:
    classification="SEMANTICS_SOURCE_REQUIRES_FURTHER_INSPECTION"

report={
    "stage":"120F30E_R9E_R2A",
    "status":"PASS",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "authority_sha256":sha(authority_path),
    "trainer_sha256":sha(trainer_path),
    "historical_replay_sha256":sha(replay_path),
    "authority_semantic_literals":semantic_literals,
    "authority_module_constants":module_constants,
    "authority_runtime_constants":runtime_constants,
    "authority_relevant_function_names":sorted(functions),
    "trainer_relevant_function_names":sorted(trainer_functions),
    "historical_record_count":len(records),
    "historical_explicit_semantics_count":len(explicit),
    "historical_missing_semantics_count":missing,
    "historical_explicit_semantics_counts":dict(explicit_counts),
    "historical_explicit_semantics_records":explicit,
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":"120F30E_R9E_R3_USE_EXACT_SUPPORTED_RECORD_ACTION_MASK_SEMANTICS",
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")

parts=[
    "F30E_R9E_R2A EXACT RECORD ACTION-MASK SEMANTICS CONTRACT",
    "="*118,
    "CLASSIFICATION="+classification,
    "",
    "AUTHORITY MODULE CONSTANTS",
    "-"*118,
    json.dumps(module_constants,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "AUTHORITY RUNTIME CONSTANTS",
    "-"*118,
    json.dumps(runtime_constants,ensure_ascii=False,sort_keys=True,indent=2,default=str),
    "",
    "AUTHORITY RELEVANT STRING LITERALS",
    "-"*118,
    json.dumps(semantic_literals,ensure_ascii=False,indent=2),
    "",
    "HISTORICAL EXPLICIT SEMANTICS",
    "-"*118,
    json.dumps(explicit,ensure_ascii=False,sort_keys=True,indent=2),
]
for name,source in functions.items():
    parts += ["",f"AUTHORITY FUNCTION: {name}","-"*118,source]
for name,source in trainer_functions.items():
    parts += ["",f"TRAINER FUNCTION: {name}","-"*118,source]
details_path.write_text("\n".join(parts)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("HISTORICAL_RECORD_COUNT="+str(len(records)))
print("HISTORICAL_EXPLICIT_SEMANTICS_COUNT="+str(len(explicit)))
print("HISTORICAL_MISSING_SEMANTICS_COUNT="+str(missing))
print("HISTORICAL_EXPLICIT_SEMANTICS_COUNTS="+json.dumps(dict(explicit_counts),sort_keys=True))
print("AUTHORITY_MODULE_CONSTANTS="+json.dumps(module_constants,sort_keys=True))
print("AUTHORITY_RUNTIME_CONSTANTS="+json.dumps(runtime_constants,sort_keys=True,default=str))
print("AUTHORITY_RELEVANT_FUNCTIONS="+json.dumps(sorted(functions)))
print("TRAINER_RELEVANT_FUNCTIONS="+json.dumps(sorted(trainer_functions)))
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R9E_R2A_EXACT_SEMANTICS_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
print(json.dumps(json.load(open(sys.argv[1]))[sys.argv[2]],sort_keys=True))
PY
}

echo 'STAGE_120F30E_R9E_R2A_STATUS=PASS'
echo "CLASSIFICATION=$("$PYTHON" - <<PY
import json
print(json.load(open('$REPORT'))['classification'])
PY
)"
echo "HISTORICAL_EXPLICIT_SEMANTICS_COUNTS=$(getf historical_explicit_semantics_counts)"
echo "AUTHORITY_MODULE_CONSTANTS=$(getf authority_module_constants)"
echo "AUTHORITY_RUNTIME_CONSTANTS=$(getf authority_runtime_constants)"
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
echo 'NEXT=120F30E_R9E_R3_USE_EXACT_SUPPORTED_RECORD_ACTION_MASK_SEMANTICS'
