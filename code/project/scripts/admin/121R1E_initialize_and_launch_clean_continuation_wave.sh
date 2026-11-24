#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
SOURCE="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
RUNNER="$PROJECT/scripts/run/run_r1e_clean_interleaved_continuation_wave.py"
WAVE="$PROJECT/cache/interleaved_mcts_wave_runs/0683c1b6f0c78e503989c17e614d2a37b81ec2e598ff58db8fd99cd9feff74fc.json"
COMMIT="$PROJECT/cache/interleaved_native_terminal_backup_commits/d0eb7b7ee91f6d46f12e06412e38b1e81f53e3da1bafff4534ca4086a9e41fd6.json"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
LOG=/tmp/a_x/121R1E_clean_continuation_wave.nohup
PID_FILE=/tmp/a_x/121R1E_clean_continuation_wave.pid
mkdir -p /tmp/a_x
for f in "$SOURCE" "$WAVE" "$COMMIT" "$CONFIG"; do [ -f "$f" ] || { echo "STAGE_121R1E_LAUNCH_STATUS=FAIL"; echo "REASON=MISSING:$f"; exit 121; }; done

"$PYTHON" - "$SOURCE" "$RUNNER" <<'PY' || exit 121
import pathlib,re,sys
s=pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
# Remove the R46-only helper block and mandatory argument/initialization.
s=re.sub(r'\n# R46_R14 canary-only latest-snapshot override\..*?\n(?=def main\()', '\n', s, flags=re.S)
s=s.replace('    parser.add_argument("--latest-snapshot-manifest", type=_R46Path, required=True)\n','')
s=s.replace('    _r46_snapshot_docs_by_root, _r46_manifest_wave_index, _r46_manifest_sha256 = _r46_load_latest_snapshot_manifest(args.latest_snapshot_manifest)\n','')
# Remove the R46 historical overlay; the authoritative commit inventory is already complete.
s=re.sub(r'\n        # R46_R14_HISTORICAL_SNAPSHOT_OVERLAY_V1.*?\n(?=        roots_path, roots = load_content_addressed)', '\n', s, flags=re.S)
old='''            document = _r46_snapshot_docs_by_root.get(str(root_id))
            if document is None:
                raise RuntimeError(f"latest-snapshot manifest lacks root {root_id}")
            # Snapshot persistence authority is independent of task authority.
            expected_restore_workplan_sha256 = str(document["search_workplan_sha256"])
            expected_restore_checkpoint_sha256 = str(document["checkpoint_sha256"])
'''
s=s.replace(old,'            expected_restore_checkpoint_sha256 = str(wave["checkpoint_sha256"])\n')
s=s.replace('            restored_start_visit_counts[str(root_id)] = _r46_snapshot_root_visits(document)\n','            restored_start_visit_counts[str(root_id)] = int(tree.root.visits)\n')
s=s.replace('        source_wave_index = int(_r46_manifest_wave_index)\n','')
for forbidden in ('_r46_load_latest_snapshot_manifest','_r46_snapshot_docs_by_root','--latest-snapshot-manifest'):
    if forbidden in s: raise SystemExit('R46 token remains: '+forbidden)
path=pathlib.Path(sys.argv[2]); path.write_text(s,encoding="utf-8")
compile(s,str(path),'exec')
print('R1E_CLEAN_CONTINUATION_RUNNER=PASS')
PY
chmod 750 "$RUNNER"

mapfile -t V < <("$PYTHON" - "$PROJECT" "$CONFIG" "$WAVE" <<'PY'
import json,pathlib,sys
p=pathlib.Path(sys.argv[1]); c=json.loads(pathlib.Path(sys.argv[2]).read_text()); w=json.loads(pathlib.Path(sys.argv[3]).read_text())
def q(v):
 x=pathlib.Path(v); return str(x if x.is_absolute() else p/x)
for v in (c['target_id'],p/'cache/interleaved_mcts_canary_workplans'/f"{w['search_workplan_sha256']}.json",q(c['artifacts']['packing_roots']),q(c['artifacts']['context']),q(c['artifacts']['verified_contexts']),q(c['artifacts']['packing_features']),q(c['artifacts']['field']),q(c['on_demand_packing']['rotamer_index_artifact']),q(c['on_demand_packing']['geometry_audit']),q(c['artifacts']['scaffold_root']),q(c['on_demand_packing']['receptor'])): print(v)
PY
)
[ "${#V[@]}" -eq 11 ] || exit 121
rm -f "$LOG" "$PID_FILE" /tmp/a_x/121R1E_SUMMARY.txt
nohup env CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" \
 --project-root "$PROJECT" --target-id "${V[0]}" --backup-commit "$COMMIT" --source-wave-manifest "$WAVE" --search-workplan "${V[1]}" \
 --packing-root-artifact "${V[2]}" --context-artifact "${V[3]}" --verified-context-artifact "${V[4]}" --packing-feature-artifact "${V[5]}" --field-artifact "${V[6]}" \
 --rotamer-index-artifact "${V[7]}" --geometry-audit "${V[8]}" --scaffold-root "${V[9]}" --receptor "${V[10]}" \
 --physical-gpu-id 3 --simulations-per-root 12 --inference-batch-size 8 --terminal-candidate-budget 8 --maximum-candidates-per-root 4 \
 --on-demand-candidate-limit 16 --on-demand-cumulative-probability 0.99 --write \
 >/tmp/a_x/121R1E_result.json 2>/tmp/a_x/121R1E.stderr &
PID=$!; echo "$PID" >"$PID_FILE"
nohup bash -c 'wait_pid="$1"; while kill -0 "$wait_pid" 2>/dev/null; do sleep 2; done; python_bin="$2"; "$python_bin" - /tmp/a_x/121R1E_result.json /tmp/a_x/121R1E_SUMMARY.txt <<"PY"
import json,pathlib,sys
r=json.loads(pathlib.Path(sys.argv[1]).read_text()); ok=r.get("status")=="PASS"
w=r.get("wave_artifact") or {}
lines=[f"STAGE_121R1E_STATUS={\"PASS\" if ok else \"FAIL\"}",f"CONTINUATION_WAVE_COMPLETE={str(ok).lower()}",f"WAVE_INDEX={r.get(\"wave_index\",\"\")}",f"TOTAL_SIMULATION_COUNT={r.get(\"total_simulation_count\",0)}",f"FRESH_TERMINAL_REQUEST_COUNT={r.get(\"fresh_terminal_request_count\",0)}",f"PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT={r.get(\"preserved_native_terminal_backup_count\",0)}",f"SAME_RUN_Q_VISIT_REUSE_VERIFIED={str(r.get(\"same_run_q_visit_reuse_verified\",False)).lower()}",f"WAVE_MANIFEST={w.get(\"cache_path\",\"\")}",f"NEXT_STAGE={r.get(\"next_stage\",\"\")}","TRAINING_RESUMED=false"]
if r.get("reason"): lines.append("REASON="+str(r["reason"]))
pathlib.Path(sys.argv[2]).write_text("\n".join(lines)+"\n"); print("\n".join(lines))
PY' _ "$PID" "$PYTHON" >>"$LOG" 2>&1 &
echo "STAGE_121R1E_LAUNCH_STATUS=PASS"
echo "BACKGROUND_CONTINUATION_WAVE_LAUNCHED=true"
echo "PID=$PID"
echo "RESULT=/tmp/a_x/121R1E_result.json"
echo "STDERR=/tmp/a_x/121R1E.stderr"
echo "SUMMARY=/tmp/a_x/121R1E_SUMMARY.txt"
echo "NO_FOREIGN_PROCESS_TERMINATED=true"
echo "TRAINING_RESUMED=false"
