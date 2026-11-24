"""Resolve immutable MCTS static geometry from hash-bound Stage 03 artifacts.

The resolver accepts either a generalized source-context identity or a derived
rotamer-verified context identity.  Every structure path, content digest, chain,
residue label, pose transform and interaction-field receptor is checked before a
context becomes resident.  No MCTS action or terminal value is created here.
"""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from pathlib import Path
from types import MappingProxyType
from typing import Any, Iterable, Mapping

from Bio.PDB.Polypeptide import is_aa
from Bio.PDB.vectors import calc_dihedral

from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose import Matrix3, RigidTransform

from .static_geometry import (
    BackboneFrame,
    HeavyAtomGeometry,
    StaticGeometryContext,
    StaticGeometryError,
    StaticGeometryRuntime,
    TargetAnchorGeometry,
)


def _load_structure(path: Path):
    """Load a structure after package initialization has completed.

    Importing through ``foldbindrl.input`` at module import time creates the
    cycle input -> runtime -> static_geometry_resolver -> input. The concrete
    submodule is intentionally resolved only at the I/O boundary.
    """
    from foldbindrl.input.structure_loader import StructureLoader

    return StructureLoader().load(path)


STATIC_GEOMETRY_RESOLVER_CONTRACT = "stage03-static-geometry-resolver-v1"
GENERALIZED_CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"
VERIFIED_CONTEXT_CONTRACT = "rotamer-verified-mcts-context-collection-v1"


class StaticGeometryResolutionError(StaticGeometryError):
    """A Stage 03 artifact or structure cannot prove the requested geometry."""


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _load_json(path: str | Path, label: str) -> tuple[Path, Mapping[str, Any]]:
    source = Path(path).expanduser().resolve(strict=False)
    if not source.is_file():
        raise StaticGeometryResolutionError(f"{label} does not exist: {source}")
    try:
        document = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise StaticGeometryResolutionError(f"cannot read {label}: {error}") from error
    if not isinstance(document, dict):
        raise StaticGeometryResolutionError(f"{label} must contain one JSON object")
    if len(source.stem) == 64 and _sha256_file(source) != source.stem:
        raise StaticGeometryResolutionError(f"{label} filename/content SHA256 differs")
    return source, document


def _safe_child(root: Path, relative: object) -> Path:
    value = Path(str(relative))
    if value.is_absolute():
        raise StaticGeometryResolutionError("scaffold relative_path must not be absolute")
    candidate = (root / value).resolve(strict=False)
    try:
        safe = candidate.is_relative_to(root)
    except AttributeError:  # pragma: no cover - Python < 3.9 compatibility
        safe = str(candidate).startswith(str(root))
    if not safe or not candidate.is_file():
        raise StaticGeometryResolutionError("scaffold path escapes root or does not exist")
    return candidate


def _residue_label(residue: Any) -> str:
    return f"{int(residue.id[1])}{str(residue.id[2]).strip()}"


def _polymer_residues(chain: Any) -> list[Any]:
    return [
        residue for residue in chain
        if str(residue.id[0]).strip() in {"", " "}
        and is_aa(residue, standard=False)
        and all(atom in residue for atom in ("N", "CA", "C"))
    ]


def _element(atom: Any) -> str:
    value = str(getattr(atom, "element", "") or "").strip().upper()
    if not value:
        value = str(atom.get_name()).strip()[0].upper()
    return value


def _transform_xyz(transform: RigidTransform, xyz: Iterable[float]) -> tuple[float, float, float]:
    return transform.apply_position(Vector3(*(float(value) for value in xyz))).as_tuple()


def _torsions(residues: list[Any], index: int) -> tuple[float | None, float | None]:
    phi = psi = None
    current = residues[index]
    if index > 0:
        phi = math.degrees(float(calc_dihedral(
            residues[index - 1]["C"].get_vector(), current["N"].get_vector(),
            current["CA"].get_vector(), current["C"].get_vector(),
        )))
    if index + 1 < len(residues):
        psi = math.degrees(float(calc_dihedral(
            current["N"].get_vector(), current["CA"].get_vector(),
            current["C"].get_vector(), residues[index + 1]["N"].get_vector(),
        )))
    return phi, psi


@dataclass(frozen=True, slots=True)
class ResidueStaticGeometry:
    position: int
    residue_label: str
    phi_degrees: float | None
    psi_degrees: float | None


@dataclass(frozen=True, slots=True)
class ResolvedStaticGeometry:
    """F1 context plus the full transformed scaffold backbone needed by F3."""

    context: StaticGeometryContext
    source_context_id: str
    scaffold_chain_id: str
    receptor_chain_id: str
    scaffold_backbone_atoms: tuple[HeavyAtomGeometry, ...]
    residues: tuple[ResidueStaticGeometry, ...]

    def __post_init__(self) -> None:
        if len(self.residues) != len(self.context.scaffold_backbone):
            raise StaticGeometryResolutionError("resolved residue/frame inventories differ")
        if not self.scaffold_backbone_atoms:
            raise StaticGeometryResolutionError("resolved scaffold backbone atoms are empty")


class StaticGeometryResolver:
    """Run-scoped, deterministic Stage 03 artifact resolver.

    `resolve()` returns the Stage 117F1 public contract. `resolve_bundle()` additionally
    returns O atoms and backbone torsions needed by the future on-demand provider.
    """

    def __init__(
        self,
        *,
        project_root: str | Path,
        context_artifact: str | Path,
        field_artifact: str | Path,
        scaffold_root: str | Path,
        verified_context_artifact: str | Path | None = None,
        receptor_path: str | Path | None = None,
    ) -> None:
        self.project_root = Path(project_root).expanduser().resolve(strict=False)
        if not (self.project_root / "pyproject.toml").is_file():
            raise StaticGeometryResolutionError("project root is invalid")

        self.context_path, context_doc = _load_json(context_artifact, "context artifact")
        if context_doc.get("contract") != GENERALIZED_CONTEXT_CONTRACT:
            raise StaticGeometryResolutionError("unsupported generalized context contract")
        self._context_doc = context_doc
        contexts = context_doc.get("contexts")
        scaffolds = context_doc.get("scaffolds")
        if not isinstance(contexts, list) or not isinstance(scaffolds, list):
            raise StaticGeometryResolutionError("generalized context inventories are absent")
        self._contexts = MappingProxyType({str(value["context_id"]): value for value in contexts})
        self._scaffolds = MappingProxyType({str(value["scaffold_static_id"]): value for value in scaffolds})
        if len(self._contexts) != len(contexts) or len(self._scaffolds) != len(scaffolds):
            raise StaticGeometryResolutionError("generalized context identities are duplicated")

        self._verified: Mapping[str, Mapping[str, Any]] = MappingProxyType({})
        if verified_context_artifact is not None:
            _, verified_doc = _load_json(verified_context_artifact, "verified-context artifact")
            if verified_doc.get("contract") != VERIFIED_CONTEXT_CONTRACT:
                raise StaticGeometryResolutionError("unsupported verified-context contract")
            if verified_doc.get("source_context_artifact_sha256") != self.context_path.stem:
                raise StaticGeometryResolutionError("verified/source context artifact provenance differs")
            verified = verified_doc.get("contexts")
            if not isinstance(verified, list):
                raise StaticGeometryResolutionError("verified context inventory is absent")
            mapped = {str(value["context_id"]): value for value in verified}
            if len(mapped) != len(verified):
                raise StaticGeometryResolutionError("verified context identities are duplicated")
            self._verified = MappingProxyType(mapped)

        self.scaffold_root = Path(scaffold_root).expanduser().resolve(strict=False)
        if not self.scaffold_root.is_dir():
            raise StaticGeometryResolutionError("scaffold root does not exist")

        field_path = Path(field_artifact).expanduser().resolve(strict=False)
        if not field_path.is_file() or len(field_path.stem) != 64:
            raise StaticGeometryResolutionError("field artifact path is invalid")
        self.field = FieldCache(field_path.parent).load(field_path.stem)
        if context_doc.get("receptor_sha256") != self.field.receptor_sha256:
            raise StaticGeometryResolutionError("context/field receptor SHA256 differs")
        field_source = Path(self.field.receptor_path).expanduser().resolve(strict=False)
        self.receptor_path = (
            Path(receptor_path).expanduser().resolve(strict=False)
            if receptor_path is not None else field_source
        )
        if not self.receptor_path.is_file() or _sha256_file(self.receptor_path) != self.field.receptor_sha256:
            raise StaticGeometryResolutionError("receptor path/content differs from interaction field")

        loaded_receptor = _load_structure(self.receptor_path)
        if self.field.chain_id not in loaded_receptor.chain_ids:
            raise StaticGeometryResolutionError("interaction-field receptor chain is absent")
        receptor_atoms = []
        for atom in loaded_receptor.first_model.get_atoms():
            element = _element(atom)
            if element in {"H", "D"}:
                continue
            residue = atom.get_parent()
            chain = residue.get_parent()
            receptor_atoms.append(HeavyAtomGeometry(
                str(chain.id), _residue_label(residue), str(atom.get_name()), element,
                tuple(float(value) for value in atom.coord),
            ))
        if not receptor_atoms:
            raise StaticGeometryResolutionError("receptor has no heavy atoms")
        self._receptor_atoms = tuple(receptor_atoms)
        self._anchors = tuple(TargetAnchorGeometry(
            str(anchor.candidate_id), str(anchor.interaction_kind.value),
            anchor.position.as_tuple(),
            anchor.direction.as_tuple() if anchor.direction is not None else None,
        ) for anchor in self.field.anchors)
        if not self._anchors:
            raise StaticGeometryResolutionError("interaction field has no anchors")
        self._bundles: dict[str, ResolvedStaticGeometry] = {}

    @property
    def contract(self) -> str:
        return STATIC_GEOMETRY_RESOLVER_CONTRACT

    @property
    def available_context_ids(self) -> tuple[str, ...]:
        return tuple(sorted(set(self._contexts) | set(self._verified)))

    @property
    def cached_context_count(self) -> int:
        return len(self._bundles)

    def _source(self, requested_context_id: str) -> tuple[str, Mapping[str, Any], Mapping[str, Any] | None]:
        if requested_context_id in self._contexts:
            return requested_context_id, self._contexts[requested_context_id], None
        derived = self._verified.get(requested_context_id)
        if derived is None:
            raise StaticGeometryResolutionError("requested context identity is unavailable")
        source_id = str(derived.get("source_context_id", ""))
        source = self._contexts.get(source_id)
        if source is None:
            raise StaticGeometryResolutionError("verified context source identity is unavailable")
        for key in ("scaffold_static_id", "scaffold_id", "pose_id"):
            if str(derived.get(key)) != str(source.get(key)):
                raise StaticGeometryResolutionError(f"verified/source {key} differs")
        return source_id, source, derived

    def resolve_bundle(self, context_id: str) -> ResolvedStaticGeometry:
        requested = str(context_id)
        incumbent = self._bundles.get(requested)
        if incumbent is not None:
            return incumbent
        source_id, source, _ = self._source(requested)
        static_id = str(source.get("scaffold_static_id", ""))
        static = self._scaffolds.get(static_id)
        if static is None:
            raise StaticGeometryResolutionError("context scaffold-static identity is unavailable")
        if str(source.get("scaffold_id")) != str(static.get("scaffold_id")):
            raise StaticGeometryResolutionError("context/static scaffold identity differs")

        scaffold_path = _safe_child(self.scaffold_root, static.get("relative_path"))
        scaffold_sha = _sha256_file(scaffold_path)
        if scaffold_sha != str(static.get("structure_sha256")):
            raise StaticGeometryResolutionError("scaffold content SHA256 differs")
        loaded = _load_structure(scaffold_path)
        chain_id = str(static.get("chain_id", ""))
        if chain_id not in loaded.chain_ids:
            raise StaticGeometryResolutionError("scaffold chain is absent")
        residues = _polymer_residues(loaded.first_model[chain_id])
        labels = [_residue_label(value) for value in residues]
        if labels != [str(value) for value in source.get("residue_labels", ())]:
            raise StaticGeometryResolutionError("context/scaffold residue labels differ")
        if str(static.get("sequence", "")) and len(str(static["sequence"])) != len(residues):
            raise StaticGeometryResolutionError("static scaffold sequence length differs")

        transform_doc = source.get("rigid_body_transform")
        if not isinstance(transform_doc, dict):
            raise StaticGeometryResolutionError("context rigid-body transform is absent")
        try:
            transform = RigidTransform(
                Matrix3(tuple(tuple(float(value) for value in row)
                              for row in transform_doc["rotation"])),
                Vector3(*(float(value) for value in transform_doc["translation"])),
            )
        except (KeyError, TypeError, ValueError) as error:
            raise StaticGeometryResolutionError(f"context rigid-body transform is invalid: {error}") from error

        frames = []
        backbone_atoms = []
        residue_geometry = []
        for index, residue in enumerate(residues):
            label = labels[index]
            frames.append(BackboneFrame(
                index, label,
                _transform_xyz(transform, residue["N"].coord),
                _transform_xyz(transform, residue["CA"].coord),
                _transform_xyz(transform, residue["C"].coord),
            ))
            phi, psi = _torsions(residues, index)
            residue_geometry.append(ResidueStaticGeometry(index, label, phi, psi))
            for atom_name in ("N", "CA", "C", "O"):
                if atom_name not in residue:
                    continue
                atom = residue[atom_name]
                backbone_atoms.append(HeavyAtomGeometry(
                    chain_id, label, atom_name, _element(atom),
                    _transform_xyz(transform, atom.coord),
                ))

        context = StaticGeometryContext.create(
            context_id=requested,
            scaffold_id=str(source["scaffold_id"]),
            pose_id=str(source["pose_id"]),
            receptor_sha256=self.field.receptor_sha256,
            scaffold_sha256=scaffold_sha,
            receptor_atoms=self._receptor_atoms,
            scaffold_backbone=frames,
            target_anchors=self._anchors,
        )
        result = ResolvedStaticGeometry(
            context=context,
            source_context_id=source_id,
            scaffold_chain_id=chain_id,
            receptor_chain_id=str(self.field.chain_id),
            scaffold_backbone_atoms=tuple(backbone_atoms),
            residues=tuple(residue_geometry),
        )
        self._bundles[requested] = result
        return result

    def resolve(self, context_id: str) -> StaticGeometryContext:
        return self.resolve_bundle(context_id).context

    def populate(
        self, runtime: StaticGeometryRuntime, context_ids: Iterable[str],
    ) -> tuple[StaticGeometryContext, ...]:
        values = tuple(self.resolve(value) for value in context_ids)
        for value in values:
            runtime.register(value)
        return values


__all__ = [
    "STATIC_GEOMETRY_RESOLVER_CONTRACT", "StaticGeometryResolutionError",
    "ResidueStaticGeometry", "ResolvedStaticGeometry", "StaticGeometryResolver",
]
