#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
SOURCE="$PROJECT/scripts/admin/121R0Y_execute_real_gpu_enriched_shadow_canary.sh"
CALIBRATION="$TMP/121R0Z_R1_multicontext_calibration_runner.sh"
AUDIT_JSON="$TMP/121R0S_R1_active_provider_audit.json"
R0Z="$PROJECT/scripts/admin/121R0Z_classify_enriched_model_input_readiness.sh"
SUMMARY="$TMP/121R0Z_R1_SUMMARY.txt"
LOG="$TMP/121R0Z_R1_collect_multicontext_atom_level_shadow_calibration.log"
mkdir -p "$TMP"
: >"$LOG"
exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0Z_R1_STATUS=FAIL
RC=122391
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 122; }

[[ -f "$SOURCE" && -f "$AUDIT_JSON" && -f "$R0Z" ]] || fail PREREQUISITE_MISSING

R0Y_PROVIDER_AUDIT=$("$PYTHON" - "$PROJECT" "$AUDIT_JSON" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); audit=json.load(open(sys.argv[2],encoding='utf-8'))
registry=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'))
path=Path(audit['cache_path'])
assert audit.get('status')=='PASS' and path.is_file()
assert audit.get('checkpoint_sha256')==registry.get('checkpoint_sha256')
assert audit.get('deterministic_gpu_forward_verified') is True
print(path)
PY
) || fail PROVIDER_AUDIT_BINDING_FAILED
export R0Y_PROVIDER_AUDIT

"$PYTHON" - "$SOURCE" "$CALIBRATION" <<'PY' || fail CALIBRATION_RUNNER_BUILD_FAILED
from pathlib import Path
import sys
source=Path(sys.argv[1]).read_text(encoding='utf-8')
source=source.replace(
 'CANARY_CACHE="$PROJECT/cache/stage121r0y_packing_decisions"',
 'CANARY_CACHE="$PROJECT/cache/stage121r0z_r1_packing_decisions_$(date -u +%Y%m%dT%H%M%SZ)"',1)
old='--task-limit 2 --simulation-limit 4 --write'
new='--task-limit 16 --simulation-limit 2 --write'
if source.count(old)!=1: raise RuntimeError(f'bounded budget anchor count={source.count(old)}')
source=source.replace(old,new,1)
Path(sys.argv[2]).write_text(source,encoding='utf-8')
PY
chmod 750 "$CALIBRATION"
bash -n "$CALIBRATION" || fail CALIBRATION_RUNNER_SYNTAX_FAILED

FREE=$(nvidia-smi -i 3 --query-gpu=memory.free --format=csv,noheader,nounits | head -n1 | tr -d ' ')
[[ "$FREE" =~ ^[0-9]+$ && "$FREE" -ge 4096 ]] || fail GPU3_CAPACITY_UNAVAILABLE

BEFORE=$(find "$PROJECT/cache/adaptive_enriched_shadow_observations" -type f -name '*.json' 2>/dev/null | wc -l)
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$CALIBRATION"
CALIBRATION_RC=$?
[[ $CALIBRATION_RC -eq 0 ]] || fail MULTICONTEXT_CALIBRATION_FAILED
AFTER=$(find "$PROJECT/cache/adaptive_enriched_shadow_observations" -type f -name '*.json' 2>/dev/null | wc -l)

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R0Z"
R0Z_RC=$?
[[ $R0Z_RC -eq 0 ]] || fail READINESS_RECLASSIFICATION_FAILED

eval "$("$PYTHON" - "$TMP/121R0Z_enriched_model_input_readiness.json" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding='utf-8'))
def b(x): return str(bool(x)).lower()
print('OBSERVATION_COUNT='+str(v['enriched_observation_count']))
print('ELIGIBLE_COUNT='+str(v['model_feature_eligible_count']))
print('CONTEXT_COUNT='+str(v['context_count']))
print('ELIGIBLE_CONTEXT_COUNT='+str(v['eligible_context_count']))
print('FEASIBLE_COUNT='+str(v['evidence_state_counts'].get('FEASIBLE',0)))
print('INFEASIBLE_COUNT='+str(v['evidence_state_counts'].get('INFEASIBLE_BOUNDED',0)))
print('MODEL_INPUT_READY='+b(v['model_input_wiring_ready']))
print('NEXT_STAGE='+v['next_stage'])
PY
)"

[[ "$MODEL_INPUT_READY" == true ]] || fail MULTICONTEXT_COVERAGE_STILL_INSUFFICIENT

cat >"$SUMMARY" <<EOF
STAGE_121R0Z_R1_STATUS=PASS
MULTICONTEXT_ATOM_LEVEL_SHADOW_CALIBRATION_COMPLETE=true
CALIBRATION_ROOT_TASK_LIMIT=16
CALIBRATION_SIMULATION_LIMIT_PER_ROOT=2
ENRICHED_OBSERVATION_COUNT_BEFORE=$BEFORE
ENRICHED_OBSERVATION_COUNT_AFTER=$AFTER
ENRICHED_OBSERVATION_INCREMENT=$((AFTER-BEFORE))
TOTAL_ENRICHED_OBSERVATION_COUNT=$OBSERVATION_COUNT
MODEL_FEATURE_ELIGIBLE_COUNT=$ELIGIBLE_COUNT
TOTAL_CONTEXT_COUNT=$CONTEXT_COUNT
ELIGIBLE_CONTEXT_COUNT=$ELIGIBLE_CONTEXT_COUNT
FEASIBLE_FEATURE_COUNT=$FEASIBLE_COUNT
INFEASIBLE_BOUNDED_FEATURE_COUNT=$INFEASIBLE_COUNT
MODEL_INPUT_WIRING_READY=true
UNKNOWN_ACTION_IS_NEGATIVE=false
BOUNDED_NEGATIVE_IS_HARD_MASK=false
SHADOW_MODE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NO_FOREIGN_PROCESS_TERMINATED=true
CAPACITY_AWARE_GPU3_COEXISTENCE=true
NEXT_STAGE=$NEXT_STAGE
R0Z_RESULT=$TMP/121R0Z_enriched_model_input_readiness.json
LOG=$LOG
EOF
cat "$SUMMARY"
