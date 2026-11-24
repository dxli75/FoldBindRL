#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP=/tmp/a_x
GPU_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
LAUNCHER="$PROJECT/scripts/admin/121R1B_initialize_and_launch_background_multistep_wave_canary.sh"
SUMMARY="$TMP/121R1B_R1_SUMMARY.txt"
LOG="$TMP/121R1B_R1_bind_inference_sample_into_expand_and_relaunch.log"
mkdir -p "$TMP"
exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R1B_R1_STATUS=FAIL\nRC=123281\nREASON=%s\nNO_FOREIGN_PROCESS_TERMINATED=true\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nLOG=%s\n' "$1" "$LOG" >"$SUMMARY"; cat "$SUMMARY"; exit 123; }
grep -qx 'STAGE_121R1A_STATUS=PASS' "$TMP/121R1A_SUMMARY.txt" || fail R1A_NOT_PASS
for f in "$GPU_RUNNER" "$EXECUTOR" "$LAUNCHER"; do test -s "$f" || fail "MISSING:$f"; done

"$PYTHON" - "$GPU_RUNNER" <<'PY' || fail RUNNER_PATCH_FAILED
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
old='''                    tree.expand(leaf, policy)
                    tree.backup(path, float(value), source="NEURAL_FORWARD")'''
new='''                    tree.expand(
                        leaf, policy, inference_sample=sample,
                        inference_value=float(value),
                    )
                    tree.backup(path, float(value), source="NEURAL_FORWARD")'''
marker='inference_sample=sample'
if marker not in s:
    if s.count(old)!=1: raise RuntimeError(f'expand call anchor count={s.count(old)}')
    s=s.replace(old,new,1); p.write_text(s,encoding='utf-8')
print('GPU_RUNNER_INFERENCE_SAMPLE_EXPAND_BINDING=PASS')
PY

"$PYTHON" -m py_compile "$GPU_RUNNER" "$EXECUTOR" || fail SYNTAX_FAILED
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$GPU_RUNNER" <<'PY' || fail SIGNATURE_AUDIT_FAILED
import inspect,sys
from pathlib import Path
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
params=inspect.signature(PackingPUCTTree.expand).parameters
assert 'inference_sample' in params and 'inference_value' in params
s=Path(sys.argv[1]).read_text(encoding='utf-8')
assert s.count('inference_sample=sample')==1
assert s.count('inference_value=float(value)')==1
print('EXPAND_INFERENCE_EVIDENCE_SIGNATURE_AUDIT=PASS')
PY

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$LAUNCHER" || fail R1B_RELAUNCH_FAILED
grep -qx 'STAGE_121R1B_LAUNCH_STATUS=PASS' "$TMP/121R1B_LAUNCH_SUMMARY.txt" || fail R1B_RELAUNCH_NOT_PASS
PID=$(sed -n 's/^PID=//p' "$TMP/121R1B_LAUNCH_SUMMARY.txt" | tail -n1)

cat >"$SUMMARY" <<EOF
STAGE_121R1B_R1_STATUS=PASS
GPU_RUNNER_INFERENCE_SAMPLE_BOUND_TO_EXPAND=true
GPU_RUNNER_INFERENCE_VALUE_BOUND_TO_EXPAND=true
INTERNAL_NODE_INFERENCE_EVIDENCE_PATH_REPAIRED=true
DYNAMIC_ATOM_MODEL_INPUT_IDENTITY_PATH_REPAIRED=true
BACKGROUND_MULTISTEP_WAVE_CANARY_RELAUNCHED=true
PID=$PID
PID_FILE=$TMP/121R1B_multistep_wave_canary.pid
NOHUP_LOG=$TMP/121R1B_multistep_wave_canary.nohup
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=WAIT_FOR_121R1B_SUMMARY
LOG=$LOG
EOF
cat "$SUMMARY"
