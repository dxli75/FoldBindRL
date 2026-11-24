from __future__ import annotations

import hashlib
import json
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Mapping


VIEW_CONTRACTS = {
    "generation4-terminal-event-expanded-sequence-balanced-reward-v2-training-view-v1",
    "generation4-terminal-event-expanded-sequence-balanced-reward-v2-training-view-v2-provenance",
    "generation4-terminal-event-expanded-sequence-balanced-reward-v2-training-view-v2-lossless-provenance",
}
DATASET_CONTRACT = "mcts-packing-policy-value-replay-dataset-v1"
RECORD_CONTRACT = "mcts-packing-policy-value-replay-record-v1"


class RewardV2TrainingAdapterError(RuntimeError):
    pass


def _digest(value: Mapping[str, Any]) -> str:
    payload = json.dumps(value, sort_keys=True, separators=(",", ":")).encode()
    return hashlib.sha256(payload).hexdigest()


def inspect_view(view: Mapping[str, Any]) -> dict[str, Any]:
    if view.get("contract") not in VIEW_CONTRACTS or view.get("status") != "PASS":
        raise RewardV2TrainingAdapterError("Reward V2 training authority contract differs")
    rows = view.get("records")
    if not isinstance(rows, list) or not rows:
        raise RewardV2TrainingAdapterError("Reward V2 training records are absent")
    required = {
        "root_id", "scaffold_id", "terminal_sequence", "policy_target",
        "value_target", "sample_weight", "reward_version",
    }
    missing: Counter[str] = Counter()
    root_ids: set[str] = set()
    sequences: set[str] = set()
    for row in rows:
        for key in required:
            if key not in row:
                missing[key] += 1
        root_ids.add(str(row.get("root_id", "")))
        sequences.add(str(row.get("terminal_sequence", "")))
        target = row.get("policy_target")
        if not isinstance(target, list) or not target:
            missing["nonempty_policy_target"] += 1
        elif any("amino_acid_index" not in action for action in target):
            missing["policy_target.amino_acid_index"] += 1
    if missing:
        raise RewardV2TrainingAdapterError(
            "Reward V2 training row fields are incomplete: "
            + json.dumps(missing, sort_keys=True)
        )
    weight_sum = sum(float(row["sample_weight"]) for row in rows)
    if abs(weight_sum - 1.0) > 1e-10:
        raise RewardV2TrainingAdapterError("Reward V2 sample weights do not sum to one")
    return {
        "record_count": len(rows),
        "root_count": len(root_ids),
        "unique_sequence_count": len(sequences),
        "sample_weight_sum": weight_sum,
    }


def bind_tensor_authority(
    view: Mapping[str, Any], legacy_datasets: list[Mapping[str, Any]]
) -> dict[str, Any]:
    """Resolve immutable tensor identities without changing Reward V2 targets.

    A single source-artifact authority must cover every root. Mixing tensor
    authorities would make checkpoint training non-reproducible and is rejected.
    """
    summary = inspect_view(view)
    wanted = {str(row["root_id"]) for row in view["records"]}
    authorities: dict[str, dict[str, Any]] = {}
    for dataset in legacy_datasets:
        if dataset.get("contract") != DATASET_CONTRACT:
            continue
        sources = dataset.get("source_artifact_sha256")
        records = dataset.get("records")
        if not isinstance(sources, Mapping) or not isinstance(records, list):
            continue
        key = _digest(dict(sorted((str(k), str(v)) for k, v in sources.items())))
        slot = authorities.setdefault(key, {"sources": dict(sources), "rows": {}})
        for row in records:
            root_id = str(row.get("root_id", ""))
            if root_id in wanted and all(
                row.get(field) for field in (
                    "input_fingerprint", "packing_feature_fingerprint",
                    "policy_action_mask_semantics",
                )
            ):
                existing = slot["rows"].get(root_id)
                identity = (
                    row["input_fingerprint"], row["packing_feature_fingerprint"],
                    row["policy_action_mask_semantics"],
                )
                if existing is not None and existing["identity"] != identity:
                    raise RewardV2TrainingAdapterError(
                        f"tensor identity collision for root {root_id}"
                    )
                slot["rows"][root_id] = {"identity": identity, "record": row}
    complete = [value for value in authorities.values() if wanted <= set(value["rows"])]
    if len(complete) != 1:
        coverage = sorted((len(value["rows"]), key) for key, value in authorities.items())
        raise RewardV2TrainingAdapterError(
            f"unique complete tensor authority unresolved: {len(complete)}; coverage={coverage[-5:]}"
        )
    authority = complete[0]
    return {
        **summary,
        "tensor_authority_resolved": True,
        "source_artifact_sha256": dict(sorted(authority["sources"].items())),
        "resolved_root_count": len(wanted),
    }
