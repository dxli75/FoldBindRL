#!/usr/bin/env bash
# FoldBindRL_next Stage 7B: per-pose Lx20 interaction opportunity maps.

stage_7b_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_7b}"
    local log_file="${log_root}/27_initialize_interaction_opportunity_maps.log"
    local payload="${log_root}/payload.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root" || return 200
    : >"$log_file"
    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_7B_STATUS=FAIL\nRC=201\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 201
    fi
    if [ ! -f "$project/src/foldbindrl/interaction_field/pose_anchor_matcher.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/admission_catalog_reader.py" ]; then
        printf 'STAGE_7B_STATUS=FAIL\nRC=202\nREASON=STAGE_7A_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 202
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader; from foldbindrl.interaction_field.field_cache import FieldCache' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    [ "$dependency_rc" -eq 0 ] || return 203

    mkdir -p "$payload/src/foldbindrl/interaction_field" \
        "$payload/scripts/diagnostics" "$payload/tests/unit/interaction_field" \
        "$payload/docs/architecture" || return 204

    cat >"$payload/src/foldbindrl/interaction_field/opportunity_map.py" <<'PY'
"""Bounded residue-by-amino-acid interaction opportunity maps for fixed scaffold poses."""

from __future__ import annotations

import hashlib
import json
import math
from dataclasses import dataclass

from foldbindrl.interaction_field.candidates import AnchorCandidate
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry

from .pose_anchor_matcher import ScaffoldCA


AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"
_AA_INDEX = {value: index for index, value in enumerate(AMINO_ACID_ORDER)}
_SIDECHAIN_REACH = {
    "A": 1.5, "C": 2.8, "D": 3.5, "E": 4.5, "F": 5.0,
    "G": 0.5, "H": 4.5, "I": 3.8, "K": 6.0, "L": 3.8,
    "M": 4.5, "N": 3.5, "P": 2.5, "Q": 4.5, "R": 6.5,
    "S": 2.5, "T": 3.0, "V": 3.0, "W": 6.0, "Y": 5.5,
}


@dataclass(frozen=True, slots=True)
class OpportunityMapConfig:
    ca_geometry_slack: float = 1.5
    directional_provisional_scale: float = 0.5
    maximum_anchor_weight: float = 1.5
    serialization_decimals: int = 8

    def __post_init__(self) -> None:
        if self.ca_geometry_slack < 0.0:
            raise ValueError("ca_geometry_slack must be non-negative")
        if not 0.0 < self.directional_provisional_scale <= 1.0:
            raise ValueError("directional_provisional_scale must be in (0, 1]")
        if self.maximum_anchor_weight <= 0.0 or self.serialization_decimals < 1:
            raise ValueError("invalid opportunity-map normalization settings")


@dataclass(frozen=True, slots=True)
class InteractionOpportunityMap:
    pose_id: str
    residue_labels: tuple[str, ...]
    amino_acid_order: str
    values: tuple[tuple[float, ...], ...]
    nonzero_count: int
    active_residue_count: int
    total_opportunity: float
    map_fingerprint: str

    @property
    def shape(self) -> tuple[int, int]:
        return (len(self.values), len(self.amino_acid_order))


class OpportunityMapBuilder:
    """Aggregate independent anchor opportunities with bounded noisy-OR semantics."""

    def __init__(self, config: OpportunityMapConfig | None = None) -> None:
        self.config = config or OpportunityMapConfig()

    def _contribution(self, anchor: AnchorCandidate, amino_acid: str, distance: float) -> float:
        envelope = anchor.distance_tolerance + self.config.ca_geometry_slack
        error = abs(distance - _SIDECHAIN_REACH[amino_acid])
        if error > envelope:
            return 0.0
        geometry = math.exp(-0.5 * (error / envelope) ** 2)
        chemistry = min(1.0, anchor.weight / self.config.maximum_anchor_weight)
        directional = self.config.directional_provisional_scale if anchor.direction is not None else 1.0
        return min(0.95, geometry * chemistry * directional)

    def build(
        self,
        pose: PoseCatalogEntry,
        scaffold_ca: tuple[ScaffoldCA, ...],
        anchors: tuple[AnchorCandidate, ...],
    ) -> InteractionOpportunityMap:
        residual = [[1.0] * len(AMINO_ACID_ORDER) for _ in scaffold_ca]
        for residue_index, residue in enumerate(scaffold_ca):
            placed = pose.transform.apply_position(residue.position)
            for anchor in anchors:
                distance = placed.distance_to(anchor.position)
                for amino_acid in anchor.partner_amino_acids:
                    contribution = self._contribution(anchor, amino_acid, distance)
                    if contribution:
                        column = _AA_INDEX[amino_acid]
                        residual[residue_index][column] *= 1.0 - contribution
        values = tuple(tuple(
            round(1.0 - value, self.config.serialization_decimals) for value in row
        ) for row in residual)
        nonzero = sum(value > 0.0 for row in values for value in row)
        active = sum(any(value > 0.0 for value in row) for row in values)
        total = round(sum(value for row in values for value in row), self.config.serialization_decimals)
        document = {
            "contract": "interaction-opportunity-map-v1",
            "pose_id": pose.pose_id,
            "residue_labels": [value.residue_label for value in scaffold_ca],
            "amino_acid_order": AMINO_ACID_ORDER,
            "values": values,
            "config": {name: getattr(self.config, name) for name in self.config.__dataclass_fields__},
        }
        fingerprint = hashlib.sha256(
            json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
        ).hexdigest()
        return InteractionOpportunityMap(
            pose.pose_id, tuple(value.residue_label for value in scaffold_ca),
            AMINO_ACID_ORDER, values, nonzero, active, total, fingerprint,
        )
PY

    cat >"$payload/src/foldbindrl/interaction_field/opportunity_artifact.py" <<'PY'
"""Content-addressed collection of interaction opportunity maps."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from .opportunity_map import InteractionOpportunityMap, OpportunityMapConfig


class OpportunityArtifactError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class OpportunityMapArtifact:
    target_id: str
    scaffold_sha256: str
    pose_catalog_artifact_sha256: str
    pose_catalog_fingerprint: str
    field_artifact_sha256: str
    observed_field_fingerprint: str
    config: OpportunityMapConfig
    maps: tuple[InteractionOpportunityMap, ...]
    collection_fingerprint: str

    @classmethod
    def create(cls, *, target_id: str, scaffold_sha256: str,
               pose_catalog_artifact_sha256: str, pose_catalog_fingerprint: str,
               field_artifact_sha256: str, observed_field_fingerprint: str,
               config: OpportunityMapConfig,
               maps: tuple[InteractionOpportunityMap, ...]) -> "OpportunityMapArtifact":
        if not maps or tuple(item.pose_id for item in maps) != tuple(sorted({item.pose_id for item in maps})):
            raise OpportunityArtifactError("opportunity maps must be non-empty, sorted, and pose-unique")
        core = {
            "contract": "interaction-opportunity-map-collection-v1",
            "target_id": target_id, "scaffold_sha256": scaffold_sha256,
            "pose_catalog_artifact_sha256": pose_catalog_artifact_sha256,
            "pose_catalog_fingerprint": pose_catalog_fingerprint,
            "field_artifact_sha256": field_artifact_sha256,
            "observed_field_fingerprint": observed_field_fingerprint,
            "config": {name: getattr(config, name) for name in config.__dataclass_fields__},
            "map_fingerprints": [item.map_fingerprint for item in maps],
        }
        fingerprint = hashlib.sha256(json.dumps(
            core, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return cls(target_id, scaffold_sha256, pose_catalog_artifact_sha256,
                   pose_catalog_fingerprint, field_artifact_sha256,
                   observed_field_fingerprint, config, maps, fingerprint)

    def to_document(self) -> dict[str, object]:
        return {
            "contract": "interaction-opportunity-map-collection-v1",
            "target_id": self.target_id, "scaffold_sha256": self.scaffold_sha256,
            "pose_catalog_artifact_sha256": self.pose_catalog_artifact_sha256,
            "pose_catalog_fingerprint": self.pose_catalog_fingerprint,
            "field_artifact_sha256": self.field_artifact_sha256,
            "observed_field_fingerprint": self.observed_field_fingerprint,
            "config": {name: getattr(self.config, name) for name in self.config.__dataclass_fields__},
            "map_count": len(self.maps), "collection_fingerprint": self.collection_fingerprint,
            "maps": [{
                "pose_id": item.pose_id, "residue_labels": list(item.residue_labels),
                "amino_acid_order": item.amino_acid_order,
                "values": [list(row) for row in item.values],
                "nonzero_count": item.nonzero_count,
                "active_residue_count": item.active_residue_count,
                "total_opportunity": item.total_opportunity,
                "map_fingerprint": item.map_fingerprint,
            } for item in self.maps],
        }


@dataclass(frozen=True, slots=True)
class StoredOpportunityArtifact:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class OpportunityArtifactStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "interaction_opportunity_maps"

    def write(self, artifact: OpportunityMapArtifact) -> StoredOpportunityArtifact:
        payload = json.dumps(artifact.to_document(), sort_keys=True, separators=(",", ":"),
                             allow_nan=False).encode("utf-8")
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        temporary = self.root / f".{digest}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try:
                os.link(temporary, output)
            except FileExistsError:
                pass
        finally:
            temporary.unlink(missing_ok=True)
        observed = output.read_bytes()
        verified = observed == payload and hashlib.sha256(observed).hexdigest() == digest
        if not verified:
            raise OpportunityArtifactError("opportunity artifact roundtrip failed")
        return StoredOpportunityArtifact(digest, output, True)
PY

    cat >"$payload/scripts/diagnostics/cache_interaction_opportunity_maps.py" <<'PY'
#!/usr/bin/env python3
"""Build and cache all unique-pose Lx20 interaction opportunity maps."""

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
from foldbindrl.interaction_field.opportunity_artifact import OpportunityArtifactStore, OpportunityMapArtifact
from foldbindrl.interaction_field.opportunity_map import OpportunityMapBuilder
from foldbindrl.interaction_field.pose_anchor_matcher import ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.runtime import ProjectPaths


def _sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024): digest.update(chunk)
    return digest.hexdigest()


def _ca(structure, chain: str) -> tuple[ScaffoldCA, ...]:
    result = []
    for residue in structure.first_model[chain]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue: continue
        label = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()).label()
        result.append(ScaffoldCA(len(result), label, Vector3(
            *(float(value) for value in residue["CA"].coord)
        )))
    return tuple(result)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--pose-catalog", required=True, type=Path)
    parser.add_argument("--field-artifact-sha256", required=True)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target = TargetRegistryLoader(paths).load(manifest_path=args.manifest, patch_path=args.patch)
        catalog = AdmissionCatalogReader().load(args.pose_catalog)
        field = FieldCache(paths.cache_root / "interaction_fields").load(args.field_artifact_sha256)
        scaffold = StructureLoader().load(args.scaffold)
        scaffold_hash = _sha256(scaffold.source_path)
        if catalog.target_id != target.target_id or catalog.scaffold_sha256 != scaffold_hash:
            raise ValueError("pose catalog target/scaffold provenance mismatch")
        if field.receptor_sha256 != target.receptor.sha256:
            raise ValueError("interaction field receptor provenance mismatch")
        if field.target_residue_labels != tuple(value.label() for value in target.patch.residues):
            raise ValueError("interaction field patch provenance mismatch")
        builder = OpportunityMapBuilder()
        ca = _ca(scaffold, args.chain)
        maps = tuple(builder.build(entry, ca, field.anchors) for entry in catalog.entries)
        artifact = OpportunityMapArtifact.create(
            target_id=target.target_id, scaffold_sha256=scaffold_hash,
            pose_catalog_artifact_sha256=catalog.artifact_sha256,
            pose_catalog_fingerprint=catalog.catalog_fingerprint,
            field_artifact_sha256=field.artifact_sha256,
            observed_field_fingerprint=field.observed_field_fingerprint,
            config=builder.config, maps=maps,
        )
        stored = OpportunityArtifactStore(args.project_root).write(artifact) if args.write else None
        active = [item for item in maps if item.nonzero_count]
        ranked = sorted(maps, key=lambda item: (-item.total_opportunity, item.pose_id))
        print(json.dumps({
            "status": "PASS", "target_id": target.target_id,
            "map_count": len(maps), "active_map_count": len(active),
            "zero_map_count": len(maps) - len(active),
            "map_shape": [len(ca), 20], "amino_acid_order": maps[0].amino_acid_order,
            "nonzero_count_total": sum(item.nonzero_count for item in maps),
            "active_residue_count_median": statistics.median(item.active_residue_count for item in maps),
            "total_opportunity_median": statistics.median(item.total_opportunity for item in maps),
            "total_opportunity_maximum": max(item.total_opportunity for item in maps),
            "top_map_summaries": [{
                "pose_id": item.pose_id, "nonzero_count": item.nonzero_count,
                "active_residue_count": item.active_residue_count,
                "total_opportunity": item.total_opportunity,
                "map_fingerprint": item.map_fingerprint,
            } for item in ranked[:12]],
            "collection_fingerprint": artifact.collection_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else False,
            "pose_catalog_artifact_sha256": catalog.artifact_sha256,
            "field_artifact_sha256": field.artifact_sha256,
            "directional_provisional_scale": builder.config.directional_provisional_scale,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/interaction_field/test_opportunity_map.py" <<'PY'
from foldbindrl.interaction_field import AnchorCandidate, InteractionKind, Vector3
from foldbindrl.interaction_field.opportunity_map import AMINO_ACID_ORDER, OpportunityMapBuilder
from foldbindrl.interaction_field.pose_anchor_matcher import ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import PoseCatalogEntry
from foldbindrl.pose.rigid_transform import RigidTransform


def _pose():
    transform = RigidTransform.identity()
    return PoseCatalogEntry(transform.pose_id(), transform, 1, 3.0, 10)


def _anchor(direction):
    return AnchorCandidate(
        InteractionKind.HYDROGEN_BOND_ACCEPTOR, "A:42", ("K", "N"),
        Vector3(5.0, 0.0, 0.0), direction, 1.0, 1.0,
        30.0 if direction else None, "fixture",
    )


def test_map_has_frozen_shape_order_and_chemistry() -> None:
    result = OpportunityMapBuilder().build(
        _pose(), (ScaffoldCA(0, "1", Vector3(0.0, 0.0, 0.0)),), (_anchor(None),)
    )
    assert result.shape == (1, 20)
    assert result.amino_acid_order == AMINO_ACID_ORDER
    assert result.values[0][AMINO_ACID_ORDER.index("K")] > 0.0
    assert result.values[0][AMINO_ACID_ORDER.index("N")] > 0.0
    assert result.values[0][AMINO_ACID_ORDER.index("A")] == 0.0
    assert len(result.map_fingerprint) == 64


def test_directional_anchor_is_provisionally_downweighted() -> None:
    ca = (ScaffoldCA(0, "1", Vector3(0.0, 0.0, 0.0)),)
    nondirectional = OpportunityMapBuilder().build(_pose(), ca, (_anchor(None),))
    directional = OpportunityMapBuilder().build(
        _pose(), ca, (_anchor(Vector3(-1.0, 0.0, 0.0)),)
    )
    column = AMINO_ACID_ORDER.index("K")
    assert 0.0 < directional.values[0][column] < nondirectional.values[0][column] <= 1.0


def test_far_anchor_produces_zero_map() -> None:
    far = AnchorCandidate(InteractionKind.NEGATIVE_CHARGE, "A:42", ("K", "R"),
                          Vector3(30.0, 0.0, 0.0), None, 1.5, 1.0, None, "fixture")
    result = OpportunityMapBuilder().build(
        _pose(), (ScaffoldCA(0, "1", Vector3(0.0, 0.0, 0.0)),), (far,)
    )
    assert result.nonzero_count == 0 and result.total_opportunity == 0.0
PY

    cat >"$payload/docs/architecture/interaction_opportunity_maps.md" <<'MD'
# Lx20 Interaction Opportunity Maps

Stage 7B expands coarse target-anchor hostability into one bounded matrix per unique pose. Rows are scaffold residues and
columns use the frozen amino-acid order `ACDEFGHIKLMNPQRSTVWY`.

Each anchor contributes a geometry/chemistry score to compatible amino acids. Independent opportunities are combined with
`1 - product(1 - contribution)`, keeping every cell in `[0,1]`. Directional anchors are multiplied by 0.5 until an explicit
rotamer validates their angle. Zero maps are preserved so the artifact stays index-aligned with all 691 unique poses.

The content-addressed collection binds the pose catalog, target field, scaffold, configuration, every matrix fingerprint,
and full matrix values. Stage 7C will intersect these soft maps with the HHH hard legal-action mask.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    [ "$conflict_count" -eq 0 ] || return 205
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    [ "$install_rc" -eq 0 ] || return 206
    chmod 750 "$project/scripts/diagnostics/cache_interaction_opportunity_maps.py" || true
    (cd "$project" && PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q tests/unit/pose tests/unit/input tests/unit/interaction_field \
        tests/unit/topology tests/unit/scaffold_library tests/unit/runtime tests/unit/schema) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_7B_STATUS=FAIL\nRC=207\nTEST_RC=%s\nLOG=%s\n' "$test_rc" "$log_file"; return 207
    fi
    printf 'STAGE_7B_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nL20_OPPORTUNITY_MAP_READY=true\nBOUNDED_NOISY_OR_READY=true\nOPPORTUNITY_MAP_CACHE_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

stage_7b_main "$@"
STAGE_7B_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then exit "$STAGE_7B_RC"; fi
return "$STAGE_7B_RC"
