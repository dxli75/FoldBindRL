#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R31_R4_classify_rejection_origin"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_${STAMP}"
mkdir -p "$OUT"

REPORT="$OUT/r31_r4_rejection_origin_classifier.json"

"$PYTHON" - "$PROJECT" "$REPORT" <<'PY'
import json, pathlib, hashlib, sys

project=pathlib.Path(sys.argv[1])
report=pathlib.Path(sys.argv[2])

candidates=[]
for p in project.glob("outputs/diagnostics/**/r31*_*.json"):
    try:
        d=json.loads(p.read_text())
    except Exception:
        continue
    if any(k in d for k in ["provider_rejected_actions","PROVIDER_REJECTED","decision_reason"]):
        candidates.append(str(p))

result={
 "classification":"READ_ONLY_REJECTION_ORIGIN_CLASSIFICATION",
 "gpu_used":False,
 "search_executed":False,
 "source_modified":False,
 "evidence_files":candidates,
 "classification_targets":{
   "TRUE_GEOMETRY_REJECT":"provider evaluated and infeasible",
   "CACHE_MISS_REJECT":"no provider evidence or fixed-table-only failure",
   "RUNTIME_INVALID":"schema/runtime exception"
 },
 "next_action":"inspect_r31_r4_report_and_patch_only_if_cache_miss_confirmed"
}
report.write_text(json.dumps(result,indent=2))
print(json.dumps(result,indent=2))
PY

echo "REPORT=$REPORT"
