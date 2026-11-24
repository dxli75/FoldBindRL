"""Non-compensatory monomer/complex gates and interface-first terminal reward semantics."""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass
from enum import Enum
from typing import Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical


class StructureRewardError(ValueError):
    pass


class EvaluationStatus(str, Enum):
    PASS = "PASS"
    FAIL = "FAIL"
    DEFERRED = "DEFERRED"
    NOT_RUN = "NOT_RUN"


class FailureStage(str, Enum):
    LEGALITY = "LEGALITY"
    SEQUENCE = "SEQUENCE"
    MONOMER = "MONOMER"
    COMPLEX_VALIDITY = "COMPLEX_VALIDITY"


def _unit(value: float, name: str) -> float:
    numeric = float(value)
    if not math.isfinite(numeric) or numeric < 0.0 or numeric > 1.0:
        raise StructureRewardError(f"{name} must be finite in [0, 1]")
    return numeric


@dataclass(frozen=True, slots=True)
class MonomerGateMetrics:
    mean_plddt: float
    topology_retention: float
    helix_continuity: float
    core_contact_retention: float
    backbone_similarity: float
    predicted_helix_count: int
    severe_clash_count: int

    def __post_init__(self) -> None:
        for name in (
            "mean_plddt", "topology_retention", "helix_continuity",
            "core_contact_retention", "backbone_similarity",
        ):
            _unit(getattr(self, name), name)
        if self.predicted_helix_count < 0 or self.severe_clash_count < 0:
            raise StructureRewardError("monomer counts must be non-negative")


@dataclass(frozen=True, slots=True)
class ComplexGateMetrics:
    prediction_confidence: float
    interface_confidence: float
    inverse_inter_chain_pae: float
    target_patch_coverage: float
    anchor_realization: float
    patch_specificity: float
    interface_contact_quality: float
    sequence_interface_compatibility: float
    receptor_chain_present: bool
    binder_chain_present: bool
    interface_contact_count: int
    severe_chain_clash_count: int

    def __post_init__(self) -> None:
        for name in (
            "prediction_confidence", "interface_confidence", "inverse_inter_chain_pae",
            "target_patch_coverage", "anchor_realization", "patch_specificity",
            "interface_contact_quality", "sequence_interface_compatibility",
        ):
            _unit(getattr(self, name), name)
        if self.interface_contact_count < 0 or self.severe_chain_clash_count < 0:
            raise StructureRewardError("complex counts must be non-negative")


@dataclass(frozen=True, slots=True)
class StructureRewardConfig:
    monomer_mean_plddt_minimum: float = 0.70
    monomer_topology_retention_minimum: float = 0.75
    monomer_helix_continuity_minimum: float = 0.75
    monomer_core_contact_retention_minimum: float = 0.65
    monomer_backbone_similarity_minimum: float = 0.60
    monomer_required_helix_count: int = 3
    monomer_severe_clash_maximum: int = 0
    complex_prediction_confidence_minimum: float = 0.50
    complex_interface_confidence_minimum: float = 0.45
    complex_interface_contact_minimum: int = 6
    complex_severe_chain_clash_maximum: int = 0
    complex_reward_weight: float = 0.75
    sequence_interface_reward_weight: float = 0.25

    def __post_init__(self) -> None:
        for name in (
            "monomer_mean_plddt_minimum", "monomer_topology_retention_minimum",
            "monomer_helix_continuity_minimum", "monomer_core_contact_retention_minimum",
            "monomer_backbone_similarity_minimum", "complex_prediction_confidence_minimum",
            "complex_interface_confidence_minimum", "complex_reward_weight",
            "sequence_interface_reward_weight",
        ):
            _unit(getattr(self, name), name)
        if self.monomer_required_helix_count < 1 or self.complex_interface_contact_minimum < 1:
            raise StructureRewardError("required helix/contact counts must be positive")
        if self.monomer_severe_clash_maximum < 0 or self.complex_severe_chain_clash_maximum < 0:
            raise StructureRewardError("clash limits must be non-negative")
        if not math.isclose(
            self.complex_reward_weight + self.sequence_interface_reward_weight, 1.0,
            abs_tol=1e-9,
        ):
            raise StructureRewardError("terminal reward weights must sum to one")


@dataclass(frozen=True, slots=True)
class StructureTerminalDecision:
    terminal_key: str
    legality_status: EvaluationStatus
    sequence_status: EvaluationStatus
    monomer_status: EvaluationStatus
    complex_status: EvaluationStatus
    reward_status: EvaluationStatus
    failure_stage: FailureStage | None
    terminal_reward: float | None
    complex_interaction_reward: float | None
    sequence_interface_reward: float | None
    monomer_contributes_to_reward: bool
    reward_semantics: str
    decision_fingerprint: str


def monomer_cache_key(*, sequence: str, provider_id: str, model_version: str, config_fingerprint: str) -> str:
    if not sequence or not provider_id or not model_version or not config_fingerprint:
        raise StructureRewardError("monomer cache identity is incomplete")
    return hashlib.sha256(canonical({
        "contract": "monomer-prediction-cache-key-v1",
        "sequence": sequence, "provider_id": provider_id,
        "model_version": model_version, "config_fingerprint": config_fingerprint,
    })).hexdigest()


def complex_cache_key(
    *, receptor_sha256: str, binder_sequence: str, provider_id: str,
    model_version: str, config_fingerprint: str,
) -> str:
    if len(receptor_sha256) != 64 or not binder_sequence or not provider_id \
            or not model_version or not config_fingerprint:
        raise StructureRewardError("complex cache identity is incomplete")
    return hashlib.sha256(canonical({
        "contract": "complex-prediction-cache-key-v1",
        "receptor_sha256": receptor_sha256, "binder_sequence": binder_sequence,
        "provider_id": provider_id, "model_version": model_version,
        "config_fingerprint": config_fingerprint,
    })).hexdigest()


def complex_evaluation_key(
    *, prediction_cache_key: str, target_patch_fingerprint: str,
    evaluator_version: str, metric_config_fingerprint: str,
) -> str:
    if any(len(value) != 64 for value in (prediction_cache_key, target_patch_fingerprint)) \
            or not evaluator_version or not metric_config_fingerprint:
        raise StructureRewardError("patch-specific complex evaluation identity is incomplete")
    return hashlib.sha256(canonical({
        "contract": "patch-specific-complex-evaluation-key-v1",
        "prediction_cache_key": prediction_cache_key,
        "target_patch_fingerprint": target_patch_fingerprint,
        "evaluator_version": evaluator_version,
        "metric_config_fingerprint": metric_config_fingerprint,
    })).hexdigest()


def _geometric_mean(values: Mapping[str, float], weights: Mapping[str, float]) -> float:
    if set(values) != set(weights) or not math.isclose(sum(weights.values()), 1.0, abs_tol=1e-9):
        raise StructureRewardError("geometric reward components/weights are inconsistent")
    epsilon = 1e-6
    return math.exp(sum(weights[name] * math.log(max(epsilon, _unit(value, name))) for name, value in values.items()))


class InterfaceFirstStructureReward:
    """Monomer/HHH are gates; only passing complex/interface signals form the reward."""

    reward_semantics = "MONOMER_HHH_HARD_GATE_THEN_COMPLEX75_SEQUENCE_INTERFACE25"

    def __init__(self, config: StructureRewardConfig | None = None) -> None:
        self.config = config or StructureRewardConfig()

    def _monomer_passes(self, metrics: MonomerGateMetrics) -> bool:
        cfg = self.config
        return all((
            metrics.mean_plddt >= cfg.monomer_mean_plddt_minimum,
            metrics.topology_retention >= cfg.monomer_topology_retention_minimum,
            metrics.helix_continuity >= cfg.monomer_helix_continuity_minimum,
            metrics.core_contact_retention >= cfg.monomer_core_contact_retention_minimum,
            metrics.backbone_similarity >= cfg.monomer_backbone_similarity_minimum,
            metrics.predicted_helix_count == cfg.monomer_required_helix_count,
            metrics.severe_clash_count <= cfg.monomer_severe_clash_maximum,
        ))

    def _complex_passes(self, metrics: ComplexGateMetrics) -> bool:
        cfg = self.config
        return all((
            metrics.receptor_chain_present, metrics.binder_chain_present,
            metrics.prediction_confidence >= cfg.complex_prediction_confidence_minimum,
            metrics.interface_confidence >= cfg.complex_interface_confidence_minimum,
            metrics.severe_chain_clash_count <= cfg.complex_severe_chain_clash_maximum,
        ))

    def evaluate(
        self, *, terminal_key: str, legality_passed: bool, sequence_passed: bool,
        monomer: MonomerGateMetrics | None, complex_metrics: ComplexGateMetrics | None,
    ) -> StructureTerminalDecision:
        if not terminal_key:
            raise StructureRewardError("terminal key is empty")
        statuses = {
            "legality_status": EvaluationStatus.PASS if legality_passed else EvaluationStatus.FAIL,
            "sequence_status": EvaluationStatus.NOT_RUN,
            "monomer_status": EvaluationStatus.NOT_RUN,
            "complex_status": EvaluationStatus.NOT_RUN,
            "reward_status": EvaluationStatus.NOT_RUN,
        }
        failure = None
        complex_reward = sequence_reward = terminal_reward = None
        if not legality_passed:
            failure = FailureStage.LEGALITY
        else:
            statuses["sequence_status"] = EvaluationStatus.PASS if sequence_passed else EvaluationStatus.FAIL
            if not sequence_passed:
                failure = FailureStage.SEQUENCE
            elif monomer is None:
                statuses["monomer_status"] = EvaluationStatus.DEFERRED
            elif not self._monomer_passes(monomer):
                statuses["monomer_status"] = EvaluationStatus.FAIL
                failure = FailureStage.MONOMER
            else:
                statuses["monomer_status"] = EvaluationStatus.PASS
                if complex_metrics is None:
                    statuses["complex_status"] = EvaluationStatus.DEFERRED
                elif not self._complex_passes(complex_metrics):
                    statuses["complex_status"] = EvaluationStatus.FAIL
                    failure = FailureStage.COMPLEX_VALIDITY
                else:
                    statuses["complex_status"] = EvaluationStatus.PASS
                    complex_reward = _geometric_mean({
                        "interface_confidence": complex_metrics.interface_confidence,
                        "inverse_inter_chain_pae": complex_metrics.inverse_inter_chain_pae,
                        "target_patch_coverage": complex_metrics.target_patch_coverage,
                        "anchor_realization": complex_metrics.anchor_realization,
                        "patch_specificity": complex_metrics.patch_specificity,
                        "interface_contact_quality": complex_metrics.interface_contact_quality,
                    }, {
                        "interface_confidence": 0.20, "inverse_inter_chain_pae": 0.10,
                        "target_patch_coverage": 0.15, "anchor_realization": 0.20,
                        "patch_specificity": 0.15, "interface_contact_quality": 0.20,
                    })
                    sequence_reward = complex_metrics.sequence_interface_compatibility
                    terminal_reward = (
                        self.config.complex_reward_weight * complex_reward
                        + self.config.sequence_interface_reward_weight * sequence_reward
                    )
                    statuses["reward_status"] = EvaluationStatus.PASS
        core = {
            "contract": "interface-first-structure-terminal-decision-v1",
            "terminal_key": terminal_key, **{name: value.value for name, value in statuses.items()},
            "failure_stage": failure.value if failure else None,
            "terminal_reward": terminal_reward,
            "complex_interaction_reward": complex_reward,
            "sequence_interface_reward": sequence_reward,
            "monomer_contributes_to_reward": False,
            "reward_semantics": self.reward_semantics,
        }
        fingerprint = hashlib.sha256(canonical(core)).hexdigest()
        return StructureTerminalDecision(
            terminal_key=terminal_key, **statuses, failure_stage=failure,
            terminal_reward=terminal_reward,
            complex_interaction_reward=complex_reward,
            sequence_interface_reward=sequence_reward,
            monomer_contributes_to_reward=False,
            reward_semantics=self.reward_semantics,
            decision_fingerprint=fingerprint,
        )
