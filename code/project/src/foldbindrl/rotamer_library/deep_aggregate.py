"""Strict deep-rotamer shard aggregation and directional-stage context selection."""

from __future__ import annotations

import hashlib
import os
from collections import Counter
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .sentinel_aggregate import RotamerSentinelAggregator


DEEP_AGGREGATE_CONTRACT = "deep-rotamer-cross-context-aggregate-v1"
DEEP_SCREEN_PHASE = "DEEP_ROTAMER_COVERAGE"


class DeepRotamerAggregateError(ValueError):
    pass


def _promote_contexts(
    base_contexts: Sequence[Mapping[str, Any]],
    source_ranks: Mapping[str, int],
) -> list[dict[str, Any]]:
    promoted = []
    observed = set()
    for value in base_contexts:
        record = dict(value)
        context_id = str(record["context_id"])
        if context_id not in source_ranks:
            raise DeepRotamerAggregateError(
                "deep result context is absent from the source sentinel selection"
            )
        if context_id in observed:
            raise DeepRotamerAggregateError("deep result contains duplicate context IDs")
        observed.add(context_id)
        record["deep_rotamer_rank"] = int(record.pop("sentinel_rank"))
        record["source_sentinel_rank"] = int(source_ranks[context_id])
        promoted.append(record)
    if observed != set(source_ranks):
        raise DeepRotamerAggregateError(
            "deep result context coverage differs from the source sentinel selection"
        )
    promoted.sort(key=lambda value: int(value["deep_rotamer_rank"]))
    return promoted


class DeepRotamerAggregator:
    def aggregate(
        self,
        *,
        workplan: Mapping[str, Any],
        contexts: Mapping[str, Any],
        shards: Sequence[Mapping[str, Any]],
        workplan_sha256: str,
        source_aggregate: Mapping[str, Any],
        source_aggregate_sha256: str,
        output_context_limit: int = 32,
        minimum_pass_positions: int = 1,
    ) -> dict[str, Any]:
        accepted_deep_phases = {
            DEEP_SCREEN_PHASE,
            "GENERATION4_GEOMETRY_BOUND_DEEP_ROTAMER_COVERAGE",
        }
        if workplan.get("screen_phase") not in accepted_deep_phases:
            raise DeepRotamerAggregateError("workplan is not a deep-rotamer coverage plan")
        if workplan.get("source_aggregate_sha256") != source_aggregate_sha256:
            raise DeepRotamerAggregateError("deep workplan/source sentinel SHA256 mismatch")
        if workplan.get("source_aggregate_fingerprint") != source_aggregate.get(
            "aggregate_fingerprint"
        ):
            raise DeepRotamerAggregateError("deep workplan/source sentinel fingerprint mismatch")
        selected_source = source_aggregate.get("selected")
        if not isinstance(selected_source, list) or not selected_source:
            raise DeepRotamerAggregateError("source sentinel aggregate selected no contexts")
        source_ranks = {
            str(value["context_id"]): int(value["sentinel_rank"])
            for value in selected_source
        }
        if len(source_ranks) != len(selected_source):
            raise DeepRotamerAggregateError("source sentinel selection contains duplicate contexts")
        if output_context_limit < 1 or minimum_pass_positions < 1:
            raise DeepRotamerAggregateError("deep selection limits must be positive")

        base = RotamerSentinelAggregator().aggregate(
            workplan=workplan,
            contexts=contexts,
            shards=shards,
            workplan_sha256=workplan_sha256,
            output_context_limit=len(source_ranks),
            minimum_pass_positions=minimum_pass_positions,
        )
        promoted = _promote_contexts(base["contexts"], source_ranks)
        eligible = [
            value
            for value in promoted
            if int(value["pass_position_count"]) >= minimum_pass_positions
        ]
        selected = eligible[:output_context_limit]
        selected_family_counts = Counter(value["source_family"] for value in selected)
        maximum_candidates = int(workplan.get("maximum_candidate_screen_count", 0))
        observed_candidates = int(base["candidate_screen_count"])
        core = {
            "contract": DEEP_AGGREGATE_CONTRACT,
            "target_id": workplan["target_id"],
            "deep_workplan_sha256": workplan_sha256,
            "deep_workplan_fingerprint": workplan["workplan_fingerprint"],
            "context_artifact_sha256": workplan["context_artifact_sha256"],
            "source_sentinel_aggregate_sha256": source_aggregate_sha256,
            "source_sentinel_aggregate_fingerprint": source_aggregate[
                "aggregate_fingerprint"
            ],
            "screen_phase": DEEP_SCREEN_PHASE,
            "deep_screen_config": dict(workplan["config"]),
            "source_shard_count": int(base["source_shard_count"]),
            "source_task_count": int(base["source_task_count"]),
            "expected_task_count": int(workplan["task_count"]),
            "maximum_candidate_screen_count": maximum_candidates,
            "candidate_screen_count": observed_candidates,
            "candidate_screen_fraction_of_theoretical_maximum": (
                observed_candidates / maximum_candidates if maximum_candidates else 0.0
            ),
            "status_counts": dict(base["status_counts"]),
            "coarse_geometry_pass_count": int(base["coarse_geometry_pass_count"]),
            "context_count": len(promoted),
            "context_with_pass_count": len(eligible),
            "scaffold_with_pass_count": len(
                {str(value["scaffold_id"]) for value in eligible}
            ),
            "source_family_with_pass_counts": dict(
                sorted(Counter(value["source_family"] for value in eligible).items())
            ),
            "ranking_semantics": "LEXICOGRAPHIC_DEEP_ROTAMER_GEOMETRY_NOT_AFFINITY",
            "ranking_fields": [
                "pass_position_fraction",
                "pass_candidate_fraction",
                "probability_opportunity_anchor_evidence_sum",
                "normalized_coarse_score",
            ],
            "selection": {
                "purpose": "DIRECTIONAL_INTERACTION_GEOMETRY_INPUT",
                "output_context_limit": output_context_limit,
                "minimum_pass_positions": minimum_pass_positions,
                "selected_context_count": len(selected),
                "selected_scaffold_count": len(
                    {str(value["scaffold_id"]) for value in selected}
                ),
                "selected_source_family_counts": dict(
                    sorted(selected_family_counts.items())
                ),
                "selected_context_ids": [value["context_id"] for value in selected],
            },
            "contexts": promoted,
            "selected": selected,
            "deep_rotamer_evaluation_status": "COMPLETE",
            "directional_interaction_geometry_status": "PENDING",
            "simultaneous_sidechain_packing_status": "PENDING",
            "score_is_affinity": False,
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {
            **core,
            "aggregate_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
        }


class DeepRotamerAggregateStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "deep_rotamer_aggregates"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != DEEP_AGGREGATE_CONTRACT:
            raise DeepRotamerAggregateError("unsupported deep aggregate contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise DeepRotamerAggregateError("content-addressed deep aggregate collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise DeepRotamerAggregateError("stored deep aggregate failed SHA256 roundtrip")
        return destination, artifact_sha
