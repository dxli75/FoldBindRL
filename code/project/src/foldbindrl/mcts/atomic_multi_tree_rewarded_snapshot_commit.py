"""Atomically turn a multi-tree search snapshot bundle into rewarded snapshots."""
from __future__ import annotations
import hashlib, json, os, shutil, tempfile
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence
from .multi_wave_native_terminal_backup import apply_terminal_backup_once
from .multi_wave_terminal_backup_contract import terminal_backup_event_id

CONTRACT = "foldbindrl-atomic-multi-tree-rewarded-snapshot-commit-v1"
class AtomicRewardedSnapshotCommitError(RuntimeError): pass

def _canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
def _sha(value: Any) -> str: return hashlib.sha256(_canonical(value)).hexdigest()
def _hex(value: Any, label: str) -> str:
    text=str(value)
    if len(text)!=64 or any(c not in "0123456789abcdef" for c in text):
        raise AtomicRewardedSnapshotCommitError(f"{label} is not a sha256 identity")
    return text

def commit_rewarded_snapshot_bundle(*, input_snapshots: Sequence[Mapping[str,Any]],
        terminal_events: Sequence[Mapping[str,Any]], ledger_path: str,
        tree_loader: Callable[[Mapping[str,Any]],Any],
        path_resolver: Callable[[Any,Sequence[str]],Sequence[Any]],
        snapshotter: Callable[[Any,Mapping[str,Any]],Mapping[str,Any]],
        output_root: str) -> dict[str,Any]:
    if not input_snapshots or not terminal_events:
        raise AtomicRewardedSnapshotCommitError("snapshot/event inventory is empty")
    snapshots={str(x["tree_id"]):dict(x) for x in input_snapshots}
    if len(snapshots)!=len(input_snapshots):
        raise AtomicRewardedSnapshotCommitError("tree identity is duplicated")
    event_ids=[]
    for event in terminal_events:
        if not event.get("terminal_evidence_complete"):
            raise AtomicRewardedSnapshotCommitError("incomplete terminal evidence cannot be backed up")
        tree_id=str(event.get("tree_id","")); path=event.get("search_path_node_ids")
        if tree_id not in snapshots or not isinstance(path,list) or not path:
            raise AtomicRewardedSnapshotCommitError("terminal event tree/path binding differs")
        computed=terminal_backup_event_id(tree_id=event.get("tree_id",""),node_id=event.get("node_id",""),candidate_id=event.get("candidate_id",""),terminal_evaluation_fingerprint=event.get("terminal_evaluation_fingerprint",""),reward_mapping_fingerprint=event.get("reward_mapping_fingerprint",""))
        declared=_hex(event.get("terminal_event_id"),"terminal event id")
        if declared != computed: raise AtomicRewardedSnapshotCommitError("terminal event content identity differs")
        event_ids.append(computed)
    if len(set(event_ids))!=len(event_ids):
        raise AtomicRewardedSnapshotCommitError("terminal event identity is duplicated")

    # Restore isolated trees and resolve every path before any durable mutation.
    trees={key:tree_loader(value) for key,value in snapshots.items()}
    resolved=[]
    for event in terminal_events:
        tree=trees[str(event["tree_id"])]
        path=list(path_resolver(tree,event["search_path_node_ids"]))
        if not path: raise AtomicRewardedSnapshotCommitError("resolved backup path is empty")
        resolved.append((event,tree,path))

    destination=Path(output_root); destination.mkdir(parents=True,exist_ok=True)
    ledger=Path(ledger_path); ledger.parent.mkdir(parents=True,exist_ok=True)
    work=Path(tempfile.mkdtemp(prefix="rewarded-snapshot-commit.",dir=str(destination.parent)))
    temp_ledger=work/"ledger.json"
    if ledger.is_file(): shutil.copy2(ledger,temp_ledger)
    outputs=[]
    try:
        receipts=[]
        for event,tree,path in resolved:
            receipt=apply_terminal_backup_once(
                tree=tree,path=path,event=event,ledger_path=str(temp_ledger),
                state_snapshot_fingerprint=_hex(snapshots[str(event["tree_id"])]["snapshot_fingerprint"],"snapshot fingerprint"),
                policy_target_fingerprint=_hex(event["policy_target_fingerprint"],"policy target fingerprint"))
            if not receipt.get("native_backup_applied") and not receipt.get("duplicate_skipped"):
                raise AtomicRewardedSnapshotCommitError("eligible terminal event was not committed")
            receipts.append(receipt)
        for tree_id in sorted(trees):
            document=dict(snapshotter(trees[tree_id],snapshots[tree_id]))
            fingerprint=_hex(document.get("snapshot_fingerprint"),"rewarded snapshot fingerprint")
            payload=_canonical(document); artifact=hashlib.sha256(payload).hexdigest()
            path=work/f"{artifact}.json"; path.write_bytes(payload)
            outputs.append({"tree_id":tree_id,"snapshot_fingerprint":fingerprint,
                            "artifact_sha256":artifact,"temporary_path":str(path)})
        published=[]
        for row in outputs:
            src=Path(row.pop("temporary_path")); dst=destination/f"{row['artifact_sha256']}.json"
            if dst.exists() and dst.read_bytes()!=src.read_bytes():
                raise AtomicRewardedSnapshotCommitError("content-addressed snapshot collision")
            if not dst.exists(): os.replace(src,dst)
            published.append({**row,"cache_path":str(dst)})
        if temp_ledger.is_file(): os.replace(temp_ledger,ledger)
        core={"contract":CONTRACT,"status":"PASS","input_tree_count":len(snapshots),
              "terminal_event_count":len(terminal_events),"event_ids":sorted(event_ids),
              "output_tree_snapshots":published,"exactly_once_backup_complete":True,
              "cross_tree_preflight_complete":True}
        return {**core,"commit_sha256":_sha(core)}
    finally:
        shutil.rmtree(work,ignore_errors=True)
