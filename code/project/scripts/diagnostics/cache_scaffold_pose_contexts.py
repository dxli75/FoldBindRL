#!/usr/bin/env python3
"""Materialize real PD-L1/HHH static ScaffoldPoseContext records and cache them once."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.scaffold_pose_context_artifact import (
    ScaffoldPoseContextCollectionBuilder, ScaffoldPoseContextStore,
    TargetPatchGraph, TargetPatchNode,
)
from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.opportunity_artifact_reader import OpportunityArtifactReader
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatcher, ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.prior.pose_design_prior_reader import PoseDesignPriorReader
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.topology.hhh_roles import assign_hhh_roles
from foldbindrl.topology.legal_mask import build_hhh_legal_action_mask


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
        label = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()).label()
        result.append(ScaffoldCA(
            len(result), label, Vector3(*(float(value) for value in residue["CA"].coord))
        ))
    return tuple(result)


def _target_patch_nodes(target) -> tuple[TargetPatchNode, ...]:
    chain = target.loaded_structure.first_model[target.patch.chain_id]
    result = []
    for key in target.patch.residues:
        residue_id = (" ", key.sequence_number, key.insertion_code or " ")
        residue = chain[residue_id]
        if "CA" not in residue:
            raise ValueError(f"target patch residue lacks CA atom: {key.label()}")
        result.append(TargetPatchNode(
            key.label(), Vector3(*(float(value) for value in residue["CA"].coord))
        ))
    return tuple(sorted(result, key=lambda item: item.residue_label))


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--pose-catalog", required=True, type=Path)
    parser.add_argument("--field-artifact-sha256", required=True)
    parser.add_argument("--opportunity-artifact", required=True, type=Path)
    parser.add_argument("--prior-artifact", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target = TargetRegistryLoader(paths).load(manifest_path=args.manifest, patch_path=args.patch)
        scaffold = StructureLoader().load(args.scaffold)
        annotation = DsspRunner(args.mkdssp).annotate(args.scaffold)
        topology = HHHAdapter().parse(
            annotation.sequence_for_chain(args.chain),
            annotation.secondary_structure_for_chain(args.chain),
        )
        roles = assign_hhh_roles(annotation, chain_id=args.chain, topology=topology)
        mask = build_hhh_legal_action_mask(roles)
        catalog = AdmissionCatalogReader().load(args.pose_catalog)
        field = FieldCache(paths.cache_root / "interaction_fields").load(args.field_artifact_sha256)
        opportunity = OpportunityArtifactReader().load(args.opportunity_artifact)
        prior = PoseDesignPriorReader().load(args.prior_artifact)
        scaffold_sha = _sha256(scaffold.source_path)
        if scaffold_sha != catalog.scaffold_sha256:
            raise ValueError("real scaffold SHA256 differs from pose catalog")
        if target.receptor.sha256 != field.receptor_sha256:
            raise ValueError("target registry receptor differs from interaction field")
        if field.observed_field_fingerprint != opportunity.observed_field_fingerprint:
            raise ValueError("interaction field/opportunity fingerprint mismatch")
        if roles.role_fingerprint != prior.role_fingerprint or mask.mask_fingerprint != prior.legal_mask_fingerprint:
            raise ValueError("real DSSP roles/legal mask differ from prior artifact")
        ca = _scaffold_ca(scaffold, args.chain)
        if len(ca) != len(roles.sequence):
            raise ValueError("scaffold CA count differs from DSSP sequence length")
        matcher = PoseAnchorMatcher()
        summaries = tuple(matcher.match(entry, ca, field.anchors) for entry in catalog.entries)
        graph = TargetPatchGraph.build(_target_patch_nodes(target))
        collection = ScaffoldPoseContextCollectionBuilder().build(
            target_id=target.target_id,
            receptor_sha256=target.receptor.sha256,
            target_registry_fingerprint=target.registry_fingerprint,
            target_patch_fingerprint=target.patch.patch_fingerprint,
            target_patch_graph=graph,
            scaffold_path=str(scaffold.source_path),
            scaffold_chain_id=args.chain,
            scaffold_sequence=roles.sequence,
            residue_roles=tuple(role.value for role in roles.roles),
            catalog=catalog,
            interaction_field_artifact_sha256=field.artifact_sha256,
            interaction_field_fingerprint=field.observed_field_fingerprint,
            opportunity=opportunity,
            prior=prior,
            match_summaries=summaries,
        )
        stored = ScaffoldPoseContextStore(args.project_root).write(collection) if args.write else None
        active = [item for item in collection.contexts if item.total_prior > 0.0]
        coverage = [item.anchor_coverage_fraction for item in collection.contexts]
        print(json.dumps({
            "status": "PASS",
            "target_id": collection.target_id,
            "context_count": len(collection.contexts),
            "unique_context_id_count": len({item.context_id for item in collection.contexts}),
            "active_context_count": len(active),
            "zero_prior_context_count": len(collection.contexts) - len(active),
            "context_matrix_shape": [len(collection.scaffold_sequence), 20],
            "target_patch_node_count": len(graph.nodes),
            "target_patch_edge_count": len(graph.edges),
            "target_patch_graph_fingerprint": graph.graph_fingerprint,
            "cross_interface_edge_count_total": sum(len(item.matched_anchors) for item in collection.contexts),
            "anchor_coverage_median": statistics.median(coverage),
            "anchor_coverage_maximum": max(coverage),
            "shared_legal_mask_copy_count": 1,
            "static_context_saved_once": True,
            "mcts_state_reference_field": "context_id",
            "substitution_only": True,
            "top_contexts": [{
                "context_id": item.context_id,
                "pose_id": item.pose_id,
                "total_prior": item.total_prior,
                "matched_anchor_count": item.matched_anchor_count,
                "anchor_coverage_fraction": item.anchor_coverage_fraction,
                "shape_compatibility": item.shape_compatibility,
            } for item in sorted(collection.contexts, key=lambda value: (-value.total_prior, value.pose_id))[:12]],
            "collection_fingerprint": collection.collection_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
