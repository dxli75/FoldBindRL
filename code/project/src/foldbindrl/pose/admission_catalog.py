"""Canonical deduplication and content-addressed storage for admitted rigid-body poses."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform


class AdmissionCatalogError(ValueError):
    """Admitted observations are inconsistent or cannot be stored safely."""


@dataclass(frozen=True, order=True, slots=True)
class PoseOrigin:
    face_id: str
    separation: float
    normal_offset: float
    tilt_x_degrees: float
    tilt_y_degrees: float
    axial_rotation_degrees: float


@dataclass(frozen=True, slots=True)
class AdmittedPoseObservation:
    pose_id: str
    transform: RigidTransform
    origin: PoseOrigin
    scaffold_frame_fingerprint: str
    decision_fingerprint: str
    minimum_distance: float
    contacting_scaffold_atom_count: int

    def __post_init__(self) -> None:
        if self.transform.pose_id() != self.pose_id:
            raise AdmissionCatalogError("observation pose_id does not match its transform")
        if self.minimum_distance < 0.0 or self.contacting_scaffold_atom_count < 0:
            raise AdmissionCatalogError("observation geometry metrics must be non-negative")


@dataclass(frozen=True, slots=True)
class AdmittedPoseRecord:
    pose_id: str
    transform: RigidTransform
    origins: tuple[PoseOrigin, ...]
    scaffold_frame_fingerprints: tuple[str, ...]
    decision_fingerprints: tuple[str, ...]
    minimum_distance: float
    maximum_contacting_scaffold_atom_count: int


@dataclass(frozen=True, slots=True)
class AdmittedPoseCatalog:
    target_id: str
    scaffold_sha256: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    separation_shells: tuple[float, ...]
    raw_candidate_count: int
    accepted_decision_count: int
    records: tuple[AdmittedPoseRecord, ...]
    catalog_fingerprint: str

    @property
    def unique_admitted_pose_count(self) -> int:
        return len(self.records)

    @property
    def duplicate_accepted_decision_count(self) -> int:
        return self.accepted_decision_count - self.unique_admitted_pose_count

    def to_document(self) -> dict[str, object]:
        return {
            "contract": "admitted-pose-catalog-v1",
            "target_id": self.target_id,
            "scaffold_sha256": self.scaffold_sha256,
            "target_frame_fingerprint": self.target_frame_fingerprint,
            "topology_fingerprint": self.topology_fingerprint,
            "separation_shells": list(self.separation_shells),
            "raw_candidate_count": self.raw_candidate_count,
            "accepted_decision_count": self.accepted_decision_count,
            "unique_admitted_pose_count": self.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": self.duplicate_accepted_decision_count,
            "catalog_fingerprint": self.catalog_fingerprint,
            "poses": [
                {
                    "pose_id": record.pose_id,
                    "rotation": [list(row) for row in record.transform.rotation.rows],
                    "translation": list(record.transform.translation.as_tuple()),
                    "origins": [
                        {
                            "face_id": origin.face_id,
                            "separation": origin.separation,
                            "normal_offset": origin.normal_offset,
                            "tilt_x_degrees": origin.tilt_x_degrees,
                            "tilt_y_degrees": origin.tilt_y_degrees,
                            "axial_rotation_degrees": origin.axial_rotation_degrees,
                        }
                        for origin in record.origins
                    ],
                    "scaffold_frame_fingerprints": list(record.scaffold_frame_fingerprints),
                    "decision_fingerprints": list(record.decision_fingerprints),
                    "minimum_distance": record.minimum_distance,
                    "maximum_contacting_scaffold_atom_count": (
                        record.maximum_contacting_scaffold_atom_count
                    ),
                }
                for record in self.records
            ],
        }


def _canonical_bytes(document: dict[str, object]) -> bytes:
    return json.dumps(
        document, sort_keys=True, separators=(",", ":"), allow_nan=False
    ).encode("utf-8")


def _canonical_transform(transform: RigidTransform) -> RigidTransform:
    """Use the same 12-decimal contract as RigidTransform.pose_id()."""
    return RigidTransform(
        rotation=Matrix3(tuple(
            tuple(round(value, 12) for value in row) for row in transform.rotation.rows
        )),  # type: ignore[arg-type]
        translation=Vector3(*(
            round(value, 12) for value in transform.translation.as_tuple()
        )),
    )


class AdmittedPoseCatalogBuilder:
    def build(
        self,
        observations: tuple[AdmittedPoseObservation, ...],
        *,
        target_id: str,
        scaffold_sha256: str,
        target_frame_fingerprint: str,
        topology_fingerprint: str,
        separation_shells: tuple[float, ...],
        raw_candidate_count: int,
    ) -> AdmittedPoseCatalog:
        if not observations:
            raise AdmissionCatalogError("cannot build an empty admitted-pose catalog")
        if raw_candidate_count < len(observations):
            raise AdmissionCatalogError("raw candidate count is smaller than accepted decisions")
        grouped: dict[str, list[AdmittedPoseObservation]] = {}
        for observation in observations:
            grouped.setdefault(observation.pose_id, []).append(observation)
        records: list[AdmittedPoseRecord] = []
        for pose_id in sorted(grouped):
            values = grouped[pose_id]
            transform = _canonical_transform(values[0].transform)
            if transform.pose_id() != pose_id or any(
                _canonical_transform(value.transform) != transform for value in values[1:]
            ):
                raise AdmissionCatalogError(f"pose_id collision with unequal transforms: {pose_id}")
            records.append(AdmittedPoseRecord(
                pose_id=pose_id,
                transform=transform,
                origins=tuple(sorted({value.origin for value in values})),
                scaffold_frame_fingerprints=tuple(sorted({
                    value.scaffold_frame_fingerprint for value in values
                })),
                decision_fingerprints=tuple(sorted({
                    value.decision_fingerprint for value in values
                })),
                minimum_distance=min(value.minimum_distance for value in values),
                maximum_contacting_scaffold_atom_count=max(
                    value.contacting_scaffold_atom_count for value in values
                ),
            ))
        core = {
            "contract": "admitted-pose-catalog-v1",
            "target_id": target_id,
            "scaffold_sha256": scaffold_sha256,
            "target_frame_fingerprint": target_frame_fingerprint,
            "topology_fingerprint": topology_fingerprint,
            "separation_shells": list(sorted(set(separation_shells))),
            "raw_candidate_count": raw_candidate_count,
            "accepted_decision_count": len(observations),
            "pose_ids": [record.pose_id for record in records],
            "origin_counts": [len(record.origins) for record in records],
        }
        fingerprint = hashlib.sha256(_canonical_bytes(core)).hexdigest()
        return AdmittedPoseCatalog(
            target_id=target_id,
            scaffold_sha256=scaffold_sha256,
            target_frame_fingerprint=target_frame_fingerprint,
            topology_fingerprint=topology_fingerprint,
            separation_shells=tuple(sorted(set(separation_shells))),
            raw_candidate_count=raw_candidate_count,
            accepted_decision_count=len(observations),
            records=tuple(records),
            catalog_fingerprint=fingerprint,
        )


@dataclass(frozen=True, slots=True)
class StoredAdmissionCatalog:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class AdmissionCatalogStore:
    """Write immutable catalog JSON using an exclusive content-addressed publication step."""

    def __init__(self, project_root: str | Path) -> None:
        self.cache_root = Path(project_root).resolve() / "cache" / "pose_admission_catalogs"

    def write(self, catalog: AdmittedPoseCatalog) -> StoredAdmissionCatalog:
        payload = _canonical_bytes(catalog.to_document())
        artifact_hash = hashlib.sha256(payload).hexdigest()
        self.cache_root.mkdir(parents=True, exist_ok=True)
        destination = self.cache_root / f"{artifact_hash}.json"
        temporary = self.cache_root / f".{artifact_hash}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try:
                os.link(temporary, destination)
            except FileExistsError:
                pass
        finally:
            temporary.unlink(missing_ok=True)
        observed = destination.read_bytes()
        verified = hashlib.sha256(observed).hexdigest() == artifact_hash and observed == payload
        if not verified:
            raise AdmissionCatalogError(f"content-addressed roundtrip failed: {destination}")
        return StoredAdmissionCatalog(artifact_hash, destination, True)
