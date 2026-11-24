#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
SCHEMA="$TMP/121R3D_B_A_native_backup_snapshot_schema.json"
RESULT="$TMP/121R3D_B_B_snapshot_fingerprint_algorithms.json"
SUMMARY="$TMP/121R3D_B_B_SUMMARY.txt"
STDERR="$TMP/121R3D_B_B.stderr"
LOG="$TMP/121R3D_B_B_verify_snapshot_fingerprint_algorithms.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$SCHEMA" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import copy, hashlib, json, os, sys, tempfile
from pathlib import Path

schema_path, result_path = sys.argv[1:]
with open(schema_path, encoding="utf-8") as fh:
    schema = json.load(fh)
if schema.get("status") != "PASS" or schema.get("snapshot_count") != 5:
    raise RuntimeError("snapshot schema authority differs")

def canonical(value, ensure_ascii=True, newline=False):
    raw = json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=ensure_ascii).encode()
    return raw + (b"\n" if newline else b"")

def digest(value, ensure_ascii=True, newline=False):
    return hashlib.sha256(canonical(value, ensure_ascii, newline)).hexdigest()

node_algorithms = {
    "EXCLUDE_NODE_RECORD_FINGERPRINT": lambda n: {k:v for k,v in n.items() if k != "node_record_fingerprint"},
    "EXCLUDE_NODE_RECORD_FINGERPRINT_AND_NODE_ID": lambda n: {k:v for k,v in n.items() if k not in ("node_record_fingerprint","node_id")},
}
snapshot_algorithms = {
    "EXCLUDE_SNAPSHOT_FINGERPRINT": lambda d: {k:v for k,v in d.items() if k != "snapshot_fingerprint"},
    "EXCLUDE_SNAPSHOT_FINGERPRINT_AND_APPLIED_EVENTS": lambda d: {k:v for k,v in d.items() if k not in ("snapshot_fingerprint","applied_terminal_event_ids")},
}

node_results = {name: {"matched": 0, "total": 0, "mismatches": []} for name in node_algorithms}
snapshot_results = {name: {"matched": 0, "total": 0, "mismatches": []} for name in snapshot_algorithms}
file_identity_matches = 0

for entry in schema["snapshots"]:
    path = Path(entry["path"])
    raw = path.read_bytes()
    if hashlib.sha256(raw).hexdigest() != entry["file_sha256"]:
        raise RuntimeError(f"snapshot changed: {path}")
    doc = json.loads(raw)
    if path.stem == doc.get("snapshot_fingerprint"):
        file_identity_matches += 1
    nodes = doc.get("nodes") or []
    if not isinstance(nodes, list):
        raise RuntimeError("fingerprint audit currently requires LIST node representation")
    for node in nodes:
        expected = node.get("node_record_fingerprint")
        if not expected:
            raise RuntimeError("node record fingerprint absent")
        for name, transform in node_algorithms.items():
            result = node_results[name]
            result["total"] += 1
            candidates = {
                "ascii_no_newline": digest(transform(copy.deepcopy(node)), True, False),
                "unicode_no_newline": digest(transform(copy.deepcopy(node)), False, False),
                "ascii_newline": digest(transform(copy.deepcopy(node)), True, True),
            }
            matching_variants = [variant for variant, value in candidates.items() if value == expected]
            if matching_variants:
                result["matched"] += 1
                result.setdefault("matching_variants", set()).update(matching_variants)
            else:
                result["mismatches"].append({"snapshot": str(path), "node_id": node.get("node_id"), "expected": expected, "calculated": candidates})
    expected_snapshot = doc.get("snapshot_fingerprint")
    for name, transform in snapshot_algorithms.items():
        result = snapshot_results[name]
        result["total"] += 1
        candidates = {
            "ascii_no_newline": digest(transform(copy.deepcopy(doc)), True, False),
            "unicode_no_newline": digest(transform(copy.deepcopy(doc)), False, False),
            "ascii_newline": digest(transform(copy.deepcopy(doc)), True, True),
        }
        matching_variants = [variant for variant, value in candidates.items() if value == expected_snapshot]
        if matching_variants:
            result["matched"] += 1
            result.setdefault("matching_variants", set()).update(matching_variants)
        else:
            result["mismatches"].append({"snapshot": str(path), "expected": expected_snapshot, "calculated": candidates})

for group in (node_results, snapshot_results):
    for result in group.values():
        result["matching_variants"] = sorted(result.get("matching_variants", set()))

valid_node = [name for name, result in node_results.items() if result["matched"] == result["total"] and result["total"] > 0]
valid_snapshot = [name for name, result in snapshot_results.items() if result["matched"] == result["total"] and result["total"] > 0]
out = {
    "contract": "stage121r3d-b-b-snapshot-fingerprint-algorithm-audit-v1",
    "status": "PASS",
    "snapshot_count": 5,
    "snapshot_filename_identity_match_count": file_identity_matches,
    "node_algorithm_results": node_results,
    "snapshot_algorithm_results": snapshot_results,
    "valid_node_algorithms": valid_node,
    "valid_snapshot_algorithms": valid_snapshot,
    "unique_node_algorithm_verified": len(valid_node) == 1,
    "unique_snapshot_algorithm_verified": len(valid_snapshot) == 1,
    "source_artifacts_changed": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3D_B_EXECUTE_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP" if len(valid_node)==1 and len(valid_snapshot)==1 else "121R3D_B_R1_USE_PROJECT_FINGERPRINT_IMPLEMENTATION",
}
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r3dbb.", dir=os.path.dirname(result_path))
try:
    with os.fdopen(fd, "w", encoding="utf-8") as fh:
        json.dump(out, fh, sort_keys=True, separators=(",", ":"))
        fh.write("\n")
    os.replace(tmp, result_path)
finally:
    if os.path.exists(tmp): os.unlink(tmp)
print(json.dumps(out, sort_keys=True))
PY
RC=$?
set -e

if [[ $RC -eq 0 ]]; then
  "$PYTHON" - "$RESULT" "$SUMMARY" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
with open(sys.argv[2],"w") as f:
    f.write("STAGE_121R3D_B_B_STATUS=PASS\n")
    f.write("SNAPSHOT_FINGERPRINT_ALGORITHM_AUDIT_COMPLETE=true\n")
    f.write(f"SNAPSHOT_COUNT={d['snapshot_count']}\n")
    f.write(f"SNAPSHOT_FILENAME_IDENTITY_MATCH_COUNT={d['snapshot_filename_identity_match_count']}\n")
    f.write(f"UNIQUE_NODE_ALGORITHM_VERIFIED={str(d['unique_node_algorithm_verified']).lower()}\n")
    f.write(f"UNIQUE_SNAPSHOT_ALGORITHM_VERIFIED={str(d['unique_snapshot_algorithm_verified']).lower()}\n")
    f.write("SOURCE_ARTIFACTS_CHANGED=false\nNATIVE_BACKUP_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n")
    f.write(f"NEXT_STAGE={d['next_stage']}\nRESULT={sys.argv[1]}\n")
PY
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3D_B_B_STATUS=FAIL
RC=14911
REASON=SNAPSHOT_FINGERPRINT_ALGORITHM_AUDIT_FAILED
SOURCE_ARTIFACTS_CHANGED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
fi

cat "$SUMMARY"
exit "$RC"
