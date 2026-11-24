#!/usr/bin/env bash
# FoldBindRL_next Stage 9H: generalized target field plus Top-K multi-scaffold opportunity maps.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/39_initialize_selected_pose_opportunity_maps.log"
    local payload="${log_root}/payload.39.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/ranking/global_pose_selection.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/opportunity_map.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/field_cache.py" ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=291\nREASON=STAGE_7B_5C_OR_9G_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 291
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.interaction_field.opportunity_map import OpportunityMapBuilder; from foldbindrl.interaction_field.observed_field_builder import ObservedFieldBuilder' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=292\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 292
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/interaction_field" "$payload/scripts/data" \
        "$payload/tests/unit/interaction_field" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9H_STATUS=FAIL\nRC=293\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 293
    }

    cat >"$payload/src/foldbindrl/interaction_field/multi_scaffold_opportunity.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/cache_selected_pose_opportunity_maps.py" <<'PY'
#!/usr/bin/env python3
"""Build a generalized observed target field and Lx20 maps for selected scaffold poses."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from collections import Counter, defaultdict
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.field_artifact import InteractionFieldArtifact
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.multi_scaffold_opportunity import (
    MultiScaffoldOpportunityEntry, MultiScaffoldOpportunityStore,
    RefineSelectionReader, WorkTaskPathReader,
)
from foldbindrl.interaction_field.observed_field_builder import ObservedFieldBuilder
from foldbindrl.interaction_field.opportunity_map import OpportunityMapBuilder
from foldbindrl.interaction_field.pose_anchor_matcher import ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform
from foldbindrl.runtime import ProjectPaths


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _ca(structure, chain_id: str) -> tuple[ScaffoldCA, ...]:
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        label = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()).label()
        result.append(ScaffoldCA(
            len(result), label,
            Vector3(*(float(value) for value in residue["CA"].coord)),
        ))
    return tuple(result)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--selection", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        selection = RefineSelectionReader().load(args.selection)
        task_paths = WorkTaskPathReader().load_for_selection(args.workplan, selection)
        target = TargetRegistryLoader(paths).load(manifest_path=args.manifest, patch_path=args.patch)
        if target.target_id != selection.target_id or target.receptor.sha256 != selection.receptor_sha256:
            raise ValueError("target registry differs from refine selection")
        observed = ObservedFieldBuilder().build(
            target.loaded_structure, chain_id=target.patch.chain_id,
            target_residues=target.patch.residues,
        )
        field_artifact = InteractionFieldArtifact.create(observed, target.loaded_structure.source_path)
        field_cache = FieldCache(paths.cache_root / "interaction_fields")
        field_path = field_cache.store(field_artifact) if args.write else None
        scaffold_root = args.scaffold_root.resolve()
        records_by_scaffold = defaultdict(list)
        for record in selection.records:
            records_by_scaffold[record.scaffold_id].append(record)
        loader = StructureLoader()
        builder = OpportunityMapBuilder()
        entries = []
        per_scaffold = {}
        for scaffold_id in sorted(records_by_scaffold):
            records = sorted(records_by_scaffold[scaffold_id], key=lambda value: value.global_refine_rank)
            task = task_paths[records[0].task_id]
            structure_path = (scaffold_root / task.relative_path).resolve()
            if not structure_path.is_relative_to(scaffold_root) or _sha256(structure_path) != task.structure_sha256:
                raise ValueError(f"scaffold path/hash mismatch: {scaffold_id}")
            structure = loader.load(structure_path)
            ca = _ca(structure, task.chain_id)
            if not ca:
                raise ValueError(f"scaffold contains no standard CA atoms: {scaffold_id}")
            active_counts = []
            for record in records:
                pose = PoseCatalogEntry(
                    record.pose_id,
                    RigidTransform(Matrix3(record.rotation), Vector3(*record.translation)),
                    1, record.minimum_distance, record.contacting_scaffold_atom_count,
                )
                opportunity = builder.build(pose, ca, field_artifact.anchors)
                entries.append(MultiScaffoldOpportunityEntry(
                    record.global_refine_rank, record.scaffold_id, record.structure_sha256,
                    record.chain_id, record.face_id, record.pose_id, record.task_id,
                    record.normalized_coarse_score, opportunity,
                ))
                active_counts.append(opportunity.active_residue_count)
            per_scaffold[scaffold_id] = {
                "pose_count": len(records),
                "active_residue_count_minimum": min(active_counts),
                "active_residue_count_maximum": max(active_counts),
            }
        entries.sort(key=lambda value: value.global_refine_rank)
        stored = MultiScaffoldOpportunityStore(args.project_root).write(
            selection=selection, field_artifact_sha256=field_artifact.artifact_sha256,
            observed_field_fingerprint=field_artifact.observed_field_fingerprint,
            target_residue_labels=field_artifact.target_residue_labels,
            config=builder.config, entries=entries,
        ) if args.write else None
        active = [item.opportunity_map.active_residue_count for item in entries]
        totals = [item.opportunity_map.total_opportunity for item in entries]
        kinds = Counter(anchor.interaction_kind.value for anchor in field_artifact.anchors)
        zero_maps = sum(item.opportunity_map.nonzero_count == 0 for item in entries)
        print(json.dumps({
            "status": "PASS", "target_id": selection.target_id,
            "selection_artifact_sha256": selection.artifact_sha256,
            "selected_pose_count": len(selection.records),
            "selected_scaffold_count": len(records_by_scaffold),
            "receptor_sha256": field_artifact.receptor_sha256,
            "field_artifact_sha256": field_artifact.artifact_sha256,
            "field_cache_path": str(field_path) if field_path else None,
            "observed_field_fingerprint": field_artifact.observed_field_fingerprint,
            "target_residue_count": len(field_artifact.target_residue_labels),
            "anchor_count": len(field_artifact.anchors),
            "anchor_kind_counts": dict(sorted(kinds.items())),
            "map_count": len(entries), "zero_opportunity_map_count": zero_maps,
            "active_residue_count_minimum": min(active),
            "active_residue_count_median": statistics.median(active),
            "active_residue_count_maximum": max(active),
            "total_opportunity_minimum": min(totals),
            "total_opportunity_median": statistics.median(totals),
            "total_opportunity_maximum": max(totals),
            "map_semantics": "CA_REACH_ENVELOPE_NOT_EXPLICIT_ROTAMER",
            "rotamer_feasibility_status": "PENDING", "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "collection_fingerprint": stored.collection_fingerprint if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/interaction_field/test_multi_scaffold_opportunity.py" <<'PY'
import hashlib
import json
from pathlib import Path

import pytest

from foldbindrl.interaction_field.multi_scaffold_opportunity import (
    MultiScaffoldOpportunityError, RefineSelectionReader,
)


def _selection(tmp_path: Path, duplicate: bool = False) -> Path:
    pose = {
        "global_refine_rank": 1, "pose_id": "pose-1", "scaffold_id": "scaffold-1",
        "structure_sha256": "a" * 64, "chain_id": "A", "task_id": "task-1",
        "face_id": "HHH_FACE_1", "interface_separation": 14.0,
        "rotation": [[1, 0, 0], [0, 1, 0], [0, 0, 1]], "translation": [0, 0, 0],
        "minimum_distance": 3.2, "contacting_scaffold_atom_count": 12,
        "normalized_coarse_score": 0.8,
    }
    poses = [pose, {**pose, "global_refine_rank": 2}] if duplicate else [pose]
    document = {
        "contract": "global-pose-refine-selection-v1", "selection_fingerprint": "b" * 64,
        "target_id": "target", "spec_fingerprint": "c" * 64,
        "workplan_sha256": "d" * 64, "target_frame_fingerprint": "e" * 64,
        "receptor_sha256": "f" * 64, "selected_pose_count": len(poses),
        "selected_poses": poses,
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode()
    path = tmp_path / f"{hashlib.sha256(payload).hexdigest()}.json"
    path.write_bytes(payload)
    return path


def test_refine_selection_reader_preserves_rank_and_transform(tmp_path: Path) -> None:
    loaded = RefineSelectionReader().load(_selection(tmp_path))
    assert len(loaded.records) == 1
    assert loaded.records[0].global_refine_rank == 1
    assert loaded.records[0].translation == (0.0, 0.0, 0.0)


def test_refine_selection_reader_rejects_composite_duplicate(tmp_path: Path) -> None:
    with pytest.raises(MultiScaffoldOpportunityError, match="duplicate"):
        RefineSelectionReader().load(_selection(tmp_path, duplicate=True))
PY

    cat >"$payload/docs/architecture/selected_pose_opportunity_maps.md" <<'MD'
# Selected-Pose Multi-Scaffold Opportunity Maps

Stage 9H applies the existing observed-coordinate chemistry model to the generalized target and only the 512 globally
selected rigid poses:

```text
generic target registry + normalized receptor + design patch
                         |
ObservedFieldBuilder -> charge / H-bond / hydrophobic / aromatic anchors
                         |
content-addressed target interaction-field artifact
                         |
Top-512 selection + work-plan scaffold paths
                         |
load each of 192 scaffolds once -> transform every scaffold CA by its pose
                         |
L x 20 bounded noisy-OR opportunity map per pose
                         |
multi-scaffold opportunity collection
```

Each matrix cell estimates whether an amino-acid type has sufficient CA-to-anchor reach. Directional anchors receive a
provisional penalty. This is deliberately a permissive hostability model, not an explicit side-chain rotamer placement,
steric check, energy, or affinity. Explicit rotamer feasibility remains the next gate.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=294\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 294
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=295\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 295
    fi
    chmod 750 "$project/scripts/data/cache_selected_pose_opportunity_maps.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9H_STATUS=FAIL\nRC=296\nTEST_RC=%s\nREASON=SELECTED_POSE_OPPORTUNITY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 296
    fi
    printf 'STAGE_9H_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nGENERALIZED_OBSERVED_TARGET_FIELD_READY=true\nTOPK_MULTI_SCAFFOLD_OPPORTUNITY_READY=true\nL20_CA_REACH_MAP_READY=true\nCONTENT_ADDRESSED_OPPORTUNITY_CACHE_READY=true\nEXPLICIT_ROTAMER_FEASIBILITY_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
