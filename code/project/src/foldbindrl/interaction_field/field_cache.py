"""Atomic content-addressed JSON cache for InteractionFieldArtifact."""

from __future__ import annotations

import json
import os
import re
import tempfile
from pathlib import Path

from .field_artifact import FieldArtifactError, InteractionFieldArtifact


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class FieldCache:
    """Construction is side-effect free; store() explicitly materializes the cache directory."""

    def __init__(self, cache_root: str | Path) -> None:
        root = Path(cache_root).expanduser()
        if not root.is_absolute():
            raise FieldArtifactError(f"field cache root must be absolute: {root}")
        self.root = root.resolve(strict=False)

    def entry_path(self, artifact_sha256: str) -> Path:
        if not _SHA256.fullmatch(artifact_sha256):
            raise FieldArtifactError("cache key must be a lowercase SHA256")
        return self.root / f"{artifact_sha256}.json"

    def store(
        self,
        artifact: InteractionFieldArtifact,
        *,
        overwrite: bool = False,
    ) -> Path:
        artifact.verify()
        output = self.entry_path(artifact.artifact_sha256)
        if output.exists() and not overwrite:
            existing = self.load(artifact.artifact_sha256)
            if existing == artifact:
                return output
            raise FieldArtifactError(f"cache key collision at {output}")
        output.parent.mkdir(parents=True, exist_ok=True)
        descriptor, temporary_name = tempfile.mkstemp(
            prefix=f".{output.name}.", suffix=".tmp", dir=output.parent
        )
        temporary = Path(temporary_name)
        try:
            with os.fdopen(descriptor, "w", encoding="utf-8") as stream:
                json.dump(artifact.to_dict(), stream, ensure_ascii=False, indent=2, sort_keys=True)
                stream.write("\n")
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temporary, output)
        except Exception:
            temporary.unlink(missing_ok=True)
            raise
        return output

    def load(self, artifact_sha256: str) -> InteractionFieldArtifact:
        source = self.entry_path(artifact_sha256)
        if not source.is_file():
            raise FieldArtifactError(f"field cache entry does not exist: {source}")
        try:
            with source.open("r", encoding="utf-8") as stream:
                document = json.load(stream)
        except (OSError, json.JSONDecodeError) as error:
            raise FieldArtifactError(f"cannot read field cache entry {source}: {error}") from error
        artifact = InteractionFieldArtifact.from_dict(document)
        if artifact.artifact_sha256 != artifact_sha256:
            raise FieldArtifactError("cache filename key does not match artifact SHA256")
        return artifact
