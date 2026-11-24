"""Validated right-handed local coordinate frame and world/local transforms."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform, RigidTransformError


def cross(left: Vector3, right: Vector3) -> Vector3:
    return Vector3(
        left.y * right.z - left.z * right.y,
        left.z * right.x - left.x * right.z,
        left.x * right.y - left.y * right.x,
    )


@dataclass(frozen=True, slots=True)
class LocalFrame:
    origin: Vector3
    x_axis: Vector3
    y_axis: Vector3
    z_axis: Vector3

    def __post_init__(self) -> None:
        x, y, z = self.x_axis.normalized(), self.y_axis.normalized(), self.z_axis.normalized()
        tolerance = 1e-6
        if any(abs(value) > tolerance for value in (x.dot(y), x.dot(z), y.dot(z))):
            raise RigidTransformError("local-frame axes must be mutually orthogonal")
        if cross(x, y).distance_to(z) > tolerance:
            raise RigidTransformError("local frame must be right-handed: x × y = z")
        object.__setattr__(self, "x_axis", x)
        object.__setattr__(self, "y_axis", y)
        object.__setattr__(self, "z_axis", z)

    def local_to_world(self) -> RigidTransform:
        """Create rotation whose columns are the world-space local axes."""
        rotation = Matrix3((
            (self.x_axis.x, self.y_axis.x, self.z_axis.x),
            (self.x_axis.y, self.y_axis.y, self.z_axis.y),
            (self.x_axis.z, self.y_axis.z, self.z_axis.z),
        ))
        return RigidTransform(rotation, self.origin)

    def world_to_local(self) -> RigidTransform:
        return self.local_to_world().inverse()

    def fingerprint(self, *, namespace: str, provenance: dict[str, object]) -> str:
        document = {
            "contract": "local-frame-v1",
            "namespace": namespace,
            "origin": self.origin.as_tuple(),
            "x_axis": self.x_axis.as_tuple(),
            "y_axis": self.y_axis.as_tuple(),
            "z_axis": self.z_axis.as_tuple(),
            "provenance": provenance,
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        return hashlib.sha256(payload).hexdigest()
