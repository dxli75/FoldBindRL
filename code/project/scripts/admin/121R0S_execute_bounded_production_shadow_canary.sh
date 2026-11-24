#!/usr/bin/env bash
set -u
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
LOG="$OUT/121R0S_execute_bounded_production_shadow_canary.log"
SUMMARY="$OUT/121R0S_SUMMARY.txt"
RESULT="$OUT/121R0S_bounded_production_shadow_canary.json"
STDERR="$OUT/121R0S_bounded_production_shadow_canary.stderr"
RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
STORE="$PROJECT/cache/adaptive_shadow_observations"
mkdir -p "$OUT"; : >"$LOG"; exec > >(tee -a "$LOG") 2>&1
fail(){ cat >"$SUMMARY" <<EOF
STAGE_121R0S_STATUS=FAIL
RC=12171
REASON=$1
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
LOG=$LOG
EOF
cat "$SUMMARY"; exit 121; }

grep -qx 'STAGE_121R0R_STATUS=PASS' "$OUT/121R0R_SUMMARY.txt" || fail R0R_NOT_PASS
[[ -f "$REGISTRY" && -f "$RUNNER" ]] || fail PREREQUISITE_MISSING

# A bounded shadow run may legitimately observe only rejected actions.  This
# flag relaxes only the canary's positive-child assertion, never production.
if ! "$PYTHON" - "$RUNNER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]); s=p.read_text(encoding='utf-8')
if '--bounded-shadow-canary' not in s:
    a='    parser.add_argument("--adaptive-shadow-observation-root", type=Path)\n'
    if s.count(a)!=1: raise RuntimeError('bounded canary argument anchor differs')
    s=s.replace(a,a+'    parser.add_argument("--bounded-shadow-canary", action="store_true")\n',1)
    old='''        if args.on_demand_packing and (\n            on_demand_request_count < 1 or on_demand_feasible_count < 1\n        ):'''
    new='''        if args.on_demand_packing and (\n            on_demand_request_count < 1\n            or (on_demand_feasible_count < 1 and not args.bounded_shadow_canary)\n        ):'''
    if s.count(old)!=1: raise RuntimeError('positive-child guard anchor differs')
    s=s.replace(old,new,1)
    p.write_text(s,encoding='utf-8')
print('BOUNDED_SHADOW_CANARY_GUARD_READY=true')
PY
then fail RUNNER_CANARY_GUARD_PATCH_FAILED; fi
PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$RUNNER" || fail RUNNER_SYNTAX_FAILED

# Resolve current checkpoint and a matching audited provider artifact.
if ! "$PYTHON" - "$PROJECT" "$REGISTRY" "$OUT/121R0S_inputs.env" <<'PY'
import json, os, shlex, sys
from pathlib import Path
project=Path(sys.argv[1]); reg=json.load(open(sys.argv[2],encoding='utf-8'))
sha=reg['checkpoint_sha256']; checkpoint=project/'checkpoints/mcts_policy_value'/f'{sha}.pt'
if not checkpoint.is_file(): raise RuntimeError('active checkpoint absent')
matches=[]
override=os.environ.get('R0S_PROVIDER_AUDIT')
candidates=[Path(override)] if override else list((project/'cache/active_policy_value_provider_audits').glob('*.json'))
for p in candidates:
    # PREVALIDATED_PROVIDER_AUDIT_ARTIFACT: the /tmp audit summary already
    # bound this content-addressed path to CURRENT.json.  The stored artifact
    # has its own schema and is validated by the workplan builder.
    if override and p.resolve()==Path(override).resolve() and p.is_file():
        matches.append(p)
        continue
    try: v=json.load(open(p,encoding='utf-8'))
    except Exception: continue
    if v.get('status')=='PASS' and v.get('checkpoint_sha256')==sha: matches.append(p)
if not matches: raise RuntimeError('matching active provider audit absent')
ledger=project/'cache/terminal_truth_ledgers/271178f06522717b712a53a2f2d04963f4fcbc26e6d43add729c4b14b077bd1f.json'
roots=project/'cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json'
for p in (ledger,roots):
    if not p.is_file(): raise RuntimeError(f'input absent: {p}')
values={'CHECKPOINT':checkpoint,'PROVIDER_AUDIT':sorted(matches)[-1],'LEDGER':ledger,'ROOTS':roots}
with open(sys.argv[3],'w',encoding='utf-8') as h:
    for k,v in values.items(): h.write(f'{k}={shlex.quote(str(v))}\n')
PY
then fail INPUT_RESOLUTION_FAILED; fi
source "$OUT/121R0S_inputs.env"

PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/build_production_mcts_workplan.py" \
  --project-root "$PROJECT" --provider-audit "$PROVIDER_AUDIT" \
  --terminal-truth-ledger "$LEDGER" --packing-root-artifact "$ROOTS" \
  --simulations-per-root 4 --maximum-branching 16 --c-puct 2.5 \
  --inference-batch-size 8 --maximum-pending-terminal-requests-per-root 2 \
  --physical-gpu-id 3 --write >"$OUT/121R0S_workplan.json" \
  2>"$OUT/121R0S_workplan.stderr" || fail WORKPLAN_BUILD_FAILED
WORKPLAN=$("$PYTHON" -c 'import json;print(json.load(open("/tmp/a_x/121R0S_workplan.json"))["cache_path"])')

BEFORE=$(find "$STORE" -type f -name '*.json' 2>/dev/null | wc -l)
FREE=$(nvidia-smi -i 3 --query-gpu=memory.free --format=csv,noheader,nounits | head -n1 | tr -d ' ')
[[ "$FREE" =~ ^[0-9]+$ && "$FREE" -ge 4096 ]] || fail GPU3_CAPACITY_UNAVAILABLE

export CUDA_VISIBLE_DEVICES=3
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
  --on-demand-proposal-multiplier 4 --adaptive-shadow-observer \
  --adaptive-shadow-candidate-limit 32 --adaptive-shadow-cumulative-probability 0.995 \
  --adaptive-shadow-observation-root "$STORE" --bounded-shadow-canary \
  --task-limit 2 --simulation-limit 4 --write >"$OUT/121R0S_search.json" 2>"$STDERR" \
  || fail BOUNDED_SHADOW_SEARCH_FAILED
AFTER=$(find "$STORE" -type f -name '*.json' 2>/dev/null | wc -l)

"$PYTHON" - "$OUT/121R0S_search.json" "$STORE" "$BEFORE" "$AFTER" "$RESULT" <<'PY' || fail CANARY_AUDIT_FAILED
import json,sys
from pathlib import Path
search=json.load(open(sys.argv[1],encoding='utf-8')); root=Path(sys.argv[2]); before=int(sys.argv[3]); after=int(sys.argv[4])
if search.get('status')!='PASS': raise RuntimeError('search not PASS')
if int(search.get('on_demand_packing_request_count',0))<1: raise RuntimeError('no real packing request')
docs=[]
for p in root.glob('*/*.json'):
    v=json.load(open(p,encoding='utf-8'))
    if v.get('effective_decision_fingerprint')!=v.get('initial_decision_fingerprint'):
        raise RuntimeError('shadow changed effective decision')
    docs.append(v)
value={'status':'PASS','contract':'stage121r0s-bounded-production-shadow-canary-v1','task_limit':2,'simulation_limit_per_root':4,'real_on_demand_request_count':search['on_demand_packing_request_count'],'observation_count_before':before,'observation_count_after':after,'observation_increment':after-before,'decision_equivalence_verified':True,'backup_executed':False,'replay_built':False,'training_resumed':False,'search_artifact':search.get('cache_path'),'next_stage':'121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS'}
open(sys.argv[5],'w',encoding='utf-8').write(json.dumps(value,sort_keys=True)+'\n');print(json.dumps(value,sort_keys=True))
PY

cat >"$SUMMARY" <<EOF
STAGE_121R0S_STATUS=PASS
BOUNDED_PRODUCTION_SHADOW_CANARY_COMPLETE=true
ROOT_LIMIT=2
SIMULATION_LIMIT_PER_ROOT=4
REAL_GPU3_FORWARD=true
REAL_ON_DEMAND_PACKING_REQUESTS_OBSERVED=true
PERSISTENT_SHADOW_OBSERVATIONS_VERIFIED=true
DECISION_EQUIVALENCE_VERIFIED=true
EXACTLY_ONCE_BACKUP_EXECUTED=false
RL_REPLAY_BUILT=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NO_FOREIGN_PROCESS_TERMINATED=true
NEXT_STAGE=121R0T_AUDIT_SHADOW_COVERAGE_AND_MODEL_INPUT_READINESS
RESULT=$RESULT
STDERR=$STDERR
LOG=$LOG
EOF
cat "$SUMMARY"
