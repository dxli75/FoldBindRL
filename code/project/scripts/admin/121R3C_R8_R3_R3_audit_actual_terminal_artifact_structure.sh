#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
TMP="${TMPDIR_STAGE121:-/tmp/a_x}"
TERMINAL="$PROJECT/cache/mcts_portfolio_terminal_evaluations/4096061f654fc4ac1bd6aaf72e8eb9cefd15dff94b7cd4b898532ef79d9abd1c.json"
AUDIT="$TMP/121R3C_R8_R2_exact_search_provider_lineage.json"
R7_SUMMARY="$TMP/121R3C_R7_SUMMARY.txt"
RESULT="$TMP/121R3C_R8_R3_R3_actual_terminal_artifact_structure.json"
SUMMARY="$TMP/121R3C_R8_R3_R3_SUMMARY.txt"
STDERR="$TMP/121R3C_R8_R3_R3.stderr"
LOG="$TMP/121R3C_R8_R3_R3_audit_actual_terminal_artifact_structure.log"

mkdir -p "$TMP"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$TERMINAL" "$AUDIT" "$R7_SUMMARY" "$RESULT" >"$LOG" 2>"$STDERR" <<'PY'
import hashlib, json, os, sys, tempfile

terminal_path, audit_path, r7_path, result_path = sys.argv[1:]
with open(terminal_path, "rb") as fh:
    raw = fh.read()
doc = json.loads(raw)
with open(audit_path, encoding="utf-8") as fh:
    audit = json.load(fh)
with open(r7_path, encoding="utf-8") as fh:
    r7_lines = [line.rstrip("\n") for line in fh if line.strip()]

def scalar(value):
    return value is None or isinstance(value, (str, int, float, bool))

dict_inventory = []
list_inventory = []
candidate_occurrences = []
fingerprint_occurrences = []
target_candidate = "196f8db21c6603d6b30c3f6486b1a49196d007ec371b10c48d67a337b67e33ce"
target_fps = set(audit.get("expected_packing_fingerprints") or [])

def walk(value, path="$"):
    if isinstance(value, dict):
        scalars = {str(k): v for k, v in value.items() if scalar(v)}
        dict_inventory.append({
            "path": path,
            "keys": sorted(map(str, value.keys())),
            "scalar_fields": scalars,
        })
        for key, child in value.items():
            walk(child, f"{path}.{key}")
    elif isinstance(value, list):
        list_inventory.append({"path": path, "length": len(value)})
        for index, child in enumerate(value):
            walk(child, f"{path}[{index}]")
    elif isinstance(value, str):
        if value == target_candidate:
            candidate_occurrences.append(path)
        if value in target_fps:
            fingerprint_occurrences.append({"path": path, "fingerprint": value})

walk(doc)
out = {
    "contract": "stage121r3c-r8-r3-r3-actual-terminal-artifact-structure-audit-v1",
    "status": "PASS",
    "terminal_path": terminal_path,
    "terminal_filename_identity": os.path.basename(terminal_path).removesuffix(".json"),
    "terminal_file_sha256": hashlib.sha256(raw).hexdigest(),
    "terminal_file_size": len(raw),
    "root_json_type": type(doc).__name__,
    "dictionary_count": len(dict_inventory),
    "list_count": len(list_inventory),
    "dictionary_inventory": dict_inventory,
    "list_inventory": list_inventory,
    "target_candidate_occurrences": candidate_occurrences,
    "target_fingerprint_occurrences": fingerprint_occurrences,
    "r7_summary_lines": r7_lines,
    "source_artifacts_changed": False,
    "native_backup_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3C_R8_R3_R4_CLOSE_FROM_OBSERVED_TERMINAL_SCHEMA",
}
os.makedirs(os.path.dirname(result_path), exist_ok=True)
fd, tmp = tempfile.mkstemp(prefix=".r8r3r3.", dir=os.path.dirname(result_path))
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
  cat >"$SUMMARY" <<EOF
STAGE_121R3C_R8_R3_R3_STATUS=PASS
ACTUAL_TERMINAL_ARTIFACT_STRUCTURE_AUDIT_COMPLETE=true
SOURCE_ARTIFACTS_CHANGED=false
NATIVE_BACKUP_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
NEXT_STAGE=121R3C_R8_R3_R4_CLOSE_FROM_OBSERVED_TERMINAL_SCHEMA
RESULT=$RESULT
LOG=$LOG
EOF
else
  cat >"$SUMMARY" <<EOF
STAGE_121R3C_R8_R3_R3_STATUS=FAIL
RC=148833
REASON=ACTUAL_TERMINAL_ARTIFACT_STRUCTURE_AUDIT_FAILED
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
