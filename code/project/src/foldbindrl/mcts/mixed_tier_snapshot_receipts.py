"""Bind real Wave-N tree snapshot receipts into Wave-(N+1) activation.

Tree ids identify immutable root/tree ownership.  They are never accepted as
content hashes for concrete PackingPUCTTree snapshots.
"""
from __future__ import annotations
import hashlib, json, os
from pathlib import Path
from typing import Any, Mapping, Sequence

CONTRACT = "generation4-mixed-tier-wave-snapshot-receipts-v1"
ACTIVATION_CONTRACT = "generation4-mixed-tier-wave-activation-v1"

def _canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()

def _sha(value: Any) -> str:
    return hashlib.sha256(_canonical(value)).hexdigest()

def bind_snapshot_receipts(
    *, previous_activation: Mapping[str, Any],
    next_activation_template: Mapping[str, Any],
    snapshots: Sequence[Mapping[str, Any]],
) -> dict[str, Any]:
    if previous_activation.get("contract") != ACTIVATION_CONTRACT             or next_activation_template.get("contract") != ACTIVATION_CONTRACT:
        raise ValueError("activation contract differs")
    if int(next_activation_template["wave_index"]) != int(previous_activation["wave_index"]) + 1:
        raise ValueError("activation wave is not consecutive")
    previous = {str(row["root_id"]): row for row in previous_activation["activations"]}
    by_root = {}
    for snapshot in snapshots:
        root_id = str(snapshot["root_id"])
        digest = str(snapshot["snapshot_fingerprint"])
        if len(digest) != 64 or _sha({k:v for k,v in snapshot.items() if k != "snapshot_fingerprint"}) != digest:
            raise ValueError("snapshot content fingerprint differs")
        if root_id in by_root:
            raise ValueError("snapshot root is duplicated")
        by_root[root_id] = snapshot
    rows = []
    bound = 0
    for source in next_activation_template["activations"]:
        row = dict(source)
        if row["activation_mode"] == "RESTORE_SNAPSHOT":
            root_id = str(row["root_id"])
            if root_id not in previous or root_id not in by_root:
                raise ValueError("continuation root or snapshot is absent")
            if str(previous[root_id]["tree_id"]) != str(row["tree_id"]):
                raise ValueError("continuation root/tree binding differs")
            snapshot = by_root[root_id]
            if str(snapshot["root_id"]) != root_id:
                raise ValueError("snapshot root differs")
            row["required_previous_snapshot_sha256"] = str(snapshot["snapshot_fingerprint"])
            bound += 1
        else:
            row["required_previous_snapshot_sha256"] = None
        rows.append(row)
    core = {k:v for k,v in next_activation_template.items() if k not in ("activation_sha256", "activations")}
    core["activations"] = rows
    core["previous_activation_sha256"] = str(previous_activation["activation_sha256"])
    core["runtime_snapshot_receipt_binding"] = True
    result = {**core, "activation_sha256": _sha(core)}
    if bound < 1:
        raise ValueError("no continuation snapshot was bound")
    return result

def write_content_addressed(root: Path, document: Mapping[str, Any]):
    root = Path(root); root.mkdir(parents=True, exist_ok=True)
    payload = _canonical(document); digest = hashlib.sha256(payload).hexdigest()
    path = root / (digest + ".json")
    if path.exists() and path.read_bytes() != payload:
        raise ValueError("content-addressed activation collision")
    if not path.exists():
        tmp = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
        tmp.write_bytes(payload); os.replace(tmp, path)
    return path, digest
