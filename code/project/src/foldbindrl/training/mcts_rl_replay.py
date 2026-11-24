"""Audited root-state, visit-policy and native-value replay records."""

from __future__ import annotations

import hashlib
import math
import statistics
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.native_terminal_backup import NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT


MCTS_RL_REPLAY_DATASET_CONTRACT = "mcts-packing-policy-value-replay-dataset-v1"
MCTS_RL_REPLAY_RECORD_CONTRACT = "mcts-packing-policy-value-replay-record-v1"
AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


class MCTSRLReplayError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True, slots=True)
class MCTSRLReplayConfig:
    seed: int = 20260811
    validation_scaffold_fraction: float = 0.20
    batch_size: int = 8
    epoch_count: int = 100
    learning_rate: float = 1e-4
    weight_decay: float = 1e-4
    gradient_clip_norm: float = 1.0
    policy_loss_weight: float = 1.0
    value_loss_weight: float = 1.0
    policy_loss: str = "MCTS_VISIT_DISTRIBUTION_CROSS_ENTROPY"
    value_loss: str = "SMOOTH_L1"

    def validate(self) -> None:
        if self.seed < 0 or not 0.0 < self.validation_scaffold_fraction < 0.5 \
                or min(self.batch_size, self.epoch_count) < 1 \
                or min(
                    self.learning_rate, self.weight_decay, self.gradient_clip_norm,
                    self.policy_loss_weight, self.value_loss_weight,
                ) <= 0.0:
            raise MCTSRLReplayError("MCTS RL replay configuration is invalid")
        if self.policy_loss != "MCTS_VISIT_DISTRIBUTION_CROSS_ENTROPY" \
                or self.value_loss != "SMOOTH_L1":
            raise MCTSRLReplayError("MCTS RL loss semantics differ")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({"contract": "mcts-rl-replay-config-v1", **asdict(self)})


def _scaffold_split(scaffolds: Sequence[str], config: MCTSRLReplayConfig) -> set[str]:
    unique = sorted(set(str(value) for value in scaffolds))
    if len(unique) < 2:
        raise MCTSRLReplayError("at least two scaffolds are required for grouped replay split")
    count = round(len(unique) * config.validation_scaffold_fraction)
    count = min(len(unique) - 1, max(1, count))
    ranked = sorted(unique, key=lambda value: _sha({
        "contract": "mcts-replay-scaffold-split-v1",
        "seed": config.seed,
        "scaffold_id": value,
    }))
    return set(ranked[:count])


def build_mcts_rl_replay_dataset(
    *,
    ledger: Mapping[str, Any],
    ledger_sha256: str,
    sample_inventory: Mapping[str, Mapping[str, Any]],
    source_artifact_sha256: Mapping[str, str],
    config: MCTSRLReplayConfig,
) -> dict[str, Any]:
    config.validate()
    if len(ledger_sha256) != 64 \
            or any(len(str(value)) != 64 for value in source_artifact_sha256.values()):
        raise MCTSRLReplayError("replay source artifact digest is invalid")
    if ledger.get("contract") != NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT \
            or ledger.get("exactly_once_backup_status") != "COMPLETE" \
            or ledger.get("native_terminal_search_path_backup_status") != "COMPLETE" \
            or ledger.get("production_mcts_eligible") is not True \
            or int(ledger.get("native_terminal_tree_backup_count", -1)) < 1 \
            or int(ledger.get("rl_replay_record_count", -1)) != 0:
        raise MCTSRLReplayError("native terminal backup ledger is incomplete")
    updates = ledger.get("search_result_updates")
    commits = ledger.get("receipts")
    if not isinstance(updates, list) or not isinstance(commits, list) \
            or len(commits) != int(ledger.get("native_terminal_tree_backup_count", -1)):
        raise MCTSRLReplayError("native backup update or receipt inventory differs")
    eligible_updates = [value for value in updates if value.get("policy_supervision_eligible") is True]
    if len(eligible_updates) != int(ledger.get("policy_supervision_record_count", -1)):
        raise MCTSRLReplayError("policy-supervision update count differs")
    update_by_root = {str(value.get("root_id", "")): value for value in eligible_updates}
    if len(update_by_root) != len(eligible_updates) \
            or any(len(value) != 64 for value in update_by_root):
        raise MCTSRLReplayError("replay root identity is invalid or duplicated")
    if not set(update_by_root).issubset(sample_inventory):
        raise MCTSRLReplayError("one or more backed-up roots lack tensorized state inputs")

    commit_by_root: dict[str, list[Mapping[str, Any]]] = defaultdict(list)
    for commit in commits:
        root_id = str(commit.get("root_id", ""))
        if root_id in update_by_root:
            commit_by_root[root_id].append(commit)
    if set(commit_by_root) != set(update_by_root):
        raise MCTSRLReplayError("backed-up root evidence coverage differs")

    semantics_values = {
        str(sample_inventory[root_id].get(
            "policy_action_mask_semantics", "PRECOMPUTED_PACKING_MASK_INTERSECTION",
        ))
        for root_id in update_by_root
    }
    supported_semantics = {
        "PRECOMPUTED_PACKING_MASK_INTERSECTION",
        "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS",
    }
    if len(semantics_values) != 1 or not semantics_values.issubset(supported_semantics):
        raise MCTSRLReplayError("replay policy action-mask semantics differs across roots")
    policy_action_mask_semantics = next(iter(semantics_values))
    validation_scaffolds = _scaffold_split(
        [str(sample_inventory[root_id]["scaffold_id"]) for root_id in update_by_root], config,
    )
    records = []
    for root_id in sorted(update_by_root):
        update = update_by_root[root_id]
        sample = sample_inventory[root_id]
        evidence = commit_by_root[root_id]
        if len(evidence) != int(update.get("native_terminal_backup_count", -1)) \
                or len(evidence) < 1:
            raise MCTSRLReplayError("root native-terminal evidence count differs")
        sequence_length = int(sample["sequence_length"])
        legal_actions = set(sample["legal_actions"])
        policy_rows = []
        probability_sum = 0.0
        visit_sum = 0
        for row in update.get("backed_up_root_policy_target", []):
            probability = float(row["visit_probability"])
            visits = int(row["visit_count"])
            if probability <= 0.0 or visits <= 0:
                continue
            position = int(row["position"])
            amino_acid = str(row["amino_acid"])
            if not 0 <= position < sequence_length or amino_acid not in AMINO_ACID_ORDER \
                    or (position, amino_acid) not in legal_actions \
                    or not math.isfinite(probability):
                raise MCTSRLReplayError("policy target contains an illegal action")
            policy_rows.append({
                "position": position,
                "amino_acid": amino_acid,
                "amino_acid_index": AMINO_ACID_ORDER.index(amino_acid),
                "visit_count": visits,
                "visit_probability": probability,
                "mean_value": float(row["mean_value"]),
                "native_terminal_visit_increment": int(
                    row.get("native_terminal_visit_increment", 0)
                ),
            })
            probability_sum += probability
            visit_sum += visits
        if not policy_rows or abs(probability_sum - 1.0) > 1e-8 or visit_sum < 1:
            raise MCTSRLReplayError("post-backup policy target is empty or not normalized")
        policy_rows.sort(key=lambda value: (value["position"], value["amino_acid_index"]))
        target_values = [
            float(value["native_backup_receipt"]["target_value"]) for value in evidence
        ]
        value_target = statistics.mean(target_values)
        if not math.isfinite(value_target) or not -1.0 <= value_target <= 1.0:
            raise MCTSRLReplayError("root value target is outside [-1, 1]")
        status_counts = Counter(str(value["terminal_status"]) for value in evidence)
        scaffold_id = str(sample["scaffold_id"])
        identity = {
            "contract": "mcts-packing-policy-value-replay-record-identity-v1",
            "source_native_backup_ledger_sha256": ledger_sha256,
            "root_id": root_id,
            "policy_target_fingerprint": _sha(policy_rows),
            "value_target": value_target,
        }
        core = {
            **identity,
            "contract": MCTS_RL_REPLAY_RECORD_CONTRACT,
            "replay_record_id": _sha(identity),
            "task_id": str(update["task_id"]),
            "search_id": str(update["search_id"]),
            "context_id": str(sample["context_id"]),
            "scaffold_id": scaffold_id,
            "pose_id": str(sample["pose_id"]),
            "input_fingerprint": str(sample["input_fingerprint"]),
            "packing_feature_fingerprint": str(sample["packing_feature_fingerprint"]),
            "policy_action_mask_semantics": policy_action_mask_semantics,
            "sequence_length": sequence_length,
            "policy_target_shape": [sequence_length, 20],
            "policy_target_nonzero_count": len(policy_rows),
            "policy_target": policy_rows,
            "policy_target_source": "POST_NATIVE_TERMINAL_BACKUP_ROOT_VISIT_DISTRIBUTION",
            "value_target": value_target,
            "value_target_source": "MEAN_NATIVE_TERMINAL_VALUE_PER_SEARCH_ROOT",
            "native_terminal_evidence_count": len(evidence),
            "native_backup_ids": sorted(
                str(value["native_backup_receipt"]["backup_id"]) for value in evidence
            ),
            "terminal_status_counts": dict(sorted(status_counts.items())),
            "sample_weight": 1.0,
            "split": "VALIDATION" if scaffold_id in validation_scaffolds else "TRAIN",
            "rl_replay_eligible": True,
        }
        records.append({**core, "record_fingerprint": _sha(core)})

    record_ids = {value["replay_record_id"] for value in records}
    if len(record_ids) != len(records):
        raise MCTSRLReplayError("RL replay record identity collision")
    train = [value for value in records if value["split"] == "TRAIN"]
    validation = [value for value in records if value["split"] == "VALIDATION"]
    train_scaffolds = {value["scaffold_id"] for value in train}
    validation_scaffold_ids = {value["scaffold_id"] for value in validation}
    if not train or not validation or train_scaffolds & validation_scaffold_ids:
        raise MCTSRLReplayError("grouped replay split is empty or leaks scaffold identity")
    value_targets = [float(value["value_target"]) for value in records]
    core = {
        "contract": MCTS_RL_REPLAY_DATASET_CONTRACT,
        "target_id": str(ledger["target_id"]),
        "source_native_backup_ledger_sha256": ledger_sha256,
        "source_search_run_sha256": str(ledger.get("source_search_run_sha256", "0" * 64)),
        "policy_action_mask_semantics": policy_action_mask_semantics,
        "source_artifact_sha256": dict(sorted(source_artifact_sha256.items())),
        "config": asdict(config),
        "config_fingerprint": config.fingerprint,
        "records": records,
        "rl_replay_record_count": len(records),
        "policy_supervision_record_count": len(records),
        "value_supervision_record_count": len(records),
        "train_record_count": len(train),
        "validation_record_count": len(validation),
        "train_scaffold_count": len(train_scaffolds),
        "validation_scaffold_count": len(validation_scaffold_ids),
        "scaffold_group_split_verified": True,
        "native_terminal_tree_backup_count": int(ledger["native_terminal_tree_backup_count"]),
        "value_target_minimum": min(value_targets),
        "value_target_median": statistics.median(value_targets),
        "value_target_maximum": max(value_targets),
        "replay_status": "COMPLETE",
        "production_mcts_eligible": True,
        "production_rl_training_eligible": True,
    }
    return {**core, "dataset_fingerprint": _sha(core)}
