#!/usr/bin/env bash
# FoldBindRL_next Stage 9D: target-conditioned HHH query with real DSSP confirmation.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/35_initialize_target_conditioned_hhh_query.log"
    local payload="${log_root}/payload.35.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 255
    fi
    if [ ! -f "$project/src/foldbindrl/scaffold_library/hhh_index.py" ] || \
       [ ! -f "$project/src/foldbindrl/input/target_design_spec_strict_contract.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/target_surface_frame.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/dssp.py" ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=251\nREASON=STAGE_9B_9C_6B_OR_4B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 251
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.input.target_design_spec import TargetDesignSpecLoader; from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder; from foldbindrl.topology.dssp import DsspRunner' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=252\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 252
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/scaffold_library" "$payload/scripts/data" \
        "$payload/tests/unit/scaffold_library" "$payload/docs/architecture" >>"$log_file" 2>&1 || {
        printf 'STAGE_9D_STATUS=FAIL\nRC=253\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$log_file"
        return 253
    }

    cat >"$payload/src/foldbindrl/scaffold_library/target_conditioned_query.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/query_target_conditioned_hhh.py" <<'PY'
#!/usr/bin/env python3
"""Query offline HHH index for one target, then confirm selected candidates with real DSSP."""

from __future__ import annotations

import argparse
import json
import sqlite3
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.input.target_design_spec import TargetDesignSpecLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.pose.target_surface_frame import TargetSurfaceFrameBuilder
from foldbindrl.runtime import ProjectPaths
from foldbindrl.scaffold_library.target_conditioned_query import (
    OfflineHHHIndexReader, TargetConditionedHHHQuery, TargetConditionedQueryStore,
)
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--spec", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--index-manifest", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        spec = TargetDesignSpecLoader().load(args.spec, project_root=args.project_root)
        target = TargetRegistryLoader(ProjectPaths.from_project_root(args.project_root)).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        if spec.target_id != target.target_id:
            raise ValueError("TargetDesignSpec target_id differs from target registry")
        surface = TargetSurfaceFrameBuilder().build(
            target.loaded_structure, chain_id=target.patch.chain_id,
            target_residues=target.patch.residues,
        )
        offline_sha, indexed = OfflineHHHIndexReader().load(
            args.index_manifest, project_root=args.project_root
        )
        root = args.scaffold_root.resolve()
        dssp, adapter = DsspRunner(args.mkdssp), HHHAdapter()
        rejections: Counter[str] = Counter()

        def validate(entry):
            path = (root / entry.relative_path).resolve()
            if not path.is_relative_to(root):
                raise ValueError(f"unsafe indexed scaffold path: {entry.relative_path}")
            try:
                annotation = dssp.annotate(path)
                topology = adapter.parse(
                    annotation.sequence_for_chain(entry.chain_id),
                    annotation.secondary_structure_for_chain(entry.chain_id),
                )
                if topology.topology_class != "HHH":
                    rejections["NOT_HHH"] += 1
                    return None
                return annotation.annotation_sha256, topology.fingerprint
            except (OSError, TypeError, ValueError):
                rejections["DSSP_OR_HHH_REJECTED"] += 1
                return None

        selected = TargetConditionedHHHQuery().query(
            indexed,
            minimum_length=spec.scaffold_search.minimum_length,
            maximum_length=spec.scaffold_search.maximum_length,
            prefilter_limit=spec.scaffold_search.prefilter_limit,
            maximum_sequence_identity=spec.selection.maximum_sequence_identity,
            maximum_per_geometry_cluster=spec.selection.maximum_per_structural_cluster,
            patch_rms_radius=surface.patch_rms_radius,
            patch_max_radius=surface.patch_max_radius,
            topology_validator=validate,
        )
        stored = TargetConditionedQueryStore(args.project_root).write(
            target_id=target.target_id, spec_fingerprint=spec.spec_fingerprint,
            receptor_sha256=surface.receptor_sha256,
            registry_fingerprint=target.registry_fingerprint,
            patch_fingerprint=target.patch.patch_fingerprint,
            target_frame_fingerprint=surface.frame_fingerprint,
            patch_rms_radius=surface.patch_rms_radius,
            patch_max_radius=surface.patch_max_radius,
            offline_index_sha256=offline_sha, selected=selected,
        ) if args.write else None
        families = Counter(item.scored.indexed.source_family for item in selected)
        scores = [item.scored.target_fit_score for item in selected]
        print(json.dumps({
            "status": "PASS", "target_id": target.target_id,
            "spec_fingerprint": spec.spec_fingerprint,
            "registry_fingerprint": target.registry_fingerprint,
            "target_frame_fingerprint": surface.frame_fingerprint,
            "patch_rms_radius": surface.patch_rms_radius,
            "patch_max_radius": surface.patch_max_radius,
            "offline_index_sha256": offline_sha, "offline_index_count": len(indexed),
            "length_interval": [spec.scaffold_search.minimum_length, spec.scaffold_search.maximum_length],
            "selected_count": len(selected), "family_counts": dict(sorted(families.items())),
            "unique_geometry_cluster_count": len({
                item.scored.indexed.coarse_geometry_cluster_id for item in selected
            }),
            "target_fit_score_minimum": min(scores),
            "target_fit_score_median": sorted(scores)[len(scores) // 2],
            "target_fit_score_maximum": max(scores),
            "dssp_rejection_counts": dict(sorted(rejections.items())),
            "real_mkdssp_called": True,
            "retrieval_admission": "DSSP_CONFIRMED_TARGET_GEOMETRY_PREFILTER",
            "monomer_prescreen_status": "PENDING", "pose_sampling_status": "PENDING",
            "rotamer_feasibility_status": "PENDING", "mcts_eligible": False,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
            "top_scaffolds": [{
                "scaffold_id": item.scored.indexed.scaffold_id,
                "family": item.scored.indexed.source_family,
                "length": item.scored.indexed.length,
                "target_fit_score": item.scored.target_fit_score,
                "topology_fingerprint": item.topology_fingerprint,
            } for item in selected[:12]],
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError, sqlite3.Error) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/scaffold_library/test_target_conditioned_query.py" <<'PY'
from foldbindrl.scaffold_library.target_conditioned_query import (
    IndexedHHH, TargetConditionedHHHQuery,
)


def _entry(index: int, *, recommended: bool = True) -> IndexedHHH:
    return IndexedHHH(
        f"HHH_bc_{index:05d}", "HHH_bc", f"HHH_bc/HHH_bc_{index:05d}.pdb",
        f"{index:064x}"[-64:], "A", "ACDEFGHIKLMNPQRSTVWY" * 3, 60,
        recommended, 0.95, 9.0 + index * 0.01, 18.0,
        f"cluster-{index}",
    )


def test_target_geometry_changes_coarse_score() -> None:
    entry = _entry(1)
    near = TargetConditionedHHHQuery.score(
        entry, minimum_length=45, maximum_length=75,
        patch_rms_radius=9.0, patch_max_radius=9.0,
    )
    far = TargetConditionedHHHQuery.score(
        entry, minimum_length=45, maximum_length=75,
        patch_rms_radius=30.0, patch_max_radius=30.0,
    )
    assert near.target_fit_score > far.target_fit_score


def test_query_enforces_diversity_and_real_validator_boundary() -> None:
    entries = tuple(_entry(index) for index in range(1, 8))
    calls = []
    def validate(entry):
        calls.append(entry.scaffold_id)
        return "a" * 64, f"topology-{entry.scaffold_id}"
    selected = TargetConditionedHHHQuery().query(
        entries, minimum_length=45, maximum_length=75, prefilter_limit=3,
        maximum_sequence_identity=1.0, maximum_per_geometry_cluster=1,
        patch_rms_radius=9.0, patch_max_radius=9.0,
        topology_validator=validate,
    )
    assert len(selected) == 3 and len(calls) == 3
    assert all(item.dssp_annotation_sha256 == "a" * 64 for item in selected)
    assert not any(item.scored.indexed.coarse_geometry_cluster_id == other.scored.indexed.coarse_geometry_cluster_id
                   for index, item in enumerate(selected) for other in selected[index + 1:])
PY

    cat >"$payload/docs/architecture/target_conditioned_hhh_query.md" <<'MD'
# Target-Conditioned HHH Query

Stage 9D reduces the target-independent HHH index to a large target-specific, DSSP-confirmed candidate pool:

```text
TargetDesignSpec + registered target + target surface frame
                           |
Offline HHH SQLite index --+-- length and coarse target-geometry score
                           |
         sequence and coarse-geometry diversity gates
                           |
                    real mkdssp
                           |
             variable-length HHH adapter
                           |
       target-conditioned candidate artifact (default 512)
```

The score combines target patch radius/extent with scaffold radius/end-to-end geometry, configured length interval,
upstream recommendation, and sequence complexity. It is a cheap ranking prior, not physical docking or shape
complementarity. Real DSSP is called only after the offline index has reduced the search order.

Admission `DSSP_CONFIRMED_TARGET_GEOMETRY_PREFILTER` still leaves monomer quality, multi-scaffold pose sampling, exact
anchor matching, rotamer feasibility, and MCTS pending. The next stage must evaluate `scaffold x face x pose`, not rank
scaffolds alone.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=254\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 254
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=255\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 255
    fi
    chmod 750 "$project/scripts/data/query_target_conditioned_hhh.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9D_STATUS=FAIL\nRC=256\nTEST_RC=%s\nREASON=TARGET_QUERY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 256
    fi
    printf 'STAGE_9D_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nOFFLINE_INDEX_READER_READY=true\nTARGET_GEOMETRY_SCORING_READY=true\nDIVERSE_HHH_PREFILTER_READY=true\nREAL_DSSP_CONFIRMATION_READY=true\nTARGET_QUERY_CACHE_READY=true\nPOSE_SAMPLING_PENDING=true\nROTAMER_FEASIBILITY_PENDING=true\nMCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
