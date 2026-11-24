#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R2"
TMP_ROOT="/tmp/a_x"

AUTHORITY_STEM="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
KNOWN_MUTATED_SHA="969e132432b3bd9060fd20b2cf53c54b624aac255e4ef8aad71c6eb2a33f549d"
AUTHORITY="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${AUTHORITY_STEM}.json"

REPORT="${TMP_ROOT}/${STAGE}_restore_content_addressed_authority.json"
DETAILS="${TMP_ROOT}/${STAGE}_restore_content_addressed_authority.txt"
LOG="${TMP_ROOT}/${STAGE}_restore_content_addressed_authority.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  exit "$rc"
}

[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"
[ -f "$AUTHORITY" ] || fail 120 "AUTHORITY_MISSING:$AUTHORITY"

rc=0
CUDA_VISIBLE_DEVICES="" \
PROJECT="$PROJECT" \
"$PYTHON" - "$AUTHORITY" "$AUTHORITY_STEM" "$KNOWN_MUTATED_SHA" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import hashlib
import json
import os
import shutil
import sys
from pathlib import Path
from typing import Any

authority = Path(sys.argv[1]).resolve()
expected_stem = sys.argv[2]
known_mutated_sha = sys.argv[3]
report_path = Path(sys.argv[4]).resolve()
details_path = Path(sys.argv[5]).resolve()
tmp_root = Path("/tmp/a_x")

class BoundaryError(RuntimeError):
    pass

def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()

def sha256_file(path: Path) -> str:
    return sha256_bytes(path.read_bytes())

def canonical_original_bytes(data: dict[str, Any]) -> bytes:
    # R8C10 builder used:
    # json.dumps(payload, indent=2, sort_keys=True).encode()
    return json.dumps(data, indent=2, sort_keys=True).encode()

observed_before = sha256_file(authority)
filename_stem = authority.stem

if filename_stem != expected_stem:
    raise BoundaryError(
        f"AUTHORITY_FILENAME_STEM_DIFFERS:{filename_stem}:{expected_stem}"
    )

data = json.loads(authority.read_text(encoding="utf-8"))
if not isinstance(data, dict):
    raise BoundaryError("AUTHORITY_ROOT_NOT_OBJECT")

if data.get("authority_contract") != "controlled-multi-round-native-backup-canary-v1":
    raise BoundaryError(
        f"AUTHORITY_CONTRACT_DIFFERS:{data.get('authority_contract')}"
    )

runtime = data.get("runtime_constraints")
if not isinstance(runtime, dict):
    raise BoundaryError("RUNTIME_CONSTRAINTS_MISSING_OR_INVALID")

required_nested_true = {
    "same_tree_state_preservation": True,
    "exactly_once_native_backup_commit": True,
    "checkpoint_frozen_continuation": True,
    "post_backup_continuation_to_next_round": True,
    "terminal_event_identity_binding": True,
}
for key, expected in required_nested_true.items():
    if runtime.get(key) is not expected:
        raise BoundaryError(
            f"RUNTIME_CONSTRAINT_DIFFERS:{key}:{runtime.get(key)!r}:{expected!r}"
        )

for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(
            f"RUNTIME_CONSTRAINT_REQUIRED_FALSE_DIFFERS:{key}:{runtime.get(key)!r}"
        )

# The two top-level fields below were injected later by R8C11_R3 and were not
# part of the original R8C10 content-addressed payload.
injected_fields = {
    "exactly_once_native_backup_required": data.get(
        "exactly_once_native_backup_required"
    ),
    "checkpoint_frozen": data.get("checkpoint_frozen"),
}

if injected_fields["exactly_once_native_backup_required"] is not True:
    raise BoundaryError(
        "INJECTED_EXACTLY_ONCE_FIELD_NOT_TRUE"
    )
if injected_fields["checkpoint_frozen"] is not True:
    raise BoundaryError(
        "INJECTED_CHECKPOINT_FROZEN_FIELD_NOT_TRUE"
    )

restored = dict(data)
restored.pop("exactly_once_native_backup_required", None)
restored.pop("checkpoint_frozen", None)

restored_bytes = canonical_original_bytes(restored)
restored_sha = sha256_bytes(restored_bytes)

# Fail closed: only restore if removing exactly the two injected aliases
# reconstructs the original content-addressed identity exactly.
if restored_sha != expected_stem:
    raise BoundaryError(
        f"RECONSTRUCTED_ORIGINAL_SHA_DIFFERS:{restored_sha}:{expected_stem}"
    )

# Current file is expected to be the known mutated form. If not, do not
# overwrite an unknown state.
if observed_before not in (known_mutated_sha, expected_stem):
    raise BoundaryError(
        f"UNEXPECTED_CURRENT_AUTHORITY_SHA:{observed_before}"
    )

backup_path = None
modified = False

if observed_before == expected_stem:
    # Already restored; verify semantic roundtrip only.
    modified = False
else:
    backup_path = (
        tmp_root
        / f"{authority.name}.pre_restore_{observed_before}.backup"
    )
    shutil.copy2(authority, backup_path)
    if sha256_file(backup_path) != observed_before:
        raise BoundaryError("PRE_RESTORE_BACKUP_SHA_DIFFERS")

    temp_path = authority.with_name(
        f".{authority.name}.restore_tmp_{os.getpid()}"
    )
    temp_path.write_bytes(restored_bytes)
    if sha256_file(temp_path) != expected_stem:
        temp_path.unlink(missing_ok=True)
        raise BoundaryError("TEMP_RESTORED_AUTHORITY_SHA_DIFFERS")

    os.replace(temp_path, authority)
    modified = True

observed_after = sha256_file(authority)
if observed_after != expected_stem:
    raise BoundaryError(
        f"POST_RESTORE_AUTHORITY_SHA_DIFFERS:{observed_after}:{expected_stem}"
    )

roundtrip = json.loads(authority.read_text(encoding="utf-8"))
if roundtrip != restored:
    raise BoundaryError("POST_RESTORE_JSON_ROUNDTRIP_DIFFERS")

# Resolver contract: use the actual R8C10 schema, not injected aliases.
resolver_values = {
    "same_tree_state_preservation":
        roundtrip["runtime_constraints"]["same_tree_state_preservation"],
    "exactly_once_native_backup_required":
        roundtrip["runtime_constraints"]["exactly_once_native_backup_commit"],
    "checkpoint_frozen":
        roundtrip["runtime_constraints"]["checkpoint_frozen_continuation"],
    "terminal_event_identity_binding":
        roundtrip["runtime_constraints"]["terminal_event_identity_binding"],
    "post_backup_continuation_to_next_round":
        roundtrip["runtime_constraints"]["post_backup_continuation_to_next_round"],
}

if not all(v is True for v in resolver_values.values()):
    raise BoundaryError(
        "RESOLVER_CONTRACT_INVALID:"
        + json.dumps(resolver_values, sort_keys=True)
    )

classification = (
    "CONTENT_ADDRESSED_CANARY_AUTHORITY_RESTORED_TO_ORIGINAL_R8C10_BYTES_"
    "AND_RUNTIME_CONSTRAINT_RESOLVER_CONTRACT_CONFIRMED"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R2",
    "status": "PASS",
    "classification": classification,
    "authority_path": str(authority),
    "authority_filename_stem": expected_stem,
    "authority_sha256_before": observed_before,
    "authority_sha256_after": observed_after,
    "known_mutated_sha256": known_mutated_sha,
    "authority_modified": modified,
    "pre_restore_backup": str(backup_path) if backup_path else None,
    "pre_restore_backup_sha256": observed_before if backup_path else None,
    "resolver_values": resolver_values,
    "content_address_invariant_restored": True,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": "120F30E_R9F_C3_R8C13_R3_AUDIT_REAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_ENTRYPOINT",
}
report_path.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

details = [
    f"CLASSIFICATION={classification}",
    f"AUTHORITY={authority}",
    f"AUTHORITY_FILENAME_STEM={expected_stem}",
    f"AUTHORITY_SHA256_BEFORE={observed_before}",
    f"AUTHORITY_SHA256_AFTER={observed_after}",
    f"AUTHORITY_MODIFIED={'true' if modified else 'false'}",
    f"PRE_RESTORE_BACKUP={backup_path if backup_path else 'NONE'}",
    "CONTENT_ADDRESS_INVARIANT_RESTORED=true",
    "RESOLVER_SCHEMA_SOURCE=runtime_constraints",
    "SAME_TREE_STATE_PRESERVATION=true",
    "EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=true",
    "CHECKPOINT_FROZEN=true",
    "TERMINAL_EVENT_IDENTITY_BINDING=true",
    "POST_BACKUP_CONTINUATION_TO_NEXT_ROUND=true",
    "SOURCE_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "GPU_USED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
    "NEXT=120F30E_R9F_C3_R8C13_R3_AUDIT_REAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_ENTRYPOINT",
]
details_path.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R2 FAILURE ====="
  tail -120 "$LOG"
  fail "$rc" "CONTENT_ADDRESSED_CANARY_AUTHORITY_RESTORE_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY|AUTHORITY_FILENAME_STEM|AUTHORITY_SHA256_BEFORE|AUTHORITY_SHA256_AFTER|AUTHORITY_MODIFIED|PRE_RESTORE_BACKUP|CONTENT_ADDRESS_INVARIANT_RESTORED|RESOLVER_SCHEMA_SOURCE|SAME_TREE_STATE_PRESERVATION|EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED|CHECKPOINT_FROZEN|TERMINAL_EVENT_IDENTITY_BINDING|POST_BACKUP_CONTINUATION_TO_NEXT_ROUND|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
