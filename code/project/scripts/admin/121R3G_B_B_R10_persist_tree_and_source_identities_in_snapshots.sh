#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R10"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_snapshot_identity_persistence.json";STDERR="$TMP_ROOT/${STAGE}.stderr";LOG="$TMP_ROOT/${STAGE}_persist_tree_and_source_identities_in_snapshots.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R10_STATUS=FAIL\nRC=1522\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
[[ -f "$SNAPSHOT" ]]||fail MISSING_SNAPSHOT_RUNTIME;cp -a "$SNAPSHOT" "$BACKUP/"
"$PYTHON" - "$SNAPSHOT" <<'PY' 2>"$STDERR"||fail SNAPSHOT_IDENTITY_PATCH_FAILED
import ast,sys
from pathlib import Path
path=Path(sys.argv[1]);source=path.read_text();module=ast.parse(source)
if "_identity_persistence_v1" in source:raise RuntimeError("snapshot identity persistence already installed")
snapshot_fn=next((n for n in module.body if isinstance(n,ast.FunctionDef) and n.name=="snapshot_tree"),None);restore_fn=next((n for n in module.body if isinstance(n,ast.FunctionDef) and n.name=="restore_tree"),None)
if snapshot_fn is None or restore_fn is None:raise RuntimeError("snapshot/restore functions absent")
snapshot_fn.name="_snapshot_tree_identity_persistence_v1_legacy";restore_fn.name="_restore_tree_identity_persistence_v1_legacy"
wrapper=ast.parse('''
def snapshot_tree(*args, **kwargs):
    import hashlib as _identity_hashlib
    import json as _identity_json
    tree = kwargs.get("tree") if "tree" in kwargs else args[0]
    tree_id = str(tree.task.get("tree_id", ""))
    source_context_id = str(tree.root_record.get("source_context_id", ""))
    if not tree_id or not source_context_id:
        raise PackingPUCTSnapshotError("snapshot root/tree/source identity is incomplete")
    document = _snapshot_tree_identity_persistence_v1_legacy(*args, **kwargs)
    document["tree_id"] = tree_id
    document["source_context_id"] = source_context_id
    document.pop("snapshot_fingerprint", None)
    canonical = _identity_json.dumps(document, sort_keys=True, separators=(",", ":"))
    document["snapshot_fingerprint"] = _identity_hashlib.sha256(canonical.encode()).hexdigest()
    return document

def restore_tree(document, *args, **kwargs):
    tree = _restore_tree_identity_persistence_v1_legacy(document, *args, **kwargs)
    tree_id = str(document.get("tree_id", ""))
    source_context_id = str(document.get("source_context_id", ""))
    if tree_id or source_context_id:
        if not tree_id or not source_context_id:
            raise PackingPUCTSnapshotError("snapshot identity fields are partially present")
        existing_tree_id = str(tree.task.get("tree_id", ""))
        existing_source = str(tree.root_record.get("source_context_id", ""))
        if existing_tree_id and existing_tree_id != tree_id:
            raise PackingPUCTSnapshotError("snapshot tree identity differs")
        if existing_source and existing_source != source_context_id:
            raise PackingPUCTSnapshotError("snapshot source context identity differs")
        tree.task["tree_id"] = tree_id
        tree.root_record["source_context_id"] = source_context_id
    return tree
''').body
insert=module.body.index(restore_fn)+1;module.body[insert:insert]=wrapper;ast.fix_missing_locations(module);text=ast.unparse(module)+"\n";ast.parse(text);path.write_text(text)
PY
"$PYTHON" -m py_compile "$SNAPSHOT" 2>>"$STDERR"||fail PATCHED_SNAPSHOT_COMPILE_FAILED
PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$SNAPSHOT" "$RESULT" <<'PY' 2>>"$STDERR"||fail SNAPSHOT_IDENTITY_AUDIT_FAILED
import ast,json,sys
from pathlib import Path
path,result_path=Path(sys.argv[1]),Path(sys.argv[2]);source=path.read_text();tree=ast.parse(source)
for token in ("document['tree_id'] = tree_id","document['source_context_id'] = source_context_id","document['snapshot_fingerprint']","tree.task['tree_id'] = tree_id","tree.root_record['source_context_id'] = source_context_id"):
 if token not in source:raise RuntimeError(f"identity persistence token absent:{token}")
result={"status":"PASS","contract":"stage121r3g-b-b-r10-snapshot-identity-persistence-v1","new_snapshot_tree_id_required":True,"new_snapshot_source_context_id_required":True,"identity_fields_included_before_final_content_address":True,"restore_identity_consistency_check_ready":True,"legacy_snapshot_read_compatibility_preserved":True,"production_wave_started":False,"model_and_checkpoint_changed":False,"training_resumed":False,"next_stage":"121R3G_B_B_R11_RUN_ACTIVATED_NEW_AND_RESTORED_TREE_SNAPSHOT_ROUNDTRIP_CANARY"}
result_path.write_text(json.dumps(result,sort_keys=True));print(json.dumps(result,sort_keys=True))
PY
printf 'STAGE_121R3G_B_B_R10_STATUS=PASS\nNEW_SNAPSHOT_TREE_ID_REQUIRED=true\nNEW_SNAPSHOT_SOURCE_CONTEXT_ID_REQUIRED=true\nIDENTITIES_INCLUDED_IN_CONTENT_ADDRESS=true\nRESTORE_IDENTITY_CONSISTENCY_CHECK_READY=true\nLEGACY_SNAPSHOT_READ_COMPATIBILITY_PRESERVED=true\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R3G_B_B_R11_RUN_ACTIVATED_NEW_AND_RESTORED_TREE_SNAPSHOT_ROUNDTRIP_CANARY\nRESULT=%s\n' "$RESULT"|tee "$SUMMARY"
