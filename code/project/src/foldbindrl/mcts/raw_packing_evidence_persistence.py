"""Immediate, immutable persistence for authoritative runtime packing evidence."""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
from collections.abc import Mapping
from pathlib import Path
from typing import Any


class RawPackingEvidencePersistenceError(RuntimeError):
    """Raised when runtime packing evidence is incomplete or inconsistent."""


def _canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=True
    ).encode("utf-8")


def _sha256(value: Any) -> str:
    return hashlib.sha256(_canonical_bytes(value)).hexdigest()


def persist_runtime_packing_evidence(
    evidence: Mapping[str, Any],
    *,
    declared_packing_fingerprint: str,
    provider_evidence_key: Any | None = None,
    cache_root: str | os.PathLike[str] | None = None,
) -> Path:
    """Persist the raw provider evidence before its in-memory authority can be lost."""
    if not isinstance(evidence, Mapping):
        raise RawPackingEvidencePersistenceError("packing evidence is not a mapping")

    raw = dict(evidence)
    declared = str(declared_packing_fingerprint)
    embedded = str(raw.get("packing_fingerprint", ""))
    if not declared or embedded != declared:
        raise RawPackingEvidencePersistenceError(
            "declared and embedded packing fingerprints differ"
        )

    assignments = raw.get("assignments")
    nodes = raw.get("nodes")
    if not isinstance(assignments, (list, tuple)) or not assignments:
        raise RawPackingEvidencePersistenceError("packing assignments are absent")
    if not isinstance(nodes, (list, tuple)) or not nodes:
        raise RawPackingEvidencePersistenceError("rotamer nodes are absent")

    raw_sha = _sha256(raw)
    payload = {
        "contract": "generation4-runtime-raw-packing-evidence-v1",
        "packing_fingerprint": declared,
        "provider_evidence_key": provider_evidence_key,
        "raw_evidence_sha256": raw_sha,
        "raw_evidence": raw,
    }
    artifact_sha = _sha256(payload)
    wrapper = dict(payload)
    wrapper["artifact_sha256"] = artifact_sha

    root = Path(
        cache_root
        or os.environ.get(
            "FOLDBINDRL_RAW_PACKING_EVIDENCE_ROOT",
            "cache/on_demand_raw_packing_evidence",
        )
    )
    if not root.is_absolute():
        project = Path(os.environ.get("PROJECT", Path.cwd()))
        root = project / root
    root.mkdir(parents=True, exist_ok=True)
    destination = root / f"{declared}.json"

    encoded = _canonical_bytes(wrapper) + b"\n"
    if destination.exists():
        existing = destination.read_bytes()
        if existing != encoded:
            try:
                existing_document = json.loads(existing)
            except Exception as exc:
                raise RawPackingEvidencePersistenceError(
                    "immutable packing evidence is not readable"
                ) from exc
            existing_raw = existing_document.get("raw_evidence", {})
            existing_projection = {
                "packing_fingerprint": str(existing_document.get("packing_fingerprint", "")),
                "assignments": existing_raw.get("assignments"),
                "nodes": existing_raw.get("nodes"),
            }
            current_projection = {
                "packing_fingerprint": declared,
                "assignments": raw.get("assignments"),
                "nodes": raw.get("nodes"),
            }
            same_physical_evidence = _canonical_bytes(existing_projection) == _canonical_bytes(current_projection)
            if not same_physical_evidence:
                raise RawPackingEvidencePersistenceError(
                    "immutable physical packing assignments or rotamer nodes differ"
                )
            # provider_evidence_key is a runtime lookup alias.  It may differ
            # between waves without changing the immutable physical evidence.
            return destination
        return destination

    fd, temporary = tempfile.mkstemp(prefix=f".{declared}.", dir=root)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, destination)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return destination
