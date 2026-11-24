#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R3"
MODULE="$PROJECT/src/foldbindrl/mcts/live_packing_receipt_adapter.py"
MANDATORY="$PROJECT/src/foldbindrl/mcts/mandatory_packing_receipt_persistence.py"
RAW_ROOT="$PROJECT/cache/on_demand_raw_packing_evidence"
NORMALIZED_ROOT="$PROJECT/cache/normalized_live_packing_evidence"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_live_raw_evidence_normalization.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_normalize_live_raw_evidence_and_install_mandatory_receipt_adapter.log"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R3_STATUS=FAIL\n'
    printf 'RC=1515\n'
    printf 'REASON=%s\n' "$reason"
    printf 'PRODUCTION_PUCT_WIRED=false\n'
    printf 'FORMAL_RECEIPTS_FABRICATED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'BACKUP=%s\n' "$BACKUP"
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

[[ -f "$MANDATORY" ]] || fail "MANDATORY_RECEIPT_PERSISTENCE_MODULE_ABSENT"
[[ -d "$RAW_ROOT" ]] || fail "RAW_PACKING_EVIDENCE_ROOT_ABSENT"
[[ ! -e "$MODULE" ]] || cp -a "$MODULE" "$BACKUP/"

cat > "$MODULE" <<'PY'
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
PY

"$PYTHON" -m py_compile "$MODULE" 2>"$STDERR" || fail "RECEIPT_ADAPTER_COMPILE_FAILED"

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - \
  "$PROJECT" "$RAW_ROOT" "$NORMALIZED_ROOT" "$RESULT" <<'PY' 2>>"$STDERR" \
  || fail "LIVE_RAW_EVIDENCE_NORMALIZATION_FAILED"
import hashlib
import json
import sys
import tempfile
from pathlib import Path

project, raw_root, normalized_root, result_path = map(Path, sys.argv[1:])
from foldbindrl.mcts.live_packing_receipt_adapter import (
    LivePackingReceiptAdapterError, build_bound_receipt,
    normalize_raw_evidence, persist_bound_receipt,
)
from foldbindrl.mcts.mandatory_packing_receipt_persistence import load_receipt

raw_paths = sorted(raw_root.glob("*.json"))
if len(raw_paths) < 4:
    raise RuntimeError(f"expected at least four real raw evidence files, found {len(raw_paths)}")
normalized_root.mkdir(parents=True, exist_ok=True)
normalized_paths = []
selected = []
for raw_path in raw_paths:
    wrapper = json.loads(raw_path.read_text())
    try:
        normalized = normalize_raw_evidence(wrapper)
    except LivePackingReceiptAdapterError:
        continue
    fingerprint = normalized["packing_fingerprint"]
    if raw_path.stem != fingerprint:
        raise RuntimeError("raw evidence filename/packing identity differs")
    destination = normalized_root / f"{fingerprint}.json"
    encoded = json.dumps(normalized, sort_keys=True, separators=(",", ":")) + "\n"
    if destination.exists() and destination.read_text() != encoded:
        raise RuntimeError("immutable normalized evidence differs")
    if not destination.exists():
        temporary = destination.with_name(f".{destination.name}.{hashlib.sha256(encoded.encode()).hexdigest()[:12]}.tmp")
        temporary.write_text(encoded)
        temporary.replace(destination)
    normalized_paths.append(str(destination))
    selected.append((wrapper, normalized))

if len(selected) < 4:
    raise RuntimeError(f"fewer than four raw evidence objects normalized: {len(selected)}")

# Adapter contract smoke: explicit CANARY identities only, written to a temporary store.
wrapper, normalized = selected[0]
context = normalized["verified_context_id"]
token = hashlib.sha256((normalized["packing_fingerprint"] + ":canary").encode()).hexdigest()
binding = {
    "request_fingerprint": token,
    "source_context_id": "CANARY_SOURCE_CONTEXT",
    "verified_context_id": context,
    "pose_id": "CANARY_POSE",
    "root_id": "CANARY_ROOT",
    "tree_id": "CANARY_TREE",
    "node_id": "CANARY_NODE",
    "mutation_history": [],
    "geometry_fingerprint": hashlib.sha256(b"canary-geometry").hexdigest(),
    "directional_anchor_expectations": [],
}
receipt = build_bound_receipt(wrapper, binding)
with tempfile.TemporaryDirectory() as temporary:
    path = persist_bound_receipt(wrapper, binding, temporary)
    loaded = load_receipt(path)
    if loaded["receipt_fingerprint"] != receipt["receipt_fingerprint"]:
        raise RuntimeError("mandatory receipt adapter roundtrip differs")

failed_closed = False
try:
    build_bound_receipt(wrapper, {"verified_context_id": context})
except LivePackingReceiptAdapterError:
    failed_closed = True
if not failed_closed:
    raise RuntimeError("incomplete PUCT binding was accepted")

report = {
    "status": "PASS",
    "contract": "stage121r3g-b-b-r3-live-evidence-normalization-v1",
    "real_raw_evidence_count": len(selected),
    "normalized_evidence_count": len(normalized_paths),
    "normalized_evidence_paths": normalized_paths,
    "assignments_and_nodes_preserved": True,
    "physical_packing_fingerprint_preserved": True,
    "mandatory_receipt_adapter_ready": True,
    "incomplete_puct_binding_fails_closed": True,
    "formal_production_receipt_count": 0,
    "formal_receipts_fabricated": False,
    "production_puct_wired": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R4_WIRE_MANDATORY_RECEIPT_ADAPTER_INTO_PUCT_CANARY",
}
result_path.write_text(json.dumps(report, sort_keys=True) + "\n")
PY

COUNT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["normalized_evidence_count"])' "$RESULT")"
{
  printf 'STAGE_121R3G_B_B_R3_STATUS=PASS\n'
  printf 'LIVE_RAW_PACKING_EVIDENCE_NORMALIZED=true\n'
  printf 'NORMALIZED_EVIDENCE_COUNT=%s\n' "$COUNT"
  printf 'ASSIGNMENTS_AND_NODES_PRESERVED=true\n'
  printf 'PHYSICAL_PACKING_FINGERPRINT_PRESERVED=true\n'
  printf 'MANDATORY_RECEIPT_ADAPTER_READY=true\n'
  printf 'INCOMPLETE_PUCT_BINDING_FAILS_CLOSED=true\n'
  printf 'FORMAL_PRODUCTION_RECEIPT_COUNT=0\n'
  printf 'FORMAL_RECEIPTS_FABRICATED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'MODULE=%s\n' "$MODULE"
  printf 'NORMALIZED_ROOT=%s\n' "$NORMALIZED_ROOT"
  printf 'RESULT=%s\n' "$RESULT"
  printf 'NEXT_STAGE=121R3G_B_B_R4_WIRE_MANDATORY_RECEIPT_ADAPTER_INTO_PUCT_CANARY\n'
  printf 'BACKUP=%s\n' "$BACKUP"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$RESULT"
