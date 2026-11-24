#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R35_R1"
TMP_ROOT="/tmp/a_x"

R34_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R34_adapter_resident_terminal_binding.json"
R34_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R34_audit_run_scoped_adapter_resident_client_and_terminal_artifact_binding_contract.sh"
R34_SCRIPT_SHA="190f093f23af7cf2fca9d1f067ada8f4a337dd0efbf984f2404a4a120ecf4a2e"

AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${AUTHORITY_SHA}.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_TEST_REL="tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE="$PROJECT/$BRIDGE_REL"
BRIDGE_TEST="$PROJECT/$BRIDGE_TEST_REL"

BACKUP_ROOT="${TMP_ROOT}/${STAGE}_source_backup"
BACKUP_MANIFEST="$BACKUP_ROOT/manifest.json"
STAGE_ROOT="${TMP_ROOT}/${STAGE}_staging"

REPORT="${TMP_ROOT}/${STAGE}_resident_bridge_install.json"
DETAILS="${TMP_ROOT}/${STAGE}_resident_bridge_install.txt"
LOG="${TMP_ROOT}/${STAGE}_resident_bridge_install.log"

# Read-only dependencies whose exact bytes must stay unchanged.
DEPENDENCIES=(
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "src/foldbindrl/terminal/production_workplan.py"
  "scripts/run/run_terminal_workplan_esmfold.py"
  "scripts/data/build_mcts_portfolio_esmfold_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
)

rm -rf "$STAGE_ROOT"
mkdir -p "$STAGE_ROOT" "$TMP_ROOT"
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
  echo "LOG=${LOG}"
  exit "$rc"
}

for p in "$R34_REPORT" "$R34_SCRIPT" "$AUTHORITY" "$ADAPTER" "$CLIENT" "$WORKER"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
for rel in "${DEPENDENCIES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "DEPENDENCY_MISSING:$rel"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R34_SCRIPT" | grep -q "^${R34_SCRIPT_SHA}  " \
  || fail 120 "R34_SCRIPT_SHA_DIFFERS"
sha256sum "$AUTHORITY" | grep -q "^${AUTHORITY_SHA}  " \
  || fail 120 "AUTHORITY_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"

# ---------------------------------------------------------------------------
# Phase A. Exact audit + backup before any source write.
# ---------------------------------------------------------------------------
DEPS_JSON="$(
  printf '%s\n' "${DEPENDENCIES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R34_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$BACKUP_ROOT" "$BACKUP_MANIFEST" \
  "$BRIDGE_REL" "$BRIDGE_TEST_REL" \
  "$DEPS_JSON" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import shutil
import sys
from pathlib import Path

(
    _,
    project_s, r34_report_s,
    authority_s, authority_sha,
    adapter_s, adapter_sha,
    client_s, client_sha,
    worker_s, worker_sha,
    backup_root_s, manifest_s,
    bridge_rel, test_rel,
    deps_json,
) = sys.argv

PROJECT = Path(project_s).resolve()
R34 = Path(r34_report_s).resolve()
AUTHORITY = Path(authority_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
BACKUP_ROOT = Path(backup_root_s).resolve()
MANIFEST = Path(manifest_s).resolve()
DEPENDENCIES = json.loads(deps_json)

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

r34 = json.loads(R34.read_text(encoding="utf-8"))
authority = json.loads(AUTHORITY.read_text(encoding="utf-8"))

if r34.get("status") != "PASS":
    raise SystemExit("R34_NOT_PASS")
for key in (
    "r33_r4_validated",
    "microbatch_semantics_validated",
    "adapter_client_binding_ready",
    "artifact_surface_ready",
    "thin_resident_bridge_required",
    "bridge_implementation_ready",
    "contract_ready",
    "existing_legacy_esmfold_sources_preserved",
):
    if r34.get(key) is not True:
        raise SystemExit(f"R34_REQUIRED_PROOF_FALSE:{key}")
if r34.get("blockers") != []:
    raise SystemExit("R34_BLOCKERS_PRESENT")
if r34.get("core_source_modification_required") is not False:
    raise SystemExit("R34_CORE_SOURCE_MODIFICATION_UNEXPECTED")
if r34.get("production_execution_allowed") is not False:
    raise SystemExit("R34_PRODUCTION_EXECUTION_UNEXPECTEDLY_ALLOWED")

if sha(AUTHORITY) != authority_sha:
    raise SystemExit("AUTHORITY_SHA_DIFFERS")
if sha(ADAPTER) != adapter_sha:
    raise SystemExit("ADAPTER_SHA_DIFFERS")
if sha(CLIENT) != client_sha:
    raise SystemExit("CLIENT_SHA_DIFFERS")
if sha(WORKER) != worker_sha:
    raise SystemExit("WORKER_SHA_DIFFERS")

if authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise SystemExit("AUTHORITY_CONTRACT_DIFFERS")
if authority.get("protocol") != "ESMFOLD_RESIDENT_JSONL_V1":
    raise SystemExit("AUTHORITY_PROTOCOL_DIFFERS")

source_sha_map = r34.get("source_sha256")
if not isinstance(source_sha_map, dict) or not source_sha_map:
    raise SystemExit("R34_SOURCE_SHA_MAP_MISSING")

dependency_records = []
for rel in DEPENDENCIES:
    p = PROJECT / rel
    if not p.is_file():
        raise SystemExit(f"DEPENDENCY_MISSING:{rel}")
    observed = sha(p)
    expected = source_sha_map.get(rel)
    if expected and observed != expected:
        raise SystemExit(
            f"DEPENDENCY_SHA_DIFFERS:{rel}:{observed}:{expected}"
        )
    dependency_records.append({
        "path": rel,
        "sha256": observed,
    })

BACKUP_ROOT.mkdir(parents=True, exist_ok=True)

targets = []
for rel in (bridge_rel, test_rel):
    p = PROJECT / rel
    rec = {
        "path": rel,
        "existed": p.is_file(),
        "sha256": sha(p) if p.is_file() else None,
        "backup_path": None,
    }
    if p.is_file():
        backup = BACKUP_ROOT / rel
        backup.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(p, backup)
        if sha(backup) != rec["sha256"]:
            raise SystemExit(f"BACKUP_SHA_DIFFERS:{rel}")
        rec["backup_path"] = str(backup)
    targets.append(rec)

# Copy the focused read-only source surfaces too. They remain byte-identical,
# but this gives a complete pre-change forensic snapshot.
readonly_backups = []
for rec in dependency_records:
    src = PROJECT / rec["path"]
    backup = BACKUP_ROOT / "readonly_dependencies" / rec["path"]
    backup.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(src, backup)
    if sha(backup) != rec["sha256"]:
        raise SystemExit(f"READONLY_BACKUP_SHA_DIFFERS:{rec['path']}")
    readonly_backups.append({
        **rec,
        "backup_path": str(backup),
    })

manifest = {
    "stage": "120F30E_R9F_C3_R8C13_R35_R1",
    "targets": targets,
    "readonly_dependencies": readonly_backups,
    "immutable": [
        {"path": str(AUTHORITY), "sha256": authority_sha},
        {"path": str(ADAPTER), "sha256": adapter_sha},
        {"path": str(CLIENT), "sha256": client_sha},
        {"path": str(WORKER), "sha256": worker_sha},
    ],
}
MANIFEST.parent.mkdir(parents=True, exist_ok=True)
MANIFEST.write_text(
    json.dumps(manifest, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

print("R35_PREFLIGHT_READY=true")
print(f"BACKUP_MANIFEST={MANIFEST}")
PY

[ "$rc" -eq 0 ] || fail "$rc" "R35_PREFLIGHT_OR_BACKUP_FAILED"

# ---------------------------------------------------------------------------
# Phase B. Stage the new bridge + unit tests. No project source changed yet.
# ---------------------------------------------------------------------------
mkdir -p \
  "$STAGE_ROOT/src/foldbindrl/runtime" \
  "$STAGE_ROOT/tests/unit/runtime"

cat >"$STAGE_ROOT/$BRIDGE_REL" <<'PY'
"""Authority-bound terminal ESMFold resident artifact bridge.

This module is deliberately schema-explicit. It does not guess the historical
terminal-workplan field names. A later controlled terminal-only entrypoint must
supply an exact ``TerminalESMFoldWorkplanBinding`` proven from the existing
workplan/evaluation sources.

The bridge itself:
  1. normalizes workplan records into ``record_id / sequence / pdb_path``;
  2. sends one microbatch through a run-scoped ESMFold adapter;
  3. validates the complete response before writing anything;
  4. atomically persists PDB text;
  5. returns content-addressed artifact evidence.

It owns no process and creates no ESMFold model. Process ownership remains in
``ESMFoldResidentWorkerClient`` and run lifetime remains in
``RunScopedESMFoldAdapter``.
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
_AA_RE = re.compile(r"^[ACDEFGHIKLMNPQRSTVWY]+$")


class TerminalESMFoldResidentBridgeError(RuntimeError):
    pass


@dataclass(frozen=True)
class TerminalESMFoldWorkplanBinding:
    """Explicit mapping from a historical workplan schema to normalized records.

    Exactly one PDB destination mode must be chosen:
      * ``pdb_path_key``: each record already contains a full path; or
      * ``pdb_root_key``: the workplan contains a root directory and the bridge
        creates ``<root>/<record_id><pdb_suffix>``.

    No default field names are provided intentionally.
    """

    records_key: str
    identity_key: str
    sequence_key: str
    pdb_path_key: str | None = None
    pdb_root_key: str | None = None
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
        if direct == rooted:
            raise ValueError(
                "choose exactly one of pdb_path_key or pdb_root_key"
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


def _microbatch_composition_sha256(
    records: Sequence[TerminalESMFoldResidentRecord],
) -> str:
    """Order-independent compute provenance for ESMFold microbatch composition.

    R33_R4 proved that composition can shift coordinates slightly while record
    ordering did not. Therefore artifact provenance records the multiset of
    sequence SHA256 values, including multiplicity, independent of record IDs.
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


def normalize_workplan_records(
    workplan: Mapping[str, Any],
    *,
    binding: TerminalESMFoldWorkplanBinding,
    project_root: Path | None = None,
) -> list[TerminalESMFoldResidentRecord]:
    """Normalize an exact, explicitly-bound historical workplan schema."""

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
        raw_root = workplan.get(binding.pdb_root_key)
        if not isinstance(raw_root, str) or not raw_root:
            raise TerminalESMFoldResidentBridgeError(
                f"workplan[{binding.pdb_root_key!r}] must be a non-empty path"
            )
        root = Path(raw_root)
        if not root.is_absolute() and project_root is not None:
            root = (project_root / root).resolve()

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
            pdb_path = root / f"{record_id}{binding.pdb_suffix}"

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
        if not authority_sha256 or len(authority_sha256) != 64:
            raise ValueError("authority_sha256 must be a SHA256 hex string")
        int(authority_sha256, 16)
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
    ) -> list[TerminalESMFoldResidentArtifact]:
        records = normalize_workplan_records(
            workplan,
            binding=binding,
            project_root=project_root,
        )
        return self.evaluate_records(records)
PY

cat >"$STAGE_ROOT/$BRIDGE_TEST_REL" <<'PY'
from __future__ import annotations

import hashlib
from pathlib import Path

import pytest

from foldbindrl.runtime.terminal_esmfold_resident_bridge import (
    PROTOCOL,
    TerminalESMFoldResidentBridge,
    TerminalESMFoldResidentBridgeError,
    TerminalESMFoldResidentRecord,
    TerminalESMFoldWorkplanBinding,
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


def test_binding_rejects_implicit_schema_guessing():
    with pytest.raises(ValueError):
        TerminalESMFoldWorkplanBinding(
            records_key="",
            identity_key="candidate_id",
            sequence_key="sequence",
            pdb_root_key="pdb_root",
        )

    with pytest.raises(ValueError):
        TerminalESMFoldWorkplanBinding(
            records_key="requests",
            identity_key="candidate_id",
            sequence_key="sequence",
            pdb_path_key="p",
            pdb_root_key="root",
        )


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

# Syntax/compile gate before install.
for p in "$STAGE_ROOT/$BRIDGE_REL" "$STAGE_ROOT/$BRIDGE_TEST_REL"; do
  "$PYTHON" -m py_compile "$p" >>"$LOG" 2>&1 \
    || fail 121 "STAGED_PYTHON_COMPILE_FAILED:$p"
done

# ---------------------------------------------------------------------------
# Phase C. Atomic install + rollback.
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

for rec in manifest["targets"]:
    target = project / rec["path"]
    if rec["existed"]:
        backup = Path(rec["backup_path"])
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(backup, target)
    else:
        target.unlink(missing_ok=True)
PY
}

install_one() {
  local rel="$1"
  local src="$STAGE_ROOT/$rel"
  local dst="$PROJECT/$rel"
  mkdir -p "$(dirname "$dst")"
  local tmp="${dst}.r35tmp.$$"
  cp "$src" "$tmp" || return 1
  mv -f "$tmp" "$dst" || return 1
}

if ! install_one "$BRIDGE_REL"; then
  rollback
  fail 122 "BRIDGE_INSTALL_FAILED"
fi
if ! install_one "$BRIDGE_TEST_REL"; then
  rollback
  fail 122 "BRIDGE_TEST_INSTALL_FAILED"
fi

chmod 640 "$BRIDGE" "$BRIDGE_TEST"

# ---------------------------------------------------------------------------
# Phase D. Unit tests with CUDA hidden.
# ---------------------------------------------------------------------------
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" -m pytest -q "$BRIDGE_TEST" >>"$LOG" 2>&1 || rc=$?

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R35_BRIDGE_UNIT_TESTS_FAILED_ROLLED_BACK"
fi

# ---------------------------------------------------------------------------
# Phase E. Postinstall immutable verification and report.
# ---------------------------------------------------------------------------
DEPS_JSON="$(
  printf '%s\n' "${DEPENDENCIES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
rc=0
PROJECT="$PROJECT" \
"$PYTHON" - \
  "$PROJECT" "$R34_REPORT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" \
  "$WORKER" "$WORKER_SHA" \
  "$BACKUP_MANIFEST" \
  "$BRIDGE_REL" "$BRIDGE_TEST_REL" \
  "$DEPS_JSON" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import hashlib
import json
import sys
from pathlib import Path

(
    _,
    project_s, r34_s,
    authority_s, authority_sha,
    adapter_s, adapter_sha,
    client_s, client_sha,
    worker_s, worker_sha,
    manifest_s,
    bridge_rel, test_rel,
    deps_json, report_s, details_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R34 = Path(r34_s).resolve()
AUTHORITY = Path(authority_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
MANIFEST = Path(manifest_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
DEPENDENCIES = json.loads(deps_json)

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

r34 = json.loads(R34.read_text(encoding="utf-8"))
manifest = json.loads(MANIFEST.read_text(encoding="utf-8"))

for path, expected, label in (
    (AUTHORITY, authority_sha, "AUTHORITY"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
):
    if sha(path) != expected:
        raise SystemExit(f"{label}_CHANGED")

source_sha_map = r34["source_sha256"]
for rel in DEPENDENCIES:
    p = PROJECT / rel
    if not p.is_file():
        raise SystemExit(f"DEPENDENCY_MISSING:{rel}")
    expected = source_sha_map.get(rel)
    if expected and sha(p) != expected:
        raise SystemExit(f"DEPENDENCY_CHANGED:{rel}")

bridge = PROJECT / bridge_rel
test = PROJECT / test_rel
if not bridge.is_file() or not test.is_file():
    raise SystemExit("INSTALLED_BRIDGE_OR_TEST_MISSING")

bridge_text = bridge.read_text(encoding="utf-8")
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

if "predict_many_or_request" not in bridge_text:
    raise SystemExit("BRIDGE_ADAPTER_PREDICT_CALL_MISSING")
if "os.replace" not in bridge_text:
    raise SystemExit("BRIDGE_ATOMIC_PERSIST_MISSING")
if "TerminalESMFoldWorkplanBinding" not in bridge_text:
    raise SystemExit("BRIDGE_EXPLICIT_WORKPLAN_BINDING_MISSING")
if "microbatch_composition_sha256" not in bridge_text:
    raise SystemExit("BRIDGE_MICROBATCH_COMPOSITION_PROVENANCE_MISSING")

result = {
    "stage": "120F30E_R9F_C3_R8C13_R35",
    "status": "PASS",
    "r35_shell_failure_repaired": True,
    "r35_shell_failure_reason": (
        "DEPS_JSON was assigned as an environment prefix in the same simple "
        "command where set -u expanded $DEPS_JSON, causing an unbound-variable "
        "failure before Phase A executed."
    ),
    "classification": (
        "R35_DEPS_JSON_UNBOUND_SHELL_FAILURE_REPAIRED_"
        "AUTHORITY_BOUND_SCHEMA_EXPLICIT_TERMINAL_ESMFOLD_RESIDENT_BRIDGE_"
        "IMPLEMENTED_AND_UNIT_VALIDATED_LEGACY_CLI_AND_CORE_TERMINAL_SOURCES_"
        "BYTE_IDENTICAL_READY_FOR_EXACT_WORKPLAN_FIELD_BINDING_AUDIT"
    ),
    "authority_sha256": authority_sha,
    "adapter_sha256": adapter_sha,
    "client_sha256": client_sha,
    "worker_sha256": worker_sha,
    "bridge": bridge_rel,
    "bridge_sha256": sha(bridge),
    "bridge_test": test_rel,
    "bridge_test_sha256": sha(test),
    "backup_manifest": str(MANIFEST),
    "backup_manifest_sha256": sha(MANIFEST),
    "bridge_unit_tests_pass": True,
    "schema_explicit_binding_ready": True,
    "implicit_schema_guessing_forbidden": True,
    "atomic_pdb_persistence_ready": True,
    "microbatch_composition_provenance_ready": True,
    "partial_microbatch_write_forbidden": True,
    "adapter_predict_binding_ready": True,
    "authority_bound": True,
    "legacy_cli_sources_unchanged": True,
    "core_terminal_sources_unchanged": True,
    "exact_production_workplan_field_binding_deferred": True,
    "terminal_entrypoint_created": False,
    "terminal_entrypoint_creation_deferred": True,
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
    "production_execution_allowed": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R36_AUDIT_AND_FREEZE_EXACT_TERMINAL_"
        "WORKPLAN_RECORD_ID_SEQUENCE_PDB_ROOT_BINDING_AND_RESIDENT_ARTIFACT_"
        "COMPATIBILITY_BEFORE_TERMINAL_ONLY_ENTRYPOINT"
    ),
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={result['classification']}",
        "R35_SHELL_FAILURE_REPAIRED=true",
        f"AUTHORITY_SHA256={authority_sha}",
        f"ADAPTER_SHA256={adapter_sha}",
        f"CLIENT_SHA256={client_sha}",
        f"WORKER_SHA256={worker_sha}",
        f"BRIDGE={bridge_rel}",
        f"BRIDGE_SHA256={result['bridge_sha256']}",
        f"BRIDGE_TEST={test_rel}",
        f"BRIDGE_TEST_SHA256={result['bridge_test_sha256']}",
        f"BACKUP_MANIFEST={MANIFEST}",
        f"BACKUP_MANIFEST_SHA256={result['backup_manifest_sha256']}",
        "BRIDGE_UNIT_TESTS_PASS=true",
        "SCHEMA_EXPLICIT_BINDING_READY=true",
        "IMPLICIT_SCHEMA_GUESSING_FORBIDDEN=true",
        "ATOMIC_PDB_PERSISTENCE_READY=true",
        "MICROBATCH_COMPOSITION_PROVENANCE_READY=true",
        "PARTIAL_MICROBATCH_WRITE_FORBIDDEN=true",
        "ADAPTER_PREDICT_BINDING_READY=true",
        "AUTHORITY_BOUND=true",
        "LEGACY_CLI_SOURCES_UNCHANGED=true",
        "CORE_TERMINAL_SOURCES_UNCHANGED=true",
        "EXACT_PRODUCTION_WORKPLAN_FIELD_BINDING_DEFERRED=true",
        "TERMINAL_ENTRYPOINT_CREATED=false",
        "TERMINAL_ENTRYPOINT_CREATION_DEFERRED=true",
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
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={result['next']}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  rollback
  fail "$rc" "R35_POSTINSTALL_VALIDATION_FAILED_ROLLED_BACK"
fi

grep -E \
'^(CLASSIFICATION|R35_SHELL_FAILURE_REPAIRED|AUTHORITY_SHA256|ADAPTER_SHA256|CLIENT_SHA256|WORKER_SHA256|BRIDGE|BRIDGE_SHA256|BRIDGE_TEST|BRIDGE_TEST_SHA256|BACKUP_MANIFEST|BACKUP_MANIFEST_SHA256|BRIDGE_UNIT_TESTS_PASS|SCHEMA_EXPLICIT_BINDING_READY|IMPLICIT_SCHEMA_GUESSING_FORBIDDEN|ATOMIC_PDB_PERSISTENCE_READY|MICROBATCH_COMPOSITION_PROVENANCE_READY|PARTIAL_MICROBATCH_WRITE_FORBIDDEN|ADAPTER_PREDICT_BINDING_READY|AUTHORITY_BOUND|LEGACY_CLI_SOURCES_UNCHANGED|CORE_TERMINAL_SOURCES_UNCHANGED|EXACT_PRODUCTION_WORKPLAN_FIELD_BINDING_DEFERRED|TERMINAL_ENTRYPOINT_CREATED|TERMINAL_ENTRYPOINT_CREATION_DEFERRED|SOURCE_MODIFIED|CACHE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
