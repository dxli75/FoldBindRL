#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0S_R1_build_missing_active_provider_audit_and_resume.log"
SUMMARY="$OUT/121R0S_R1_SUMMARY.txt"
AUDIT_JSON="$OUT/121R0S_R1_active_provider_audit.json"
AUDIT_STDERR="$OUT/121R0S_R1_active_provider_audit.stderr"
R0S="$PROJECT/scripts/admin/121R0S_execute_bounded_production_shadow_canary.sh"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0S_R1_STATUS=FAIL
RC=12172
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 121; }

[[ -x "$PYTHON" && -f "$R0S" ]] || fail PREREQUISITE_MISSING
FREE=$(nvidia-smi -i 3 --query-gpu=memory.free --format=csv,noheader,nounits | head -n1 | tr -d ' ')
[[ "$FREE" =~ ^[0-9]+$ && "$FREE" -ge 4096 ]] || fail GPU3_CAPACITY_UNAVAILABLE

export CUDA_VISIBLE_DEVICES=3
PYTHONPATH="$PROJECT/src" "$PYTHON" \
  "$PROJECT/scripts/diagnostics/audit_active_policy_value_provider.py" \
  --project-root "$PROJECT" --target-id pdl1_generic_v1 \
  --context-artifact "$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json" \
  --verified-context-artifact "$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json" \
  --packing-root-artifact "$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json" \
  --packing-feature-artifact "$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json" \
  --field-artifact "$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json" \
  --scaffold-root "$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds" \
  --physical-gpu-id 3 --sample-limit 16 --write \
  >"$AUDIT_JSON" 2>"$AUDIT_STDERR" || fail ACTIVE_PROVIDER_AUDIT_FAILED

if "$PYTHON" - "$PROJECT" "$AUDIT_JSON" <<'PY'
import json,sys
from pathlib import Path
project=Path(sys.argv[1]); value=json.load(open(sys.argv[2],encoding='utf-8'))
registry=json.load(open(project/'releases/model_registry/pdl1_generic_v1/CURRENT.json',encoding='utf-8'))
assert value['status']=='PASS'
assert value['checkpoint_sha256']==registry['checkpoint_sha256']
assert value['deterministic_gpu_forward_verified'] is True
assert Path(value['cache_path']).is_file()
print('CURRENT_ACTIVE_PROVIDER_AUDIT=PASS')
PY
then
  :
else
  fail ACTIVE_PROVIDER_AUDIT_IDENTITY_FAILED
fi

PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R0S"
R0S_RC=$?
[[ $R0S_RC -eq 0 ]] || fail RESUMED_R0S_FAILED
grep -qx 'STAGE_121R0S_STATUS=PASS' "$OUT/121R0S_SUMMARY.txt" || fail RESUMED_R0S_NOT_PASS

cat >"$SUMMARY" <<EOF
STAGE_121R0S_R1_STATUS=PASS
MISSING_ACTIVE_PROVIDER_AUDIT_BUILT=true
ACTIVE_CHECKPOINT_BINDING_VERIFIED=true
DETERMINISTIC_GPU_FORWARD_VERIFIED=true
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NO_FOREIGN_PROCESS_TERMINATED=true
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
AUDIT=$AUDIT_JSON
AUDIT_STDERR=$AUDIT_STDERR
R0S_RC=$R0S_RC
LOG=$LOG
EOF
cat "$SUMMARY"
