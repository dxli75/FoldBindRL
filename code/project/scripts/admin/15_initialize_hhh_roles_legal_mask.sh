#!/usr/bin/env bash
# FoldBindRL_next Stage 4C：HHH Residue Roles + L×20 Legal Action Mask
#
# 输入 Stage 4A/4B 的 HHH parse + DSSP annotation，输出：
#   - CORE / SURFACE / SUPPORT / LINKER / TERMINAL residue roles；
#   - 冻结氨基酸列顺序 ACDEFGHIKLMNPQRSTVWY 的 L×20 hard mask；
#   - role 与 mask fingerprint，供 manifest/cache 审计。
#
# 本阶段只建立 topology-level hard constraints；不使用 target、pose 或 interaction opportunity。
# Soft prior 永远不能绕过 hard mask。

stage_4c_main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_4c}"
    local log_file="${log_root}/15_initialize_hhh_roles_legal_mask.log"
    local payload="${log_root}/payload"
    local dependency_rc=0
    local conflict_count=0
    local install_rc=0
    local test_rc=0
    local rc=0

    mkdir -p "$log_root" 2>/dev/null || {
        printf 'STAGE_4C_STATUS=FAIL\nRC=80\nREASON=LOG_DIRECTORY_UNAVAILABLE\n'
        return 80
    }
    : >"$log_file"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=81\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 81
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=82\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 82
    fi
    if [ ! -f "$project/src/foldbindrl/topology/hhh.py" ] || \
       [ ! -f "$project/src/foldbindrl/topology/dssp.py" ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=83\nREASON=STAGE_4A_OR_4B_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 83
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.topology import HHHAdapter; from foldbindrl.topology.dssp import DsspAnnotation' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=84\nREASON=DEPENDENCY_OR_PREREQUISITE_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' \
            "$dependency_rc" "$log_file"
        return 84
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p \
        "$payload/src/foldbindrl/topology" \
        "$payload/scripts/diagnostics" \
        "$payload/tests/unit/topology" \
        "$payload/docs/architecture" >>"$log_file" 2>&1 || rc=85
    if [ "$rc" -ne 0 ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=%s\nREASON=PAYLOAD_PREPARATION_FAILED\nLOG=%s\n' "$rc" "$log_file"
        return "$rc"
    fi

    cat >"$payload/src/foldbindrl/topology/hhh_roles.py" <<'PY'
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
PY

    cat >"$payload/src/foldbindrl/topology/legal_mask.py" <<'PY'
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
PY

    cat >"$payload/scripts/diagnostics/smoke_hhh_roles_mask.py" <<'PY'
#!/usr/bin/env python3
"""Run one scaffold through DSSP, HHH parsing, residue roles, and the L×20 hard mask."""

from __future__ import annotations

import argparse
import json
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig, TopologyParseError
from foldbindrl.topology.dssp import DsspAnnotationError, DsspRunner
from foldbindrl.topology.hhh_roles import HHHRoleError, assign_hhh_roles
from foldbindrl.topology.legal_mask import LegalMaskError, build_hhh_legal_action_mask


def _parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--structure", required=True, type=Path)
    parser.add_argument("--chain", required=True)
    parser.add_argument("--mkdssp", required=True, type=Path)
    parser.add_argument("--min-helix-length", type=int, default=5)
    return parser


def main(argv: list[str] | None = None) -> int:
    args = _parser().parse_args(argv)
    try:
        annotation = DsspRunner(args.mkdssp).annotate(args.structure)
        sequence = annotation.sequence_for_chain(args.chain)
        secondary = annotation.secondary_structure_for_chain(args.chain)
        topology = HHHAdapter(
            HHHAdapterConfig(min_helix_length=args.min_helix_length)
        ).parse(sequence, secondary)
        roles = assign_hhh_roles(annotation, chain_id=args.chain, topology=topology)
        mask = build_hhh_legal_action_mask(roles)
        legal_counts = [sum(row) for row in mask.rows]
        print(
            json.dumps(
                {
                    "status": "PASS",
                    "structure": str(annotation.structure_path),
                    "chain": args.chain,
                    "sequence_length": len(sequence),
                    "role_counts": roles.role_counts,
                    "mask_shape": list(mask.shape),
                    "legal_actions_min": min(legal_counts),
                    "legal_actions_max": max(legal_counts),
                    "amino_acid_order": mask.amino_acid_order,
                    "topology_fingerprint": topology.fingerprint,
                    "role_fingerprint": roles.role_fingerprint,
                    "mask_fingerprint": mask.mask_fingerprint,
                },
                sort_keys=True,
            )
        )
        return 0
    except (DsspAnnotationError, TopologyParseError, HHHRoleError, LegalMaskError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/topology/test_hhh_roles_legal_mask.py" <<'PY'
from pathlib import Path

from foldbindrl.topology import HHHAdapter, HHHAdapterConfig
from foldbindrl.topology.dssp import DsspAnnotation, DsspResidue
from foldbindrl.topology.hhh_roles import HHHResidueRole, HHHRoleConfig, assign_hhh_roles
from foldbindrl.topology.legal_mask import AMINO_ACID_ORDER, build_hhh_legal_action_mask


def _annotation(sequence: str, dssp: str, accessibility: list[float | None]) -> DsspAnnotation:
    residues = tuple(
        DsspResidue(
            dssp_index=index,
            chain_id="A",
            sequence_number=index + 1,
            insertion_code="",
            amino_acid=amino_acid,
            secondary_structure=secondary,
            relative_accessibility=rsa,
            phi=-60.0,
            psi=-40.0,
        )
        for index, (amino_acid, secondary, rsa) in enumerate(
            zip(sequence, dssp, accessibility, strict=True)
        )
    )
    return DsspAnnotation(
        structure_path=Path("/fixture/scaffold.pdb"),
        structure_sha256="a" * 64,
        model_index=0,
        executable_path=Path("/fixture/mkdssp"),
        executable_version="fixture",
        residues=residues,
        annotation_sha256="b" * 64,
    )


def test_roles_follow_hhh_regions_and_accessibility() -> None:
    dssp = "--HHHH--HHHH---HHHH--"
    sequence = "A" * len(dssp)
    rsa = [0.80] * len(dssp)
    rsa[2], rsa[3], rsa[4] = 0.10, 0.35, 0.80
    annotation = _annotation(sequence, dssp, rsa)
    topology = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(sequence, dssp)
    assignment = assign_hhh_roles(annotation, chain_id="A", topology=topology)
    assert assignment.roles[0] is HHHResidueRole.TERMINAL
    assert assignment.roles[2] is HHHResidueRole.CORE
    assert assignment.roles[3] is HHHResidueRole.SUPPORT
    assert assignment.roles[4] is HHHResidueRole.SURFACE
    assert assignment.roles[6] is HHHResidueRole.LINKER
    assert len(assignment.role_fingerprint) == 64


def test_missing_accessibility_is_conservatively_support() -> None:
    dssp = "HHHH--HHHH--HHHH"
    sequence = "A" * len(dssp)
    rsa: list[float | None] = [0.60] * len(dssp)
    rsa[1] = None
    annotation = _annotation(sequence, dssp, rsa)
    topology = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(sequence, dssp)
    assignment = assign_hhh_roles(annotation, chain_id="A", topology=topology)
    assert assignment.roles[1] is HHHResidueRole.SUPPORT


def test_legal_mask_has_frozen_shape_and_role_rules() -> None:
    dssp = "--HHHH--HHHH---HHHH--"
    sequence = "A" * len(dssp)
    rsa = [0.80] * len(dssp)
    rsa[2] = 0.10
    annotation = _annotation(sequence, dssp, rsa)
    topology = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(sequence, dssp)
    assignment = assign_hhh_roles(annotation, chain_id="A", topology=topology)
    mask = build_hhh_legal_action_mask(assignment)
    assert mask.shape == (len(sequence), 20)
    assert mask.amino_acid_order == AMINO_ACID_ORDER
    assert not mask.is_allowed(2, "D")
    assert mask.is_allowed(2, "L")
    assert mask.is_allowed(6, "P")
    assert not mask.is_allowed(4, "P")
    assert len(mask.mask_fingerprint) == 64


def test_parent_residue_remains_legal_even_if_role_rule_discourages_it() -> None:
    dssp = "HHHH--HHHH--HHHH"
    sequence = "D" + "A" * (len(dssp) - 1)
    rsa = [0.10] * len(dssp)
    annotation = _annotation(sequence, dssp, rsa)
    topology = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(sequence, dssp)
    assignment = assign_hhh_roles(annotation, chain_id="A", topology=topology)
    mask = build_hhh_legal_action_mask(assignment)
    assert assignment.roles[0] is HHHResidueRole.CORE
    assert mask.is_allowed(0, "D")


def test_threshold_change_changes_role_fingerprint() -> None:
    dssp = "HHHH--HHHH--HHHH"
    sequence = "A" * len(dssp)
    annotation = _annotation(sequence, dssp, [0.30] * len(dssp))
    topology = HHHAdapter(HHHAdapterConfig(min_helix_length=4)).parse(sequence, dssp)
    first = assign_hhh_roles(annotation, chain_id="A", topology=topology)
    second = assign_hhh_roles(
        annotation,
        chain_id="A",
        topology=topology,
        config=HHHRoleConfig(core_max_relative_accessibility=0.35),
    )
    assert first.role_fingerprint != second.role_fingerprint
PY

    cat >"$payload/docs/architecture/hhh_roles_and_legal_mask.md" <<'MD'
# HHH Residue Roles and Legal Action Mask

Stage 4C converts normalized topology/solvent exposure into topology-level hard constraints.

```text
DSSP annotation + HHH parse
             │
             ▼
       HHH role assignment
   CORE / SURFACE / SUPPORT
      LINKER / TERMINAL
             │
             ▼
     L×20 legal action mask
      ACDEFGHIKLMNPQRSTVWY
```

## Frozen role semantics

- Helical residue RSA <= 0.20: `CORE`.
- Helical residue RSA >= 0.50: `SURFACE`.
- Intermediate or missing RSA: `SUPPORT`.
- HHH internal loops: `LINKER`.
- N/C flanks: `TERMINAL`.

The thresholds are config, must be frozen in run/resource manifests, and participate in the role fingerprint. `INTERFACE`
is not assigned here because it only exists after target-relative rigid-body pose placement.

## Hard-mask semantics

- Columns are globally frozen as `ACDEFGHIKLMNPQRSTVWY`.
- Core mutations are initially limited to `AFILMVWY`.
- Proline is forbidden as a new mutation in helical SURFACE/SUPPORT positions.
- Linker and terminal positions keep all 20 amino acids at this topology-only stage.
- The parent residue remains legal so a pre-existing scaffold is not made internally unreachable.

Later fixed-position, user, topology, and chemistry hard constraints may intersect this mask. Interaction opportunity is a
soft prior and cannot widen any row. Pose-aware interface roles and more conservative chemistry rules are separate stages.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=86\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' \
            "$conflict_count" "$log_file"
        return 86
    fi

    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        if [ ! -f "$project/$relative" ]; then
            cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=87\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 87
    fi

    chmod 750 "$project/scripts/diagnostics/smoke_hhh_roles_mask.py" >>"$log_file" 2>&1 || true
    (
        cd "$project" || return 1
        PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
            "$python_bin" -m pytest -q \
                tests/unit/topology \
                tests/unit/scaffold_library \
                tests/unit/input \
                tests/unit/runtime \
                tests/unit/schema
    ) >>"$log_file" 2>&1
    test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_4C_STATUS=FAIL\nRC=88\nTEST_RC=%s\nREASON=HHH_ROLES_MASK_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 88
    fi

    printf 'STAGE_4C_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nHHH_ROLES_READY=true\nLEGAL_MASK_L20_READY=true\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
    return 0
}

stage_4c_main "$@"
STAGE_4C_RC=$?
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    exit "$STAGE_4C_RC"
fi
return "$STAGE_4C_RC"
