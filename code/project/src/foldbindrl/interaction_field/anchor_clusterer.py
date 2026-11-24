"""Order-independent deterministic clustering of redundant anchor candidates."""

from __future__ import annotations

from dataclasses import dataclass

from .candidates import AnchorCandidate
from .geometry import GeometryError, Vector3


@dataclass(frozen=True, slots=True)
class AnchorClusterConfig:
    spatial_radius: float = 1.0
    maximum_direction_angle_degrees: float = 30.0

    def __post_init__(self) -> None:
        if self.spatial_radius <= 0.0:
            raise ValueError("spatial_radius must be positive")
        if not 0.0 < self.maximum_direction_angle_degrees <= 180.0:
            raise ValueError("maximum direction angle must be in (0, 180]")


def _compatible(left: AnchorCandidate, right: AnchorCandidate, config: AnchorClusterConfig) -> bool:
    if left.interaction_kind is not right.interaction_kind:
        return False
    if left.partner_amino_acids != right.partner_amino_acids:
        return False
    if left.position.distance_to(right.position) > config.spatial_radius:
        return False
    if (left.direction is None) != (right.direction is None):
        return False
    if left.direction is not None and right.direction is not None:
        return left.direction.angle_degrees(right.direction) <= config.maximum_direction_angle_degrees
    return True


def _merge(component: tuple[AnchorCandidate, ...]) -> AnchorCandidate:
    total_weight = sum(candidate.weight for candidate in component)
    position = Vector3(0.0, 0.0, 0.0)
    for candidate in component:
        position = position + candidate.position.scale(candidate.weight)
    position = position.scale(1.0 / total_weight)
    direction = None
    if component[0].direction is not None:
        vector = Vector3(0.0, 0.0, 0.0)
        for candidate in component:
            if candidate.direction is None:
                raise ValueError("cluster contains inconsistent directional candidates")
            vector = vector + candidate.direction.scale(candidate.weight)
        try:
            direction = vector.normalized()
        except GeometryError:
            direction = component[0].direction
    receptor_ids = "+".join(sorted({candidate.receptor_residue_id for candidate in component}))
    sources = "+".join(sorted({candidate.source for candidate in component}))
    angular_values = [
        candidate.angular_tolerance_degrees
        for candidate in component
        if candidate.angular_tolerance_degrees is not None
    ]
    return AnchorCandidate(
        interaction_kind=component[0].interaction_kind,
        receptor_residue_id=receptor_ids,
        partner_amino_acids=component[0].partner_amino_acids,
        position=position,
        direction=direction,
        weight=total_weight,
        distance_tolerance=max(candidate.distance_tolerance for candidate in component),
        angular_tolerance_degrees=max(angular_values) if angular_values else None,
        source=f"cluster[{sources}]",
    )


def cluster_anchor_candidates(
    candidates: tuple[AnchorCandidate, ...] | list[AnchorCandidate],
    config: AnchorClusterConfig | None = None,
) -> tuple[AnchorCandidate, ...]:
    """Use connected components so input ordering cannot change cluster membership."""
    settings = config or AnchorClusterConfig()
    ordered = tuple(sorted(candidates, key=lambda candidate: candidate.candidate_id))
    parents = list(range(len(ordered)))

    def find(index: int) -> int:
        while parents[index] != index:
            parents[index] = parents[parents[index]]
            index = parents[index]
        return index

    def union(left: int, right: int) -> None:
        root_left, root_right = find(left), find(right)
        if root_left != root_right:
            parents[max(root_left, root_right)] = min(root_left, root_right)

    for left in range(len(ordered)):
        for right in range(left + 1, len(ordered)):
            if _compatible(ordered[left], ordered[right], settings):
                union(left, right)
    components: dict[int, list[AnchorCandidate]] = {}
    for index, candidate in enumerate(ordered):
        components.setdefault(find(index), []).append(candidate)
    merged = tuple(_merge(tuple(component)) for _, component in sorted(components.items()))
    return tuple(sorted(merged, key=lambda candidate: candidate.candidate_id))
