"""Provider-neutral Boltz2 complex requests gated by production monomer evidence."""

from __future__ import annotations

import hashlib
import os
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.terminal.structure_reward import complex_cache_key


BOLTZ2_COMPLEX_WORKPLAN_CONTRACT = "boltz2-complex-execution-workplan-v1"


class Boltz2ComplexError(ValueError):
    pass


def build_boltz2_complex_workplan(
    *,
    monomer_gate: Mapping[str, Any],
    monomer_gate_sha256: str,
    terminal_workplan: Mapping[str, Any],
    terminal_workplan_sha256: str,
    receptor_path: str | Path,
    receptor_sha256: str,
    receptor_chain_id: str,
    receptor_sequence: str,
) -> dict[str, Any]:
    if monomer_gate.get("contract") != "production-scaffold-conditioned-monomer-gate-v1" \
            or monomer_gate.get("production_monomer_gate_status") != "COMPLETE":
        raise Boltz2ComplexError("production monomer gate is incomplete")
    if monomer_gate.get("terminal_workplan_sha256") != terminal_workplan_sha256:
        raise Boltz2ComplexError("monomer gate and terminal workplan provenance differ")
    if terminal_workplan.get("contract") != "packing-bound-structure-terminal-workplan-v1":
        raise Boltz2ComplexError("terminal workplan contract is unsupported")
    if int(monomer_gate.get("mcts_backup_count", -1)) != 0 \
            or int(monomer_gate.get("rl_replay_record_count", -1)) != 0:
        raise Boltz2ComplexError("monomer gate already contains downstream learning state")
    path = Path(receptor_path).resolve()
    if not path.is_file() or sha256_file(path) != receptor_sha256 \
            or receptor_sha256 != terminal_workplan.get("receptor_sha256"):
        raise Boltz2ComplexError("normalized receptor identity differs")
    if len(receptor_chain_id) != 1 or not receptor_sequence:
        raise Boltz2ComplexError("normalized receptor chain or sequence is absent")
    config = terminal_workplan.get("config")
    if not isinstance(config, Mapping):
        raise Boltz2ComplexError("terminal Boltz configuration is absent")
    provider_id = str(config["boltz_provider_id"])
    model_version = str(config["boltz_model_version"])
    config_fingerprint = str(terminal_workplan["boltz_config_fingerprint"])
    eligible = monomer_gate.get("boltz_eligible_complex_requests")
    if not isinstance(eligible, list) or len(eligible) != int(
        monomer_gate.get("boltz_prediction_request_count", -1)
    ):
        raise Boltz2ComplexError("Boltz-eligible request inventory differs")
    tasks = []
    seen: set[str] = set()
    for request in sorted(eligible, key=lambda value: str(value["request_cache_key"])):
        key = str(request["request_cache_key"])
        binder = str(request["binder_sequence"])
        expected = complex_cache_key(
            receptor_sha256=receptor_sha256,
            binder_sequence=binder,
            provider_id=provider_id,
            model_version=model_version,
            config_fingerprint=config_fingerprint,
        )
        if key != expected or key in seen \
                or request.get("submission_status") != "READY_AFTER_MONOMER_GATE" \
                or request.get("provider_id") != provider_id \
                or request.get("model_version") != model_version \
                or request.get("config_fingerprint") != config_fingerprint:
            raise Boltz2ComplexError("Boltz request identity, readiness, or uniqueness differs")
        seen.add(key)
        roots = tuple(sorted(str(value) for value in request.get("root_ids", [])))
        if not roots:
            raise Boltz2ComplexError("Boltz request has no eligible roots")
        tasks.append({
            "task_id": key,
            "request_cache_key": key,
            "root_ids": list(roots),
            "receptor_resource": {
                "path": str(path),
                "sha256": receptor_sha256,
                "source_chain_id": receptor_chain_id,
                "boltz_chain_id": "A",
                "sequence": receptor_sequence,
                "sequence_length": len(receptor_sequence),
            },
            "binder_resource": {
                "boltz_chain_id": "B",
                "sequence": binder,
                "sequence_length": len(binder),
            },
            "provider_id": provider_id,
            "model_version": model_version,
            "config_fingerprint": config_fingerprint,
            "recycling_steps": int(config["boltz_recycling_steps"]),
            "sampling_steps": int(config["boltz_sampling_steps"]),
            "diffusion_samples": int(config["boltz_diffusion_samples"]),
            "prediction_status": "PENDING_RUNTIME_CONTRACT",
        })
    core = {
        "contract": BOLTZ2_COMPLEX_WORKPLAN_CONTRACT,
        "target_id": monomer_gate["target_id"],
        "production_monomer_gate_sha256": monomer_gate_sha256,
        "terminal_workplan_sha256": terminal_workplan_sha256,
        "receptor_sha256": receptor_sha256,
        "provider_id": provider_id,
        "model_version": model_version,
        "config_fingerprint": config_fingerprint,
        "task_count": len(tasks),
        "eligible_root_count": len({root for task in tasks for root in task["root_ids"]}),
        "tasks": tasks,
        "sequence_deduplication_ready": True,
        "input_schema_status": "PENDING_INSTALLED_BOLTZ_RUNTIME_AUDIT",
        "execution_status": "PENDING",
        "real_boltz_called": False,
        "mcts_backup_count": 0,
        "rl_replay_record_count": 0,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "workplan_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}


class Boltz2ComplexWorkplanStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "boltz2_complex_workplans"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str, bool]:
        if document.get("contract") != BOLTZ2_COMPLEX_WORKPLAN_CONTRACT:
            raise Boltz2ComplexError("unsupported Boltz2 workplan contract")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise Boltz2ComplexError("content-addressed Boltz2 workplan collision")
        if not output.exists():
            temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        return output, digest, sha256_file(output) == digest
