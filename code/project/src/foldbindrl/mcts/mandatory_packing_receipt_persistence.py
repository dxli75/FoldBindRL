"""Fail-closed persistence for future MCTS packing receipts.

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
