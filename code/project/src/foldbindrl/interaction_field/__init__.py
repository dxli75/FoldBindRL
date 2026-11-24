"""Target interaction field candidates, geometry scoring, and deterministic clustering."""

from .anchor_clusterer import AnchorClusterConfig, cluster_anchor_candidates
from .candidates import AnchorCandidate, InteractionKind
from .geometry import Vector3
from .interaction_scorer import InteractionGeometryScore, InteractionScorer

__all__ = [
    "AnchorCandidate",
    "AnchorClusterConfig",
    "InteractionGeometryScore",
    "InteractionKind",
    "InteractionScorer",
    "Vector3",
    "cluster_anchor_candidates",
]
