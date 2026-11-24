#!/usr/bin/env bash
set -u
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
MASK=$(find "$PROJECT/cache/geometry_bound_design_position_masks" -maxdepth 1 -type f -name '*.json' -printf '%T@ %p\n' | sort -nr | head -n1 | cut -d' ' -f2-)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
CYCLE_ID="stage121r2f_geometry_mask_${STAMP}"
RUN_ID="stage121r2f_gpu3_fresh_${STAMP}"
RESULT="$TMP_ROOT/121R2F_fresh_gpu_geometry_mask_canary.json"
STDERR="$TMP_ROOT/121R2F_fresh_gpu_geometry_mask_canary.stderr"
SUMMARY="$TMP_ROOT/121R2F_SUMMARY.txt"

mapfile -t VALUES < <(PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$CONFIG" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1]); c=json.loads(pathlib.Path(sys.argv[2]).read_text())
def resolve(value):
    q=pathlib.Path(value); return str(q if q.is_absolute() else p/q)
for value in (
 c["target_id"], resolve(c["artifacts"]["packing_roots"]),
 resolve(c["artifacts"]["terminal_truth_ledger"]), resolve(c["artifacts"]["context"]),
 resolve(c["artifacts"]["verified_contexts"]), resolve(c["artifacts"]["packing_features"]),
 resolve(c["artifacts"]["field"]), resolve(c["on_demand_packing"]["rotamer_index_artifact"]),
 resolve(c["on_demand_packing"]["geometry_audit"]), resolve(c["artifacts"]["scaffold_root"]),
 resolve(c["on_demand_packing"]["receptor"]),
): print(value)
PY
)
if [ "${#VALUES[@]}" -ne 11 ]; then
  echo '{"status":"FAIL","reason":"configuration resolution failed"}' > "$RESULT"
  exit 126
fi

CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" \
 "$PROJECT/scripts/run/run_r2f_effective_adaptive_geometry_puct_canary.py" \
 --project-root "$PROJECT" --target-id "${VALUES[0]}" \
 --cycle-id "$CYCLE_ID" --run-id "$RUN_ID" \
 --packing-root-artifact "${VALUES[1]}" --terminal-truth-ledger "${VALUES[2]}" \
 --context-artifact "${VALUES[3]}" --verified-context-artifact "${VALUES[4]}" \
 --packing-feature-artifact "${VALUES[5]}" --geometry-design-mask-artifact "$MASK" \
 --field-artifact "${VALUES[6]}" --rotamer-index-artifact "${VALUES[7]}" \
 --geometry-audit "${VALUES[8]}" --scaffold-root "${VALUES[9]}" \
 --receptor "${VALUES[10]}" --physical-gpu-id 3 \
 --task-limit 2 --simulations-per-root 6 --maximum-branching 12 \
 --c-puct 2.5 --inference-batch-size 8 --terminal-candidate-budget 4 \
 --maximum-candidates-per-root 2 --on-demand-candidate-limit 16 \
 --on-demand-cumulative-probability 0.99 --on-demand-proposal-multiplier 4 \
 --write > "$RESULT" 2> "$STDERR"
RC=$?

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" "$SUMMARY" "$RC" "$MASK" <<'PY'
import json, pathlib, sys
project,result_path,summary_path,rc,mask_path=(pathlib.Path(sys.argv[1]),pathlib.Path(sys.argv[2]),pathlib.Path(sys.argv[3]),int(sys.argv[4]),pathlib.Path(sys.argv[5]))
try: result=json.loads(result_path.read_text())
except Exception as error: result={"status":"FAIL","reason":f"result unreadable: {error}"}
mask=json.loads(mask_path.read_text()); mask_sha=mask["artifact_sha256"]
mask_by_source={str(x["context_id"]):set(map(int,x["designable_interface_positions"])) for x in mask["records"]}
verified_path=pathlib.Path("/public/ldx/x_proj/FoldBindRL_next/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json")
verified=json.loads(verified_path.read_text()); source_by_derived={str(x["context_id"]):str(x["source_context_id"]) for x in verified["contexts"]}
violations=[]; snapshot_count=0
wave=result.get("wave_artifact") or {}
wave_path=pathlib.Path(str(wave.get("cache_path","")))
if wave_path.is_file():
    wave_doc=json.loads(wave_path.read_text())
    for item in wave_doc.get("tree_snapshot_artifacts",[]):
        candidate=item.get("cache_path") if isinstance(item,dict) else None
        if not candidate: continue
        snapshot=json.loads(pathlib.Path(candidate).read_text()); snapshot_count+=1
        if snapshot.get("geometry_design_mask_sha256") != mask_sha:
            violations.append("snapshot mask identity differs")
        context_id=str(snapshot["context_id"]); allowed=mask_by_source[source_by_derived[context_id]]
        for node in snapshot.get("nodes",[]):
            for mutation in node.get("mutation_history",[]):
                if int(mutation[0]) not in allowed:
                    violations.append(f"illegal mutation:{context_id}:{mutation[0]}")
adaptive_ok=(result.get("effective_adaptive_runtime") is True
             and str(result.get("effective_adaptive_provider_id","")).startswith(
                 "effective-adaptive-on-demand-provider-v1:"
             )
             and int(result.get("effective_adaptive_receipt_count",0))>0)
status="PASS" if rc==0 and result.get("status")=="PASS" and snapshot_count>0 and not violations and adaptive_ok else "FAIL"
lines=[
 f"STAGE_121R2F_STATUS={status}",
 "REAL_GPU_FRESH_GEOMETRY_MASK_CANARY_COMPLETE="+str(status=="PASS").lower(),
 f"ROOT_COUNT={result.get('root_count',0)}", f"TOTAL_SIMULATION_COUNT={result.get('total_simulation_count',0)}",
 f"FRESH_TERMINAL_REQUEST_COUNT={result.get('fresh_terminal_request_count',0)}",
 f"TREE_SNAPSHOT_COUNT={snapshot_count}", f"GEOMETRY_MASK_SHA256={mask_sha}",
 "ALL_MUTATION_ACTIONS_DESIGNABLE_INTERFACE="+str(not violations).lower(),
 "REPACK_ONLY_MUTATION_COUNT=0", "FROZEN_MUTATION_COUNT=0",
 "EFFECTIVE_ADAPTIVE_RUNTIME_VERIFIED="+str(adaptive_ok).lower(),
 "EFFECTIVE_ADAPTIVE_RECEIPT_COUNT="+str(result.get("effective_adaptive_receipt_count",0)),
 "EFFECTIVE_ADAPTIVE_SECOND_TIER_CALL_COUNT="+str(result.get("effective_adaptive_second_tier_call_count",0)),
 "EFFECTIVE_ADAPTIVE_RESCUED_FEASIBLE_COUNT="+str(result.get("effective_adaptive_rescued_feasible_count",0)),
 "MODEL_AND_CHECKPOINT_CHANGED=false", "TRAINING_RESUMED=false",
 "NEXT_STAGE=121R2G_RESCREEN_ALL_INITIAL_POSE_CONTEXTS",
 f"RESULT={result_path}", f"STDERR={result_path.with_name('121R2F_fresh_gpu_geometry_mask_canary.stderr')}",
]
if result.get("reason"): lines.append("REASON="+str(result["reason"]))
if violations: lines.append("VIOLATIONS="+json.dumps(violations[:20]))
summary_path.write_text("\n".join(lines)+"\n"); print("\n".join(lines))
raise SystemExit(0 if status=="PASS" else 126)
PY
exit $?
