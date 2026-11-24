"""Assign HHH topology residue roles from parsed regions and DSSP accessibility."""

from __future__ import annotations

import hashlib
import json
from collections import Counter
from dataclasses import dataclass
from enum import Enum

from .base import TopologyParseResult
from .dssp import DsspAnnotation


class HHHRoleError(ValueError):
    """HHH parse, DSSP chain, sequence, or accessibility contract is inconsistent."""


class HHHResidueRole(str, Enum):
    """Topology-level roles; INTERFACE is intentionally deferred until pose context exists."""

    CORE = "CORE"
    SURFACE = "SURFACE"
    SUPPORT = "SUPPORT"
    LINKER = "LINKER"
    TERMINAL = "TERMINAL"


@dataclass(frozen=True, slots=True)
class HHHRoleConfig:
    """Frozen relative solvent accessibility thresholds."""

    core_max_relative_accessibility: float = 0.20
    surface_min_relative_accessibility: float = 0.50
    missing_accessibility_role: HHHResidueRole = HHHResidueRole.SUPPORT

    def __post_init__(self) -> None:
        if not 0.0 <= self.core_max_relative_accessibility <= 1.0:
            raise ValueError("core threshold must be in [0, 1]")
        if not 0.0 <= self.surface_min_relative_accessibility <= 1.0:
            raise ValueError("surface threshold must be in [0, 1]")
        if self.core_max_relative_accessibility >= self.surface_min_relative_accessibility:
            raise ValueError("core threshold must be lower than surface threshold")
        if self.missing_accessibility_role not in {
            HHHResidueRole.CORE,
            HHHResidueRole.SURFACE,
            HHHResidueRole.SUPPORT,
        }:
            raise ValueError("missing accessibility role must be a helical role")


@dataclass(frozen=True, slots=True)
class HHHRoleAssignment:
    """Immutable topology roles aligned one-to-one with the scaffold sequence."""

    chain_id: str
    sequence: str
    roles: tuple[HHHResidueRole, ...]
    topology_fingerprint: str
    dssp_annotation_sha256: str
    role_fingerprint: str

    @property
    def length(self) -> int:
        return len(self.sequence)

    @property
    def role_counts(self) -> dict[str, int]:
        return dict(sorted(Counter(role.value for role in self.roles).items()))


def _role_hash(
    chain_id: str,
    sequence: str,
    topology_fingerprint: str,
    annotation_fingerprint: str,
    config: HHHRoleConfig,
    roles: tuple[HHHResidueRole, ...],
) -> str:
    document = {
        "contract": "hhh-residue-roles-v1",
        "chain_id": chain_id,
        "sequence": sequence,
        "topology_fingerprint": topology_fingerprint,
        "dssp_annotation_sha256": annotation_fingerprint,
        "config": {
            "core_max_relative_accessibility": config.core_max_relative_accessibility,
            "surface_min_relative_accessibility": config.surface_min_relative_accessibility,
            "missing_accessibility_role": config.missing_accessibility_role.value,
        },
        "roles": [role.value for role in roles],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def assign_hhh_roles(
    annotation: DsspAnnotation,
    *,
    chain_id: str,
    topology: TopologyParseResult,
    config: HHHRoleConfig | None = None,
) -> HHHRoleAssignment:
    """Assign topology-only roles; target-facing INTERFACE roles are not guessed here."""
    settings = config or HHHRoleConfig()
    if topology.topology_class != "HHH":
        raise HHHRoleError(f"expected HHH topology, received {topology.topology_class!r}")
    residues = annotation.for_chain(chain_id)
    sequence = "".join(residue.amino_acid for residue in residues)
    if len(residues) != topology.sequence_length:
        raise HHHRoleError(
            f"DSSP/topology length mismatch: {len(residues)} != {topology.sequence_length}"
        )
    if len(topology.residue_regions) != topology.sequence_length:
        raise HHHRoleError("topology residue_regions length is inconsistent")

    assigned: list[HHHResidueRole] = []
    for residue, region in zip(residues, topology.residue_regions, strict=True):
        if region.startswith("LINKER_"):
            assigned.append(HHHResidueRole.LINKER)
        elif region in {"N_TERMINAL", "C_TERMINAL"}:
            assigned.append(HHHResidueRole.TERMINAL)
        elif region.startswith("HELIX_"):
            accessibility = residue.relative_accessibility
            if accessibility is None:
                assigned.append(settings.missing_accessibility_role)
            elif accessibility <= settings.core_max_relative_accessibility:
                assigned.append(HHHResidueRole.CORE)
            elif accessibility >= settings.surface_min_relative_accessibility:
                assigned.append(HHHResidueRole.SURFACE)
            else:
                assigned.append(HHHResidueRole.SUPPORT)
        else:
            raise HHHRoleError(f"unsupported HHH residue region: {region!r}")
    roles = tuple(assigned)
    return HHHRoleAssignment(
        chain_id=chain_id,
        sequence=sequence,
        roles=roles,
        topology_fingerprint=topology.fingerprint,
        dssp_annotation_sha256=annotation.annotation_sha256,
        role_fingerprint=_role_hash(
            chain_id,
            sequence,
            topology.fingerprint,
            annotation.annotation_sha256,
            settings,
            roles,
        ),
    )
