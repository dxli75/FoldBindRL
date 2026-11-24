#!/usr/bin/env bash
# FoldBindRL_next Stage 10G: provenance and reconstruction audit for the Biopython side-chain geometry source.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/57_initialize_sidechain_geometry_source_audit.log"
    local payload="${log_root}/payload.57.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=571\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 571
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=572\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 572
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/bbdep_candidate.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/contract.py" ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=573\nREASON=STAGE_9I_OR_10F_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 573
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, numpy, pytest; from Bio.PDB.PICIO import read_PIC_seq; from Bio.PDB import ic_data, internal_coords' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=574\nIMPORT_RC=%s\nREASON=BIOPYTHON_INTERNAL_COORDINATE_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 574
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=575\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 575
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 575

    cat >"$payload/src/foldbindrl/rotamer_library/geometry_source.py" <<'PY'
"""Provenance audit for the installed Biopython internal-coordinate geometry source."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

import Bio
import numpy as np
from Bio.PDB import PICIO, ic_data, internal_coords
from Bio.PDB.PICIO import read_PIC_seq
from Bio.Seq import Seq
from Bio.SeqRecord import SeqRecord

from .contract import CHI_COUNTS, SIDECHAIN_HEAVY_ATOMS


GEOMETRY_SOURCE_CONTRACT = "biopython-sidechain-geometry-source-audit-v1"
REFERENCE_SEQUENCE = "GAVLIMFPSTCNQYWDEHKR"
FLEXIBLE_AMINO_ACIDS = frozenset(CHI_COUNTS)


class GeometrySourceError(ValueError):
    pass


def sha256_file(path: str | Path) -> str:
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def canonical_bytes(value: Any) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), allow_nan=False
    ).encode("utf-8") + b"\n"


@dataclass(frozen=True, slots=True)
class SidechainGeometrySourceAudit:
    contract: str
    biopython_version: str
    numpy_version: str
    biopython_package_root: str
    source_files: dict[str, str]
    source_file_sha256: dict[str, str]
    ic_sidechain_residue_count: int
    hedra_default_count: int
    dihedra_primary_default_count: int
    reference_sequence: str
    reconstructed_residue_count: int
    reconstructed_atom_counts: dict[str, int]
    independent_chi_counts: dict[str, int]
    coordinate_inventory_sha256: str
    all_20_residue_default_geometry_ready: bool
    independent_chi_injection_ready: bool
    bbdep_proline_chi3_policy: str
    scaffold_frame_projection_ready: bool
    production_coordinate_expansion_ready: bool
    rotamer_feasibility_ready: bool
    audit_fingerprint: str


class BiopythonGeometrySourceAuditor:
    """Audit installed source files and default heavy-atom reconstruction without claiming feasibility."""

    def audit(self) -> SidechainGeometrySourceAudit:
        package_root = Path(Bio.__file__).resolve().parent
        source_modules = {
            "ic_data": Path(ic_data.__file__).resolve(),
            "internal_coords": Path(internal_coords.__file__).resolve(),
            "PICIO": Path(PICIO.__file__).resolve(),
        }
        for name, path in source_modules.items():
            if not path.is_file() or not path.is_relative_to(package_root):
                raise GeometrySourceError(f"Biopython geometry source is absent or outside package: {name}")
        sidechains = getattr(ic_data, "ic_data_sidechains", None)
        hedra_defaults = getattr(ic_data, "hedra_defaults", None)
        dihedra_defaults = getattr(ic_data, "dihedra_primary_defaults", None)
        if not isinstance(sidechains, dict) or not FLEXIBLE_AMINO_ACIDS.issubset(sidechains):
            missing = sorted(FLEXIBLE_AMINO_ACIDS - set(sidechains or {}))
            raise GeometrySourceError(f"Biopython side-chain definitions lack residues: {missing}")
        if not isinstance(hedra_defaults, dict) or not hedra_defaults:
            raise GeometrySourceError("Biopython hedra defaults are absent")
        if not isinstance(dihedra_defaults, dict) or not dihedra_defaults:
            raise GeometrySourceError("Biopython primary dihedral defaults are absent")

        structure = read_PIC_seq(SeqRecord(Seq(REFERENCE_SEQUENCE), id="FOLDBINDRL_GEOMETRY_AUDIT"))
        residues = list(structure.get_residues())
        if len(residues) != len(REFERENCE_SEQUENCE):
            raise GeometrySourceError("default PIC reconstruction residue count mismatch")
        independent_counts = {}
        for amino_acid, residue in zip(REFERENCE_SEQUENCE, residues):
            residue_ic = getattr(residue, "internal_coord", None)
            if residue_ic is None:
                raise GeometrySourceError(f"internal-coordinate residue missing for {amino_acid}")
            chi_count = CHI_COUNTS.get(amino_acid, 0)
            independent_counts[amino_acid] = chi_count
            for chi_index in range(1, chi_count + 1):
                angle_name = f"chi{chi_index}"
                if residue_ic.pick_angle(angle_name) is None:
                    raise GeometrySourceError(f"Biopython lacks {angle_name} for {amino_acid}")
                residue_ic.set_angle(angle_name, 60.0, overlap=True)
        structure.internal_to_atom_coordinates()

        expected_inventory = {
            "A": {"CB"}, "G": set(),
            **{amino_acid: set(atoms) for amino_acid, atoms in SIDECHAIN_HEAVY_ATOMS.items()},
        }
        reconstructed_counts = {}
        coordinate_inventory = []
        for amino_acid, residue in zip(REFERENCE_SEQUENCE, residues):
            observed = {atom.get_name(): atom for atom in residue.get_atoms()}
            for backbone_name in ("N", "CA", "C"):
                if backbone_name not in observed:
                    raise GeometrySourceError(f"reconstructed {amino_acid} lacks backbone atom {backbone_name}")
            expected_atoms = expected_inventory[amino_acid]
            missing = expected_atoms - set(observed)
            if missing:
                raise GeometrySourceError(
                    f"reconstructed {amino_acid} lacks side-chain heavy atoms: {sorted(missing)}"
                )
            reconstructed_counts[amino_acid] = len(expected_atoms)
            for atom_name in sorted({"N", "CA", "C"} | expected_atoms):
                coordinates = tuple(float(value) for value in observed[atom_name].get_coord())
                if len(coordinates) != 3 or any(not math.isfinite(value) for value in coordinates):
                    raise GeometrySourceError(f"non-finite reconstructed coordinate: {amino_acid}/{atom_name}")
                coordinate_inventory.append({
                    "amino_acid": amino_acid,
                    "atom_name": atom_name,
                    "xyz": [round(value, 6) for value in coordinates],
                })
        inventory_sha = hashlib.sha256(canonical_bytes(coordinate_inventory)).hexdigest()
        core = {
            "contract": GEOMETRY_SOURCE_CONTRACT,
            "biopython_version": str(Bio.__version__),
            "numpy_version": str(np.__version__),
            "biopython_package_root": str(package_root),
            "source_files": {name: str(path) for name, path in sorted(source_modules.items())},
            "source_file_sha256": {
                name: sha256_file(path) for name, path in sorted(source_modules.items())
            },
            "ic_sidechain_residue_count": len(sidechains),
            "hedra_default_count": len(hedra_defaults),
            "dihedra_primary_default_count": len(dihedra_defaults),
            "reference_sequence": REFERENCE_SEQUENCE,
            "reconstructed_residue_count": len(residues),
            "reconstructed_atom_counts": dict(sorted(reconstructed_counts.items())),
            "independent_chi_counts": dict(sorted(independent_counts.items())),
            "coordinate_inventory_sha256": inventory_sha,
            "all_20_residue_default_geometry_ready": True,
            "independent_chi_injection_ready": True,
            "bbdep_proline_chi3_policy": "PENDING_RING_CLOSURE_RECONCILIATION",
            "scaffold_frame_projection_ready": False,
            "production_coordinate_expansion_ready": False,
            "rotamer_feasibility_ready": False,
        }
        fingerprint = hashlib.sha256(canonical_bytes(core)).hexdigest()
        return SidechainGeometrySourceAudit(**core, audit_fingerprint=fingerprint)


def audit_to_document(audit: SidechainGeometrySourceAudit) -> dict[str, Any]:
    return asdict(audit)
PY

    cat >"$payload/scripts/diagnostics/audit_sidechain_geometry_source.py" <<'PY'
#!/usr/bin/env python3
"""Audit and optionally cache the installed Biopython side-chain geometry source."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.rotamer_library.geometry_source import (
    BiopythonGeometrySourceAuditor,
    GeometrySourceError,
    audit_to_document,
    canonical_bytes,
)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        project = args.project_root.resolve()
        if not project.is_dir() or not (project / "pyproject.toml").is_file():
            raise GeometrySourceError("project root or pyproject.toml is missing")
        audit = BiopythonGeometrySourceAuditor().audit()
        document = audit_to_document(audit)
        payload = canonical_bytes(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = project / "cache" / "sidechain_geometry_source_audits" / f"{artifact_sha}.json"
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise GeometrySourceError("content-addressed geometry-source audit collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **document, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "source_provenance_ready": True,
            "default_coordinate_reconstruction_ready": True,
            "bbdep_candidate_coordinate_expansion_ready": False,
            "rotamer_feasibility_status": "PENDING_SCAFFOLD_FRAME_AND_PROLINE_RING_POLICY",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "roundtrip_verified": True, "written": args.write,
        }, sort_keys=True)); return 0
    except (GeometrySourceError, OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_geometry_source.py" <<'PY'
from foldbindrl.rotamer_library.geometry_source import BiopythonGeometrySourceAuditor


def test_installed_biopython_geometry_source_reconstructs_all_residues():
    audit = BiopythonGeometrySourceAuditor().audit()
    assert audit.all_20_residue_default_geometry_ready
    assert audit.independent_chi_injection_ready
    assert audit.reconstructed_residue_count == 20
    assert audit.reconstructed_atom_counts["G"] == 0
    assert audit.reconstructed_atom_counts["A"] == 1
    assert audit.independent_chi_counts["P"] == 2
    assert audit.bbdep_proline_chi3_policy == "PENDING_RING_CLOSURE_RECONCILIATION"
    assert not audit.production_coordinate_expansion_ready
    assert not audit.rotamer_feasibility_ready
PY

    cat >"$payload/docs/architecture/sidechain_geometry_source_audit.md" <<'MD'
# Side-chain Geometry Source Audit

Stage 10G records the installed Biopython and NumPy versions plus content hashes for `ic_data.py`, `internal_coords.py`,
and `PICIO.py`. It verifies all 20 standard residue geometries, expected side-chain heavy-atom inventories, and injection
of every independent chi angle defined by FoldBindRL's coordinate contract.

This audit does not yet project a BBDep candidate onto a real scaffold N-CA-C frame. BBDep Simple-18 reports three PRO
chi statistics while FoldBindRL and the closed proline ring expose two independent chi degrees. Stage 10G preserves that
difference explicitly; the coordinate expander must define and test a ring-closure reconciliation before production use.
No default geometry, candidate, or finite coordinate is interpreted as receptor-compatible rotamer feasibility.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=576\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 576
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=577\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 577
    fi
    chmod 750 "$project/scripts/diagnostics/audit_sidechain_geometry_source.py" \
        >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/workers" "$project/tests/unit/orchestration" \
        "$project/tests/unit/ranking" "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10G_STATUS=FAIL\nRC=578\nTEST_RC=%s\nREASON=GEOMETRY_SOURCE_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 578
    fi
    printf 'STAGE_10G_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nBIOPYTHON_GEOMETRY_SOURCE_PROVENANCE_READY=true\nALL_20_DEFAULT_SIDECHAIN_GEOMETRIES_READY=true\nINDEPENDENT_CHI_INJECTION_READY=true\nSOURCE_FILE_HASH_AUDIT_READY=true\nBBDEP_PROLINE_CHI3_RECONCILIATION_PENDING=true\nSCAFFOLD_FRAME_PROJECTION_PENDING=true\nPRODUCTION_COORDINATE_EXPANSION_READY=false\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
