"""Dependency-light immutable 3D geometry primitives for interaction opportunities."""

from __future__ import annotations

import math
from dataclasses import dataclass


class GeometryError(ValueError):
    """A vector is non-finite, zero-length where direction is required, or invalid."""


@dataclass(frozen=True, order=True, slots=True)
class Vector3:
    x: float
    y: float
    z: float

    def __post_init__(self) -> None:
        if not all(math.isfinite(value) for value in (self.x, self.y, self.z)):
            raise GeometryError("Vector3 components must be finite")

    def __add__(self, other: "Vector3") -> "Vector3":
        return Vector3(self.x + other.x, self.y + other.y, self.z + other.z)

    def __sub__(self, other: "Vector3") -> "Vector3":
        return Vector3(self.x - other.x, self.y - other.y, self.z - other.z)

    def scale(self, factor: float) -> "Vector3":
        return Vector3(self.x * factor, self.y * factor, self.z * factor)

    def dot(self, other: "Vector3") -> float:
        return self.x * other.x + self.y * other.y + self.z * other.z

    def norm(self) -> float:
        return math.sqrt(self.dot(self))

    def normalized(self) -> "Vector3":
        length = self.norm()
        if length <= 1e-12:
            raise GeometryError("cannot normalize a zero-length vector")
        return self.scale(1.0 / length)

    def distance_to(self, other: "Vector3") -> float:
        return (self - other).norm()

    def angle_degrees(self, other: "Vector3") -> float:
        left, right = self.normalized(), other.normalized()
        cosine = max(-1.0, min(1.0, left.dot(right)))
        return math.degrees(math.acos(cosine))

    def as_tuple(self) -> tuple[float, float, float]:
        return (self.x, self.y, self.z)
