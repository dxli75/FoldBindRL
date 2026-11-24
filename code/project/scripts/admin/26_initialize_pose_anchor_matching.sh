#!/usr/bin/env bash
# FoldBindRL_next Stage 7A: Unique Pose x Target Anchor coarse hostability matching.

stage_7a_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_7a}"
    local log_file="${log_root}/26_initialize_pose_anchor_matching.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0 rc=0

    mkdir -p "$log_root" || {
        printf 'STAGE_7A_STATUS=FAIL\nRC=190\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 190
    }
    : >"$log_file"
    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_7A_STATUS=FAIL\nRC=191\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 191
    fi
    if [ ! -f "$project/src/foldbindrl/pose/admission_catalog.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/field_cache.py" ]; then
        printf 'STAGE_7A_STATUS=FAIL\nRC=192\nREASON=STAGE_5C_OR_6E_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 192
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.interaction_field.field_cache import FieldCache; from foldbindrl.pose.rigid_transform import RigidTransform' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_7A_STATUS=FAIL\nRC=193\nREASON=DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 193
    fi

    mkdir -p \
        "$payload/src/foldbindrl/pose" \
        "$payload/src/foldbindrl/interaction_field" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/interaction_field" \
        "$payload/docs/architecture" || rc=194
    [ "$rc" -eq 0 ] || return "$rc"

    cat >"$payload/src/foldbindrl/pose/admission_catalog_reader.py" <<'PY'
"""Strict reader for Stage 6E content-addressed admitted-pose catalog artifacts."""

from __future__ import annotations

import hashlib
import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.interaction_field.geometry import Vector3

from .rigid_transform import Matrix3, RigidTransform


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class AdmissionCatalogReadError(ValueError):
    """Catalog bytes, content identity, pose identity, or provenance are invalid."""


@dataclass(frozen=True, slots=True)
class PoseCatalogEntry:
    pose_id: str
    transform: RigidTransform
    origin_count: int
    minimum_distance: float
    maximum_contacting_scaffold_atom_count: int


@dataclass(frozen=True, slots=True)
class LoadedAdmissionCatalog:
    artifact_sha256: str
    target_id: str
    scaffold_sha256: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    separation_shells: tuple[float, ...]
    raw_candidate_count: int
    accepted_decision_count: int
    duplicate_accepted_decision_count: int
    catalog_fingerprint: str
    entries: tuple[PoseCatalogEntry, ...]


def _canonical(document: Mapping[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")


class AdmissionCatalogReader:
    def load(self, source: str | Path) -> LoadedAdmissionCatalog:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise AdmissionCatalogReadError("catalog path must be an existing SHA256-named JSON file")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise AdmissionCatalogReadError("catalog filename does not match content SHA256")
        try:
            document = json.loads(payload)
            if document["contract"] != "admitted-pose-catalog-v1":
                raise AdmissionCatalogReadError("unsupported admitted-pose catalog contract")
            entries = tuple(
                PoseCatalogEntry(
                    pose_id=str(item["pose_id"]),
                    transform=RigidTransform(
                        Matrix3(tuple(tuple(float(value) for value in row) for row in item["rotation"])),  # type: ignore[arg-type]
                        Vector3(*(float(value) for value in item["translation"])),
                    ),
                    origin_count=len(item["origins"]),
                    minimum_distance=float(item["minimum_distance"]),
                    maximum_contacting_scaffold_atom_count=int(
                        item["maximum_contacting_scaffold_atom_count"]
                    ),
                )
                for item in document["poses"]
            )
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, AdmissionCatalogReadError):
                raise
            raise AdmissionCatalogReadError(f"invalid catalog document: {error}") from error
        pose_ids = tuple(entry.pose_id for entry in entries)
        if pose_ids != tuple(sorted(set(pose_ids))):
            raise AdmissionCatalogReadError("catalog pose IDs are not sorted and unique")
        if any(entry.transform.pose_id() != entry.pose_id for entry in entries):
            raise AdmissionCatalogReadError("catalog transform does not reproduce pose_id")
        if len(entries) != int(document["unique_admitted_pose_count"]):
            raise AdmissionCatalogReadError("catalog unique-pose count does not match entries")
        core = {
            "contract": "admitted-pose-catalog-v1",
            "target_id": document["target_id"],
            "scaffold_sha256": document["scaffold_sha256"],
            "target_frame_fingerprint": document["target_frame_fingerprint"],
            "topology_fingerprint": document["topology_fingerprint"],
            "separation_shells": document["separation_shells"],
            "raw_candidate_count": document["raw_candidate_count"],
            "accepted_decision_count": document["accepted_decision_count"],
            "pose_ids": list(pose_ids),
            "origin_counts": [entry.origin_count for entry in entries],
        }
        fingerprint = hashlib.sha256(_canonical(core)).hexdigest()
        if fingerprint != document["catalog_fingerprint"]:
            raise AdmissionCatalogReadError("catalog fingerprint does not match normalized content")
        return LoadedAdmissionCatalog(
            artifact_sha256=artifact_sha,
            target_id=str(document["target_id"]),
            scaffold_sha256=str(document["scaffold_sha256"]),
            target_frame_fingerprint=str(document["target_frame_fingerprint"]),
            topology_fingerprint=str(document["topology_fingerprint"]),
            separation_shells=tuple(float(value) for value in document["separation_shells"]),
            raw_candidate_count=int(document["raw_candidate_count"]),
            accepted_decision_count=int(document["accepted_decision_count"]),
            duplicate_accepted_decision_count=int(document["duplicate_accepted_decision_count"]),
            catalog_fingerprint=fingerprint,
            entries=entries,
        )
PY

    cat >"$payload/src/foldbindrl/interaction_field/pose_anchor_matcher.py" <<'PY'
"""Sparse C-alpha reach-envelope matching between placed scaffold residues and target anchors."""

from __future__ import annotations

import math
from collections import Counter
from dataclasses import dataclass

from foldbindrl.interaction_field.candidates import AnchorCandidate
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry


_SIDECHAIN_REACH = {
    "A": 1.5, "C": 2.8, "D": 3.5, "E": 4.5, "F": 5.0,
    "G": 0.5, "H": 4.5, "I": 3.8, "K": 6.0, "L": 3.8,
    "M": 4.5, "N": 3.5, "P": 2.5, "Q": 4.5, "R": 6.5,
    "S": 2.5, "T": 3.0, "V": 3.0, "W": 6.0, "Y": 5.5,
}


@dataclass(frozen=True, slots=True)
class AnchorHostabilityConfig:
    ca_geometry_slack: float = 1.5
    maximum_residues_per_anchor: int = 4

    def __post_init__(self) -> None:
        if self.ca_geometry_slack < 0.0:
            raise ValueError("ca_geometry_slack must be non-negative")
        if self.maximum_residues_per_anchor < 1:
            raise ValueError("maximum_residues_per_anchor must be positive")


@dataclass(frozen=True, slots=True)
class ScaffoldCA:
    residue_index: int
    residue_label: str
    position: Vector3


@dataclass(frozen=True, slots=True)
class ResidueAnchorMatch:
    pose_id: str
    residue_index: int
    residue_label: str
    anchor_id: str
    interaction_kind: str
    compatible_amino_acids: tuple[str, ...]
    ca_anchor_distance: float
    best_reach_score: float
    directional_refinement_required: bool


@dataclass(frozen=True, slots=True)
class PoseAnchorMatchSummary:
    pose_id: str
    matches: tuple[ResidueAnchorMatch, ...]
    matched_anchor_count: int
    matched_residue_count: int
    anchor_coverage_fraction: float
    total_best_reach_score: float
    interaction_kind_counts: tuple[tuple[str, int], ...]


class PoseAnchorMatcher:
    """Coarse hostability only; directional/rotamer feasibility is deliberately deferred."""

    def __init__(self, config: AnchorHostabilityConfig | None = None) -> None:
        self.config = config or AnchorHostabilityConfig()

    def _compatible(self, anchor: AnchorCandidate, distance: float) -> tuple[tuple[str, ...], float]:
        accepted: list[tuple[str, float]] = []
        envelope = anchor.distance_tolerance + self.config.ca_geometry_slack
        for amino_acid in anchor.partner_amino_acids:
            error = abs(distance - _SIDECHAIN_REACH[amino_acid])
            if error <= envelope:
                score = anchor.weight * math.exp(-0.5 * (error / envelope) ** 2)
                accepted.append((amino_acid, score))
        return tuple(value[0] for value in accepted), max((value[1] for value in accepted), default=0.0)

    def match(
        self,
        pose: PoseCatalogEntry,
        scaffold_ca: tuple[ScaffoldCA, ...],
        anchors: tuple[AnchorCandidate, ...],
    ) -> PoseAnchorMatchSummary:
        placed = tuple(
            ScaffoldCA(item.residue_index, item.residue_label, pose.transform.apply_position(item.position))
            for item in scaffold_ca
        )
        retained: list[ResidueAnchorMatch] = []
        for anchor in anchors:
            candidates: list[ResidueAnchorMatch] = []
            for residue in placed:
                distance = residue.position.distance_to(anchor.position)
                amino_acids, score = self._compatible(anchor, distance)
                if amino_acids:
                    candidates.append(ResidueAnchorMatch(
                        pose_id=pose.pose_id,
                        residue_index=residue.residue_index,
                        residue_label=residue.residue_label,
                        anchor_id=anchor.candidate_id,
                        interaction_kind=anchor.interaction_kind.value,
                        compatible_amino_acids=amino_acids,
                        ca_anchor_distance=distance,
                        best_reach_score=score,
                        directional_refinement_required=anchor.direction is not None,
                    ))
            candidates.sort(key=lambda value: (
                -value.best_reach_score, value.residue_index, value.anchor_id
            ))
            retained.extend(candidates[: self.config.maximum_residues_per_anchor])
        retained.sort(key=lambda value: (value.anchor_id, value.residue_index))
        matches = tuple(retained)
        anchor_ids = {value.anchor_id for value in matches}
        residue_indices = {value.residue_index for value in matches}
        kinds = Counter(value.interaction_kind for value in matches)
        return PoseAnchorMatchSummary(
            pose_id=pose.pose_id,
            matches=matches,
            matched_anchor_count=len(anchor_ids),
            matched_residue_count=len(residue_indices),
            anchor_coverage_fraction=len(anchor_ids) / len(anchors) if anchors else 0.0,
            total_best_reach_score=sum(value.best_reach_score for value in matches),
            interaction_kind_counts=tuple(sorted(kinds.items())),
        )
PY

    cat >"$payload/scripts/diagnostics/smoke_pose_anchor_matching.py" <<'PY'
#!/usr/bin/env python3
"""Validate unique pose/field provenance and summarize coarse anchor hostability."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatcher, ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.runtime import ProjectPaths


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def _scaffold_ca(structure, chain_id: str) -> tuple[ScaffoldCA, ...]:
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        key = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip())
        result.append(ScaffoldCA(
            len(result), key.label(),
            position=Vector3(*(float(value) for value in residue["CA"].coord)),
        ))
    return tuple(result)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--pose-catalog", required=True, type=Path)
    parser.add_argument("--field-artifact-sha256", required=True)
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target = TargetRegistryLoader(paths).load(
            manifest_path=args.manifest, patch_path=args.patch
        )
        catalog = AdmissionCatalogReader().load(args.pose_catalog)
        field = FieldCache(paths.cache_root / "interaction_fields").load(
            args.field_artifact_sha256
        )
        scaffold = StructureLoader().load(args.scaffold)
        if catalog.target_id != target.target_id:
            raise ValueError("pose catalog target_id differs from target registry")
        if catalog.scaffold_sha256 != _sha256(scaffold.source_path):
            raise ValueError("pose catalog scaffold SHA256 differs from scaffold file")
        if field.receptor_sha256 != target.receptor.sha256:
            raise ValueError("interaction field receptor SHA256 differs from target registry")
        expected_labels = tuple(item.label() for item in target.patch.residues)
        if field.target_residue_labels != expected_labels:
            raise ValueError("interaction field target residues differ from target patch")
        ca = _scaffold_ca(scaffold, args.chain)
        matcher = PoseAnchorMatcher()
        summaries = tuple(matcher.match(entry, ca, field.anchors) for entry in catalog.entries)
        matched = tuple(value for value in summaries if value.matched_anchor_count)
        if not matched:
            raise ValueError("no unique admitted pose can host any target anchor")
        coverage = [value.anchor_coverage_fraction for value in summaries]
        scores = [value.total_best_reach_score for value in summaries]
        ranked = sorted(summaries, key=lambda value: (
            -value.anchor_coverage_fraction, -value.total_best_reach_score, value.pose_id
        ))
        print(json.dumps({
            "status": "PASS",
            "target_id": target.target_id,
            "unique_pose_count": len(catalog.entries),
            "scaffold_residue_count": len(ca),
            "anchor_count": len(field.anchors),
            "matched_pose_count": len(matched),
            "unmatched_pose_count": len(summaries) - len(matched),
            "coverage_minimum": min(coverage),
            "coverage_median": statistics.median(coverage),
            "coverage_maximum": max(coverage),
            "score_median": statistics.median(scores),
            "score_maximum": max(scores),
            "top_pose_summaries": [
                {
                    "pose_id": value.pose_id,
                    "matched_anchor_count": value.matched_anchor_count,
                    "matched_residue_count": value.matched_residue_count,
                    "anchor_coverage_fraction": value.anchor_coverage_fraction,
                    "total_best_reach_score": value.total_best_reach_score,
                    "interaction_kind_counts": dict(value.interaction_kind_counts),
                }
                for value in ranked[:12]
            ],
            "pose_catalog_artifact_sha256": catalog.artifact_sha256,
            "pose_catalog_fingerprint": catalog.catalog_fingerprint,
            "field_artifact_sha256": field.artifact_sha256,
            "observed_field_fingerprint": field.observed_field_fingerprint,
            "directional_matches_are_provisional": True,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/interaction_field/test_pose_anchor_matcher.py" <<'PY'
from foldbindrl.interaction_field import AnchorCandidate, InteractionKind, Vector3
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatcher, ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry
from foldbindrl.pose.rigid_transform import RigidTransform


def test_reach_envelope_retains_compatible_residues_and_marks_directional() -> None:
    pose = PoseCatalogEntry(RigidTransform.identity().pose_id(), RigidTransform.identity(), 1, 3.0, 10)
    residues = (
        ScaffoldCA(0, "1", Vector3(0.0, 0.0, 0.0)),
        ScaffoldCA(1, "2", Vector3(20.0, 0.0, 0.0)),
    )
    anchor = AnchorCandidate(
        interaction_kind=InteractionKind.HYDROGEN_BOND_ACCEPTOR,
        receptor_residue_id="A:42", partner_amino_acids=("K", "N"),
        position=Vector3(5.0, 0.0, 0.0), direction=Vector3(-1.0, 0.0, 0.0),
        weight=1.0, distance_tolerance=1.0, angular_tolerance_degrees=30.0,
        source="fixture",
    )
    summary = PoseAnchorMatcher().match(pose, residues, (anchor,))
    assert summary.matched_anchor_count == 1
    assert summary.matched_residue_count == 1
    assert summary.anchor_coverage_fraction == 1.0
    assert summary.matches[0].directional_refinement_required
    assert set(summary.matches[0].compatible_amino_acids) == {"K", "N"}


def test_unreachable_anchor_produces_empty_summary() -> None:
    pose = PoseCatalogEntry(RigidTransform.identity().pose_id(), RigidTransform.identity(), 1, 3.0, 10)
    anchor = AnchorCandidate(
        interaction_kind=InteractionKind.NEGATIVE_CHARGE,
        receptor_residue_id="A:42", partner_amino_acids=("K", "R"),
        position=Vector3(30.0, 0.0, 0.0), direction=None, weight=1.5,
        distance_tolerance=1.0, angular_tolerance_degrees=None, source="fixture",
    )
    summary = PoseAnchorMatcher().match(
        pose, (ScaffoldCA(0, "1", Vector3(0.0, 0.0, 0.0)),), (anchor,)
    )
    assert summary.matches == ()
    assert summary.anchor_coverage_fraction == 0.0
PY

    cat >"$payload/docs/architecture/pose_anchor_matching.md" <<'MD'
# Unique Pose to Target Anchor Matching

Stage 7A loads and verifies the Stage 6E unique-pose artifact and Stage 5C interaction-field artifact, then performs a
sparse C-alpha reach-envelope match.

```text
691 unique poses x 55 scaffold CA positions x 34 target anchors
                              |
                  amino-acid side-chain reach envelope
                              |
             top residue hosts per anchor and pose summary
```

The reach table estimates CA-to-functional-atom span for each canonical amino acid. A positional match is retained when
the observed distance is inside `sidechain_reach +/- (anchor_tolerance + 1.5 A)`. At most four residue hosts are retained
per anchor per pose. Directional hydrogen-bond matches are explicitly provisional because no side-chain rotamer has yet
been placed. Stage 7B will build the dense Lx20 opportunity map; a later rotamer stage must enforce exact directionality.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_7A_STATUS=FAIL\nRC=195\nREASON=EXISTING_FILE_CONFLICT\nLOG=%s\n' "$log_file"
        return 195
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    [ "$install_rc" -eq 0 ] || return 196
    chmod 750 "$project/scripts/diagnostics/smoke_pose_anchor_matching.py" || true

    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/pose tests/unit/input tests/unit/interaction_field \
                tests/unit/topology tests/unit/scaffold_library tests/unit/runtime tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_7A_STATUS=FAIL\nRC=197\nTEST_RC=%s\nREASON=POSE_ANCHOR_MATCHING_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 197
    fi

    printf 'STAGE_7A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPOSE_CATALOG_READER_READY=true\nCA_REACH_ENVELOPE_READY=true\nPOSE_ANCHOR_MATCHING_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_7a_main "$@"
STAGE_7A_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_7A_RC"
fi
return "$STAGE_7A_RC"
