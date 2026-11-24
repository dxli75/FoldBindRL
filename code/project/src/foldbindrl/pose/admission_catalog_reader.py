"""Strict reader for Stage 6E content-addressed admitted-pose catalog artifacts."""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class AdmissionCatalogReadError(ValueError):
    """Catalog bytes, content identity, pose identity, or provenance are invalid."""


@dataclass(frozen=True, slots=True)
class PoseCatalogEntry:
    pose_id: str
    transform: RigidTransform
    origin_count: int
    minimum_distance: float
    maximum_contacting_scaffold_atom_count: int


@dataclass(frozen=True, slots=True)
class LoadedAdmissionCatalog:
    artifact_sha256: str
    target_id: str
    scaffold_sha256: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    separation_shells: tuple[float, ...]
    raw_candidate_count: int
    accepted_decision_count: int
    duplicate_accepted_decision_count: int
    catalog_fingerprint: str
    entries: tuple[PoseCatalogEntry, ...]


def _canonical(document: Mapping[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")


class AdmissionCatalogReader:
    def load(self, source: str | Path) -> LoadedAdmissionCatalog:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise AdmissionCatalogReadError("catalog path must be an existing SHA256-named JSON file")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise AdmissionCatalogReadError("catalog filename does not match content SHA256")
        try:
            document = json.loads(payload)
            if document["contract"] != "admitted-pose-catalog-v1":
                raise AdmissionCatalogReadError("unsupported admitted-pose catalog contract")
            entries = tuple(
                PoseCatalogEntry(
                    pose_id=str(item["pose_id"]),
                    transform=RigidTransform(
                        Matrix3(tuple(tuple(float(value) for value in row) for row in item["rotation"])),  # type: ignore[arg-type]
                        Vector3(*(float(value) for value in item["translation"])),
                    ),
                    origin_count=len(item["origins"]),
                    minimum_distance=float(item["minimum_distance"]),
                    maximum_contacting_scaffold_atom_count=int(
                        item["maximum_contacting_scaffold_atom_count"]
                    ),
                )
                for item in document["poses"]
            )
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, AdmissionCatalogReadError):
                raise
            raise AdmissionCatalogReadError(f"invalid catalog document: {error}") from error
        pose_ids = tuple(entry.pose_id for entry in entries)
        if pose_ids != tuple(sorted(set(pose_ids))):
            raise AdmissionCatalogReadError("catalog pose IDs are not sorted and unique")
        if any(entry.transform.pose_id() != entry.pose_id for entry in entries):
            raise AdmissionCatalogReadError("catalog transform does not reproduce pose_id")
        if len(entries) != int(document["unique_admitted_pose_count"]):
            raise AdmissionCatalogReadError("catalog unique-pose count does not match entries")
        core = {
            "contract": "admitted-pose-catalog-v1",
            "target_id": document["target_id"],
            "scaffold_sha256": document["scaffold_sha256"],
            "target_frame_fingerprint": document["target_frame_fingerprint"],
            "topology_fingerprint": document["topology_fingerprint"],
            "separation_shells": document["separation_shells"],
            "raw_candidate_count": document["raw_candidate_count"],
            "accepted_decision_count": document["accepted_decision_count"],
            "pose_ids": list(pose_ids),
            "origin_counts": [entry.origin_count for entry in entries],
        }
        fingerprint = hashlib.sha256(_canonical(core)).hexdigest()
        if fingerprint != document["catalog_fingerprint"]:
            raise AdmissionCatalogReadError("catalog fingerprint does not match normalized content")
        return LoadedAdmissionCatalog(
            artifact_sha256=artifact_sha,
            target_id=str(document["target_id"]),
            scaffold_sha256=str(document["scaffold_sha256"]),
            target_frame_fingerprint=str(document["target_frame_fingerprint"]),
            topology_fingerprint=str(document["topology_fingerprint"]),
            separation_shells=tuple(float(value) for value in document["separation_shells"]),
            raw_candidate_count=int(document["raw_candidate_count"]),
            accepted_decision_count=int(document["accepted_decision_count"]),
            duplicate_accepted_decision_count=int(document["duplicate_accepted_decision_count"]),
            catalog_fingerprint=fingerprint,
            entries=entries,
        )
