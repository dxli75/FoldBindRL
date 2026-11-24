from __future__ import annotations
from collections.abc import Mapping
from typing import Any
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree

CONTRACT = "generation4-cross-wave-tree-restore-v1"

class CrossWaveTreeRestoreError(RuntimeError): pass

def restore_tree_for_next_wave(document: Mapping[str,Any], *, next_task: Mapping[str,Any],
        root_record: Mapping[str,Any], verified_context: Mapping[str,Any],
        checkpoint_sha256: str, packing_provider: Any, static_geometry: Any):
    """Restore with immutable snapshot identities, then bind the next-wave task."""
    if str(document.get("checkpoint_sha256")) != str(checkpoint_sha256):
        raise CrossWaveTreeRestoreError("checkpoint changed across continuation")
    if str(document.get("tree_id")) != str(next_task.get("tree_id")):
        raise CrossWaveTreeRestoreError("tree identity changed across continuation")
    if str(document.get("root_id")) != str(next_task.get("root_id")):
        raise CrossWaveTreeRestoreError("root identity changed across continuation")
    source = str(document.get("source_context_id"))
    if source != str(next_task.get("source_context_id")) or source != str(root_record.get("source_context_id")):
        raise CrossWaveTreeRestoreError("source context changed across continuation")
    old_task = {**dict(next_task), "task_id": str(document["task_id"])}
    tree = restore_tree(document, task=old_task, root_record=root_record,
        verified_context=verified_context,
        expected_search_workplan_sha256=str(document["search_workplan_sha256"]),
        expected_checkpoint_sha256=checkpoint_sha256,
        packing_provider=packing_provider, static_geometry=static_geometry)
    tree.task = dict(next_task)
    tree.root_record = dict(root_record)
    tree.task["continued_from_snapshot_sha256"] = str(document["snapshot_fingerprint"])
    tree.task["previous_wave_index"] = int(document["wave_index"])
    return tree

__all__=["CONTRACT","CrossWaveTreeRestoreError","restore_tree_for_next_wave"]
