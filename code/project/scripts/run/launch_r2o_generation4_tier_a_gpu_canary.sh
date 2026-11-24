#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
PACKING_ROOTS="${R2O_PACKING_ROOTS:?}"
PACKING_FEATURES="${R2O_PACKING_FEATURES:?}"
GEOMETRY_DESIGN_MASK="/public/ldx/x_proj/FoldBindRL_next/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
RESULT="$TMP_ROOT/121R2O_gpu_canary.json"
STDERR="$TMP_ROOT/121R2O_gpu_canary.stderr"
SUMMARY="$TMP_ROOT/121R2O_SUMMARY.txt"

mapfile -t V < <(PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$CONFIG" <<'PY'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]); c=json.load(open(sys.argv[2]))
def q(v):
 x=pathlib.Path(v); return str(x if x.is_absolute() else p/x)
for v in (c["target_id"],q(c["artifacts"]["terminal_truth_ledger"]),q(c["artifacts"]["context"]),q(c["artifacts"]["field"]),q(c["on_demand_packing"]["rotamer_index_artifact"]),q(c["on_demand_packing"]["geometry_audit"]),q(c["artifacts"]["scaffold_root"]),q(c["on_demand_packing"]["receptor"])): print(v)
PY
)
if [ "${#V[@]}" -ne 8 ]; then exit 141; fi

FREE=$(nvidia-smi --query-gpu=memory.free --format=csv,noheader,nounits -i 3 | head -n1 | tr -d ' ')
if [ -z "$FREE" ] || [ "$FREE" -lt 4096 ]; then
  echo "STAGE_121R2O_STATUS=FAIL" >"$SUMMARY"; echo "REASON=GPU3_FREE_MEMORY_BELOW_4096_MIB" >>"$SUMMARY"; exit 141
fi

CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" \
 --project-root "$PROJECT" --target-id "${V[0]}" \
 --cycle-id "stage121r2o_$STAMP" --run-id "stage121r2o_gpu3_$STAMP" \
 --packing-root-artifact "$PACKING_ROOTS" --terminal-truth-ledger "${V[1]}" \
 --context-artifact "${V[2]}" --verified-context-artifact "$VERIFIED" \
 --packing-feature-artifact "$PACKING_FEATURES" \
 --geometry-design-mask-artifact "$GEOMETRY_DESIGN_MASK" --field-artifact "${V[3]}" \
 --rotamer-index-artifact "${V[4]}" --geometry-audit "${V[5]}" \
 --scaffold-root "${V[6]}" --receptor "${V[7]}" --physical-gpu-id 3 \
 --task-limit 2 --simulations-per-root 4 --maximum-branching 16 --c-puct 2.5 \
 --inference-batch-size 4 --terminal-candidate-budget 4 --maximum-candidates-per-root 2 \
 --on-demand-candidate-limit 16 --on-demand-cumulative-probability 0.99 \
 --on-demand-proposal-multiplier 4 --write >"$RESULT" 2>"$STDERR"
RC=$?

"$PYTHON" - "$RESULT" "$SUMMARY" "$RC" <<'PY'
import json,sys
from pathlib import Path
try: v=json.load(open(sys.argv[1]))
except Exception as e: v={"status":"FAIL","reason":str(e)}
ok=int(sys.argv[3])==0 and v.get("status")=="PASS"
lines=[f"STAGE_121R2O_STATUS={'PASS' if ok else 'FAIL'}",f"ROOT_COUNT={v.get('root_count',0)}",f"SIMULATIONS_PER_ROOT={v.get('simulations_per_root',0)}",f"TOTAL_SIMULATION_COUNT={v.get('total_simulation_count',0)}",f"TREE_SNAPSHOT_COUNT={v.get('tree_snapshot_count',0)}","TIER_A_GPU_CANARY_COMPLETE="+str(ok).lower(),"TIER_B_PRODUCTION_WIRING_COMPLETE=false","NO_FOREIGN_PROCESS_TERMINATED=true","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false","NEXT_STAGE=121R2P_WIRE_UNKNOWN_QUERYABLE_TIER_B_AND_EXECUTE_MIXED_TIER_WAVE"]
if v.get("reason"): lines.append("REASON="+str(v["reason"]))
Path(sys.argv[2]).write_text("\n".join(lines)+"\n"); print("\n".join(lines)); raise SystemExit(0 if ok else 141)
PY
