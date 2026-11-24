#!/usr/bin/env bash
# FoldBindRL_next Stage 9C: target-independent offline HHH scaffold index.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_9c"
    local log_file="${log_root}/34_initialize_offline_hhh_scaffold_index.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/scaffold_library/cao_release.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/target_design_spec_strict_contract.py" ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=241\nREASON=STAGE_3B_OR_9B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 241
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.scaffold_library.cao_release import validate_cao_release; from foldbindrl.input.target_design_spec_strict_contract import STRICT_TARGET_DESIGN_SPEC_KEYS_VERSION' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=242\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 242
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/scaffold_library" "$payload/scripts/data" \
        "$payload/tests/unit/scaffold_library" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9C_STATUS=FAIL\nRC=243\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 243
    }

    cat >"$payload/src/foldbindrl/scaffold_library/hhh_index.py" <<'PY'
"""Deterministic target-independent HHH index with canonical JSONL and SQLite views."""

from __future__ import annotations

import hashlib
import json
import math
import os
import sqlite3
from collections import Counter
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence


class HHHIndexError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class HHHIndexConfig:
    source_families: tuple[str, ...] = ("HHH_bc", "HHH_ems", "HHH_gr", "HHH_hh")
    geometry_bin_angstrom: float = 2.0
    length_bin_size: int = 5

    def __post_init__(self) -> None:
        if not self.source_families or len(set(self.source_families)) != len(self.source_families):
            raise HHHIndexError("source_families must be non-empty and unique")
        if self.geometry_bin_angstrom <= 0.0 or self.length_bin_size < 1:
            raise HHHIndexError("index bins must be positive")


@dataclass(frozen=True, slots=True)
class HHHIndexEntry:
    scaffold_id: str
    source_family: str
    relative_path: str
    structure_sha256: str
    chain_id: str
    sequence: str
    length: int
    upstream_recommended: bool
    sequence_complexity: float
    ca_count: int
    radius_of_gyration: float
    end_to_end_distance: float
    chord_0_1: float
    chord_1_2: float
    chord_2_3: float
    chord_0_2: float
    chord_1_3: float
    coarse_geometry_cluster_id: str
    dssp_validation_status: str = "PENDING_TARGET_CONDITIONED_QUERY"
    monomer_prescreen_status: str = "PENDING"
    target_conditioned_status: str = "PENDING"
    mcts_eligible: bool = False


@dataclass(frozen=True, slots=True)
class StoredHHHIndex:
    artifact_sha256: str
    jsonl_path: Path
    sqlite_path: Path
    manifest_path: Path
    entry_count: int
    roundtrip_verified: bool


def _canonical(value: Mapping[str, Any]) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _read_json(path: Path) -> Mapping[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise HHHIndexError(f"cannot read audit manifest: {error}") from error
    if not isinstance(value, Mapping):
        raise HHHIndexError("audit manifest root must be a mapping")
    return value


def _metadata(root: Path) -> tuple[dict[str, str], tuple[str, ...], set[str]]:
    sequence_lines = [line.strip() for line in (root / "all_scaffolds.seq").read_text(
        encoding="utf-8"
    ).splitlines() if line.strip()]
    if not sequence_lines or sequence_lines[0].split()[:2] != ["scaffold_sequence", "scaffold_name"]:
        raise HHHIndexError("all_scaffolds.seq header is invalid")
    sequences = {}
    for line in sequence_lines[1:]:
        fields = line.split()
        if len(fields) != 2 or fields[1] in sequences:
            raise HHHIndexError("all_scaffolds.seq is malformed or duplicate")
        sequences[fields[1]] = fields[0]
    listed = tuple(line.strip() for line in (root / "all_scaffolds.list").read_text(
        encoding="utf-8"
    ).splitlines() if line.strip())
    recommended = {line.strip() for line in (root / "recommended_scaffolds.list").read_text(
        encoding="utf-8"
    ).splitlines() if line.strip()}
    return sequences, listed, recommended


def _complexity(sequence: str) -> float:
    counts = Counter(sequence)
    entropy = -sum((count / len(sequence)) * math.log(count / len(sequence)) for count in counts.values())
    return round(entropy / math.log(20.0), 8)


def _coordinates(path: Path, chain_id: str) -> tuple[tuple[float, float, float], ...]:
    coordinates = []
    try:
        with path.open("r", encoding="ascii", errors="replace") as stream:
            for line in stream:
                if not line.startswith("ATOM") or line[12:16].strip() != "CA":
                    continue
                if line[21:22].strip() != chain_id.strip() or line[16:17].strip() not in {"", "A"}:
                    continue
                coordinates.append((float(line[30:38]), float(line[38:46]), float(line[46:54])))
    except (OSError, ValueError) as error:
        raise HHHIndexError(f"cannot parse CA coordinates from {path}: {error}") from error
    if not coordinates:
        raise HHHIndexError(f"no CA coordinates for chain {chain_id!r}: {path}")
    return tuple(coordinates)


def _distance(left, right) -> float:
    return math.sqrt(sum((a - b) ** 2 for a, b in zip(left, right, strict=True)))


def _geometry(path: Path, chain_id: str, config: HHHIndexConfig):
    points = _coordinates(path, chain_id)
    center = tuple(sum(point[axis] for point in points) / len(points) for axis in range(3))
    radius = math.sqrt(sum(_distance(point, center) ** 2 for point in points) / len(points))
    indices = (0, len(points) // 3, (2 * len(points)) // 3, len(points) - 1)
    descriptor = (
        round(radius, 5), round(_distance(points[0], points[-1]), 5),
        round(_distance(points[indices[0]], points[indices[1]]), 5),
        round(_distance(points[indices[1]], points[indices[2]]), 5),
        round(_distance(points[indices[2]], points[indices[3]]), 5),
        round(_distance(points[indices[0]], points[indices[2]]), 5),
        round(_distance(points[indices[1]], points[indices[3]]), 5),
    )
    bins = (
        round(len(points) / config.length_bin_size),
        *(round(value / config.geometry_bin_angstrom) for value in descriptor),
    )
    cluster = hashlib.sha256(_canonical({
        "contract": "hhh-coarse-geometry-cluster-v1", "bins": bins,
    })).hexdigest()
    return len(points), descriptor, cluster


class HHHOfflineIndexBuilder:
    def __init__(self, config: HHHIndexConfig | None = None) -> None:
        self.config = config or HHHIndexConfig()

    def build(self, *, scaffold_root: str | Path, audit_manifest: str | Path,
              release_status: str, provenance_status: str) -> tuple[HHHIndexEntry, ...]:
        if release_status != "PASS" or provenance_status != "UPSTREAM_RELEASE_VERIFIED":
            raise HHHIndexError("Cao release provenance is not verified")
        root = Path(scaffold_root).resolve()
        manifest = _read_json(Path(audit_manifest).resolve())
        raw_root = Path(str(manifest.get("raw_root", ""))).resolve()
        if not root.is_dir() or not root.is_relative_to(raw_root):
            raise HHHIndexError("scaffold root is absent or outside audited raw root")
        manifest_entries = manifest.get("entries")
        if not isinstance(manifest_entries, list):
            raise HHHIndexError("audit manifest entries are absent")
        audited_by_path = {str(item["relative_path"]): item for item in manifest_entries}
        sequences, listed, recommended = _metadata(root)
        entries = []
        for relative in listed:
            relative_path = Path(relative)
            if len(relative_path.parts) != 2 or relative_path.parts[0] not in self.config.source_families:
                continue
            family, scaffold_id = relative_path.parts[0], relative_path.stem
            sequence = sequences.get(scaffold_id)
            if sequence is None or any(amino_acid not in "ACDEFGHIKLMNPQRSTVWY" for amino_acid in sequence):
                continue
            absolute = (root / relative_path).resolve()
            if not absolute.is_relative_to(root):
                raise HHHIndexError(f"unsafe scaffold path: {relative}")
            audit_key = absolute.relative_to(raw_root).as_posix()
            audited = audited_by_path.get(audit_key)
            if audited is None:
                raise HHHIndexError(f"HHH structure absent from audit manifest: {audit_key}")
            if audited.get("parse_status") != "PASS" or audited.get("leakage_signals"):
                continue
            lengths, chain_sequences = audited.get("chain_lengths"), audited.get("chain_sequences")
            if not isinstance(lengths, Mapping) or not isinstance(chain_sequences, Mapping):
                continue
            if int(audited.get("model_count", 0)) != 1 or len(lengths) != 1:
                continue
            chain_id = str(next(iter(lengths)))
            if str(chain_sequences.get(chain_id, "")) != sequence or int(lengths[chain_id]) != len(sequence):
                continue
            ca_count, descriptor, cluster = _geometry(absolute, chain_id, self.config)
            if ca_count != len(sequence):
                continue
            entries.append(HHHIndexEntry(
                scaffold_id, family, relative_path.as_posix(), str(audited["sha256"]), chain_id,
                sequence, len(sequence), relative_path.as_posix() in recommended, _complexity(sequence),
                ca_count, descriptor[0], descriptor[1], descriptor[2], descriptor[3], descriptor[4],
                descriptor[5], descriptor[6], cluster,
            ))
        entries.sort(key=lambda item: (item.source_family, item.scaffold_id))
        if not entries or len({item.relative_path for item in entries}) != len(entries):
            raise HHHIndexError("HHH index is empty or contains duplicate paths")
        return tuple(entries)


class HHHIndexStore:
    def __init__(self, project_root: str | Path) -> None:
        self.project_root = Path(project_root).resolve()
        self.cache_root = self.project_root / "cache" / "scaffold_indexes"
        self.pointer_root = self.project_root / "resources" / "scaffold_library" / "index"

    @staticmethod
    def _jsonl(entries: Sequence[HHHIndexEntry]) -> bytes:
        return b"".join(_canonical(asdict(item)) + b"\n" for item in entries)

    @staticmethod
    def _create_sqlite(path: Path, entries: Sequence[HHHIndexEntry]) -> None:
        connection = sqlite3.connect(path)
        try:
            connection.execute("""
                CREATE TABLE hhh_scaffolds (
                    scaffold_id TEXT PRIMARY KEY, source_family TEXT NOT NULL,
                    relative_path TEXT UNIQUE NOT NULL, structure_sha256 TEXT NOT NULL,
                    chain_id TEXT NOT NULL, sequence TEXT NOT NULL, length INTEGER NOT NULL,
                    upstream_recommended INTEGER NOT NULL, sequence_complexity REAL NOT NULL,
                    ca_count INTEGER NOT NULL, radius_of_gyration REAL NOT NULL,
                    end_to_end_distance REAL NOT NULL, coarse_geometry_cluster_id TEXT NOT NULL,
                    dssp_validation_status TEXT NOT NULL, monomer_prescreen_status TEXT NOT NULL,
                    target_conditioned_status TEXT NOT NULL, mcts_eligible INTEGER NOT NULL
                )
            """)
            connection.executemany(
                "INSERT INTO hhh_scaffolds VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)",
                [(
                    item.scaffold_id, item.source_family, item.relative_path, item.structure_sha256,
                    item.chain_id, item.sequence, item.length, int(item.upstream_recommended),
                    item.sequence_complexity, item.ca_count, item.radius_of_gyration,
                    item.end_to_end_distance, item.coarse_geometry_cluster_id,
                    item.dssp_validation_status, item.monomer_prescreen_status,
                    item.target_conditioned_status, int(item.mcts_eligible),
                ) for item in entries],
            )
            connection.execute("CREATE INDEX idx_hhh_family_length ON hhh_scaffolds(source_family,length)")
            connection.execute("CREATE INDEX idx_hhh_recommended ON hhh_scaffolds(upstream_recommended)")
            connection.execute("CREATE INDEX idx_hhh_geometry ON hhh_scaffolds(coarse_geometry_cluster_id)")
            connection.commit()
        finally:
            connection.close()

    def write(self, *, entries: Sequence[HHHIndexEntry], audit_inventory_sha256: str,
              release_fingerprint: str, config: HHHIndexConfig) -> StoredHHHIndex:
        jsonl = self._jsonl(entries)
        digest = hashlib.sha256(jsonl).hexdigest()
        self.cache_root.mkdir(parents=True, exist_ok=True)
        self.pointer_root.mkdir(parents=True, exist_ok=True)
        jsonl_path = self.cache_root / f"{digest}.jsonl"
        sqlite_path = self.cache_root / f"{digest}.sqlite3"
        if jsonl_path.exists() and jsonl_path.read_bytes() != jsonl:
            raise HHHIndexError("content-addressed JSONL collision")
        if not jsonl_path.exists():
            temporary = jsonl_path.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(jsonl)
            os.replace(temporary, jsonl_path)
        if not sqlite_path.exists():
            temporary_db = sqlite_path.with_suffix(f".tmp.{os.getpid()}")
            self._create_sqlite(temporary_db, entries)
            os.replace(temporary_db, sqlite_path)
        connection = sqlite3.connect(sqlite_path)
        try:
            count = int(connection.execute("SELECT COUNT(*) FROM hhh_scaffolds").fetchone()[0])
            unique_count = int(connection.execute(
                "SELECT COUNT(DISTINCT relative_path) FROM hhh_scaffolds"
            ).fetchone()[0])
        finally:
            connection.close()
        verified = count == unique_count == len(entries) and hashlib.sha256(jsonl_path.read_bytes()).hexdigest() == digest
        if not verified:
            raise HHHIndexError("JSONL/SQLite roundtrip verification failed")
        family_counts = Counter(item.source_family for item in entries)
        manifest = {
            "contract": "offline-hhh-scaffold-index-v1", "artifact_sha256": digest,
            "entry_count": len(entries), "family_counts": dict(sorted(family_counts.items())),
            "recommended_count": sum(item.upstream_recommended for item in entries),
            "length_minimum": min(item.length for item in entries),
            "length_maximum": max(item.length for item in entries),
            "unique_geometry_cluster_count": len({item.coarse_geometry_cluster_id for item in entries}),
            "audit_inventory_sha256": audit_inventory_sha256,
            "release_fingerprint": release_fingerprint,
            "source_category": "GENERIC_MONOMER_CANDIDATE",
            "index_admission": "TARGET_CONDITIONED_QUERY_ELIGIBLE",
            "dssp_validation_status": "PENDING_TARGET_CONDITIONED_QUERY",
            "monomer_prescreen_status": "PENDING", "mcts_eligible": False,
            "config": asdict(config),
            "jsonl_path": jsonl_path.relative_to(self.project_root).as_posix(),
            "sqlite_path": sqlite_path.relative_to(self.project_root).as_posix(),
        }
        pointer = self.pointer_root / "hhh_scaffold_index_manifest.json"
        payload = json.dumps(manifest, indent=2, sort_keys=True).encode("utf-8") + b"\n"
        if pointer.exists() and pointer.read_bytes() != payload:
            raise HHHIndexError("refusing to overwrite a different HHH index manifest")
        if not pointer.exists():
            temporary_pointer = pointer.with_suffix(f".tmp.{os.getpid()}")
            temporary_pointer.write_bytes(payload)
            os.replace(temporary_pointer, pointer)
        return StoredHHHIndex(digest, jsonl_path, sqlite_path, pointer, len(entries), True)
PY

    cat >"$payload/scripts/data/build_hhh_scaffold_index.py" <<'PY'
#!/usr/bin/env python3
"""Build the offline HHH index from the audited and verified Cao release."""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.scaffold_library.cao_release import validate_cao_release
from foldbindrl.scaffold_library.hhh_index import HHHIndexConfig, HHHIndexStore, HHHOfflineIndexBuilder


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        release = validate_cao_release(args.scaffold_root)
        if release.status != "PASS":
            raise ValueError(f"Cao release validation failed: {release.errors}")
        audit = json.loads(args.manifest.read_text(encoding="utf-8"))
        config = HHHIndexConfig()
        entries = HHHOfflineIndexBuilder(config).build(
            scaffold_root=args.scaffold_root, audit_manifest=args.manifest,
            release_status=release.status, provenance_status=release.provenance_status,
        )
        stored = HHHIndexStore(args.project_root).write(
            entries=entries, audit_inventory_sha256=str(audit["inventory_sha256"]),
            release_fingerprint=release.release_fingerprint, config=config,
        ) if args.write else None
        families = Counter(item.source_family for item in entries)
        print(json.dumps({
            "status": "PASS", "release_structure_count": release.structure_count,
            "hhh_index_entry_count": len(entries), "family_counts": dict(sorted(families.items())),
            "recommended_count": sum(item.upstream_recommended for item in entries),
            "length_minimum": min(item.length for item in entries),
            "length_maximum": max(item.length for item in entries),
            "unique_geometry_cluster_count": len({item.coarse_geometry_cluster_id for item in entries}),
            "audit_inventory_sha256": audit["inventory_sha256"],
            "release_fingerprint": release.release_fingerprint,
            "provenance_status": release.provenance_status,
            "source_category": "GENERIC_MONOMER_CANDIDATE",
            "index_admission": "TARGET_CONDITIONED_QUERY_ELIGIBLE",
            "real_mkdssp_called": False,
            "dssp_validation_status": "PENDING_TARGET_CONDITIONED_QUERY",
            "monomer_prescreen_status": "PENDING",
            "target_conditioned_status": "PENDING", "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "jsonl_path": str(stored.jsonl_path) if stored else None,
            "sqlite_path": str(stored.sqlite_path) if stored else None,
            "index_manifest": str(stored.manifest_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError, sqlite3.Error) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/scaffold_library/test_hhh_index.py" <<'PY'
import hashlib
import json
import sqlite3
from pathlib import Path

from foldbindrl.scaffold_library.hhh_index import HHHIndexConfig, HHHIndexStore, HHHOfflineIndexBuilder


def _pdb(length: int) -> str:
    return "".join(
        f"ATOM  {index:5d}  CA  ALA A{index:4d}    {index * 1.5:8.3f}{0.0:8.3f}{0.0:8.3f}  1.00 20.00           C\n"
        for index in range(1, length + 1)
    ) + "END\n"


def _fixture(tmp_path: Path):
    raw = tmp_path / "raw"
    root = raw / "cao_2021" / "scaffolds"
    family = root / "HHH_bc"
    family.mkdir(parents=True)
    structure = family / "HHH_bc_00001.pdb"
    structure.write_text(_pdb(4), encoding="ascii")
    (root / "all_scaffolds.list").write_text("HHH_bc/HHH_bc_00001.pdb\n", encoding="utf-8")
    (root / "recommended_scaffolds.list").write_text("HHH_bc/HHH_bc_00001.pdb\n", encoding="utf-8")
    (root / "all_scaffolds.seq").write_text(
        "scaffold_sequence scaffold_name\nAAAA HHH_bc_00001\n", encoding="utf-8"
    )
    manifest = tmp_path / "MANIFEST.json"
    manifest.write_text(json.dumps({
        "raw_root": str(raw.resolve()), "inventory_sha256": "a" * 64,
        "entries": [{
            "relative_path": "cao_2021/scaffolds/HHH_bc/HHH_bc_00001.pdb",
            "sha256": hashlib.sha256(structure.read_bytes()).hexdigest(),
            "parse_status": "PASS", "leakage_signals": [], "model_count": 1,
            "chain_lengths": {"A": 4}, "chain_sequences": {"A": "AAAA"},
        }],
    }), encoding="utf-8")
    return root, manifest


def test_index_remains_pending_for_target_dssp_monomer_and_mcts(tmp_path: Path) -> None:
    root, manifest = _fixture(tmp_path)
    entries = HHHOfflineIndexBuilder().build(
        scaffold_root=root, audit_manifest=manifest,
        release_status="PASS", provenance_status="UPSTREAM_RELEASE_VERIFIED",
    )
    assert len(entries) == 1 and entries[0].upstream_recommended
    assert entries[0].dssp_validation_status == "PENDING_TARGET_CONDITIONED_QUERY"
    assert entries[0].monomer_prescreen_status == "PENDING" and not entries[0].mcts_eligible


def test_jsonl_and_sqlite_roundtrip(tmp_path: Path) -> None:
    root, manifest = _fixture(tmp_path)
    config = HHHIndexConfig()
    entries = HHHOfflineIndexBuilder(config).build(
        scaffold_root=root, audit_manifest=manifest,
        release_status="PASS", provenance_status="UPSTREAM_RELEASE_VERIFIED",
    )
    stored = HHHIndexStore(tmp_path).write(
        entries=entries, audit_inventory_sha256="a" * 64,
        release_fingerprint="b" * 64, config=config,
    )
    assert stored.roundtrip_verified
    assert hashlib.sha256(stored.jsonl_path.read_bytes()).hexdigest() == stored.artifact_sha256
    connection = sqlite3.connect(stored.sqlite_path)
    try:
        assert connection.execute("SELECT scaffold_id FROM hhh_scaffolds").fetchone()[0] == "HHH_bc_00001"
    finally:
        connection.close()
PY

    cat >"$payload/docs/architecture/offline_hhh_scaffold_index.md" <<'MD'
# Offline HHH Scaffold Index

Stage 9C constructs a reusable, target-independent index from the audited Cao release:

```text
Cao release + audit manifest
            |
HHH_bc / HHH_ems / HHH_gr / HHH_hh
            |
single model/chain + canonical sequence + complete CA trace
            |
length, recommendation, sequence complexity, CA geometry descriptor
            |
canonical content-addressed JSONL + indexed SQLite query view
```

JSONL is the deterministic source of truth. SQLite is a derived accelerator for family, length, recommendation, and
coarse-geometry queries. The pointer manifest is written to
`resources/scaffold_library/index/hhh_scaffold_index_manifest.json`; artifacts are stored in `cache/scaffold_indexes/`.

Index admission only means `TARGET_CONDITIONED_QUERY_ELIGIBLE`. Real DSSP validation, monomer prescreen, target matching,
pose admission, rotamer feasibility, and MCTS eligibility remain pending. No raw PDB structure is duplicated.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=244\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 244
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=245\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 245
    fi
    chmod 750 "$project/scripts/data/build_hhh_scaffold_index.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9C_STATUS=FAIL\nRC=246\nTEST_RC=%s\nREASON=HHH_INDEX_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 246
    fi
    printf 'STAGE_9C_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nOFFLINE_HHH_INDEX_BUILDER_READY=true\nCANONICAL_JSONL_INDEX_READY=true\nSQLITE_QUERY_VIEW_READY=true\nTARGET_CONDITIONED_QUERY_PENDING=true\nREAL_MKDSSP_DEFERRED=true\nMONOMER_PRESCREEN_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
