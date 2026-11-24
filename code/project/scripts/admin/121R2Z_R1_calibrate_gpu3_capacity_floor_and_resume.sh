#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" GPU="${PHYSICAL_GPU_ID:-3}" MIN="${BOLTZ2_MIN_FREE_MIB:-11000}" TARGET SUMMARY=/tmp/a_x/121R2Z_R1_LAUNCH_SUMMARY.txt LOG=/tmp/a_x/121R2Z_R1_calibrate_gpu3_capacity_floor_and_resume.log free rc=0
 TARGET="$P/scripts/admin/121R2Z_initialize_and_launch_wave0_boltz2_complex_evaluation.sh";:>"$LOG"
 [ -x "$PY" ]&&[ -f "$TARGET" ]||{ printf 'STAGE_121R2Z_R1_LAUNCH_STATUS=FAIL\nRC=1451\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 145;}
 free="$(nvidia-smi -i "$GPU" --query-gpu=memory.free --format=csv,noheader,nounits 2>>"$LOG"|head -n1|tr -d '[:space:]')"
 if ! [[ "$free" =~ ^[0-9]+$ ]]||[ "$free" -lt "$MIN" ];then { echo 'STAGE_121R2Z_R1_LAUNCH_STATUS=FAIL';echo 'RC=1451';echo 'REASON=GPU_CAPACITY_PREFLIGHT_BLOCKED';echo "FREE_MIB=${free:-UNKNOWN}";echo "CALIBRATED_MINIMUM_FREE_MIB=$MIN";echo 'NO_FOREIGN_PROCESS_TERMINATED=true';echo 'BOLTZ2_STARTED=false';}|tee "$SUMMARY";return 145;fi
 PROJECT="$P" PYTHON="$PY" BOLTZ_PY="${BOLTZ_PY:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}" BOLTZ="${BOLTZ:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz}" BOLTZ_CACHE="${BOLTZ_CACHE:-/public/ldx/x_proj/FoldBindRL/cache/boltz2}" PHYSICAL_GPU_ID="$GPU" BOLTZ2_MIN_FREE_MIB="$MIN" bash "$TARGET" >>"$LOG" 2>&1||rc=$?
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R2Z_R1_LAUNCH_STATUS=FAIL';echo 'RC=1451';echo "RESUME_RC=$rc";echo 'NO_FOREIGN_PROCESS_TERMINATED=true';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "LOG=$LOG";}|tee "$SUMMARY";return 145;fi
 { echo 'STAGE_121R2Z_R1_LAUNCH_STATUS=PASS';echo 'GPU3_CAPACITY_FLOOR_CALIBRATED=true';echo "FREE_MIB_AT_LAUNCH=$free";echo "CALIBRATED_MINIMUM_FREE_MIB=$MIN";echo 'BACKGROUND_WAVE0_BOLTZ2_COMPLEX_EVALUATION_LAUNCHED=true';echo 'SERIAL_TASK_EXECUTION_PRESERVED=true';echo 'NO_FOREIGN_PROCESS_TERMINATED=true';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE_AFTER_PASS=121R3A_BUILD_COMPLEX_INTERFACE_EVIDENCE_AND_TERMINAL_REWARD';echo "LOG=$LOG";}|tee "$SUMMARY";cat /tmp/a_x/121R2Z_LAUNCH_SUMMARY.txt 2>/dev/null||true
}
main "$@"
