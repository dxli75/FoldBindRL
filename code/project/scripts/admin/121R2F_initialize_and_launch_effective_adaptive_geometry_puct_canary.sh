#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SOURCE="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
RUNNER="$PROJECT/scripts/run/run_r2f_effective_adaptive_geometry_puct_canary.py"
R2C_LAUNCHER="$PROJECT/scripts/run/launch_r2c_fresh_gpu_geometry_mask_canary.sh"
LAUNCHER="$PROJECT/scripts/run/launch_r2f_effective_adaptive_geometry_puct_canary.sh"
SUMMARY="$TMP_ROOT/121R2F_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2F_initialize_and_launch_effective_adaptive_geometry_puct_canary.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2F_LAUNCH_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "PRODUCTION_LEARNING_CYCLE_WIRED=false"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$SOURCE" "$R2C_LAUNCHER" \
  "$PROJECT/src/foldbindrl/mcts/effective_adaptive_on_demand_provider.py" \
  "$PROJECT/src/foldbindrl/mcts/production_adaptive_effective.py"; do
  test -e "$path" || fail 127 "REQUIRED_INPUT_MISSING:$path"
done

BUILD_RC=0
"$PYTHON" - "$SOURCE" "$RUNNER" "$R2C_LAUNCHER" "$LAUNCHER" >>"$LOG" 2>&1 <<'PY' || BUILD_RC=$?
from pathlib import Path
import sys

source,runner,r2c_launcher,launcher=map(Path,sys.argv[1:])
text=source.read_text(encoding="utf-8")

anchor='''from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
'''
addition=anchor+'''from foldbindrl.mcts.production_adaptive_effective import build_production_effective_provider
from foldbindrl.mcts.adaptive_on_demand_query import QueryTierConfig
'''
if text.count(anchor)!=1:
    raise RuntimeError(f"persistent provider import anchor differs: observed={text.count(anchor)}")
text=text.replace(anchor,addition,1)

old='''        packing_provider = PersistentOnDemandPackingProvider(
            raw, cache_root=project / "cache" / "on_demand_packing_decisions",
        )
'''
new='''        second_raw = BBDepOnDemandPackingProvider(
            project_root=project, resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=32,
                cumulative_probability=0.995,
                maximum_active_positions=16,
            ),
        )
        first_config = QueryTierConfig.create(
            tier="INITIAL",
            maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
            cumulative_probability=args.on_demand_cumulative_probability,
            maximum_active_positions=16,
        )
        second_config = QueryTierConfig.create(
            tier="BROADER", maximum_candidates_per_amino_acid=32,
            cumulative_probability=0.995, maximum_active_positions=16,
        )
        effective_adaptive_provider = build_production_effective_provider(
            first_tier_provider=raw, second_tier_provider=second_raw,
            exact_trace_runtime=project / "scripts" / "diagnostics" /
                "audit_exact_on_demand_rejection_substages.py",
            first_tier_config=first_config, second_tier_config=second_config,
        )
        packing_provider = PersistentOnDemandPackingProvider(
            effective_adaptive_provider,
            cache_root=project / "cache" /
                "on_demand_packing_decisions_effective_adaptive_v1",
        )
'''
if text.count(old)!=1:
    raise RuntimeError(f"packing provider construction anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)

old='''            "production_mcts_wired": False,
'''
new='''            "effective_adaptive_runtime": True,
            "effective_adaptive_provider_id": effective_adaptive_provider.provider_id,
            "effective_adaptive_receipt_count": len(effective_adaptive_provider.receipts),
            "effective_adaptive_second_tier_call_count": sum(
                value.second_tier_called for value in effective_adaptive_provider.receipts
            ),
            "effective_adaptive_rescued_feasible_count": sum(
                value.rescued_feasible for value in effective_adaptive_provider.receipts
            ),
            "production_mcts_wired": False,
'''
if text.count(old)!=1:
    raise RuntimeError(f"result output anchor differs: observed={text.count(old)}")
text=text.replace(old,new,1)
compile(text,str(runner),"exec")
runner.write_text(text,encoding="utf-8")

launch=r2c_launcher.read_text(encoding="utf-8")
launch=launch.replace(
    '"$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"',
    '"$PROJECT/scripts/run/run_r2f_effective_adaptive_geometry_puct_canary.py"')
launch=launch.replace("121R2C","121R2F").replace("121r2c","121r2f")
launch=launch.replace("NEXT_STAGE=121R2D_ENABLE_EFFECTIVE_ADAPTIVE_TWO_TIER_PACKING",
                      "NEXT_STAGE=121R2G_RESCREEN_ALL_INITIAL_POSE_CONTEXTS")
old='''status="PASS" if rc==0 and result.get("status")=="PASS" and snapshot_count>0 and not violations else "FAIL"
'''
new='''adaptive_ok=(result.get("effective_adaptive_runtime") is True
             and str(result.get("effective_adaptive_provider_id","")).startswith(
                 "effective-adaptive-on-demand-provider-v1:"
             )
             and int(result.get("effective_adaptive_receipt_count",0))>0)
status="PASS" if rc==0 and result.get("status")=="PASS" and snapshot_count>0 and not violations and adaptive_ok else "FAIL"
'''
if launch.count(old)!=1:
    raise RuntimeError(f"launcher result status anchor differs: observed={launch.count(old)}")
launch=launch.replace(old,new,1)
old=''' "REPACK_ONLY_MUTATION_COUNT=0", "FROZEN_MUTATION_COUNT=0",
'''
new=''' "REPACK_ONLY_MUTATION_COUNT=0", "FROZEN_MUTATION_COUNT=0",
 "EFFECTIVE_ADAPTIVE_RUNTIME_VERIFIED="+str(adaptive_ok).lower(),
 "EFFECTIVE_ADAPTIVE_RECEIPT_COUNT="+str(result.get("effective_adaptive_receipt_count",0)),
 "EFFECTIVE_ADAPTIVE_SECOND_TIER_CALL_COUNT="+str(result.get("effective_adaptive_second_tier_call_count",0)),
 "EFFECTIVE_ADAPTIVE_RESCUED_FEASIBLE_COUNT="+str(result.get("effective_adaptive_rescued_feasible_count",0)),
'''
if launch.count(old)!=1:
    raise RuntimeError(f"launcher summary anchor differs: observed={launch.count(old)}")
launch=launch.replace(old,new,1)
compile(text,str(runner),"exec")
launcher.write_text(launch,encoding="utf-8")
print("R2F_EFFECTIVE_ADAPTIVE_GEOMETRY_PUCT_RUNNER_BUILD=PASS")
PY

test "$BUILD_RC" -eq 0 || fail 127 "RUNNER_OR_LAUNCHER_BUILD_FAILED"
chmod 750 "$RUNNER" "$LAUNCHER" || fail 127 "CHMOD_FAILED"
"$PYTHON" -m py_compile "$RUNNER" || fail 127 "RUNNER_SYNTAX_FAILED"

NOHUP="$TMP_ROOT/121R2F_effective_adaptive_geometry_puct_canary.nohup"
PID_FILE="$TMP_ROOT/121R2F_effective_adaptive_geometry_puct_canary.pid"
rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2F_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" \
  bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!
printf '%s\n' "$PID" >"$PID_FILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null && test ! -f "$TMP_ROOT/121R2F_SUMMARY.txt"; then
  fail 127 "BACKGROUND_CANARY_DID_NOT_START"
fi

{
  echo "STAGE_121R2F_LAUNCH_STATUS=PASS"
  echo "BACKGROUND_EFFECTIVE_ADAPTIVE_GEOMETRY_PUCT_CANARY_LAUNCHED=true"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "RUN_SUMMARY=$TMP_ROOT/121R2F_SUMMARY.txt"
  echo "GEOMETRY_MASK_REQUIRED=true"
  echo "EFFECTIVE_ADAPTIVE_PROVIDER_REQUIRED=true"
  echo "PRODUCTION_LEARNING_CYCLE_WIRED=false"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2G_RESCREEN_ALL_INITIAL_POSE_CONTEXTS"
  echo "LAUNCHER=$LAUNCHER"
  echo "LOG=$LOG"
} | tee "$SUMMARY"
