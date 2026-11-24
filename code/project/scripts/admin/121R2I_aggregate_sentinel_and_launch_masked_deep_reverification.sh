#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
WORKERS="${R2I_WORKERS:-4}"
SENTINEL_SHA="51be093d5106b6c4786cd3da52d5278c7ae7e0ef2951c0a10891191f2a1603f8"
SENTINEL="$PROJECT/cache/rotamer_screen_workplans/$SENTINEL_SHA.json"
SHARD_ROOT="$PROJECT/cache/rotamer_screen_shards/$SENTINEL_SHA"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"
GEOMETRY_AUDIT="$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
AGG_RESULT="$TMP_ROOT/121R2I_generation4_sentinel_aggregate.json"
AGG_STDERR="$TMP_ROOT/121R2I_generation4_sentinel_aggregate.stderr"
DEEP_RESULT="$TMP_ROOT/121R2I_generation4_masked_deep_workplan.json"
DEEP_STDERR="$TMP_ROOT/121R2I_generation4_masked_deep_workplan.stderr"
SUMMARY="$TMP_ROOT/121R2I_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2I_aggregate_sentinel_and_launch_masked_deep_reverification.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2I_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$SENTINEL" "$CONTEXT" "$FIELD" "$INDEX" "$GEOMETRY_AUDIT" "$RECEPTOR" "$MASK"; do
  test -f "$path" || fail 134 "MISSING:$path"
done
test -d "$SHARD_ROOT" || fail 134 "SENTINEL_SHARD_ROOT_MISSING"
test -d "$SCAFFOLD_ROOT" || fail 134 "SCAFFOLD_ROOT_MISSING"

SUCCESS_COUNT=$(find "$SHARD_ROOT" -maxdepth 1 -type f -name 'shard_*.json' | wc -l)
test "$SUCCESS_COUNT" -eq 32 || fail 134 "SENTINEL_SHARD_COUNT_DIFFERS:$SUCCESS_COUNT"

PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/aggregate_rotamer_sentinel_shards.py" \
  --project-root "$PROJECT" --workplan "$SENTINEL" --context-artifact "$CONTEXT" \
  --shard-root "$SHARD_ROOT" --output-context-limit 64 --minimum-pass-positions 1 \
  --write >"$AGG_RESULT" 2>"$AGG_STDERR" || fail 134 "SENTINEL_AGGREGATION_FAILED"

AGGREGATE=$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$AGG_RESULT")
test -f "$AGGREGATE" || fail 134 "SENTINEL_AGGREGATE_ARTIFACT_MISSING"

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$AGGREGATE" "$CONTEXT" "$MASK" "$DEEP_RESULT" \
  >"$LOG.deep" 2>"$DEEP_STDERR" <<'PY'
import hashlib,json,sys
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical,load_content_addressed
from foldbindrl.rotamer_library.deep_workplan import DeepRotamerWorkplanBuilder,DeepRotamerWorkplanConfig,load_sentinel_aggregate
from foldbindrl.rotamer_library.screen_workplan import CONTEXT_CONTRACT,RotamerScreenWorkplanStore

project,aggregate_path,context_path,mask_path,result_path=map(Path,sys.argv[1:])
aggregate_path,aggregate=load_sentinel_aggregate(aggregate_path)
context_path,contexts=load_content_addressed(context_path,CONTEXT_CONTRACT)
mask=json.loads(mask_path.read_text(encoding="utf-8"))
if mask.get("contract")!="geometry-bound-design-position-mask-collection-v1": raise RuntimeError("geometry mask contract differs")
allowed={str(x["context_id"]):{int(p) for p in x["designable_interface_positions"]} for x in mask["records"]}
config=DeepRotamerWorkplanConfig(position_limit_per_context=0,amino_acid_limit_per_position=10,candidate_limit_per_amino_acid=16,cumulative_probability=.99,shard_count=32)
doc=DeepRotamerWorkplanBuilder(config).build(aggregate=aggregate,contexts=contexts,aggregate_sha256=aggregate_path.stem,context_artifact_sha256=context_path.stem)
tasks=[]
for task in doc["tasks"]:
    cid=str(task["context_id"]); position=int(task["residue_index_zero_based"])
    if position not in allowed.get(cid,set()): continue
    task=dict(task)
    identity={"contract":"generation4-masked-deep-rotamer-task-v1","source_task_id":task["task_id"],"geometry_design_mask_sha256":mask_path.stem}
    task["task_id"]=hashlib.sha256(canonical(identity)).hexdigest()
    tasks.append(task)
if not tasks: raise RuntimeError("geometry-bound deep workplan contains no tasks")
loads=[0]*32; assignments={}
for task in sorted(tasks,key=lambda x:(-int(x["maximum_candidate_screen_count"]),x["task_id"])):
    shard=min(range(32),key=lambda i:(loads[i],i)); assignments[task["task_id"]]=shard; loads[shard]+=int(task["maximum_candidate_screen_count"])
for task in tasks: task["shard_id"]=assignments[task["task_id"]]
tasks.sort(key=lambda x:(int(x["sentinel_rank"]),int(x["residue_index_zero_based"]),x["task_id"]))
doc=dict(doc); doc.update({"geometry_design_mask_sha256":mask_path.stem,"generation":4,"data_namespace":"generation4_fresh","screen_phase":"GENERATION4_GEOMETRY_BOUND_DEEP_ROTAMER_COVERAGE","tasks":tasks,"task_count":len(tasks),"scheduled_context_count":len({x["context_id"] for x in tasks}),"scheduled_scaffold_count":len({x["scaffold_id"] for x in tasks}),"maximum_candidate_screen_count":sum(int(x["maximum_candidate_screen_count"]) for x in tasks),"shard_candidate_screen_loads":loads})
doc.pop("workplan_fingerprint",None); doc["workplan_fingerprint"]=hashlib.sha256(canonical(doc)).hexdigest()
stored,digest=RotamerScreenWorkplanStore(project).write(doc)
result={"status":"PASS","artifact_sha256":digest,"cache_path":str(stored),"source_selected_context_count":doc["source_selected_context_count"],"scheduled_context_count":doc["scheduled_context_count"],"task_count":doc["task_count"],"maximum_candidate_screen_count":doc["maximum_candidate_screen_count"],"geometry_design_mask_sha256":mask_path.stem}
result_path.write_text(json.dumps(result,sort_keys=True)+"\n",encoding="utf-8")
print(json.dumps(result,sort_keys=True))
PY
DEEP_RC=$?
test "$DEEP_RC" -eq 0 || fail 134 "MASKED_DEEP_WORKPLAN_BUILD_FAILED"

DEEP_WORKPLAN=$("$PYTHON" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$DEEP_RESULT")
DEEP_SHA=$(basename "$DEEP_WORKPLAN" .json)
NAMESPACE="rotamer_${DEEP_SHA}"
NOHUP="$TMP_ROOT/${NAMESPACE}_batch.nohup"
PID_FILE="$TMP_ROOT/${NAMESPACE}_batch.pid"

nohup bash "$PROJECT/scripts/run/run_rotamer_workplan_shards.sh" \
  --project-root "$PROJECT" --python "$PYTHON" --workplan "$DEEP_WORKPLAN" \
  --context-artifact "$CONTEXT" --field-artifact "$FIELD" \
  --index-artifact "$INDEX" --geometry-audit "$GEOMETRY_AUDIT" \
  --scaffold-root "$SCAFFOLD_ROOT" --receptor "$RECEPTOR" \
  --start-shard 0 --end-shard 31 --workers "$WORKERS" \
  --output-root "$TMP_ROOT" >"$NOHUP" 2>&1 &
PID=$!
echo "$PID" >"$PID_FILE"

"$PYTHON" - "$AGG_RESULT" "$DEEP_RESULT" "$SUMMARY" "$PID" "$PID_FILE" "$NOHUP" <<'PY'
import json,sys
agg=json.load(open(sys.argv[1])); deep=json.load(open(sys.argv[2])); out=sys.argv[3]
lines=["STAGE_121R2I_LAUNCH_STATUS=PASS","GENERATION4_SENTINEL_AGGREGATION_COMPLETE=true","MASKED_DEEP_ROTAMER_WORKPLAN_READY=true","BACKGROUND_DEEP_ROTAMER_SHARDS_LAUNCHED=true",f"SENTINEL_CANDIDATE_SCREEN_COUNT={agg['candidate_screen_count']}",f"SENTINEL_COARSE_GEOMETRY_PASS_COUNT={agg['coarse_geometry_pass_count']}",f"SENTINEL_CONTEXT_WITH_PASS_COUNT={agg['context_with_pass_count']}",f"DEEP_SELECTED_CONTEXT_COUNT={deep['source_selected_context_count']}",f"DEEP_SCHEDULED_CONTEXT_COUNT={deep['scheduled_context_count']}",f"DEEP_TASK_COUNT={deep['task_count']}",f"DEEP_MAXIMUM_CANDIDATE_SCREEN_COUNT={deep['maximum_candidate_screen_count']}",f"DEEP_WORKPLAN={deep['cache_path']}",f"DEEP_WORKPLAN_SHA256={deep['artifact_sha256']}",f"PID={sys.argv[4]}",f"PID_FILE={sys.argv[5]}",f"NOHUP_LOG={sys.argv[6]}","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false","NEXT_STAGE_AFTER_PASS=121R2J_AGGREGATE_DEEP_AND_EXECUTE_DIRECTIONAL_GEOMETRY"]
open(out,"w").write("\n".join(lines)+"\n")
print("\n".join(lines))
PY
