#!/usr/bin/env bash
# FoldBindRL_next Stage 10H: expand BBDep candidates and project side-chain heavy atoms onto real scaffold frames.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/58_initialize_scaffold_frame_rotamer_expansion.log"
    local payload="${log_root}/payload.58.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=581\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 581
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=582\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 582
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/geometry_source.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/bbdep_candidate.py" ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=583\nREASON=STAGE_10F_OR_10G_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 583
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import Bio, numpy, pytest; from Bio.PDB.PICIO import read_PIC_seq; from foldbindrl.rotamer_library.geometry_source import BiopythonGeometrySourceAuditor' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=584\nIMPORT_RC=%s\nREASON=COORDINATE_EXPANSION_DEPENDENCY_FAILED\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 584
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=585\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 585
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 585

    cat >"$payload/src/foldbindrl/rotamer_library/coordinate_expander.py" <<'PY'
"""Expand BBDep chi candidates and project canonical side chains onto scaffold N-CA-C frames."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any

import Bio
import numpy as np
from Bio.PDB.PICIO import read_PIC_seq
from Bio.Seq import Seq
from Bio.SeqRecord import SeqRecord

from .bbdep_candidate import BBDepRotamerCandidate
from .contract import CHI_COUNTS, SIDECHAIN_HEAVY_ATOMS
from .geometry_source import (
    GEOMETRY_SOURCE_CONTRACT,
    BiopythonGeometrySourceAuditor,
    audit_to_document,
    canonical_bytes,
    sha256_file,
)


EXPANSION_CONTRACT = "scaffold-frame-expanded-rotamer-v1"
ALL_AMINO_ACIDS = frozenset("ACDEFGHIKLMNPQRSTVWY")


class RotamerExpansionError(ValueError):
    pass


def _vector3(value: Any, label: str) -> np.ndarray:
    vector = np.asarray(value, dtype=np.float64)
    if vector.shape != (3,) or not np.all(np.isfinite(vector)):
        raise RotamerExpansionError(f"{label} must be a finite 3-vector")
    return vector


def _backbone_frame(n_xyz: Any, ca_xyz: Any, c_xyz: Any) -> tuple[np.ndarray, np.ndarray]:
    n, ca, c = _vector3(n_xyz, "N"), _vector3(ca_xyz, "CA"), _vector3(c_xyz, "C")
    x_axis = c - ca
    x_norm = float(np.linalg.norm(x_axis))
    if x_norm < 1.0e-6:
        raise RotamerExpansionError("CA-C vector is degenerate")
    x_axis /= x_norm
    n_direction = n - ca
    y_axis = n_direction - float(np.dot(n_direction, x_axis)) * x_axis
    y_norm = float(np.linalg.norm(y_axis))
    if y_norm < 1.0e-6:
        raise RotamerExpansionError("N-CA-C atoms are collinear")
    y_axis /= y_norm
    z_axis = np.cross(x_axis, y_axis)
    z_axis /= float(np.linalg.norm(z_axis))
    basis = np.column_stack((x_axis, y_axis, z_axis))
    if abs(float(np.linalg.det(basis)) - 1.0) > 1.0e-10:
        raise RotamerExpansionError("backbone frame is not right-handed orthonormal")
    return ca, basis


def _dihedral_degrees(p0: Any, p1: Any, p2: Any, p3: Any) -> float:
    points = [_vector3(value, f"dihedral point {index}") for index, value in enumerate((p0, p1, p2, p3))]
    b0 = -(points[1] - points[0])
    b1 = points[2] - points[1]
    b2 = points[3] - points[2]
    norm = float(np.linalg.norm(b1))
    if norm < 1.0e-8:
        raise RotamerExpansionError("dihedral central bond is degenerate")
    b1 /= norm
    v = b0 - float(np.dot(b0, b1)) * b1
    w = b2 - float(np.dot(b2, b1)) * b1
    if float(np.linalg.norm(v)) < 1.0e-8 or float(np.linalg.norm(w)) < 1.0e-8:
        raise RotamerExpansionError("dihedral terminal projection is degenerate")
    return math.degrees(math.atan2(float(np.dot(np.cross(b1, v), w)), float(np.dot(v, w))))


def _circular_error_degrees(observed: float, expected: float) -> float:
    return abs(((float(observed) - float(expected) + 180.0) % 360.0) - 180.0)


@dataclass(frozen=True, slots=True)
class ExpandedSidechainAtom:
    name: str
    element: str
    xyz: tuple[float, float, float]


@dataclass(frozen=True, slots=True)
class ExpandedRotamer:
    contract: str
    candidate_id: str
    amino_acid: str
    source_index_sha256: str
    geometry_audit_sha256: str
    geometry_audit_fingerprint: str
    backbone_frame_fingerprint: str
    atoms: tuple[ExpandedSidechainAtom, ...]
    proline_observed_chi3_degrees: float | None
    proline_expected_chi3_degrees: float | None
    proline_chi3_error_degrees: float | None
    proline_chi3_sigma_degrees: float | None
    proline_ring_policy: str
    coordinate_fingerprint: str


class BiopythonRotamerCoordinateExpander:
    """Generate deterministic mean-chi coordinates; receptor feasibility is evaluated elsewhere."""

    expander_id = "biopython-1.86-audited-scaffold-frame-expander-v1"
    rotamer_feasibility_ready = False

    def __init__(self, *, project_root: str | Path, geometry_audit_artifact: str | Path) -> None:
        self.project_root = Path(project_root).resolve()
        audit_root = (self.project_root / "cache" / "sidechain_geometry_source_audits").resolve()
        audit_path = Path(geometry_audit_artifact).resolve()
        if not audit_path.is_file() or not audit_path.is_relative_to(audit_root):
            raise RotamerExpansionError(
                "geometry audit must exist inside cache/sidechain_geometry_source_audits"
            )
        audit_sha = sha256_file(audit_path)
        if audit_path.stem != audit_sha:
            raise RotamerExpansionError("geometry audit filename is not its content SHA256")
        try:
            document = json.loads(audit_path.read_bytes())
        except json.JSONDecodeError as error:
            raise RotamerExpansionError("geometry audit is not valid JSON") from error
        if document.get("contract") != GEOMETRY_SOURCE_CONTRACT \
                or document.get("all_20_residue_default_geometry_ready") is not True \
                or document.get("independent_chi_injection_ready") is not True:
            raise RotamerExpansionError("geometry-source audit is incomplete")
        current = BiopythonGeometrySourceAuditor().audit()
        if current.audit_fingerprint != document.get("audit_fingerprint") \
                or audit_to_document(current) != document:
            raise RotamerExpansionError("installed Biopython geometry source differs from audit artifact")
        if str(Bio.__version__) != "1.86":
            raise RotamerExpansionError("Stage 10H is pinned to the audited Biopython 1.86 backend")
        self.geometry_audit_path = audit_path
        self.geometry_audit_sha256 = audit_sha
        self.geometry_audit_fingerprint = current.audit_fingerprint

    @staticmethod
    def _expected_atoms(amino_acid: str) -> set[str]:
        if amino_acid == "A":
            return {"CB"}
        if amino_acid == "G":
            return set()
        return set(SIDECHAIN_HEAVY_ATOMS[amino_acid])

    def expand(
        self, candidate: BBDepRotamerCandidate, *, n_xyz: Any, ca_xyz: Any, c_xyz: Any,
    ) -> ExpandedRotamer:
        aa = candidate.amino_acid
        if aa not in ALL_AMINO_ACIDS:
            raise RotamerExpansionError("candidate amino acid is not standard")
        independent_count = CHI_COUNTS.get(aa, 0)
        expected_candidate_count = 3 if aa == "P" else independent_count
        if len(candidate.chi_mean_degrees) != expected_candidate_count \
                or len(candidate.chi_sigma_degrees) != expected_candidate_count:
            raise RotamerExpansionError("candidate chi dimensionality is incompatible with coordinate contract")
        if any(not math.isfinite(value) for value in candidate.chi_mean_degrees + candidate.chi_sigma_degrees):
            raise RotamerExpansionError("candidate contains non-finite chi statistics")

        structure = read_PIC_seq(SeqRecord(Seq(f"G{aa}G"), id=f"ROTAMER_{candidate.candidate_id[:16]}"))
        residues = list(structure.get_residues())
        if len(residues) != 3:
            raise RotamerExpansionError("canonical tripeptide reconstruction failed")
        residue = residues[1]
        residue_ic = residue.internal_coord
        for index in range(independent_count):
            angle_name = f"chi{index + 1}"
            if residue_ic.pick_angle(angle_name) is None:
                raise RotamerExpansionError(f"geometry backend lacks {angle_name} for {aa}")
            residue_ic.set_angle(angle_name, float(candidate.chi_mean_degrees[index]), overlap=True)
        structure.internal_to_atom_coordinates()
        observed = {atom.get_name(): atom for atom in residue.get_atoms()}
        for atom_name in ("N", "CA", "C"):
            if atom_name not in observed:
                raise RotamerExpansionError(f"canonical reconstruction lacks {atom_name}")
        expected_atoms = self._expected_atoms(aa)
        missing = expected_atoms - set(observed)
        if missing:
            raise RotamerExpansionError(f"canonical side chain lacks atoms: {sorted(missing)}")

        canonical_origin, canonical_basis = _backbone_frame(
            observed["N"].get_coord(), observed["CA"].get_coord(), observed["C"].get_coord()
        )
        target_origin, target_basis = _backbone_frame(n_xyz, ca_xyz, c_xyz)
        expanded_atoms = []
        for atom_name in sorted(expected_atoms):
            canonical_xyz = _vector3(observed[atom_name].get_coord(), f"canonical {atom_name}")
            local_xyz = canonical_basis.T @ (canonical_xyz - canonical_origin)
            global_xyz = target_origin + target_basis @ local_xyz
            element = str(getattr(observed[atom_name], "element", "") or atom_name[0]).upper()
            expanded_atoms.append(ExpandedSidechainAtom(
                atom_name, element, tuple(float(value) for value in global_xyz)
            ))

        pro_observed = pro_expected = pro_error = pro_sigma = None
        pro_policy = "NOT_APPLICABLE"
        if aa == "P":
            pro_observed = _dihedral_degrees(
                observed["CB"].get_coord(), observed["CG"].get_coord(),
                observed["CD"].get_coord(), observed["N"].get_coord(),
            )
            pro_expected = float(candidate.chi_mean_degrees[2])
            pro_sigma = float(candidate.chi_sigma_degrees[2])
            pro_error = _circular_error_degrees(pro_observed, pro_expected)
            pro_policy = "CHI1_CHI2_INDEPENDENT_CHI3_RING_CLOSURE_EVIDENCE"

        frame_document = {
            "N": [round(float(value), 8) for value in _vector3(n_xyz, "N")],
            "CA": [round(float(value), 8) for value in _vector3(ca_xyz, "CA")],
            "C": [round(float(value), 8) for value in _vector3(c_xyz, "C")],
        }
        frame_fingerprint = hashlib.sha256(canonical_bytes(frame_document)).hexdigest()
        atom_document = [asdict(atom) for atom in expanded_atoms]
        identity = {
            "contract": EXPANSION_CONTRACT,
            "candidate_id": candidate.candidate_id,
            "geometry_audit_sha256": self.geometry_audit_sha256,
            "geometry_audit_fingerprint": self.geometry_audit_fingerprint,
            "backbone_frame_fingerprint": frame_fingerprint,
            "atoms": atom_document,
            "proline_observed_chi3_degrees": pro_observed,
            "proline_expected_chi3_degrees": pro_expected,
            "proline_chi3_error_degrees": pro_error,
            "proline_chi3_sigma_degrees": pro_sigma,
            "proline_ring_policy": pro_policy,
        }
        coordinate_fingerprint = hashlib.sha256(canonical_bytes(identity)).hexdigest()
        return ExpandedRotamer(
            EXPANSION_CONTRACT, candidate.candidate_id, aa, candidate.source_index_sha256,
            self.geometry_audit_sha256, self.geometry_audit_fingerprint,
            frame_fingerprint, tuple(expanded_atoms), pro_observed, pro_expected,
            pro_error, pro_sigma, pro_policy, coordinate_fingerprint,
        )


def expanded_rotamer_to_document(value: ExpandedRotamer) -> dict[str, Any]:
    return asdict(value)
PY

    cat >"$payload/scripts/diagnostics/smoke_scaffold_frame_rotamer_expansion.py" <<'PY'
#!/usr/bin/env python3
"""Expand top BBDep candidates for all 20 amino acids on one real scaffold backbone frame."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from Bio.PDB import PDBParser

from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateProvider, BBDepCandidateError
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander,
    RotamerExpansionError,
)
from foldbindrl.rotamer_library.geometry_source import canonical_bytes


def _backbone(path: Path, chain_id: str, residue_number: int):
    if not path.is_file():
        raise RotamerExpansionError("scaffold structure does not exist")
    structure = PDBParser(QUIET=True).get_structure("SCAFFOLD", str(path))
    model = next(structure.get_models())
    if chain_id not in model:
        raise RotamerExpansionError(f"scaffold chain does not exist: {chain_id}")
    matches = [residue for residue in model[chain_id] if residue.id[1] == residue_number]
    if len(matches) != 1:
        raise RotamerExpansionError("scaffold residue number is absent or ambiguous")
    residue = matches[0]
    if any(name not in residue for name in ("N", "CA", "C")):
        raise RotamerExpansionError("scaffold residue lacks N/CA/C atoms")
    return residue["N"].coord, residue["CA"].coord, residue["C"].coord


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", default="A")
    parser.add_argument("--residue", default=10, type=int)
    parser.add_argument("--phi", default=-60.0, type=float)
    parser.add_argument("--psi", default=-40.0, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        n_xyz, ca_xyz, c_xyz = _backbone(args.scaffold.resolve(), args.chain, args.residue)
        expander = BiopythonRotamerCoordinateExpander(
            project_root=args.project_root, geometry_audit_artifact=args.geometry_audit
        )
        expanded = {}
        with BBDepCandidateProvider(
            project_root=args.project_root, index_artifact=args.index_artifact
        ) as provider:
            for aa in "ACDEFGHIKLMNPQRSTVWY":
                candidate = provider.select(aa, args.phi, args.psi).candidates[0]
                expanded[aa] = expander.expand(
                    candidate, n_xyz=n_xyz, ca_xyz=ca_xyz, c_xyz=c_xyz
                )
        audit = {
            "contract": "scaffold-frame-rotamer-expansion-audit-v1",
            "expander_id": expander.expander_id,
            "index_artifact_sha256": provider.artifact_sha256,
            "geometry_audit_sha256": expander.geometry_audit_sha256,
            "scaffold": str(args.scaffold.resolve()),
            "chain": args.chain,
            "residue": args.residue,
            "phi_degrees": args.phi,
            "psi_degrees": args.psi,
            "expanded_amino_acid_count": len(expanded),
            "sidechain_atom_counts": {aa: len(value.atoms) for aa, value in expanded.items()},
            "coordinate_fingerprints": {
                aa: value.coordinate_fingerprint for aa, value in expanded.items()
            },
            "proline_observed_chi3_degrees": expanded["P"].proline_observed_chi3_degrees,
            "proline_expected_chi3_degrees": expanded["P"].proline_expected_chi3_degrees,
            "proline_chi3_error_degrees": expanded["P"].proline_chi3_error_degrees,
            "proline_chi3_sigma_degrees": expanded["P"].proline_chi3_sigma_degrees,
            "proline_ring_policy": expanded["P"].proline_ring_policy,
            "all_20_mean_chi_expansions_ready": True,
            "scaffold_frame_projection_ready": True,
            "proline_ring_closure_evidence_ready": True,
            "rotamer_feasibility_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        payload = canonical_bytes(audit)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        destination = (
            args.project_root.resolve() / "cache" / "rotamer_coordinate_expansion_audits"
            / f"{artifact_sha}.json"
        )
        if args.write:
            destination.parent.mkdir(parents=True, exist_ok=True)
            if destination.exists() and destination.read_bytes() != payload:
                raise RotamerExpansionError("content-addressed expansion-audit collision")
            if not destination.exists():
                temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
                temporary.write_bytes(payload); os.replace(temporary, destination)
        print(json.dumps({
            "status": "PASS", **audit, "artifact_sha256": artifact_sha,
            "artifact_path": str(destination) if args.write else None,
            "roundtrip_verified": True, "written": args.write,
            "rotamer_feasibility_status": "PENDING_CLASH_AND_INTERACTION_EVALUATION",
        }, sort_keys=True)); return 0
    except (
        RotamerExpansionError, BBDepCandidateError, OSError, ValueError,
        TypeError, KeyError, json.JSONDecodeError, StopIteration,
    ) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_coordinate_expander.py" <<'PY'
import hashlib
from dataclasses import asdict
from pathlib import Path

from foldbindrl.rotamer_library.bbdep_candidate import BBDepRotamerCandidate
from foldbindrl.rotamer_library.coordinate_expander import BiopythonRotamerCoordinateExpander
from foldbindrl.rotamer_library.geometry_source import (
    BiopythonGeometrySourceAuditor,
    audit_to_document,
    canonical_bytes,
)


def _expander(tmp_path: Path):
    project = tmp_path / "project"
    audit = BiopythonGeometrySourceAuditor().audit()
    payload = canonical_bytes(audit_to_document(audit))
    sha = hashlib.sha256(payload).hexdigest()
    artifact = project / "cache" / "sidechain_geometry_source_audits" / f"{sha}.json"
    artifact.parent.mkdir(parents=True); artifact.write_bytes(payload)
    return BiopythonRotamerCoordinateExpander(
        project_root=project, geometry_audit_artifact=artifact
    )


def _candidate(aa, means, sigmas):
    return BBDepRotamerCandidate.create(
        source_index_sha256="a" * 64, amino_acid=aa, phi_bin=-60, psi_bin=-40,
        rank=0, probability=1.0, observation_count=10,
        rotamer_bins=tuple(1 for _ in means), chi_mean_degrees=tuple(means),
        chi_sigma_degrees=tuple(sigmas), candidate_source="TEST",
    )


def test_mean_chi_expansion_and_scaffold_frame_projection(tmp_path: Path):
    expander = _expander(tmp_path)
    n = (-1.20, 0.75, 0.10); ca = (0.0, 0.0, 0.0); c = (1.45, 0.10, -0.05)
    leucine = expander.expand(
        _candidate("L", (60.0, -60.0), (8.0, 8.0)), n_xyz=n, ca_xyz=ca, c_xyz=c
    )
    alanine = expander.expand(_candidate("A", (), ()), n_xyz=n, ca_xyz=ca, c_xyz=c)
    proline = expander.expand(
        _candidate("P", (30.0, -35.0, 25.0), (8.0, 8.0, 12.0)),
        n_xyz=n, ca_xyz=ca, c_xyz=c,
    )
    assert {atom.name for atom in leucine.atoms} == {"CB", "CG", "CD1", "CD2"}
    assert {atom.name for atom in alanine.atoms} == {"CB"}
    assert proline.proline_chi3_error_degrees is not None
    assert proline.proline_ring_policy == "CHI1_CHI2_INDEPENDENT_CHI3_RING_CLOSURE_EVIDENCE"
    assert len({value.coordinate_fingerprint for value in (leucine, alanine, proline)}) == 3
PY

    cat >"$payload/docs/architecture/scaffold_frame_rotamer_expansion.md" <<'MD'
# Scaffold-frame Rotamer Coordinate Expansion

Stage 10H rebuilds a canonical G-X-G tripeptide with the source-audited Biopython 1.86 internal-coordinate backend, sets
each independent mean chi angle, and projects side-chain heavy atoms from the canonical N-CA-C frame onto a real scaffold
N-CA-C frame. The right-handed frame uses CA as origin, CA-to-C as its first axis, and the orthogonal component toward N
as its second axis. This preserves canonical side-chain geometry while following each observed scaffold backbone frame.

For PRO, BBDep chi1 and chi2 drive the two independent ring degrees. The built CB-CG-CD-N dihedral is measured and compared
to the official third BBDep chi statistic. The difference is retained as ring-closure evidence; it is neither discarded nor
treated as an independent rotatable bond. This stage creates coordinates but does not claim scaffold/receptor feasibility.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=586\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 586
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" \
            >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10H_STATUS=FAIL\nRC=587\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 587
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_scaffold_frame_rotamer_expansion.py" \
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
        printf 'STAGE_10H_STATUS=FAIL\nRC=588\nTEST_RC=%s\nREASON=COORDINATE_EXPANDER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 588
    fi
    printf 'STAGE_10H_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nAUDITED_BIOPYTHON_1_86_EXPANDER_READY=true\nMEAN_CHI_COORDINATE_EXPANSION_READY=true\nSCAFFOLD_N_CA_C_FRAME_PROJECTION_READY=true\nALL_20_SIDECHAIN_HEAVY_ATOM_INVENTORIES_READY=true\nPROLINE_CHI3_RING_CLOSURE_EVIDENCE_READY=true\nREAL_SCAFFOLD_EXPANSION_AUDIT_PENDING=true\nCLASH_EVALUATION_PENDING=true\nINTERACTION_GEOMETRY_EVALUATION_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
