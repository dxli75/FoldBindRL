"""Content-addressed, provenance-complete artifacts for target interaction fields."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from .candidates import AnchorCandidate, InteractionKind
from .geometry import Vector3
from .observed_field_builder import ObservedInteractionField


FIELD_ARTIFACT_VERSION = "1.0.0-dev0"


class FieldArtifactError(ValueError):
    """Artifact version, receptor provenance, candidate identity, or hash is invalid."""


def _file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _candidate_document(candidate: AnchorCandidate) -> dict[str, Any]:
    return {
        "candidate_id": candidate.candidate_id,
        "interaction_kind": candidate.interaction_kind.value,
        "receptor_residue_id": candidate.receptor_residue_id,
        "partner_amino_acids": list(candidate.partner_amino_acids),
        "position": list(candidate.position.as_tuple()),
        "direction": list(candidate.direction.as_tuple()) if candidate.direction else None,
        "weight": candidate.weight,
        "distance_tolerance": candidate.distance_tolerance,
        "angular_tolerance_degrees": candidate.angular_tolerance_degrees,
        "source": candidate.source,
    }


def _candidate_from_document(document: Mapping[str, Any]) -> AnchorCandidate:
    direction_value = document.get("direction")
    interaction_kind = InteractionKind(str(document["interaction_kind"]))
    partner_amino_acids = tuple(sorted(set(
        str(value).upper() for value in document["partner_amino_acids"]
    )))
    position = Vector3(*(float(value) for value in document["position"]))
    direction = (Vector3(*(float(value) for value in direction_value))
                 if direction_value is not None else None)
    identity = {
        "contract": "interaction-anchor-candidate-v1",
        "interaction_kind": interaction_kind.value,
        "receptor_residue_id": str(document["receptor_residue_id"]),
        "partner_amino_acids": partner_amino_acids,
        "position": position.as_tuple(),
        "direction": direction.as_tuple() if direction else None,
        "weight": float(document["weight"]),
        "distance_tolerance": float(document["distance_tolerance"]),
        "angular_tolerance_degrees": (float(document["angular_tolerance_degrees"])
            if document.get("angular_tolerance_degrees") is not None else None),
        "source": str(document["source"]),
    }
    expected = hashlib.sha256(json.dumps(
        identity, sort_keys=True, separators=(",", ":")
    ).encode("utf-8")).hexdigest()
    candidate_id = str(document.get("candidate_id", ""))
    if expected != candidate_id:
        raise FieldArtifactError("cached anchor candidate ID does not match its content")
    generated = AnchorCandidate(
        interaction_kind=interaction_kind,
        receptor_residue_id=identity["receptor_residue_id"],
        partner_amino_acids=partner_amino_acids, position=position, direction=direction,
        weight=identity["weight"], distance_tolerance=identity["distance_tolerance"],
        angular_tolerance_degrees=identity["angular_tolerance_degrees"],
        source=identity["source"], candidate_id=candidate_id,
    )
    # __post_init__ normalizes for newly created candidates.  A cached direction is
    # already normalized and is restored exactly so artifact hashing is lossless.
    if direction is not None:
        object.__setattr__(generated, "direction", direction)
    return generated

def _hash_document(document: Mapping[str, Any]) -> str:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


@dataclass(frozen=True, slots=True)
class InteractionFieldArtifact:
    artifact_version: str
    receptor_path: str
    receptor_sha256: str
    chain_id: str
    target_residue_labels: tuple[str, ...]
    raw_candidate_count: int
    clash_removed_count: int
    observed_field_fingerprint: str
    anchors: tuple[AnchorCandidate, ...]
    artifact_sha256: str

    def unsigned_document(self) -> dict[str, Any]:
        return {
            "artifact_version": self.artifact_version,
            "receptor_path": self.receptor_path,
            "receptor_sha256": self.receptor_sha256,
            "chain_id": self.chain_id,
            "target_residue_labels": list(self.target_residue_labels),
            "raw_candidate_count": self.raw_candidate_count,
            "clash_removed_count": self.clash_removed_count,
            "observed_field_fingerprint": self.observed_field_fingerprint,
            "anchors": [_candidate_document(anchor) for anchor in self.anchors],
        }

    def to_dict(self) -> dict[str, Any]:
        return {**self.unsigned_document(), "artifact_sha256": self.artifact_sha256}

    def verify(self) -> None:
        if self.artifact_version != FIELD_ARTIFACT_VERSION:
            raise FieldArtifactError(f"unsupported field artifact version: {self.artifact_version}")
        if _hash_document(self.unsigned_document()) != self.artifact_sha256:
            raise FieldArtifactError("field artifact SHA256 does not match its content")
        if len(self.receptor_sha256) != 64 or len(self.observed_field_fingerprint) != 64:
            raise FieldArtifactError("invalid receptor or observed-field fingerprint")

    @classmethod
    def create(
        cls,
        field: ObservedInteractionField,
        receptor_path: str | Path,
    ) -> "InteractionFieldArtifact":
        path = Path(receptor_path).expanduser().resolve(strict=False)
        if not path.is_file():
            raise FieldArtifactError(f"receptor structure does not exist: {path}")
        unsigned = {
            "artifact_version": FIELD_ARTIFACT_VERSION,
            "receptor_path": str(path),
            "receptor_sha256": _file_sha256(path),
            "chain_id": field.chain_id,
            "target_residue_labels": [residue.label() for residue in field.target_residues],
            "raw_candidate_count": field.raw_candidate_count,
            "clash_removed_count": field.clash_removed_count,
            "observed_field_fingerprint": field.field_fingerprint,
            "anchors": [_candidate_document(anchor) for anchor in field.anchors],
        }
        artifact = cls(
            artifact_version=FIELD_ARTIFACT_VERSION,
            receptor_path=str(path),
            receptor_sha256=str(unsigned["receptor_sha256"]),
            chain_id=field.chain_id,
            target_residue_labels=tuple(str(value) for value in unsigned["target_residue_labels"]),
            raw_candidate_count=field.raw_candidate_count,
            clash_removed_count=field.clash_removed_count,
            observed_field_fingerprint=field.field_fingerprint,
            anchors=field.anchors,
            artifact_sha256=_hash_document(unsigned),
        )
        artifact.verify()
        return artifact

    @classmethod
    def from_dict(cls, document: Mapping[str, Any]) -> "InteractionFieldArtifact":
        try:
            artifact = cls(
                artifact_version=str(document["artifact_version"]),
                receptor_path=str(document["receptor_path"]),
                receptor_sha256=str(document["receptor_sha256"]),
                chain_id=str(document["chain_id"]),
                target_residue_labels=tuple(str(value) for value in document["target_residue_labels"]),
                raw_candidate_count=int(document["raw_candidate_count"]),
                clash_removed_count=int(document["clash_removed_count"]),
                observed_field_fingerprint=str(document["observed_field_fingerprint"]),
                anchors=tuple(_candidate_from_document(value) for value in document["anchors"]),
                artifact_sha256=str(document["artifact_sha256"]),
            )
        except (KeyError, TypeError, ValueError) as error:
            if isinstance(error, FieldArtifactError):
                raise
            raise FieldArtifactError(f"invalid field artifact document: {error}") from error
        artifact.verify()
        return artifact
