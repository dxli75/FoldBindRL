"""Cumulative cross-generation MCTS replay with scaffold-group isolation."""

from __future__ import annotations

import hashlib
import math
import statistics
from collections import Counter, defaultdict
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.training.mcts_rl_replay import (
    MCTS_RL_REPLAY_DATASET_CONTRACT,
    MCTS_RL_REPLAY_RECORD_CONTRACT,
)


CUMULATIVE_REPLAY_STATUS = "COMPLETE_CROSS_GENERATION"


class CumulativeReplayError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _validation_scaffolds(scaffolds: Sequence[str], *, seed: int, fraction: float) -> set[str]:
    unique = sorted(set(str(value) for value in scaffolds))
    if len(unique) < 2 or not 0.0 < fraction < 0.5:
        raise CumulativeReplayError("cumulative scaffold split configuration is invalid")
    count = min(len(unique) - 1, max(1, round(len(unique) * fraction)))
    ranked = sorted(unique, key=lambda value: _sha({
        "contract": "mcts-replay-scaffold-split-v1",
        "seed": seed,
        "scaffold_id": value,
    }))
    return set(ranked[:count])


def _observation_identity(record: Mapping[str, Any]) -> dict[str, Any]:
    return {
        "root_id": str(record["root_id"]),
        "input_fingerprint": str(record["input_fingerprint"]),
        "packing_feature_fingerprint": str(record["packing_feature_fingerprint"]),
        "policy_target_fingerprint": str(record["policy_target_fingerprint"]),
        "value_target": float(record["value_target"]),
        "native_backup_ids": sorted(str(value) for value in record["native_backup_ids"]),
    }


def build_cumulative_replay_dataset(
    *, datasets: Sequence[tuple[str, Mapping[str, Any]]],
) -> dict[str, Any]:
    if len(datasets) < 2:
        raise CumulativeReplayError("at least two replay datasets are required")
    digests = [str(value[0]) for value in datasets]
    if len(set(digests)) != len(digests) or any(len(value) != 64 for value in digests):
        raise CumulativeReplayError("source replay digest inventory is invalid")

    first = datasets[0][1]
    target_id = str(first.get("target_id", ""))
    source_artifacts = first.get("source_artifact_sha256")
    config = first.get("config")
    config_fingerprint = first.get("config_fingerprint")
    if not target_id or not isinstance(source_artifacts, Mapping) \
            or not isinstance(config, Mapping):
        raise CumulativeReplayError("first replay metadata is incomplete")

    observations: dict[str, dict[str, Any]] = {}
    provenance: dict[str, list[tuple[str, str]]] = defaultdict(list)
    source_record_count = 0
    native_backup_total = 0
    ledger_digests = []
    for dataset_sha, dataset in datasets:
        if dataset.get("contract") != MCTS_RL_REPLAY_DATASET_CONTRACT \
                or dataset.get("replay_status") != "COMPLETE" \
                or dataset.get("production_rl_training_eligible") is not True:
            raise CumulativeReplayError("source replay is not training eligible")
        if str(dataset.get("target_id")) != target_id \
                or dataset.get("source_artifact_sha256") != source_artifacts \
                or dataset.get("config") != config \
                or dataset.get("config_fingerprint") != config_fingerprint:
            raise CumulativeReplayError("source replay target, tensor sources or training config differs")
        rows = dataset.get("records")
        if not isinstance(rows, list) \
                or len(rows) != int(dataset.get("rl_replay_record_count", -1)):
            raise CumulativeReplayError("source replay record inventory differs")
        source_record_count += len(rows)
        native_backup_total += int(dataset.get("native_terminal_tree_backup_count", 0))
        ledger_digests.append(str(dataset.get("source_native_backup_ledger_sha256", "")))
        for record in rows:
            if record.get("contract") != MCTS_RL_REPLAY_RECORD_CONTRACT \
                    or record.get("rl_replay_eligible") is not True:
                raise CumulativeReplayError("source replay contains an ineligible record")
            identity = _observation_identity(record)
            observation_sha = _sha(identity)
            incumbent = observations.get(observation_sha)
            if incumbent is not None and _observation_identity(incumbent) != identity:
                raise CumulativeReplayError("cumulative observation hash collision")
            observations.setdefault(observation_sha, dict(record))
            provenance[observation_sha].append((dataset_sha, str(record["replay_record_id"])))

    rows = list(observations.items())
    if len(rows) < 2:
        raise CumulativeReplayError("cumulative replay has fewer than two distinct observations")
    root_counts = Counter(str(record["root_id"]) for _, record in rows)
    unique_root_count = len(root_counts)
    total_count = len(rows)
    validation = _validation_scaffolds(
        [str(record["scaffold_id"]) for _, record in rows],
        seed=int(config["seed"]),
        fraction=float(config["validation_scaffold_fraction"]),
    )

    output_records = []
    for observation_sha, source in sorted(rows, key=lambda value: (
        str(value[1]["root_id"]), value[0],
    )):
        root_id = str(source["root_id"])
        scaffold_id = str(source["scaffold_id"])
        source_links = sorted(set(provenance[observation_sha]))
        weight = total_count / (unique_root_count * root_counts[root_id])
        if not math.isfinite(weight) or weight <= 0.0:
            raise CumulativeReplayError("cumulative replay sample weight is invalid")
        identity = {
            "contract": "cumulative-mcts-replay-record-identity-v1",
            "source_replay_records": [list(value) for value in source_links],
            "observation_fingerprint": observation_sha,
            "root_id": root_id,
        }
        excluded = {
            "contract", "replay_record_id", "record_fingerprint", "sample_weight", "split",
            "source_native_backup_ledger_sha256",
        }
        core = {key: value for key, value in source.items() if key not in excluded}
        core.update({
            "contract": MCTS_RL_REPLAY_RECORD_CONTRACT,
            "replay_record_id": _sha(identity),
            "source_replay_records": [list(value) for value in source_links],
            "source_observation_fingerprint": observation_sha,
            "source_observation_count_for_root": root_counts[root_id],
            "sample_weight": weight,
            "split": "VALIDATION" if scaffold_id in validation else "TRAIN",
            "rl_replay_eligible": True,
        })
        output_records.append({**core, "record_fingerprint": _sha(core)})

    train = [value for value in output_records if value["split"] == "TRAIN"]
    valid = [value for value in output_records if value["split"] == "VALIDATION"]
    train_scaffolds = {str(value["scaffold_id"]) for value in train}
    valid_scaffolds = {str(value["scaffold_id"]) for value in valid}
    if not train or not valid or train_scaffolds & valid_scaffolds:
        raise CumulativeReplayError("cumulative scaffold split is empty or leaks identity")
    if abs(sum(float(value["sample_weight"]) for value in output_records) / total_count - 1.0) > 1e-10:
        raise CumulativeReplayError("cumulative sample weights do not have unit mean")

    values = [float(value["value_target"]) for value in output_records]
    core = {
        "contract": MCTS_RL_REPLAY_DATASET_CONTRACT,
        "target_id": target_id,
        "source_native_backup_ledger_sha256": _sha(sorted(ledger_digests)),
        "source_native_backup_ledger_sha256s": sorted(ledger_digests),
        "source_replay_dataset_sha256s": sorted(digests),
        "source_replay_dataset_count": len(digests),
        "source_record_count_before_exact_deduplication": source_record_count,
        "exact_duplicate_record_count": source_record_count - total_count,
        "unique_root_count": unique_root_count,
        "root_balanced_sample_weighting": True,
        "source_artifact_sha256": dict(sorted(source_artifacts.items())),
        "config": dict(config),
        "config_fingerprint": config_fingerprint,
        "records": output_records,
        "rl_replay_record_count": total_count,
        "policy_supervision_record_count": total_count,
        "value_supervision_record_count": total_count,
        "train_record_count": len(train),
        "validation_record_count": len(valid),
        "train_scaffold_count": len(train_scaffolds),
        "validation_scaffold_count": len(valid_scaffolds),
        "scaffold_group_split_verified": True,
        "native_terminal_tree_backup_count": native_backup_total,
        "value_target_minimum": min(values),
        "value_target_median": statistics.median(values),
        "value_target_maximum": max(values),
        "replay_status": "COMPLETE",
        "cumulative_replay_status": CUMULATIVE_REPLAY_STATUS,
        "production_mcts_eligible": True,
        "production_rl_training_eligible": True,
    }
    return {**core, "dataset_fingerprint": _sha(core)}
