"""Content-addressed storage for deterministic seed sequence collections."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from .sequence_seed import SeedSequenceCollection, SeedSequenceError


@dataclass(frozen=True, slots=True)
class StoredSeedSequenceCollection:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class SeedSequenceStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "seed_sequences"

    def write(self, collection: SeedSequenceCollection) -> StoredSeedSequenceCollection:
        payload = json.dumps(
            collection.to_document(), sort_keys=True, separators=(",", ":"), allow_nan=False
        ).encode("utf-8")
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        temporary = self.root / f".{digest}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try:
                os.link(temporary, output)
            except FileExistsError:
                pass
        finally:
            temporary.unlink(missing_ok=True)
        observed = output.read_bytes()
        verified = observed == payload and hashlib.sha256(observed).hexdigest() == digest
        if not verified:
            raise SeedSequenceError("seed-sequence artifact roundtrip failed")
        return StoredSeedSequenceCollection(digest, output, True)
