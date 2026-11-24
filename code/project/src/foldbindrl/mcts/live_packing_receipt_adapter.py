"""Fail-closed adapter from provider evidence plus PUCT binding to formal receipts."""

from __future__ import annotations

import hashlib
import json
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from .mandatory_packing_receipt_persistence import build_receipt, persist_receipt


CONTRACT = "generation4-live-packing-receipt-adapter-v1"
REQUIRED_BINDING_FIELDS = (
    "request_fingerprint", "source_context_id", "verified_context_id", "pose_id",
    "root_id", "tree_id", "node_id", "mutation_history", "geometry_fingerprint",
    "directional_anchor_expectations",
)


class LivePackingReceiptAdapterError(RuntimeError):
    pass


def _canonical(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=True
    ).encode("utf-8")


def normalize_raw_evidence(wrapper: Mapping[str, Any]) -> dict[str, Any]:
    if not isinstance(wrapper, Mapping):
        raise LivePackingReceiptAdapterError("raw evidence wrapper is not a mapping")
    raw = wrapper.get("raw_evidence")
    if not isinstance(raw, Mapping):
        raise LivePackingReceiptAdapterError("raw evidence body is absent")
    fingerprint = str(wrapper.get("packing_fingerprint", ""))
    if not fingerprint or str(raw.get("packing_fingerprint", "")) != fingerprint:
        raise LivePackingReceiptAdapterError("raw packing identity differs")
    assignments = raw.get("assignments")
    nodes = raw.get("nodes")
    if not isinstance(assignments, list) or not assignments:
        raise LivePackingReceiptAdapterError("raw packing assignments are absent")
    if not isinstance(nodes, list) or not nodes:
        raise LivePackingReceiptAdapterError("raw rotamer nodes are absent")
    provider = str(raw.get("provider_id", ""))
    context = str(raw.get("context_id", ""))
    sequence = str(raw.get("sequence", ""))
    if not provider or not context or not sequence:
        raise LivePackingReceiptAdapterError("raw provider/context/sequence identity is absent")
    assignment_fp = hashlib.sha256(_canonical(assignments)).hexdigest()
    normalized = {
        "contract": "generation4-normalized-live-packing-evidence-v1",
        "packing_fingerprint": fingerprint,
        "provider_identity": provider,
        "verified_context_id": context,
        "sequence": sequence,
        "packing_assignment_fingerprint": assignment_fp,
        "packing_assignments": assignments,
        "rotamer_nodes": nodes,
        "packed_position_count": int(raw.get("packed_position_count", len(assignments))),
        "packing_score": float(raw.get("packing_score", 0.0)),
        "minimum_inter_sidechain_distance_angstrom": raw.get(
            "minimum_inter_sidechain_distance_angstrom"
        ),
        "raw_evidence_sha256": wrapper.get("raw_evidence_sha256"),
        "raw_artifact_sha256": wrapper.get("artifact_sha256"),
        "provider_evidence_key": wrapper.get("provider_evidence_key"),
        "puct_binding_status": "PENDING_REQUIRED_RUNTIME_BINDING",
    }
    normalized["normalized_evidence_sha256"] = hashlib.sha256(
        _canonical(normalized)
    ).hexdigest()
    return normalized


def build_bound_receipt(
    raw_wrapper: Mapping[str, Any], binding: Mapping[str, Any],
) -> dict[str, Any]:
    normalized = normalize_raw_evidence(raw_wrapper)
    if not isinstance(binding, Mapping):
        raise LivePackingReceiptAdapterError("PUCT binding is not a mapping")
    missing = [key for key in REQUIRED_BINDING_FIELDS if key not in binding]
    if missing:
        raise LivePackingReceiptAdapterError(
            "PUCT binding missing fields: " + ",".join(missing)
        )
    if str(binding["verified_context_id"]) != normalized["verified_context_id"]:
        raise LivePackingReceiptAdapterError("PUCT/raw verified context differs")
    for key in (
        "request_fingerprint", "source_context_id", "verified_context_id", "pose_id",
        "root_id", "tree_id", "node_id", "geometry_fingerprint",
    ):
        if not isinstance(binding[key], str) or not binding[key]:
            raise LivePackingReceiptAdapterError(f"PUCT binding {key} is empty")
    if not isinstance(binding["mutation_history"], list):
        raise LivePackingReceiptAdapterError("PUCT mutation history is not a list")
    if not isinstance(binding["directional_anchor_expectations"], list):
        raise LivePackingReceiptAdapterError(
            "PUCT directional anchor expectations are not a list"
        )
    return build_receipt(
        provider_identity=normalized["provider_identity"],
        request_fingerprint=binding["request_fingerprint"],
        source_context_id=binding["source_context_id"],
        verified_context_id=binding["verified_context_id"],
        pose_id=binding["pose_id"], root_id=binding["root_id"],
        tree_id=binding["tree_id"], node_id=binding["node_id"],
        sequence=normalized["sequence"],
        mutation_history=binding["mutation_history"],
        geometry_fingerprint=binding["geometry_fingerprint"],
        decision_status="FEASIBLE",
        directional_anchor_expectations=binding["directional_anchor_expectations"],
        packing_assignment_fingerprint=normalized["packing_assignment_fingerprint"],
        packing_assignments=normalized["packing_assignments"],
        rotamer_nodes=normalized["rotamer_nodes"],
        physical_packing_fingerprint=normalized["packing_fingerprint"],
        normalized_raw_evidence_sha256=normalized["normalized_evidence_sha256"],
        adapter_contract=CONTRACT,
    )


def persist_bound_receipt(
    raw_wrapper: Mapping[str, Any], binding: Mapping[str, Any], cache_root: str | Path,
) -> Path:
    return persist_receipt(cache_root, build_bound_receipt(raw_wrapper, binding))
