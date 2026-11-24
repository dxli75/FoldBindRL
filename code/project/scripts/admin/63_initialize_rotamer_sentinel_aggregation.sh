#!/usr/bin/env bash
# FoldBindRL_next Stage 10M: strict 32-shard aggregation and cross-context rotamer-evidence ranking.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/63_initialize_rotamer_sentinel_aggregation.log"
    local payload="${log_root}/payload.63.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=631\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 631
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=632\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 632
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/screen_shard.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/screen_workplan.py" ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=633\nREASON=STAGE_10L_OR_10K_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 633
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.screen_shard import SHARD_CONTRACT; from foldbindrl.rotamer_library.screen_workplan import RotamerScreenWorkplanReader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=634\nIMPORT_RC=%s\nREASON=SENTINEL_AGGREGATION_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 634
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=635\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 635
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 635

    cat >"$payload/src/foldbindrl/rotamer_library/sentinel_aggregate.py" <<'PY'
"""Strict sentinel shard inventory validation and cross-context rotamer-evidence ranking."""

from __future__ import annotations

import hashlib
import json
import os
import re
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file

from .geometric_screen import PASS_STATUS
from .screen_shard import SHARD_CONTRACT
from .screen_workplan import WORKPLAN_CONTRACT


AGGREGATE_CONTRACT = "rotamer-sentinel-cross-context-aggregate-v1"
_SHARD_NAME = re.compile(r"^shard_([0-9]{3})_([0-9a-f]{64})[.]json$")


class RotamerSentinelAggregateError(ValueError):
    pass


def load_complete_shards(shard_root: str | Path, workplan: Mapping[str, Any]) -> tuple[Mapping[str, Any], ...]:
    root = Path(shard_root).resolve()
    expected_count = int(workplan.get("config", {}).get("shard_count", -1))
    if not root.is_dir() or expected_count < 1:
        raise RotamerSentinelAggregateError("shard root or expected shard count is invalid")
    if list(root.glob("*.tmp.*")):
        raise RotamerSentinelAggregateError("temporary shard files remain in shard root")
    paths = sorted(root.glob("shard_*.json"))
    if len(paths) != expected_count:
        raise RotamerSentinelAggregateError(
            f"expected {expected_count} sentinel shards, observed {len(paths)}"
        )
    documents = []
    observed_ids = set()
    for path in paths:
        match = _SHARD_NAME.fullmatch(path.name)
        if match is None or sha256_file(path) != match.group(2):
            raise RotamerSentinelAggregateError(f"shard filename/content SHA256 mismatch: {path.name}")
        try:
            document = json.loads(path.read_bytes())
        except json.JSONDecodeError as error:
            raise RotamerSentinelAggregateError(f"shard is not valid JSON: {path.name}") from error
        shard_id = int(match.group(1))
        if document.get("contract") != SHARD_CONTRACT or int(document.get("shard_id", -1)) != shard_id:
            raise RotamerSentinelAggregateError("shard contract or ID differs from filename")
        if document.get("workplan_fingerprint") != workplan.get("workplan_fingerprint"):
            raise RotamerSentinelAggregateError("shard workplan fingerprint mismatch")
        if shard_id in observed_ids:
            raise RotamerSentinelAggregateError("duplicate sentinel shard ID")
        observed_ids.add(shard_id); documents.append(document)
    if observed_ids != set(range(expected_count)):
        raise RotamerSentinelAggregateError("sentinel shard ID coverage is incomplete")
    return tuple(sorted(documents, key=lambda value: int(value["shard_id"])))


class RotamerSentinelAggregator:
    def aggregate(
        self, *, workplan: Mapping[str, Any], contexts: Mapping[str, Any],
        shards: Sequence[Mapping[str, Any]], workplan_sha256: str,
        output_context_limit: int = 64, minimum_pass_positions: int = 1,
    ) -> dict[str, Any]:
        if workplan.get("contract") != WORKPLAN_CONTRACT:
            raise RotamerSentinelAggregateError("unsupported workplan contract")
        if output_context_limit < 1 or minimum_pass_positions < 1:
            raise RotamerSentinelAggregateError("aggregate selection limits must be positive")
        context_by_id = {str(item["context_id"]): item for item in contexts.get("contexts", [])}
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts.get("scaffolds", [])}
        expected_task_ids = {str(task["task_id"]) for task in workplan["tasks"]}
        observed_task_ids = []
        task_results = []
        shard_status = Counter()
        candidate_total = 0
        for shard in shards:
            if shard.get("workplan_sha256") != workplan_sha256:
                raise RotamerSentinelAggregateError("shard workplan SHA256 mismatch")
            if shard.get("context_artifact_sha256") != workplan.get("context_artifact_sha256"):
                raise RotamerSentinelAggregateError("shard context provenance mismatch")
            results = shard.get("task_results")
            if not isinstance(results, list) or len(results) != int(shard.get("task_count", -1)):
                raise RotamerSentinelAggregateError("shard task result inventory is inconsistent")
            local_status = Counter()
            local_candidates = 0
            for result in results:
                task_id = str(result["task_id"])
                observed_task_ids.append(task_id); task_results.append(result)
                counts = Counter({str(key): int(value) for key, value in result["status_counts"].items()})
                if sum(counts.values()) != int(result["candidate_count"]):
                    raise RotamerSentinelAggregateError("task candidate/status counts differ")
                if counts.get(PASS_STATUS, 0) != int(result["coarse_geometry_pass_count"]):
                    raise RotamerSentinelAggregateError("task pass count differs from status inventory")
                if len(result.get("pass_candidates", [])) != counts.get(PASS_STATUS, 0):
                    raise RotamerSentinelAggregateError("task pass records differ from pass count")
                local_status.update(counts); local_candidates += sum(counts.values())
            if dict(sorted(local_status.items())) != dict(sorted(shard["status_counts"].items())) \
                    or local_candidates != int(shard["candidate_screen_count"]):
                raise RotamerSentinelAggregateError("shard summary differs from task results")
            shard_status.update(local_status); candidate_total += local_candidates
        if len(observed_task_ids) != len(set(observed_task_ids)):
            raise RotamerSentinelAggregateError("task result IDs are duplicated across shards")
        if set(observed_task_ids) != expected_task_ids:
            raise RotamerSentinelAggregateError("task result coverage differs from workplan")

        by_context = defaultdict(list)
        for result in task_results:
            by_context[str(result["context_id"])].append(result)
        context_summaries = []
        for context_id, results in by_context.items():
            if context_id not in context_by_id:
                raise RotamerSentinelAggregateError("task result context is absent from source artifact")
            context = context_by_id[context_id]
            static_id = str(context["scaffold_static_id"])
            if static_id not in static_by_id:
                raise RotamerSentinelAggregateError("context static scaffold is absent")
            static = static_by_id[static_id]
            counts = Counter()
            pass_candidates = []
            pass_positions = []
            candidate_count = 0
            for result in results:
                result_counts = Counter({str(key): int(value) for key, value in result["status_counts"].items()})
                counts.update(result_counts); candidate_count += int(result["candidate_count"])
                if int(result["coarse_geometry_pass_count"]) > 0:
                    pass_positions.append(str(result["residue_label"]))
                    for record in result["pass_candidates"]:
                        pass_candidates.append((result, record))
            pass_count = counts.get(PASS_STATUS, 0)
            task_count = len(results)
            best_pass = max(
                pass_candidates,
                key=lambda pair: (
                    float(pair[1]["opportunity"])
                    * float(pair[1]["candidate"]["probability"])
                    * max(float(pair[1]["decision"]["weighted_anchor_score"]), 0.0),
                    float(pair[1]["decision"]["weighted_anchor_score"]),
                    pair[1]["candidate"]["candidate_id"],
                ), default=None,
            )
            evidence_sum = sum(
                float(record["opportunity"]) * float(record["candidate"]["probability"])
                * max(float(record["decision"]["weighted_anchor_score"]), 0.0)
                for _, record in pass_candidates
            )
            summary = {
                "context_id": context_id,
                "global_refine_rank": int(context["global_refine_rank"]),
                "scaffold_static_id": static_id,
                "scaffold_id": context["scaffold_id"],
                "source_family": static.get("source_family", "UNKNOWN"),
                "pose_id": context["pose_id"],
                "normalized_coarse_score": float(context["normalized_coarse_score"]),
                "task_count": task_count,
                "candidate_screen_count": candidate_count,
                "status_counts": dict(sorted(counts.items())),
                "pass_position_count": len(set(pass_positions)),
                "pass_position_fraction": len(set(pass_positions)) / task_count,
                "pass_candidate_count": pass_count,
                "pass_candidate_fraction": pass_count / candidate_count if candidate_count else 0.0,
                "hard_clash_fraction": counts.get("FAIL_HARD_CLASH", 0) / candidate_count if candidate_count else 0.0,
                "passing_residue_labels": sorted(set(pass_positions)),
                "passing_amino_acids": sorted({record["amino_acid"] for _, record in pass_candidates}),
                "probability_opportunity_anchor_evidence_sum": evidence_sum,
                "best_pass": ({
                    "task_id": best_pass[0]["task_id"],
                    "residue_label": best_pass[0]["residue_label"],
                    "amino_acid": best_pass[1]["amino_acid"],
                    "candidate_id": best_pass[1]["candidate"]["candidate_id"],
                    "candidate_probability": best_pass[1]["candidate"]["probability"],
                    "opportunity": best_pass[1]["opportunity"],
                    "weighted_anchor_score": best_pass[1]["decision"]["weighted_anchor_score"],
                } if best_pass else None),
            }
            context_summaries.append(summary)
        context_summaries.sort(key=lambda value: (
            -value["pass_position_fraction"],
            -value["pass_candidate_fraction"],
            -value["probability_opportunity_anchor_evidence_sum"],
            -value["normalized_coarse_score"],
            value["global_refine_rank"], value["context_id"],
        ))
        for rank, summary in enumerate(context_summaries, 1):
            summary["sentinel_rank"] = rank
        eligible = [
            value for value in context_summaries
            if int(value["pass_position_count"]) >= minimum_pass_positions
        ]
        selected = eligible[:output_context_limit]
        core = {
            "contract": AGGREGATE_CONTRACT,
            "target_id": workplan["target_id"],
            "workplan_sha256": workplan_sha256,
            "workplan_fingerprint": workplan["workplan_fingerprint"],
            "context_artifact_sha256": workplan["context_artifact_sha256"],
            "source_shard_count": len(shards),
            "source_task_count": len(task_results),
            "candidate_screen_count": candidate_total,
            "status_counts": dict(sorted(shard_status.items())),
            "coarse_geometry_pass_count": shard_status.get(PASS_STATUS, 0),
            "context_count": len(context_summaries),
            "context_with_pass_count": len(eligible),
            "scaffold_with_pass_count": len({value["scaffold_id"] for value in eligible}),
            "source_family_with_pass_counts": dict(sorted(Counter(
                value["source_family"] for value in eligible
            ).items())),
            "ranking_semantics": "LEXICOGRAPHIC_ROTAMER_EVIDENCE_NOT_AFFINITY",
            "ranking_fields": [
                "pass_position_fraction", "pass_candidate_fraction",
                "probability_opportunity_anchor_evidence_sum", "normalized_coarse_score",
            ],
            "selection": {
                "output_context_limit": output_context_limit,
                "minimum_pass_positions": minimum_pass_positions,
                "selected_context_count": len(selected),
                "selected_context_ids": [value["context_id"] for value in selected],
            },
            "contexts": context_summaries,
            "selected": selected,
            "deep_rotamer_evaluation_status": "PENDING",
            "directional_interaction_geometry_status": "PENDING",
            "simultaneous_sidechain_packing_status": "PENDING",
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        return {**core, "aggregate_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}


class RotamerSentinelAggregateStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "rotamer_sentinel_aggregates"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != AGGREGATE_CONTRACT:
            raise RotamerSentinelAggregateError("unsupported aggregate contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = self.root / f"{artifact_sha}.json"
        self.root.mkdir(parents=True, exist_ok=True)
        if destination.exists() and destination.read_bytes() != payload:
            raise RotamerSentinelAggregateError("content-addressed aggregate collision")
        if not destination.exists():
            temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload); os.replace(temporary, destination)
        if sha256_file(destination) != artifact_sha:
            raise RotamerSentinelAggregateError("stored aggregate failed SHA256 roundtrip")
        return destination, artifact_sha
PY

    cat >"$payload/scripts/data/aggregate_rotamer_sentinel_shards.py" <<'PY'
#!/usr/bin/env python3
"""Strictly aggregate all rotamer sentinel shards and rank scaffold-pose contexts."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.rotamer_library.screen_workplan import (
    CONTEXT_CONTRACT, RotamerScreenWorkplanReader,
)
from foldbindrl.rotamer_library.sentinel_aggregate import (
    RotamerSentinelAggregateError, RotamerSentinelAggregator,
    RotamerSentinelAggregateStore, load_complete_shards,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--output-context-limit", default=64, type=int)
    parser.add_argument("--minimum-pass-positions", default=1, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        workplan_path, workplan = RotamerScreenWorkplanReader().load(args.workplan)
        context_path, contexts = load_content_addressed(args.context_artifact, CONTEXT_CONTRACT)
        if context_path.stem != workplan["context_artifact_sha256"]:
            raise RotamerSentinelAggregateError("workplan/context artifact provenance mismatch")
        expected_root = (
            args.project_root.resolve() / "cache" / "rotamer_screen_shards" / workplan_path.stem
        )
        if args.shard_root.resolve() != expected_root:
            raise RotamerSentinelAggregateError("shard root differs from content-addressed workplan root")
        shards = load_complete_shards(expected_root, workplan)
        document = RotamerSentinelAggregator().aggregate(
            workplan=workplan, contexts=contexts, shards=shards,
            workplan_sha256=workplan_path.stem,
            output_context_limit=args.output_context_limit,
            minimum_pass_positions=args.minimum_pass_positions,
        )
        stored_path = artifact_sha = None
        if args.write:
            stored_path, artifact_sha = RotamerSentinelAggregateStore(args.project_root).write(document)
        selected = document["selected"]
        top = selected[0] if selected else None
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(stored_path) if stored_path else None,
            "target_id": document["target_id"],
            "source_shard_count": document["source_shard_count"],
            "source_task_count": document["source_task_count"],
            "candidate_screen_count": document["candidate_screen_count"],
            "status_counts": document["status_counts"],
            "coarse_geometry_pass_count": document["coarse_geometry_pass_count"],
            "context_count": document["context_count"],
            "context_with_pass_count": document["context_with_pass_count"],
            "scaffold_with_pass_count": document["scaffold_with_pass_count"],
            "source_family_with_pass_counts": document["source_family_with_pass_counts"],
            "selected_context_count": document["selection"]["selected_context_count"],
            "ranking_semantics": document["ranking_semantics"],
            "top_context": top,
            "deep_rotamer_evaluation_status": document["deep_rotamer_evaluation_status"],
            "directional_interaction_geometry_status": document["directional_interaction_geometry_status"],
            "production_rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "aggregate_fingerprint": document["aggregate_fingerprint"],
            "roundtrip_verified": bool(args.write), "written": args.write,
        }, sort_keys=True)); return 0
    except (RotamerSentinelAggregateError, OSError, ValueError, TypeError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_sentinel_aggregate.py" <<'PY'
from foldbindrl.rotamer_library.sentinel_aggregate import RotamerSentinelAggregator


def _pass_record(candidate_id="p" * 64):
    return {
        "amino_acid": "R", "opportunity": 1.0,
        "candidate": {"candidate_id": candidate_id, "probability": 0.1},
        "decision": {"weighted_anchor_score": 0.5},
    }


def test_aggregate_ranks_pass_position_coverage_before_coarse_score():
    workplan = {
        "contract": "rotamer-screen-sentinel-workplan-v1", "target_id": "T",
        "workplan_fingerprint": "w" * 64, "context_artifact_sha256": "c" * 64,
        "tasks": [{"task_id": "a" * 64}, {"task_id": "b" * 64}],
    }
    contexts = {
        "contexts": [
            {"context_id": "1" * 64, "global_refine_rank": 2,
             "scaffold_static_id": "s" * 64, "scaffold_id": "S1", "pose_id": "x" * 64,
             "normalized_coarse_score": 0.7},
            {"context_id": "2" * 64, "global_refine_rank": 1,
             "scaffold_static_id": "t" * 64, "scaffold_id": "S2", "pose_id": "y" * 64,
             "normalized_coarse_score": 0.9},
        ],
        "scaffolds": [
            {"scaffold_static_id": "s" * 64, "source_family": "F1"},
            {"scaffold_static_id": "t" * 64, "source_family": "F2"},
        ],
    }
    results = [
        {"task_id": "a" * 64, "context_id": "1" * 64, "residue_label": "5",
         "candidate_count": 2, "status_counts": {"PASS_COARSE_GEOMETRY": 1, "FAIL_HARD_CLASH": 1},
         "coarse_geometry_pass_count": 1, "pass_candidates": [_pass_record()]},
        {"task_id": "b" * 64, "context_id": "2" * 64, "residue_label": "6",
         "candidate_count": 2, "status_counts": {"FAIL_ANCHOR_DISTANCE": 2},
         "coarse_geometry_pass_count": 0, "pass_candidates": []},
    ]
    shard = {
        "workplan_sha256": "z" * 64, "context_artifact_sha256": "c" * 64,
        "task_count": 2, "task_results": results, "candidate_screen_count": 4,
        "status_counts": {"PASS_COARSE_GEOMETRY": 1, "FAIL_HARD_CLASH": 1,
                          "FAIL_ANCHOR_DISTANCE": 2},
    }
    result = RotamerSentinelAggregator().aggregate(
        workplan=workplan, contexts=contexts, shards=[shard],
        workplan_sha256="z" * 64, output_context_limit=1,
    )
    assert result["selected"][0]["context_id"] == "1" * 64
    assert result["context_with_pass_count"] == 1
    assert result["candidate_screen_count"] == 4
PY

    cat >"$payload/docs/architecture/rotamer_sentinel_aggregation.md" <<'MD'
# Cross-context Rotamer Sentinel Aggregation

Stage 10M requires exactly the 32 immutable Stage 10L shards, verifies every filename/content SHA256, rejects temporary or
duplicate shards, and proves exact coverage of all 512 planned tasks. It then ranks the 128 scaffold-pose contexts
lexicographically: pass-position fraction first, pass-candidate fraction second, probability/opportunity/anchor evidence
third, and the prior normalized backbone score only as a final tie breaker.

This ordering prevents a high coarse backbone score from overriding absent explicit side-chain realizability. Up to 64
contexts with at least one passing position are selected for deeper BBDep probability-mass coverage. The evidence term and
rank are geometric enrichment signals, not binding affinity. Directional hydrogen-bond geometry and simultaneous packing
remain mandatory downstream gates before production MCTS/RL.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=636\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 636
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10M_STATUS=FAIL\nRC=637\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 637
    fi
    chmod 750 "$project/scripts/data/aggregate_rotamer_sentinel_shards.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_10M_STATUS=FAIL\nRC=638\nTEST_RC=%s\nREASON=SENTINEL_AGGREGATION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 638
    fi
    printf 'STAGE_10M_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSTRICT_32_SHARD_AGGREGATION_READY=true\nEXACT_512_TASK_COVERAGE_READY=true\nCROSS_CONTEXT_ROTAMER_RANKING_READY=true\nPASS_POSITION_FIRST_RANKING_READY=true\nCOARSE_BACKBONE_TIEBREAKER_ONLY=true\nDEEP_CONTEXT_SELECTION_READY=true\nREAL_SENTINEL_AGGREGATION_PENDING=true\nDIRECTIONAL_INTERACTION_GEOMETRY_PENDING=true\nSIMULTANEOUS_SIDECHAIN_PACKING_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
