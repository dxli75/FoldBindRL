#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R31_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_${STAMP}"
mkdir -p "$OUT"

REPORT="$OUT/r31_r1_rejection_multistep_audit.json"

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$REPORT" <<'PY'
import json, pathlib, hashlib, os, sys, ast

project=pathlib.Path(sys.argv[1])
report=pathlib.Path(sys.argv[2])

if os.environ.get("CUDA_VISIBLE_DEVICES",""):
    raise RuntimeError("GPU must remain hidden")

def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

def scan(terms):
    out=[]
    for base in [project/"src", project/"scripts"]:
        if not base.exists():
            continue
        for p in base.rglob("*.py"):
            try:
                text=p.read_text(encoding="utf-8",errors="ignore")
                ast.parse(text)
            except Exception:
                continue
            hit=[x for x in terms if x in text]
            if hit:
                out.append({"path":str(p),"sha256":sha(p),"hits":hit})
    return out

result={
 "contract":"r31-r1-rejection-provenance-and-multistep-audit-v1",
 "classification":"READ_ONLY_PROVENANCE_AND_MCTS_DEPTH_AUDIT",
 "checks":{
   "gpu_hidden":True,
   "mcts_executed":False,
   "training_started":False,
   "source_modified":False
 },
 "packing_provenance_search":scan([
   "provider_evaluated",
   "provider_rejected_actions",
   "decision_reason",
   "on_demand",
   "packing_frontier_exhausted",
   "PROVIDER_REJECTED"
 ]),
 "mcts_depth_search":scan([
   "mutation_history",
   "remaining_budget",
   "maximum_branching",
   "expand",
   "terminal"
 ]),
 "cache_miss_search":scan([
   "CACHE_MISS",
   "cache miss",
   "not found"
 ]),
 "next_action":"AUDIT_RESULT_REQUIRED_BEFORE_ANY_MCTS_OR_RL_CHANGE"
}

report.write_text(json.dumps(result,indent=2,sort_keys=True),encoding="utf-8")
print(json.dumps(result,indent=2,sort_keys=True))
PY

echo "REPORT=$REPORT"
