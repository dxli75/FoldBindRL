#!/usr/bin/env bash
set -uo pipefail

main(){
  local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
  local PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
  local T=/tmp/a_x rc=0
  local CHEM="$P/cache/mcts_portfolio_interface_chemistry/0816115fce813ad2f5fc0c39ee0852e7cd9f86aa85968f3776b0c62052e48cc1.json"
  local VALID="$P/cache/mcts_portfolio_complex_validity_gates/29eb9676bd7d40c972622a143d9acc0ad9f36f70d430fcbf7d555fa06b075e97.json"
  local INTERFACE="$P/cache/mcts_portfolio_complex_interface_evidence/787b44a4082ed15569c3826ac8fa69eb27cd15b5c62c5348abea53aa3e8dbea5.json"
  local MONOMER="$P/cache/mcts_portfolio_monomer_gates/2bce817ed9f244e6fd1fbc76e041c4d69e62020adf46ab5c3150f6240e936573.json"
  local ANCHOR_BUILDER="$P/scripts/data/cache_mcts_portfolio_anchor_realization.py"
  local TERMINAL_BUILDER="$P/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"
  local AUTH="$T/121R3C_anchor_authorities.json" AR="$T/121R3C_anchor_realization.json"
  local TR="$T/121R3C_terminal_reward.json" STDERR="$T/121R3C.stderr"
  local SUMMARY="$T/121R3C_SUMMARY.txt" LOG="$T/121R3C_build_wave0_anchor_realization_and_terminal_reward.log"
  :>"$LOG"; :>"$STDERR"
  for x in "$PY" "$CHEM" "$VALID" "$INTERFACE" "$MONOMER" "$ANCHOR_BUILDER" "$TERMINAL_BUILDER"; do
    [ -e "$x" ] || { echo "MISSING=$x" >>"$LOG"; rc=1; }
  done
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R3C_STATUS=FAIL\nRC=148\nREASON=PREREQUISITE_MISSING\nLOG=%s\n' "$LOG" | tee "$SUMMARY"; return 148; }

  "$PY" - "$P" "$CHEM" "$MONOMER" "$AUTH" <<'PY' >>"$LOG" 2>"$STDERR" || rc=$?
import json,sys
from pathlib import Path
p,chem_path,monomer_path,out=map(Path,sys.argv[1:])
chem=json.load(open(chem_path,encoding='utf-8'))
mon=json.load(open(monomer_path,encoding='utf-8'))
need_roots={str(x['root_id']) for x in chem['results']}
need_contexts={str(x['context_id']) for x in chem['results']}

def docs(directory,contract):
    for path in sorted(directory.glob('*.json')):
        try:
            doc=json.load(open(path,encoding='utf-8'))
        except Exception:
            continue
        if doc.get('contract')==contract:
            yield path,doc

selected=[]
for rp,roots in docs(p/'cache'/'packing_bound_seed_roots','packing-bound-mcts-seed-root-collection-v1'):
    if bool(roots.get('terminal_identity_alias_collection',False)): continue
    root_by_context={str(x.get('context_id')):x for x in roots.get('roots',[])}
    if not need_contexts.issubset(root_by_context): continue
    vsha=roots.get('verified_context_artifact_sha256')
    vp=p/'cache'/'rotamer_verified_contexts'/f'{vsha}.json'
    if not vp.is_file(): continue
    verified=json.load(open(vp,encoding='utf-8'))
    if verified.get('contract')!='rotamer-verified-mcts-context-collection-v1': continue
    context_ids={str(x.get('context_id')) for x in verified.get('contexts',[])}
    if not need_contexts.issubset(context_ids): continue
    psha=verified.get('packing_artifact_sha256')
    pp=p/'cache'/'simultaneous_sidechain_packings'/f'{psha}.json'
    if not pp.is_file(): continue
    packing=json.load(open(pp,encoding='utf-8'))
    if packing.get('contract')!='simultaneous-sidechain-packing-v1': continue
    source_ids={str(x.get('source_context_id')) for x in verified.get('contexts',[]) if str(x.get('context_id')) in need_contexts}
    packed_ids={str(x.get('context_id')) for x in packing.get('contexts',[])}
    if not source_ids.issubset(packed_ids): continue
    # The wave portfolio root_id is immutable tree identity.  Rebind the genuine
    # packing seed selected by verified context without changing its physical state.
    import hashlib
    candidate_by_context={str(x['context_id']):x for x in chem['results']}
    alias_roots=[]
    for cid in sorted(need_contexts):
        base=dict(root_by_context[cid]); candidate=candidate_by_context[cid]
        base['packing_seed_root_id']=str(base.get('root_id'))
        base['root_id']=str(candidate['root_id'])
        base['terminal_identity_alias']=True
        base['terminal_candidate_id']=str(candidate['candidate_id'])
        alias_roots.append(base)
    alias_doc=dict(roots); alias_doc['roots']=alias_roots
    alias_doc['root_count']=len(alias_roots); alias_doc['context_count']=len(need_contexts)
    alias_doc['terminal_identity_alias_collection']=True
    alias_doc.pop('collection_fingerprint',None); alias_doc.pop('artifact_sha256',None)
    payload=json.dumps(alias_doc,sort_keys=True,separators=(',',':')).encode()
    digest=hashlib.sha256(payload).hexdigest()
    alias_path=p/'cache'/'packing_bound_seed_roots'/(digest+'.json')
    if alias_path.exists() and alias_path.read_bytes()!=payload:
        raise RuntimeError('terminal root alias content collision')
    if not alias_path.exists(): alias_path.write_bytes(payload)
    selected.append((alias_path,vp,pp))
if len(selected)!=1:
    raise RuntimeError(f'expected exactly one authoritative packing chain, found {len(selected)}')
rp,vp,pp=selected[0]
portfolio_sha=mon.get('source_portfolio_sha256')
portfolio=p/'cache'/'mcts_terminal_candidate_portfolios'/f'{portfolio_sha}.json'
if not portfolio.is_file():
    raise RuntimeError('monomer-bound terminal portfolio is absent')
result={'status':'PASS','candidate_count':len(need_contexts),'packing_root_artifact':str(rp),
        'verified_context_artifact':str(vp),'simultaneous_packing_artifact':str(pp),
        'portfolio_artifact':str(portfolio),'terminal_information_used_for_authority_selection':False}
json.dump(result,open(out,'w',encoding='utf-8'),sort_keys=True)
print('R3C_ANCHOR_AUTHORITY_PREFLIGHT=PASS')
PY
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R3C_STATUS=FAIL\nRC=148\nREASON=ANCHOR_AUTHORITY_PREFLIGHT_FAILED\nSTDERR=%s\nLOG=%s\n' "$STDERR" "$LOG" | tee "$SUMMARY"; return 148; }

  local ROOTS VERIFIED PACKING PORTFOLIO
  ROOTS="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["packing_root_artifact"])' "$AUTH")"
  VERIFIED="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["verified_context_artifact"])' "$AUTH")"
  PACKING="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["simultaneous_packing_artifact"])' "$AUTH")"
  PORTFOLIO="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["portfolio_artifact"])' "$AUTH")"
  PYTHONPATH="$P/src" "$PY" "$ANCHOR_BUILDER" --project-root "$P" --chemistry-artifact "$CHEM" \
    --validity-gate-artifact "$VALID" --packing-root-artifact "$ROOTS" \
    --verified-context-artifact "$VERIFIED" --simultaneous-packing-artifact "$PACKING" \
    --expected-candidate-count 2 --write >"$AR" 2>>"$STDERR" || rc=$?
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R3C_STATUS=FAIL\nRC=148\nREASON=ANCHOR_REALIZATION_FAILED\nSTDERR=%s\n' "$STDERR" | tee "$SUMMARY"; return 148; }
  local ANCHOR; ANCHOR="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$AR")"
  PYTHONPATH="$P/src" "$PY" "$TERMINAL_BUILDER" --project-root "$P" --portfolio-artifact "$PORTFOLIO" \
    --monomer-gate-artifact "$MONOMER" --interface-evidence-artifact "$INTERFACE" \
    --validity-gate-artifact "$VALID" --chemistry-artifact "$CHEM" \
    --anchor-realization-artifact "$ANCHOR" --expected-candidate-count 8 --write >"$TR" 2>>"$STDERR" || rc=$?
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R3C_STATUS=FAIL\nRC=148\nREASON=TERMINAL_REWARD_FAILED\nSTDERR=%s\n' "$STDERR" | tee "$SUMMARY"; return 148; }
  "$PY" - "$AR" "$TR" <<'PY' >>"$LOG" 2>&1 || rc=$?
import json,sys
a,t=(json.load(open(x)) for x in sys.argv[1:])
assert a['status']=='PASS' and a['candidate_count']==2 and a['roundtrip_verified'] is True
assert t['status']=='PASS' and t['candidate_count']==8 and t['rewarded_candidate_count']==2
assert t['backup_ready_count']==7 and t['roundtrip_verified'] is True
print('R3C_TERMINAL_REWARD_AUDIT=PASS')
PY
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R3C_STATUS=FAIL\nRC=148\nREASON=POST_BUILD_AUDIT_FAILED\n' | tee "$SUMMARY"; return 148; }
  local TERMINAL; TERMINAL="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$TR")"
  { echo 'STAGE_121R3C_STATUS=PASS'; echo 'WAVE0_ANCHOR_REALIZATION_COMPLETE=true';
    echo 'WAVE0_TERMINAL_REWARD_COMPLETE=true'; echo 'TOTAL_CANDIDATE_COUNT=8';
    echo 'REWARDED_CANDIDATE_COUNT=2'; echo 'BACKUP_READY_COUNT=7'; echo "ANCHOR_REALIZATION=$ANCHOR";
    echo "TERMINAL_EVALUATION=$TERMINAL"; echo 'SCORE_IS_AFFINITY=false';
    echo 'NATIVE_BACKUP_EXECUTED=false'; echo 'REPLAY_BUILT=false';
    echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false';
    echo 'NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP'; echo "LOG=$LOG"; } | tee "$SUMMARY"
}
main "$@"
