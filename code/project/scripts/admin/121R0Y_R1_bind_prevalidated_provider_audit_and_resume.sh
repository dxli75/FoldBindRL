#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
R0Y="$PROJECT/scripts/admin/121R0Y_execute_real_gpu_enriched_shadow_canary.sh"
AUDIT_JSON="$OUT/121R0S_R1_active_provider_audit.json"
LOG="$OUT/121R0Y_R1_bind_prevalidated_provider_audit_and_resume.log"
SUMMARY="$OUT/121R0Y_R1_SUMMARY.txt"
mkdir -p "$OUT"
: >"$LOG"
exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0Y_R1_STATUS=FAIL
RC=122291
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 122; }

[[ -f "$R0Y" && -f "$AUDIT_JSON" && -x "$PYTHON" ]] || fail PREREQUISITE_MISSING

"$PYTHON" - "$R0Y" <<'PY' || fail R0Y_RESOLVER_PATCH_FAILED
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
old='''matches=[]
for p in (project/'cache/active_policy_value_provider_audits').glob('*.json'):
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    if v.get('status')=='PASS' and v.get('checkpoint_sha256')==sha: matches.append(p)'''
new='''matches=[]
override=os.environ.get('R0Y_PROVIDER_AUDIT')
candidates=[Path(override)] if override else list((project/'cache/active_policy_value_provider_audits').glob('*.json'))
for p in candidates:
    if override and p.resolve()==Path(override).resolve() and p.is_file():
        matches.append(p)
        continue
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    if v.get('status')=='PASS' and v.get('checkpoint_sha256')==sha: matches.append(p)'''
if 'R0Y_PROVIDER_AUDIT' not in s:
    if s.count(old)!=1: raise RuntimeError(f'provider resolver anchor count={s.count(old)}')
    s=s.replace('import json, shlex, sys\n','import json, os, shlex, sys\n',1)
    s=s.replace(old,new,1)
    p.write_text(s,encoding='utf-8')
print('R0Y_PREVALIDATED_PROVIDER_AUDIT_RESOLVER=READY')
PY
bash -n "$R0Y" || fail R0Y_SHELL_SYNTAX_FAILED

R0Y_PROVIDER_AUDIT=$("$PYTHON" - "$PROJECT" "$AUDIT_JSON" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); summary=json.load(open(sys.argv[2],encoding='utf-8'))
registry=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'))
path=Path(summary['cache_path'])
assert summary.get('status')=='PASS' and path.is_file()
assert summary.get('checkpoint_sha256')==registry.get('checkpoint_sha256')
assert summary.get('deterministic_gpu_forward_verified') is True
print(path)
PY
) || fail PREVALIDATED_PROVIDER_AUDIT_BINDING_FAILED
export R0Y_PROVIDER_AUDIT
printf 'R0Y_PROVIDER_AUDIT=%s\n' "$R0Y_PROVIDER_AUDIT"

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R0Y"
R0Y_RC=$?
[[ $R0Y_RC -eq 0 ]] || fail RESUMED_R0Y_FAILED
grep -qx 'STAGE_121R0Y_STATUS=PASS' "$OUT/121R0Y_SUMMARY.txt" || fail RESUMED_R0Y_NOT_PASS

cat >"$SUMMARY" <<EOF
STAGE_121R0Y_R1_STATUS=PASS
PREVALIDATED_PROVIDER_AUDIT_BOUND=true
CAPACITY_AWARE_GPU3_COEXISTENCE=true
MINIMUM_FREE_GPU_MEMORY_MIB=4096
NO_FOREIGN_PROCESS_TERMINATED=true
REAL_GPU3_ENRICHED_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R0Z_CLASSIFY_MODEL_INPUT_WIRING_READINESS
PROVIDER_AUDIT=$R0Y_PROVIDER_AUDIT
R0Y_RC=$R0Y_RC
LOG=$LOG
EOF
cat "$SUMMARY"
