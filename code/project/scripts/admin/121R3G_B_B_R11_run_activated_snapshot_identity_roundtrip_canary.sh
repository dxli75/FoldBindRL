#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R11"
SOURCE="$TMP_ROOT/121R3G_B_B_R6_R1_R5_tier_a_continuation_receipt_canary.py";RUNNER="$TMP_ROOT/${STAGE}_snapshot_roundtrip_runner.py";R9="$TMP_ROOT/121R3G_B_B_R9_core_activation_wiring.json";STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_snapshot_roundtrip_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup";PID_FILE="$TMP_ROOT/${STAGE}.pid";LOG="$TMP_ROOT/${STAGE}_run_activated_snapshot_identity_roundtrip_canary.log"
mkdir -p "$TMP_ROOT" "$STORE";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R11_LAUNCH_STATUS=FAIL\nRC=1523\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$SOURCE" && -f "$R9" ]]||fail MISSING_REQUIRED_CANARY_AUTHORITY
"$PYTHON" - "$SOURCE" "$RUNNER" <<'PY' 2>"$STDERR"||fail ROUNDTRIP_RUNNER_MATERIALIZATION_FAILED
import ast,sys
from pathlib import Path
s,r=Path(sys.argv[1]),Path(sys.argv[2]);m=ast.parse(s.read_text());patched=0
for node in ast.walk(m):
 if not isinstance(node,(ast.For,ast.While)):continue
 body=[]
 for statement in node.body:
  body.append(statement)
  if isinstance(statement,ast.Assign) and any(isinstance(t,ast.Name) and t.id=="snap" for t in statement.targets) and isinstance(statement.value,ast.Call) and ((isinstance(statement.value.func,ast.Name) and statement.value.func.id=="snapshot_tree") or (isinstance(statement.value.func,ast.Attribute) and statement.value.func.attr=="snapshot_tree")):
   extra=ast.parse('''
roundtrip_tree = restore_tree(snap, task=tree.task, root_record=tree.root_record, verified_context=tree.context, expected_search_workplan_sha256=SCHEDULE_SHA, expected_checkpoint_sha256=CHECKPOINT_SHA, packing_provider=packing, static_geometry=resolver.resolve(str(tree.context["context_id"])))
if str(roundtrip_tree.task.get("tree_id", "")) != str(tree.task["tree_id"]): raise RuntimeError("roundtrip tree identity differs")
if str(roundtrip_tree.root_record.get("source_context_id", "")) != str(tree.root_record["source_context_id"]): raise RuntimeError("roundtrip source context identity differs")
''').body;body.extend(extra);patched+=1
 node.body=body
ast.fix_missing_locations(m)
if patched!=1:raise RuntimeError(f"snapshot roundtrip insertion count differs:{patched}")
r.write_text(ast.unparse(m)+"\n");ast.parse(r.read_text())
PY
"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR"||fail ROUNDTRIP_RUNNER_COMPILE_FAILED
cat > "$TMP_ROOT/${STAGE}_execute_and_audit.py" <<'PY'
import hashlib,json,os,subprocess,sys
from pathlib import Path
runner,store,r9_path,result_path,stderr_path=map(Path,sys.argv[1:]);r9=json.loads(r9_path.read_text());before={p.name for p in store.glob("*.json")};env=dict(os.environ);env["PYTHONPATH"]=str(Path(env["PROJECT"])/"src");env["CUDA_VISIBLE_DEVICES"]=env["PHYSICAL_GPU_ID"];env["FOLDBINDRL_PUCT_RECEIPT_ACTIVATION"]=r9["activation_manifest"]
with stderr_path.open("a") as err:proc=subprocess.run([env["PYTHON"],str(runner)],env=env,stdout=subprocess.PIPE,stderr=err,text=True)
after={p.name for p in store.glob("*.json")};new=sorted(after-before);valid=[]
for name in new:
 doc=json.loads((store/name).read_text());tree_id=str(doc.get("tree_id",""));source_id=str(doc.get("source_context_id",""));fp=str(doc.get("snapshot_fingerprint",""));payload={k:v for k,v in doc.items() if k!="snapshot_fingerprint"};actual=hashlib.sha256(json.dumps(payload,sort_keys=True,separators=(",",":")).encode()).hexdigest()
 if tree_id and source_id and fp==actual and name==f"{fp}.json":valid.append({"path":str(store/name),"snapshot_fingerprint":fp,"root_id":doc.get("root_id"),"tree_id":tree_id,"source_context_id":source_id})
status="PASS" if proc.returncode==0 and valid else "FAIL";result={"status":status,"contract":"stage121r3g-b-b-r11-activated-snapshot-roundtrip-canary-v1","diagnostic_run_rc":proc.returncode,"new_identity_complete_snapshot_count":len(valid),"snapshots":valid,"activated_puct_executed":proc.returncode==0,"snapshot_restore_roundtrip_verified":proc.returncode==0,"production_wave_started":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R12_RUN_BOUNDED_PRODUCTION_WAVE_CANARY" if status=="PASS" else "121R3G_B_B_R11_R1_REPAIR_SNAPSHOT_ROUNDTRIP"};result_path.write_text(json.dumps(result,sort_keys=True));print(json.dumps(result,sort_keys=True));raise SystemExit(0 if status=="PASS" else 152)
PY
export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$TMP_ROOT/${STAGE}_execute_and_audit.py" "$RUNNER" "$STORE" "$R9" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 & pid=$!;printf '%s\n' "$pid">"$PID_FILE"
printf 'STAGE_121R3G_B_B_R11_LAUNCH_STATUS=PASS\nACTIVATED_SNAPSHOT_ROUNDTRIP_CANARY_LAUNCHED=true\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nRESULT=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$pid" "$PID_FILE" "$NOHUP_LOG" "$RESULT"|tee "$SUMMARY"
