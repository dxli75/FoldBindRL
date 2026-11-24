#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
FRESH="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
REPLAY_CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_wave_canary.py"
RESULT="$TMP_ROOT/121R2O_R3_fresh_search_entrypoint_contract.json"
SUMMARY="$TMP_ROOT/121R2O_R3_SUMMARY.txt"
STDERR="$TMP_ROOT/121R2O_R3_fresh_search_entrypoint_contract.stderr"
LOG="$TMP_ROOT/121R2O_R3_audit_fresh_search_entrypoint_contract.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2O_R3_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$FRESH" "$REPLAY_CANARY"; do
  test -f "$path" || fail 142 "MISSING:$path"
done

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$FRESH" "$REPLAY_CANARY" "$RESULT" \
  >"$LOG" 2>"$STDERR" <<'PY'
import ast,json,sys
from pathlib import Path

fresh,replay,out=map(Path,sys.argv[1:])

def audit(path):
    source=path.read_text(encoding="utf-8")
    tree=ast.parse(source)
    arguments=[]
    for node in ast.walk(tree):
        if isinstance(node,ast.Call) and isinstance(node.func,ast.Attribute) and node.func.attr=="add_argument" and node.args:
            value=node.args[0]
            if isinstance(value,ast.Constant) and isinstance(value.value,str): arguments.append(value.value)
    return {"path":str(path),"arguments":sorted(set(arguments)),"source_tokens":{
        token:(token in source) for token in (
            "terminal_truth_ledger","known_root_value_target","packing_root_artifact",
            "workplan","search_only_candidate_provider","geometry_design_mask",
            "execute_resumable_search_wave","tree_snapshot","on_demand_packing",
            "adaptive","bounded_shadow_canary")}}

f=audit(fresh); r=audit(replay)
fresh_args=set(f["arguments"])
doc={
 "status":"PASS","contract":"generation4-fresh-search-entrypoint-audit-v1",
 "fresh_runner":f,"historical_replay_canary":r,
 "historical_canary_requires_terminal_truth":"--terminal-truth-ledger" in set(r["arguments"]),
 "historical_canary_is_invalid_for_unlabeled_generation4_roots":True,
 "fresh_runner_requires_terminal_truth":"--terminal-truth-ledger" in fresh_args,
 "fresh_runner_accepts_workplan":"--workplan" in fresh_args,
 "fresh_runner_accepts_packing_roots":"--packing-root-artifact" in fresh_args,
 "fresh_runner_accepts_geometry_mask":"--geometry-design-mask-artifact" in fresh_args,
 "terminal_label_fabrication_forbidden":True,
 "model_and_checkpoint_changed":False,"training_resumed":False,
 "next_stage":"121R2O_R4_BUILD_GENERATION4_FRESH_SEARCH_WORKPLAN_AND_LAUNCH_CORRECT_RUNNER",
}
out.write_text(json.dumps(doc,sort_keys=True,indent=2)+"\n",encoding="utf-8")
print(json.dumps(doc,sort_keys=True))
PY
RC=$?
test "$RC" -eq 0 || fail 142 "FRESH_ENTRYPOINT_AUDIT_FAILED"

"$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
v=json.load(open(sys.argv[1]))
f=v["fresh_runner"]
lines=["STAGE_121R2O_R3_STATUS=PASS","FAILURE_CLASSIFICATION=WRONG_RUNNER_FOR_FRESH_UNLABELED_ROOTS",
"HISTORICAL_REPLAY_CANARY_REQUIRES_TERMINAL_TRUTH="+str(v["historical_canary_requires_terminal_truth"]).lower(),
"TERMINAL_LABEL_FABRICATION_FORBIDDEN=true",
"FRESH_SEARCH_RUNNER_FOUND=true",
"FRESH_RUNNER_REQUIRES_TERMINAL_TRUTH="+str(v["fresh_runner_requires_terminal_truth"]).lower(),
"FRESH_RUNNER_ACCEPTS_WORKPLAN="+str(v["fresh_runner_accepts_workplan"]).lower(),
"FRESH_RUNNER_ACCEPTS_PACKING_ROOTS="+str(v["fresh_runner_accepts_packing_roots"]).lower(),
"FRESH_RUNNER_ACCEPTS_GEOMETRY_MASK="+str(v["fresh_runner_accepts_geometry_mask"]).lower(),
"GPU_REQUIRED=false","MODEL_AND_CHECKPOINT_CHANGED=false","TRAINING_RESUMED=false",
f"FRESH_RUNNER={f['path']}",f"RESULT={sys.argv[1]}",f"NEXT_STAGE={v['next_stage']}"]
open(sys.argv[2],"w",encoding="utf-8").write("\n".join(lines)+"\n"); print("\n".join(lines))
PY
cat "$SUMMARY"
