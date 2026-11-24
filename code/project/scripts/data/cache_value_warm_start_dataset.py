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
