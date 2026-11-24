#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAMP=$(date +%Y%m%d_%H%M%S)
OUT="$PROJECT/outputs/diagnostics/120F30E_R9F_C3_R8C13_R46_R5B2_runtime_reference_classification_$STAMP"

mkdir -p "$OUT"

"$PYTHON" - "$PROJECT" > "$OUT/reference_classification.txt" 2>&1 <<'PY'
import pathlib, re, sys

P = pathlib.Path(sys.argv[1]).resolve()
old = "/public/ldx/x_proj/FoldBindRL"

roots = [
    P / "src",
    P / "scripts" / "run",
    P / "scripts" / "workers",
    P / "scripts" / "data",
    P / "configs",
]

runtime_hits=[]
diagnostic_hits=[]
comment_hits=[]

for root in roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        try:
            lines=path.read_text(
                encoding="utf-8",
                errors="ignore"
            ).splitlines()
        except Exception:
            continue

        for i,line in enumerate(lines,1):
            if old not in line:
                continue

            item=(str(path.relative_to(P)),i,line.strip())

            low=line.lower()

            if any(x in str(path).lower() for x in [
                "diagnostic",
                "test",
                "audit"
            ]):
                diagnostic_hits.append(item)
            elif (
                line.strip().startswith("#")
                or "example" in low
                or "histor" in low
            ):
                comment_hits.append(item)
            else:
                runtime_hits.append(item)

print(f"RUNTIME_REFERENCE_COUNT={len(runtime_hits)}")
for x in runtime_hits:
    print("RUNTIME_REF",x)

print(f"DIAGNOSTIC_REFERENCE_COUNT={len(diagnostic_hits)}")
for x in diagnostic_hits:
    print("DIAGNOSTIC_REF",x)

print(f"COMMENT_REFERENCE_COUNT={len(comment_hits)}")
for x in comment_hits:
    print("COMMENT_REF",x)

ready=len(runtime_hits)==0
print(f"FOLDBINDRL_NEXT_RUNTIME_ISOLATION_READY={str(ready).lower()}")

# Future resident artifacts contract
paths=[
    P/"cache"/"boltz2",
    P/"outputs"/"cache"/"boltz2_resident",
    P/"outputs"/"runs",
]

for p in paths:
    print(f"PROJECT_LOCAL_PATH={p}")
    print(f"PROJECT_LOCAL_PATH_EXISTS={str(p.exists()).lower()}")

print("OLD_PROJECT_CACHE_LINK_FORBIDDEN=true")
print("OLD_PROJECT_RESULT_LINK_FORBIDDEN=true")
print("OLD_PROJECT_DATA_BINDING_FORBIDDEN=true")
PY

echo "===== BOLTZ API DECISION ====="

if [ -f "$PROJECT/outputs/diagnostics/120F30E_R9F_C3_R8C13_R46_R5B1"*"/boltz_predict_source_excerpt.py" ]; then
    echo "BOLTZ_SOURCE_EXCERPT_ALREADY_AVAILABLE=true"
else
    echo "BOLTZ_SOURCE_EXCERPT_ALREADY_AVAILABLE=false"
fi

echo "AUDIT_MODE=READ_ONLY"
echo "SOURCE_MODIFIED=false"
echo "CACHE_MODIFIED=false"
echo "GPU_USED=false"

grep -E \
'^(RUNTIME_REFERENCE_COUNT|DIAGNOSTIC_REFERENCE_COUNT|COMMENT_REFERENCE_COUNT|FOLDBINDRL_NEXT_RUNTIME_ISOLATION_READY|OLD_PROJECT_CACHE_LINK_FORBIDDEN|OLD_PROJECT_RESULT_LINK_FORBIDDEN)' \
"$OUT/reference_classification.txt" || true

echo "REPORT_DIR=$OUT"
