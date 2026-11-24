"""Variable-length HHH（三螺旋束）secondary-structure adapter."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from .base import (
    SecondaryStructureSegment,
    TopologyParseError,
    TopologyParseResult,
    TopologyRetention,
)


_CANONICAL_AA = frozenset("ACDEFGHIKLMNPQRSTVWY")
_DSSP_CODES = frozenset("HBEGITS- ")


@dataclass(frozen=True, slots=True)
class HHHAdapterConfig:
    """Frozen HHH parsing and retention thresholds; values belong in run manifests."""

    min_helix_length: int = 5
    min_linker_length: int = 1
    max_linker_length: int | None = None
    max_terminal_flank: int | None = None
    helix_codes: frozenset[str] = frozenset({"H", "G", "I"})
    retention_min_mean_iou: float = 0.60
    retention_max_boundary_shift: int = 3

    def __post_init__(self) -> None:
        if self.min_helix_length < 1 or self.min_linker_length < 0:
            raise ValueError("minimum segment lengths must be non-negative and helix >= 1")
        if self.max_linker_length is not None and self.max_linker_length < self.min_linker_length:
            raise ValueError("max_linker_length must be >= min_linker_length")
        if self.max_terminal_flank is not None and self.max_terminal_flank < 0:
            raise ValueError("max_terminal_flank must be non-negative")
        if not self.helix_codes or not self.helix_codes.issubset(_DSSP_CODES):
            raise ValueError("helix_codes must be supported DSSP codes")
        if not 0.0 <= self.retention_min_mean_iou <= 1.0:
            raise ValueError("retention_min_mean_iou must be in [0, 1]")
        if self.retention_max_boundary_shift < 0:
            raise ValueError("retention_max_boundary_shift must be non-negative")


def _runs(secondary_structure: str, helix_codes: frozenset[str]) -> list[tuple[bool, int, int]]:
    if not secondary_structure:
        return []
    result: list[tuple[bool, int, int]] = []
    start = 0
    current = secondary_structure[0] in helix_codes
    for index, code in enumerate(secondary_structure[1:], start=1):
        state = code in helix_codes
        if state != current:
            result.append((current, start, index))
            start, current = index, state
    result.append((current, start, len(secondary_structure)))
    return result


def _fingerprint(
    sequence_length: int,
    helices: tuple[SecondaryStructureSegment, ...],
    linkers: tuple[SecondaryStructureSegment, ...],
    terminals: tuple[SecondaryStructureSegment, ...],
) -> str:
    document = {
        "contract": "hhh-topology-v1",
        "sequence_length": sequence_length,
        "helices": [(segment.start, segment.end) for segment in helices],
        "linkers": [(segment.start, segment.end) for segment in linkers],
        "terminals": [(segment.kind, segment.start, segment.end) for segment in terminals],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def _iou(left: SecondaryStructureSegment, right: SecondaryStructureSegment) -> float:
    intersection = max(0, min(left.end, right.end) - max(left.start, right.start))
    union = max(left.end, right.end) - min(left.start, right.start)
    return intersection / union if union else 0.0


class HHHAdapter:
    """Parse exactly three eligible helical runs without assuming a fixed binder length."""

    def __init__(self, config: HHHAdapterConfig | None = None) -> None:
        self.config = config or HHHAdapterConfig()

    @property
    def topology_class(self) -> str:
        return "HHH"

    def parse(self, sequence: str, secondary_structure: str) -> TopologyParseResult:
        normalized_sequence = sequence.strip().upper()
        dssp = secondary_structure.rstrip("\r\n").upper()
        if not normalized_sequence:
            raise TopologyParseError("sequence must not be empty")
        illegal_amino_acids = sorted(set(normalized_sequence) - _CANONICAL_AA)
        if illegal_amino_acids:
            raise TopologyParseError(f"non-canonical amino acids: {illegal_amino_acids}")
        if len(normalized_sequence) != len(dssp):
            raise TopologyParseError(
                f"sequence/DSSP length mismatch: {len(normalized_sequence)} != {len(dssp)}"
            )
        illegal_codes = sorted(set(dssp) - _DSSP_CODES)
        if illegal_codes:
            raise TopologyParseError(f"unsupported DSSP codes: {illegal_codes}")

        helices = tuple(
            SecondaryStructureSegment("HELIX", start, end)
            for is_helix, start, end in _runs(dssp, self.config.helix_codes)
            if is_helix and end - start >= self.config.min_helix_length
        )
        if len(helices) != 3:
            raise TopologyParseError(f"HHH requires exactly 3 eligible helices; observed {len(helices)}")

        linkers = tuple(
            SecondaryStructureSegment(f"LINKER_{index}", helices[index - 1].end, helices[index].start)
            for index in (1, 2)
        )
        for linker in linkers:
            if linker.length < self.config.min_linker_length:
                raise TopologyParseError(
                    f"{linker.kind} length {linker.length} < {self.config.min_linker_length}"
                )
            if self.config.max_linker_length is not None and linker.length > self.config.max_linker_length:
                raise TopologyParseError(
                    f"{linker.kind} length {linker.length} > {self.config.max_linker_length}"
                )

        terminals_list: list[SecondaryStructureSegment] = []
        if helices[0].start:
            terminals_list.append(SecondaryStructureSegment("N_TERMINAL", 0, helices[0].start))
        if helices[-1].end < len(normalized_sequence):
            terminals_list.append(
                SecondaryStructureSegment("C_TERMINAL", helices[-1].end, len(normalized_sequence))
            )
        terminals = tuple(terminals_list)
        if self.config.max_terminal_flank is not None:
            oversized = [segment for segment in terminals if segment.length > self.config.max_terminal_flank]
            if oversized:
                raise TopologyParseError(
                    "terminal flank exceeds maximum: "
                    + ", ".join(f"{item.kind}={item.length}" for item in oversized)
                )

        regions = ["UNASSIGNED"] * len(normalized_sequence)
        for index, helix in enumerate(helices, start=1):
            regions[helix.start : helix.end] = [f"HELIX_{index}"] * helix.length
        for linker in linkers:
            regions[linker.start : linker.end] = [linker.kind] * linker.length
        for terminal in terminals:
            regions[terminal.start : terminal.end] = [terminal.kind] * terminal.length
        if "UNASSIGNED" in regions:
            raise TopologyParseError("internal parser error: unassigned residues")

        return TopologyParseResult(
            topology_class=self.topology_class,
            sequence_length=len(normalized_sequence),
            helix_segments=helices,
            linker_segments=linkers,
            terminal_segments=terminals,
            residue_regions=tuple(regions),
            fingerprint=_fingerprint(len(normalized_sequence), helices, linkers, terminals),
        )

    def evaluate_retention(
        self,
        reference: TopologyParseResult,
        candidate_sequence: str,
        candidate_secondary_structure: str,
    ) -> TopologyRetention:
        if reference.topology_class != self.topology_class:
            raise ValueError(f"reference topology must be {self.topology_class}")
        try:
            candidate = self.parse(candidate_sequence, candidate_secondary_structure)
        except TopologyParseError as error:
            return TopologyRetention(
                topology_class=self.topology_class,
                length_preserved=len(candidate_sequence.strip()) == reference.sequence_length,
                helix_count_preserved=False,
                mean_helix_iou=0.0,
                max_boundary_shift=None,
                retained=False,
                failure_reason=str(error),
            )
        length_preserved = candidate.sequence_length == reference.sequence_length
        overlaps = tuple(
            _iou(reference_helix, candidate_helix)
            for reference_helix, candidate_helix in zip(
                reference.helix_segments, candidate.helix_segments, strict=True
            )
        )
        boundary_shifts = tuple(
            shift
            for reference_helix, candidate_helix in zip(
                reference.helix_segments, candidate.helix_segments, strict=True
            )
            for shift in (
                abs(reference_helix.start - candidate_helix.start),
                abs(reference_helix.end - candidate_helix.end),
            )
        )
        mean_iou = sum(overlaps) / len(overlaps)
        max_shift = max(boundary_shifts)
        retained = (
            length_preserved
            and mean_iou >= self.config.retention_min_mean_iou
            and max_shift <= self.config.retention_max_boundary_shift
        )
        reason = None if retained else "HHH retention thresholds not satisfied"
        return TopologyRetention(
            topology_class=self.topology_class,
            length_preserved=length_preserved,
            helix_count_preserved=True,
            mean_helix_iou=mean_iou,
            max_boundary_shift=max_shift,
            retained=retained,
            failure_reason=reason,
        )
