#!/usr/bin/env bash
# FoldBindRL_next Stage 9O: geometry-aware two-stream graph Transformer forward path.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/46_initialize_geometry_aware_policy_value_network.log"
    local payload="${log_root}/payload.46.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/model/policy_value_input.py" ] || \
       [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/field_cache.py" ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=361\nREASON=STAGE_9N_OR_ARTIFACT_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 361
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import numpy, pytest, torch; from foldbindrl.model.policy_value_input import PolicyValueInputEncoder' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=362\nREASON=PYTORCH_NUMPY_OR_PROJECT_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 362
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/model" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/model" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 363

    cat >"$payload/src/foldbindrl/model/policy_value_batch.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/model/geometry_policy_value.py" <<'PY'
"""Rigid-frame-invariant two-stream graph Transformer with residual opportunity policy."""

from __future__ import annotations

import math
from dataclasses import dataclass

import torch
from torch import nn
from torch.nn import functional as F

from foldbindrl.model.policy_value_batch import PolicyValueBatch


@dataclass(frozen=True, slots=True)
class GeometryPolicyValueConfig:
    model_dimension: int = 128
    attention_heads: int = 8
    layer_count: int = 3
    radial_basis_count: int = 16
    maximum_distance: float = 24.0
    feedforward_multiplier: int = 4
    dropout: float = 0.0
    opportunity_prior_floor: float = 1e-3

    def __post_init__(self) -> None:
        if self.model_dimension < 16 or self.model_dimension % self.attention_heads:
            raise ValueError("model dimension must be divisible by attention heads")
        if self.layer_count < 1 or self.radial_basis_count < 4 or self.maximum_distance <= 0:
            raise ValueError("graph Transformer depth/RBF/distance configuration is invalid")
        if self.opportunity_prior_floor <= 0:
            raise ValueError("opportunity prior floor must be positive")


class RadialBasis(nn.Module):
    def __init__(self, count: int, maximum_distance: float) -> None:
        super().__init__()
        centers = torch.linspace(0.0, maximum_distance, count)
        spacing = maximum_distance / max(1, count - 1)
        self.register_buffer("centers", centers)
        self.gamma = 1.0 / max(spacing * spacing, 1e-6)

    def forward(self, distances: torch.Tensor) -> torch.Tensor:
        return torch.exp(-self.gamma * (distances.unsqueeze(-1) - self.centers) ** 2)


class GeometricAttention(nn.Module):
    def __init__(self, dimension: int, heads: int, edge_dimension: int, dropout: float) -> None:
        super().__init__()
        self.heads, self.head_dimension = heads, dimension // heads
        self.query = nn.Linear(dimension, dimension, bias=False)
        self.key = nn.Linear(dimension, dimension, bias=False)
        self.value = nn.Linear(dimension, dimension, bias=False)
        self.edge_bias = nn.Sequential(
            nn.Linear(edge_dimension, dimension), nn.SiLU(), nn.Linear(dimension, heads),
        )
        self.output = nn.Linear(dimension, dimension)
        self.dropout = nn.Dropout(dropout)

    def forward(
        self, query_nodes: torch.Tensor, context_nodes: torch.Tensor,
        edge_features: torch.Tensor, query_valid: torch.Tensor, context_valid: torch.Tensor,
    ) -> torch.Tensor:
        batch, query_count, dimension = query_nodes.shape
        context_count = context_nodes.shape[1]
        q = self.query(query_nodes).view(batch, query_count, self.heads, self.head_dimension).transpose(1, 2)
        k = self.key(context_nodes).view(batch, context_count, self.heads, self.head_dimension).transpose(1, 2)
        v = self.value(context_nodes).view(batch, context_count, self.heads, self.head_dimension).transpose(1, 2)
        scores = torch.matmul(q, k.transpose(-1, -2)) / math.sqrt(self.head_dimension)
        scores = scores + self.edge_bias(edge_features).permute(0, 3, 1, 2)
        scores = scores.masked_fill(~context_valid[:, None, None, :], -1e4)
        weights = self.dropout(torch.softmax(scores, dim=-1))
        result = torch.matmul(weights, v).transpose(1, 2).reshape(batch, query_count, dimension)
        return self.output(result) * query_valid.unsqueeze(-1).to(result.dtype)


class GraphAttentionBlock(nn.Module):
    def __init__(self, dimension: int, heads: int, edge_dimension: int, multiplier: int, dropout: float) -> None:
        super().__init__()
        self.normalization1 = nn.LayerNorm(dimension)
        self.attention = GeometricAttention(dimension, heads, edge_dimension, dropout)
        self.normalization2 = nn.LayerNorm(dimension)
        self.feedforward = nn.Sequential(
            nn.Linear(dimension, dimension * multiplier), nn.GELU(), nn.Dropout(dropout),
            nn.Linear(dimension * multiplier, dimension), nn.Dropout(dropout),
        )

    def forward(self, nodes: torch.Tensor, edge_features: torch.Tensor, valid: torch.Tensor) -> torch.Tensor:
        normalized = self.normalization1(nodes)
        nodes = nodes + self.attention(normalized, normalized, edge_features, valid, valid)
        nodes = nodes + self.feedforward(self.normalization2(nodes))
        return nodes * valid.unsqueeze(-1).to(nodes.dtype)


class CrossAttentionBlock(nn.Module):
    def __init__(self, dimension: int, heads: int, edge_dimension: int, multiplier: int, dropout: float) -> None:
        super().__init__()
        self.query_normalization = nn.LayerNorm(dimension)
        self.context_normalization = nn.LayerNorm(dimension)
        self.attention = GeometricAttention(dimension, heads, edge_dimension, dropout)
        self.output_normalization = nn.LayerNorm(dimension)
        self.feedforward = nn.Sequential(
            nn.Linear(dimension, dimension * multiplier), nn.GELU(), nn.Dropout(dropout),
            nn.Linear(dimension * multiplier, dimension), nn.Dropout(dropout),
        )

    def forward(
        self, binder: torch.Tensor, target: torch.Tensor, edge_features: torch.Tensor,
        binder_valid: torch.Tensor, target_valid: torch.Tensor,
    ) -> torch.Tensor:
        binder = binder + self.attention(
            self.query_normalization(binder), self.context_normalization(target),
            edge_features, binder_valid, target_valid,
        )
        binder = binder + self.feedforward(self.output_normalization(binder))
        return binder * binder_valid.unsqueeze(-1).to(binder.dtype)


class GeometryAwarePolicyValueNetwork(nn.Module):
    """Hybrid graph/Transformer model; coordinates enter only through invariant edge geometry."""

    architecture = "geometry-aware-two-stream-graph-transformer-v1"

    def __init__(self, config: GeometryPolicyValueConfig | None = None) -> None:
        super().__init__()
        self.config = config or GeometryPolicyValueConfig()
        cfg, dimension = self.config, self.config.model_dimension
        self.binder_projection = nn.Linear(50, dimension)
        # Absolute target direction xyz is excluded from node projection and used as an invariant edge cosine.
        self.target_projection = nn.Linear(30, dimension)
        self.rbf = RadialBasis(cfg.radial_basis_count, cfg.maximum_distance)
        self.binder_blocks = nn.ModuleList(GraphAttentionBlock(
            dimension, cfg.attention_heads, cfg.radial_basis_count + 2,
            cfg.feedforward_multiplier, cfg.dropout,
        ) for _ in range(cfg.layer_count))
        self.target_blocks = nn.ModuleList(GraphAttentionBlock(
            dimension, cfg.attention_heads, cfg.radial_basis_count,
            cfg.feedforward_multiplier, cfg.dropout,
        ) for _ in range(cfg.layer_count))
        self.cross_blocks = nn.ModuleList(CrossAttentionBlock(
            dimension, cfg.attention_heads, cfg.radial_basis_count + 2,
            cfg.feedforward_multiplier, cfg.dropout,
        ) for _ in range(cfg.layer_count))
        self.policy_delta = nn.Sequential(nn.LayerNorm(dimension), nn.Linear(dimension, 20))
        self.value_head = nn.Sequential(
            nn.Linear(dimension * 2 + 6, dimension), nn.GELU(),
            nn.Linear(dimension, dimension // 2), nn.GELU(), nn.Linear(dimension // 2, 1),
        )

    @staticmethod
    def _masked_mean(nodes: torch.Tensor, valid: torch.Tensor) -> torch.Tensor:
        weights = valid.unsqueeze(-1).to(nodes.dtype)
        return (nodes * weights).sum(dim=1) / weights.sum(dim=1).clamp_min(1.0)

    def _geometry(self, batch: PolicyValueBatch):
        binder_distance = torch.cdist(batch.binder_coordinates, batch.binder_coordinates)
        target_distance = torch.cdist(batch.target_anchor_coordinates, batch.target_anchor_coordinates)
        cross_vector = batch.binder_coordinates[:, :, None, :] - batch.target_anchor_coordinates[:, None, :, :]
        cross_distance = torch.linalg.vector_norm(cross_vector, dim=-1)
        unit_cross = cross_vector / cross_distance.unsqueeze(-1).clamp_min(1e-6)
        direction = batch.target_anchor_features[..., 26:29]
        unit_direction = F.normalize(direction, dim=-1, eps=1e-6)
        direction_cosine = (unit_cross * unit_direction[:, None, :, :]).sum(dim=-1, keepdim=True)
        has_direction = batch.target_anchor_features[..., 29:30][:, None, :, :].expand(
            -1, batch.binder_features.shape[1], -1, -1,
        )
        direction_cosine = direction_cosine * has_direction
        length = batch.binder_features.shape[1]
        index = torch.arange(length, device=binder_distance.device, dtype=binder_distance.dtype)
        separation = (index[:, None] - index[None, :]).abs()
        sequence_edges = torch.stack((
            torch.exp(-separation / 4.0), (separation == 1).to(separation.dtype),
        ), dim=-1).unsqueeze(0).expand(batch.batch_size, -1, -1, -1)
        binder_edges = torch.cat((self.rbf(binder_distance), sequence_edges), dim=-1)
        target_edges = self.rbf(target_distance)
        cross_edges = torch.cat((self.rbf(cross_distance), direction_cosine, has_direction), dim=-1)
        return binder_edges, target_edges, cross_edges

    def forward(self, batch: PolicyValueBatch) -> dict[str, torch.Tensor]:
        if batch.binder_features.shape[-1] != 50 or batch.target_anchor_features.shape[-1] != 33:
            raise ValueError("policy-value batch feature dimensions differ from Stage 9N")
        if not batch.state_action_mask.flatten(1).any(dim=1).all():
            raise ValueError("every policy sample must contain at least one legal state action")
        invariant_target = torch.cat((
            batch.target_anchor_features[..., :26], batch.target_anchor_features[..., 29:],
        ), dim=-1)
        binder = self.binder_projection(batch.binder_features)
        target = self.target_projection(invariant_target)
        binder_edges, target_edges, cross_edges = self._geometry(batch)
        for binder_block, target_block, cross_block in zip(
            self.binder_blocks, self.target_blocks, self.cross_blocks, strict=True,
        ):
            binder = binder_block(binder, binder_edges, batch.binder_valid_mask)
            target = target_block(target, target_edges, batch.target_anchor_valid_mask)
            binder = cross_block(
                binder, target, cross_edges,
                batch.binder_valid_mask, batch.target_anchor_valid_mask,
            )
        opportunity_prior = torch.log(
            batch.interaction_opportunity.clamp_min(0.0) + self.config.opportunity_prior_floor,
        )
        policy_logits = opportunity_prior + self.policy_delta(binder)
        policy_logits = policy_logits.masked_fill(~batch.state_action_mask, -1e9)
        flat_probability = torch.softmax(policy_logits.flatten(1), dim=-1)
        flat_probability = flat_probability * batch.state_action_mask.flatten(1).to(flat_probability.dtype)
        flat_probability = flat_probability / flat_probability.sum(dim=-1, keepdim=True).clamp_min(1e-12)
        policy_probability = flat_probability.view_as(policy_logits)
        # Raw rotation/translation are intentionally excluded; four invariant pose scalars are retained.
        global_features = torch.cat((batch.pose_features[..., 12:16], batch.state_features), dim=-1)
        value = torch.tanh(self.value_head(torch.cat((
            self._masked_mean(binder, batch.binder_valid_mask),
            self._masked_mean(target, batch.target_anchor_valid_mask), global_features,
        ), dim=-1))).squeeze(-1)
        return {
            "policy_logits": policy_logits,
            "policy_probability": policy_probability,
            "value": value,
        }
PY

    cat >"$payload/scripts/diagnostics/smoke_geometry_policy_value_network.py" <<'PY'
#!/usr/bin/env python3
"""Run an untrained real-data forward/invariance smoke; never emit RL experience."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from dataclasses import replace
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.geometry_policy_value import (
    GeometryAwarePolicyValueNetwork, GeometryPolicyValueConfig,
)
from foldbindrl.model.policy_value_batch import (
    collate_policy_value_inputs, load_real_policy_value_samples,
)
from foldbindrl.model.policy_value_input import PolicyValueInputError


def _state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, value in sorted(model.state_dict().items()):
        array = value.detach().cpu().contiguous().numpy()
        digest.update(name.encode())
        digest.update(str(array.dtype).encode())
        digest.update(str(tuple(array.shape)).encode())
        digest.update(array.tobytes())
    return digest.hexdigest()


def _write(project_root: Path, document: dict) -> tuple[str, Path, bool]:
    payload = canonical(document)
    artifact_sha256 = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "policy_value_forward_smokes"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{artifact_sha256}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PolicyValueInputError("content-addressed forward-smoke collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return artifact_sha256, output, sha256_file(output) == artifact_sha256


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--input-manifest", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=32)
    parser.add_argument("--device", choices=("auto", "cpu", "cuda"), default="auto")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        manifest_path, input_manifest = load_content_addressed(
            args.input_manifest, "policy-value-input-manifest-v1",
        )
        if input_manifest.get("source_context_artifact_sha256") != args.context_artifact.stem \
                or input_manifest.get("source_seed_root_artifact_sha256") != args.seed_root_artifact.stem \
                or input_manifest.get("source_interaction_field_artifact_sha256") != args.field_artifact.stem:
            raise PolicyValueInputError("Stage 9N input manifest provenance differs from supplied artifacts")
        samples = load_real_policy_value_samples(
            context_artifact=args.context_artifact, seed_root_artifact=args.seed_root_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            sample_limit=args.sample_limit,
        )
        expected = [
            (str(item["root_id"]), str(item["context_id"]), str(item["input_fingerprint"]))
            for item in input_manifest["samples"][:len(samples)]
        ]
        observed = [(item.root_id, item.context_id, item.encoded.input_fingerprint) for item in samples]
        if observed != expected:
            raise PolicyValueInputError("reconstructed real samples differ from Stage 9N manifest")
        device_name = "cuda" if args.device == "auto" and torch.cuda.is_available() else args.device
        if device_name == "auto":
            device_name = "cpu"
        if device_name == "cuda" and not torch.cuda.is_available():
            raise PolicyValueInputError("CUDA was requested but is unavailable")
        device = torch.device(device_name)
        torch.manual_seed(20260810)
        if torch.cuda.is_available():
            torch.cuda.manual_seed_all(20260810)
        batch = collate_policy_value_inputs(samples).to(device)
        config = GeometryPolicyValueConfig()
        model = GeometryAwarePolicyValueNetwork(config).to(device).eval()
        with torch.no_grad():
            output = model(batch)
            rotation = torch.tensor(
                [[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
                dtype=batch.binder_coordinates.dtype, device=device,
            )
            translation = torch.tensor([17.0, -11.0, 5.0], dtype=batch.binder_coordinates.dtype, device=device)
            target_features = batch.target_anchor_features.clone()
            target_features[..., 26:29] = target_features[..., 26:29] @ rotation.T
            transformed_batch = replace(
                batch,
                binder_coordinates=batch.binder_coordinates @ rotation.T + translation,
                target_anchor_coordinates=batch.target_anchor_coordinates @ rotation.T + translation,
                target_anchor_features=target_features,
            )
            transformed_output = model(transformed_batch)
        policy_sum = output["policy_probability"].flatten(1).sum(dim=-1)
        if not torch.isfinite(output["policy_logits"]).all() or not torch.isfinite(output["value"]).all():
            raise PolicyValueInputError("policy-value forward produced non-finite output")
        if not torch.allclose(policy_sum, torch.ones_like(policy_sum), atol=1e-6, rtol=1e-6):
            raise PolicyValueInputError("global Lx20 policy does not normalize to one")
        if torch.count_nonzero(output["policy_probability"].masked_select(~batch.state_action_mask)):
            raise PolicyValueInputError("masked policy actions received nonzero probability")
        policy_invariance_error = float((
            output["policy_probability"] - transformed_output["policy_probability"]
        ).abs().max().item())
        value_invariance_error = float((output["value"] - transformed_output["value"]).abs().max().item())
        if policy_invariance_error > 1e-4 or value_invariance_error > 1e-4:
            raise PolicyValueInputError("shared rigid-frame invariance check failed")
        document = {
            "contract": "geometry-aware-policy-value-forward-smoke-v1",
            "target_id": input_manifest["target_id"],
            "architecture": model.architecture,
            "source_input_manifest_sha256": manifest_path.stem,
            "sample_count": len(samples),
            "model_config": {
                "model_dimension": config.model_dimension,
                "attention_heads": config.attention_heads,
                "layer_count": config.layer_count,
                "radial_basis_count": config.radial_basis_count,
                "maximum_distance": config.maximum_distance,
            },
            "parameter_count": sum(value.numel() for value in model.parameters()),
            "untrained_weight_fingerprint": _state_fingerprint(model),
            "device": str(device), "torch_version": torch.__version__,
            "cuda_available": torch.cuda.is_available(),
            "binder_shape": list(batch.binder_features.shape),
            "target_anchor_shape": list(batch.target_anchor_features.shape),
            "policy_shape": list(output["policy_probability"].shape),
            "value_shape": list(output["value"].shape),
            "policy_probability_sum_minimum": float(policy_sum.min().item()),
            "policy_probability_sum_maximum": float(policy_sum.max().item()),
            "value_minimum": float(output["value"].min().item()),
            "value_maximum": float(output["value"].max().item()),
            "rigid_frame_policy_maximum_absolute_error": policy_invariance_error,
            "rigid_frame_value_maximum_absolute_error": value_invariance_error,
            "policy_semantics": "GLOBAL_MASKED_DISTRIBUTION_OVER_Lx20_ACTIONS",
            "value_semantics": "UNTRAINED_SCALAR_FORWARD_ONLY",
            "weights_trained": False, "training_labels_present": False,
            "terminal_evaluator_called": False, "rl_experience_eligible": False,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **document,
            "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/model/test_geometry_policy_value.py" <<'PY'
import numpy as np
import torch

from foldbindrl.model.geometry_policy_value import GeometryAwarePolicyValueNetwork, GeometryPolicyValueConfig
from foldbindrl.model.policy_value_batch import PolicyValueSample, collate_policy_value_inputs
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder


def _sample(length: int, root_id: str):
    sequence = "A" * length
    anchors = [{
        "interaction_kind": "HYDROPHOBIC", "partner_amino_acids": ["A", "V"],
        "position": [4.0, 2.0, 1.0], "direction": [1.0, 0.0, 0.0],
        "weight": 1.0, "distance_tolerance": 2.0, "angular_tolerance_degrees": 30.0,
    }, {
        "interaction_kind": "HYDROGEN_BOND_ACCEPTOR", "partner_amino_acids": ["K"],
        "position": [7.0, -1.0, 2.0], "direction": None,
        "weight": 0.8, "distance_tolerance": 1.5, "angular_tolerance_degrees": None,
    }]
    encoded = PolicyValueInputEncoder().encode(
        sequence=sequence, parent_sequence=sequence, residue_roles=["SURFACE"] * length,
        legal_action_mask=[[True] * 20 for _ in range(length)],
        interaction_opportunity=[[0.1 + column / 100.0 for column in range(20)] for _ in range(length)],
        binder_coordinates=[[float(index), 0.0, 0.0] for index in range(length)],
        target_anchors=anchors, rotation=np.eye(3).tolist(), translation=[0.0, 0.0, 0.0],
        interface_separation=14.0, minimum_distance=3.0,
        contacting_scaffold_atom_count=8, normalized_coarse_score=0.8,
        remaining_budget=12, initial_budget=12, mutation_history=[],
    )
    return PolicyValueSample(root_id, f"context-{root_id}", "scaffold", "pose", encoded)


def test_variable_length_collation_and_masked_global_policy():
    batch = collate_policy_value_inputs([_sample(5, "a"), _sample(7, "b")])
    assert batch.binder_features.shape == (2, 7, 50)
    assert batch.target_anchor_features.shape == (2, 2, 33)
    assert not batch.binder_valid_mask[0, 5:].any()
    torch.manual_seed(7)
    model = GeometryAwarePolicyValueNetwork(GeometryPolicyValueConfig(
        model_dimension=32, attention_heads=4, layer_count=2, radial_basis_count=8,
    )).eval()
    with torch.no_grad():
        output = model(batch)
    assert output["policy_probability"].shape == (2, 7, 20)
    assert output["value"].shape == (2,)
    torch.testing.assert_close(
        output["policy_probability"].flatten(1).sum(-1), torch.ones(2), atol=1e-6, rtol=1e-6,
    )
    assert not output["policy_probability"].masked_select(~batch.state_action_mask).any()


def test_shared_rigid_transform_invariance():
    batch = collate_policy_value_inputs([_sample(6, "a")])
    torch.manual_seed(11)
    model = GeometryAwarePolicyValueNetwork(GeometryPolicyValueConfig(
        model_dimension=32, attention_heads=4, layer_count=1, radial_basis_count=8,
    )).eval()
    rotation = torch.tensor([[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]])
    target_features = batch.target_anchor_features.clone()
    target_features[..., 26:29] = target_features[..., 26:29] @ rotation.T
    transformed = type(batch)(
        batch.binder_features, batch.binder_coordinates @ rotation.T + 3.0,
        target_features, batch.target_anchor_coordinates @ rotation.T + 3.0,
        batch.interaction_opportunity, batch.legal_action_mask, batch.state_action_mask,
        batch.pose_features, batch.state_features, batch.binder_valid_mask, batch.target_anchor_valid_mask,
    )
    with torch.no_grad():
        first, second = model(batch), model(transformed)
    torch.testing.assert_close(first["policy_probability"], second["policy_probability"], atol=1e-4, rtol=1e-4)
    torch.testing.assert_close(first["value"], second["value"], atol=1e-4, rtol=1e-4)
PY

    cat >"$payload/docs/architecture/geometry_aware_policy_value_network.md" <<'MD'
# Geometry-aware Two-stream Graph Transformer

Stage 9O does not choose between a sequence Transformer and a graph neural network. It combines them:

- binder residues are graph nodes with Lx50 Stage 9N features and posed CA coordinates;
- target interaction anchors are graph nodes with Kx33 chemistry/direction features and coordinates;
- binder self-attention uses radial distance and sequence-adjacency edge biases;
- target self-attention uses radial distance edge biases;
- binder-to-target cross-attention uses distance RBF and anchor-direction cosine edge biases;
- only rigid-frame-invariant geometry enters the network; raw rotation/translation are excluded from the value head;
- policy logits are `log(opportunity + floor) + learned_delta`, followed by one global masked softmax over Lx20;
- the value head returns one bounded scalar per state.

The implementation uses native PyTorch rather than PyTorch Geometric or e3nn so the architectural contract is testable
without adding an unreviewed binary dependency. This is an untrained forward path: it creates no labels, replay records,
checkpoints, production MCTS eligibility, or scientific affinity claim.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=364\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 364
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=365\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 365
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_geometry_policy_value_network.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9O_STATUS=FAIL\nRC=366\nTEST_RC=%s\nREASON=GEOMETRY_POLICY_VALUE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 366
    fi
    printf 'STAGE_9O_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPYTORCH_VARIABLE_LENGTH_COLLATOR_READY=true\nGEOMETRY_AWARE_GRAPH_TRANSFORMER_READY=true\nBINDER_TARGET_TWO_STREAM_READY=true\nRIGID_FRAME_INVARIANT_EDGE_GEOMETRY_READY=true\nGLOBAL_MASKED_L20_POLICY_HEAD_READY=true\nSCALAR_VALUE_HEAD_READY=true\nRESIDUAL_OPPORTUNITY_PRIOR_READY=true\nREAL_FORWARD_SMOKE_READY=true\nWEIGHTS_TRAINED=false\nTRAINING_LABELS_PRESENT=false\nRL_EXPERIENCE_ELIGIBLE=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
