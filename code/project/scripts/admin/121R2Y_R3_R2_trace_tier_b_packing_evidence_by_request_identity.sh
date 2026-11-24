#!/usr/bin/env bash
set -uo pipefail

main() {
  local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
  local PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
  local PORT="$P/cache/generation4_terminal_candidate_portfolios/34c859c733b25ebae8f0dc10d0e789f6caa31d1476ce327a1045b0cb8c010640.json"
  local SNAP="$P/cache/generation4_resumable_puct_tree_snapshots"
  local DEC="$P/cache/on_demand_packing_decisions"
  local RESULT=/tmp/a_x/121R2Y_R3_R2_tier_b_packing_evidence_trace.json
  local STDERR=/tmp/a_x/121R2Y_R3_R2_tier_b_packing_evidence_trace.stderr
  local SUMMARY=/tmp/a_x/121R2Y_R3_R2_SUMMARY.txt
  local LOG=/tmp/a_x/121R2Y_R3_R2_trace_tier_b_packing_evidence_by_request_identity.log
  local rc=0
  : > "$LOG"; : > "$STDERR"
  [ -x "$PY" ] && [ -f "$PORT" ] && [ -d "$SNAP" ] && [ -d "$DEC" ] || { printf 'STAGE_121R2Y_R3_R2_STATUS=FAIL\nRC=14432\nREASON=PREREQUISITE_MISSING\n' | tee "$SUMMARY"; return 144; }
  "$PY" - "$PORT" "$SNAP" "$DEC" "$RESULT" > "$LOG" 2> "$STDERR" <<'PY' || rc=$?
import json,pathlib,sys
port_path,snap_root,decision_root,out=map(pathlib.Path,sys.argv[1:])
port=json.loads(port_path.read_text()); cs=[x for x in port['candidates'] if x.get('root_tier')=='TIER_B_UNVERIFIED_QUERYABLE']
if len(cs)!=2: raise SystemExit('Tier B candidate inventory differs')

def contains(obj, needles):
    if isinstance(obj,dict): return any(contains(v,needles) for v in obj.values())
    if isinstance(obj,list): return any(contains(v,needles) for v in obj)
    return isinstance(obj,str) and obj in needles

decision_docs=[]
needles={str(c['context_id']) for c in cs}|{str(c['pose_id']) for c in cs}|{str(c['request_id']) for c in cs}
for path in decision_root.rglob('*.json'):
    try: doc=json.loads(path.read_text())
    except Exception: continue
    if contains(doc,needles):
        decision_docs.append({'path':str(path.resolve()),'top_level_keys':sorted(doc) if isinstance(doc,dict) else [],'contract':doc.get('contract') if isinstance(doc,dict) else None,'document':doc})

rows=[]
for c in cs:
    sp=snap_root/(str(c['source_snapshot_fingerprint'])+'.json')
    if not sp.is_file(): raise SystemExit('source snapshot is absent:'+str(sp))
    snap=json.loads(sp.read_text()); node=next((x for x in snap.get('nodes',[]) if str(x.get('node_id'))==str(c['node_id'])),None)
    if node is None: raise SystemExit('candidate node absent from bound snapshot')
    parent=None
    if node.get('parent_node_id') is not None: parent=next((x for x in snap.get('nodes',[]) if str(x.get('node_id'))==str(node['parent_node_id'])),None)
    related=[x for x in decision_docs if contains(x['document'],{str(c['context_id']),str(c['pose_id']),str(c['request_id'])})]
    rows.append({'candidate_id':c['request_id'],'root_id':c['root_id'],'context_id':c['context_id'],'pose_id':c['pose_id'],'node_id':c['node_id'],'mutation_history':c['mutation_history'],'snapshot_path':str(sp.resolve()),'snapshot_contract':snap.get('contract'),'snapshot_top_level_keys':sorted(snap),'node_keys':sorted(node),'node_document':node,'parent_node_keys':sorted(parent) if isinstance(parent,dict) else [],'related_decision_document_count':len(related),'related_decision_paths':[x['path'] for x in related],'related_decision_contracts':sorted({str(x['contract']) for x in related})})
core={'contract':'stage121r2y-r3-r2-tier-b-packing-evidence-trace-v1','status':'PASS','tier_b_candidate_count':2,'request_identity_related_decision_document_count':len(decision_docs),'candidates':rows,'physical_labels_fabricated':False,'model_and_checkpoint_changed':False,'training_resumed':False}
out.write_text(json.dumps(core,sort_keys=True)+'\n');print(json.dumps(core,sort_keys=True))
PY
  if [ "$rc" -ne 0 ]; then { echo 'STAGE_121R2Y_R3_R2_STATUS=FAIL'; echo 'RC=14432'; echo 'REASON=TIER_B_EVIDENCE_TRACE_FAILED'; echo "RESULT=$RESULT"; echo "STDERR=$STDERR"; echo "LOG=$LOG"; } | tee "$SUMMARY"; return 144; fi
  local docs
  docs="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["request_identity_related_decision_document_count"])' "$RESULT")"
  { echo 'STAGE_121R2Y_R3_R2_STATUS=PASS'; echo 'TIER_B_BOUND_SNAPSHOT_NODES_TRACED=true'; echo "REQUEST_IDENTITY_RELATED_DECISION_DOCUMENT_COUNT=$docs"; echo 'PHYSICAL_LABELS_FABRICATED=false'; echo 'BOLTZ_EXECUTED=false'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo 'NEXT_STAGE=121R2Y_R4_MATERIALIZE_OR_RECOMPUTE_TIER_B_VERIFIED_BINDINGS'; echo "RESULT=$RESULT"; echo "LOG=$LOG"; } | tee "$SUMMARY"
}
main "$@"
