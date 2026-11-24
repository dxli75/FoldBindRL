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
