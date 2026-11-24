#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
SOURCE="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
PORTFOLIO="$PROJECT/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
MASK="$PROJECT/cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json"
OUT_ROOT="$PROJECT/cache/generation4_queryable_mcts_contexts"
CSV="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4/tier_b_unknown_queryable_contexts.csv"
RESULT="$TMP_ROOT/121R2P_tier_b_unknown_queryable_context_adapter.json"
SUMMARY="$TMP_ROOT/121R2P_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2P_tier_b_unknown_queryable_context_adapter.stderr"
LOG="$TMP_ROOT/121R2P_build_tier_b_unknown_queryable_context_adapter.log"

mkdir -p "$TMP_ROOT" "$OUT_ROOT" "$(dirname "$CSV")"
: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2P_STATUS=FAIL"; echo "RC=$rc"; echo "REASON=$reason"; echo "MODEL_AND_CHECKPOINT_CHANGED=false"; echo "TRAINING_RESUMED=false"; echo "LOG=$LOG"; } | tee "$SUMMARY"; exit "$rc"; }
for p in "$PYTHON" "$SOURCE" "$PORTFOLIO" "$MASK"; do test -f "$p" || fail 144 "MISSING:$p"; done

"$PYTHON" - "$SOURCE" "$PORTFOLIO" "$MASK" "$OUT_ROOT" "$CSV" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import csv,hashlib,json,os,sys,tempfile
from pathlib import Path
source_path,portfolio_path,mask_path,out_root,csv_path,result_path=map(Path,sys.argv[1:])
load=lambda p:json.loads(p.read_text(encoding="utf-8"))
source,portfolio,masks=load(source_path),load(portfolio_path),load(mask_path)
context_by_id={str(x["context_id"]):x for x in source["contexts"]}
static_by_id={str(x["scaffold_static_id"]):x for x in source["scaffolds"]}
mask_by_id={str(x["context_id"]):x for x in masks["records"]}
tier_b=[x for x in portfolio["roots"] if x["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE"]
if len(tier_b)!=502:raise RuntimeError("Tier B root inventory is not 502")
records=[]; csv_rows=[]; total_actions=0
for root in tier_b:
    cid=str(root["source_context_id"]); ctx=context_by_id[cid]; static=static_by_id[str(ctx["scaffold_static_id"])]; mask=mask_by_id[cid]
    sequence=root["initial_sequence"]; order=str(static["amino_acid_order"]); legal=static["legal_action_mask"]
    positions=[int(x) for x in mask["designable_interface_positions"]]
    query=[[False]*len(order) for _ in range(len(sequence))]; count=0
    for pos in positions:
        for aa_index,aa in enumerate(order):
            allowed=bool(legal[pos][aa_index]) and aa!=sequence[pos]
            query[pos][aa_index]=allowed
            if allowed:
                count+=1
                csv_rows.append({"portfolio_root_id":root["root_id"],"source_context_id":cid,"scaffold_id":root["scaffold_id"],"position":pos,"amino_acid":aa,"evidence_state":"UNKNOWN_QUERYABLE","hard_mask":False,"requires_on_demand_packing":True})
    if count<1:raise RuntimeError("Tier B context has no queryable action: "+cid)
    total_actions+=count
    mask_fp=hashlib.sha256(json.dumps(query,sort_keys=True,separators=(",",":")).encode()).hexdigest()
    records.append({"context_id":cid,"portfolio_root_id":root["root_id"],"scaffold_id":root["scaffold_id"],"scaffold_static_id":root["scaffold_static_id"],"initial_sequence":sequence,"sequence_length":len(sequence),"geometry_designable_positions":positions,"unknown_queryable_action_mask":query,"unknown_queryable_action_mask_fingerprint":mask_fp,"unknown_queryable_action_count":count,"packing_alternatives":[],"initial_packing_state":"UNQUERIED","on_demand_packing_required":True,"unknown_action_is_negative":False,"bounded_negative_is_hard_mask":False,"terminal_information_used":False,"mcts_tree_status":"PENDING_QUERYABLE_CONTEXT_RUNTIME_ADAPTER"})
core={"contract":"generation4-unknown-queryable-mcts-context-collection-v1","status":"PASS","target_id":source["target_id"],"generation":4,"data_namespace":"generation4_fresh","source_context_artifact_sha256":source_path.stem,"root_portfolio_sha256":portfolio_path.stem,"geometry_design_mask_sha256":mask_path.stem,"context_count":len(records),"scaffold_count":len({x["scaffold_id"] for x in records}),"unknown_queryable_action_count":total_actions,"records":records,"unknown_action_is_negative":False,"bounded_negative_is_hard_mask":False,"on_demand_packing_required":True,"production_mcts_wired":False,"tree_snapshot_runtime_wired":False,"training_resumed":False,"next_stage":"121R2Q_WIRE_QUERYABLE_CONTEXT_RUNTIME_AND_RESUMABLE_TREE_SNAPSHOT"}
payload=json.dumps(core,sort_keys=True,separators=(",",":")).encode();digest=hashlib.sha256(payload).hexdigest();out=out_root/(digest+".json");out.write_bytes(payload)
with csv_path.open("w",newline="",encoding="utf-8") as h:
 w=csv.DictWriter(h,fieldnames=list(csv_rows[0]));w.writeheader();w.writerows(csv_rows)
result={"status":"PASS","artifact":str(out),"artifact_sha256":digest,"context_count":len(records),"scaffold_count":core["scaffold_count"],"unknown_queryable_action_count":total_actions,"first_rotation_context_count":22,"unknown_action_is_negative":False,"on_demand_packing_required":True,"production_mcts_wired":False,"tree_snapshot_runtime_wired":False,"csv":str(csv_path),"next_stage":core["next_stage"]}
result_path.write_text(json.dumps(result,sort_keys=True)+"\n");print(json.dumps(result,sort_keys=True))
PY
RC=$?; test "$RC" -eq 0 || fail 144 "TIER_B_QUERYABLE_CONTEXT_BUILD_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));lines=["STAGE_121R2P_STATUS=PASS","TIER_B_UNKNOWN_QUERYABLE_CONTEXT_ADAPTER_READY=true",f"CONTEXT_COUNT={v['context_count']}",f"SCAFFOLD_COUNT={v['scaffold_count']}",f"UNKNOWN_QUERYABLE_ACTION_COUNT={v['unknown_queryable_action_count']}",f"FIRST_ROTATION_CONTEXT_COUNT={v['first_rotation_context_count']}","UNKNOWN_ACTION_IS_NEGATIVE=false","BOUNDED_NEGATIVE_IS_HARD_MASK=false","ON_DEMAND_PACKING_REQUIRED=true","PACKING_ALTERNATIVES_FABRICATED=false","TERMINAL_INFORMATION_USED=false","PRODUCTION_MCTS_WIRED=false","TREE_SNAPSHOT_RUNTIME_WIRED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"ARTIFACT={v['artifact']}",f"ARTIFACT_SHA256={v['artifact_sha256']}",f"CSV={v['csv']}",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n");print("\n".join(lines))
PY
cat "$SUMMARY"
