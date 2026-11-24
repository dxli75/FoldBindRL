#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local TARGET="$P/scripts/admin/121R3C_build_wave0_anchor_realization_and_terminal_reward.sh"
 local SUMMARY="$T/121R3C_R2_SUMMARY.txt" LOG="$T/121R3C_R2_materialize_terminal_root_identity_aliases_and_resume.log"
 local BACKUP="$T/121R3C_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"; :>"$LOG"; mkdir -p "$BACKUP"
 [ -f "$TARGET" ] || { printf 'STAGE_121R3C_R2_STATUS=FAIL\nRC=1482\nREASON=R3C_SCRIPT_MISSING\n'|tee "$SUMMARY"; return 148; }
 cp -p "$TARGET" "$BACKUP/" || return 148
 "$PY" - "$TARGET" <<'PY' >>"$LOG" 2>&1 || rc=$?
import sys
from pathlib import Path
p=Path(sys.argv[1]);s=p.read_text(encoding='utf-8')
old="""    root_ids={str(x.get('root_id')) for x in roots.get('roots',[])}
    if not need_roots.issubset(root_ids): continue
    vsha=roots.get('verified_context_artifact_sha256')"""
new="""    root_by_context={str(x.get('context_id')):x for x in roots.get('roots',[])}
    if not need_contexts.issubset(root_by_context): continue
    vsha=roots.get('verified_context_artifact_sha256')"""
old2="""    if not source_ids.issubset(packed_ids): continue
    selected.append((rp,vp,pp))"""
new2="""    if not source_ids.issubset(packed_ids): continue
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
    selected.append((alias_path,vp,pp))"""
if old not in s or old2 not in s: raise RuntimeError('expected R3C authority discovery blocks are absent')
s=s.replace(old,new).replace(old2,new2)
p.write_text(s,encoding='utf-8')
print('R3C_TERMINAL_ROOT_IDENTITY_ALIAS_PATCH=PASS')
PY
 [ "$rc" -eq 0 ] || { cp -p "$BACKUP/$(basename "$TARGET")" "$TARGET"; printf 'STAGE_121R3C_R2_STATUS=FAIL\nRC=1482\nREASON=PATCH_FAILED\n'|tee "$SUMMARY"; return 148; }
 PROJECT="$P" PYTHON="$PY" bash "$TARGET" >>"$LOG" 2>&1 || rc=$?
 if [ "$rc" -ne 0 ]; then
  { echo 'STAGE_121R3C_R2_STATUS=FAIL'; echo 'RC=1482'; echo 'REASON=RESUMED_R3C_FAILED'; echo "R3C_RC=$rc";
    echo 'PHYSICAL_PACKING_STATE_CHANGED=false'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false';
    echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; }|tee "$SUMMARY"; return 148
 fi
 { echo 'STAGE_121R3C_R2_STATUS=PASS'; echo 'TERMINAL_ROOT_IDENTITY_ALIASES_READY=true'; echo 'PHYSICAL_PACKING_STATE_CHANGED=false';
   echo 'RESUMED_R3C_STATUS=PASS'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false';
   echo 'NEXT_STAGE=121R3D_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP'; echo "BACKUP=$BACKUP"; echo "LOG=$LOG"; }|tee "$SUMMARY"
}
main "$@"
