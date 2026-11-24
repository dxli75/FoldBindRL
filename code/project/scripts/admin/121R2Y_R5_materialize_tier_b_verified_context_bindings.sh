#!/usr/bin/env bash
set -euo pipefail
P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";T=/tmp/a_x
REPLAY="$P/cache/generation4_tier_b_terminal_packing_replays/b84462ba82e1e04e4051cdbf6e72ea5a0d5a69c949008508d2a3f32eeee465ab.json"
OUT="$P/cache/generation4_tier_b_verified_context_bindings";RESULT="$T/121R2Y_R5_tier_b_verified_context_bindings.json";STDERR="$T/121R2Y_R5_tier_b_verified_context_bindings.stderr";SUMMARY="$T/121R2Y_R5_SUMMARY.txt";LOG="$T/121R2Y_R5_materialize_tier_b_verified_context_bindings.log"
mkdir -p "$OUT";:>"$LOG";:>"$STDERR"
fail(){ { echo 'STAGE_121R2Y_R5_STATUS=FAIL';echo 'RC=1445';echo "REASON=$1";echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "STDERR=$STDERR";echo "LOG=$LOG";}|tee "$SUMMARY";exit 144;}
[ -x "$PY" ]&&[ -f "$REPLAY" ]||fail PREREQUISITE_MISSING
"$PY" - "$REPLAY" "$OUT" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY' || fail MATERIALIZATION_FAILED
import hashlib,json,os,pathlib,sys,tempfile
src_path,out_root,result_path=map(pathlib.Path,sys.argv[1:]);src=json.loads(src_path.read_text())
def canonical(x):return json.dumps(x,sort_keys=True,separators=(',',':'),ensure_ascii=False).encode()
if src.get('contract')!='stage121r2y-r4-generation4-tier-b-terminal-packing-replay-v1' or src.get('status')!='PASS' or src.get('fingerprint_equality_verified') is not True:raise RuntimeError('authoritative replay contract differs')
if len(src.get('candidates',[]))!=2:raise RuntimeError('Tier B candidate inventory differs')
contexts=[];packing_contexts=[];roots=[];bindings=[];seen_candidates=set();total=0
for row in src['candidates']:
 c=str(row['candidate_id']);r=row['replay'];v=dict(r['verified_context']);pc=dict(r['packing_context']);root=dict(r['root']);alts=list(v.get('packing_alternatives',[]));fps=sorted(str(x['packing_fingerprint']) for x in alts)
 if c in seen_candidates or not fps or fps!=sorted(root.get('compatible_packing_fingerprints',[])):raise RuntimeError('candidate or packing fingerprint binding differs')
 seen_candidates.add(c);source=str(row['source_context_id']);sequence=str(row['sequence']);vid=hashlib.sha256(canonical({'contract':'generation4-terminal-candidate-verified-context-v1','candidate_id':c,'source_context_id':source,'sequence':sequence,'packing_fingerprints':fps})).hexdigest()
 v.update({'contract':'rotamer-verified-mcts-context-v1','context_id':vid,'source_context_id':source,'scaffold_id':str(row['scaffold_id']),'pose_id':str(row['pose_id']),'parent_sequence':sequence,'sequence_length':len(sequence),'packing_alternatives':alts,'terminal_candidate_id':c,'terminal_replay_fingerprint':str(r['replay_fingerprint'])})
 root.update({'context_id':vid,'source_context_id':source,'parent_sequence':sequence,'initial_sequence':sequence,'terminal_candidate_id':c});pc.update({'source_context_id':source,'terminal_candidate_id':c})
 contexts.append(v);packing_contexts.append(pc);roots.append(root);bindings.append({'candidate_id':c,'root_id':str(row['root_id']),'verified_context_id':vid,'source_context_id':source,'pose_id':str(row['pose_id']),'scaffold_id':str(row['scaffold_id']),'sequence':sequence,'packing_fingerprints':fps});total+=len(fps)
if len({x['context_id'] for x in contexts})!=2 or total!=28:raise RuntimeError('materialized verified identity/count differs')
doc={'contract':'generation4-tier-b-terminal-verified-context-binding-collection-v1','status':'PASS','source_replay_artifact_sha256':src_path.stem,'candidate_count':2,'context_count':2,'packing_fingerprint_count':total,'fingerprint_equality_verified':True,'physical_labels_fabricated':False,'contexts':contexts,'packing_contexts':packing_contexts,'roots':roots,'candidate_bindings':bindings,'next_stage':'121R2Y_R6_BUILD_COMBINED_WAVE0_VERIFIED_PORTFOLIO_AND_BOLTZ_WORKPLAN'}
payload=canonical(doc);sha=hashlib.sha256(payload).hexdigest();out_root.mkdir(parents=True,exist_ok=True);dest=out_root/(sha+'.json')
if dest.exists() and dest.read_bytes()!=payload:raise RuntimeError('content-address collision')
if not dest.exists():
 fd,tmp=tempfile.mkstemp(prefix='.tier_b_verified_',dir=out_root)
 try:
  with os.fdopen(fd,'wb') as h:h.write(payload);h.flush();os.fsync(h.fileno())
  os.replace(tmp,dest)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
result={'status':'PASS','artifact_sha256':sha,'cache_path':str(dest),'candidate_count':2,'verified_context_count':2,'packing_fingerprint_count':total,'fingerprint_equality_verified':True,'physical_labels_fabricated':False,'next_stage':doc['next_stage']};result_path.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
PY
art="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$RESULT")";sha="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$RESULT")"
{ echo 'STAGE_121R2Y_R5_STATUS=PASS';echo 'TIER_B_VERIFIED_CONTEXT_BINDINGS_READY=true';echo 'TIER_B_CANDIDATE_COUNT=2';echo 'TIER_B_VERIFIED_CONTEXT_COUNT=2';echo 'PACKING_FINGERPRINT_COUNT=28';echo 'SEARCH_AND_REPLAY_FINGERPRINTS_EQUAL=true';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'BOLTZ_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo "ARTIFACT=$art";echo "ARTIFACT_SHA256=$sha";echo 'NEXT_STAGE=121R2Y_R6_BUILD_COMBINED_WAVE0_VERIFIED_PORTFOLIO_AND_BOLTZ_WORKPLAN';echo "LOG=$LOG";}|tee "$SUMMARY"
