"""Load and verify versioned target manifests and curated target-patch definitions."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

import yaml

from foldbindrl.runtime import ProjectPaths

from .structure_loader import LoadedStructure, ResidueKey, StructureLoader
from .target_patch_validator import TargetPatchValidator


class TargetRegistryError(ValueError):
    """Target manifest, resource hash, safe path, or patch contract is invalid."""


@dataclass(frozen=True, slots=True)
class TargetStructureResource:
    resource_id: str
    path: Path
    sha256: str
    chain_id: str


@dataclass(frozen=True, slots=True)
class TargetPatchResource:
    patch_id: str
    target_id: str
    receptor_resource_id: str
    chain_id: str
    residues: tuple[ResidueKey, ...]
    native_contact_pattern_required: bool
    patch_fingerprint: str


@dataclass(frozen=True, slots=True)
class ValidatedTargetResource:
    target_id: str
    receptor: TargetStructureResource
    loaded_structure: LoadedStructure
    patch: TargetPatchResource
    registry_fingerprint: str


def _read_json(path: Path) -> Mapping[str, Any]:
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise TargetRegistryError(f"cannot read target manifest {path}: {error}") from error
    if not isinstance(document, Mapping):
        raise TargetRegistryError("target manifest root must be a mapping")
    return document


def _read_yaml(path: Path) -> Mapping[str, Any]:
    try:
        document = yaml.safe_load(path.read_text(encoding="utf-8"))
    except (OSError, yaml.YAMLError) as error:
        raise TargetRegistryError(f"cannot read target patch {path}: {error}") from error
    if not isinstance(document, Mapping):
        raise TargetRegistryError("target patch root must be a mapping")
    return document


def _safe_resource_path(resource_root: Path, relative: Any) -> Path:
    candidate_text = str(relative)
    candidate = Path(candidate_text)
    if candidate.is_absolute():
        raise TargetRegistryError(f"resource manifest path must be relative: {candidate}")
    resolved = (resource_root / candidate).resolve(strict=False)
    if not resolved.is_relative_to(resource_root):
        raise TargetRegistryError(f"resource path escapes resource root: {candidate}")
    return resolved


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _fingerprint(document: Mapping[str, Any]) -> str:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class TargetRegistryLoader:
    def __init__(self, project_paths: ProjectPaths) -> None:
        self.paths = project_paths

    def load(
        self,
        *,
        manifest_path: str | Path,
        patch_path: str | Path,
    ) -> ValidatedTargetResource:
        manifest_source = Path(manifest_path).expanduser().resolve(strict=False)
        patch_source = Path(patch_path).expanduser().resolve(strict=False)
        manifest = _read_json(manifest_source)
        patch_document = _read_yaml(patch_source)
        try:
            target_id = str(manifest["target_id"])
            normalized = manifest["normalized_receptor"]
            receptor = TargetStructureResource(
                resource_id=str(normalized["resource_id"]),
                path=_safe_resource_path(self.paths.resource_root, normalized["path"]),
                sha256=str(normalized["sha256"]),
                chain_id=str(normalized["chain_id"]),
            )
            patch_target_id = str(patch_document["target_id"])
            patch_resource_id = str(patch_document["receptor_resource_id"])
            patch_chain = str(patch_document["chain_id"])
            residue_values = patch_document["residues"]
        except (KeyError, TypeError) as error:
            raise TargetRegistryError(f"target registry field missing or invalid: {error}") from error
        if target_id != patch_target_id:
            raise TargetRegistryError("target manifest and patch target_id do not match")
        if receptor.resource_id != patch_resource_id:
            raise TargetRegistryError("patch references a different receptor resource")
        if receptor.chain_id != patch_chain:
            raise TargetRegistryError("patch chain differs from normalized receptor chain")
        if not receptor.path.is_file():
            raise TargetRegistryError(f"normalized receptor does not exist: {receptor.path}")
        observed_hash = _sha256(receptor.path)
        if observed_hash != receptor.sha256:
            raise TargetRegistryError(
                f"normalized receptor SHA256 mismatch: {observed_hash} != {receptor.sha256}"
            )
        if not isinstance(residue_values, list):
            raise TargetRegistryError("patch residues must be a list")
        residues = tuple(ResidueKey(int(value)) for value in residue_values)
        loaded = StructureLoader().load(receptor.path)
        normalized_residues = TargetPatchValidator().validate(
            loaded, chain_id=patch_chain, target_patch=residues
        )
        patch_unsigned = {
            key: value for key, value in patch_document.items() if key != "patch_fingerprint"
        }
        patch = TargetPatchResource(
            patch_id=str(patch_document["patch_id"]),
            target_id=target_id,
            receptor_resource_id=receptor.resource_id,
            chain_id=patch_chain,
            residues=normalized_residues,
            native_contact_pattern_required=bool(
                patch_document.get("native_contact_pattern_required", False)
            ),
            patch_fingerprint=_fingerprint(patch_unsigned),
        )
        registry_document = {
            "target_id": target_id,
            "manifest": manifest,
            "patch_fingerprint": patch.patch_fingerprint,
            "observed_receptor_sha256": observed_hash,
        }
        return ValidatedTargetResource(
            target_id=target_id,
            receptor=receptor,
            loaded_structure=loaded,
            patch=patch,
            registry_fingerprint=_fingerprint(registry_document),
        )
