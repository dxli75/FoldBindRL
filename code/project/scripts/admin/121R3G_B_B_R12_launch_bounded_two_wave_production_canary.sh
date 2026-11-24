#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"; PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"; PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}"; TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"; STAGE="121R3G_B_B_R12"
SOURCE="$TMP_ROOT/121R3G_B_B_R11_snapshot_roundtrip_runner.py"; R11="$TMP_ROOT/121R3G_B_B_R11_R2_snapshot_roundtrip_canary.json"; R9="$TMP_ROOT/121R3G_B_B_R9_core_activation_wiring.json"; BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json"; STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots"; RECEIPTS="$PROJECT/cache/puct_formal_packing_receipts"
RUNNER="$TMP_ROOT/${STAGE}_two_wave_runner.py"; EXECUTOR="$TMP_ROOT/${STAGE}_execute_and_audit.py"; SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"; RESULT="$TMP_ROOT/${STAGE}_bounded_two_wave_canary.json"; STDERR="$TMP_ROOT/${STAGE}.stderr"; NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"; PID_FILE="$TMP_ROOT/${STAGE}.pid"; LOG="$TMP_ROOT/${STAGE}_launch_bounded_two_wave_production_canary.log"
mkdir -p "$TMP_ROOT" "$STORE" "$RECEIPTS"; exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R12_LAUNCH_STATUS=FAIL\nRC=1524\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY"; exit 152; }
for f in "$SOURCE" "$R11" "$R9" "$BINDING";do [[ -f "$f" ]]||fail "MISSING_REQUIRED_AUTHORITY:$f";done
"$PYTHON" - "$R11" "$BINDING" <<'PY' 2>"$STDERR"||fail PREFLIGHT_FAILED
import json,sys
r,b=map(lambda p:json.load(open(p)),sys.argv[1:])
assert r.get('status')=='PASS' and r.get('snapshot_restore_roundtrip_verified') is True
assert b.get('status')=='PASS' and b.get('tree_id')
assert r['snapshots'][0]['tree_id']==b['tree_id']
PY
"$PYTHON" - "$SOURCE" "$RUNNER" <<'PY' 2>>"$STDERR"||fail TWO_WAVE_RUNNER_MATERIALIZATION_FAILED
import ast,copy,sys
from pathlib import Path
s,r=map(Path,sys.argv[1:]);m=ast.parse(s.read_text())
main=next((x for x in m.body if isinstance(x,ast.FunctionDef) and x.name=='main'),None)
if main is None:raise RuntimeError('main absent')
loops=[x for x in ast.walk(main) if isinstance(x,ast.For) and isinstance(x.iter,ast.Call) and isinstance(x.iter.func,ast.Name) and x.iter.func.id=='range' and len(x.iter.args)==1 and isinstance(x.iter.args[0],ast.Constant) and x.iter.args[0].value==1]
if len(loops)!=1:raise RuntimeError(f'bounded simulation loop count differs:{len(loops)}')
loop=loops[0];loop.iter.args[0]=ast.Constant(2)
snap=next((x for x in ast.walk(main) if isinstance(x,ast.Assign) and any(isinstance(t,ast.Name) and t.id=='snap' for t in x.targets) and isinstance(x.value,ast.Call) and ((isinstance(x.value.func,ast.Name) and x.value.func.id=='snapshot_tree') or (isinstance(x.value.func,ast.Attribute) and x.value.func.attr=='snapshot_tree'))),None)
restore=next((x for x in ast.walk(main) if isinstance(x,ast.Assign) and any(isinstance(t,ast.Name) and t.id=='roundtrip_tree' for t in x.targets)),None)
if snap is None or restore is None:raise RuntimeError('snapshot/restore templates absent')
extra=[copy.deepcopy(snap),ast.parse("Path(os.environ['R12_SNAPSHOT_STORE'], snap['snapshot_fingerprint']+'.json').write_text(json.dumps(snap,sort_keys=True))").body[0],copy.deepcopy(restore),ast.parse("tree = roundtrip_tree").body[0]]
loop.body.extend(extra)
ast.fix_missing_locations(m);r.write_text(ast.unparse(m)+'\n');ast.parse(r.read_text())
PY
"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR"||fail TWO_WAVE_RUNNER_COMPILE_FAILED
cat > "$EXECUTOR" <<'PY'
import hashlib,json,os,subprocess,sys
from pathlib import Path
runner,store,receipts,r9p,bindingp,resultp,stderrp=map(Path,sys.argv[1:]);before={p.name for p in store.glob('*.json')};rbefore={p.name for p in receipts.glob('*.json')};r9=json.loads(r9p.read_text());binding=json.loads(bindingp.read_text());env=dict(os.environ);env['PYTHONPATH']=str(Path(env['PROJECT'])/'src');env['CUDA_VISIBLE_DEVICES']=env['PHYSICAL_GPU_ID'];env['FOLDBINDRL_PUCT_RECEIPT_ACTIVATION']=r9['activation_manifest'];env['R6_AUTHORITATIVE_TREE_ID']=binding['tree_id'];env['R12_SNAPSHOT_STORE']=str(store)
with stderrp.open('a') as e:p=subprocess.run([env['PYTHON'],str(runner)],env=env,stdout=subprocess.PIPE,stderr=e,text=True)
new=sorted({x.name for x in store.glob('*.json')}-before);rows=[]
for name in new:
 d=json.loads((store/name).read_text());fp=str(d.get('snapshot_fingerprint',''));payload={k:v for k,v in d.items() if k!='snapshot_fingerprint'};actual=hashlib.sha256(json.dumps(payload,sort_keys=True,separators=(',',':')).encode()).hexdigest()
 if fp==actual and name==fp+'.json' and d.get('tree_id')==binding['tree_id']:rows.append({'path':str(store/name),'fingerprint':fp,'root_id':d.get('root_id'),'tree_id':d.get('tree_id'),'source_context_id':d.get('source_context_id'),'root_visits':int(d.get('root_visits',d.get('total_leaf_backup_count',0)))})
rows.sort(key=lambda x:x['root_visits']);ids={(x['root_id'],x['tree_id'],x['source_context_id']) for x in rows};mono=len(rows)>=2 and all(b['root_visits']>a['root_visits'] for a,b in zip(rows,rows[1:]));rnew=len({x.name for x in receipts.glob('*.json')}-rbefore);ok=p.returncode==0 and len(rows)>=2 and len(ids)==1 and mono
out={'status':'PASS' if ok else 'FAIL','contract':'stage121r3g-b-b-r12-bounded-two-wave-production-canary-v1','diagnostic_run_rc':p.returncode,'wave_count':2,'tree_count':1,'simulation_count_per_wave':1,'identity_complete_snapshots':rows,'same_tree_identity_across_waves':len(ids)==1,'visit_monotonicity_verified':mono,'formal_receipt_delta':rnew,'mandatory_receipt_runtime_active':True,'bounded_production_wave_canary_executed':p.returncode==0,'production_wave_started':False,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R3G_B_B_R13_QUALIFY_MULTI_WAVE_TERMINAL_BACKUP_AND_REPLAY' if ok else '121R3G_B_B_R12_R1_REPAIR_BOUNDED_TWO_WAVE_CANARY'};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True));raise SystemExit(0 if ok else 152)
PY
export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$STORE" "$RECEIPTS" "$R9" "$BINDING" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 & pid=$!;printf '%s\n' "$pid">"$PID_FILE"
printf 'STAGE_121R3G_B_B_R12_LAUNCH_STATUS=PASS\nBACKGROUND_BOUNDED_TWO_WAVE_PRODUCTION_CANARY_LAUNCHED=true\nTREE_COUNT=1\nWAVE_COUNT=2\nSIMULATIONS_PER_WAVE=1\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nRESULT=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE_AFTER_PASS=121R3G_B_B_R13_QUALIFY_MULTI_WAVE_TERMINAL_BACKUP_AND_REPLAY\n' "$pid" "$PID_FILE" "$NOHUP_LOG" "$RESULT"|tee "$SUMMARY"
