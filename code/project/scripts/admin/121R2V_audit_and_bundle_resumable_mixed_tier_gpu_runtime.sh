#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
RESULT="$TMP_ROOT/121R2V_resumable_mixed_tier_gpu_runtime_audit.json"
SUMMARY="$TMP_ROOT/121R2V_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2V_resumable_mixed_tier_gpu_runtime_audit.stderr"
LOG="$TMP_ROOT/121R2V_audit_and_bundle_resumable_mixed_tier_gpu_runtime.log"
BUNDLE="$TMP_ROOT/121R2V_resumable_mixed_tier_gpu_runtime_inputs.tar.gz"
FILES=(
 "src/foldbindrl/mcts/packing_puct_executor.py"
 "src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
 "src/foldbindrl/mcts/resumable_search_wave.py"
 "src/foldbindrl/mcts/queryable_context_runtime.py"
 "src/foldbindrl/mcts/mixed_tier_tree_bridge.py"
 "src/foldbindrl/mcts/mixed_tier_wave_runtime.py"
 "src/foldbindrl/mcts/on_demand_rotamer_packing.py"
 "src/foldbindrl/mcts/effective_adaptive_on_demand_provider.py"
 "src/foldbindrl/mcts/production_adaptive_effective.py"
 "src/foldbindrl/model/packing_aware_policy_value.py"
 "src/foldbindrl/model/active_policy_value_provider.py"
 "scripts/run/run_gpu3_packing_puct_search.py"
 "scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py"
 "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
)
mkdir -p "$TMP_ROOT";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2V_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "SOURCE_PROCESSING=READ_ONLY";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
test -f "$PYTHON"||fail 155 "PYTHON_MISSING"
FOUND=();MISSING=()
for rel in "${FILES[@]}";do if test -f "$PROJECT/$rel";then FOUND+=("$rel");else MISSING+=("$rel");fi;done
for required in "src/foldbindrl/mcts/packing_puct_executor.py" "src/foldbindrl/mcts/packing_puct_tree_snapshot.py" "src/foldbindrl/mcts/resumable_search_wave.py" "src/foldbindrl/mcts/mixed_tier_wave_runtime.py" "scripts/run/run_gpu3_packing_puct_search.py" "scripts/diagnostics/run_generation4_mixed_tier_gpu_canary.py";do test -f "$PROJECT/$required"||fail 155 "REQUIRED_RUNTIME_MISSING:$required";done

set +e
"$PYTHON" - "$PROJECT" "$RESULT" "${FOUND[@]}" >"$LOG" 2>"$STDERR" <<'PY'
import ast,hashlib,json,sys
from pathlib import Path
project=Path(sys.argv[1]);out=Path(sys.argv[2]);records=[]
for rel in sys.argv[3:]:
 p=project/rel;text=p.read_text(encoding="utf-8");tree=ast.parse(text);defs=[]
 for node in ast.walk(tree):
  if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
   args=[x.arg for x in node.args.posonlyargs+node.args.args+node.args.kwonlyargs];defs.append({"kind":"function","name":node.name,"args":args,"line":node.lineno})
  elif isinstance(node,ast.ClassDef):defs.append({"kind":"class","name":node.name,"line":node.lineno})
 records.append({"path":rel,"sha256":hashlib.sha256(p.read_bytes()).hexdigest(),"definitions":defs,"tokens":{k:(k in text) for k in ("PackingPUCTTree","snapshot_tree","restore_tree","execute_resumable_search_wave","load_production_policy_value_provider","build_activation","BBDepOnDemandPackingProvider","PersistentOnDemandPackingProvider","PackingAwarePolicyValueSample","queryable")}})
by={r["path"]:r for r in records};snap=by["src/foldbindrl/mcts/packing_puct_tree_snapshot.py"];wave=by["src/foldbindrl/mcts/resumable_search_wave.py"]
restore=next((d for d in snap["definitions"] if d["name"]=="restore_tree"),None);execute=next((d for d in wave["definitions"] if d["name"]=="execute_resumable_search_wave"),None)
if restore is None or execute is None:raise RuntimeError("snapshot restore or resumable wave entrypoint is absent")
doc={"status":"PASS","contract":"stage121r2v-resumable-mixed-tier-gpu-runtime-audit-v1","source_processing":"READ_ONLY","file_count":len(records),"files":records,"restore_tree_signature":restore,"execute_resumable_search_wave_signature":execute,"exact_executor_patch_ready":True,"gpu_canary_executed":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R2W_PATCH_EXACT_RESUMABLE_MIXED_TIER_EXECUTOR_AND_LAUNCH_GPU_CANARY"};out.write_text(json.dumps(doc,sort_keys=True,indent=2)+"\n");print(json.dumps({k:v for k,v in doc.items() if k!="files"},sort_keys=True))
PY
RC=$?;set -e;test "$RC" -eq 0||fail 155 "RUNTIME_AUDIT_FAILED"
cd "$PROJECT";tar -czf "$BUNDLE" "${FOUND[@]}"||fail 155 "RUNTIME_BUNDLE_BUILD_FAILED";sha256sum "$BUNDLE">"$BUNDLE.sha256"
"$PYTHON" - "$RESULT" "$SUMMARY" "$BUNDLE" "${#FOUND[@]}" "${#MISSING[@]}" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));lines=["STAGE_121R2V_STATUS=PASS","RESUMABLE_MIXED_TIER_GPU_RUNTIME_AUDITED=true","SOURCE_PROCESSING=READ_ONLY","RESTORE_TREE_ENTRYPOINT_FOUND=true","RESUMABLE_SEARCH_WAVE_ENTRYPOINT_FOUND=true","EXACT_EXECUTOR_PATCH_READY=true",f"BUNDLED_FILE_COUNT={sys.argv[4]}",f"OPTIONAL_MISSING_FILE_COUNT={sys.argv[5]}","GPU_CANARY_EXECUTED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"RESULT={sys.argv[1]}",f"BUNDLE={sys.argv[3]}",f"BUNDLE_SHA256={sys.argv[3]}.sha256",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n");print("\n".join(lines))
PY
cat "$SUMMARY"
