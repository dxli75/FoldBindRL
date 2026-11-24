"""Deterministic local rigid-body perturbation grid around an externally supplied base placement."""

from __future__ import annotations

from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform


@dataclass(frozen=True, slots=True)
class PoseGridConfig:
    normal_offsets: tuple[float, ...] = (-1.0, 0.0, 1.0)
    tilt_x_degrees: tuple[float, ...] = (-10.0, 0.0, 10.0)
    tilt_y_degrees: tuple[float, ...] = (-10.0, 0.0, 10.0)
    axial_rotations_degrees: tuple[float, ...] = (0.0, 90.0, 180.0, 270.0)
    maximum_pose_count: int = 10000

    def __post_init__(self) -> None:
        if any(not values for values in (
            self.normal_offsets,
            self.tilt_x_degrees,
            self.tilt_y_degrees,
            self.axial_rotations_degrees,
        )):
            raise ValueError("pose grid axes must not be empty")
        if self.maximum_pose_count < 1:
            raise ValueError("maximum_pose_count must be positive")
        requested = (
            len(self.normal_offsets)
            * len(self.tilt_x_degrees)
            * len(self.tilt_y_degrees)
            * len(self.axial_rotations_degrees)
        )
        if requested > self.maximum_pose_count:
            raise ValueError(f"pose grid requests {requested} > maximum {self.maximum_pose_count}")


@dataclass(frozen=True, slots=True)
class PoseCandidate:
    pose_id: str
    transform: RigidTransform
    normal_offset: float
    tilt_x_degrees: float
    tilt_y_degrees: float
    axial_rotation_degrees: float


class RigidBodyGridSampler:
    """Generate local perturbations in fixed z-normal/x-y-tilt convention without randomness."""

    def __init__(self, config: PoseGridConfig | None = None) -> None:
        self.config = config or PoseGridConfig()

    @staticmethod
    def _local_transform(
        normal_offset: float,
        tilt_x: float,
        tilt_y: float,
        axial: float,
    ) -> RigidTransform:
        rotate_x = Matrix3.from_axis_angle(Vector3(1.0, 0.0, 0.0), tilt_x)
        rotate_y = Matrix3.from_axis_angle(Vector3(0.0, 1.0, 0.0), tilt_y)
        rotate_z = Matrix3.from_axis_angle(Vector3(0.0, 0.0, 1.0), axial)
        rotation = rotate_z.multiply(rotate_y).multiply(rotate_x)
        return RigidTransform(rotation, Vector3(0.0, 0.0, normal_offset))

    def sample(self, base_transform: RigidTransform) -> tuple[PoseCandidate, ...]:
        by_id: dict[str, PoseCandidate] = {}
        for normal_offset in self.config.normal_offsets:
            for tilt_x in self.config.tilt_x_degrees:
                for tilt_y in self.config.tilt_y_degrees:
                    for axial in self.config.axial_rotations_degrees:
                        transform = base_transform.compose(
                            self._local_transform(normal_offset, tilt_x, tilt_y, axial)
                        )
                        pose_id = transform.pose_id()
                        by_id.setdefault(pose_id, PoseCandidate(
                            pose_id=pose_id,
                            transform=transform,
                            normal_offset=normal_offset,
                            tilt_x_degrees=tilt_x,
                            tilt_y_degrees=tilt_y,
                            axial_rotation_degrees=axial,
                        ))
        return tuple(by_id[key] for key in sorted(by_id))
