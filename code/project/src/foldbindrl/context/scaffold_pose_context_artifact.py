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
