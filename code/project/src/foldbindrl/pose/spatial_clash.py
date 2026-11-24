"""Dependency-light spatial hash for scaffold-backbone versus receptor-heavy-atom checks."""

from __future__ import annotations

import math
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure
from foldbindrl.interaction_field.geometry import Vector3


class SpatialClashError(ValueError):
    """Atom extraction or spatial-index configuration is invalid."""


@dataclass(frozen=True, slots=True)
class SpatialClashMetrics:
    minimum_distance: float
    hard_clash_pair_count: int
    contacting_scaffold_atom_count: int
    scaffold_atom_count: int
    receptor_atom_count: int


def extract_atom_positions(
    structure: LoadedStructure,
    *,
    chain_id: str,
    atom_names: frozenset[str] | None = None,
    heavy_only: bool = True,
) -> tuple[Vector3, ...]:
    if chain_id not in structure.chain_ids:
        raise SpatialClashError(f"chain not found for atom extraction: {chain_id!r}")
    result: list[Vector3] = []
    for atom in structure.first_model[chain_id].get_atoms():
        name = str(atom.name).strip().upper()
        element = str(getattr(atom, "element", "")).strip().upper()
        if atom_names is not None and name not in atom_names:
            continue
        if heavy_only and (element == "H" or (not element and name.startswith("H"))):
            continue
        coordinate = atom.coord
        result.append(Vector3(*(float(value) for value in coordinate)))
    if not result:
        raise SpatialClashError(f"no eligible atoms found in chain {chain_id!r}")
    return tuple(result)


class SpatialAtomIndex:
    """Uniform-grid neighbor index; deterministic and sufficient for coarse admission."""

    def __init__(self, positions: tuple[Vector3, ...], *, cell_size: float) -> None:
        if not positions:
            raise SpatialClashError("receptor atom index must not be empty")
        if cell_size <= 0.0 or not math.isfinite(cell_size):
            raise SpatialClashError("cell_size must be positive and finite")
        self.positions = positions
        self.cell_size = cell_size
        cells: dict[tuple[int, int, int], list[Vector3]] = {}
        for point in positions:
            cells.setdefault(self._key(point), []).append(point)
        self._cells = {key: tuple(values) for key, values in cells.items()}

    def _key(self, point: Vector3) -> tuple[int, int, int]:
        return tuple(math.floor(value / self.cell_size) for value in point.as_tuple())  # type: ignore[return-value]

    def neighbors(self, point: Vector3, radius: float) -> tuple[Vector3, ...]:
        if radius <= 0.0:
            raise SpatialClashError("query radius must be positive")
        center = self._key(point)
        reach = math.ceil(radius / self.cell_size)
        result: list[Vector3] = []
        for x in range(center[0] - reach, center[0] + reach + 1):
            for y in range(center[1] - reach, center[1] + reach + 1):
                for z in range(center[2] - reach, center[2] + reach + 1):
                    result.extend(self._cells.get((x, y, z), ()))
        return tuple(result)

    def measure(
        self,
        scaffold_positions: tuple[Vector3, ...],
        *,
        hard_clash_distance: float,
        contact_distance: float,
    ) -> SpatialClashMetrics:
        if not scaffold_positions:
            raise SpatialClashError("scaffold positions must not be empty")
        if not 0.0 < hard_clash_distance < contact_distance:
            raise SpatialClashError("require 0 < hard_clash_distance < contact_distance")
        minimum = math.inf
        hard_pairs = 0
        contacting_atoms = 0
        for scaffold_atom in scaffold_positions:
            atom_contact = False
            for receptor_atom in self.neighbors(scaffold_atom, contact_distance):
                distance = scaffold_atom.distance_to(receptor_atom)
                minimum = min(minimum, distance)
                if distance < hard_clash_distance:
                    hard_pairs += 1
                if distance <= contact_distance:
                    atom_contact = True
            contacting_atoms += int(atom_contact)
        if math.isinf(minimum):
            minimum = min(
                scaffold_atom.distance_to(receptor_atom)
                for scaffold_atom in scaffold_positions
                for receptor_atom in self.positions
            )
        return SpatialClashMetrics(
            minimum_distance=minimum,
            hard_clash_pair_count=hard_pairs,
            contacting_scaffold_atom_count=contacting_atoms,
            scaffold_atom_count=len(scaffold_positions),
            receptor_atom_count=len(self.positions),
        )
