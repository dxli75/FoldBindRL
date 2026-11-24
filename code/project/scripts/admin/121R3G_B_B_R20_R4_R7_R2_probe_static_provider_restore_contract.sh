#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R2_static_provider_restore_contract.json";SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R2_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R2.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R2_probe_static_provider_restore_contract.log"
mkdir -p "$OUT_ROOT";exec > >(tee -a "$LOG") 2>&1
set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" 2>"$STDERR" <<'PY'
import ast,inspect,json,pathlib,sys
project=pathlib.Path(sys.argv[1]);out=pathlib.Path(sys.argv[2]);cycle=project/"scripts/run/run_production_learning_cycle.py";search=project/"scripts/run/run_gpu3_packing_puct_search.py"
cs=cycle.read_text();ss=search.read_text();ct=ast.parse(cs);st=ast.parse(ss)
stage=None
for n in ast.walk(ct):
 if isinstance(n,ast.Call) and n.args and isinstance(n.args[0],ast.Constant) and n.args[0].value=="03_gpu3_mcts_search":stage=n;break
if stage is None:raise RuntimeError("stage03 AST absent")
cmd=stage.args[1];args=[]
for i,a in enumerate(cmd.args[:-1]):
 if isinstance(a,ast.Constant) and isinstance(a.value,str) and a.value.startswith("--"):args.append({"flag":a.value,"value_expression":ast.get_source_segment(cs,cmd.args[i+1])})
constructors=[]
for n in ast.walk(st):
 if isinstance(n,ast.Call):
  name=ast.get_source_segment(ss,n.func) or ""
  if "PackingPUCTTree" in name or "PackingProvider" in name or "PackingOracle" in name:constructors.append(ast.get_source_segment(ss,n))
from foldbindrl.mcts import packing_puct_tree_snapshot as snap
restore_source=inspect.getsource(snap.restore_tree)
snapshot_source=inspect.getsource(snap.snapshot_tree)
root=project/"cache/generation4_resumable_puct_tree_snapshots";files=sorted(root.glob("*.json"),key=lambda p:p.stat().st_mtime,reverse=True);schema={}
if files:
 doc=json.loads(files[0].read_text());schema={"path":str(files[0]),"top_level_keys":sorted(doc),"provider_related":{k:doc[k] for k in doc if "provider" in k.lower() or "geometry" in k.lower() or "context" in k.lower() or "tree_id"==k}}
result={"contract":"stage121r3g-b-b-r20-r4-r7-r2-static-provider-restore-probe-v1","status":"PASS","stage03_arguments":args,"search_provider_constructor_sources":constructors,"restore_tree_source":restore_source,"snapshot_tree_source":snapshot_source,"latest_snapshot_schema":schema,"gpu_executed":False,"production_wave_started":False,"training_executed":False,"model_and_checkpoint_changed":False,"next_stage":"121R3G_B_B_R20_R4_R7_R3_WIRE_STATIC_PROVIDER_REWARDED_SNAPSHOT_COMMIT"};out.write_text(json.dumps(result,sort_keys=True,indent=2)+"\n");print(json.dumps({k:v for k,v in result.items() if k not in ("restore_tree_source","snapshot_tree_source","search_provider_constructor_sources")},sort_keys=True))
PY
rc=$?;set -e
if ((rc!=0));then printf 'STAGE_121R3G_B_B_R20_R4_R7_R2_STATUS=FAIL\nRC=1562\nREASON=STATIC_PROVIDER_RESTORE_PROBE_FAILED\nGPU_EXECUTED=false\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nSTDERR=%s\nLOG=%s\n' "$STDERR" "$LOG"|tee "$SUMMARY";exit 156;fi
printf 'STAGE_121R3G_B_B_R20_R4_R7_R2_STATUS=PASS\nSTATIC_PROVIDER_RESTORE_CONTRACT_CAPTURED=true\nSTAGE03_ARGUMENTS_CAPTURED=true\nLATEST_SNAPSHOT_SCHEMA_CAPTURED=true\nGPU_EXECUTED=false\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R7_R3_WIRE_STATIC_PROVIDER_REWARDED_SNAPSHOT_COMMIT\nLOG=%s\n' "$RESULT" "$LOG"|tee "$SUMMARY"

