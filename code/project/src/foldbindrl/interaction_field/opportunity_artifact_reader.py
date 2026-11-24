"""Strict reader for content-addressed Stage 7B opportunity-map collections."""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class OpportunityArtifactReadError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class LoadedOpportunityMap:
    pose_id: str
    residue_labels: tuple[str, ...]
    amino_acid_order: str
    values: tuple[tuple[float, ...], ...]
    nonzero_count: int
    active_residue_count: int
    total_opportunity: float
    map_fingerprint: str


@dataclass(frozen=True, slots=True)
class LoadedOpportunityArtifact:
    artifact_sha256: str
    target_id: str
    scaffold_sha256: str
    pose_catalog_artifact_sha256: str
    pose_catalog_fingerprint: str
    field_artifact_sha256: str
    observed_field_fingerprint: str
    config: Mapping[str, Any]
    maps: tuple[LoadedOpportunityMap, ...]
    collection_fingerprint: str


def _hash(document: Mapping[str, Any]) -> str:
    return hashlib.sha256(json.dumps(
        document, sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest()


class OpportunityArtifactReader:
    def load(self, source: str | Path) -> LoadedOpportunityArtifact:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise OpportunityArtifactReadError("opportunity artifact must be SHA256-named JSON")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise OpportunityArtifactReadError("opportunity artifact filename/content mismatch")
        try:
            document = json.loads(payload)
            if document["contract"] != "interaction-opportunity-map-collection-v1":
                raise OpportunityArtifactReadError("unsupported opportunity artifact contract")
            config = document["config"]
            maps = tuple(LoadedOpportunityMap(
                pose_id=str(item["pose_id"]),
                residue_labels=tuple(str(value) for value in item["residue_labels"]),
                amino_acid_order=str(item["amino_acid_order"]),
                values=tuple(tuple(float(value) for value in row) for row in item["values"]),
                nonzero_count=int(item["nonzero_count"]),
                active_residue_count=int(item["active_residue_count"]),
                total_opportunity=float(item["total_opportunity"]),
                map_fingerprint=str(item["map_fingerprint"]),
            ) for item in document["maps"])
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, OpportunityArtifactReadError): raise
            raise OpportunityArtifactReadError(f"invalid opportunity artifact: {error}") from error
        if len(maps) != int(document["map_count"]):
            raise OpportunityArtifactReadError("opportunity map count mismatch")
        if tuple(item.pose_id for item in maps) != tuple(sorted({item.pose_id for item in maps})):
            raise OpportunityArtifactReadError("opportunity maps are not sorted and pose-unique")
        for item in maps:
            map_document = {
                "contract": "interaction-opportunity-map-v1", "pose_id": item.pose_id,
                "residue_labels": list(item.residue_labels),
                "amino_acid_order": item.amino_acid_order, "values": item.values,
                "config": config,
            }
            if _hash(map_document) != item.map_fingerprint:
                raise OpportunityArtifactReadError(f"map fingerprint mismatch: {item.pose_id}")
            if any(value < 0.0 or value > 1.0 for row in item.values for value in row):
                raise OpportunityArtifactReadError("opportunity values must remain in [0,1]")
        core = {
            "contract": "interaction-opportunity-map-collection-v1",
            "target_id": document["target_id"], "scaffold_sha256": document["scaffold_sha256"],
            "pose_catalog_artifact_sha256": document["pose_catalog_artifact_sha256"],
            "pose_catalog_fingerprint": document["pose_catalog_fingerprint"],
            "field_artifact_sha256": document["field_artifact_sha256"],
            "observed_field_fingerprint": document["observed_field_fingerprint"],
            "config": config, "map_fingerprints": [item.map_fingerprint for item in maps],
        }
        fingerprint = _hash(core)
        if fingerprint != document["collection_fingerprint"]:
            raise OpportunityArtifactReadError("collection fingerprint mismatch")
        return LoadedOpportunityArtifact(
            artifact_sha, str(document["target_id"]), str(document["scaffold_sha256"]),
            str(document["pose_catalog_artifact_sha256"]),
            str(document["pose_catalog_fingerprint"]), str(document["field_artifact_sha256"]),
            str(document["observed_field_fingerprint"]), config, maps, fingerprint,
        )
