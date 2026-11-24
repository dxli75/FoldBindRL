#!/usr/bin/env bash
# FoldBindRL_next Stage 9I: provenance-strict explicit rotamer-library contract and audit.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/40_initialize_rotamer_library_contract.log"
    local payload="${log_root}/payload.40.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9I_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9I_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest' >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9I_STATUS=FAIL\nRC=302\nREASON=PYTEST_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 302
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        "$payload/resources/rotamer_library/templates" >>"$log_file" 2>&1 || return 303

    cat >"$payload/src/foldbindrl/rotamer_library/__init__.py" <<'PY'
"""Provenance-strict explicit side-chain rotamer resources."""

from .contract import AuditedRotamerLibrary, RotamerLibraryAuditor, RotamerLibraryError

__all__ = ["AuditedRotamerLibrary", "RotamerLibraryAuditor", "RotamerLibraryError"]
PY

    cat >"$payload/src/foldbindrl/rotamer_library/contract.py" <<'PY'
"""Strict manifest and JSONL contract for explicit side-chain heavy-atom rotamers."""

from __future__ import annotations

import hashlib
import json
import math
import os
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


class RotamerLibraryError(ValueError):
    pass


CHI_COUNTS = {
    "C": 1, "D": 2, "E": 3, "F": 2, "H": 2, "I": 2, "K": 4, "L": 2,
    "M": 3, "N": 2, "P": 2, "Q": 3, "R": 4, "S": 1, "T": 1, "V": 1,
    "W": 2, "Y": 2,
}
REQUIRED_AMINO_ACIDS = frozenset(CHI_COUNTS)
SIDECHAIN_HEAVY_ATOMS = {
    "C": {"CB", "SG"}, "D": {"CB", "CG", "OD1", "OD2"},
    "E": {"CB", "CG", "CD", "OE1", "OE2"},
    "F": {"CB", "CG", "CD1", "CD2", "CE1", "CE2", "CZ"},
    "H": {"CB", "CG", "ND1", "CD2", "CE1", "NE2"},
    "I": {"CB", "CG1", "CG2", "CD1"},
    "K": {"CB", "CG", "CD", "CE", "NZ"},
    "L": {"CB", "CG", "CD1", "CD2"}, "M": {"CB", "CG", "SD", "CE"},
    "N": {"CB", "CG", "OD1", "ND2"}, "P": {"CB", "CG", "CD"},
    "Q": {"CB", "CG", "CD", "OE1", "NE2"},
    "R": {"CB", "CG", "CD", "NE", "CZ", "NH1", "NH2"},
    "S": {"CB", "OG"}, "T": {"CB", "OG1", "CG2"},
    "V": {"CB", "CG1", "CG2"},
    "W": {"CB", "CG", "CD1", "CD2", "NE1", "CE2", "CE3", "CZ2", "CZ3", "CH2"},
    "Y": {"CB", "CG", "CD1", "CD2", "CE1", "CE2", "CZ", "OH"},
}
MANIFEST_KEYS = frozenset({
    "contract", "library_id", "source_name", "source_version", "source_url",
    "citation", "license", "backbone_conditioning", "angle_unit", "atom_scope",
    "rotamer_file", "rotamer_sha256",
})
RECORD_KEYS = frozenset({
    "rotamer_id", "amino_acid", "phi_bin", "psi_bin", "probability",
    "chi_degrees", "atoms",
})
ATOM_KEYS = frozenset({"name", "element", "xyz"})


@dataclass(frozen=True, slots=True)
class AuditedRotamerLibrary:
    library_id: str
    source_name: str
    source_version: str
    backbone_conditioning: str
    rotamer_sha256: str
    record_count: int
    amino_acid_counts: Mapping[str, int]
    backbone_bin_count: int
    probability_group_count: int
    audit_fingerprint: str


def _canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


class RotamerLibraryAuditor:
    def audit(self, *, library_root: str | Path, manifest_path: str | Path) -> AuditedRotamerLibrary:
        root = Path(library_root).resolve()
        manifest_source = Path(manifest_path).resolve()
        if not root.is_dir() or not manifest_source.is_file() or not manifest_source.is_relative_to(root):
            raise RotamerLibraryError("manifest must exist inside the rotamer-library root")
        manifest = json.loads(manifest_source.read_text(encoding="utf-8"))
        unknown = set(manifest) - MANIFEST_KEYS
        missing = MANIFEST_KEYS - set(manifest)
        if unknown or missing:
            raise RotamerLibraryError(f"manifest key mismatch; missing={sorted(missing)}, unknown={sorted(unknown)}")
        if manifest["contract"] != "explicit-rotamer-library-manifest-v1":
            raise RotamerLibraryError("unsupported rotamer-library manifest contract")
        conditioning = str(manifest["backbone_conditioning"])
        if conditioning not in {"INDEPENDENT", "PHI_PSI_BINNED"}:
            raise RotamerLibraryError("backbone_conditioning must be INDEPENDENT or PHI_PSI_BINNED")
        if manifest["angle_unit"] != "DEGREE" or manifest["atom_scope"] != "SIDECHAIN_HEAVY":
            raise RotamerLibraryError("only degree angles and side-chain heavy atoms are supported")
        for key in ("library_id", "source_name", "source_version", "source_url", "citation", "license"):
            if not str(manifest[key]).strip():
                raise RotamerLibraryError(f"manifest provenance field is empty: {key}")
        rotamer_path = (root / str(manifest["rotamer_file"])).resolve()
        if not rotamer_path.is_file() or not rotamer_path.is_relative_to(root):
            raise RotamerLibraryError("rotamer_file is absent or escapes library root")
        observed_sha = _sha256(rotamer_path)
        if observed_sha != str(manifest["rotamer_sha256"]):
            raise RotamerLibraryError("rotamer JSONL SHA256 differs from manifest")
        counts: Counter[str] = Counter()
        groups: defaultdict[tuple[str, int | None, int | None], list[float]] = defaultdict(list)
        seen_ids = set()
        record_count = 0
        with rotamer_path.open("r", encoding="utf-8") as stream:
            for line_number, line in enumerate(stream, start=1):
                if not line.strip():
                    continue
                try:
                    record = json.loads(line)
                except json.JSONDecodeError as error:
                    raise RotamerLibraryError(f"invalid JSONL at line {line_number}: {error}") from error
                if set(record) != RECORD_KEYS:
                    raise RotamerLibraryError(f"record key mismatch at line {line_number}")
                rotamer_id = str(record["rotamer_id"])
                amino_acid = str(record["amino_acid"])
                if not rotamer_id or rotamer_id in seen_ids or amino_acid not in REQUIRED_AMINO_ACIDS:
                    raise RotamerLibraryError(f"invalid rotamer identity/amino acid at line {line_number}")
                seen_ids.add(rotamer_id)
                phi_bin, psi_bin = record["phi_bin"], record["psi_bin"]
                if conditioning == "INDEPENDENT":
                    if phi_bin is not None or psi_bin is not None:
                        raise RotamerLibraryError("independent library records require null phi/psi bins")
                elif not isinstance(phi_bin, int) or not isinstance(psi_bin, int):
                    raise RotamerLibraryError("backbone-dependent records require integer phi/psi bins")
                probability = float(record["probability"])
                if not math.isfinite(probability) or not 0.0 < probability <= 1.0:
                    raise RotamerLibraryError(f"invalid probability at line {line_number}")
                chi = tuple(float(value) for value in record["chi_degrees"])
                if len(chi) != CHI_COUNTS[amino_acid] or not all(
                    math.isfinite(value) and -180.0 < value <= 180.0 for value in chi
                ):
                    raise RotamerLibraryError(f"invalid chi-angle vector at line {line_number}")
                atoms = record["atoms"]
                if not isinstance(atoms, list) or not atoms:
                    raise RotamerLibraryError(f"empty side-chain atom inventory at line {line_number}")
                atom_names = set()
                for atom in atoms:
                    if set(atom) != ATOM_KEYS:
                        raise RotamerLibraryError(f"atom key mismatch at line {line_number}")
                    name, element = str(atom["name"]).upper(), str(atom["element"]).upper()
                    xyz = tuple(float(value) for value in atom["xyz"])
                    if (
                        not name or name in atom_names or element in {"H", "D"}
                        or len(xyz) != 3 or not all(math.isfinite(value) for value in xyz)
                    ):
                        raise RotamerLibraryError(f"invalid heavy-atom coordinates at line {line_number}")
                    atom_names.add(name)
                if atom_names != SIDECHAIN_HEAVY_ATOMS[amino_acid]:
                    raise RotamerLibraryError(f"side-chain heavy-atom inventory mismatch at line {line_number}")
                counts[amino_acid] += 1
                groups[(amino_acid, phi_bin, psi_bin)].append(probability)
                record_count += 1
        missing_amino_acids = REQUIRED_AMINO_ACIDS - set(counts)
        if missing_amino_acids:
            raise RotamerLibraryError(f"rotamer coverage missing amino acids: {sorted(missing_amino_acids)}")
        bad_groups = [key for key, values in groups.items() if abs(sum(values) - 1.0) > 0.02]
        if bad_groups:
            raise RotamerLibraryError(f"rotamer probabilities are not normalized for {len(bad_groups)} groups")
        identity = {
            "manifest": manifest, "record_count": record_count,
            "amino_acid_counts": dict(sorted(counts.items())),
            "probability_group_count": len(groups),
        }
        fingerprint = hashlib.sha256(_canonical(identity)).hexdigest()
        return AuditedRotamerLibrary(
            str(manifest["library_id"]), str(manifest["source_name"]),
            str(manifest["source_version"]), conditioning, observed_sha, record_count,
            dict(sorted(counts.items())), len({(phi, psi) for _, phi, psi in groups}),
            len(groups), fingerprint,
        )


class RotamerLibraryAuditStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "rotamer_library_audits"

    def write(self, audit: AuditedRotamerLibrary) -> tuple[str, Path]:
        document = {
            "contract": "rotamer-library-audit-v1", **{
                name: getattr(audit, name) for name in audit.__dataclass_fields__
            }, "explicit_rotamer_data_ready": True,
        }
        payload = _canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise RotamerLibraryError("content-addressed rotamer-audit collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        return digest, output
PY

    cat >"$payload/scripts/data/audit_rotamer_library.py" <<'PY'
#!/usr/bin/env python3
"""Audit an explicitly supplied, provenance-complete rotamer library."""
import argparse
import json
import sys
from pathlib import Path

from foldbindrl.rotamer_library.contract import RotamerLibraryAuditStore, RotamerLibraryAuditor


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        root = args.project_root.resolve() / "resources" / "rotamer_library"
        audit = RotamerLibraryAuditor().audit(library_root=root, manifest_path=args.manifest)
        stored = RotamerLibraryAuditStore(args.project_root).write(audit) if args.write else None
        print(json.dumps({
            "status": "PASS", "library_id": audit.library_id,
            "source_name": audit.source_name, "source_version": audit.source_version,
            "backbone_conditioning": audit.backbone_conditioning,
            "rotamer_sha256": audit.rotamer_sha256, "record_count": audit.record_count,
            "amino_acid_counts": dict(audit.amino_acid_counts),
            "backbone_bin_count": audit.backbone_bin_count,
            "probability_group_count": audit.probability_group_count,
            "audit_fingerprint": audit.audit_fingerprint,
            "explicit_rotamer_data_ready": True,
            "artifact_sha256": stored[0] if stored else None,
            "cache_path": str(stored[1]) if stored else None,
        }, sort_keys=True)); return 0
    except (KeyError, OSError, TypeError, ValueError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_rotamer_library_contract.py" <<'PY'
import hashlib
import json
from pathlib import Path

from foldbindrl.rotamer_library.contract import CHI_COUNTS, SIDECHAIN_HEAVY_ATOMS, RotamerLibraryAuditor


def test_complete_independent_library_is_audited(tmp_path: Path) -> None:
    raw = tmp_path / "raw"; manifests = tmp_path / "manifests"
    raw.mkdir(); manifests.mkdir()
    records = []
    for amino_acid, chi_count in CHI_COUNTS.items():
        records.append({
            "rotamer_id": f"{amino_acid}-1", "amino_acid": amino_acid,
            "phi_bin": None, "psi_bin": None, "probability": 1.0,
            "chi_degrees": [60.0] * chi_count,
            "atoms": [
                {"name": name, "element": "S" if name.startswith("S") else "N" if name.startswith("N") else "O" if name.startswith("O") else "C", "xyz": [float(index + 1), 0.0, 0.0]}
                for index, name in enumerate(sorted(SIDECHAIN_HEAVY_ATOMS[amino_acid]))
            ],
        })
    payload = b"".join(json.dumps(item, sort_keys=True).encode() + b"\n" for item in records)
    source = raw / "rotamers.jsonl"; source.write_bytes(payload)
    manifest = {
        "contract": "explicit-rotamer-library-manifest-v1", "library_id": "fixture-v1",
        "source_name": "fixture", "source_version": "1", "source_url": "https://example.invalid",
        "citation": "test fixture", "license": "test-only",
        "backbone_conditioning": "INDEPENDENT", "angle_unit": "DEGREE",
        "atom_scope": "SIDECHAIN_HEAVY", "rotamer_file": "raw/rotamers.jsonl",
        "rotamer_sha256": hashlib.sha256(payload).hexdigest(),
    }
    manifest_path = tmp_path / "manifest.json"
    manifest_path.write_text(json.dumps(manifest), encoding="utf-8")
    audited = RotamerLibraryAuditor().audit(library_root=tmp_path, manifest_path=manifest_path)
    assert audited.record_count == len(CHI_COUNTS)
    assert set(audited.amino_acid_counts) == set(CHI_COUNTS)
PY

    cat >"$payload/resources/rotamer_library/templates/rotamer_library_manifest.template.json" <<'JSON'
{
  "contract": "explicit-rotamer-library-manifest-v1",
  "library_id": "REPLACE_WITH_LIBRARY_ID",
  "source_name": "REPLACE_WITH_SOURCE_NAME",
  "source_version": "REPLACE_WITH_SOURCE_VERSION",
  "source_url": "REPLACE_WITH_SOURCE_URL",
  "citation": "REPLACE_WITH_CITATION",
  "license": "REPLACE_WITH_LICENSE",
  "backbone_conditioning": "PHI_PSI_BINNED",
  "angle_unit": "DEGREE",
  "atom_scope": "SIDECHAIN_HEAVY",
  "rotamer_file": "raw/REPLACE_WITH_RELEASE/rotamers.jsonl",
  "rotamer_sha256": "REPLACE_WITH_64_LOWERCASE_HEX_SHA256"
}
JSON

    cat >"$payload/docs/architecture/rotamer_library_contract.md" <<'MD'
# Explicit Rotamer Library Contract

Stage 9I deliberately separates permissive CA reach envelopes from empirical, explicit side-chain conformers. A usable
library must carry source/version/license/citation provenance, a content SHA256, chi angles, probabilities, backbone-bin
conditioning, and canonical CA-frame side-chain heavy-atom coordinates. The auditor rejects missing amino-acid coverage,
bad chi dimensionality, unnormalized probability groups, hydrogens in a heavy-atom resource, unknown keys, and path/hash
mismatches. No synthetic library is created by this stage.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9I_STATUS=FAIL\nRC=304\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 304
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9I_STATUS=FAIL\nRC=305\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 305
    fi
    chmod 750 "$project/scripts/data/audit_rotamer_library.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9I_STATUS=FAIL\nRC=306\nTEST_RC=%s\nREASON=ROTAMER_CONTRACT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 306
    fi
    printf 'STAGE_9I_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nROTAMER_MANIFEST_CONTRACT_READY=true\nEXPLICIT_HEAVY_ATOM_ROTAMER_SCHEMA_READY=true\nBACKBONE_CONDITIONING_AUDIT_READY=true\nPROBABILITY_NORMALIZATION_AUDIT_READY=true\nREAL_ROTAMER_LIBRARY_DATA_PRESENT=false\nROTAMER_FEASIBILITY_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
