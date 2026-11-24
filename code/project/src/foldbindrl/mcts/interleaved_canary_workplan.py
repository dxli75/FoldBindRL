"""Build a checkpoint-rebound canary workplan without reusing stale task IDs."""

from __future__ import annotations

import hashlib
import re
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


INTERLEAVED_CANARY_WORKPLAN_CONTRACT = "interleaved-mcts-canary-workplan-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InterleavedCanaryWorkplanError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InterleavedCanaryWorkplanError(f"{label} is not a SHA256")
    return result


def build_interleaved_canary_workplan(
    *, target_id: str, cycle_id: str, run_id: str, checkpoint_sha256: str,
    packing_roots: Mapping[str, Any], packing_roots_sha256: str,
    terminal_ledger: Mapping[str, Any], terminal_ledger_sha256: str,
    task_limit: int, simulations_per_root: int, maximum_branching: int,
    c_puct: float, inference_batch_size: int, terminal_candidate_budget: int,
    maximum_candidates_per_root: int, physical_gpu_id: int,
) -> Mapping[str, Any]:
    if packing_roots.get("contract") != "packing-bound-mcts-seed-root-collection-v1" \
            or terminal_ledger.get("contract") != "terminal-truth-value-label-ledger-v1":
        raise InterleavedCanaryWorkplanError("canary source artifact contract differs")
    if str(packing_roots.get("target_id")) != target_id \
            or str(terminal_ledger.get("target_id")) != target_id:
        raise InterleavedCanaryWorkplanError("canary source targets differ")
    for label, number in (
        ("task_limit", task_limit), ("simulations_per_root", simulations_per_root),
        ("maximum_branching", maximum_branching),
        ("inference_batch_size", inference_batch_size),
        ("terminal_candidate_budget", terminal_candidate_budget),
        ("maximum_candidates_per_root", maximum_candidates_per_root),
    ):
        if isinstance(number, bool) or int(number) < 1:
            raise InterleavedCanaryWorkplanError(f"{label} must be positive")
    if float(c_puct) <= 0.0 or physical_gpu_id < 0:
        raise InterleavedCanaryWorkplanError("canary PUCT scalar or GPU ID is invalid")
    roots = packing_roots.get("roots")
    labels = terminal_ledger.get("labels")
    if not isinstance(roots, Sequence) or isinstance(roots, (str, bytes)) \
            or not isinstance(labels, Sequence) or isinstance(labels, (str, bytes)):
        raise InterleavedCanaryWorkplanError("canary root/label inventory is absent")
    label_by_root = {str(value["root_id"]): value for value in labels}
    if len(label_by_root) != len(labels):
        raise InterleavedCanaryWorkplanError("terminal ledger root identities are duplicated")
    selected = sorted(roots, key=lambda value: str(value["root_id"]))[:int(task_limit)]
    if len(selected) != int(task_limit):
        raise InterleavedCanaryWorkplanError("requested canary root count is unavailable")
    tasks = []
    for root in selected:
        root_id = str(root["root_id"])
        label = label_by_root.get(root_id)
        state = root.get("initial_mcts_state")
        if label is None or not isinstance(state, Mapping) \
                or str(label.get("sequence")) != str(root.get("sequence")) \
                or str(label.get("context_id")) != str(root.get("context_id")):
            raise InterleavedCanaryWorkplanError("canary root and terminal label differ")
        identity = {
            "contract": "interleaved-canary-search-task-identity-v1",
            "target_id": target_id, "cycle_id": cycle_id, "run_id": run_id,
            "root_id": root_id, "context_id": str(root["context_id"]),
            "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
        }
        tasks.append({
            "contract": "interleaved-canary-search-task-v1",
            "task_id": _sha(identity), "root_id": root_id,
            "context_id": str(root["context_id"]),
            "scaffold_id": str(root["scaffold_id"]), "pose_id": str(root["pose_id"]),
            "initial_state": dict(state),
            "known_root_value_target": float(label["value_target"]),
            "source_terminal_label_id": str(label["label_id"]),
        })
    core = {
        "contract": INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        "target_id": target_id, "cycle_id": cycle_id, "run_id": run_id,
        "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
        "source_packing_root_artifact_sha256": _hash(
            packing_roots_sha256, "packing roots"
        ),
        "source_terminal_truth_ledger_sha256": _hash(
            terminal_ledger_sha256, "terminal ledger"
        ),
        "physical_gpu_id": int(physical_gpu_id), "task_count": len(tasks),
        "simulations_per_root": int(simulations_per_root),
        "maximum_branching": int(maximum_branching), "c_puct": float(c_puct),
        "inference_batch_size": int(inference_batch_size),
        "terminal_candidate_budget": int(terminal_candidate_budget),
        "maximum_candidates_per_root": int(maximum_candidates_per_root),
        "root_dirichlet_noise_applied": False,
        "canary_not_production_search": True, "tasks": tasks,
    }
    return {**core, "workplan_fingerprint": _sha(core)}


__all__ = [
    "INTERLEAVED_CANARY_WORKPLAN_CONTRACT", "InterleavedCanaryWorkplanError",
    "build_interleaved_canary_workplan",
]
