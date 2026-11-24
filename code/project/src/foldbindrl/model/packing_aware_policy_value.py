"""Packing-aware fusion around the invariant geometry policy/value network."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

import numpy as np
import torch
from torch import nn

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.geometry_policy_value import (
    GeometryAwarePolicyValueNetwork,
    GeometryPolicyValueConfig,
)
from foldbindrl.model.packing_policy_features import (
    PACKING_POLICY_FEATURE_CONTRACT,
    PackingPolicyFeatureEncoder,
)
from foldbindrl.model.policy_value_batch import (
    PolicyValueBatch,
    PolicyValueSample,
    collate_policy_value_inputs,
)
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder, PolicyValueInputError
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueSample:
    base: PolicyValueSample
    packing_action_mask: np.ndarray
    packing_action_features: np.ndarray
    packing_state_features: np.ndarray
    packing_feature_fingerprint: str
    # Stage 120F29A: packing_action_mask remains packing-evidence support.
    # proposal_action_mask is the actual Policy proposal domain.
    proposal_action_mask: np.ndarray | None = None
    # True only when packing features describe this exact sequence/state.
    packing_features_current: bool = True
    # Separate identity for the Policy proposal-domain view.
    policy_action_view_fingerprint: str = ""


@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueBatch:
    base: PolicyValueBatch
    packing_action_mask: torch.Tensor
    packing_action_features: torch.Tensor
    packing_state_features: torch.Tensor
    proposal_action_mask: torch.Tensor | None = None
    packing_features_current: torch.Tensor | None = None

    @property
    def batch_size(self) -> int:
        return self.base.batch_size

    def to(self, device: torch.device | str) -> "PackingAwarePolicyValueBatch":
        return PackingAwarePolicyValueBatch(
            self.base.to(device),
            self.packing_action_mask.to(device),
            self.packing_action_features.to(device),
            self.packing_state_features.to(device),
            None if self.proposal_action_mask is None
            else self.proposal_action_mask.to(device),
            None if self.packing_features_current is None
            else self.packing_features_current.to(device),
        )


@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueConfig:
    fusion_dimension: int = 64
    dropout: float = 0.0

    def __post_init__(self) -> None:
        if self.fusion_dimension < 8 or self.dropout < 0.0 or self.dropout >= 1.0:
            raise ValueError("packing fusion dimension or dropout is invalid")


class PackingAwarePolicyValueNetwork(nn.Module):
    """Geometry logits/value plus a trainable dynamic packing residual and exact mask."""

    architecture = "packing-aware-geometry-two-stream-graph-transformer-v1"

    def __init__(
        self,
        geometry_config: GeometryPolicyValueConfig | None = None,
        packing_config: PackingAwarePolicyValueConfig | None = None,
        geometry_network: GeometryAwarePolicyValueNetwork | None = None,
    ) -> None:
        super().__init__()
        self.packing_config = packing_config or PackingAwarePolicyValueConfig()
        self.geometry_network = geometry_network or GeometryAwarePolicyValueNetwork(geometry_config)
        dimension = self.packing_config.fusion_dimension
        dropout = self.packing_config.dropout
        self.packing_action_encoder = nn.Sequential(
            nn.Linear(4, dimension), nn.SiLU(), nn.Dropout(dropout),
            nn.Linear(dimension, dimension),
        )
        self.packing_state_encoder = nn.Sequential(
            nn.Linear(7, dimension), nn.SiLU(), nn.Dropout(dropout),
            nn.Linear(dimension, dimension),
        )
        self.packing_action_head = nn.Sequential(
            nn.SiLU(), nn.LayerNorm(dimension), nn.Linear(dimension, 1),
        )
        self.packing_value_head = nn.Sequential(
            nn.SiLU(), nn.LayerNorm(dimension),
            nn.Linear(dimension, dimension // 2), nn.SiLU(),
            nn.Linear(dimension // 2, 1),
        )

    def forward(self, batch: PackingAwarePolicyValueBatch) -> dict[str, torch.Tensor]:
        base = batch.base
        if batch.packing_action_mask.shape != base.state_action_mask.shape:
            raise ValueError("packing and base action-mask axes differ")
        if batch.packing_action_features.shape != (*base.state_action_mask.shape, 4):
            raise ValueError("packing action feature tensor must be BxLx20x4")
        if batch.packing_state_features.shape != (base.batch_size, 7):
            raise ValueError("packing state feature tensor must be Bx7")
        if batch.packing_action_mask.dtype != torch.bool:
            raise ValueError("packing action mask must be boolean")
        proposal_action_mask = (
            batch.packing_action_mask
            if batch.proposal_action_mask is None
            else batch.proposal_action_mask
        )
        if proposal_action_mask.shape != base.state_action_mask.shape \
                or proposal_action_mask.dtype != torch.bool:
            raise ValueError("proposal action mask axes or dtype differ")
        packing_features_current = (
            torch.ones(
                (base.batch_size,), dtype=torch.bool,
                device=base.state_action_mask.device,
            )
            if batch.packing_features_current is None
            else batch.packing_features_current
        )
        if packing_features_current.shape != (base.batch_size,) \
                or packing_features_current.dtype != torch.bool:
            raise ValueError("packing feature-validity gate axes or dtype differ")
        effective_mask = base.state_action_mask & proposal_action_mask
        effective_mask = effective_mask & base.binder_valid_mask.unsqueeze(-1)
        if not effective_mask.flatten(1).any(dim=1).all():
            if batch.proposal_action_mask is None:
                raise ValueError(
                    "one or more samples have no topology-and-packing legal action"
                )
            raise ValueError("one or more samples have no current proposal action")
        base_output = self.geometry_network(base)
        state_embedding = self.packing_state_encoder(batch.packing_state_features)
        action_embedding = self.packing_action_encoder(batch.packing_action_features)
        action_embedding = action_embedding + state_embedding[:, None, None, :]
        raw_packing_policy_delta = self.packing_action_head(action_embedding).squeeze(-1)
        packing_gate = packing_features_current.to(raw_packing_policy_delta.dtype)
        packing_policy_delta = (
            raw_packing_policy_delta * packing_gate[:, None, None]
        )
        policy_logits = base_output["policy_logits"] + packing_policy_delta
        policy_logits = policy_logits.masked_fill(~effective_mask, -1e9)
        flat_probability = torch.softmax(policy_logits.flatten(1), dim=-1)
        flat_probability = flat_probability * effective_mask.flatten(1).to(flat_probability.dtype)
        flat_probability = flat_probability / flat_probability.sum(dim=-1, keepdim=True).clamp_min(1e-12)
        policy_probability = flat_probability.view_as(policy_logits)
        raw_packing_value_delta = self.packing_value_head(state_embedding).squeeze(-1)
        packing_value_delta = raw_packing_value_delta * packing_gate
        base_value_logit = torch.atanh(base_output["value"].clamp(-0.999999, 0.999999))
        value = torch.tanh(base_value_logit + packing_value_delta)
        return {
            "policy_logits": policy_logits,
            "policy_probability": policy_probability,
            "value": value,
            "base_value": base_output["value"],
            "packing_value_delta": packing_value_delta,
            "packing_policy_delta": packing_policy_delta,
            "raw_packing_value_delta": raw_packing_value_delta,
            "raw_packing_policy_delta": raw_packing_policy_delta,
            "packing_features_current": packing_features_current,
            "proposal_action_mask": proposal_action_mask,
            "effective_action_mask": effective_mask,
        }


def _ca_positions(structure: Any, chain_id: str) -> tuple[Vector3, ...]:
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        result.append(Vector3(*(float(value) for value in residue["CA"].coord)))
    return tuple(result)


def load_real_packing_policy_value_samples(
    *,
    context_artifact: str | Path,
    verified_context_artifact: str | Path,
    packing_seed_root_artifact: str | Path,
    packing_feature_artifact: str | Path,
    field_artifact: str | Path,
    scaffold_root: str | Path,
    sample_limit: int = 0,
) -> list[PackingAwarePolicyValueSample]:
    if sample_limit < 0:
        raise PolicyValueInputError("sample limit cannot be negative")
    context_path, contexts = load_content_addressed(
        context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
    )
    verified_path, verified = load_content_addressed(
        verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
    )
    root_path, roots = load_content_addressed(
        packing_seed_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
    )
    feature_path, features = load_content_addressed(
        packing_feature_artifact, PACKING_POLICY_FEATURE_CONTRACT,
    )
    if verified.get("source_context_artifact_sha256") != context_path.stem:
        raise PolicyValueInputError("verified contexts do not bind supplied source contexts")
    if roots.get("verified_context_artifact_sha256") != verified_path.stem:
        raise PolicyValueInputError("packing roots do not bind supplied verified contexts")
    if features.get("verified_context_artifact_sha256") != verified_path.stem \
            or features.get("packing_seed_root_artifact_sha256") != root_path.stem:
        raise PolicyValueInputError("packing features do not bind supplied contexts and roots")
    target_ids = {contexts.get("target_id"), verified.get("target_id"), roots.get("target_id"), features.get("target_id")}
    if len(target_ids) != 1:
        raise PolicyValueInputError("packing-aware source target IDs differ")
    source_field_sha = str(contexts["source_artifacts"]["interaction_field_sha256"])
    field_path = Path(field_artifact).resolve()
    if not field_path.is_file() or field_path.stem != source_field_sha:
        raise PolicyValueInputError("field artifact path differs from source-context provenance")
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
    static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
    source_context_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
    verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
    feature_by_root = {str(value["root_id"]): value for value in features["records"]}
    if len(feature_by_root) != len(features["records"]):
        raise PolicyValueInputError("packing feature records contain duplicate root IDs")
    selected_roots = sorted(roots["roots"], key=lambda value: (
        int(value["packing_rank"]), -int(value["packing_assignment_count"]), str(value["root_id"]),
    ))
    if sample_limit:
        selected_roots = selected_roots[:sample_limit]
    scaffold_root_path = Path(scaffold_root).resolve()
    if not scaffold_root_path.is_dir():
        raise PolicyValueInputError("scaffold root does not exist")
    loader = StructureLoader()
    base_encoder = PolicyValueInputEncoder()
    packing_encoder = PackingPolicyFeatureEncoder()
    ca_cache: dict[str, tuple[Vector3, ...]] = {}
    samples = []
    for root in selected_roots:
        root_id, verified_id = str(root["root_id"]), str(root["context_id"])
        verified_context = verified_by_id.get(verified_id)
        record = feature_by_root.get(root_id)
        if verified_context is None or record is None:
            raise PolicyValueInputError("root lacks verified context or packing feature record")
        source_id = str(verified_context["source_context_id"])
        source_context = source_context_by_id.get(source_id)
        if source_context is None or str(root["source_context_id"]) != source_id:
            raise PolicyValueInputError("packing root source-context reference is inconsistent")
        static_id = str(source_context["scaffold_static_id"])
        static = static_by_id.get(static_id)
        if static is None or str(root["scaffold_static_id"]) != static_id:
            raise PolicyValueInputError("packing root scaffold-static reference is inconsistent")
        scaffold_id = str(static["scaffold_id"])
        if scaffold_id not in ca_cache:
            structure_path = (scaffold_root_path / str(static["relative_path"])).resolve()
            if not structure_path.is_relative_to(scaffold_root_path) or not structure_path.is_file() \
                    or sha256_file(structure_path) != str(static["structure_sha256"]):
                raise PolicyValueInputError(f"unsafe or mismatched scaffold: {scaffold_id}")
            ca_cache[scaffold_id] = _ca_positions(
                loader.load(structure_path), str(static["chain_id"]),
            )
        ca = ca_cache[scaffold_id]
        if len(ca) != int(static["length"]):
            raise PolicyValueInputError(f"CA/sequence length mismatch: {scaffold_id}")
        rigid = source_context["rigid_body_transform"]
        transform = RigidTransform(
            Matrix3(tuple(tuple(float(value) for value in row) for row in rigid["rotation"])),
            Vector3(*(float(value) for value in rigid["translation"])),
        )
        transformed = [list(transform.apply_position(value).as_tuple()) for value in ca]
        state = root["initial_mcts_state"]
        base_encoded = base_encoder.encode(
            sequence=str(state["sequence"]), parent_sequence=str(root["parent_sequence"]),
            residue_roles=static["residue_roles"], legal_action_mask=static["legal_action_mask"],
            interaction_opportunity=source_context["interaction_opportunity"],
            binder_coordinates=transformed, target_anchors=anchors,
            rotation=rigid["rotation"], translation=rigid["translation"],
            interface_separation=float(source_context["interface_separation"]),
            minimum_distance=float(source_context["minimum_distance"]),
            contacting_scaffold_atom_count=int(source_context["contacting_scaffold_atom_count"]),
            normalized_coarse_score=float(source_context["normalized_coarse_score"]),
            remaining_budget=int(state["remaining_budget"]),
            initial_budget=int(roots["config"]["initial_mcts_mutation_budget"]),
            mutation_history=state["mutation_history"],
        )
        packing_encoded = packing_encoder.encode(
            context=verified_context,
            sequence=str(state["sequence"]),
            viable_packing_fingerprints=state["viable_packing_fingerprints"],
            rotamer_assignments=state.get("rotamer_assignments", []),
        )
        if record.get("dynamic_feature_fingerprint") != packing_encoded.feature_fingerprint \
                or record.get("sequence") != state["sequence"]:
            raise PolicyValueInputError("recomputed packing feature differs from cached record")
        samples.append(PackingAwarePolicyValueSample(
            base=PolicyValueSample(
                root_id, verified_id, scaffold_id, str(source_context["pose_id"]), base_encoded,
            ),
            packing_action_mask=packing_encoded.packing_action_mask,
            packing_action_features=packing_encoded.packing_action_features,
            packing_state_features=packing_encoded.packing_state_features,
            packing_feature_fingerprint=packing_encoded.feature_fingerprint,
        ))
    if not samples:
        raise PolicyValueInputError("no packing-aware policy/value samples were assembled")
    return samples


def collate_packing_policy_value_inputs(
    samples: Sequence[PackingAwarePolicyValueSample],
) -> PackingAwarePolicyValueBatch:
    if not samples:
        raise PolicyValueInputError("cannot collate an empty packing-aware batch")
    base = collate_policy_value_inputs([value.base for value in samples])
    batch_size, maximum_length = base.binder_features.shape[:2]
    mask = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    proposal = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    action = np.zeros((batch_size, maximum_length, 20, 4), dtype=np.float32)
    state = np.zeros((batch_size, 7), dtype=np.float32)
    current = np.zeros((batch_size,), dtype=np.bool_)
    for row, sample in enumerate(samples):
        length = sample.packing_action_mask.shape[0]
        if sample.packing_action_mask.shape != (length, 20) \
                or sample.packing_action_features.shape != (length, 20, 4) \
                or sample.packing_state_features.shape != (7,):
            raise PolicyValueInputError("packing-aware sample has invalid feature axes")
        if length != sample.base.encoded.binder_features.shape[0]:
            raise PolicyValueInputError("base and packing sequence axes differ")
        proposal_value = (
            sample.packing_action_mask
            if sample.proposal_action_mask is None
            else np.asarray(sample.proposal_action_mask, dtype=np.bool_)
        )
        if proposal_value.shape != (length, 20):
            raise PolicyValueInputError("proposal action mask axes differ")
        mask[row, :length] = sample.packing_action_mask
        proposal[row, :length] = proposal_value
        action[row, :length] = sample.packing_action_features
        state[row] = sample.packing_state_features
        current[row] = bool(sample.packing_features_current)
    return PackingAwarePolicyValueBatch(
        base=base,
        packing_action_mask=torch.from_numpy(mask),
        packing_action_features=torch.from_numpy(action),
        packing_state_features=torch.from_numpy(state),
        proposal_action_mask=torch.from_numpy(proposal),
        packing_features_current=torch.from_numpy(current),
    )
