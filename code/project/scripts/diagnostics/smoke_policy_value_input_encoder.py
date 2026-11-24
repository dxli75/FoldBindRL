#!/usr/bin/env python3
"""Tensorize distinct real generalized roots without creating replay or training labels."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.policy_value_input import (
    PolicyValueInputEncoder, PolicyValueInputError, PolicyValueInputManifestStore,
)
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


def _ca_positions(structure, chain_id: str):
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        result.append(Vector3(*(float(value) for value in residue["CA"].coord)))
    return tuple(result)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=32)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.sample_limit < 1:
            raise PolicyValueInputError("sample limit must be positive")
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        root_path, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem:
            raise PolicyValueInputError("seed roots do not bind supplied contexts")
        source_field_sha = str(contexts["source_artifacts"]["interaction_field_sha256"])
        field_path = args.field_artifact.resolve()
        if not field_path.is_file() or field_path.stem != source_field_sha:
            raise PolicyValueInputError("field artifact path does not match context provenance")
        field = FieldCache(field_path.parent).load(source_field_sha)
        if field.artifact_sha256 != source_field_sha or field.receptor_sha256 != contexts["receptor_sha256"]:
            raise PolicyValueInputError("field artifact content differs from generalized target")
        anchors = [{
            "interaction_kind": anchor.interaction_kind.value,
            "partner_amino_acids": list(anchor.partner_amino_acids),
            "position": list(anchor.position.as_tuple()),
            "direction": list(anchor.direction.as_tuple()) if anchor.direction else None,
            "weight": anchor.weight, "distance_tolerance": anchor.distance_tolerance,
            "angular_tolerance_degrees": anchor.angular_tolerance_degrees,
        } for anchor in field.anchors]
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected = []
        seen_contexts = set()
        for root in sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        )):
            context_id = str(root["context_id"])
            if context_id not in seen_contexts:
                selected.append(root); seen_contexts.add(context_id)
                if len(selected) >= args.sample_limit:
                    break
        scaffold_root = args.scaffold_root.resolve()
        loader, encoder = StructureLoader(), PolicyValueInputEncoder()
        ca_cache = {}
        samples = []
        for root in selected:
            context = context_by_id[str(root["context_id"])]
            static = static_by_id[str(context["scaffold_static_id"])]
            scaffold_id = str(static["scaffold_id"])
            if scaffold_id not in ca_cache:
                structure_path = (scaffold_root / str(static["relative_path"])).resolve()
                if not structure_path.is_relative_to(scaffold_root) or not structure_path.is_file() \
                        or sha256_file(structure_path) != str(static["structure_sha256"]):
                    raise PolicyValueInputError(f"unsafe or mismatched scaffold: {scaffold_id}")
                ca_cache[scaffold_id] = _ca_positions(loader.load(structure_path), str(static["chain_id"]))
            ca = ca_cache[scaffold_id]
            if len(ca) != int(static["length"]):
                raise PolicyValueInputError(f"CA/sequence length mismatch: {scaffold_id}")
            rigid = context["rigid_body_transform"]
            transform = RigidTransform(
                Matrix3(tuple(tuple(float(value) for value in row) for row in rigid["rotation"])),
                Vector3(*(float(value) for value in rigid["translation"])),
            )
            transformed = [list(transform.apply_position(value).as_tuple()) for value in ca]
            initial = root["initial_mcts_state"]
            encoded = encoder.encode(
                sequence=str(initial["sequence"]), parent_sequence=str(root["parent_sequence"]),
                residue_roles=static["residue_roles"],
                legal_action_mask=static["legal_action_mask"],
                interaction_opportunity=context["interaction_opportunity"],
                binder_coordinates=transformed, target_anchors=anchors,
                rotation=rigid["rotation"], translation=rigid["translation"],
                interface_separation=float(context["interface_separation"]),
                minimum_distance=float(context["minimum_distance"]),
                contacting_scaffold_atom_count=int(context["contacting_scaffold_atom_count"]),
                normalized_coarse_score=float(context["normalized_coarse_score"]),
                remaining_budget=int(initial["remaining_budget"]),
                initial_budget=int(roots["config"]["initial_mcts_mutation_budget"]),
                mutation_history=initial["mutation_history"],
            )
            samples.append({
                "root_id": root["root_id"], "context_id": root["context_id"],
                "scaffold_id": scaffold_id, "pose_id": context["pose_id"],
                "sequence_length": len(initial["sequence"]), "anchor_count": len(anchors),
                "shapes": encoded.shape_document(),
                "legal_action_count": int(encoded.state_action_mask.sum()),
                "input_fingerprint": encoded.input_fingerprint,
            })
        if not samples:
            raise PolicyValueInputError("no policy-value inputs were encoded")
        document = {
            "contract": "policy-value-input-manifest-v1",
            "target_id": contexts["target_id"],
            "source_context_artifact_sha256": context_path.stem,
            "source_seed_root_artifact_sha256": root_path.stem,
            "source_interaction_field_artifact_sha256": source_field_sha,
            "feature_schema": encoder.schema_document(),
            "sample_selection": "ONE_PARENT_PREFERRED_ROOT_PER_GLOBAL_REFINE_RANKED_CONTEXT",
            "sample_count": len(samples), "samples": samples,
            "eligibility": {
                "tensor_contract_ready": True,
                "pytorch_adapter_pending": True,
                "policy_value_network_pending": True,
                "training_labels_present": False,
                "rl_experience_eligible": False,
                "production_rl_training_eligible": False,
            },
        }
        core = dict(document)
        document["manifest_fingerprint"] = hashlib.sha256(
            json.dumps(core, sort_keys=True, separators=(",", ":"), allow_nan=False).encode(),
        ).hexdigest()
        stored = PolicyValueInputManifestStore(args.project_root).write(document) if args.write else None
        lengths = [item["sequence_length"] for item in samples]
        legal_counts = [item["legal_action_count"] for item in samples]
        print(json.dumps({
            "status": "PASS", "target_id": contexts["target_id"],
            "sample_count": len(samples), "distinct_context_count": len(seen_contexts),
            "distinct_scaffold_count": len({item["scaffold_id"] for item in samples}),
            "sequence_length_minimum": min(lengths), "sequence_length_maximum": max(lengths),
            "target_anchor_count": len(anchors),
            "binder_feature_dimension": encoder.binder_feature_dimension,
            "target_anchor_feature_dimension": encoder.target_anchor_feature_dimension,
            "policy_output_axis": "Lx20", "value_output_axis": "SCALAR",
            "legal_action_count_minimum": min(legal_counts),
            "legal_action_count_maximum": max(legal_counts),
            "coordinate_frame": "TARGET_RECEPTOR_GLOBAL_FRAME_ANGSTROM",
            "numpy_tensor_contract_ready": True,
            "pytorch_adapter_pending": True, "policy_value_network_pending": True,
            "training_labels_present": False, "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
            "manifest_fingerprint": document["manifest_fingerprint"],
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
