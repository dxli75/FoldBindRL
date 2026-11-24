#!/usr/bin/env bash
# FoldBindRL_next Stage 5A：Target Interaction Field Foundation
#
# 建立 topology-independent target interaction field 基础：
#   - immutable anchor candidate contract；
#   - 3D vector/distance/angle primitives；
#   - bounded geometry scorer；
#   - order-independent deterministic anchor clustering。
#
# 本阶段不读取真实 receptor、不采样 rotamer、不生成 L×20 opportunity map。
# 后续 field builder 会把 target side-chain conformers 转成这里定义的 candidates。

stage_5a_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_5a}"
    local log_file="${log_root}/16_initialize_interaction_field_foundation.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_5A_STATUS=FAIL\nRC=90\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 90
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=91\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 91
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=92\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 92
    fi
    if [ ! -f "$project/src/foldbindrl/schema/interaction_anchor.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/input_validator.py" ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=93\nREASON=SCHEMA_OR_INPUT_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 93
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.schema import InteractionAnchor' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=94\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 94
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/interaction_field" \
        "$payload/tests/unit/interaction_field" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=95
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/interaction_field/__init__.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/interaction_field/geometry.py" <<'PY'
"""Dependency-light immutable 3D geometry primitives for interaction opportunities."""

from __future__ import annotations

import math
from dataclasses import dataclass


class GeometryError(ValueError):
    """A vector is non-finite, zero-length where direction is required, or invalid."""


@dataclass(frozen=True, order=True, slots=True)
class Vector3:
    x: float
    y: float
    z: float

    def __post_init__(self) -> None:
        if not all(math.isfinite(value) for value in (self.x, self.y, self.z)):
            raise GeometryError("Vector3 components must be finite")

    def __add__(self, other: "Vector3") -> "Vector3":
        return Vector3(self.x + other.x, self.y + other.y, self.z + other.z)

    def __sub__(self, other: "Vector3") -> "Vector3":
        return Vector3(self.x - other.x, self.y - other.y, self.z - other.z)

    def scale(self, factor: float) -> "Vector3":
        return Vector3(self.x * factor, self.y * factor, self.z * factor)

    def dot(self, other: "Vector3") -> float:
        return self.x * other.x + self.y * other.y + self.z * other.z

    def norm(self) -> float:
        return math.sqrt(self.dot(self))

    def normalized(self) -> "Vector3":
        length = self.norm()
        if length <= 1e-12:
            raise GeometryError("cannot normalize a zero-length vector")
        return self.scale(1.0 / length)

    def distance_to(self, other: "Vector3") -> float:
        return (self - other).norm()

    def angle_degrees(self, other: "Vector3") -> float:
        left, right = self.normalized(), other.normalized()
        cosine = max(-1.0, min(1.0, left.dot(right)))
        return math.degrees(math.acos(cosine))

    def as_tuple(self) -> tuple[float, float, float]:
        return (self.x, self.y, self.z)
PY

    cat >"$payload/src/foldbindrl/interaction_field/candidates.py" <<'PY'
"""Internal anchor-candidate contract before conversion to the public InteractionAnchor schema."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass
from enum import Enum

from .geometry import Vector3


class InteractionKind(str, Enum):
    """Chemistry of the target site, expressed from the target's perspective."""

    HYDROGEN_BOND_DONOR = "HYDROGEN_BOND_DONOR"
    HYDROGEN_BOND_ACCEPTOR = "HYDROGEN_BOND_ACCEPTOR"
    POSITIVE_CHARGE = "POSITIVE_CHARGE"
    NEGATIVE_CHARGE = "NEGATIVE_CHARGE"
    HYDROPHOBIC = "HYDROPHOBIC"
    AROMATIC = "AROMATIC"


_CANONICAL_AA = frozenset("ACDEFGHIKLMNPQRSTVWY")


@dataclass(frozen=True, slots=True)
class AnchorCandidate:
    """A possible binder-partner location generated from one target conformer or observation."""

    interaction_kind: InteractionKind
    receptor_residue_id: str
    partner_amino_acids: tuple[str, ...]
    position: Vector3
    direction: Vector3 | None
    weight: float
    distance_tolerance: float
    angular_tolerance_degrees: float | None
    source: str
    candidate_id: str = ""

    def __post_init__(self) -> None:
        amino_acids = tuple(sorted(set(value.upper() for value in self.partner_amino_acids)))
        if not amino_acids or not set(amino_acids).issubset(_CANONICAL_AA):
            raise ValueError("partner_amino_acids must be a non-empty canonical-AA subset")
        object.__setattr__(self, "partner_amino_acids", amino_acids)
        if not self.receptor_residue_id or not self.source:
            raise ValueError("receptor_residue_id and source must not be empty")
        if not math.isfinite(self.weight) or self.weight <= 0.0:
            raise ValueError("weight must be finite and positive")
        if not math.isfinite(self.distance_tolerance) or self.distance_tolerance <= 0.0:
            raise ValueError("distance_tolerance must be finite and positive")
        direction = self.direction.normalized() if self.direction is not None else None
        object.__setattr__(self, "direction", direction)
        if direction is None and self.angular_tolerance_degrees is not None:
            raise ValueError("angular tolerance requires a direction")
        if self.angular_tolerance_degrees is not None and not (
            0.0 < self.angular_tolerance_degrees <= 180.0
        ):
            raise ValueError("angular tolerance must be in (0, 180]")
        if not self.candidate_id:
            object.__setattr__(self, "candidate_id", self._stable_id())

    def _stable_id(self) -> str:
        document = {
            "contract": "interaction-anchor-candidate-v1",
            "interaction_kind": self.interaction_kind.value,
            "receptor_residue_id": self.receptor_residue_id,
            "partner_amino_acids": self.partner_amino_acids,
            "position": self.position.as_tuple(),
            "direction": self.direction.as_tuple() if self.direction else None,
            "weight": self.weight,
            "distance_tolerance": self.distance_tolerance,
            "angular_tolerance_degrees": self.angular_tolerance_degrees,
            "source": self.source,
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        return hashlib.sha256(payload).hexdigest()
PY

    cat >"$payload/src/foldbindrl/interaction_field/interaction_scorer.py" <<'PY'
"""Bounded geometry score for matching a proposed binder partner to an anchor candidate."""

from __future__ import annotations

import math
from dataclasses import dataclass

from .candidates import AnchorCandidate
from .geometry import Vector3


@dataclass(frozen=True, slots=True)
class InteractionGeometryScore:
    distance: float
    angular_error_degrees: float | None
    distance_score: float
    angular_score: float
    weighted_score: float
    within_tolerance: bool

    def __post_init__(self) -> None:
        if not 0.0 <= self.distance_score <= 1.0:
            raise ValueError("distance_score must be in [0, 1]")
        if not 0.0 <= self.angular_score <= 1.0:
            raise ValueError("angular_score must be in [0, 1]")
        if self.weighted_score < 0.0:
            raise ValueError("weighted_score must be non-negative")


class InteractionScorer:
    """Compact-support score: outside a frozen tolerance contributes exactly zero."""

    def score(
        self,
        anchor: AnchorCandidate,
        *,
        partner_position: Vector3,
        partner_direction: Vector3 | None = None,
    ) -> InteractionGeometryScore:
        distance = anchor.position.distance_to(partner_position)
        distance_ratio = distance / anchor.distance_tolerance
        distance_score = max(0.0, 1.0 - distance_ratio * distance_ratio)
        angular_error: float | None = None
        angular_score = 1.0
        angular_within = True
        if anchor.direction is not None:
            if partner_direction is None:
                angular_score, angular_within = 0.0, False
            else:
                angular_error = anchor.direction.angle_degrees(partner_direction)
                tolerance = anchor.angular_tolerance_degrees
                if tolerance is None:
                    raise ValueError("directional anchor is missing angular tolerance")
                angular_ratio = angular_error / tolerance
                angular_score = max(0.0, 1.0 - angular_ratio * angular_ratio)
                angular_within = angular_error <= tolerance
        within = distance <= anchor.distance_tolerance and angular_within
        weighted = anchor.weight * distance_score * angular_score if within else 0.0
        if not math.isfinite(weighted):
            raise ValueError("interaction score became non-finite")
        return InteractionGeometryScore(
            distance=distance,
            angular_error_degrees=angular_error,
            distance_score=distance_score,
            angular_score=angular_score,
            weighted_score=weighted,
            within_tolerance=within,
        )
PY

    cat >"$payload/src/foldbindrl/interaction_field/anchor_clusterer.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/interaction_field/test_field_foundation.py" <<'PY'
from foldbindrl.interaction_field import (
    AnchorCandidate,
    AnchorClusterConfig,
    InteractionKind,
    InteractionScorer,
    Vector3,
    cluster_anchor_candidates,
)


def _candidate(x: float, *, kind=InteractionKind.NEGATIVE_CHARGE, direction=True):
    return AnchorCandidate(
        interaction_kind=kind,
        receptor_residue_id=f"A:{x}",
        partner_amino_acids=("R", "K"),
        position=Vector3(x, 0.0, 0.0),
        direction=Vector3(1.0, 0.0, 0.0) if direction else None,
        weight=1.0,
        distance_tolerance=2.0,
        angular_tolerance_degrees=30.0 if direction else None,
        source="fixture",
    )


def test_candidate_normalizes_direction_and_freezes_partner_order() -> None:
    candidate = AnchorCandidate(
        interaction_kind=InteractionKind.HYDROGEN_BOND_ACCEPTOR,
        receptor_residue_id="A:42",
        partner_amino_acids=("S", "N", "S"),
        position=Vector3(1.0, 2.0, 3.0),
        direction=Vector3(2.0, 0.0, 0.0),
        weight=1.5,
        distance_tolerance=1.0,
        angular_tolerance_degrees=25.0,
        source="observed-sidechain",
    )
    assert candidate.partner_amino_acids == ("N", "S")
    assert candidate.direction == Vector3(1.0, 0.0, 0.0)
    assert len(candidate.candidate_id) == 64


def test_scorer_is_bounded_and_zero_outside_hard_tolerance() -> None:
    anchor = _candidate(0.0)
    scorer = InteractionScorer()
    exact = scorer.score(
        anchor,
        partner_position=Vector3(0.0, 0.0, 0.0),
        partner_direction=Vector3(1.0, 0.0, 0.0),
    )
    assert exact.within_tolerance
    assert exact.weighted_score == anchor.weight
    outside = scorer.score(
        anchor,
        partner_position=Vector3(3.0, 0.0, 0.0),
        partner_direction=Vector3(1.0, 0.0, 0.0),
    )
    assert not outside.within_tolerance
    assert outside.weighted_score == 0.0


def test_missing_or_wrong_direction_fails_directional_match() -> None:
    anchor = _candidate(0.0)
    scorer = InteractionScorer()
    assert not scorer.score(anchor, partner_position=Vector3(0.0, 0.0, 0.0)).within_tolerance
    opposite = scorer.score(
        anchor,
        partner_position=Vector3(0.0, 0.0, 0.0),
        partner_direction=Vector3(-1.0, 0.0, 0.0),
    )
    assert not opposite.within_tolerance
    assert opposite.weighted_score == 0.0


def test_clustering_is_order_independent_and_chemistry_aware() -> None:
    first, second = _candidate(0.0), _candidate(0.5)
    separate_kind = _candidate(0.2, kind=InteractionKind.POSITIVE_CHARGE)
    config = AnchorClusterConfig(spatial_radius=1.0)
    forward = cluster_anchor_candidates([first, second, separate_kind], config)
    reverse = cluster_anchor_candidates([separate_kind, second, first], config)
    assert forward == reverse
    assert len(forward) == 2
    negative = next(
        item for item in forward if item.interaction_kind is InteractionKind.NEGATIVE_CHARGE
    )
    assert negative.position == Vector3(0.25, 0.0, 0.0)
    assert negative.weight == 2.0


def test_connected_component_clustering_handles_transitive_neighbors() -> None:
    clustered = cluster_anchor_candidates(
        [_candidate(0.0), _candidate(0.9), _candidate(1.8)],
        AnchorClusterConfig(spatial_radius=1.0),
    )
    assert len(clustered) == 1
    assert clustered[0].weight == 3.0
PY

    cat >"$payload/docs/architecture/interaction_field_foundation.md" <<'MD'
# Target Interaction Field Foundation

Stage 5A defines the chemistry/geometry vocabulary used before scaffold retrieval.

```text
future target rotamer/observed conformer
                 │
                 ▼
          AnchorCandidate
    chemistry + partner AA + 3D frame
                 │
        ┌────────┴────────┐
        ▼                 ▼
geometry scorer    deterministic clusterer
        │                 │
        └────────┬────────┘
                 ▼
        future InteractionAnchor
                 ▼
 scaffold–pose opportunity map [L,20]
```

An anchor is expressed from the target perspective. For example, a `NEGATIVE_CHARGE` target opportunity prefers a
positively charged binder partner such as K/R. Position means the desired binder-partner location, not merely the target
atom coordinate. Direction is optional for non-directional hydrophobic opportunities.

The scorer has compact support: candidates outside distance/angular tolerance receive exactly zero. The clusterer uses
connected components and stable IDs, so permutation of input rotamers cannot change cluster membership or output order.

These scores are retrieval/opportunity signals, not terminal truth. They are not Boltz confidence, Rosetta energy, AF3,
or an MCTS reward. Stage 5B will generate candidates from validated target residues and observed/rotamer conformers;
later stages will cache the frozen field and map scaffold positions/amino acids into `interaction_opportunity[L,20]`.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=96\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 96
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=97\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 97
    fi

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/interaction_field \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_5A_STATUS=FAIL\nRC=98\nTEST_RC=%s\nREASON=INTERACTION_FIELD_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 98
    fi

    printf 'STAGE_5A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nANCHOR_CANDIDATE_READY=true\nGEOMETRY_SCORER_READY=true\nDETERMINISTIC_CLUSTERING_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_5a_main "$@"
STAGE_5A_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_5A_RC"
fi
return "$STAGE_5A_RC"
