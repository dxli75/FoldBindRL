"""Atomic content-addressed storage for adaptive shadow observations."""
from __future__ import annotations
from foldbindrl.mcts.enriched_shadow_observation import (
    DynamicAtomFeaturePayload, EnrichedShadowObservation,
)
from foldbindrl.mcts.search_provenance_transport import current_search_action_provenance

import hashlib
import json
import os
import tempfile
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping

from .adaptive_on_demand_provider import (
    AdaptiveShadowObservation,
    SHADOW_OBSERVATION_CONTRACT,
)
from .adaptive_on_demand_query import AdaptiveQueryContractError


STORE_CONTRACT = "adaptive-shadow-observation-content-store-v1"


def _canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8") + b"\n"


def _sha256_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


@dataclass(frozen=True, slots=True)
class ObservationStoreReceipt:
    contract: str
    adaptive_provider_id: str
    observation_fingerprint: str
    document_sha256: str
    path: str
    created: bool
    cache_hit: bool


class AdaptiveShadowObservationStore:
    contract = STORE_CONTRACT

    def __init__(self, root: str | Path) -> None:
        self.root = Path(root).expanduser().resolve()
        self.root.mkdir(parents=True, exist_ok=True)

    @staticmethod
    def validate_document(document: Mapping[str, Any]) -> AdaptiveShadowObservation:
        value = dict(document)
        if value.get("contract") != SHADOW_OBSERVATION_CONTRACT:
            raise AdaptiveQueryContractError("shadow observation contract differs")
        expected = str(value.pop("observation_fingerprint", ""))
        value.pop("contract", None)
        observation = AdaptiveShadowObservation.create(**value)
        if observation.observation_fingerprint != expected:
            raise AdaptiveQueryContractError("shadow observation fingerprint differs")
        return observation

    @staticmethod
    def _provider_fingerprint(provider_id: str) -> str:
        suffix = str(provider_id).rsplit(":", 1)[-1]
        if len(suffix) != 64 or any(item not in "0123456789abcdef" for item in suffix):
            raise AdaptiveQueryContractError("adaptive provider identity lacks SHA256 suffix")
        return suffix

    def path_for(self, observation: AdaptiveShadowObservation) -> Path:
        provider = self._provider_fingerprint(observation.adaptive_provider_id)
        return self.root / provider / f"{observation.observation_fingerprint}.json"

    def put(self, observation: AdaptiveShadowObservation) -> ObservationStoreReceipt:
        return self.put_document(observation.to_document())

    def put_document(self, document: Mapping[str, Any]) -> ObservationStoreReceipt:
        observation = self.validate_document(document)
        payload = _canonical(observation.to_document())
        document_sha = _sha256_bytes(payload)
        destination = self.path_for(observation)
        destination.parent.mkdir(parents=True, exist_ok=True)
        if destination.exists():
            existing = destination.read_bytes()
            if existing != payload:
                raise AdaptiveQueryContractError(
                    "content-addressed observation path contains conflicting bytes"
                )
            return ObservationStoreReceipt(
                STORE_CONTRACT, observation.adaptive_provider_id,
                observation.observation_fingerprint, document_sha,
                str(destination), False, True,
            )
        temporary_name = None
        try:
            with tempfile.NamedTemporaryFile(
                mode="wb", dir=destination.parent, prefix=".adaptive-shadow-",
                suffix=".tmp", delete=False,
            ) as handle:
                temporary_name = handle.name
                handle.write(payload)
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(temporary_name, destination)
            temporary_name = None
        finally:
            if temporary_name is not None:
                Path(temporary_name).unlink(missing_ok=True)
        return ObservationStoreReceipt(
            STORE_CONTRACT, observation.adaptive_provider_id,
            observation.observation_fingerprint, document_sha,
            str(destination), True, False,
        )

    def put_enriched(self, *, observation, request, geometry, initial_decision,
            initial_trace, second_tier_decision):
        # Always preserve the authoritative base observation first.
        receipt = self.put(observation)
        provenance = current_search_action_provenance()
        if provenance is None:
            raise AdaptiveQueryContractError("search action provenance is absent")
        reason = str(getattr(initial_decision, "reason", "UNKNOWN"))
        prequery = reason in {
            "REJECT_TOPOLOGY_LEGAL_MASK", "REJECT_NO_TARGET_INTERACTION_OPPORTUNITY",
            "REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE",
        }
        feature = None
        if not prequery:
            retained = int(getattr(initial_trace, "retained_candidate_count", 0))
            hard = int(getattr(initial_trace, "hard_clash_candidate_count", 0))
            feature = DynamicAtomFeaturePayload(
                evidence_state=("FEASIBLE" if bool(initial_decision.feasible) else "INFEASIBLE_BOUNDED"),
                retained_candidate_count=retained,
                nonempty_sidechain_expansion_count=retained,
                coarse_pass_count=int(getattr(initial_trace, "coarse_pass_count", 0)),
                directional_pass_count=int(getattr(initial_trace, "directional_pass_count", 0)),
                proposed_rotamer_count=retained,
                evaluated_candidate_count=int(getattr(initial_decision, "evaluated_candidate_count", retained)),
                best_nonclashing_anchor_excess_angstrom=getattr(initial_trace, "best_nonclashing_anchor_excess_angstrom", None),
                minimum_receptor_distance_angstrom=None,
                minimum_scaffold_distance_angstrom=None,
                all_top_candidates_clash=bool(getattr(initial_trace, "all_top_candidates_clash", hard == retained and retained > 0)),
            )
        enriched = EnrichedShadowObservation.create(
            source_observation_fingerprint=observation.observation_fingerprint,
            request_fingerprint=request.request_fingerprint,
            geometry_fingerprint=geometry.geometry_fingerprint,
            adaptive_provider_id=observation.adaptive_provider_id,
            initial_decision_reason=reason, provenance=provenance,
            feature_payload=feature, cache_source="MISS",
            second_tier_called=observation.second_tier_called,
            rescued_feasible_in_shadow=observation.rescued_feasible_in_shadow,
        )
        payload=_canonical(enriched.to_document())
        provider=self._provider_fingerprint(observation.adaptive_provider_id)
        destination=self.root.parent / "adaptive_enriched_shadow_observations" / provider / (enriched.observation_fingerprint + ".json")
        destination.parent.mkdir(parents=True, exist_ok=True)
        if destination.exists():
            if destination.read_bytes()!=payload:
                raise AdaptiveQueryContractError("conflicting enriched observation bytes")
        else:
            temporary=None
            try:
                with tempfile.NamedTemporaryFile(mode="wb",dir=destination.parent,prefix=".enriched-",suffix=".tmp",delete=False) as handle:
                    temporary=handle.name; handle.write(payload); handle.flush(); os.fsync(handle.fileno())
                os.replace(temporary,destination); temporary=None
            finally:
                if temporary is not None: Path(temporary).unlink(missing_ok=True)
        return receipt

    def load(
        self, *, adaptive_provider_id: str, observation_fingerprint: str,
    ) -> AdaptiveShadowObservation:
        provider = self._provider_fingerprint(adaptive_provider_id)
        path = self.root / provider / f"{observation_fingerprint}.json"
        if not path.is_file():
            raise FileNotFoundError(path)
        value = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(value, dict):
            raise AdaptiveQueryContractError("stored observation is not an object")
        observation = self.validate_document(value)
        if observation.adaptive_provider_id != adaptive_provider_id \
                or observation.observation_fingerprint != observation_fingerprint:
            raise AdaptiveQueryContractError("stored observation path identity differs")
        return observation

    def inventory(self) -> tuple[Path, ...]:
        return tuple(sorted(self.root.glob("*/*.json")))
