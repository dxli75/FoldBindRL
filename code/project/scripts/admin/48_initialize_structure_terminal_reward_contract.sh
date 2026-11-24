#!/usr/bin/env bash
# FoldBindRL_next Stage 10A: non-compensatory structure gates and interface-first terminal reward contract.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/48_initialize_structure_terminal_reward_contract.log"
    local payload="${log_root}/payload.48.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -d "$project/src/foldbindrl/terminal" ] || \
       [ ! -f "$project/src/foldbindrl/model/policy_value_inference.py" ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=381\nREASON=TERMINAL_SCHEMA_OR_STAGE_9P_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 381
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; import foldbindrl.terminal; from foldbindrl.model.policy_value_inference import UntrainedShadowPolicyValueProvider' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=382\nREASON=PROJECT_DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 382
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 383

    cat >"$payload/src/foldbindrl/terminal/structure_reward.py" <<'PY'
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
            metrics.interface_contact_count >= cfg.complex_interface_contact_minimum,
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
PY

    cat >"$payload/scripts/diagnostics/audit_structure_worker_environments.py" <<'PY'
#!/usr/bin/env python3
"""Read-only audit of isolated ESMFold/Boltz environments and legacy worker entry points."""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path


PROBE = r'''
import importlib.metadata, importlib.util, json, platform
modules = {name: importlib.util.find_spec(name) is not None for name in MODULE_NAMES}
result = {"python": platform.python_version(), "modules": modules}
try:
    import torch
    result.update({"torch_version": torch.__version__, "cuda_available": torch.cuda.is_available(),
                   "cuda_device_count": torch.cuda.device_count(),
                   "cuda_device_name": torch.cuda.get_device_name(0) if torch.cuda.is_available() else None})
except Exception as error:
    result["torch_error"] = f"{type(error).__name__}: {error}"
print(json.dumps(result, sort_keys=True))
'''


def _probe(executable: Path, module_names: tuple[str, ...], timeout: int) -> dict:
    if not executable.is_file() or not os.access(executable, os.X_OK):
        return {"executable": str(executable), "status": "MISSING"}
    code = "MODULE_NAMES=" + repr(module_names) + "\n" + PROBE
    environment = os.environ.copy()
    environment.pop("PYTHONPATH", None)
    completed = subprocess.run(
        [str(executable), "-c", code], capture_output=True, text=True,
        timeout=timeout, env=environment, check=False,
    )
    parsed = None
    if completed.returncode == 0:
        try:
            parsed = json.loads(completed.stdout.strip())
        except json.JSONDecodeError:
            pass
    bin_root = executable.parent
    entry_points = sorted(
        item.name for item in bin_root.iterdir()
        if item.is_file() and re.search(r"esm|fold|boltz", item.name, re.IGNORECASE)
    )[:100]
    return {
        "executable": str(executable), "status": "PASS" if parsed is not None else "FAIL",
        "return_code": completed.returncode, "probe": parsed,
        "stderr_tail": completed.stderr.strip()[-2000:], "candidate_entry_points": entry_points,
    }


def _legacy_matches(root: Path) -> list[dict]:
    if not root.is_dir():
        return []
    allowed = {".py", ".sh", ".yaml", ".yml", ".toml", ".md"}
    excluded = {"cache", "runs", ".git", "data", "resources", "__pycache__"}
    matches = []
    root_files = [path for path in root.iterdir() if path.is_file()]
    recursive_files = []
    for directory in (root / "scripts", root / "src", root / "workers", root / "configs"):
        if directory.is_dir():
            recursive_files.extend(directory.rglob("*"))
    for path in [*root_files, *recursive_files]:
        if len(matches) >= 200:
            break
        if not path.is_file() or path.suffix.lower() not in allowed \
                or any(part in excluded for part in path.relative_to(root).parts):
            continue
        try:
            if path.stat().st_size > 2_000_000:
                continue
            for number, line in enumerate(path.read_text("utf-8", errors="ignore").splitlines(), 1):
                if re.search(r"esmfold|boltz", line, re.IGNORECASE):
                    matches.append({"path": str(path), "line": number})
                    break
        except OSError:
            continue
    unique = {(item["path"], item["line"]): item for item in matches}
    return [unique[key] for key in sorted(unique)]


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--esmfold-python", required=True, type=Path)
    parser.add_argument("--boltz-python", required=True, type=Path)
    parser.add_argument("--legacy-project", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--timeout", type=int, default=60)
    args = parser.parse_args(argv)
    visible = os.environ.get("CUDA_VISIBLE_DEVICES", "")
    if [value.strip() for value in visible.split(",") if value.strip()] != [str(args.physical_gpu_id)]:
        print(json.dumps({
            "status": "FAIL", "reason": "CUDA_VISIBLE_DEVICES must expose exactly physical GPU id",
        }, sort_keys=True)); return 1
    try:
        esmfold = _probe(args.esmfold_python, ("torch", "esm"), args.timeout)
        boltz = _probe(args.boltz_python, ("torch", "boltz"), args.timeout)
        legacy = _legacy_matches(args.legacy_project.resolve())
        print(json.dumps({
            "status": "PASS", "physical_gpu_id": args.physical_gpu_id,
            "cuda_visible_devices": visible, "esmfold_environment": esmfold,
            "boltz_environment": boltz, "legacy_worker_reference_count": len(legacy),
            "legacy_worker_references": legacy,
            "real_model_inference_called": False, "environment_mutated": False,
        }, sort_keys=True)); return 0
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/scripts/diagnostics/smoke_structure_terminal_reward.py" <<'PY'
#!/usr/bin/env python3
"""Verify gate/reward semantics without fabricating ESMFold or Boltz evidence."""

import hashlib
import json
import sys

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.terminal.structure_reward import (
    ComplexGateMetrics, EvaluationStatus, InterfaceFirstStructureReward,
    MonomerGateMetrics, complex_cache_key, complex_evaluation_key, monomer_cache_key,
)


def main() -> int:
    try:
        evaluator = InterfaceFirstStructureReward()
        passing_monomer = MonomerGateMetrics(0.82, 0.88, 0.86, 0.78, 0.76, 3, 0)
        failing_monomer = MonomerGateMetrics(0.45, 0.30, 0.25, 0.20, 0.30, 1, 4)
        strong_complex = ComplexGateMetrics(
            0.84, 0.81, 0.76, 0.74, 0.72, 0.80, 0.77, 0.73,
            True, True, 22, 0,
        )
        blocked = evaluator.evaluate(
            terminal_key="blocked", legality_passed=True, sequence_passed=True,
            monomer=failing_monomer, complex_metrics=strong_complex,
        )
        passed = evaluator.evaluate(
            terminal_key="passed", legality_passed=True, sequence_passed=True,
            monomer=passing_monomer, complex_metrics=strong_complex,
        )
        deferred = evaluator.evaluate(
            terminal_key="deferred", legality_passed=True, sequence_passed=True,
            monomer=None, complex_metrics=None,
        )
        if blocked.failure_stage.value != "MONOMER" or blocked.terminal_reward is not None \
                or blocked.complex_status is not EvaluationStatus.NOT_RUN:
            raise ValueError("high complex quality compensated a failed monomer gate")
        if passed.reward_status is not EvaluationStatus.PASS or passed.terminal_reward is None:
            raise ValueError("passing gate chain did not produce terminal reward")
        if deferred.monomer_status is not EvaluationStatus.DEFERRED or deferred.terminal_reward is not None:
            raise ValueError("missing monomer evidence was not preserved as deferred")
        monomer_key = monomer_cache_key(
            sequence="ACDE", provider_id="esmfold-provider", model_version="audit",
            config_fingerprint="config-v1",
        )
        complex_key = complex_cache_key(
            receptor_sha256="a" * 64, binder_sequence="ACDE", provider_id="boltz-provider",
            model_version="audit", config_fingerprint="config-v1",
        )
        evaluation_key = complex_evaluation_key(
            prediction_cache_key=complex_key, target_patch_fingerprint="b" * 64,
            evaluator_version="audit", metric_config_fingerprint="metric-v1",
        )
        document = {
            "contract": "structure-terminal-reward-smoke-v1",
            "monomer_failure_non_compensatory": True,
            "monomer_contributes_to_reward": False,
            "passing_terminal_reward": passed.terminal_reward,
            "complex_interaction_reward": passed.complex_interaction_reward,
            "sequence_interface_reward": passed.sequence_interface_reward,
            "deferred_without_fake_evidence": True,
            "monomer_cache_key": monomer_key, "complex_cache_key": complex_key,
            "patch_specific_complex_evaluation_key": evaluation_key,
            "esmfold_called": False, "boltz_called": False,
            "reward_semantics": passed.reward_semantics,
            "production_mcts_eligible": False, "rl_experience_eligible": False,
        }
        document["smoke_fingerprint"] = hashlib.sha256(canonical(document)).hexdigest()
        print(json.dumps({"status": "PASS", **document}, sort_keys=True)); return 0
    except (TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_structure_reward.py" <<'PY'
from foldbindrl.terminal.structure_reward import (
    ComplexGateMetrics, EvaluationStatus, FailureStage, InterfaceFirstStructureReward,
    MonomerGateMetrics, complex_cache_key, complex_evaluation_key, monomer_cache_key,
)


def _monomer(passing=True):
    return MonomerGateMetrics(0.85, 0.90, 0.88, 0.80, 0.78, 3, 0) if passing \
        else MonomerGateMetrics(0.40, 0.30, 0.20, 0.20, 0.30, 1, 3)


def _complex():
    return ComplexGateMetrics(0.85, 0.82, 0.75, 0.78, 0.74, 0.80, 0.79, 0.76, True, True, 20, 0)


def test_monomer_failure_cannot_be_compensated_by_strong_complex():
    result = InterfaceFirstStructureReward().evaluate(
        terminal_key="x", legality_passed=True, sequence_passed=True,
        monomer=_monomer(False), complex_metrics=_complex(),
    )
    assert result.failure_stage is FailureStage.MONOMER
    assert result.complex_status is EvaluationStatus.NOT_RUN
    assert result.reward_status is EvaluationStatus.NOT_RUN
    assert result.terminal_reward is None
    assert result.monomer_contributes_to_reward is False


def test_passing_gates_create_interface_first_reward():
    result = InterfaceFirstStructureReward().evaluate(
        terminal_key="x", legality_passed=True, sequence_passed=True,
        monomer=_monomer(), complex_metrics=_complex(),
    )
    assert result.monomer_status is EvaluationStatus.PASS
    assert result.complex_status is EvaluationStatus.PASS
    assert result.reward_status is EvaluationStatus.PASS
    assert 0.0 < result.terminal_reward <= 1.0
    expected = 0.75 * result.complex_interaction_reward + 0.25 * result.sequence_interface_reward
    assert abs(result.terminal_reward - expected) < 1e-12


def test_prediction_cache_keys_have_correct_deduplication_scope():
    monomer = monomer_cache_key(
        sequence="ACDE", provider_id="esmfold", model_version="v1", config_fingerprint="c1",
    )
    assert monomer == monomer_cache_key(
        sequence="ACDE", provider_id="esmfold", model_version="v1", config_fingerprint="c1",
    )
    complex_a = complex_cache_key(
        receptor_sha256="a" * 64, binder_sequence="ACDE", provider_id="boltz",
        model_version="v1", config_fingerprint="c1",
    )
    complex_b = complex_cache_key(
        receptor_sha256="b" * 64, binder_sequence="ACDE", provider_id="boltz",
        model_version="v1", config_fingerprint="c1",
    )
    assert len(monomer) == len(complex_a) == 64 and complex_a != complex_b
    evaluation_a = complex_evaluation_key(
        prediction_cache_key=complex_a, target_patch_fingerprint="c" * 64,
        evaluator_version="v1", metric_config_fingerprint="m1",
    )
    evaluation_b = complex_evaluation_key(
        prediction_cache_key=complex_a, target_patch_fingerprint="d" * 64,
        evaluator_version="v1", metric_config_fingerprint="m1",
    )
    assert len(evaluation_a) == 64 and evaluation_a != evaluation_b
PY

    cat >"$payload/docs/architecture/structure_terminal_reward.md" <<'MD'
# Structure Terminal Reward

Stage 10A freezes a non-compensatory terminal objective:

```text
legality -> sequence -> ESMFold monomer/HHH gate -> Boltz complex-validity gate
                                                       |
                                                       v
                    0.75 complex-interface reward + 0.25 sequence-interface reward
```

Monomer stability and three-helix retention never add reward. They are hard gates: a failed fold cannot be rescued by a
high predicted interface score. Boltz confidence is also not affinity; a minimal complex-validity gate precedes a reward
formed from interface confidence, inverse inter-chain PAE, target-patch coverage, anchor realization, patch specificity,
contact quality, and interface sequence compatibility. Threshold defaults are contract placeholders that must be frozen
or calibrated before production and may not be tuned against AF3 external-validation results.

ESMFold is cached by binder sequence/model/config, so it is shared across target poses. Boltz is cached by receptor
content, binder sequence, model, and config. Structure models belong to isolated run-scoped resident workers; terminal
deduplication must occur before scheduling them. Stage 10A does not call either model and does not create terminal truth,
MCTS backup, or replay.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=384\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 384
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=385\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 385
    fi
    chmod 750 "$project/scripts/diagnostics/audit_structure_worker_environments.py" \
        "$project/scripts/diagnostics/smoke_structure_terminal_reward.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" "$project/tests/unit/terminal" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10A_STATUS=FAIL\nRC=386\nTEST_RC=%s\nREASON=STRUCTURE_REWARD_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 386
    fi
    printf 'STAGE_10A_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nNON_COMPENSATORY_STRUCTURE_GATE_READY=true\nESMFOLD_MONOMER_HHH_GATE_CONTRACT_READY=true\nBOLTZ_COMPLEX_VALIDITY_GATE_CONTRACT_READY=true\nCOMPLEX_INTERFACE_PRIMARY_REWARD_READY=true\nSEQUENCE_INTERFACE_SECONDARY_REWARD_READY=true\nMONOMER_REWARD_CONTRIBUTION=false\nCONTENT_ADDRESSED_STRUCTURE_CACHE_KEYS_READY=true\nPATCH_SPECIFIC_COMPLEX_EVALUATION_KEY_READY=true\nSTRUCTURE_WORKER_ENVIRONMENT_AUDIT_READY=true\nREAL_ESMFOLD_CALLED=false\nREAL_BOLTZ_CALLED=false\nPRODUCTION_THRESHOLDS_FROZEN=false\nTERMINAL_TRUTH_READY=false\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
