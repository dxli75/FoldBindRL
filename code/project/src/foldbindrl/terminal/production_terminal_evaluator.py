"""Frozen interface-first production terminal metric and reward mapping."""

from __future__ import annotations

import hashlib
import math
from collections.abc import Mapping
from dataclasses import asdict, dataclass
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.terminal.structure_reward import StructureRewardConfig


TERMINAL_METRIC_CONTRACT = "production-interface-terminal-metrics-v4-structure-only-no-anchor-objective"
LOCAL_ANCHOR_SHAPING_LAMBDA = 0.02


class ProductionTerminalEvaluationError(ValueError):
    pass


def _unit(value: Any, name: str) -> float:
    number = float(value)
    if not math.isfinite(number) or number < 0.0 or number > 1.0:
        raise ProductionTerminalEvaluationError(f"{name} must be finite in [0, 1]")
    return number


def _geometric(values: Mapping[str, float], weights: Mapping[str, float], epsilon: float) -> float:
    if set(values) != set(weights) or not math.isclose(sum(weights.values()), 1.0, abs_tol=1e-9):
        raise ProductionTerminalEvaluationError("reward components and weights differ")
    return math.exp(sum(
        float(weights[name]) * math.log(max(epsilon, _unit(value, name)))
        for name, value in values.items()
    ))


def _anchor_tier(anchor: Mapping[str, Any], chemistry: Mapping[str, Any]) -> tuple[str, float]:
    if float(anchor.get("weighted_anchor_realization", 0.0)) > 0.0:
        return "EXACT", 1.0
    observed = chemistry.get("interaction_inventory", [])
    observed_positions = {
        str(value.get("binder_residue_label")) for value in observed
        if value.get("binder_residue_label") is not None
    }
    best = 0.0
    for alternative in anchor.get("packing_alternative_realizations", []):
        expected = {
            str(value.get("binder_residue_label"))
            for value in alternative.get("anchor_intents", [])
            if value.get("binder_residue_label") is not None
        }
        if expected:
            best = max(best, len(expected & observed_positions) / len(expected))
    return ("LOCAL_COMPATIBLE", best) if best > 0.0 else ("NOT_REALIZED", 0.0)


@dataclass(frozen=True, slots=True)
class ProductionTerminalMetricConfig:
    target_patch_coverage_weight: float = 1.0 / 3.0
    patch_specificity_weight: float = 4.0 / 15.0
    interface_contact_quality_weight: float = 2.0 / 5.0
    complex_interaction_reward_weight: float = 0.80
    sequence_interface_reward_weight: float = 0.20
    numerical_epsilon: float = 1e-6
    coordinate_source: str = "PREDICTED_COMPLEX_ATOM_COORDINATES_ONLY"
    interface_contact_quality_source: str = "CHEMICALLY_SUPPORTED_CONTACT_PAIR_FRACTION"
    sequence_interface_source: str = "TARGET_PATCH_CHEMICAL_COVERAGE"
    fusion: str = "NON_COMPENSATORY_WEIGHTED_GEOMETRIC_MEAN"

    def validate(self) -> None:
        complex_weights = self.complex_weights
        if not math.isclose(sum(complex_weights.values()), 1.0, abs_tol=1e-9):
            raise ProductionTerminalEvaluationError("complex component weights must sum to one")
        if any(value <= 0.0 or value > 1.0 for value in complex_weights.values()):
            raise ProductionTerminalEvaluationError("complex component weights are invalid")
        if not math.isclose(self.complex_interaction_reward_weight + self.sequence_interface_reward_weight, 1.0, abs_tol=1e-9):
            raise ProductionTerminalEvaluationError("top-level reward weights must sum to one")
        if not 0.0 < self.numerical_epsilon <= 1e-3:
            raise ProductionTerminalEvaluationError("numerical epsilon is invalid")
        if self.coordinate_source != "PREDICTED_COMPLEX_ATOM_COORDINATES_ONLY" \
                or self.interface_contact_quality_source != \
                "CHEMICALLY_SUPPORTED_CONTACT_PAIR_FRACTION" \
                or self.sequence_interface_source != "TARGET_PATCH_CHEMICAL_COVERAGE" \
                or self.fusion != "NON_COMPENSATORY_WEIGHTED_GEOMETRIC_MEAN":
            raise ProductionTerminalEvaluationError("terminal metric semantics differ")

    @property
    def complex_weights(self) -> dict[str, float]:
        return {
            "target_patch_coverage": self.target_patch_coverage_weight,
            "patch_specificity": self.patch_specificity_weight,
            "interface_contact_quality": self.interface_contact_quality_weight,
        }

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "production-terminal-metric-config-v1", **asdict(self),
        })).hexdigest()


def evaluate_passing_complex(
    *,
    runtime_request_key: str,
    validity: Mapping[str, Any],
    interface: Mapping[str, Any],
    chemistry: Mapping[str, Any],
    anchor_realization: Mapping[str, Any],
    config: ProductionTerminalMetricConfig | None = None,
) -> dict[str, Any]:
    cfg = config or ProductionTerminalMetricConfig()
    cfg.validate()
    identities = {
        str(value.get("runtime_request_key"))
        for value in (validity, interface, chemistry, anchor_realization)
    }
    if identities != {str(runtime_request_key)}:
        raise ProductionTerminalEvaluationError("terminal metric request identities differ")
    if validity.get("validity_status") != "PASS":
        raise ProductionTerminalEvaluationError("continuous reward requires a validity-pass complex")
    geometry = interface["geometry"]
    chemistry_metrics = chemistry["chemistry"]
    components = {
        "target_patch_coverage": _unit(
            geometry["target_patch_coverage"], "target_patch_coverage",
        ),
        "patch_specificity": _unit(geometry["patch_specificity"], "patch_specificity"),
        "interface_contact_quality": _unit(
            chemistry_metrics["chemical_support_fraction"], "interface_contact_quality",
        ),
    }
    sequence_interface_reward = _unit(
        chemistry_metrics["target_patch_chemical_coverage"],
        "sequence_interface_compatibility",
    )
    complex_interaction_reward = _geometric(
        components, cfg.complex_weights, cfg.numerical_epsilon,
    )
    strict_terminal_reward = _geometric({
        "complex_interaction_reward": complex_interaction_reward,
        "sequence_interface_reward": sequence_interface_reward,
    }, {
        "complex_interaction_reward": cfg.complex_interaction_reward_weight,
        "sequence_interface_reward": cfg.sequence_interface_reward_weight,
    }, cfg.numerical_epsilon)
    anchor_tier, engagement = _anchor_tier(anchor_realization, chemistry_metrics)
    terminal_reward = strict_terminal_reward
    backup_value = 2.0 * terminal_reward - 1.0
    core = {
        "contract": TERMINAL_METRIC_CONTRACT,
        "runtime_request_key": str(runtime_request_key),
        "metric_config_fingerprint": cfg.fingerprint,
        "components": components,
        "complex_interaction_reward": complex_interaction_reward,
        "sequence_interface_reward": sequence_interface_reward,
        "terminal_reward": terminal_reward,
        "strict_terminal_reward": strict_terminal_reward,
        "anchor_realization_tier": anchor_tier,
        "expected_binder_position_engagement_fraction": engagement,
        "local_anchor_shaping_lambda": 0.0,
        "exact_weighted_anchor_realization_diagnostic": _unit(
            anchor_realization["weighted_anchor_realization"], "anchor_realization",
        ),
        "anchor_contributes_to_reward": False,
        "anchor_is_hard_gate": False,
        "reward_version": "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE",
        "backup_value": backup_value,
        "reward_range": "ZERO_TO_ONE",
        "backup_value_range": "MINUS_ONE_TO_ONE",
        "monomer_contributes_to_reward": False,
        "score_is_affinity": False,
        "boltz_confidence_used": False,
        "boltz_affinity_used": False,
        "coordinate_derived_metrics_only": True,
        "inverse_inter_chain_pae_used": False,
        "fusion": cfg.fusion,
    }
    return {**core, "metric_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
