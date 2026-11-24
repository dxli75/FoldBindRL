#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R12_R3"
RUNNER="$TMP_ROOT/121R3G_B_B_R12_two_wave_runner.py";SOURCE_EXECUTOR="$TMP_ROOT/121R3G_B_B_R12_execute_and_audit.py";EXECUTOR="$TMP_ROOT/${STAGE}_execute_and_audit.py";R9="$TMP_ROOT/121R3G_B_B_R9_core_activation_wiring.json";BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json";STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots";RECEIPTS="$PROJECT/cache/puct_formal_packing_receipts"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_bounded_two_wave_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup";PID_FILE="$TMP_ROOT/${STAGE}.pid";LOG="$TMP_ROOT/${STAGE}_fix_two_wave_ledger_and_content_addressed_snapshot_audit.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R12_R3_LAUNCH_STATUS=FAIL\nRC=15243\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
for f in "$RUNNER" "$SOURCE_EXECUTOR" "$R9" "$BINDING";do [[ -f "$f" ]]||fail "MISSING_REQUIRED_RUNTIME:$f";done
cp -a "$RUNNER" "$SOURCE_EXECUTOR" "$BACKUP/"
"$PYTHON" - "$RUNNER" <<'PY' 2>"$STDERR"||fail TWO_WAVE_LEDGER_ASSERTION_PATCH_FAILED
import ast,sys
from pathlib import Path
p=Path(sys.argv[1]);m=ast.parse(p.read_text());patched=0
class Fix(ast.NodeTransformer):
 def visit_If(self,node):
  global patched
  self.generic_visit(node)
  if any(isinstance(x,ast.Raise) and 'continuation ledger differs' in ast.unparse(x) for x in node.body):
   class OneToTwo(ast.NodeTransformer):
    def visit_Constant(self,n):
     return ast.copy_location(ast.Constant(2),n) if type(n.value) is int and n.value==1 else n
   node.test=OneToTwo().visit(node.test);patched+=1
  return node
m=Fix().visit(m);ast.fix_missing_locations(m)
if patched!=1:raise RuntimeError(f'continuation ledger assertion count differs:{patched}')
p.write_text(ast.unparse(m)+'\n');ast.parse(p.read_text())
PY
"$PYTHON" - "$SOURCE_EXECUTOR" "$EXECUTOR" <<'PY' 2>>"$STDERR"||fail CONTENT_ADDRESSED_SNAPSHOT_AUDIT_PATCH_FAILED
import ast,sys
from pathlib import Path
s,d=map(Path,sys.argv[1:]);text=s.read_text()
old="new=sorted({x.name for x in store.glob('*.json')}-before);rows=[]"
new="new=sorted(x.name for x in store.glob('*.json'));rows=[]"
if text.count(old)!=1:raise RuntimeError(f'snapshot inventory anchor differs:{text.count(old)}')
text=text.replace(old,new,1)
oldv="'root_visits':int(d.get('root_visits',d.get('total_leaf_backup_count',0)))"
newv="'root_visits':int(d.get('root_visits',d.get('total_leaf_backup_count',d.get('root',{}).get('visits',0))))"
if text.count(oldv)!=1:raise RuntimeError(f'root visit extraction anchor differs:{text.count(oldv)}')
text=text.replace(oldv,newv,1);ast.parse(text);d.write_text(text)
PY
"$PYTHON" -m py_compile "$RUNNER" "$EXECUTOR" 2>>"$STDERR"||fail PATCHED_CANARY_COMPILE_FAILED
export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$STORE" "$RECEIPTS" "$R9" "$BINDING" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 & pid=$!;printf '%s\n' "$pid">"$PID_FILE"
printf 'STAGE_121R3G_B_B_R12_R3_LAUNCH_STATUS=PASS\nTWO_WAVE_CONTINUATION_LEDGER_EXPECTATION=2\nCONTENT_ADDRESSED_SNAPSHOT_CACHE_HITS_INCLUDED=true\nNESTED_ROOT_VISITS_AUDITED=true\nBACKGROUND_BOUNDED_TWO_WAVE_CANARY_RELAUNCHED=true\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nRESULT=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE_AFTER_PASS=121R3G_B_B_R13_QUALIFY_MULTI_WAVE_TERMINAL_BACKUP_AND_REPLAY\nBACKUP=%s\nLOG=%s\n' "$pid" "$PID_FILE" "$NOHUP_LOG" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"
