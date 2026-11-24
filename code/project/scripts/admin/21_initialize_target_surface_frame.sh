#!/usr/bin/env bash
# FoldBindRL_next Stage 6B：Target Surface Local Frame
#
# 从 validated target registry 构建确定性的局部正交坐标系：
#   origin = target-patch CA centroid；
#   z-axis = receptor-chain CA centroid 指向 patch centroid 的 outward radial normal；
#   x-axis = patch 中最稳定的平面内 tangent；
#   y-axis = z × x；
#   frame fingerprint 绑定 receptor content SHA256、chain、patch 和坐标。
#
# 这是 coarse placement frame，不等同于精确 SASA/mesh surface normal。

stage_6b_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_6b}"
    local log_file="${log_root}/21_initialize_target_surface_frame.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_6B_STATUS=FAIL\nRC=140\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 140
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=141\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 141
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=142\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 142
    fi
    if [ ! -f "$project/src/foldbindrl/pose/rigid_transform.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/target_registry.py" ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=143\nREASON=STAGE_5D_OR_6A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 143
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.pose import RigidTransform; from foldbindrl.input.target_registry import TargetRegistryLoader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=144\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 144
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/pose" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/pose" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=145
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/pose/local_frame.py" <<'PY'
"""Validated right-handed local coordinate frame and world/local transforms."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform, RigidTransformError


def cross(left: Vector3, right: Vector3) -> Vector3:
    return Vector3(
        left.y * right.z - left.z * right.y,
        left.z * right.x - left.x * right.z,
        left.x * right.y - left.y * right.x,
    )


@dataclass(frozen=True, slots=True)
class LocalFrame:
    origin: Vector3
    x_axis: Vector3
    y_axis: Vector3
    z_axis: Vector3

    def __post_init__(self) -> None:
        x, y, z = self.x_axis.normalized(), self.y_axis.normalized(), self.z_axis.normalized()
        tolerance = 1e-6
        if any(abs(value) > tolerance for value in (x.dot(y), x.dot(z), y.dot(z))):
            raise RigidTransformError("local-frame axes must be mutually orthogonal")
        if cross(x, y).distance_to(z) > tolerance:
            raise RigidTransformError("local frame must be right-handed: x × y = z")
        object.__setattr__(self, "x_axis", x)
        object.__setattr__(self, "y_axis", y)
        object.__setattr__(self, "z_axis", z)

    def local_to_world(self) -> RigidTransform:
        """Create rotation whose columns are the world-space local axes."""
        rotation = Matrix3((
            (self.x_axis.x, self.y_axis.x, self.z_axis.x),
            (self.x_axis.y, self.y_axis.y, self.z_axis.y),
            (self.x_axis.z, self.y_axis.z, self.z_axis.z),
        ))
        return RigidTransform(rotation, self.origin)

    def world_to_local(self) -> RigidTransform:
        return self.local_to_world().inverse()

    def fingerprint(self, *, namespace: str, provenance: dict[str, object]) -> str:
        document = {
            "contract": "local-frame-v1",
            "namespace": namespace,
            "origin": self.origin.as_tuple(),
            "x_axis": self.x_axis.as_tuple(),
            "y_axis": self.y_axis.as_tuple(),
            "z_axis": self.z_axis.as_tuple(),
            "provenance": provenance,
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        return hashlib.sha256(payload).hexdigest()
PY

    cat >"$payload/src/foldbindrl/pose/target_surface_frame.py" <<'PY'
"""Deterministic coarse target-surface frame from a validated receptor patch."""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure, ResidueKey
from foldbindrl.input.target_patch_validator import TargetPatchValidator
from foldbindrl.interaction_field.geometry import GeometryError, Vector3

from .local_frame import LocalFrame, cross


class TargetSurfaceFrameError(ValueError):
    """Target patch cannot define a non-degenerate, auditable local surface frame."""


@dataclass(frozen=True, slots=True)
class TargetSurfaceFrameConfig:
    minimum_patch_residues: int = 3
    degeneracy_tolerance: float = 1e-6

    def __post_init__(self) -> None:
        if self.minimum_patch_residues < 3:
            raise ValueError("minimum_patch_residues must be at least 3")
        if self.degeneracy_tolerance <= 0.0:
            raise ValueError("degeneracy_tolerance must be positive")


@dataclass(frozen=True, slots=True)
class TargetSurfaceFrame:
    chain_id: str
    target_residues: tuple[ResidueKey, ...]
    frame: LocalFrame
    receptor_centroid: Vector3
    patch_rms_radius: float
    patch_max_radius: float
    receptor_sha256: str
    frame_fingerprint: str


def _centroid(points: tuple[Vector3, ...]) -> Vector3:
    if not points:
        raise TargetSurfaceFrameError("cannot compute centroid of an empty point set")
    total = Vector3(0.0, 0.0, 0.0)
    for point in points:
        total = total + point
    return total.scale(1.0 / len(points))


def _file_sha256(path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _fallback_tangent(normal: Vector3) -> Vector3:
    axes = (Vector3(1.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0), Vector3(0.0, 0.0, 1.0))
    reference = min(axes, key=lambda axis: abs(axis.dot(normal)))
    return (reference - normal.scale(reference.dot(normal))).normalized()


class TargetSurfaceFrameBuilder:
    """Build a radial coarse frame; mesh/SASA refinement is a future versioned stage."""

    def __init__(self, config: TargetSurfaceFrameConfig | None = None) -> None:
        self.config = config or TargetSurfaceFrameConfig()

    def build(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        target_residues: tuple[ResidueKey, ...],
    ) -> TargetSurfaceFrame:
        residues = tuple(sorted(TargetPatchValidator().validate(
            structure, chain_id=chain_id, target_patch=target_residues
        )))
        if len(residues) < self.config.minimum_patch_residues:
            raise TargetSurfaceFrameError(
                f"target surface frame requires at least {self.config.minimum_patch_residues} residues"
            )
        chain = structure.first_model[chain_id]
        residue_map = {
            ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()): residue
            for residue in chain
            if str(residue.id[0]).strip() in {"", " "}
        }
        try:
            patch_points = tuple(
                Vector3(*(float(value) for value in residue_map[key]["CA"].coord))
                for key in residues
            )
            chain_points = tuple(
                Vector3(*(float(value) for value in residue["CA"].coord))
                for residue in chain
                if "CA" in residue
            )
        except KeyError as error:
            raise TargetSurfaceFrameError(f"target residue lacks CA: {error}") from error
        patch_centroid, receptor_centroid = _centroid(patch_points), _centroid(chain_points)
        try:
            normal = (patch_centroid - receptor_centroid).normalized()
        except GeometryError as error:
            raise TargetSurfaceFrameError("patch centroid equals receptor centroid") from error

        projected: list[tuple[float, str, Vector3]] = []
        for key, point in zip(residues, patch_points, strict=True):
            displacement = point - patch_centroid
            in_plane = displacement - normal.scale(displacement.dot(normal))
            projected.append((in_plane.norm(), key.label(), in_plane))
        radius, _, tangent_vector = max(projected, key=lambda value: (value[0], value[1]))
        tangent = (
            tangent_vector.normalized()
            if radius > self.config.degeneracy_tolerance
            else _fallback_tangent(normal)
        )
        bitangent = cross(normal, tangent).normalized()
        frame = LocalFrame(patch_centroid, tangent, bitangent, normal)
        distances = tuple(point.distance_to(patch_centroid) for point in patch_points)
        receptor_hash = _file_sha256(structure.source_path)
        provenance = {
            "structure_sha256": receptor_hash,
            "chain_id": chain_id,
            "target_residues": [key.label() for key in residues],
            "normal_method": "receptor_ca_centroid_to_patch_ca_centroid",
            "tangent_method": "farthest_projected_patch_ca",
            "minimum_patch_residues": self.config.minimum_patch_residues,
        }
        return TargetSurfaceFrame(
            chain_id=chain_id,
            target_residues=residues,
            frame=frame,
            receptor_centroid=receptor_centroid,
            patch_rms_radius=math.sqrt(sum(value * value for value in distances) / len(distances)),
            patch_max_radius=max(distances),
            receptor_sha256=receptor_hash,
            frame_fingerprint=frame.fingerprint(namespace="target-surface", provenance=provenance),
        )
PY

    cat >"$payload/scripts/diagnostics/smoke_target_surface_frame.py" <<'PY'
#!/usr/bin/env python3
"""Build and verify the target surface frame from a registered target manifest and patch."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        validated = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        surface = TargetSurfaceFrameBuilder().build(
            validated.loaded_structure,
            chain_id=validated.patch.chain_id,
            target_residues=validated.patch.residues,
        )
        frame = surface.frame
        roundtrip = frame.world_to_local().compose(frame.local_to_world())
        print(json.dumps({
            "status": "PASS",
            "target_id": validated.target_id,
            "chain_id": surface.chain_id,
            "residue_count": len(surface.target_residues),
            "origin": frame.origin.as_tuple(),
            "tangent_x": frame.x_axis.as_tuple(),
            "bitangent_y": frame.y_axis.as_tuple(),
            "outward_normal_z": frame.z_axis.as_tuple(),
            "patch_rms_radius": surface.patch_rms_radius,
            "patch_max_radius": surface.patch_max_radius,
            "orthogonality_max_abs_dot": max(
                abs(frame.x_axis.dot(frame.y_axis)),
                abs(frame.x_axis.dot(frame.z_axis)),
                abs(frame.y_axis.dot(frame.z_axis)),
            ),
            "roundtrip_pose_id": roundtrip.pose_id(),
            "receptor_sha256": surface.receptor_sha256,
            "registry_fingerprint": validated.registry_fingerprint,
            "frame_fingerprint": surface.frame_fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/pose/test_target_surface_frame.py" <<'PY'
from pathlib import Path

import pytest

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.local_frame import LocalFrame
from foldbindrl.pose.rigid_transform import RigidTransformError
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder, TargetSurfaceFrameError


PDB = """\
ATOM      1  CA  ALA A   1       0.000   0.000   0.000  1.00 20.00           C
ATOM      2  CA  ALA A   2       0.000   2.000   0.000  1.00 20.00           C
ATOM      3  CA  ALA A   3       0.000  -2.000   1.000  1.00 20.00           C
ATOM      4  CA  ALA A   4      -6.000   0.000   0.000  1.00 20.00           C
TER
END
"""


def _loaded(tmp_path: Path):
    path = tmp_path / "receptor.pdb"
    path.write_text(PDB, encoding="ascii")
    return StructureLoader().load(path)


def test_surface_frame_is_right_handed_outward_and_deterministic(tmp_path: Path) -> None:
    structure = _loaded(tmp_path)
    builder = TargetSurfaceFrameBuilder()
    forward = builder.build(
        structure, chain_id="A", target_residues=(ResidueKey(1), ResidueKey(2), ResidueKey(3))
    )
    reverse = builder.build(
        structure, chain_id="A", target_residues=(ResidueKey(3), ResidueKey(2), ResidueKey(1))
    )
    assert forward == reverse
    assert forward.frame.z_axis.x > 0.9
    assert abs(forward.frame.x_axis.dot(forward.frame.y_axis)) < 1e-12
    assert abs(forward.frame.x_axis.dot(forward.frame.z_axis)) < 1e-12
    assert abs(forward.frame.y_axis.dot(forward.frame.z_axis)) < 1e-12
    assert len(forward.frame_fingerprint) == 64


def test_local_world_roundtrip(tmp_path: Path) -> None:
    surface = TargetSurfaceFrameBuilder().build(
        _loaded(tmp_path),
        chain_id="A",
        target_residues=(ResidueKey(1), ResidueKey(2), ResidueKey(3)),
    )
    local = Vector3(1.0, 2.0, 3.0)
    world = surface.frame.local_to_world().apply_position(local)
    recovered = surface.frame.world_to_local().apply_position(world)
    assert local.distance_to(recovered) < 1e-12


def test_left_handed_frame_is_rejected() -> None:
    with pytest.raises(RigidTransformError, match="right-handed"):
        LocalFrame(
            Vector3(0.0, 0.0, 0.0),
            Vector3(1.0, 0.0, 0.0),
            Vector3(0.0, -1.0, 0.0),
            Vector3(0.0, 0.0, 1.0),
        )


def test_patch_requires_at_least_three_residues(tmp_path: Path) -> None:
    with pytest.raises(TargetSurfaceFrameError, match="at least 3"):
        TargetSurfaceFrameBuilder().build(
            _loaded(tmp_path), chain_id="A", target_residues=(ResidueKey(1), ResidueKey(2))
        )
PY

    cat >"$payload/docs/architecture/target_surface_frame.md" <<'MD'
# Target Surface Local Frame

Stage 6B converts a validated target patch into a deterministic right-handed placement frame.

```text
ValidatedTargetResource
          │
          ▼
 patch CA centroid ───────────────→ origin
 receptor CA centroid → patch ───→ outward normal z
 farthest projected patch CA ────→ tangent x
 z × x ──────────────────────────→ bitangent y
          │
          ▼
 TargetSurfaceFrame + fingerprint
```

This radial frame is intentionally coarse. It is stable, dependency-light and auditable, but it is not a solvent-accessible
surface normal or molecular-surface mesh normal. Later refinement must create a new contract/fingerprint rather than
silently replacing this definition.

The frame supplies local-to-world/world-to-local transforms for base placement. Stage 6C will define scaffold reference
frames and align candidate scaffold faces to `-target_normal`. Stage 6D will apply backbone clash and anchor-coverage gates.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=146\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 146
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_6B_STATUS=FAIL\nRC=147\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 147
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_target_surface_frame.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_6B_STATUS=FAIL\nRC=148\nTEST_RC=%s\nREASON=TARGET_FRAME_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 148
    fi

    printf 'STAGE_6B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nLOCAL_FRAME_READY=true\nTARGET_SURFACE_FRAME_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_6b_main "$@"
STAGE_6B_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_6B_RC"
fi
return "$STAGE_6B_RC"
