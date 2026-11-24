"""Topology-agnostic contracts（拓扑无关契约）。"""

from __future__ import annotations

from dataclasses import dataclass
from typing import Protocol, runtime_checkable


class TopologyParseError(ValueError):
    """Secondary structure cannot satisfy a topology adapter's frozen rules."""


@dataclass(frozen=True, order=True, slots=True)
class SecondaryStructureSegment:
    """A zero-based, half-open secondary-structure interval: [start, end)."""

    kind: str
    start: int
    end: int

    def __post_init__(self) -> None:
        if self.start < 0 or self.end <= self.start:
            raise ValueError(f"invalid segment interval: [{self.start}, {self.end})")
        if not self.kind:
            raise ValueError("segment kind must not be empty")

    @property
    def length(self) -> int:
        return self.end - self.start


@dataclass(frozen=True, slots=True)
class TopologyParseResult:
    """Normalized topology interpretation consumed by downstream context builders."""

    topology_class: str
    sequence_length: int
    helix_segments: tuple[SecondaryStructureSegment, ...]
    linker_segments: tuple[SecondaryStructureSegment, ...]
    terminal_segments: tuple[SecondaryStructureSegment, ...]
    residue_regions: tuple[str, ...]
    fingerprint: str


@dataclass(frozen=True, slots=True)
class TopologyRetention:
    """Reference-vs-candidate topology preservation metrics for monomer evaluation."""

    topology_class: str
    length_preserved: bool
    helix_count_preserved: bool
    mean_helix_iou: float
    max_boundary_shift: int | None
    retained: bool
    failure_reason: str | None = None


@runtime_checkable
class TopologyAdapter(Protocol):
    """Interface implemented independently by HHH and future topology adapters."""

    @property
    def topology_class(self) -> str: ...

    def parse(self, sequence: str, secondary_structure: str) -> TopologyParseResult: ...

    def evaluate_retention(
        self,
        reference: TopologyParseResult,
        candidate_sequence: str,
        candidate_secondary_structure: str,
    ) -> TopologyRetention: ...
