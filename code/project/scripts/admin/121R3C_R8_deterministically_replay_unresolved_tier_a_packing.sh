#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local PORT="$P/cache/mcts_terminal_candidate_portfolios/87ca40ef8a73c12e6d718d9a9e5b23e2f28483ea9505ca74ef67d585e4c96c11.json"
 local ROOTS="$P/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
 local VERIFIED="$P/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
 local RESULT="$T/121R3C_R8_unresolved_tier_a_packing_replay.json" STDERR="$T/121R3C_R8.stderr" SUMMARY="$T/121R3C_R8_SUMMARY.txt" LOG="$T/121R3C_R8_deterministically_replay_unresolved_tier_a_packing.log"
 :>"$LOG";:>"$STDERR";for x in "$PY" "$PORT" "$ROOTS" "$VERIFIED";do [ -e "$x" ]||rc=1;done
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R8_STATUS=FAIL\nRC=1488\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 148;}
 PYTHONPATH="$P/src" "$PY" - "$P" "$PORT" "$ROOTS" "$VERIFIED" "$RESULT" <<'PY' >"$LOG" 2>"$STDERR"||rc=$?
import hashlib,json,sys
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer
p,portp,rootp,verifiedp,out=map(Path,sys.argv[1:]);port=json.load(open(portp));roots=json.load(open(rootp));cfg=json.load(open(p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json'));a=cfg['artifacts'];pc=cfg['on_demand_packing']
cid='196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce'
matches=[x for x in port['candidates'] if str(x['candidate_id'])==cid]
if len(matches)!=1: raise RuntimeError('unresolved Tier A candidate inventory differs')
c=dict(matches[0]);rb={str(x['root_id']):x for x in roots['roots']};base=dict(rb[str(c['root_id'])])
history=c.get('mutation_history');initial=str(base.get('initial_sequence') or base.get('sequence') or '')
if not initial or not isinstance(history,list) or not history: raise RuntimeError('Tier A seed replay state incomplete')
budget=int(c.get('remaining_budget',-1))+len(history)
source=str(c.get('source_context_id') or base.get('source_context_id') or '')
seed={**base,'root_id':str(c['root_id']),'context_id':str(c['context_id']),'source_context_id':source,'sequence':initial,
      'initial_mcts_state':{'context_id':str(c['context_id']),'sequence':initial,'mutation_history':[],'remaining_budget':budget,
                            'viable_packing_fingerprints':[],'rotamer_assignments':[]}}
r=OnDemandTerminalPackingReplayer(project_root=p,context_artifact=p/a['context'],verified_context_artifact=verifiedp,
 field_artifact=p/a['field'],rotamer_index_artifact=pc['rotamer_index_artifact'],geometry_audit=pc['geometry_audit'],
 scaffold_root=p/a['scaffold_root'],receptor=pc['receptor'],candidate_limit=16,cumulative_probability=.99)
try: value=r.replay(c,seed_root=seed)
finally: r.close()
expected=sorted(map(str,c['terminal_compatible_packing_fingerprints']));observed=sorted(map(str,value['root']['compatible_packing_fingerprints']))
if expected!=observed: raise RuntimeError('search and replay packing fingerprints differ')
core={'contract':'stage121r3c-r8-unresolved-tier-a-deterministic-packing-replay-v1','status':'PASS','candidate_id':cid,
 'root_id':c['root_id'],'context_id':c['context_id'],'source_context_id':source,'sequence':c['sequence'],'mutation_history':history,
 'initial_mutation_budget':budget,'provider_config':'16_BY_0.99','packing_fingerprint_count':len(observed),'search_fingerprints':expected,'replay_fingerprints':observed,
 'fingerprint_equality_verified':True,'replay':value,'physical_labels_fabricated':False,'native_backup_executed':False,
 'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R3C_R9_MATERIALIZE_REPLAYED_TIER_A_EVIDENCE_AND_REBUILD_REWARD'}
raw=canonical(core);sha=hashlib.sha256(raw).hexdigest();root=p/'cache/generation4_tier_a_terminal_packing_replays';root.mkdir(parents=True,exist_ok=True);dest=root/(sha+'.json')
if dest.exists() and dest.read_bytes()!=raw: raise RuntimeError('Tier A replay collision')
if not dest.exists():dest.write_bytes(raw)
json.dump({'status':'PASS','artifact_sha256':sha,'cache_path':str(dest),'candidate_id':cid,'packing_fingerprint_count':len(observed),
 'fingerprint_equality_verified':True,'physical_labels_fabricated':False,'next_stage':core['next_stage']},open(out,'w'),sort_keys=True)
print('UNRESOLVED_TIER_A_DETERMINISTIC_PACKING_REPLAY=PASS')
PY
 if [ "$rc" -ne 0 ];then { echo 'STAGE_121R3C_R8_STATUS=FAIL';echo 'RC=1488';echo 'REASON=DETERMINISTIC_TIER_A_PACKING_REPLAY_FAILED';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "RESULT=$RESULT";echo "STDERR=$STDERR";echo "LOG=$LOG";}|tee "$SUMMARY";return 148;fi
 local ART N;ART="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$RESULT")";N="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["packing_fingerprint_count"])' "$RESULT")"
 { echo 'STAGE_121R3C_R8_STATUS=PASS';echo 'UNRESOLVED_TIER_A_DETERMINISTIC_PACKING_REPLAY_COMPLETE=true';echo 'CANDIDATE_COUNT=1';echo "REPLAYED_PACKING_FINGERPRINT_COUNT=$N";echo 'SEARCH_AND_REPLAY_FINGERPRINTS_EQUAL=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "ARTIFACT=$ART";echo 'NEXT_STAGE=121R3C_R9_MATERIALIZE_REPLAYED_TIER_A_EVIDENCE_AND_REBUILD_REWARD';echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
