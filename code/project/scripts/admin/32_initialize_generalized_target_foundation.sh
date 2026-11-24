#!/usr/bin/env bash
# FoldBindRL_next Stage 9A: generalized TargetDesignSpec and deterministic receptor preparation.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_9a"
    local log_file="${log_root}/32_initialize_generalized_target_foundation.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/input/structure_loader.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/target_registry.py" ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=211\nREASON=STAGE_2B_OR_5D_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 211
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, pytest, yaml; from foldbindrl.input.structure_loader import StructureLoader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=212\nREASON=DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 212
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/input" "$payload/scripts/data" \
        "$payload/tests/unit/input" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9A_STATUS=FAIL\nRC=213\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 213
    }

    cat >"$payload/src/foldbindrl/input/target_design_spec.py" <<'PY'
"""Versioned, target-agnostic design specification for generalized HHH binder design."""

from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass
from enum import Enum
from pathlib import Path
from typing import Any, Mapping

import yaml


class TargetDesignSpecError(ValueError):
    """The target specification is incomplete, unsafe, or internally inconsistent."""


class BindingSiteMode(str, Enum):
    EXPLICIT_RESIDUES = "explicit_residues"
    REFERENCE_PARTNER = "reference_partner"
    SPHERE = "sphere"
    SURFACE_SCAN = "surface_scan"


_TARGET_ID = re.compile(r"^[a-z0-9][a-z0-9_.-]{0,63}$")
_RESIDUE_LABEL = re.compile(r"^-?[0-9]+[A-Za-z]?$" )


def _canonical(value: Mapping[str, Any]) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _mapping(value: Any, name: str) -> Mapping[str, Any]:
    if not isinstance(value, Mapping):
        raise TargetDesignSpecError(f"{name} must be a mapping")
    return value


def _tuple_strings(value: Any, name: str) -> tuple[str, ...]:
    if isinstance(value, str) or not isinstance(value, (list, tuple)):
        raise TargetDesignSpecError(f"{name} must be a list")
    result = tuple(str(item).strip() for item in value)
    if not result or any(not item for item in result) or len(set(result)) != len(result):
        raise TargetDesignSpecError(f"{name} must be non-empty, unique strings")
    return result


@dataclass(frozen=True, slots=True)
class BindingSiteSpec:
    mode: BindingSiteMode
    receptor_chain: str
    residues: tuple[str, ...] = ()
    partner_chains: tuple[str, ...] = ()
    contact_cutoff: float = 4.5
    center: tuple[float, float, float] | None = None
    radius: float = 10.0

    def __post_init__(self) -> None:
        if not self.receptor_chain or len(self.receptor_chain) != 1:
            raise TargetDesignSpecError("receptor_chain must be one PDB-compatible character")
        if self.mode is BindingSiteMode.EXPLICIT_RESIDUES:
            if not self.residues or any(not _RESIDUE_LABEL.fullmatch(value) for value in self.residues):
                raise TargetDesignSpecError("explicit_residues requires valid residue labels")
        if self.mode is BindingSiteMode.REFERENCE_PARTNER:
            if not self.partner_chains or self.receptor_chain in self.partner_chains:
                raise TargetDesignSpecError("reference_partner requires distinct partner_chains")
            if not math.isfinite(self.contact_cutoff) or self.contact_cutoff <= 0.0:
                raise TargetDesignSpecError("contact_cutoff must be positive")
        if self.mode is BindingSiteMode.SPHERE:
            if self.center is None or len(self.center) != 3 or not all(math.isfinite(x) for x in self.center):
                raise TargetDesignSpecError("sphere mode requires a finite xyz center")
            if not math.isfinite(self.radius) or self.radius <= 0.0:
                raise TargetDesignSpecError("sphere radius must be positive")


@dataclass(frozen=True, slots=True)
class ScaffoldSearchSpec:
    topology: str = "HHH"
    minimum_length: int = 45
    maximum_length: int = 75
    prefilter_limit: int = 512

    def __post_init__(self) -> None:
        if self.topology != "HHH":
            raise TargetDesignSpecError("this pipeline currently supports topology HHH only")
        if not 1 <= self.minimum_length <= self.maximum_length:
            raise TargetDesignSpecError("invalid scaffold length interval")
        if self.prefilter_limit < 1:
            raise TargetDesignSpecError("prefilter_limit must be positive")


@dataclass(frozen=True, slots=True)
class PoseSearchSpec:
    separation_minimum: float = 6.0
    separation_maximum: float = 24.0
    coarse_pose_limit: int = 200000
    refine_pose_limit: int = 512

    def __post_init__(self) -> None:
        if not 0.0 < self.separation_minimum < self.separation_maximum:
            raise TargetDesignSpecError("invalid pose separation interval")
        if self.coarse_pose_limit < self.refine_pose_limit or self.refine_pose_limit < 1:
            raise TargetDesignSpecError("coarse_pose_limit must be >= refine_pose_limit >= 1")


@dataclass(frozen=True, slots=True)
class SelectionSpec:
    output_context_count: int = 32
    maximum_sequence_identity: float = 0.90
    maximum_per_structural_cluster: int = 2

    def __post_init__(self) -> None:
        if self.output_context_count < 1 or self.maximum_per_structural_cluster < 1:
            raise TargetDesignSpecError("selection counts must be positive")
        if not 0.0 < self.maximum_sequence_identity <= 1.0:
            raise TargetDesignSpecError("maximum_sequence_identity must be in (0,1]")


@dataclass(frozen=True, slots=True)
class TargetDesignSpec:
    spec_version: str
    target_id: str
    source_structure: Path
    source_sha256: str
    binding_site: BindingSiteSpec
    scaffold_search: ScaffoldSearchSpec
    pose_search: PoseSearchSpec
    selection: SelectionSpec
    target_rotamers_required: bool
    directional_hydrogen_bonds_required: bool
    spec_fingerprint: str


class TargetDesignSpecLoader:
    """Load YAML/JSON relative to project_root and bind it to source-structure bytes."""

    def load(self, source: str | Path, *, project_root: str | Path) -> TargetDesignSpec:
        source_path = Path(source).expanduser().resolve()
        root = Path(project_root).expanduser().resolve()
        try:
            document = yaml.safe_load(source_path.read_text(encoding="utf-8"))
        except (OSError, yaml.YAMLError) as error:
            raise TargetDesignSpecError(f"cannot read target design spec: {error}") from error
        document = _mapping(document, "target design spec")
        version = str(document.get("spec_version", "")).strip()
        if version != "1.0.0":
            raise TargetDesignSpecError("unsupported spec_version; expected 1.0.0")
        target = _mapping(document.get("target"), "target")
        target_id = str(target.get("target_id", "")).strip().lower()
        if not _TARGET_ID.fullmatch(target_id):
            raise TargetDesignSpecError("target_id must be lowercase and filesystem-safe")
        raw_structure = Path(str(target.get("source_structure", "")))
        structure = raw_structure if raw_structure.is_absolute() else root / raw_structure
        structure = structure.resolve()
        if not structure.is_file():
            raise TargetDesignSpecError(f"source_structure does not exist: {structure}")
        source_hash = _sha256(structure)

        site = _mapping(document.get("binding_site"), "binding_site")
        try:
            mode = BindingSiteMode(str(site.get("mode", "")))
        except ValueError as error:
            raise TargetDesignSpecError("unsupported binding_site.mode") from error
        residues = tuple(str(item).strip() for item in site.get("residues", ()))
        if len(set(residues)) != len(residues):
            raise TargetDesignSpecError("binding-site residues must be unique")
        partner_chains = tuple(str(item).strip() for item in site.get("partner_chains", ()))
        center_value = site.get("center")
        center = tuple(float(item) for item in center_value) if center_value is not None else None
        binding = BindingSiteSpec(
            mode=mode,
            receptor_chain=str(site.get("receptor_chain", "")).strip(),
            residues=residues,
            partner_chains=partner_chains,
            contact_cutoff=float(site.get("contact_cutoff", 4.5)),
            center=center,
            radius=float(site.get("radius", 10.0)),
        )

        scaffold_doc = _mapping(document.get("scaffold_search", {}), "scaffold_search")
        scaffold = ScaffoldSearchSpec(
            topology=str(scaffold_doc.get("topology", "HHH")),
            minimum_length=int(scaffold_doc.get("minimum_length", 45)),
            maximum_length=int(scaffold_doc.get("maximum_length", 75)),
            prefilter_limit=int(scaffold_doc.get("prefilter_limit", 512)),
        )
        pose_doc = _mapping(document.get("pose_search", {}), "pose_search")
        pose = PoseSearchSpec(
            separation_minimum=float(pose_doc.get("separation_minimum", 6.0)),
            separation_maximum=float(pose_doc.get("separation_maximum", 24.0)),
            coarse_pose_limit=int(pose_doc.get("coarse_pose_limit", 200000)),
            refine_pose_limit=int(pose_doc.get("refine_pose_limit", 512)),
        )
        selection_doc = _mapping(document.get("selection", {}), "selection")
        selection = SelectionSpec(
            output_context_count=int(selection_doc.get("output_context_count", 32)),
            maximum_sequence_identity=float(selection_doc.get("maximum_sequence_identity", 0.90)),
            maximum_per_structural_cluster=int(selection_doc.get("maximum_per_structural_cluster", 2)),
        )
        interaction = _mapping(document.get("interaction", {}), "interaction")
        unsigned = {
            "contract": "target-design-spec-v1",
            "spec_version": version,
            "target_id": target_id,
            "source_sha256": source_hash,
            "binding_site": {
                "mode": binding.mode.value, "receptor_chain": binding.receptor_chain,
                "residues": binding.residues, "partner_chains": binding.partner_chains,
                "contact_cutoff": binding.contact_cutoff, "center": binding.center,
                "radius": binding.radius,
            },
            "scaffold_search": {
                "topology": scaffold.topology, "minimum_length": scaffold.minimum_length,
                "maximum_length": scaffold.maximum_length, "prefilter_limit": scaffold.prefilter_limit,
            },
            "pose_search": {
                "separation_minimum": pose.separation_minimum,
                "separation_maximum": pose.separation_maximum,
                "coarse_pose_limit": pose.coarse_pose_limit,
                "refine_pose_limit": pose.refine_pose_limit,
            },
            "selection": {
                "output_context_count": selection.output_context_count,
                "maximum_sequence_identity": selection.maximum_sequence_identity,
                "maximum_per_structural_cluster": selection.maximum_per_structural_cluster,
            },
            "interaction": {
                "target_rotamers_required": bool(interaction.get("target_rotamers_required", True)),
                "directional_hydrogen_bonds_required": bool(
                    interaction.get("directional_hydrogen_bonds_required", True)
                ),
            },
        }
        return TargetDesignSpec(
            version, target_id, structure, source_hash, binding, scaffold, pose, selection,
            unsigned["interaction"]["target_rotamers_required"],
            unsigned["interaction"]["directional_hydrogen_bonds_required"],
            hashlib.sha256(_canonical(unsigned)).hexdigest(),
        )
PY

    cat >"$payload/src/foldbindrl/input/receptor_preparation.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/prepare_target.py" <<'PY'
#!/usr/bin/env python3
"""Validate TargetDesignSpec and prepare deterministic registry-compatible receptor resources."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input.receptor_preparation import ReceptorPreparer
from foldbindrl.input.target_design_spec import TargetDesignSpecLoader


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        spec = TargetDesignSpecLoader().load(args.spec, project_root=args.project_root)
        result = ReceptorPreparer().prepare(spec, project_root=args.project_root, write=args.write)
        print(json.dumps({
            "status": "PASS", "target_id": result.target_id,
            "binding_site_mode": spec.binding_site.mode.value,
            "receptor_chain": result.receptor_chain,
            "source_sha256": result.source_sha256,
            "normalized_sha256": result.normalized_sha256,
            "normalized_residue_count": result.normalized_residue_count,
            "patch_residue_count": len(result.normalized_patch_residues),
            "source_patch_residues": list(result.source_patch_residues),
            "normalized_patch_residues": list(result.normalized_patch_residues),
            "spec_fingerprint": result.spec_fingerprint,
            "manifest_path": str(result.manifest_path), "patch_path": str(result.patch_path),
            "normalized_path": str(result.normalized_path), "written": result.written,
            "surface_scan_status": "DEFERRED_SEPARATE_STAGE",
            "target_rotamer_status": "REQUIRED_NOT_YET_IMPLEMENTED" if spec.target_rotamers_required else "NOT_REQUIRED",
            "hhh_index_status": "DEFERRED_NEXT_STAGE",
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/input/test_generalized_target_foundation.py" <<'PY'
import hashlib
from pathlib import Path

import yaml

from foldbindrl.input.receptor_preparation import ReceptorPreparer
from foldbindrl.input.target_design_spec import BindingSiteMode, TargetDesignSpecLoader


def _pdb() -> str:
    lines = []
    serial = 1
    for chain, residues in (("A", range(10, 14)), ("B", range(1, 3))):
        for offset, resseq in enumerate(residues):
            base = float(offset * 3 if chain == "A" else 1 + offset * 3)
            for atom, dx in (("N", 0.0), ("CA", 1.0), ("C", 2.0), ("O", 2.5), ("CB", 1.0)):
                y = 0.0 if chain == "A" else 3.0
                lines.append(
                    f"ATOM  {serial:5d} {atom:^4s} ALA {chain}{resseq:4d}    "
                    f"{base + dx:8.3f}{y:8.3f}{0.0:8.3f}{1.0:6.2f}{20.0:6.2f}           C\n"
                )
                serial += 1
    return "".join(lines) + "END\n"


def test_reference_partner_spec_prepares_renumbered_registry_resources(tmp_path: Path) -> None:
    project = tmp_path / "project"
    project.mkdir()
    source = project / "source.pdb"
    source.write_text(_pdb(), encoding="ascii")
    spec_path = project / "target.yaml"
    spec_path.write_text(yaml.safe_dump({
        "spec_version": "1.0.0",
        "target": {"target_id": "fixture", "source_structure": "source.pdb"},
        "binding_site": {
            "mode": "reference_partner", "receptor_chain": "A",
            "partner_chains": ["B"], "contact_cutoff": 6.0,
        },
        "scaffold_search": {"topology": "HHH", "prefilter_limit": 128},
        "interaction": {"target_rotamers_required": True},
    }), encoding="utf-8")
    spec = TargetDesignSpecLoader().load(spec_path, project_root=project)
    assert spec.binding_site.mode is BindingSiteMode.REFERENCE_PARTNER
    assert spec.source_sha256 == hashlib.sha256(source.read_bytes()).hexdigest()
    dry = ReceptorPreparer().prepare(spec, project_root=project, write=False)
    assert not dry.written and len(dry.normalized_patch_residues) >= 3
    written = ReceptorPreparer().prepare(spec, project_root=project, write=True)
    assert written.manifest_path.is_file() and written.patch_path.is_file()
    assert written.normalized_path.is_file()
    assert written.normalized_patch_residues == tuple(sorted(written.normalized_patch_residues))


def test_spec_fingerprint_changes_with_source_bytes(tmp_path: Path) -> None:
    source = tmp_path / "input.pdb"
    source.write_text(_pdb(), encoding="ascii")
    document = {
        "spec_version": "1.0.0",
        "target": {"target_id": "fixture", "source_structure": "input.pdb"},
        "binding_site": {"mode": "explicit_residues", "receptor_chain": "A", "residues": ["10", "11", "12"]},
    }
    spec_path = tmp_path / "spec.yaml"
    spec_path.write_text(yaml.safe_dump(document), encoding="utf-8")
    first = TargetDesignSpecLoader().load(spec_path, project_root=tmp_path)
    source.write_text(_pdb() + "REMARK changed\n", encoding="ascii")
    second = TargetDesignSpecLoader().load(spec_path, project_root=tmp_path)
    assert first.source_sha256 != second.source_sha256
    assert first.spec_fingerprint != second.spec_fingerprint
PY

    cat >"$payload/docs/architecture/generalized_target_foundation.md" <<'MD'
# Generalized Target Foundation

Stage 9A replaces target-specific installation logic with a versioned `TargetDesignSpec` and deterministic resource
preparation. The specification binds source-structure bytes, binding-site derivation, HHH search bounds, pose budgets,
interaction requirements, and final selection diversity into one content fingerprint.

```text
TargetDesignSpec
    |
    +-- explicit residues
    +-- reference partner contacts
    +-- coordinate sphere
    `-- surface scan (declared, deferred)
              |
              v
 first-model receptor-chain normalization
 standard amino acids + deterministic altloc choice + sequential renumbering
              |
              v
 target manifest + target patch + source-to-normalized residue mapping
```

The normalized target remains compatible with the existing Stage 5D `TargetRegistryLoader`: one receptor chain, integer
normalized residue identifiers, SHA256-bound source and normalized structures, and `native_contact_pattern_required=false`.
The source labels are retained in the patch for auditability.

This stage does not scan unknown receptor surfaces, build target rotamers, index the HHH library, retrieve scaffold poses,
or run MCTS. Those states are explicit in the preparation report so that a prepared target cannot be mistaken for a fully
design-ready target.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=214\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 214
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=215\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 215
    fi
    chmod 750 "$project/scripts/data/prepare_target.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9A_STATUS=FAIL\nRC=216\nTEST_RC=%s\nREASON=GENERALIZED_TARGET_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 216
    fi
    printf 'STAGE_9A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nTARGET_DESIGN_SPEC_READY=true\nGENERIC_TARGET_PREPARATION_READY=true\nREFERENCE_PARTNER_PATCH_READY=true\nSPHERE_PATCH_READY=true\nSURFACE_SCAN_DEFERRED=true\nTARGET_ROTAMERS_DEFERRED=true\nHHH_INDEX_DEFERRED=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
