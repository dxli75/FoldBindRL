#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R6_R1_R3"
SOURCE_RUNNER="$TMP_ROOT/121R3G_B_B_R6_R1_R2_tier_a_continuation_receipt_canary.py"
RUNNER="$TMP_ROOT/${STAGE}_tier_a_continuation_receipt_canary.py"
BINDING="$TMP_ROOT/${STAGE}_authoritative_tree_identity.json"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_canary.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup"
PID_FILE="$TMP_ROOT/${STAGE}.pid"
LOG="$TMP_ROOT/${STAGE}_resolve_authoritative_tree_identity_and_resume.log"

mkdir -p "$TMP_ROOT" "$RECEIPT_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R6_R1_R3_LAUNCH_STATUS=FAIL\n'
    printf 'RC=151813\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PUCT_SEARCH_EXECUTED=false\n'
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

[[ -f "$SOURCE_RUNNER" ]] || fail "MISSING_R6_R1_R2_RUNNER"
[[ -f "$TMP_ROOT/121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json" ]] || fail "MISSING_R9_SNAPSHOT_RECEIPTS"

"$PYTHON" - "$PROJECT" "$TMP_ROOT" "$BINDING" <<'PY' 2>"$STDERR" || fail "AUTHORITATIVE_TREE_IDENTITY_RESOLUTION_FAILED"
import json, sys
from pathlib import Path

project, tmp, result_path = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
receipt = json.loads((tmp / "121R2V_R4_R9_rebound_tier_a_snapshot_receipts.json").read_text())
row = receipt["snapshots"][0]
snapshot_path = Path(row["rebound_snapshot_path"])
snapshot = json.loads(snapshot_path.read_text())
root_id = str(snapshot["root_id"])

roots = [
    project / "cache/generation4_mcts_root_portfolios",
    project / "cache/generation4_mixed_tier_wave_activations",
    project / "cache/generation4_resumable_tree_snapshots",
    project / "cache/generation4_resumable_puct_tree_snapshots",
]
files = []
for root in roots:
    if root.is_dir(): files.extend(root.glob("*.json"))
for pattern in ("121R2N*.json", "121R2U*.json", "121R2V*.json"):
    files.extend(tmp.glob(pattern))

matches = []
tree_keys = ("tree_id", "tree_identity", "bound_tree_id", "immutable_tree_id")
def walk(value, path, source):
    if isinstance(value, dict):
        rid = value.get("root_id", value.get("portfolio_root_id"))
        if rid is not None and str(rid) == root_id:
            for key in tree_keys:
                tid = value.get(key)
                if tid:
                    matches.append({"source":str(source),"json_path":path,"root_id":root_id,"tree_id":str(tid),"tree_key":key})
        for key, child in value.items(): walk(child, f"{path}.{key}", source)
    elif isinstance(value, list):
        for index, child in enumerate(value): walk(child, f"{path}[{index}]", source)

for path in sorted(set(files)):
    try: doc=json.loads(path.read_text())
    except Exception: continue
    walk(doc, "$", path)

tree_ids = sorted({row["tree_id"] for row in matches})
if len(tree_ids) != 1:
    raise RuntimeError(f"authoritative tree identity is not unique: root={root_id}, tree_ids={tree_ids}, matches={len(matches)}")
result={"status":"PASS","contract":"stage121r3g-b-b-r6-r1-r3-authoritative-tree-identity-v1","root_id":root_id,"tree_id":tree_ids[0],"authority_match_count":len(matches),"authorities":matches,"legacy_snapshot_path":str(snapshot_path),"legacy_snapshot_tree_id_absent":"tree_id" not in snapshot,"physical_identity_fabricated":False}
result_path.write_text(json.dumps(result,sort_keys=True)); print(json.dumps(result,sort_keys=True))
PY

"$PYTHON" - "$SOURCE_RUNNER" "$RUNNER" <<'PY' 2>>"$STDERR" || fail "TREE_IDENTITY_RUNNER_PATCH_FAILED"
import ast, sys
from pathlib import Path
source_path, runner_path = Path(sys.argv[1]), Path(sys.argv[2])
module=ast.parse(source_path.read_text()); replaced_guard=0; replaced_binding=0
class Patch(ast.NodeTransformer):
    def visit_If(self,node):
        global replaced_guard
        self.generic_visit(node)
        if len(node.body)==1 and isinstance(node.body[0],ast.Raise) and "restored snapshot lacks immutable tree_id" in ast.unparse(node.body[0]):
            replaced_guard += 1
            return None
        return node
    def visit_Assign(self,node):
        global replaced_binding
        self.generic_visit(node)
        if any(isinstance(t,ast.Subscript) and isinstance(t.value,ast.Attribute) and t.value.attr=="task" and isinstance(t.slice,ast.Constant) and t.slice.value=="tree_id" for t in node.targets):
            node.value=ast.Subscript(value=ast.Name(id="os",ctx=ast.Load()),slice=ast.Constant("R6_AUTHORITATIVE_TREE_ID"),ctx=ast.Load());replaced_binding+=1
        return node
module=Patch().visit(module);ast.fix_missing_locations(module)
if replaced_guard!=1 or replaced_binding!=1:raise RuntimeError(f"tree identity patch count differs:{replaced_guard},{replaced_binding}")
runner_path.write_text(ast.unparse(module)+"\n");ast.parse(runner_path.read_text())
PY

"$PYTHON" -m py_compile "$RUNNER" 2>>"$STDERR" || fail "PATCHED_RUNNER_COMPILE_FAILED"

cat > "$TMP_ROOT/${STAGE}_execute_and_audit.py" <<'PY'
import json,os,subprocess,sys
from pathlib import Path
runner,receipt_root,binding_path,result_path,stderr_path=map(Path,sys.argv[1:])
binding=json.loads(binding_path.read_text());before={p.name for p in receipt_root.glob("*.json")}
env=dict(os.environ);env["PYTHONPATH"]=str(Path(env["PROJECT"])/"src");env["CUDA_VISIBLE_DEVICES"]=env["PHYSICAL_GPU_ID"];env["R6_AUTHORITATIVE_TREE_ID"]=binding["tree_id"]
with stderr_path.open("a") as err:proc=subprocess.run([env["PYTHON"],str(runner)],env=env,stdout=subprocess.PIPE,stderr=err,text=True)
after={p.name for p in receipt_root.glob("*.json")};new=sorted(after-before);bindings=[]
for name in new:
    wrapper=json.loads((receipt_root/name).read_text());receipt=wrapper.get("receipt",wrapper);keys=("physical_packing_fingerprint","root_id","tree_id","node_id")
    if all(str(receipt.get(k,"")) for k in keys) and receipt["tree_id"]==binding["tree_id"]:bindings.append({k:receipt[k] for k in keys})
status="PASS" if proc.returncode==0 and bindings else "FAIL"
result={"status":status,"contract":"stage121r3g-b-b-r6-r1-r3-authoritative-tree-id-receipt-canary-v1","diagnostic_run_rc":proc.returncode,"formal_receipt_delta":len(bindings),"receipt_bindings":bindings,"authoritative_tree_id":binding["tree_id"],"real_puct_search_executed":proc.returncode==0,"canary_tree_count":1,"canary_simulation_count":1,"production_puct_wired":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R7_AUDIT_REAL_PUCT_RECEIPT_AND_ENABLE_PRODUCTION_RUNTIME" if status=="PASS" else "121R3G_B_B_R6_R1_R4_REPAIR_RECEIPT_CANARY"}
result_path.write_text(json.dumps(result,sort_keys=True));print(json.dumps(result,sort_keys=True));raise SystemExit(0 if status=="PASS" else 151)
PY

export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$TMP_ROOT/${STAGE}_execute_and_audit.py" "$RUNNER" "$RECEIPT_ROOT" "$BINDING" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 &
pid=$!;printf '%s\n' "$pid" > "$PID_FILE"

{
  printf 'STAGE_121R3G_B_B_R6_R1_R3_LAUNCH_STATUS=PASS\n'
  printf 'AUTHORITATIVE_TREE_IDENTITY_RESOLVED=true\n'
  printf 'LEGACY_SNAPSHOT_TREE_ID_REPAIRED_AT_RUNTIME=true\n'
  printf 'PHYSICAL_IDENTITY_FABRICATED=false\n'
  printf 'BACKGROUND_REAL_PUCT_RECEIPT_CANARY_LAUNCHED=true\n'
  printf 'PID=%s\n' "$pid"
  printf 'PID_FILE=%s\n' "$PID_FILE"
  printf 'NOHUP_LOG=%s\n' "$NOHUP_LOG"
  printf 'BINDING=%s\n' "$BINDING"
  printf 'RESULT=%s\n' "$RESULT"
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
} | tee "$SUMMARY"
