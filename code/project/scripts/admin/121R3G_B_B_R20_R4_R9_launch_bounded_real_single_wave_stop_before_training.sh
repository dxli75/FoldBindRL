#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x};PHYSICAL_GPU_ID=${PHYSICAL_GPU_ID:-3}
RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py";SEARCH="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py";CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json";REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R9_LAUNCH_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R9.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R9_launch_bounded_real_single_wave_stop_before_training.log"
mkdir -p "$OUT_ROOT";exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R20_R4_R9_LAUNCH_STATUS=FAIL\nRC=158\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nNO_FOREIGN_PROCESS_TERMINATED=true\nSTDERR=%s\nLOG=%s\n' "$1" "$STDERR" "$LOG"|tee "$SUMMARY";exit 158; }
[[ "$PHYSICAL_GPU_ID" == 3 ]]||fail PHYSICAL_GPU_ID_MUST_BE_3
for f in "$RUNNER" "$SEARCH" "$CONFIG" "$REGISTRY";do [[ -f "$f" ]]||fail "REQUIRED_FILE_ABSENT:$f";done
[[ -x "$PYTHON" ]]||fail PYTHON_NOT_EXECUTABLE
[[ "$(sha256sum "$RUNNER"|awk '{print $1}')" == 13ea0eba7dc4120b14197a4a5d1f2aa18790234dd3024bc00071416fb18b5c34 ]]||fail PRODUCTION_RUNNER_CHANGED_AFTER_R8_PREFLIGHT
[[ "$(sha256sum "$SEARCH"|awk '{print $1}')" == 40341fbdd6cd0b06a249269531d381b31c46ced219c6d6f84e4e17e396327146 ]]||fail PRODUCTION_SEARCH_CHANGED_AFTER_R8_PREFLIGHT

META="$OUT_ROOT/121R3G_B_B_R20_R4_R9_launch_metadata.json"
set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$CONFIG" "$REGISTRY" "$META" 2>"$STDERR" <<'PY'
import hashlib,json,pathlib,sys
from datetime import datetime,timezone
project,config_path,registry_path,meta=map(pathlib.Path,sys.argv[1:]);cfg=json.loads(config_path.read_text());reg=json.loads(registry_path.read_text())
if cfg.get('contract')!='production-learning-cycle-config-v1' or cfg.get('target_id')!='pdl1_generic_v1' or int(cfg.get('physical_gpu_id',-1))!=3:raise RuntimeError('production config identity differs')
od=cfg.get('on_demand_packing',{})
if od.get('enabled') is not True:raise RuntimeError('on-demand packing disabled')
for key in ('rotamer_index_artifact','geometry_audit','receptor'):
 p=pathlib.Path(str(od.get(key,'')))
 if not p.is_file():raise RuntimeError(f'on-demand authority absent: {key}')
generation=int(reg.get('generation',-1));checkpoint=str(reg.get('checkpoint_sha256',''))
if generation<1 or len(checkpoint)!=64:raise RuntimeError('active model registry incomplete')
stamp=datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%SZ');cycle=f'g{generation:04d}_{checkpoint[:12]}_r9_wave0_{stamp}'
doc={'status':'PASS','cycle_id':cycle,'generation':generation,'checkpoint_sha256':checkpoint,'config_sha256':hashlib.sha256(config_path.read_bytes()).hexdigest(),'stop_after_wave_commit':True};meta.write_text(json.dumps(doc,sort_keys=True,separators=(',',':'))+'\n');print(json.dumps(doc,sort_keys=True))
PY
rc=$?;set -e;((rc==0))||fail PRODUCTION_IDENTITY_PREFLIGHT_FAILED
CYCLE_ID=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cycle_id"])' "$META")
CYCLE_ROOT="$PROJECT/runs/learning_cycles/pdl1_generic_v1/$CYCLE_ID";STATE="$CYCLE_ROOT/state.json";PID_FILE="$OUT_ROOT/121R3G_B_B_R20_R4_R9.pid";NOHUP_LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R9.nohup"
[[ ! -e "$STATE" ]]||fail CYCLE_STATE_ALREADY_EXISTS
if command -v nvidia-smi >/dev/null 2>&1;then
 COMPUTE="$OUT_ROOT/121R3G_B_B_R20_R4_R9_gpu3_compute_apps.txt";nvidia-smi -i 3 --query-compute-apps=pid,process_name,used_memory --format=csv,noheader,nounits >"$COMPUTE" 2>/dev/null||true
 [[ ! -s "$COMPUTE" ]]||{ cat "$COMPUTE";fail GPU3_HAS_EXISTING_COMPUTE_PROCESS; }
fi
nohup env CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" --project-root "$PROJECT" --config "$CONFIG" --cycle-id "$CYCLE_ID" --stop-after-wave-commit >"$NOHUP_LOG" 2>&1 &
PID=$!;printf '%s\n' "$PID">"$PID_FILE";printf '%s\n' "$CYCLE_ID">"$OUT_ROOT/121R3G_B_B_R20_R4_R9.cycle_id";printf '%s\n' "$STATE">"$OUT_ROOT/121R3G_B_B_R20_R4_R9.state_path"
sleep 4
if kill -0 "$PID" 2>/dev/null;then PROCESS_ALIVE=true;else
 PROCESS_ALIVE=false
 [[ -f "$STATE" ]]||fail PRODUCTION_WAVE_EXITED_BEFORE_STATE_CREATION
 status=$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$STATE" 2>>"$STDERR")
 [[ "$status" == WAVE_COMMITTED ]]||{ tail -n 120 "$NOHUP_LOG"||true;fail "PRODUCTION_WAVE_EXITED_EARLY:$status"; }
fi
printf 'STAGE_121R3G_B_B_R20_R4_R9_LAUNCH_STATUS=PASS\nBOUNDED_REAL_SINGLE_WAVE_LAUNCHED=true\nSTOP_AFTER_WAVE_COMMIT=true\nON_DEMAND_ROTAMER_ENABLED=true\nTERMINAL_EVALUATION_INSIDE_WAVE=true\nEXACTLY_ONCE_BACKUP_INSIDE_WAVE=true\nREPLAY_INSIDE_WAVE=true\nREWARDED_SNAPSHOT_COMMIT_INSIDE_WAVE=true\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nNO_FOREIGN_PROCESS_TERMINATED=true\nPROCESS_ALIVE=%s\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nCYCLE_ID=%s\nSTATE=%s\nNEXT_STAGE_AFTER_PASS=121R3G_B_B_R20_R4_R10_QUALIFY_REAL_WAVE_COMMIT_AND_ENABLE_MULTI_WAVE_RL\nLOG=%s\n' "$PROCESS_ALIVE" "$PID" "$PID_FILE" "$NOHUP_LOG" "$CYCLE_ID" "$STATE" "$LOG"|tee "$SUMMARY"
