#!/usr/bin/env bash
# FoldBindRL_next Stage 10BB: cumulative, scaffold-safe replay across learning cycles.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/116_initialize_cumulative_cross_generation_replay.log"
    local payload="${log_root}/stage10bb_payload.116.$$"
    local backup_root="${log_root}/stage10bb_backup.116.$$"
    local patcher="${log_root}/stage10bb_patch.116.$$.py"
    local patch_rc=0 test_rc=0

    mkdir -p "$log_root" "$payload/src/foldbindrl/training" \
        "$payload/scripts/data" "$payload/tests/unit/training" \
        "$payload/docs/architecture" "$backup_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10BB_STATUS=FAIL\nRC=1161\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1161
    fi
    for required in \
        src/foldbindrl/training/mcts_rl_replay.py \
        scripts/data/cache_mcts_rl_replay_dataset.py \
        scripts/run/run_production_learning_cycle.py \
        scripts/run/train_mcts_policy_value_gpu3_retry.py; do
        if [ ! -f "$project/$required" ]; then
            printf 'STAGE_10BB_STATUS=FAIL\nRC=1162\nREASON=STAGE_108_112_114_PREREQUISITE_MISSING\nMISSING=%s\nLOG=%s\n' \
                "$required" "$log_file"
            return 1162
        fi
    done

    cat >"$payload/src/foldbindrl/training/cumulative_replay.py" <<'PY'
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
PY

    cat >"$payload/scripts/data/cache_cumulative_mcts_rl_replay_dataset.py" <<'PY'
#!/usr/bin/env python3
"""Cache a root-balanced cumulative replay dataset from completed cycle replays."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.training.cumulative_replay import (
    CumulativeReplayError,
    build_cumulative_replay_dataset,
)
from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "cumulative_mcts_rl_replay_datasets"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise CumulativeReplayError("content-addressed cumulative replay collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--replay-dataset", required=True, type=Path, action="append")
    parser.add_argument("--minimum-source-count", type=int, default=2)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        resolved = sorted({value.resolve() for value in args.replay_dataset})
        if len(resolved) < args.minimum_source_count or args.minimum_source_count < 2:
            raise CumulativeReplayError("not enough distinct source replay datasets")
        datasets = []
        for path in resolved:
            loaded_path, document = load_content_addressed(
                path, MCTS_RL_REPLAY_DATASET_CONTRACT,
            )
            datasets.append((loaded_path.stem, document))
        cumulative = build_cumulative_replay_dataset(datasets=datasets)
        output = digest = None
        roundtrip = False
        if args.write:
            output, digest, roundtrip = _write(args.project_root, cumulative)
        print(json.dumps({
            "status": "PASS",
            "target_id": cumulative["target_id"],
            "artifact_sha256": digest,
            "cache_path": str(output) if output else None,
            "dataset_fingerprint": cumulative["dataset_fingerprint"],
            "source_replay_dataset_count": cumulative["source_replay_dataset_count"],
            "source_record_count_before_exact_deduplication": cumulative[
                "source_record_count_before_exact_deduplication"
            ],
            "exact_duplicate_record_count": cumulative["exact_duplicate_record_count"],
            "unique_root_count": cumulative["unique_root_count"],
            "native_terminal_tree_backup_count": cumulative["native_terminal_tree_backup_count"],
            "rl_replay_record_count": cumulative["rl_replay_record_count"],
            "policy_supervision_record_count": cumulative["policy_supervision_record_count"],
            "value_supervision_record_count": cumulative["value_supervision_record_count"],
            "train_record_count": cumulative["train_record_count"],
            "validation_record_count": cumulative["validation_record_count"],
            "train_scaffold_count": cumulative["train_scaffold_count"],
            "validation_scaffold_count": cumulative["validation_scaffold_count"],
            "root_balanced_sample_weighting": cumulative["root_balanced_sample_weighting"],
            "scaffold_group_split_verified": cumulative["scaffold_group_split_verified"],
            "cumulative_replay_status": cumulative["cumulative_replay_status"],
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (CumulativeReplayError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/training/test_cumulative_replay.py" <<'PY'
from foldbindrl.training.cumulative_replay import build_cumulative_replay_dataset


def _record(root, scaffold, policy_fingerprint, value, record_id):
    return {
        "contract": "mcts-packing-policy-value-replay-record-v1",
        "replay_record_id": record_id,
        "record_fingerprint": record_id,
        "root_id": root,
        "task_id": "t",
        "search_id": "s",
        "context_id": root,
        "scaffold_id": scaffold,
        "pose_id": "p",
        "input_fingerprint": "i" * 64,
        "packing_feature_fingerprint": "f" * 64,
        "policy_target_fingerprint": policy_fingerprint,
        "policy_target": [{
            "position": 0, "amino_acid": "A", "amino_acid_index": 0,
            "visit_count": 1, "visit_probability": 1.0, "mean_value": value,
            "native_terminal_visit_increment": 1,
        }],
        "policy_target_shape": [1, 20],
        "policy_target_nonzero_count": 1,
        "policy_target_source": "POST_NATIVE_TERMINAL_BACKUP_ROOT_VISIT_DISTRIBUTION",
        "value_target": value,
        "value_target_source": "MEAN_NATIVE_TERMINAL_VALUE_PER_SEARCH_ROOT",
        "native_terminal_evidence_count": 1,
        "native_backup_ids": [record_id],
        "terminal_status_counts": {"PASS_REWARD_READY": 1},
        "sequence_length": 1,
        "sample_weight": 1.0,
        "split": "TRAIN",
        "rl_replay_eligible": True,
    }


def _dataset(rows, ledger):
    config = {
        "seed": 20260811, "validation_scaffold_fraction": 0.2,
        "batch_size": 8, "epoch_count": 100, "learning_rate": 1e-4,
        "weight_decay": 1e-4, "gradient_clip_norm": 1.0,
        "policy_loss_weight": 1.0, "value_loss_weight": 1.0,
        "policy_loss": "MCTS_VISIT_DISTRIBUTION_CROSS_ENTROPY",
        "value_loss": "SMOOTH_L1",
    }
    return {
        "contract": "mcts-packing-policy-value-replay-dataset-v1",
        "target_id": "T", "source_native_backup_ledger_sha256": ledger,
        "source_artifact_sha256": {"context": "a" * 64},
        "config": config, "config_fingerprint": "c" * 64,
        "records": rows, "rl_replay_record_count": len(rows),
        "native_terminal_tree_backup_count": len(rows),
        "replay_status": "COMPLETE", "production_rl_training_eligible": True,
    }


def test_cumulative_replay_keeps_distinct_targets_and_root_balances_weights():
    r1a = _record("1" * 64, "S1", "a" * 64, -1.0, "1" * 64)
    r1b = _record("1" * 64, "S1", "b" * 64, -0.5, "2" * 64)
    r2 = _record("2" * 64, "S2", "c" * 64, 0.2, "3" * 64)
    result = build_cumulative_replay_dataset(datasets=[
        ("d" * 64, _dataset([r1a, r2], "e" * 64)),
        ("f" * 64, _dataset([r1b, r2], "0" * 64)),
    ])
    assert result["source_record_count_before_exact_deduplication"] == 4
    assert result["exact_duplicate_record_count"] == 1
    assert result["rl_replay_record_count"] == 3
    assert result["unique_root_count"] == 2
    weights = [row["sample_weight"] for row in result["records"]]
    assert abs(sum(weights) / len(weights) - 1.0) < 1e-12
    train_scaffolds = {row["scaffold_id"] for row in result["records"] if row["split"] == "TRAIN"}
    valid_scaffolds = {row["scaffold_id"] for row in result["records"] if row["split"] == "VALIDATION"}
    assert train_scaffolds and valid_scaffolds and not train_scaffolds & valid_scaffolds
PY

    cat >"$payload/docs/architecture/cumulative_cross_generation_replay.md" <<'MD'
# Cumulative cross-generation replay

When a structurally complete cycle fails model promotion, its terminal evaluations and
exactly-once backups remain valid evidence. Discarding that replay and training only on
the next small cycle causes unstable seven-record validation splits and repeated local
optima.

Stage 10BB collects the current cycle replay plus every prior cycle whose Stage 16
completed. Exact duplicate observations are removed. Distinct MCTS visit distributions
or terminal values for the same packing root are retained as separate Monte Carlo
observations. All observations from a scaffold remain in one split. Per-observation
weights are normalized so every root contributes equal total weight and the global mean
weight remains one.

The source backup ledgers and replay digests remain embedded in the cumulative artifact.
No terminal value, policy target, reward threshold or promotion threshold is fabricated
or relaxed. The current failed cycle is resumed only at the newly inserted cumulative
replay stage and Stage 17.
MD

    cat >"$patcher" <<'PY'
from pathlib import Path
import shutil
import sys

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()
path = project / "scripts/run/run_production_learning_cycle.py"
text = path.read_text(encoding="utf-8")
marker = '16b_cumulative_rl_replay'
if marker not in text:
    old = '''        replay_path = require_path(replay["cache_path"], "RL replay dataset")
        trained = runner.run("17_gpu3_policy_value_training", _command(
'''
    new = '''        replay_path = require_path(replay["cache_path"], "RL replay dataset")

        source_replay_paths = {replay_path.resolve()}
        for prior_state_path in sorted(cycle_root.parent.glob("*/state.json")):
            if prior_state_path.resolve() == state_path.resolve():
                continue
            try:
                prior_state = read_object(prior_state_path, "prior learning-cycle state")
            except ProductionLearningCycleError:
                continue
            prior_step = prior_state.get("steps", {}).get("16_rl_replay", {})
            prior_result = prior_step.get("result") if prior_step.get("status") == "PASS" else None
            if isinstance(prior_result, dict):
                prior_cache = Path(str(prior_result.get("cache_path", ""))).resolve()
                if prior_cache.is_file():
                    source_replay_paths.add(prior_cache)
        if len(source_replay_paths) < 2:
            raise ProductionLearningCycleBlocked(
                "fewer than two completed cycle replays are available for cumulative training"
            )
        cumulative_command = list(_command(
            python, project, "scripts/data/cache_cumulative_mcts_rl_replay_dataset.py",
            "--project-root", project, "--minimum-source-count", 2, "--write",
        ))
        for source_replay_path in sorted(source_replay_paths):
            cumulative_command.extend(("--replay-dataset", str(source_replay_path)))
        replay = runner.run("16b_cumulative_rl_replay", cumulative_command)
        replay_path = require_path(replay["cache_path"], "cumulative RL replay dataset")

        trained = runner.run("17_gpu3_policy_value_training", _command(
'''
    if text.count(old) != 1:
        raise RuntimeError("Stage 112 replay-to-training boundary is not uniquely recognized")
    shutil.copy2(path, backup / path.name)
    path.write_text(text.replace(old, new), encoding="utf-8", newline="\n")
PY

    "$python_bin" "$patcher" "$project" "$backup_root" >>"$log_file" 2>&1 || patch_rc=$?
    rm -f "$patcher" >>"$log_file" 2>&1
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10BB_STATUS=FAIL\nRC=1163\nPATCH_RC=%s\nREASON=STAGE_112_REPLAY_BOUNDARY_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 1163
    fi

    install -m 0644 "$payload/src/foldbindrl/training/cumulative_replay.py" \
        "$project/src/foldbindrl/training/cumulative_replay.py" >>"$log_file" 2>&1 || return 1164
    install -m 0750 "$payload/scripts/data/cache_cumulative_mcts_rl_replay_dataset.py" \
        "$project/scripts/data/cache_cumulative_mcts_rl_replay_dataset.py" >>"$log_file" 2>&1 || return 1164
    install -m 0644 "$payload/tests/unit/training/test_cumulative_replay.py" \
        "$project/tests/unit/training/test_cumulative_replay.py" >>"$log_file" 2>&1 || return 1164
    install -m 0644 "$payload/docs/architecture/cumulative_cross_generation_replay.md" \
        "$project/docs/architecture/cumulative_cross_generation_replay.md" >>"$log_file" 2>&1 || return 1164

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$project/tests/unit/training/test_cumulative_replay.py" \
        "$project/tests/unit/training/test_validation_safe_retry.py" \
        "$project/tests/unit/orchestration/test_production_learning_cycle.py" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10BB_STATUS=FAIL\nRC=1165\nTEST_RC=%s\nREASON=CUMULATIVE_REPLAY_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 1165
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    printf '%s\n' \
        'STAGE_10BB_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'CROSS_GENERATION_REPLAY_DISCOVERY_READY=true' \
        'DISTINCT_MONTE_CARLO_OBSERVATIONS_PRESERVED=true' \
        'EXACT_DUPLICATE_REPLAY_REMOVAL_READY=true' \
        'ROOT_BALANCED_SAMPLE_WEIGHTING_READY=true' \
        'SCAFFOLD_GROUP_SPLIT_PRESERVED=true' \
        'REWARD_AND_PROMOTION_THRESHOLDS_UNCHANGED=true' \
        'FAILED_CYCLE_TERMINAL_TRUTH_REUSED=true' \
        'EXPLORE01_RESUME_FROM_STAGE16B_READY=true' \
        'TEST_RC=0' "BACKUP=$backup_root" "LOG=$log_file"
}

main "$@"
exit $?
