#!/usr/bin/env python3
"""Query offline HHH index for one target, then confirm selected candidates with real DSSP."""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.input.target_design_spec import TargetDesignSpecLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.scaffold_library.target_conditioned_query import (
    OfflineHHHIndexReader, TargetConditionedHHHQuery, TargetConditionedQueryStore,
)
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--index-manifest", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        spec = TargetDesignSpecLoader().load(args.spec, project_root=args.project_root)
        target = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        if spec.target_id != target.target_id:
            raise ValueError("TargetDesignSpec target_id differs from target registry")
        surface = TargetSurfaceFrameBuilder().build(
            target.loaded_structure, chain_id=target.patch.chain_id,
            target_residues=target.patch.residues,
        )
        offline_sha, indexed = OfflineHHHIndexReader().load(
            args.index_manifest, project_root=args.project_root
        )
        root = args.scaffold_root.resolve()
        dssp, adapter = DsspRunner(args.mkdssp), HHHAdapter()
        rejections: Counter[str] = Counter()

        def validate(entry):
            path = (root / entry.relative_path).resolve()
            if not path.is_relative_to(root):
                raise ValueError(f"unsafe indexed scaffold path: {entry.relative_path}")
            try:
                annotation = dssp.annotate(path)
                topology = adapter.parse(
                    annotation.sequence_for_chain(entry.chain_id),
                    annotation.secondary_structure_for_chain(entry.chain_id),
                )
                if topology.topology_class != "HHH":
                    rejections["NOT_HHH"] += 1
                    return None
                return annotation.annotation_sha256, topology.fingerprint
            except (OSError, TypeError, ValueError):
                rejections["DSSP_OR_HHH_REJECTED"] += 1
                return None

        selected = TargetConditionedHHHQuery().query(
            indexed,
            minimum_length=spec.scaffold_search.minimum_length,
            maximum_length=spec.scaffold_search.maximum_length,
            prefilter_limit=spec.scaffold_search.prefilter_limit,
            maximum_sequence_identity=spec.selection.maximum_sequence_identity,
            maximum_per_geometry_cluster=spec.selection.maximum_per_structural_cluster,
            patch_rms_radius=surface.patch_rms_radius,
            patch_max_radius=surface.patch_max_radius,
            topology_validator=validate,
        )
        stored = TargetConditionedQueryStore(args.project_root).write(
            target_id=target.target_id, spec_fingerprint=spec.spec_fingerprint,
            receptor_sha256=surface.receptor_sha256,
            registry_fingerprint=target.registry_fingerprint,
            patch_fingerprint=target.patch.patch_fingerprint,
            target_frame_fingerprint=surface.frame_fingerprint,
            patch_rms_radius=surface.patch_rms_radius,
            patch_max_radius=surface.patch_max_radius,
            offline_index_sha256=offline_sha, selected=selected,
        ) if args.write else None
        families = Counter(item.scored.indexed.source_family for item in selected)
        scores = [item.scored.target_fit_score for item in selected]
        print(json.dumps({
            "status": "PASS", "target_id": target.target_id,
            "spec_fingerprint": spec.spec_fingerprint,
            "registry_fingerprint": target.registry_fingerprint,
            "target_frame_fingerprint": surface.frame_fingerprint,
            "patch_rms_radius": surface.patch_rms_radius,
            "patch_max_radius": surface.patch_max_radius,
            "offline_index_sha256": offline_sha, "offline_index_count": len(indexed),
            "length_interval": [spec.scaffold_search.minimum_length, spec.scaffold_search.maximum_length],
            "selected_count": len(selected), "family_counts": dict(sorted(families.items())),
            "unique_geometry_cluster_count": len({
                item.scored.indexed.coarse_geometry_cluster_id for item in selected
            }),
            "target_fit_score_minimum": min(scores),
            "target_fit_score_median": sorted(scores)[len(scores) // 2],
            "target_fit_score_maximum": max(scores),
            "dssp_rejection_counts": dict(sorted(rejections.items())),
            "real_mkdssp_called": True,
            "retrieval_admission": "DSSP_CONFIRMED_TARGET_GEOMETRY_PREFILTER",
            "monomer_prescreen_status": "PENDING", "pose_sampling_status": "PENDING",
            "rotamer_feasibility_status": "PENDING", "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
            "top_scaffolds": [{
                "scaffold_id": item.scored.indexed.scaffold_id,
                "family": item.scored.indexed.source_family,
                "length": item.scored.indexed.length,
                "target_fit_score": item.scored.target_fit_score,
                "topology_fingerprint": item.topology_fingerprint,
            } for item in selected[:12]],
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError, sqlite3.Error) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
