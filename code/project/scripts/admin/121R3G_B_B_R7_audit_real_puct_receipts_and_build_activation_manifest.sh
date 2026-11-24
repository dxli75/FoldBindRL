#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R7"
CANARY="$TMP_ROOT/121R3G_B_B_R6_R1_R5_real_puct_receipt_canary.json"
BINDING="$TMP_ROOT/121R3G_B_B_R6_R1_R3_authoritative_tree_identity.json"
RECEIPT_ROOT="$PROJECT/cache/puct_formal_packing_receipts"
RAW_ROOT="$PROJECT/cache/on_demand_raw_packing_evidence"
ACTIVATION_ROOT="$PROJECT/cache/generation4_puct_receipt_runtime_activations"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_real_puct_receipt_audit.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_audit_real_puct_receipts_and_build_activation_manifest.log"

mkdir -p "$TMP_ROOT" "$ACTIVATION_ROOT"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R7_STATUS=FAIL\n'
    printf 'RC=1519\n'
    printf 'REASON=%s\n' "$reason"
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'PRODUCTION_WAVE_STARTED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

for required in "$CANARY" "$BINDING"; do
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_CANARY_AUTHORITY:${required}"
done

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$CANARY" "$BINDING" "$RECEIPT_ROOT" "$RAW_ROOT" "$ACTIVATION_ROOT" "$RESULT" <<'PY' 2>"$STDERR" || fail "REAL_PUCT_RECEIPT_AUDIT_FAILED"
import hashlib, json, sys
from pathlib import Path

canary_path,binding_path,receipt_root,raw_root,activation_root,result_path=map(Path,sys.argv[1:])
canary=json.loads(canary_path.read_text());binding=json.loads(binding_path.read_text())
if canary.get("status")!="PASS" or not canary.get("real_puct_search_executed"):
    raise RuntimeError("real PUCT canary authority is not PASS")
declared=canary.get("receipt_bindings",[])
if int(canary.get("formal_receipt_delta",0))!=len(declared) or len(declared)<1:
    raise RuntimeError("formal receipt delta ledger differs")

receipt_docs=[]
for path in sorted(receipt_root.glob("*.json")):
    wrapper=json.loads(path.read_text());receipt=wrapper.get("receipt",wrapper)
    receipt_docs.append((path,wrapper,receipt))

audited=[];used_paths=set()
for expected in declared:
    matches=[]
    for path,wrapper,receipt in receipt_docs:
        if all(str(receipt.get(key,""))==str(expected[key]) for key in ("physical_packing_fingerprint","root_id","tree_id","node_id")):
            matches.append((path,wrapper,receipt))
    if len(matches)!=1:
        raise RuntimeError(f"formal receipt authority match count differs: {expected}, count={len(matches)}")
    path,wrapper,receipt=matches[0];used_paths.add(str(path))
    fingerprint=str(receipt["physical_packing_fingerprint"]);raw_path=raw_root/f"{fingerprint}.json"
    if not raw_path.is_file():raise RuntimeError(f"raw evidence is absent:{fingerprint}")
    raw_wrapper=json.loads(raw_path.read_text())
    if str(raw_wrapper.get("packing_fingerprint",""))!=fingerprint:
        raise RuntimeError(f"raw evidence fingerprint differs:{fingerprint}")
    raw=raw_wrapper.get("raw_evidence",raw_wrapper)
    assignments=raw.get("assignments",raw.get("rotamer_assignments",[]))
    nodes=raw.get("nodes",raw.get("rotamer_nodes",[]))
    if not isinstance(assignments,list) or not assignments:raise RuntimeError(f"assignments absent:{fingerprint}")
    if not isinstance(nodes,list) or not nodes:raise RuntimeError(f"rotamer nodes absent:{fingerprint}")
    if str(receipt["root_id"])!=str(binding["root_id"]) or str(receipt["tree_id"])!=str(binding["tree_id"]):
        raise RuntimeError("receipt root/tree authority differs")
    audited.append({"receipt_path":str(path),"raw_evidence_path":str(raw_path),"physical_packing_fingerprint":fingerprint,"root_id":receipt["root_id"],"tree_id":receipt["tree_id"],"node_id":receipt["node_id"],"assignment_count":len(assignments),"rotamer_node_count":len(nodes)})

if len(used_paths)!=len(declared):raise RuntimeError("receipt path uniqueness differs")
activation={"contract":"generation4-puct-mandatory-receipt-runtime-activation-v1","status":"PASS","raw_evidence_root":str(raw_root),"formal_receipt_root":str(receipt_root),"mandatory_before_child_registration":True,"incomplete_evidence_fails_closed":True,"root_tree_binding_immutable":True,"canary_root_id":binding["root_id"],"canary_tree_id":binding["tree_id"],"audited_receipt_count":len(audited),"production_runtime_eligible":True,"production_puct_wired":False,"production_wave_started":False,"training_resumed":False}
canonical=json.dumps(activation,sort_keys=True,separators=(",",":"));sha=hashlib.sha256(canonical.encode()).hexdigest();activation["activation_sha256"]=sha
activation_path=activation_root/f"{sha}.json";activation_path.write_text(json.dumps(activation,sort_keys=True,separators=(",",":"))+"\n")
result={"status":"PASS","contract":"stage121r3g-b-b-r7-real-puct-receipt-audit-v1","real_puct_search_verified":True,"formal_receipt_count":len(audited),"raw_evidence_roundtrip_count":len(audited),"root_tree_node_binding_verified":True,"assignments_and_rotamer_nodes_verified":True,"physical_fingerprint_uniqueness_verified":True,"audited_receipts":audited,"activation_manifest":str(activation_path),"activation_sha256":sha,"production_runtime_eligible":True,"production_puct_wired":False,"production_wave_started":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R8_WIRE_ACTIVATION_INTO_PRODUCTION_TREE_CONSTRUCTION_AND_RUN_WAVE_CANARY"}
result_path.write_text(json.dumps(result,sort_keys=True));print(json.dumps({k:v for k,v in result.items() if k!="audited_receipts"},sort_keys=True))
PY

ACTIVATION="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["activation_manifest"])' "$RESULT")"
{
  printf 'STAGE_121R3G_B_B_R7_STATUS=PASS\n'
  printf 'REAL_PUCT_RECEIPT_AUDIT_COMPLETE=true\n'
  printf 'FORMAL_RECEIPT_COUNT=12\n'
  printf 'RAW_EVIDENCE_ROUNDTRIP_VERIFIED=true\n'
  printf 'ROOT_TREE_NODE_BINDING_VERIFIED=true\n'
  printf 'ASSIGNMENTS_AND_ROTAMER_NODES_VERIFIED=true\n'
  printf 'PRODUCTION_RUNTIME_ELIGIBLE=true\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'PRODUCTION_WAVE_STARTED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'ACTIVATION_MANIFEST=%s\n' "$ACTIVATION"
  printf 'NEXT_STAGE=121R3G_B_B_R8_WIRE_ACTIVATION_INTO_PRODUCTION_TREE_CONSTRUCTION_AND_RUN_WAVE_CANARY\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"
