#!/usr/bin/env python3
"""Validate unique pose/field provenance and summarize coarse anchor hostability."""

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
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatcher, ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.runtime import ProjectPaths


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _scaffold_ca(structure, chain_id: str) -> tuple[ScaffoldCA, ...]:
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        key = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip())
        result.append(ScaffoldCA(
            len(result), key.label(),
            position=Vector3(*(float(value) for value in residue["CA"].coord)),
        ))
    return tuple(result)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--pose-catalog", required=True, type=Path)
    parser.add_argument("--field-artifact-sha256", required=True)
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target = TargetRegistryLoader(paths).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        catalog = AdmissionCatalogReader().load(args.pose_catalog)
        field = FieldCache(paths.cache_root / "interaction_fields").load(
            args.field_artifact_sha256
        )
        scaffold = StructureLoader().load(args.scaffold)
        if catalog.target_id != target.target_id:
            raise ValueError("pose catalog target_id differs from target registry")
        if catalog.scaffold_sha256 != _sha256(scaffold.source_path):
            raise ValueError("pose catalog scaffold SHA256 differs from scaffold file")
        if field.receptor_sha256 != target.receptor.sha256:
            raise ValueError("interaction field receptor SHA256 differs from target registry")
        expected_labels = tuple(item.label() for item in target.patch.residues)
        if field.target_residue_labels != expected_labels:
            raise ValueError("interaction field target residues differ from target patch")
        ca = _scaffold_ca(scaffold, args.chain)
        matcher = PoseAnchorMatcher()
        summaries = tuple(matcher.match(entry, ca, field.anchors) for entry in catalog.entries)
        matched = tuple(value for value in summaries if value.matched_anchor_count)
        if not matched:
            raise ValueError("no unique admitted pose can host any target anchor")
        coverage = [value.anchor_coverage_fraction for value in summaries]
        scores = [value.total_best_reach_score for value in summaries]
        ranked = sorted(summaries, key=lambda value: (
            -value.anchor_coverage_fraction, -value.total_best_reach_score, value.pose_id
        ))
        print(json.dumps({
            "status": "PASS",
            "target_id": target.target_id,
            "unique_pose_count": len(catalog.entries),
            "scaffold_residue_count": len(ca),
            "anchor_count": len(field.anchors),
            "matched_pose_count": len(matched),
            "unmatched_pose_count": len(summaries) - len(matched),
            "coverage_minimum": min(coverage),
            "coverage_median": statistics.median(coverage),
            "coverage_maximum": max(coverage),
            "score_median": statistics.median(scores),
            "score_maximum": max(scores),
            "top_pose_summaries": [
                {
                    "pose_id": value.pose_id,
                    "matched_anchor_count": value.matched_anchor_count,
                    "matched_residue_count": value.matched_residue_count,
                    "anchor_coverage_fraction": value.anchor_coverage_fraction,
                    "total_best_reach_score": value.total_best_reach_score,
                    "interaction_kind_counts": dict(value.interaction_kind_counts),
                }
                for value in ranked[:12]
            ],
            "pose_catalog_artifact_sha256": catalog.artifact_sha256,
            "pose_catalog_fingerprint": catalog.catalog_fingerprint,
            "field_artifact_sha256": field.artifact_sha256,
            "observed_field_fingerprint": field.observed_field_fingerprint,
            "directional_matches_are_provisional": True,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
