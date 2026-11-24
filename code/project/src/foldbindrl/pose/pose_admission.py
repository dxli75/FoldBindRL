"""Hard geometric admission gate for placed scaffold poses."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .local_frame import LocalFrame
from .rigid_transform import RigidTransform
from .spatial_clash import SpatialAtomIndex, SpatialClashMetrics


@dataclass(frozen=True, slots=True)
class PoseAdmissionConfig:
    hard_clash_distance: float = 2.0
    contact_distance: float = 8.0
    minimum_contacting_scaffold_atoms: int = 5
    maximum_normal_angle_degrees: float = 25.0
    minimum_face_center_separation: float = 4.0
    maximum_face_center_separation: float = 25.0

    def __post_init__(self) -> None:
        if not 0.0 < self.hard_clash_distance < self.contact_distance:
            raise ValueError("require 0 < hard_clash_distance < contact_distance")
        if self.minimum_contacting_scaffold_atoms < 1:
            raise ValueError("minimum_contacting_scaffold_atoms must be positive")
        if not 0.0 < self.maximum_normal_angle_degrees < 90.0:
            raise ValueError("maximum_normal_angle_degrees must be in (0, 90)")
        if not 0.0 < self.minimum_face_center_separation < self.maximum_face_center_separation:
            raise ValueError("invalid face-center separation range")


@dataclass(frozen=True, slots=True)
class PoseAdmissionDecision:
    pose_id: str
    accepted: bool
    rejection_reasons: tuple[str, ...]
    clash_metrics: SpatialClashMetrics
    normal_angle_degrees: float
    face_center_separation: float
    decision_fingerprint: str


class PoseAdmissionGate:
    """Reject impossible geometry; acceptance is not an affinity or final-quality claim."""

    def __init__(
        self,
        receptor_index: SpatialAtomIndex,
        config: PoseAdmissionConfig | None = None,
    ) -> None:
        self.receptor_index = receptor_index
        self.config = config or PoseAdmissionConfig()

    def evaluate(
        self,
        *,
        pose_id: str,
        transform: RigidTransform,
        scaffold_backbone_positions: tuple[Vector3, ...],
        scaffold_face_origin: Vector3,
        scaffold_face_outward: Vector3,
        target_frame: LocalFrame,
    ) -> PoseAdmissionDecision:
        placed_atoms = tuple(transform.apply_position(point) for point in scaffold_backbone_positions)
        metrics = self.receptor_index.measure(
            placed_atoms,
            hard_clash_distance=self.config.hard_clash_distance,
            contact_distance=self.config.contact_distance,
        )
        placed_origin = transform.apply_position(scaffold_face_origin)
        placed_outward = transform.apply_direction(scaffold_face_outward)
        desired_outward = target_frame.z_axis.scale(-1.0)
        angle = placed_outward.angle_degrees(desired_outward)
        separation = (placed_origin - target_frame.origin).dot(target_frame.z_axis)
        reasons: list[str] = []
        if metrics.hard_clash_pair_count:
            reasons.append("HARD_BACKBONE_CLASH")
        if angle > self.config.maximum_normal_angle_degrees:
            reasons.append("ORIENTATION_OUT_OF_RANGE")
        if not (
            self.config.minimum_face_center_separation
            <= separation
            <= self.config.maximum_face_center_separation
        ):
            reasons.append("FACE_CENTER_SEPARATION_OUT_OF_RANGE")
        if metrics.contacting_scaffold_atom_count < self.config.minimum_contacting_scaffold_atoms:
            reasons.append("INSUFFICIENT_COARSE_CONTACT")
        document = {
            "contract": "pose-admission-decision-v1",
            "pose_id": pose_id,
            "config": {
                name: getattr(self.config, name) for name in self.config.__dataclass_fields__
            },
            "minimum_distance": metrics.minimum_distance,
            "hard_clash_pair_count": metrics.hard_clash_pair_count,
            "contacting_scaffold_atom_count": metrics.contacting_scaffold_atom_count,
            "normal_angle_degrees": angle,
            "face_center_separation": separation,
            "rejection_reasons": reasons,
        }
        fingerprint = hashlib.sha256(
            json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        ).hexdigest()
        return PoseAdmissionDecision(
            pose_id=pose_id,
            accepted=not reasons,
            rejection_reasons=tuple(reasons),
            clash_metrics=metrics,
            normal_angle_degrees=angle,
            face_center_separation=separation,
            decision_fingerprint=fingerprint,
        )
