#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
OUTER="$TMP/121R0Y_search_miss.json"
RESULT="$TMP/121R1B_multistep_wave_canary.json"
SUMMARY="$TMP/121R1B_SUMMARY.txt"
R2_SUMMARY="$TMP/121R1B_R2_SUMMARY.txt"
LOG="$TMP/121R1B_R2_accept_cache_hit_model_identity_and_reaudit.log"
mkdir -p "$TMP"
exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R1B_R2_STATUS=FAIL\nRC=123282\nREASON=%s\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$R2_SUMMARY"; cat "$R2_SUMMARY"; exit 123; }
grep -qx 'STAGE_121R1B_R1_STATUS=PASS' "$TMP/121R1B_R1_SUMMARY.txt" || fail R1B_R1_NOT_PASS
[[ -s "$OUTER" ]] || fail SEARCH_RESULT_ABSENT

"$PYTHON" - "$PROJECT" "$OUTER" "$RESULT" <<'PY' || fail REAUDIT_FAILED
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); outer=json.load(open(sys.argv[2],encoding='utf-8'))
path=Path(str(outer.get('cache_path')))
if not path.is_file(): raise RuntimeError('search artifact absent')
search=json.load(open(path,encoding='utf-8')); results=search.get('results') or []
simulations=int(search.get('simulation_count_per_root',0))
if simulations!=12: raise RuntimeError(f'simulation count differs: {simulations}')
if not results or any(int(x.get('root_visit_count',0))!=simulations for x in results):
    raise RuntimeError('same-wave visit ledger differs')
requests=[r for x in results for r in (x.get('terminal_requests') or [])]
depths=[len(r.get('mutation_history') or []) for r in requests]
max_depth=max(depths,default=0); multi=sum(d>=2 for d in depths)
if max_depth<2 or multi<1: raise RuntimeError('no multi-mutation terminal path observed')

def identity_complete(provenance):
    return all(provenance.get(k) for k in (
        'input_fingerprint','packing_feature_fingerprint','policy_action_view_fingerprint'
    )) and isinstance(provenance.get('packing_features_current'),bool)

enriched_identity=0
for p in (project/'cache/adaptive_enriched_shadow_observations').glob('*/*.json'):
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    if identity_complete(v.get('provenance') or {}): enriched_identity+=1
hit_identity=0; valid_hit=0
for p in (project/'cache/adaptive_cache_hit_provenance').glob('*/*.json'):
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    if v.get('contract')!='adaptive-cache-hit-provenance-rebinding-v1': continue
    if v.get('physical_decision_recomputed') is False: valid_hit+=1
    if v.get('physical_decision_recomputed') is False and identity_complete(v.get('provenance') or {}):
        hit_identity+=1
identity_total=enriched_identity+hit_identity
if identity_total<1 or hit_identity<1: raise RuntimeError('model-input identity evidence absent from cache-hit receipts')
value={'status':'PASS','contract':'stage121r1b-background-multistep-wave-canary-v2',
 'root_count':len(results),'simulation_count_per_root':simulations,
 'total_simulation_count':int(search.get('total_simulation_count',0)),
 'terminal_request_count':len(requests),'maximum_terminal_mutation_depth':max_depth,
 'multi_mutation_terminal_request_count':multi,
 'enriched_model_input_identity_count':enriched_identity,
 'cache_hit_model_input_identity_count':hit_identity,
 'model_input_identity_evidence_count':identity_total,
 'valid_cache_hit_receipt_count':valid_hit,
 'same_wave_visit_accumulation_verified':True,
 'cache_hit_physical_recomputation_forbidden_verified':True,
 'terminal_evaluation_executed':False,'native_backup_executed':False,
 'model_and_checkpoint_changed':False,'training_resumed':False,
 'search_artifact':str(path),
 'next_stage':'121R1C_EXECUTE_END_TO_END_TERMINAL_MICROBATCH_AND_NATIVE_BACKUP'}
Path(sys.argv[3]).write_text(json.dumps(value,sort_keys=True)+'\n',encoding='utf-8')
print(json.dumps(value,sort_keys=True))
PY

eval "$("$PYTHON" - "$RESULT" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding='utf-8'))
for k in ('root_count','simulation_count_per_root','terminal_request_count','maximum_terminal_mutation_depth','multi_mutation_terminal_request_count','enriched_model_input_identity_count','cache_hit_model_input_identity_count','model_input_identity_evidence_count'):
 print(k.upper()+'='+str(v[k]))
PY
)"

cat >"$SUMMARY" <<EOF
STAGE_121R1B_STATUS=PASS
BACKGROUND_MULTISTEP_WAVE_CANARY_COMPLETE=true
ROOT_COUNT=$ROOT_COUNT
SIMULATION_COUNT_PER_ROOT=$SIMULATION_COUNT_PER_ROOT
TERMINAL_REQUEST_COUNT=$TERMINAL_REQUEST_COUNT
MAXIMUM_TERMINAL_MUTATION_DEPTH=$MAXIMUM_TERMINAL_MUTATION_DEPTH
MULTI_MUTATION_TERMINAL_REQUEST_COUNT=$MULTI_MUTATION_TERMINAL_REQUEST_COUNT
ENRICHED_MODEL_INPUT_IDENTITY_COUNT=$ENRICHED_MODEL_INPUT_IDENTITY_COUNT
CACHE_HIT_MODEL_INPUT_IDENTITY_COUNT=$CACHE_HIT_MODEL_INPUT_IDENTITY_COUNT
MODEL_INPUT_IDENTITY_EVIDENCE_COUNT=$MODEL_INPUT_IDENTITY_EVIDENCE_COUNT
SAME_WAVE_VISIT_ACCUMULATION_VERIFIED=true
CACHE_HIT_PHYSICAL_RECOMPUTATION_FORBIDDEN_VERIFIED=true
TERMINAL_EVALUATION_EXECUTED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R1C_EXECUTE_END_TO_END_TERMINAL_MICROBATCH_AND_NATIVE_BACKUP
RESULT=$RESULT
LOG=$LOG
EOF
cat >"$R2_SUMMARY" <<EOF
STAGE_121R1B_R2_STATUS=PASS
CACHE_HIT_MODEL_INPUT_IDENTITY_ACCEPTED=true
EXISTING_SEARCH_ARTIFACT_REUSED=true
GPU_SEARCH_REEXECUTED=false
MULTISTEP_WAVE_REAUDIT_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R1C_EXECUTE_END_TO_END_TERMINAL_MICROBATCH_AND_NATIVE_BACKUP
RESULT=$RESULT
LOG=$LOG
EOF
cat "$SUMMARY"; cat "$R2_SUMMARY"
