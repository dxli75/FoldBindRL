#!/usr/bin/env bash
# FoldBindRL_next Stage 10E: deterministic SQLite query index for imported BBDep2010 chi statistics.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/54_initialize_bbdep2010_query_index.log"
    local payload="${log_root}/payload.54.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/rotamer_library/bbdep2010.py" ] || \
       [ ! -f "$project/resources/rotamer_library/manifests/bbdep2010_simple18_default5_import.json" ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=541\nREASON=STAGE_10D_R2_OR_REAL_BBDEP_IMPORT_MISSING\nLOG=%s\n' "$log_file"; return 541
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import json, sqlite3, pytest; from foldbindrl.rotamer_library.bbdep2010 import BBDEP_CHI_COUNTS' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=542\nREASON=PROJECT_OR_SQLITE_DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 542
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=543\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"; return 543
    fi
    mkdir -p "$payload/src/foldbindrl/rotamer_library" "$payload/scripts/data" \
        "$payload/tests/unit/rotamer_library" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 543

    cat >"$payload/src/foldbindrl/rotamer_library/bbdep_index.py" <<'PY'
"""Deterministic random-access index for normalized BBDep2010 chi statistics."""

from __future__ import annotations

import hashlib
import json
import math
import sqlite3
from collections import Counter, defaultdict
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from .bbdep2010 import BBDEP_CHI_COUNTS, THREE_TO_ONE


INDEX_CONTRACT = "bbdep2010-sqlite-query-index-v1"
STATISTIC_KEYS = frozenset({
    "amino_acid", "chi_mean_degrees", "chi_sigma_degrees", "observation_count",
    "phi_bin", "probability", "psi_bin", "residue_name", "rotamer_bins", "source_line",
})
EXPECTED_AMINO_ACIDS = frozenset(THREE_TO_ONE.values())


class BBDepIndexError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class BBDepRotamerStatistic:
    amino_acid: str
    phi_bin: int
    psi_bin: int
    rank: int
    probability: float
    observation_count: int
    rotamer_bins: tuple[int, ...]
    chi_mean_degrees: tuple[float, ...]
    chi_sigma_degrees: tuple[float, ...]


@dataclass(frozen=True, slots=True)
class BBDepIndexAudit:
    record_count: int
    probability_group_count: int
    backbone_bin_count: int
    amino_acid_record_counts: dict[str, int]
    source_normalized_sha256: str
    index_sha256: str


def sha256_file(path: str | Path) -> str:
    digest = hashlib.sha256()
    with Path(path).open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def canonical_json(value: Any) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def nearest_backbone_bin(angle_degrees: float) -> int:
    value = float(angle_degrees)
    if not math.isfinite(value):
        raise BBDepIndexError("backbone angle must be finite")
    wrapped = ((value + 180.0) % 360.0) - 180.0
    result = int(math.floor((wrapped + 5.0) / 10.0) * 10)
    return -180 if result >= 180 else result


class BBDepIndexBuilder:
    def build(
        self, *, normalized_path: str | Path, index_path: str | Path,
        source_manifest_sha256: str, expected_normalized_sha256: str,
        expected_record_count: int,
    ) -> BBDepIndexAudit:
        source, output = Path(normalized_path).resolve(), Path(index_path).resolve()
        if not source.is_file() or output.exists():
            raise BBDepIndexError("normalized source must exist and index output must be absent")
        observed_source_sha = sha256_file(source)
        if observed_source_sha != expected_normalized_sha256:
            raise BBDepIndexError("normalized chi-statistics SHA256 differs from import manifest")
        output.parent.mkdir(parents=True, exist_ok=True)
        connection = sqlite3.connect(output)
        record_count = 0
        group_counts: defaultdict[tuple[str, int, int], int] = defaultdict(int)
        group_previous_probability: dict[tuple[str, int, int], float] = {}
        amino_counts: Counter[str] = Counter()
        backbone_bins = set()
        batch = []
        try:
            connection.executescript("""
                PRAGMA page_size=4096;
                PRAGMA journal_mode=OFF;
                PRAGMA synchronous=OFF;
                PRAGMA temp_store=MEMORY;
                CREATE TABLE metadata (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID;
                CREATE TABLE rotamers (
                    amino_acid TEXT NOT NULL,
                    phi_bin INTEGER NOT NULL,
                    psi_bin INTEGER NOT NULL,
                    rank INTEGER NOT NULL,
                    probability REAL NOT NULL,
                    observation_count INTEGER NOT NULL,
                    rotamer_bins TEXT NOT NULL,
                    chi_mean_degrees TEXT NOT NULL,
                    chi_sigma_degrees TEXT NOT NULL,
                    PRIMARY KEY (amino_acid, phi_bin, psi_bin, rank)
                ) WITHOUT ROWID;
            """)
            with source.open("r", encoding="utf-8") as stream:
                for line_number, line in enumerate(stream, start=1):
                    if not line.strip():
                        continue
                    try:
                        row = json.loads(line)
                    except json.JSONDecodeError as error:
                        raise BBDepIndexError(f"invalid normalized JSON at line {line_number}") from error
                    if set(row) != STATISTIC_KEYS:
                        raise BBDepIndexError(f"normalized statistic key mismatch at line {line_number}")
                    amino_acid = str(row["amino_acid"])
                    residue_name = str(row["residue_name"])
                    if amino_acid not in EXPECTED_AMINO_ACIDS or THREE_TO_ONE.get(residue_name) != amino_acid:
                        raise BBDepIndexError(f"residue identity mismatch at line {line_number}")
                    phi_bin, psi_bin = int(row["phi_bin"]), int(row["psi_bin"])
                    if not (-180 <= phi_bin <= 180 and -180 <= psi_bin <= 180) \
                            or phi_bin % 10 or psi_bin % 10:
                        raise BBDepIndexError(f"invalid backbone bin at line {line_number}")
                    probability = float(row["probability"])
                    observation_count = int(row["observation_count"])
                    bins = tuple(int(value) for value in row["rotamer_bins"])
                    means = tuple(float(value) for value in row["chi_mean_degrees"])
                    sigmas = tuple(float(value) for value in row["chi_sigma_degrees"])
                    expected_chi_count = BBDEP_CHI_COUNTS[amino_acid]
                    if len(bins) != expected_chi_count or len(means) != expected_chi_count \
                            or len(sigmas) != expected_chi_count:
                        raise BBDepIndexError(f"chi dimensionality mismatch at line {line_number}")
                    if not 0.0 <= probability <= 1.0 or observation_count < 0 \
                            or any(value <= 0 for value in bins) \
                            or any(not math.isfinite(value) for value in means + sigmas) \
                            or any(value < 0.0 for value in sigmas):
                        raise BBDepIndexError(f"invalid rotamer statistic at line {line_number}")
                    group = (amino_acid, phi_bin, psi_bin)
                    previous = group_previous_probability.get(group)
                    if previous is not None and probability > previous + 1e-12:
                        raise BBDepIndexError(f"rotamers are not probability-sorted at line {line_number}")
                    group_previous_probability[group] = probability
                    rank = group_counts[group]; group_counts[group] += 1
                    batch.append((
                        amino_acid, phi_bin, psi_bin, rank, probability, observation_count,
                        canonical_json(bins), canonical_json(means), canonical_json(sigmas),
                    ))
                    amino_counts[amino_acid] += 1; backbone_bins.add((phi_bin, psi_bin)); record_count += 1
                    if len(batch) >= 20000:
                        connection.executemany("INSERT INTO rotamers VALUES (?,?,?,?,?,?,?,?,?)", batch); batch.clear()
            if batch:
                connection.executemany("INSERT INTO rotamers VALUES (?,?,?,?,?,?,?,?,?)", batch)
            if record_count != int(expected_record_count):
                raise BBDepIndexError(
                    f"normalized record count differs from manifest: {record_count} != {expected_record_count}"
                )
            if set(amino_counts) != EXPECTED_AMINO_ACIDS:
                raise BBDepIndexError("query index lacks one or more Simple-18 residue types")
            metadata = {
                "contract": INDEX_CONTRACT,
                "source_manifest_sha256": source_manifest_sha256,
                "source_normalized_sha256": observed_source_sha,
                "record_count": str(record_count),
                "probability_group_count": str(len(group_counts)),
                "backbone_bin_count": str(len(backbone_bins)),
                "amino_acid_record_counts": canonical_json(dict(sorted(amino_counts.items()))),
            }
            connection.executemany("INSERT INTO metadata VALUES (?,?)", sorted(metadata.items()))
            connection.commit(); connection.execute("VACUUM"); connection.commit()
        except Exception:
            connection.close(); output.unlink(missing_ok=True); raise
        finally:
            try: connection.close()
            except sqlite3.Error: pass
        return BBDepIndexAudit(
            record_count=record_count, probability_group_count=len(group_counts),
            backbone_bin_count=len(backbone_bins), amino_acid_record_counts=dict(sorted(amino_counts.items())),
            source_normalized_sha256=observed_source_sha, index_sha256=sha256_file(output),
        )


class BBDepIndexReader:
    def __init__(self, index_path: str | Path) -> None:
        self.path = Path(index_path).resolve()
        if not self.path.is_file():
            raise BBDepIndexError("BBDep query index does not exist")
        self.connection = sqlite3.connect(f"file:{self.path.as_posix()}?mode=ro", uri=True)
        metadata = dict(self.connection.execute("SELECT key,value FROM metadata"))
        if metadata.get("contract") != INDEX_CONTRACT:
            self.connection.close(); raise BBDepIndexError("unsupported BBDep query-index contract")
        self.metadata: Mapping[str, str] = metadata

    def close(self) -> None:
        self.connection.close()

    def __enter__(self): return self
    def __exit__(self, exc_type, exc, traceback): self.close()

    def query(self, amino_acid: str, phi_degrees: float, psi_degrees: float, *, limit: int | None = None):
        aa = str(amino_acid).upper()
        if aa not in EXPECTED_AMINO_ACIDS:
            raise BBDepIndexError("BBDep query requires one of the 18 flexible side-chain amino acids")
        if limit is not None and limit < 1:
            raise BBDepIndexError("query limit must be positive")
        phi_bin, psi_bin = nearest_backbone_bin(phi_degrees), nearest_backbone_bin(psi_degrees)
        sql = (
            "SELECT amino_acid,phi_bin,psi_bin,rank,probability,observation_count,"
            "rotamer_bins,chi_mean_degrees,chi_sigma_degrees FROM rotamers "
            "WHERE amino_acid=? AND phi_bin=? AND psi_bin=? ORDER BY rank"
        )
        parameters: list[Any] = [aa, phi_bin, psi_bin]
        if limit is not None:
            sql += " LIMIT ?"; parameters.append(int(limit))
        rows = self.connection.execute(sql, parameters).fetchall()
        if not rows:
            raise BBDepIndexError(f"no rotamers for {aa} at phi={phi_bin}, psi={psi_bin}")
        return tuple(BBDepRotamerStatistic(
            amino_acid=row[0], phi_bin=row[1], psi_bin=row[2], rank=row[3],
            probability=row[4], observation_count=row[5],
            rotamer_bins=tuple(json.loads(row[6])),
            chi_mean_degrees=tuple(json.loads(row[7])),
            chi_sigma_degrees=tuple(json.loads(row[8])),
        ) for row in rows)
PY

    cat >"$payload/scripts/data/build_bbdep2010_query_index.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/rotamer_library/test_bbdep_index.py" <<'PY'
import hashlib
import json
from pathlib import Path

import pytest

from foldbindrl.rotamer_library.bbdep2010 import BBDEP_CHI_COUNTS, EXPECTED_RESIDUES, THREE_TO_ONE
from foldbindrl.rotamer_library.bbdep_index import BBDepIndexBuilder, BBDepIndexReader, nearest_backbone_bin


def test_index_build_and_periodic_nearest_query(tmp_path: Path):
    normalized = tmp_path / "statistics.jsonl"
    rows = []
    for residue_name in sorted(EXPECTED_RESIDUES):
        aa = THREE_TO_ONE[residue_name]; count = BBDEP_CHI_COUNTS[aa]
        rows.append({
            "amino_acid": aa, "chi_mean_degrees": [60.0] * count,
            "chi_sigma_degrees": [8.0] * count, "observation_count": 10,
            "phi_bin": -180, "probability": 1.0, "psi_bin": -180,
            "residue_name": residue_name, "rotamer_bins": [1] * count, "source_line": len(rows) + 1,
        })
    payload = b"".join((json.dumps(row, sort_keys=True, separators=(",", ":")) + "\n").encode() for row in rows)
    normalized.write_bytes(payload); index = tmp_path / "index.sqlite"
    audit = BBDepIndexBuilder().build(
        normalized_path=normalized, index_path=index, source_manifest_sha256="a" * 64,
        expected_normalized_sha256=hashlib.sha256(payload).hexdigest(), expected_record_count=18,
    )
    assert audit.record_count == 18 and audit.probability_group_count == 18
    with BBDepIndexReader(index) as reader:
        result = reader.query("R", 180.0, -180.0)
    assert result[0].phi_bin == result[0].psi_bin == -180
    assert result[0].chi_mean_degrees == (60.0, 60.0, 60.0, 60.0)
    assert nearest_backbone_bin(179.9) == -180
    with BBDepIndexReader(index) as reader:
        with pytest.raises(ValueError): reader.query("A", -60, -40)
PY

    cat >"$payload/docs/architecture/bbdep2010_query_index.md" <<'MD'
# BBDep2010 Random-access Query Index

Stage 10E converts the provenance-verified normalized JSONL stream into an immutable SQLite index keyed by amino acid,
periodic nearest 10-degree phi bin, and periodic nearest 10-degree psi bin. Records retain empirical probability,
observation count, rotamer-bin identifiers, chi means, and chi sigmas in source probability order.

This layer is a query accelerator, not a coordinate generator. Alanine and glycine are handled later as trivial side-chain
cases; the index covers the 18 flexible side-chain residue types. No BBDep statistic is treated as a Cartesian atom position,
and production rotamer feasibility remains blocked until an audited residue-geometry backend expands chi statistics into
side-chain heavy atoms and performs scaffold/receptor clash and interaction checks.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=544\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 544
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10E_STATUS=FAIL\nRC=545\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 545
    fi
    chmod 750 "$project/scripts/data/build_bbdep2010_query_index.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_10E_STATUS=FAIL\nRC=546\nTEST_RC=%s\nREASON=BBDEP_INDEX_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 546
    fi
    printf 'STAGE_10E_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nSTREAMING_JSONL_INDEX_BUILDER_READY=true\nSQLITE_RANDOM_ACCESS_QUERY_READY=true\nPERIODIC_PHI_PSI_NEAREST_BIN_READY=true\nPROBABILITY_ORDER_AUDIT_READY=true\nCONTENT_HASHED_INDEX_ARTIFACT_READY=true\nREAL_INDEX_BUILD_PENDING=true\nEXPLICIT_HEAVY_ATOM_COORDINATES_READY=false\nROTAMER_FEASIBILITY_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
