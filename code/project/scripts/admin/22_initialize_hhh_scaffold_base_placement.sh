#!/usr/bin/env bash
# FoldBindRL_next Stage 6C: HHH Scaffold Face Frames + Base Placement
#
# 为 HHH 的三条螺旋分别构建候选结合面坐标系，将每个结合面外向法线对齐到
# -target_normal，并以 frame-aware 方式围绕结合面中心生成刚体位姿网格。

stage_6c_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_6c}"
    local log_file="${log_root}/22_initialize_hhh_scaffold_base_placement.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_6C_STATUS=FAIL\nRC=150\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 150
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=151\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 151
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=152\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 152
    fi
    if [ ! -f "$project/src/foldbindrl/pose/target_surface_frame.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/rigid_body_sampler.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/dssp.py" ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=153\nREASON=STAGE_4B_6A_OR_6B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 153
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder; from foldbindrl.pose import PoseGridConfig; from foldbindrl.topology.dssp import DsspRunner' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=154\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 154
    fi

    mkdir -p \
        "$payload/src/foldbindrl/pose" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/pose" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=155
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/pose/scaffold_reference_frame.py" <<'PY'
"""Deterministic HHH candidate binding-face frames derived from DSSP helix segments."""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure, ResidueKey
from foldbindrl.interaction_field.geometry import GeometryError, Vector3
from foldbindrl.topology.base import TopologyParseResult
from foldbindrl.topology.dssp import DsspAnnotation

from .local_frame import LocalFrame, cross


class ScaffoldReferenceFrameError(ValueError):
    """Scaffold coordinates/topology cannot define three non-degenerate HHH face frames."""


@dataclass(frozen=True, slots=True)
class ScaffoldReferenceFrameConfig:
    endpoint_window: int = 3
    degeneracy_tolerance: float = 1e-6

    def __post_init__(self) -> None:
        if self.endpoint_window < 1:
            raise ValueError("endpoint_window must be positive")
        if self.degeneracy_tolerance <= 0.0:
            raise ValueError("degeneracy_tolerance must be positive")


@dataclass(frozen=True, slots=True)
class ScaffoldFaceFrame:
    face_id: str
    helix_index: int
    chain_id: str
    residue_keys: tuple[ResidueKey, ...]
    frame: LocalFrame
    scaffold_centroid: Vector3
    helix_rms_radius: float
    scaffold_sha256: str
    topology_fingerprint: str
    frame_fingerprint: str


def _centroid(points: tuple[Vector3, ...]) -> Vector3:
    if not points:
        raise ScaffoldReferenceFrameError("cannot compute centroid of an empty point set")
    total = Vector3(0.0, 0.0, 0.0)
    for point in points:
        total = total + point
    return total.scale(1.0 / len(points))


def _sha256(path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


class HHHScaffoldReferenceFrameBuilder:
    """Enumerate one outward candidate binding face for each of the three HHH helices."""

    def __init__(self, config: ScaffoldReferenceFrameConfig | None = None) -> None:
        self.config = config or ScaffoldReferenceFrameConfig()

    def build(
        self,
        structure: LoadedStructure,
        *,
        chain_id: str,
        annotation: DsspAnnotation,
        topology: TopologyParseResult,
    ) -> tuple[ScaffoldFaceFrame, ...]:
        if topology.topology_class != "HHH" or len(topology.helix_segments) != 3:
            raise ScaffoldReferenceFrameError("HHH reference frames require exactly three helices")
        records = annotation.for_chain(chain_id)
        if len(records) != topology.sequence_length:
            raise ScaffoldReferenceFrameError("DSSP/topology sequence lengths differ")
        structure_hash = _sha256(structure.source_path)
        if structure_hash != annotation.structure_sha256:
            raise ScaffoldReferenceFrameError("loaded scaffold and DSSP structure SHA256 differ")
        if chain_id not in structure.chain_ids:
            raise ScaffoldReferenceFrameError(f"scaffold chain not found: {chain_id!r}")
        chain = structure.first_model[chain_id]
        residue_map = {
            ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()): residue
            for residue in chain
            if str(residue.id[0]).strip() in {"", " "}
        }
        ordered_keys = tuple(
            ResidueKey(record.sequence_number, record.insertion_code) for record in records
        )
        try:
            ordered_points = tuple(
                Vector3(*(float(value) for value in residue_map[key]["CA"].coord))
                for key in ordered_keys
            )
        except KeyError as error:
            raise ScaffoldReferenceFrameError(f"DSSP scaffold residue lacks CA: {error}") from error
        scaffold_centroid = _centroid(ordered_points)
        results: list[ScaffoldFaceFrame] = []
        for helix_index, segment in enumerate(topology.helix_segments, start=1):
            keys = ordered_keys[segment.start:segment.end]
            points = ordered_points[segment.start:segment.end]
            if len(points) < 2:
                raise ScaffoldReferenceFrameError(f"helix {helix_index} has fewer than two CA atoms")
            window = min(self.config.endpoint_window, max(1, len(points) // 2))
            n_centroid = _centroid(points[:window])
            c_centroid = _centroid(points[-window:])
            helix_centroid = _centroid(points)
            try:
                tangent = (c_centroid - n_centroid).normalized()
                radial = helix_centroid - scaffold_centroid
                normal_in_plane = radial - tangent.scale(radial.dot(tangent))
                outward = normal_in_plane.normalized()
            except GeometryError as error:
                raise ScaffoldReferenceFrameError(
                    f"helix {helix_index} cannot define tangent/outward axes"
                ) from error
            if normal_in_plane.norm() <= self.config.degeneracy_tolerance:
                raise ScaffoldReferenceFrameError(f"helix {helix_index} outward normal is degenerate")
            bitangent = cross(outward, tangent).normalized()
            frame = LocalFrame(helix_centroid, tangent, bitangent, outward)
            distances = tuple(point.distance_to(helix_centroid) for point in points)
            face_id = f"HHH_FACE_{helix_index}"
            provenance = {
                "contract": "hhh-scaffold-face-v1",
                "face_id": face_id,
                "chain_id": chain_id,
                "residue_keys": [key.label() for key in keys],
                "scaffold_sha256": structure_hash,
                "dssp_annotation_sha256": annotation.annotation_sha256,
                "topology_fingerprint": topology.fingerprint,
                "axis_method": "c_terminal_window_minus_n_terminal_window",
                "normal_method": "bundle_centroid_to_helix_centroid_projected_off_axis",
            }
            results.append(ScaffoldFaceFrame(
                face_id=face_id,
                helix_index=helix_index,
                chain_id=chain_id,
                residue_keys=keys,
                frame=frame,
                scaffold_centroid=scaffold_centroid,
                helix_rms_radius=math.sqrt(sum(value * value for value in distances) / len(distances)),
                scaffold_sha256=structure_hash,
                topology_fingerprint=topology.fingerprint,
                frame_fingerprint=frame.fingerprint(namespace="hhh-scaffold-face", provenance=provenance),
            ))
        return tuple(results)
PY

    cat >"$payload/src/foldbindrl/pose/base_placement.py" <<'PY'
"""Frame-aware scaffold-to-target base placement and deterministic local pose sampling."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .local_frame import LocalFrame
from .rigid_body_sampler import PoseGridConfig
from .rigid_transform import Matrix3, RigidTransform
from .scaffold_reference_frame import ScaffoldFaceFrame
from .target_surface_frame import TargetSurfaceFrame


@dataclass(frozen=True, slots=True)
class BasePlacementConfig:
    interface_separation: float = 8.0

    def __post_init__(self) -> None:
        if not 0.0 < self.interface_separation <= 30.0:
            raise ValueError("interface_separation must be in (0, 30] angstrom")


@dataclass(frozen=True, slots=True)
class BasePlacement:
    face_id: str
    source_frame: LocalFrame
    destination_frame: LocalFrame
    transform: RigidTransform
    interface_separation: float
    scaffold_frame_fingerprint: str
    target_frame_fingerprint: str
    placement_fingerprint: str


@dataclass(frozen=True, slots=True)
class FrameAwarePoseCandidate:
    pose_id: str
    face_id: str
    transform: RigidTransform
    normal_offset: float
    tilt_x_degrees: float
    tilt_y_degrees: float
    axial_rotation_degrees: float


def _fingerprint(document: dict[str, object]) -> str:
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


class BasePlacementBuilder:
    """Place each scaffold face outside the target patch with mutually facing normals."""

    def __init__(self, config: BasePlacementConfig | None = None) -> None:
        self.config = config or BasePlacementConfig()

    def build(
        self,
        scaffold_face: ScaffoldFaceFrame,
        target_surface: TargetSurfaceFrame,
    ) -> BasePlacement:
        target = target_surface.frame
        destination = LocalFrame(
            origin=target.origin + target.z_axis.scale(self.config.interface_separation),
            x_axis=target.x_axis,
            y_axis=target.y_axis.scale(-1.0),
            z_axis=target.z_axis.scale(-1.0),
        )
        transform = destination.local_to_world().compose(scaffold_face.frame.world_to_local())
        document = {
            "contract": "scaffold-target-base-placement-v1",
            "face_id": scaffold_face.face_id,
            "interface_separation": self.config.interface_separation,
            "scaffold_frame_fingerprint": scaffold_face.frame_fingerprint,
            "target_frame_fingerprint": target_surface.frame_fingerprint,
            "base_pose_id": transform.pose_id(),
        }
        return BasePlacement(
            face_id=scaffold_face.face_id,
            source_frame=scaffold_face.frame,
            destination_frame=destination,
            transform=transform,
            interface_separation=self.config.interface_separation,
            scaffold_frame_fingerprint=scaffold_face.frame_fingerprint,
            target_frame_fingerprint=target_surface.frame_fingerprint,
            placement_fingerprint=_fingerprint(document),
        )

    def build_all(
        self,
        scaffold_faces: tuple[ScaffoldFaceFrame, ...],
        target_surface: TargetSurfaceFrame,
    ) -> tuple[BasePlacement, ...]:
        return tuple(self.build(face, target_surface) for face in scaffold_faces)


class FrameAwarePoseSampler:
    """Apply Stage 6A grid perturbations between source and destination face frames."""

    def __init__(self, config: PoseGridConfig | None = None) -> None:
        self.config = config or PoseGridConfig()

    @staticmethod
    def _local_transform(normal: float, tilt_x: float, tilt_y: float, axial: float) -> RigidTransform:
        rotate_x = Matrix3.from_axis_angle(Vector3(1.0, 0.0, 0.0), tilt_x)
        rotate_y = Matrix3.from_axis_angle(Vector3(0.0, 1.0, 0.0), tilt_y)
        rotate_z = Matrix3.from_axis_angle(Vector3(0.0, 0.0, 1.0), axial)
        return RigidTransform(
            rotate_z.multiply(rotate_y).multiply(rotate_x),
            Vector3(0.0, 0.0, normal),
        )

    def sample(self, placement: BasePlacement) -> tuple[FrameAwarePoseCandidate, ...]:
        by_id: dict[str, FrameAwarePoseCandidate] = {}
        for normal in self.config.normal_offsets:
            for tilt_x in self.config.tilt_x_degrees:
                for tilt_y in self.config.tilt_y_degrees:
                    for axial in self.config.axial_rotations_degrees:
                        local = self._local_transform(normal, tilt_x, tilt_y, axial)
                        transform = placement.destination_frame.local_to_world().compose(
                            local
                        ).compose(placement.source_frame.world_to_local())
                        pose_id = transform.pose_id()
                        by_id.setdefault(pose_id, FrameAwarePoseCandidate(
                            pose_id=pose_id,
                            face_id=placement.face_id,
                            transform=transform,
                            normal_offset=normal,
                            tilt_x_degrees=tilt_x,
                            tilt_y_degrees=tilt_y,
                            axial_rotation_degrees=axial,
                        ))
        return tuple(by_id[key] for key in sorted(by_id))
PY

    cat >"$payload/scripts/diagnostics/smoke_hhh_base_placement.py" <<'PY'
#!/usr/bin/env python3
"""Build three HHH face placements against a registered target and sample the frame-aware grid."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.base_placement import BasePlacementBuilder, BasePlacementConfig, FrameAwarePoseSampler
from foldbindrl.pose.scaffold_reference_frame import HHHScaffoldReferenceFrameBuilder
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


def _ca_points(loaded, chain_id: str) -> tuple[Vector3, ...]:
    return tuple(
        Vector3(*(float(value) for value in residue["CA"].coord))
        for residue in loaded.first_model[chain_id]
        if "CA" in residue
    )


def _maximum_adjacent_error(points: tuple[Vector3, ...], transform) -> float:
    placed = tuple(transform.apply_position(point) for point in points)
    return max(
        abs(left.distance_to(right) - moved_left.distance_to(moved_right))
        for left, right, moved_left, moved_right in zip(
            points[:-1], points[1:], placed[:-1], placed[1:], strict=True
        )
    )


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--interface-separation", type=float, default=8.0)
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target_resource = TargetRegistryLoader(paths).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        target_surface = TargetSurfaceFrameBuilder().build(
            target_resource.loaded_structure,
            chain_id=target_resource.patch.chain_id,
            target_residues=target_resource.patch.residues,
        )
        annotation = DsspRunner(args.mkdssp).annotate(args.scaffold)
        topology = HHHAdapter().parse(
            annotation.sequence_for_chain(args.chain),
            annotation.secondary_structure_for_chain(args.chain),
        )
        scaffold = StructureLoader().load(args.scaffold)
        faces = HHHScaffoldReferenceFrameBuilder().build(
            scaffold, chain_id=args.chain, annotation=annotation, topology=topology
        )
        placements = BasePlacementBuilder(BasePlacementConfig(
            interface_separation=args.interface_separation
        )).build_all(faces, target_surface)
        sampler = FrameAwarePoseSampler()
        grids = tuple(sampler.sample(placement) for placement in placements)
        points = _ca_points(scaffold, args.chain)
        origin_errors = tuple(
            placement.transform.apply_position(placement.source_frame.origin).distance_to(
                placement.destination_frame.origin
            )
            for placement in placements
        )
        normal_dots = tuple(
            placement.transform.apply_direction(placement.source_frame.z_axis).dot(
                target_surface.frame.z_axis
            )
            for placement in placements
        )
        invariant_errors = tuple(
            _maximum_adjacent_error(points, placement.transform) for placement in placements
        )
        print(json.dumps({
            "status": "PASS",
            "target_id": target_resource.target_id,
            "scaffold": str(scaffold.source_path),
            "chain": args.chain,
            "topology_class": topology.topology_class,
            "helix_intervals": [[item.start, item.end] for item in topology.helix_segments],
            "face_count": len(faces),
            "face_ids": [face.face_id for face in faces],
            "face_frame_fingerprints": [face.frame_fingerprint for face in faces],
            "base_placement_count": len(placements),
            "base_pose_ids": [item.transform.pose_id() for item in placements],
            "placement_fingerprints": [item.placement_fingerprint for item in placements],
            "interface_separation": args.interface_separation,
            "pose_count_per_face": [len(grid) for grid in grids],
            "total_pose_count": sum(len(grid) for grid in grids),
            "maximum_face_origin_alignment_error": max(origin_errors),
            "scaffold_outward_to_target_outward_dot": list(normal_dots),
            "maximum_adjacent_distance_error": max(invariant_errors),
            "target_frame_fingerprint": target_surface.frame_fingerprint,
            "scaffold_sha256": annotation.structure_sha256,
            "dssp_annotation_sha256": annotation.annotation_sha256,
            "topology_fingerprint": topology.fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/pose/test_hhh_scaffold_base_placement.py" <<'PY'
import hashlib
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.base_placement import BasePlacementBuilder, BasePlacementConfig, FrameAwarePoseSampler
from foldbindrl.pose.local_frame import LocalFrame
from foldbindrl.pose.rigid_body_sampler import PoseGridConfig
from foldbindrl.pose.scaffold_reference_frame import HHHScaffoldReferenceFrameBuilder
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrame
from foldbindrl.topology.base import SecondaryStructureSegment, TopologyParseResult
from foldbindrl.topology.dssp import DsspAnnotation, DsspResidue


def _write_scaffold(path: Path) -> None:
    coordinates = (
        (3.0, 0.0, -2.0), (3.0, 0.0, 0.0), (3.0, 0.0, 2.0),
        (-1.5, 2.598, -2.0), (-1.5, 2.598, 0.0), (-1.5, 2.598, 2.0),
        (-1.5, -2.598, -2.0), (-1.5, -2.598, 0.0), (-1.5, -2.598, 2.0),
    )
    lines = [
        f"ATOM  {index:5d}  CA  ALA A{index:4d}    {x:8.3f}{y:8.3f}{z:8.3f}  1.00 20.00           C"
        for index, (x, y, z) in enumerate(coordinates, start=1)
    ]
    path.write_text("\n".join(lines) + "\nTER\nEND\n", encoding="ascii")


def _inputs(tmp_path: Path):
    path = tmp_path / "hhh.pdb"
    _write_scaffold(path)
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    records = tuple(
        DsspResidue(index - 1, "A", index, "", "A", "H", 0.2, -60.0, -40.0)
        for index in range(1, 10)
    )
    annotation = DsspAnnotation(path, digest, 0, tmp_path / "mkdssp", "fixture", records, "a" * 64)
    helices = tuple(SecondaryStructureSegment("HELIX", start, start + 3) for start in (0, 3, 6))
    topology = TopologyParseResult("HHH", 9, helices, (), (), tuple(
        f"HELIX_{index // 3 + 1}" for index in range(9)
    ), "b" * 64)
    return StructureLoader().load(path), annotation, topology


def _target() -> TargetSurfaceFrame:
    frame = LocalFrame(
        Vector3(0.0, 0.0, 0.0),
        Vector3(1.0, 0.0, 0.0),
        Vector3(0.0, 1.0, 0.0),
        Vector3(0.0, 0.0, 1.0),
    )
    return TargetSurfaceFrame("A", (), frame, Vector3(0.0, 0.0, -5.0), 1.0, 2.0, "c" * 64, "d" * 64)


def test_three_hhh_faces_are_deterministic(tmp_path: Path) -> None:
    loaded, annotation, topology = _inputs(tmp_path)
    builder = HHHScaffoldReferenceFrameBuilder()
    first = builder.build(loaded, chain_id="A", annotation=annotation, topology=topology)
    second = builder.build(loaded, chain_id="A", annotation=annotation, topology=topology)
    assert first == second
    assert [item.face_id for item in first] == ["HHH_FACE_1", "HHH_FACE_2", "HHH_FACE_3"]
    assert all(len(item.frame_fingerprint) == 64 for item in first)


def test_base_placement_opposes_normals_and_uses_requested_gap(tmp_path: Path) -> None:
    loaded, annotation, topology = _inputs(tmp_path)
    face = HHHScaffoldReferenceFrameBuilder().build(
        loaded, chain_id="A", annotation=annotation, topology=topology
    )[0]
    placement = BasePlacementBuilder(BasePlacementConfig(interface_separation=8.0)).build(face, _target())
    placed_origin = placement.transform.apply_position(face.frame.origin)
    placed_normal = placement.transform.apply_direction(face.frame.z_axis)
    assert placed_origin.distance_to(Vector3(0.0, 0.0, 8.0)) < 1e-12
    assert placed_normal.distance_to(Vector3(0.0, 0.0, -1.0)) < 1e-12


def test_frame_aware_grid_pivots_at_face_center(tmp_path: Path) -> None:
    loaded, annotation, topology = _inputs(tmp_path)
    face = HHHScaffoldReferenceFrameBuilder().build(
        loaded, chain_id="A", annotation=annotation, topology=topology
    )[0]
    placement = BasePlacementBuilder().build(face, _target())
    sampler = FrameAwarePoseSampler(PoseGridConfig(
        normal_offsets=(0.0,), tilt_x_degrees=(0.0,), tilt_y_degrees=(0.0,),
        axial_rotations_degrees=(0.0, 90.0),
    ))
    poses = sampler.sample(placement)
    assert len(poses) == 2
    for pose in poses:
        assert pose.transform.apply_position(face.frame.origin).distance_to(
            placement.destination_frame.origin
        ) < 1e-12
PY

    cat >"$payload/docs/architecture/hhh_scaffold_base_placement.md" <<'MD'
# HHH Scaffold Face Frames and Base Placement

Stage 6C enumerates all three HHH helices as candidate binding faces. It does not guess one final interface before
interaction matching and clash evaluation are available.

```text
real scaffold PDB + DSSP HHH topology
                 |
                 v
      three ScaffoldFaceFrame objects
      x = N-to-C helix tangent
      z = bundle-centroid-to-helix outward normal
      y = z cross x
                 |
                 +---- target TargetSurfaceFrame
                 |          scaffold z -> -target z
                 v
          three BasePlacement objects
                 |
                 v
      FrameAwarePoseSampler (108 per face)
```

The source face origin is mapped to `target_origin + target_normal * interface_separation`. Perturbations are inserted
between the destination and source frames, so rotation occurs around the binding-face center rather than the original PDB
origin. The default 8 angstrom separation is a coarse starting value, not a clash-free or energetically optimized distance.

Stage 6D must calculate receptor-scaffold backbone clashes and orientation gates before any pose is admitted.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=156\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 156
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_6C_STATUS=FAIL\nRC=157\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 157
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_hhh_base_placement.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_6C_STATUS=FAIL\nRC=158\nTEST_RC=%s\nREASON=BASE_PLACEMENT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 158
    fi

    printf 'STAGE_6C_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nHHH_FACE_FRAMES_READY=true\nBASE_PLACEMENT_READY=true\nFRAME_AWARE_POSE_GRID_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_6c_main "$@"
STAGE_6C_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_6C_RC"
fi
return "$STAGE_6C_RC"
