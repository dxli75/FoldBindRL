#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
PACKING="$PROJECT/cache/simultaneous_sidechain_packings/af26a032c5f53e4b75c752bea1b0838df50435845f50b4f0a927b035e7adef31.json"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
DEEP_SHA="4a4ffe4849b9da3fe2fd1af38b6b09a01f93e97735f8a3c8b7fcd591d3e51b14"
DEEP_WORKPLAN="$PROJECT/cache/rotamer_screen_workplans/$DEEP_SHA.json"
DEEP_SHARDS="$PROJECT/cache/rotamer_screen_shards/$DEEP_SHA"
RESULT="$TMP_ROOT/121R2L_generation4_three_state_rotamer_verified_contexts.json"
STDERR="$TMP_ROOT/121R2L_generation4_three_state_rotamer_verified_contexts.stderr"
SUMMARY="$TMP_ROOT/121R2L_SUMMARY.txt"
CSV="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4/action_evidence_states.csv"
LOG="$TMP_ROOT/121R2L_build_generation4_three_state_rotamer_verified_contexts.log"

mkdir -p "$TMP_ROOT" "$(dirname "$CSV")"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2L_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "RESULT=$RESULT"
    echo "STDERR=$STDERR"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$CONTEXT" "$PACKING" "$MASK" "$DEEP_WORKPLAN"; do
  test -f "$path" || fail 138 "MISSING:$path"
done
test -d "$DEEP_SHARDS" || fail 138 "DEEP_SHARD_ROOT_MISSING"

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
  "$PROJECT" "$CONTEXT" "$PACKING" "$MASK" "$DEEP_WORKPLAN" "$DEEP_SHARDS" "$CSV" "$RESULT" \
  >"$LOG" 2>"$STDERR" <<'PY'
import csv,hashlib,json,sys
from collections import Counter
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical,load_content_addressed
from foldbindrl.context.rotamer_verified import RotamerVerifiedContextBuilder,RotamerVerifiedContextStore,load_packing_artifact,SOURCE_CONTEXT_CONTRACT
from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader

project,context_path,packing_path,mask_path,workplan_path,shard_root,csv_path,result_path=map(Path,sys.argv[1:])
context_path,source=load_content_addressed(context_path,SOURCE_CONTEXT_CONTRACT)
packing_path,packing=load_packing_artifact(packing_path)
workplan_path,workplan=RotamerScreenWorkplanReader().load(workplan_path)
mask=json.loads(mask_path.read_text(encoding="utf-8"))
if mask.get("contract")!="geometry-bound-design-position-mask-collection-v1": raise RuntimeError("geometry mask contract differs")
mask_by_id={str(x["context_id"]):x for x in mask["records"]}
static_by_id={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}
tasks={str(x["task_id"]):x for x in workplan["tasks"]}
results={}
for path in sorted(shard_root.glob("shard_*.json")):
    doc=json.loads(path.read_text(encoding="utf-8"))
    if doc.get("workplan_sha256")!=workplan_path.stem: raise RuntimeError("deep shard workplan differs")
    for row in doc["task_results"]: results[str(row["task_id"])]=row
if len(results)!=int(workplan["task_count"]): raise RuntimeError("deep task result inventory incomplete")

base=RotamerVerifiedContextBuilder().build(source_contexts=source,source_context_sha256=context_path.stem,packing=packing,packing_sha256=packing_path.stem)
task_by_context_position={(str(x["context_id"]),int(x["residue_index_zero_based"])):x for x in tasks.values()}
rows=[]; totals=Counter()
for context in base["contexts"]:
    source_id=str(context["source_context_id"]); static=static_by_id[str(context["scaffold_static_id"])]
    order=str(static["amino_acid_order"]); topology=static["legal_action_mask"]
    design_positions=[int(x) for x in mask_by_id[source_id]["designable_interface_positions"]]
    query_mask=[[False]*20 for _ in range(int(context["sequence_length"]))]
    evidence=[]
    for position in design_positions:
        task=task_by_context_position.get((source_id,position)); result=results.get(str(task["task_id"])) if task else None
        tested=set(str(x["amino_acid"]) for x in task["amino_acids"]) if task else set()
        passed=set()
        if result:
            for candidate in result.get("pass_candidates",[]): passed.add(str(candidate["candidate"]["amino_acid"]))
        for index,aa in enumerate(order):
            if not bool(topology[position][index]): continue
            query_mask[position][index]=True
            if bool(context["rotamer_verified_action_mask"][position][index]): state="VERIFIED_FEASIBLE"
            elif aa in tested and aa not in passed: state="INFEASIBLE_BOUNDED_SOFT"
            else: state="UNKNOWN_QUERYABLE"
            totals[state]+=1
            record={"source_context_id":source_id,"verified_context_id":context["context_id"],"scaffold_id":context["scaffold_id"],"position":position,"residue_label":mask_by_id[source_id].get("residue_labels",{}).get(str(position),str(position+1)) if isinstance(mask_by_id[source_id].get("residue_labels"),dict) else str(position+1),"amino_acid":aa,"evidence_state":state,"hard_mask":False,"on_demand_queryable":state!="VERIFIED_FEASIBLE","soft_negative":state=="INFEASIBLE_BOUNDED_SOFT"}
            evidence.append(record); rows.append(record)
    context["geometry_design_mask_sha256"]=mask_path.stem
    context["geometry_designable_positions"]=design_positions
    context["mcts_queryable_action_mask"]=query_mask
    context["mcts_queryable_action_mask_fingerprint"]=hashlib.sha256(canonical(query_mask)).hexdigest()
    context["action_evidence_states"]=evidence
    context["action_evidence_state_counts"]=dict(sorted(Counter(x["evidence_state"] for x in evidence).items()))
    context["action_authority_contract"]={"outer_hard_boundary":"GEOMETRY_DESIGNABLE_AND_TOPOLOGY_LEGAL","verified_feasible":"PREFERRED_NOT_EXCLUSIVE","unknown_queryable":"LEGAL_TRIGGER_ON_DEMAND_QUERY","infeasible_bounded_soft":"LEGAL_WITH_SOFT_NEGATIVE_PRIOR","authoritative_infeasible":"HARD_MASK_ELIGIBLE_ONLY_AFTER_EXHAUSTIVE_PROOF"}

base["generation"]=4
base["data_namespace"]="generation4_fresh"
base["geometry_design_mask_sha256"]=mask_path.stem
base["deep_workplan_sha256"]=workplan_path.stem
base["action_evidence_state_counts"]=dict(sorted(totals.items()))
base["unknown_action_is_negative"]=False
base["bounded_negative_is_hard_mask"]=False
base["verified_action_mask_is_exclusive_search_space"]=False
base["eligibility"]["mcts_seed_root_upgrade_status"]="PENDING_THREE_STATE_ACTION_ADAPTER"
base["eligibility"]["production_mcts_eligible"]=False
base["eligibility"]["production_rl_training_eligible"]=False
base.pop("collection_fingerprint",None); base["collection_fingerprint"]=hashlib.sha256(canonical(base)).hexdigest()
stored,digest=RotamerVerifiedContextStore(project).write(base)

csv_path.parent.mkdir(parents=True,exist_ok=True)
with csv_path.open("w",newline="",encoding="utf-8") as handle:
    writer=csv.DictWriter(handle,fieldnames=list(rows[0])); writer.writeheader(); writer.writerows(rows)
result={"status":"PASS","artifact_sha256":digest,"cache_path":str(stored),"context_count":base["context_count"],"scaffold_count":base["scaffold_count"],"action_evidence_state_counts":base["action_evidence_state_counts"],"mcts_queryable_action_count":sum(totals.values()),"unknown_action_is_negative":False,"bounded_negative_is_hard_mask":False,"verified_action_mask_is_exclusive_search_space":False,"csv_path":str(csv_path),"production_mcts_eligible":False,"production_rl_training_eligible":False,"next_stage":"121R2M_WIRE_THREE_STATE_ACTION_ADAPTER_AND_BUILD_FRESH_ROOTS"}
result_path.write_text(json.dumps(result,sort_keys=True)+"\n",encoding="utf-8")
print(json.dumps(result,sort_keys=True))
PY
RUN_RC=$?
test "$RUN_RC" -eq 0 || fail 138 "THREE_STATE_VERIFIED_CONTEXT_BUILD_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1])); counts=v["action_evidence_state_counts"]
lines=["STAGE_121R2L_STATUS=PASS","GENERATION4_THREE_STATE_ROTAMER_VERIFIED_CONTEXTS_READY=true",f"CONTEXT_COUNT={v['context_count']}",f"SCAFFOLD_COUNT={v['scaffold_count']}",f"VERIFIED_FEASIBLE_ACTION_COUNT={counts.get('VERIFIED_FEASIBLE',0)}",f"UNKNOWN_QUERYABLE_ACTION_COUNT={counts.get('UNKNOWN_QUERYABLE',0)}",f"INFEASIBLE_BOUNDED_SOFT_ACTION_COUNT={counts.get('INFEASIBLE_BOUNDED_SOFT',0)}",f"MCTS_QUERYABLE_ACTION_COUNT={v['mcts_queryable_action_count']}","UNKNOWN_ACTION_IS_NEGATIVE=false","BOUNDED_NEGATIVE_IS_HARD_MASK=false","VERIFIED_ACTION_MASK_IS_EXCLUSIVE_SEARCH_SPACE=false",f"ARTIFACT={v['cache_path']}",f"ARTIFACT_SHA256={v['artifact_sha256']}",f"CSV={v['csv_path']}","PRODUCTION_MCTS_WIRED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n"); print("\n".join(lines))
PY
cat "$SUMMARY"
