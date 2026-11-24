"""Deep BBDep coverage workplan over sentinel-enriched scaffold-pose contexts."""

from __future__ import annotations

import hashlib
import json
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .screen_workplan import WORKPLAN_CONTRACT
from .sentinel_aggregate import AGGREGATE_CONTRACT


class DeepRotamerWorkplanError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class DeepRotamerWorkplanConfig:
    position_limit_per_context: int = 0
    amino_acid_limit_per_position: int = 10
    candidate_limit_per_amino_acid: int = 16
    cumulative_probability: float = 0.99
    shard_count: int = 32

    def __post_init__(self) -> None:
        if self.position_limit_per_context < 0:
            raise DeepRotamerWorkplanError("position limit cannot be negative")
        if min(
            self.amino_acid_limit_per_position,
            self.candidate_limit_per_amino_acid,
            self.shard_count,
        ) < 1:
            raise DeepRotamerWorkplanError("deep workplan limits and shard count must be positive")
        if not 0.0 < self.cumulative_probability <= 1.0:
            raise DeepRotamerWorkplanError("cumulative probability must be in (0, 1]")


def _identity(document: Any) -> str:
    return hashlib.sha256(canonical(document)).hexdigest()


def load_sentinel_aggregate(source: str | Path) -> tuple[Path, Mapping[str, Any]]:
    path = Path(source).resolve()
    if not path.is_file() or sha256_file(path) != path.stem:
        raise DeepRotamerWorkplanError("sentinel aggregate is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise DeepRotamerWorkplanError("sentinel aggregate is not valid JSON") from error
    if document.get("contract") != AGGREGATE_CONTRACT:
        raise DeepRotamerWorkplanError("unsupported sentinel aggregate contract")
    selected = document.get("selected")
    if not isinstance(selected, list) or not selected:
        raise DeepRotamerWorkplanError("sentinel aggregate selected no contexts")
    if len({str(value.get("context_id", "")) for value in selected}) != len(selected):
        raise DeepRotamerWorkplanError("sentinel aggregate selected duplicate context IDs")
    return path, document


class DeepRotamerWorkplanBuilder:
    def __init__(self, config: DeepRotamerWorkplanConfig | None = None) -> None:
        self.config = config or DeepRotamerWorkplanConfig()

    def build(
        self, *, aggregate: Mapping[str, Any], contexts: Mapping[str, Any],
        aggregate_sha256: str, context_artifact_sha256: str,
    ) -> dict[str, Any]:
        if aggregate.get("contract") != AGGREGATE_CONTRACT:
            raise DeepRotamerWorkplanError("unsupported sentinel aggregate contract")
        if aggregate.get("context_artifact_sha256") != context_artifact_sha256:
            raise DeepRotamerWorkplanError("aggregate/context artifact provenance mismatch")
        context_by_id = {str(value["context_id"]): value for value in contexts.get("contexts", [])}
        static_by_id = {str(value["scaffold_static_id"]): value for value in contexts.get("scaffolds", [])}
        tasks = []
        selected = sorted(aggregate["selected"], key=lambda value: int(value["sentinel_rank"]))
        for selected_context in selected:
            context_id = str(selected_context["context_id"])
            if context_id not in context_by_id:
                raise DeepRotamerWorkplanError("selected context is absent from generalized contexts")
            context = context_by_id[context_id]
            static_id = str(context["scaffold_static_id"])
            if static_id not in static_by_id:
                raise DeepRotamerWorkplanError("selected context static scaffold is absent")
            static = static_by_id[static_id]
            order = str(static["amino_acid_order"])
            mask = static["legal_action_mask"]
            opportunities = context["interaction_opportunity"]
            labels = context["residue_labels"]
            length = int(static["length"])
            if len(order) != 20 or len(mask) != length or len(opportunities) != length \
                    or len(labels) != length:
                raise DeepRotamerWorkplanError("selected context Lx20/static dimensions are inconsistent")
            positions = []
            for position, row in enumerate(opportunities):
                if position == 0 or position == length - 1:
                    continue
                if len(row) != 20 or len(mask[position]) != 20:
                    raise DeepRotamerWorkplanError("selected context row is not width 20")
                amino_acids = [
                    {"amino_acid": order[index], "opportunity": float(value)}
                    for index, value in enumerate(row)
                    if bool(mask[position][index]) and float(value) > 0.0
                ]
                amino_acids.sort(key=lambda value: (-value["opportunity"], value["amino_acid"]))
                if amino_acids:
                    positions.append((amino_acids[0]["opportunity"], position, amino_acids))
            positions.sort(key=lambda value: (-value[0], value[1]))
            if self.config.position_limit_per_context > 0:
                positions = positions[:self.config.position_limit_per_context]
            for maximum, position, amino_acids in positions:
                selected_amino_acids = amino_acids[:self.config.amino_acid_limit_per_position]
                identity = {
                    "contract": "rotamer-screen-deep-task-v1",
                    "aggregate_sha256": aggregate_sha256,
                    "context_artifact_sha256": context_artifact_sha256,
                    "context_id": context_id,
                    "residue_index_zero_based": position,
                    "amino_acids": selected_amino_acids,
                    "candidate_limit_per_amino_acid": self.config.candidate_limit_per_amino_acid,
                    "cumulative_probability": self.config.cumulative_probability,
                }
                tasks.append({
                    "task_id": _identity(identity),
                    "sentinel_rank": int(selected_context["sentinel_rank"]),
                    "global_refine_rank": int(context["global_refine_rank"]),
                    "context_id": context_id,
                    "scaffold_static_id": static_id,
                    "scaffold_id": context["scaffold_id"],
                    "pose_id": context["pose_id"],
                    "residue_index_zero_based": position,
                    "residue_label": str(labels[position]),
                    "maximum_opportunity": maximum,
                    "amino_acids": selected_amino_acids,
                    "candidate_limit_per_amino_acid": self.config.candidate_limit_per_amino_acid,
                    "cumulative_probability": self.config.cumulative_probability,
                    "maximum_candidate_screen_count": (
                        len(selected_amino_acids) * self.config.candidate_limit_per_amino_acid
                    ),
                })
        if not tasks:
            raise DeepRotamerWorkplanError("deep configuration scheduled no tasks")
        shard_loads = [0] * self.config.shard_count
        assignments = {}
        for task in sorted(tasks, key=lambda value: (-value["maximum_candidate_screen_count"], value["task_id"])):
            shard_id = min(range(self.config.shard_count), key=lambda value: (shard_loads[value], value))
            assignments[task["task_id"]] = shard_id
            shard_loads[shard_id] += task["maximum_candidate_screen_count"]
        for task in tasks:
            task["shard_id"] = assignments[task["task_id"]]
        tasks.sort(key=lambda value: (
            value["sentinel_rank"], value["residue_index_zero_based"], value["task_id"]
        ))
        core = {
            "contract": WORKPLAN_CONTRACT,
            "target_id": aggregate["target_id"],
            "context_artifact_sha256": context_artifact_sha256,
            "source_context_count": int(contexts["context_count"]),
            "source_aggregate_sha256": aggregate_sha256,
            "source_aggregate_fingerprint": aggregate["aggregate_fingerprint"],
            "source_selected_context_count": len(selected),
            "config": asdict(self.config),
            "screen_phase": "DEEP_ROTAMER_COVERAGE",
            "task_count": len(tasks),
            "scheduled_context_count": len({task["context_id"] for task in tasks}),
            "scheduled_scaffold_count": len({task["scaffold_id"] for task in tasks}),
            "maximum_candidate_screen_count": sum(
                task["maximum_candidate_screen_count"] for task in tasks
            ),
            "shard_candidate_screen_loads": shard_loads,
            "tasks": tasks,
            "execution_status": "PENDING",
            "threshold_policy": "STAGE_10I_THRESHOLDS_UNCHANGED",
            "directional_interaction_geometry_status": "PENDING_AFTER_DEEP_COVERAGE",
            "simultaneous_sidechain_packing_status": "PENDING_AFTER_DIRECTIONAL_SELECTION",
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {**core, "workplan_fingerprint": _identity(core)}
