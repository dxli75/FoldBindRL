"""Content-addressed collection of interaction opportunity maps."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from .opportunity_map import InteractionOpportunityMap, OpportunityMapConfig


class OpportunityArtifactError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class OpportunityMapArtifact:
    target_id: str
    scaffold_sha256: str
    pose_catalog_artifact_sha256: str
    pose_catalog_fingerprint: str
    field_artifact_sha256: str
    observed_field_fingerprint: str
    config: OpportunityMapConfig
    maps: tuple[InteractionOpportunityMap, ...]
    collection_fingerprint: str

    @classmethod
    def create(cls, *, target_id: str, scaffold_sha256: str,
               pose_catalog_artifact_sha256: str, pose_catalog_fingerprint: str,
               field_artifact_sha256: str, observed_field_fingerprint: str,
               config: OpportunityMapConfig,
               maps: tuple[InteractionOpportunityMap, ...]) -> "OpportunityMapArtifact":
        if not maps or tuple(item.pose_id for item in maps) != tuple(sorted({item.pose_id for item in maps})):
            raise OpportunityArtifactError("opportunity maps must be non-empty, sorted, and pose-unique")
        core = {
            "contract": "interaction-opportunity-map-collection-v1",
            "target_id": target_id, "scaffold_sha256": scaffold_sha256,
            "pose_catalog_artifact_sha256": pose_catalog_artifact_sha256,
            "pose_catalog_fingerprint": pose_catalog_fingerprint,
            "field_artifact_sha256": field_artifact_sha256,
            "observed_field_fingerprint": observed_field_fingerprint,
            "config": {name: getattr(config, name) for name in config.__dataclass_fields__},
            "map_fingerprints": [item.map_fingerprint for item in maps],
        }
        fingerprint = hashlib.sha256(json.dumps(
            core, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return cls(target_id, scaffold_sha256, pose_catalog_artifact_sha256,
                   pose_catalog_fingerprint, field_artifact_sha256,
                   observed_field_fingerprint, config, maps, fingerprint)

    def to_document(self) -> dict[str, object]:
        return {
            "contract": "interaction-opportunity-map-collection-v1",
            "target_id": self.target_id, "scaffold_sha256": self.scaffold_sha256,
            "pose_catalog_artifact_sha256": self.pose_catalog_artifact_sha256,
            "pose_catalog_fingerprint": self.pose_catalog_fingerprint,
            "field_artifact_sha256": self.field_artifact_sha256,
            "observed_field_fingerprint": self.observed_field_fingerprint,
            "config": {name: getattr(self.config, name) for name in self.config.__dataclass_fields__},
            "map_count": len(self.maps), "collection_fingerprint": self.collection_fingerprint,
            "maps": [{
                "pose_id": item.pose_id, "residue_labels": list(item.residue_labels),
                "amino_acid_order": item.amino_acid_order,
                "values": [list(row) for row in item.values],
                "nonzero_count": item.nonzero_count,
                "active_residue_count": item.active_residue_count,
                "total_opportunity": item.total_opportunity,
                "map_fingerprint": item.map_fingerprint,
            } for item in self.maps],
        }


@dataclass(frozen=True, slots=True)
class StoredOpportunityArtifact:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class OpportunityArtifactStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "interaction_opportunity_maps"

    def write(self, artifact: OpportunityMapArtifact) -> StoredOpportunityArtifact:
        payload = json.dumps(artifact.to_document(), sort_keys=True, separators=(",", ":"),
                             allow_nan=False).encode("utf-8")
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
            raise OpportunityArtifactError("opportunity artifact roundtrip failed")
        return StoredOpportunityArtifact(digest, output, True)
