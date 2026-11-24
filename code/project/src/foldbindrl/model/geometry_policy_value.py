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

    @staticmethod
    def _masked_max(nodes: torch.Tensor, valid: torch.Tensor) -> torch.Tensor:
        value = nodes.masked_fill(~valid.unsqueeze(-1), -torch.inf).amax(dim=1)
        return torch.where(torch.isfinite(value), value, torch.zeros_like(value))

    @classmethod
    def _mutation_aware_binder_summary(
        cls, binder: torch.Tensor, batch: PolicyValueBatch,
    ) -> torch.Tensor:
        # binder feature layout v1: [current_aa:20, parent_aa:20,
        # residue_role:5, normalized_position, mutated_from_parent,
        # legal_action_fraction, log1p_opportunity_total, opportunity_maximum].
        valid = batch.binder_valid_mask.bool()
        mutated = (batch.binder_features[..., 46] > 0.5) & valid
        active = batch.state_action_mask.bool().any(dim=-1) & valid
        opportunity = batch.interaction_opportunity.clamp_min(0.0).sum(dim=-1)
        opportunity = opportunity * valid.to(opportunity.dtype)
        opportunity_mean = (
            binder * opportunity.unsqueeze(-1)
        ).sum(dim=1) / opportunity.sum(dim=1, keepdim=True).clamp_min(1.0)
        components = torch.stack((
            cls._masked_mean(binder, valid),
            cls._masked_mean(binder, mutated),
            cls._masked_max(binder, mutated),
            cls._masked_mean(binder, active),
            cls._masked_max(binder, valid),
            opportunity_mean,
        ), dim=1)
        # Parameter-free aggregation preserves the original value-head input
        # dimension and therefore strict compatibility with existing checkpoints.
        present = torch.stack((
            valid.any(dim=1), mutated.any(dim=1), mutated.any(dim=1),
            active.any(dim=1), valid.any(dim=1), opportunity.sum(dim=1) > 0,
        ), dim=1).to(components.dtype)
        return (components * present.unsqueeze(-1)).sum(dim=1) / present.sum(
            dim=1, keepdim=True,
        ).clamp_min(1.0)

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
            self._mutation_aware_binder_summary(binder, batch),
            self._masked_mean(target, batch.target_anchor_valid_mask), global_features,
        ), dim=-1))).squeeze(-1)
        return {
            "policy_logits": policy_logits,
            "policy_probability": policy_probability,
            "value": value,
        }
