"""Strict reader for Stage 8A content-addressed ScaffoldPoseContext collections."""

from __future__ import annotations

import hashlib
import json
import math
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping


_SHA256 = re.compile(r"^[0-9a-f]{64}$")


class ScaffoldPoseContextReadError(ValueError):
    """Context bytes, identities, matrices, or static/dynamic boundaries are invalid."""


def _canonical(document: Mapping[str, Any]) -> bytes:
    return json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode("utf-8")


@dataclass(frozen=True, slots=True)
class LoadedSeedContext:
    context_id: str
    pose_id: str
    interaction_opportunity: tuple[tuple[float, ...], ...]
    opportunity_map_fingerprint: str
    design_prior: tuple[tuple[float, ...], ...]
    design_prior_fingerprint: str
    total_prior: float
    anchor_coverage_fraction: float
    matched_anchor_count: int


@dataclass(frozen=True, slots=True)
class LoadedScaffoldPoseContextArtifact:
    artifact_sha256: str
    collection_fingerprint: str
    target_id: str
    receptor_sha256: str
    target_registry_fingerprint: str
    target_patch_fingerprint: str
    target_patch_graph_fingerprint: str
    scaffold_path: str
    scaffold_sha256: str
    scaffold_chain_id: str
    scaffold_sequence: str
    target_frame_fingerprint: str
    topology_fingerprint: str
    residue_roles: tuple[str, ...]
    role_fingerprint: str
    amino_acid_order: str
    legal_action_mask: tuple[tuple[bool, ...], ...]
    legal_mask_fingerprint: str
    pose_catalog_sha256: str
    interaction_field_sha256: str
    interaction_field_fingerprint: str
    opportunity_artifact_sha256: str
    prior_artifact_sha256: str
    contexts: tuple[LoadedSeedContext, ...]


class ScaffoldPoseContextReader:
    def load(self, source: str | Path) -> LoadedScaffoldPoseContextArtifact:
        path = Path(source).expanduser().resolve(strict=False)
        if not path.is_file() or not _SHA256.fullmatch(path.stem):
            raise ScaffoldPoseContextReadError("context artifact must be an existing SHA256-named JSON file")
        payload = path.read_bytes()
        artifact_sha = hashlib.sha256(payload).hexdigest()
        if artifact_sha != path.stem:
            raise ScaffoldPoseContextReadError("context artifact filename/content SHA256 mismatch")
        try:
            document = json.loads(payload)
            if document["contract"] != "scaffold-pose-context-collection-v1":
                raise ScaffoldPoseContextReadError("unsupported ScaffoldPoseContext contract")
            target = document["target"]
            scaffold = document["scaffold"]
            shared = document["shared_design_space"]
            sources = document["source_artifacts"]
            storage = document["storage_contract"]
            sequence = str(scaffold["sequence"])
            amino_acid_order = str(shared["amino_acid_order"])
            roles = tuple(str(value) for value in shared["residue_roles"])
            legal_mask = tuple(
                tuple(bool(int(value)) for value in row) for row in shared["legal_action_mask"]
            )
            contexts = tuple(LoadedSeedContext(
                context_id=str(item["context_id"]),
                pose_id=str(item["pose_id"]),
                interaction_opportunity=tuple(
                    tuple(float(value) for value in row) for row in item["interaction_opportunity"]
                ),
                opportunity_map_fingerprint=str(item["opportunity_map_fingerprint"]),
                design_prior=tuple(tuple(float(value) for value in row) for row in item["design_prior"]),
                design_prior_fingerprint=str(item["design_prior_fingerprint"]),
                total_prior=float(item["total_prior"]),
                anchor_coverage_fraction=float(item["cross_interface_graph"]["anchor_coverage_fraction"]),
                matched_anchor_count=int(item["cross_interface_graph"]["matched_anchor_count"]),
            ) for item in document["contexts"])
        except (KeyError, TypeError, ValueError, json.JSONDecodeError) as error:
            if isinstance(error, ScaffoldPoseContextReadError):
                raise
            raise ScaffoldPoseContextReadError(f"invalid ScaffoldPoseContext document: {error}") from error

        if amino_acid_order != "ACDEFGHIKLMNPQRSTVWY":
            raise ScaffoldPoseContextReadError("unexpected global amino-acid order")
        if not sequence or any(value not in amino_acid_order for value in sequence):
            raise ScaffoldPoseContextReadError("scaffold sequence is empty or non-canonical")
        if len(roles) != len(sequence) or len(legal_mask) != len(sequence):
            raise ScaffoldPoseContextReadError("sequence, roles, and legal-mask lengths differ")
        if any(len(row) != 20 or not any(row) for row in legal_mask):
            raise ScaffoldPoseContextReadError("legal action mask must be Lx20 and non-empty per position")
        for index, parent in enumerate(sequence):
            if not legal_mask[index][amino_acid_order.index(parent)]:
                raise ScaffoldPoseContextReadError("parent scaffold sequence violates legal action mask")
        required_storage = {
            "static_context_saved_once": True,
            "mcts_state_reference_field": "context_id",
            "mcts_state_must_not_embed_static_context": True,
            "fixed_backbone": True,
            "fixed_length": True,
            "fixed_topology": True,
            "fixed_initial_pose": True,
            "substitution_only": True,
        }
        if any(storage.get(key) != value for key, value in required_storage.items()):
            raise ScaffoldPoseContextReadError("static/dynamic MCTS storage contract is not frozen")
        if len(contexts) != int(document["context_count"]):
            raise ScaffoldPoseContextReadError("context count mismatch")
        pose_ids = tuple(item.pose_id for item in contexts)
        context_ids = tuple(item.context_id for item in contexts)
        if pose_ids != tuple(sorted(set(pose_ids))) or len(set(context_ids)) != len(context_ids):
            raise ScaffoldPoseContextReadError("context pose IDs are unsorted/duplicate or context IDs collide")

        target_id = str(target["target_id"])
        receptor_sha = str(target["receptor_sha256"])
        patch_fingerprint = str(target["patch_fingerprint"])
        graph_fingerprint = str(target["patch_graph"]["graph_fingerprint"])
        scaffold_sha = str(scaffold["sha256"])
        target_frame_fingerprint = str(scaffold["target_frame_fingerprint"])
        topology_fingerprint = str(scaffold["topology_fingerprint"])
        role_fingerprint = str(shared["role_fingerprint"])
        legal_mask_fingerprint = str(shared["legal_mask_fingerprint"])
        field_fingerprint = str(sources["interaction_field_fingerprint"])
        for item in contexts:
            if len(item.interaction_opportunity) != len(sequence) or len(item.design_prior) != len(sequence):
                raise ScaffoldPoseContextReadError(f"context matrix length mismatch: {item.pose_id}")
            if any(len(row) != 20 for row in item.interaction_opportunity + item.design_prior):
                raise ScaffoldPoseContextReadError(f"context matrix width mismatch: {item.pose_id}")
            soft = tuple(value for row in item.interaction_opportunity for value in row)
            masked = tuple(value for row in item.design_prior for value in row)
            if any(not math.isfinite(value) or not 0.0 <= value <= 1.0 for value in soft):
                raise ScaffoldPoseContextReadError(f"invalid opportunity values: {item.pose_id}")
            if any(not math.isfinite(value) or value < 0.0 for value in masked):
                raise ScaffoldPoseContextReadError(f"invalid design-prior values: {item.pose_id}")
            expected = tuple(
                opportunity if legal else 0.0
                for opportunity_row, legal_row in zip(item.interaction_opportunity, legal_mask, strict=True)
                for opportunity, legal in zip(opportunity_row, legal_row, strict=True)
            )
            if masked != expected or round(sum(masked), 8) != item.total_prior:
                raise ScaffoldPoseContextReadError(f"soft-prior/hard-mask intersection mismatch: {item.pose_id}")
            prior_core = {
                "contract": "pose-design-prior-v1", "pose_id": item.pose_id,
                "amino_acid_order": amino_acid_order, "values": item.design_prior,
                "source_map_fingerprint": item.opportunity_map_fingerprint,
                "legal_mask_fingerprint": legal_mask_fingerprint,
            }
            if hashlib.sha256(_canonical(prior_core)).hexdigest() != item.design_prior_fingerprint:
                raise ScaffoldPoseContextReadError(f"design-prior fingerprint mismatch: {item.pose_id}")
            identity = {
                "contract": "scaffold-pose-context-v1", "target_id": target_id,
                "receptor_sha256": receptor_sha, "target_patch_fingerprint": patch_fingerprint,
                "target_patch_graph_fingerprint": graph_fingerprint,
                "scaffold_sha256": scaffold_sha, "pose_id": item.pose_id,
                "target_frame_fingerprint": target_frame_fingerprint,
                "topology_fingerprint": topology_fingerprint,
                "interaction_field_fingerprint": field_fingerprint,
                "opportunity_map_fingerprint": item.opportunity_map_fingerprint,
                "design_prior_fingerprint": item.design_prior_fingerprint,
                "role_fingerprint": role_fingerprint,
                "legal_mask_fingerprint": legal_mask_fingerprint,
                "admission_status": "ADMITTED",
            }
            if hashlib.sha256(_canonical(identity)).hexdigest() != item.context_id:
                raise ScaffoldPoseContextReadError(f"context_id mismatch: {item.pose_id}")

        collection_core = {
            "contract": "scaffold-pose-context-collection-v1", "target_id": target_id,
            "receptor_sha256": receptor_sha,
            "target_registry_fingerprint": target["registry_fingerprint"],
            "target_patch_fingerprint": patch_fingerprint,
            "target_patch_graph_fingerprint": graph_fingerprint,
            "scaffold_sha256": scaffold_sha, "scaffold_chain_id": scaffold["chain_id"],
            "scaffold_sequence": sequence,
            "target_frame_fingerprint": target_frame_fingerprint,
            "topology_fingerprint": topology_fingerprint,
            "role_fingerprint": role_fingerprint,
            "legal_mask_fingerprint": legal_mask_fingerprint,
            "source_artifacts": [sources["pose_catalog_sha256"], sources["interaction_field_sha256"],
                                 sources["opportunity_artifact_sha256"], sources["prior_artifact_sha256"]],
            "context_ids": list(context_ids),
        }
        collection_fingerprint = hashlib.sha256(_canonical(collection_core)).hexdigest()
        if collection_fingerprint != document["collection_fingerprint"]:
            raise ScaffoldPoseContextReadError("context collection fingerprint mismatch")
        return LoadedScaffoldPoseContextArtifact(
            artifact_sha256=artifact_sha, collection_fingerprint=collection_fingerprint,
            target_id=target_id, receptor_sha256=receptor_sha,
            target_registry_fingerprint=str(target["registry_fingerprint"]),
            target_patch_fingerprint=patch_fingerprint,
            target_patch_graph_fingerprint=graph_fingerprint,
            scaffold_path=str(scaffold["path"]), scaffold_sha256=scaffold_sha,
            scaffold_chain_id=str(scaffold["chain_id"]), scaffold_sequence=sequence,
            target_frame_fingerprint=target_frame_fingerprint,
            topology_fingerprint=topology_fingerprint, residue_roles=roles,
            role_fingerprint=role_fingerprint, amino_acid_order=amino_acid_order,
            legal_action_mask=legal_mask, legal_mask_fingerprint=legal_mask_fingerprint,
            pose_catalog_sha256=str(sources["pose_catalog_sha256"]),
            interaction_field_sha256=str(sources["interaction_field_sha256"]),
            interaction_field_fingerprint=field_fingerprint,
            opportunity_artifact_sha256=str(sources["opportunity_artifact_sha256"]),
            prior_artifact_sha256=str(sources["prior_artifact_sha256"]), contexts=contexts,
        )
