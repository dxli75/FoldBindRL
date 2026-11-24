#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R31_R3"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_rejection_provenance_${STAMP}"
mkdir -p "$OUT"

REPORT="$OUT/r31_r3_exact_rejection_provenance.json"
DETAILS="$OUT/r31_r3_details.txt"

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$REPORT" <<'PY'
from __future__ import annotations
import json
import pathlib
import hashlib
import ast
import os
import sys

project = pathlib.Path(sys.argv[1])
report = pathlib.Path(sys.argv[2])

if os.environ.get("CUDA_VISIBLE_DEVICES",""):
    raise RuntimeError("GPU must remain hidden")

def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

def scan_exact():
    targets=[]
    for base in [project/"cache", project/"outputs"]:
        if not base.exists():
            continue
        for p in base.rglob("*.json"):
            try:
                text=p.read_text(encoding="utf-8",errors="ignore")
            except Exception:
                continue
            keys=[
                "provider_evaluated",
                "decision_reason",
                "PROVIDER_REJECTED",
                "evaluated_candidate_count",
                "provider_rejected_actions",
                "packing_fingerprints",
            ]
            hit=[k for k in keys if k in text]
            if hit:
                targets.append({
                    "path":str(p),
                    "sha256":sha(p),
                    "matched_keys":hit
                })
    return targets

def scan_depth():
    hits=[]
    for base in [project/"src/foldbindrl/mcts"]:
        if not base.exists():
            continue
        for p in base.rglob("*.py"):
            text=p.read_text(encoding="utf-8",errors="ignore")
            if any(x in text for x in [
                "mutation_history",
                "remaining_budget",
                "maximum_branching",
                "terminal_candidate"
            ]):
                hits.append({
                    "path":str(p),
                    "sha256":sha(p)
                })
    return hits

result={
    "contract":"r46-r14-r31-r3-exact-rejection-provenance-v1",
    "classification":"READ_ONLY_WAVE4_REJECTION_PROVENANCE_AND_DEPTH_TRACE",
    "checks":{
        "gpu_hidden":True,
        "mcts_executed":False,
        "terminal_execution":False,
        "training_started":False,
        "source_modified":False
    },
    "exact_rejection_artifact_candidates":scan_exact(),
    "mcts_depth_files":scan_depth(),
    "analysis_goal":{
        "classify_rejections":[
            "TRUE_GEOMETRY_REJECT",
            "CACHE_MISS_REJECT",
            "RUNTIME_INVALID"
        ],
        "trace_depth":[
            "mutation_depth",
            "wave_depth",
            "terminal_depth"
        ]
    },
    "next_action":
        "R31_R4_BUILD_CLASSIFIER_IF_EXACT_EVIDENCE_FOUND"
}

report.write_text(json.dumps(result,indent=2,sort_keys=True),encoding="utf-8")
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" -m py_compile "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py" \
"$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"

echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
