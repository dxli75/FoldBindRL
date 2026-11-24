#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R37"
TMP_ROOT="/tmp/a_x"

R36R6_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R36_R6_symbolic_executor_binding.json"
R36R6_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R36_R6_audit_symbolic_esmfold_executor_contract_and_freeze_v2_binding.sh"
R36R6_SCRIPT_SHA="e12c526a19a8bdc46cbc5c376a86d015f0ec909870843104d4ed10959822e098"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

OLD_BINDING_SHA="4528f26e304b488afd92ef15101ce05079fcddf1f472bad277d2543456ae1ed7"
OLD_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${OLD_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_TEST_REL="tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE="$PROJECT/$BRIDGE_REL"
BRIDGE_TEST="$PROJECT/$BRIDGE_TEST_REL"

BRIDGE_PRE_SHA="d6d8ce351812d637a4fcd3f19e4065035f8bc116058862e4393b88d570a811e9"
BRIDGE_TEST_PRE_SHA="d86196f249e0adc3c1751200953e7aa87bcd930dbf3b1c4caa29d6c6c1a46528"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"
REAL_PROBE_ROOT="${TMP_ROOT}/${STAGE}_real_workplan_probe"

REPORT="${TMP_ROOT}/${STAGE}_bridge_extension_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_bridge_extension_install.txt"
LOG="${TMP_ROOT}/${STAGE}_bridge_extension_install.log"
REAL_PROBE_REPORT="${TMP_ROOT}/${STAGE}_real_workplan_probe.json"

rm -rf "$STAGE_ROOT" "$REAL_PROBE_ROOT"
mkdir -p "$STAGE_ROOT" "$REAL_PROBE_ROOT" "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "BACKUP_MANIFEST=${BACKUP_MANIFEST}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "REAL_PROBE_REPORT=${REAL_PROBE_REPORT}"
  echo "LOG=${LOG}"
  exit "$rc"
}

for p in \
  "$R36R6_REPORT" "$R36R6_SCRIPT" \
  "$CORRECTED_BINDING" "$OLD_BINDING" "$ESMFOLD_AUTHORITY" "$REAL_WORKPLAN" \
  "$BRIDGE" "$BRIDGE_TEST" "$ADAPTER" "$CLIENT" "$WORKER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R36R6_SCRIPT" | grep -q "^${R36R6_SCRIPT_SHA}  " \
  || fail 120 "R36_R6_SCRIPT_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$OLD_BINDING" | grep -q "^${OLD_BINDING_SHA}  " \
  || fail 120 "OLD_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_PRE_SHA}  " \
  || fail 120 "BRIDGE_PRE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_PRE_SHA}  " \
  || fail 120 "BRIDGE_TEST_PRE_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# Phase A. Exact preflight and byte-identical backup before any source write.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R36R6_REPORT" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$BRIDGE" "$BRIDGE_PRE_SHA" \
  "$BRIDGE_TEST" "$BRIDGE_TEST_PRE_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

(
    _,
    project_s, r36r6_s,
    corrected_s, corrected_sha,
    old_s, old_sha,
    esmfold_authority_s, esmfold_authority_sha,
    workplan_s, workplan_sha,
    bridge_s, bridge_sha,
    bridge_test_s, bridge_test_sha,
    adapter_s, adapter_sha,
    client_s, client_sha,
    worker_s, worker_sha,
    backup_root_s, manifest_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36R6 = Path(r36r6_s).resolve()
CORRECTED = Path(corrected_s).resolve()
OLD = Path(old_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
BACKUP_ROOT = Path(backup_root_s).resolve()
MANIFEST = Path(manifest_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

r36r6 = json.loads(R36R6.read_text(encoding="utf-8"))
corrected = json.loads(CORRECTED.read_text(encoding="utf-8"))
old = json.loads(OLD.read_text(encoding="utf-8"))
workplan = json.loads(WORKPLAN.read_text(encoding="utf-8"))

if r36r6.get("status") != "PASS":
    raise SystemExit("R36_R6_NOT_PASS")
for key in (
    "source_fasta_ready",
    "candidate_to_fasta_ready",
    "symbolic_executor_ready",
    "legacy_command_ready",
    "external_output_root_ready",
    "bridge_artifact_schema_ready",
    "downstream_pdb_surface_ready",
    "source_truth_ready",
    "bridge_extension_required",
):
    if r36r6.get(key) is not True:
        raise SystemExit(f"R36_R6_REQUIRED_PROOF_FALSE:{key}")
if r36r6.get("blockers") != []:
    raise SystemExit("R36_R6_BLOCKERS_PRESENT")
if r36r6.get("corrected_binding_authority_sha256") != corrected_sha:
    raise SystemExit("R36_R6_CORRECTED_AUTHORITY_SHA_DIFFERS")
if r36r6.get("records_key") != "candidates":
    raise SystemExit("R36_R6_RECORDS_KEY_DIFFERS")
if r36r6.get("identity_key") != "terminal_key":
    raise SystemExit("R36_R6_IDENTITY_KEY_DIFFERS")
if r36r6.get("sequence_key") != "sequence":
    raise SystemExit("R36_R6_SEQUENCE_KEY_DIFFERS")
if r36r6.get("destination_mode") != "EXTERNAL_OUTPUT_ROOT":
    raise SystemExit("R36_R6_DESTINATION_MODE_DIFFERS")
if r36r6.get("source_modified") is not False:
    raise SystemExit("R36_R6_SOURCE_MODIFIED")
if r36r6.get("production_execution_allowed") is not False:
    raise SystemExit("R36_R6_PRODUCTION_EXECUTION_ALLOWED")

for path, expected, label in (
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (OLD, old_sha, "OLD_BINDING"),
    (ESMFOLD_AUTHORITY, esmfold_authority_sha, "ESMFOLD_AUTHORITY"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_SHA_DIFFERS")

if corrected.get("contract") != "terminal-esmfold-resident-binding-authority-v2":
    raise SystemExit("CORRECTED_BINDING_CONTRACT_DIFFERS")
if corrected.get("supersedes_binding_authority_sha256") != old_sha:
    raise SystemExit("CORRECTED_BINDING_SUPERSESSION_DIFFERS")
if corrected.get("superseded_v1_not_for_production_use") is not True:
    raise SystemExit("CORRECTED_BINDING_DOES_NOT_INVALIDATE_V1")
if corrected.get("destination_mode") != "EXTERNAL_OUTPUT_ROOT":
    raise SystemExit("CORRECTED_BINDING_DESTINATION_DIFFERS")
if corrected.get("bridge_external_output_root_extension_required") is not True:
    raise SystemExit("CORRECTED_BINDING_EXTENSION_NOT_REQUIRED")
if corrected.get("execution_allowed_yet") is not False:
    raise SystemExit("CORRECTED_BINDING_EXECUTION_ALREADY_ALLOWED")

binding = corrected.get("binding")
if not isinstance(binding, dict):
    raise SystemExit("CORRECTED_BINDING_PAYLOAD_MISSING")
expected_binding = {
    "records_key": "candidates",
    "identity_key": "terminal_key",
    "sequence_key": "sequence",
    "pdb_path_key": None,
    "pdb_root_key": None,
    "external_output_root_required": True,
    "external_output_root_argument_name": "external_output_root",
    "pdb_suffix": ".pdb",
    "pdb_filename_identity_source": "terminal_key",
}
for key, expected in expected_binding.items():
    if binding.get(key) != expected:
        raise SystemExit(
            f"CORRECTED_BINDING_FIELD_DIFFERS:{key}:{binding.get(key)!r}:{expected!r}"
        )

records = workplan.get("candidates")
if not isinstance(records, list) or len(records) != 41:
    raise SystemExit("REAL_WORKPLAN_RECORD_COUNT_DIFFERS")
for index, record in enumerate(records):
    if not isinstance(record, dict):
        raise SystemExit(f"REAL_WORKPLAN_RECORD_NOT_OBJECT:{index}")
    if not isinstance(record.get("terminal_key"), str) or not record["terminal_key"]:
        raise SystemExit(f"REAL_WORKPLAN_TERMINAL_KEY_INVALID:{index}")
    if not isinstance(record.get("sequence"), str) or not record["sequence"]:
        raise SystemExit(f"REAL_WORKPLAN_SEQUENCE_INVALID:{index}")

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)

backup_records = []
for path in (BRIDGE, BRIDGE_TEST):
    rel = path.relative_to(PROJECT)
    backup = BACKUP_ROOT / rel
    backup.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, backup)
    observed = sha(path)
    if sha(backup) != observed:
        raise SystemExit(f"BACKUP_SHA_DIFFERS:{rel}")
    backup_records.append({
        "path": str(rel),
        "sha256": observed,
        "backup_path": str(backup),
    })

readonly = []
for path in (
    CORRECTED,
    OLD,
    ESMFOLD_AUTHORITY,
    WORKPLAN,
    ADAPTER,
    CLIENT,
    WORKER,
):
    readonly.append({
        "path": str(path),
        "sha256": sha(path),
    })

manifest = {
    "stage": "120F30E_R9F_C3_R8C13_R37",
    "modified_targets": backup_records,
    "readonly_dependencies": readonly,
}
MANIFEST.write_text(
    json.dumps(manifest, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

print("R37_PREFLIGHT_READY=true")
print(f"BACKUP_MANIFEST={MANIFEST}")
PY

[ "$rc" -eq 0 ] || fail "$rc" "R37_PREFLIGHT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# Phase B. Stage the extended bridge and tests. Project source is untouched.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/src/foldbindrl/runtime" \
  "$STAGE_ROOT/tests/unit/runtime"

cat >"$STAGE_ROOT/$BRIDGE_REL" <<'PY'
"""Authority-bound terminal ESMFold resident artifact bridge.

The bridge is intentionally split into two layers:

* schema normalization: explicit workplan binding converts historical terminal
  records into ``record_id / sequence / pdb_path``;
* resident inference: a run-scoped adapter receives one terminal microbatch and
  returns PDB text, which is fully validated before atomic persistence.

The exact production workplan contract is not guessed.  It is loaded from the
content-addressed ``terminal-esmfold-resident-binding-authority-v2`` artifact.
For the current terminal workplan, PDB destination is an explicit external
output root, matching the historical ``esm-fold --pdb <output-root>`` contract.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

PROTOCOL = "ESMFOLD_RESIDENT_JSONL_V1"
AUTHORITY_CONTRACT = "esmfold-resident-worker-authority-v3"
BINDING_AUTHORITY_CONTRACT = "terminal-esmfold-resident-binding-authority-v2"
_AA_RE = re.compile(r"^[ACDEFGHIKLMNPQRSTVWY]+$")


class TerminalESMFoldResidentBridgeError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalESMFoldWorkplanBinding:
    """Explicit mapping from a historical workplan to normalized records.

    Exactly one destination mode must be selected:

    * ``pdb_path_key``: every record already contains its complete PDB path;
    * ``pdb_root_key``: the workplan contains a PDB root and filenames are
      ``<identity><pdb_suffix>``;
    * ``external_output_root_required``: the workplan contains no destination;
      the caller supplies ``external_output_root`` explicitly.

    No historical field names have defaults.  This prevents implicit schema
    guessing.
    """

    records_key: str
    identity_key: str
    sequence_key: str
    pdb_path_key: str | None = None
    pdb_root_key: str | None = None
    external_output_root_required: bool = False
    pdb_suffix: str = ".pdb"

    def __post_init__(self) -> None:
        for name in (
            self.records_key,
            self.identity_key,
            self.sequence_key,
        ):
            if not isinstance(name, str) or not name:
                raise ValueError("workplan binding keys must be non-empty")

        direct = self.pdb_path_key is not None
        rooted = self.pdb_root_key is not None
        external = self.external_output_root_required is True

        if sum((direct, rooted, external)) != 1:
            raise ValueError(
                "choose exactly one destination mode: pdb_path_key, "
                "pdb_root_key, or external_output_root_required"
            )
        if direct and not self.pdb_path_key:
            raise ValueError("pdb_path_key must be non-empty")
        if rooted and not self.pdb_root_key:
            raise ValueError("pdb_root_key must be non-empty")
        if not self.pdb_suffix.startswith("."):
            raise ValueError("pdb_suffix must begin with '.'")


@dataclass(frozen=True)
class TerminalESMFoldResidentRecord:
    record_id: str
    sequence: str
    pdb_path: Path


@dataclass(frozen=True)
class TerminalESMFoldResidentArtifact:
    record_id: str
    sequence_sha256: str
    microbatch_composition_sha256: str
    pdb_path: Path
    pdb_sha256: str
    pdb_size_bytes: int


def _sha256_text(value: str) -> str:
    return hashlib.sha256(value.encode("utf-8")).hexdigest()


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def _validate_sha256(value: str, *, field: str) -> str:
    if not isinstance(value, str) or len(value) != 64:
        raise TerminalESMFoldResidentBridgeError(
            f"{field} must be a SHA256 hex string"
        )
    try:
        int(value, 16)
    except ValueError as exc:
        raise TerminalESMFoldResidentBridgeError(
            f"{field} must be a SHA256 hex string"
        ) from exc
    return value


def _microbatch_composition_sha256(
    records: Sequence[TerminalESMFoldResidentRecord],
) -> str:
    """Order-independent compute provenance for ESMFold batch composition.

    R33_R4 proved that batch composition can cause a small deterministic
    coordinate shift, while reversing record order did not.  Provenance
    therefore records the multiset of sequence SHA256 values, including
    multiplicity, independent of record IDs and ordering.
    """

    sequence_shas = sorted(
        _sha256_text(record.sequence)
        for record in records
    )
    payload = json.dumps(
        sequence_shas,
        sort_keys=True,
        separators=(",", ":"),
    )
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def load_terminal_esmfold_resident_binding_authority(
    path: Path,
    *,
    expected_sha256: str,
) -> TerminalESMFoldWorkplanBinding:
    """Load and validate the content-addressed v2 terminal binding authority."""

    expected_sha256 = _validate_sha256(
        expected_sha256,
        field="expected_sha256",
    )
    path = Path(path)

    if not path.is_file():
        raise TerminalESMFoldResidentBridgeError(
            f"binding authority does not exist: {path}"
        )
    if _sha256_file(path) != expected_sha256:
        raise TerminalESMFoldResidentBridgeError(
            "binding authority SHA256 mismatch"
        )

    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise TerminalESMFoldResidentBridgeError(
            "binding authority JSON is invalid"
        ) from exc

    if not isinstance(document, Mapping):
        raise TerminalESMFoldResidentBridgeError(
            "binding authority root must be a mapping"
        )
    if document.get("contract") != BINDING_AUTHORITY_CONTRACT:
        raise TerminalESMFoldResidentBridgeError(
            "binding authority contract mismatch"
        )
    if document.get("superseded_v1_not_for_production_use") is not True:
        raise TerminalESMFoldResidentBridgeError(
            "binding authority does not invalidate superseded v1"
        )
    if document.get("execution_allowed_yet") is not False:
        raise TerminalESMFoldResidentBridgeError(
            "pre-entrypoint binding authority must remain non-executing"
        )

    raw = document.get("binding")
    if not isinstance(raw, Mapping):
        raise TerminalESMFoldResidentBridgeError(
            "binding authority payload is missing"
        )

    records_key = raw.get("records_key")
    identity_key = raw.get("identity_key")
    sequence_key = raw.get("sequence_key")
    pdb_path_key = raw.get("pdb_path_key")
    pdb_root_key = raw.get("pdb_root_key")
    external_required = raw.get("external_output_root_required")
    external_arg_name = raw.get("external_output_root_argument_name")
    pdb_suffix = raw.get("pdb_suffix")
    filename_identity_source = raw.get("pdb_filename_identity_source")

    if document.get("destination_mode") != "EXTERNAL_OUTPUT_ROOT":
        raise TerminalESMFoldResidentBridgeError(
            "current v2 authority must use EXTERNAL_OUTPUT_ROOT"
        )
    if external_required is not True:
        raise TerminalESMFoldResidentBridgeError(
            "v2 authority must require external_output_root"
        )
    if external_arg_name != "external_output_root":
        raise TerminalESMFoldResidentBridgeError(
            "external output root argument contract mismatch"
        )
    if pdb_path_key is not None or pdb_root_key is not None:
        raise TerminalESMFoldResidentBridgeError(
            "external-output-root authority cannot also bind a PDB field"
        )
    if filename_identity_source != identity_key:
        raise TerminalESMFoldResidentBridgeError(
            "PDB filename identity source must equal identity_key"
        )
    if document.get(
        "bridge_external_output_root_extension_required"
    ) is not True:
        raise TerminalESMFoldResidentBridgeError(
            "v2 authority does not require the R37 bridge extension"
        )

    return TerminalESMFoldWorkplanBinding(
        records_key=records_key,
        identity_key=identity_key,
        sequence_key=sequence_key,
        external_output_root_required=True,
        pdb_suffix=pdb_suffix,
    )


def _derived_filename_identity(record_id: str) -> str:
    """Validate an identity before deriving ``<identity>.pdb`` from it."""

    if record_id in {".", ".."}:
        raise TerminalESMFoldResidentBridgeError(
            f"record identity cannot be used as a filename: {record_id!r}"
        )
    if "/" in record_id or "\\" in record_id:
        raise TerminalESMFoldResidentBridgeError(
            f"record identity contains a path separator: {record_id!r}"
        )
    if Path(record_id).name != record_id:
        raise TerminalESMFoldResidentBridgeError(
            f"record identity is not a plain filename component: {record_id!r}"
        )
    return record_id


def normalize_workplan_records(
    workplan: Mapping[str, Any],
    *,
    binding: TerminalESMFoldWorkplanBinding,
    project_root: Path | None = None,
    external_output_root: Path | None = None,
) -> list[TerminalESMFoldResidentRecord]:
    """Normalize an explicitly bound historical workplan schema."""

    if not isinstance(workplan, Mapping):
        raise TerminalESMFoldResidentBridgeError(
            "workplan must be a mapping"
        )

    raw_records = workplan.get(binding.records_key)
    if not isinstance(raw_records, list) or not raw_records:
        raise TerminalESMFoldResidentBridgeError(
            f"workplan[{binding.records_key!r}] must be a non-empty list"
        )

    root: Path | None = None

    if binding.pdb_root_key is not None:
        if external_output_root is not None:
            raise TerminalESMFoldResidentBridgeError(
                "external_output_root is forbidden for pdb_root_key mode"
            )
        raw_root = workplan.get(binding.pdb_root_key)
        if not isinstance(raw_root, str) or not raw_root:
            raise TerminalESMFoldResidentBridgeError(
                f"workplan[{binding.pdb_root_key!r}] must be a non-empty path"
            )
        root = Path(raw_root)
        if not root.is_absolute() and project_root is not None:
            root = (project_root / root).resolve()

    elif binding.pdb_path_key is not None:
        if external_output_root is not None:
            raise TerminalESMFoldResidentBridgeError(
                "external_output_root is forbidden for pdb_path_key mode"
            )

    elif binding.external_output_root_required:
        if external_output_root is None:
            raise TerminalESMFoldResidentBridgeError(
                "external_output_root is required by this workplan binding"
            )
        root = Path(external_output_root)
        if not root.is_absolute() and project_root is not None:
            root = (project_root / root).resolve()

    else:
        raise TerminalESMFoldResidentBridgeError(
            "workplan binding has no destination mode"
        )

    normalized: list[TerminalESMFoldResidentRecord] = []
    seen_ids = set()
    seen_paths = set()

    for index, raw in enumerate(raw_records):
        if not isinstance(raw, Mapping):
            raise TerminalESMFoldResidentBridgeError(
                f"record[{index}] must be a mapping"
            )

        record_id = raw.get(binding.identity_key)
        sequence = raw.get(binding.sequence_key)

        if not isinstance(record_id, str) or not record_id:
            raise TerminalESMFoldResidentBridgeError(
                f"record[{index}] identity invalid"
            )
        if record_id in seen_ids:
            raise TerminalESMFoldResidentBridgeError(
                f"duplicate record identity: {record_id}"
            )
        seen_ids.add(record_id)

        if not isinstance(sequence, str) or not sequence:
            raise TerminalESMFoldResidentBridgeError(
                f"record[{index}] sequence invalid"
            )
        sequence = sequence.strip().upper()
        if not _AA_RE.fullmatch(sequence):
            raise TerminalESMFoldResidentBridgeError(
                f"record[{index}] contains non-standard amino acids"
            )

        if binding.pdb_path_key is not None:
            raw_path = raw.get(binding.pdb_path_key)
            if not isinstance(raw_path, str) or not raw_path:
                raise TerminalESMFoldResidentBridgeError(
                    f"record[{index}] PDB path invalid"
                )
            pdb_path = Path(raw_path)
            if not pdb_path.is_absolute() and project_root is not None:
                pdb_path = (project_root / pdb_path).resolve()
        else:
            assert root is not None
            safe_id = _derived_filename_identity(record_id)
            pdb_path = root / f"{safe_id}{binding.pdb_suffix}"

        canonical_path = str(pdb_path.resolve())
        if canonical_path in seen_paths:
            raise TerminalESMFoldResidentBridgeError(
                f"duplicate PDB destination: {pdb_path}"
            )
        seen_paths.add(canonical_path)

        normalized.append(
            TerminalESMFoldResidentRecord(
                record_id=record_id,
                sequence=sequence,
                pdb_path=pdb_path,
            )
        )

    return normalized


def _validate_predict_response(
    response: Any,
    records: Sequence[TerminalESMFoldResidentRecord],
) -> dict[str, str]:
    if not isinstance(response, Mapping):
        raise TerminalESMFoldResidentBridgeError(
            "ESMFold adapter response must be a mapping"
        )
    if response.get("protocol") != PROTOCOL:
        raise TerminalESMFoldResidentBridgeError(
            "ESMFold adapter protocol mismatch"
        )
    if response.get("op") != "predict_result":
        raise TerminalESMFoldResidentBridgeError(
            f"unexpected ESMFold adapter op: {response.get('op')!r}"
        )
    if response.get("status") != "PASS":
        raise TerminalESMFoldResidentBridgeError(
            "terminal bridge requires a complete PASS microbatch; "
            f"status={response.get('status')!r}, errors={response.get('errors')!r}"
        )

    raw_results = response.get("results")
    if not isinstance(raw_results, list):
        raise TerminalESMFoldResidentBridgeError(
            "ESMFold response results must be a list"
        )

    expected_ids = [record.record_id for record in records]
    expected_set = set(expected_ids)
    result_map: dict[str, str] = {}

    for index, result in enumerate(raw_results):
        if not isinstance(result, Mapping):
            raise TerminalESMFoldResidentBridgeError(
                f"result[{index}] must be a mapping"
            )
        record_id = result.get("record_id")
        pdb_text = result.get("pdb_text")

        if not isinstance(record_id, str) or record_id not in expected_set:
            raise TerminalESMFoldResidentBridgeError(
                f"unexpected result record_id: {record_id!r}"
            )
        if record_id in result_map:
            raise TerminalESMFoldResidentBridgeError(
                f"duplicate result record_id: {record_id}"
            )
        if not isinstance(pdb_text, str) or not pdb_text.strip():
            raise TerminalESMFoldResidentBridgeError(
                f"empty PDB text for {record_id}"
            )
        result_map[record_id] = pdb_text

    if set(result_map) != expected_set:
        missing = sorted(expected_set - set(result_map))
        extra = sorted(set(result_map) - expected_set)
        raise TerminalESMFoldResidentBridgeError(
            f"result identity set differs; missing={missing}, extra={extra}"
        )

    return {
        record_id: result_map[record_id]
        for record_id in expected_ids
    }


def _atomic_persist_all(
    records: Sequence[TerminalESMFoldResidentRecord],
    pdb_by_id: Mapping[str, str],
) -> list[TerminalESMFoldResidentArtifact]:
    """Write all PDBs transactionally after the full batch is validated."""

    staged: list[tuple[TerminalESMFoldResidentRecord, Path, str]] = []
    installed: list[Path] = []

    try:
        for record in records:
            pdb_text = pdb_by_id[record.record_id]
            destination = record.pdb_path
            destination.parent.mkdir(parents=True, exist_ok=True)

            tmp = destination.with_name(
                f".{destination.name}.resident_tmp.{os.getpid()}"
            )
            if tmp.exists():
                tmp.unlink()

            tmp.write_text(pdb_text, encoding="utf-8")
            expected_sha = _sha256_text(pdb_text)
            if _sha256_file(tmp) != expected_sha:
                raise TerminalESMFoldResidentBridgeError(
                    f"staged PDB SHA mismatch: {destination}"
                )
            staged.append((record, tmp, expected_sha))

        for record, tmp, expected_sha in staged:
            os.replace(tmp, record.pdb_path)
            installed.append(record.pdb_path)
            if _sha256_file(record.pdb_path) != expected_sha:
                raise TerminalESMFoldResidentBridgeError(
                    f"installed PDB SHA mismatch: {record.pdb_path}"
                )

        composition_sha = _microbatch_composition_sha256(records)
        return [
            TerminalESMFoldResidentArtifact(
                record_id=record.record_id,
                sequence_sha256=_sha256_text(record.sequence),
                microbatch_composition_sha256=composition_sha,
                pdb_path=record.pdb_path,
                pdb_sha256=expected_sha,
                pdb_size_bytes=record.pdb_path.stat().st_size,
            )
            for record, _, expected_sha in staged
        ]

    except Exception:
        for _, tmp, _ in staged:
            tmp.unlink(missing_ok=True)

        # Fail closed. Only files installed by this invocation are removed.
        for path in installed:
            path.unlink(missing_ok=True)
        raise


class TerminalESMFoldResidentBridge:
    """Terminal microbatch bridge over an already run-scoped ESMFold adapter."""

    def __init__(
        self,
        *,
        adapter: Any,
        authority_sha256: str,
    ) -> None:
        _validate_sha256(
            authority_sha256,
            field="authority_sha256",
        )
        self._adapter = adapter
        self._authority_sha256 = authority_sha256

    @property
    def authority_sha256(self) -> str:
        return self._authority_sha256

    def health_or_ready(self) -> bool:
        return bool(self._adapter.health_or_ready())

    def evaluate_records(
        self,
        records: Sequence[TerminalESMFoldResidentRecord],
    ) -> list[TerminalESMFoldResidentArtifact]:
        records = list(records)
        if not records:
            raise TerminalESMFoldResidentBridgeError(
                "terminal ESMFold microbatch must be non-empty"
            )

        request = [
            {
                "record_id": record.record_id,
                "sequence": record.sequence,
            }
            for record in records
        ]

        response = self._adapter.predict_many_or_request(request)
        pdb_by_id = _validate_predict_response(response, records)
        return _atomic_persist_all(records, pdb_by_id)

    def evaluate_workplan(
        self,
        workplan: Mapping[str, Any],
        *,
        binding: TerminalESMFoldWorkplanBinding,
        project_root: Path | None = None,
        external_output_root: Path | None = None,
    ) -> list[TerminalESMFoldResidentArtifact]:
        records = normalize_workplan_records(
            workplan,
            binding=binding,
            project_root=project_root,
            external_output_root=external_output_root,
        )
        return self.evaluate_records(records)
PY

cat >"$STAGE_ROOT/$BRIDGE_TEST_REL" <<'PY'
from __future__ import annotations

import hashlib
import json
from pathlib import Path

import pytest

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    BINDING_AUTHORITY_CONTRACT,
    PROTOCOL,
    TerminalESMFoldResidentBridge,
    TerminalESMFoldResidentBridgeError,
    TerminalESMFoldResidentRecord,
    TerminalESMFoldWorkplanBinding,
    load_terminal_esmfold_resident_binding_authority,
    normalize_workplan_records,
)


AUTHORITY_SHA = "a" * 64


class _FakeAdapter:
    def __init__(self):
        self.calls = []
        self.healthy = True
        self.response_override = None

    def health_or_ready(self):
        return self.healthy

    def predict_many_or_request(self, request):
        self.calls.append(request)
        if self.response_override is not None:
            return self.response_override

        return {
            "protocol": PROTOCOL,
            "op": "predict_result",
            "request_id": "test",
            "status": "PASS",
            "results": [
                {
                    "record_id": record["record_id"],
                    "pdb_text": f"PDB::{record['record_id']}::{record['sequence']}",
                }
                for record in request
            ],
            "errors": [],
        }


def _sha_text(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def _write_authority(path: Path, binding: dict) -> str:
    payload = {
        "contract": BINDING_AUTHORITY_CONTRACT,
        "superseded_v1_not_for_production_use": True,
        "execution_allowed_yet": False,
        "destination_mode": "EXTERNAL_OUTPUT_ROOT",
        "bridge_external_output_root_extension_required": True,
        "binding": binding,
    }
    raw = (
        json.dumps(
            payload,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    )
    path.write_text(raw, encoding="utf-8")
    return hashlib.sha256(path.read_bytes()).hexdigest()


def test_normalize_rooted_workplan_is_explicit(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="requests",
        identity_key="candidate_id",
        sequence_key="sequence",
        pdb_root_key="pdb_root",
    )
    workplan = {
        "pdb_root": str(tmp_path / "pdbs"),
        "requests": [
            {"candidate_id": "c1", "sequence": "ACDE"},
            {"candidate_id": "c2", "sequence": "FGHI"},
        ],
    }

    records = normalize_workplan_records(
        workplan,
        binding=binding,
    )
    assert [r.record_id for r in records] == ["c1", "c2"]
    assert records[0].pdb_path == tmp_path / "pdbs/c1.pdb"
    assert records[1].pdb_path == tmp_path / "pdbs/c2.pdb"


def test_normalize_direct_path_workplan(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="items",
        identity_key="id",
        sequence_key="seq",
        pdb_path_key="structure_path",
    )
    workplan = {
        "items": [
            {
                "id": "c1",
                "seq": "ACDE",
                "structure_path": str(tmp_path / "one.pdb"),
            }
        ]
    }

    records = normalize_workplan_records(
        workplan,
        binding=binding,
    )
    assert records[0].record_id == "c1"
    assert records[0].sequence == "ACDE"
    assert records[0].pdb_path == tmp_path / "one.pdb"


def test_external_output_root_workplan(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="candidates",
        identity_key="terminal_key",
        sequence_key="sequence",
        external_output_root_required=True,
    )
    workplan = {
        "candidates": [
            {"terminal_key": "t1", "sequence": "ACDE"},
            {"terminal_key": "t2", "sequence": "FGHI"},
        ]
    }

    records = normalize_workplan_records(
        workplan,
        binding=binding,
        external_output_root=tmp_path / "pdbs",
    )

    assert [r.record_id for r in records] == ["t1", "t2"]
    assert records[0].pdb_path == tmp_path / "pdbs/t1.pdb"
    assert records[1].pdb_path == tmp_path / "pdbs/t2.pdb"


def test_external_output_root_is_required(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="candidates",
        identity_key="terminal_key",
        sequence_key="sequence",
        external_output_root_required=True,
    )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        normalize_workplan_records(
            {
                "candidates": [
                    {"terminal_key": "t1", "sequence": "ACDE"},
                ]
            },
            binding=binding,
        )


def test_external_output_root_forbidden_in_direct_mode(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="items",
        identity_key="id",
        sequence_key="seq",
        pdb_path_key="pdb_path",
    )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        normalize_workplan_records(
            {
                "items": [
                    {
                        "id": "x",
                        "seq": "ACDE",
                        "pdb_path": str(tmp_path / "x.pdb"),
                    }
                ]
            },
            binding=binding,
            external_output_root=tmp_path / "other",
        )


def test_binding_requires_exactly_one_destination_mode():
    with pytest.raises(ValueError):
        TerminalESMFoldWorkplanBinding(
            records_key="candidates",
            identity_key="terminal_key",
            sequence_key="sequence",
        )

    with pytest.raises(ValueError):
        TerminalESMFoldWorkplanBinding(
            records_key="candidates",
            identity_key="terminal_key",
            sequence_key="sequence",
            pdb_root_key="pdb_root",
            external_output_root_required=True,
        )


def test_authority_loader_binds_external_output_root(tmp_path):
    authority = tmp_path / "authority.json"
    digest = _write_authority(
        authority,
        {
            "records_key": "candidates",
            "identity_key": "terminal_key",
            "sequence_key": "sequence",
            "pdb_path_key": None,
            "pdb_root_key": None,
            "external_output_root_required": True,
            "external_output_root_argument_name": "external_output_root",
            "pdb_suffix": ".pdb",
            "pdb_filename_identity_source": "terminal_key",
        },
    )

    binding = load_terminal_esmfold_resident_binding_authority(
        authority,
        expected_sha256=digest,
    )

    assert binding.records_key == "candidates"
    assert binding.identity_key == "terminal_key"
    assert binding.sequence_key == "sequence"
    assert binding.external_output_root_required is True
    assert binding.pdb_path_key is None
    assert binding.pdb_root_key is None


def test_authority_loader_rejects_sha_mismatch(tmp_path):
    authority = tmp_path / "authority.json"
    _write_authority(
        authority,
        {
            "records_key": "candidates",
            "identity_key": "terminal_key",
            "sequence_key": "sequence",
            "pdb_path_key": None,
            "pdb_root_key": None,
            "external_output_root_required": True,
            "external_output_root_argument_name": "external_output_root",
            "pdb_suffix": ".pdb",
            "pdb_filename_identity_source": "terminal_key",
        },
    )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        load_terminal_esmfold_resident_binding_authority(
            authority,
            expected_sha256="0" * 64,
        )


def test_bridge_microbatch_persists_only_after_complete_pass(tmp_path):
    adapter = _FakeAdapter()
    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=AUTHORITY_SHA,
    )

    records = [
        TerminalESMFoldResidentRecord(
            record_id="a",
            sequence="ACDE",
            pdb_path=tmp_path / "a.pdb",
        ),
        TerminalESMFoldResidentRecord(
            record_id="b",
            sequence="FGHI",
            pdb_path=tmp_path / "b.pdb",
        ),
    ]

    artifacts = bridge.evaluate_records(records)

    assert len(adapter.calls) == 1
    assert adapter.calls[0] == [
        {"record_id": "a", "sequence": "ACDE"},
        {"record_id": "b", "sequence": "FGHI"},
    ]
    assert [artifact.record_id for artifact in artifacts] == ["a", "b"]
    assert (tmp_path / "a.pdb").read_text() == "PDB::a::ACDE"
    assert (tmp_path / "b.pdb").read_text() == "PDB::b::FGHI"
    assert artifacts[0].pdb_sha256 == _sha_text("PDB::a::ACDE")
    assert (
        artifacts[0].microbatch_composition_sha256
        == artifacts[1].microbatch_composition_sha256
    )


def test_evaluate_workplan_external_root_end_to_end(tmp_path):
    adapter = _FakeAdapter()
    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=AUTHORITY_SHA,
    )
    binding = TerminalESMFoldWorkplanBinding(
        records_key="candidates",
        identity_key="terminal_key",
        sequence_key="sequence",
        external_output_root_required=True,
    )
    workplan = {
        "candidates": [
            {"terminal_key": "terminal_A", "sequence": "ACDE"},
            {"terminal_key": "terminal_B", "sequence": "FGHI"},
        ]
    }

    artifacts = bridge.evaluate_workplan(
        workplan,
        binding=binding,
        external_output_root=tmp_path / "structures",
    )

    assert len(adapter.calls) == 1
    assert [a.record_id for a in artifacts] == ["terminal_A", "terminal_B"]
    assert (tmp_path / "structures/terminal_A.pdb").is_file()
    assert (tmp_path / "structures/terminal_B.pdb").is_file()


def test_microbatch_composition_fingerprint_is_order_independent(tmp_path):
    import foldbindrl.runtime.terminal_esmfold_resident_bridge as mod

    a = [
        TerminalESMFoldResidentRecord("x", "ACDE", tmp_path / "x.pdb"),
        TerminalESMFoldResidentRecord("y", "FGHI", tmp_path / "y.pdb"),
    ]
    b = [a[1], a[0]]
    c = [
        TerminalESMFoldResidentRecord("x", "ACDE", tmp_path / "x2.pdb"),
        TerminalESMFoldResidentRecord("z", "KLMN", tmp_path / "z.pdb"),
    ]

    assert mod._microbatch_composition_sha256(a) == mod._microbatch_composition_sha256(b)
    assert mod._microbatch_composition_sha256(a) != mod._microbatch_composition_sha256(c)


def test_partial_worker_result_writes_nothing(tmp_path):
    adapter = _FakeAdapter()
    adapter.response_override = {
        "protocol": PROTOCOL,
        "op": "predict_result",
        "request_id": "x",
        "status": "PARTIAL",
        "results": [
            {"record_id": "a", "pdb_text": "PDB::a"},
        ],
        "errors": [
            {"record_id": "b", "error_type": "X", "message": "fail"},
        ],
    }

    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=AUTHORITY_SHA,
    )
    records = [
        TerminalESMFoldResidentRecord(
            record_id="a",
            sequence="ACDE",
            pdb_path=tmp_path / "a.pdb",
        ),
        TerminalESMFoldResidentRecord(
            record_id="b",
            sequence="FGHI",
            pdb_path=tmp_path / "b.pdb",
        ),
    ]

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        bridge.evaluate_records(records)

    assert not (tmp_path / "a.pdb").exists()
    assert not (tmp_path / "b.pdb").exists()


def test_unexpected_result_identity_writes_nothing(tmp_path):
    adapter = _FakeAdapter()
    adapter.response_override = {
        "protocol": PROTOCOL,
        "op": "predict_result",
        "request_id": "x",
        "status": "PASS",
        "results": [
            {"record_id": "unexpected", "pdb_text": "PDB"},
        ],
        "errors": [],
    }

    bridge = TerminalESMFoldResidentBridge(
        adapter=adapter,
        authority_sha256=AUTHORITY_SHA,
    )
    record = TerminalESMFoldResidentRecord(
        record_id="a",
        sequence="ACDE",
        pdb_path=tmp_path / "a.pdb",
    )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        bridge.evaluate_records([record])

    assert not record.pdb_path.exists()


def test_duplicate_identity_and_destination_fail_closed(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="requests",
        identity_key="candidate_id",
        sequence_key="sequence",
        pdb_path_key="pdb_path",
    )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        normalize_workplan_records(
            {
                "requests": [
                    {
                        "candidate_id": "x",
                        "sequence": "ACDE",
                        "pdb_path": str(tmp_path / "a.pdb"),
                    },
                    {
                        "candidate_id": "x",
                        "sequence": "FGHI",
                        "pdb_path": str(tmp_path / "b.pdb"),
                    },
                ]
            },
            binding=binding,
        )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        normalize_workplan_records(
            {
                "requests": [
                    {
                        "candidate_id": "x",
                        "sequence": "ACDE",
                        "pdb_path": str(tmp_path / "same.pdb"),
                    },
                    {
                        "candidate_id": "y",
                        "sequence": "FGHI",
                        "pdb_path": str(tmp_path / "same.pdb"),
                    },
                ]
            },
            binding=binding,
        )


def test_derived_destination_rejects_path_traversal_identity(tmp_path):
    binding = TerminalESMFoldWorkplanBinding(
        records_key="candidates",
        identity_key="terminal_key",
        sequence_key="sequence",
        external_output_root_required=True,
    )

    with pytest.raises(TerminalESMFoldResidentBridgeError):
        normalize_workplan_records(
            {
                "candidates": [
                    {"terminal_key": "../escape", "sequence": "ACDE"},
                ]
            },
            binding=binding,
            external_output_root=tmp_path,
        )


def test_source_has_no_process_or_learning_cycle_side_effects():
    import foldbindrl.runtime.terminal_esmfold_resident_bridge as mod

    text = Path(mod.__file__).read_text(encoding="utf-8")
    for forbidden in (
        "subprocess.",
        "pkill",
        "killall",
        "fuser -k",
        "run_production_learning_cycle",
        "optimizer.step",
        ".backward(",
        "promotion",
        "model_registry",
    ):
        assert forbidden not in text
PY

chmod 640 "$STAGE_ROOT/$BRIDGE_REL" "$STAGE_ROOT/$BRIDGE_TEST_REL"

# Compile staged source before installation.
for p in "$STAGE_ROOT/$BRIDGE_REL" "$STAGE_ROOT/$BRIDGE_TEST_REL"; do
  "$PYTHON" -m py_compile "$p" >>"$LOG" 2>&1 \
    || fail 121 "STAGED_PYTHON_COMPILE_FAILED:$p"
done

# ---------------------------------------------------------------------------
# Phase C. Atomic source install with byte-identical rollback.
# ---------------------------------------------------------------------------
rollback() {
  PROJECT="$PROJECT" "$PYTHON" - \
    "$PROJECT" "$BACKUP_MANIFEST" >>"$LOG" 2>&1 <<'PY'
import json
import shutil
import sys
from pathlib import Path

_, project_s, manifest_s = sys.argv
project = Path(project_s)
manifest = json.loads(Path(manifest_s).read_text(encoding="utf-8"))

for rec in manifest["modified_targets"]:
    target = project / rec["path"]
    backup = Path(rec["backup_path"])
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(backup, target)
PY
}

install_one() {
  local rel="$1"
  local src="$STAGE_ROOT/$rel"
  local dst="$PROJECT/$rel"
  mkdir -p "$(dirname "$dst")"
  local tmp="${dst}.r37tmp.$$"
  cp "$src" "$tmp" || return 1
  mv -f "$tmp" "$dst" || return 1
}

if ! install_one "$BRIDGE_REL"; then
  rollback
  fail 122 "BRIDGE_INSTALL_FAILED_ROLLED_BACK"
fi
if ! install_one "$BRIDGE_TEST_REL"; then
  rollback
  fail 122 "BRIDGE_TEST_INSTALL_FAILED_ROLLED_BACK"
fi

chmod 640 "$BRIDGE" "$BRIDGE_TEST"

# ---------------------------------------------------------------------------
# Phase D. Unit tests, CUDA hidden.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q "$BRIDGE_TEST" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R37_BRIDGE_UNIT_TESTS_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase E. Real 41-record workplan contract probe with fake adapter.
# No GPU, no ESMFold model, no terminal evaluation.
# ---------------------------------------------------------------------------
rc=0
rm -rf "$REAL_PROBE_ROOT"
mkdir -p "$REAL_PROBE_ROOT"

CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$REAL_PROBE_ROOT" "$REAL_PROBE_REPORT" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    PROTOCOL,
    TerminalESMFoldResidentBridge,
    load_terminal_esmfold_resident_binding_authority,
    normalize_workplan_records,
)

(
    _,
    project_s,
    corrected_s, corrected_sha,
    esmfold_authority_sha,
    workplan_s, workplan_sha,
    probe_root_s, probe_report_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
CORRECTED = Path(corrected_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PROBE_ROOT = Path(probe_root_s).resolve()
PROBE_REPORT = Path(probe_report_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

if sha(CORRECTED) != corrected_sha:
    raise SystemExit("REAL_PROBE_CORRECTED_AUTHORITY_SHA_DIFFERS")
if sha(WORKPLAN) != workplan_sha:
    raise SystemExit("REAL_PROBE_WORKPLAN_SHA_DIFFERS")

binding = load_terminal_esmfold_resident_binding_authority(
    CORRECTED,
    expected_sha256=corrected_sha,
)
workplan = json.loads(WORKPLAN.read_text(encoding="utf-8"))

records = normalize_workplan_records(
    workplan,
    binding=binding,
    project_root=PROJECT,
    external_output_root=PROBE_ROOT / "pdb",
)

if len(records) != 41:
    raise SystemExit(f"REAL_PROBE_RECORD_COUNT_DIFFERS:{len(records)}")

expected = workplan["candidates"]
expected_ids = [row["terminal_key"] for row in expected]
expected_sequences = [row["sequence"].strip().upper() for row in expected]

if [record.record_id for record in records] != expected_ids:
    raise SystemExit("REAL_PROBE_IDENTITY_ORDER_DIFFERS")
if [record.sequence for record in records] != expected_sequences:
    raise SystemExit("REAL_PROBE_SEQUENCE_ORDER_DIFFERS")

for record in records:
    expected_path = PROBE_ROOT / "pdb" / f"{record.record_id}.pdb"
    if record.pdb_path != expected_path:
        raise SystemExit(
            f"REAL_PROBE_DESTINATION_DIFFERS:{record.record_id}:{record.pdb_path}:{expected_path}"
        )

class FakeAdapter:
    def __init__(self):
        self.calls = []

    def health_or_ready(self):
        return True

    def predict_many_or_request(self, request):
        self.calls.append(request)
        return {
            "protocol": PROTOCOL,
            "op": "predict_result",
            "request_id": "r37-real-contract",
            "status": "PASS",
            "results": [
                {
                    "record_id": row["record_id"],
                    "pdb_text": (
                        "REMARK R37 REAL WORKPLAN CONTRACT PROBE\n"
                        f"REMARK ID {row['record_id']}\n"
                        f"REMARK SEQUENCE_SHA256 "
                        f"{hashlib.sha256(row['sequence'].encode()).hexdigest()}\n"
                        "END\n"
                    ),
                }
                for row in request
            ],
            "errors": [],
        }

adapter = FakeAdapter()
bridge = TerminalESMFoldResidentBridge(
    adapter=adapter,
    authority_sha256=esmfold_authority_sha,
)
artifacts = bridge.evaluate_workplan(
    workplan,
    binding=binding,
    project_root=PROJECT,
    external_output_root=PROBE_ROOT / "pdb",
)

if len(adapter.calls) != 1:
    raise SystemExit("REAL_PROBE_ADAPTER_CALL_COUNT_DIFFERS")
if len(adapter.calls[0]) != 41:
    raise SystemExit("REAL_PROBE_MICROBATCH_SIZE_DIFFERS")
if len(artifacts) != 41:
    raise SystemExit("REAL_PROBE_ARTIFACT_COUNT_DIFFERS")
if not all(artifact.pdb_path.is_file() for artifact in artifacts):
    raise SystemExit("REAL_PROBE_PDB_MISSING")

composition = {
    artifact.microbatch_composition_sha256
    for artifact in artifacts
}
if len(composition) != 1:
    raise SystemExit("REAL_PROBE_COMPOSITION_FINGERPRINT_DIFFERS_WITHIN_BATCH")

for artifact, expected_sequence in zip(artifacts, expected_sequences):
    expected_seq_sha = hashlib.sha256(
        expected_sequence.encode("utf-8")
    ).hexdigest()
    if artifact.sequence_sha256 != expected_seq_sha:
        raise SystemExit(
            f"REAL_PROBE_SEQUENCE_SHA_DIFFERS:{artifact.record_id}"
        )
    if sha(artifact.pdb_path) != artifact.pdb_sha256:
        raise SystemExit(
            f"REAL_PROBE_PDB_SHA_DIFFERS:{artifact.record_id}"
        )

report = {
    "status": "PASS",
    "corrected_binding_authority_sha256": corrected_sha,
    "real_workplan_sha256": workplan_sha,
    "record_count": len(records),
    "adapter_call_count": len(adapter.calls),
    "microbatch_size": len(adapter.calls[0]),
    "artifact_count": len(artifacts),
    "external_output_root": str(PROBE_ROOT / "pdb"),
    "pdb_filename_contract": "<terminal_key>.pdb",
    "microbatch_composition_sha256": next(iter(composition)),
    "all_pdb_sha_verified": True,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
}
PROBE_REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R37_REAL_WORKPLAN_CONTRACT_PROBE_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase F. Postinstall immutable-state verification and final report.
# ---------------------------------------------------------------------------
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R36R6_REPORT" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$OLD_BINDING" "$OLD_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$BRIDGE" "$BRIDGE_TEST" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$BACKUP_MANIFEST" "$REAL_PROBE_REPORT" \
  "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

(
    _,
    project_s, r36r6_s,
    corrected_s, corrected_sha,
    old_s, old_sha,
    esmfold_authority_s, esmfold_authority_sha,
    workplan_s, workplan_sha,
    bridge_s, bridge_test_s,
    adapter_s, adapter_sha,
    client_s, client_sha,
    worker_s, worker_sha,
    manifest_s, probe_report_s,
    report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R36R6 = Path(r36r6_s).resolve()
CORRECTED = Path(corrected_s).resolve()
OLD = Path(old_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
MANIFEST = Path(manifest_s).resolve()
PROBE_REPORT = Path(probe_report_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

r36r6 = json.loads(R36R6.read_text(encoding="utf-8"))
probe = json.loads(PROBE_REPORT.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))

for path, expected, label in (
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (OLD, old_sha, "OLD_BINDING"),
    (ESMFOLD_AUTHORITY, esmfold_authority_sha, "ESMFOLD_AUTHORITY"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_CHANGED")

if probe.get("status") != "PASS":
    raise SystemExit("REAL_PROBE_NOT_PASS")
if probe.get("record_count") != 41:
    raise SystemExit("REAL_PROBE_RECORD_COUNT_DIFFERS")
if probe.get("microbatch_size") != 41:
    raise SystemExit("REAL_PROBE_MICROBATCH_SIZE_DIFFERS")
if probe.get("artifact_count") != 41:
    raise SystemExit("REAL_PROBE_ARTIFACT_COUNT_DIFFERS")
if probe.get("all_pdb_sha_verified") is not True:
    raise SystemExit("REAL_PROBE_PDB_SHA_NOT_VERIFIED")
if probe.get("gpu_used") is not False:
    raise SystemExit("REAL_PROBE_GPU_USED")

bridge_text = BRIDGE.read_text(encoding="utf-8")
test_text = BRIDGE_TEST.read_text(encoding="utf-8")

required_bridge_tokens = (
    "BINDING_AUTHORITY_CONTRACT",
    "load_terminal_esmfold_resident_binding_authority",
    "external_output_root_required",
    "external_output_root",
    "_derived_filename_identity",
    "microbatch_composition_sha256",
)
for token in required_bridge_tokens:
    if token not in bridge_text:
        raise SystemExit(f"BRIDGE_REQUIRED_TOKEN_MISSING:{token}")

for forbidden in (
    "subprocess.",
    "pkill",
    "killall",
    "fuser -k",
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
):
    if forbidden in bridge_text:
        raise SystemExit(f"BRIDGE_FORBIDDEN_TOKEN:{forbidden}")

required_test_tokens = (
    "test_external_output_root_workplan",
    "test_authority_loader_binds_external_output_root",
    "test_evaluate_workplan_external_root_end_to_end",
    "test_derived_destination_rejects_path_traversal_identity",
)
for token in required_test_tokens:
    if token not in test_text:
        raise SystemExit(f"BRIDGE_TEST_REQUIRED_TOKEN_MISSING:{token}")

bridge_post_sha = sha(BRIDGE)
bridge_test_post_sha = sha(BRIDGE_TEST)
manifest_sha = sha(MANIFEST)
probe_sha = sha(PROBE_REPORT)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R37",
    "status": "PASS",
    "classification": (
        "CORRECTED_V2_AUTHORITY_BOUND_EXTERNAL_OUTPUT_ROOT_BRIDGE_EXTENSION_"
        "IMPLEMENTED_UNIT_VALIDATED_AND_REAL_41_RECORD_TERMINAL_WORKPLAN_"
        "CONTRACT_PROVEN_WITHOUT_GPU_READY_FOR_MINIMAL_TERMINAL_ONLY_"
        "ENTRYPOINT_BINDING_AUDIT"
    ),
    "corrected_binding_authority_sha256": corrected_sha,
    "old_v1_binding_authority_sha256": old_sha,
    "old_v1_binding_authority_mutated": False,
    "old_v1_binding_authority_valid_for_production_use": False,
    "esmfold_resident_worker_authority_sha256": esmfold_authority_sha,
    "real_workplan_sha256": workplan_sha,
    "real_workplan_record_count": 41,
    "bridge": str(BRIDGE.relative_to(PROJECT)),
    "bridge_pre_sha256": manifest["modified_targets"][0]["sha256"],
    "bridge_post_sha256": bridge_post_sha,
    "bridge_test": str(BRIDGE_TEST.relative_to(PROJECT)),
    "bridge_test_pre_sha256": manifest["modified_targets"][1]["sha256"],
    "bridge_test_post_sha256": bridge_test_post_sha,
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": manifest_sha,
    "real_probe_report": str(PROBE_REPORT),
    "real_probe_report_sha256": probe_sha,
    "external_output_root_supported": True,
    "binding_authority_loader_ready": True,
    "implicit_schema_guessing_forbidden": True,
    "path_traversal_identity_forbidden": True,
    "atomic_pdb_persistence_ready": True,
    "partial_microbatch_write_forbidden": True,
    "microbatch_composition_provenance_ready": True,
    "real_workplan_contract_pass": True,
    "real_workplan_microbatch_size": 41,
    "legacy_cli_source_modified": False,
    "adapter_source_modified": False,
    "resident_client_source_modified": False,
    "resident_worker_source_modified": False,
    "terminal_entrypoint_created": False,
    "source_modified": True,
    "cache_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "production_execution_allowed": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R38_AUDIT_MINIMAL_TERMINAL_ONLY_ENTRYPOINT_"
        "BINDING_TO_CORRECTED_V2_RESIDENT_ESMFOLD_BRIDGE_DSSP_BOLTZ_"
        "PHYSICS_AND_FROZEN_TERMINAL_VALUE"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"OLD_V1_BINDING_AUTHORITY_SHA256={old_sha}",
        "OLD_V1_BINDING_AUTHORITY_MUTATED=false",
        "OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE=false",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_authority_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        "REAL_WORKPLAN_RECORD_COUNT=41",
        f"BRIDGE={result['bridge']}",
        f"BRIDGE_PRE_SHA256={result['bridge_pre_sha256']}",
        f"BRIDGE_POST_SHA256={bridge_post_sha}",
        f"BRIDGE_TEST={result['bridge_test']}",
        f"BRIDGE_TEST_PRE_SHA256={result['bridge_test_pre_sha256']}",
        f"BRIDGE_TEST_POST_SHA256={bridge_test_post_sha}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={manifest_sha}",
        f"REAL_PROBE_REPORT={PROBE_REPORT}",
        f"REAL_PROBE_REPORT_SHA256={probe_sha}",
        "EXTERNAL_OUTPUT_ROOT_SUPPORTED=true",
        "BINDING_AUTHORITY_LOADER_READY=true",
        "IMPLICIT_SCHEMA_GUESSING_FORBIDDEN=true",
        "PATH_TRAVERSAL_IDENTITY_FORBIDDEN=true",
        "ATOMIC_PDB_PERSISTENCE_READY=true",
        "PARTIAL_MICROBATCH_WRITE_FORBIDDEN=true",
        "MICROBATCH_COMPOSITION_PROVENANCE_READY=true",
        "REAL_WORKPLAN_CONTRACT_PASS=true",
        "REAL_WORKPLAN_MICROBATCH_SIZE=41",
        "LEGACY_CLI_SOURCE_MODIFIED=false",
        "ADAPTER_SOURCE_MODIFIED=false",
        "RESIDENT_CLIENT_SOURCE_MODIFIED=false",
        "RESIDENT_WORKER_SOURCE_MODIFIED=false",
        "TERMINAL_ENTRYPOINT_CREATED=false",
        "SOURCE_MODIFIED=true",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false",
        "PROMOTION_THRESHOLDS_MODIFIED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={result['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R37_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|CORRECTED_BINDING_AUTHORITY_SHA256|OLD_V1_BINDING_AUTHORITY_SHA256|OLD_V1_BINDING_AUTHORITY_MUTATED|OLD_V1_BINDING_AUTHORITY_VALID_FOR_PRODUCTION_USE|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|REAL_WORKPLAN_SHA256|REAL_WORKPLAN_RECORD_COUNT|BRIDGE|BRIDGE_PRE_SHA256|BRIDGE_POST_SHA256|BRIDGE_TEST|BRIDGE_TEST_PRE_SHA256|BRIDGE_TEST_POST_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|REAL_PROBE_REPORT|REAL_PROBE_REPORT_SHA256|EXTERNAL_OUTPUT_ROOT_SUPPORTED|BINDING_AUTHORITY_LOADER_READY|IMPLICIT_SCHEMA_GUESSING_FORBIDDEN|PATH_TRAVERSAL_IDENTITY_FORBIDDEN|ATOMIC_PDB_PERSISTENCE_READY|PARTIAL_MICROBATCH_WRITE_FORBIDDEN|MICROBATCH_COMPOSITION_PROVENANCE_READY|REAL_WORKPLAN_CONTRACT_PASS|REAL_WORKPLAN_MICROBATCH_SIZE|LEGACY_CLI_SOURCE_MODIFIED|ADAPTER_SOURCE_MODIFIED|RESIDENT_CLIENT_SOURCE_MODIFIED|RESIDENT_WORKER_SOURCE_MODIFIED|TERMINAL_ENTRYPOINT_CREATED|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "REAL_PROBE_REPORT=${REAL_PROBE_REPORT}"
echo "LOG=${LOG}"
