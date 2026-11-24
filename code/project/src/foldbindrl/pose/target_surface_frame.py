"""Deterministic coarse target-surface frame from a validated receptor patch."""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure, ResidueKey
from foldbindrl.input.target_patch_validator import TargetPatchValidator
from foldbindrl.interaction_field.geometry import GeometryError, Vector3

from .local_frame import LocalFrame, cross


class TargetSurfaceFrameError(ValueError):
    """Target patch cannot define a non-degenerate, auditable local surface frame."""


@dataclass(frozen=True, slots=True)
class TargetSurfaceFrameConfig:
    minimum_patch_residues: int = 3
    degeneracy_tolerance: float = 1e-6

    def __post_init__(self) -> None:
        if self.minimum_patch_residues < 3:
            raise ValueError("minimum_patch_residues must be at least 3")
        if self.degeneracy_tolerance <= 0.0:
            raise ValueError("degeneracy_tolerance must be positive")


@dataclass(frozen=True, slots=True)
class TargetSurfaceFrame:
    chain_id: str
    target_residues: tuple[ResidueKey, ...]
    frame: LocalFrame
    receptor_centroid: Vector3
    patch_rms_radius: float
    patch_max_radius: float
    receptor_sha256: str
    frame_fingerprint: str


def _centroid(points: tuple[Vector3, ...]) -> Vector3:
    if not points:
        raise TargetSurfaceFrameError("cannot compute centroid of an empty point set")
    total = Vector3(0.0, 0.0, 0.0)
    for point in points:
        total = total + point
    return total.scale(1.0 / len(points))


def _file_sha256(path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _fallback_tangent(normal: Vector3) -> Vector3:
    axes = (Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, 1.0))
    reference = min(axes, key=lambda axis: abs(axis.dot(normal)))
    return (reference - normal.scale(reference.dot(normal))).normalized()


class TargetSurfaceFrameBuilder:
    """Build a radial coarse frame; mesh/SASA refinement is a future versioned stage."""

    def __init__(self, config: TargetSurfaceFrameConfig | None = None) -> None:
        self.config = config or TargetSurfaceFrameConfig()

    def build(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        target_residues: tuple[ResidueKey, ...],
    ) -> TargetSurfaceFrame:
        residues = tuple(sorted(TargetPatchValidator().validate(
            structure, chain_id=chain_id, target_patch=target_residues
        )))
        if len(residues) < self.config.minimum_patch_residues:
            raise TargetSurfaceFrameError(
                f"target surface frame requires at least {self.config.minimum_patch_residues} residues"
            )
        chain = structure.first_model[chain_id]
        residue_map = {
            ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()): residue
            for residue in chain
            if str(residue.id[0]).strip() in {"", " "}
        }
        try:
            patch_points = tuple(
                Vector3(*(float(value) for value in residue_map[key]["CA"].coord))
                for key in residues
            )
            chain_points = tuple(
                Vector3(*(float(value) for value in residue["CA"].coord))
                for residue in chain
                if "CA" in residue
            )
        except KeyError as error:
            raise TargetSurfaceFrameError(f"target residue lacks CA: {error}") from error
        patch_centroid, receptor_centroid = _centroid(patch_points), _centroid(chain_points)
        try:
            normal = (patch_centroid - receptor_centroid).normalized()
        except GeometryError as error:
            raise TargetSurfaceFrameError("patch centroid equals receptor centroid") from error

        projected: list[tuple[float, str, Vector3]] = []
        for key, point in zip(residues, patch_points, strict=True):
            displacement = point - patch_centroid
            in_plane = displacement - normal.scale(displacement.dot(normal))
            projected.append((in_plane.norm(), key.label(), in_plane))
        radius, _, tangent_vector = max(projected, key=lambda value: (value[0], value[1]))
        tangent = (
            tangent_vector.normalized()
            if radius > self.config.degeneracy_tolerance
            else _fallback_tangent(normal)
        )
        bitangent = cross(normal, tangent).normalized()
        frame = LocalFrame(patch_centroid, tangent, bitangent, normal)
        distances = tuple(point.distance_to(patch_centroid) for point in patch_points)
        receptor_hash = _file_sha256(structure.source_path)
        provenance = {
            "structure_sha256": receptor_hash,
            "chain_id": chain_id,
            "target_residues": [key.label() for key in residues],
            "normal_method": "receptor_ca_centroid_to_patch_ca_centroid",
            "tangent_method": "farthest_projected_patch_ca",
            "minimum_patch_residues": self.config.minimum_patch_residues,
        }
        return TargetSurfaceFrame(
            chain_id=chain_id,
            target_residues=residues,
            frame=frame,
            receptor_centroid=receptor_centroid,
            patch_rms_radius=math.sqrt(sum(value * value for value in distances) / len(distances)),
            patch_max_radius=max(distances),
            receptor_sha256=receptor_hash,
            frame_fingerprint=frame.fingerprint(namespace="target-surface", provenance=provenance),
        )
