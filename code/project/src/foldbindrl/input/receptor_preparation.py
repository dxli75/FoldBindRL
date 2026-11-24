"""Deterministic one-chain receptor normalization and target-patch derivation."""

from __future__ import annotations

import hashlib
import json
import math
import os
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Mapping

import yaml
from Bio.PDB.Polypeptide import is_aa

from .structure_loader import ResidueKey, StructureLoader
from .target_design_spec import BindingSiteMode, TargetDesignSpec


class ReceptorPreparationError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class PreparedTarget:
    target_id: str
    source_path: Path
    source_sha256: str
    normalized_path: Path
    normalized_sha256: str
    manifest_path: Path
    patch_path: Path
    receptor_chain: str
    source_patch_residues: tuple[str, ...]
    normalized_patch_residues: tuple[int, ...]
    normalized_residue_count: int
    spec_fingerprint: str
    written: bool


def _canonical(value: Mapping[str, object]) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def _sha_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _residue_label(residue) -> str:
    return ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()).label()


def _polymer_residues(chain) -> tuple[object, ...]:
    return tuple(
        residue for residue in chain
        if str(residue.id[0]).strip() in {"", " "} and is_aa(residue, standard=True)
    )


def _heavy_positions(residues: Iterable[object]) -> tuple[tuple[float, float, float], ...]:
    result = []
    for residue in residues:
        for atom in residue.get_atoms():
            element = str(getattr(atom, "element", "")).strip().upper()
            if element != "H" and not str(atom.get_name()).strip().upper().startswith("H"):
                result.append(tuple(float(value) for value in atom.coord))
    return tuple(result)


def _distance_squared(left, right) -> float:
    return sum((a - b) ** 2 for a, b in zip(left, right, strict=True))


def _select_atoms(residue) -> tuple[object, ...]:
    by_name: dict[str, list[object]] = {}
    unpacked = residue.get_unpacked_list() if hasattr(residue, "get_unpacked_list") else list(residue)
    for atom in unpacked:
        by_name.setdefault(str(atom.get_name()).strip(), []).append(atom)
    selected = []
    for name in sorted(by_name):
        values = by_name[name]
        values.sort(key=lambda atom: (
            0 if str(atom.get_altloc()).strip() == "" else 1 if str(atom.get_altloc()).strip() == "A" else 2,
            -float(atom.get_occupancy() or 0.0),
        ))
        selected.append(values[0])
    return tuple(selected)


def _normalized_pdb(chain) -> tuple[bytes, dict[str, int], int]:
    if len(str(chain.id)) != 1:
        raise ReceptorPreparationError("normalized PDB currently requires a one-character receptor chain ID")
    lines = []
    residue_map: dict[str, int] = {}
    atom_serial = 1
    residues = _polymer_residues(chain)
    for normalized_index, residue in enumerate(residues, start=1):
        source_label = _residue_label(residue)
        residue_map[source_label] = normalized_index
        atoms = _select_atoms(residue)
        if not any(str(atom.get_name()).strip() == "CA" for atom in atoms):
            raise ReceptorPreparationError(f"receptor residue lacks CA: {chain.id}:{source_label}")
        for atom in atoms:
            x, y, z = (float(value) for value in atom.coord)
            occupancy = float(atom.get_occupancy() if atom.get_occupancy() is not None else 1.0)
            bfactor = float(atom.get_bfactor() if atom.get_bfactor() is not None else 0.0)
            full_name = str(atom.get_fullname())[:4].rjust(4)
            element = str(getattr(atom, "element", "")).strip().upper()[:2]
            lines.append(
                f"ATOM  {atom_serial:5d} {full_name} {str(residue.get_resname()).upper():>3s} "
                f"{str(chain.id):1s}{normalized_index:4d}    {x:8.3f}{y:8.3f}{z:8.3f}"
                f"{occupancy:6.2f}{bfactor:6.2f}          {element:>2s}\n"
            )
            atom_serial += 1
    if not residues:
        raise ReceptorPreparationError("selected receptor chain contains no standard amino-acid residues")
    lines.append(f"TER   {atom_serial:5d}      {str(residues[-1].get_resname()).upper():>3s} {chain.id:1s}{len(residues):4d}\n")
    lines.append("END\n")
    return "".join(lines).encode("ascii"), residue_map, len(residues)


def _derive_patch(spec: TargetDesignSpec, model, receptor_residues) -> tuple[str, ...]:
    site = spec.binding_site
    by_label = {_residue_label(residue): residue for residue in receptor_residues}
    if site.mode is BindingSiteMode.EXPLICIT_RESIDUES:
        missing = sorted(set(site.residues) - set(by_label))
        if missing:
            raise ReceptorPreparationError(f"explicit target residues are absent: {missing}")
        return tuple(site.residues)
    if site.mode is BindingSiteMode.REFERENCE_PARTNER:
        missing_chains = [chain for chain in site.partner_chains if chain not in model]
        if missing_chains:
            raise ReceptorPreparationError(f"reference partner chains are absent: {missing_chains}")
        partner_atoms = _heavy_positions(
            residue for chain_id in site.partner_chains for residue in model[chain_id]
        )
        cutoff2 = site.contact_cutoff ** 2
        selected = []
        for residue in receptor_residues:
            receptor_atoms = _heavy_positions((residue,))
            if any(_distance_squared(left, right) <= cutoff2 for left in receptor_atoms for right in partner_atoms):
                selected.append(_residue_label(residue))
        if not selected:
            raise ReceptorPreparationError("reference partner produced an empty receptor patch")
        return tuple(selected)
    if site.mode is BindingSiteMode.SPHERE:
        assert site.center is not None
        radius2 = site.radius ** 2
        selected = []
        for residue in receptor_residues:
            if "CA" in residue and _distance_squared(tuple(float(x) for x in residue["CA"].coord), site.center) <= radius2:
                selected.append(_residue_label(residue))
        if not selected:
            raise ReceptorPreparationError("sphere produced an empty receptor patch")
        return tuple(selected)
    raise ReceptorPreparationError(
        "surface_scan is declared but intentionally deferred to a later surface-patch scanner"
    )


def _safe_write(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        if path.read_bytes() != content:
            raise ReceptorPreparationError(f"refusing to overwrite unequal existing resource: {path}")
        return
    temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
    temporary.write_bytes(content)
    os.replace(temporary, path)


class ReceptorPreparer:
    """Prepare registry-compatible target resources without target-specific source code."""

    def prepare(self, spec: TargetDesignSpec, *, project_root: str | Path, write: bool = False) -> PreparedTarget:
        root = Path(project_root).resolve()
        loaded = StructureLoader().load(spec.source_structure)
        model = loaded.first_model
        chain_id = spec.binding_site.receptor_chain
        if chain_id not in model:
            raise ReceptorPreparationError(
                f"receptor chain {chain_id!r} absent; available={tuple(str(chain.id) for chain in model)}"
            )
        chain = model[chain_id]
        receptor_residues = _polymer_residues(chain)
        patch_source = _derive_patch(spec, model, receptor_residues)
        if len(patch_source) < 3:
            raise ReceptorPreparationError("target patch must contain at least three residues")
        normalized_bytes, residue_map, residue_count = _normalized_pdb(chain)
        try:
            normalized_patch = tuple(residue_map[label] for label in patch_source)
        except KeyError as error:
            raise ReceptorPreparationError(f"patch residue cannot be normalized: {error}") from error

        target_root = root / "resources" / "targets" / spec.target_id
        source_destination = target_root / "source" / spec.source_structure.name
        normalized_destination = target_root / "normalized" / f"clean_{spec.target_id}.pdb"
        manifest_path = target_root / "manifests" / "target_manifest.json"
        patch_path = root / "resources" / "target_patches" / spec.target_id / "design_patch.yaml"
        source_relative = source_destination.relative_to(root / "resources").as_posix()
        normalized_relative = normalized_destination.relative_to(root / "resources").as_posix()
        normalized_hash = _sha_bytes(normalized_bytes)

        manifest = {
            "manifest_version": "1.0.0",
            "target_id": spec.target_id,
            "design_spec_fingerprint": spec.spec_fingerprint,
            "source_structure": {
                "resource_id": f"{spec.target_id}_source_v1", "path": source_relative,
                "sha256": spec.source_sha256, "receptor_chain": chain_id,
            },
            "normalized_receptor": {
                "resource_id": f"{spec.target_id}_receptor_only_v1", "path": normalized_relative,
                "sha256": normalized_hash, "chain_id": chain_id, "first_residue": 1,
                "last_residue": residue_count, "residue_count": residue_count,
                "normalization_contract": "first-model-single-chain-standard-aa-renumbered-v1",
            },
        }
        patch = {
            "patch_version": "1.0.0", "patch_id": f"{spec.target_id}_design_patch_v1",
            "target_id": spec.target_id,
            "receptor_resource_id": f"{spec.target_id}_receptor_only_v1", "chain_id": chain_id,
            "residues": list(normalized_patch), "source_residue_labels": list(patch_source),
            "derivation": {
                "mode": spec.binding_site.mode.value,
                "source_structure_sha256": spec.source_sha256,
                "design_spec_fingerprint": spec.spec_fingerprint,
            },
            "native_contact_pattern_required": False,
        }
        manifest_bytes = json.dumps(manifest, indent=2, sort_keys=True).encode("utf-8") + b"\n"
        patch_bytes = yaml.safe_dump(patch, sort_keys=False).encode("utf-8")
        if write:
            source_destination.parent.mkdir(parents=True, exist_ok=True)
            if source_destination.exists() and _sha_file(source_destination) != spec.source_sha256:
                raise ReceptorPreparationError(f"unequal source resource already exists: {source_destination}")
            if not source_destination.exists():
                shutil.copyfile(spec.source_structure, source_destination)
            _safe_write(normalized_destination, normalized_bytes)
            _safe_write(manifest_path, manifest_bytes)
            _safe_write(patch_path, patch_bytes)
        return PreparedTarget(
            spec.target_id, source_destination, spec.source_sha256,
            normalized_destination, normalized_hash, manifest_path, patch_path, chain_id,
            patch_source, normalized_patch, residue_count, spec.spec_fingerprint, write,
        )
