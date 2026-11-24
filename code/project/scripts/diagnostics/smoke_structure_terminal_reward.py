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
