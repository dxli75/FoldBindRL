"""Content-addressed generalized scaffold-pose contexts with explicit eligibility state."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


class GeneralizedContextError(ValueError):
    pass


def canonical(document: Any) -> bytes:
    return json.dumps(
        document, sort_keys=True, separators=(",", ":"), allow_nan=False,
    ).encode("utf-8")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def load_content_addressed(source: str | Path, contract: str) -> tuple[Path, Mapping[str, Any]]:
    path = Path(source).resolve()
    if not path.is_file() or len(path.stem) != 64 or path.stem != sha256_file(path):
        raise GeneralizedContextError("artifact is absent or not named by its SHA256 content")
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise GeneralizedContextError(f"cannot read artifact: {error}") from error
    if document.get("contract") != contract:
        raise GeneralizedContextError(f"unsupported artifact contract: {document.get('contract')!r}")
    return path, document


def validate_eligibility(document: Mapping[str, Any]) -> None:
    eligibility = document.get("eligibility")
    if not isinstance(eligibility, Mapping):
        raise GeneralizedContextError("context eligibility is absent")
    readiness = eligibility.get("rotamer_provider_readiness")
    production_mcts = eligibility.get("production_mcts_eligible")
    production_rl = eligibility.get("production_rl_training_eligible")
    if readiness == "DEFERRED" and (production_mcts is not False or production_rl is not False):
        raise GeneralizedContextError("deferred rotamers cannot be production MCTS/RL eligible")
    if eligibility.get("dry_run_mcts_context_ready") is not True:
        raise GeneralizedContextError("context artifact must be ready for deterministic dry-run initialization")


@dataclass(frozen=True, slots=True)
class StoredGeneralizedContexts:
    artifact_sha256: str
    cache_path: Path
    collection_fingerprint: str
    roundtrip_verified: bool


class GeneralizedContextStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "generalized_scaffold_pose_contexts"

    def write(self, document: Mapping[str, Any]) -> StoredGeneralizedContexts:
        if document.get("contract") != "generalized-multi-scaffold-pose-context-collection-v1":
            raise GeneralizedContextError("unsupported generalized context contract")
        validate_eligibility(document)
        scaffolds = document.get("scaffolds")
        contexts = document.get("contexts")
        if not isinstance(scaffolds, list) or not isinstance(contexts, list) or not scaffolds or not contexts:
            raise GeneralizedContextError("generalized context inventory is empty")
        if len(scaffolds) != int(document.get("scaffold_count", -1)):
            raise GeneralizedContextError("scaffold inventory count mismatch")
        if len(contexts) != int(document.get("context_count", -1)):
            raise GeneralizedContextError("context inventory count mismatch")
        scaffold_ids = {str(item.get("scaffold_static_id", "")) for item in scaffolds}
        context_ids = [str(item.get("context_id", "")) for item in contexts]
        if "" in scaffold_ids or len(scaffold_ids) != len(scaffolds):
            raise GeneralizedContextError("empty or duplicate static scaffold identity")
        if "" in context_ids or len(set(context_ids)) != len(context_ids):
            raise GeneralizedContextError("empty or duplicate context identity")
        if any(str(item.get("scaffold_static_id", "")) not in scaffold_ids for item in contexts):
            raise GeneralizedContextError("context refers to an unknown static scaffold")
        core = dict(document)
        supplied = str(core.pop("collection_fingerprint", ""))
        fingerprint = hashlib.sha256(canonical(core)).hexdigest()
        if supplied and supplied != fingerprint:
            raise GeneralizedContextError("collection fingerprint is inconsistent")
        core["collection_fingerprint"] = fingerprint
        payload = canonical(core)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise GeneralizedContextError("content-addressed context collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = sha256_file(output) == digest
        if not verified:
            raise GeneralizedContextError("context artifact roundtrip failed")
        return StoredGeneralizedContexts(digest, output, fingerprint, True)


@dataclass(frozen=True, slots=True)
class LoadedGeneralizedContexts:
    artifact_sha256: str
    target_id: str
    context_count: int
    scaffold_count: int
    rotamer_provider_readiness: str
    dry_run_mcts_context_ready: bool
    production_mcts_eligible: bool
    production_rl_training_eligible: bool
    collection_fingerprint: str


class GeneralizedContextReader:
    def load(self, source: str | Path) -> LoadedGeneralizedContexts:
        path, document = load_content_addressed(
            source, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        validate_eligibility(document)
        if len(document.get("contexts", [])) != int(document.get("context_count", -1)):
            raise GeneralizedContextError("context inventory mismatch")
        eligibility = document["eligibility"]
        return LoadedGeneralizedContexts(
            path.stem, str(document["target_id"]), int(document["context_count"]),
            int(document["scaffold_count"]), str(eligibility["rotamer_provider_readiness"]),
            bool(eligibility["dry_run_mcts_context_ready"]),
            bool(eligibility["production_mcts_eligible"]),
            bool(eligibility["production_rl_training_eligible"]),
            str(document["collection_fingerprint"]),
        )
