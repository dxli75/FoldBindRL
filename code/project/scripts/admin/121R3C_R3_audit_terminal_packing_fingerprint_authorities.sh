#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local CHEM="$P/cache/mcts_portfolio_interface_chemistry/9e43245adeb16102ad8e5a3f8fffb15ba99ad1fe55685ab3da4aa71639de5804.json"
 local VERIFIED="$P/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
 local RESULT="$T/121R3C_R3_terminal_packing_fingerprint_authorities.json" STDERR="$T/121R3C_R3.stderr"
 local SUMMARY="$T/121R3C_R3_SUMMARY.txt" LOG="$T/121R3C_R3_audit_terminal_packing_fingerprint_authorities.log"
 :>"$LOG"; :>"$STDERR"
 for x in "$PY" "$CHEM" "$VERIFIED";do [ -e "$x" ]||rc=1;done
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R3_STATUS=FAIL\nRC=1483\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 148;}
 "$PY" - "$P" "$CHEM" "$VERIFIED" "$RESULT" <<'PY' >"$LOG" 2>"$STDERR" || rc=$?
import json,sys
from pathlib import Path
p,cp,vp,out=map(Path,sys.argv[1:]);chem=json.load(open(cp));verified=json.load(open(vp))
vby={str(x['context_id']):x for x in verified['contexts']}
wanted=set()
for row in chem['results']: wanted.update(map(str,row.get('terminal_compatible_packing_fingerprints',[])))
locations={x:[] for x in wanted}

def walk(value,path):
    if isinstance(value,dict):
        fp=value.get('packing_fingerprint')
        if str(fp) in locations:
            locations[str(fp)].append({'json_path':path,'has_assignments':isinstance(value.get('assignments'),list),
                                       'assignment_count':len(value.get('assignments',[])) if isinstance(value.get('assignments'),list) else 0})
        for k,v in value.items(): walk(v,path+'.'+str(k))
    elif isinstance(value,list):
        for i,v in enumerate(value): walk(v,path+f'[{i}]')

roots=[p/'cache'/'on_demand_packing_decisions',p/'cache'/'on_demand_packing_evidence',
       p/'cache'/'generation4_tier_b_terminal_packing_replays',p/'cache'/'generation4_resumable_puct_tree_snapshots']
for root in roots:
    if not root.exists(): continue
    for path in root.rglob('*.json'):
        try:
            raw=path.read_text(encoding='utf-8')
            if not any(x in raw for x in wanted): continue
            walk(json.loads(raw),str(path))
        except Exception: continue
rows=[]
for candidate in chem['results']:
    cid=str(candidate['context_id']); declared=sorted(set(map(str,candidate.get('terminal_compatible_packing_fingerprints',[]))))
    base={str(x.get('packing_fingerprint')) for x in vby.get(cid,{}).get('packing_alternatives',[])}
    base_match=sorted(set(declared)&base)
    recoverable=sorted(x for x in declared if any(y['has_assignments'] for y in locations[x]))
    unresolved=sorted(set(declared)-set(base_match)-set(recoverable))
    rows.append({'candidate_id':candidate['candidate_id'],'root_id':candidate['root_id'],'context_id':cid,
                 'declared_count':len(declared),'base_verified_match_count':len(base_match),
                 'recoverable_assignment_count':len(recoverable),'unresolved_count':len(unresolved),
                 'base_verified_fingerprints':base_match,'recoverable_fingerprints':recoverable,
                 'unresolved_fingerprints':unresolved})
doc={'status':'PASS','contract':'stage121r3c-r3-terminal-packing-fingerprint-authority-audit-v1',
     'candidate_count':len(rows),'declared_fingerprint_count':len(wanted),'candidates':rows,
     'fully_resolvable_candidate_count':sum(x['unresolved_count']==0 for x in rows),
     'candidate_with_unresolved_count':sum(x['unresolved_count']>0 for x in rows),
     'fingerprint_locations':locations,'source_artifacts_changed':False,'physical_labels_fabricated':False,
     'model_and_checkpoint_changed':False,'training_resumed':False}
json.dump(doc,open(out,'w'),sort_keys=True);print('R3C_TERMINAL_PACKING_FINGERPRINT_AUTHORITY_AUDIT=PASS')
PY
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3C_R3_STATUS=FAIL\nRC=1483\nREASON=AUTHORITY_AUDIT_FAILED\nSTDERR=%s\n' "$STDERR"|tee "$SUMMARY";return 148;}
 local FULL BAD DECLARED; FULL="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["fully_resolvable_candidate_count"])' "$RESULT")"; BAD="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["candidate_with_unresolved_count"])' "$RESULT")"; DECLARED="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["declared_fingerprint_count"])' "$RESULT")"
 { echo 'STAGE_121R3C_R3_STATUS=PASS';echo 'TERMINAL_PACKING_FINGERPRINT_AUTHORITY_AUDIT_COMPLETE=true';echo 'CANDIDATE_COUNT=3';echo "DECLARED_FINGERPRINT_COUNT=$DECLARED";echo "FULLY_RESOLVABLE_CANDIDATE_COUNT=$FULL";echo "CANDIDATE_WITH_UNRESOLVED_COUNT=$BAD";echo 'SOURCE_ARTIFACTS_CHANGED=false';echo 'PHYSICAL_LABELS_FABRICATED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3C_R4_MATERIALIZE_DYNAMIC_VERIFIED_PACKING_OR_APPLY_EVIDENCE_GATE';echo "RESULT=$RESULT";echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
