"""Exactly-once formal receipt commit at the PUCT accepted-child boundary."""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Mapping

from .live_packing_receipt_adapter import persist_bound_receipt


class PUCTPackingReceiptRuntimeError(RuntimeError):
    pass


class PUCTPackingReceiptRuntime:
    def __init__(self, *, raw_evidence_root: str | Path, receipt_root: str | Path) -> None:
        self.raw_evidence_root = Path(raw_evidence_root)
        self.receipt_root = Path(receipt_root)
        self.commit_count = 0
        self.receipt_paths: list[str] = []

    def commit_feasible_child(
        self, *, request: Any, decision: Any, tree: Any, child: Any,
        static_geometry: Any, provider: Any,
    ) -> tuple[Path, ...]:
        if not bool(getattr(decision, "feasible", False)):
            raise PUCTPackingReceiptRuntimeError("cannot commit a rejected decision")
        task = tree.task
        root_id = str(task.get("root_id", ""))
        tree_id = str(task.get("tree_id", ""))
        source_context_id = str(tree.root_record.get("source_context_id", ""))
        if not root_id or not tree_id or not source_context_id:
            raise PUCTPackingReceiptRuntimeError(
                "PUCT root/tree/source binding is incomplete"
            )
        geometry_fp = str(getattr(static_geometry, "geometry_fingerprint", ""))
        if not geometry_fp:
            raise PUCTPackingReceiptRuntimeError("static geometry fingerprint is absent")
        context = tree.context
        anchors = context.get("directional_anchor_expectations", [])
        if not isinstance(anchors, list):
            raise PUCTPackingReceiptRuntimeError(
                "directional anchor expectations are not a list"
            )
        paths = []
        for fingerprint in decision.packing_fingerprints:
            raw_path = self.raw_evidence_root / f"{fingerprint}.json"
            if not raw_path.is_file():
                raise PUCTPackingReceiptRuntimeError(
                    f"raw packing evidence is absent: {fingerprint}"
                )
            wrapper = json.loads(raw_path.read_text())
            binding = {
                "request_fingerprint": str(request.request_fingerprint),
                "source_context_id": source_context_id,
                "verified_context_id": str(request.context_id),
                "pose_id": str(request.pose_id),
                "root_id": root_id,
                "tree_id": tree_id,
                "node_id": str(child.node_id),
                "mutation_history": [list(value) for value in child.mutation_history],
                "geometry_fingerprint": geometry_fp,
                "directional_anchor_expectations": anchors,
            }
            path = persist_bound_receipt(wrapper, binding, self.receipt_root)
            paths.append(path)
            self.receipt_paths.append(str(path))
        self.commit_count += len(paths)
        return tuple(paths)
