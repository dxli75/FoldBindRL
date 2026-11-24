#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x
 local PORT="$P/cache/generation4_terminal_candidate_portfolios/34c859c733b25ebae8f0dc10d0e789f6caa31d1476ce327a1045b0cb8c010640.json"
 local ROOTS="$P/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
 local RESULT="$T/121R2Y_R4_tier_b_terminal_packing_replay.json" STDERR="$T/121R2Y_R4_tier_b_terminal_packing_replay.stderr" SUMMARY="$T/121R2Y_R4_SUMMARY.txt" LOG="$T/121R2Y_R4_deterministically_replay_tier_b_terminal_packing.log" rc=0
 : >"$LOG";: >"$STDERR";[ -x "$PY" ]&&[ -f "$PORT" ]&&[ -f "$ROOTS" ]||{ printf 'STAGE_121R2Y_R4_STATUS=FAIL\nRC=1444\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;}
 PYTHONPATH="$P/src" "$PY" - "$P" "$PORT" "$ROOTS" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY' || rc=$?
import hashlib,json,pathlib,sys
from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer
p=pathlib.Path(sys.argv[1]);port=json.load(open(sys.argv[2]));roots=json.load(open(sys.argv[3]));out=pathlib.Path(sys.argv[4]);cfg=json.loads((p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts'];pc=cfg['on_demand_packing'];rb={str(x['root_id']):x for x in roots['roots']};cs=[dict(x,candidate_id=x['request_id']) for x in port['candidates'] if x.get('root_tier')=='TIER_B_UNVERIFIED_QUERYABLE']
if len(cs)!=2:raise RuntimeError('Tier B candidate inventory differs')
r=OnDemandTerminalPackingReplayer(project_root=p,context_artifact=p/a['context'],verified_context_artifact=p/a['verified_contexts'],field_artifact=p/a['field'],rotamer_index_artifact=pc['rotamer_index_artifact'],geometry_audit=pc['geometry_audit'],scaffold_root=p/a['scaffold_root'],receptor=pc['receptor'],candidate_limit=32,cumulative_probability=.995)
try:
 rows=[]
 for c in cs:
  seed=rb.get(str(c['root_id']));
  if seed is None:raise RuntimeError('Tier B seed root absent')
  seed=dict(seed)
  authoritative_source=str(c['context_id'])
  recorded_source=str(seed.get('source_context_id',authoritative_source))
  if recorded_source!=authoritative_source:raise RuntimeError('Tier B root/source context binding differs')
  seed['context_id']=authoritative_source
  seed['source_context_id']=authoritative_source
  initial_sequence=str(seed.get('initial_sequence') or seed.get('sequence') or '')
  history=c.get('mutation_history')
  if not initial_sequence or not isinstance(history,list) or not history:raise RuntimeError('Tier B authoritative seed sequence/history absent')
  initial_budget=int(c.get('remaining_budget',-1))+len(history)
  if initial_budget<1 or initial_budget!=4:raise RuntimeError('Tier B initial mutation budget cannot be losslessly restored')
  seed['sequence']=initial_sequence
  seed['initial_mcts_state']={'context_id':authoritative_source,'sequence':initial_sequence,'mutation_history':[],'remaining_budget':initial_budget,'viable_packing_fingerprints':[],'rotamer_assignments':[]}
  value=r.replay(c,seed_root=seed)
  observed=value['root']['compatible_packing_fingerprints'];expected=sorted(c['terminal_compatible_packing_fingerprints'])
  if sorted(observed)!=expected:raise RuntimeError('replay packing fingerprints differ')
  rows.append({'candidate_id':c['request_id'],'root_id':c['root_id'],'source_context_id':c['context_id'],'pose_id':c['pose_id'],'scaffold_id':c['scaffold_id'],'sequence':c['sequence'],'mutation_history':c['mutation_history'],'expected_packing_fingerprint_count':len(expected),'replayed_packing_fingerprint_count':len(observed),'replay':value})
finally:r.close()
core={'contract':'stage121r2y-r4-generation4-tier-b-terminal-packing-replay-v1','status':'PASS','candidate_count':len(rows),'packing_fingerprint_count':sum(x['replayed_packing_fingerprint_count'] for x in rows),'provider_config':'32_BY_0.995','fingerprint_equality_verified':True,'physical_labels_fabricated':False,'candidates':rows,'next_stage':'121R2Y_R5_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS'};payload=json.dumps(core,sort_keys=True,separators=(',',':')).encode();sha=hashlib.sha256(payload).hexdigest();root=p/'cache/generation4_tier_b_terminal_packing_replays';root.mkdir(parents=True,exist_ok=True);dest=root/(sha+'.json');dest.write_bytes(payload) if not dest.exists() else None
out.write_text(json.dumps({'status':'PASS','artifact_sha256':sha,'cache_path':str(dest),'candidate_count':len(rows),'packing_fingerprint_count':core['packing_fingerprint_count'],'fingerprint_equality_verified':True,'physical_labels_fabricated':False,'next_stage':core['next_stage']},sort_keys=True)+'\n');print(json.dumps(json.load(open(out)),sort_keys=True))
PY
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R2Y_R4_STATUS=FAIL';echo 'RC=1444';echo 'REASON=DETERMINISTIC_TIER_B_PACKING_REPLAY_FAILED';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "RESULT=$RESULT";echo "STDERR=$STDERR";echo "LOG=$LOG";}|tee "$SUMMARY";return 144;fi
 local art count;art="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$RESULT")";count="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["packing_fingerprint_count"])' "$RESULT")"
 { echo 'STAGE_121R2Y_R4_STATUS=PASS';echo 'TIER_B_DETERMINISTIC_TERMINAL_PACKING_REPLAY_COMPLETE=true';echo 'TIER_B_CANDIDATE_COUNT=2';echo "REPLAYED_PACKING_FINGERPRINT_COUNT=$count";echo 'SEARCH_AND_REPLAY_FINGERPRINTS_EQUAL=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'BOLTZ_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "ARTIFACT=$art";echo 'NEXT_STAGE=121R2Y_R5_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS';echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
