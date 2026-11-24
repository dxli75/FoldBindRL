#!/usr/bin/env python3
"""Build and cache all unique-pose Lx20 interaction opportunity maps."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.opportunity_artifact import OpportunityArtifactStore, OpportunityMapArtifact
from foldbindrl.interaction_field.opportunity_map import OpportunityMapBuilder
from foldbindrl.interaction_field.pose_anchor_matcher import ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.runtime import ProjectPaths


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024): digest.update(chunk)
    return digest.hexdigest()


def _ca(structure, chain: str) -> tuple[ScaffoldCA, ...]:
    result = []
    for residue in structure.first_model[chain]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue: continue
        label = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()).label()
        result.append(ScaffoldCA(len(result), label, Vector3(
            *(float(value) for value in residue["CA"].coord)
        )))
    return tuple(result)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--pose-catalog", required=True, type=Path)
    parser.add_argument("--field-artifact-sha256", required=True)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target = TargetRegistryLoader(paths).load(manifest_path=args.manifest, patch_path=args.patch)
        catalog = AdmissionCatalogReader().load(args.pose_catalog)
        field = FieldCache(paths.cache_root / "interaction_fields").load(args.field_artifact_sha256)
        scaffold = StructureLoader().load(args.scaffold)
        scaffold_hash = _sha256(scaffold.source_path)
        if catalog.target_id != target.target_id or catalog.scaffold_sha256 != scaffold_hash:
            raise ValueError("pose catalog target/scaffold provenance mismatch")
        if field.receptor_sha256 != target.receptor.sha256:
            raise ValueError("interaction field receptor provenance mismatch")
        if field.target_residue_labels != tuple(value.label() for value in target.patch.residues):
            raise ValueError("interaction field patch provenance mismatch")
        builder = OpportunityMapBuilder()
        ca = _ca(scaffold, args.chain)
        maps = tuple(builder.build(entry, ca, field.anchors) for entry in catalog.entries)
        artifact = OpportunityMapArtifact.create(
            target_id=target.target_id, scaffold_sha256=scaffold_hash,
            pose_catalog_artifact_sha256=catalog.artifact_sha256,
            pose_catalog_fingerprint=catalog.catalog_fingerprint,
            field_artifact_sha256=field.artifact_sha256,
            observed_field_fingerprint=field.observed_field_fingerprint,
            config=builder.config, maps=maps,
        )
        stored = OpportunityArtifactStore(args.project_root).write(artifact) if args.write else None
        active = [item for item in maps if item.nonzero_count]
        ranked = sorted(maps, key=lambda item: (-item.total_opportunity, item.pose_id))
        print(json.dumps({
            "status": "PASS", "target_id": target.target_id,
            "map_count": len(maps), "active_map_count": len(active),
            "zero_map_count": len(maps) - len(active),
            "map_shape": [len(ca), 20], "amino_acid_order": maps[0].amino_acid_order,
            "nonzero_count_total": sum(item.nonzero_count for item in maps),
            "active_residue_count_median": statistics.median(item.active_residue_count for item in maps),
            "total_opportunity_median": statistics.median(item.total_opportunity for item in maps),
            "total_opportunity_maximum": max(item.total_opportunity for item in maps),
            "top_map_summaries": [{
                "pose_id": item.pose_id, "nonzero_count": item.nonzero_count,
                "active_residue_count": item.active_residue_count,
                "total_opportunity": item.total_opportunity,
                "map_fingerprint": item.map_fingerprint,
            } for item in ranked[:12]],
            "collection_fingerprint": artifact.collection_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else False,
            "pose_catalog_artifact_sha256": catalog.artifact_sha256,
            "field_artifact_sha256": field.artifact_sha256,
            "directional_provisional_scale": builder.config.directional_provisional_scale,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
