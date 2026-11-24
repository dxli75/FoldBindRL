"""Extract immutable observed target side-chain conformers from a loaded structure."""

from __future__ import annotations

from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure, ResidueKey

from .geometry import Vector3


class ObservedConformerError(ValueError):
    """Requested chain/residue is absent or lacks coordinates required by the field builder."""


@dataclass(frozen=True, slots=True)
class AtomPoint:
    name: str
    element: str
    position: Vector3


@dataclass(frozen=True, slots=True)
class ObservedResidueConformer:
    chain_id: str
    residue_key: ResidueKey
    residue_name: str
    ca_position: Vector3
    sidechain_heavy_atoms: tuple[AtomPoint, ...]

    @property
    def receptor_residue_id(self) -> str:
        return f"{self.chain_id}:{self.residue_key.label()}:{self.residue_name}"

    def atom(self, name: str) -> AtomPoint | None:
        return next((atom for atom in self.sidechain_heavy_atoms if atom.name == name), None)


class ObservedConformerSampler:
    """Return current coordinate conformers without inventing unsampled rotamers."""

    _BACKBONE_ATOMS = frozenset({"N", "CA", "C", "O", "OXT"})

    def sample(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        residues: tuple[ResidueKey, ...],
    ) -> tuple[ObservedResidueConformer, ...]:
        if chain_id not in structure.chain_residues:
            raise ObservedConformerError(
                f"chain {chain_id!r} not found; available chains: {structure.chain_ids}"
            )
        chain = structure.first_model[chain_id]
        by_key = {
            ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()): residue
            for residue in chain
            if str(residue.id[0]).strip() in {"", " "}
        }
        conformers: list[ObservedResidueConformer] = []
        for key in residues:
            residue = by_key.get(key)
            if residue is None:
                raise ObservedConformerError(
                    f"target residue {chain_id}:{key.label()} is missing from loaded structure"
                )
            if "CA" not in residue:
                raise ObservedConformerError(f"target residue {chain_id}:{key.label()} lacks CA")
            ca = residue["CA"].coord
            atoms: list[AtomPoint] = []
            for atom in residue.get_atoms():
                name = str(atom.name).strip().upper()
                element = str(getattr(atom, "element", "")).strip().upper()
                if name in self._BACKBONE_ATOMS or element in {"H", "D"}:
                    continue
                coordinate = atom.coord
                atoms.append(
                    AtomPoint(
                        name=name,
                        element=element or name[0],
                        position=Vector3(float(coordinate[0]), float(coordinate[1]), float(coordinate[2])),
                    )
                )
            conformers.append(
                ObservedResidueConformer(
                    chain_id=chain_id,
                    residue_key=key,
                    residue_name=str(residue.resname).strip().upper(),
                    ca_position=Vector3(float(ca[0]), float(ca[1]), float(ca[2])),
                    sidechain_heavy_atoms=tuple(sorted(atoms, key=lambda atom: atom.name)),
                )
            )
        return tuple(conformers)
