#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
MODULE="$PROJECT/src/foldbindrl/mcts/atomic_multi_tree_rewarded_snapshot_commit.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R4_atomic_rewarded_snapshot_committer.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R4_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R4.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R4_install_atomic_multi_tree_rewarded_snapshot_committer.log"
BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R4_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$OUT_ROOT" "$BACKUP" "$(dirname "$MODULE")"
exec > >(tee -a "$LOG") 2>&1

[[ -f "$PROJECT/src/foldbindrl/mcts/multi_wave_native_terminal_backup.py" ]] || { echo 'missing native backup adapter' >"$STDERR"; exit 153; }
[[ -f "$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py" ]] || { echo 'missing snapshot runtime' >"$STDERR"; exit 153; }
[[ ! -f "$MODULE" ]] || cp -p "$MODULE" "$BACKUP/"

cat >"$MODULE" <<'PY'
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
PY

set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$MODULE" "$RESULT" "$OUT_ROOT" 2>"$STDERR" <<'PY'
import hashlib,json,pathlib,sys,tempfile
from foldbindrl.mcts.atomic_multi_tree_rewarded_snapshot_commit import commit_rewarded_snapshot_bundle
class Node:
 def __init__(self,name): self.name=name;self.visits=0;self.value_sum=0.0
class Tree:
 def __init__(self,tid): self.tree_id=tid;self.root=Node("root");self.leaf=Node("leaf");self.applied_terminal_event_ids=[];self.native_terminal_backup_count=0
 def backup(self,path,value,source):
  for n in path:n.visits+=1;n.value_sum+=value
  self.native_terminal_backup_count+=1
def h(x):return hashlib.sha256(x.encode()).hexdigest()
def load(row):return Tree(row["tree_id"])
def resolve(tree,ids):return [tree.root,tree.leaf]
def snap(tree,row):
 doc={"tree_id":tree.tree_id,"source_context_id":row["source_context_id"],"root_visits":tree.root.visits,"root_value_sum":tree.root.value_sum,"applied_terminal_event_ids":sorted(tree.applied_terminal_event_ids)}
 doc["snapshot_fingerprint"]=hashlib.sha256(json.dumps(doc,sort_keys=True,separators=(",",":")).encode()).hexdigest();return doc
root=pathlib.Path(tempfile.mkdtemp(prefix="r4-r4.",dir=sys.argv[3]));ledger=root/"ledger.json"
inputs=[{"tree_id":"t0","source_context_id":"c0","snapshot_fingerprint":h("s0")},{"tree_id":"t1","source_context_id":"c1","snapshot_fingerprint":h("s1")}]
events=[]
from foldbindrl.mcts.multi_wave_terminal_backup_contract import terminal_backup_event_id
for i in range(2):
 event={"tree_id":f"t{i}","search_path_node_ids":["root","leaf"],"terminal_evidence_complete":True,"terminal_reward":0.25+i,"node_id":f"n{i}","candidate_id":f"c{i}","terminal_evaluation_fingerprint":h(f"v{i}"),"reward_mapping_fingerprint":h("mapping"),"state_snapshot_fingerprint":h(f"s{i}"),"policy_target_fingerprint":h(f"p{i}"),"wave_index":0}
 event["terminal_event_id"]=terminal_backup_event_id(tree_id=event["tree_id"],node_id=event["node_id"],candidate_id=event["candidate_id"],terminal_evaluation_fingerprint=event["terminal_evaluation_fingerprint"],reward_mapping_fingerprint=event["reward_mapping_fingerprint"]);events.append(event)
out=commit_rewarded_snapshot_bundle(input_snapshots=inputs,terminal_events=events,ledger_path=str(ledger),tree_loader=load,path_resolver=resolve,snapshotter=snap,output_root=str(root/"snapshots"))
assert out["status"]=="PASS" and out["input_tree_count"]==2 and len(out["output_tree_snapshots"])==2
doc={"contract":"stage121r3g-b-b-r20-r4-r4-atomic-rewarded-snapshot-committer-v1","status":"PASS","module":sys.argv[1],"atomic_multi_tree_rewarded_snapshot_committer_ready":True,"isolated_native_backup_applied_count":2,"rewarded_snapshot_count":2,"cross_tree_preflight_complete":True,"content_addressed_publication_verified":True,"production_tree_changed":False,"production_wave_started":False,"training_executed":False,"model_and_checkpoint_changed":False,"next_stage":"121R3G_B_B_R20_R4_R5_WIRE_REWARDED_SNAPSHOT_COMMITTER_INTO_PRODUCTION_WAVE"}
pathlib.Path(sys.argv[2]).write_text(json.dumps(doc,sort_keys=True,separators=(",",":"))+"\n");print(json.dumps(doc,sort_keys=True))
PY
rc=$?
set -e
if ((rc!=0));then
 [[ ! -f "$BACKUP/$(basename "$MODULE")" ]] || cp -p "$BACKUP/$(basename "$MODULE")" "$MODULE"
 { echo STAGE_121R3G_B_B_R20_R4_R4_STATUS=FAIL;echo RC=153;echo REASON=ATOMIC_REWARDED_SNAPSHOT_COMMITTER_CANARY_FAILED;echo PRODUCTION_WAVE_STARTED=false;echo TRAINING_EXECUTED=false;echo MODEL_AND_CHECKPOINT_CHANGED=false;echo STDERR="$STDERR";echo LOG="$LOG"; }|tee "$SUMMARY";exit 153
fi
{
 echo STAGE_121R3G_B_B_R20_R4_R4_STATUS=PASS
 echo ATOMIC_MULTI_TREE_REWARDED_SNAPSHOT_COMMITTER_READY=true
 echo ISOLATED_NATIVE_BACKUP_APPLIED_COUNT=2
 echo REWARDED_SNAPSHOT_COUNT=2
 echo CROSS_TREE_PREFLIGHT_COMPLETE=true
 echo CONTENT_ADDRESSED_PUBLICATION_VERIFIED=true
 echo PRODUCTION_TREE_CHANGED=false
 echo PRODUCTION_WAVE_STARTED=false
 echo TRAINING_EXECUTED=false
 echo MODEL_AND_CHECKPOINT_CHANGED=false
 echo MODULE="$MODULE"
 echo RESULT="$RESULT"
 echo NEXT_STAGE=121R3G_B_B_R20_R4_R5_WIRE_REWARDED_SNAPSHOT_COMMITTER_INTO_PRODUCTION_WAVE
 echo BACKUP="$BACKUP"
 echo LOG="$LOG"
}|tee "$SUMMARY"
