#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" BPY="${BOLTZ_PY:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}" BOLTZ="${BOLTZ:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz}" BCACHE="${BOLTZ_CACHE:-/public/ldx/x_proj/FoldBindRL/cache/boltz2}" GPU="${PHYSICAL_GPU_ID:-3}" MIN="${BOLTZ2_MIN_FREE_MIB:-12000}" T=/tmp/a_x
 local SHA=b281a00cdace696cb5e1cc2d4756f0d40cd1798e8a8c65fb77dc2ad9f0dae841 WP="$P/cache/boltz2_complex_workplans/b281a00cdace696cb5e1cc2d4756f0d40cd1798e8a8c65fb77dc2ad9f0dae841.json" RUNNER="$P/scripts/run/run_boltz2_complex_workplan.py" RESULT="$T/121R2Z_wave0_boltz2_run.json" STDERR="$T/121R2Z_wave0_boltz2_run.stderr" SUMMARY="$T/121R2Z_SUMMARY.txt" LAUNCH="$T/121R2Z_LAUNCH_SUMMARY.txt" NOHUP="$T/121R2Z_wave0_boltz2.nohup" PIDFILE="$T/121R2Z_wave0_boltz2.pid" WORK="$T/121R2Z_boltz2_work" LOG="$T/121R2Z_initialize_and_launch_wave0_boltz2_complex_evaluation.log"
 mkdir -p "$WORK";:>"$LOG";:>"$STDERR"
 for x in "$PY" "$BPY" "$BOLTZ" "$WP" "$RUNNER" "$BCACHE";do [ -e "$x" ]||{ printf 'STAGE_121R2Z_LAUNCH_STATUS=FAIL\nRC=145\nREASON=MISSING:%s\n' "$x"|tee "$LAUNCH";return 145;};done
 local actual free;actual="$(sha256sum "$WP"|awk '{print $1}')";[ "$actual" = "$SHA" ]||{ printf 'STAGE_121R2Z_LAUNCH_STATUS=FAIL\nRC=145\nREASON=WORKPLAN_SHA256_DIFFERS\n'|tee "$LAUNCH";return 145;}
 free="$(nvidia-smi -i "$GPU" --query-gpu=memory.free --format=csv,noheader,nounits 2>>"$LOG"|head -n1|tr -d '[:space:]')"
 if ! [[ "$free" =~ ^[0-9]+$ ]]||[ "$free" -lt "$MIN" ];then { echo 'STAGE_121R2Z_LAUNCH_STATUS=FAIL';echo 'RC=145';echo 'REASON=GPU_CAPACITY_PREFLIGHT_BLOCKED';echo "PHYSICAL_GPU_ID=$GPU";echo "FREE_MIB=${free:-UNKNOWN}";echo "MINIMUM_FREE_MIB=$MIN";echo 'NO_FOREIGN_PROCESS_TERMINATED=true';echo 'BOLTZ2_STARTED=false';}|tee "$LAUNCH";return 145;fi
 nohup bash -c '
set -uo pipefail
P="$1";PY="$2";BPY="$3";BOLTZ="$4";BCACHE="$5";GPU="$6";WP="$7";RUNNER="$8";WORK="$9";RESULT="${10}";STDERR="${11}";SUMMARY="${12}";rc=0
CUDA_VISIBLE_DEVICES="$GPU" PYTHONPATH="$P/src" "$PY" "$RUNNER" --project-root "$P" --workplan "$WP" --boltz-python "$BPY" --boltz-executable "$BOLTZ" --boltz-cache "$BCACHE" --work-root "$WORK" --physical-gpu-id "$GPU" --expected-boltz-version 2.2.1 --task-limit 0 --timeout 43200 --write >"$RESULT" 2>"$STDERR"||rc=$?
if [ "$rc" -eq 0 ];then cache="$($PY -c '\''import json,sys;v=json.load(open(sys.argv[1]));assert v.get("status")=="PASS";print(v["cache_path"])'\'' "$RESULT")"||rc=$?;fi
if [ "$rc" -eq 0 ];then { echo STAGE_121R2Z_STATUS=PASS;echo WAVE0_BOLTZ2_COMPLEX_EVALUATION_COMPLETE=true;echo BOLTZ_TASK_COUNT=6;echo "BOLTZ_RUN=$cache";echo MODEL_AND_CHECKPOINT_CHANGED=false;echo TRAINING_RESUMED=false;echo NEXT_STAGE=121R3A_BUILD_COMPLEX_INTERFACE_EVIDENCE_AND_TERMINAL_REWARD;} >"$SUMMARY";else { echo STAGE_121R2Z_STATUS=FAIL;echo "RC=$rc";echo REASON=BOLTZ2_COMPLEX_RUN_FAILED;echo "RESULT=$RESULT";echo "STDERR=$STDERR";echo MODEL_AND_CHECKPOINT_CHANGED=false;echo TRAINING_RESUMED=false;} >"$SUMMARY";fi
exit "$rc"
' _ "$P" "$PY" "$BPY" "$BOLTZ" "$BCACHE" "$GPU" "$WP" "$RUNNER" "$WORK" "$RESULT" "$STDERR" "$SUMMARY" >"$NOHUP" 2>&1 &
 local pid=$!;echo "$pid">"$PIDFILE"
 { echo 'STAGE_121R2Z_LAUNCH_STATUS=PASS';echo 'BACKGROUND_WAVE0_BOLTZ2_COMPLEX_EVALUATION_LAUNCHED=true';echo "PID=$pid";echo "PID_FILE=$PIDFILE";echo "NOHUP_LOG=$NOHUP";echo "RUN_SUMMARY=$SUMMARY";echo 'BOLTZ_TASK_COUNT=6';echo "PHYSICAL_GPU_ID=$GPU";echo "FREE_MIB_AT_LAUNCH=$free";echo "MINIMUM_FREE_MIB=$MIN";echo 'CAPACITY_AWARE_GPU_COEXISTENCE=true';echo 'NO_FOREIGN_PROCESS_TERMINATED=true';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE_AFTER_PASS=121R3A_BUILD_COMPLEX_INTERFACE_EVIDENCE_AND_TERMINAL_REWARD';}|tee "$LAUNCH"
}
main "$@"
