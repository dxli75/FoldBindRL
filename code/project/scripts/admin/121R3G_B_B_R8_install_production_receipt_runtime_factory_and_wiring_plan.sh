#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R8"
AUDIT="$TMP_ROOT/121R3G_B_B_R7_real_puct_receipt_audit.json"
MODULE="$PROJECT/src/foldbindrl/mcts/production_puct_receipt_activation.py"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_production_runtime_factory_and_wiring_plan.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_install_production_receipt_runtime_factory_and_wiring_plan.log"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R8_STATUS=FAIL\nRC=1520\nREASON=%s\nPRODUCTION_PUCT_WIRED=false\nPRODUCTION_WAVE_STARTED=false\nTRAINING_RESUMED=false\n' "$1" | tee "$SUMMARY"; exit 152; }
[[ -f "$AUDIT" ]] || fail MISSING_R7_AUDIT
[[ ! -f "$MODULE" ]] || cp -a "$MODULE" "$BACKUP/"
cat > "$MODULE" <<'PY'
from __future__ import annotations
import hashlib, json
from pathlib import Path
from .puct_packing_receipt_runtime import PUCTPackingReceiptRuntime

class ProductionPUCTReceiptActivationError(RuntimeError): pass

def load_production_puct_receipt_runtime(activation_manifest: str | Path) -> PUCTPackingReceiptRuntime:
    path=Path(activation_manifest)
    doc=json.loads(path.read_text())
    embedded=str(doc.get("activation_sha256",""))
    payload={k:v for k,v in doc.items() if k!="activation_sha256"}
    actual=hashlib.sha256(json.dumps(payload,sort_keys=True,separators=(",",":")).encode()).hexdigest()
    if not embedded or embedded!=actual or path.stem!=embedded:
        raise ProductionPUCTReceiptActivationError("activation content identity differs")
    if doc.get("status")!="PASS" or not doc.get("production_runtime_eligible"):
        raise ProductionPUCTReceiptActivationError("activation is not production eligible")
    if not doc.get("mandatory_before_child_registration") or not doc.get("incomplete_evidence_fails_closed"):
        raise ProductionPUCTReceiptActivationError("mandatory fail-closed policy is absent")
    return PUCTPackingReceiptRuntime(raw_evidence_root=doc["raw_evidence_root"],receipt_root=doc["formal_receipt_root"])
PY
"$PYTHON" -m py_compile "$MODULE" 2>"$STDERR" || fail FACTORY_COMPILE_FAILED
PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$AUDIT" "$RESULT" <<'PY' 2>>"$STDERR" || fail FACTORY_OR_WIRING_PLAN_FAILED
import ast,json,sys
from pathlib import Path
p,audit_path,result_path=Path(sys.argv[1]),Path(sys.argv[2]),Path(sys.argv[3]);audit=json.loads(audit_path.read_text())
if audit.get("status")!="PASS" or not audit.get("production_runtime_eligible"):raise RuntimeError("R7 authority is not eligible")
activation=audit["activation_manifest"]
from foldbindrl.mcts.production_puct_receipt_activation import load_production_puct_receipt_runtime
runtime=load_production_puct_receipt_runtime(activation)
sites=[]
for root in (p/"src",p/"scripts"):
 for path in root.rglob("*.py"):
  try: tree=ast.parse(path.read_text(errors="replace"))
  except SyntaxError: continue
  for node in ast.walk(tree):
   if not isinstance(node,ast.Call):continue
   name=node.func.id if isinstance(node.func,ast.Name) else node.func.attr if isinstance(node.func,ast.Attribute) else ""
   if name in ("PackingPUCTTree","restore_tree"):
    sites.append({"path":str(path),"line":node.lineno,"call":name,"receipt_runtime_already_bound":any(k.arg in ("packing_receipt_runtime","receipt_activation") for k in node.keywords)})
result={"status":"PASS","contract":"stage121r3g-b-b-r8-production-runtime-factory-and-wiring-plan-v1","activation_manifest":activation,"runtime_factory_roundtrip_verified":True,"tree_construction_site_count":len(sites),"already_bound_site_count":sum(x["receipt_runtime_already_bound"] for x in sites),"tree_construction_sites":sites,"production_puct_wired":False,"production_wave_started":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R9_WIRE_FACTORY_INTO_PRODUCTION_TREE_AND_RESTORE_ENTRYPOINTS"}
result_path.write_text(json.dumps(result,sort_keys=True));print(json.dumps({k:v for k,v in result.items() if k!="tree_construction_sites"},sort_keys=True))
PY
COUNT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["tree_construction_site_count"])' "$RESULT")"
printf 'STAGE_121R3G_B_B_R8_STATUS=PASS\nPRODUCTION_RECEIPT_RUNTIME_FACTORY_READY=true\nACTIVATION_ROUNDTRIP_VERIFIED=true\nTREE_CONSTRUCTION_SITE_COUNT=%s\nPRODUCTION_PUCT_WIRED=false\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R3G_B_B_R9_WIRE_FACTORY_INTO_PRODUCTION_TREE_AND_RESTORE_ENTRYPOINTS\nRESULT=%s\n' "$COUNT" "$RESULT" | tee "$SUMMARY"
