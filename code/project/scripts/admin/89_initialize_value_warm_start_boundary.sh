#!/usr/bin/env bash
# FoldBindRL_next Stage 10AH: value-only warm-start dataset and training boundary.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/89_initialize_value_warm_start_boundary.log"
    local payload="${log_root}/foldbindrl_stage10ah_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    printf '[INFO] project=%s\n[INFO] python=%s\n' "$project" "$python_bin" >>"$log_file"
    date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ' >>"$log_file"
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AH_STATUS=FAIL\nRC=891\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"; return 891
    fi
    if [ ! -f "$project/src/foldbindrl/terminal/terminal_truth_ledger.py" ] || \
       [ ! -f "$project/src/foldbindrl/model/packing_aware_policy_value.py" ]; then
        printf 'STAGE_10AH_STATUS=FAIL\nRC=892\nREASON=TERMINAL_LEDGER_OR_PACKING_NETWORK_MISSING\nLOG=%s\n' "$log_file"; return 892
    fi
    mkdir -p "$project/src/foldbindrl/training" "$project/scripts/data" \
        "$project/scripts/run" "$project/tests/unit/training" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 893
    [ ! -e "$payload" ] || { printf 'STAGE_10AH_STATUS=FAIL\nRC=893\nREASON=PAYLOAD_COLLISION\nLOG=%s\n' "$log_file"; return 893; }
    mkdir -p "$payload/src/foldbindrl/training" "$payload/scripts/data" \
        "$payload/scripts/run" "$payload/tests/unit/training" "$payload/docs/architecture"

    cat >"$payload/src/foldbindrl/training/value_warm_start.py" <<'PY'
"""Value-only warm start while policy residuals remain exactly zero and frozen."""

from __future__ import annotations

import hashlib
from dataclasses import asdict, dataclass
from typing import Any

from torch import nn

from foldbindrl.context.generalized_multi_scaffold import canonical


VALUE_WARM_START_DATASET_CONTRACT = "packing-aware-value-warm-start-dataset-v1"


class ValueWarmStartError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class ValueWarmStartConfig:
    seed: int = 20260811
    validation_scaffold_fraction: float = 0.20
    learning_rate: float = 2e-4
    weight_decay: float = 1e-4
    batch_size: int = 8
    epoch_count: int = 50
    gradient_clip_norm: float = 1.0
    loss: str = "CLASS_BALANCED_SMOOTH_L1"
    policy_source: str = "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR"

    def validate(self) -> None:
        if self.seed < 0 or not 0.0 < self.validation_scaffold_fraction < 0.5 \
                or min(self.learning_rate, self.weight_decay, self.gradient_clip_norm) <= 0.0 \
                or min(self.batch_size, self.epoch_count) < 1:
            raise ValueWarmStartError("value warm-start configuration is invalid")
        if self.loss != "CLASS_BALANCED_SMOOTH_L1" \
                or self.policy_source != "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR":
            raise ValueWarmStartError("value warm-start semantics differ")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return hashlib.sha256(canonical({
            "contract": "value-warm-start-config-v1", **asdict(self),
        })).hexdigest()


def zero_and_freeze_policy_residuals(model: nn.Module) -> tuple[str, ...]:
    try:
        modules = (
            model.geometry_network.policy_delta,
            model.packing_action_encoder,
            model.packing_action_head,
        )
    except AttributeError as error:
        raise ValueWarmStartError("packing-aware network policy modules are missing") from error
    frozen = []
    for module in modules:
        for parameter in module.parameters():
            nn.init.zeros_(parameter)
            parameter.requires_grad_(False)
    for name, parameter in model.named_parameters():
        if not parameter.requires_grad:
            frozen.append(name)
    if not frozen or not any(parameter.requires_grad for parameter in model.parameters()):
        raise ValueWarmStartError("policy freeze left an invalid trainable parameter inventory")
    return tuple(sorted(frozen))


def policy_residuals_are_exactly_zero(model: nn.Module) -> bool:
    modules = (
        model.geometry_network.policy_delta,
        model.packing_action_encoder,
        model.packing_action_head,
    )
    return all(
        not parameter.requires_grad and bool((parameter.detach() == 0).all().item())
        for module in modules for parameter in module.parameters()
    )
PY

    cat >"$payload/scripts/data/cache_value_warm_start_dataset.py" <<'PY'
#!/usr/bin/env python3
"""Bind terminal truth labels to packing-aware root inputs with scaffold-group split."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from collections import defaultdict
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.training.value_warm_start import (
    VALUE_WARM_START_DATASET_CONTRACT, ValueWarmStartConfig, ValueWarmStartError,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "value_warm_start_datasets"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ValueWarmStartError("content-addressed value dataset collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--terminal-truth-ledger", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--expected-record-count", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        ledger_path, ledger = load_content_addressed(
            args.terminal_truth_ledger, "terminal-truth-value-label-ledger-v1",
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        features_path, features = load_content_addressed(
            args.packing_feature_artifact, "packing-policy-value-feature-collection-v1",
        )
        if roots.get("verified_context_artifact_sha256") != verified_path.stem \
                or features.get("verified_context_artifact_sha256") != verified_path.stem \
                or features.get("packing_seed_root_artifact_sha256") != roots_path.stem:
            raise ValueWarmStartError("packing input provenance differs")
        if len({value.get("target_id") for value in (ledger, roots, verified, features)}) != 1:
            raise ValueWarmStartError("value dataset source targets differ")
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        feature_by_id = {str(value["root_id"]): value for value in features["records"]}
        labels = ledger.get("labels")
        if not isinstance(labels, list) or len(labels) != int(ledger.get("terminal_truth_record_count", -1)):
            raise ValueWarmStartError("terminal truth label inventory differs")
        if args.expected_record_count > 0 and len(labels) != args.expected_record_count:
            raise ValueWarmStartError("value label count differs from expectation")
        if {str(value["root_id"]) for value in labels} != set(root_by_id) \
                or set(feature_by_id) != set(root_by_id):
            raise ValueWarmStartError("label, root, and feature inventories differ")
        records = []
        grouped = defaultdict(list)
        for label in labels:
            root_id = str(label["root_id"]); root = root_by_id[root_id]
            if label["context_id"] != root["context_id"] \
                    or label["sequence"] != root["sequence"]:
                raise ValueWarmStartError("terminal label differs from packing root")
            record = {
                "root_id": root_id, "label_id": label["label_id"],
                "context_id": root["context_id"], "scaffold_id": root["scaffold_id"],
                "sequence": root["sequence"], "terminal_status": label["terminal_status"],
                "value_target": float(label["value_target"]),
                "packing_feature_fingerprint": feature_by_id[root_id]["dynamic_feature_fingerprint"],
            }
            records.append(record); grouped[str(root["scaffold_id"])].append(record)
        config = ValueWarmStartConfig(); config.validate()
        scaffolds = sorted(grouped, key=lambda value: hashlib.sha256(value.encode()).hexdigest())
        validation_count = max(1, round(len(scaffolds) * config.validation_scaffold_fraction))
        positive_scaffolds = [
            value for value in scaffolds
            if any(row["terminal_status"] == "PASS_REWARD_READY" for row in grouped[value])
        ]
        validation = []
        if len(positive_scaffolds) >= 2:
            validation.append(positive_scaffolds[0])
        for scaffold in scaffolds:
            if len(validation) >= validation_count:
                break
            if scaffold not in validation:
                validation.append(scaffold)
        if len(validation) == len(scaffolds):
            validation.pop()
        validation_set = set(validation)
        for record in records:
            record["split"] = "VALIDATION" if record["scaffold_id"] in validation_set else "TRAIN"
        records.sort(key=lambda value: (value["split"], value["root_id"]))
        train = [value for value in records if value["split"] == "TRAIN"]
        valid = [value for value in records if value["split"] == "VALIDATION"]
        if not train or not valid or set(value["scaffold_id"] for value in train) & validation_set:
            raise ValueWarmStartError("scaffold-group split is invalid")
        document = {
            "contract": VALUE_WARM_START_DATASET_CONTRACT,
            "target_id": ledger["target_id"],
            "source_terminal_truth_ledger_sha256": ledger_path.stem,
            "source_packing_root_artifact_sha256": roots_path.stem,
            "source_verified_context_artifact_sha256": verified_path.stem,
            "source_packing_feature_artifact_sha256": features_path.stem,
            "config": {name: getattr(config, name) for name in config.__dataclass_fields__},
            "config_fingerprint": config.fingerprint,
            "record_count": len(records), "training_record_count": len(train),
            "validation_record_count": len(valid),
            "training_scaffold_count": len({value["scaffold_id"] for value in train}),
            "validation_scaffold_count": len(validation_set),
            "continuous_label_count": sum(value["terminal_status"] == "PASS_REWARD_READY" for value in records),
            "negative_label_count": sum(value["value_target"] == -1.0 for value in records),
            "records": records, "value_target_present": True, "policy_target_present": False,
            "split_semantics": "SCAFFOLD_GROUP_HOLDOUT_NO_ROOT_LEAKAGE",
            "training_readiness": "VALUE_WARM_START_DATASET_READY",
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None; roundtrip = False
        if args.write: cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "target_id": document["target_id"],
            "record_count": len(records), "training_record_count": len(train),
            "validation_record_count": len(valid),
            "training_scaffold_count": document["training_scaffold_count"],
            "validation_scaffold_count": document["validation_scaffold_count"],
            "continuous_label_count": document["continuous_label_count"],
            "negative_label_count": document["negative_label_count"],
            "value_target_present": True, "policy_target_present": False,
            "training_readiness": "VALUE_WARM_START_DATASET_READY",
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "artifact_sha256": artifact_sha, "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (ValueWarmStartError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/scripts/run/train_value_warm_start.py" <<'PY'
#!/usr/bin/env python3
"""GPU value-only warm start; neural policy residuals remain zero and frozen."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import random
import sys
from pathlib import Path

import torch
import torch.nn.functional as F

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork, collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.value_warm_start import (
    VALUE_WARM_START_DATASET_CONTRACT, ValueWarmStartError,
    policy_residuals_are_exactly_zero, zero_and_freeze_policy_residuals,
)


def _state_fingerprint(model):
    digest = hashlib.sha256()
    for name, tensor in sorted(model.state_dict().items()):
        digest.update(name.encode()); digest.update(tensor.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--dataset", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--epochs", type=int, default=50)
    parser.add_argument("--batch-size", type=int, default=8)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise ValueWarmStartError("exactly one requested physical GPU must be visible")
        dataset_path, dataset = load_content_addressed(args.dataset, VALUE_WARM_START_DATASET_CONTRACT)
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {value.base.root_id: value for value in samples}
        if set(sample_by_root) != {str(value["root_id"]) for value in dataset["records"]}:
            raise ValueWarmStartError("tensorized samples and value labels differ")
        seed = int(dataset["config"]["seed"]); random.seed(seed); torch.manual_seed(seed)
        torch.cuda.manual_seed_all(seed); device = torch.device("cuda:0")
        model = PackingAwarePolicyValueNetwork().to(device)
        frozen = zero_and_freeze_policy_residuals(model)
        trainable = [value for value in model.parameters() if value.requires_grad]
        optimizer = torch.optim.AdamW(
            trainable, lr=float(dataset["config"]["learning_rate"]),
            weight_decay=float(dataset["config"]["weight_decay"]),
        )
        records_by_split = {
            split: [value for value in dataset["records"] if value["split"] == split]
            for split in ("TRAIN", "VALIDATION")
        }
        negative = sum(value["value_target"] == -1.0 for value in records_by_split["TRAIN"])
        positive = len(records_by_split["TRAIN"]) - negative
        weights = {-1.0: len(records_by_split["TRAIN"]) / max(1, 2 * negative),
                   1.0: len(records_by_split["TRAIN"]) / max(1, 2 * positive)}
        batch_size = args.batch_size; history = []
        for epoch in range(args.epochs):
            model.train(); rows = list(records_by_split["TRAIN"])
            random.Random(seed + epoch).shuffle(rows); losses = []
            for start in range(0, len(rows), batch_size):
                batch_rows = rows[start:start + batch_size]
                batch = collate_packing_policy_value_inputs(
                    [sample_by_root[value["root_id"]] for value in batch_rows]
                ).to(device)
                target = torch.tensor([value["value_target"] for value in batch_rows], device=device)
                sample_weight = torch.tensor([
                    weights[-1.0] if value["value_target"] == -1.0 else weights[1.0]
                    for value in batch_rows
                ], device=device)
                prediction = model(batch)["value"]
                loss = (F.smooth_l1_loss(prediction, target, reduction="none") * sample_weight).mean()
                optimizer.zero_grad(set_to_none=True); loss.backward()
                torch.nn.utils.clip_grad_norm_(trainable, 1.0); optimizer.step()
                losses.append(float(loss.detach().cpu()))
            history.append(sum(losses) / len(losses))
        model.eval(); validation_errors = []
        with torch.no_grad():
            for start in range(0, len(records_by_split["VALIDATION"]), batch_size):
                rows = records_by_split["VALIDATION"][start:start + batch_size]
                batch = collate_packing_policy_value_inputs(
                    [sample_by_root[value["root_id"]] for value in rows]
                ).to(device)
                prediction = model(batch)["value"].cpu().tolist()
                validation_errors.extend(abs(float(pred) - float(row["value_target"])) for pred, row in zip(prediction, rows, strict=True))
        if not policy_residuals_are_exactly_zero(model):
            raise ValueWarmStartError("policy residual changed during value-only training")
        metadata = {
            "contract": "packing-aware-value-warm-start-checkpoint-v1",
            "target_id": dataset["target_id"], "source_dataset_sha256": dataset_path.stem,
            "physical_gpu_id": args.physical_gpu_id, "epoch_count": args.epochs,
            "batch_size": batch_size, "seed": seed,
            "initial_training_loss": history[0], "final_training_loss": history[-1],
            "validation_mae": sum(validation_errors) / len(validation_errors),
            "model_state_fingerprint": _state_fingerprint(model),
            "frozen_policy_parameter_names": list(frozen),
            "value_weights_trained": True, "policy_weights_trained": False,
            "policy_source": "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR",
            "rl_replay_record_count": 0, "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        checkpoint_path = metadata_path = None
        if args.write:
            root = args.project_root.resolve() / "checkpoints" / "value_warm_start"
            root.mkdir(parents=True, exist_ok=True)
            temporary = root / f"checkpoint.tmp.{os.getpid()}.pt"
            torch.save({"metadata": metadata, "model_state_dict": {k: v.detach().cpu() for k, v in model.state_dict().items()}}, temporary)
            digest = sha256_file(temporary); checkpoint_path = root / f"{digest}.pt"
            if checkpoint_path.exists(): temporary.unlink()
            else: os.replace(temporary, checkpoint_path)
            metadata = {**metadata, "checkpoint_sha256": digest}
            payload = canonical(metadata); metadata_path = root / f"{digest}.json"
            if not metadata_path.exists(): metadata_path.write_bytes(payload)
        print(json.dumps({"status": "PASS", **metadata,
            "checkpoint_path": str(checkpoint_path) if checkpoint_path else None,
            "metadata_path": str(metadata_path) if metadata_path else None,
            "policy_residual_zero_verified": True,
        }, sort_keys=True)); return 0
    except (ValueWarmStartError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/training/test_value_warm_start.py" <<'PY'
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.value_warm_start import (
    policy_residuals_are_exactly_zero, zero_and_freeze_policy_residuals,
)


def test_value_warm_start_freezes_exact_zero_policy_residuals():
    model = PackingAwarePolicyValueNetwork()
    frozen = zero_and_freeze_policy_residuals(model)
    assert frozen
    assert policy_residuals_are_exactly_zero(model)
    assert any(parameter.requires_grad for parameter in model.parameters())
PY

    cat >"$payload/docs/architecture/value_warm_start_boundary.md" <<'MD'
# Value-only warm-start boundary

Stage 10AH binds immutable terminal truth labels to packing-aware graph inputs
and splits data by scaffold group. Neural policy residual modules are zeroed and
frozen. Geometry/value encoders may learn scalar terminal values, while action
selection remains the fixed target-conditioned opportunity prior. The resulting
checkpoint is a bootstrap value model, not a fully trained policy/value network
and not yet production-MCTS eligible.
MD

    install -m 0644 "$payload/src/foldbindrl/training/value_warm_start.py" "$project/src/foldbindrl/training/value_warm_start.py" || return 894
    install -m 0750 "$payload/scripts/data/cache_value_warm_start_dataset.py" "$project/scripts/data/cache_value_warm_start_dataset.py" || return 894
    install -m 0750 "$payload/scripts/run/train_value_warm_start.py" "$project/scripts/run/train_value_warm_start.py" || return 894
    install -m 0644 "$payload/tests/unit/training/test_value_warm_start.py" "$project/tests/unit/training/test_value_warm_start.py" || return 894
    install -m 0644 "$payload/docs/architecture/value_warm_start_boundary.md" "$project/docs/architecture/value_warm_start_boundary.md" || return 894
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?; rm -rf "$payload"
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AH_STATUS=FAIL\nRC=895\nTEST_RC=%s\nREASON=VALUE_WARM_START_BOUNDARY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 895
    fi
    printf '%s\n' 'STAGE_10AH_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'SCAFFOLD_GROUP_VALUE_DATASET_READY=true' 'VALUE_ONLY_GPU_TRAINER_READY=true' \
        'POLICY_RESIDUAL_ZERO_AND_FROZEN=true' 'FIXED_OPPORTUNITY_POLICY_READY=true' \
        'VALUE_WARM_START_DATASET_BUILD_PENDING=true' 'VALUE_CHECKPOINT_TRAINING_PENDING=true' \
        'POLICY_TARGET_PRESENT=false' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
exit $?
