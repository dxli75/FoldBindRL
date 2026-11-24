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
