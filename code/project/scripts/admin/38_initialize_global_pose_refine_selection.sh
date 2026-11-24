#!/usr/bin/env bash
# FoldBindRL_next Stage 9G: strict shard aggregation and global coarse-pose refine selection.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/38_initialize_global_pose_refine_selection.log"
    local payload="${log_root}/payload.38.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/orchestration/sharded_pose_execution.py" ] || \
       [ ! -f "$project/src/foldbindrl/orchestration/multi_scaffold_pose_workplan.py" ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=281\nREASON=STAGE_9E_OR_9F_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 281
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.orchestration.sharded_pose_execution import PoseWorkPlanShardReader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=282\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 282
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/ranking" "$payload/scripts/data" \
        "$payload/tests/unit/ranking" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9G_STATUS=FAIL\nRC=283\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 283
    }

    cat >"$payload/src/foldbindrl/ranking/global_pose_selection.py" <<'PY'
"""Strict pose-shard aggregation and target-independent normalized coarse ranking."""

from __future__ import annotations

import hashlib
import json
import math
import os
import re
from collections import Counter
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


class GlobalPoseSelectionError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class WorkTaskMetadata:
    task_id: str
    shard_id: int
    scaffold_rank: int
    scaffold_id: str
    source_family: str
    structure_sha256: str
    chain_id: str
    length: int
    target_fit_score: float
    face_id: str
    interface_separation: float
    expected_pose_count: int


@dataclass(frozen=True, slots=True)
class LoadedRefineWorkplan:
    artifact_sha256: str
    plan_fingerprint: str
    target_id: str
    spec_fingerprint: str
    target_frame_fingerprint: str
    shard_count: int
    refine_pose_budget: int
    tasks: Mapping[str, WorkTaskMetadata]


@dataclass(frozen=True, slots=True)
class CoarsePoseCandidate:
    shard_id: int
    pose_id: str
    scaffold_id: str
    scaffold_rank: int
    source_family: str
    structure_sha256: str
    chain_id: str
    length: int
    target_fit_score: float
    face_id: str
    interface_separation: float
    task_id: str
    rotation: tuple[tuple[float, float, float], ...]
    translation: tuple[float, float, float]
    minimum_distance: float
    contacting_scaffold_atom_count: int
    normal_angle_degrees: float
    face_center_separation: float
    decision_fingerprint: str


@dataclass(frozen=True, slots=True)
class ScoredPoseCandidate:
    candidate: CoarsePoseCandidate
    contact_density: float
    clearance_quality: float
    target_fit_percentile: float
    contact_density_percentile: float
    clearance_percentile: float
    normal_alignment_percentile: float
    normalized_coarse_score: float


@dataclass(frozen=True, slots=True)
class AggregationSummary:
    source_shard_sha256s: tuple[str, ...]
    receptor_sha256: str
    registry_fingerprint: str
    raw_candidate_count: int
    accepted_decision_count: int
    unique_admitted_pose_count: int
    duplicate_accepted_decision_count: int
    rejection_reason_counts: Mapping[str, int]


@dataclass(frozen=True, slots=True)
class StoredRefineSelection:
    artifact_sha256: str
    cache_path: Path
    selection_fingerprint: str
    roundtrip_verified: bool


def _canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _float_tuple(values: Sequence[Any], size: int) -> tuple[float, ...]:
    result = tuple(float(value) for value in values)
    if len(result) != size or not all(math.isfinite(value) for value in result):
        raise GlobalPoseSelectionError("invalid rigid-transform vector")
    return result


class PoseShardAggregator:
    SHARD_NAME = re.compile(r"shard_(\d{3})_([0-9a-f]{64})\.json")

    def load_workplan(self, source: str | Path) -> LoadedRefineWorkplan:
        path = Path(source).resolve()
        if not path.is_file() or path.stem != _sha256(path):
            raise GlobalPoseSelectionError("work plan is absent or not SHA256 named")
        document = json.loads(path.read_text(encoding="utf-8"))
        if document.get("contract") != "multi-scaffold-pose-workplan-v1":
            raise GlobalPoseSelectionError("unsupported work-plan contract")
        raw_tasks = document.get("tasks")
        if not isinstance(raw_tasks, list) or len(raw_tasks) != int(document.get("task_count", -1)):
            raise GlobalPoseSelectionError("work-plan task inventory mismatch")
        tasks = {}
        for item in raw_tasks:
            task = WorkTaskMetadata(
                task_id=str(item["task_id"]), shard_id=int(item["shard_id"]),
                scaffold_rank=int(item["scaffold_rank"]), scaffold_id=str(item["scaffold_id"]),
                source_family=str(item["source_family"]), structure_sha256=str(item["structure_sha256"]),
                chain_id=str(item["chain_id"]), length=int(item["length"]),
                target_fit_score=float(item["target_fit_score"]), face_id=str(item["face_id"]),
                interface_separation=float(item["interface_separation"]),
                expected_pose_count=int(item["expected_pose_count"]),
            )
            if task.task_id in tasks or task.length < 1 or task.expected_pose_count < 1:
                raise GlobalPoseSelectionError("invalid or duplicate work-plan task")
            tasks[task.task_id] = task
        shard_count = int(document["shard_count"])
        if set(task.shard_id for task in tasks.values()) != set(range(shard_count)):
            raise GlobalPoseSelectionError("work plan does not populate every shard")
        refine_budget = int(document["refine_pose_budget"])
        if refine_budget < 1:
            raise GlobalPoseSelectionError("refine pose budget must be positive")
        return LoadedRefineWorkplan(
            path.stem, str(document["plan_fingerprint"]), str(document["target_id"]),
            str(document["spec_fingerprint"]), str(document["target_frame_fingerprint"]),
            shard_count, refine_budget, tasks,
        )

    def load_shards(
        self, workplan: LoadedRefineWorkplan, shard_root: str | Path,
    ) -> tuple[tuple[CoarsePoseCandidate, ...], AggregationSummary]:
        root = Path(shard_root).resolve()
        files = tuple(sorted(root.glob("shard_*.json"))) if root.is_dir() else ()
        if len(files) != workplan.shard_count:
            raise GlobalPoseSelectionError(
                f"expected {workplan.shard_count} shard artifacts, found {len(files)}"
            )
        seen_shards = set()
        seen_poses = set()
        candidates = []
        shard_hashes = []
        raw_total = accepted_total = duplicate_total = 0
        rejection_total: Counter[str] = Counter()
        receptor_values = set()
        registry_values = set()
        expected_tasks_by_shard = Counter(task.shard_id for task in workplan.tasks.values())
        expected_raw_by_shard = Counter()
        for task in workplan.tasks.values():
            expected_raw_by_shard[task.shard_id] += task.expected_pose_count
        for path in files:
            match = self.SHARD_NAME.fullmatch(path.name)
            if match is None:
                raise GlobalPoseSelectionError(f"invalid shard filename: {path.name}")
            filename_shard, filename_digest = int(match.group(1)), match.group(2)
            if _sha256(path) != filename_digest:
                raise GlobalPoseSelectionError(f"shard content hash mismatch: {path.name}")
            document = json.loads(path.read_text(encoding="utf-8"))
            shard_id = int(document.get("shard_id", -1))
            if shard_id != filename_shard or shard_id in seen_shards:
                raise GlobalPoseSelectionError("shard ID/filename mismatch or duplicate shard")
            seen_shards.add(shard_id)
            shared = (
                document.get("contract") == "multi-scaffold-pose-execution-shard-v1"
                and document.get("workplan_sha256") == workplan.artifact_sha256
                and document.get("plan_fingerprint") == workplan.plan_fingerprint
                and document.get("target_id") == workplan.target_id
                and document.get("spec_fingerprint") == workplan.spec_fingerprint
                and document.get("target_frame_fingerprint") == workplan.target_frame_fingerprint
                and int(document.get("shard_count", -1)) == workplan.shard_count
            )
            if not shared:
                raise GlobalPoseSelectionError(f"shard contract/provenance mismatch: {path.name}")
            task_count = int(document.get("task_count", -1))
            raw_count = int(document.get("raw_candidate_count", -1))
            accepted_count = int(document.get("accepted_decision_count", -1))
            unique_count = int(document.get("unique_accepted_pose_count", -1))
            duplicate_count = int(document.get("duplicate_accepted_decision_count", -1))
            raw_poses = document.get("accepted_poses")
            if (
                task_count != expected_tasks_by_shard[shard_id]
                or raw_count != expected_raw_by_shard[shard_id]
                or not isinstance(raw_poses, list)
                or len(raw_poses) != unique_count
                or accepted_count - unique_count != duplicate_count
            ):
                raise GlobalPoseSelectionError(f"shard count contract mismatch: {path.name}")
            for item in raw_poses:
                task = workplan.tasks.get(str(item["task_id"]))
                if (
                    task is None or task.shard_id != shard_id
                    or task.scaffold_id != str(item["scaffold_id"])
                    or task.structure_sha256 != str(item["structure_sha256"])
                    or task.chain_id != str(item["chain_id"])
                    or task.face_id != str(item["face_id"])
                    or task.interface_separation != float(item["interface_separation"])
                ):
                    raise GlobalPoseSelectionError("accepted pose does not belong to its work-plan shard")
                pose_id = str(item["pose_id"])
                key = (task.scaffold_id, pose_id)
                if key in seen_poses:
                    raise GlobalPoseSelectionError("cross-shard duplicate scaffold/pose identity")
                seen_poses.add(key)
                rotation_rows = tuple(_float_tuple(row, 3) for row in item["rotation"])
                if len(rotation_rows) != 3:
                    raise GlobalPoseSelectionError("invalid rigid-transform rotation")
                candidates.append(CoarsePoseCandidate(
                    shard_id, pose_id, task.scaffold_id, task.scaffold_rank, task.source_family,
                    task.structure_sha256, task.chain_id, task.length, task.target_fit_score,
                    str(item["face_id"]), float(item["interface_separation"]), task.task_id,
                    rotation_rows, _float_tuple(item["translation"], 3),
                    float(item["minimum_distance"]), int(item["contacting_scaffold_atom_count"]),
                    float(item["normal_angle_degrees"]), float(item["face_center_separation"]),
                    str(item["decision_fingerprint"]),
                ))
            receptor_values.add(str(document["receptor_sha256"]))
            registry_values.add(str(document["registry_fingerprint"]))
            raw_total += raw_count
            accepted_total += accepted_count
            duplicate_total += duplicate_count
            rejection_total.update({
                str(key): int(value) for key, value in document.get("rejection_reason_counts", {}).items()
            })
            shard_hashes.append(filename_digest)
        if seen_shards != set(range(workplan.shard_count)):
            raise GlobalPoseSelectionError("shard inventory is incomplete")
        if len(receptor_values) != 1 or len(registry_values) != 1:
            raise GlobalPoseSelectionError("shards disagree on receptor or registry provenance")
        if raw_total != sum(task.expected_pose_count for task in workplan.tasks.values()):
            raise GlobalPoseSelectionError("aggregated raw-pose count differs from work plan")
        summary = AggregationSummary(
            tuple(shard_hashes), receptor_values.pop(), registry_values.pop(), raw_total,
            accepted_total, len(candidates), duplicate_total, dict(sorted(rejection_total.items())),
        )
        return tuple(candidates), summary


def _percentiles(values: Sequence[float], *, higher_is_better: bool) -> Mapping[float, float]:
    unique = sorted(set(values))
    if len(unique) == 1:
        return {unique[0]: 1.0}
    result = {value: index / (len(unique) - 1) for index, value in enumerate(unique)}
    return result if higher_is_better else {value: 1.0 - score for value, score in result.items()}


class GlobalPoseRefineSelector:
    WEIGHTS = {
        "contact_density": 0.45,
        "target_fit": 0.25,
        "clearance_quality": 0.15,
        "normal_alignment": 0.15,
    }

    def score(self, candidates: Sequence[CoarsePoseCandidate]) -> tuple[ScoredPoseCandidate, ...]:
        if not candidates:
            raise GlobalPoseSelectionError("no admitted poses are available for refine selection")
        density = [item.contacting_scaffold_atom_count / max(1.0, 4.0 * item.length) for item in candidates]
        # Around 3.2 A is a useful clash-free coarse-contact target; this remains a heuristic, not an energy.
        clearance = [math.exp(-abs(item.minimum_distance - 3.2) / 1.2) for item in candidates]
        target_map = _percentiles([item.target_fit_score for item in candidates], higher_is_better=True)
        density_map = _percentiles(density, higher_is_better=True)
        clearance_map = _percentiles(clearance, higher_is_better=True)
        alignment_map = _percentiles([item.normal_angle_degrees for item in candidates], higher_is_better=False)
        scored = []
        for item, contact_density, clearance_quality in zip(candidates, density, clearance, strict=True):
            components = (
                target_map[item.target_fit_score], density_map[contact_density],
                clearance_map[clearance_quality], alignment_map[item.normal_angle_degrees],
            )
            total = round(
                self.WEIGHTS["target_fit"] * components[0]
                + self.WEIGHTS["contact_density"] * components[1]
                + self.WEIGHTS["clearance_quality"] * components[2]
                + self.WEIGHTS["normal_alignment"] * components[3],
                10,
            )
            scored.append(ScoredPoseCandidate(
                item, contact_density, clearance_quality,
                components[0], components[1], components[2], components[3], total,
            ))
        return tuple(sorted(scored, key=lambda item: (
            -item.normalized_coarse_score, -item.contact_density,
            item.candidate.normal_angle_degrees, -item.candidate.target_fit_score,
            item.candidate.scaffold_rank, item.candidate.scaffold_id, item.candidate.pose_id,
        )))

    def select(
        self, candidates: Sequence[CoarsePoseCandidate], *, limit: int,
        maximum_per_scaffold: int = 4, maximum_per_scaffold_face: int = 2,
        minimum_distinct_scaffolds: int = 128,
    ) -> tuple[ScoredPoseCandidate, ...]:
        if min(limit, maximum_per_scaffold, maximum_per_scaffold_face) < 1:
            raise GlobalPoseSelectionError("selection limits must be positive")
        ordered = self.score(candidates)
        available_scaffolds = len({item.candidate.scaffold_id for item in ordered})
        required_diversity = min(limit, minimum_distinct_scaffolds, available_scaffolds)
        selected = []
        selected_keys = set()
        scaffold_counts: Counter[str] = Counter()
        face_counts: Counter[tuple[str, str]] = Counter()
        best_by_scaffold = {}
        for item in ordered:
            best_by_scaffold.setdefault(item.candidate.scaffold_id, item)
        # Dictionaries preserve the first encounter order, which is already global score order.
        for item in tuple(best_by_scaffold.values())[:required_diversity]:
            selected.append(item)
            key = (item.candidate.scaffold_id, item.candidate.pose_id)
            selected_keys.add(key)
            scaffold_counts[item.candidate.scaffold_id] += 1
            face_counts[(item.candidate.scaffold_id, item.candidate.face_id)] += 1
        for item in ordered:
            if len(selected) == limit:
                break
            candidate = item.candidate
            key = (candidate.scaffold_id, candidate.pose_id)
            if key in selected_keys:
                continue
            if scaffold_counts[candidate.scaffold_id] >= maximum_per_scaffold:
                continue
            if face_counts[(candidate.scaffold_id, candidate.face_id)] >= maximum_per_scaffold_face:
                continue
            selected.append(item)
            selected_keys.add(key)
            scaffold_counts[candidate.scaffold_id] += 1
            face_counts[(candidate.scaffold_id, candidate.face_id)] += 1
        if len(selected) != min(limit, len(ordered)):
            raise GlobalPoseSelectionError("diversity caps cannot fill the requested refine budget")
        return tuple(selected)


class GlobalPoseRefineSelectionStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "pose_refine_selections"

    def write(
        self, *, workplan: LoadedRefineWorkplan, summary: AggregationSummary,
        selected: Sequence[ScoredPoseCandidate], maximum_per_scaffold: int,
        maximum_per_scaffold_face: int, minimum_distinct_scaffolds: int,
    ) -> StoredRefineSelection:
        selected_records = []
        for rank, item in enumerate(selected, start=1):
            record = asdict(item.candidate)
            record.update({
                "global_refine_rank": rank,
                "contact_density": round(item.contact_density, 10),
                "clearance_quality": round(item.clearance_quality, 10),
                "score_components": {
                    "target_fit_percentile": item.target_fit_percentile,
                    "contact_density_percentile": item.contact_density_percentile,
                    "clearance_percentile": item.clearance_percentile,
                    "normal_alignment_percentile": item.normal_alignment_percentile,
                },
                "normalized_coarse_score": item.normalized_coarse_score,
            })
            selected_records.append(record)
        selection_identity = {
            "workplan_sha256": workplan.artifact_sha256,
            "source_shard_sha256s": summary.source_shard_sha256s,
            "weights": self._weights(),
            "maximum_per_scaffold": maximum_per_scaffold,
            "maximum_per_scaffold_face": maximum_per_scaffold_face,
            "minimum_distinct_scaffolds": minimum_distinct_scaffolds,
            "selected_pose_keys": [
                [item.candidate.scaffold_id, item.candidate.pose_id] for item in selected
            ],
        }
        selection_fingerprint = hashlib.sha256(_canonical(selection_identity)).hexdigest()
        document = {
            "contract": "global-pose-refine-selection-v1",
            "target_id": workplan.target_id, "spec_fingerprint": workplan.spec_fingerprint,
            "workplan_sha256": workplan.artifact_sha256,
            "plan_fingerprint": workplan.plan_fingerprint,
            "target_frame_fingerprint": workplan.target_frame_fingerprint,
            "receptor_sha256": summary.receptor_sha256,
            "registry_fingerprint": summary.registry_fingerprint,
            "source_shard_count": len(summary.source_shard_sha256s),
            "source_shard_sha256s": list(summary.source_shard_sha256s),
            "raw_candidate_count": summary.raw_candidate_count,
            "accepted_decision_count": summary.accepted_decision_count,
            "unique_admitted_pose_count": summary.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": summary.duplicate_accepted_decision_count,
            "rejection_reason_counts": dict(summary.rejection_reason_counts),
            "refine_pose_budget": workplan.refine_pose_budget,
            "selected_pose_count": len(selected),
            "selected_scaffold_count": len({item.candidate.scaffold_id for item in selected}),
            "selection_config": {
                "maximum_per_scaffold": maximum_per_scaffold,
                "maximum_per_scaffold_face": maximum_per_scaffold_face,
                "minimum_distinct_scaffolds": minimum_distinct_scaffolds,
            },
            "score_semantics": "GEOMETRIC_COARSE_RANK_NOT_AFFINITY",
            "score_weights": self._weights(),
            "selection_fingerprint": selection_fingerprint,
            "pose_execution_status": "COMPLETE", "global_coarse_ranking_status": "COMPLETE",
            "opportunity_map_status": "PENDING", "rotamer_feasibility_status": "PENDING",
            "mcts_eligible": False, "selected_poses": selected_records,
        }
        payload = _canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise GlobalPoseSelectionError("content-addressed refine-selection collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = hashlib.sha256(output.read_bytes()).hexdigest() == digest
        if not verified:
            raise GlobalPoseSelectionError("refine-selection roundtrip failed")
        return StoredRefineSelection(digest, output, selection_fingerprint, True)

    @staticmethod
    def _weights() -> Mapping[str, float]:
        return dict(GlobalPoseRefineSelector.WEIGHTS)
PY

    cat >"$payload/scripts/data/select_global_refine_poses.py" <<'PY'
#!/usr/bin/env python3
"""Aggregate every completed pose shard and select a diverse global refine set."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.ranking.global_pose_selection import (
    GlobalPoseRefineSelectionStore, GlobalPoseRefineSelector, PoseShardAggregator,
)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--shard-root", required=True, type=Path)
    parser.add_argument("--maximum-per-scaffold", type=int, default=4)
    parser.add_argument("--maximum-per-scaffold-face", type=int, default=2)
    parser.add_argument("--minimum-distinct-scaffolds", type=int, default=128)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        aggregator = PoseShardAggregator()
        workplan = aggregator.load_workplan(args.workplan)
        candidates, summary = aggregator.load_shards(workplan, args.shard_root)
        selected = GlobalPoseRefineSelector().select(
            candidates, limit=workplan.refine_pose_budget,
            maximum_per_scaffold=args.maximum_per_scaffold,
            maximum_per_scaffold_face=args.maximum_per_scaffold_face,
            minimum_distinct_scaffolds=args.minimum_distinct_scaffolds,
        )
        stored = GlobalPoseRefineSelectionStore(args.project_root).write(
            workplan=workplan, summary=summary, selected=selected,
            maximum_per_scaffold=args.maximum_per_scaffold,
            maximum_per_scaffold_face=args.maximum_per_scaffold_face,
            minimum_distinct_scaffolds=args.minimum_distinct_scaffolds,
        ) if args.write else None
        scores = sorted(item.normalized_coarse_score for item in selected)
        faces = Counter(item.candidate.face_id for item in selected)
        families = Counter(item.candidate.source_family for item in selected)
        per_scaffold = Counter(item.candidate.scaffold_id for item in selected)
        print(json.dumps({
            "status": "PASS", "target_id": workplan.target_id,
            "workplan_sha256": workplan.artifact_sha256,
            "source_shard_count": len(summary.source_shard_sha256s),
            "raw_candidate_count": summary.raw_candidate_count,
            "accepted_decision_count": summary.accepted_decision_count,
            "unique_admitted_pose_count": summary.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": summary.duplicate_accepted_decision_count,
            "rejection_reason_counts": dict(summary.rejection_reason_counts),
            "refine_pose_budget": workplan.refine_pose_budget,
            "selected_pose_count": len(selected),
            "selected_scaffold_count": len(per_scaffold),
            "poses_per_selected_scaffold_minimum": min(per_scaffold.values()),
            "poses_per_selected_scaffold_maximum": max(per_scaffold.values()),
            "selected_face_counts": dict(sorted(faces.items())),
            "selected_family_counts": dict(sorted(families.items())),
            "normalized_coarse_score_minimum": min(scores),
            "normalized_coarse_score_median": scores[len(scores) // 2],
            "normalized_coarse_score_maximum": max(scores),
            "score_semantics": "GEOMETRIC_COARSE_RANK_NOT_AFFINITY",
            "pose_execution_status": "COMPLETE", "global_coarse_ranking_status": "COMPLETE",
            "opportunity_map_status": "PENDING", "rotamer_feasibility_status": "PENDING",
            "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "selection_fingerprint": stored.selection_fingerprint if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/ranking/test_global_pose_selection.py" <<'PY'
from foldbindrl.ranking.global_pose_selection import CoarsePoseCandidate, GlobalPoseRefineSelector


def _candidate(index: int, scaffold: str, face: str, contacts: int) -> CoarsePoseCandidate:
    return CoarsePoseCandidate(
        shard_id=index % 2, pose_id=f"pose-{index}", scaffold_id=scaffold,
        scaffold_rank=index + 1, source_family="HHH_bc", structure_sha256="a" * 64,
        chain_id="A", length=50, target_fit_score=0.8 - index * 0.01,
        face_id=face, interface_separation=14.0, task_id=f"task-{index}",
        rotation=((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)),
        translation=(float(index), 0.0, 0.0), minimum_distance=3.2,
        contacting_scaffold_atom_count=contacts, normal_angle_degrees=float(index),
        face_center_separation=14.0, decision_fingerprint="b" * 64,
    )


def test_global_selector_enforces_budget_and_diversity_caps() -> None:
    candidates = tuple(
        _candidate(index, f"scaffold-{index // 4}", f"HHH_FACE_{index % 3 + 1}", 20 - index)
        for index in range(12)
    )
    selected = GlobalPoseRefineSelector().select(
        candidates, limit=6, maximum_per_scaffold=2,
        maximum_per_scaffold_face=1, minimum_distinct_scaffolds=3,
    )
    assert len(selected) == 6
    assert len({item.candidate.scaffold_id for item in selected}) >= 3
    assert max(sum(item.candidate.scaffold_id == scaffold for item in selected)
               for scaffold in {item.candidate.scaffold_id for item in selected}) <= 2
    assert all(0.0 <= item.normalized_coarse_score <= 1.0 for item in selected)


def test_contact_density_contributes_more_than_target_fit() -> None:
    first = _candidate(0, "first", "HHH_FACE_1", 5)
    second = _candidate(1, "second", "HHH_FACE_1", 40)
    scored = GlobalPoseRefineSelector().score((first, second))
    assert scored[0].candidate.scaffold_id == "second"
PY

    cat >"$payload/docs/architecture/global_pose_refine_selection.md" <<'MD'
# Global Pose Refine Selection

Stage 9G is the strict barrier between distributed backbone-pose execution and expensive interface chemistry.

```text
32 content-addressed execution shards
                 |
strict hash, shard-ID, target, work-plan and count verification
                 |
aggregate admitted poses without copying the 129 MB source inventory
                 |
cross-scaffold empirical-percentile normalization
  - backbone contact density                  45%
  - target-conditioned scaffold fit           25%
  - clash-free coarse-contact clearance       15%
  - face-normal alignment                     15%
                 |
diversity guard: scaffold and scaffold-face caps
                 |
512 full rigid transforms for expensive refinement
```

The normalized score is a deterministic geometric coarse rank, not binding affinity or an energy function. The selected
artifact retains complete rigid transforms and provenance. Opportunity maps, explicit side-chain rotamers, energetic
refinement and MCTS remain downstream and therefore `mcts_eligible` remains false.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=284\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 284
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=285\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 285
    fi
    chmod 750 "$project/scripts/data/select_global_refine_poses.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9G_STATUS=FAIL\nRC=286\nTEST_RC=%s\nREASON=GLOBAL_POSE_SELECTION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 286
    fi
    printf 'STAGE_9G_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSTRICT_SHARD_AGGREGATION_READY=true\nCROSS_SCAFFOLD_NORMALIZATION_READY=true\nDIVERSITY_GUARDED_REFINE_SELECTION_READY=true\nREFINE_POSE_BUDGET_ENFORCED=true\nGEOMETRIC_SCORE_NOT_AFFINITY=true\nOPPORTUNITY_MAP_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
