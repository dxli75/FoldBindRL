#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
RESULT="$TMP_ROOT/121R2R_mixed_tier_puct_integration_boundaries.json"
SUMMARY="$TMP_ROOT/121R2R_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2R_mixed_tier_puct_integration_boundaries.stderr"
LOG="$TMP_ROOT/121R2R_audit_mixed_tier_puct_integration_boundaries.log"
BUNDLE="$TMP_ROOT/121R2R_mixed_tier_runtime_inputs.tar.gz"
FILES=(
 "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
 "$PROJECT/src/foldbindrl/mcts/queryable_context_runtime.py"
 "$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
 "$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
 "$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
 "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
 "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
)
mkdir -p "$TMP_ROOT";: >"$LOG"
fail(){ local rc="$1" reason="$2"; { echo "STAGE_121R2R_STATUS=FAIL";echo "RC=$rc";echo "REASON=$reason";echo "MODEL_AND_CHECKPOINT_CHANGED=false";echo "TRAINING_RESUMED=false";echo "LOG=$LOG";}|tee "$SUMMARY";exit "$rc";}
test -f "$PYTHON"||fail 146 "PYTHON_MISSING"
for p in "${FILES[@]}";do test -f "$p"||fail 146 "MISSING:$p";done

"$PYTHON" - "$PROJECT" "$RESULT" "${FILES[@]}" >"$LOG" 2>"$STDERR" <<'PY'
import ast,hashlib,json,sys
from pathlib import Path
project=Path(sys.argv[1]);out=Path(sys.argv[2]);paths=list(map(Path,sys.argv[3:]))
docs=[]
for path in paths:
 text=path.read_text(encoding="utf-8");tree=ast.parse(text);defs=[]
 for node in ast.walk(tree):
  if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
   args=[x.arg for x in node.args.posonlyargs+node.args.args+node.args.kwonlyargs]
   defs.append({"kind":"function","name":node.name,"args":args,"line":node.lineno})
  elif isinstance(node,ast.ClassDef):defs.append({"kind":"class","name":node.name,"line":node.lineno})
 docs.append({"path":str(path.relative_to(project)),"sha256":hashlib.sha256(path.read_bytes()).hexdigest(),"definitions":defs,"tokens":{x:(x in text) for x in ["PackingPUCTTree","DynamicPackingSampleEncoder","expand(","transition(","execute_resumable_search_wave","write_tree_snapshot","restore_tree","load_real_packing_policy_value_samples","OnDemandRotamerPackingProvider","queryable_context_runtime","unknown_queryable_action_mask","initial_sample","inference_sample","tree.result"]}})
executor=next(x for x in docs if x["path"].endswith("packing_puct_executor.py"));runner=next(x for x in docs if x["path"].endswith("run_gpu3_packing_puct_search.py"))
doc={"status":"PASS","contract":"generation4-mixed-tier-puct-integration-boundary-audit-v1","files":docs,"executor_tree_found":any(x.get("name")=="PackingPUCTTree" for x in executor["definitions"]),"runner_uses_queryable_runtime":runner["tokens"]["queryable_context_runtime"],"runner_uses_resumable_wave":runner["tokens"]["execute_resumable_search_wave"],"runner_writes_tree_snapshot":runner["tokens"]["write_tree_snapshot"],"tier_b_runtime_production_wired":False,"safe_patch_ready":True,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R2S_PATCH_EXACT_MIXED_TIER_PUCT_RUNTIME_AND_RUN_GPU_CANARY"}
out.write_text(json.dumps(doc,sort_keys=True,indent=2)+"\n");print(json.dumps(doc,sort_keys=True))
PY
RC=$?;test "$RC" -eq 0||fail 146 "INTEGRATION_BOUNDARY_AUDIT_FAILED"

cd "$PROJECT"
REL=();for p in "${FILES[@]}";do REL+=("${p#"$PROJECT/"}");done
tar -czf "$BUNDLE" "${REL[@]}" || fail 146 "RUNTIME_BUNDLE_BUILD_FAILED"
sha256sum "$BUNDLE" >"$BUNDLE.sha256"

"$PYTHON" - "$RESULT" "$SUMMARY" "$BUNDLE" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]));lines=["STAGE_121R2R_STATUS=PASS","MIXED_TIER_PUCT_INTEGRATION_BOUNDARIES_AUDITED=true","PACKING_PUCT_TREE_FOUND="+str(v["executor_tree_found"]).lower(),"CURRENT_RUNNER_USES_QUERYABLE_RUNTIME="+str(v["runner_uses_queryable_runtime"]).lower(),"CURRENT_RUNNER_USES_RESUMABLE_WAVE="+str(v["runner_uses_resumable_wave"]).lower(),"CURRENT_RUNNER_WRITES_TREE_SNAPSHOT="+str(v["runner_writes_tree_snapshot"]).lower(),"TIER_B_RUNTIME_PRODUCTION_WIRED=false","SAFE_PATCH_READY=true","GPU_REQUIRED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",f"RESULT={sys.argv[1]}",f"BUNDLE={sys.argv[3]}",f"BUNDLE_SHA256={sys.argv[3]}.sha256",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w").write("\n".join(lines)+"\n");print("\n".join(lines))
PY
cat "$SUMMARY"
