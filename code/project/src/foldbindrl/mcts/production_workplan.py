"""Immutable production-MCTS task planning without claiming search execution."""

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


PRODUCTION_MCTS_WORKPLAN_CONTRACT = "production-mcts-workplan-v1"
PRODUCTION_MCTS_TASK_CONTRACT = "production-mcts-search-task-v1"
BOOTSTRAP_AUDIT_CONTRACT = "bootstrap-value-provider-audit-v1"
ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT = "active-policy-value-provider-audit-v1"
TERMINAL_LEDGER_CONTRACT = "terminal-truth-value-label-ledger-v1"
PACKING_ROOT_CONTRACT = "packing-bound-mcts-seed-root-collection-v1"


class ProductionMCTSWorkplanError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True, slots=True)
class ProductionSearchConfig:
    simulations_per_root: int = 256
    maximum_branching: int = 16
    c_puct: float = 1.5
    inference_batch_size: int = 32
    maximum_pending_terminal_requests_per_root: int = 8

    # Root Dirichlet Noise belongs to immutable production search config.
    root_dirichlet_enabled: bool = False
    root_dirichlet_alpha: float = 0.3
    root_dirichlet_epsilon: float = 0.25
    root_dirichlet_seed: int = 20260812

    physical_gpu_id: int = 3

    def validate(self) -> None:
        if min(
            self.simulations_per_root,
            self.maximum_branching,
            self.inference_batch_size,
            self.maximum_pending_terminal_requests_per_root,
        ) < 1:
            raise ProductionMCTSWorkplanError("production search counts must be positive")
        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0 or self.physical_gpu_id < 0:
            raise ProductionMCTSWorkplanError("production search scalar or GPU identity is invalid")
        if not isinstance(self.root_dirichlet_enabled, bool):
            raise ProductionMCTSWorkplanError("root Dirichlet enabled flag must be bool")
        if not math.isfinite(self.root_dirichlet_alpha) or self.root_dirichlet_alpha <= 0.0:
            raise ProductionMCTSWorkplanError("root Dirichlet alpha must be finite and positive")
        if not math.isfinite(self.root_dirichlet_epsilon) \
                or not 0.0 <= self.root_dirichlet_epsilon <= 1.0:
            raise ProductionMCTSWorkplanError("root Dirichlet epsilon must be within [0,1]")
        if self.root_dirichlet_enabled and self.root_dirichlet_epsilon <= 0.0:
            raise ProductionMCTSWorkplanError("enabled root Dirichlet noise requires epsilon > 0")
        if isinstance(self.root_dirichlet_seed, bool) \
                or not isinstance(self.root_dirichlet_seed, int) \
                or self.root_dirichlet_seed < 0:
            raise ProductionMCTSWorkplanError("root Dirichlet seed must be a non-negative int")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({"contract": "production-mcts-search-config-v1", **asdict(self)})


def build_production_mcts_workplan(
    *,
    provider_audit: Mapping[str, Any],
    provider_audit_sha256: str,
    terminal_ledger: Mapping[str, Any],
    terminal_ledger_sha256: str,
    packing_roots: Mapping[str, Any],
    packing_roots_sha256: str,
    config: ProductionSearchConfig,
) -> dict[str, Any]:
    config.validate()
    provider_contract = provider_audit.get("contract")
    common_provider_ready = (
        provider_audit.get("checkpoint_hash_verified") is True
        and provider_audit.get("model_state_fingerprint_verified") is True
    )
    bootstrap_ready = (
        provider_contract == BOOTSTRAP_AUDIT_CONTRACT
        and provider_audit.get("bootstrap_puct_value_ready") is True
        and provider_audit.get("fixed_opportunity_policy_verified") is True
    )
    active_ready = (
        provider_contract == ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT
        and provider_audit.get("learned_policy_verified") is True
        and provider_audit.get("learned_value_verified") is True
        and provider_audit.get("production_mcts_eligible") is True
    )
    if not common_provider_ready or not (bootstrap_ready or active_ready):
        raise ProductionMCTSWorkplanError("policy/value provider audit is incomplete")
    if terminal_ledger.get("contract") != TERMINAL_LEDGER_CONTRACT \
            or terminal_ledger.get("terminal_truth_status") != "COMPLETE" \
            or terminal_ledger.get("native_backup_receipt_contract_status") != "READY":
        raise ProductionMCTSWorkplanError("terminal truth ledger is incomplete")
    if packing_roots.get("contract") != PACKING_ROOT_CONTRACT \
            or packing_roots.get("mcts_seed_root_upgrade_status") != "COMPLETE" \
            or packing_roots.get("packing_terminal_consistency_gate_ready") is not True:
        raise ProductionMCTSWorkplanError("packing-bound MCTS roots are incomplete")
    if any(len(value) != 64 for value in (
        provider_audit_sha256, terminal_ledger_sha256, packing_roots_sha256,
        str(provider_audit.get("checkpoint_sha256", "")),
    )):
        raise ProductionMCTSWorkplanError("workplan artifact identity is invalid")
    target_ids = {
        str(provider_audit.get("target_id")),
        str(terminal_ledger.get("target_id")),
        str(packing_roots.get("target_id")),
    }
    if len(target_ids) != 1:
        raise ProductionMCTSWorkplanError("workplan source targets differ")

    roots = packing_roots.get("roots")
    labels = terminal_ledger.get("labels")
    if not isinstance(roots, Sequence) or isinstance(roots, (str, bytes)) \
            or not isinstance(labels, Sequence) or isinstance(labels, (str, bytes)):
        raise ProductionMCTSWorkplanError("root or terminal-label inventory is invalid")
    if len(roots) != int(packing_roots.get("root_count", -1)) \
            or len(labels) != int(terminal_ledger.get("terminal_truth_record_count", -1)):
        raise ProductionMCTSWorkplanError("root or terminal-label count differs")
    label_by_root = {str(value["root_id"]): value for value in labels}
    if len(label_by_root) != len(labels):
        raise ProductionMCTSWorkplanError("terminal labels contain duplicate roots")
    root_ids = {str(value["root_id"]) for value in roots}
    if root_ids != set(label_by_root):
        raise ProductionMCTSWorkplanError("terminal truth and packing roots do not align")

    tasks = []
    for root in sorted(roots, key=lambda value: str(value["root_id"])):
        root_id = str(root["root_id"])
        state = root.get("initial_mcts_state")
        label = label_by_root[root_id]
        if not isinstance(state, Mapping) \
                or str(state.get("sequence")) != str(root.get("sequence")) \
                or str(state.get("context_id")) != str(root.get("context_id")) \
                or int(state.get("remaining_budget", -1)) < 1 \
                or not state.get("viable_packing_fingerprints"):
            raise ProductionMCTSWorkplanError("packing root has invalid dynamic initial state")
        if str(label.get("sequence")) != str(root.get("sequence")) \
                or str(label.get("context_id")) != str(root.get("context_id")) \
                or label.get("tree_path_backup_applied") is not False:
            raise ProductionMCTSWorkplanError("terminal label differs from initial root")
        identity = {
            "contract": "production-mcts-search-task-identity-v1",
            "target_id": next(iter(target_ids)),
            "root_id": root_id,
            "context_id": str(root["context_id"]),
            "checkpoint_sha256": str(provider_audit["checkpoint_sha256"]),
            "search_config_fingerprint": config.fingerprint,
        }
        task = {
            "contract": PRODUCTION_MCTS_TASK_CONTRACT,
            "task_id": _sha(identity),
            "root_id": root_id,
            "context_id": str(root["context_id"]),
            "scaffold_id": str(root["scaffold_id"]),
            "pose_id": str(root["pose_id"]),
            "initial_state": dict(state),
            "known_root_terminal_label_id": str(label["label_id"]),
            "known_root_terminal_decision_fingerprint": str(label["terminal_decision_fingerprint"]),
            "known_root_value_target": float(label["value_target"]),
            "policy_source": str(provider_audit.get(
                "policy_source", "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR"
            )),
            "leaf_value_source": str(provider_audit.get(
                "leaf_value_source", "TRAINED_BOOTSTRAP_VALUE_OR_NATIVE_TERMINAL_TRUTH"
            )),
            "dynamic_packing_transition_required": True,
            "novel_terminal_structure_evaluation_required": True,
            "execution_status": "PENDING",
        }
        tasks.append(task)
    if len({value["task_id"] for value in tasks}) != len(tasks):
        raise ProductionMCTSWorkplanError("production search task identity collision")

    core = {
        "contract": PRODUCTION_MCTS_WORKPLAN_CONTRACT,
        "target_id": next(iter(target_ids)),
        "source_bootstrap_provider_audit_sha256": (
            provider_audit_sha256 if provider_contract == BOOTSTRAP_AUDIT_CONTRACT else None
        ),
        "source_policy_value_provider_audit_sha256": provider_audit_sha256,
        "policy_value_provider_audit_contract": str(provider_contract),
        "source_terminal_truth_ledger_sha256": terminal_ledger_sha256,
        "source_packing_root_artifact_sha256": packing_roots_sha256,
        "checkpoint_sha256": str(provider_audit["checkpoint_sha256"]),
        "model_state_fingerprint": str(provider_audit["model_state_fingerprint"]),
        "search_config": asdict(config),
        "search_config_fingerprint": config.fingerprint,
        "task_count": len(tasks),
        "root_count": len(tasks),
        "context_count": len({value["context_id"] for value in tasks}),
        "scaffold_count": len({value["scaffold_id"] for value in tasks}),
        "planned_simulation_count": len(tasks) * config.simulations_per_root,
        "tasks": tasks,
        "leaf_evaluation_contract": {
            "neural_bootstrap_is_terminal_truth": False,
            "native_terminal_truth_requires_terminal_label": True,
            "novel_terminal_requires_structure_workplan": True,
        },
        "backup_commit_contract": {
            "identity": "SEARCH_ID_PLUS_SIMULATION_ID",
            "full_path_required": True,
            "duplicate_receipt_rejected": True,
            "neural_leaf_backup_is_not_native_terminal_backup": True,
        },
        "workplan_status": "READY",
        "execution_status": "PENDING",
        "native_terminal_tree_backup_count": 0,
        "policy_supervision_record_count": 0,
        "rl_replay_record_count": 0,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "workplan_fingerprint": _sha(core)}
