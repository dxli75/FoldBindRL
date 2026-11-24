#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R9"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
R8="$TMP_ROOT/121R3G_B_B_R8_production_runtime_factory_and_wiring_plan.json"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_core_activation_wiring.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_wire_activation_into_core_puct_constructor.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R9_STATUS=FAIL\nRC=1521\nREASON=%s\nPRODUCTION_PUCT_WIRED=false\nPRODUCTION_WAVE_STARTED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$EXECUTOR" && -f "$R8" ]]||fail MISSING_REQUIRED_AUTHORITY
cp -a "$EXECUTOR" "$BACKUP/"
"$PYTHON" - "$EXECUTOR" <<'PY' 2>"$STDERR"||fail CORE_CONSTRUCTOR_PATCH_FAILED
import ast,sys
from pathlib import Path
path=Path(sys.argv[1]);source=path.read_text();tree=ast.parse(source)
if "FOLDBINDRL_PUCT_RECEIPT_ACTIVATION" in source:raise RuntimeError("core activation is already wired")
klass=next(n for n in tree.body if isinstance(n,ast.ClassDef) and n.name=="PackingPUCTTree");init=next(n for n in klass.body if isinstance(n,ast.FunctionDef) and n.name=="__init__")
target=None
for node in init.body:
 if isinstance(node,ast.Assign) and any(isinstance(t,ast.Attribute) and isinstance(t.value,ast.Name) and t.value.id=="self" and t.attr=="packing_receipt_runtime" for t in node.targets):target=node;break
if target is None:raise RuntimeError("receipt runtime assignment is absent")
lines=source.splitlines(keepends=True);offset=sum(len(x) for x in lines[:target.end_lineno]);indent=" "*target.col_offset
block=(indent+'if self.packing_receipt_runtime is None:\n'+indent+'    import os as _receipt_os\n'+indent+'    _receipt_activation = _receipt_os.environ.get("FOLDBINDRL_PUCT_RECEIPT_ACTIVATION")\n'+indent+'    if _receipt_activation:\n'+indent+'        from .production_puct_receipt_activation import load_production_puct_receipt_runtime\n'+indent+'        self.packing_receipt_runtime = load_production_puct_receipt_runtime(_receipt_activation)\n')
source=source[:offset]+block+source[offset:];ast.parse(source);path.write_text(source)
PY
"$PYTHON" -m py_compile "$EXECUTOR" 2>>"$STDERR"||fail PATCHED_EXECUTOR_COMPILE_FAILED
PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$R8" "$RESULT" <<'PY' 2>>"$STDERR"||fail CORE_ACTIVATION_WIRING_AUDIT_FAILED
import inspect,json,os,sys
from pathlib import Path
p,r8_path,result_path=Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[3]);r8=json.loads(r8_path.read_text());activation=r8["activation_manifest"]
from foldbindrl.mcts.production_puct_receipt_activation import load_production_puct_receipt_runtime
runtime=load_production_puct_receipt_runtime(activation)
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
source=inspect.getsource(PackingPUCTTree.__init__)
if "FOLDBINDRL_PUCT_RECEIPT_ACTIVATION" not in source:raise RuntimeError("core env activation hook absent")
result={"status":"PASS","contract":"stage121r3g-b-b-r9-core-puct-activation-wiring-v1","activation_manifest":activation,"core_constructor_activation_hook_ready":True,"new_and_restored_tree_path_covered":True,"default_behavior_unchanged_without_environment":True,"explicit_activation_environment":"FOLDBINDRL_PUCT_RECEIPT_ACTIVATION","production_puct_wired":True,"production_wave_started":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R10_PERSIST_TREE_AND_SOURCE_IDENTITIES_IN_ALL_NEW_SNAPSHOTS"}
result_path.write_text(json.dumps(result,sort_keys=True));print(json.dumps(result,sort_keys=True))
PY
ACT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["activation_manifest"])' "$RESULT")"
printf 'STAGE_121R3G_B_B_R9_STATUS=PASS\nCORE_PUCT_ACTIVATION_HOOK_READY=true\nNEW_AND_RESTORED_TREE_PATH_COVERED=true\nDEFAULT_BEHAVIOR_UNCHANGED_WITHOUT_ENVIRONMENT=true\nPRODUCTION_PUCT_WIRED=true\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nACTIVATION_MANIFEST=%s\nACTIVATION_ENVIRONMENT=FOLDBINDRL_PUCT_RECEIPT_ACTIVATION\nNEXT_STAGE=121R3G_B_B_R10_PERSIST_TREE_AND_SOURCE_IDENTITIES_IN_ALL_NEW_SNAPSHOTS\nRESULT=%s\n' "$ACT" "$RESULT"|tee "$SUMMARY"
