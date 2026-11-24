#!/usr/bin/env bash
# FoldBindRL_next Stage 6E: Deduplicated Admitted Pose Catalog
#
# 将跨 separation shell 重复出现的已准入刚体变换按 pose_id 合并，保存全部来源记录，
# 并写入 content-addressed cache，作为后续 interaction-anchor matching 的唯一输入目录。

stage_6e_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_6e}"
    local log_file="${log_root}/24_initialize_admitted_pose_catalog.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0 rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_6E_STATUS=FAIL\nRC=170\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 170
    }
    : >"$log_file"
    printf '[INFO] project=%s\n[INFO] python=%s\n' "$project" "$python_bin" >>"$log_file"
    date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ' >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=171\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 171
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=172\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 172
    fi
    if [ ! -f "$project/src/foldbindrl/pose/pose_admission.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/base_placement.py" ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=173\nREASON=STAGE_6C_OR_6D_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 173
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.pose.pose_admission import PoseAdmissionGate; from foldbindrl.pose.base_placement import FrameAwarePoseSampler' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=174\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 174
    fi

    mkdir -p \
        "$payload/src/foldbindrl/pose" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/pose" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=175
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/pose/admission_catalog.py" <<'PY'
"""Canonical deduplication and content-addressed storage for admitted rigid-body poses."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from .rigid_transform import RigidTransform


class AdmissionCatalogError(ValueError):
    """Admitted observations are inconsistent or cannot be stored safely."""


@dataclass(frozen=True, order=True, slots=True)
class PoseOrigin:
    face_id: str
    separation: float
    normal_offset: float
    tilt_x_degrees: float
    tilt_y_degrees: float
    axial_rotation_degrees: float


@dataclass(frozen=True, slots=True)
class AdmittedPoseObservation:
    pose_id: str
    transform: RigidTransform
    origin: PoseOrigin
    scaffold_frame_fingerprint: str
    decision_fingerprint: str
    minimum_distance: float
    contacting_scaffold_atom_count: int

    def __post_init__(self) -> None:
        if self.transform.pose_id() != self.pose_id:
            raise AdmissionCatalogError("observation pose_id does not match its transform")
        if self.minimum_distance < 0.0 or self.contacting_scaffold_atom_count < 0:
            raise AdmissionCatalogError("observation geometry metrics must be non-negative")


@dataclass(frozen=True, slots=True)
class AdmittedPoseRecord:
    pose_id: str
    transform: RigidTransform
    origins: tuple[PoseOrigin, ...]
    scaffold_frame_fingerprints: tuple[str, ...]
    decision_fingerprints: tuple[str, ...]
    minimum_distance: float
    maximum_contacting_scaffold_atom_count: int


@dataclass(frozen=True, slots=True)
class AdmittedPoseCatalog:
    target_id: str
    scaffold_sha256: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    separation_shells: tuple[float, ...]
    raw_candidate_count: int
    accepted_decision_count: int
    records: tuple[AdmittedPoseRecord, ...]
    catalog_fingerprint: str

    @property
    def unique_admitted_pose_count(self) -> int:
        return len(self.records)

    @property
    def duplicate_accepted_decision_count(self) -> int:
        return self.accepted_decision_count - self.unique_admitted_pose_count

    def to_document(self) -> dict[str, object]:
        return {
            "contract": "admitted-pose-catalog-v1",
            "target_id": self.target_id,
            "scaffold_sha256": self.scaffold_sha256,
            "target_frame_fingerprint": self.target_frame_fingerprint,
            "topology_fingerprint": self.topology_fingerprint,
            "separation_shells": list(self.separation_shells),
            "raw_candidate_count": self.raw_candidate_count,
            "accepted_decision_count": self.accepted_decision_count,
            "unique_admitted_pose_count": self.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": self.duplicate_accepted_decision_count,
            "catalog_fingerprint": self.catalog_fingerprint,
            "poses": [
                {
                    "pose_id": record.pose_id,
                    "rotation": [list(row) for row in record.transform.rotation.rows],
                    "translation": list(record.transform.translation.as_tuple()),
                    "origins": [
                        {
                            "face_id": origin.face_id,
                            "separation": origin.separation,
                            "normal_offset": origin.normal_offset,
                            "tilt_x_degrees": origin.tilt_x_degrees,
                            "tilt_y_degrees": origin.tilt_y_degrees,
                            "axial_rotation_degrees": origin.axial_rotation_degrees,
                        }
                        for origin in record.origins
                    ],
                    "scaffold_frame_fingerprints": list(record.scaffold_frame_fingerprints),
                    "decision_fingerprints": list(record.decision_fingerprints),
                    "minimum_distance": record.minimum_distance,
                    "maximum_contacting_scaffold_atom_count": (
                        record.maximum_contacting_scaffold_atom_count
                    ),
                }
                for record in self.records
            ],
        }


def _canonical_bytes(document: dict[str, object]) -> bytes:
    return json.dumps(
        document, sort_keys=True, separators=(",", ":"), allow_nan=False
    ).encode("utf-8")


class AdmittedPoseCatalogBuilder:
    def build(
        self,
        observations: tuple[AdmittedPoseObservation, ...],
        *,
        target_id: str,
        scaffold_sha256: str,
        target_frame_fingerprint: str,
        topology_fingerprint: str,
        separation_shells: tuple[float, ...],
        raw_candidate_count: int,
    ) -> AdmittedPoseCatalog:
        if not observations:
            raise AdmissionCatalogError("cannot build an empty admitted-pose catalog")
        if raw_candidate_count < len(observations):
            raise AdmissionCatalogError("raw candidate count is smaller than accepted decisions")
        grouped: dict[str, list[AdmittedPoseObservation]] = {}
        for observation in observations:
            grouped.setdefault(observation.pose_id, []).append(observation)
        records: list[AdmittedPoseRecord] = []
        for pose_id in sorted(grouped):
            values = grouped[pose_id]
            transform = values[0].transform
            if any(value.transform != transform for value in values[1:]):
                raise AdmissionCatalogError(f"pose_id collision with unequal transforms: {pose_id}")
            records.append(AdmittedPoseRecord(
                pose_id=pose_id,
                transform=transform,
                origins=tuple(sorted({value.origin for value in values})),
                scaffold_frame_fingerprints=tuple(sorted({
                    value.scaffold_frame_fingerprint for value in values
                })),
                decision_fingerprints=tuple(sorted({
                    value.decision_fingerprint for value in values
                })),
                minimum_distance=min(value.minimum_distance for value in values),
                maximum_contacting_scaffold_atom_count=max(
                    value.contacting_scaffold_atom_count for value in values
                ),
            ))
        core = {
            "contract": "admitted-pose-catalog-v1",
            "target_id": target_id,
            "scaffold_sha256": scaffold_sha256,
            "target_frame_fingerprint": target_frame_fingerprint,
            "topology_fingerprint": topology_fingerprint,
            "separation_shells": list(sorted(set(separation_shells))),
            "raw_candidate_count": raw_candidate_count,
            "accepted_decision_count": len(observations),
            "pose_ids": [record.pose_id for record in records],
            "origin_counts": [len(record.origins) for record in records],
        }
        fingerprint = hashlib.sha256(_canonical_bytes(core)).hexdigest()
        return AdmittedPoseCatalog(
            target_id=target_id,
            scaffold_sha256=scaffold_sha256,
            target_frame_fingerprint=target_frame_fingerprint,
            topology_fingerprint=topology_fingerprint,
            separation_shells=tuple(sorted(set(separation_shells))),
            raw_candidate_count=raw_candidate_count,
            accepted_decision_count=len(observations),
            records=tuple(records),
            catalog_fingerprint=fingerprint,
        )


@dataclass(frozen=True, slots=True)
class StoredAdmissionCatalog:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class AdmissionCatalogStore:
    """Write immutable catalog JSON using an exclusive content-addressed publication step."""

    def __init__(self, project_root: str | Path) -> None:
        self.cache_root = Path(project_root).resolve() / "cache" / "pose_admission_catalogs"

    def write(self, catalog: AdmittedPoseCatalog) -> StoredAdmissionCatalog:
        payload = _canonical_bytes(catalog.to_document())
        artifact_hash = hashlib.sha256(payload).hexdigest()
        self.cache_root.mkdir(parents=True, exist_ok=True)
        destination = self.cache_root / f"{artifact_hash}.json"
        temporary = self.cache_root / f".{artifact_hash}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try:
                os.link(temporary, destination)
            except FileExistsError:
                pass
        finally:
            temporary.unlink(missing_ok=True)
        observed = destination.read_bytes()
        verified = hashlib.sha256(observed).hexdigest() == artifact_hash and observed == payload
        if not verified:
            raise AdmissionCatalogError(f"content-addressed roundtrip failed: {destination}")
        return StoredAdmissionCatalog(artifact_hash, destination, True)
PY

    cat >"$payload/scripts/diagnostics/cache_admitted_pose_catalog.py" <<'PY'
#!/usr/bin/env python3
"""Rebuild real admitted poses, deduplicate them, and optionally cache the canonical catalog."""

from __future__ import annotations

import argparse
import json
import sys
from pathlib import Path

from foldbindrl.input import StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.admission_catalog import (
    AdmissionCatalogStore, AdmittedPoseCatalogBuilder, AdmittedPoseObservation, PoseOrigin,
)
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
    parser.add_argument("--write", action="store_true")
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
        backbone = extract_atom_positions(
            scaffold, chain_id=args.chain, atom_names=frozenset({"N", "CA", "C", "O"})
        )
        receptor = extract_atom_positions(
            target_resource.loaded_structure, chain_id=target_resource.patch.chain_id
        )
        gate = PoseAdmissionGate(SpatialAtomIndex(receptor, cell_size=8.0))
        sampler = FrameAwarePoseSampler()
        observations: list[AdmittedPoseObservation] = []
        raw_count = 0
        for separation in separations:
            placements = BasePlacementBuilder(BasePlacementConfig(
                interface_separation=separation
            )).build_all(faces, target_surface)
            for face, placement in zip(faces, placements, strict=True):
                for pose in sampler.sample(placement):
                    raw_count += 1
                    decision = gate.evaluate(
                        pose_id=pose.pose_id,
                        transform=pose.transform,
                        scaffold_backbone_positions=backbone,
                        scaffold_face_origin=face.frame.origin,
                        scaffold_face_outward=face.frame.z_axis,
                        target_frame=target_surface.frame,
                    )
                    if decision.accepted:
                        observations.append(AdmittedPoseObservation(
                            pose_id=pose.pose_id,
                            transform=pose.transform,
                            origin=PoseOrigin(
                                face.face_id, separation, pose.normal_offset,
                                pose.tilt_x_degrees, pose.tilt_y_degrees,
                                pose.axial_rotation_degrees,
                            ),
                            scaffold_frame_fingerprint=face.frame_fingerprint,
                            decision_fingerprint=decision.decision_fingerprint,
                            minimum_distance=decision.clash_metrics.minimum_distance,
                            contacting_scaffold_atom_count=(
                                decision.clash_metrics.contacting_scaffold_atom_count
                            ),
                        ))
        catalog = AdmittedPoseCatalogBuilder().build(
            tuple(observations),
            target_id=target_resource.target_id,
            scaffold_sha256=annotation.structure_sha256,
            target_frame_fingerprint=target_surface.frame_fingerprint,
            topology_fingerprint=topology.fingerprint,
            separation_shells=separations,
            raw_candidate_count=raw_count,
        )
        stored = AdmissionCatalogStore(args.project_root).write(catalog) if args.write else None
        origin_counts = [len(record.origins) for record in catalog.records]
        print(json.dumps({
            "status": "PASS",
            "target_id": catalog.target_id,
            "raw_candidate_count": catalog.raw_candidate_count,
            "accepted_decision_count": catalog.accepted_decision_count,
            "unique_admitted_pose_count": catalog.unique_admitted_pose_count,
            "duplicate_accepted_decision_count": catalog.duplicate_accepted_decision_count,
            "deduplication_fraction": (
                catalog.duplicate_accepted_decision_count / catalog.accepted_decision_count
            ),
            "maximum_origin_count_per_pose": max(origin_counts),
            "multi_origin_pose_count": sum(value > 1 for value in origin_counts),
            "catalog_fingerprint": catalog.catalog_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else False,
            "separation_shells": list(catalog.separation_shells),
            "scaffold_sha256": catalog.scaffold_sha256,
            "target_frame_fingerprint": catalog.target_frame_fingerprint,
            "topology_fingerprint": catalog.topology_fingerprint,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/pose/test_admission_catalog.py" <<'PY'
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.admission_catalog import (
    AdmissionCatalogStore, AdmittedPoseCatalogBuilder, AdmittedPoseObservation, PoseOrigin,
)
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


def _observation(transform: RigidTransform, separation: float, normal: float):
    return AdmittedPoseObservation(
        pose_id=transform.pose_id(), transform=transform,
        origin=PoseOrigin("HHH_FACE_1", separation, normal, 0.0, 0.0, 0.0),
        scaffold_frame_fingerprint="a" * 64,
        decision_fingerprint=f"{int(separation):064x}", minimum_distance=3.0,
        contacting_scaffold_atom_count=10,
    )


def _catalog(observations):
    return AdmittedPoseCatalogBuilder().build(
        tuple(observations), target_id="pdl1", scaffold_sha256="b" * 64,
        target_frame_fingerprint="c" * 64, topology_fingerprint="d" * 64,
        separation_shells=(10.0, 12.0), raw_candidate_count=20,
    )


def test_equal_transforms_merge_origins() -> None:
    transform = RigidTransform.identity()
    catalog = _catalog((_observation(transform, 10.0, -1.0), _observation(transform, 12.0, 1.0)))
    assert catalog.accepted_decision_count == 2
    assert catalog.unique_admitted_pose_count == 1
    assert catalog.duplicate_accepted_decision_count == 1
    assert len(catalog.records[0].origins) == 2


def test_distinct_transforms_remain_distinct() -> None:
    first = RigidTransform.identity()
    second = RigidTransform(Matrix3.identity(), Vector3(1.0, 0.0, 0.0))
    catalog = _catalog((_observation(first, 10.0, 0.0), _observation(second, 12.0, 0.0)))
    assert catalog.unique_admitted_pose_count == 2


def test_content_addressed_store_is_idempotent(tmp_path) -> None:
    catalog = _catalog((_observation(RigidTransform.identity(), 10.0, 0.0),))
    first = AdmissionCatalogStore(tmp_path).write(catalog)
    second = AdmissionCatalogStore(tmp_path).write(catalog)
    assert first == second
    assert first.roundtrip_verified
    assert first.cache_path.read_bytes() == second.cache_path.read_bytes()
PY

    cat >"$payload/docs/architecture/admitted_pose_catalog.md" <<'MD'
# Deduplicated Admitted Pose Catalog

Stage 6E converts admission decisions into the unique pose inventory consumed by expensive downstream stages.

```text
2592 raw candidates -> admitted decisions -> group by rigid-transform pose_id
                                           -> merge shell/grid origins
                                           -> unique AdmittedPoseRecord
                                           -> content-addressed JSON artifact
```

Adjacent separation shells overlap because `separation=10, normal_offset=-1` and
`separation=12, normal_offset=+1` can describe the same physical transform. The catalog preserves both origins but stores
and evaluates that transform only once. A pose ID is accepted only when its transform hashes back to the same ID.

The artifact contains full rotation/translation matrices, target/scaffold/topology fingerprints, geometry metrics, and all
accepted provenance. Stage 7A must consume this unique catalog for interaction-anchor matching.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=176\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 176
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=177\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 177
    fi

    chmod 750 "$project/scripts/diagnostics/cache_admitted_pose_catalog.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/pose tests/unit/input tests/unit/interaction_field \
                tests/unit/topology tests/unit/scaffold_library tests/unit/runtime tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_6E_STATUS=FAIL\nRC=178\nTEST_RC=%s\nREASON=ADMISSION_CATALOG_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 178
    fi

    printf 'STAGE_6E_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPOSE_DEDUPLICATION_READY=true\nADMISSION_CATALOG_READY=true\nCONTENT_ADDRESSED_POSE_CACHE_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_6e_main "$@"
STAGE_6E_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_6E_RC"
fi
return "$STAGE_6E_RC"
