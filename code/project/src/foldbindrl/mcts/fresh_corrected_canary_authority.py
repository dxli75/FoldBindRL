# Immutable authority for a fresh corrected F30-generation MCTS canary.

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger


FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT = (
    "fresh-corrected-canary-run-authority-v1"
)
FRESH_CORRECTED_CANARY_TASK_CONTRACT = (
    "fresh-corrected-canary-search-task-v1"
)


class FreshCorrectedCanaryAuthorityError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hex64(value: Any, label: str) -> str:
    text = str(value)
    if len(text) != 64 or any(ch not in "0123456789abcdef" for ch in text):
        raise FreshCorrectedCanaryAuthorityError(f"{label} is not a SHA256")
    return text


@dataclass(frozen=True, slots=True)
class FreshCorrectedCanaryConfig:
    physical_gpu_id: int = 3
    simulations_per_root: int = 32
    inference_batch_size: int = 8
    c_puct: float = 2.5
    maximum_branching: int = 4
    maximum_on_demand_proposals: int = 8
    terminal_candidate_budget: int = 8
    maximum_candidates_per_root: int = 2
    on_demand_candidate_limit: int = 8
    on_demand_cumulative_probability: float = 0.95
    root_dirichlet_enabled: bool = True
    root_dirichlet_alpha: float = 0.3
    root_dirichlet_epsilon: float = 0.25
    root_dirichlet_seed: int = 20260812

    def validate(self) -> None:
        counts = (
            self.simulations_per_root,
            self.inference_batch_size,
            self.maximum_branching,
            self.maximum_on_demand_proposals,
            self.terminal_candidate_budget,
            self.maximum_candidates_per_root,
            self.on_demand_candidate_limit,
        )
        if any(isinstance(value, bool) or int(value) < 1 for value in counts):
            raise FreshCorrectedCanaryAuthorityError(
                "fresh corrected canary counts must be positive"
            )
        if self.physical_gpu_id != 3:
            raise FreshCorrectedCanaryAuthorityError(
                "fresh corrected canary must remain bound to physical GPU3"
            )
        if self.maximum_branching > 4:
            raise FreshCorrectedCanaryAuthorityError(
                "maximum branching must not exceed four"
            )
        if self.maximum_on_demand_proposals != 8 \
                or self.on_demand_candidate_limit != 8:
            raise FreshCorrectedCanaryAuthorityError(
                "on-demand proposal and BBDep candidate limits must remain eight"
            )
        if not math.isfinite(self.on_demand_cumulative_probability) \
                or abs(self.on_demand_cumulative_probability - 0.95) > 1e-12:
            raise FreshCorrectedCanaryAuthorityError(
                "on-demand cumulative probability must remain 0.95"
            )
        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0:
            raise FreshCorrectedCanaryAuthorityError("c_puct must be positive")
        if self.root_dirichlet_enabled is not True \
                or abs(self.root_dirichlet_alpha - 0.3) > 1e-12 \
                or abs(self.root_dirichlet_epsilon - 0.25) > 1e-12:
            raise FreshCorrectedCanaryAuthorityError(
                "root Dirichlet authority must remain enabled at alpha=0.3 epsilon=0.25"
            )
        if isinstance(self.root_dirichlet_seed, bool) \
                or not isinstance(self.root_dirichlet_seed, int) \
                or self.root_dirichlet_seed < 0:
            raise FreshCorrectedCanaryAuthorityError(
                "root Dirichlet seed must be a non-negative integer"
            )

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({
            "contract": "fresh-corrected-canary-search-config-v1",
            **asdict(self),
        })


def build_fresh_corrected_canary_authority(
    *,
    target_id: str,
    cycle_id: str,
    run_id: str,
    checkpoint_sha256: str,
    packing_roots: Mapping[str, Any],
    packing_roots_sha256: str,
    terminal_truth: Mapping[str, Any],
    terminal_truth_sha256: str,
    fresh_root_ids: Sequence[str],
    excluded_prior_root_ids: Sequence[str],
    forbidden_wave_sha256: str,
    forbidden_ledger_sha256: str,
    config: FreshCorrectedCanaryConfig,
) -> Mapping[str, Any]:
    config.validate()
    target = str(target_id).strip()
    cycle = str(cycle_id).strip()
    run = str(run_id).strip()
    if not target or not cycle or not run:
        raise FreshCorrectedCanaryAuthorityError(
            "target, cycle and run identities must be non-empty"
        )
    if packing_roots.get("contract") != "packing-bound-mcts-seed-root-collection-v1" \
            or terminal_truth.get("contract") \
                != "terminal-truth-value-label-ledger-v1":
        raise FreshCorrectedCanaryAuthorityError("source contract differs")
    if str(packing_roots.get("target_id")) != target \
            or str(terminal_truth.get("target_id")) != target:
        raise FreshCorrectedCanaryAuthorityError("source target differs")

    checkpoint = _hex64(checkpoint_sha256, "checkpoint")
    roots_sha = _hex64(packing_roots_sha256, "packing roots")
    truth_sha = _hex64(terminal_truth_sha256, "terminal truth")
    old_wave_sha = _hex64(forbidden_wave_sha256, "forbidden wave")
    old_ledger_sha = _hex64(forbidden_ledger_sha256, "forbidden ledger")

    selected_ids = tuple(_hex64(value, "fresh root") for value in fresh_root_ids)
    excluded_ids = tuple(
        _hex64(value, "excluded prior root") for value in excluded_prior_root_ids
    )
    if len(selected_ids) != 8 or len(set(selected_ids)) != 8:
        raise FreshCorrectedCanaryAuthorityError(
            "fresh corrected canary requires exactly eight unique roots"
        )
    if set(selected_ids) & set(excluded_ids):
        raise FreshCorrectedCanaryAuthorityError(
            "fresh roots overlap prior Wave2 root authority"
        )

    root_rows = packing_roots.get("roots")
    label_rows = terminal_truth.get("labels")
    if not isinstance(root_rows, Sequence) or isinstance(root_rows, (str, bytes)) \
            or not isinstance(label_rows, Sequence) \
            or isinstance(label_rows, (str, bytes)):
        raise FreshCorrectedCanaryAuthorityError(
            "packing-root or terminal-label inventory is absent"
        )
    root_by_id = {str(value["root_id"]): value for value in root_rows}
    label_by_root = {str(value["root_id"]): value for value in label_rows}
    if len(root_by_id) != len(root_rows) or len(label_by_root) != len(label_rows):
        raise FreshCorrectedCanaryAuthorityError(
            "source root or terminal-label identity is duplicated"
        )

    tasks = []
    for root_id in selected_ids:
        root = root_by_id.get(root_id)
        label = label_by_root.get(root_id)
        if root is None or label is None:
            raise FreshCorrectedCanaryAuthorityError(
                "fresh root or terminal label is absent"
            )
        context_id = str(root.get("context_id", ""))
        sequence = str(root.get("sequence", ""))
        state = root.get("initial_mcts_state")
        if not context_id or not sequence or not isinstance(state, Mapping) \
                or str(state.get("context_id")) != context_id \
                or str(state.get("sequence")) != sequence \
                or str(label.get("context_id")) != context_id \
                or str(label.get("sequence")) != sequence:
            raise FreshCorrectedCanaryAuthorityError(
                "fresh root state/terminal-label binding differs"
            )
        identity = {
            "contract": "fresh-corrected-canary-search-task-identity-v1",
            "target_id": target,
            "cycle_id": cycle,
            "run_id": run,
            "root_id": root_id,
            "context_id": context_id,
            "checkpoint_sha256": checkpoint,
        }
        tasks.append({
            "contract": FRESH_CORRECTED_CANARY_TASK_CONTRACT,
            "task_id": _sha(identity),
            "root_id": root_id,
            "context_id": context_id,
            "scaffold_id": str(root["scaffold_id"]),
            "pose_id": str(root["pose_id"]),
            "initial_state": dict(state),
            "known_root_value_target": float(label["value_target"]),
            "source_terminal_label_id": str(label["label_id"]),
            "initial_tree_state": "FRESH_UNBACKED_ROOT",
            "native_terminal_backup_count": 0,
        })

    empty_ledger = TerminalCandidateLedger.create(run_id=run).to_dict()
    if empty_ledger["issued_candidate_count"] != 0:
        raise FreshCorrectedCanaryAuthorityError(
            "new terminal-candidate ledger is not empty"
        )

    core = {
        "contract": FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT,
        "target_id": target,
        "cycle_id": cycle,
        "run_id": run,
        "checkpoint_sha256": checkpoint,
        "checkpoint_frozen_for_run": True,
        "source_packing_roots_sha256": roots_sha,
        "source_terminal_truth_sha256": truth_sha,
        "forbidden_prior_wave_sha256": old_wave_sha,
        "forbidden_prior_ledger_sha256": old_ledger_sha,
        "excluded_prior_root_ids": sorted(set(excluded_ids)),
        "fresh_root_ids": list(selected_ids),
        "fresh_root_count": len(selected_ids),
        "search_config": asdict(config),
        "search_config_fingerprint": config.fingerprint,
        "terminal_candidate_ledger": empty_ledger,
        "new_terminal_candidate_ledger_required": True,
        "old_wave_snapshot_restore_forbidden": True,
        "old_wave_resume_allowed": False,
        "reward_transfer_from_prior_run": False,
        "native_terminal_backup_count_at_start": 0,
        "tasks": tasks,
        "task_count": len(tasks),
        "training_started": False,
        "terminal_evaluation_started": False,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "authority_fingerprint": _sha(core)}


__all__ = [
    "FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT",
    "FRESH_CORRECTED_CANARY_TASK_CONTRACT",
    "FreshCorrectedCanaryAuthorityError",
    "FreshCorrectedCanaryConfig",
    "build_fresh_corrected_canary_authority",
]
