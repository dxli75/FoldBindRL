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
