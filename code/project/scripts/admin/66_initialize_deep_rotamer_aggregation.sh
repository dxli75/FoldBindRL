#!/usr/bin/env bash
# FoldBindRL_next Stage 10P: aggregate completed deep-rotamer shards and select contexts for directional geometry.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/66_initialize_deep_rotamer_aggregation.log"
    local payload="${log_root}/payload.66.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=661\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 661
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=662\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 662
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/sentinel_aggregate.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/deep_workplan.py" ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=663\nREASON=STAGE_10M_OR_10N_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 663
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.sentinel_aggregate import RotamerSentinelAggregator, load_complete_shards; from foldbindrl.rotamer_library.deep_workplan import load_sentinel_aggregate' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=664\nIMPORT_RC=%s\nREASON=DEEP_AGGREGATION_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 664
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=665\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 665
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 665

    cat >"$payload/src/foldbindrl/rotamer_library/deep_aggregate.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/aggregate_deep_rotamer_shards.py" <<'PY'
#!/usr/bin/env python3
"""Aggregate all deep-rotamer shards and select inputs for directional geometry."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed
from foldbindrl.rotamer_library.deep_aggregate import (
    DeepRotamerAggregateError,
    DeepRotamerAggregator,
    DeepRotamerAggregateStore,
)
from foldbindrl.rotamer_library.deep_workplan import load_sentinel_aggregate
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT,
    RotamerScreenWorkplanReader,
)
from foldbindrl.rotamer_library.sentinel_aggregate import load_complete_shards


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--source-sentinel-aggregate", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--output-context-limit", default=32, type=int)
    parser.add_argument("--minimum-pass-positions", default=1, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project_root = args.project_root.resolve()
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        context_path, contexts = load_content_addressed(
            args.context_artifact, CONTEXT_CONTRACT
        )
        source_path, source = load_sentinel_aggregate(args.source_sentinel_aggregate)
        if context_path.stem != workplan["context_artifact_sha256"]:
            raise DeepRotamerAggregateError(
                "deep workplan/context artifact provenance mismatch"
            )
        expected_root = (
            project_root / "cache" / "rotamer_screen_shards" / workplan_path.stem
        )
        if args.shard_root.resolve() != expected_root:
            raise DeepRotamerAggregateError(
                "shard root differs from content-addressed deep-workplan root"
            )
        shards = load_complete_shards(expected_root, workplan)
        document = DeepRotamerAggregator().aggregate(
            workplan=workplan,
            contexts=contexts,
            shards=shards,
            workplan_sha256=workplan_path.stem,
            source_aggregate=source,
            source_aggregate_sha256=source_path.stem,
            output_context_limit=args.output_context_limit,
            minimum_pass_positions=args.minimum_pass_positions,
        )
        stored_path = artifact_sha = None
        roundtrip_verified = False
        if args.write:
            stored_path, artifact_sha = DeepRotamerAggregateStore(project_root).write(
                document
            )
            roundtrip_verified = stored_path.read_bytes() == canonical(document)
            if not roundtrip_verified:
                raise DeepRotamerAggregateError(
                    "stored deep aggregate failed semantic roundtrip"
                )
        selected = document["selected"]
        print(
            json.dumps(
                {
                    "status": "PASS",
                    "artifact_sha256": artifact_sha,
                    "cache_path": str(stored_path) if stored_path else None,
                    "target_id": document["target_id"],
                    "source_shard_count": document["source_shard_count"],
                    "source_task_count": document["source_task_count"],
                    "expected_task_count": document["expected_task_count"],
                    "maximum_candidate_screen_count": document[
                        "maximum_candidate_screen_count"
                    ],
                    "candidate_screen_count": document["candidate_screen_count"],
                    "candidate_screen_fraction_of_theoretical_maximum": document[
                        "candidate_screen_fraction_of_theoretical_maximum"
                    ],
                    "status_counts": document["status_counts"],
                    "coarse_geometry_pass_count": document[
                        "coarse_geometry_pass_count"
                    ],
                    "context_count": document["context_count"],
                    "context_with_pass_count": document["context_with_pass_count"],
                    "scaffold_with_pass_count": document["scaffold_with_pass_count"],
                    "source_family_with_pass_counts": document[
                        "source_family_with_pass_counts"
                    ],
                    "selected_context_count": document["selection"][
                        "selected_context_count"
                    ],
                    "selected_scaffold_count": document["selection"][
                        "selected_scaffold_count"
                    ],
                    "selected_source_family_counts": document["selection"][
                        "selected_source_family_counts"
                    ],
                    "ranking_semantics": document["ranking_semantics"],
                    "top_context": selected[0] if selected else None,
                    "deep_rotamer_evaluation_status": document[
                        "deep_rotamer_evaluation_status"
                    ],
                    "directional_interaction_geometry_status": document[
                        "directional_interaction_geometry_status"
                    ],
                    "simultaneous_sidechain_packing_status": document[
                        "simultaneous_sidechain_packing_status"
                    ],
                    "production_rotamer_feasibility_ready": False,
                    "production_mcts_eligible": False,
                    "production_rl_training_eligible": False,
                    "roundtrip_verified": roundtrip_verified,
                    "written": args.write,
                },
                sort_keys=True,
            )
        )
        return 0
    except (DeepRotamerAggregateError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_deep_aggregate.py" <<'PY'
import pytest

from foldbindrl.rotamer_library.deep_aggregate import (
    DeepRotamerAggregateError,
    _promote_contexts,
)


def test_promote_contexts_preserves_source_rank_and_assigns_deep_rank():
    base = [
        {"context_id": "b", "sentinel_rank": 1},
        {"context_id": "a", "sentinel_rank": 2},
    ]
    result = _promote_contexts(base, {"a": 1, "b": 2})
    assert [value["context_id"] for value in result] == ["b", "a"]
    assert result[0]["deep_rotamer_rank"] == 1
    assert result[0]["source_sentinel_rank"] == 2
    assert "sentinel_rank" not in result[0]


def test_promote_contexts_rejects_incomplete_deep_coverage():
    with pytest.raises(DeepRotamerAggregateError):
        _promote_contexts(
            [{"context_id": "a", "sentinel_rank": 1}],
            {"a": 1, "b": 2},
        )
PY

    cat >"$payload/docs/architecture/deep_rotamer_aggregation.md" <<'MD'
# Deep Rotamer Aggregation

Stage 10P consumes the complete namespaced output of the 32-shard deep BBDep screen. It verifies the content-addressed
workplan, all shard IDs, every planned task ID, per-task candidate/status totals, and the link to the original sentinel
selection before producing a new deep-specific artifact.

The ranking remains geometric evidence, not binding affinity. It favors scaffold-pose contexts with feasible rotamers at
more active positions, a larger fraction of passing candidates, stronger probability/opportunity/anchor evidence, and then
the earlier normalized backbone-pose score. The selected Top-32 contexts become the bounded input to directional hydrogen
bond, charge-pair, aromatic and hydrophobic geometry checks.

Completion of this stage means deep independent side-chain realizability has been measured. It does not yet prove that
several side chains can coexist without mutual clashes, so production MCTS and RL remain gated until directional geometry
and simultaneous packing are complete.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=666\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 666
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=667\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 667
    fi
    chmod 750 "$project/scripts/data/aggregate_deep_rotamer_shards.py" \
        >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" \
        "$project/tests/unit/input" "$project/tests/unit/scaffold_library" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/terminal" "$project/tests/unit/workers" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10P_STATUS=FAIL\nRC=668\nTEST_RC=%s\nREASON=DEEP_AGGREGATION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 668
    fi
    printf 'STAGE_10P_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSTRICT_DEEP_SHARD_AGGREGATION_READY=true\nEXACT_DEEP_TASK_COVERAGE_READY=true\nDEEP_ROTAMER_RANKING_READY=true\nDIRECTIONAL_CONTEXT_SELECTION_READY=true\nDEEP_AGGREGATION_EXECUTION_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_ROTAMER_FEASIBILITY_READY=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
