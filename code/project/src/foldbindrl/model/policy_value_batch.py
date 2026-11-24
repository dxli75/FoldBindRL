"""Real-artifact sample assembly and variable-length PyTorch collation."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Sequence

import numpy as np
import torch

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.policy_value_input import (
    PolicyValueInput, PolicyValueInputEncoder, PolicyValueInputError,
)
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


@dataclass(frozen=True, slots=True)
class PolicyValueSample:
    root_id: str
    context_id: str
    scaffold_id: str
    pose_id: str
    encoded: PolicyValueInput


@dataclass(frozen=True, slots=True)
class PolicyValueBatch:
    binder_features: torch.Tensor
    binder_coordinates: torch.Tensor
    target_anchor_features: torch.Tensor
    target_anchor_coordinates: torch.Tensor
    interaction_opportunity: torch.Tensor
    legal_action_mask: torch.Tensor
    state_action_mask: torch.Tensor
    pose_features: torch.Tensor
    state_features: torch.Tensor
    binder_valid_mask: torch.Tensor
    target_anchor_valid_mask: torch.Tensor

    @property
    def batch_size(self) -> int:
        return int(self.binder_features.shape[0])

    def to(self, device: torch.device | str) -> "PolicyValueBatch":
        return PolicyValueBatch(**{
            name: getattr(self, name).to(device)
            for name in self.__dataclass_fields__
        })


def _ca_positions(structure, chain_id: str) -> tuple[Vector3, ...]:
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        result.append(Vector3(*(float(value) for value in residue["CA"].coord)))
    return tuple(result)


def load_real_policy_value_samples(
    *, context_artifact: str | Path, seed_root_artifact: str | Path,
    field_artifact: str | Path, scaffold_root: str | Path, sample_limit: int,
) -> list[PolicyValueSample]:
    if sample_limit < 1:
        raise PolicyValueInputError("sample limit must be positive")
    context_path, contexts = load_content_addressed(
        context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
    )
    _, roots = load_content_addressed(
        seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
    )
    if roots.get("source_context_artifact_sha256") != context_path.stem:
        raise PolicyValueInputError("seed roots do not bind supplied contexts")
    source_field_sha = str(contexts["source_artifacts"]["interaction_field_sha256"])
    field_path = Path(field_artifact).resolve()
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
        "weight": anchor.weight,
        "distance_tolerance": anchor.distance_tolerance,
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
            selected.append(root)
            seen_contexts.add(context_id)
            if len(selected) >= sample_limit:
                break
    root_path = Path(scaffold_root).resolve()
    if not root_path.is_dir():
        raise PolicyValueInputError("scaffold root does not exist")
    loader, encoder, ca_cache = StructureLoader(), PolicyValueInputEncoder(), {}
    samples = []
    for root in selected:
        context = context_by_id[str(root["context_id"])]
        static = static_by_id[str(context["scaffold_static_id"])]
        scaffold_id = str(static["scaffold_id"])
        if scaffold_id not in ca_cache:
            structure_path = (root_path / str(static["relative_path"])).resolve()
            if not structure_path.is_relative_to(root_path) or not structure_path.is_file() \
                    or sha256_file(structure_path) != str(static["structure_sha256"]):
                raise PolicyValueInputError(f"unsafe or mismatched scaffold: {scaffold_id}")
            ca_cache[scaffold_id] = _ca_positions(
                loader.load(structure_path), str(static["chain_id"]),
            )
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
            residue_roles=static["residue_roles"], legal_action_mask=static["legal_action_mask"],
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
        samples.append(PolicyValueSample(
            str(root["root_id"]), str(root["context_id"]), scaffold_id,
            str(context["pose_id"]), encoded,
        ))
    if not samples:
        raise PolicyValueInputError("no policy-value samples were assembled")
    return samples


def collate_policy_value_inputs(samples: Sequence[PolicyValueSample]) -> PolicyValueBatch:
    if not samples:
        raise PolicyValueInputError("cannot collate an empty policy-value batch")
    batch_size = len(samples)
    maximum_length = max(item.encoded.binder_features.shape[0] for item in samples)
    maximum_anchor_count = max(item.encoded.target_anchor_features.shape[0] for item in samples)
    binder_features = np.zeros((batch_size, maximum_length, 50), dtype=np.float32)
    binder_coordinates = np.zeros((batch_size, maximum_length, 3), dtype=np.float32)
    target_features = np.zeros((batch_size, maximum_anchor_count, 33), dtype=np.float32)
    target_coordinates = np.zeros((batch_size, maximum_anchor_count, 3), dtype=np.float32)
    opportunity = np.zeros((batch_size, maximum_length, 20), dtype=np.float32)
    legal = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    actions = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    pose = np.zeros((batch_size, 16), dtype=np.float32)
    state = np.zeros((batch_size, 2), dtype=np.float32)
    binder_valid = np.zeros((batch_size, maximum_length), dtype=np.bool_)
    target_valid = np.zeros((batch_size, maximum_anchor_count), dtype=np.bool_)
    for row, sample in enumerate(samples):
        value = sample.encoded
        length, anchor_count = value.binder_features.shape[0], value.target_anchor_features.shape[0]
        binder_features[row, :length] = value.binder_features
        binder_coordinates[row, :length] = value.binder_coordinates
        target_features[row, :anchor_count] = value.target_anchor_features
        target_coordinates[row, :anchor_count] = value.target_anchor_coordinates
        opportunity[row, :length] = value.interaction_opportunity
        legal[row, :length] = value.legal_action_mask
        actions[row, :length] = value.state_action_mask
        pose[row] = value.pose_features
        state[row] = value.state_features
        binder_valid[row, :length] = True
        target_valid[row, :anchor_count] = True
    return PolicyValueBatch(
        *(torch.from_numpy(value) for value in (
            binder_features, binder_coordinates, target_features, target_coordinates,
            opportunity, legal, actions, pose, state, binder_valid, target_valid,
        )),
    )
