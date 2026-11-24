#!/usr/bin/env bash
# FoldBindRL_next Stage 10AF: freeze production terminal metric/reward mapping.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/87_initialize_production_terminal_metric_mapping.log"
    local payload="${log_root}/foldbindrl_stage10af_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AF_STATUS=FAIL\nRC=871\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 871
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AF_STATUS=FAIL\nRC=872\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 872
    fi
    if [ ! -f "$project/src/foldbindrl/evaluators/anchor_realization.py" ] || \
       [ ! -f "$project/src/foldbindrl/terminal/structure_reward.py" ]; then
        printf 'STAGE_10AF_STATUS=FAIL\nRC=873\nREASON=STAGE_10AE_OR_TERMINAL_CONTRACT_MISSING\nLOG=%s\n' "$log_file"; return 873
    fi
    mkdir -p "$project/src/foldbindrl/terminal" "$project/scripts/data" \
        "$project/tests/unit/terminal" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 874
    if [ -e "$payload" ]; then
        printf 'STAGE_10AF_STATUS=FAIL\nRC=874\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"; return 874
    fi
    mkdir -p "$payload/src/foldbindrl/terminal" "$payload/scripts/data" \
        "$payload/tests/unit/terminal" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 874

    cat >"$payload/src/foldbindrl/terminal/production_terminal_evaluator.py" <<'PY'
"""Frozen interface-first production terminal metric and reward mapping."""

from __future__ import annotations

import hashlib
import math
from collections.abc import Mapping
from dataclasses import asdict, dataclass
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.terminal.structure_reward import StructureRewardConfig


TERMINAL_METRIC_CONTRACT = "production-interface-terminal-metrics-v1"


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


@dataclass(frozen=True, slots=True)
class ProductionTerminalMetricConfig:
    interface_confidence_weight: float = 0.20
    interface_local_confidence_weight: float = 0.10
    target_patch_coverage_weight: float = 0.15
    anchor_realization_weight: float = 0.25
    patch_specificity_weight: float = 0.10
    interface_contact_quality_weight: float = 0.20
    complex_interaction_reward_weight: float = 0.75
    sequence_interface_reward_weight: float = 0.25
    numerical_epsilon: float = 1e-6
    interface_local_confidence_source: str = "BOLTZ2_COMPLEX_IPLDDT"
    interface_contact_quality_source: str = "CHEMICALLY_SUPPORTED_CONTACT_PAIR_FRACTION"
    sequence_interface_source: str = "TARGET_PATCH_CHEMICAL_COVERAGE"
    fusion: str = "NON_COMPENSATORY_WEIGHTED_GEOMETRIC_MEAN"

    def validate(self) -> None:
        complex_weights = self.complex_weights
        if not math.isclose(sum(complex_weights.values()), 1.0, abs_tol=1e-9):
            raise ProductionTerminalEvaluationError("complex component weights must sum to one")
        if any(value <= 0.0 or value > 1.0 for value in complex_weights.values()):
            raise ProductionTerminalEvaluationError("complex component weights are invalid")
        installed = StructureRewardConfig()
        if not math.isclose(
            self.complex_interaction_reward_weight, installed.complex_reward_weight, abs_tol=1e-9,
        ) or not math.isclose(
            self.sequence_interface_reward_weight,
            installed.sequence_interface_reward_weight,
            abs_tol=1e-9,
        ):
            raise ProductionTerminalEvaluationError("top-level reward weights drift from contract")
        if not 0.0 < self.numerical_epsilon <= 1e-3:
            raise ProductionTerminalEvaluationError("numerical epsilon is invalid")
        if self.interface_local_confidence_source != "BOLTZ2_COMPLEX_IPLDDT" \
                or self.interface_contact_quality_source != \
                "CHEMICALLY_SUPPORTED_CONTACT_PAIR_FRACTION" \
                or self.sequence_interface_source != "TARGET_PATCH_CHEMICAL_COVERAGE" \
                or self.fusion != "NON_COMPENSATORY_WEIGHTED_GEOMETRIC_MEAN":
            raise ProductionTerminalEvaluationError("terminal metric semantics differ")

    @property
    def complex_weights(self) -> dict[str, float]:
        return {
            "interface_confidence": self.interface_confidence_weight,
            "interface_local_confidence": self.interface_local_confidence_weight,
            "target_patch_coverage": self.target_patch_coverage_weight,
            "anchor_realization": self.anchor_realization_weight,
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
    confidence = interface["confidence_summary"]
    geometry = interface["geometry"]
    chemistry_metrics = chemistry["chemistry"]
    components = {
        "interface_confidence": _unit(validity["interface_confidence"], "interface_confidence"),
        "interface_local_confidence": _unit(
            confidence["complex_iplddt"], "interface_local_confidence",
        ),
        "target_patch_coverage": _unit(
            geometry["target_patch_coverage"], "target_patch_coverage",
        ),
        "anchor_realization": _unit(
            anchor_realization["weighted_anchor_realization"], "anchor_realization",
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
    terminal_reward = _geometric({
        "complex_interaction_reward": complex_interaction_reward,
        "sequence_interface_reward": sequence_interface_reward,
    }, {
        "complex_interaction_reward": cfg.complex_interaction_reward_weight,
        "sequence_interface_reward": cfg.sequence_interface_reward_weight,
    }, cfg.numerical_epsilon)
    backup_value = 2.0 * terminal_reward - 1.0
    core = {
        "contract": TERMINAL_METRIC_CONTRACT,
        "runtime_request_key": str(runtime_request_key),
        "metric_config_fingerprint": cfg.fingerprint,
        "components": components,
        "complex_interaction_reward": complex_interaction_reward,
        "sequence_interface_reward": sequence_interface_reward,
        "terminal_reward": terminal_reward,
        "backup_value": backup_value,
        "reward_range": "ZERO_TO_ONE",
        "backup_value_range": "MINUS_ONE_TO_ONE",
        "monomer_contributes_to_reward": False,
        "score_is_affinity": False,
        "inverse_inter_chain_pae_used": False,
        "fusion": cfg.fusion,
    }
    return {**core, "metric_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
PY

    cat >"$payload/scripts/data/cache_production_terminal_evaluations.py" <<'PY'
#!/usr/bin/env python3
"""Build complete terminal decisions without applying MCTS backup or RL replay."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.terminal.production_terminal_evaluator import (
    ProductionTerminalEvaluationError,
    ProductionTerminalMetricConfig,
    evaluate_passing_complex,
)


CONTRACT = "production-structure-terminal-evaluation-collection-v1"


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "production_terminal_evaluations"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ProductionTerminalEvaluationError("content-addressed terminal-evaluation collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def _unique(values, key, label):
    result = {str(value[key]): value for value in values}
    if len(result) != len(values):
        raise ProductionTerminalEvaluationError(f"duplicate {label} identity")
    return result


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-workplan", required=True, type=Path)
    parser.add_argument("--monomer-gate-artifact", required=True, type=Path)
    parser.add_argument("--interface-evidence-artifact", required=True, type=Path)
    parser.add_argument("--validity-gate-artifact", required=True, type=Path)
    parser.add_argument("--chemistry-artifact", required=True, type=Path)
    parser.add_argument("--anchor-realization-artifact", required=True, type=Path)
    parser.add_argument("--expected-candidate-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        workplan_path, workplan = load_content_addressed(
            args.terminal_workplan, "packing-bound-structure-terminal-workplan-v1",
        )
        monomer_path, monomer = load_content_addressed(
            args.monomer_gate_artifact, "production-scaffold-conditioned-monomer-gate-v1",
        )
        interface_path, interface = load_content_addressed(
            args.interface_evidence_artifact, "boltz2-complex-interface-evidence-collection-v1",
        )
        gate_path, gate = load_content_addressed(
            args.validity_gate_artifact, "boltz2-complex-validity-gate-collection-v1",
        )
        chemistry_path, chemistry = load_content_addressed(
            args.chemistry_artifact, "boltz2-validity-passing-interface-chemistry-collection-v1",
        )
        anchor_path, anchor = load_content_addressed(
            args.anchor_realization_artifact,
            "predicted-complex-anchor-realization-collection-v1",
        )
        if monomer.get("terminal_workplan_sha256") != workplan_path.stem \
                or gate.get("source_interface_evidence_sha256") != interface_path.stem \
                or chemistry.get("source_validity_gate_sha256") != gate_path.stem \
                or chemistry.get("source_interface_evidence_sha256") != interface_path.stem \
                or anchor.get("source_chemistry_artifact_sha256") != chemistry_path.stem \
                or anchor.get("source_validity_gate_sha256") != gate_path.stem:
            raise ProductionTerminalEvaluationError("terminal evidence provenance differs")
        target_ids = {
            value.get("target_id") for value in
            (workplan, monomer, interface, gate, chemistry, anchor)
        }
        if len(target_ids) != 1:
            raise ProductionTerminalEvaluationError("terminal evidence targets differ")
        for source in (workplan, monomer, interface, gate, chemistry, anchor):
            if int(source.get("mcts_backup_count", -1)) != 0 \
                    or int(source.get("rl_replay_record_count", -1)) != 0:
                raise ProductionTerminalEvaluationError("upstream evidence contains learning state")
        candidates = workplan.get("candidates")
        if not isinstance(candidates, list) or len(candidates) != int(workplan.get("candidate_count", -1)):
            raise ProductionTerminalEvaluationError("terminal candidate inventory differs")
        if args.expected_candidate_count > 0 and len(candidates) != args.expected_candidate_count:
            raise ProductionTerminalEvaluationError("terminal candidate count differs from expectation")
        candidate_by_root = _unique(candidates, "root_id", "terminal candidate")
        monomer_by_root = _unique(monomer["results"], "root_id", "monomer decision")
        if set(candidate_by_root) != set(monomer_by_root):
            raise ProductionTerminalEvaluationError("workplan and monomer root inventories differ")
        interface_by_key = _unique(interface["results"], "runtime_request_key", "interface")
        runtime_by_root = {}
        for runtime_key, row in interface_by_key.items():
            for root_id in row.get("root_ids", []):
                root_id = str(root_id)
                if root_id in runtime_by_root:
                    raise ProductionTerminalEvaluationError("one root maps to multiple Boltz requests")
                runtime_by_root[root_id] = runtime_key
        monomer_passing_roots = {
            root_id for root_id, row in monomer_by_root.items() if row["gate_status"] == "PASS"
        }
        if set(runtime_by_root) != monomer_passing_roots:
            raise ProductionTerminalEvaluationError("Boltz roots differ from monomer-pass roots")
        validity_by_key = _unique(gate["decisions"], "runtime_request_key", "validity")
        if set(validity_by_key) != set(interface_by_key):
            raise ProductionTerminalEvaluationError("validity and interface request inventories differ")
        chemistry_by_key = _unique(chemistry["results"], "runtime_request_key", "chemistry")
        anchor_by_key = _unique(anchor["results"], "runtime_request_key", "anchor realization")
        eligible_keys = set(str(value) for value in gate["eligible_runtime_request_keys"])
        if set(chemistry_by_key) != eligible_keys or set(anchor_by_key) != eligible_keys:
            raise ProductionTerminalEvaluationError("passing chemistry/anchor inventories differ")
        config = ProductionTerminalMetricConfig()
        decisions = []
        for root_id in sorted(candidate_by_root):
            candidate, monomer_row = candidate_by_root[root_id], monomer_by_root[root_id]
            if candidate["terminal_key"] != monomer_row["terminal_key"]:
                raise ProductionTerminalEvaluationError("candidate terminal key differs")
            failure_stage = None
            failure_reasons = []
            runtime_key = None
            metrics = None
            if monomer_row["gate_status"] != "PASS":
                failure_stage = "MONOMER"
                failure_reasons = list(monomer_row["failure_reasons"])
                terminal_reward, backup_value = 0.0, -1.0
                terminal_status = "FAIL_MONOMER_GATE"
            else:
                runtime_key = runtime_by_root[root_id]
                validity = validity_by_key[runtime_key]
                if validity["validity_status"] != "PASS":
                    failure_stage = "COMPLEX_VALIDITY"
                    failure_reasons = list(validity["failure_reasons"])
                    terminal_reward, backup_value = 0.0, -1.0
                    terminal_status = "FAIL_COMPLEX_VALIDITY_GATE"
                else:
                    anchor_candidate = anchor_by_key[runtime_key]
                    root_realization = next((
                        value for value in anchor_candidate["root_realizations"]
                        if str(value["root_id"]) == root_id
                    ), None)
                    if root_realization is None:
                        raise ProductionTerminalEvaluationError("root anchor realization is missing")
                    metrics = evaluate_passing_complex(
                        runtime_request_key=runtime_key,
                        validity=validity,
                        interface=interface_by_key[runtime_key],
                        chemistry=chemistry_by_key[runtime_key],
                        anchor_realization={
                            **root_realization, "runtime_request_key": runtime_key,
                        },
                        config=config,
                    )
                    terminal_reward = float(metrics["terminal_reward"])
                    backup_value = float(metrics["backup_value"])
                    terminal_status = "PASS_REWARD_READY"
            decision_core = {
                "contract": "production-structure-terminal-decision-v1",
                "root_id": root_id,
                "terminal_key": candidate["terminal_key"],
                "runtime_request_key": runtime_key,
                "sequence": candidate["sequence"],
                "context_id": candidate["context_id"],
                "scaffold_id": candidate["scaffold_id"],
                "pose_id": candidate["pose_id"],
                "terminal_status": terminal_status,
                "failure_stage": failure_stage,
                "failure_reasons": failure_reasons,
                "terminal_metrics": metrics,
                "terminal_reward": terminal_reward,
                "backup_value": backup_value,
                "backup_ready": True,
                "backup_applied": False,
                "mcts_backup_count": 0,
                "rl_replay_record_count": 0,
            }
            decision_fingerprint = hashlib.sha256(canonical(decision_core)).hexdigest()
            decisions.append({
                **decision_core,
                "decision_fingerprint": decision_fingerprint,
                "pending_backup_payload": {
                    "root_id": root_id,
                    "terminal_key": candidate["terminal_key"],
                    "target_value": backup_value,
                    "source_terminal_decision_fingerprint": decision_fingerprint,
                },
            })
        status_counts = Counter(value["terminal_status"] for value in decisions)
        rewarded = [value for value in decisions if value["terminal_status"] == "PASS_REWARD_READY"]
        rewards = [float(value["terminal_reward"]) for value in rewarded]
        if len(decisions) != len(candidates) or not rewarded:
            raise ProductionTerminalEvaluationError("terminal evaluation inventory is incomplete")
        document = {
            "contract": CONTRACT,
            "target_id": workplan["target_id"],
            "source_terminal_workplan_sha256": workplan_path.stem,
            "source_monomer_gate_sha256": monomer_path.stem,
            "source_interface_evidence_sha256": interface_path.stem,
            "source_validity_gate_sha256": gate_path.stem,
            "source_chemistry_artifact_sha256": chemistry_path.stem,
            "source_anchor_realization_sha256": anchor_path.stem,
            "metric_config": config.__dict__ if hasattr(config, "__dict__") else {
                name: getattr(config, name) for name in config.__dataclass_fields__
            },
            "metric_config_fingerprint": config.fingerprint,
            "candidate_count": len(decisions),
            "terminal_status_counts": dict(sorted(status_counts.items())),
            "rewarded_candidate_count": len(rewarded),
            "backup_ready_count": sum(bool(value["backup_ready"]) for value in decisions),
            "terminal_reward_minimum": min(rewards),
            "terminal_reward_median": statistics.median(rewards),
            "terminal_reward_maximum": max(rewards),
            "decisions": decisions,
            "terminal_metric_mapping_status": "FROZEN",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "reward_semantics": "MONOMER_AND_COMPLEX_VALIDITY_HARD_GATES_THEN_NON_COMPENSATORY_INTERFACE_REWARD",
            "score_is_affinity": False,
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None; roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "candidate_count": document["candidate_count"],
            "terminal_status_counts": document["terminal_status_counts"],
            "rewarded_candidate_count": document["rewarded_candidate_count"],
            "backup_ready_count": document["backup_ready_count"],
            "terminal_reward_minimum": document["terminal_reward_minimum"],
            "terminal_reward_median": document["terminal_reward_median"],
            "terminal_reward_maximum": document["terminal_reward_maximum"],
            "terminal_metric_mapping_status": "FROZEN",
            "production_terminal_evaluator_status": "COMPLETE",
            "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
            "mcts_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ProductionTerminalEvaluationError, KeyError, OSError, StopIteration, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/terminal/test_production_terminal_evaluator.py" <<'PY'
from foldbindrl.terminal.production_terminal_evaluator import evaluate_passing_complex


def _sources(anchor):
    key = "a" * 64
    validity = {"runtime_request_key": key, "validity_status": "PASS", "interface_confidence": 0.8}
    interface = {
        "runtime_request_key": key,
        "confidence_summary": {"complex_iplddt": 0.9},
        "geometry": {"target_patch_coverage": 0.7, "patch_specificity": 0.8},
    }
    chemistry = {
        "runtime_request_key": key,
        "chemistry": {"chemical_support_fraction": 0.6, "target_patch_chemical_coverage": 0.5},
    }
    realization = {"runtime_request_key": key, "weighted_anchor_realization": anchor}
    return key, validity, interface, chemistry, realization


def test_zero_anchor_cannot_be_compensated_by_other_high_metrics():
    key, validity, interface, chemistry, realization = _sources(0.0)
    low = evaluate_passing_complex(
        runtime_request_key=key, validity=validity, interface=interface,
        chemistry=chemistry, anchor_realization=realization,
    )
    realization["weighted_anchor_realization"] = 1.0
    high = evaluate_passing_complex(
        runtime_request_key=key, validity=validity, interface=interface,
        chemistry=chemistry, anchor_realization=realization,
    )
    assert 0.0 < low["terminal_reward"] < high["terminal_reward"]
    assert low["terminal_reward"] < 0.1
    assert -1.0 <= low["backup_value"] <= 1.0
    assert high["inverse_inter_chain_pae_used"] is False
PY

    cat >"$payload/docs/architecture/production_terminal_metric_mapping.md" <<'MD'
# Production terminal metric mapping

Stage 10AF resolves all 41 terminal-workplan candidates. Monomer and complex
validity remain non-compensatory hard gates. Only the validity-passing complexes
receive a continuous interface-first reward. The reward uses Boltz2 interface
confidence and complex-ipLDDT, target-patch coverage/specificity, observed
chemical-contact quality, rotamer-anchor realization and target-patch chemical
coverage. Missing inter-chain PAE is not fabricated.

Both component fusion and final complex/sequence fusion use weighted geometric
means with a small numerical floor. Therefore zero anchor realization receives a
strong penalty and cannot be repaired by high confidence alone. Every decision
contains a pending backup payload, but this stage performs no MCTS backup and
writes no RL replay record. Exactly-once ledger commit is the following stage.
MD

    install -m 0644 "$payload/src/foldbindrl/terminal/production_terminal_evaluator.py" \
        "$project/src/foldbindrl/terminal/production_terminal_evaluator.py" >>"$log_file" 2>&1 || return 875
    install -m 0750 "$payload/scripts/data/cache_production_terminal_evaluations.py" \
        "$project/scripts/data/cache_production_terminal_evaluations.py" >>"$log_file" 2>&1 || return 875
    install -m 0644 "$payload/tests/unit/terminal/test_production_terminal_evaluator.py" \
        "$project/tests/unit/terminal/test_production_terminal_evaluator.py" >>"$log_file" 2>&1 || return 875
    install -m 0644 "$payload/docs/architecture/production_terminal_metric_mapping.md" \
        "$project/docs/architecture/production_terminal_metric_mapping.md" >>"$log_file" 2>&1 || return 875
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?; rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AF_STATUS=FAIL\nRC=876\nTEST_RC=%s\nREASON=TERMINAL_METRIC_MAPPING_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 876
    fi
    printf '%s\n' \
        'STAGE_10AF_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'COMPLETE_TERMINAL_CANDIDATE_MAPPING_READY=true' \
        'MONOMER_AND_COMPLEX_VALIDITY_HARD_GATES_READY=true' \
        'NON_COMPENSATORY_INTERFACE_REWARD_READY=true' \
        'COMPLEX_IPLDDT_MAPPING_READY=true' 'INTER_CHAIN_PAE_FABRICATION_PREVENTED=true' \
        'TERMINAL_BACKUP_PAYLOAD_READY=true' 'EXACTLY_ONCE_BACKUP_LEDGER_PENDING=true' \
        'MCTS_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
exit $?
