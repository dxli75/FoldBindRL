"""Target-conditioned coarse HHH query, diversity selection, DSSP confirmation, and artifact cache."""

from __future__ import annotations

import hashlib
import json
import math
import os
import sqlite3
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Mapping, Sequence


class TargetConditionedQueryError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class IndexedHHH:
    scaffold_id: str
    source_family: str
    relative_path: str
    structure_sha256: str
    chain_id: str
    sequence: str
    length: int
    upstream_recommended: bool
    sequence_complexity: float
    radius_of_gyration: float
    end_to_end_distance: float
    coarse_geometry_cluster_id: str


@dataclass(frozen=True, slots=True)
class ScoredHHH:
    indexed: IndexedHHH
    target_fit_score: float
    length_score: float
    radius_score: float
    extent_score: float
    recommendation_score: float
    complexity_score: float


@dataclass(frozen=True, slots=True)
class ConfirmedHHH:
    scored: ScoredHHH
    dssp_annotation_sha256: str
    topology_fingerprint: str


@dataclass(frozen=True, slots=True)
class QueryConfig:
    validation_pool_multiplier: int = 20
    minimum_validation_pool: int = 4096

    def __post_init__(self) -> None:
        if self.validation_pool_multiplier < 1 or self.minimum_validation_pool < 1:
            raise TargetConditionedQueryError("query validation pool bounds must be positive")


@dataclass(frozen=True, slots=True)
class StoredTargetQuery:
    artifact_sha256: str
    cache_path: Path
    selected_count: int
    roundtrip_verified: bool


def _canonical(value: Mapping[str, Any]) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def _identity(left: str, right: str) -> float:
    maximum = max(len(left), len(right))
    return sum(a == b for a, b in zip(left, right)) / maximum if maximum else 1.0


class OfflineHHHIndexReader:
    def load(self, manifest_path: str | Path, *, project_root: str | Path) -> tuple[str, tuple[IndexedHHH, ...]]:
        root = Path(project_root).resolve()
        pointer = Path(manifest_path).resolve()
        try:
            document = json.loads(pointer.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as error:
            raise TargetConditionedQueryError(f"cannot read offline HHH index manifest: {error}") from error
        if document.get("contract") != "offline-hhh-scaffold-index-v1":
            raise TargetConditionedQueryError("unsupported offline HHH index contract")
        artifact = str(document.get("artifact_sha256", ""))
        jsonl_path = (root / str(document.get("jsonl_path", ""))).resolve()
        sqlite_path = (root / str(document.get("sqlite_path", ""))).resolve()
        if not jsonl_path.is_relative_to(root) or not sqlite_path.is_relative_to(root):
            raise TargetConditionedQueryError("offline index artifacts escape project root")
        if not jsonl_path.is_file() or _sha256(jsonl_path) != artifact or not sqlite_path.is_file():
            raise TargetConditionedQueryError("offline index bytes do not match pointer manifest")
        connection = sqlite3.connect(f"file:{sqlite_path}?mode=ro", uri=True)
        try:
            rows = connection.execute("""
                SELECT scaffold_id, source_family, relative_path, structure_sha256,
                       chain_id, sequence, length, upstream_recommended,
                       sequence_complexity, radius_of_gyration, end_to_end_distance,
                       coarse_geometry_cluster_id
                FROM hhh_scaffolds
                ORDER BY source_family, scaffold_id
            """).fetchall()
        finally:
            connection.close()
        entries = tuple(IndexedHHH(
            str(row[0]), str(row[1]), str(row[2]), str(row[3]), str(row[4]), str(row[5]),
            int(row[6]), bool(row[7]), float(row[8]), float(row[9]), float(row[10]), str(row[11]),
        ) for row in rows)
        if len(entries) != int(document.get("entry_count", -1)):
            raise TargetConditionedQueryError("offline index count differs between pointer and SQLite")
        return artifact, entries


class TargetConditionedHHHQuery:
    def __init__(self, config: QueryConfig | None = None) -> None:
        self.config = config or QueryConfig()

    @staticmethod
    def score(entry: IndexedHHH, *, minimum_length: int, maximum_length: int,
              patch_rms_radius: float, patch_max_radius: float) -> ScoredHHH:
        midpoint = (minimum_length + maximum_length) / 2.0
        half_width = max(1.0, (maximum_length - minimum_length) / 2.0)
        length_score = math.exp(-abs(entry.length - midpoint) / half_width)
        radius_score = math.exp(-abs(entry.radius_of_gyration - patch_rms_radius) / max(1.0, patch_rms_radius))
        target_extent = max(1.0, 2.0 * patch_max_radius)
        extent_score = math.exp(-abs(entry.end_to_end_distance - target_extent) / target_extent)
        recommendation = 1.0 if entry.upstream_recommended else 0.0
        complexity = max(0.0, min(1.0, entry.sequence_complexity))
        total = round(
            0.25 * length_score + 0.30 * radius_score + 0.10 * extent_score
            + 0.20 * recommendation + 0.15 * complexity,
            8,
        )
        return ScoredHHH(
            entry, total, round(length_score, 8), round(radius_score, 8), round(extent_score, 8),
            recommendation, round(complexity, 8),
        )

    def query(self, entries: Sequence[IndexedHHH], *, minimum_length: int, maximum_length: int,
              prefilter_limit: int, maximum_sequence_identity: float,
              maximum_per_geometry_cluster: int, patch_rms_radius: float,
              patch_max_radius: float,
              topology_validator: Callable[[IndexedHHH], tuple[str, str] | None]) -> tuple[ConfirmedHHH, ...]:
        eligible = [entry for entry in entries if minimum_length <= entry.length <= maximum_length]
        scored = [self.score(
            entry, minimum_length=minimum_length, maximum_length=maximum_length,
            patch_rms_radius=patch_rms_radius, patch_max_radius=patch_max_radius,
        ) for entry in eligible]
        scored.sort(key=lambda item: (
            -item.target_fit_score, not item.indexed.upstream_recommended,
            item.indexed.source_family, item.indexed.scaffold_id,
        ))
        pool_size = max(self.config.minimum_validation_pool, prefilter_limit * self.config.validation_pool_multiplier)
        selected = []
        clusters: Counter[str] = Counter()
        for item in scored[:pool_size]:
            entry = item.indexed
            if clusters[entry.coarse_geometry_cluster_id] >= maximum_per_geometry_cluster:
                continue
            if any(_identity(entry.sequence, prior.scored.indexed.sequence) > maximum_sequence_identity
                   for prior in selected):
                continue
            validated = topology_validator(entry)
            if validated is None:
                continue
            selected.append(ConfirmedHHH(item, validated[0], validated[1]))
            clusters[entry.coarse_geometry_cluster_id] += 1
            if len(selected) == prefilter_limit:
                break
        if len(selected) != prefilter_limit:
            raise TargetConditionedQueryError(
                f"only {len(selected)} diverse DSSP-confirmed HHH scaffolds; required {prefilter_limit}"
            )
        return tuple(selected)


class TargetConditionedQueryStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "target_conditioned_scaffolds"

    def write(self, *, target_id: str, spec_fingerprint: str, receptor_sha256: str,
              registry_fingerprint: str, patch_fingerprint: str, target_frame_fingerprint: str,
              patch_rms_radius: float, patch_max_radius: float, offline_index_sha256: str,
              selected: Sequence[ConfirmedHHH]) -> StoredTargetQuery:
        document = {
            "contract": "target-conditioned-hhh-query-v1", "target_id": target_id,
            "spec_fingerprint": spec_fingerprint, "receptor_sha256": receptor_sha256,
            "registry_fingerprint": registry_fingerprint, "patch_fingerprint": patch_fingerprint,
            "target_frame_fingerprint": target_frame_fingerprint,
            "patch_rms_radius": round(patch_rms_radius, 8),
            "patch_max_radius": round(patch_max_radius, 8),
            "offline_index_sha256": offline_index_sha256,
            "selected_count": len(selected),
            "retrieval_admission": "DSSP_CONFIRMED_TARGET_GEOMETRY_PREFILTER",
            "monomer_prescreen_status": "PENDING", "pose_sampling_status": "PENDING",
            "rotamer_feasibility_status": "PENDING", "mcts_eligible": False,
            "selected": [{
                "scaffold_id": item.scored.indexed.scaffold_id,
                "source_family": item.scored.indexed.source_family,
                "relative_path": item.scored.indexed.relative_path,
                "structure_sha256": item.scored.indexed.structure_sha256,
                "chain_id": item.scored.indexed.chain_id,
                "sequence": item.scored.indexed.sequence,
                "length": item.scored.indexed.length,
                "upstream_recommended": item.scored.indexed.upstream_recommended,
                "coarse_geometry_cluster_id": item.scored.indexed.coarse_geometry_cluster_id,
                "target_fit_score": item.scored.target_fit_score,
                "score_components": {
                    "length": item.scored.length_score, "radius": item.scored.radius_score,
                    "extent": item.scored.extent_score,
                    "recommendation": item.scored.recommendation_score,
                    "sequence_complexity": item.scored.complexity_score,
                },
                "dssp_annotation_sha256": item.dssp_annotation_sha256,
                "topology_fingerprint": item.topology_fingerprint,
            } for item in selected],
        }
        payload = _canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise TargetConditionedQueryError("content-addressed target-query collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        verified = hashlib.sha256(output.read_bytes()).hexdigest() == digest
        if not verified:
            raise TargetConditionedQueryError("target-query artifact roundtrip failed")
        return StoredTargetQuery(digest, output, len(selected), True)
