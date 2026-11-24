#!/usr/bin/env bash
# FoldBindRL_next Stage 10AV: assemble audited MCTS policy/value replay records.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/108_initialize_mcts_rl_replay_dataset.log"
    local payload="${log_root}/foldbindrl_stage10av_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AV_STATUS=FAIL\nRC=1081\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1081
    fi
    if [ ! -f "$project/src/foldbindrl/mcts/native_terminal_backup.py" ] \
            || [ ! -f "$project/src/foldbindrl/model/packing_aware_policy_value.py" ]; then
        printf 'STAGE_10AV_STATUS=FAIL\nRC=1082\nREASON=STAGE_73_OR_107_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 1082
    fi
    if [ -e "$payload" ]; then
        printf 'STAGE_10AV_STATUS=FAIL\nRC=1083\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 1083
    fi
    mkdir -p "$payload/src/foldbindrl/training" "$payload/scripts/data" \
        "$payload/tests/unit/training" "$payload/docs/architecture" \
        "$project/src/foldbindrl/training" "$project/scripts/data" \
        "$project/tests/unit/training" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 1083

    cat >"$payload/src/foldbindrl/training/mcts_rl_replay.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/cache_mcts_rl_replay_dataset.py" <<'PY'
#!/usr/bin/env python3
"""Reconstruct root inputs and cache MCTS policy/value replay supervision."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.native_terminal_backup import NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples
from foldbindrl.training.mcts_rl_replay import (
    MCTS_RL_REPLAY_DATASET_CONTRACT,
    MCTSRLReplayConfig,
    MCTSRLReplayError,
    build_mcts_rl_replay_dataset,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_rl_replay_datasets"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise MCTSRLReplayError("content-addressed MCTS RL replay collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--native-backup-ledger", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--expected-record-count", required=True, type=int)
    parser.add_argument("--validation-scaffold-fraction", type=float, default=0.20)
    parser.add_argument("--seed", type=int, default=20260811)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        ledger_path, ledger = load_content_addressed(
            args.native_backup_ledger, NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
        )
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        sample_inventory = {}
        for sample in samples:
            root_id = str(sample.base.root_id)
            effective = sample.base.encoded.state_action_mask & sample.packing_action_mask
            effective = effective & sample.base.encoded.binder_valid_mask[:, None]
            legal_actions = {
                (int(position), "ACDEFGHIKLMNPQRSTVWY"[int(column)])
                for position, column in zip(*effective.nonzero(), strict=True)
            }
            if root_id in sample_inventory or not legal_actions:
                raise MCTSRLReplayError("tensorized root identity is duplicated or has no legal action")
            sample_inventory[root_id] = {
                "context_id": str(sample.base.context_id),
                "scaffold_id": str(sample.base.scaffold_id),
                "pose_id": str(sample.base.pose_id),
                "input_fingerprint": str(sample.base.encoded.input_fingerprint),
                "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
                "sequence_length": int(sample.base.encoded.binder_features.shape[0]),
                "legal_actions": legal_actions,
            }
        paths = {
            "generalized_contexts": args.context_artifact.resolve(),
            "verified_contexts": args.verified_context_artifact.resolve(),
            "packing_roots": args.packing_root_artifact.resolve(),
            "packing_features": args.packing_feature_artifact.resolve(),
            "interaction_field": args.field_artifact.resolve(),
        }
        if any(not value.is_file() or len(value.stem) != 64 for value in paths.values()):
            raise MCTSRLReplayError("one or more replay source artifacts are missing")
        config = MCTSRLReplayConfig(
            seed=args.seed,
            validation_scaffold_fraction=args.validation_scaffold_fraction,
        )
        document = build_mcts_rl_replay_dataset(
            ledger=ledger,
            ledger_sha256=ledger_path.stem,
            sample_inventory=sample_inventory,
            source_artifact_sha256={key: value.stem for key, value in paths.items()},
            config=config,
        )
        if document["rl_replay_record_count"] != args.expected_record_count:
            raise MCTSRLReplayError("RL replay record count differs from expectation")
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": document["target_id"],
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "dataset_fingerprint": document["dataset_fingerprint"],
            "native_terminal_tree_backup_count": document["native_terminal_tree_backup_count"],
            "rl_replay_record_count": document["rl_replay_record_count"],
            "policy_supervision_record_count": document["policy_supervision_record_count"],
            "value_supervision_record_count": document["value_supervision_record_count"],
            "train_record_count": document["train_record_count"],
            "validation_record_count": document["validation_record_count"],
            "train_scaffold_count": document["train_scaffold_count"],
            "validation_scaffold_count": document["validation_scaffold_count"],
            "scaffold_group_split_verified": document["scaffold_group_split_verified"],
            "value_target_minimum": document["value_target_minimum"],
            "value_target_median": document["value_target_median"],
            "value_target_maximum": document["value_target_maximum"],
            "replay_status": document["replay_status"],
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (MCTSRLReplayError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/training/test_mcts_rl_replay.py" <<'PY'
from foldbindrl.training.mcts_rl_replay import (
    MCTSRLReplayConfig,
    build_mcts_rl_replay_dataset,
)


def _commit(root, task, search, value, status, backup):
    return {
        "root_id": root, "task_id": task, "search_id": search,
        "terminal_status": status,
        "native_backup_receipt": {"target_value": value, "backup_id": backup},
    }


def _update(root, task, search, position, amino_acid):
    return {
        "root_id": root, "task_id": task, "search_id": search,
        "policy_supervision_eligible": True, "native_terminal_backup_count": 1,
        "backed_up_root_policy_target": [{
            "position": position, "amino_acid": amino_acid,
            "visit_count": 5, "visit_probability": 1.0,
            "mean_value": 0.25, "native_terminal_visit_increment": 1,
        }],
    }


def test_replay_binds_policy_value_and_scaffold_group_split():
    roots = ["1" * 64, "2" * 64]
    tasks = ["3" * 64, "4" * 64]
    searches = ["5" * 64, "6" * 64]
    ledger = {
        "contract": "mcts-native-terminal-backup-ledger-v1", "target_id": "target",
        "exactly_once_backup_status": "COMPLETE",
        "native_terminal_search_path_backup_status": "COMPLETE",
        "production_mcts_eligible": True, "native_terminal_tree_backup_count": 2,
        "policy_supervision_record_count": 2, "rl_replay_record_count": 0,
        "search_result_updates": [
            _update(roots[0], tasks[0], searches[0], 0, "C"),
            _update(roots[1], tasks[1], searches[1], 1, "D"),
        ],
        "receipts": [
            _commit(roots[0], tasks[0], searches[0], -1.0, "FAIL_MONOMER_GATE", "7" * 64),
            _commit(roots[1], tasks[1], searches[1], 0.5, "PASS_REWARD_READY", "8" * 64),
        ],
    }
    inventory = {
        roots[0]: {
            "context_id": "9" * 64, "scaffold_id": "HHH_A", "pose_id": "a" * 64,
            "input_fingerprint": "b" * 64, "packing_feature_fingerprint": "c" * 64,
            "sequence_length": 4, "legal_actions": {(0, "C")},
        },
        roots[1]: {
            "context_id": "d" * 64, "scaffold_id": "HHH_B", "pose_id": "e" * 64,
            "input_fingerprint": "f" * 64, "packing_feature_fingerprint": "0" * 64,
            "sequence_length": 4, "legal_actions": {(1, "D")},
        },
    }
    result = build_mcts_rl_replay_dataset(
        ledger=ledger, ledger_sha256="a" * 64, sample_inventory=inventory,
        source_artifact_sha256={"source": "b" * 64}, config=MCTSRLReplayConfig(),
    )
    assert result["rl_replay_record_count"] == 2
    assert result["policy_supervision_record_count"] == 2
    assert result["value_supervision_record_count"] == 2
    assert result["train_record_count"] == 1
    assert result["validation_record_count"] == 1
    assert result["scaffold_group_split_verified"] is True
    assert {value["value_target"] for value in result["records"]} == {-1.0, 0.5}
PY

    cat >"$payload/docs/architecture/mcts_rl_replay_dataset.md" <<'MD'
# MCTS policy/value replay dataset

Stage 10AV creates one replay record per root search that received at least one
native terminal backup. A record binds the reconstructed packing-aware root
input, the post-backup root child visit distribution, and the mean native
terminal value observed for that root.

The policy label is sparse over the Lx20 mutation action space and is checked
against the topology-and-packing legal action mask. The value label remains in
[-1, 1]. Records are split by scaffold identity, never by individual root, so
the same scaffold cannot leak into both training and validation sets.

This artifact makes joint policy/value training eligible. It does not itself
change neural weights; GPU3 checkpoint training and post-training evaluation
remain separate, auditable stages.
MD

    install -m 0644 "$payload/src/foldbindrl/training/mcts_rl_replay.py" \
        "$project/src/foldbindrl/training/mcts_rl_replay.py" >>"$log_file" 2>&1 || return 1084
    install -m 0750 "$payload/scripts/data/cache_mcts_rl_replay_dataset.py" \
        "$project/scripts/data/cache_mcts_rl_replay_dataset.py" >>"$log_file" 2>&1 || return 1084
    install -m 0644 "$payload/tests/unit/training/test_mcts_rl_replay.py" \
        "$project/tests/unit/training/test_mcts_rl_replay.py" >>"$log_file" 2>&1 || return 1084
    install -m 0644 "$payload/docs/architecture/mcts_rl_replay_dataset.md" \
        "$project/docs/architecture/mcts_rl_replay_dataset.md" >>"$log_file" 2>&1 || return 1084
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        tail -n 160 "$log_file"
        printf 'STAGE_10AV_STATUS=FAIL\nRC=1085\nTEST_RC=%s\nREASON=MCTS_RL_REPLAY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 1085
    fi
    printf '%s\n' \
        'STAGE_10AV_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'ROOT_STATE_RECONSTRUCTION_READY=true' \
        'POST_BACKUP_VISIT_POLICY_TARGET_READY=true' \
        'NATIVE_TERMINAL_VALUE_TARGET_READY=true' \
        'SCAFFOLD_GROUPED_TRAIN_VALIDATION_SPLIT_READY=true' \
        'REAL_35_REPLAY_RECORD_BUILD_PENDING=true' \
        'GPU3_JOINT_POLICY_VALUE_TRAINING_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=42' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=true' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
