#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0S_R2_bind_exact_provider_audit_path_and_resume.log"
SUMMARY="$OUT/121R0S_R2_SUMMARY.txt"
R0S="$PROJECT/scripts/admin/121R0S_execute_bounded_production_shadow_canary.sh"
AUDIT_JSON="$OUT/121R0S_R1_active_provider_audit.json"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0S_R2_STATUS=FAIL
RC=12173
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 121; }

[[ -f "$R0S" && -f "$AUDIT_JSON" && -x "$PYTHON" ]] || fail PREREQUISITE_MISSING

if ! "$PYTHON" - "$R0S" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
if 'R0S_PROVIDER_AUDIT' not in s:
    s=s.replace('import json, shlex, sys\n','import json, os, shlex, sys\n',1)
    old='''matches=[]\nfor p in (project/'cache/active_policy_value_provider_audits').glob('*.json'):\n    try: v=json.load(open(p,encoding='utf-8'))\n    except Exception: continue\n    if v.get('status')=='PASS' and v.get('checkpoint_sha256')==sha: matches.append(p)'''
    new='''matches=[]\noverride=os.environ.get('R0S_PROVIDER_AUDIT')\ncandidates=[Path(override)] if override else list((project/'cache/active_policy_value_provider_audits').glob('*.json'))\nfor p in candidates:\n    try: v=json.load(open(p,encoding='utf-8'))\n    except Exception: continue\n    if v.get('status')=='PASS' and v.get('checkpoint_sha256')==sha: matches.append(p)'''
    if s.count(old)!=1: raise RuntimeError(f'provider audit resolver anchor count={s.count(old)}')
    s=s.replace(old,new,1); p.write_text(s,encoding='utf-8')
print('EXACT_PROVIDER_AUDIT_OVERRIDE_READY=true')
PY
then fail R0S_AUDIT_OVERRIDE_PATCH_FAILED; fi
bash -n "$R0S" || fail R0S_SHELL_SYNTAX_FAILED

R0S_PROVIDER_AUDIT=$("$PYTHON" - "$PROJECT" "$AUDIT_JSON" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); audit=json.load(open(sys.argv[2],encoding='utf-8'))
registry=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'))
path=Path(audit['cache_path'])
assert audit['status']=='PASS' and path.is_file()
assert audit['checkpoint_sha256']==registry['checkpoint_sha256']
print(path)
PY
) || fail EXACT_AUDIT_PATH_VALIDATION_FAILED
export R0S_PROVIDER_AUDIT
printf 'R0S_PROVIDER_AUDIT=%s\n' "$R0S_PROVIDER_AUDIT"

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R0S"
R0S_RC=$?
[[ $R0S_RC -eq 0 ]] || fail RESUMED_R0S_FAILED
grep -qx 'STAGE_121R0S_STATUS=PASS' "$OUT/121R0S_SUMMARY.txt" || fail RESUMED_R0S_NOT_PASS

cat >"$SUMMARY" <<EOF
STAGE_121R0S_R2_STATUS=PASS
EXACT_ACTIVE_PROVIDER_AUDIT_PATH_BOUND=true
PROVIDER_AUDIT_REEXECUTED=false
ACTIVE_CHECKPOINT_BINDING_VERIFIED=true
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NO_FOREIGN_PROCESS_TERMINATED=true
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
PROVIDER_AUDIT=$R0S_PROVIDER_AUDIT
R0S_RC=$R0S_RC
LOG=$LOG
EOF
cat "$SUMMARY"
