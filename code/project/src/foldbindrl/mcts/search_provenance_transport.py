from __future__ import annotations
from contextlib import contextmanager
from contextvars import ContextVar
import hashlib
from typing import Iterator
from foldbindrl.mcts.enriched_shadow_observation import SearchActionProvenance

_CURRENT: ContextVar[SearchActionProvenance | None] = ContextVar("foldbindrl_search_action_provenance", default=None)

def current_search_action_provenance() -> SearchActionProvenance | None:
    return _CURRENT.get()

@contextmanager
def bind_search_action_provenance(*, context_id: str, root_id: str, node_id: str,
        current_sequence: str, position: int, target_amino_acid: str,
        mutation_depth: int, input_fingerprint: str | None = None,
        packing_feature_fingerprint: str | None = None,
        policy_action_view_fingerprint: str | None = None,
        packing_features_current: bool | None = None,
        ) -> Iterator[SearchActionProvenance]:
    value = SearchActionProvenance(
        context_id=str(context_id), root_id=str(root_id), node_id=str(node_id),
        current_sequence_fingerprint=hashlib.sha256(str(current_sequence).encode()).hexdigest(),
        position=int(position), target_amino_acid=str(target_amino_acid),
        mutation_depth=int(mutation_depth),
        input_fingerprint=None if input_fingerprint is None else str(input_fingerprint),
        packing_feature_fingerprint=None if packing_feature_fingerprint is None else str(packing_feature_fingerprint),
        policy_action_view_fingerprint=None if policy_action_view_fingerprint is None else str(policy_action_view_fingerprint),
        packing_features_current=None if packing_features_current is None else bool(packing_features_current),
    )
    token = _CURRENT.set(value)
    try:
        yield value
    finally:
        _CURRENT.reset(token)
