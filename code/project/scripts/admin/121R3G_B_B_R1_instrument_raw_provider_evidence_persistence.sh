#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
STAGE="121R3G_B_B_R1"
SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt"
RESULT="$TMP_ROOT/${STAGE}_raw_provider_evidence_persistence.json"
STDERR="$TMP_ROOT/${STAGE}.stderr"
LOG="$TMP_ROOT/${STAGE}_instrument_raw_provider_evidence_persistence.log"
SRC="$PROJECT/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
MODULE="$PROJECT/src/foldbindrl/mcts/raw_packing_evidence_persistence.py"
BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"

mkdir -p "$TMP_ROOT" "$BACKUP"
exec > >(tee "$LOG") 2>&1

fail() {
  local reason="$1"
  local rc="${2:-1511}"
  {
    printf 'STAGE_121R3G_B_B_R1_STATUS=FAIL\n'
    printf 'RC=%s\n' "$rc"
    printf 'REASON=%s\n' "$reason"
    printf 'HISTORICAL_PACKING_EVIDENCE_RECOVERED=false\n'
    printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
    printf 'TRAINING_RESUMED=false\n'
    printf 'BACKUP=%s\n' "$BACKUP"
    printf 'STDERR=%s\n' "$STDERR"
    printf 'LOG=%s\n' "$LOG"
  } | tee "$SUMMARY"
  exit 151
}

[[ -f "$SRC" ]] || fail "MISSING_PROVIDER_SOURCE"
cp -a "$SRC" "$BACKUP/"
[[ ! -e "$MODULE" ]] || cp -a "$MODULE" "$BACKUP/"

cat > "$MODULE" <<'PY'
"""Immediate, immutable persistence for authoritative runtime packing evidence."""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
from collections.abc import Mapping
from pathlib import Path
from typing import Any


class RawPackingEvidencePersistenceError(RuntimeError):
    """Raised when runtime packing evidence is incomplete or inconsistent."""


def _canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=True
    ).encode("utf-8")


def _sha256(value: Any) -> str:
    return hashlib.sha256(_canonical_bytes(value)).hexdigest()


def persist_runtime_packing_evidence(
    evidence: Mapping[str, Any],
    *,
    declared_packing_fingerprint: str,
    cache_root: str | os.PathLike[str] | None = None,
) -> Path:
    """Persist the raw provider evidence before its in-memory authority can be lost."""
    if not isinstance(evidence, Mapping):
        raise RawPackingEvidencePersistenceError("packing evidence is not a mapping")

    raw = dict(evidence)
    declared = str(declared_packing_fingerprint)
    embedded = str(raw.get("packing_fingerprint", ""))
    if not declared or embedded != declared:
        raise RawPackingEvidencePersistenceError(
            "declared and embedded packing fingerprints differ"
        )

    assignments = raw.get("assignments")
    nodes = raw.get("nodes")
    if not isinstance(assignments, (list, tuple)) or not assignments:
        raise RawPackingEvidencePersistenceError("packing assignments are absent")
    if not isinstance(nodes, (list, tuple)) or not nodes:
        raise RawPackingEvidencePersistenceError("rotamer nodes are absent")

    raw_sha = _sha256(raw)
    payload = {
        "contract": "generation4-runtime-raw-packing-evidence-v1",
        "packing_fingerprint": declared,
        "raw_evidence_sha256": raw_sha,
        "raw_evidence": raw,
    }
    artifact_sha = _sha256(payload)
    wrapper = dict(payload)
    wrapper["artifact_sha256"] = artifact_sha

    root = Path(
        cache_root
        or os.environ.get(
            "FOLDBINDRL_RAW_PACKING_EVIDENCE_ROOT",
            "cache/on_demand_raw_packing_evidence",
        )
    )
    if not root.is_absolute():
        project = Path(os.environ.get("PROJECT", Path.cwd()))
        root = project / root
    root.mkdir(parents=True, exist_ok=True)
    destination = root / f"{declared}.json"

    encoded = _canonical_bytes(wrapper) + b"\n"
    if destination.exists():
        existing = destination.read_bytes()
        if existing != encoded:
            raise RawPackingEvidencePersistenceError(
                "immutable packing evidence already exists with different content"
            )
        return destination

    fd, temporary = tempfile.mkstemp(prefix=f".{declared}.", dir=root)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(encoded)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temporary, destination)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return destination
PY

"$PYTHON" - "$SRC" <<'PY' 2>"$STDERR" || fail "PROVIDER_INSTRUMENTATION_FAILED"
import ast
import re
import sys
from pathlib import Path

path = Path(sys.argv[1])
source = path.read_text()
tree = ast.parse(source)

writes = []
for node in ast.walk(tree):
    if isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
        owner = node.func.value
        if (
            node.func.attr == "setdefault"
            and isinstance(owner, ast.Attribute)
            and owner.attr == "_terminal_packing_evidence"
            and len(node.args) >= 2
        ):
            writes.append((node.lineno, node.end_lineno, node.args[0], node.args[1]))
    elif isinstance(node, ast.Assign):
        for target in node.targets:
            if (
                isinstance(target, ast.Subscript)
                and isinstance(target.value, ast.Attribute)
                and target.value.attr == "_terminal_packing_evidence"
            ):
                writes.append((node.lineno, node.end_lineno, target.slice, node.value))

if len(writes) != 1:
    raise RuntimeError(f"expected exactly one terminal evidence write, found {len(writes)}")

if "persist_runtime_packing_evidence(" in source:
    raise RuntimeError("provider is already instrumented")

start, end, fingerprint_expr, evidence_expr = writes[0]
fingerprint_text = ast.get_source_segment(source, fingerprint_expr)
evidence_text = ast.get_source_segment(source, evidence_expr)
if not fingerprint_text or not evidence_text:
    raise RuntimeError("unable to resolve evidence write expressions")

lines = source.splitlines(keepends=True)
import_line = (
    "from .raw_packing_evidence_persistence import "
    "persist_runtime_packing_evidence\n"
)
insert_import_at = 0
for index, line in enumerate(lines):
    if line.startswith("from __future__ import"):
        insert_import_at = index + 1
lines.insert(insert_import_at, import_line)

adjustment = 1 if insert_import_at < end else 0
write_line_index = end - 1 + adjustment
indent = re.match(r"\s*", lines[write_line_index]).group(0)
call = (
    f"{indent}persist_runtime_packing_evidence({evidence_text}, "
    f"declared_packing_fingerprint=str({fingerprint_text}))\n"
)
lines.insert(write_line_index + 1, call)
patched = "".join(lines)
ast.parse(patched)
path.write_text(patched)
PY

"$PYTHON" -m py_compile "$MODULE" "$SRC" 2>>"$STDERR" || fail "COLD_COMPILE_FAILED"

PROJECT="$PROJECT" "$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>>"$STDERR" || fail "PERSISTENCE_SMOKE_TEST_FAILED"
import hashlib
import json
import sys
import tempfile
from pathlib import Path

project = Path(sys.argv[1])
result = Path(sys.argv[2])
sys.path.insert(0, str(project / "src"))
from foldbindrl.mcts.raw_packing_evidence_persistence import (
    RawPackingEvidencePersistenceError,
    persist_runtime_packing_evidence,
)

fingerprint = hashlib.sha256(b"stage121r3g-b-b-r1-smoke").hexdigest()
evidence = {
    "packing_fingerprint": fingerprint,
    "assignments": [{"position": 7, "amino_acid": "R", "rotamer_id": "smoke-r1"}],
    "nodes": [{"node_id": "smoke-r1", "chi": [60.0, -45.0]}],
    "expanded_rotamer": {"position": 7, "amino_acid": "R"},
    "coordinate_fingerprint": hashlib.sha256(b"coordinates").hexdigest(),
}
with tempfile.TemporaryDirectory() as temporary:
    first = persist_runtime_packing_evidence(
        evidence,
        declared_packing_fingerprint=fingerprint,
        cache_root=temporary,
    )
    second = persist_runtime_packing_evidence(
        evidence,
        declared_packing_fingerprint=fingerprint,
        cache_root=temporary,
    )
    doc = json.loads(first.read_text())
    if first != second or doc["packing_fingerprint"] != fingerprint:
        raise RuntimeError("immutable idempotent persistence smoke test failed")

    fail_closed = False
    try:
        persist_runtime_packing_evidence(
            {"packing_fingerprint": fingerprint},
            declared_packing_fingerprint=fingerprint,
            cache_root=temporary,
        )
    except RawPackingEvidencePersistenceError:
        fail_closed = True
    if not fail_closed:
        raise RuntimeError("incomplete evidence was accepted")

payload = {
    "status": "PASS",
    "contract": "stage121r3g-b-b-r1-provider-evidence-persistence-v1",
    "provider_source": str(project / "src/foldbindrl/mcts/on_demand_rotamer_packing.py"),
    "persistence_module": str(project / "src/foldbindrl/mcts/raw_packing_evidence_persistence.py"),
    "persistent_cache_root": str(project / "cache/on_demand_raw_packing_evidence"),
    "immediate_raw_evidence_persistence_instrumented": True,
    "assignments_and_nodes_required": True,
    "immutable_idempotent_write_verified": True,
    "incomplete_evidence_fails_closed": True,
    "historical_declared_fingerprint_count": 96,
    "historical_resolved_fingerprint_count": 0,
    "historical_packing_evidence_recovered": False,
    "production_puct_wired": False,
    "gpu_canary_executed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R2_RUN_REAL_PROVIDER_RAW_EVIDENCE_PERSISTENCE_CANARY",
}
result.write_text(json.dumps(payload, sort_keys=True) + "\n")
PY

{
  printf 'STAGE_121R3G_B_B_R1_STATUS=PASS\n'
  printf 'IMMEDIATE_RAW_PROVIDER_EVIDENCE_PERSISTENCE_INSTRUMENTED=true\n'
  printf 'ASSIGNMENTS_AND_NODES_REQUIRED=true\n'
  printf 'IMMUTABLE_IDEMPOTENT_WRITE_VERIFIED=true\n'
  printf 'INCOMPLETE_EVIDENCE_FAILS_CLOSED=true\n'
  printf 'HISTORICAL_DECLARED_FINGERPRINT_COUNT=96\n'
  printf 'HISTORICAL_RESOLVED_FINGERPRINT_COUNT=0\n'
  printf 'HISTORICAL_PACKING_EVIDENCE_RECOVERED=false\n'
  printf 'PRODUCTION_PUCT_WIRED=false\n'
  printf 'GPU_CANARY_EXECUTED=false\n'
  printf 'MODEL_AND_CHECKPOINT_CHANGED=false\n'
  printf 'TRAINING_RESUMED=false\n'
  printf 'PROVIDER_SOURCE=%s\n' "$SRC"
  printf 'PERSISTENCE_MODULE=%s\n' "$MODULE"
  printf 'PERSISTENT_CACHE_ROOT=%s\n' "$PROJECT/cache/on_demand_raw_packing_evidence"
  printf 'RESULT=%s\n' "$RESULT"
  printf 'NEXT_STAGE=121R3G_B_B_R2_RUN_REAL_PROVIDER_RAW_EVIDENCE_PERSISTENCE_CANARY\n'
  printf 'BACKUP=%s\n' "$BACKUP"
  printf 'LOG=%s\n' "$LOG"
} | tee "$SUMMARY"

cat "$RESULT"
