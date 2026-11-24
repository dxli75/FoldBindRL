"""Build a sequence-deduplicated Boltz2 workplan from passed MCTS monomer gates."""

from __future__ import annotations

import hashlib
from collections import defaultdict
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.portfolio_monomer_gate import MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT
from foldbindrl.workers.boltz2_complex import BOLTZ2_COMPLEX_WORKPLAN_CONTRACT
from foldbindrl.terminal.structure_reward import complex_cache_key


MCTS_PORTFOLIO_BOLTZ2_WORKPLAN_BRIDGE_CONTRACT = "mcts-portfolio-boltz2-workplan-bridge-v1"


class MCTSPortfolioBoltz2WorkplanError(ValueError):
    pass


def _boltz_config_fingerprint(config: Mapping[str, Any]) -> str:
    return hashlib.sha256(canonical({
        "contract": "boltz2-complex-cli-config-v1",
        "model_version": config["boltz_model_version"],
        "recycling_steps": int(config["boltz_recycling_steps"]),
        "sampling_steps": int(config["boltz_sampling_steps"]),
        "diffusion_samples": int(config["boltz_diffusion_samples"]),
        "msa_policy": "LOCAL_OR_PRECOMPUTED_ONLY_NO_REMOTE_SERVER",
    })).hexdigest()


def build_mcts_portfolio_boltz2_workplan(
    *, gate: Mapping[str, Any], gate_sha256: str,
    metric_source: Mapping[str, Any], metric_source_sha256: str,
    receptor_path: str | Path, receptor_sha256: str,
    receptor_chain_id: str, receptor_sequence: str,
) -> dict[str, Any]:
    if gate.get("contract") != MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT \
            or gate.get("production_monomer_gate_status") != "COMPLETE" \
            or gate.get("real_boltz_execution_status") != "READY_AFTER_MONOMER_GATE":
        raise MCTSPortfolioBoltz2WorkplanError("MCTS portfolio monomer gate is not Boltz-ready")
    if int(gate.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(gate.get("rl_replay_record_count", -1)) != 0:
        raise MCTSPortfolioBoltz2WorkplanError("monomer gate already contains downstream learning state")
    eligible = gate.get("boltz_eligible_candidates")
    if not isinstance(eligible, Sequence) or isinstance(eligible, (str, bytes)) \
            or len(eligible) != int(gate.get("boltz_prediction_candidate_count", -1)):
        raise MCTSPortfolioBoltz2WorkplanError("Boltz-eligible candidate inventory differs")
    if metric_source.get("contract") != "packing-bound-structure-terminal-workplan-v1" \
            or metric_source.get("target_id") != gate.get("target_id"):
        raise MCTSPortfolioBoltz2WorkplanError("frozen terminal metric source differs")
    config = metric_source.get("config")
    if not isinstance(config, Mapping):
        raise MCTSPortfolioBoltz2WorkplanError("frozen Boltz configuration is absent")
    provider_id = str(config.get("boltz_provider_id", ""))
    model_version = str(config.get("boltz_model_version", ""))
    config_fingerprint = str(metric_source.get("boltz_config_fingerprint", ""))
    if provider_id != "boltz2-cli-complex-v1" or model_version != "boltz2" \
            or _boltz_config_fingerprint(config) != config_fingerprint:
        raise MCTSPortfolioBoltz2WorkplanError("frozen Boltz provider/configuration identity differs")
    path = Path(receptor_path).resolve()
    if not path.is_file() or sha256_file(path) != receptor_sha256 \
            or len(receptor_chain_id) != 1 or not receptor_sequence:
        raise MCTSPortfolioBoltz2WorkplanError("normalized receptor identity is invalid")
    if gate.get("target_id") != metric_source.get("target_id"):
        raise MCTSPortfolioBoltz2WorkplanError("target identity differs")

    by_sequence: dict[str, list[Mapping[str, Any]]] = defaultdict(list)
    seen_candidates: set[str] = set()
    for candidate in eligible:
        candidate_id = str(candidate.get("candidate_id", ""))
        sequence = str(candidate.get("sequence", ""))
        if len(candidate_id) != 64 or candidate_id in seen_candidates \
                or candidate.get("gate_status") != "PASS" \
                or candidate.get("boltz_submission_eligible") is not True \
                or not sequence:
            raise MCTSPortfolioBoltz2WorkplanError("eligible candidate identity or status differs")
        seen_candidates.add(candidate_id)
        by_sequence[sequence].append(candidate)

    tasks = []
    for sequence in sorted(by_sequence):
        candidates = by_sequence[sequence]
        base_key = complex_cache_key(
            receptor_sha256=receptor_sha256, binder_sequence=sequence,
            provider_id=provider_id, model_version=model_version,
            config_fingerprint=config_fingerprint,
        )
        root_ids = sorted({str(value["root_id"]) for value in candidates})
        candidate_ids = sorted(str(value["candidate_id"]) for value in candidates)
        if not root_ids or any(len(value) != 64 for value in root_ids):
            raise MCTSPortfolioBoltz2WorkplanError("Boltz task root identity is invalid")
        tasks.append({
            "task_id": base_key, "request_cache_key": base_key,
            "root_ids": root_ids, "candidate_ids": candidate_ids,
            "receptor_resource": {
                "path": str(path), "sha256": receptor_sha256,
                "source_chain_id": receptor_chain_id, "boltz_chain_id": "A",
                "sequence": receptor_sequence, "sequence_length": len(receptor_sequence),
            },
            "binder_resource": {
                "boltz_chain_id": "B", "sequence": sequence,
                "sequence_length": len(sequence),
            },
            "provider_id": provider_id, "model_version": model_version,
            "config_fingerprint": config_fingerprint,
            "recycling_steps": int(config["boltz_recycling_steps"]),
            "sampling_steps": int(config["boltz_sampling_steps"]),
            "diffusion_samples": int(config["boltz_diffusion_samples"]),
            "prediction_status": "PENDING_RUNTIME_CONTRACT",
        })
    core = {
        "contract": BOLTZ2_COMPLEX_WORKPLAN_CONTRACT,
        "bridge_contract": MCTS_PORTFOLIO_BOLTZ2_WORKPLAN_BRIDGE_CONTRACT,
        "target_id": gate["target_id"],
        "mcts_portfolio_monomer_gate_sha256": gate_sha256,
        "metric_source_workplan_sha256": metric_source_sha256,
        "source_portfolio_sha256": gate["source_portfolio_sha256"],
        "source_search_path_terminal_count": len(eligible),
        "receptor_sha256": receptor_sha256,
        "provider_id": provider_id, "model_version": model_version,
        "config_fingerprint": config_fingerprint,
        "task_count": len(tasks),
        "eligible_candidate_count": len(eligible),
        "eligible_root_count": len({root for task in tasks for root in task["root_ids"]}),
        "tasks": tasks, "sequence_deduplication_ready": True,
        "input_schema_status": "AUDITED_BOLTZ2_2_1_OFFLINE_EMPTY_MSA",
        "execution_status": "PENDING", "real_boltz_called": False,
        "native_terminal_tree_backup_count": 0, "rl_replay_record_count": 0,
        "production_mcts_eligible": False, "production_rl_training_eligible": False,
    }
    return {**core, "workplan_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
