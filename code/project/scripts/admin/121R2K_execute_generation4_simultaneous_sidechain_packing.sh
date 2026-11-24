#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
DIRECTIONAL="$PROJECT/cache/directional_rotamer_geometry/79c164990b2434cbfaffc05a8cb08f4dffa2d0a9724212ff984aeb834bcca4f1.json"
RESULT="$TMP_ROOT/121R2K_generation4_simultaneous_sidechain_packing.json"
STDERR="$TMP_ROOT/121R2K_generation4_simultaneous_sidechain_packing.stderr"
SUMMARY="$TMP_ROOT/121R2K_SUMMARY.txt"
LOG="$TMP_ROOT/121R2K_execute_generation4_simultaneous_sidechain_packing.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2K_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "RESULT=$RESULT"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

test -f "$PYTHON" || fail 137 "PYTHON_MISSING"
test -f "$DIRECTIONAL" || fail 137 "DIRECTIONAL_ARTIFACT_MISSING"

PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/pack_simultaneous_sidechains.py" \
  --project-root "$PROJECT" --directional-artifact "$DIRECTIONAL" \
  --hard-clash-distance 1.80 --minimum-packed-positions 2 \
  --maximum-candidates-per-position 12 --solution-limit-per-context 16 \
  --search-node-limit-per-context 500000 --output-context-limit 32 --write \
  >"$RESULT" 2>"$STDERR" || fail 137 "SIMULTANEOUS_PACKING_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))
if v.get("status")!="PASS" or not v.get("roundtrip_verified"): raise RuntimeError("packing result failed audit")
lines=["STAGE_121R2K_STATUS=PASS","GENERATION4_SIMULTANEOUS_SIDECHAIN_PACKING_COMPLETE=true",f"SOURCE_CONTEXT_COUNT={v['source_context_count']}",f"SOURCE_CANDIDATE_COUNT={v['source_candidate_count']}",f"EVALUATED_CROSS_POSITION_PAIR_COUNT={v['evaluated_cross_position_pair_count']}",f"COMPATIBLE_PAIR_COUNT={v['compatible_pair_count']}",f"CONFLICT_PAIR_COUNT={v['conflict_pair_count']}",f"PACKABLE_CONTEXT_COUNT={v['packable_context_count']}",f"SELECTED_CONTEXT_COUNT={v['selected_context_count']}",f"BEST_PACKED_POSITION_COUNT_MINIMUM={v['best_packed_position_count_minimum']}",f"BEST_PACKED_POSITION_COUNT_MEDIAN={v['best_packed_position_count_median']}",f"BEST_PACKED_POSITION_COUNT_MAXIMUM={v['best_packed_position_count_maximum']}",f"PRODUCTION_ROTAMER_FEASIBILITY_READY={str(v['production_rotamer_feasibility_ready']).lower()}",f"PACKING_ARTIFACT={v['cache_path']}",f"PACKING_ARTIFACT_SHA256={v['artifact_sha256']}","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false","NEXT_STAGE=121R2L_BUILD_GENERATION4_ROTAMER_VERIFIED_CONTEXTS"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n")
print("\n".join(lines))
PY

cat "$SUMMARY"
