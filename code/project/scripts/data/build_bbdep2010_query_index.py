#!/usr/bin/env python3
"""Build and roundtrip-audit the real BBDep2010 random-access query index."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import tempfile
from pathlib import Path

from foldbindrl.rotamer_library.bbdep2010 import EXPECTED_RESIDUES, THREE_TO_ONE
from foldbindrl.rotamer_library.bbdep_index import (
    BBDepIndexBuilder, BBDepIndexError, BBDepIndexReader, INDEX_CONTRACT,
    canonical_json, sha256_file,
)


def canonical_bytes(document):
    return canonical_json(document).encode("utf-8") + b"\n"


def install_exact(source: Path, destination: Path):
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        if sha256_file(source) != sha256_file(destination):
            raise BBDepIndexError(f"existing index resource differs: {destination}")
        return
    temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
    shutil.copyfile(source, temporary); os.replace(temporary, destination)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--work-root", default=Path("/tmp/a_x"), type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    temporary_index = None
    try:
        project, manifest_path = args.project_root.resolve(), args.manifest.resolve()
        work_root = args.work_root.resolve()
        if not work_root.is_relative_to(Path("/tmp/a_x").resolve()):
            raise BBDepIndexError("work-root must remain inside /tmp/a_x")
        resource_root = project / "resources" / "rotamer_library"
        if not manifest_path.is_file() or not manifest_path.is_relative_to(resource_root):
            raise BBDepIndexError("import manifest must exist inside rotamer_library resources")
        manifest_bytes = manifest_path.read_bytes(); manifest_sha = hashlib.sha256(manifest_bytes).hexdigest()
        manifest = json.loads(manifest_bytes)
        if manifest.get("contract") != "bbdep2010-chi-statistics-import-manifest-v1" \
                or manifest.get("atom_coordinates_present") is not False:
            raise BBDepIndexError("unsupported BBDep chi-statistics import manifest")
        normalized = (resource_root / str(manifest["normalized_statistics_file"])).resolve()
        if not normalized.is_file() or not normalized.is_relative_to(resource_root):
            raise BBDepIndexError("normalized statistics path is absent or unsafe")
        request = {
            "contract": "bbdep2010-query-index-request-v1",
            "index_contract": INDEX_CONTRACT,
            "source_manifest_sha256": manifest_sha,
            "source_normalized_sha256": manifest["normalized_statistics_sha256"],
        }
        request_key = hashlib.sha256(canonical_bytes(request)).hexdigest()
        descriptor, temporary_name = tempfile.mkstemp(
            prefix="bbdep2010_index.", suffix=".sqlite", dir=work_root
        )
        os.close(descriptor)
        temporary_index = Path(temporary_name)
        temporary_index.unlink()
        audit = BBDepIndexBuilder().build(
            normalized_path=normalized, index_path=temporary_index,
            source_manifest_sha256=manifest_sha,
            expected_normalized_sha256=str(manifest["normalized_statistics_sha256"]),
            expected_record_count=int(manifest["record_count"]),
        )
        query_counts, top_probabilities = {}, {}
        with BBDepIndexReader(temporary_index) as reader:
            for residue_name in sorted(EXPECTED_RESIDUES):
                aa = THREE_TO_ONE[residue_name]
                result = reader.query(aa, -60.0, -40.0, limit=3)
                query_counts[aa] = len(result); top_probabilities[aa] = result[0].probability
        index_destination = (
            project / "cache" / "rotamer_indices" / f"{audit.index_sha256}.sqlite"
        )
        artifact = {
            "contract": "bbdep2010-query-index-artifact-v1",
            "library_id": manifest["library_id"], "request_key": request_key,
            "source_manifest_sha256": manifest_sha,
            "source_normalized_sha256": audit.source_normalized_sha256,
            "index_path": str(index_destination), "index_sha256": audit.index_sha256,
            "record_count": audit.record_count,
            "probability_group_count": audit.probability_group_count,
            "backbone_bin_count": audit.backbone_bin_count,
            "amino_acid_record_counts": audit.amino_acid_record_counts,
            "helix_bin_query_counts": query_counts,
            "helix_bin_top_probabilities": top_probabilities,
            "random_access_query_ready": True,
            "coordinate_expansion_ready": False,
            "production_rotamer_provider_ready": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        artifact_payload = canonical_bytes(artifact)
        artifact_sha = hashlib.sha256(artifact_payload).hexdigest()
        artifact_destination = project / "cache" / "rotamer_index_manifests" / f"{artifact_sha}.json"
        if args.write:
            install_exact(temporary_index, index_destination)
            artifact_tmp = work_root / f"bbdep2010_index_artifact.{os.getpid()}.json"
            artifact_tmp.write_bytes(artifact_payload)
            try: install_exact(artifact_tmp, artifact_destination)
            finally: artifact_tmp.unlink(missing_ok=True)
        print(json.dumps({
            "status": "PASS", **artifact, "artifact_sha256": artifact_sha,
            "artifact_path": str(artifact_destination) if args.write else None,
            "index_size_bytes": temporary_index.stat().st_size,
            "roundtrip_verified": True, "written": args.write,
            "rotamer_feasibility_status": "PENDING_HEAVY_ATOM_COORDINATE_EXPANSION",
        }, sort_keys=True)); return 0
    except (BBDepIndexError, OSError, ValueError, TypeError, KeyError, json.JSONDecodeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1
    finally:
        if temporary_index is not None: temporary_index.unlink(missing_ok=True)


if __name__ == "__main__": sys.exit(main())
