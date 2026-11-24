"""Deterministic HHH candidate binding-face frames derived from DSSP helix segments."""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure, ResidueKey
from foldbindrl.interaction_field.geometry import GeometryError, Vector3
from foldbindrl.topology.base import TopologyParseResult
from foldbindrl.topology.dssp import DsspAnnotation

from .local_frame import LocalFrame, cross


class ScaffoldReferenceFrameError(ValueError):
    """Scaffold coordinates/topology cannot define three non-degenerate HHH face frames."""


@dataclass(frozen=True, slots=True)
class ScaffoldReferenceFrameConfig:
    endpoint_window: int = 3
    degeneracy_tolerance: float = 1e-6

    def __post_init__(self) -> None:
        if self.endpoint_window < 1:
            raise ValueError("endpoint_window must be positive")
        if self.degeneracy_tolerance <= 0.0:
            raise ValueError("degeneracy_tolerance must be positive")


@dataclass(frozen=True, slots=True)
class ScaffoldFaceFrame:
    face_id: str
    helix_index: int
    chain_id: str
    residue_keys: tuple[ResidueKey, ...]
    frame: LocalFrame
    scaffold_centroid: Vector3
    helix_rms_radius: float
    scaffold_sha256: str
    topology_fingerprint: str
    frame_fingerprint: str


def _centroid(points: tuple[Vector3, ...]) -> Vector3:
    if not points:
        raise ScaffoldReferenceFrameError("cannot compute centroid of an empty point set")
    total = Vector3(0.0, 0.0, 0.0)
    for point in points:
        total = total + point
    return total.scale(1.0 / len(points))


def _sha256(path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


class HHHScaffoldReferenceFrameBuilder:
    """Enumerate one outward candidate binding face for each of the three HHH helices."""

    def __init__(self, config: ScaffoldReferenceFrameConfig | None = None) -> None:
        self.config = config or ScaffoldReferenceFrameConfig()

    def build(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        annotation: DsspAnnotation,
        topology: TopologyParseResult,
    ) -> tuple[ScaffoldFaceFrame, ...]:
        if topology.topology_class != "HHH" or len(topology.helix_segments) != 3:
            raise ScaffoldReferenceFrameError("HHH reference frames require exactly three helices")
        records = annotation.for_chain(chain_id)
        if len(records) != topology.sequence_length:
            raise ScaffoldReferenceFrameError("DSSP/topology sequence lengths differ")
        structure_hash = _sha256(structure.source_path)
        if structure_hash != annotation.structure_sha256:
            raise ScaffoldReferenceFrameError("loaded scaffold and DSSP structure SHA256 differ")
        if chain_id not in structure.chain_ids:
            raise ScaffoldReferenceFrameError(f"scaffold chain not found: {chain_id!r}")
        chain = structure.first_model[chain_id]
        residue_map = {
            ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()): residue
            for residue in chain
            if str(residue.id[0]).strip() in {"", " "}
        }
        ordered_keys = tuple(
            ResidueKey(record.sequence_number, record.insertion_code) for record in records
        )
        try:
            ordered_points = tuple(
                Vector3(*(float(value) for value in residue_map[key]["CA"].coord))
                for key in ordered_keys
            )
        except KeyError as error:
            raise ScaffoldReferenceFrameError(f"DSSP scaffold residue lacks CA: {error}") from error
        scaffold_centroid = _centroid(ordered_points)
        results: list[ScaffoldFaceFrame] = []
        for helix_index, segment in enumerate(topology.helix_segments, start=1):
            keys = ordered_keys[segment.start:segment.end]
            points = ordered_points[segment.start:segment.end]
            if len(points) < 2:
                raise ScaffoldReferenceFrameError(f"helix {helix_index} has fewer than two CA atoms")
            window = min(self.config.endpoint_window, max(1, len(points) // 2))
            n_centroid = _centroid(points[:window])
            c_centroid = _centroid(points[-window:])
            helix_centroid = _centroid(points)
            try:
                tangent = (c_centroid - n_centroid).normalized()
                radial = helix_centroid - scaffold_centroid
                normal_in_plane = radial - tangent.scale(radial.dot(tangent))
                outward = normal_in_plane.normalized()
            except GeometryError as error:
                raise ScaffoldReferenceFrameError(
                    f"helix {helix_index} cannot define tangent/outward axes"
                ) from error
            if normal_in_plane.norm() <= self.config.degeneracy_tolerance:
                raise ScaffoldReferenceFrameError(f"helix {helix_index} outward normal is degenerate")
            bitangent = cross(outward, tangent).normalized()
            frame = LocalFrame(helix_centroid, tangent, bitangent, outward)
            distances = tuple(point.distance_to(helix_centroid) for point in points)
            face_id = f"HHH_FACE_{helix_index}"
            provenance = {
                "contract": "hhh-scaffold-face-v1",
                "face_id": face_id,
                "chain_id": chain_id,
                "residue_keys": [key.label() for key in keys],
                "scaffold_sha256": structure_hash,
                "dssp_annotation_sha256": annotation.annotation_sha256,
                "topology_fingerprint": topology.fingerprint,
                "axis_method": "c_terminal_window_minus_n_terminal_window",
                "normal_method": "bundle_centroid_to_helix_centroid_projected_off_axis",
            }
            results.append(ScaffoldFaceFrame(
                face_id=face_id,
                helix_index=helix_index,
                chain_id=chain_id,
                residue_keys=keys,
                frame=frame,
                scaffold_centroid=scaffold_centroid,
                helix_rms_radius=math.sqrt(sum(value * value for value in distances) / len(distances)),
                scaffold_sha256=structure_hash,
                topology_fingerprint=topology.fingerprint,
                frame_fingerprint=frame.fingerprint(namespace="hhh-scaffold-face", provenance=provenance),
            ))
        return tuple(results)
