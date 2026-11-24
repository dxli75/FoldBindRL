#!/usr/bin/env bash
# FoldBindRL_next Stage 6E-R1: repair pose-id quantization equivalence.
# Controlled migration: only the known v1 or already-repaired v2 module is accepted.

stage_6e_r1_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_6e_r1}"
    local log_file="${log_root}/25_repair_admitted_pose_catalog_quantization.log"
    local module="$project/src/foldbindrl/pose/admission_catalog.py"
    local payload="${log_root}/payload.$$"
    local migration_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root" || {
        printf 'STAGE_6E_R1_STATUS=FAIL\nRC=180\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 180
    }
    : >"$log_file"
    if [ ! -x "$python_bin" ] || [ ! -f "$module" ]; then
        printf 'STAGE_6E_R1_STATUS=FAIL\nRC=181\nREASON=PYTHON_OR_STAGE_6E_MODULE_MISSING\nLOG=%s\n' "$log_file"
        return 181
    fi
    mkdir -p "$payload/tests/unit/pose" "$payload/docs/architecture" || return 182

    cat >"$payload/tests/unit/pose/test_admission_catalog_quantization_repair.py" <<'PY'
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.admission_catalog import (
    AdmittedPoseCatalogBuilder, AdmittedPoseObservation, PoseOrigin,
)
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


def _observation(transform: RigidTransform, separation: float, normal_offset: float):
    return AdmittedPoseObservation(
        pose_id=transform.pose_id(), transform=transform,
        origin=PoseOrigin("HHH_FACE_1", separation, normal_offset, 0.0, 0.0, 0.0),
        scaffold_frame_fingerprint="a" * 64,
        decision_fingerprint=f"{int(separation):064x}",
        minimum_distance=3.0, contacting_scaffold_atom_count=10,
    )


def test_pose_id_equivalent_float_noise_merges_to_canonical_transform() -> None:
    exact = RigidTransform.identity()
    noisy = RigidTransform(Matrix3.identity(), Vector3(4e-13, 0.0, 0.0))
    assert exact != noisy
    assert exact.pose_id() == noisy.pose_id()
    catalog = AdmittedPoseCatalogBuilder().build(
        (_observation(exact, 10.0, -1.0), _observation(noisy, 12.0, 1.0)),
        target_id="pdl1", scaffold_sha256="b" * 64,
        target_frame_fingerprint="c" * 64, topology_fingerprint="d" * 64,
        separation_shells=(10.0, 12.0), raw_candidate_count=20,
    )
    assert catalog.accepted_decision_count == 2
    assert catalog.unique_admitted_pose_count == 1
    assert catalog.duplicate_accepted_decision_count == 1
    assert catalog.records[0].transform == RigidTransform.identity()
    assert len(catalog.records[0].origins) == 2
PY

    cat >"$payload/docs/architecture/admitted_pose_catalog_quantization_repair.md" <<'MD'
# Admission Catalog Quantization Repair

`RigidTransform.pose_id()` defines identity after rounding rotation and translation values to 12 decimal places. Stage 6E
v1 grouped observations by that ID but compared the original floating-point transforms with exact dataclass equality. Two
mathematically equivalent sampling paths could therefore share a pose ID while differing at about 1e-15 and be falsely
reported as a hash collision.

Stage 6E-R1 canonicalizes every grouped transform to the same 12-decimal representation before equality checking and
storage. A genuine collision after canonicalization is still rejected. The repair does not weaken pose identity; it makes
validation and serialization obey the already-frozen pose-ID contract.
MD

    "$python_bin" - "$module" "$log_root" >>"$log_file" 2>&1 <<'PY'
from __future__ import annotations

import hashlib
import importlib.util
import os
import py_compile
import shutil
import sys
from pathlib import Path

module = Path(sys.argv[1]).resolve()
log_root = Path(sys.argv[2]).resolve()
v1_sha = "c472095603da6efd7008fdea2021dc838097472086ac0752eb148a12dc3b5d2c"
v2_sha = "345e913bdf152295b01c0977f92d41705cd8c3c01c5daab44e7a4a668a9017a8"
observed = hashlib.sha256(module.read_bytes()).hexdigest()
print(f"OBSERVED_MODULE_SHA256={observed}")
if observed not in {v1_sha, v2_sha}:
    raise SystemExit("REFUSING_UNKNOWN_ADMISSION_CATALOG_CONTENT")
if observed == v2_sha:
    print("MIGRATION=ALREADY_REPAIRED")
    raise SystemExit(0)

source = module.read_text(encoding="utf-8")
old_import = "from .rigid_transform import RigidTransform"
new_import = (
    "from foldbindrl.interaction_field.geometry import Vector3\n\n"
    "from .rigid_transform import Matrix3, RigidTransform"
)
canonical_function = '''def _canonical_transform(transform: RigidTransform) -> RigidTransform:
    """Use the same 12-decimal contract as RigidTransform.pose_id()."""
    return RigidTransform(
        rotation=Matrix3(tuple(
            tuple(round(value, 12) for value in row) for row in transform.rotation.rows
        )),  # type: ignore[arg-type]
        translation=Vector3(*(
            round(value, 12) for value in transform.translation.as_tuple()
        )),
    )
'''
old_builder = '''            transform = values[0].transform
            if any(value.transform != transform for value in values[1:]):'''
new_builder = '''            transform = _canonical_transform(values[0].transform)
            if transform.pose_id() != pose_id or any(
                _canonical_transform(value.transform) != transform for value in values[1:]
            ):'''
if source.count(old_import) != 1 or source.count(old_builder) != 1:
    raise SystemExit("V1_PATCH_ANCHOR_COUNT_INVALID")
source = source.replace(old_import, new_import)
source = source.replace(
    "class AdmittedPoseCatalogBuilder:",
    canonical_function + "\n\nclass AdmittedPoseCatalogBuilder:",
)
source = source.replace(old_builder, new_builder)
candidate = source.encode("utf-8")
candidate_sha = hashlib.sha256(candidate).hexdigest()
print(f"CANDIDATE_MODULE_SHA256={candidate_sha}")
if candidate_sha != v2_sha:
    raise SystemExit("V2_CANDIDATE_SHA256_MISMATCH")

backup = log_root / "admission_catalog.py.v1.backup"
shutil.copy2(module, backup)
temporary = module.with_name(f".{module.name}.{os.getpid()}.tmp")
temporary.write_bytes(candidate)
py_compile.compile(str(temporary), doraise=True)
os.chmod(temporary, module.stat().st_mode)
os.replace(temporary, module)
if hashlib.sha256(module.read_bytes()).hexdigest() != v2_sha:
    shutil.copy2(backup, module)
    raise SystemExit("POST_REPLACE_SHA256_MISMATCH_ROLLED_BACK")
print(f"BACKUP={backup}")
print("MIGRATION=REPAIRED_TO_V2")
PY
    migration_rc=$?
    if [ "$migration_rc" -ne 0 ]; then
        printf 'STAGE_6E_R1_STATUS=FAIL\nRC=183\nREASON=CONTROLLED_MIGRATION_FAILED\nMIGRATION_RC=%s\nLOG=%s\n' \
            "$migration_rc" "$log_file"
        return 183
    fi

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_6E_R1_STATUS=FAIL\nRC=184\nREASON=EXISTING_FILE_CONFLICT\nLOG=%s\n' "$log_file"
        return 184
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_6E_R1_STATUS=FAIL\nRC=185\nREASON=REPAIR_SUPPORT_FILE_INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 185
    fi

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/pose tests/unit/input tests/unit/interaction_field \
                tests/unit/topology tests/unit/scaffold_library tests/unit/runtime tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_6E_R1_STATUS=FAIL\nRC=186\nTEST_RC=%s\nREASON=REPAIR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 186
    fi

    printf 'STAGE_6E_R1_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPOSE_ID_QUANTIZATION_REPAIRED=true\nCANONICAL_TRANSFORM_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_6e_r1_main "$@"
STAGE_6E_R1_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_6E_R1_RC"
fi
return "$STAGE_6E_R1_RC"
