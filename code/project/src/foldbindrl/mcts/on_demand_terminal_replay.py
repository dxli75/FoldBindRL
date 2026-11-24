"""Deterministically replay MCTS mutations and materialize terminal packing evidence."""

from __future__ import annotations

import hashlib
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


class OnDemandTerminalReplayError(ValueError):
    pass


class OnDemandTerminalPackingReplayer:
    def __init__(
        self, *, project_root: str | Path, context_artifact: str | Path,
        verified_context_artifact: str | Path, field_artifact: str | Path,
        rotamer_index_artifact: str | Path, geometry_audit: str | Path,
        scaffold_root: str | Path, receptor: str | Path,
        candidate_limit: int = 16, cumulative_probability: float = 0.99,
    ) -> None:
        self.resolver = StaticGeometryResolver(
            project_root=project_root, context_artifact=context_artifact,
            verified_context_artifact=verified_context_artifact,
            field_artifact=field_artifact, scaffold_root=scaffold_root,
            receptor_path=receptor,
        )
        raw = BBDepOnDemandPackingProvider(
            project_root=project_root, resolver=self.resolver,
            context_artifact=context_artifact,
            verified_context_artifact=verified_context_artifact,
            index_artifact=rotamer_index_artifact,
            geometry_audit_artifact=geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=candidate_limit,
                cumulative_probability=cumulative_probability,
            ),
        )
        self.provider = CachedOnDemandPackingProvider(raw)

    def replay(
        self, candidate: Mapping[str, Any], *, seed_root: Mapping[str, Any],
    ) -> dict[str, Any]:
        if str(candidate.get("root_id", "")) != str(seed_root.get("root_id", "")) \
                or str(candidate.get("context_id", "")) != str(seed_root.get("context_id", "")):
            raise OnDemandTerminalReplayError("candidate/root replay identity differs")
        sequence = str(seed_root.get("sequence", ""))
        initial_state = seed_root.get("initial_mcts_state", {})
        remaining = int(initial_state.get("remaining_budget", -1))
        history = candidate.get("mutation_history")
        if not sequence or remaining < 1 or not isinstance(history, list) or not history:
            raise OnDemandTerminalReplayError("candidate replay state is incomplete")
        accumulated: list[tuple[int, str, str]] = []
        decision = None
        for raw_mutation in history:
            if not isinstance(raw_mutation, (list, tuple)) or len(raw_mutation) != 3:
                raise OnDemandTerminalReplayError("candidate mutation history is malformed")
            position, previous, amino_acid = (
                int(raw_mutation[0]), str(raw_mutation[1]), str(raw_mutation[2])
            )
            if remaining < 1 or not 0 <= position < len(sequence) \
                    or sequence[position] != previous:
                raise OnDemandTerminalReplayError(
                    "candidate mutation history cannot be replayed from its seed root"
                )
            request = OnDemandPackingRequest.create(
                context_id=str(candidate["context_id"]),
                scaffold_id=str(candidate["scaffold_id"]),
                pose_id=str(candidate["pose_id"]), current_sequence=sequence,
                position=position, target_amino_acid=amino_acid,
                remaining_budget=remaining, mutation_history=tuple(accumulated),
            )
            decision = self.provider.evaluate(
                request, self.resolver.resolve(str(candidate["context_id"])),
            )
            if not decision.feasible:
                raise OnDemandTerminalReplayError(
                    f"historically accepted mutation failed deterministic replay: {decision.reason}"
                )
            sequence = sequence[:position] + amino_acid + sequence[position + 1:]
            accumulated.append((position, previous, amino_acid))
            remaining -= 1
        if decision is None or sequence != str(candidate.get("sequence", "")):
            raise OnDemandTerminalReplayError("replayed terminal sequence differs")
        expected = tuple(sorted(str(value) for value in candidate.get(
            "terminal_compatible_packing_fingerprints", ()
        )))
        observed = tuple(sorted(decision.packing_fingerprints))
        if not expected or observed != expected:
            raise OnDemandTerminalReplayError(
                "replayed terminal packing fingerprints differ from the search record"
            )
        alternatives = []
        node_by_id: dict[str, Mapping[str, Any]] = {}
        for fingerprint in observed:
            evidence = self.provider.provider.terminal_packing_evidence(
                fingerprint, sequence,
            )
            if str(evidence.get("sequence")) != sequence \
                    or str(evidence.get("context_id")) != str(candidate["context_id"]):
                raise OnDemandTerminalReplayError("terminal packing evidence identity differs")
            alternatives.append({
                "packing_fingerprint": fingerprint,
                "packed_position_count": int(evidence["packed_position_count"]),
                "packing_score": float(evidence["packing_score"]),
                "minimum_inter_sidechain_distance_angstrom": evidence.get(
                    "minimum_inter_sidechain_distance_angstrom"
                ),
                "assignments": list(evidence["assignments"]),
            })
            for node in evidence["nodes"]:
                node_id = str(node["node_id"])
                incumbent = node_by_id.get(node_id)
                if incumbent is not None and canonical(incumbent) != canonical(node):
                    raise OnDemandTerminalReplayError(
                        "runtime packing node identity is conflicting"
                    )
                node_by_id.setdefault(node_id, node)
        for alternative in alternatives:
            for assignment in alternative["assignments"]:
                position = int(assignment["residue_index_zero_based"])
                if sequence[position] != str(assignment["amino_acid"]):
                    raise OnDemandTerminalReplayError(
                        "runtime packing assignment is incompatible with terminal sequence"
                    )
        source_context_id = str(seed_root["source_context_id"])
        root = {
            "root_id": str(seed_root["root_id"]),
            "context_id": str(seed_root["context_id"]),
            "source_context_id": source_context_id,
            "sequence": sequence,
            "compatible_packing_fingerprints": list(observed),
        }
        verified_context = {
            "context_id": str(seed_root["context_id"]),
            "source_context_id": source_context_id,
            "packing_alternatives": alternatives,
        }
        packing_context = {
            "context_id": source_context_id,
            "nodes": [node_by_id[key] for key in sorted(node_by_id)],
        }
        identity = {
            "contract": "on-demand-terminal-packing-replay-v1",
            "candidate_id": str(candidate.get("candidate_id", "")),
            "provider_id": self.provider.provider_id,
            "sequence": sequence,
            "mutation_history": [list(value) for value in accumulated],
            "packing_fingerprints": list(observed),
            "packing_alternatives": alternatives,
        }
        return {
            "root": root, "verified_context": verified_context,
            "packing_context": packing_context,
            "replay_fingerprint": hashlib.sha256(canonical(identity)).hexdigest(),
        }

    def close(self) -> None:
        self.provider.provider.close()
