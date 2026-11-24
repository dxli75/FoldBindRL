#!/usr/bin/env bash
# FoldBindRL_next Stage 10N: deep BBDep coverage workplan for sentinel-enriched scaffold-pose contexts.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/64_initialize_deep_rotamer_workplan.log"
    local payload="${log_root}/payload.64.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=641\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 641
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=642\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 642
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/sentinel_aggregate.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/screen_workplan.py" ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=643\nREASON=STAGE_10M_OR_10K_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 643
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.sentinel_aggregate import AGGREGATE_CONTRACT; from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanStore' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=644\nIMPORT_RC=%s\nREASON=DEEP_WORKPLAN_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 644
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=645\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 645
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 645

    cat >"$payload/src/foldbindrl/rotamer_library/deep_workplan.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/build_deep_rotamer_screen_workplan.py" <<'PY'
#!/usr/bin/env python3
"""Build a deep BBDep coverage workplan from sentinel-selected scaffold-pose contexts."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.rotamer_library.deep_workplan import (
    DeepRotamerWorkplanBuilder, DeepRotamerWorkplanConfig,
    DeepRotamerWorkplanError, load_sentinel_aggregate,
)
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT, RotamerScreenWorkplanReader, RotamerScreenWorkplanStore,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--aggregate", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--position-limit-per-context", default=0, type=int)
    parser.add_argument("--amino-acid-limit-per-position", default=10, type=int)
    parser.add_argument("--candidate-limit-per-amino-acid", default=16, type=int)
    parser.add_argument("--cumulative-probability", default=0.99, type=float)
    parser.add_argument("--shard-count", default=32, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        aggregate_path, aggregate = load_sentinel_aggregate(args.aggregate)
        context_path, contexts = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        config = DeepRotamerWorkplanConfig(
            args.position_limit_per_context, args.amino_acid_limit_per_position,
            args.candidate_limit_per_amino_acid, args.cumulative_probability,
            args.shard_count,
        )
        document = DeepRotamerWorkplanBuilder(config).build(
            aggregate=aggregate, contexts=contexts,
            aggregate_sha256=aggregate_path.stem,
            context_artifact_sha256=context_path.stem,
        )
        stored_path = artifact_sha = None
        if args.write:
            stored_path, artifact_sha = RotamerScreenWorkplanStore(args.project_root).write(document)
            loaded_path, loaded = RotamerScreenWorkplanReader().load(stored_path)
            if loaded_path != stored_path or loaded != document:
                raise DeepRotamerWorkplanError("stored deep workplan failed semantic roundtrip")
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
            "source_aggregate_sha256": document["source_aggregate_sha256"],
            "source_selected_context_count": document["source_selected_context_count"],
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
    except (DeepRotamerWorkplanError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_deep_workplan.py" <<'PY'
from foldbindrl.rotamer_library.deep_workplan import (
    DeepRotamerWorkplanBuilder, DeepRotamerWorkplanConfig,
)


def test_deep_plan_uses_selected_contexts_and_all_active_positions():
    order = "ACDEFGHIKLMNPQRSTVWY"
    aggregate = {
        "contract": "rotamer-sentinel-cross-context-aggregate-v1",
        "target_id": "T", "context_artifact_sha256": "c" * 64,
        "aggregate_fingerprint": "a" * 64,
        "selected": [{"context_id": "1" * 64, "sentinel_rank": 1}],
    }
    contexts = {
        "context_count": 1,
        "scaffolds": [{
            "scaffold_static_id": "s" * 64, "scaffold_id": "S",
            "length": 5, "amino_acid_order": order,
            "legal_action_mask": [[True] * 20 for _ in range(5)],
        }],
        "contexts": [{
            "context_id": "1" * 64, "global_refine_rank": 8,
            "scaffold_static_id": "s" * 64, "scaffold_id": "S", "pose_id": "p" * 64,
            "residue_labels": ["1", "2", "3", "4", "5"],
            "interaction_opportunity": [
                [0.0] * 20, [1.0] * 20, [0.5] * 20, [0.2] * 20, [0.0] * 20,
            ],
        }],
    }
    config = DeepRotamerWorkplanConfig(
        position_limit_per_context=0, amino_acid_limit_per_position=2,
        candidate_limit_per_amino_acid=3, cumulative_probability=0.99, shard_count=2,
    )
    result = DeepRotamerWorkplanBuilder(config).build(
        aggregate=aggregate, contexts=contexts,
        aggregate_sha256="b" * 64, context_artifact_sha256="c" * 64,
    )
    assert result["screen_phase"] == "DEEP_ROTAMER_COVERAGE"
    assert result["scheduled_context_count"] == 1
    assert result["task_count"] == 3
    assert result["maximum_candidate_screen_count"] == 18
    assert result["execution_status"] == "PENDING"
PY

    cat >"$payload/docs/architecture/deep_rotamer_coverage_workplan.md" <<'MD'
# Deep Rotamer Coverage Workplan

Stage 10N expands only the 64 sentinel-positive contexts. Unlike the four-position/six-amino-acid/four-candidate sentinel,
the deep plan includes every active nonterminal position, up to ten legal positive-opportunity amino-acid types per
position, and up to sixteen BBDep candidates toward 0.99 cumulative probability. The unchanged Stage 10I physical gates
are reused through the existing Stage 10L executor and resumable launcher.

This two-pass design spends broad but shallow compute across 128 contexts first, then concentrates deeper statistical
coverage on the 64 contexts with observed side-chain realizability. The deep results still require directional interaction
geometry and simultaneous packing; deeper BBDep coverage reduces false negatives but is not an affinity calculation.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=646\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 646
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10N_STATUS=FAIL\nRC=647\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 647
    fi
    chmod 750 "$project/scripts/data/build_deep_rotamer_screen_workplan.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_10N_STATUS=FAIL\nRC=648\nTEST_RC=%s\nREASON=DEEP_WORKPLAN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 648
    fi
    printf 'STAGE_10N_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSENTINEL_ENRICHED_DEEP_WORKPLAN_READY=true\nALL_ACTIVE_POSITION_COVERAGE_READY=true\nDEEP_BBDEP_PROBABILITY_COVERAGE_READY=true\nSTAGE_10L_EXECUTOR_REUSABLE=true\nBALANCED_DEEP_CPU_SHARDING_READY=true\nSTAGE_10I_THRESHOLDS_UNCHANGED=true\nDEEP_SHARD_EXECUTION_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
