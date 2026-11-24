"""Build an immutable L×20 hard legal-action mask from topology residue roles."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass

from .hhh_roles import HHHResidueRole, HHHRoleAssignment


AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"
_AA_SET = frozenset(AMINO_ACID_ORDER)


class LegalMaskError(ValueError):
    """Allowed amino-acid rules or role-aligned mask construction is invalid."""


@dataclass(frozen=True, slots=True)
class HHHLegalMaskConfig:
    """Frozen first-pass topology rules; pose/user constraints will only intersect this mask."""

    core_allowed: frozenset[str] = frozenset("AFILMVWY")
    surface_allowed: frozenset[str] = frozenset("ACDEFGHIKLMNQRSTVWY")
    support_allowed: frozenset[str] = frozenset("ACDEFGHIKLMNQRSTVWY")
    linker_allowed: frozenset[str] = _AA_SET
    terminal_allowed: frozenset[str] = _AA_SET
    preserve_parent_residue: bool = True

    def __post_init__(self) -> None:
        for name in (
            "core_allowed",
            "surface_allowed",
            "support_allowed",
            "linker_allowed",
            "terminal_allowed",
        ):
            values = getattr(self, name)
            if not values or not values.issubset(_AA_SET):
                raise ValueError(f"{name} must be a non-empty subset of {AMINO_ACID_ORDER}")


@dataclass(frozen=True, slots=True)
class LegalActionMask:
    """Boolean L×20 matrix with a globally frozen amino-acid column order."""

    amino_acid_order: str
    rows: tuple[tuple[bool, ...], ...]
    source_role_fingerprint: str
    mask_fingerprint: str

    def __post_init__(self) -> None:
        if self.amino_acid_order != AMINO_ACID_ORDER:
            raise LegalMaskError(f"amino-acid order must be {AMINO_ACID_ORDER}")
        if any(len(row) != len(AMINO_ACID_ORDER) for row in self.rows):
            raise LegalMaskError("every legal mask row must contain exactly 20 columns")
        if any(not any(row) for row in self.rows):
            raise LegalMaskError("every position must retain at least one legal amino acid")

    @property
    def length(self) -> int:
        return len(self.rows)

    @property
    def shape(self) -> tuple[int, int]:
        return (self.length, len(self.amino_acid_order))

    def is_allowed(self, position: int, amino_acid: str) -> bool:
        try:
            column = self.amino_acid_order.index(amino_acid.upper())
        except ValueError as error:
            raise LegalMaskError(f"unknown amino acid: {amino_acid!r}") from error
        return self.rows[position][column]

    def allowed_amino_acids(self, position: int) -> str:
        return "".join(
            amino_acid
            for amino_acid, allowed in zip(self.amino_acid_order, self.rows[position], strict=True)
            if allowed
        )


def _allowed_for_role(role: HHHResidueRole, config: HHHLegalMaskConfig) -> frozenset[str]:
    return {
        HHHResidueRole.CORE: config.core_allowed,
        HHHResidueRole.SURFACE: config.surface_allowed,
        HHHResidueRole.SUPPORT: config.support_allowed,
        HHHResidueRole.LINKER: config.linker_allowed,
        HHHResidueRole.TERMINAL: config.terminal_allowed,
    }[role]


def _mask_hash(
    assignment: HHHRoleAssignment,
    config: HHHLegalMaskConfig,
    rows: tuple[tuple[bool, ...], ...],
) -> str:
    document = {
        "contract": "hhh-legal-action-mask-v1",
        "amino_acid_order": AMINO_ACID_ORDER,
        "source_role_fingerprint": assignment.role_fingerprint,
        "preserve_parent_residue": config.preserve_parent_residue,
        "allowed_sets": {
            "CORE": sorted(config.core_allowed),
            "SURFACE": sorted(config.surface_allowed),
            "SUPPORT": sorted(config.support_allowed),
            "LINKER": sorted(config.linker_allowed),
            "TERMINAL": sorted(config.terminal_allowed),
        },
        "rows": [[int(value) for value in row] for row in rows],
    }
    payload = json.dumps(document, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def build_hhh_legal_action_mask(
    assignment: HHHRoleAssignment,
    config: HHHLegalMaskConfig | None = None,
) -> LegalActionMask:
    """Build topology hard constraints; later layers may intersect but never widen them."""
    settings = config or HHHLegalMaskConfig()
    if len(assignment.sequence) != len(assignment.roles):
        raise LegalMaskError("role assignment length does not match sequence")
    if any(amino_acid not in _AA_SET for amino_acid in assignment.sequence):
        raise LegalMaskError("role assignment contains non-canonical amino acids")
    rows_list: list[tuple[bool, ...]] = []
    for parent, role in zip(assignment.sequence, assignment.roles, strict=True):
        allowed = set(_allowed_for_role(role, settings))
        if settings.preserve_parent_residue:
            allowed.add(parent)
        rows_list.append(tuple(amino_acid in allowed for amino_acid in AMINO_ACID_ORDER))
    rows = tuple(rows_list)
    return LegalActionMask(
        amino_acid_order=AMINO_ACID_ORDER,
        rows=rows,
        source_role_fingerprint=assignment.role_fingerprint,
        mask_fingerprint=_mask_hash(assignment, settings, rows),
    )
