"""Action-mask authority shared by MCTS replay reconstruction and training."""

from __future__ import annotations

from dataclasses import replace
import hashlib
import json
from typing import Any, Mapping, Sequence

import numpy as np


PRECOMPUTED_PACKING_MASK = "PRECOMPUTED_PACKING_MASK_INTERSECTION"
ON_DEMAND_RUNTIME_PACKING = "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS"
SUPPORTED_POLICY_ACTION_MASK_SEMANTICS = frozenset({
    PRECOMPUTED_PACKING_MASK,
    ON_DEMAND_RUNTIME_PACKING,
})

RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT = (
    "record-level-policy-action-view-v1"
)


class PolicyActionMaskAuthorityError(ValueError):
    pass


def search_policy_action_mask_semantics(search: Mapping[str, Any]) -> str:
    mode = str(search.get("packing_runtime_mode", "PRECOMPUTED"))
    if mode == "ON_DEMAND":
        provider = str(search.get("on_demand_packing_provider_id", ""))
        if not provider.startswith("bbdep2010-on-demand-packing-provider-v1:"):
            raise PolicyActionMaskAuthorityError(
                "on-demand search lacks the real BBDep provider identity"
            )
        if int(search.get("on_demand_packing_request_count", 0)) < 1 \
                or int(search.get("on_demand_packing_feasible_count", 0)) < 1:
            raise PolicyActionMaskAuthorityError(
                "on-demand search lacks positive runtime packing evidence"
            )
        return ON_DEMAND_RUNTIME_PACKING
    if mode == "PRECOMPUTED":
        return PRECOMPUTED_PACKING_MASK
    raise PolicyActionMaskAuthorityError(f"unsupported packing runtime mode: {mode}")


def replay_dataset_policy_action_mask_semantics(dataset: Mapping[str, Any]) -> str:
    values = set()
    top_level = dataset.get("policy_action_mask_semantics")
    if top_level is not None:
        values.add(str(top_level))
    records = dataset.get("records", [])
    if not isinstance(records, list):
        raise PolicyActionMaskAuthorityError("replay record inventory is invalid")
    for record in records:
        if not isinstance(record, Mapping):
            raise PolicyActionMaskAuthorityError("replay record is not a mapping")
        values.add(str(record.get(
            "policy_action_mask_semantics", PRECOMPUTED_PACKING_MASK,
        )))
    if not values:
        values.add(PRECOMPUTED_PACKING_MASK)
    if not values.issubset(SUPPORTED_POLICY_ACTION_MASK_SEMANTICS):
        raise PolicyActionMaskAuthorityError(
            f"unsupported replay policy action-mask semantics: {sorted(values)}"
        )
    # A cumulative dataset can contain old PRECOMPUTED records and new ON_DEMAND
    # records. The active network must expose the current superset proposal domain;
    # all historical targets remain valid subsets of that domain.
    if ON_DEMAND_RUNTIME_PACKING in values:
        return ON_DEMAND_RUNTIME_PACKING
    return PRECOMPUTED_PACKING_MASK


def replay_record_policy_action_mask_semantics(record: Mapping[str, Any]) -> str:
    if not isinstance(record, Mapping):
        raise PolicyActionMaskAuthorityError("replay record is not a mapping")
    semantics = str(record.get(
        "policy_action_mask_semantics", PRECOMPUTED_PACKING_MASK,
    ))
    if semantics not in SUPPORTED_POLICY_ACTION_MASK_SEMANTICS:
        raise PolicyActionMaskAuthorityError(
            f"unsupported replay record action-mask semantics: {semantics}"
        )
    return semantics


def _mask_digest(mask: np.ndarray) -> str:
    value = np.ascontiguousarray(mask, dtype=np.uint8)
    return hashlib.sha256(value.tobytes()).hexdigest()


def _policy_action_view_fingerprint(sample: Any, semantics: str, mask: np.ndarray) -> str:
    identity = {
        "contract": RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
        "root_id": str(getattr(sample.base, "root_id", "")),
        "input_fingerprint": str(
            getattr(sample.base.encoded, "input_fingerprint", "")
        ),
        "packing_feature_fingerprint": str(
            getattr(sample, "packing_feature_fingerprint", "")
        ),
        "semantics": semantics,
        "proposal_action_mask_sha256": _mask_digest(mask),
    }
    payload = json.dumps(
        identity, sort_keys=True, separators=(",", ":"), ensure_ascii=True,
    ).encode("utf-8")
    return hashlib.sha256(payload).hexdigest()


def effective_policy_action_mask(sample: Any, semantics: str) -> np.ndarray:
    if semantics not in SUPPORTED_POLICY_ACTION_MASK_SEMANTICS:
        raise PolicyActionMaskAuthorityError("policy action-mask semantics is unsupported")
    state = np.asarray(sample.base.encoded.state_action_mask, dtype=np.bool_)
    valid = np.asarray(sample.base.encoded.binder_valid_mask, dtype=np.bool_)
    if state.ndim != 2 or state.shape[1] != 20 or valid.shape != (state.shape[0],):
        raise PolicyActionMaskAuthorityError("policy action-mask tensor axes are invalid")
    effective = state.copy()
    if semantics == PRECOMPUTED_PACKING_MASK:
        packing = np.asarray(sample.packing_action_mask, dtype=np.bool_)
        if packing.shape != state.shape:
            raise PolicyActionMaskAuthorityError("state and packing mask axes differ")
        effective &= packing
    effective &= valid[:, None]
    return effective


def adapt_sample_for_policy_action_mask_semantics(
    sample: Any, semantics: str,
) -> Any:
    mask = effective_policy_action_mask(sample, semantics)
    if not bool(mask.any()):
        raise PolicyActionMaskAuthorityError(
            "replay sample has no action under its record-level semantics"
        )
    # Do not rewrite packing_action_mask or packing_feature_fingerprint:
    # those fields describe packing evidence, not Policy proposal authority.
    return replace(
        sample,
        proposal_action_mask=mask,
        packing_features_current=True,
        policy_action_view_fingerprint=_policy_action_view_fingerprint(
            sample, semantics, mask,
        ),
    )


def adapt_samples_for_policy_action_mask_semantics(
    samples: Sequence[Any], semantics: str,
) -> list[Any]:
    # Backward-compatible homogeneous-dataset helper. Mixed cumulative replay
    # must adapt each observation using its own record-level semantics.
    return [
        adapt_sample_for_policy_action_mask_semantics(sample, semantics)
        for sample in samples
    ]
