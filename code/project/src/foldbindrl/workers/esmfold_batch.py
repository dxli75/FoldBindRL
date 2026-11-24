"""Request-addressed ESMFold monomer records; no terminal decision or MCTS side effect."""

from __future__ import annotations

import hashlib
import json
import os
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.structure_reward import monomer_cache_key


class ESMFoldBatchError(ValueError):
    pass


_CANONICAL_SEQUENCE = re.compile(r"^[ACDEFGHIKLMNPQRSTVWY]+$")


def validate_sequence(sequence: str) -> str:
    normalized = str(sequence).strip().upper()
    if not _CANONICAL_SEQUENCE.fullmatch(normalized):
        raise ESMFoldBatchError("ESMFold monomer sequence is empty or non-canonical")
    return normalized


def esmfold_config_fingerprint(*, model_version: str, num_recycles: int, chunk_size: int, max_tokens: int) -> str:
    if model_version != "esmfold_v1" or num_recycles < 1 or chunk_size < 1 or max_tokens < 1:
        raise ESMFoldBatchError("ESMFold configuration is invalid")
    return hashlib.sha256(canonical({
        "contract": "esmfold-cli-config-v1", "model_version": model_version,
        "num_recycles": num_recycles, "chunk_size": chunk_size,
        "max_tokens_per_batch": max_tokens,
    })).hexdigest()


def ca_plddt_from_pdb(path: str | Path) -> tuple[float, int]:
    source = Path(path)
    values = []
    seen = set()
    try:
        lines = source.read_text("utf-8").splitlines()
    except OSError as error:
        raise ESMFoldBatchError(f"cannot read ESMFold PDB: {error}") from error
    for line in lines:
        if not line.startswith("ATOM") or len(line) < 66 or line[12:16].strip() != "CA":
            continue
        identity = (line[21:22], line[22:26], line[26:27])
        if identity in seen:
            continue
        seen.add(identity)
        try:
            value = float(line[60:66])
        except ValueError as error:
            raise ESMFoldBatchError("ESMFold PDB contains an invalid CA B-factor") from error
        if not 0.0 <= value <= 100.0:
            raise ESMFoldBatchError("ESMFold CA pLDDT is outside [0, 100]")
        values.append(value)
    if not values:
        raise ESMFoldBatchError("ESMFold PDB contains no CA pLDDT values")
    return sum(values) / (100.0 * len(values)), len(values)


@dataclass(frozen=True, slots=True)
class StoredESMFoldRecord:
    request_cache_key: str
    record_path: Path
    pdb_path: Path
    record_sha256: str
    roundtrip_verified: bool


class ESMFoldRecordStore:
    provider_id = "fair-esm-esmfold-cli-batch-v1"
    model_version = "esmfold_v1"

    def __init__(self, project_root: str | Path) -> None:
        root = Path(project_root).resolve() / "cache"
        self.record_root = root / "monomer_predictions" / self.provider_id
        self.pdb_root = root / "monomer_structures" / self.provider_id

    def request_key(self, sequence: str, config_fingerprint: str) -> str:
        return monomer_cache_key(
            sequence=validate_sequence(sequence), provider_id=self.provider_id,
            model_version=self.model_version, config_fingerprint=config_fingerprint,
        )

    def load(self, request_cache_key: str) -> Mapping[str, Any] | None:
        if not re.fullmatch(r"[0-9a-f]{64}", request_cache_key):
            raise ESMFoldBatchError("invalid ESMFold request cache key")
        record_path = self.record_root / f"{request_cache_key}.json"
        if not record_path.is_file():
            return None
        document = json.loads(record_path.read_text("utf-8"))
        if document.get("contract") != "esmfold-monomer-evidence-v1" \
                or document.get("request_cache_key") != request_cache_key:
            raise ESMFoldBatchError("cached ESMFold record has invalid identity")
        pdb_path = self.pdb_root / f"{request_cache_key}.pdb"
        if not pdb_path.is_file() or sha256_file(pdb_path) != document.get("pdb_sha256"):
            raise ESMFoldBatchError("cached ESMFold PDB is absent or corrupted")
        return document

    def store(self, *, request_cache_key: str, source_pdb: str | Path, document: Mapping[str, Any]) -> StoredESMFoldRecord:
        source = Path(source_pdb).resolve()
        if not source.is_file() or document.get("request_cache_key") != request_cache_key \
                or document.get("contract") != "esmfold-monomer-evidence-v1":
            raise ESMFoldBatchError("ESMFold source/result identity is invalid")
        pdb_bytes = source.read_bytes()
        pdb_sha256 = hashlib.sha256(pdb_bytes).hexdigest()
        if document.get("pdb_sha256") != pdb_sha256:
            raise ESMFoldBatchError("ESMFold result records the wrong PDB SHA256")
        payload = canonical(document)
        record_sha256 = hashlib.sha256(payload).hexdigest()
        self.record_root.mkdir(parents=True, exist_ok=True)
        self.pdb_root.mkdir(parents=True, exist_ok=True)
        pdb_path = self.pdb_root / f"{request_cache_key}.pdb"
        record_path = self.record_root / f"{request_cache_key}.json"
        for output, content in ((pdb_path, pdb_bytes), (record_path, payload)):
            if output.exists() and output.read_bytes() != content:
                raise ESMFoldBatchError(f"ESMFold cache collision: {output}")
            if not output.exists():
                temporary = output.with_suffix(f".tmp.{os.getpid()}")
                temporary.write_bytes(content)
                os.replace(temporary, output)
        verified = sha256_file(pdb_path) == pdb_sha256 \
            and hashlib.sha256(record_path.read_bytes()).hexdigest() == record_sha256
        if not verified:
            raise ESMFoldBatchError("ESMFold evidence cache roundtrip failed")
        return StoredESMFoldRecord(request_cache_key, record_path, pdb_path, record_sha256, True)
