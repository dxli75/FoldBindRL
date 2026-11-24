#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_B0
#
# READ-ONLY exact contract audit before bounded multi-root provider acquisition.
#
# R9F_A_R1 proved:
#   - feasibility root exists in historical replay only in VALIDATION;
#   - TRAIN overlap = 0, so current Stage17 auxiliary feasibility loss would
#     silently contribute zero on historical training batches;
#   - only one fresh root currently has both exact positive/negative labels.
#
# Before calling the real provider on additional fresh roots, resolve the exact
# installed provider construction/query/call contract and the exact R5 targeted
# canary implementation. No provider call is made here.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
CACHE="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
EVIDENCE="$PROJECT/src/foldbindrl/mcts/internal_node_evidence.py"
AUTHORITY="$PROJECT/src/foldbindrl/mcts/fresh_corrected_canary_authority.py"
R5_REPORT="$LOG_ROOT/120F30E_R5_targeted_two_support_action_feasibility_canary.json"
R9F_A_R1="$LOG_ROOT/120F30E_R9F_A_R1_exact_fresh8_overlap_and_coverage.json"

EXPECTED_EXECUTOR_SHA="e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664"
EXPECTED_CACHE_SHA="0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48"
EXPECTED_EVIDENCE_SHA="5c7fa18a239d4c03dc7105bb126612c405a3f76dada8fc3c53ad5da67924fd7f"
EXPECTED_AUTHORITY_SHA="d29234f9997be35edc4d3ec148a4a76cf0bc94154ecd1a51a361053202bc1dc8"

REPORT="$LOG_ROOT/120F30E_R9F_B0_exact_provider_acquisition_contract.json"
DETAILS="$LOG_ROOT/120F30E_R9F_B0_exact_provider_acquisition_contract.txt"
LOG="$LOG_ROOT/120F30E_R9F_B0_exact_provider_acquisition_contract.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_B0_STATUS=FAIL"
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
"$PYTHON" - "$PROJECT" "$EXECUTOR" "$CACHE" "$EVIDENCE" "$AUTHORITY" \
"$R5_REPORT" "$R9F_A_R1" \
"$EXPECTED_EXECUTOR_SHA" "$EXPECTED_CACHE_SHA" "$EXPECTED_EVIDENCE_SHA" "$EXPECTED_AUTHORITY_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import inspect
import json
import re
import sys
from pathlib import Path
from typing import Any

project=Path(sys.argv[1]).resolve()
executor_path=Path(sys.argv[2]).resolve()
cache_path=Path(sys.argv[3]).resolve()
evidence_path=Path(sys.argv[4]).resolve()
authority_path=Path(sys.argv[5]).resolve()
r5_report_path=Path(sys.argv[6]).resolve()
r9f_path=Path(sys.argv[7]).resolve()
expected_executor,expected_cache,expected_evidence,expected_authority=sys.argv[8:12]
report_path=Path(sys.argv[12]).resolve()
details_path=Path(sys.argv[13]).resolve()

def sha(path:Path)->str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

for label,path,expected in (
    ("EXECUTOR",executor_path,expected_executor),
    ("PERSISTENT_CACHE",cache_path,expected_cache),
    ("INTERNAL_EVIDENCE",evidence_path,expected_evidence),
    ("FRESH_AUTHORITY",authority_path,expected_authority),
):
    if not path.is_file() or sha(path)!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

for label,path in (("R5_REPORT",r5_report_path),("R9F_A_R1",r9f_path)):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING")

r5=json.loads(r5_report_path.read_text(encoding="utf-8"))
r9f=json.loads(r9f_path.read_text(encoding="utf-8"))
if r5.get("status")!="PASS" or r9f.get("status")!="PASS":
    raise SystemExit("PRIOR_STAGE_NOT_PASS")
if int(r9f.get("feasibility_train_root_overlap_count",-1))!=0:
    raise SystemExit("R9F_A_R1_TRAIN_OVERLAP_NO_LONGER_ZERO")
if int(r9f.get("fresh_roots_with_both_label_classes_count",-1))!=1:
    raise SystemExit("R9F_A_R1_BOTH_CLASS_ROOT_COUNT_DIFFERS")

# Find the exact R5 diagnostic/admin shell script if it is still installed.
r5_scripts=sorted(
    list((project/"scripts/diagnostics").glob("*120F30E_R5*.sh"))
    + list((project/"scripts/admin").glob("*120F30E_R5*.sh"))
)
r5_script_rows=[]
for path in r5_scripts:
    text=path.read_text(encoding="utf-8",errors="replace")
    r5_script_rows.append({
        "path":str(path),
        "sha256":sha(path),
        "size":path.stat().st_size,
        "provider_related_lines":[
            line.rstrip()
            for line in text.splitlines()
            if any(term in line.lower() for term in (
                "provider", "on_demand", "packing", "query", "propose",
                "evaluate_action", "decision", "maximum_candidates",
                "cumulative_probability",
            ))
        ][:240],
    })

def inspect_python(path:Path):
    text=path.read_text(encoding="utf-8")
    tree=ast.parse(text)
    imports=[]
    definitions=[]
    constants={}
    for node in tree.body:
        if isinstance(node,(ast.Import,ast.ImportFrom)):
            seg=ast.get_source_segment(text,node)
            if seg and any(t in seg.lower() for t in ("packing","rotamer","provider","bbdep")):
                imports.append(seg)
        elif isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef,ast.ClassDef)):
            seg=ast.get_source_segment(text,node) or ""
            name=node.name
            if any(t in (name+" "+seg[:1000]).lower() for t in (
                "provider","packing","query","decision","evidence","rotamer",
            )):
                if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
                    args=[a.arg for a in node.args.args]
                    kwonly=[a.arg for a in node.args.kwonlyargs]
                    signature={
                        "name":name,
                        "kind":"function",
                        "args":args,
                        "kwonlyargs":kwonly,
                        "source":seg,
                    }
                else:
                    methods=[]
                    for child in node.body:
                        if isinstance(child,(ast.FunctionDef,ast.AsyncFunctionDef)):
                            cseg=ast.get_source_segment(text,child) or ""
                            if any(t in (child.name+" "+cseg[:1000]).lower() for t in (
                                "provider","packing","query","decision","evidence","rotamer",
                                "__call__","evaluate","propose",
                            )):
                                methods.append({
                                    "name":child.name,
                                    "args":[a.arg for a in child.args.args],
                                    "kwonlyargs":[a.arg for a in child.args.kwonlyargs],
                                    "source":cseg,
                                })
                        if len(methods)>=30:
                            break
                    signature={
                        "name":name,
                        "kind":"class",
                        "methods":methods,
                        "source_header":"\n".join(seg.splitlines()[:40]),
                    }
                definitions.append(signature)
        elif isinstance(node,(ast.Assign,ast.AnnAssign)):
            names=[]
            val=None
            if isinstance(node,ast.Assign):
                names=[x.id for x in node.targets if isinstance(x,ast.Name)]
                val=node.value
            else:
                if isinstance(node.target,ast.Name):
                    names=[node.target.id]
                val=node.value
            if isinstance(val,ast.Constant) and isinstance(val.value,(str,int,float,bool,type(None))):
                for name in names:
                    if any(t in name.lower() for t in (
                        "provider","packing","candidate","probability","bbdep",
                    )):
                        constants[name]=val.value
    return {
        "path":str(path),
        "sha256":sha(path),
        "imports":imports,
        "constants":constants,
        "definitions":definitions,
    }

source_rows=[
    inspect_python(executor_path),
    inspect_python(cache_path),
    inspect_python(evidence_path),
    inspect_python(authority_path),
]

# Search the project for likely provider factories / constructors / query types.
search_hits=[]
for path in (project/"src/foldbindrl").rglob("*.py"):
    try:
        text=path.read_text(encoding="utf-8")
    except Exception:
        continue
    for lineno,line in enumerate(text.splitlines(),1):
        low=line.lower()
        if (
            ("provider" in low and any(t in low for t in ("def ","class ","=","import ")))
            or ("bbdep" in low and any(t in low for t in ("def ","class ","import ")))
            or ("on_demand" in low and any(t in low for t in ("provider","query","decision")))
        ):
            search_hits.append({
                "path":str(path.relative_to(project)),
                "lineno":lineno,
                "line":line.strip(),
            })
        if len(search_hits)>=500:
            break
    if len(search_hits)>=500:
        break

# Exact R5 authority values.
provider_id=None
provider_config=r5.get("provider_config")
actions=r5.get("actions")
if isinstance(actions,list) and actions:
    ids={x.get("provider_id") for x in actions if isinstance(x,dict)}
    if len(ids)==1:
        provider_id=next(iter(ids))

classification=(
    "EXACT_PROVIDER_ACQUISITION_CONTRACT_READY"
    if provider_id
    and provider_config=={
        "cumulative_probability":0.95,
        "maximum_candidates_per_amino_acid":8,
    }
    and len(search_hits)>0
    else "PROVIDER_ACQUISITION_CONTRACT_REQUIRES_FURTHER_SOURCE_RESOLUTION"
)

report={
    "stage":"120F30E_R9F_B0",
    "status":"PASS",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "r5_exact_provider_id":provider_id,
    "r5_exact_provider_config":provider_config,
    "r5_script_count":len(r5_script_rows),
    "r5_scripts":r5_script_rows,
    "source_contracts":source_rows,
    "provider_symbol_search_hit_count":len(search_hits),
    "provider_symbol_search_hits":search_hits,
    "fresh_roots":r9f.get("exact_fresh_roots"),
    "feasibility_train_root_overlap_count":
        r9f.get("feasibility_train_root_overlap_count"),
    "fresh_roots_with_both_label_classes_count":
        r9f.get("fresh_roots_with_both_label_classes_count"),
    "source_modified":False,
    "checkpoint_modified":False,
    "replay_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "training_started":False,
    "next_stage":"120F30E_R9F_B1_BUILD_BOUNDED_MULTIROOT_REAL_PROVIDER_CORPUS",
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",encoding="utf-8")

parts=[
    "F30E_R9F_B0 EXACT PROVIDER ACQUISITION CONTRACT",
    "="*118,
    "CLASSIFICATION="+classification,
    "R5_EXACT_PROVIDER_ID="+str(provider_id),
    "R5_EXACT_PROVIDER_CONFIG="+json.dumps(provider_config,sort_keys=True),
    "",
    "R5 INSTALLED SCRIPTS",
    "-"*118,
    json.dumps(r5_script_rows,ensure_ascii=False,sort_keys=True,indent=2),
    "",
    "PROVIDER SYMBOL SEARCH HITS",
    "-"*118,
    json.dumps(search_hits,ensure_ascii=False,sort_keys=True,indent=2),
]
for row in source_rows:
    parts += [
        "",
        "SOURCE CONTRACT: "+row["path"],
        "-"*118,
        json.dumps(row,ensure_ascii=False,sort_keys=True,indent=2),
    ]
details_path.write_text("\n".join(parts)+"\n",encoding="utf-8")

print("CLASSIFICATION="+classification)
print("R5_SCRIPT_COUNT="+str(len(r5_script_rows)))
print("R5_EXACT_PROVIDER_ID="+str(provider_id))
print("R5_EXACT_MAXIMUM_CANDIDATES_PER_AMINO_ACID="+str(provider_config.get("maximum_candidates_per_amino_acid") if isinstance(provider_config,dict) else None))
print("R5_EXACT_CUMULATIVE_PROBABILITY="+str(provider_config.get("cumulative_probability") if isinstance(provider_config,dict) else None))
print("PROVIDER_SYMBOL_SEARCH_HIT_COUNT="+str(len(search_hits)))
print("FEASIBILITY_TRAIN_ROOT_OVERLAP_COUNT="+str(r9f.get("feasibility_train_root_overlap_count")))
print("FRESH_ROOTS_WITH_BOTH_LABEL_CLASSES_COUNT="+str(r9f.get("fresh_roots_with_both_label_classes_count")))
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "R9F_B0_EXACT_PROVIDER_CONTRACT_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_B0_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "R5_SCRIPT_COUNT=$(getf r5_script_count)"
echo "R5_EXACT_PROVIDER_ID=$(getf r5_exact_provider_id)"
echo "R5_EXACT_PROVIDER_CONFIG=$(getf r5_exact_provider_config)"
echo "PROVIDER_SYMBOL_SEARCH_HIT_COUNT=$(getf provider_symbol_search_hit_count)"
echo "FEASIBILITY_TRAIN_ROOT_OVERLAP_COUNT=$(getf feasibility_train_root_overlap_count)"
echo "FRESH_ROOTS_WITH_BOTH_LABEL_CLASSES_COUNT=$(getf fresh_roots_with_both_label_classes_count)"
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
echo 'NEXT=120F30E_R9F_B1_BUILD_BOUNDED_MULTIROOT_REAL_PROVIDER_CORPUS'
