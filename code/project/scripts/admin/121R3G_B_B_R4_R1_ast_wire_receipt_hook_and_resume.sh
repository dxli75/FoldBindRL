#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R4_R1"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
RUNTIME="$PROJECT/src/foldbindrl/mcts/puct_packing_receipt_runtime.py"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_puct_receipt_runtime_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_ast_wire_receipt_hook_and_resume.log"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R4_R1_STATUS=FAIL\n'
    printf 'RC=15161\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'BACKUP=%s\n' "$BACKUP"
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

[[ -f "$EXECUTOR" ]] || fail "MISSING_EXECUTOR"
[[ -f "$RUNTIME" ]] || fail "MISSING_R4_RECEIPT_RUNTIME"
cp -a "$EXECUTOR" "$RUNTIME" "$BACKUP/"

"$PYTHON" - "$EXECUTOR" <<'PY' 2>"$STDERR" || fail "AST_PUCT_RECEIPT_HOOK_PATCH_FAILED"
import ast
import sys
from pathlib import Path

path = Path(sys.argv[1])
source = path.read_text()
tree = ast.parse(source)
lines = source.splitlines(keepends=True)

klass = next((n for n in tree.body if isinstance(n, ast.ClassDef) and n.name == "PackingPUCTTree"), None)
if klass is None:
    raise RuntimeError("PackingPUCTTree class is absent")
init = next((n for n in klass.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef)) and n.name == "__init__"), None)
if init is None or not init.body:
    raise RuntimeError("PackingPUCTTree constructor is absent")

already = any(a.arg == "packing_receipt_runtime" for a in init.args.args + init.args.kwonlyargs)
edits = []

def offset(lineno, col=0):
    return sum(len(x) for x in lines[:lineno-1]) + col

if not already:
    first_body = init.body[0].lineno
    close_line = None
    for number in range(first_body - 1, init.lineno - 1, -1):
        if lines[number - 1].lstrip().startswith(")"):
            close_line = number
            break
    if close_line is None:
        raise RuntimeError("constructor signature closing line cannot be resolved")
    indent = lines[close_line - 1][:len(lines[close_line - 1]) - len(lines[close_line - 1].lstrip())]
    edits.append((offset(close_line), offset(close_line), indent + "packing_receipt_runtime: Any | None = None,\n"))

method_nodes = [n for n in klass.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef))]
all_nodes = [n for method in method_nodes for n in ast.walk(method)]

has_assignment = any(
    isinstance(n, (ast.Assign, ast.AnnAssign)) and
    any(isinstance(t, ast.Attribute) and isinstance(t.value, ast.Name) and t.value.id == "self" and t.attr == "packing_receipt_runtime"
        for t in ([n.target] if isinstance(n, ast.AnnAssign) else n.targets))
    for n in all_nodes
)
if not has_assignment:
    static_assignment = next((n for n in ast.walk(init) if isinstance(n, ast.Assign) and any(
        isinstance(t, ast.Attribute) and isinstance(t.value, ast.Name) and t.value.id == "self" and t.attr == "static_geometry"
        for t in n.targets)), None)
    if static_assignment is None:
        raise RuntimeError("static_geometry assignment cannot be resolved")
    indent = " " * static_assignment.col_offset
    text = (
        indent + "self.packing_receipt_runtime = packing_receipt_runtime\n" +
        indent + "if self.packing_receipt_runtime is not None and self.packing_provider is None:\n" +
        indent + "    raise PackingPUCTError(\"packing receipt runtime requires on-demand provider\")\n"
    )
    edits.append((offset(static_assignment.end_lineno) + len(lines[static_assignment.end_lineno-1].rstrip("\r\n")) - len(lines[static_assignment.end_lineno-1].rstrip("\r\n")), offset(static_assignment.end_lineno) + len(lines[static_assignment.end_lineno-1].rstrip("\r\n")) - len(lines[static_assignment.end_lineno-1].rstrip("\r\n")), ""))
    insert_at = sum(len(x) for x in lines[:static_assignment.end_lineno])
    edits.append((insert_at, insert_at, text))

append_call = None
for n in all_nodes:
    if not isinstance(n, ast.Call) or not isinstance(n.func, ast.Attribute) or n.func.attr != "append" or len(n.args) != 1:
        continue
    arg = n.args[0]
    if isinstance(arg, (ast.Tuple, ast.List)):
        names = {x.id for x in ast.walk(arg) if isinstance(x, ast.Name)}
        if {"next_fingerprints", "next_assignments"} <= names:
            append_call = n
            break
if append_call is None:
    raise RuntimeError("accepted proposal append cannot be resolved")
arg = append_call.args[0]
arg_names = {x.id for x in ast.walk(arg) if isinstance(x, ast.Name)}
if "packing_request" not in arg_names:
    values = list(arg.elts) + [
        ast.IfExp(test=ast.Attribute(value=ast.Name(id="self", ctx=ast.Load()), attr="on_demand_mode", ctx=ast.Load()), body=ast.Name(id="request", ctx=ast.Load()), orelse=ast.Constant(None)),
        ast.IfExp(test=ast.Attribute(value=ast.Name(id="self", ctx=ast.Load()), attr="on_demand_mode", ctx=ast.Load()), body=ast.Name(id="decision", ctx=ast.Load()), orelse=ast.Constant(None)),
    ]
    replacement = ast.unparse(ast.Tuple(elts=values, ctx=ast.Load()))
    edits.append((offset(arg.lineno, arg.col_offset), offset(arg.end_lineno, arg.end_col_offset), replacement))

loop = None
for n in all_nodes:
    if isinstance(n, (ast.For, ast.AsyncFor)) and isinstance(n.target, (ast.Tuple, ast.List)):
        names = [x.id for x in n.target.elts if isinstance(x, ast.Name)]
        if "next_fingerprints" in names and "next_assignments" in names:
            loop = n
            break
if loop is None:
    raise RuntimeError("accepted proposal expansion loop cannot be resolved")
loop_names = [x.id for x in loop.target.elts if isinstance(x, ast.Name)]
if "packing_request" not in loop_names:
    replacement = ast.unparse(ast.Tuple(elts=list(loop.target.elts) + [ast.Name(id="packing_request", ctx=ast.Store()), ast.Name(id="packing_decision", ctx=ast.Store())], ctx=ast.Store()))
    edits.append((offset(loop.target.lineno, loop.target.col_offset), offset(loop.target.end_lineno, loop.target.end_col_offset), replacement))

hook_present = "commit_feasible_child(" in source
if not hook_present:
    registration = None
    for n in all_nodes:
        if not isinstance(n, ast.Assign):
            continue
        for target in n.targets:
            if isinstance(target, ast.Subscript) and isinstance(target.value, ast.Attribute) and target.value.attr == "children":
                registration = n
                break
        if registration is not None:
            break
    if registration is None:
        raise RuntimeError("PUCT child registration cannot be resolved")
    indent = " " * registration.col_offset
    hook = (
        indent + "if self.packing_receipt_runtime is not None:\n" +
        indent + "    self.packing_receipt_runtime.commit_feasible_child(\n" +
        indent + "        request=packing_request, decision=packing_decision,\n" +
        indent + "        tree=self, child=child, static_geometry=self.static_geometry,\n" +
        indent + "        provider=self.packing_provider,\n" +
        indent + "    )\n"
    )
    edits.append((offset(registration.lineno), offset(registration.lineno), hook))

for start, end, replacement in sorted(edits, reverse=True):
    source = source[:start] + replacement + source[end:]
ast.parse(source)
path.write_text(source)
PY

"$PYTHON" -m py_compile "$EXECUTOR" "$RUNTIME" 2>>"$STDERR" || fail "PATCHED_RUNTIME_COMPILE_FAILED"

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>>"$STDERR" || fail "ISOLATED_RECEIPT_RUNTIME_CANARY_FAILED"
import hashlib, json, sys, tempfile
from pathlib import Path
from types import SimpleNamespace

project, result_path = Path(sys.argv[1]), Path(sys.argv[2])
from foldbindrl.mcts.puct_packing_receipt_runtime import PUCTPackingReceiptRuntime, PUCTPackingReceiptRuntimeError
from foldbindrl.mcts.mandatory_packing_receipt_persistence import load_receipt

raw_root = project / "cache/on_demand_raw_packing_evidence"
raw_paths = sorted(raw_root.glob("*.json"))
if len(raw_paths) < 4:
    raise RuntimeError("real raw evidence inventory is below four")
wrapper = json.loads(raw_paths[0].read_text())
raw, fingerprint = wrapper["raw_evidence"], wrapper["packing_fingerprint"]
request = SimpleNamespace(request_fingerprint=hashlib.sha256(b"r4-r1-request").hexdigest(), context_id=raw["context_id"], pose_id="R4_R1_CANARY")
decision = SimpleNamespace(feasible=True, packing_fingerprints=(fingerprint,))
child = SimpleNamespace(node_id=hashlib.sha256(b"r4-r1-node").hexdigest(), mutation_history=())
tree = SimpleNamespace(task={"root_id":"R4_R1_ROOT","tree_id":"R4_R1_TREE"}, root_record={"source_context_id":"R4_R1_SOURCE"}, context={"directional_anchor_expectations":[]})
geometry = SimpleNamespace(geometry_fingerprint=hashlib.sha256(b"r4-r1-geometry").hexdigest())
with tempfile.TemporaryDirectory() as temporary:
    runtime = PUCTPackingReceiptRuntime(raw_evidence_root=raw_root, receipt_root=temporary)
    paths = runtime.commit_feasible_child(request=request, decision=decision, tree=tree, child=child, static_geometry=geometry, provider=None)
    receipt = load_receipt(paths[0])
    if len(paths) != 1 or receipt["physical_packing_fingerprint"] != fingerprint:
        raise RuntimeError("receipt identity roundtrip differs")
failed_closed = False
try:
    bad_tree = SimpleNamespace(task={"root_id":"R4_R1_ROOT"}, root_record=tree.root_record, context=tree.context)
    runtime.commit_feasible_child(request=request, decision=decision, tree=bad_tree, child=child, static_geometry=geometry, provider=None)
except PUCTPackingReceiptRuntimeError:
    failed_closed = True
if not failed_closed:
    raise RuntimeError("missing tree identity did not fail closed")
result = {"status":"PASS","contract":"stage121r3g-b-b-r4-r1-ast-puct-receipt-hook-v1","ast_semantic_patch_applied":True,"isolated_receipt_canary_passed":True,"missing_identity_fails_closed":True,"real_puct_search_executed":False,"production_puct_wired":False,"formal_production_receipt_count":0,"next_stage":"121R3G_B_B_R5_RUN_REAL_PUCT_MANDATORY_RECEIPT_CANARY"}
result_path.write_text(json.dumps(result, sort_keys=True))
print(json.dumps(result, sort_keys=True))
PY

{
  printf 'STAGE_121R3G_B_B_R4_R1_STATUS=PASS\n'
  printf 'AST_SEMANTIC_PUCT_RECEIPT_HOOK_WIRED=true\n'
  printf 'ISOLATED_RECEIPT_RUNTIME_CANARY_PASS=true\n'
  printf 'MISSING_IDENTITY_FAILS_CLOSED=true\n'
  printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'FORMAL_PRODUCTION_RECEIPT_COUNT=0\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'NEXT_STAGE=121R3G_B_B_R5_RUN_REAL_PUCT_MANDATORY_RECEIPT_CANARY\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'BACKUP=%s\n' "$BACKUP"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"
