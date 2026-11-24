#!/usr/bin/env bash
# FoldBindRL_next Stage 10D: authorized BBDep2010 Simple-18 default-5% raw importer and chi-statistics audit.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/51_initialize_bbdep2010_simple18_importer.log"
    local payload="${log_root}/payload.51.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10D_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10D_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/contract.py" ] || \
       [ ! -f "$project/src/foldbindrl/rotamer_library/provider.py" ]; then
        printf 'STAGE_10D_STATUS=FAIL\nRC=501\nREASON=STAGE_9I_OR_9J_ROTAMER_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 501
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.rotamer_library.contract import CHI_COUNTS' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10D_STATUS=FAIL\nRC=502\nREASON=PROJECT_DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 502
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 503

    cat >"$payload/src/foldbindrl/rotamer_library/bbdep2010.py" <<'PY'
"""Strict parser for the licensed BBDep2010 Simple-18 traditional rotamer table."""

from __future__ import annotations

import hashlib
import json
import math
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import BinaryIO, Iterable, TextIO

from .contract import CHI_COUNTS


class BBDep2010Error(ValueError):
    pass


THREE_TO_ONE = {
    "ARG": "R", "ASN": "N", "ASP": "D", "CYS": "C", "GLN": "Q", "GLU": "E",
    "HIS": "H", "ILE": "I", "LEU": "L", "LYS": "K", "MET": "M", "PHE": "F",
    "PRO": "P", "SER": "S", "THR": "T", "TRP": "W", "TYR": "Y", "VAL": "V",
}
EXPECTED_RESIDUES = frozenset(THREE_TO_ONE)
# The official SimpleOpt2-5 table declares three PRO chi degrees with bins [2,1,1].
# Stage 9I's generic coordinate contract has two independent proline chis; the later
# closed-ring builder must reconcile that geometry without discarding official columns.
BBDEP_CHI_COUNTS = {**CHI_COUNTS, "P": 3}


@dataclass(frozen=True, slots=True)
class BBDep2010ImportAudit:
    source_table_sha256: str
    normalized_sha256: str
    record_count: int
    probability_group_count: int
    backbone_bin_count: int
    maximum_probability_sum_error: float
    residue_record_counts: dict[str, int]
    residue_chi_counts: dict[str, int]


def _canonical_line(document: dict) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8") + b"\n"


def _float(value: str, *, name: str, line_number: int) -> float:
    try:
        result = float(value)
    except ValueError as error:
        raise BBDep2010Error(f"invalid {name} at source line {line_number}") from error
    if not math.isfinite(result):
        raise BBDep2010Error(f"non-finite {name} at source line {line_number}")
    return result


def parse_bbdep2010_simple18(source: TextIO, normalized: BinaryIO) -> BBDep2010ImportAudit:
    """Stream-parse ALL.bbdep.rotamers.lib and emit compact normalized JSONL statistics."""
    source_digest, normalized_digest = hashlib.sha256(), hashlib.sha256()
    residue_counts: Counter[str] = Counter()
    probability_sums: defaultdict[tuple[str, int, int], float] = defaultdict(float)
    backbone_bins = set()
    seen_rotamers = set()
    observed_header_chi_counts: dict[str, int] = {}
    current_header_residue: str | None = None
    current_header_chi_count: int | None = None
    record_count = 0
    for line_number, raw_line in enumerate(source, start=1):
        source_digest.update(raw_line.encode("utf-8"))
        stripped = raw_line.strip()
        if not stripped:
            continue
        if stripped.startswith("#"):
            residue_prefix = "# Residue type"
            residue_value = stripped[len(residue_prefix):].strip() if stripped.startswith(residue_prefix) else ""
            if residue_value in EXPECTED_RESIDUES:
                current_header_residue = residue_value
                current_header_chi_count = None
            elif stripped.startswith("# Number of chi angles (degrees of freedom)"):
                try:
                    current_header_chi_count = int(stripped.split()[-1])
                except ValueError as error:
                    raise BBDep2010Error(f"invalid chi-count header at source line {line_number}") from error
            continue
        fields = stripped.split()
        if len(fields) != 17:
            raise BBDep2010Error(
                f"expected 17 whitespace-separated columns at source line {line_number}; observed {len(fields)}"
            )
        residue_name = fields[0].upper()
        if residue_name not in THREE_TO_ONE:
            raise BBDep2010Error(
                f"unexpected residue category {residue_name!r}; select Simple Mode, All 18, default 5%-stepdown"
            )
        amino_acid = THREE_TO_ONE[residue_name]
        if current_header_residue != residue_name or current_header_chi_count is None:
            raise BBDep2010Error(f"missing or mismatched residue chi-count header at source line {line_number}")
        chi_count = current_header_chi_count
        expected_chi_count = BBDEP_CHI_COUNTS[amino_acid]
        if chi_count != expected_chi_count:
            raise BBDep2010Error(
                f"official chi-count header mismatch for {residue_name}: expected {expected_chi_count}, observed {chi_count}"
            )
        previous_chi_count = observed_header_chi_counts.setdefault(residue_name, chi_count)
        if previous_chi_count != chi_count:
            raise BBDep2010Error(f"inconsistent chi-count headers for {residue_name}")
        try:
            phi_bin, psi_bin, observation_count = int(fields[1]), int(fields[2]), int(fields[3])
            rotamer_bins = tuple(int(value) for value in fields[4:8])
        except ValueError as error:
            raise BBDep2010Error(f"invalid integer column at source line {line_number}") from error
        if not (-180 <= phi_bin <= 180 and -180 <= psi_bin <= 180):
            raise BBDep2010Error(f"phi/psi bin outside [-180,180] at source line {line_number}")
        if phi_bin % 10 or psi_bin % 10:
            raise BBDep2010Error(f"phi/psi bin is not on the 10-degree grid at source line {line_number}")
        if observation_count < 0 or any(value < 0 or value > 36 for value in rotamer_bins):
            raise BBDep2010Error(f"invalid count or rotamer-bin identifier at source line {line_number}")
        if any(value == 0 for value in rotamer_bins[:chi_count]) \
                or any(value != 0 for value in rotamer_bins[chi_count:]):
            raise BBDep2010Error(f"rotamer-bin dimensionality mismatch at source line {line_number}")
        probability = _float(fields[8], name="probability", line_number=line_number)
        chi_means_all = tuple(_float(value, name="chi mean", line_number=line_number) for value in fields[9:13])
        chi_sigmas_all = tuple(_float(value, name="chi sigma", line_number=line_number) for value in fields[13:17])
        if not 0.0 <= probability <= 1.0:
            raise BBDep2010Error(f"probability outside [0,1] at source line {line_number}")
        if any(abs(value) > 360.0 for value in chi_means_all[:chi_count]) \
                or any(value < 0.0 or value > 180.0 for value in chi_sigmas_all[:chi_count]):
            raise BBDep2010Error(f"chi mean/sigma outside supported range at source line {line_number}")
        if any(value != 0.0 for value in chi_means_all[chi_count:] + chi_sigmas_all[chi_count:]):
            raise BBDep2010Error(f"inactive chi columns must be zero at source line {line_number}")
        identity = (amino_acid, phi_bin, psi_bin, rotamer_bins[:chi_count])
        if identity in seen_rotamers:
            raise BBDep2010Error(f"duplicate residue/backbone/rotamer row at source line {line_number}")
        seen_rotamers.add(identity)
        group = (amino_acid, phi_bin, psi_bin)
        probability_sums[group] += probability
        backbone_bins.add((phi_bin, psi_bin))
        residue_counts[residue_name] += 1
        document = {
            "amino_acid": amino_acid,
            "chi_mean_degrees": list(chi_means_all[:chi_count]),
            "chi_sigma_degrees": list(chi_sigmas_all[:chi_count]),
            "observation_count": observation_count,
            "phi_bin": phi_bin,
            "probability": probability,
            "psi_bin": psi_bin,
            "residue_name": residue_name,
            "rotamer_bins": list(rotamer_bins[:chi_count]),
            "source_line": line_number,
        }
        encoded = _canonical_line(document)
        normalized.write(encoded); normalized_digest.update(encoded)
        record_count += 1
    if set(residue_counts) != EXPECTED_RESIDUES:
        missing, unexpected = EXPECTED_RESIDUES - set(residue_counts), set(residue_counts) - EXPECTED_RESIDUES
        raise BBDep2010Error(
            f"Simple-18 residue coverage mismatch; missing={sorted(missing)}, unexpected={sorted(unexpected)}"
        )
    if not record_count or not probability_sums:
        raise BBDep2010Error("BBDep2010 table contains no data rows")
    maximum_error = max(abs(total - 1.0) for total in probability_sums.values())
    if maximum_error > 0.02:
        raise BBDep2010Error(f"probability normalization error exceeds 0.02; maximum={maximum_error:.8f}")
    return BBDep2010ImportAudit(
        source_table_sha256=source_digest.hexdigest(),
        normalized_sha256=normalized_digest.hexdigest(),
        record_count=record_count,
        probability_group_count=len(probability_sums),
        backbone_bin_count=len(backbone_bins),
        maximum_probability_sum_error=float(maximum_error),
        residue_record_counts=dict(sorted(residue_counts.items())),
        residue_chi_counts=dict(sorted(observed_header_chi_counts.items())),
    )
PY

    cat >"$payload/scripts/data/import_bbdep2010_simple18.py" <<'PY'
#!/usr/bin/env python3
"""Import an authorized BBDep2010 Simple-18 default-5% download without inventing atom coordinates."""

from __future__ import annotations

import argparse
import bz2
import gzip
import hashlib
import json
import lzma
import os
import shutil
import sys
import tarfile
import tempfile
import zipfile
from pathlib import Path, PurePosixPath

from foldbindrl.rotamer_library.bbdep2010 import BBDep2010Error, parse_bbdep2010_simple18


LIBRARY_ID = "bbdep2010_simple18_default5_chi_v1"
TABLE_NAME = "ALL.bbdep.rotamers.lib"
CITATION = (
    "Shapovalov MS, Dunbrack RL Jr. A smoothed backbone-dependent rotamer library for proteins "
    "derived from adaptive kernel density estimates and regressions. Structure. 2011;19:844-858."
)
LICENSE_URL = "https://dunbrack.fccc.edu/lab/bbdep2010_lic"
SOURCE_URL = "https://dunbrack.fccc.edu/lab/bbdep2010"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def canonical(document: dict) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8") + b"\n"


def safe_archive_member(name: str) -> bool:
    path = PurePosixPath(name.replace("\\", "/"))
    return bool(path.parts) and not path.is_absolute() and ".." not in path.parts


def extract_table(source: Path, work_root: Path) -> Path:
    work_root.mkdir(parents=True, exist_ok=True)
    output = Path(tempfile.mkstemp(prefix="bbdep2010_table.", suffix=".lib", dir=work_root)[1])
    try:
        if source.name.lower().endswith(".lib"):
            shutil.copyfile(source, output); return output
        if zipfile.is_zipfile(source):
            with zipfile.ZipFile(source) as archive:
                members = [item for item in archive.infolist() if not item.is_dir() 
                           and safe_archive_member(item.filename)
                           and PurePosixPath(item.filename).name == TABLE_NAME]
                if len(members) != 1:
                    raise BBDep2010Error(f"archive must contain exactly one {TABLE_NAME}; observed {len(members)}")
                with archive.open(members[0]) as incoming, output.open("wb") as outgoing:
                    shutil.copyfileobj(incoming, outgoing)
                return output
        if tarfile.is_tarfile(source):
            with tarfile.open(source, "r:*") as archive:
                members = [item for item in archive.getmembers() if item.isfile()
                           and safe_archive_member(item.name)
                           and PurePosixPath(item.name).name == TABLE_NAME]
                if len(members) != 1:
                    raise BBDep2010Error(f"archive must contain exactly one {TABLE_NAME}; observed {len(members)}")
                incoming = archive.extractfile(members[0])
                if incoming is None:
                    raise BBDep2010Error("selected table member cannot be read")
                with incoming, output.open("wb") as outgoing:
                    shutil.copyfileobj(incoming, outgoing)
                return output
        compressed_openers = {".gz": gzip.open, ".bz2": bz2.open, ".xz": lzma.open}
        if source.suffix.lower() in compressed_openers:
            with compressed_openers[source.suffix.lower()](source, "rb") as incoming, output.open("wb") as outgoing:
                shutil.copyfileobj(incoming, outgoing)
            return output
        raise BBDep2010Error("source must be the downloaded ZIP/TAR archive or ALL.bbdep.rotamers.lib")
    except Exception:
        output.unlink(missing_ok=True)
        raise


def install_exact(source: Path, destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        if sha256_file(source) != sha256_file(destination):
            raise BBDep2010Error(f"existing resource differs and will not be overwritten: {destination}")
        return
    temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
    shutil.copyfile(source, temporary); os.replace(temporary, destination)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--work-root", default=Path("/tmp/a_x"), type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    table_tmp = normalized_tmp = None
    try:
        project, source = args.project_root.resolve(), args.source.resolve()
        if not project.is_dir() or not source.is_file():
            raise BBDep2010Error("project root or authorized download source does not exist")
        if not args.work_root.resolve().is_relative_to(Path("/tmp/a_x").resolve()):
            raise BBDep2010Error("work-root must remain inside /tmp/a_x")
        source_sha = sha256_file(source)
        table_tmp = extract_table(source, args.work_root.resolve())
        normalized_tmp = Path(tempfile.mkstemp(
            prefix="bbdep2010_normalized.", suffix=".jsonl", dir=args.work_root.resolve(),
        )[1])
        with table_tmp.open("r", encoding="utf-8", newline="") as incoming, normalized_tmp.open("wb") as outgoing:
            audit = parse_bbdep2010_simple18(incoming, outgoing)
        if sha256_file(table_tmp) != audit.source_table_sha256 \
                or sha256_file(normalized_tmp) != audit.normalized_sha256:
            raise BBDep2010Error("post-parse SHA256 verification failed")
        resource_root = project / "resources" / "rotamer_library"
        release_root = resource_root / "raw" / "bbdep2010_simple18_default5"
        suffix = "".join(source.suffixes[-2:]) or source.suffix or ".bin"
        safe_source_name = f"{source_sha}{suffix.lower()}"
        source_destination = release_root / "source" / safe_source_name
        table_destination = release_root / "tables" / TABLE_NAME
        normalized_destination = resource_root / "normalized" / "bbdep2010_simple18_default5" / "rotamer_statistics.jsonl"
        manifest_destination = resource_root / "manifests" / "bbdep2010_simple18_default5_import.json"
        attribution_destination = release_root / "ATTRIBUTION.md"
        manifest = {
            "contract": "bbdep2010-chi-statistics-import-manifest-v1",
            "library_id": LIBRARY_ID,
            "source_name": "Dunbrack 2010 Backbone-dependent Rotamer Library",
            "source_version": "2010 Simple Mode, 18 residue types, default 5%-stepdown",
            "downloaded_filename": source.name,
            "download_selection": {
                "mode": "SIMPLE", "residue_category_count": 18, "stepdown_percent": 5,
            },
            "source_url": SOURCE_URL,
            "license": "BBDep2010 license terms accepted by the downloading institution",
            "license_url": LICENSE_URL,
            "citation": CITATION,
            "source_archive_file": str(source_destination.relative_to(resource_root)),
            "source_archive_sha256": source_sha,
            "source_table_file": str(table_destination.relative_to(resource_root)),
            "source_table_sha256": audit.source_table_sha256,
            "normalized_statistics_file": str(normalized_destination.relative_to(resource_root)),
            "normalized_statistics_sha256": audit.normalized_sha256,
            "record_count": audit.record_count,
            "probability_group_count": audit.probability_group_count,
            "backbone_bin_count": audit.backbone_bin_count,
            "maximum_probability_sum_error": audit.maximum_probability_sum_error,
            "residue_record_counts": audit.residue_record_counts,
            "residue_chi_counts": audit.residue_chi_counts,
            "angle_unit": "DEGREE",
            "backbone_conditioning": "PHI_PSI_BINNED",
            "atom_coordinates_present": False,
            "explicit_heavy_atom_library_ready": False,
            "production_rotamer_provider_ready": False,
        }
        if args.write:
            install_exact(source, source_destination)
            install_exact(table_tmp, table_destination)
            install_exact(normalized_tmp, normalized_destination)
            attribution = (
                "# BBDep2010 Attribution\n\n" + CITATION + "\n\n"
                "The source archive was downloaded after institutional acceptance of the BBDep2010 license terms.\n"
                f"License: {LICENSE_URL}\nSource: {SOURCE_URL}\n"
            ).encode("utf-8")
            attribution_tmp = args.work_root.resolve() / f"bbdep2010_attribution.{os.getpid()}.md"
            attribution_tmp.write_bytes(attribution)
            try: install_exact(attribution_tmp, attribution_destination)
            finally: attribution_tmp.unlink(missing_ok=True)
            manifest_payload = canonical(manifest)
            manifest_tmp = args.work_root.resolve() / f"bbdep2010_manifest.{os.getpid()}.json"
            manifest_tmp.write_bytes(manifest_payload)
            try: install_exact(manifest_tmp, manifest_destination)
            finally: manifest_tmp.unlink(missing_ok=True)
        print(json.dumps({
            "status": "PASS", **manifest,
            "manifest_path": str(manifest_destination) if args.write else None,
            "written": args.write,
            "chi_statistics_ready": True,
            "coordinate_expansion_pending": True,
            "rotamer_feasibility_status": "PENDING_HEAVY_ATOM_COORDINATE_EXPANSION",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }, sort_keys=True)); return 0
    except (BBDep2010Error, EOFError, OSError, UnicodeError, tarfile.TarError, zipfile.BadZipFile) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1
    finally:
        if table_tmp is not None: table_tmp.unlink(missing_ok=True)
        if normalized_tmp is not None: normalized_tmp.unlink(missing_ok=True)


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/rotamer_library/test_bbdep2010_import.py" <<'PY'
import io

from foldbindrl.rotamer_library.bbdep2010 import (
    BBDEP_CHI_COUNTS, EXPECTED_RESIDUES, THREE_TO_ONE, parse_bbdep2010_simple18,
)


def test_simple18_table_is_normalized_without_atom_invention():
    lines = ["# fixture generated from the documented 17-column format\n"]
    for residue_name in sorted(EXPECTED_RESIDUES):
        chi_count = BBDEP_CHI_COUNTS[THREE_TO_ONE[residue_name]]
        lines.append(f"# Residue type\t{residue_name}\n")
        lines.append(f"# Number of chi angles (degrees of freedom)\t{chi_count}\n")
        bins = [1] * chi_count + [0] * (4 - chi_count)
        means = [60.0] * chi_count + [0.0] * (4 - chi_count)
        sigmas = [8.0] * chi_count + [0.0] * (4 - chi_count)
        fields = [residue_name, -60, -40, 100, *bins, 1.0, *means, *sigmas]
        lines.append(" ".join(str(value) for value in fields) + "\n")
    source = io.StringIO("".join(lines)); normalized = io.BytesIO()
    audit = parse_bbdep2010_simple18(source, normalized)
    assert audit.record_count == 18
    assert audit.probability_group_count == 18
    assert audit.maximum_probability_sum_error == 0.0
    assert b'"atoms"' not in normalized.getvalue()
    assert b'"chi_mean_degrees"' in normalized.getvalue()
    proline = [line for line in normalized.getvalue().splitlines() if b'"residue_name":"PRO"' in line]
    assert len(proline) == 1 and b'"rotamer_bins":[1,1,1]' in proline[0]
    assert audit.residue_chi_counts["PRO"] == 3
PY

    cat >"$payload/docs/architecture/bbdep2010_simple18_import.md" <<'MD'
# BBDep2010 Simple-18 Import Boundary

Stage 10D imports only an institution-authorized **Simple Mode / All 18 standard amino acids / default 5%-stepdown**
download. It keeps the source archive, SHA256, citation, license URL, unmodified `ALL.bbdep.rotamers.lib`, and a compact
normalized JSONL representation of residue type, phi/psi bins, rotamer bins, probability, chi means, and chi sigmas.

The BBDep table contains empirical torsion statistics, not explicit side-chain heavy-atom Cartesian coordinates. Therefore
this stage does not claim that Stage 9I's explicit-coordinate contract is satisfied. A later coordinate-expansion stage must
combine these chi distributions with audited residue geometry templates, build candidate heavy atoms in the local backbone
frame, and perform target/scaffold clash and interaction feasibility checks. Until that happens the deferred provider remains
blocked and neither production MCTS nor RL replay is enabled.

The official `SimpleOpt2-5.zip` table self-declares three chi degrees for PRO with discrete-bin counts `[2,1,1]`. The importer
uses the per-residue `Number of chi angles (degrees of freedom)` header and cross-checks it against the expected Simple-18
schema. This is distinct from Stage 9I's two-independent-degree coordinate contract: the later geometry expander must retain
all three official PRO columns while enforcing closed-ring consistency rather than treating chi2 and chi3 as free samples.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10D_STATUS=FAIL\nRC=504\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 504
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10D_STATUS=FAIL\nRC=505\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 505
    fi
    chmod 750 "$project/scripts/data/import_bbdep2010_simple18.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_10D_STATUS=FAIL\nRC=506\nTEST_RC=%s\nREASON=BBDEP_IMPORTER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 506
    fi
    printf 'STAGE_10D_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nAUTHORIZED_BBDEP_SOURCE_BOUNDARY_READY=true\nSIMPLE18_DEFAULT5_STRICT_PARSER_READY=true\nSELF_DESCRIBED_CHI_HEADER_READY=true\nBBDEP_PROLINE_THREE_CHI_READY=true\nRAW_ARCHIVE_PRESERVATION_READY=true\nLICENSE_AND_CITATION_PROVENANCE_READY=true\nPHI_PSI_CHI_STATISTICS_READY=true\nARCHIVE_PATH_TRAVERSAL_BLOCKED=true\nREAL_BBDEP_DATA_PRESENT=false\nEXPLICIT_HEAVY_ATOM_COORDINATES_READY=false\nCOORDINATE_EXPANSION_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
