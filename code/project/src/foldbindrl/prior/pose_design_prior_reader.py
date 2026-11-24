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
