"""Validated proper rotations and rigid transforms for scaffold pose placement."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3


class RigidTransformError(ValueError):
    """Rotation is non-finite, non-orthonormal, reflective, or structurally invalid."""


@dataclass(frozen=True, slots=True)
class Matrix3:
    rows: tuple[tuple[float, float, float], tuple[float, float, float], tuple[float, float, float]]

    def __post_init__(self) -> None:
        if len(self.rows) != 3 or any(len(row) != 3 for row in self.rows):
            raise RigidTransformError("Matrix3 must be 3×3")
        if not all(math.isfinite(value) for row in self.rows for value in row):
            raise RigidTransformError("rotation matrix values must be finite")
        tolerance = 1e-6
        for left in range(3):
            for right in range(3):
                dot = sum(self.rows[left][index] * self.rows[right][index] for index in range(3))
                expected = 1.0 if left == right else 0.0
                if abs(dot - expected) > tolerance:
                    raise RigidTransformError("rotation matrix must be orthonormal")
        if abs(self.determinant() - 1.0) > tolerance:
            raise RigidTransformError("rotation matrix must have determinant +1")

    @classmethod
    def identity(cls) -> "Matrix3":
        return cls(((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)))

    @classmethod
    def from_axis_angle(cls, axis: Vector3, angle_degrees: float) -> "Matrix3":
        unit = axis.normalized()
        angle = math.radians(angle_degrees)
        cosine, sine, complement = math.cos(angle), math.sin(angle), 1.0 - math.cos(angle)
        x, y, z = unit.as_tuple()
        return cls((
            (
                cosine + x * x * complement,
                x * y * complement - z * sine,
                x * z * complement + y * sine,
            ),
            (
                y * x * complement + z * sine,
                cosine + y * y * complement,
                y * z * complement - x * sine,
            ),
            (
                z * x * complement - y * sine,
                z * y * complement + x * sine,
                cosine + z * z * complement,
            ),
        ))

    def determinant(self) -> float:
        a, b, c = self.rows
        return (
            a[0] * (b[1] * c[2] - b[2] * c[1])
            - a[1] * (b[0] * c[2] - b[2] * c[0])
            + a[2] * (b[0] * c[1] - b[1] * c[0])
        )

    def apply(self, vector: Vector3) -> Vector3:
        values = vector.as_tuple()
        return Vector3(*(sum(row[index] * values[index] for index in range(3)) for row in self.rows))

    def transpose(self) -> "Matrix3":
        return Matrix3(tuple(tuple(self.rows[row][column] for row in range(3)) for column in range(3)))  # type: ignore[arg-type]

    def multiply(self, other: "Matrix3") -> "Matrix3":
        return Matrix3(tuple(
            tuple(
                sum(self.rows[row][index] * other.rows[index][column] for index in range(3))
                for column in range(3)
            )
            for row in range(3)
        ))  # type: ignore[arg-type]


@dataclass(frozen=True, slots=True)
class RigidTransform:
    rotation: Matrix3
    translation: Vector3

    @classmethod
    def identity(cls) -> "RigidTransform":
        return cls(Matrix3.identity(), Vector3(0.0, 0.0, 0.0))

    def apply_position(self, position: Vector3) -> Vector3:
        return self.rotation.apply(position) + self.translation

    def apply_direction(self, direction: Vector3) -> Vector3:
        return self.rotation.apply(direction)

    def inverse(self) -> "RigidTransform":
        inverse_rotation = self.rotation.transpose()
        inverse_translation = inverse_rotation.apply(self.translation).scale(-1.0)
        return RigidTransform(inverse_rotation, inverse_translation)

    def compose(self, local: "RigidTransform") -> "RigidTransform":
        """Return self ∘ local: apply local first, then self."""
        return RigidTransform(
            rotation=self.rotation.multiply(local.rotation),
            translation=self.apply_position(local.translation),
        )

    def pose_id(self) -> str:
        document = {
            "contract": "rigid-transform-v1",
            "rotation": [[round(value, 12) for value in row] for row in self.rotation.rows],
            "translation": [round(value, 12) for value in self.translation.as_tuple()],
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        return hashlib.sha256(payload).hexdigest()
