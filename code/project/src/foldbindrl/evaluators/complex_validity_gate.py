"""Non-compensatory validity gate over observed Boltz complex evidence."""

from __future__ import annotations

import hashlib
from collections.abc import Mapping
from dataclasses import asdict, dataclass
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.terminal.structure_reward import StructureRewardConfig


COMPLEX_VALIDITY_DECISION_CONTRACT = "boltz2-complex-validity-decision-v1"


class ComplexValidityError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class ComplexValidityGateConfig:
    severe_inter_chain_clash_maximum: int = 0
    contacted_target_patch_residue_minimum: int = 1
    gate_semantics: str = "COORDINATE_GEOMETRY_ONLY"

    def validate(self) -> None:
        if self.severe_inter_chain_clash_maximum < 0 \
                or self.contacted_target_patch_residue_minimum < 1:
            raise ComplexValidityError("complex validity count thresholds are invalid")
        if self.gate_semantics != "COORDINATE_GEOMETRY_ONLY":
            raise ComplexValidityError("unsupported validity semantics")
        inherited = StructureRewardConfig()
        if self.severe_inter_chain_clash_maximum != inherited.complex_severe_chain_clash_maximum:
            raise ComplexValidityError("validity thresholds drift from the installed terminal contract")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "complex-validity-gate-config-v1", **asdict(self),
        })).hexdigest()


def evaluate_complex_validity(
    evidence: Mapping[str, Any],
    *,
    config: ComplexValidityGateConfig | None = None,
) -> dict[str, Any]:
    cfg = config or ComplexValidityGateConfig()
    cfg.validate()
    try:
        confidence = evidence["confidence_summary"]
        geometry = evidence["geometry"]
        prediction_confidence = float(confidence["confidence_score"])
        iptm = float(confidence["iptm"])
        protein_iptm = float(confidence["protein_iptm"])
        interface_confidence = min(iptm, protein_iptm)
        contact_count = int(geometry["contact_residue_pair_count"])
        clash_count = int(geometry["severe_inter_chain_clash_atom_pair_count"])
        patch_contact_count = int(geometry["contacted_target_patch_residue_count"])
        patch_coverage = float(geometry["target_patch_coverage"])
    except (KeyError, TypeError, ValueError) as error:
        raise ComplexValidityError(f"complex evidence metric is missing or invalid: {error}") from error
    values = (prediction_confidence, iptm, protein_iptm, interface_confidence, patch_coverage)
    if any(not 0.0 <= value <= 1.0 for value in values) \
            or min(contact_count, clash_count, patch_contact_count) < 0:
        raise ComplexValidityError("complex evidence metric is outside its valid domain")
    reasons = []
    if clash_count > cfg.severe_inter_chain_clash_maximum:
        reasons.append("SEVERE_INTER_CHAIN_CLASH")
    if patch_contact_count < cfg.contacted_target_patch_residue_minimum:
        reasons.append("NO_TARGET_PATCH_CONTACT")
    core = {
        "contract": COMPLEX_VALIDITY_DECISION_CONTRACT,
        "runtime_request_key": str(evidence["runtime_request_key"]),
        "config_fingerprint": cfg.fingerprint,
        "prediction_confidence": prediction_confidence,
        "iptm": iptm,
        "protein_iptm": protein_iptm,
        "interface_confidence": interface_confidence,
        "interface_contact_count": contact_count,
        "severe_inter_chain_clash_count": clash_count,
        "contacted_target_patch_residue_count": patch_contact_count,
        "target_patch_coverage": patch_coverage,
        "validity_status": "PASS" if not reasons else "FAIL",
        "failure_reasons": reasons,
        "non_compensatory": True,
        "score_is_affinity": False,
        "boltz_confidence_used_for_gate": False,
        "coordinate_geometry_only": True,
        "interface_contact_count_is_hard_gate": False,
    }
    return {**core, "decision_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
