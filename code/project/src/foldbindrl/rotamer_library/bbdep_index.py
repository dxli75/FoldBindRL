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
