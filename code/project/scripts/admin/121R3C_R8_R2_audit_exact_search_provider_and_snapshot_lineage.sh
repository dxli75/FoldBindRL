#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local PORT="$P/cache/mcts_terminal_candidate_portfolios/87ca40ef8a73c12e6d718d9a9e5b23e2f28483ea9505ca74ef67d585e4c96c11.json"
 local RESULT="$T/121R3C_R8_R2_exact_search_provider_lineage.json" STDERR="$T/121R3C_R8_R2.stderr" SUMMARY="$T/121R3C_R8_R2_SUMMARY.txt" LOG="$T/121R3C_R8_R2_audit_exact_search_provider_and_snapshot_lineage.log"
 :>"$LOG";:>"$STDERR";[ -x "$PY" ]&&[ -f "$PORT" ]||{ printf 'STAGE_121R3C_R8_R2_STATUS=FAIL\nRC=14882\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 148;}
 "$PY" - "$P" "$PORT" "$RESULT" <<'PY' >"$LOG" 2>"$STDERR"||rc=$?
import json,sys
from pathlib import Path
p,portp,out=map(Path,sys.argv[1:]);port=json.load(open(portp));cid='196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce'
rows=[x for x in port['candidates'] if str(x['candidate_id'])==cid]
if len(rows)!=1:raise RuntimeError('candidate inventory differs')
c=rows[0];snap_sha=str(c['source_snapshot_fingerprint']);candidates=[p/'cache/generation4_resumable_puct_tree_snapshots'/(snap_sha+'.json'),p/'cache/generation4_resumable_tree_snapshots'/(snap_sha+'.json')]
sp=next((x for x in candidates if x.is_file()),None)
if sp is None:raise RuntimeError('source snapshot artifact absent')
snap=json.load(open(sp));nodes={str(x.get('node_id')):x for x in snap.get('nodes',[])};path=[str(x) for x in c['search_path_node_ids']]
if any(x not in nodes for x in path):raise RuntimeError('candidate path absent from snapshot')
provider_keys=('packing_provider_id','on_demand_packing_provider_id','provider_id','packing_runtime_mode','provider_config','search_workplan_sha256','checkpoint_sha256')
def picked(d):return {k:d[k] for k in provider_keys if k in d}
path_rows=[]
for nid in path:
 n=nodes[nid];path_rows.append({'node_id':nid,'parent_node_id':n.get('parent_node_id'),'mutation_history':n.get('mutation_history'),'sequence':n.get('sequence'),'remaining_budget':n.get('remaining_budget'),'terminal_compatible_packing_fingerprints':n.get('terminal_compatible_packing_fingerprints'),'provider_metadata':picked(n)})
cfgp=p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json';cfg=json.load(open(cfgp))
source_hits=[]
for root in (p/'cache/on_demand_packing_decisions',p/'cache/on_demand_packing_evidence'):
 if not root.exists():continue
 needles=[str(x) for x in c['terminal_compatible_packing_fingerprints']]+[cid,str(c['context_id']),str(c['path_fingerprint'])]
 for f in root.rglob('*.json'):
  try:raw=f.read_text()
  except Exception:continue
  matched=[x for x in needles if x in raw]
  if matched:source_hits.append({'path':str(f),'matched_values':matched})
doc={'status':'PASS','contract':'stage121r3c-r8-r2-exact-search-provider-snapshot-lineage-v1','candidate_id':cid,'root_id':c['root_id'],'context_id':c['context_id'],'source_context_id':c.get('source_context_id'),'mutation_history':c['mutation_history'],'expected_packing_fingerprints':c['terminal_compatible_packing_fingerprints'],'source_snapshot':str(sp),'source_snapshot_fingerprint':snap_sha,'snapshot_provider_metadata':picked(snap),'snapshot_top_level_keys':sorted(snap.keys()),'path_nodes':path_rows,'configured_on_demand_packing':cfg.get('on_demand_packing'),'persistent_evidence_hit_count':len(source_hits),'persistent_evidence_hits':source_hits,'first_tier_replay_status':'REJECT_PROPOSED_ROTAMER_GEOMETRY','second_tier_replay_status':'FEASIBLE_BUT_FINGERPRINT_MISMATCH','source_artifacts_changed':False,'native_backup_executed':False,'model_and_checkpoint_changed':False,'training_resumed':False}
json.dump(doc,open(out,'w'),sort_keys=True);print('EXACT_SEARCH_PROVIDER_AND_SNAPSHOT_LINEAGE_AUDIT=PASS')
PY
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R8_R2_STATUS=FAIL';echo 'RC=14882';echo 'REASON=LINEAGE_AUDIT_FAILED';echo "STDERR=$STDERR";}|tee "$SUMMARY";return 148;fi
 local H;H="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["persistent_evidence_hit_count"])' "$RESULT")"
 { echo 'STAGE_121R3C_R8_R2_STATUS=PASS';echo 'EXACT_SEARCH_PROVIDER_AND_SNAPSHOT_LINEAGE_AUDIT_COMPLETE=true';echo 'CANDIDATE_COUNT=1';echo "PERSISTENT_EVIDENCE_HIT_COUNT=$H";echo 'SOURCE_ARTIFACTS_CHANGED=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3C_R8_R3_RESTORE_EXACT_SEARCH_PROVIDER_AUTHORITY_OR_CLOSE_AS_UNRECOVERABLE';echo "RESULT=$RESULT";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
