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
