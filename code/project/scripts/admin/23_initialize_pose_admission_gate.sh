#!/usr/bin/env bash
# FoldBindRL_next Stage 6D: Backbone Clash + Orientation Admission Gate
#
# 对多个 interface-separation shells 的 HHH 位姿执行：
#   - scaffold backbone vs receptor heavy-atom 硬碰撞检测；
#   - 结合面方向与受体外侧半空间检查；
#   - 粗接触数量检查；
# 输出可审计的准入决定，不计算能量，也不进行最终排序。

stage_6d_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_6d}"
    local log_file="${log_root}/23_initialize_pose_admission_gate.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0 rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_6D_STATUS=FAIL\nRC=160\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 160
    }
    : >"$log_file"
    printf '[INFO] project=%s\n[INFO] python=%s\n' "$project" "$python_bin" >>"$log_file"
    date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ' >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=161\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 161
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=162\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 162
    fi
    if [ ! -f "$project/src/foldbindrl/pose/base_placement.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/scaffold_reference_frame.py" ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=163\nREASON=STAGE_6C_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 163
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.pose.base_placement import FrameAwarePoseSampler; from foldbindrl.input.target_registry import TargetRegistryLoader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=164\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 164
    fi

    mkdir -p \
        "$payload/src/foldbindrl/pose" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/pose" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=165
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/pose/spatial_clash.py" <<'PY'
"""Dependency-light spatial hash for scaffold-backbone versus receptor-heavy-atom checks."""

from __future__ import annotations

import math
from dataclasses import dataclass

from foldbindrl.input.structure_loader import LoadedStructure
from foldbindrl.interaction_field.geometry import Vector3


class SpatialClashError(ValueError):
    """Atom extraction or spatial-index configuration is invalid."""


@dataclass(frozen=True, slots=True)
class SpatialClashMetrics:
    minimum_distance: float
    hard_clash_pair_count: int
    contacting_scaffold_atom_count: int
    scaffold_atom_count: int
    receptor_atom_count: int


def extract_atom_positions(
    structure: LoadedStructure,
    *,
    chain_id: str,
    atom_names: frozenset[str] | None = None,
    heavy_only: bool = True,
) -> tuple[Vector3, ...]:
    if chain_id not in structure.chain_ids:
        raise SpatialClashError(f"chain not found for atom extraction: {chain_id!r}")
    result: list[Vector3] = []
    for atom in structure.first_model[chain_id].get_atoms():
        name = str(atom.name).strip().upper()
        element = str(getattr(atom, "element", "")).strip().upper()
        if atom_names is not None and name not in atom_names:
            continue
        if heavy_only and (element == "H" or (not element and name.startswith("H"))):
            continue
        coordinate = atom.coord
        result.append(Vector3(*(float(value) for value in coordinate)))
    if not result:
        raise SpatialClashError(f"no eligible atoms found in chain {chain_id!r}")
    return tuple(result)


class SpatialAtomIndex:
    """Uniform-grid neighbor index; deterministic and sufficient for coarse admission."""

    def __init__(self, positions: tuple[Vector3, ...], *, cell_size: float) -> None:
        if not positions:
            raise SpatialClashError("receptor atom index must not be empty")
        if cell_size <= 0.0 or not math.isfinite(cell_size):
            raise SpatialClashError("cell_size must be positive and finite")
        self.positions = positions
        self.cell_size = cell_size
        cells: dict[tuple[int, int, int], list[Vector3]] = {}
        for point in positions:
            cells.setdefault(self._key(point), []).append(point)
        self._cells = {key: tuple(values) for key, values in cells.items()}

    def _key(self, point: Vector3) -> tuple[int, int, int]:
        return tuple(math.floor(value / self.cell_size) for value in point.as_tuple())  # type: ignore[return-value]

    def neighbors(self, point: Vector3, radius: float) -> tuple[Vector3, ...]:
        if radius <= 0.0:
            raise SpatialClashError("query radius must be positive")
        center = self._key(point)
        reach = math.ceil(radius / self.cell_size)
        result: list[Vector3] = []
        for x in range(center[0] - reach, center[0] + reach + 1):
            for y in range(center[1] - reach, center[1] + reach + 1):
                for z in range(center[2] - reach, center[2] + reach + 1):
                    result.extend(self._cells.get((x, y, z), ()))
        return tuple(result)

    def measure(
        self,
        scaffold_positions: tuple[Vector3, ...],
        *,
        hard_clash_distance: float,
        contact_distance: float,
    ) -> SpatialClashMetrics:
        if not scaffold_positions:
            raise SpatialClashError("scaffold positions must not be empty")
        if not 0.0 < hard_clash_distance < contact_distance:
            raise SpatialClashError("require 0 < hard_clash_distance < contact_distance")
        minimum = math.inf
        hard_pairs = 0
        contacting_atoms = 0
        for scaffold_atom in scaffold_positions:
            atom_contact = False
            for receptor_atom in self.neighbors(scaffold_atom, contact_distance):
                distance = scaffold_atom.distance_to(receptor_atom)
                minimum = min(minimum, distance)
                if distance < hard_clash_distance:
                    hard_pairs += 1
                if distance <= contact_distance:
                    atom_contact = True
            contacting_atoms += int(atom_contact)
        if math.isinf(minimum):
            minimum = min(
                scaffold_atom.distance_to(receptor_atom)
                for scaffold_atom in scaffold_positions
                for receptor_atom in self.positions
            )
        return SpatialClashMetrics(
            minimum_distance=minimum,
            hard_clash_pair_count=hard_pairs,
            contacting_scaffold_atom_count=contacting_atoms,
            scaffold_atom_count=len(scaffold_positions),
            receptor_atom_count=len(self.positions),
        )
PY

    cat >"$payload/src/foldbindrl/pose/pose_admission.py" <<'PY'
"""Hard geometric admission gate for placed scaffold poses."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from foldbindrl.interaction_field.geometry import Vector3

from .local_frame import LocalFrame
from .rigid_transform import RigidTransform
from .spatial_clash import SpatialAtomIndex, SpatialClashMetrics


@dataclass(frozen=True, slots=True)
class PoseAdmissionConfig:
    hard_clash_distance: float = 2.0
    contact_distance: float = 8.0
    minimum_contacting_scaffold_atoms: int = 5
    maximum_normal_angle_degrees: float = 25.0
    minimum_face_center_separation: float = 4.0
    maximum_face_center_separation: float = 25.0

    def __post_init__(self) -> None:
        if not 0.0 < self.hard_clash_distance < self.contact_distance:
            raise ValueError("require 0 < hard_clash_distance < contact_distance")
        if self.minimum_contacting_scaffold_atoms < 1:
            raise ValueError("minimum_contacting_scaffold_atoms must be positive")
        if not 0.0 < self.maximum_normal_angle_degrees < 90.0:
            raise ValueError("maximum_normal_angle_degrees must be in (0, 90)")
        if not 0.0 < self.minimum_face_center_separation < self.maximum_face_center_separation:
            raise ValueError("invalid face-center separation range")


@dataclass(frozen=True, slots=True)
class PoseAdmissionDecision:
    pose_id: str
    accepted: bool
    rejection_reasons: tuple[str, ...]
    clash_metrics: SpatialClashMetrics
    normal_angle_degrees: float
    face_center_separation: float
    decision_fingerprint: str


class PoseAdmissionGate:
    """Reject impossible geometry; acceptance is not an affinity or final-quality claim."""

    def __init__(
        self,
        receptor_index: SpatialAtomIndex,
        config: PoseAdmissionConfig | None = None,
    ) -> None:
        self.receptor_index = receptor_index
        self.config = config or PoseAdmissionConfig()

    def evaluate(
        self,
        *,
        pose_id: str,
        transform: RigidTransform,
        scaffold_backbone_positions: tuple[Vector3, ...],
        scaffold_face_origin: Vector3,
        scaffold_face_outward: Vector3,
        target_frame: LocalFrame,
    ) -> PoseAdmissionDecision:
        placed_atoms = tuple(transform.apply_position(point) for point in scaffold_backbone_positions)
        metrics = self.receptor_index.measure(
            placed_atoms,
            hard_clash_distance=self.config.hard_clash_distance,
            contact_distance=self.config.contact_distance,
        )
        placed_origin = transform.apply_position(scaffold_face_origin)
        placed_outward = transform.apply_direction(scaffold_face_outward)
        desired_outward = target_frame.z_axis.scale(-1.0)
        angle = placed_outward.angle_degrees(desired_outward)
        separation = (placed_origin - target_frame.origin).dot(target_frame.z_axis)
        reasons: list[str] = []
        if metrics.hard_clash_pair_count:
            reasons.append("HARD_BACKBONE_CLASH")
        if angle > self.config.maximum_normal_angle_degrees:
            reasons.append("ORIENTATION_OUT_OF_RANGE")
        if not (
            self.config.minimum_face_center_separation
            <= separation
            <= self.config.maximum_face_center_separation
        ):
            reasons.append("FACE_CENTER_SEPARATION_OUT_OF_RANGE")
        if metrics.contacting_scaffold_atom_count < self.config.minimum_contacting_scaffold_atoms:
            reasons.append("INSUFFICIENT_COARSE_CONTACT")
        document = {
            "contract": "pose-admission-decision-v1",
            "pose_id": pose_id,
            "config": {
                name: getattr(self.config, name) for name in self.config.__dataclass_fields__
            },
            "minimum_distance": metrics.minimum_distance,
            "hard_clash_pair_count": metrics.hard_clash_pair_count,
            "contacting_scaffold_atom_count": metrics.contacting_scaffold_atom_count,
            "normal_angle_degrees": angle,
            "face_center_separation": separation,
            "rejection_reasons": reasons,
        }
        fingerprint = hashlib.sha256(
            json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        ).hexdigest()
        return PoseAdmissionDecision(
            pose_id=pose_id,
            accepted=not reasons,
            rejection_reasons=tuple(reasons),
            clash_metrics=metrics,
            normal_angle_degrees=angle,
            face_center_separation=separation,
            decision_fingerprint=fingerprint,
        )
PY

    cat >"$payload/scripts/diagnostics/smoke_pose_admission_gate.py" <<'PY'
#!/usr/bin/env python3
"""Scan separation shells and run hard geometry admission on real HHH/target poses."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.base_placement import BasePlacementBuilder, BasePlacementConfig, FrameAwarePoseSampler
from foldbindrl.pose.pose_admission import PoseAdmissionGate
from foldbindrl.pose.scaffold_reference_frame import HHHScaffoldReferenceFrameBuilder
from foldbindrl.pose.spatial_clash import SpatialAtomIndex, extract_atom_positions
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


DEFAULT_SEPARATIONS = (8.0, 10.0, 12.0, 14.0, 16.0, 18.0, 20.0, 22.0)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--separation", action="append", type=float)
    args = parser.parse_args(argv)
    try:
        separations = tuple(sorted(set(args.separation or DEFAULT_SEPARATIONS)))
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
        scaffold_backbone = extract_atom_positions(
            scaffold, chain_id=args.chain, atom_names=frozenset({"N", "CA", "C", "O"})
        )
        receptor_heavy = extract_atom_positions(
            target_resource.loaded_structure, chain_id=target_resource.patch.chain_id
        )
        gate = PoseAdmissionGate(SpatialAtomIndex(receptor_heavy, cell_size=8.0))
        sampler = FrameAwarePoseSampler()
        rejection_counts: Counter[str] = Counter()
        per_shell: dict[str, dict[str, object]] = {}
        per_face: dict[str, dict[str, int]] = {
            face.face_id: {"candidate_count": 0, "accepted_count": 0} for face in faces
        }
        accepted_ids: list[str] = []
        decision_fingerprints: list[str] = []
        candidate_count = 0
        minimum_observed_distance = float("inf")
        maximum_observed_distance = 0.0
        for separation in separations:
            placements = BasePlacementBuilder(BasePlacementConfig(
                interface_separation=separation
            )).build_all(faces, target_surface)
            shell_candidates = 0
            shell_accepted = 0
            for face, placement in zip(faces, placements, strict=True):
                for pose in sampler.sample(placement):
                    decision = gate.evaluate(
                        pose_id=pose.pose_id,
                        transform=pose.transform,
                        scaffold_backbone_positions=scaffold_backbone,
                        scaffold_face_origin=face.frame.origin,
                        scaffold_face_outward=face.frame.z_axis,
                        target_frame=target_surface.frame,
                    )
                    candidate_count += 1
                    shell_candidates += 1
                    per_face[face.face_id]["candidate_count"] += 1
                    decision_fingerprints.append(decision.decision_fingerprint)
                    minimum_observed_distance = min(
                        minimum_observed_distance, decision.clash_metrics.minimum_distance
                    )
                    maximum_observed_distance = max(
                        maximum_observed_distance, decision.clash_metrics.minimum_distance
                    )
                    if decision.accepted:
                        shell_accepted += 1
                        per_face[face.face_id]["accepted_count"] += 1
                        accepted_ids.append(pose.pose_id)
                    else:
                        rejection_counts.update(decision.rejection_reasons)
            per_shell[f"{separation:.1f}"] = {
                "candidate_count": shell_candidates,
                "accepted_count": shell_accepted,
                "rejected_count": shell_candidates - shell_accepted,
            }
        if not accepted_ids:
            raise ValueError("separation scan produced no admitted poses")
        if not rejection_counts["HARD_BACKBONE_CLASH"]:
            raise ValueError("smoke scan did not exercise the hard-clash rejection path")
        inventory = hashlib.sha256("\n".join(sorted(decision_fingerprints)).encode("ascii")).hexdigest()
        print(json.dumps({
            "status": "PASS",
            "target_id": target_resource.target_id,
            "scaffold": str(scaffold.source_path),
            "chain": args.chain,
            "separation_shells": list(separations),
            "face_count": len(faces),
            "pose_count_per_face_per_shell": 108,
            "candidate_count": candidate_count,
            "accepted_count": len(accepted_ids),
            "rejected_count": candidate_count - len(accepted_ids),
            "acceptance_fraction": len(accepted_ids) / candidate_count,
            "per_shell": per_shell,
            "per_face": per_face,
            "rejection_reason_counts": dict(sorted(rejection_counts.items())),
            "minimum_observed_backbone_heavy_distance": minimum_observed_distance,
            "maximum_observed_backbone_heavy_distance": maximum_observed_distance,
            "first_admitted_pose_ids": sorted(accepted_ids)[:12],
            "decision_inventory_sha256": inventory,
            "target_frame_fingerprint": target_surface.frame_fingerprint,
            "topology_fingerprint": topology.fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/pose/test_pose_admission_gate.py" <<'PY'
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.local_frame import LocalFrame
from foldbindrl.pose.pose_admission import PoseAdmissionGate, PoseAdmissionConfig
from foldbindrl.pose.rigid_transform import RigidTransform
from foldbindrl.pose.spatial_clash import SpatialAtomIndex


TARGET = LocalFrame(
    Vector3(0.0, 0.0, 0.0),
    Vector3(1.0, 0.0, 0.0),
    Vector3(0.0, -1.0, 0.0),
    Vector3(0.0, 0.0, -1.0),
)


def _gate() -> PoseAdmissionGate:
    receptor = (Vector3(0.0, 0.0, 0.0), Vector3(0.0, 1.0, 0.0))
    return PoseAdmissionGate(SpatialAtomIndex(receptor, cell_size=8.0), PoseAdmissionConfig(
        minimum_contacting_scaffold_atoms=1,
        minimum_face_center_separation=1.0,
        maximum_face_center_separation=10.0,
    ))


def test_hard_clash_is_rejected() -> None:
    decision = _gate().evaluate(
        pose_id="clash",
        transform=RigidTransform.identity(),
        scaffold_backbone_positions=(Vector3(1.0, 0.0, 0.0),),
        scaffold_face_origin=Vector3(0.0, 0.0, -5.0),
        scaffold_face_outward=Vector3(0.0, 0.0, 1.0),
        target_frame=TARGET,
    )
    assert not decision.accepted
    assert "HARD_BACKBONE_CLASH" in decision.rejection_reasons


def test_nonclashing_contact_is_accepted_and_deterministic() -> None:
    arguments = dict(
        pose_id="accepted",
        transform=RigidTransform.identity(),
        scaffold_backbone_positions=(Vector3(3.0, 0.0, 0.0),),
        scaffold_face_origin=Vector3(0.0, 0.0, -5.0),
        scaffold_face_outward=Vector3(0.0, 0.0, 1.0),
        target_frame=TARGET,
    )
    first = _gate().evaluate(**arguments)
    second = _gate().evaluate(**arguments)
    assert first == second
    assert first.accepted
    assert len(first.decision_fingerprint) == 64


def test_insufficient_contact_is_rejected() -> None:
    decision = _gate().evaluate(
        pose_id="far",
        transform=RigidTransform.identity(),
        scaffold_backbone_positions=(Vector3(30.0, 0.0, 0.0),),
        scaffold_face_origin=Vector3(0.0, 0.0, -5.0),
        scaffold_face_outward=Vector3(0.0, 0.0, 1.0),
        target_frame=TARGET,
    )
    assert not decision.accepted
    assert "INSUFFICIENT_COARSE_CONTACT" in decision.rejection_reasons
PY

    cat >"$payload/docs/architecture/pose_admission_gate.md" <<'MD'
# Pose Admission Gate

Stage 6D scans explicit interface-separation shells and rejects physically impossible rigid-body poses before expensive
interaction matching.

```text
3 HHH faces x 108 local poses x separation shells
                        |
                        v
 receptor-heavy-atom spatial index
                        |
        +---------------+----------------+
        |               |                |
 hard backbone clash  orientation    coarse contact
   distance < 2 A      <= 25 deg     >= 5 atoms at 8 A
        |               |                |
        +---------------+----------------+
                        |
                        v
           PoseAdmissionDecision + fingerprint
```

`accepted` means only that a pose passed these frozen coarse geometric rules. It does not mean binding, favorable energy,
anchor coverage, sequence compatibility, or final ranking. Stage 7 will match interaction anchors and build the Lx20
opportunity map for admitted poses.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=166\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 166
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=167\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 167
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_pose_admission_gate.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/pose tests/unit/input tests/unit/interaction_field \
                tests/unit/topology tests/unit/scaffold_library tests/unit/runtime tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_6D_STATUS=FAIL\nRC=168\nTEST_RC=%s\nREASON=POSE_ADMISSION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 168
    fi

    printf 'STAGE_6D_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSPATIAL_CLASH_READY=true\nPOSE_ADMISSION_GATE_READY=true\nSEPARATION_SHELL_SCAN_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_6d_main "$@"
STAGE_6D_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_6D_RC"
fi
return "$STAGE_6D_RC"
