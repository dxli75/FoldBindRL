#!/usr/bin/env bash
# FoldBindRL_next Stage 8A: immutable ScaffoldPoseContext collection and cache.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_8a"
    local log_file="${log_root}/29_initialize_scaffold_pose_context_artifact.log"
    local payload="${log_root}/payload.$$"
    local rc=0 dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=231\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 231
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=232\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 232
    fi
    if [ ! -f "$project/src/foldbindrl/prior/pose_design_prior.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/opportunity_artifact_reader.py" ] || \
       [ ! -f "$project/src/foldbindrl/pose/admission_catalog_reader.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/pose_anchor_matcher.py" ] || \
       [ ! -f "$project/src/foldbindrl/schema/scaffold_pose_context.py" ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=233\nREASON=STAGE_1E_6E_7A_7B_OR_7C_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 233
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.schema import ScaffoldPoseContext; from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader; from foldbindrl.interaction_field.opportunity_artifact_reader import OpportunityArtifactReader' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=234\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 234
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/prior" \
        "$payload/src/foldbindrl/context" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/context" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=235
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/prior/pose_design_prior_reader.py" <<'PY'
"""Strict reader for content-addressed Stage 7C pose-design-prior collections."""

from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class PoseDesignPriorReadError(ValueError):
    """Prior bytes, matrix invariants, fingerprints, or provenance are invalid."""


def _canonical(document: Mapping[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


@dataclass(frozen=True, slots=True)
class LoadedPoseDesignPrior:
    pose_id: str
    values: tuple[tuple[float, ...], ...]
    source_map_fingerprint: str
    illegal_nonzero_removed_count: int
    nonzero_count: int
    active_residue_count: int
    total_prior: float
    prior_fingerprint: str


@dataclass(frozen=True, slots=True)
class LoadedPoseDesignPriorArtifact:
    artifact_sha256: str
    target_id: str
    scaffold_sha256: str
    opportunity_artifact_sha256: str
    opportunity_collection_fingerprint: str
    topology_fingerprint: str
    role_fingerprint: str
    legal_mask_fingerprint: str
    amino_acid_order: str
    legal_mask_rows: tuple[tuple[bool, ...], ...]
    priors: tuple[LoadedPoseDesignPrior, ...]


class PoseDesignPriorReader:
    def load(self, source: str | Path) -> LoadedPoseDesignPriorArtifact:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise PoseDesignPriorReadError("prior artifact must be an existing SHA256-named JSON file")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise PoseDesignPriorReadError("prior artifact filename/content SHA256 mismatch")
        try:
            document = json.loads(payload)
            if document["contract"] != "pose-design-prior-collection-v1":
                raise PoseDesignPriorReadError("unsupported pose-design-prior contract")
            amino_acid_order = str(document["amino_acid_order"])
            mask_rows = tuple(
                tuple(bool(int(value)) for value in row) for row in document["legal_mask_rows"]
            )
            priors = tuple(
                LoadedPoseDesignPrior(
                    pose_id=str(item["pose_id"]),
                    values=tuple(tuple(float(value) for value in row) for row in item["values"]),
                    source_map_fingerprint=str(item["source_map_fingerprint"]),
                    illegal_nonzero_removed_count=int(item["illegal_nonzero_removed_count"]),
                    nonzero_count=int(item["nonzero_count"]),
                    active_residue_count=int(item["active_residue_count"]),
                    total_prior=float(item["total_prior"]),
                    prior_fingerprint=str(item["prior_fingerprint"]),
                )
                for item in document["priors"]
            )
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, PoseDesignPriorReadError):
                raise
            raise PoseDesignPriorReadError(f"invalid pose-design-prior document: {error}") from error

        if len(amino_acid_order) != 20 or len(set(amino_acid_order)) != 20:
            raise PoseDesignPriorReadError("amino-acid order must contain 20 unique symbols")
        if not mask_rows or any(len(row) != 20 or not any(row) for row in mask_rows):
            raise PoseDesignPriorReadError("legal mask must be non-empty Lx20 with at least one action per row")
        pose_ids = tuple(item.pose_id for item in priors)
        if len(priors) != int(document["prior_count"]):
            raise PoseDesignPriorReadError("prior count mismatch")
        if pose_ids != tuple(sorted(set(pose_ids))):
            raise PoseDesignPriorReadError("prior pose IDs are not sorted and unique")
        mask_fingerprint = str(document["legal_mask_fingerprint"])
        for item in priors:
            if len(item.values) != len(mask_rows) or any(len(row) != 20 for row in item.values):
                raise PoseDesignPriorReadError(f"prior shape mismatch: {item.pose_id}")
            flat = tuple(value for row in item.values for value in row)
            if any(not math.isfinite(value) or value < 0.0 for value in flat):
                raise PoseDesignPriorReadError(f"prior contains invalid values: {item.pose_id}")
            if any(
                value != 0.0 and not legal
                for row, legal_row in zip(item.values, mask_rows, strict=True)
                for value, legal in zip(row, legal_row, strict=True)
            ):
                raise PoseDesignPriorReadError(f"prior violates hard legal mask: {item.pose_id}")
            nonzero = sum(value > 0.0 for value in flat)
            active = sum(any(value > 0.0 for value in row) for row in item.values)
            total = round(sum(flat), 8)
            if (nonzero, active, total) != (item.nonzero_count, item.active_residue_count, item.total_prior):
                raise PoseDesignPriorReadError(f"prior summary mismatch: {item.pose_id}")
            core = {
                "contract": "pose-design-prior-v1",
                "pose_id": item.pose_id,
                "amino_acid_order": amino_acid_order,
                "values": item.values,
                "source_map_fingerprint": item.source_map_fingerprint,
                "legal_mask_fingerprint": mask_fingerprint,
            }
            if hashlib.sha256(_canonical(core)).hexdigest() != item.prior_fingerprint:
                raise PoseDesignPriorReadError(f"prior fingerprint mismatch: {item.pose_id}")
        return LoadedPoseDesignPriorArtifact(
            artifact_sha256=artifact_sha,
            target_id=str(document["target_id"]),
            scaffold_sha256=str(document["scaffold_sha256"]),
            opportunity_artifact_sha256=str(document["opportunity_artifact_sha256"]),
            opportunity_collection_fingerprint=str(document["opportunity_collection_fingerprint"]),
            topology_fingerprint=str(document["topology_fingerprint"]),
            role_fingerprint=str(document["role_fingerprint"]),
            legal_mask_fingerprint=mask_fingerprint,
            amino_acid_order=amino_acid_order,
            legal_mask_rows=mask_rows,
            priors=priors,
        )
PY

    cat >"$payload/src/foldbindrl/context/scaffold_pose_context_artifact.py" <<'PY'
"""Immutable, content-addressed static environments referenced by MCTSState.context_id."""

from __future__ import annotations

import hashlib
import json
import math
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.opportunity_artifact_reader import LoadedOpportunityArtifact
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatchSummary
from foldbindrl.pose.admission_catalog_reader import LoadedAdmissionCatalog
from foldbindrl.prior.pose_design_prior_reader import LoadedPoseDesignPriorArtifact


class ScaffoldPoseContextArtifactError(ValueError):
    """Static-context inputs are unaligned, non-reproducible, or unsafe to publish."""


def _canonical(document: Mapping[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


@dataclass(frozen=True, slots=True)
class TargetPatchNode:
    residue_label: str
    position: Vector3


@dataclass(frozen=True, slots=True)
class TargetPatchEdge:
    source_residue: str
    target_residue: str
    ca_distance: float


@dataclass(frozen=True, slots=True)
class TargetPatchGraph:
    nodes: tuple[TargetPatchNode, ...]
    edges: tuple[TargetPatchEdge, ...]
    cutoff: float
    graph_fingerprint: str

    @classmethod
    def build(cls, nodes: tuple[TargetPatchNode, ...], cutoff: float = 12.0) -> "TargetPatchGraph":
        if not nodes or cutoff <= 0.0:
            raise ScaffoldPoseContextArtifactError("target patch graph requires nodes and positive cutoff")
        if tuple(node.residue_label for node in nodes) != tuple(sorted({node.residue_label for node in nodes})):
            raise ScaffoldPoseContextArtifactError("target patch nodes must be sorted and residue-unique")
        edges = []
        for index, left in enumerate(nodes):
            for right in nodes[index + 1:]:
                distance = left.position.distance_to(right.position)
                if distance <= cutoff:
                    edges.append(TargetPatchEdge(left.residue_label, right.residue_label, round(distance, 8)))
        core = {
            "contract": "target-patch-ca-graph-v1",
            "cutoff": cutoff,
            "nodes": [{"residue_label": node.residue_label, "position": node.position.as_tuple()} for node in nodes],
            "edges": [{
                "source_residue": edge.source_residue,
                "target_residue": edge.target_residue,
                "ca_distance": edge.ca_distance,
            } for edge in edges],
        }
        return cls(nodes, tuple(edges), cutoff, hashlib.sha256(_canonical(core)).hexdigest())


@dataclass(frozen=True, slots=True)
class ScaffoldPoseContextRecord:
    context_id: str
    pose_id: str
    rotation: tuple[tuple[float, float, float], tuple[float, float, float], tuple[float, float, float]]
    translation: tuple[float, float, float]
    admission_status: str
    origin_count: int
    backbone_hard_clash_pair_count: int
    backbone_minimum_distance: float
    coarse_contact_atom_count: int
    shape_compatibility: float
    matched_anchor_count: int
    matched_residue_count: int
    anchor_coverage_fraction: float
    matched_anchors: tuple[dict[str, Any], ...]
    interaction_opportunity: tuple[tuple[float, ...], ...]
    opportunity_map_fingerprint: str
    design_prior: tuple[tuple[float, ...], ...]
    design_prior_fingerprint: str
    total_prior: float


@dataclass(frozen=True, slots=True)
class ScaffoldPoseContextCollection:
    target_id: str
    receptor_sha256: str
    target_registry_fingerprint: str
    target_patch_fingerprint: str
    target_patch_graph: TargetPatchGraph
    scaffold_path: str
    scaffold_sha256: str
    scaffold_chain_id: str
    scaffold_sequence: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    role_fingerprint: str
    residue_roles: tuple[str, ...]
    amino_acid_order: str
    legal_mask_fingerprint: str
    legal_action_mask: tuple[tuple[bool, ...], ...]
    pose_catalog_artifact_sha256: str
    interaction_field_artifact_sha256: str
    interaction_field_fingerprint: str
    opportunity_artifact_sha256: str
    prior_artifact_sha256: str
    contexts: tuple[ScaffoldPoseContextRecord, ...]
    collection_fingerprint: str

    def to_document(self) -> dict[str, object]:
        return {
            "contract": "scaffold-pose-context-collection-v1",
            "target": {
                "target_id": self.target_id,
                "receptor_sha256": self.receptor_sha256,
                "registry_fingerprint": self.target_registry_fingerprint,
                "patch_fingerprint": self.target_patch_fingerprint,
                "patch_graph": {
                    "contract": "target-patch-ca-graph-v1",
                    "cutoff": self.target_patch_graph.cutoff,
                    "graph_fingerprint": self.target_patch_graph.graph_fingerprint,
                    "nodes": [{"residue_label": node.residue_label, "position": list(node.position.as_tuple())}
                              for node in self.target_patch_graph.nodes],
                    "edges": [{"source_residue": edge.source_residue,
                               "target_residue": edge.target_residue,
                               "ca_distance": edge.ca_distance}
                              for edge in self.target_patch_graph.edges],
                },
            },
            "scaffold": {
                "path": self.scaffold_path,
                "sha256": self.scaffold_sha256,
                "chain_id": self.scaffold_chain_id,
                "sequence": self.scaffold_sequence,
                "target_frame_fingerprint": self.target_frame_fingerprint,
                "topology_fingerprint": self.topology_fingerprint,
            },
            "shared_design_space": {
                "residue_roles": list(self.residue_roles),
                "role_fingerprint": self.role_fingerprint,
                "amino_acid_order": self.amino_acid_order,
                "legal_action_mask": [[int(value) for value in row] for row in self.legal_action_mask],
                "legal_mask_fingerprint": self.legal_mask_fingerprint,
            },
            "source_artifacts": {
                "pose_catalog_sha256": self.pose_catalog_artifact_sha256,
                "interaction_field_sha256": self.interaction_field_artifact_sha256,
                "interaction_field_fingerprint": self.interaction_field_fingerprint,
                "opportunity_artifact_sha256": self.opportunity_artifact_sha256,
                "prior_artifact_sha256": self.prior_artifact_sha256,
            },
            "storage_contract": {
                "static_context_saved_once": True,
                "mcts_state_reference_field": "context_id",
                "mcts_state_must_not_embed_static_context": True,
                "fixed_backbone": True,
                "fixed_length": True,
                "fixed_topology": True,
                "fixed_initial_pose": True,
                "substitution_only": True,
            },
            "context_count": len(self.contexts),
            "collection_fingerprint": self.collection_fingerprint,
            "contexts": [{
                "context_id": item.context_id,
                "pose_id": item.pose_id,
                "rigid_body_transform": {
                    "rotation": [list(row) for row in item.rotation],
                    "translation": list(item.translation),
                },
                "admission": {
                    "status": item.admission_status,
                    "origin_count": item.origin_count,
                    "backbone_hard_clash_pair_count": item.backbone_hard_clash_pair_count,
                    "backbone_minimum_distance": item.backbone_minimum_distance,
                    "coarse_contact_atom_count": item.coarse_contact_atom_count,
                    "shape_compatibility": item.shape_compatibility,
                },
                "cross_interface_graph": {
                    "matched_anchor_count": item.matched_anchor_count,
                    "matched_residue_count": item.matched_residue_count,
                    "anchor_coverage_fraction": item.anchor_coverage_fraction,
                    "edges": list(item.matched_anchors),
                },
                "interaction_opportunity": [list(row) for row in item.interaction_opportunity],
                "opportunity_map_fingerprint": item.opportunity_map_fingerprint,
                "design_prior": [list(row) for row in item.design_prior],
                "design_prior_fingerprint": item.design_prior_fingerprint,
                "total_prior": item.total_prior,
            } for item in self.contexts],
        }


class ScaffoldPoseContextCollectionBuilder:
    def build(
        self, *, target_id: str, receptor_sha256: str, target_registry_fingerprint: str,
        target_patch_fingerprint: str, target_patch_graph: TargetPatchGraph,
        scaffold_path: str, scaffold_chain_id: str, scaffold_sequence: str,
        residue_roles: tuple[str, ...], catalog: LoadedAdmissionCatalog,
        interaction_field_artifact_sha256: str, interaction_field_fingerprint: str,
        opportunity: LoadedOpportunityArtifact, prior: LoadedPoseDesignPriorArtifact,
        match_summaries: tuple[PoseAnchorMatchSummary, ...],
    ) -> ScaffoldPoseContextCollection:
        pose_ids = tuple(item.pose_id for item in catalog.entries)
        opportunity_ids = tuple(item.pose_id for item in opportunity.maps)
        prior_ids = tuple(item.pose_id for item in prior.priors)
        match_ids = tuple(item.pose_id for item in match_summaries)
        if not pose_ids or not (pose_ids == opportunity_ids == prior_ids == match_ids):
            raise ScaffoldPoseContextArtifactError("pose catalog, opportunity, prior, and matches are not aligned")
        if target_id != catalog.target_id or target_id != opportunity.target_id or target_id != prior.target_id:
            raise ScaffoldPoseContextArtifactError("target provenance mismatch")
        if catalog.scaffold_sha256 != opportunity.scaffold_sha256 or catalog.scaffold_sha256 != prior.scaffold_sha256:
            raise ScaffoldPoseContextArtifactError("scaffold provenance mismatch")
        if opportunity.pose_catalog_artifact_sha256 != catalog.artifact_sha256:
            raise ScaffoldPoseContextArtifactError("opportunity does not bind the supplied pose catalog")
        if opportunity.pose_catalog_fingerprint != catalog.catalog_fingerprint:
            raise ScaffoldPoseContextArtifactError("opportunity/pose-catalog fingerprint mismatch")
        if opportunity.field_artifact_sha256 != interaction_field_artifact_sha256:
            raise ScaffoldPoseContextArtifactError("opportunity does not bind the supplied interaction field")
        if opportunity.observed_field_fingerprint != interaction_field_fingerprint:
            raise ScaffoldPoseContextArtifactError("opportunity/interaction-field fingerprint mismatch")
        if prior.opportunity_artifact_sha256 != opportunity.artifact_sha256:
            raise ScaffoldPoseContextArtifactError("prior does not bind the supplied opportunity artifact")
        if prior.opportunity_collection_fingerprint != opportunity.collection_fingerprint:
            raise ScaffoldPoseContextArtifactError("prior/opportunity collection fingerprint mismatch")
        if prior.topology_fingerprint != catalog.topology_fingerprint:
            raise ScaffoldPoseContextArtifactError("prior/catalog topology fingerprint mismatch")
        if len(scaffold_sequence) != len(residue_roles) or len(scaffold_sequence) != len(prior.legal_mask_rows):
            raise ScaffoldPoseContextArtifactError("sequence, roles, and legal-mask lengths differ")

        contexts = []
        for pose, soft, masked, summary in zip(
            catalog.entries, opportunity.maps, prior.priors, match_summaries, strict=True
        ):
            edges = tuple({
                "scaffold_residue_index": match.residue_index,
                "scaffold_residue_label": match.residue_label,
                "target_anchor_id": match.anchor_id,
                "interaction_kind": match.interaction_kind,
                "compatible_amino_acids": list(match.compatible_amino_acids),
                "ca_anchor_distance": round(match.ca_anchor_distance, 8),
                "best_reach_score": round(match.best_reach_score, 8),
                "directional_refinement_required": match.directional_refinement_required,
            } for match in summary.matches)
            identity = {
                "contract": "scaffold-pose-context-v1",
                "target_id": target_id,
                "receptor_sha256": receptor_sha256,
                "target_patch_fingerprint": target_patch_fingerprint,
                "target_patch_graph_fingerprint": target_patch_graph.graph_fingerprint,
                "scaffold_sha256": catalog.scaffold_sha256,
                "pose_id": pose.pose_id,
                "target_frame_fingerprint": catalog.target_frame_fingerprint,
                "topology_fingerprint": catalog.topology_fingerprint,
                "interaction_field_fingerprint": interaction_field_fingerprint,
                "opportunity_map_fingerprint": soft.map_fingerprint,
                "design_prior_fingerprint": masked.prior_fingerprint,
                "role_fingerprint": prior.role_fingerprint,
                "legal_mask_fingerprint": prior.legal_mask_fingerprint,
                "admission_status": "ADMITTED",
            }
            context_id = hashlib.sha256(_canonical(identity)).hexdigest()
            contact_count = pose.maximum_contacting_scaffold_atom_count
            contexts.append(ScaffoldPoseContextRecord(
                context_id=context_id,
                pose_id=pose.pose_id,
                rotation=pose.transform.rotation.rows,
                translation=pose.transform.translation.as_tuple(),
                admission_status="ADMITTED",
                origin_count=pose.origin_count,
                backbone_hard_clash_pair_count=0,
                backbone_minimum_distance=round(pose.minimum_distance, 8),
                coarse_contact_atom_count=contact_count,
                shape_compatibility=round(1.0 - math.exp(-contact_count / 10.0), 8),
                matched_anchor_count=summary.matched_anchor_count,
                matched_residue_count=summary.matched_residue_count,
                anchor_coverage_fraction=round(summary.anchor_coverage_fraction, 8),
                matched_anchors=edges,
                interaction_opportunity=soft.values,
                opportunity_map_fingerprint=soft.map_fingerprint,
                design_prior=masked.values,
                design_prior_fingerprint=masked.prior_fingerprint,
                total_prior=masked.total_prior,
            ))
        contexts_tuple = tuple(contexts)
        # The artifact remains pose-sorted for alignment; context IDs only need to be collision-free.
        if len({item.context_id for item in contexts_tuple}) != len(contexts_tuple):
            raise ScaffoldPoseContextArtifactError("context_id collision")
        collection_core = {
            "contract": "scaffold-pose-context-collection-v1",
            "target_id": target_id,
            "receptor_sha256": receptor_sha256,
            "target_registry_fingerprint": target_registry_fingerprint,
            "target_patch_fingerprint": target_patch_fingerprint,
            "target_patch_graph_fingerprint": target_patch_graph.graph_fingerprint,
            "scaffold_sha256": catalog.scaffold_sha256,
            "scaffold_chain_id": scaffold_chain_id,
            "scaffold_sequence": scaffold_sequence,
            "target_frame_fingerprint": catalog.target_frame_fingerprint,
            "topology_fingerprint": catalog.topology_fingerprint,
            "role_fingerprint": prior.role_fingerprint,
            "legal_mask_fingerprint": prior.legal_mask_fingerprint,
            "source_artifacts": [catalog.artifact_sha256, interaction_field_artifact_sha256,
                                 opportunity.artifact_sha256, prior.artifact_sha256],
            "context_ids": [item.context_id for item in contexts_tuple],
        }
        return ScaffoldPoseContextCollection(
            target_id=target_id, receptor_sha256=receptor_sha256,
            target_registry_fingerprint=target_registry_fingerprint,
            target_patch_fingerprint=target_patch_fingerprint,
            target_patch_graph=target_patch_graph,
            scaffold_path=scaffold_path, scaffold_sha256=catalog.scaffold_sha256,
            scaffold_chain_id=scaffold_chain_id, scaffold_sequence=scaffold_sequence,
            target_frame_fingerprint=catalog.target_frame_fingerprint,
            topology_fingerprint=catalog.topology_fingerprint,
            role_fingerprint=prior.role_fingerprint, residue_roles=residue_roles,
            amino_acid_order=prior.amino_acid_order,
            legal_mask_fingerprint=prior.legal_mask_fingerprint,
            legal_action_mask=prior.legal_mask_rows,
            pose_catalog_artifact_sha256=catalog.artifact_sha256,
            interaction_field_artifact_sha256=interaction_field_artifact_sha256,
            interaction_field_fingerprint=interaction_field_fingerprint,
            opportunity_artifact_sha256=opportunity.artifact_sha256,
            prior_artifact_sha256=prior.artifact_sha256,
            contexts=contexts_tuple,
            collection_fingerprint=hashlib.sha256(_canonical(collection_core)).hexdigest(),
        )


@dataclass(frozen=True, slots=True)
class StoredScaffoldPoseContextCollection:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class ScaffoldPoseContextStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "scaffold_pose_contexts"

    def write(self, collection: ScaffoldPoseContextCollection) -> StoredScaffoldPoseContextCollection:
        payload = _canonical(collection.to_document())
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
            raise ScaffoldPoseContextArtifactError("ScaffoldPoseContext artifact roundtrip failed")
        return StoredScaffoldPoseContextCollection(digest, output, True)
PY

    cat >"$payload/scripts/diagnostics/cache_scaffold_pose_contexts.py" <<'PY'
#!/usr/bin/env python3
"""Materialize real PD-L1/HHH static ScaffoldPoseContext records and cache them once."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.scaffold_pose_context_artifact import (
    ScaffoldPoseContextCollectionBuilder, ScaffoldPoseContextStore,
    TargetPatchGraph, TargetPatchNode,
)
from foldbindrl.input import ResidueKey, StructureLoader
from foldbindrl.input.target_registry import TargetRegistryLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.opportunity_artifact_reader import OpportunityArtifactReader
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatcher, ScaffoldCA
from foldbindrl.pose.admission_catalog_reader import AdmissionCatalogReader
from foldbindrl.prior.pose_design_prior_reader import PoseDesignPriorReader
from foldbindrl.runtime import ProjectPaths
from foldbindrl.topology import HHHAdapter
from foldbindrl.topology.dssp import DsspRunner
from foldbindrl.topology.hhh_roles import assign_hhh_roles
from foldbindrl.topology.legal_mask import build_hhh_legal_action_mask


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
        label = ResidueKey(int(residue.id[1]), str(residue.id[2]).strip()).label()
        result.append(ScaffoldCA(
            len(result), label, Vector3(*(float(value) for value in residue["CA"].coord))
        ))
    return tuple(result)


def _target_patch_nodes(target) -> tuple[TargetPatchNode, ...]:
    chain = target.loaded_structure.first_model[target.patch.chain_id]
    result = []
    for key in target.patch.residues:
        residue_id = (" ", key.sequence_number, key.insertion_code or " ")
        residue = chain[residue_id]
        if "CA" not in residue:
            raise ValueError(f"target patch residue lacks CA atom: {key.label()}")
        result.append(TargetPatchNode(
            key.label(), Vector3(*(float(value) for value in residue["CA"].coord))
        ))
    return tuple(sorted(result, key=lambda item: item.residue_label))


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--manifest", required=True, type=Path)
    parser.add_argument("--patch", required=True, type=Path)
    parser.add_argument("--scaffold", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--pose-catalog", required=True, type=Path)
    parser.add_argument("--field-artifact-sha256", required=True)
    parser.add_argument("--opportunity-artifact", required=True, type=Path)
    parser.add_argument("--prior-artifact", required=True, type=Path)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = ProjectPaths.from_project_root(args.project_root)
        target = TargetRegistryLoader(paths).load(manifest_path=args.manifest, patch_path=args.patch)
        scaffold = StructureLoader().load(args.scaffold)
        annotation = DsspRunner(args.mkdssp).annotate(scaffold)
        topology = HHHAdapter().parse(annotation.sequence(args.chain), annotation.dssp_string(args.chain))
        roles = assign_hhh_roles(annotation, chain_id=args.chain, topology=topology)
        mask = build_hhh_legal_action_mask(roles)
        catalog = AdmissionCatalogReader().load(args.pose_catalog)
        field = FieldCache(paths.cache_root / "interaction_fields").load(args.field_artifact_sha256)
        opportunity = OpportunityArtifactReader().load(args.opportunity_artifact)
        prior = PoseDesignPriorReader().load(args.prior_artifact)
        scaffold_sha = _sha256(scaffold.source_path)
        if scaffold_sha != catalog.scaffold_sha256:
            raise ValueError("real scaffold SHA256 differs from pose catalog")
        if target.receptor.sha256 != field.receptor_sha256:
            raise ValueError("target registry receptor differs from interaction field")
        if field.observed_field_fingerprint != opportunity.observed_field_fingerprint:
            raise ValueError("interaction field/opportunity fingerprint mismatch")
        if roles.role_fingerprint != prior.role_fingerprint or mask.mask_fingerprint != prior.legal_mask_fingerprint:
            raise ValueError("real DSSP roles/legal mask differ from prior artifact")
        ca = _scaffold_ca(scaffold, args.chain)
        if len(ca) != len(roles.sequence):
            raise ValueError("scaffold CA count differs from DSSP sequence length")
        matcher = PoseAnchorMatcher()
        summaries = tuple(matcher.match(entry, ca, field.anchors) for entry in catalog.entries)
        graph = TargetPatchGraph.build(_target_patch_nodes(target))
        collection = ScaffoldPoseContextCollectionBuilder().build(
            target_id=target.target_id,
            receptor_sha256=target.receptor.sha256,
            target_registry_fingerprint=target.registry_fingerprint,
            target_patch_fingerprint=target.patch.patch_fingerprint,
            target_patch_graph=graph,
            scaffold_path=str(scaffold.source_path),
            scaffold_chain_id=args.chain,
            scaffold_sequence=roles.sequence,
            residue_roles=tuple(role.value for role in roles.roles),
            catalog=catalog,
            interaction_field_artifact_sha256=field.artifact_sha256,
            interaction_field_fingerprint=field.observed_field_fingerprint,
            opportunity=opportunity,
            prior=prior,
            match_summaries=summaries,
        )
        stored = ScaffoldPoseContextStore(args.project_root).write(collection) if args.write else None
        active = [item for item in collection.contexts if item.total_prior > 0.0]
        coverage = [item.anchor_coverage_fraction for item in collection.contexts]
        print(json.dumps({
            "status": "PASS",
            "target_id": collection.target_id,
            "context_count": len(collection.contexts),
            "unique_context_id_count": len({item.context_id for item in collection.contexts}),
            "active_context_count": len(active),
            "zero_prior_context_count": len(collection.contexts) - len(active),
            "context_matrix_shape": [len(collection.scaffold_sequence), 20],
            "target_patch_node_count": len(graph.nodes),
            "target_patch_edge_count": len(graph.edges),
            "target_patch_graph_fingerprint": graph.graph_fingerprint,
            "cross_interface_edge_count_total": sum(len(item.matched_anchors) for item in collection.contexts),
            "anchor_coverage_median": statistics.median(coverage),
            "anchor_coverage_maximum": max(coverage),
            "shared_legal_mask_copy_count": 1,
            "static_context_saved_once": True,
            "mcts_state_reference_field": "context_id",
            "substitution_only": True,
            "top_contexts": [{
                "context_id": item.context_id,
                "pose_id": item.pose_id,
                "total_prior": item.total_prior,
                "matched_anchor_count": item.matched_anchor_count,
                "anchor_coverage_fraction": item.anchor_coverage_fraction,
                "shape_compatibility": item.shape_compatibility,
            } for item in sorted(collection.contexts, key=lambda value: (-value.total_prior, value.pose_id))[:12]],
            "collection_fingerprint": collection.collection_fingerprint,
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True))
        return 0
    except (OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/context/test_scaffold_pose_context_artifact.py" <<'PY'
import hashlib
import json

import pytest

from foldbindrl.context.scaffold_pose_context_artifact import (
    ScaffoldPoseContextArtifactError, ScaffoldPoseContextCollectionBuilder,
    TargetPatchGraph, TargetPatchNode,
)
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.interaction_field.opportunity_artifact_reader import (
    LoadedOpportunityArtifact, LoadedOpportunityMap,
)
from foldbindrl.interaction_field.pose_anchor_matcher import PoseAnchorMatchSummary
from foldbindrl.pose.admission_catalog_reader import LoadedAdmissionCatalog, PoseCatalogEntry
from foldbindrl.pose.rigid_transform import RigidTransform
from foldbindrl.prior.pose_design_prior_reader import LoadedPoseDesignPrior, LoadedPoseDesignPriorArtifact


def _objects():
    pose = RigidTransform.identity()
    pose_id = pose.pose_id()
    row = tuple([0.5] + [0.0] * 19)
    values = (row,)
    soft = LoadedOpportunityMap(pose_id, ("1",), "ACDEFGHIKLMNPQRSTVWY", values, 1, 1, 0.5, "a" * 64)
    opportunity = LoadedOpportunityArtifact(
        "b" * 64, "target", "c" * 64, "d" * 64, "e" * 64,
        "f" * 64, "1" * 64, {}, (soft,), "2" * 64,
    )
    masked = LoadedPoseDesignPrior(pose_id, values, "a" * 64, 0, 1, 1, 0.5, "3" * 64)
    prior = LoadedPoseDesignPriorArtifact(
        "4" * 64, "target", "c" * 64, "b" * 64, "2" * 64,
        "5" * 64, "6" * 64, "7" * 64, "ACDEFGHIKLMNPQRSTVWY",
        (tuple([True] + [False] * 19),), (masked,),
    )
    catalog = LoadedAdmissionCatalog(
        "d" * 64, "target", "c" * 64, "8" * 64, "5" * 64,
        (8.0,), 1, 1, 0, "e" * 64,
        (PoseCatalogEntry(pose_id, pose, 1, 3.0, 10),),
    )
    summary = PoseAnchorMatchSummary(pose_id, (), 0, 0, 0.0, 0.0, ())
    return catalog, opportunity, prior, (summary,)


def test_collection_owns_static_context_once_and_context_ids_reference_it() -> None:
    catalog, opportunity, prior, summaries = _objects()
    graph = TargetPatchGraph.build((TargetPatchNode("19", Vector3(0.0, 0.0, 0.0)),))
    result = ScaffoldPoseContextCollectionBuilder().build(
        target_id="target", receptor_sha256="9" * 64,
        target_registry_fingerprint="a" * 64, target_patch_fingerprint="b" * 64,
        target_patch_graph=graph, scaffold_path="scaffold.pdb", scaffold_chain_id="A",
        scaffold_sequence="A", residue_roles=("CORE",), catalog=catalog,
        interaction_field_artifact_sha256="f" * 64,
        interaction_field_fingerprint="1" * 64,
        opportunity=opportunity, prior=prior, match_summaries=summaries,
    )
    document = result.to_document()
    assert document["storage_contract"]["mcts_state_reference_field"] == "context_id"
    assert document["shared_design_space"]["legal_action_mask"] == [[1] + [0] * 19]
    assert len(result.contexts) == 1 and len(result.contexts[0].context_id) == 64
    assert result.contexts[0].interaction_opportunity == result.contexts[0].design_prior


def test_unaligned_sources_are_rejected() -> None:
    catalog, opportunity, prior, summaries = _objects()
    prior = LoadedPoseDesignPriorArtifact(
        prior.artifact_sha256, prior.target_id, prior.scaffold_sha256,
        "0" * 64, prior.opportunity_collection_fingerprint, prior.topology_fingerprint,
        prior.role_fingerprint, prior.legal_mask_fingerprint, prior.amino_acid_order,
        prior.legal_mask_rows, prior.priors,
    )
    graph = TargetPatchGraph.build((TargetPatchNode("19", Vector3(0.0, 0.0, 0.0)),))
    with pytest.raises(ScaffoldPoseContextArtifactError, match="does not bind"):
        ScaffoldPoseContextCollectionBuilder().build(
            target_id="target", receptor_sha256="9" * 64,
            target_registry_fingerprint="a" * 64, target_patch_fingerprint="b" * 64,
            target_patch_graph=graph, scaffold_path="scaffold.pdb", scaffold_chain_id="A",
            scaffold_sequence="A", residue_roles=("CORE",), catalog=catalog,
            interaction_field_artifact_sha256="f" * 64,
            interaction_field_fingerprint="1" * 64,
            opportunity=opportunity, prior=prior, match_summaries=summaries,
        )
PY

    cat >"$payload/tests/unit/context/test_pose_design_prior_reader.py" <<'PY'
import hashlib
import json

import pytest

from foldbindrl.prior.pose_design_prior_reader import PoseDesignPriorReadError, PoseDesignPriorReader


def _write(tmp_path, *, illegal=False):
    aa = "ACDEFGHIKLMNPQRSTVWY"
    mask = [1] + [0] * 19
    values = [0.5 if index == 0 or (illegal and index == 1) else 0.0 for index in range(20)]
    core = {
        "contract": "pose-design-prior-v1", "pose_id": "a" * 64,
        "amino_acid_order": aa, "values": [values],
        "source_map_fingerprint": "b" * 64, "legal_mask_fingerprint": "c" * 64,
    }
    fingerprint = hashlib.sha256(json.dumps(core, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    document = {
        "contract": "pose-design-prior-collection-v1", "target_id": "target",
        "scaffold_sha256": "d" * 64, "opportunity_artifact_sha256": "e" * 64,
        "opportunity_collection_fingerprint": "f" * 64, "topology_fingerprint": "1" * 64,
        "role_fingerprint": "2" * 64, "legal_mask_fingerprint": "c" * 64,
        "amino_acid_order": aa, "legal_mask_rows": [mask], "prior_count": 1,
        "priors": [{"pose_id": "a" * 64, "values": [values],
                    "source_map_fingerprint": "b" * 64,
                    "illegal_nonzero_removed_count": 0,
                    "nonzero_count": sum(value > 0 for value in values),
                    "active_residue_count": 1, "total_prior": round(sum(values), 8),
                    "prior_fingerprint": fingerprint}],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode()
    path = tmp_path / f"{hashlib.sha256(payload).hexdigest()}.json"
    path.write_bytes(payload)
    return path


def test_reader_verifies_content_address_and_matrix_contract(tmp_path) -> None:
    loaded = PoseDesignPriorReader().load(_write(tmp_path))
    assert loaded.priors[0].total_prior == 0.5
    assert loaded.legal_mask_rows[0][0]


def test_reader_rejects_prior_outside_hard_mask(tmp_path) -> None:
    with pytest.raises(PoseDesignPriorReadError, match="violates hard legal mask"):
        PoseDesignPriorReader().load(_write(tmp_path, illegal=True))
PY

    cat >"$payload/docs/architecture/scaffold_pose_context_artifact.md" <<'MD'
# Immutable ScaffoldPoseContext Artifact

Stage 8A packages all pose-specific static design evidence into one content-addressed collection. The collection stores
target/scaffold provenance, the target-patch CA graph, the topology roles and hard legal mask once. Each pose record stores
its rigid transform, admission evidence, a cross-interface anchor graph, the original soft Lx20 opportunity map, and the
hard-mask-intersected Lx20 design prior.

```text
pose catalog + interaction field + opportunity maps + design priors
            + target registry + DSSP roles/legal mask
                              |
                              v
             ScaffoldPoseContextCollection (immutable)
                              |
                    content-addressed JSON
                              |
        MCTSState(context_id, sequence, history, budget)
```

The two Lx20 objects are deliberately separate. `interaction_opportunity` is a soft geometry/chemistry signal and may be
zero. `legal_action_mask` is a hard topology constraint and must retain at least one legal amino acid at every position.
`design_prior` is their intersection and biases search without changing legality.

Every record is admitted, so its hard backbone clash-pair count is exactly zero. `shape_compatibility` is only a monotone
coarse-contact summary (`1-exp(-contact_atoms/10)`); it is not an energy, affinity, rotamer proof, or terminal score.
The cross-interface graph remains a coarse CA reach-envelope graph. Directional chemistry is marked for later rotamer
refinement.

The artifact is static and saved once. MCTS nodes must contain only `context_id`, sequence, mutation history, and remaining
budget; copying transforms, graphs, opportunity matrices, or masks into every node violates the storage contract.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=236\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 236
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=237\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 237
    fi
    chmod 750 "$project/scripts/diagnostics/cache_scaffold_pose_contexts.py" >>"$log_file" 2>&1 || true

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" "$project/tests/unit/context" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_8A_STATUS=FAIL\nRC=238\nTEST_RC=%s\nREASON=SCAFFOLD_POSE_CONTEXT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 238
    fi
    printf 'STAGE_8A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nPRIOR_READER_READY=true\nTARGET_PATCH_GRAPH_READY=true\nSCAFFOLD_POSE_CONTEXT_CACHE_READY=true\nMCTS_CONTEXT_REFERENCE_CONTRACT_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
