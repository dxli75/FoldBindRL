"""Content-addressed workplans for budgeted cross-context explicit-rotamer sentinel screening."""

from __future__ import annotations

import hashlib
import json
import os
import statistics
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file


WORKPLAN_CONTRACT = "rotamer-screen-sentinel-workplan-v1"
CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"


class RotamerScreenWorkplanError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class RotamerScreenWorkplanConfig:
    context_limit: int = 128
    position_limit_per_context: int = 4
    amino_acid_limit_per_position: int = 6
    candidate_limit_per_amino_acid: int = 4
    cumulative_probability: float = 0.90
    shard_count: int = 32

    def __post_init__(self) -> None:
        integers = (
            self.context_limit, self.position_limit_per_context,
            self.amino_acid_limit_per_position, self.candidate_limit_per_amino_acid,
            self.shard_count,
        )
        if any(value < 1 for value in integers):
            raise RotamerScreenWorkplanError("workplan limits and shard count must be positive")
        if not 0.0 < self.cumulative_probability <= 1.0:
            raise RotamerScreenWorkplanError("cumulative probability must be in (0, 1]")


def _identity(document: Any) -> str:
    return hashlib.sha256(canonical(document)).hexdigest()


class RotamerScreenWorkplanBuilder:
    def __init__(self, config: RotamerScreenWorkplanConfig | None = None) -> None:
        self.config = config or RotamerScreenWorkplanConfig()

    def build(self, collection: Mapping[str, Any], *, context_artifact_sha256: str) -> dict[str, Any]:
        if collection.get("contract") != CONTEXT_CONTRACT:
            raise RotamerScreenWorkplanError("unsupported generalized context contract")
        contexts = collection.get("contexts")
        scaffolds = collection.get("scaffolds")
        if not isinstance(contexts, list) or not isinstance(scaffolds, list) or not contexts or not scaffolds:
            raise RotamerScreenWorkplanError("generalized context collection is empty")
        static_by_id = {str(item["scaffold_static_id"]): item for item in scaffolds}
        ranked_contexts = sorted(contexts, key=lambda item: int(item["global_refine_rank"]))
        selected_contexts = ranked_contexts[:self.config.context_limit]
        tasks = []
        for context in selected_contexts:
            static_id = str(context["scaffold_static_id"])
            if static_id not in static_by_id:
                raise RotamerScreenWorkplanError("context refers to absent static scaffold")
            static = static_by_id[static_id]
            order = str(static["amino_acid_order"])
            mask = static["legal_action_mask"]
            opportunities = context["interaction_opportunity"]
            labels = context["residue_labels"]
            length = int(static["length"])
            if len(order) != 20 or len(mask) != length or len(opportunities) != length \
                    or len(labels) != length:
                raise RotamerScreenWorkplanError("context Lx20/static dimensions are inconsistent")
            position_records = []
            for position, row in enumerate(opportunities):
                if position == 0 or position == length - 1:
                    continue
                if len(row) != 20 or len(mask[position]) != 20:
                    raise RotamerScreenWorkplanError("context opportunity/mask row is not width 20")
                amino_acids = [
                    {"amino_acid": order[index], "opportunity": float(value)}
                    for index, value in enumerate(row)
                    if bool(mask[position][index]) and float(value) > 0.0
                ]
                amino_acids.sort(key=lambda value: (-value["opportunity"], value["amino_acid"]))
                if amino_acids:
                    position_records.append((amino_acids[0]["opportunity"], position, amino_acids))
            position_records.sort(key=lambda value: (-value[0], value[1]))
            for maximum, position, amino_acids in position_records[:self.config.position_limit_per_context]:
                selected_amino_acids = amino_acids[:self.config.amino_acid_limit_per_position]
                identity = {
                    "contract": "rotamer-screen-sentinel-task-v1",
                    "context_artifact_sha256": context_artifact_sha256,
                    "context_id": context["context_id"],
                    "residue_index_zero_based": position,
                    "amino_acids": selected_amino_acids,
                    "candidate_limit_per_amino_acid": self.config.candidate_limit_per_amino_acid,
                    "cumulative_probability": self.config.cumulative_probability,
                }
                tasks.append({
                    "task_id": _identity(identity),
                    "global_refine_rank": int(context["global_refine_rank"]),
                    "context_id": context["context_id"],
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
            raise RotamerScreenWorkplanError("sentinel configuration scheduled no rotamer tasks")

        shard_loads = [0] * self.config.shard_count
        assignment = {}
        for task in sorted(tasks, key=lambda value: (-value["maximum_candidate_screen_count"], value["task_id"])):
            shard_id = min(range(self.config.shard_count), key=lambda index: (shard_loads[index], index))
            assignment[task["task_id"]] = shard_id
            shard_loads[shard_id] += task["maximum_candidate_screen_count"]
        for task in tasks:
            task["shard_id"] = assignment[task["task_id"]]
        tasks.sort(key=lambda value: (
            value["global_refine_rank"], value["residue_index_zero_based"], value["task_id"]
        ))
        scheduled_context_count = len({str(task["context_id"]) for task in tasks})
        scheduled_scaffold_count = len({str(task["scaffold_id"]) for task in tasks})
        maximum_candidate_screens = sum(task["maximum_candidate_screen_count"] for task in tasks)
        core = {
            "contract": WORKPLAN_CONTRACT,
            "target_id": collection["target_id"],
            "context_artifact_sha256": context_artifact_sha256,
            "source_context_count": int(collection["context_count"]),
            "config": asdict(self.config),
            "screen_phase": "SENTINEL_COARSE_GEOMETRY",
            "task_count": len(tasks),
            "scheduled_context_count": scheduled_context_count,
            "scheduled_scaffold_count": scheduled_scaffold_count,
            "maximum_candidate_screen_count": maximum_candidate_screens,
            "shard_candidate_screen_loads": shard_loads,
            "tasks": tasks,
            "execution_status": "PENDING",
            "threshold_policy": "STAGE_10I_THRESHOLDS_UNCHANGED",
            "directional_interaction_geometry_status": "PENDING_AFTER_SENTINEL_SELECTION",
            "simultaneous_sidechain_packing_status": "PENDING_AFTER_SENTINEL_SELECTION",
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {**core, "workplan_fingerprint": _identity(core)}


class RotamerScreenWorkplanStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "rotamer_screen_workplans"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != WORKPLAN_CONTRACT:
            raise RotamerScreenWorkplanError("unsupported workplan contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise RotamerScreenWorkplanError("content-addressed workplan collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload); os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise RotamerScreenWorkplanError("stored workplan failed roundtrip SHA256")
        return destination, artifact_sha


class RotamerScreenWorkplanReader:
    def load(self, source: str | Path) -> tuple[Path, Mapping[str, Any]]:
        path = Path(source).resolve()
        if not path.is_file() or sha256_file(path) != path.stem:
            raise RotamerScreenWorkplanError("workplan path is absent or not content addressed")
        try:
            document = json.loads(path.read_bytes())
        except json.JSONDecodeError as error:
            raise RotamerScreenWorkplanError("workplan is not valid JSON") from error
        if document.get("contract") != WORKPLAN_CONTRACT:
            raise RotamerScreenWorkplanError("unsupported workplan contract")
        tasks = document.get("tasks")
        if not isinstance(tasks, list) or len(tasks) != int(document.get("task_count", -1)):
            raise RotamerScreenWorkplanError("workplan task inventory is inconsistent")
        if len({str(task.get("task_id", "")) for task in tasks}) != len(tasks):
            raise RotamerScreenWorkplanError("workplan task IDs are not unique")
        return path, document
