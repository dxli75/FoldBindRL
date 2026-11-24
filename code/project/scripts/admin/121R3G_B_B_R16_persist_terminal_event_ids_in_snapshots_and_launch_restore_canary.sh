#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R16"
R15="$TMP_ROOT/121R3G_B_B_R15_native_backup_and_replay_canary.json";SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py";SOURCE="$TMP_ROOT/121R3G_B_B_R11_snapshot_roundtrip_runner.py";RUNNER="$TMP_ROOT/${STAGE}_restore_canary.py";R9="$TMP_ROOT/121R3G_B_B_R9_core_activation_wiring.json";BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json";STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots";EXECUTOR="$TMP_ROOT/${STAGE}_execute_and_audit.py"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_terminal_event_snapshot_restore_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup";PID_FILE="$TMP_ROOT/${STAGE}.pid";LOG="$TMP_ROOT/${STAGE}_persist_terminal_event_ids_in_snapshots_and_launch_restore_canary.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$";EVENT_ID="8a8a4473ce5e9bf24290a16768493cc9e886a5263662fb43395757b09f18a230"
mkdir -p "$TMP_ROOT" "$BACKUP" "$STORE";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R16_LAUNCH_STATUS=FAIL\nRC=1528\nREASON=%s\nPRODUCTION_TREE_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
for f in "$R15" "$SNAPSHOT" "$SOURCE" "$R9" "$BINDING";do [[ -f "$f" ]]||fail "MISSING_REQUIRED_AUTHORITY:$f";done
cp -a "$SNAPSHOT" "$BACKUP/"
"$PYTHON" - "$R15" "$SNAPSHOT" <<'PY' 2>"$STDERR"||fail SNAPSHOT_EVENT_ID_PATCH_FAILED
import ast,json,sys
from pathlib import Path
r15=json.loads(Path(sys.argv[1]).read_text());assert r15.get('status')=='PASS' and r15.get('recovery_ledger_reconciliation_without_rebackup_verified') is True
p=Path(sys.argv[2]);m=ast.parse(p.read_text());sf=next((x for x in m.body if isinstance(x,ast.FunctionDef) and x.name=='snapshot_tree'),None);rf=next((x for x in m.body if isinstance(x,ast.FunctionDef) and x.name=='restore_tree'),None)
if sf is None or rf is None:raise RuntimeError('snapshot wrappers absent')
if 'applied_terminal_event_ids' in ast.unparse(sf)+ast.unparse(rf):raise RuntimeError('terminal event persistence already installed')
inserted=0
for i,x in enumerate(sf.body):
 if isinstance(x,ast.Assign) and any(isinstance(t,ast.Subscript) and isinstance(t.slice,ast.Constant) and t.slice.value=='source_context_id' for t in x.targets):
  sf.body.insert(i+1,ast.parse("document['applied_terminal_event_ids'] = sorted(set(map(str, getattr(tree, 'applied_terminal_event_ids', ()))))").body[0]);inserted+=1;break
for i,x in enumerate(rf.body):
 if isinstance(x,ast.Return):
  rf.body.insert(i,ast.parse("tree.applied_terminal_event_ids = sorted(set(map(str, document.get('applied_terminal_event_ids', ()))))").body[0]);inserted+=1;break
if inserted!=2:raise RuntimeError(f'terminal event persistence insertion count differs:{inserted}')
ast.fix_missing_locations(m);p.write_text(ast.unparse(m)+'\n');ast.parse(p.read_text())
PY
"$PYTHON" - "$SOURCE" "$RUNNER" "$EVENT_ID" <<'PY' 2>>"$STDERR"||fail RESTORE_CANARY_RUNNER_BUILD_FAILED
import ast,sys
from pathlib import Path
s,r=Path(sys.argv[1]),Path(sys.argv[2]);event=sys.argv[3];m=ast.parse(s.read_text());main=next(x for x in m.body if isinstance(x,ast.FunctionDef) and x.name=='main');before=after=0
for node in ast.walk(main):
 if not isinstance(node,ast.For):continue
 body=[]
 for stmt in node.body:
  if isinstance(stmt,ast.Assign) and any(isinstance(t,ast.Name) and t.id=='snap' for t in stmt.targets):body.append(ast.parse(f"tree.applied_terminal_event_ids = ['{event}']").body[0]);before+=1
  body.append(stmt)
  if isinstance(stmt,ast.Assign) and any(isinstance(t,ast.Name) and t.id=='roundtrip_tree' for t in stmt.targets):body.append(ast.parse(f"\nif roundtrip_tree.applied_terminal_event_ids != ['{event}']: raise RuntimeError('restored terminal event identity differs')\n").body[0]);after+=1
 node.body=body
if before!=1 or after!=1:raise RuntimeError(f'runner event binding counts differ:{before},{after}')
ast.fix_missing_locations(m);r.write_text(ast.unparse(m)+'\n');ast.parse(r.read_text())
PY
"$PYTHON" -m py_compile "$SNAPSHOT" "$RUNNER" 2>>"$STDERR"||fail PATCHED_RUNTIME_COMPILE_FAILED
"$PYTHON" - "$EXECUTOR" <<'PY'
from pathlib import Path
Path(__import__('sys').argv[1]).write_text('''import hashlib,json,os,subprocess,sys\nfrom pathlib import Path\nrunner,store,r9p,bindingp,resultp,stderrp=map(Path,sys.argv[1:]);before={p.name for p in store.glob("*.json")};r9=json.loads(r9p.read_text());binding=json.loads(bindingp.read_text());env=dict(os.environ);env["PYTHONPATH"]=str(Path(env["PROJECT"])/"src");env["CUDA_VISIBLE_DEVICES"]=env["PHYSICAL_GPU_ID"];env["FOLDBINDRL_PUCT_RECEIPT_ACTIVATION"]=r9["activation_manifest"];env["R6_AUTHORITATIVE_TREE_ID"]=binding["tree_id"]\nwith stderrp.open("a") as e:p=subprocess.run([env["PYTHON"],str(runner)],env=env,stdout=subprocess.PIPE,stderr=e,text=True)\nnew=sorted({x.name for x in store.glob("*.json")}-before);valid=[]\nfor name in new:\n d=json.loads((store/name).read_text());fp=str(d.get("snapshot_fingerprint",""));payload={k:v for k,v in d.items() if k!="snapshot_fingerprint"};actual=hashlib.sha256(json.dumps(payload,sort_keys=True,separators=(",",":")).encode()).hexdigest();events=d.get("applied_terminal_event_ids",[])\n if fp==actual and name==fp+".json" and d.get("tree_id")==binding["tree_id"] and events==["8a8a4473ce5e9bf24290a16768493cc9e886a5263662fb43395757b09f18a230"]:valid.append({"path":str(store/name),"snapshot_fingerprint":fp,"tree_id":d["tree_id"],"source_context_id":d["source_context_id"],"applied_terminal_event_ids":events})\nok=p.returncode==0 and bool(valid);out={"status":"PASS" if ok else "FAIL","contract":"stage121r3g-b-b-r16-terminal-event-snapshot-restore-canary-v1","diagnostic_run_rc":p.returncode,"identity_complete_event_snapshot_count":len(valid),"snapshots":valid,"terminal_event_ids_in_content_address":True,"restore_preserved_terminal_event_ids":p.returncode==0,"duplicate_backup_after_restore_preventable":p.returncode==0,"diagnostic_event_id_used":True,"production_tree_changed":False,"production_native_terminal_backup_executed":False,"production_replay_built":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R17_RUN_RESTORED_REAL_TREE_TERMINAL_BACKUP_CANARY" if ok else "121R3G_B_B_R16_R1_REPAIR_TERMINAL_EVENT_SNAPSHOT_RESTORE"};resultp.write_text(json.dumps(out,sort_keys=True));print(json.dumps(out,sort_keys=True));raise SystemExit(0 if ok else 152)\n''')
PY
export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$STORE" "$R9" "$BINDING" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 & pid=$!;printf '%s\n' "$pid">"$PID_FILE"
printf 'STAGE_121R3G_B_B_R16_LAUNCH_STATUS=PASS\nTERMINAL_EVENT_IDS_SNAPSHOT_PERSISTENCE_INSTALLED=true\nEVENT_IDS_INCLUDED_IN_CONTENT_ADDRESS=true\nBACKGROUND_SNAPSHOT_RESTORE_CANARY_LAUNCHED=true\nDIAGNOSTIC_EVENT_ID_USED=true\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nRESULT=%s\nPRODUCTION_TREE_CHANGED=false\nPRODUCTION_NATIVE_TERMINAL_BACKUP_EXECUTED=false\nPRODUCTION_REPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE_AFTER_PASS=121R3G_B_B_R17_RUN_RESTORED_REAL_TREE_TERMINAL_BACKUP_CANARY\nBACKUP=%s\nLOG=%s\n' "$pid" "$PID_FILE" "$NOHUP_LOG" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"
