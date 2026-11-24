"""Deterministic multi-chemistry seed sequences under an immutable hard action mask."""

from __future__ import annotations

import hashlib
import json
from collections import Counter, defaultdict
from dataclasses import dataclass
from enum import Enum
from typing import Mapping

from foldbindrl.context.scaffold_pose_context_reader import (
    LoadedScaffoldPoseContextArtifact, LoadedSeedContext,
)


class SeedSequenceError(ValueError):
    pass


class SeedScheme(str, Enum):
    PARENT = "PARENT"
    ANCHOR_BALANCED = "ANCHOR_BALANCED"
    POLAR_NETWORK = "POLAR_NETWORK"
    HYDROPHOBIC_PACKING = "HYDROPHOBIC_PACKING"
    ELECTROSTATIC_COMPLEMENT = "ELECTROSTATIC_COMPLEMENT"


_SCHEME_ORDER = tuple(SeedScheme)
_POLAR = frozenset("DEHKNQRSTY")
_HYDROPHOBIC = frozenset("AFILMVWY")
_CHARGED = frozenset("DEHKR")


@dataclass(frozen=True, slots=True)
class SeedGeneratorConfig:
    seed_mutation_limit: int = 6
    initial_mcts_mutation_budget: int = 12
    chemistry_boost: float = 1.20

    def __post_init__(self) -> None:
        if self.seed_mutation_limit < 0:
            raise SeedSequenceError("seed mutation limit must be non-negative")
        if self.initial_mcts_mutation_budget < 1:
            raise SeedSequenceError("initial MCTS mutation budget must be positive")
        if self.chemistry_boost < 1.0:
            raise SeedSequenceError("chemistry boost must be at least 1.0")


@dataclass(frozen=True, slots=True)
class SeedSequence:
    seed_id: str
    context_id: str
    pose_id: str
    sequence: str
    schemes: tuple[str, ...]
    mutation_positions: tuple[int, ...]
    mutation_count: int
    total_design_prior: float
    mutation_design_prior: float
    remaining_budget: int


@dataclass(frozen=True, slots=True)
class SeedSequenceCollection:
    source_context_artifact_sha256: str
    source_context_collection_fingerprint: str
    target_id: str
    scaffold_sha256: str
    parent_sequence: str
    amino_acid_order: str
    legal_mask_fingerprint: str
    config: SeedGeneratorConfig
    seeds: tuple[SeedSequence, ...]
    collection_fingerprint: str

    def to_document(self) -> dict[str, object]:
        return {
            "contract": "seed-sequence-collection-v1",
            "source_context_artifact_sha256": self.source_context_artifact_sha256,
            "source_context_collection_fingerprint": self.source_context_collection_fingerprint,
            "target_id": self.target_id, "scaffold_sha256": self.scaffold_sha256,
            "parent_sequence": self.parent_sequence,
            "amino_acid_order": self.amino_acid_order,
            "legal_mask_fingerprint": self.legal_mask_fingerprint,
            "config": {
                "seed_mutation_limit": self.config.seed_mutation_limit,
                "initial_mcts_mutation_budget": self.config.initial_mcts_mutation_budget,
                "chemistry_boost": self.config.chemistry_boost,
            },
            "context_count": len({item.context_id for item in self.seeds}),
            "seed_count": len(self.seeds),
            "collection_fingerprint": self.collection_fingerprint,
            "monomer_prescreen": {
                "status": "DEFERRED_BACKEND_NOT_CONFIGURED",
                "evidence_claimed": False,
                "required_backend": "ESMFold plus topology/monomer evaluators",
            },
            "mcts_root_contract": {
                "dynamic_fields_only": True,
                "fields": ["context_id", "sequence", "mutation_history", "remaining_budget"],
                "static_context_embedded": False,
                "fixed_backbone": True, "fixed_length": True,
                "fixed_topology": True, "fixed_initial_pose": True,
                "substitution_only": True,
            },
            "seeds": [{
                "seed_id": item.seed_id, "context_id": item.context_id,
                "pose_id": item.pose_id, "sequence": item.sequence,
                "schemes": list(item.schemes),
                "mutation_positions": list(item.mutation_positions),
                "mutation_count": item.mutation_count,
                "total_design_prior": item.total_design_prior,
                "mutation_design_prior": item.mutation_design_prior,
                "initial_mcts_state": {
                    "context_id": item.context_id, "sequence": item.sequence,
                    "mutation_history": [], "remaining_budget": item.remaining_budget,
                },
            } for item in self.seeds],
        }


class SeedSequenceGenerator:
    def __init__(self, config: SeedGeneratorConfig | None = None) -> None:
        self.config = config or SeedGeneratorConfig()

    def _weights(self, scheme: SeedScheme, amino_acid_order: str) -> tuple[float, ...]:
        preferred = {
            SeedScheme.ANCHOR_BALANCED: frozenset(),
            SeedScheme.POLAR_NETWORK: _POLAR,
            SeedScheme.HYDROPHOBIC_PACKING: _HYDROPHOBIC,
            SeedScheme.ELECTROSTATIC_COMPLEMENT: _CHARGED,
        }[scheme]
        return tuple(self.config.chemistry_boost if aa in preferred else 1.0 for aa in amino_acid_order)

    def _candidate(self, artifact: LoadedScaffoldPoseContextArtifact,
                   context: LoadedSeedContext, scheme: SeedScheme) -> str:
        if scheme is SeedScheme.PARENT or self.config.seed_mutation_limit == 0:
            return artifact.scaffold_sequence
        weights = self._weights(scheme, artifact.amino_acid_order)
        proposals = []
        for position, (parent, prior_row, legal_row) in enumerate(zip(
            artifact.scaffold_sequence, context.design_prior,
            artifact.legal_action_mask, strict=True,
        )):
            parent_index = artifact.amino_acid_order.index(parent)
            parent_score = prior_row[parent_index] * weights[parent_index]
            choices = [
                (prior_row[index] * weights[index], -index, amino_acid)
                for index, (amino_acid, legal) in enumerate(zip(
                    artifact.amino_acid_order, legal_row, strict=True
                )) if legal
            ]
            best_score, _, best_amino_acid = max(choices)
            if best_amino_acid != parent and prior_row[artifact.amino_acid_order.index(best_amino_acid)] > 0.0 \
                    and best_score > parent_score:
                proposals.append((best_score - parent_score, position, best_amino_acid))
        proposals.sort(key=lambda item: (-item[0], item[1], item[2]))
        sequence = list(artifact.scaffold_sequence)
        for _, position, amino_acid in proposals[:self.config.seed_mutation_limit]:
            sequence[position] = amino_acid
        return "".join(sequence)

    def build(self, artifact: LoadedScaffoldPoseContextArtifact) -> SeedSequenceCollection:
        if not artifact.contexts:
            raise SeedSequenceError("cannot generate seeds without static contexts")
        records = []
        scheme_order = {scheme.value: index for index, scheme in enumerate(_SCHEME_ORDER)}
        for context in artifact.contexts:
            by_sequence: dict[str, set[str]] = defaultdict(set)
            for scheme in _SCHEME_ORDER:
                by_sequence[self._candidate(artifact, context, scheme)].add(scheme.value)
            for sequence, schemes in by_sequence.items():
                if len(sequence) != len(artifact.scaffold_sequence):
                    raise SeedSequenceError("seed changed binder length")
                mutations = tuple(
                    index for index, (parent, amino_acid) in enumerate(zip(
                        artifact.scaffold_sequence, sequence, strict=True
                    )) if parent != amino_acid
                )
                if len(mutations) > self.config.seed_mutation_limit:
                    raise SeedSequenceError("seed exceeds mutation limit")
                if any(not artifact.legal_action_mask[index][artifact.amino_acid_order.index(sequence[index])]
                       for index in range(len(sequence))):
                    raise SeedSequenceError("seed violates hard legal action mask")
                seed_core = {
                    "contract": "seed-sequence-v1",
                    "source_context_artifact_sha256": artifact.artifact_sha256,
                    "context_id": context.context_id, "sequence": sequence,
                }
                seed_id = hashlib.sha256(json.dumps(
                    seed_core, sort_keys=True, separators=(",", ":")
                ).encode("utf-8")).hexdigest()
                records.append(SeedSequence(
                    seed_id=seed_id, context_id=context.context_id, pose_id=context.pose_id,
                    sequence=sequence,
                    schemes=tuple(sorted(schemes, key=scheme_order.__getitem__)),
                    mutation_positions=mutations, mutation_count=len(mutations),
                    total_design_prior=round(sum(
                        context.design_prior[index][artifact.amino_acid_order.index(amino_acid)]
                        for index, amino_acid in enumerate(sequence)
                    ), 8),
                    mutation_design_prior=round(sum(
                        context.design_prior[index][artifact.amino_acid_order.index(sequence[index])]
                        for index in mutations
                    ), 8),
                    remaining_budget=self.config.initial_mcts_mutation_budget,
                ))
        seeds = tuple(sorted(records, key=lambda item: (item.context_id, item.seed_id)))
        if len({item.seed_id for item in seeds}) != len(seeds):
            raise SeedSequenceError("seed_id collision")
        context_counts = Counter(item.context_id for item in seeds)
        if set(context_counts) != {item.context_id for item in artifact.contexts}:
            raise SeedSequenceError("one or more contexts received no seed")
        core = {
            "contract": "seed-sequence-collection-v1",
            "source_context_artifact_sha256": artifact.artifact_sha256,
            "source_context_collection_fingerprint": artifact.collection_fingerprint,
            "target_id": artifact.target_id, "scaffold_sha256": artifact.scaffold_sha256,
            "parent_sequence": artifact.scaffold_sequence,
            "amino_acid_order": artifact.amino_acid_order,
            "legal_mask_fingerprint": artifact.legal_mask_fingerprint,
            "config": {
                "seed_mutation_limit": self.config.seed_mutation_limit,
                "initial_mcts_mutation_budget": self.config.initial_mcts_mutation_budget,
                "chemistry_boost": self.config.chemistry_boost,
            },
            "seed_ids": [item.seed_id for item in seeds],
        }
        fingerprint = hashlib.sha256(json.dumps(
            core, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return SeedSequenceCollection(
            artifact.artifact_sha256, artifact.collection_fingerprint,
            artifact.target_id, artifact.scaffold_sha256, artifact.scaffold_sequence,
            artifact.amino_acid_order, artifact.legal_mask_fingerprint,
            self.config, seeds, fingerprint,
        )
