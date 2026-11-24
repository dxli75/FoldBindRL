#!/usr/bin/env bash
# FoldBindRL_next Stage 8B: deterministic legal seed sequences and MCTS root states.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_8b"
    local log_file="${log_root}/31_initialize_seed_sequence_foundation.log"
    local payload="${log_root}/payload.$$"
    local rc=0 dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=246\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 246
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=247\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 247
    fi
    if [ ! -f "$project/src/foldbindrl/context/scaffold_pose_context_artifact.py" ] || \
       [ ! -f "$project/src/foldbindrl/schema/mcts_state.py" ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=248\nREASON=STAGE_1F_OR_8A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 248
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.schema import MCTSState; from foldbindrl.context.scaffold_pose_context_artifact import ScaffoldPoseContextStore' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=249\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 249
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/context" "$payload/src/foldbindrl/seed" \
        "$payload/scripts/diagnostics" "$payload/tests/unit/context" \
        "$payload/tests/unit/seed" "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=250
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/context/scaffold_pose_context_reader.py" <<'PY'
"""Strict reader for Stage 8A content-addressed ScaffoldPoseContext collections."""

from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class ScaffoldPoseContextReadError(ValueError):
    """Context bytes, identities, matrices, or static/dynamic boundaries are invalid."""


def _canonical(document: Mapping[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


@dataclass(frozen=True, slots=True)
class LoadedSeedContext:
    context_id: str
    pose_id: str
    interaction_opportunity: tuple[tuple[float, ...], ...]
    opportunity_map_fingerprint: str
    design_prior: tuple[tuple[float, ...], ...]
    design_prior_fingerprint: str
    total_prior: float
    anchor_coverage_fraction: float
    matched_anchor_count: int


@dataclass(frozen=True, slots=True)
class LoadedScaffoldPoseContextArtifact:
    artifact_sha256: str
    collection_fingerprint: str
    target_id: str
    receptor_sha256: str
    target_registry_fingerprint: str
    target_patch_fingerprint: str
    target_patch_graph_fingerprint: str
    scaffold_path: str
    scaffold_sha256: str
    scaffold_chain_id: str
    scaffold_sequence: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    residue_roles: tuple[str, ...]
    role_fingerprint: str
    amino_acid_order: str
    legal_action_mask: tuple[tuple[bool, ...], ...]
    legal_mask_fingerprint: str
    pose_catalog_sha256: str
    interaction_field_sha256: str
    interaction_field_fingerprint: str
    opportunity_artifact_sha256: str
    prior_artifact_sha256: str
    contexts: tuple[LoadedSeedContext, ...]


class ScaffoldPoseContextReader:
    def load(self, source: str | Path) -> LoadedScaffoldPoseContextArtifact:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise ScaffoldPoseContextReadError("context artifact must be an existing SHA256-named JSON file")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise ScaffoldPoseContextReadError("context artifact filename/content SHA256 mismatch")
        try:
            document = json.loads(payload)
            if document["contract"] != "scaffold-pose-context-collection-v1":
                raise ScaffoldPoseContextReadError("unsupported ScaffoldPoseContext contract")
            target = document["target"]
            scaffold = document["scaffold"]
            shared = document["shared_design_space"]
            sources = document["source_artifacts"]
            storage = document["storage_contract"]
            sequence = str(scaffold["sequence"])
            amino_acid_order = str(shared["amino_acid_order"])
            roles = tuple(str(value) for value in shared["residue_roles"])
            legal_mask = tuple(
                tuple(bool(int(value)) for value in row) for row in shared["legal_action_mask"]
            )
            contexts = tuple(LoadedSeedContext(
                context_id=str(item["context_id"]),
                pose_id=str(item["pose_id"]),
                interaction_opportunity=tuple(
                    tuple(float(value) for value in row) for row in item["interaction_opportunity"]
                ),
                opportunity_map_fingerprint=str(item["opportunity_map_fingerprint"]),
                design_prior=tuple(tuple(float(value) for value in row) for row in item["design_prior"]),
                design_prior_fingerprint=str(item["design_prior_fingerprint"]),
                total_prior=float(item["total_prior"]),
                anchor_coverage_fraction=float(item["cross_interface_graph"]["anchor_coverage_fraction"]),
                matched_anchor_count=int(item["cross_interface_graph"]["matched_anchor_count"]),
            ) for item in document["contexts"])
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, ScaffoldPoseContextReadError):
                raise
            raise ScaffoldPoseContextReadError(f"invalid ScaffoldPoseContext document: {error}") from error

        if amino_acid_order != "ACDEFGHIKLMNPQRSTVWY":
            raise ScaffoldPoseContextReadError("unexpected global amino-acid order")
        if not sequence or any(value not in amino_acid_order for value in sequence):
            raise ScaffoldPoseContextReadError("scaffold sequence is empty or non-canonical")
        if len(roles) != len(sequence) or len(legal_mask) != len(sequence):
            raise ScaffoldPoseContextReadError("sequence, roles, and legal-mask lengths differ")
        if any(len(row) != 20 or not any(row) for row in legal_mask):
            raise ScaffoldPoseContextReadError("legal action mask must be Lx20 and non-empty per position")
        for index, parent in enumerate(sequence):
            if not legal_mask[index][amino_acid_order.index(parent)]:
                raise ScaffoldPoseContextReadError("parent scaffold sequence violates legal action mask")
        required_storage = {
            "static_context_saved_once": True,
            "mcts_state_reference_field": "context_id",
            "mcts_state_must_not_embed_static_context": True,
            "fixed_backbone": True,
            "fixed_length": True,
            "fixed_topology": True,
            "fixed_initial_pose": True,
            "substitution_only": True,
        }
        if any(storage.get(key) != value for key, value in required_storage.items()):
            raise ScaffoldPoseContextReadError("static/dynamic MCTS storage contract is not frozen")
        if len(contexts) != int(document["context_count"]):
            raise ScaffoldPoseContextReadError("context count mismatch")
        pose_ids = tuple(item.pose_id for item in contexts)
        context_ids = tuple(item.context_id for item in contexts)
        if pose_ids != tuple(sorted(set(pose_ids))) or len(set(context_ids)) != len(context_ids):
            raise ScaffoldPoseContextReadError("context pose IDs are unsorted/duplicate or context IDs collide")

        target_id = str(target["target_id"])
        receptor_sha = str(target["receptor_sha256"])
        patch_fingerprint = str(target["patch_fingerprint"])
        graph_fingerprint = str(target["patch_graph"]["graph_fingerprint"])
        scaffold_sha = str(scaffold["sha256"])
        target_frame_fingerprint = str(scaffold["target_frame_fingerprint"])
        topology_fingerprint = str(scaffold["topology_fingerprint"])
        role_fingerprint = str(shared["role_fingerprint"])
        legal_mask_fingerprint = str(shared["legal_mask_fingerprint"])
        field_fingerprint = str(sources["interaction_field_fingerprint"])
        for item in contexts:
            if len(item.interaction_opportunity) != len(sequence) or len(item.design_prior) != len(sequence):
                raise ScaffoldPoseContextReadError(f"context matrix length mismatch: {item.pose_id}")
            if any(len(row) != 20 for row in item.interaction_opportunity + item.design_prior):
                raise ScaffoldPoseContextReadError(f"context matrix width mismatch: {item.pose_id}")
            soft = tuple(value for row in item.interaction_opportunity for value in row)
            masked = tuple(value for row in item.design_prior for value in row)
            if any(not math.isfinite(value) or not 0.0 <= value <= 1.0 for value in soft):
                raise ScaffoldPoseContextReadError(f"invalid opportunity values: {item.pose_id}")
            if any(not math.isfinite(value) or value < 0.0 for value in masked):
                raise ScaffoldPoseContextReadError(f"invalid design-prior values: {item.pose_id}")
            expected = tuple(
                opportunity if legal else 0.0
                for opportunity_row, legal_row in zip(item.interaction_opportunity, legal_mask, strict=True)
                for opportunity, legal in zip(opportunity_row, legal_row, strict=True)
            )
            if masked != expected or round(sum(masked), 8) != item.total_prior:
                raise ScaffoldPoseContextReadError(f"soft-prior/hard-mask intersection mismatch: {item.pose_id}")
            prior_core = {
                "contract": "pose-design-prior-v1", "pose_id": item.pose_id,
                "amino_acid_order": amino_acid_order, "values": item.design_prior,
                "source_map_fingerprint": item.opportunity_map_fingerprint,
                "legal_mask_fingerprint": legal_mask_fingerprint,
            }
            if hashlib.sha256(_canonical(prior_core)).hexdigest() != item.design_prior_fingerprint:
                raise ScaffoldPoseContextReadError(f"design-prior fingerprint mismatch: {item.pose_id}")
            identity = {
                "contract": "scaffold-pose-context-v1", "target_id": target_id,
                "receptor_sha256": receptor_sha, "target_patch_fingerprint": patch_fingerprint,
                "target_patch_graph_fingerprint": graph_fingerprint,
                "scaffold_sha256": scaffold_sha, "pose_id": item.pose_id,
                "target_frame_fingerprint": target_frame_fingerprint,
                "topology_fingerprint": topology_fingerprint,
                "interaction_field_fingerprint": field_fingerprint,
                "opportunity_map_fingerprint": item.opportunity_map_fingerprint,
                "design_prior_fingerprint": item.design_prior_fingerprint,
                "role_fingerprint": role_fingerprint,
                "legal_mask_fingerprint": legal_mask_fingerprint,
                "admission_status": "ADMITTED",
            }
            if hashlib.sha256(_canonical(identity)).hexdigest() != item.context_id:
                raise ScaffoldPoseContextReadError(f"context_id mismatch: {item.pose_id}")

        collection_core = {
            "contract": "scaffold-pose-context-collection-v1", "target_id": target_id,
            "receptor_sha256": receptor_sha,
            "target_registry_fingerprint": target["registry_fingerprint"],
            "target_patch_fingerprint": patch_fingerprint,
            "target_patch_graph_fingerprint": graph_fingerprint,
            "scaffold_sha256": scaffold_sha, "scaffold_chain_id": scaffold["chain_id"],
            "scaffold_sequence": sequence,
            "target_frame_fingerprint": target_frame_fingerprint,
            "topology_fingerprint": topology_fingerprint,
            "role_fingerprint": role_fingerprint,
            "legal_mask_fingerprint": legal_mask_fingerprint,
            "source_artifacts": [sources["pose_catalog_sha256"], sources["interaction_field_sha256"],
                                 sources["opportunity_artifact_sha256"], sources["prior_artifact_sha256"]],
            "context_ids": list(context_ids),
        }
        collection_fingerprint = hashlib.sha256(_canonical(collection_core)).hexdigest()
        if collection_fingerprint != document["collection_fingerprint"]:
            raise ScaffoldPoseContextReadError("context collection fingerprint mismatch")
        return LoadedScaffoldPoseContextArtifact(
            artifact_sha256=artifact_sha, collection_fingerprint=collection_fingerprint,
            target_id=target_id, receptor_sha256=receptor_sha,
            target_registry_fingerprint=str(target["registry_fingerprint"]),
            target_patch_fingerprint=patch_fingerprint,
            target_patch_graph_fingerprint=graph_fingerprint,
            scaffold_path=str(scaffold["path"]), scaffold_sha256=scaffold_sha,
            scaffold_chain_id=str(scaffold["chain_id"]), scaffold_sequence=sequence,
            target_frame_fingerprint=target_frame_fingerprint,
            topology_fingerprint=topology_fingerprint, residue_roles=roles,
            role_fingerprint=role_fingerprint, amino_acid_order=amino_acid_order,
            legal_action_mask=legal_mask, legal_mask_fingerprint=legal_mask_fingerprint,
            pose_catalog_sha256=str(sources["pose_catalog_sha256"]),
            interaction_field_sha256=str(sources["interaction_field_sha256"]),
            interaction_field_fingerprint=field_fingerprint,
            opportunity_artifact_sha256=str(sources["opportunity_artifact_sha256"]),
            prior_artifact_sha256=str(sources["prior_artifact_sha256"]), contexts=contexts,
        )
PY

    cat >"$payload/src/foldbindrl/seed/sequence_seed.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/seed/seed_artifact.py" <<'PY'
"""Content-addressed storage for deterministic seed sequence collections."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from .sequence_seed import SeedSequenceCollection, SeedSequenceError


@dataclass(frozen=True, slots=True)
class StoredSeedSequenceCollection:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class SeedSequenceStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "seed_sequences"

    def write(self, collection: SeedSequenceCollection) -> StoredSeedSequenceCollection:
        payload = json.dumps(
            collection.to_document(), sort_keys=True, separators=(",", ":"), allow_nan=False
        ).encode("utf-8")
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        temporary = self.root / f".{digest}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try:
                os.link(temporary, output)
            except FileExistsError:
                pass
        finally:
            temporary.unlink(missing_ok=True)
        observed = output.read_bytes()
        verified = observed == payload and hashlib.sha256(observed).hexdigest() == digest
        if not verified:
            raise SeedSequenceError("seed-sequence artifact roundtrip failed")
        return StoredSeedSequenceCollection(digest, output, True)
PY

    cat >"$payload/src/foldbindrl/seed/__init__.py" <<'PY'
"""Legal multi-strategy seed sequences for fixed-context MCTS roots."""

from .seed_artifact import SeedSequenceStore, StoredSeedSequenceCollection
from .sequence_seed import (
    SeedGeneratorConfig, SeedScheme, SeedSequence, SeedSequenceCollection,
    SeedSequenceError, SeedSequenceGenerator,
)

__all__ = [
    "SeedGeneratorConfig", "SeedScheme", "SeedSequence", "SeedSequenceCollection",
    "SeedSequenceError", "SeedSequenceGenerator", "SeedSequenceStore",
    "StoredSeedSequenceCollection",
]
PY

    cat >"$payload/scripts/diagnostics/cache_seed_sequences.py" <<'PY'
#!/usr/bin/env python3
"""Generate and cache legal multi-chemistry seeds for every static pose context."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.scaffold_pose_context_reader import ScaffoldPoseContextReader
from foldbindrl.seed import SeedGeneratorConfig, SeedSequenceGenerator, SeedSequenceStore


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-mutation-limit", type=int, default=6)
    parser.add_argument("--mcts-mutation-budget", type=int, default=12)
    parser.add_argument("--chemistry-boost", type=float, default=1.20)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_artifact = ScaffoldPoseContextReader().load(args.context_artifact)
        config = SeedGeneratorConfig(
            seed_mutation_limit=args.seed_mutation_limit,
            initial_mcts_mutation_budget=args.mcts_mutation_budget,
            chemistry_boost=args.chemistry_boost,
        )
        collection = SeedSequenceGenerator(config).build(context_artifact)
        stored = SeedSequenceStore(args.project_root).write(collection) if args.write else None
        mutations = [item.mutation_count for item in collection.seeds]
        affiliations = Counter(scheme for item in collection.seeds for scheme in item.schemes)
        seeds_per_context = Counter(item.context_id for item in collection.seeds)
        parent_count = sum(item.sequence == collection.parent_sequence for item in collection.seeds)
        print(json.dumps({
            "status": "PASS", "target_id": collection.target_id,
            "source_context_artifact_sha256": context_artifact.artifact_sha256,
            "source_context_collection_fingerprint": context_artifact.collection_fingerprint,
            "context_count": len(context_artifact.contexts),
            "seed_count": len(collection.seeds),
            "unique_seed_id_count": len({item.seed_id for item in collection.seeds}),
            "parent_seed_count": parent_count,
            "mutated_seed_count": len(collection.seeds) - parent_count,
            "seed_affiliation_counts": dict(sorted(affiliations.items())),
            "seeds_per_context_minimum": min(seeds_per_context.values()),
            "seeds_per_context_median": statistics.median(seeds_per_context.values()),
            "seeds_per_context_maximum": max(seeds_per_context.values()),
            "mutation_count_minimum": min(mutations),
            "mutation_count_median": statistics.median(mutations),
            "mutation_count_maximum": max(mutations),
            "illegal_seed_count": 0,
            "length_changed_seed_count": 0,
            "mcts_root_dynamic_fields": ["context_id", "sequence", "mutation_history", "remaining_budget"],
            "initial_mcts_mutation_budget": config.initial_mcts_mutation_budget,
            "monomer_prescreen_status": "DEFERRED_BACKEND_NOT_CONFIGURED",
            "collection_fingerprint": collection.collection_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/seed/test_sequence_seed.py" <<'PY'
from foldbindrl.context.scaffold_pose_context_reader import (
    LoadedScaffoldPoseContextArtifact, LoadedSeedContext,
)
from foldbindrl.seed.sequence_seed import SeedGeneratorConfig, SeedSequenceGenerator


AA = "ACDEFGHIKLMNPQRSTVWY"


def _artifact(active=True):
    parent = "AA"
    legal = tuple(tuple(True for _ in AA) for _ in parent)
    first = tuple(0.8 if aa == "D" and active else 0.0 for aa in AA)
    second = tuple(0.7 if aa == "W" and active else 0.0 for aa in AA)
    values = (first, second)
    context = LoadedSeedContext("a" * 64, "b" * 64, values, "c" * 64,
                                values, "d" * 64, 1.5 if active else 0.0, 0.5, 17)
    return LoadedScaffoldPoseContextArtifact(
        "e" * 64, "f" * 64, "target", "1" * 64, "2" * 64, "3" * 64,
        "4" * 64, "scaffold.pdb", "5" * 64, "A", parent, "6" * 64,
        "7" * 64, ("SURFACE", "CORE"), "8" * 64, AA, legal, "9" * 64,
        "0" * 64, "a" * 64, "b" * 64, "c" * 64, "d" * 64, (context,),
    )


def test_multi_chemistry_seeds_are_legal_fixed_length_and_deterministic() -> None:
    generator = SeedSequenceGenerator(SeedGeneratorConfig(seed_mutation_limit=2))
    first = generator.build(_artifact())
    second = generator.build(_artifact())
    assert first == second
    assert any(item.sequence != "AA" for item in first.seeds)
    assert all(len(item.sequence) == 2 and item.mutation_count <= 2 for item in first.seeds)
    assert all(item.remaining_budget == 12 and item.seed_id for item in first.seeds)


def test_zero_prior_context_collapses_all_schemes_to_parent_seed() -> None:
    result = SeedSequenceGenerator().build(_artifact(active=False))
    assert len(result.seeds) == 1
    assert result.seeds[0].sequence == "AA"
    assert len(result.seeds[0].schemes) == 5
PY

    cat >"$payload/tests/unit/context/test_scaffold_pose_context_reader_contract.py" <<'PY'
import inspect

from foldbindrl.context.scaffold_pose_context_reader import ScaffoldPoseContextReader


def test_reader_freezes_soft_hard_and_context_identity_checks() -> None:
    source = inspect.getsource(ScaffoldPoseContextReader.load)
    assert "soft-prior/hard-mask intersection mismatch" in source
    assert "parent scaffold sequence violates legal action mask" in source
    assert "context_id mismatch" in source
    assert "context collection fingerprint mismatch" in source
    assert "mcts_state_must_not_embed_static_context" in source
PY

    cat >"$payload/docs/architecture/seed_sequence_foundation.md" <<'MD'
# Deterministic Seed Sequence Foundation

Stage 8B reads and verifies the Stage 8A content-addressed static-context collection, then creates legal fixed-length seed
sequences for every `context_id`. Five deterministic initialization schemes are attempted: parent, balanced anchor prior,
polar network, hydrophobic packing, and electrostatic complement. Identical sequences from different schemes are merged
while all scheme provenance is retained.

```text
ScaffoldPoseContext artifact
  parent sequence + design_prior[L,20] + legal_mask[L,20]
                         |
                         v
             five deterministic schemes
                         |
        hard-mask check + <= 6 seed substitutions
                         |
                         v
        MCTS root(context_id, sequence, [], budget=12)
```

Chemistry schemes reweight only positive values already present in the pose design prior. They cannot create opportunity
where none exists and cannot widen the hard mask. Zero-prior contexts collapse to the unchanged parent sequence rather
than being declared invalid.

Seed construction and MCTS search budgets are separate. The seed mutation limit controls initialization distance from the
generic parent scaffold. The MCTS root receives a fresh search-action budget; its mutation history starts empty because
the seed is the root state, not an MCTS transition.

`monomer_prescreen.status=DEFERRED_BACKEND_NOT_CONFIGURED` is deliberate. Sequence/monomer evidence requires a real PLM,
ESMFold and topology evaluator configuration. Stage 8B does not convert heuristic priors into fabricated monomer evidence.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=251\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 251
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=252\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 252
    fi
    chmod 750 "$project/scripts/diagnostics/cache_seed_sequences.py" >>"$log_file" 2>&1 || true

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_8B_STATUS=FAIL\nRC=253\nTEST_RC=%s\nREASON=SEED_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 253
    fi
    printf 'STAGE_8B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nCONTEXT_ARTIFACT_READER_READY=true\nMULTI_CHEMISTRY_SEEDS_READY=true\nLEGAL_SEED_GATE_READY=true\nMCTS_ROOT_STATE_READY=true\nMONOMER_PRESCREEN_DEFERRED=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
