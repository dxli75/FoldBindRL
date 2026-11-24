"""Immutable, run-scoped geometry contracts for on-demand MCTS packing.

This module owns no PDB/mmCIF parsing policy.  A later concrete resolver creates
``StaticGeometryContext`` values from already-audited FoldBindRL artifacts.
"""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from types import MappingProxyType
from typing import Iterable, Mapping, Sequence


STATIC_GEOMETRY_CONTEXT_CONTRACT = "static-geometry-context-v1"
STATIC_GEOMETRY_RUNTIME_CONTRACT = "run-scoped-static-geometry-runtime-v1"
Vector3 = tuple[float, float, float]


class StaticGeometryError(ValueError):
    """Raised when immutable geometry provenance or coordinates are invalid."""


def _vector3(value: Sequence[float], label: str) -> Vector3:
    if len(value) != 3:
        raise StaticGeometryError(f"{label} must contain exactly three coordinates")
    result = tuple(float(item) for item in value)
    if not all(math.isfinite(item) for item in result):
        raise StaticGeometryError(f"{label} contains a non-finite coordinate")
    return result  # type: ignore[return-value]


def _sha(value: object) -> str:
    payload = (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()
    return hashlib.sha256(payload).hexdigest()


def _digest(value: str, label: str) -> str:
    normalized = str(value).lower()
    if len(normalized) != 64 or any(char not in "0123456789abcdef" for char in normalized):
        raise StaticGeometryError(f"{label} must be a lowercase SHA256 digest")
    return normalized


@dataclass(frozen=True, slots=True)
class HeavyAtomGeometry:
    chain_id: str
    residue_label: str
    atom_name: str
    element: str
    xyz: Vector3

    def __post_init__(self) -> None:
        for value, label in (
            (self.chain_id, "chain_id"), (self.residue_label, "residue_label"),
            (self.atom_name, "atom_name"), (self.element, "element"),
        ):
            if not str(value).strip():
                raise StaticGeometryError(f"{label} must not be empty")
        object.__setattr__(self, "xyz", _vector3(self.xyz, "heavy-atom xyz"))


@dataclass(frozen=True, slots=True)
class BackboneFrame:
    position: int
    residue_label: str
    n_xyz: Vector3
    ca_xyz: Vector3
    c_xyz: Vector3

    def __post_init__(self) -> None:
        if isinstance(self.position, bool) or self.position < 0:
            raise StaticGeometryError("backbone position must be a non-negative integer")
        if not str(self.residue_label).strip():
            raise StaticGeometryError("backbone residue_label must not be empty")
        object.__setattr__(self, "n_xyz", _vector3(self.n_xyz, "N xyz"))
        object.__setattr__(self, "ca_xyz", _vector3(self.ca_xyz, "CA xyz"))
        object.__setattr__(self, "c_xyz", _vector3(self.c_xyz, "C xyz"))
        if self.n_xyz == self.ca_xyz or self.ca_xyz == self.c_xyz:
            raise StaticGeometryError("backbone N/CA/C coordinates are degenerate")


@dataclass(frozen=True, slots=True)
class TargetAnchorGeometry:
    anchor_id: str
    interaction_kind: str
    xyz: Vector3
    direction: Vector3 | None = None

    def __post_init__(self) -> None:
        if not str(self.anchor_id).strip() or not str(self.interaction_kind).strip():
            raise StaticGeometryError("target anchor identity and kind must not be empty")
        object.__setattr__(self, "xyz", _vector3(self.xyz, "target-anchor xyz"))
        if self.direction is not None:
            direction = _vector3(self.direction, "target-anchor direction")
            norm = math.sqrt(sum(value * value for value in direction))
            if norm <= 1e-12:
                raise StaticGeometryError("target-anchor direction must be non-zero")
            object.__setattr__(self, "direction", tuple(value / norm for value in direction))


@dataclass(frozen=True, slots=True)
class StaticGeometryContext:
    contract: str
    context_id: str
    scaffold_id: str
    pose_id: str
    receptor_sha256: str
    scaffold_sha256: str
    receptor_atoms: tuple[HeavyAtomGeometry, ...]
    scaffold_backbone: tuple[BackboneFrame, ...]
    target_anchors: tuple[TargetAnchorGeometry, ...]
    geometry_fingerprint: str

    @classmethod
    def create(
        cls, *, context_id: str, scaffold_id: str, pose_id: str,
        receptor_sha256: str, scaffold_sha256: str,
        receptor_atoms: Iterable[HeavyAtomGeometry],
        scaffold_backbone: Iterable[BackboneFrame],
        target_anchors: Iterable[TargetAnchorGeometry],
    ) -> "StaticGeometryContext":
        atoms = tuple(receptor_atoms)
        backbone = tuple(scaffold_backbone)
        anchors = tuple(target_anchors)
        if not all(str(value).strip() for value in (context_id, scaffold_id, pose_id)):
            raise StaticGeometryError("context, scaffold and pose identities must not be empty")
        if not atoms or not backbone or not anchors:
            raise StaticGeometryError("static geometry inventories must be non-empty")
        positions = [value.position for value in backbone]
        if positions != sorted(positions) or len(positions) != len(set(positions)):
            raise StaticGeometryError("backbone positions must be unique and sorted")
        receptor_digest = _digest(receptor_sha256, "receptor_sha256")
        scaffold_digest = _digest(scaffold_sha256, "scaffold_sha256")
        identity = {
            "contract": STATIC_GEOMETRY_CONTEXT_CONTRACT,
            "context_id": context_id, "scaffold_id": scaffold_id, "pose_id": pose_id,
            "receptor_sha256": receptor_digest, "scaffold_sha256": scaffold_digest,
            "receptor_atoms": [asdict(value) for value in atoms],
            "scaffold_backbone": [asdict(value) for value in backbone],
            "target_anchors": [asdict(value) for value in anchors],
        }
        return cls(
            STATIC_GEOMETRY_CONTEXT_CONTRACT, context_id, scaffold_id, pose_id,
            receptor_digest, scaffold_digest, atoms, backbone, anchors, _sha(identity),
        )

    def __post_init__(self) -> None:
        if self.contract != STATIC_GEOMETRY_CONTEXT_CONTRACT:
            raise StaticGeometryError("static geometry context contract differs")
        if len(self.geometry_fingerprint) != 64:
            raise StaticGeometryError("static geometry fingerprint is invalid")


class StaticGeometryRuntime:
    """One-run resident context cache; immutable entries, explicit close boundary."""

    def __init__(self, run_id: str) -> None:
        if not str(run_id).strip():
            raise StaticGeometryError("run_id must not be empty")
        self._run_id = str(run_id)
        self._contexts: dict[str, StaticGeometryContext] = {}
        self._closed = False

    @property
    def contract(self) -> str:
        return STATIC_GEOMETRY_RUNTIME_CONTRACT

    @property
    def run_id(self) -> str:
        return self._run_id

    @property
    def contexts(self) -> Mapping[str, StaticGeometryContext]:
        return MappingProxyType(self._contexts)

    @property
    def closed(self) -> bool:
        return self._closed

    def register(self, context: StaticGeometryContext) -> StaticGeometryContext:
        if self._closed:
            raise StaticGeometryError("static geometry runtime is closed")
        incumbent = self._contexts.get(context.context_id)
        if incumbent is not None and incumbent.geometry_fingerprint != context.geometry_fingerprint:
            raise StaticGeometryError("context_id collision with different static geometry")
        self._contexts.setdefault(context.context_id, context)
        return self._contexts[context.context_id]

    def require(self, context_id: str) -> StaticGeometryContext:
        if self._closed:
            raise StaticGeometryError("static geometry runtime is closed")
        try:
            return self._contexts[str(context_id)]
        except KeyError as error:
            raise StaticGeometryError("static geometry context is not resident") from error

    def close(self) -> None:
        self._contexts.clear()
        self._closed = True

    def __enter__(self) -> "StaticGeometryRuntime":
        if self._closed:
            raise StaticGeometryError("closed runtime cannot be re-entered")
        return self

    def __exit__(self, *_: object) -> None:
        self.close()


__all__ = [
    "STATIC_GEOMETRY_CONTEXT_CONTRACT", "STATIC_GEOMETRY_RUNTIME_CONTRACT",
    "HeavyAtomGeometry", "BackboneFrame", "TargetAnchorGeometry",
    "StaticGeometryContext", "StaticGeometryRuntime", "StaticGeometryError",
]
