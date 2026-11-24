#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R31_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_rejection_evidence_and_depth_trace_${STAMP}"
mkdir -p "$OUT"

REPORT="$OUT/r31_r2_rejection_evidence_depth_trace.json"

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

if os.environ.get("CUDA_VISIBLE_DEVICES", ""):
    raise RuntimeError("GPU must remain hidden")

def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()

def scan_files(terms):
    hits=[]
    for base in [project/"src", project/"scripts"]:
        if not base.exists():
            continue
        for p in base.rglob("*.py"):
            try:
                text=p.read_text(encoding="utf-8", errors="ignore")
                ast.parse(text)
            except Exception:
                continue
            matched=[t for t in terms if t in text]
            if matched:
                hits.append({
                    "path":str(p),
                    "sha256":sha(p),
                    "matched_terms":matched
                })
    return hits

result={
    "contract":"r46-r14-r31-r2-rejection-evidence-and-depth-trace-audit-v1",
    "classification":"READ_ONLY_REJECTION_EVIDENCE_AND_MCTS_DEPTH_TRACE",
    "checks":{
        "gpu_hidden":True,
        "mcts_executed":False,
        "terminal_executed":False,
        "training_started":False,
        "source_modified":False
    },
    "rejection_evidence_targets":scan_files([
        "provider_evidence",
        "provider_evaluated",
        "decision_reason",
        "evaluated_candidate_count",
        "PROVIDER_REJECTED",
        "provider_rejected_actions",
        "packing_fingerprints"
    ]),
    "packing_backend_targets":scan_files([
        "on_demand_rotamer",
        "simultaneous_packing",
        "rotamer",
        "geometry"
    ]),
    "mcts_depth_targets":scan_files([
        "mutation_history",
        "remaining_budget",
        "maximum_branching",
        "expand(",
        "terminal_candidate"
    ]),
    "required_next_step":
        "R31_R3_BUILD_EXACT_WAVE4_REJECTION_PROVENANCE_READER_AND_DEPTH_TRACE"
}

report.write_text(json.dumps(result, indent=2, sort_keys=True), encoding="utf-8")
print(json.dumps(result, indent=2, sort_keys=True))
PY

echo "REPORT=$REPORT"
