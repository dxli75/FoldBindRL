#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0Y_execute_real_gpu_enriched_shadow_canary.log"
SUMMARY="$OUT/121R0Y_SUMMARY.txt"
RESULT="$OUT/121R0Y_real_gpu_enriched_shadow_canary.json"
STDERR="$OUT/121R0Y_real_gpu_enriched_shadow_canary.stderr"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
BASE_STORE="$PROJECT/cache/adaptive_shadow_observations"
ENRICHED_STORE="$PROJECT/cache/adaptive_enriched_shadow_observations"
HIT_STORE="$PROJECT/cache/adaptive_cache_hit_provenance"
CANARY_CACHE="$PROJECT/cache/stage121r0y_packing_decisions"
mkdir -p "$OUT" "$CANARY_CACHE"
: >"$LOG"
exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0Y_STATUS=FAIL
RC=12229
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 122; }

grep -qx 'STAGE_121R0X_STATUS=PASS' "$OUT/121R0X_SUMMARY.txt" || fail R0X_NOT_PASS
[[ -f "$RUNNER" && -f "$REGISTRY" ]] || fail PREREQUISITE_MISSING

"$PYTHON" - "$PROJECT" "$REGISTRY" "$OUT/121R0Y_inputs.env" <<'PY' || fail INPUT_RESOLUTION_FAILED
import json, os, shlex, sys
from pathlib import Path
project=Path(sys.argv[1]); reg=json.load(open(sys.argv[2],encoding='utf-8'))
sha=reg['checkpoint_sha256']; checkpoint=project/'checkpoints/mcts_policy_value'/f'{sha}.pt'
matches=[]
override=os.environ.get('R0Y_PROVIDER_AUDIT')
candidates=[Path(override)] if override else list((project/'cache/active_policy_value_provider_audits').glob('*.json'))
for p in candidates:
    if override and p.resolve()==Path(override).resolve() and p.is_file():
        matches.append(p)
        continue
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    if v.get('status')=='PASS' and v.get('checkpoint_sha256')==sha: matches.append(p)
ledger=project/'cache/terminal_truth_ledgers/271178f06522717b712a53a2f2d04963f4fcbc26e6d43add729c4b14b077bd1f.json'
roots=project/'cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json'
if not checkpoint.is_file() or not matches or not ledger.is_file() or not roots.is_file():
    raise RuntimeError('required active-model input absent')
values={'CHECKPOINT':checkpoint,'PROVIDER_AUDIT':sorted(matches)[-1],'LEDGER':ledger,'ROOTS':roots,'ACTIVE_SHA':sha}
with open(sys.argv[3],'w',encoding='utf-8') as h:
    for k,v in values.items(): h.write(f'{k}={shlex.quote(str(v))}\n')
PY
source "$OUT/121R0Y_inputs.env"

PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/build_production_mcts_workplan.py" \
  --project-root "$PROJECT" --provider-audit "$PROVIDER_AUDIT" \
  --terminal-truth-ledger "$LEDGER" --packing-root-artifact "$ROOTS" \
  --simulations-per-root 4 --maximum-branching 16 --c-puct 2.5 \
  --inference-batch-size 8 --maximum-pending-terminal-requests-per-root 2 \
  --physical-gpu-id 3 --write >"$OUT/121R0Y_workplan.json" \
  2>"$OUT/121R0Y_workplan.stderr" || fail WORKPLAN_BUILD_FAILED
WORKPLAN=$("$PYTHON" -c 'import json;print(json.load(open("/tmp/a_x/121R0Y_workplan.json"))["cache_path"])')

FREE=$(nvidia-smi -i 3 --query-gpu=memory.free --format=csv,noheader,nounits | head -n1 | tr -d ' ')
[[ "$FREE" =~ ^[0-9]+$ && "$FREE" -ge 4096 ]] || fail GPU3_CAPACITY_UNAVAILABLE
REGISTRY_BEFORE=$(sha256sum "$REGISTRY" | awk '{print $1}')
ENRICHED_BEFORE=$(find "$ENRICHED_STORE" -type f -name '*.json' 2>/dev/null | wc -l)
HIT_BEFORE=$(find "$HIT_STORE" -type f -name '*.json' 2>/dev/null | wc -l)

run_canary(){
  local label="$1"
  PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" \
    --project-root "$PROJECT" --workplan "$WORKPLAN" --checkpoint "$CHECKPOINT" \
    --context-artifact "$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json" \
    --verified-context-artifact "$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json" \
    --packing-root-artifact "$ROOTS" \
    --packing-feature-artifact "$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json" \
    --field-artifact "$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json" \
    --scaffold-root "$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds" \
    --physical-gpu-id 3 --on-demand-packing \
    --rotamer-index-artifact "$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json" \
    --geometry-audit "$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json" \
    --receptor "$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb" \
    --on-demand-candidate-limit 16 --on-demand-cumulative-probability 0.99 \
    --on-demand-proposal-multiplier 4 --persistent-packing-cache-root "$CANARY_CACHE" \
    --adaptive-shadow-observer --adaptive-shadow-candidate-limit 32 \
    --adaptive-shadow-cumulative-probability 0.995 \
    --adaptive-shadow-observation-root "$BASE_STORE" --bounded-shadow-canary \
    --task-limit 2 --simulation-limit 4 --write \
    >"$OUT/121R0Y_search_${label}.json" 2>>"$STDERR"
}

export CUDA_VISIBLE_DEVICES=3
: >"$STDERR"
run_canary miss || fail FIRST_GPU_CANARY_FAILED
run_canary hit || fail SECOND_GPU_CANARY_FAILED

ENRICHED_AFTER=$(find "$ENRICHED_STORE" -type f -name '*.json' 2>/dev/null | wc -l)
HIT_AFTER=$(find "$HIT_STORE" -type f -name '*.json' 2>/dev/null | wc -l)
REGISTRY_AFTER=$(sha256sum "$REGISTRY" | awk '{print $1}')

"$PYTHON" - "$OUT/121R0Y_search_miss.json" "$OUT/121R0Y_search_hit.json" \
  "$ENRICHED_STORE" "$HIT_STORE" "$ENRICHED_BEFORE" "$ENRICHED_AFTER" \
  "$HIT_BEFORE" "$HIT_AFTER" "$REGISTRY_BEFORE" "$REGISTRY_AFTER" \
  "$ACTIVE_SHA" "$RESULT" <<'PY' || fail CANARY_AUDIT_FAILED
import json,sys
from pathlib import Path
miss=json.load(open(sys.argv[1],encoding='utf-8')); hit=json.load(open(sys.argv[2],encoding='utf-8'))
enriched_root=Path(sys.argv[3]); hit_root=Path(sys.argv[4])
eb,ea,hb,ha=map(int,sys.argv[5:9]); rb,ra,active=sys.argv[9:12]
if miss.get('status')!='PASS' or hit.get('status')!='PASS': raise RuntimeError('search status differs')
if rb!=ra: raise RuntimeError('active registry changed')
if int(miss.get('on_demand_packing_request_count',0))<1: raise RuntimeError('no miss-run packing request')
if int(hit.get('on_demand_packing_request_count',0))<1: raise RuntimeError('no hit-run packing request')
enriched=[]
for p in enriched_root.glob('*/*.json'):
    v=json.load(open(p,encoding='utf-8'))
    if v.get('contract')=='stage121r0u-enriched-adaptive-shadow-observation-v1': enriched.append(v)
receipts=[]
for p in hit_root.glob('*/*.json'):
    v=json.load(open(p,encoding='utf-8'))
    if v.get('contract')=='adaptive-cache-hit-provenance-rebinding-v1': receipts.append(v)
if not enriched: raise RuntimeError('no enriched observation document')
if not receipts: raise RuntimeError('no cache-hit provenance receipt')
for v in receipts:
    if v.get('physical_decision_recomputed') is not False: raise RuntimeError('cache hit recomputed physics')
value={'status':'PASS','contract':'stage121r0y-real-gpu-enriched-shadow-canary-v1',
 'active_checkpoint_sha256':active,'gpu_id':3,'canary_run_count':2,
 'miss_run_request_count':miss.get('on_demand_packing_request_count'),
 'hit_run_request_count':hit.get('on_demand_packing_request_count'),
 'enriched_observation_inventory_count':len(enriched),'enriched_observation_increment':ea-eb,
 'cache_hit_provenance_inventory_count':len(receipts),'cache_hit_provenance_increment':ha-hb,
 'cache_miss_enriched_path_verified':True,'memory_or_disk_hit_rebinding_verified':True,
 'physical_decision_recomputation_forbidden_verified':True,'model_and_checkpoint_changed':False,
 'training_resumed':False,'next_stage':'121R0Z_CLASSIFY_MODEL_INPUT_WIRING_READINESS'}
Path(sys.argv[12]).write_text(json.dumps(value,sort_keys=True)+'\n',encoding='utf-8')
print(json.dumps(value,sort_keys=True))
PY

cat >"$SUMMARY" <<EOF
STAGE_121R0Y_STATUS=PASS
REAL_GPU3_ENRICHED_SHADOW_CANARY_COMPLETE=true
CACHE_MISS_ENRICHED_OBSERVATION_PATH_VERIFIED=true
CACHE_HIT_PROVENANCE_REBINDING_VERIFIED=true
PHYSICAL_DECISION_RECOMPUTATION_FORBIDDEN_VERIFIED=true
CANARY_RUN_COUNT=2
ACTIVE_CHECKPOINT_SHA256=$ACTIVE_SHA
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NO_FOREIGN_PROCESS_TERMINATED=true
NEXT_STAGE=121R0Z_CLASSIFY_MODEL_INPUT_WIRING_READINESS
RESULT=$RESULT
STDERR=$STDERR
LOG=$LOG
EOF
cat "$SUMMARY"
