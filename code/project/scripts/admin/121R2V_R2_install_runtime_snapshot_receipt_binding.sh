#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
MODULE="$PROJECT/src/foldbindrl/mcts/mixed_tier_snapshot_receipts.py"
RESULT="$OUT/121R2V_R2_snapshot_receipt_binding.json"
SUMMARY="$OUT/121R2V_R2_SUMMARY.txt"

cd "$PROJECT"

"$PYTHON" - "$MODULE" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
source = '''"""Bind real Wave-N tree snapshot receipts into Wave-(N+1) activation.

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
    if previous_activation.get("contract") != ACTIVATION_CONTRACT \
            or next_activation_template.get("contract") != ACTIVATION_CONTRACT:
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
'''
path.write_text(source, encoding="utf-8")
PY

"$PYTHON" -m py_compile "$MODULE"

"$PYTHON" - "$PROJECT" "$RESULT" <<'PY'
import json, sys
from pathlib import Path
from foldbindrl.mcts.mixed_tier_snapshot_receipts import bind_snapshot_receipts

project=Path(sys.argv[1]); output=Path(sys.argv[2])
a0=json.loads((project/'cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json').read_text())
a1=json.loads((project/'cache/generation4_mixed_tier_wave_activations/4ede5d2fe31e5db28172886cfde92e37aaa687c2bb9e58ba7cfa500c6b414966.json').read_text())
restore=[x for x in a1['activations'] if x['activation_mode']=='RESTORE_SNAPSHOT']
placeholder_count=sum(x.get('required_previous_snapshot_sha256')==x.get('tree_id') for x in restore)
if placeholder_count != len(restore) or placeholder_count < 1:
    raise RuntimeError('expected placeholder snapshot bindings were not detected')
# Contract smoke with real-format, content-addressed minimal documents.
snapshots=[]
import hashlib
for row in restore:
    core={'root_id':row['root_id'],'tree_id':row['tree_id'],'contract':'packing-puct-tree-snapshot-v1'}
    core['snapshot_fingerprint']=hashlib.sha256(json.dumps(core,sort_keys=True,separators=(',',':')).encode()).hexdigest()
    snapshots.append(core)
bound=bind_snapshot_receipts(previous_activation=a0,next_activation_template=a1,snapshots=snapshots)
bound_rows=[x for x in bound['activations'] if x['activation_mode']=='RESTORE_SNAPSHOT']
if any(x['required_previous_snapshot_sha256']==x['tree_id'] for x in bound_rows):
    raise RuntimeError('placeholder survived receipt binding')
result={'status':'PASS','contract':'stage121r2v-r2-runtime-snapshot-receipt-binding-v1','placeholder_binding_count_detected':placeholder_count,'continuation_tree_count':len(bound_rows),'real_snapshot_binding_runtime_ready':True,'gpu_canary_executed':False,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R2V_R3_EXECUTE_WAVE0_GPU_AND_BIND_REAL_SNAPSHOT_RECEIPTS'}
output.write_text(json.dumps(result,sort_keys=True)+'\n')
print(json.dumps(result,sort_keys=True))
PY

cat > "$SUMMARY" <<EOF
STAGE_121R2V_R2_STATUS=PASS
PLACEHOLDER_SNAPSHOT_BINDING_DETECTED=true
TREE_ID_IS_NOT_SNAPSHOT_SHA256=true
RUNTIME_SNAPSHOT_RECEIPT_BINDER_READY=true
GPU_CANARY_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R2V_R3_EXECUTE_WAVE0_GPU_AND_BIND_REAL_SNAPSHOT_RECEIPTS
MODULE=$MODULE
RESULT=$RESULT
EOF

cat "$SUMMARY"
cat "$RESULT"
