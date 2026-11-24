#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/089daf9cdb41199b12e21da20d0f236d7b8bfa005d00034e71b5115b560e610b.json"
REPLAY="$PROJECT/cache/generation4_native_terminal_replays/92005ea28fbaba60436dee3b71227dc7ba767221b59ef4a39d8faf77849a7fb9.json"
LEDGER="$PROJECT/cache/generation4_native_terminal_backup_ledgers/2d2580ff08b76f9a65e7c49befd0444d42743e71a9138665413bc2918eca9109.json"
MODULE="$PROJECT/src/foldbindrl/mcts/mandatory_packing_receipt_persistence.py"
RESULT=/tmp/a_x/121R3F_replay_audit_and_packing_receipt_persistence.json
SUMMARY=/tmp/a_x/121R3F_SUMMARY.txt
STDERR=/tmp/a_x/121R3F.stderr
LOG=/tmp/a_x/121R3F_audit_replay_and_install_mandatory_packing_receipt_persistence.log

mkdir -p /tmp/a_x
exec > >(tee "$LOG") 2>&1
set +e
"$PYTHON" - "$PROJECT" "$TERMINAL" "$REPLAY" "$LEDGER" "$MODULE" "$RESULT" 2>"$STDERR" <<'PY'
import hashlib, importlib.util, json, os, py_compile, sys, tempfile
from pathlib import Path

project, terminal_path, replay_path, ledger_path, module_path, result_path = map(Path, sys.argv[1:])

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()

def semantic_fingerprint(value, excluded=("artifact_sha256", "cache_path")):
    view = dict(value)
    for key in excluded: view.pop(key, None)
    return hashlib.sha256(canonical(view)).hexdigest()

def atomic_bytes(path, payload, immutable=False):
    path=Path(path); path.parent.mkdir(parents=True, exist_ok=True)
    if immutable and path.exists():
        if path.read_bytes() != payload: raise RuntimeError(f"immutable artifact differs: {path}")
        return False
    fd,tmp=tempfile.mkstemp(prefix=f".{path.name}.",dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:
            f.write(payload); f.flush(); os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
    return True

terminal=json.loads(terminal_path.read_bytes())
replay=json.loads(replay_path.read_bytes())
ledger=json.loads(ledger_path.read_bytes())

if terminal.get("artifact_sha256") != terminal_path.stem or semantic_fingerprint(terminal) != terminal_path.stem:
    raise RuntimeError("committed terminal evaluation semantic identity differs")
if terminal.get("exactly_once_backup_status") != "COMMITTED" or terminal.get("native_terminal_tree_backup_count") != 7:
    raise RuntimeError("terminal backup state is not committed")
if replay.get("artifact_sha256") != replay_path.stem or semantic_fingerprint(replay) != replay_path.stem:
    raise RuntimeError("native terminal replay semantic identity differs")
if replay.get("status") != "PASS" or replay.get("record_count") != 7:
    raise RuntimeError("native terminal replay inventory differs")
if ledger.get("status") != "COMMITTED" or ledger.get("ledger_fingerprint") != ledger_path.stem:
    raise RuntimeError("native backup ledger authority differs")
if replay.get("committed_terminal_evaluation_sha256") != terminal_path.stem:
    raise RuntimeError("replay terminal authority differs")
if replay.get("native_backup_ledger_fingerprint") != ledger_path.stem:
    raise RuntimeError("replay ledger authority differs")

records=replay.get("records") or []
if len(records) != 7 or len({x["replay_record_id"] for x in records}) != 7:
    raise RuntimeError("replay record identity inventory differs")
for record in records:
    view=dict(record); rid=view.pop("replay_record_id")
    if hashlib.sha256(canonical(view)).hexdigest() != rid:
        raise RuntimeError("replay record fingerprint differs")
    if record.get("supervision_kind") != "TERMINAL_VALUE_ONLY" or record.get("policy_target_available") is not False:
        raise RuntimeError("unexpected replay supervision semantics")
    if not record.get("search_path_node_ids") or record["terminal_node_id"] != record["search_path_node_ids"][-1]:
        raise RuntimeError("replay path/terminal node differs")
if {x["backup_event_id"] for x in records} != set(ledger["applied_event_ids"]):
    raise RuntimeError("replay event set differs from ledger")
if sum(float(x["terminal_value_target"]) == -1.0 for x in records) != 5:
    raise RuntimeError("hard-negative replay count differs")
if sum(float(x["terminal_value_target"]) > -1.0 for x in records) != 2:
    raise RuntimeError("shaped replay count differs")

module_source = r'''"""Fail-closed persistence for future MCTS packing receipts.

This module does not infer or reconstruct missing physical evidence.  A feasible
packing decision is persistable only when its assignment, rotamer, geometry,
provider and anchor provenance are present and content-addressable.
"""
from __future__ import annotations

import hashlib
import json
import os
import tempfile
from pathlib import Path
from typing import Any, Mapping

CONTRACT = "foldbindrl-mandatory-packing-receipt-v1"
POLICY_ID = "generation4-mandatory-packing-receipt-persistence-v1"
REQUIRED_COMMON_FIELDS = (
    "contract", "provider_identity", "request_fingerprint",
    "source_context_id", "verified_context_id", "pose_id", "root_id",
    "tree_id", "node_id", "sequence", "mutation_history",
    "geometry_fingerprint", "decision_status", "directional_anchor_expectations",
)
REQUIRED_FEASIBLE_FIELDS = (
    "packing_assignment_fingerprint", "packing_assignments", "rotamer_nodes",
)

class PackingReceiptPersistenceError(RuntimeError):
    pass

def _canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()

def _fingerprint(value: Mapping[str, Any]) -> str:
    view = dict(value)
    view.pop("receipt_fingerprint", None)
    view.pop("cache_path", None)
    return hashlib.sha256(_canonical(view)).hexdigest()

def validate_receipt(receipt: Mapping[str, Any]) -> None:
    if not isinstance(receipt, Mapping):
        raise PackingReceiptPersistenceError("packing receipt is not a mapping")
    missing = [key for key in REQUIRED_COMMON_FIELDS if key not in receipt]
    if missing:
        raise PackingReceiptPersistenceError("packing receipt missing fields: " + ",".join(missing))
    if receipt["contract"] != CONTRACT:
        raise PackingReceiptPersistenceError("packing receipt contract differs")
    for key in ("provider_identity", "request_fingerprint", "source_context_id",
                "verified_context_id", "pose_id", "root_id", "tree_id",
                "node_id", "sequence", "geometry_fingerprint"):
        if not isinstance(receipt[key], str) or not receipt[key]:
            raise PackingReceiptPersistenceError(f"packing receipt {key} is empty")
    if not isinstance(receipt["mutation_history"], list):
        raise PackingReceiptPersistenceError("mutation history is not a list")
    if not isinstance(receipt["directional_anchor_expectations"], list):
        raise PackingReceiptPersistenceError("directional anchor expectations are not a list")
    status = receipt["decision_status"]
    if status not in {"FEASIBLE", "REJECTED"}:
        raise PackingReceiptPersistenceError("packing decision status differs")
    if status == "FEASIBLE":
        missing = [key for key in REQUIRED_FEASIBLE_FIELDS if key not in receipt]
        if missing:
            raise PackingReceiptPersistenceError("feasible receipt missing fields: " + ",".join(missing))
        if not isinstance(receipt["packing_assignments"], list) or not receipt["packing_assignments"]:
            raise PackingReceiptPersistenceError("feasible packing assignments are empty")
        if not isinstance(receipt["rotamer_nodes"], list) or not receipt["rotamer_nodes"]:
            raise PackingReceiptPersistenceError("feasible rotamer nodes are empty")
        assignment_fp = hashlib.sha256(_canonical(receipt["packing_assignments"])).hexdigest()
        if assignment_fp != receipt["packing_assignment_fingerprint"]:
            raise PackingReceiptPersistenceError("packing assignment fingerprint differs")
    else:
        if not isinstance(receipt.get("rejection_reasons"), list) or not receipt["rejection_reasons"]:
            raise PackingReceiptPersistenceError("rejected receipt has no rejection reason")
    embedded = receipt.get("receipt_fingerprint")
    if embedded is not None and embedded != _fingerprint(receipt):
        raise PackingReceiptPersistenceError("packing receipt fingerprint differs")

def build_receipt(**fields: Any) -> dict[str, Any]:
    receipt = dict(fields)
    receipt.setdefault("contract", CONTRACT)
    receipt.setdefault("persistence_policy_id", POLICY_ID)
    validate_receipt(receipt)
    receipt["receipt_fingerprint"] = _fingerprint(receipt)
    validate_receipt(receipt)
    return receipt

def persist_receipt(cache_root: str | Path, receipt: Mapping[str, Any]) -> Path:
    material = dict(receipt)
    validate_receipt(material)
    fingerprint = material.get("receipt_fingerprint") or _fingerprint(material)
    material["receipt_fingerprint"] = fingerprint
    validate_receipt(material)
    root = Path(cache_root)
    root.mkdir(parents=True, exist_ok=True)
    path = root / f"{fingerprint}.json"
    encoded = _canonical(material) + b"\n"
    if path.exists():
        if path.read_bytes() != encoded:
            raise PackingReceiptPersistenceError("persisted packing receipt differs")
        return path
    fd, tmp = tempfile.mkstemp(prefix=f".{path.name}.", dir=root)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded); handle.flush(); os.fsync(handle.fileno())
        os.replace(tmp, path)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)
    return path

def load_receipt(path: str | Path) -> dict[str, Any]:
    path = Path(path)
    receipt = json.loads(path.read_bytes())
    validate_receipt(receipt)
    if path.stem != receipt["receipt_fingerprint"]:
        raise PackingReceiptPersistenceError("packing receipt filename identity differs")
    return receipt
'''

backup_path=None
if module_path.exists() and module_path.read_text(encoding="utf-8") != module_source:
    backup_dir=Path("/tmp/a_x") / f"121R3F_module_backup_{os.getpid()}"
    backup_dir.mkdir(parents=True,exist_ok=True)
    backup_path=backup_dir/module_path.name
    atomic_bytes(backup_path,module_path.read_bytes())
module_changed = (not module_path.exists()) or module_path.read_text(encoding="utf-8") != module_source
atomic_bytes(module_path,module_source.encode())
py_compile.compile(str(module_path),doraise=True)

spec=importlib.util.spec_from_file_location("foldbindrl_mandatory_receipt_test",module_path)
mod=importlib.util.module_from_spec(spec); spec.loader.exec_module(mod)

# Positive roundtrip and fail-closed regression.
assignments=[{"position":7,"amino_acid":"R","rotamer_node_id":"rot-7-r-1"}]
sample=mod.build_receipt(
    provider_identity="provider:test", request_fingerprint="request:test",
    source_context_id="source:test", verified_context_id="verified:test",
    pose_id="pose:test", root_id="root:test", tree_id="tree:test",
    node_id="node:test", sequence="ARR", mutation_history=[[1,"A","R"]],
    geometry_fingerprint="geometry:test", decision_status="FEASIBLE",
    directional_anchor_expectations=[], packing_assignments=assignments,
    packing_assignment_fingerprint=hashlib.sha256(canonical(assignments)).hexdigest(),
    rotamer_nodes=[{"rotamer_node_id":"rot-7-r-1","chi_angles":[60.0]}],
)
with tempfile.TemporaryDirectory(prefix="121r3f_receipt_test_") as td:
    persisted=mod.persist_receipt(td,sample)
    loaded=mod.load_receipt(persisted)
    if loaded["receipt_fingerprint"] != sample["receipt_fingerprint"]:
        raise RuntimeError("packing receipt smoke roundtrip differs")
try:
    mod.build_receipt(provider_identity="provider:test", decision_status="FEASIBLE")
except mod.PackingReceiptPersistenceError:
    fail_closed=True
else:
    raise RuntimeError("incomplete feasible receipt did not fail closed")

policy={
    "contract":"generation4-mandatory-packing-receipt-persistence-policy-v1",
    "status":"PASS",
    "policy_id":mod.POLICY_ID,
    "module":str(module_path),
    "module_sha256":hashlib.sha256(module_path.read_bytes()).hexdigest(),
    "required_common_fields":list(mod.REQUIRED_COMMON_FIELDS),
    "required_feasible_fields":list(mod.REQUIRED_FEASIBLE_FIELDS),
    "feasible_decision_without_full_receipt":"RUNTIME_FAILURE",
    "receipt_store":str(project/"cache/on_demand_packing_receipts"),
    "content_addressed":True,
    "atomic_immutable_write":True,
    "replay_requires_persisted_receipt":True,
    "production_puct_wired":False,
    "training_started":False,
}
policy_sha=hashlib.sha256(canonical(policy)).hexdigest()
policy["artifact_sha256"]=policy_sha
policy_path=project/"cache/generation4_packing_receipt_persistence_policies"/f"{policy_sha}.json"
policy["cache_path"]=str(policy_path)
atomic_bytes(policy_path,canonical(policy)+b"\n",immutable=True)

result={
    "status":"PASS",
    "contract":"stage121r3f-replay-audit-and-mandatory-packing-receipt-persistence-v1",
    "terminal_replay_audit_pass":True,
    "replay_record_count":7,
    "ledger_event_count":7,
    "mandatory_packing_receipt_module_ready":True,
    "fail_closed_regression_pass":fail_closed,
    "roundtrip_regression_pass":True,
    "module":str(module_path),
    "module_sha256":policy["module_sha256"],
    "module_changed":module_changed,
    "module_backup":str(backup_path) if backup_path else None,
    "policy":str(policy_path),
    "policy_sha256":policy_sha,
    "production_puct_wired":False,
    "model_and_checkpoint_changed":False,
    "training_resumed":False,
    "next_stage":"121R3G_WIRE_MANDATORY_PACKING_RECEIPTS_INTO_PUCT_AND_RUN_PERSISTENCE_CANARY",
}
atomic_bytes(result_path,canonical(result)+b"\n")
print(json.dumps(result,sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3F_STATUS=PASS\n")
    f.write("NATIVE_TERMINAL_REPLAY_AUDIT_PASS=true\n")
    f.write("MANDATORY_PACKING_RECEIPT_PERSISTENCE_READY=true\n")
    f.write("FAIL_CLOSED_REGRESSION_PASS=true\nROUNDTRIP_REGRESSION_PASS=true\n")
    f.write(f"REPLAY_RECORD_COUNT={d['replay_record_count']}\nLEDGER_EVENT_COUNT={d['ledger_event_count']}\n")
    f.write("PRODUCTION_PUCT_WIRED=false\n")
    f.write(f"MODULE={d['module']}\nPOLICY={d['policy']}\n")
    f.write("MODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3F_STATUS=FAIL
RC=151
REASON=REPLAY_AUDIT_OR_PACKING_RECEIPT_PERSISTENCE_INSTALL_FAILED
PRODUCTION_PUCT_WIRED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi
cat "$SUMMARY"
exit "$RC"
