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
