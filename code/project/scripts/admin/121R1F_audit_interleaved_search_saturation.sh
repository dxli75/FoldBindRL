#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
WAVE="$PROJECT/cache/interleaved_mcts_wave_runs/56ade562338fea65deb5d6d2e238482debc44972c3e64996e8ac5d52d1c45a2b.json"
RESULT=/tmp/a_x/121R1F_search_saturation_audit.json
SUMMARY=/tmp/a_x/121R1F_SUMMARY.txt
[ -f "$WAVE" ] || { echo "STAGE_121R1F_STATUS=FAIL"; echo "REASON=WAVE1_MANIFEST_MISSING"; exit 121; }
"$PYTHON" - "$PROJECT" "$WAVE" "$RESULT" "$SUMMARY" <<'PY'
import collections,json,pathlib,sys
p,wpath,out,summary=map(pathlib.Path,sys.argv[1:])
w=json.loads(wpath.read_text())
ledger=json.loads(pathlib.Path(w["terminal_candidate_ledger_cache_path"]).read_text())
issued=set(map(str,ledger["issued_node_ids"])); rows=[]
for ref in w["tree_snapshot_artifacts"]:
 sp=pathlib.Path(ref.get("cache_path") or p/"cache/interleaved_mcts_tree_snapshots"/(ref["artifact_sha256"]+".json"))
 s=json.loads(sp.read_text()); nodes=s["nodes"]; nodes=list(nodes.values()) if isinstance(nodes,dict) else nodes
 depth=collections.Counter(); reasons=collections.Counter(); terminal=[]; rejected=0; exhausted=0; leaves=0
 for n in nodes:
  d=len(n.get("mutation_history") or []); depth[d]+=1
  if not n.get("child_action_keys"): leaves+=1
  r=n.get("provider_rejected_actions") or []; rejected+=len(r)
  if n.get("packing_frontier_exhausted",False): exhausted+=1
  if (n.get("mutation_history") and n.get("terminal_compatible_packing_fingerprints")): terminal.append(n)
 for obj in (s,):
  stack=[obj]
  while stack:
   x=stack.pop()
   if isinstance(x,dict):
    for k,v in x.items():
     if k in ("reason","decision_reason","status") and isinstance(v,str) and (v.startswith("REJECT_") or v.startswith("FAIL_")): reasons[v]+=1
     stack.append(v)
   elif isinstance(x,list): stack.extend(x)
 counters=s.get("counters",{})
 rows.append({"root_id":s["root_id"],"node_count":len(nodes),"leaf_count":leaves,"depth_counts":dict(sorted(depth.items())),"maximum_depth":max(depth,default=0),"terminal_compatible_node_count":len(terminal),"issued_terminal_node_count":sum(str(n["node_id"]) in issued for n in terminal),"unissued_terminal_node_count":sum(str(n["node_id"]) not in issued for n in terminal),"provider_rejected_action_count":rejected,"packing_frontier_exhausted_node_count":exhausted,"inherited_terminal_fallback_backup_count":counters.get("inherited_terminal_fallback_backup_count",0),"on_demand_request_count":counters.get("on_demand_request_count",0),"on_demand_feasible_count":counters.get("on_demand_feasible_count",0),"on_demand_rejection_count":counters.get("on_demand_rejection_count",0),"rejection_reason_counts":dict(reasons)})
tot=lambda k:sum(int(r[k]) for r in rows)
unissued=tot("unissued_terminal_node_count"); terminal=tot("terminal_compatible_node_count"); exhausted=tot("packing_frontier_exhausted_node_count"); rejected=tot("provider_rejected_action_count")
if unissued:
 classification="FRESH_CANDIDATES_EXIST_BUT_CONTEXT_SEQUENCE_OR_REQUEST_ID_DEDUPLICATION_BLOCKS_ISSUE"
elif exhausted and exhausted>=sum(r["leaf_count"] for r in rows):
 classification="PACKING_FRONTIER_EXHAUSTION"
elif rejected:
 classification="POLICY_ACTIONS_EXPANDED_BUT_ON_DEMAND_PACKING_REJECTIONS_PREVENT_NEW_TERMINALS"
elif terminal and terminal==tot("issued_terminal_node_count"):
 classification="TREE_REVISITS_ONLY_ALREADY_ISSUED_TERMINALS"
else:
 classification="INSUFFICIENT_EXPANSION_DEPTH_OR_MUTATION_BUDGET"
doc={"status":"PASS","contract":"stage121r1f-search-saturation-audit-v1","source_wave_manifest":str(wpath),"wave_index":w["wave_index"],"fresh_terminal_request_count":w["fresh_terminal_request_count"],"issued_candidate_count":len(issued),"root_count":len(rows),"roots":rows,"terminal_compatible_node_count":terminal,"issued_terminal_node_count":tot("issued_terminal_node_count"),"unissued_terminal_node_count":unissued,"provider_rejected_action_count":rejected,"packing_frontier_exhausted_node_count":exhausted,"primary_classification":classification,"model_and_checkpoint_changed":False,"tree_snapshot_changed":False,"ledger_changed":False,"next_stage":"121R1G_REPAIR_SEARCH_YIELD_BASED_ON_R1F_CLASSIFICATION"}
out.write_text(json.dumps(doc,sort_keys=True,indent=2)+"\n")
lines=["STAGE_121R1F_STATUS=PASS","SOURCE_PROCESSING=READ_ONLY",f"PRIMARY_CLASSIFICATION={classification}",f"TERMINAL_COMPATIBLE_NODE_COUNT={terminal}",f"ISSUED_TERMINAL_NODE_COUNT={doc['issued_terminal_node_count']}",f"UNISSUED_TERMINAL_NODE_COUNT={unissued}",f"PROVIDER_REJECTED_ACTION_COUNT={rejected}",f"PACKING_FRONTIER_EXHAUSTED_NODE_COUNT={exhausted}",f"ROOT_DETAILS={json.dumps(rows,sort_keys=True,separators=(',',':'))}","MODEL_AND_CHECKPOINT_CHANGED=false","TREE_SNAPSHOT_CHANGED=false","LEDGER_CHANGED=false","NEXT_STAGE=121R1G_REPAIR_SEARCH_YIELD_BASED_ON_R1F_CLASSIFICATION",f"RESULT={out}"]
summary.write_text("\n".join(lines)+"\n"); print("\n".join(lines))
PY
RC=$?
cat "$SUMMARY" 2>/dev/null
exit "$RC"
