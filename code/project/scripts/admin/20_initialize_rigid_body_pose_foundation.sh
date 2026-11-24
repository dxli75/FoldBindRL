#!/usr/bin/env bash
# FoldBindRL_next Stage 6A：Rigid-Body Pose Foundation
#
# 建立 scaffold–pose retrieval 的拓扑无关刚体数学层：
#   - validated proper rotation matrix；
#   - position/direction transform；
#   - inverse and composition；
#   - content-addressed pose identity；
#   - deterministic local perturbation grid。
#
# 本阶段不建立 target surface frame、不计算 clash/anchor coverage，也不执行 docking admission。

stage_6a_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_6a}"
    local log_file="${log_root}/20_initialize_rigid_body_pose_foundation.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_6A_STATUS=FAIL\nRC=130\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 130
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=131\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 131
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=132\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 132
    fi
    if [ ! -f "$project/src/foldbindrl/interaction_field/geometry.py" ] || \
       [ ! -f "$project/src/foldbindrl/schema/scaffold_pose_context.py" ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=133\nREASON=STAGE_1_OR_5A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 133
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.interaction_field.geometry import Vector3; from foldbindrl.schema import ScaffoldPoseContext' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=134\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 134
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/pose" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/pose" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=135
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/pose/__init__.py" <<'PY'
"""Topology-independent rigid-body transforms and deterministic pose sampling."""

from .rigid_body_sampler import PoseCandidate, PoseGridConfig, RigidBodyGridSampler
from .rigid_transform import Matrix3, RigidTransform, RigidTransformError

__all__ = [
    "Matrix3",
    "PoseCandidate",
    "PoseGridConfig",
    "RigidBodyGridSampler",
    "RigidTransform",
    "RigidTransformError",
]
PY

    cat >"$payload/src/foldbindrl/pose/rigid_transform.py" <<'PY'
"""Validated proper rotations and rigid transforms for scaffold pose placement."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3


class RigidTransformError(ValueError):
    """Rotation is non-finite, non-orthonormal, reflective, or structurally invalid."""


@dataclass(frozen=True, slots=True)
class Matrix3:
    rows: tuple[tuple[float, float, float], tuple[float, float, float], tuple[float, float, float]]

    def __post_init__(self) -> None:
        if len(self.rows) != 3 or any(len(row) != 3 for row in self.rows):
            raise RigidTransformError("Matrix3 must be 3×3")
        if not all(math.isfinite(value) for row in self.rows for value in row):
            raise RigidTransformError("rotation matrix values must be finite")
        tolerance = 1e-6
        for left in range(3):
            for right in range(3):
                dot = sum(self.rows[left][index] * self.rows[right][index] for index in range(3))
                expected = 1.0 if left == right else 0.0
                if abs(dot - expected) > tolerance:
                    raise RigidTransformError("rotation matrix must be orthonormal")
        if abs(self.determinant() - 1.0) > tolerance:
            raise RigidTransformError("rotation matrix must have determinant +1")

    @classmethod
    def identity(cls) -> "Matrix3":
        return cls(((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, 1.0)))

    @classmethod
    def from_axis_angle(cls, axis: Vector3, angle_degrees: float) -> "Matrix3":
        unit = axis.normalized()
        angle = math.radians(angle_degrees)
        cosine, sine, complement = math.cos(angle), math.sin(angle), 1.0 - math.cos(angle)
        x, y, z = unit.as_tuple()
        return cls((
            (
                cosine + x * x * complement,
                x * y * complement - z * sine,
                x * z * complement + y * sine,
            ),
            (
                y * x * complement + z * sine,
                cosine + y * y * complement,
                y * z * complement - x * sine,
            ),
            (
                z * x * complement - y * sine,
                z * y * complement + x * sine,
                cosine + z * z * complement,
            ),
        ))

    def determinant(self) -> float:
        a, b, c = self.rows
        return (
            a[0] * (b[1] * c[2] - b[2] * c[1])
            - a[1] * (b[0] * c[2] - b[2] * c[0])
            + a[2] * (b[0] * c[1] - b[1] * c[0])
        )

    def apply(self, vector: Vector3) -> Vector3:
        values = vector.as_tuple()
        return Vector3(*(sum(row[index] * values[index] for index in range(3)) for row in self.rows))

    def transpose(self) -> "Matrix3":
        return Matrix3(tuple(tuple(self.rows[row][column] for row in range(3)) for column in range(3)))  # type: ignore[arg-type]

    def multiply(self, other: "Matrix3") -> "Matrix3":
        return Matrix3(tuple(
            tuple(
                sum(self.rows[row][index] * other.rows[index][column] for index in range(3))
                for column in range(3)
            )
            for row in range(3)
        ))  # type: ignore[arg-type]


@dataclass(frozen=True, slots=True)
class RigidTransform:
    rotation: Matrix3
    translation: Vector3

    @classmethod
    def identity(cls) -> "RigidTransform":
        return cls(Matrix3.identity(), Vector3(0.0, 0.0, 0.0))

    def apply_position(self, position: Vector3) -> Vector3:
        return self.rotation.apply(position) + self.translation

    def apply_direction(self, direction: Vector3) -> Vector3:
        return self.rotation.apply(direction)

    def inverse(self) -> "RigidTransform":
        inverse_rotation = self.rotation.transpose()
        inverse_translation = inverse_rotation.apply(self.translation).scale(-1.0)
        return RigidTransform(inverse_rotation, inverse_translation)

    def compose(self, local: "RigidTransform") -> "RigidTransform":
        """Return self ∘ local: apply local first, then self."""
        return RigidTransform(
            rotation=self.rotation.multiply(local.rotation),
            translation=self.apply_position(local.translation),
        )

    def pose_id(self) -> str:
        document = {
            "contract": "rigid-transform-v1",
            "rotation": [[round(value, 12) for value in row] for row in self.rotation.rows],
            "translation": [round(value, 12) for value in self.translation.as_tuple()],
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        return hashlib.sha256(payload).hexdigest()
PY

    cat >"$payload/src/foldbindrl/pose/rigid_body_sampler.py" <<'PY'
"""Deterministic local rigid-body perturbation grid around an externally supplied base placement."""

from __future__ import annotations

from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform


@dataclass(frozen=True, slots=True)
class PoseGridConfig:
    normal_offsets: tuple[float, ...] = (-1.0, 0.0, 1.0)
    tilt_x_degrees: tuple[float, ...] = (-10.0, 0.0, 10.0)
    tilt_y_degrees: tuple[float, ...] = (-10.0, 0.0, 10.0)
    axial_rotations_degrees: tuple[float, ...] = (0.0, 90.0, 180.0, 270.0)
    maximum_pose_count: int = 10000

    def __post_init__(self) -> None:
        if any(not values for values in (
            self.normal_offsets,
            self.tilt_x_degrees,
            self.tilt_y_degrees,
            self.axial_rotations_degrees,
        )):
            raise ValueError("pose grid axes must not be empty")
        if self.maximum_pose_count < 1:
            raise ValueError("maximum_pose_count must be positive")
        requested = (
            len(self.normal_offsets)
            * len(self.tilt_x_degrees)
            * len(self.tilt_y_degrees)
            * len(self.axial_rotations_degrees)
        )
        if requested > self.maximum_pose_count:
            raise ValueError(f"pose grid requests {requested} > maximum {self.maximum_pose_count}")


@dataclass(frozen=True, slots=True)
class PoseCandidate:
    pose_id: str
    transform: RigidTransform
    normal_offset: float
    tilt_x_degrees: float
    tilt_y_degrees: float
    axial_rotation_degrees: float


class RigidBodyGridSampler:
    """Generate local perturbations in fixed z-normal/x-y-tilt convention without randomness."""

    def __init__(self, config: PoseGridConfig | None = None) -> None:
        self.config = config or PoseGridConfig()

    @staticmethod
    def _local_transform(
        normal_offset: float,
        tilt_x: float,
        tilt_y: float,
        axial: float,
    ) -> RigidTransform:
        rotate_x = Matrix3.from_axis_angle(Vector3(1.0, 0.0, 0.0), tilt_x)
        rotate_y = Matrix3.from_axis_angle(Vector3(0.0, 1.0, 0.0), tilt_y)
        rotate_z = Matrix3.from_axis_angle(Vector3(0.0, 0.0, 1.0), axial)
        rotation = rotate_z.multiply(rotate_y).multiply(rotate_x)
        return RigidTransform(rotation, Vector3(0.0, 0.0, normal_offset))

    def sample(self, base_transform: RigidTransform) -> tuple[PoseCandidate, ...]:
        by_id: dict[str, PoseCandidate] = {}
        for normal_offset in self.config.normal_offsets:
            for tilt_x in self.config.tilt_x_degrees:
                for tilt_y in self.config.tilt_y_degrees:
                    for axial in self.config.axial_rotations_degrees:
                        transform = base_transform.compose(
                            self._local_transform(normal_offset, tilt_x, tilt_y, axial)
                        )
                        pose_id = transform.pose_id()
                        by_id.setdefault(pose_id, PoseCandidate(
                            pose_id=pose_id,
                            transform=transform,
                            normal_offset=normal_offset,
                            tilt_x_degrees=tilt_x,
                            tilt_y_degrees=tilt_y,
                            axial_rotation_degrees=axial,
                        ))
        return tuple(by_id[key] for key in sorted(by_id))
PY

    cat >"$payload/scripts/diagnostics/smoke_rigid_body_pose.py" <<'PY'
#!/usr/bin/env python3
"""Verify rigid-body distance invariance on one real scaffold and a deterministic pose grid."""

from __future__ import annotations

import argparse
import json
import math
import sys
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose import RigidBodyGridSampler, RigidTransform


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    args = parser.parse_args(argv)
    try:
        loaded = StructureLoader().load(args.structure)
        if args.chain not in loaded.chain_ids:
            raise ValueError(f"chain {args.chain!r} not found: {loaded.chain_ids}")
        chain = loaded.first_model[args.chain]
        ca_positions = tuple(
            Vector3(*(float(value) for value in residue["CA"].coord))
            for residue in chain
            if "CA" in residue
        )
        if len(ca_positions) < 2:
            raise ValueError("at least two CA atoms are required")
        poses = RigidBodyGridSampler().sample(RigidTransform.identity())
        selected = poses[0]
        transformed = tuple(selected.transform.apply_position(value) for value in ca_positions)
        maximum_error = 0.0
        for index in range(len(ca_positions) - 1):
            before = ca_positions[index].distance_to(ca_positions[index + 1])
            after = transformed[index].distance_to(transformed[index + 1])
            maximum_error = max(maximum_error, abs(before - after))
        recovered = tuple(selected.transform.inverse().apply_position(value) for value in transformed)
        recovery_error = max(
            original.distance_to(value) for original, value in zip(ca_positions, recovered, strict=True)
        )
        print(json.dumps({
            "status": "PASS",
            "structure": str(loaded.source_path),
            "chain": args.chain,
            "ca_count": len(ca_positions),
            "pose_count": len(poses),
            "selected_pose_id": selected.pose_id,
            "maximum_adjacent_distance_error": maximum_error,
            "maximum_inverse_recovery_error": recovery_error,
            "rigid_invariant_pass": maximum_error < 1e-9 and recovery_error < 1e-9,
        }, sort_keys=True))
        return 0 if maximum_error < 1e-9 and recovery_error < 1e-9 else 2
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/pose/test_rigid_body_pose.py" <<'PY'
import pytest

from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose import Matrix3, PoseGridConfig, RigidBodyGridSampler, RigidTransform
from foldbindrl.pose.rigid_transform import RigidTransformError


def test_rotation_preserves_length_and_rejects_reflection() -> None:
    rotation = Matrix3.from_axis_angle(Vector3(0.0, 0.0, 1.0), 90.0)
    rotated = rotation.apply(Vector3(2.0, 0.0, 0.0))
    assert rotated.x == pytest.approx(0.0, abs=1e-12)
    assert rotated.y == pytest.approx(2.0, abs=1e-12)
    assert rotated.norm() == pytest.approx(2.0)
    with pytest.raises(RigidTransformError, match="determinant"):
        Matrix3(((1.0, 0.0, 0.0), (0.0, 1.0, 0.0), (0.0, 0.0, -1.0)))


def test_inverse_recovers_positions_and_directions() -> None:
    transform = RigidTransform(
        Matrix3.from_axis_angle(Vector3(1.0, 2.0, 3.0), 37.0),
        Vector3(4.0, -2.0, 7.0),
    )
    point = Vector3(1.5, -3.0, 2.0)
    direction = Vector3(0.0, 1.0, 0.0)
    recovered = transform.inverse().apply_position(transform.apply_position(point))
    recovered_direction = transform.inverse().apply_direction(transform.apply_direction(direction))
    assert recovered.distance_to(point) < 1e-12
    assert recovered_direction.distance_to(direction) < 1e-12


def test_composition_matches_sequential_application() -> None:
    outer = RigidTransform(
        Matrix3.from_axis_angle(Vector3(0.0, 0.0, 1.0), 30.0), Vector3(1.0, 2.0, 3.0)
    )
    inner = RigidTransform(
        Matrix3.from_axis_angle(Vector3(0.0, 1.0, 0.0), -20.0), Vector3(-1.0, 0.5, 2.0)
    )
    point = Vector3(2.0, 4.0, -1.0)
    sequential = outer.apply_position(inner.apply_position(point))
    composed = outer.compose(inner).apply_position(point)
    assert sequential.distance_to(composed) < 1e-12


def test_grid_is_deterministic_bounded_and_content_addressed() -> None:
    config = PoseGridConfig(
        normal_offsets=(0.0, 1.0),
        tilt_x_degrees=(0.0,),
        tilt_y_degrees=(0.0,),
        axial_rotations_degrees=(0.0, 90.0),
    )
    sampler = RigidBodyGridSampler(config)
    first = sampler.sample(RigidTransform.identity())
    second = sampler.sample(RigidTransform.identity())
    assert first == second
    assert len(first) == 4
    assert len({candidate.pose_id for candidate in first}) == 4
    assert all(len(candidate.pose_id) == 64 for candidate in first)


def test_grid_budget_is_validated_before_sampling() -> None:
    with pytest.raises(ValueError, match="requests"):
        PoseGridConfig(
            normal_offsets=(0.0, 1.0),
            tilt_x_degrees=(0.0, 1.0),
            tilt_y_degrees=(0.0, 1.0),
            axial_rotations_degrees=(0.0, 1.0),
            maximum_pose_count=15,
        )
PY

    cat >"$payload/docs/architecture/rigid_body_pose_foundation.md" <<'MD'
# Rigid-Body Pose Foundation

Stage 6A introduces topology-independent rigid placement without changing scaffold internal geometry.

```text
future target-surface base placement
                 │
                 ▼
        RigidBodyGridSampler
 normal offset × tilt-x × tilt-y × axial rotation
                 │
                 ▼
          PoseCandidate set
       transform + content pose ID
                 │
                 ▼
 future clash / anchor / shape admission
```

A `RigidTransform` uses `R·x + t`. Its rotation must be orthonormal with determinant +1, so reflections and deformations
are impossible. Composition follows `outer ∘ local`; inverse recovers original coordinates. Pose IDs bind rounded matrix
and translation values, not sampling order.

The grid operates in a local frame around an externally supplied base transform. Stage 6B will build deterministic target
surface frames and scaffold reference frames. Stage 6C will add backbone clash, anchor coverage and admission gates. No
pose is allowed into `ScaffoldPoseContext` merely because Stage 6A generated it.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=136\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 136
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=137\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 137
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_rigid_body_pose.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/pose \
                tests/unit/input \
                tests/unit/interaction_field \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_6A_STATUS=FAIL\nRC=138\nTEST_RC=%s\nREASON=POSE_FOUNDATION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 138
    fi

    printf 'STAGE_6A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nRIGID_TRANSFORM_READY=true\nDETERMINISTIC_POSE_GRID_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_6a_main "$@"
STAGE_6A_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_6A_RC"
fi
return "$STAGE_6A_RC"
