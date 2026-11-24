"""Packing-bound MCTS seed roots and terminal sequence/packing consistency."""

from __future__ import annotations

import hashlib
import os
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.context.rotamer_verified import (
    PackingConstraintTransition,
    VERIFIED_CONTEXT_CONTRACT,
)


PACKING_SEED_CONTRACT = "packing-bound-mcts-seed-root-collection-v1"


class PackingBoundSeedError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class PackingBoundSeedConfig:
    initial_mcts_mutation_budget: int = 12
    maximum_roots_per_context: int = 32

    def __post_init__(self) -> None:
        if self.initial_mcts_mutation_budget < 1 or self.maximum_roots_per_context < 1:
            raise PackingBoundSeedError("packing-bound seed limits must be positive")


def _identity(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def compatible_packing_fingerprints(
    context: Mapping[str, Any], sequence: str,
) -> tuple[str, ...]:
    if len(sequence) != int(context["sequence_length"]):
        raise PackingBoundSeedError("sequence length differs from verified context")
    result = []
    for alternative in context["packing_alternatives"]:
        if all(
            sequence[int(value["residue_index_zero_based"])] == str(value["amino_acid"])
            for value in alternative["assignments"]
        ):
            result.append(str(alternative["packing_fingerprint"]))
    return tuple(sorted(result))


class PackingTerminalConsistencyGate:
    gate_id = "packing-terminal-sequence-consistency-v1"

    def evaluate(self, context: Mapping[str, Any], sequence: str) -> dict[str, Any]:
        compatible = compatible_packing_fingerprints(context, sequence)
        core = {
            "gate_id": self.gate_id,
            "context_id": context["context_id"],
            "sequence": sequence,
            "compatible_packing_fingerprints": list(compatible),
            "compatible_packing_count": len(compatible),
            "status": "PASS" if compatible else "FAIL_NO_SEQUENCE_COMPATIBLE_PACKING",
            "terminal_packing_consistency_ready": bool(compatible),
        }
        return {**core, "gate_fingerprint": _identity(core)}


class PackingBoundSeedRootBuilder:
    def __init__(self, config: PackingBoundSeedConfig | None = None) -> None:
        self.config = config or PackingBoundSeedConfig()

    def build(
        self,
        *,
        verified_contexts: Mapping[str, Any],
        verified_context_sha256: str,
    ) -> dict[str, Any]:
        if verified_contexts.get("contract") != VERIFIED_CONTEXT_CONTRACT:
            raise PackingBoundSeedError("unsupported verified-context contract")
        eligibility = verified_contexts.get("eligibility", {})
        if eligibility.get("production_rotamer_feasibility_ready") is not True \
                or eligibility.get("mcts_static_context_ready") is not True:
            raise PackingBoundSeedError("verified contexts have not passed the rotamer/static gate")
        contexts = verified_contexts.get("contexts")
        if not isinstance(contexts, list) or not contexts:
            raise PackingBoundSeedError("verified context collection is empty")
        transition = PackingConstraintTransition()
        terminal_gate = PackingTerminalConsistencyGate()
        roots = []
        roots_per_context = Counter()
        assignment_counts = []
        for context in contexts:
            parent = str(context["parent_sequence"])
            alternatives = context["packing_alternatives"]
            grouped = defaultdict(list)
            for alternative in alternatives:
                sequence_values = list(parent)
                assignments = []
                observed_positions = set()
                for value in alternative["assignments"]:
                    position = int(value["residue_index_zero_based"])
                    amino_acid = str(value["amino_acid"])
                    if position in observed_positions:
                        raise PackingBoundSeedError("packing alternative assigns one position twice")
                    observed_positions.add(position)
                    sequence_values[position] = amino_acid
                    assignments.append((position, amino_acid))
                sequence = "".join(sequence_values)
                grouped[sequence].append(alternative)
            ranked_sequences = sorted(grouped, key=lambda sequence: (
                -max(float(value["packing_score"]) for value in grouped[sequence]),
                -max(int(value["packed_position_count"]) for value in grouped[sequence]),
                sequence,
            ))[:self.config.maximum_roots_per_context]
            if not ranked_sequences:
                raise PackingBoundSeedError("verified context produced no packing-bound sequence")
            for sequence in ranked_sequences:
                generated_supporting = grouped[sequence]
                compatible = compatible_packing_fingerprints(context, sequence)
                if not compatible:
                    raise PackingBoundSeedError(
                        "packing-derived sequence is unsupported by every complete packing"
                    )
                compatible_set = set(compatible)
                generated_fingerprints = {
                    str(value["packing_fingerprint"]) for value in generated_supporting
                }
                if not generated_fingerprints.issubset(compatible_set):
                    raise PackingBoundSeedError(
                        "sequence lost one or more generating packing alternatives"
                    )
                supporting = [
                    value for value in alternatives
                    if str(value["packing_fingerprint"]) in compatible_set
                ]
                bound_state = transition.initial_state(context, sequence)
                if bound_state.viable_packing_fingerprints != compatible:
                    raise PackingBoundSeedError("sequence-bound initial packing state mismatch")
                uncommitted_state = transition.initial_state(context, None)
                gate = terminal_gate.evaluate(context, sequence)
                if gate["status"] != "PASS":
                    raise PackingBoundSeedError("packing-derived seed failed terminal packing gate")
                primary = sorted(supporting, key=lambda value: (
                    -int(value["packed_position_count"]),
                    -float(value["packing_score"]),
                    str(value["packing_fingerprint"]),
                ))[0]
                assignments = tuple(sorted(
                    (
                        int(value["residue_index_zero_based"]),
                        str(value["amino_acid"]),
                    )
                    for value in primary["assignments"]
                ))
                mutations = tuple(
                    position for position, amino_acid in enumerate(sequence)
                    if parent[position] != amino_acid
                )
                root_identity = {
                    "contract": "packing-bound-mcts-root-v1",
                    "verified_context_artifact_sha256": verified_context_sha256,
                    "context_id": context["context_id"],
                    "sequence": sequence,
                    "compatible_packing_fingerprints": list(compatible),
                }
                root_id = _identity(root_identity)
                roots.append({
                    "root_id": root_id,
                    "seed_id": root_id,
                    "context_id": context["context_id"],
                    "source_context_id": context["source_context_id"],
                    "scaffold_static_id": context["scaffold_static_id"],
                    "scaffold_id": context["scaffold_id"],
                    "pose_id": context["pose_id"],
                    "packing_rank": context["packing_rank"],
                    "parent_sequence": parent,
                    "sequence": sequence,
                    "seed_mutation_positions_zero_based": list(mutations),
                    "seed_mutation_count": len(mutations),
                    "packing_assignment_count": len(assignments),
                    "packing_assignments": [list(value) for value in assignments],
                    "compatible_packing_fingerprints": list(compatible),
                    "compatible_packing_count": len(compatible),
                    "best_supporting_packing_score": max(
                        float(value["packing_score"]) for value in supporting
                    ),
                    "maximum_supported_packed_position_count": max(
                        int(value["packed_position_count"]) for value in supporting
                    ),
                    "terminal_packing_gate": gate,
                    "initial_mcts_state": {
                        "context_id": context["context_id"],
                        "sequence": sequence,
                        "mutation_history": [],
                        "remaining_budget": self.config.initial_mcts_mutation_budget,
                        "viable_packing_fingerprints": list(
                            uncommitted_state.viable_packing_fingerprints
                        ),
                        "rotamer_assignments": [],
                    },
                    "initial_state_semantics": (
                        "PACKING_SEED_SEQUENCE_WITH_UNCOMMITTED_SEARCH_ALTERNATIVES"
                    ),
                    "terminal_sequence_must_match_packing": True,
                    "rotamer_feasibility_status": "VERIFIED_SIMULTANEOUS_PACKING",
                    "production_rotamer_feasibility_ready": True,
                    "production_mcts_eligible": False,
                    "rl_experience_eligible": False,
                })
                assignment_counts.append(len(assignments))
                roots_per_context[str(context["context_id"])] += 1
        roots.sort(key=lambda value: (
            int(value["packing_rank"]), -int(value["packing_assignment_count"]),
            -float(value["best_supporting_packing_score"]), value["root_id"],
        ))
        if len({value["root_id"] for value in roots}) != len(roots):
            raise PackingBoundSeedError("packing-bound root identity collision")
        expected_contexts = {str(value["context_id"]) for value in contexts}
        if set(roots_per_context) != expected_contexts:
            raise PackingBoundSeedError("one or more verified contexts received no seed root")
        core = {
            "contract": PACKING_SEED_CONTRACT,
            "target_id": verified_contexts["target_id"],
            "verified_context_artifact_sha256": verified_context_sha256,
            "verified_context_collection_fingerprint": verified_contexts[
                "collection_fingerprint"
            ],
            "config": asdict(self.config),
            "context_count": len(contexts),
            "scaffold_count": len({value["scaffold_id"] for value in contexts}),
            "root_count": len(roots),
            "unique_sequence_count": len({value["sequence"] for value in roots}),
            "roots_per_context": dict(sorted(roots_per_context.items())),
            "packing_assignment_count_minimum": min(assignment_counts),
            "packing_assignment_count_maximum": max(assignment_counts),
            "mcts_root_contract": {
                "dynamic_fields": [
                    "context_id", "sequence", "mutation_history", "remaining_budget",
                    "viable_packing_fingerprints", "rotamer_assignments",
                ],
                "static_context_embedded": False,
                "fixed_backbone": True,
                "fixed_length": True,
                "fixed_topology": True,
                "substitution_only": True,
                "terminal_sequence_must_match_packing": True,
            },
            "roots": roots,
            "rotamer_feasibility_status": "VERIFIED_SIMULTANEOUS_PACKING",
            "mcts_seed_root_upgrade_status": "COMPLETE",
            "packing_terminal_consistency_gate_ready": True,
            "policy_value_packing_feature_status": "PENDING",
            "production_terminal_evaluator_status": "PENDING",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "rl_experience_eligible": False,
        }
        return {**core, "collection_fingerprint": _identity(core)}


class PackingBoundSeedRootStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "packing_bound_seed_roots"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != PACKING_SEED_CONTRACT:
            raise PackingBoundSeedError("unsupported packing-bound seed contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise PackingBoundSeedError("content-addressed packing-seed collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise PackingBoundSeedError("stored packing seeds failed SHA256 roundtrip")
        return destination, artifact_sha
