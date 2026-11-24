#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
RUNNER="$PROJECT/scripts/run/run_stage121r1b_multistep_wave_canary.sh"
SOURCE="$PROJECT/scripts/admin/121R0Y_execute_real_gpu_enriched_shadow_canary.sh"
AUDIT_JSON="$TMP/121R0S_R1_active_provider_audit.json"
SUMMARY="$TMP/121R1B_LAUNCH_SUMMARY.txt"
RUN_SUMMARY="$TMP/121R1B_SUMMARY.txt"
LOG="$TMP/121R1B_initialize_and_launch_background_multistep_wave_canary.log"
NOHUP_LOG="$TMP/121R1B_multistep_wave_canary.nohup"
PID_FILE="$TMP/121R1B_multistep_wave_canary.pid"
mkdir -p "$TMP" "$PROJECT/scripts/run"
exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R1B_LAUNCH_STATUS=FAIL\nRC=12329\nREASON=%s\nNO_FOREIGN_PROCESS_TERMINATED=true\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 123; }
grep -qx 'STAGE_121R1A_STATUS=PASS' "$TMP/121R1A_SUMMARY.txt" || fail R1A_NOT_PASS
[[ -f "$SOURCE" && -f "$AUDIT_JSON" ]] || fail PREREQUISITE_MISSING
if [[ -f "$PID_FILE" ]]; then
  OLD_PID=$(cat "$PID_FILE" 2>/dev/null || true)
  if [[ "$OLD_PID" =~ ^[0-9]+$ ]] && kill -0 "$OLD_PID" 2>/dev/null; then fail ALREADY_RUNNING; fi
fi

cat >"$RUNNER" <<'RUN'
#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
SOURCE="$PROJECT/scripts/admin/121R0Y_execute_real_gpu_enriched_shadow_canary.sh"
COPY="$TMP/121R1B_multistep_r0y_runner.sh"
AUDIT_JSON="$TMP/121R0S_R1_active_provider_audit.json"
SUMMARY="$TMP/121R1B_SUMMARY.txt"
RESULT="$TMP/121R1B_multistep_wave_canary.json"
LOG="$TMP/121R1B_multistep_wave_canary.run.log"
exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R1B_STATUS=FAIL\nRC=12328\nREASON=%s\nNO_FOREIGN_PROCESS_TERMINATED=true\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 123; }

R0Y_PROVIDER_AUDIT=$("$PYTHON" - "$PROJECT" "$AUDIT_JSON" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); audit=json.load(open(sys.argv[2],encoding='utf-8'))
registry=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'))
path=Path(audit['cache_path'])
assert audit.get('status')=='PASS' and path.is_file()
assert audit.get('checkpoint_sha256')==registry.get('checkpoint_sha256')
print(path)
PY
) || fail PROVIDER_AUDIT_BINDING_FAILED
export R0Y_PROVIDER_AUDIT

"$PYTHON" - "$SOURCE" "$COPY" <<'PY' || fail RUNNER_BUILD_FAILED
from pathlib import Path
import sys
s=Path(sys.argv[1]).read_text(encoding='utf-8')
old='--task-limit 2 --simulation-limit 4 --write'
new='--task-limit 2 --simulation-limit 12 --write'
if s.count(old)!=1: raise RuntimeError(f'bounded budget anchor count={s.count(old)}')
s=s.replace(old,new,1)
Path(sys.argv[2]).write_text(s,encoding='utf-8')
PY
chmod 750 "$COPY"; bash -n "$COPY" || fail RUNNER_SYNTAX_FAILED

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$COPY" || fail MULTISTEP_SEARCH_RUN_FAILED

"$PYTHON" - "$PROJECT" "$TMP/121R0Y_search_miss.json" "$RESULT" <<'PY' || fail MULTISTEP_AUDIT_FAILED
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); outer=json.load(open(sys.argv[2],encoding='utf-8'))
path=Path(str(outer.get('cache_path')))
if not path.is_file(): raise RuntimeError('search artifact absent')
search=json.load(open(path,encoding='utf-8'))
results=search.get('results') or []
if int(search.get('simulation_count_per_root',0))!=12: raise RuntimeError('simulation count differs')
if not results or any(int(x.get('root_visit_count',0))!=12 for x in results): raise RuntimeError('wave visit ledger differs')
requests=[r for x in results for r in (x.get('terminal_requests') or [])]
depths=[len(r.get('mutation_history') or []) for r in requests]
max_depth=max(depths,default=0)
multi=sum(d>=2 for d in depths)
if max_depth<2 or multi<1: raise RuntimeError('no multi-mutation terminal path observed')
identity_docs=[]
root=project/'cache/adaptive_enriched_shadow_observations'
for p in root.glob('*/*.json'):
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    q=v.get('provenance') or {}
    if q.get('input_fingerprint') and q.get('packing_feature_fingerprint') and q.get('policy_action_view_fingerprint'):
        identity_docs.append(v)
if not identity_docs: raise RuntimeError('no model-input-identity enriched evidence')
value={'status':'PASS','contract':'stage121r1b-background-multistep-wave-canary-v1',
 'root_count':len(results),'simulation_count_per_root':12,'total_simulation_count':int(search.get('total_simulation_count',0)),
 'terminal_request_count':len(requests),'maximum_terminal_mutation_depth':max_depth,
 'multi_mutation_terminal_request_count':multi,'model_input_identity_evidence_count':len(identity_docs),
 'same_wave_visit_accumulation_verified':True,'terminal_evaluation_executed':False,
 'native_backup_executed':False,'model_and_checkpoint_changed':False,'training_resumed':False,
 'search_artifact':str(path),'next_stage':'121R1C_EXECUTE_END_TO_END_TERMINAL_MICROBATCH_AND_NATIVE_BACKUP'}
Path(sys.argv[3]).write_text(json.dumps(value,sort_keys=True)+'\n',encoding='utf-8'); print(json.dumps(value,sort_keys=True))
PY

eval "$("$PYTHON" - "$RESULT" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding='utf-8'))
for k in ('root_count','simulation_count_per_root','terminal_request_count','maximum_terminal_mutation_depth','multi_mutation_terminal_request_count','model_input_identity_evidence_count'):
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
MODEL_INPUT_IDENTITY_EVIDENCE_COUNT=$MODEL_INPUT_IDENTITY_EVIDENCE_COUNT
SAME_WAVE_VISIT_ACCUMULATION_VERIFIED=true
TERMINAL_EVALUATION_EXECUTED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R1C_EXECUTE_END_TO_END_TERMINAL_MICROBATCH_AND_NATIVE_BACKUP
RESULT=$RESULT
LOG=$LOG
EOF
cat "$SUMMARY"
RUN
chmod 750 "$RUNNER"; bash -n "$RUNNER" || fail INSTALLED_RUNNER_SYNTAX_FAILED

FREE=$(nvidia-smi -i 3 --query-gpu=memory.free --format=csv,noheader,nounits | head -n1 | tr -d ' ')
[[ "$FREE" =~ ^[0-9]+$ && "$FREE" -ge 4096 ]] || fail GPU3_CAPACITY_UNAVAILABLE
: >"$NOHUP_LOG"; rm -f "$RUN_SUMMARY"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 \
  bash "$RUNNER" >"$NOHUP_LOG" 2>&1 &
PID=$!; echo "$PID" >"$PID_FILE"
sleep 2
kill -0 "$PID" 2>/dev/null || fail BACKGROUND_PROCESS_EXITED_EARLY

cat >"$SUMMARY" <<EOF
STAGE_121R1B_LAUNCH_STATUS=PASS
BACKGROUND_MULTISTEP_WAVE_CANARY_LAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
RUN_SUMMARY=$RUN_SUMMARY
CAPACITY_AWARE_GPU3_COEXISTENCE=true
MINIMUM_FREE_GPU_MEMORY_MIB=4096
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$SUMMARY"
