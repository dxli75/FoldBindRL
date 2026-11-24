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


_STRICT_TARGET_DESIGN_SPEC_KEYS_V1 = True


def _mapping(value: Any, name: str) -> Mapping[str, Any]:
    if not isinstance(value, Mapping):
        raise TargetDesignSpecError(f"{name} must be a mapping")
    return value


def _require_keys(value: Mapping[str, Any], allowed: frozenset[str], name: str) -> None:
    unknown = sorted(set(value) - allowed)
    if unknown:
        raise TargetDesignSpecError(f"{name} contains unknown keys: {unknown}")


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
        _require_keys(document, frozenset({
            "spec_version", "target", "binding_site", "scaffold_search",
            "pose_search", "interaction", "selection",
        }), "target design spec")
        version = str(document.get("spec_version", "")).strip()
        if version != "1.0.0":
            raise TargetDesignSpecError("unsupported spec_version; expected 1.0.0")
        target = _mapping(document.get("target"), "target")
        _require_keys(target, frozenset({"target_id", "source_structure"}), "target")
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
        _require_keys(site, frozenset({
            "mode", "receptor_chain", "residues", "partner_chains",
            "contact_cutoff", "center", "radius",
        }), "binding_site")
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
        _require_keys(scaffold_doc, frozenset({
            "topology", "minimum_length", "maximum_length", "prefilter_limit",
        }), "scaffold_search")
        scaffold = ScaffoldSearchSpec(
            topology=str(scaffold_doc.get("topology", "HHH")),
            minimum_length=int(scaffold_doc.get("minimum_length", 45)),
            maximum_length=int(scaffold_doc.get("maximum_length", 75)),
            prefilter_limit=int(scaffold_doc.get("prefilter_limit", 512)),
        )
        pose_doc = _mapping(document.get("pose_search", {}), "pose_search")
        _require_keys(pose_doc, frozenset({
            "separation_minimum", "separation_maximum", "coarse_pose_limit", "refine_pose_limit",
        }), "pose_search")
        pose = PoseSearchSpec(
            separation_minimum=float(pose_doc.get("separation_minimum", 6.0)),
            separation_maximum=float(pose_doc.get("separation_maximum", 24.0)),
            coarse_pose_limit=int(pose_doc.get("coarse_pose_limit", 200000)),
            refine_pose_limit=int(pose_doc.get("refine_pose_limit", 512)),
        )
        selection_doc = _mapping(document.get("selection", {}), "selection")
        _require_keys(selection_doc, frozenset({
            "output_context_count", "maximum_sequence_identity", "maximum_per_structural_cluster",
        }), "selection")
        selection = SelectionSpec(
            output_context_count=int(selection_doc.get("output_context_count", 32)),
            maximum_sequence_identity=float(selection_doc.get("maximum_sequence_identity", 0.90)),
            maximum_per_structural_cluster=int(selection_doc.get("maximum_per_structural_cluster", 2)),
        )
        interaction = _mapping(document.get("interaction", {}), "interaction")
        _require_keys(interaction, frozenset({
            "target_rotamers_required", "directional_hydrogen_bonds_required",
        }), "interaction")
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
