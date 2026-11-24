"""Frame-aware scaffold-to-target base placement and deterministic local pose sampling."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .local_frame import LocalFrame
from .rigid_body_sampler import PoseGridConfig
from .rigid_transform import Matrix3, RigidTransform
from .scaffold_reference_frame import ScaffoldFaceFrame
from .target_surface_frame import TargetSurfaceFrame


@dataclass(frozen=True, slots=True)
class BasePlacementConfig:
    interface_separation: float = 8.0

    def __post_init__(self) -> None:
        if not 0.0 < self.interface_separation <= 30.0:
            raise ValueError("interface_separation must be in (0, 30] angstrom")


@dataclass(frozen=True, slots=True)
class BasePlacement:
    face_id: str
    source_frame: LocalFrame
    destination_frame: LocalFrame
    transform: RigidTransform
    interface_separation: float
    scaffold_frame_fingerprint: str
    target_frame_fingerprint: str
    placement_fingerprint: str


@dataclass(frozen=True, slots=True)
class FrameAwarePoseCandidate:
    pose_id: str
    face_id: str
    transform: RigidTransform
    normal_offset: float
    tilt_x_degrees: float
    tilt_y_degrees: float
    axial_rotation_degrees: float


def _fingerprint(document: dict[str, object]) -> str:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class BasePlacementBuilder:
    """Place each scaffold face outside the target patch with mutually facing normals."""

    def __init__(self, config: BasePlacementConfig | None = None) -> None:
        self.config = config or BasePlacementConfig()

    def build(
        self,
        scaffold_face: ScaffoldFaceFrame,
        target_surface: TargetSurfaceFrame,
    ) -> BasePlacement:
        target = target_surface.frame
        destination = LocalFrame(
            origin=target.origin + target.z_axis.scale(self.config.interface_separation),
            x_axis=target.x_axis,
            y_axis=target.y_axis.scale(-1.0),
            z_axis=target.z_axis.scale(-1.0),
        )
        transform = destination.local_to_world().compose(scaffold_face.frame.world_to_local())
        document = {
            "contract": "scaffold-target-base-placement-v1",
            "face_id": scaffold_face.face_id,
            "interface_separation": self.config.interface_separation,
            "scaffold_frame_fingerprint": scaffold_face.frame_fingerprint,
            "target_frame_fingerprint": target_surface.frame_fingerprint,
            "base_pose_id": transform.pose_id(),
        }
        return BasePlacement(
            face_id=scaffold_face.face_id,
            source_frame=scaffold_face.frame,
            destination_frame=destination,
            transform=transform,
            interface_separation=self.config.interface_separation,
            scaffold_frame_fingerprint=scaffold_face.frame_fingerprint,
            target_frame_fingerprint=target_surface.frame_fingerprint,
            placement_fingerprint=_fingerprint(document),
        )

    def build_all(
        self,
        scaffold_faces: tuple[ScaffoldFaceFrame, ...],
        target_surface: TargetSurfaceFrame,
    ) -> tuple[BasePlacement, ...]:
        return tuple(self.build(face, target_surface) for face in scaffold_faces)


class FrameAwarePoseSampler:
    """Apply Stage 6A grid perturbations between source and destination face frames."""

    def __init__(self, config: PoseGridConfig | None = None) -> None:
        self.config = config or PoseGridConfig()

    @staticmethod
    def _local_transform(normal: float, tilt_x: float, tilt_y: float, axial: float) -> RigidTransform:
        rotate_x = Matrix3.from_axis_angle(Vector3(1.0, 0.0, 0.0), tilt_x)
        rotate_y = Matrix3.from_axis_angle(Vector3(0.0, 1.0, 0.0), tilt_y)
        rotate_z = Matrix3.from_axis_angle(Vector3(0.0, 0.0, 1.0), axial)
        return RigidTransform(
            rotate_z.multiply(rotate_y).multiply(rotate_x),
            Vector3(0.0, 0.0, normal),
        )

    def sample(self, placement: BasePlacement) -> tuple[FrameAwarePoseCandidate, ...]:
        by_id: dict[str, FrameAwarePoseCandidate] = {}
        for normal in self.config.normal_offsets:
            for tilt_x in self.config.tilt_x_degrees:
                for tilt_y in self.config.tilt_y_degrees:
                    for axial in self.config.axial_rotations_degrees:
                        local = self._local_transform(normal, tilt_x, tilt_y, axial)
                        transform = placement.destination_frame.local_to_world().compose(
                            local
                        ).compose(placement.source_frame.world_to_local())
                        pose_id = transform.pose_id()
                        by_id.setdefault(pose_id, FrameAwarePoseCandidate(
                            pose_id=pose_id,
                            face_id=placement.face_id,
                            transform=transform,
                            normal_offset=normal,
                            tilt_x_degrees=tilt_x,
                            tilt_y_degrees=tilt_y,
                            axial_rotation_degrees=axial,
                        ))
        return tuple(by_id[key] for key in sorted(by_id))
