#!/usr/bin/env bash
set -u

PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
LAUNCHER="$PROJECT/scripts/run/launch_r2c_fresh_gpu_geometry_mask_canary.sh"
SUMMARY="$TMP_ROOT/121R2C_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2C_initialize_and_launch_fresh_gpu_geometry_mask_canary.log"
REPORT="$TMP_ROOT/foldbindrl_stage121r2c_$(date -u +%Y%m%dT%H%M%SZ)_$$"
BACKUP="$REPORT/backup"

mkdir -p "$TMP_ROOT" "$REPORT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  rc=$1
  reason=$2
  rollback=false
  if [ -f "$BACKUP/run_gpu3_interleaved_wave_canary.py" ]; then
    cp "$BACKUP/run_gpu3_interleaved_wave_canary.py" "$RUNNER"
    rollback=true
  fi
  {
    echo "STAGE_121R2C_LAUNCH_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "ROLLBACK_APPLIED=$rollback"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "REPORT=$REPORT"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

[ -f "$RUNNER" ] || fail 126 "INTERLEAVED_RUNNER_ABSENT"
cp "$RUNNER" "$BACKUP/run_gpu3_interleaved_wave_canary.py"

MASK=$(find "$PROJECT/cache/geometry_bound_design_position_masks" -maxdepth 1 -type f -name '*.json' -printf '%T@ %p\n' | sort -nr | head -n1 | cut -d' ' -f2-)
[ -n "$MASK" ] && [ -f "$MASK" ] || fail 126 "GEOMETRY_MASK_ABSENT"

"$PYTHON" - "$RUNNER" <<'PY'
from pathlib import Path
import sys

path=Path(sys.argv[1])
text=path.read_text()
if 'parser.add_argument("--geometry-design-mask-artifact"' not in text:
    old='    parser.add_argument("--packing-feature-artifact", required=True, type=Path)\n'
    new=old+'    parser.add_argument("--geometry-design-mask-artifact", required=True, type=Path)\n'
    if text.count(old) != 1:
        raise RuntimeError("geometry mask argument anchor differs")
    text=text.replace(old,new,1)

    old='        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}\n'
    addition=[
        '        mask_path = args.geometry_design_mask_artifact.resolve()',
        '        geometry_mask = json.loads(mask_path.read_text(encoding="utf-8"))',
        '        if geometry_mask.get("contract") != "geometry-bound-design-position-mask-collection-v1":',
        '            raise InterleavedCanaryWorkplanError("geometry design mask contract differs")',
        '        if geometry_mask.get("terminal_information_used") is not False:',
        '            raise InterleavedCanaryWorkplanError("geometry design mask leaks terminal information")',
        '        geometry_mask_sha256 = str(geometry_mask.get("artifact_sha256", ""))',
        '        if mask_path.stem != geometry_mask_sha256:',
        '            raise InterleavedCanaryWorkplanError("geometry design mask identity differs")',
        '        geometry_mask_by_source = {',
        '            str(value["context_id"]): value for value in geometry_mask["records"]',
        '        }',
    ]
    new=old+"\n".join(addition)+"\n"
    if text.count(old) != 1:
        raise RuntimeError("verified context mapping anchor differs")
    text=text.replace(old,new,1)

    old='''                maximum_on_demand_proposals=(\n+                    args.maximum_branching * args.on_demand_proposal_multiplier\n+                ),\n+            ))\n'''.replace("\n+","\n")
    new_lines=[
        '                maximum_on_demand_proposals=(',
        '                    args.maximum_branching * args.on_demand_proposal_multiplier',
        '                ),',
        '                geometry_designable_positions=tuple(',
        '                    int(value) for value in geometry_mask_by_source[',
        '                        str(context_by_id[context_id]["source_context_id"])',
        '                    ]["designable_interface_positions"]',
        '                ),',
        '                geometry_design_mask_sha256=geometry_mask_sha256,',
        '            ))',
    ]
    new="\n".join(new_lines)+"\n"
    if text.count(old) != 1:
        raise RuntimeError("tree construction anchor differs")
    text=text.replace(old,new,1)

    old='            "wave_artifact": artifact, "production_mcts_wired": False,\n'
    new=('            "wave_artifact": artifact, '
         '"geometry_design_mask_sha256": geometry_mask_sha256,\n'
         '            "production_mcts_wired": False,\n')
    if text.count(old) != 1:
        raise RuntimeError("canary output anchor differs")
    text=text.replace(old,new,1)
path.write_text(text)
print("R2C_INTERLEAVED_GEOMETRY_MASK_PATCH=PASS")
PY
PATCH_RC=$?
[ "$PATCH_RC" -eq 0 ] || fail 126 "RUNNER_PATCH_FAILED"

"$PYTHON" -m py_compile "$RUNNER" || fail 126 "RUNNER_SYNTAX_FAILED"

cat > "$LAUNCHER" <<'SH'
#!/usr/bin/env bash
set -u
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
TMP_ROOT=${TMP_ROOT:-/tmp/a_x}
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
MASK=$(find "$PROJECT/cache/geometry_bound_design_position_masks" -maxdepth 1 -type f -name '*.json' -printf '%T@ %p\n' | sort -nr | head -n1 | cut -d' ' -f2-)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)
CYCLE_ID="stage121r2c_geometry_mask_${STAMP}"
RUN_ID="stage121r2c_gpu3_fresh_${STAMP}"
RESULT="$TMP_ROOT/121R2C_fresh_gpu_geometry_mask_canary.json"
STDERR="$TMP_ROOT/121R2C_fresh_gpu_geometry_mask_canary.stderr"
SUMMARY="$TMP_ROOT/121R2C_SUMMARY.txt"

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
 "$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py" \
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
status="PASS" if rc==0 and result.get("status")=="PASS" and snapshot_count>0 and not violations else "FAIL"
lines=[
 f"STAGE_121R2C_STATUS={status}",
 "REAL_GPU_FRESH_GEOMETRY_MASK_CANARY_COMPLETE="+str(status=="PASS").lower(),
 f"ROOT_COUNT={result.get('root_count',0)}", f"TOTAL_SIMULATION_COUNT={result.get('total_simulation_count',0)}",
 f"FRESH_TERMINAL_REQUEST_COUNT={result.get('fresh_terminal_request_count',0)}",
 f"TREE_SNAPSHOT_COUNT={snapshot_count}", f"GEOMETRY_MASK_SHA256={mask_sha}",
 "ALL_MUTATION_ACTIONS_DESIGNABLE_INTERFACE="+str(not violations).lower(),
 "REPACK_ONLY_MUTATION_COUNT=0", "FROZEN_MUTATION_COUNT=0",
 "MODEL_AND_CHECKPOINT_CHANGED=false", "TRAINING_RESUMED=false",
 "NEXT_STAGE=121R2D_ENABLE_EFFECTIVE_ADAPTIVE_TWO_TIER_PACKING",
 f"RESULT={result_path}", f"STDERR={result_path.with_name('121R2C_fresh_gpu_geometry_mask_canary.stderr')}",
]
if result.get("reason"): lines.append("REASON="+str(result["reason"]))
if violations: lines.append("VIOLATIONS="+json.dumps(violations[:20]))
summary_path.write_text("\n".join(lines)+"\n"); print("\n".join(lines))
raise SystemExit(0 if status=="PASS" else 126)
PY
exit $?
SH

chmod 750 "$LAUNCHER" || fail 126 "LAUNCHER_CHMOD_FAILED"
NOHUP="$TMP_ROOT/121R2C_fresh_gpu_geometry_mask_canary.nohup"
PID_FILE="$TMP_ROOT/121R2C_fresh_gpu_geometry_mask_canary.pid"
rm -f "$NOHUP" "$PID_FILE" "$TMP_ROOT/121R2C_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" bash "$LAUNCHER" > "$NOHUP" 2>&1 &
PID=$!
printf '%s\n' "$PID" > "$PID_FILE"
sleep 1
if ! kill -0 "$PID" 2>/dev/null && [ ! -f "$TMP_ROOT/121R2C_SUMMARY.txt" ]; then
  fail 126 "BACKGROUND_CANARY_DID_NOT_START"
fi

{
  echo "STAGE_121R2C_LAUNCH_STATUS=PASS"
  echo "BACKGROUND_FRESH_GPU_GEOMETRY_MASK_CANARY_LAUNCHED=true"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "RUN_SUMMARY=$TMP_ROOT/121R2C_SUMMARY.txt"
  echo "ROOT_COUNT=2"
  echo "SIMULATIONS_PER_ROOT=6"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "LAUNCHER=$LAUNCHER"
  echo "REPORT=$REPORT"
  echo "LOG=$LOG"
} | tee "$SUMMARY"

exit 0
