"""Contracts for selected multi-scaffold poses and their Lx20 opportunity maps."""

from __future__ import annotations

import hashlib
import json
import math
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from .opportunity_map import InteractionOpportunityMap, OpportunityMapConfig


class MultiScaffoldOpportunityError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class SelectedPoseRecord:
    global_refine_rank: int
    pose_id: str
    scaffold_id: str
    structure_sha256: str
    chain_id: str
    task_id: str
    face_id: str
    interface_separation: float
    rotation: tuple[tuple[float, float, float], ...]
    translation: tuple[float, float, float]
    minimum_distance: float
    contacting_scaffold_atom_count: int
    normalized_coarse_score: float


@dataclass(frozen=True, slots=True)
class LoadedRefineSelection:
    artifact_sha256: str
    selection_fingerprint: str
    target_id: str
    spec_fingerprint: str
    workplan_sha256: str
    target_frame_fingerprint: str
    receptor_sha256: str
    records: tuple[SelectedPoseRecord, ...]


@dataclass(frozen=True, slots=True)
class WorkTaskPath:
    task_id: str
    shard_id: int
    scaffold_id: str
    relative_path: str
    structure_sha256: str
    chain_id: str
    face_id: str
    interface_separation: float


@dataclass(frozen=True, slots=True)
class MultiScaffoldOpportunityEntry:
    global_refine_rank: int
    scaffold_id: str
    structure_sha256: str
    chain_id: str
    face_id: str
    pose_id: str
    task_id: str
    normalized_coarse_score: float
    opportunity_map: InteractionOpportunityMap


@dataclass(frozen=True, slots=True)
class StoredMultiScaffoldOpportunity:
    artifact_sha256: str
    cache_path: Path
    collection_fingerprint: str
    roundtrip_verified: bool


def _canonical(document: Any) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _vector(values: Sequence[Any], size: int) -> tuple[float, ...]:
    result = tuple(float(value) for value in values)
    if len(result) != size or not all(math.isfinite(value) for value in result):
        raise MultiScaffoldOpportunityError("invalid rigid-transform vector")
    return result


class RefineSelectionReader:
    def load(self, source: str | Path) -> LoadedRefineSelection:
        path = Path(source).resolve()
        if not path.is_file() or path.stem != _sha256(path):
            raise MultiScaffoldOpportunityError("refine selection is absent or not SHA256 named")
        document = json.loads(path.read_text(encoding="utf-8"))
        if document.get("contract") != "global-pose-refine-selection-v1":
            raise MultiScaffoldOpportunityError("unsupported refine-selection contract")
        raw = document.get("selected_poses")
        if not isinstance(raw, list) or len(raw) != int(document.get("selected_pose_count", -1)):
            raise MultiScaffoldOpportunityError("selected-pose inventory mismatch")
        records = []
        seen = set()
        for item in raw:
            rotation = tuple(_vector(row, 3) for row in item["rotation"])
            if len(rotation) != 3:
                raise MultiScaffoldOpportunityError("invalid rigid-transform rotation")
            record = SelectedPoseRecord(
                int(item["global_refine_rank"]), str(item["pose_id"]), str(item["scaffold_id"]),
                str(item["structure_sha256"]), str(item["chain_id"]), str(item["task_id"]),
                str(item["face_id"]), float(item["interface_separation"]), rotation,
                _vector(item["translation"], 3), float(item["minimum_distance"]),
                int(item["contacting_scaffold_atom_count"]), float(item["normalized_coarse_score"]),
            )
            key = (record.scaffold_id, record.pose_id)
            if key in seen or record.global_refine_rank != len(records) + 1:
                raise MultiScaffoldOpportunityError("duplicate pose identity or non-contiguous refine rank")
            seen.add(key)
            records.append(record)
        if not records:
            raise MultiScaffoldOpportunityError("refine selection is empty")
        return LoadedRefineSelection(
            path.stem, str(document["selection_fingerprint"]), str(document["target_id"]),
            str(document["spec_fingerprint"]), str(document["workplan_sha256"]),
            str(document["target_frame_fingerprint"]), str(document["receptor_sha256"]), tuple(records),
        )


class WorkTaskPathReader:
    def load_for_selection(
        self, source: str | Path, selection: LoadedRefineSelection,
    ) -> Mapping[str, WorkTaskPath]:
        path = Path(source).resolve()
        if not path.is_file() or path.stem != _sha256(path) or path.stem != selection.workplan_sha256:
            raise MultiScaffoldOpportunityError("work plan content identity differs from refine selection")
        document = json.loads(path.read_text(encoding="utf-8"))
        if (
            document.get("contract") != "multi-scaffold-pose-workplan-v1"
            or document.get("target_id") != selection.target_id
            or document.get("spec_fingerprint") != selection.spec_fingerprint
            or document.get("target_frame_fingerprint") != selection.target_frame_fingerprint
        ):
            raise MultiScaffoldOpportunityError("work plan provenance differs from refine selection")
        tasks = {}
        for item in document.get("tasks", []):
            task = WorkTaskPath(
                str(item["task_id"]), int(item["shard_id"]), str(item["scaffold_id"]),
                str(item["relative_path"]), str(item["structure_sha256"]), str(item["chain_id"]),
                str(item["face_id"]), float(item["interface_separation"]),
            )
            tasks[task.task_id] = task
        selected_tasks = {}
        for record in selection.records:
            task = tasks.get(record.task_id)
            if (
                task is None or task.scaffold_id != record.scaffold_id
                or task.structure_sha256 != record.structure_sha256
                or task.chain_id != record.chain_id or task.face_id != record.face_id
                or task.interface_separation != record.interface_separation
            ):
                raise MultiScaffoldOpportunityError("selected pose/work-task provenance mismatch")
            selected_tasks[task.task_id] = task
        return selected_tasks


class MultiScaffoldOpportunityStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "multi_scaffold_opportunity_maps"

    def write(
        self, *, selection: LoadedRefineSelection, field_artifact_sha256: str,
        observed_field_fingerprint: str, target_residue_labels: Sequence[str],
        config: OpportunityMapConfig, entries: Sequence[MultiScaffoldOpportunityEntry],
    ) -> StoredMultiScaffoldOpportunity:
        if len(entries) != len(selection.records):
            raise MultiScaffoldOpportunityError("opportunity-map count differs from refine selection")
        if tuple(item.global_refine_rank for item in entries) != tuple(range(1, len(entries) + 1)):
            raise MultiScaffoldOpportunityError("opportunity maps are not refine-rank aligned")
        fingerprints = [item.opportunity_map.map_fingerprint for item in entries]
        identity = {
            "selection_artifact_sha256": selection.artifact_sha256,
            "selection_fingerprint": selection.selection_fingerprint,
            "field_artifact_sha256": field_artifact_sha256,
            "observed_field_fingerprint": observed_field_fingerprint,
            "config": {name: getattr(config, name) for name in config.__dataclass_fields__},
            "entry_keys": [[item.scaffold_id, item.pose_id] for item in entries],
            "map_fingerprints": fingerprints,
        }
        collection_fingerprint = hashlib.sha256(_canonical(identity)).hexdigest()
        document = {
            "contract": "multi-scaffold-interaction-opportunity-collection-v1",
            "target_id": selection.target_id, "spec_fingerprint": selection.spec_fingerprint,
            "workplan_sha256": selection.workplan_sha256,
            "target_frame_fingerprint": selection.target_frame_fingerprint,
            "receptor_sha256": selection.receptor_sha256,
            "selection_artifact_sha256": selection.artifact_sha256,
            "selection_fingerprint": selection.selection_fingerprint,
            "field_artifact_sha256": field_artifact_sha256,
            "observed_field_fingerprint": observed_field_fingerprint,
            "target_residue_labels": list(target_residue_labels),
            "config": {name: getattr(config, name) for name in config.__dataclass_fields__},
            "map_count": len(entries),
            "scaffold_count": len({item.scaffold_id for item in entries}),
            "collection_fingerprint": collection_fingerprint,
            "map_semantics": "CA_REACH_ENVELOPE_NOT_EXPLICIT_ROTAMER",
            "rotamer_feasibility_status": "PENDING", "mcts_eligible": False,
            "maps": [{
                "global_refine_rank": item.global_refine_rank,
                "scaffold_id": item.scaffold_id, "structure_sha256": item.structure_sha256,
                "chain_id": item.chain_id, "face_id": item.face_id,
                "pose_id": item.pose_id, "task_id": item.task_id,
                "normalized_coarse_score": item.normalized_coarse_score,
                "residue_labels": list(item.opportunity_map.residue_labels),
                "amino_acid_order": item.opportunity_map.amino_acid_order,
                "values": [list(row) for row in item.opportunity_map.values],
                "nonzero_count": item.opportunity_map.nonzero_count,
                "active_residue_count": item.opportunity_map.active_residue_count,
                "total_opportunity": item.opportunity_map.total_opportunity,
                "map_fingerprint": item.opportunity_map.map_fingerprint,
            } for item in entries],
        }
        payload = _canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise MultiScaffoldOpportunityError("content-addressed opportunity collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = hashlib.sha256(output.read_bytes()).hexdigest() == digest
        if not verified:
            raise MultiScaffoldOpportunityError("opportunity artifact roundtrip failed")
        return StoredMultiScaffoldOpportunity(digest, output, collection_fingerprint, True)
