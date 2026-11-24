"""Pose-aware soft design priors constrained by an immutable hard legal-action mask."""

from __future__ import annotations

import hashlib
import json
import os
from dataclasses import dataclass
from pathlib import Path

from foldbindrl.interaction_field.opportunity_artifact_reader import LoadedOpportunityMap
from foldbindrl.topology.legal_mask import LegalActionMask


class PoseDesignPriorError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class PoseDesignPrior:
    pose_id: str
    amino_acid_order: str
    values: tuple[tuple[float, ...], ...]
    source_map_fingerprint: str
    legal_mask_fingerprint: str
    illegal_nonzero_removed_count: int
    nonzero_count: int
    active_residue_count: int
    total_prior: float
    prior_fingerprint: str


class PoseDesignPriorBuilder:
    def build(self, opportunity: LoadedOpportunityMap, mask: LegalActionMask) -> PoseDesignPrior:
        if opportunity.amino_acid_order != mask.amino_acid_order:
            raise PoseDesignPriorError("opportunity/legal-mask amino-acid orders differ")
        if len(opportunity.values) != mask.length:
            raise PoseDesignPriorError("opportunity/legal-mask lengths differ")
        removed = 0
        rows = []
        for values, allowed in zip(opportunity.values, mask.rows, strict=True):
            removed += sum(value > 0.0 and not legal for value, legal in zip(values, allowed, strict=True))
            rows.append(tuple(value if legal else 0.0 for value, legal in zip(values, allowed, strict=True)))
        matrix = tuple(rows)
        if any(value > 0.0 and not legal for row, legal_row in zip(matrix, mask.rows, strict=True)
               for value, legal in zip(row, legal_row, strict=True)):
            raise PoseDesignPriorError("hard legal mask was widened")
        nonzero = sum(value > 0.0 for row in matrix for value in row)
        active = sum(any(value > 0.0 for value in row) for row in matrix)
        total = round(sum(value for row in matrix for value in row), 8)
        document = {
            "contract": "pose-design-prior-v1", "pose_id": opportunity.pose_id,
            "amino_acid_order": opportunity.amino_acid_order, "values": matrix,
            "source_map_fingerprint": opportunity.map_fingerprint,
            "legal_mask_fingerprint": mask.mask_fingerprint,
        }
        fingerprint = hashlib.sha256(json.dumps(
            document, sort_keys=True, separators=(",", ":")
        ).encode("utf-8")).hexdigest()
        return PoseDesignPrior(opportunity.pose_id, opportunity.amino_acid_order, matrix,
                               opportunity.map_fingerprint, mask.mask_fingerprint, removed,
                               nonzero, active, total, fingerprint)


@dataclass(frozen=True, slots=True)
class StoredPriorArtifact:
    artifact_sha256: str
    cache_path: Path
    roundtrip_verified: bool


class PoseDesignPriorStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "pose_design_priors"

    def write(self, *, target_id: str, scaffold_sha256: str,
              opportunity_artifact_sha256: str, collection_fingerprint: str,
              topology_fingerprint: str, role_fingerprint: str,
              mask: LegalActionMask, priors: tuple[PoseDesignPrior, ...]) -> StoredPriorArtifact:
        document = {
            "contract": "pose-design-prior-collection-v1", "target_id": target_id,
            "scaffold_sha256": scaffold_sha256,
            "opportunity_artifact_sha256": opportunity_artifact_sha256,
            "opportunity_collection_fingerprint": collection_fingerprint,
            "topology_fingerprint": topology_fingerprint,
            "role_fingerprint": role_fingerprint,
            "legal_mask_fingerprint": mask.mask_fingerprint,
            "amino_acid_order": mask.amino_acid_order,
            "legal_mask_rows": [[int(value) for value in row] for row in mask.rows],
            "prior_count": len(priors),
            "priors": [{
                "pose_id": item.pose_id, "values": [list(row) for row in item.values],
                "source_map_fingerprint": item.source_map_fingerprint,
                "illegal_nonzero_removed_count": item.illegal_nonzero_removed_count,
                "nonzero_count": item.nonzero_count,
                "active_residue_count": item.active_residue_count,
                "total_prior": item.total_prior, "prior_fingerprint": item.prior_fingerprint,
            } for item in priors],
        }
        payload = json.dumps(document, sort_keys=True, separators=(",", ":"), allow_nan=False).encode()
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"; temporary = self.root / f".{digest}.{os.getpid()}.tmp"
        try:
            temporary.write_bytes(payload)
            try: os.link(temporary, output)
            except FileExistsError: pass
        finally: temporary.unlink(missing_ok=True)
        observed = output.read_bytes(); verified = observed == payload and hashlib.sha256(observed).hexdigest() == digest
        if not verified: raise PoseDesignPriorError("pose-design-prior artifact roundtrip failed")
        return StoredPriorArtifact(digest, output, True)
