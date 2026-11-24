"""Topology-agnostic interfaces and topology-specific adapters."""

from .base import (
    SecondaryStructureSegment,
    TopologyAdapter,
    TopologyParseError,
    TopologyParseResult,
    TopologyRetention,
)
from .hhh import HHHAdapter, HHHAdapterConfig

__all__ = [
    "HHHAdapter",
    "HHHAdapterConfig",
    "SecondaryStructureSegment",
    "TopologyAdapter",
    "TopologyParseError",
    "TopologyParseResult",
    "TopologyRetention",
]
