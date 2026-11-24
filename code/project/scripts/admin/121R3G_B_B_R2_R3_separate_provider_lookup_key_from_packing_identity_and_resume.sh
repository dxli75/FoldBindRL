#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R2_R3"
PROVIDER="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
PERSISTENCE="$PROJECT/src/foldbindrl/mcts/raw_packing_evidence_persistence.py"
R2="$PROJECT/scripts/admin/121R3G_B_B_R2_run_real_provider_raw_evidence_persistence_canary.sh"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_packing_identity_separation.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_separate_provider_lookup_key_from_packing_identity_and_resume.log"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  {
    printf 'STAGE_121R3G_B_B_R2_R3_STATUS=FAIL\n'
    printf 'RC=15123\n'
    printf 'REASON=%s\n' "$reason"
    printf 'REAL_PROVIDER_CANARY_COMPLETE=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'BACKUP=%s\n' "$BACKUP"
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

for required in "$PROVIDER" "$PERSISTENCE" "$R2"; do
  [[ -f "$required" ]] || fail "MISSING_REQUIRED_FILE:${required}"
  cp -a "$required" "$BACKUP/"
done

"$PYTHON" - "$PROVIDER" "$PERSISTENCE" <<'PY' 2>"$STDERR" \
  || fail "PACKING_IDENTITY_SEPARATION_PATCH_FAILED"
import ast
import sys
from pathlib import Path

provider = Path(sys.argv[1])
persistence = Path(sys.argv[2])

provider_source = provider.read_text()
old_call = (
    "persist_runtime_packing_evidence(evidence, "
    "declared_packing_fingerprint=str(evidence_key))"
)
new_call = (
    "persist_runtime_packing_evidence(evidence, "
    "declared_packing_fingerprint=str(evidence[\"packing_fingerprint\"]), "
    "provider_evidence_key=evidence_key)"
)
if provider_source.count(old_call) != 1:
    raise RuntimeError(
        f"expected one incorrect persistence call, found {provider_source.count(old_call)}"
    )
provider_source = provider_source.replace(old_call, new_call)
ast.parse(provider_source)

persistence_source = persistence.read_text()
old_signature = '''    declared_packing_fingerprint: str,
    cache_root: str | os.PathLike[str] | None = None,
) -> Path:'''
new_signature = '''    declared_packing_fingerprint: str,
    provider_evidence_key: Any | None = None,
    cache_root: str | os.PathLike[str] | None = None,
) -> Path:'''
if persistence_source.count(old_signature) != 1:
    raise RuntimeError("persistence function signature anchor differs")
persistence_source = persistence_source.replace(old_signature, new_signature)

old_payload = '''        "packing_fingerprint": declared,
        "raw_evidence_sha256": raw_sha,'''
new_payload = '''        "packing_fingerprint": declared,
        "provider_evidence_key": provider_evidence_key,
        "raw_evidence_sha256": raw_sha,'''
if persistence_source.count(old_payload) != 1:
    raise RuntimeError("persistence payload anchor differs")
persistence_source = persistence_source.replace(old_payload, new_payload)
ast.parse(persistence_source)

provider.write_text(provider_source)
persistence.write_text(persistence_source)
PY

"$PYTHON" -m py_compile "$PROVIDER" "$PERSISTENCE" 2>>"$STDERR" \
  || fail "PATCHED_RUNTIME_COMPILE_FAILED"

PROJECT="$PROJECT" PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" <<'PY' 2>>"$STDERR" \
  || fail "PACKING_IDENTITY_UNIT_SMOKE_FAILED"
import hashlib
import json
import tempfile
from pathlib import Path
import sys

project = Path(sys.argv[1])
sys.path.insert(0, str(project / "src"))
from foldbindrl.mcts.raw_packing_evidence_persistence import (
    persist_runtime_packing_evidence,
)

fingerprint = hashlib.sha256(b"physical-packing").hexdigest()
lookup_key = (fingerprint, "ACDEFG")
evidence = {
    "packing_fingerprint": fingerprint,
    "assignments": [{"residue_index_zero_based": 2, "amino_acid": "D"}],
    "nodes": [{"node_id": "node-2", "residue_index_zero_based": 2}],
}
with tempfile.TemporaryDirectory() as temporary:
    path = persist_runtime_packing_evidence(
        evidence,
        declared_packing_fingerprint=fingerprint,
        provider_evidence_key=lookup_key,
        cache_root=temporary,
    )
    doc = json.loads(path.read_text())
    if doc["packing_fingerprint"] != fingerprint:
        raise RuntimeError("physical packing identity was not preserved")
    if doc["provider_evidence_key"] != [fingerprint, "ACDEFG"]:
        raise RuntimeError("provider lookup key was not preserved separately")
PY

set +e
PROJECT="$PROJECT" PYTHON="$PYTHON" bash "$R2"
R2_RC=$?
set -e
[[ "$R2_RC" -eq 0 ]] || fail "RESUMED_REAL_PROVIDER_CANARY_FAILED"

R2_RESULT="$TMP_ROOT/121R3G_B_B_R2_real_provider_raw_evidence_canary.json"
[[ -f "$R2_RESULT" ]] || fail "RESUMED_R2_RESULT_ABSENT"

"$PYTHON" - "$R2_RESULT" "$RESULT" <<'PY' 2>>"$STDERR" \
  || fail "POST_CANARY_IDENTITY_AUDIT_FAILED"
import json
import sys
from pathlib import Path

source = json.loads(Path(sys.argv[1]).read_text())
if source.get("status") != "PASS" or not source.get("real_provider_called"):
    raise RuntimeError("real provider canary is not PASS")
if not source.get("assignments_and_nodes_roundtrip_verified"):
    raise RuntimeError("raw evidence roundtrip is not verified")
files = [Path(value) for value in source.get("persisted_raw_evidence_files", [])]
if not files:
    raise RuntimeError("persisted evidence file inventory is empty")
for path in files:
    doc = json.loads(path.read_text())
    fingerprint = doc.get("packing_fingerprint")
    key = doc.get("provider_evidence_key")
    raw = doc.get("raw_evidence", {})
    if raw.get("packing_fingerprint") != fingerprint:
        raise RuntimeError("raw/disk physical packing identity differs")
    if not isinstance(key, list) or not key or key[0] != fingerprint:
        raise RuntimeError("provider lookup key is not separately bound")

result = {
    "status": "PASS",
    "contract": "stage121r3g-b-b-r2-r3-packing-identity-separation-v1",
    "provider_lookup_key_role": "IN_MEMORY_LOOKUP_ONLY",
    "packing_fingerprint_role": "AUTHORITATIVE_PHYSICAL_PACKING_IDENTITY",
    "provider_lookup_key_preserved_separately": True,
    "real_provider_canary_complete": True,
    "persisted_evidence_file_count": len(files),
    "assignments_and_nodes_roundtrip_verified": True,
    "historical_packing_evidence_recovered": False,
    "production_puct_wired": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS",
}
Path(sys.argv[2]).write_text(json.dumps(result, sort_keys=True) + "\n")
PY

COUNT="$($PYTHON -c 'import json,sys;print(json.load(open(sys.argv[1]))["persisted_evidence_file_count"])' "$RESULT")"
{
  printf 'STAGE_121R3G_B_B_R2_R3_STATUS=PASS\n'
  printf 'PROVIDER_LOOKUP_KEY_SEPARATED_FROM_PACKING_IDENTITY=true\n'
  printf 'PROVIDER_LOOKUP_KEY_PRESERVED_SEPARATELY=true\n'
  printf 'PACKING_FINGERPRINT_IS_AUTHORITATIVE_PHYSICAL_IDENTITY=true\n'
  printf 'REAL_PROVIDER_CANARY_COMPLETE=true\n'
  printf 'PERSISTED_EVIDENCE_FILE_COUNT=%s\n' "$COUNT"
  printf 'ASSIGNMENTS_AND_NODES_ROUNDTRIP_VERIFIED=true\n'
  printf 'HISTORICAL_PACKING_EVIDENCE_RECOVERED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'RESULT=%s\n' "$RESULT"
  printf 'NEXT_STAGE=121R3G_B_B_R3_NORMALIZE_LIVE_RAW_EVIDENCE_INTO_MANDATORY_RECEIPTS\n'
  printf 'BACKUP=%s\n' "$BACKUP"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$RESULT"
