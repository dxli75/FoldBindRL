#!/usr/bin/env python3
"""Assemble selected poses, Lx20 opportunities, HHH static features, and deferred gates."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import (
    GeneralizedContextError, GeneralizedContextStore, canonical, load_content_addressed, sha256_file,
)
from foldbindrl.rotamer_library.provider import DeferredRotamerFeasibilityProvider
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.topology.hhh_roles import assign_hhh_roles
from foldbindrl.topology.legal_mask import build_hhh_legal_action_mask


def _identity(document) -> str:
    return hashlib.sha256(canonical(document)).hexdigest()


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-query-artifact", required=True, type=Path)
    parser.add_argument("--selection-artifact", required=True, type=Path)
    parser.add_argument("--opportunity-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        query_path, query = load_content_addressed(
            args.target_query_artifact, "target-conditioned-hhh-query-v1",
        )
        selection_path, selection = load_content_addressed(
            args.selection_artifact, "global-pose-refine-selection-v1",
        )
        opportunity_path, opportunity = load_content_addressed(
            args.opportunity_artifact,
            "multi-scaffold-interaction-opportunity-collection-v1",
        )
        common = ("target_id", "spec_fingerprint", "target_frame_fingerprint", "receptor_sha256")
        if any(query.get(key) != selection.get(key) for key in common):
            raise GeneralizedContextError("target query and refine selection provenance differ")
        if any(opportunity.get(key) != selection.get(key) for key in common):
            raise GeneralizedContextError("opportunity collection and refine selection provenance differ")
        if opportunity.get("selection_artifact_sha256") != selection_path.stem:
            raise GeneralizedContextError("opportunity collection does not bind the selection artifact")
        if opportunity.get("selection_fingerprint") != selection.get("selection_fingerprint"):
            raise GeneralizedContextError("opportunity/selection fingerprint mismatch")
        selected_poses = selection.get("selected_poses")
        maps = opportunity.get("maps")
        if not isinstance(selected_poses, list) or not isinstance(maps, list):
            raise GeneralizedContextError("selected pose or opportunity inventory is absent")
        if len(selected_poses) != int(selection.get("selected_pose_count", -1)) or len(maps) != len(selected_poses):
            raise GeneralizedContextError("selected pose/opportunity count mismatch")
        candidates = query.get("selected")
        if not isinstance(candidates, list):
            raise GeneralizedContextError("target-conditioned scaffold inventory is absent")
        by_scaffold = {str(item["scaffold_id"]): item for item in candidates}
        required_scaffolds = sorted({str(item["scaffold_id"]) for item in selected_poses})
        if any(scaffold_id not in by_scaffold for scaffold_id in required_scaffolds):
            raise GeneralizedContextError("selected pose refers to scaffold outside target query")
        root = args.scaffold_root.resolve()
        if not root.is_dir() or not args.mkdssp.is_file():
            raise GeneralizedContextError("scaffold root or mkdssp executable is absent")
        dssp = DsspRunner(args.mkdssp)
        adapter = HHHAdapter()
        static_records = []
        static_by_scaffold = {}
        lengths = []
        for scaffold_id in required_scaffolds:
            candidate = by_scaffold[scaffold_id]
            structure = (root / str(candidate["relative_path"])).resolve()
            if not structure.is_relative_to(root) or not structure.is_file():
                raise GeneralizedContextError(f"unsafe or absent scaffold: {scaffold_id}")
            if sha256_file(structure) != str(candidate["structure_sha256"]):
                raise GeneralizedContextError(f"scaffold SHA256 mismatch: {scaffold_id}")
            chain_id = str(candidate["chain_id"])
            annotation = dssp.annotate(structure)
            sequence = annotation.sequence_for_chain(chain_id)
            if sequence != str(candidate["sequence"]):
                raise GeneralizedContextError(f"DSSP/query sequence mismatch: {scaffold_id}")
            topology = adapter.parse(sequence, annotation.secondary_structure_for_chain(chain_id))
            if topology.fingerprint != str(candidate["topology_fingerprint"]):
                raise GeneralizedContextError(f"DSSP topology fingerprint mismatch: {scaffold_id}")
            if annotation.annotation_sha256 != str(candidate["dssp_annotation_sha256"]):
                raise GeneralizedContextError(f"DSSP annotation fingerprint mismatch: {scaffold_id}")
            roles = assign_hhh_roles(annotation, chain_id=chain_id, topology=topology)
            mask = build_hhh_legal_action_mask(roles)
            static_identity = {
                "contract": "generalized-hhh-static-context-v1",
                "scaffold_id": scaffold_id, "structure_sha256": candidate["structure_sha256"],
                "chain_id": chain_id, "sequence": sequence,
                "topology_fingerprint": topology.fingerprint,
                "role_fingerprint": roles.role_fingerprint,
                "legal_mask_fingerprint": mask.mask_fingerprint,
            }
            static_id = _identity(static_identity)
            record = {
                "scaffold_static_id": static_id, "scaffold_id": scaffold_id,
                "source_family": candidate["source_family"],
                "relative_path": candidate["relative_path"],
                "structure_sha256": candidate["structure_sha256"], "chain_id": chain_id,
                "sequence": sequence, "length": len(sequence),
                "secondary_structure": annotation.secondary_structure_for_chain(chain_id),
                "topology_fingerprint": topology.fingerprint,
                "dssp_annotation_sha256": annotation.annotation_sha256,
                "residue_roles": [role.value for role in roles.roles],
                "role_fingerprint": roles.role_fingerprint,
                "amino_acid_order": mask.amino_acid_order,
                "legal_action_mask": [list(row) for row in mask.rows],
                "legal_mask_fingerprint": mask.mask_fingerprint,
            }
            static_records.append(record)
            static_by_scaffold[scaffold_id] = record
            lengths.append(len(sequence))
        contexts = []
        active_counts = []
        for expected_rank, (pose, opportunity_map) in enumerate(zip(selected_poses, maps, strict=True), 1):
            pose_key = (str(pose["scaffold_id"]), str(pose["pose_id"]))
            map_key = (str(opportunity_map["scaffold_id"]), str(opportunity_map["pose_id"]))
            if pose_key != map_key or int(pose["global_refine_rank"]) != expected_rank \
                    or int(opportunity_map["global_refine_rank"]) != expected_rank:
                raise GeneralizedContextError("pose/opportunity rank alignment mismatch")
            static = static_by_scaffold[pose_key[0]]
            values = opportunity_map.get("values")
            labels = opportunity_map.get("residue_labels")
            if not isinstance(values, list) or len(values) != static["length"]:
                raise GeneralizedContextError("opportunity length differs from scaffold sequence")
            if not isinstance(labels, list) or len(labels) != static["length"]:
                raise GeneralizedContextError("opportunity residue labels differ from scaffold sequence")
            if opportunity_map.get("amino_acid_order") != static["amino_acid_order"] \
                    or any(not isinstance(row, list) or len(row) != 20 for row in values):
                raise GeneralizedContextError("opportunity amino-acid axis is not Lx20 aligned")
            identity = {
                "contract": "generalized-scaffold-pose-context-v1",
                "target_id": selection["target_id"],
                "scaffold_static_id": static["scaffold_static_id"],
                "pose_id": pose["pose_id"],
                "map_fingerprint": opportunity_map["map_fingerprint"],
                "selection_artifact_sha256": selection_path.stem,
                "opportunity_artifact_sha256": opportunity_path.stem,
            }
            contexts.append({
                "context_id": _identity(identity), "global_refine_rank": expected_rank,
                "scaffold_static_id": static["scaffold_static_id"],
                "scaffold_id": pose["scaffold_id"], "pose_id": pose["pose_id"],
                "face_id": pose["face_id"], "task_id": pose["task_id"],
                "rigid_body_transform": {"rotation": pose["rotation"], "translation": pose["translation"]},
                "interface_separation": pose["interface_separation"],
                "minimum_distance": pose["minimum_distance"],
                "contacting_scaffold_atom_count": pose["contacting_scaffold_atom_count"],
                "normalized_coarse_score": pose["normalized_coarse_score"],
                "residue_labels": labels, "interaction_opportunity": values,
                "opportunity_map_fingerprint": opportunity_map["map_fingerprint"],
                "active_residue_count": opportunity_map["active_residue_count"],
                "total_opportunity": opportunity_map["total_opportunity"],
                "rotamer_feasibility_status": "DEFERRED_NOT_EVALUATED",
            })
            active_counts.append(int(opportunity_map["active_residue_count"]))
        provider = DeferredRotamerFeasibilityProvider()
        document = {
            "contract": "generalized-multi-scaffold-pose-context-collection-v1",
            "target_id": selection["target_id"], "spec_fingerprint": selection["spec_fingerprint"],
            "receptor_sha256": selection["receptor_sha256"],
            "target_frame_fingerprint": selection["target_frame_fingerprint"],
            "source_artifacts": {
                "target_query_sha256": query_path.stem,
                "refine_selection_sha256": selection_path.stem,
                "opportunity_collection_sha256": opportunity_path.stem,
                "interaction_field_sha256": opportunity["field_artifact_sha256"],
            },
            "storage_contract": {
                "static_scaffold_saved_once": True,
                "pose_context_references_static_id": True,
                "mcts_state_reference_field": "context_id",
                "mcts_state_must_not_embed_static_context": True,
                "fixed_backbone": True,
            },
            "eligibility": {
                "rotamer_provider_id": provider.provider_id,
                "rotamer_provider_readiness": provider.readiness.value,
                "rotamer_feasibility_status": "DEFERRED_NOT_EVALUATED",
                "monomer_prescreen_status": "PENDING",
                "dry_run_mcts_context_ready": True,
                "production_mcts_eligible": False,
                "rl_tensorization_ready": True,
                "production_rl_training_eligible": False,
                "blocking_gates": [
                    "REAL_ROTAMER_FEASIBILITY_DEFERRED",
                    "MONOMER_PRESCREEN_PENDING",
                    "GENERALIZED_SEED_GENERATION_PENDING",
                ],
            },
            "scaffold_count": len(static_records), "context_count": len(contexts),
            "scaffolds": static_records, "contexts": contexts,
        }
        stored = GeneralizedContextStore(args.project_root).write(document) if args.write else None
        print(json.dumps({
            "status": "PASS", "target_id": selection["target_id"],
            "scaffold_count": len(static_records), "context_count": len(contexts),
            "sequence_length_minimum": min(lengths),
            "sequence_length_median": statistics.median(lengths),
            "sequence_length_maximum": max(lengths),
            "active_residue_count_minimum": min(active_counts),
            "active_residue_count_median": statistics.median(active_counts),
            "active_residue_count_maximum": max(active_counts),
            "real_mkdssp_scaffold_call_count": len(static_records),
            "rotamer_provider_readiness": provider.readiness.value,
            "rotamer_feasibility_status": "DEFERRED_NOT_EVALUATED",
            "monomer_prescreen_status": "PENDING",
            "dry_run_mcts_context_ready": True,
            "production_mcts_eligible": False,
            "rl_tensorization_ready": True,
            "production_rl_training_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "collection_fingerprint": stored.collection_fingerprint if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (GeneralizedContextError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
