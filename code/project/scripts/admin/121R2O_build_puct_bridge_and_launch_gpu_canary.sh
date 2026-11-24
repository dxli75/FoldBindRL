#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
PORTFOLIO="$PROJECT/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
ROOT_BUILDER="/public/ldx/x_proj/FoldBindRL_next/scripts/data/cache_packing_bound_seed_roots.py"
FEATURE_BUILDER="/public/ldx/x_proj/FoldBindRL_next/scripts/data/cache_packing_policy_features.py"
LAUNCHER="$PROJECT/scripts/run/launch_r2o_generation4_tier_a_gpu_canary.sh"
SUMMARY="$TMP_ROOT/121R2O_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2O_build_puct_bridge_and_launch_gpu_canary.log"

mkdir -p "$TMP_ROOT" "$(dirname "$LAUNCHER")"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2O_LAUNCH_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "NO_FOREIGN_PROCESS_TERMINATED=true"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$PORTFOLIO" "$VERIFIED" "$CONFIG" "$RUNNER" "$ROOT_BUILDER" "$FEATURE_BUILDER"; do
  test -f "$path" || fail 141 "MISSING:$path"
done

ROOT_BUILD_RESULT="$TMP_ROOT/121R2O_packing_seed_roots.json"
PYTHONPATH="$PROJECT/src" "$PYTHON" "$ROOT_BUILDER" \
  --project-root "$PROJECT" --verified-context-artifact "$VERIFIED" \
  --mcts-mutation-budget 12 --maximum-roots-per-context 1 --write \
  >"$ROOT_BUILD_RESULT" 2>>"$LOG" || fail 141 "TIER_A_SEED_ROOT_BUILD_FAILED"

PACKING_ROOTS="$($PYTHON -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$ROOT_BUILD_RESULT")"
test -f "$PACKING_ROOTS" || fail 141 "PACKING_ROOT_ARTIFACT_MISSING"

FEATURE_BUILD_RESULT="$TMP_ROOT/121R2O_packing_features.json"
PYTHONPATH="$PROJECT/src" "$PYTHON" "$FEATURE_BUILDER" \
  --project-root "$PROJECT" --verified-context-artifact "$VERIFIED" \
  --packing-seed-root-artifact "$PACKING_ROOTS" --write \
  >"$FEATURE_BUILD_RESULT" 2>>"$LOG" || fail 141 "TIER_A_PACKING_FEATURE_BUILD_FAILED"

PACKING_FEATURES="$($PYTHON -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$FEATURE_BUILD_RESULT")"
test -f "$PACKING_FEATURES" || fail 141 "PACKING_FEATURE_ARTIFACT_MISSING"

BRIDGE="$TMP_ROOT/121R2O_portfolio_to_puct_root_bridge.json"
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PORTFOLIO" "$PACKING_ROOTS" "$BRIDGE" >>"$LOG" 2>&1 <<'PY' || fail 141 "ROOT_BRIDGE_BUILD_FAILED"
import hashlib,json,sys
from pathlib import Path
p=json.loads(Path(sys.argv[1]).read_text()); r=json.loads(Path(sys.argv[2]).read_text())
portfolio_by_source={str(x["source_context_id"]):x for x in p["roots"]}
rows=[]
for seed in r["roots"]:
    source=str(seed["source_context_id"]); root=portfolio_by_source[source]
    if root["root_tier"]!="TIER_A_VERIFIED_PRIMARY": raise RuntimeError("PUCT seed is not Tier A")
    rows.append({"portfolio_root_id":root["root_id"],"puct_seed_root_id":seed["root_id"],"source_context_id":source,"root_tier":root["root_tier"],"immutable_binding":True})
if len(rows)!=10 or len({x["source_context_id"] for x in rows})!=10: raise RuntimeError("one-context-one-seed-root invariant differs")
doc={"contract":"generation4-portfolio-to-puct-root-bridge-v1","status":"PASS","portfolio_sha256":Path(sys.argv[1]).stem,"packing_root_sha256":Path(sys.argv[2]).stem,"binding_count":len(rows),"one_context_one_puct_seed_root":True,"bindings":rows}
Path(sys.argv[3]).write_text(json.dumps(doc,sort_keys=True)+"\n")
print(json.dumps(doc,sort_keys=True))
PY

cat >"$LAUNCHER" <<'SH'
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
SH
chmod 750 "$LAUNCHER" || fail 141 "LAUNCHER_CHMOD_FAILED"

NOHUP="$TMP_ROOT/121R2O_gpu_canary.nohup"
PID_FILE="$TMP_ROOT/121R2O_gpu_canary.pid"
rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2O_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" R2O_PACKING_ROOTS="$PACKING_ROOTS" R2O_PACKING_FEATURES="$PACKING_FEATURES" \
  bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!
printf '%s\n' "$PID" >"$PID_FILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null && [ ! -f "$TMP_ROOT/121R2O_SUMMARY.txt" ]; then fail 141 "BACKGROUND_CANARY_DID_NOT_START"; fi

{
 echo "STAGE_121R2O_LAUNCH_STATUS=PASS"
 echo "PORTFOLIO_TO_PUCT_ROOT_BRIDGE_READY=true"
 echo "ONE_CONTEXT_ONE_PUCT_SEED_ROOT=true"
 echo "TIER_A_SEED_ROOT_COUNT=10"
 echo "GPU_CANARY_ROOT_COUNT=2"
 echo "GPU_CANARY_SIMULATIONS_PER_ROOT=4"
 echo "CAPACITY_AWARE_GPU3_COEXISTENCE=true"
 echo "MINIMUM_FREE_GPU_MEMORY_MIB=4096"
 echo "PID=$PID"; echo "PID_FILE=$PID_FILE"; echo "NOHUP_LOG=$NOHUP"
 echo "RUN_SUMMARY=$TMP_ROOT/121R2O_SUMMARY.txt"
 echo "PACKING_ROOTS=$PACKING_ROOTS"; echo "PACKING_FEATURES=$PACKING_FEATURES"; echo "BRIDGE=$BRIDGE"
 echo "NO_FOREIGN_PROCESS_TERMINATED=true"
 echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"
} | tee "$SUMMARY"
