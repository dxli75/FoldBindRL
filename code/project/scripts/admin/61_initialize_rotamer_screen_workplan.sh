#!/usr/bin/env bash
# FoldBindRL_next Stage 10K: deterministic sentinel workplan for cross-context explicit-rotamer screening.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/61_initialize_rotamer_screen_workplan.log"
    local payload="${log_root}/payload.61.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=611\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 611
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=612\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 612
    fi
    if [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/geometric_profile.py" ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=613\nREASON=STAGE_9K_OR_10J_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 613
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.context.generalized_multi_scaffold import load_content_addressed; from foldbindrl.rotamer_library.geometric_profile import summarize_observations' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=614\nIMPORT_RC=%s\nREASON=WORKPLAN_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 614
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=615\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 615
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 615

    cat >"$payload/src/foldbindrl/rotamer_library/screen_workplan.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/build_rotamer_screen_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Build a deterministic budgeted sentinel workplan over generalized scaffold-pose contexts."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT, RotamerScreenWorkplanBuilder, RotamerScreenWorkplanConfig,
    RotamerScreenWorkplanError, RotamerScreenWorkplanReader, RotamerScreenWorkplanStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--context-limit", default=128, type=int)
    parser.add_argument("--position-limit-per-context", default=4, type=int)
    parser.add_argument("--amino-acid-limit-per-position", default=6, type=int)
    parser.add_argument("--candidate-limit-per-amino-acid", default=4, type=int)
    parser.add_argument("--cumulative-probability", default=0.90, type=float)
    parser.add_argument("--shard-count", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        context_path, collection = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        config = RotamerScreenWorkplanConfig(
            args.context_limit, args.position_limit_per_context,
            args.amino_acid_limit_per_position, args.candidate_limit_per_amino_acid,
            args.cumulative_probability, args.shard_count,
        )
        document = RotamerScreenWorkplanBuilder(config).build(
            collection, context_artifact_sha256=context_path.stem
        )
        stored_path = artifact_sha = None
        if args.write:
            stored_path, artifact_sha = RotamerScreenWorkplanStore(args.project_root).write(document)
            loaded_path, loaded = RotamerScreenWorkplanReader().load(stored_path)
            if loaded_path != stored_path or loaded != document:
                raise RotamerScreenWorkplanError("stored workplan failed semantic roundtrip")
        task_counts = [
            sum(int(task["shard_id"]) == shard for task in document["tasks"])
            for shard in range(config.shard_count)
        ]
        loads = document["shard_candidate_screen_loads"]
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "workplan_fingerprint": document["workplan_fingerprint"],
            "source_context_count": document["source_context_count"],
            "scheduled_context_count": document["scheduled_context_count"],
            "scheduled_scaffold_count": document["scheduled_scaffold_count"],
            "task_count": document["task_count"],
            "maximum_candidate_screen_count": document["maximum_candidate_screen_count"],
            "shard_count": config.shard_count,
            "tasks_per_shard_minimum": min(task_counts),
            "tasks_per_shard_maximum": max(task_counts),
            "candidate_screens_per_shard_minimum": min(loads),
            "candidate_screens_per_shard_maximum": max(loads),
            "candidate_screens_per_shard_median": statistics.median(loads),
            "screen_phase": document["screen_phase"],
            "execution_status": document["execution_status"],
            "threshold_policy": document["threshold_policy"],
            "directional_interaction_geometry_status": document["directional_interaction_geometry_status"],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": bool(args.write), "written": args.write,
        }, sort_keys=True)); return 0
    except (RotamerScreenWorkplanError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_screen_workplan.py" <<'PY'
from foldbindrl.rotamer_library.screen_workplan import (
    RotamerScreenWorkplanBuilder, RotamerScreenWorkplanConfig,
)


def _collection():
    order = "ACDEFGHIKLMNPQRSTVWY"
    mask = [[True] * 20 for _ in range(5)]
    scaffold = {
        "scaffold_static_id": "s" * 64, "scaffold_id": "HHH_TEST",
        "length": 5, "amino_acid_order": order, "legal_action_mask": mask,
    }
    contexts = []
    for rank in range(1, 4):
        rows = [[0.0] * 20 for _ in range(5)]
        rows[1][8] = 2.0; rows[2][1] = 1.0; rows[3][14] = 0.5
        contexts.append({
            "global_refine_rank": rank, "context_id": str(rank) * 64,
            "scaffold_static_id": "s" * 64, "scaffold_id": "HHH_TEST",
            "pose_id": str(rank + 3) * 64,
            "residue_labels": ["1", "2", "3", "4", "5"],
            "interaction_opportunity": rows,
        })
    return {
        "contract": "generalized-multi-scaffold-pose-context-collection-v1",
        "target_id": "target", "context_count": 3,
        "scaffolds": [scaffold], "contexts": contexts,
    }


def test_sentinel_plan_is_budgeted_balanced_and_deterministic():
    config = RotamerScreenWorkplanConfig(
        context_limit=2, position_limit_per_context=2,
        amino_acid_limit_per_position=1, candidate_limit_per_amino_acid=4,
        cumulative_probability=0.9, shard_count=2,
    )
    builder = RotamerScreenWorkplanBuilder(config)
    first = builder.build(_collection(), context_artifact_sha256="a" * 64)
    second = builder.build(_collection(), context_artifact_sha256="a" * 64)
    assert first == second
    assert first["scheduled_context_count"] == 2
    assert first["task_count"] == 4
    assert first["maximum_candidate_screen_count"] == 16
    assert first["shard_candidate_screen_loads"] == [8, 8]
    assert first["execution_status"] == "PENDING"
PY

    cat >"$payload/docs/architecture/rotamer_screen_sentinel_workplan.md" <<'MD'
# Cross-context Rotamer Sentinel Workplan

Stage 10K inserts an explicit side-chain realizability cascade between geometric pose ranking and expensive directional or
joint-packing evaluation. The first sentinel pass samples the top 128 coarse-ranked contexts, four highest-opportunity
positions per context, six amino-acid types per position, and at most four BBDep candidates per amino acid. This caps the
planned screen at 12,288 candidate expansions instead of immediately expanding every Lx20 action in all 512 contexts.

Tasks are deterministic, content identified, and load balanced across 32 CPU shards by maximum candidate-screen count.
Stage 10I thresholds remain unchanged. Sentinel results will support cross-scaffold/context reranking; only enriched
contexts proceed to deeper probability-mass coverage, directional hydrogen-bond geometry, and simultaneous side-chain
packing. Planning does not execute screens and cannot enable production MCTS/RL.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=616\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 616
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=617\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 617
    fi
    chmod 750 "$project/scripts/data/build_rotamer_screen_workplan.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10K_STATUS=FAIL\nRC=618\nTEST_RC=%s\nREASON=ROTAMER_WORKPLAN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 618
    fi
    printf 'STAGE_10K_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nCROSS_CONTEXT_SENTINEL_WORKPLAN_READY=true\nDETERMINISTIC_ROTAMER_TASK_IDS_READY=true\nCANDIDATE_SCREEN_BUDGET_READY=true\nBALANCED_CPU_SHARDING_READY=true\nSTAGE_10I_THRESHOLDS_UNCHANGED=true\nSENTINEL_EXECUTION_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
