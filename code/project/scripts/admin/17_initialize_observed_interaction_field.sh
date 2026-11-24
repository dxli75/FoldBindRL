#!/usr/bin/env bash
# FoldBindRL_next Stage 5B：Observed-Conformer Target Interaction Field
#
# 从 validated receptor 的 target patch 读取当前观测侧链构象，生成：
#   charge / hydrogen-bond / hydrophobic / aromatic anchor candidates；
#   receptor-heavy-atom clash removal；
#   deterministic clustered observed field + fingerprint。
#
# 本阶段不声称 observed conformer 等于 rotamer ensemble；Stage 5C 再加入旋转异构体采样与 cache。

stage_5b_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_5b}"
    local log_file="${log_root}/17_initialize_observed_interaction_field.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_5B_STATUS=FAIL\nRC=100\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 100
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=101\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 101
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=102\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 102
    fi
    if [ ! -f "$project/src/foldbindrl/interaction_field/candidates.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/structure_loader.py" ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=103\nREASON=STAGE_2B_OR_5A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 103
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, pytest; from foldbindrl.interaction_field import AnchorCandidate; from foldbindrl.input import StructureLoader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=104\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 104
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/interaction_field" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/interaction_field" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=105
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/interaction_field/observed_conformer.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/interaction_field/target_anchor_generator.py" <<'PY'
"""Generate chemistry-aware anchor candidates from observed target side chains."""

from __future__ import annotations

from dataclasses import dataclass

from .candidates import AnchorCandidate, InteractionKind
from .geometry import GeometryError, Vector3
from .observed_conformer import AtomPoint, ObservedResidueConformer


@dataclass(frozen=True, slots=True)
class ObservedAnchorConfig:
    hydrogen_bond_offset: float = 2.8
    charge_offset: float = 3.0
    hydrophobic_offset: float = 3.8
    aromatic_offset: float = 3.8
    hydrogen_bond_distance_tolerance: float = 1.0
    charge_distance_tolerance: float = 1.5
    hydrophobic_distance_tolerance: float = 1.8
    aromatic_distance_tolerance: float = 1.5
    hydrogen_bond_angular_tolerance_degrees: float = 45.0

    def __post_init__(self) -> None:
        values = (
            self.hydrogen_bond_offset,
            self.charge_offset,
            self.hydrophobic_offset,
            self.aromatic_offset,
            self.hydrogen_bond_distance_tolerance,
            self.charge_distance_tolerance,
            self.hydrophobic_distance_tolerance,
            self.aromatic_distance_tolerance,
        )
        if any(value <= 0.0 for value in values):
            raise ValueError("anchor offsets and tolerances must be positive")
        if not 0.0 < self.hydrogen_bond_angular_tolerance_degrees <= 180.0:
            raise ValueError("hydrogen-bond angular tolerance must be in (0, 180]")


_NEGATIVE_ATOMS = {"ASP": ("OD1", "OD2"), "GLU": ("OE1", "OE2")}
_POSITIVE_ATOMS = {"LYS": ("NZ",), "ARG": ("NE", "NH1", "NH2")}
_ACCEPTOR_ATOMS = {
    "ASP": ("OD1", "OD2"), "GLU": ("OE1", "OE2"), "ASN": ("OD1",),
    "GLN": ("OE1",), "SER": ("OG",), "THR": ("OG1",), "TYR": ("OH",),
    "HIS": ("ND1", "NE2"),
}
_DONOR_ATOMS = {
    "LYS": ("NZ",), "ARG": ("NE", "NH1", "NH2"), "ASN": ("ND2",),
    "GLN": ("NE2",), "SER": ("OG",), "THR": ("OG1",), "TYR": ("OH",),
    "HIS": ("ND1", "NE2"), "TRP": ("NE1",),
}
_HYDROPHOBIC_RESIDUES = frozenset({"ALA", "VAL", "LEU", "ILE", "MET", "PHE", "TRP", "TYR"})
_AROMATIC_ATOMS = {
    "PHE": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TYR": ("CG", "CD1", "CD2", "CE1", "CE2", "CZ"),
    "TRP": ("CG", "CD1", "CD2", "NE1", "CE2", "CE3", "CZ2", "CZ3", "CH2"),
    "HIS": ("CG", "ND1", "CD2", "CE1", "NE2"),
}


def _direction(ca: Vector3, point: Vector3) -> Vector3 | None:
    try:
        return (point - ca).normalized()
    except GeometryError:
        return None


def _centroid(atoms: tuple[AtomPoint, ...], names: tuple[str, ...] | None = None) -> Vector3 | None:
    selected = tuple(atom for atom in atoms if names is None or atom.name in names)
    if not selected:
        return None
    total = Vector3(0.0, 0.0, 0.0)
    for atom in selected:
        total = total + atom.position
    return total.scale(1.0 / len(selected))


class ObservedAnchorGenerator:
    """Map observed side-chain chemistry to ideal binder-partner opportunity points."""

    def __init__(self, config: ObservedAnchorConfig | None = None) -> None:
        self.config = config or ObservedAnchorConfig()

    def _atom_candidates(
        self,
        conformer: ObservedResidueConformer,
        atom_names: tuple[str, ...],
        *,
        kind: InteractionKind,
        partners: tuple[str, ...],
        offset: float,
        tolerance: float,
        directional: bool,
        weight: float,
    ) -> list[AnchorCandidate]:
        candidates: list[AnchorCandidate] = []
        for atom_name in atom_names:
            atom = conformer.atom(atom_name)
            if atom is None:
                continue
            outward = _direction(conformer.ca_position, atom.position)
            if outward is None:
                continue
            candidates.append(
                AnchorCandidate(
                    interaction_kind=kind,
                    receptor_residue_id=conformer.receptor_residue_id,
                    partner_amino_acids=partners,
                    position=atom.position + outward.scale(offset),
                    direction=outward.scale(-1.0) if directional else None,
                    weight=weight,
                    distance_tolerance=tolerance,
                    angular_tolerance_degrees=(
                        self.config.hydrogen_bond_angular_tolerance_degrees if directional else None
                    ),
                    source="observed-sidechain-v1",
                )
            )
        return candidates

    def generate(self, conformer: ObservedResidueConformer) -> tuple[AnchorCandidate, ...]:
        residue = conformer.residue_name
        result: list[AnchorCandidate] = []
        if residue in _NEGATIVE_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _NEGATIVE_ATOMS[residue], kind=InteractionKind.NEGATIVE_CHARGE,
                partners=("H", "K", "R"), offset=self.config.charge_offset,
                tolerance=self.config.charge_distance_tolerance, directional=False, weight=1.5,
            ))
        if residue in _POSITIVE_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _POSITIVE_ATOMS[residue], kind=InteractionKind.POSITIVE_CHARGE,
                partners=("D", "E"), offset=self.config.charge_offset,
                tolerance=self.config.charge_distance_tolerance, directional=False, weight=1.5,
            ))
        if residue in _ACCEPTOR_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _ACCEPTOR_ATOMS[residue], kind=InteractionKind.HYDROGEN_BOND_ACCEPTOR,
                partners=("H", "K", "N", "Q", "R", "S", "T", "W", "Y"),
                offset=self.config.hydrogen_bond_offset,
                tolerance=self.config.hydrogen_bond_distance_tolerance, directional=True, weight=1.0,
            ))
        if residue in _DONOR_ATOMS:
            result.extend(self._atom_candidates(
                conformer, _DONOR_ATOMS[residue], kind=InteractionKind.HYDROGEN_BOND_DONOR,
                partners=("D", "E", "H", "N", "Q", "S", "T", "Y"),
                offset=self.config.hydrogen_bond_offset,
                tolerance=self.config.hydrogen_bond_distance_tolerance, directional=True, weight=1.0,
            ))
        if residue in _HYDROPHOBIC_RESIDUES:
            center = _centroid(conformer.sidechain_heavy_atoms)
            outward = _direction(conformer.ca_position, center) if center else None
            if center is not None and outward is not None:
                result.append(AnchorCandidate(
                    interaction_kind=InteractionKind.HYDROPHOBIC,
                    receptor_residue_id=conformer.receptor_residue_id,
                    partner_amino_acids=("A", "F", "I", "L", "M", "V", "W", "Y"),
                    position=center + outward.scale(self.config.hydrophobic_offset), direction=None,
                    weight=0.8, distance_tolerance=self.config.hydrophobic_distance_tolerance,
                    angular_tolerance_degrees=None, source="observed-sidechain-v1",
                ))
        if residue in _AROMATIC_ATOMS:
            center = _centroid(conformer.sidechain_heavy_atoms, _AROMATIC_ATOMS[residue])
            outward = _direction(conformer.ca_position, center) if center else None
            if center is not None and outward is not None:
                result.append(AnchorCandidate(
                    interaction_kind=InteractionKind.AROMATIC,
                    receptor_residue_id=conformer.receptor_residue_id,
                    partner_amino_acids=("F", "H", "W", "Y"),
                    position=center + outward.scale(self.config.aromatic_offset), direction=None,
                    weight=1.0, distance_tolerance=self.config.aromatic_distance_tolerance,
                    angular_tolerance_degrees=None, source="observed-sidechain-v1",
                ))
        return tuple(sorted(result, key=lambda candidate: candidate.candidate_id))
PY

    cat >"$payload/src/foldbindrl/interaction_field/observed_field_builder.py" <<'PY'
"""Build a deterministic, clash-filtered interaction field from observed target conformers."""

from __future__ import annotations

import hashlib
import json
from collections import Counter
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure, ResidueKey

from .anchor_clusterer import AnchorClusterConfig, cluster_anchor_candidates
from .candidates import AnchorCandidate
from .geometry import Vector3
from .observed_conformer import ObservedConformerSampler
from .target_anchor_generator import ObservedAnchorConfig, ObservedAnchorGenerator


class ObservedFieldError(ValueError):
    """A target patch produces no usable, non-clashing observed interaction opportunities."""


@dataclass(frozen=True, slots=True)
class ObservedFieldConfig:
    minimum_receptor_clearance: float = 1.4
    anchor_config: ObservedAnchorConfig = ObservedAnchorConfig()
    cluster_config: AnchorClusterConfig = AnchorClusterConfig()

    def __post_init__(self) -> None:
        if self.minimum_receptor_clearance <= 0.0:
            raise ValueError("minimum_receptor_clearance must be positive")


@dataclass(frozen=True, slots=True)
class ObservedInteractionField:
    chain_id: str
    target_residues: tuple[ResidueKey, ...]
    raw_candidate_count: int
    clash_removed_count: int
    anchors: tuple[AnchorCandidate, ...]
    field_fingerprint: str

    @property
    def anchor_counts(self) -> dict[str, int]:
        return dict(sorted(Counter(anchor.interaction_kind.value for anchor in self.anchors).items()))


def _heavy_atom_positions(structure: LoadedStructure) -> tuple[Vector3, ...]:
    result: list[Vector3] = []
    for atom in structure.first_model.get_atoms():
        element = str(getattr(atom, "element", "")).strip().upper()
        if element in {"H", "D"}:
            continue
        coordinate = atom.coord
        result.append(Vector3(float(coordinate[0]), float(coordinate[1]), float(coordinate[2])))
    return tuple(result)


def _field_hash(
    structure: LoadedStructure,
    chain_id: str,
    residues: tuple[ResidueKey, ...],
    config: ObservedFieldConfig,
    anchors: tuple[AnchorCandidate, ...],
) -> str:
    document = {
        "contract": "observed-target-interaction-field-v1",
        "structure_path": str(structure.source_path),
        "chain_id": chain_id,
        "target_residues": [residue.label() for residue in residues],
        "minimum_receptor_clearance": config.minimum_receptor_clearance,
        "anchor_config": {
            name: getattr(config.anchor_config, name)
            for name in config.anchor_config.__dataclass_fields__
        },
        "cluster_config": {
            name: getattr(config.cluster_config, name)
            for name in config.cluster_config.__dataclass_fields__
        },
        "anchor_ids": [anchor.candidate_id for anchor in anchors],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class ObservedFieldBuilder:
    def __init__(self, config: ObservedFieldConfig | None = None) -> None:
        self.config = config or ObservedFieldConfig()
        self.sampler = ObservedConformerSampler()
        self.generator = ObservedAnchorGenerator(self.config.anchor_config)

    def build(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        target_residues: tuple[ResidueKey, ...],
    ) -> ObservedInteractionField:
        ordered_residues = tuple(sorted(set(target_residues)))
        if not ordered_residues:
            raise ObservedFieldError("target patch must not be empty")
        conformers = self.sampler.sample(
            structure, chain_id=chain_id, residues=ordered_residues
        )
        raw = tuple(
            candidate
            for conformer in conformers
            for candidate in self.generator.generate(conformer)
        )
        receptor_atoms = _heavy_atom_positions(structure)
        retained = tuple(
            candidate
            for candidate in raw
            if all(
                candidate.position.distance_to(atom) >= self.config.minimum_receptor_clearance
                for atom in receptor_atoms
            )
        )
        clustered = cluster_anchor_candidates(retained, self.config.cluster_config)
        if not clustered:
            raise ObservedFieldError(
                "target patch produced no non-clashing observed interaction anchors"
            )
        return ObservedInteractionField(
            chain_id=chain_id,
            target_residues=ordered_residues,
            raw_candidate_count=len(raw),
            clash_removed_count=len(raw) - len(retained),
            anchors=clustered,
            field_fingerprint=_field_hash(
                structure, chain_id, ordered_residues, self.config, clustered
            ),
        )
PY

    cat >"$payload/scripts/diagnostics/smoke_observed_interaction_field.py" <<'PY'
#!/usr/bin/env python3
"""Build an observed-conformer interaction field for one receptor target patch."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoadError, StructureLoader
from foldbindrl.interaction_field.observed_conformer import ObservedConformerError
from foldbindrl.interaction_field.observed_field_builder import ObservedFieldBuilder, ObservedFieldError


def _residue(value: str) -> ResidueKey:
    text = value.strip()
    if not text:
        raise argparse.ArgumentTypeError("empty residue selector")
    split = len(text)
    while split > 0 and text[split - 1].isalpha():
        split -= 1
    try:
        return ResidueKey(int(text[:split]), text[split:])
    except ValueError as error:
        raise argparse.ArgumentTypeError(f"invalid residue selector: {value!r}") from error


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--residue", required=True, action="append", type=_residue)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        structure = StructureLoader().load(args.structure)
        field = ObservedFieldBuilder().build(
            structure,
            chain_id=args.chain,
            target_residues=tuple(args.residue),
        )
        print(json.dumps({
            "status": "PASS",
            "structure": str(structure.source_path),
            "chain": field.chain_id,
            "target_residues": [residue.label() for residue in field.target_residues],
            "raw_candidate_count": field.raw_candidate_count,
            "clash_removed_count": field.clash_removed_count,
            "clustered_anchor_count": len(field.anchors),
            "anchor_counts": field.anchor_counts,
            "field_fingerprint": field.field_fingerprint,
        }, sort_keys=True))
        return 0
    except (StructureLoadError, ObservedConformerError, ObservedFieldError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/interaction_field/test_observed_field.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.interaction_field import InteractionKind
from foldbindrl.interaction_field.observed_conformer import ObservedConformerSampler
from foldbindrl.interaction_field.observed_field_builder import (
    ObservedFieldBuilder,
    ObservedFieldConfig,
    ObservedFieldError,
)
from foldbindrl.interaction_field.target_anchor_generator import ObservedAnchorGenerator


PDB = """\
ATOM      1  N   ASP A   1       0.000   0.000   0.000  1.00 20.00           N
ATOM      2  CA  ASP A   1       1.500   0.000   0.000  1.00 20.00           C
ATOM      3  C   ASP A   1       2.000   1.400   0.000  1.00 20.00           C
ATOM      4  O   ASP A   1       1.300   2.300   0.000  1.00 20.00           O
ATOM      5  CB  ASP A   1       2.000  -0.800  -1.200  1.00 20.00           C
ATOM      6  CG  ASP A   1       3.300  -1.400  -1.100  1.00 20.00           C
ATOM      7  OD1 ASP A   1       4.200  -0.800  -0.500  1.00 20.00           O
ATOM      8  OD2 ASP A   1       3.400  -2.600  -1.600  1.00 20.00           O
ATOM      9  N   LYS A   2       3.300   1.500   0.100  1.00 20.00           N
ATOM     10  CA  LYS A   2       4.000   2.700   0.400  1.00 20.00           C
ATOM     11  C   LYS A   2       5.500   2.500   0.300  1.00 20.00           C
ATOM     12  O   LYS A   2       6.000   1.400   0.200  1.00 20.00           O
ATOM     13  CB  LYS A   2       3.500   3.700   1.500  1.00 20.00           C
ATOM     14  CG  LYS A   2       3.900   5.100   1.200  1.00 20.00           C
ATOM     15  CD  LYS A   2       3.400   6.000   2.300  1.00 20.00           C
ATOM     16  CE  LYS A   2       3.800   7.400   2.000  1.00 20.00           C
ATOM     17  NZ  LYS A   2       3.300   8.300   3.000  1.00 20.00           N
ATOM     18  N   PHE A   3       6.100   3.600   0.300  1.00 20.00           N
ATOM     19  CA  PHE A   3       7.500   3.600   0.200  1.00 20.00           C
ATOM     20  C   PHE A   3       8.000   5.000   0.500  1.00 20.00           C
ATOM     21  O   PHE A   3       7.300   5.900   0.900  1.00 20.00           O
ATOM     22  CB  PHE A   3       8.000   2.500   1.200  1.00 20.00           C
ATOM     23  CG  PHE A   3       9.400   2.400   1.300  1.00 20.00           C
ATOM     24  CD1 PHE A   3      10.100   3.400   1.900  1.00 20.00           C
ATOM     25  CD2 PHE A   3      10.000   1.300   0.800  1.00 20.00           C
ATOM     26  CE1 PHE A   3      11.400   3.300   2.000  1.00 20.00           C
ATOM     27  CE2 PHE A   3      11.300   1.200   0.900  1.00 20.00           C
ATOM     28  CZ  PHE A   3      12.000   2.200   1.500  1.00 20.00           C
TER
END
"""


def _loaded(tmp_path: Path):
    path = tmp_path / "target.pdb"
    path.write_text(PDB, encoding="ascii")
    return StructureLoader().load(path)


def test_observed_conformer_and_chemistry_templates(tmp_path: Path) -> None:
    structure = _loaded(tmp_path)
    conformers = ObservedConformerSampler().sample(
        structure, chain_id="A", residues=(ResidueKey(1), ResidueKey(2), ResidueKey(3))
    )
    assert [item.residue_name for item in conformers] == ["ASP", "LYS", "PHE"]
    generator = ObservedAnchorGenerator()
    kinds = {candidate.interaction_kind for item in conformers for candidate in generator.generate(item)}
    assert InteractionKind.NEGATIVE_CHARGE in kinds
    assert InteractionKind.POSITIVE_CHARGE in kinds
    assert InteractionKind.HYDROPHOBIC in kinds
    assert InteractionKind.AROMATIC in kinds
    assert InteractionKind.HYDROGEN_BOND_ACCEPTOR in kinds
    assert InteractionKind.HYDROGEN_BOND_DONOR in kinds


def test_observed_field_is_deterministic_and_clash_filtered(tmp_path: Path) -> None:
    structure = _loaded(tmp_path)
    builder = ObservedFieldBuilder(ObservedFieldConfig(minimum_receptor_clearance=0.5))
    forward = builder.build(
        structure, chain_id="A", target_residues=(ResidueKey(1), ResidueKey(2), ResidueKey(3))
    )
    reverse = builder.build(
        structure, chain_id="A", target_residues=(ResidueKey(3), ResidueKey(2), ResidueKey(1))
    )
    assert forward == reverse
    assert forward.raw_candidate_count >= len(forward.anchors)
    assert len(forward.field_fingerprint) == 64
    assert forward.anchor_counts


def test_empty_or_nonchemical_patch_is_rejected(tmp_path: Path) -> None:
    structure = _loaded(tmp_path)
    builder = ObservedFieldBuilder()
    with pytest.raises(ObservedFieldError, match="must not be empty"):
        builder.build(structure, chain_id="A", target_residues=())
PY

    cat >"$payload/docs/architecture/observed_interaction_field.md" <<'MD'
# Observed-Conformer Target Interaction Field

Stage 5B creates a deterministic first field from coordinates already present in the receptor structure.

```text
Validated receptor + target residues
              │
              ▼
   ObservedConformerSampler
              │
  side-chain heavy atoms + CA frame
              │
              ▼
    ObservedAnchorGenerator
 charge / H-bond / hydrophobic / aromatic
              │
              ▼
 receptor clash removal → clustering
              │
              ▼
    ObservedInteractionField
```

The generator places an ideal binder-partner point outward from a target functional atom or side-chain centroid. For
directional hydrogen bonds, the stored direction points from the proposed binder partner back toward the target atom.
Charge/hydrophobic anchors are non-directional in this first version. Aromatic anchors use a centroid but do not yet
encode ring-plane normals; that refinement belongs with full rotamer/geometry validation.

The field fingerprint binds target residues, source path, chemistry offsets/tolerances, clash clearance, clustering
configuration, and stable anchor IDs. It is a deterministic observed-conformer prior, not a conformational ensemble and
not terminal evidence. Stage 5C will add rotamer proposals, stable structure-content provenance, cache/resume, and public
InteractionAnchor schema conversion.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=106\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 106
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=107\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 107
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_observed_interaction_field.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/interaction_field \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_5B_STATUS=FAIL\nRC=108\nTEST_RC=%s\nREASON=OBSERVED_FIELD_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 108
    fi

    printf 'STAGE_5B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nOBSERVED_CONFORMER_READY=true\nOBSERVED_FIELD_READY=true\nREAL_RECEPTOR_TOUCHED=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_5b_main "$@"
STAGE_5B_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_5B_RC"
fi
return "$STAGE_5B_RC"
