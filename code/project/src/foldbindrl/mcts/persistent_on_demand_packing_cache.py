"""Persistent, query-addressed cache for deterministic on-demand packing decisions."""

from __future__ import annotations

from foldbindrl.mcts.internal_node_evidence import (
    build_provider_decision_evidence,
)

import hashlib
import json
import os
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.on_demand_packing_contract import (
    OnDemandPackingDecision,
    OnDemandPackingError,
    OnDemandPackingRequest,
)
from foldbindrl.runtime.static_geometry import StaticGeometryContext


PERSISTENT_PACKING_CACHE_CONTRACT = "persistent-on-demand-packing-decision-v1"


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _query_identity(
    request: OnDemandPackingRequest,
    geometry: StaticGeometryContext,
    provider_id: str,
) -> dict[str, Any]:
    if geometry.context_id != request.context_id \
            or geometry.scaffold_id != request.scaffold_id \
            or geometry.pose_id != request.pose_id:
        raise OnDemandPackingError("persistent cache request/static geometry identity differs")
    return {
        "contract": "persistent-on-demand-packing-query-identity-v1",
        "provider_id": provider_id,
        "geometry_fingerprint": geometry.geometry_fingerprint,
        "context_id": request.context_id,
        "scaffold_id": request.scaffold_id,
        "pose_id": request.pose_id,
        "current_sequence": request.current_sequence,
        "position": request.position,
        "target_amino_acid": request.target_amino_acid,
    }


class PersistentOnDemandPackingProvider:
    """Cross-run cache whose key contains all physical decision authority."""

    def __init__(self, provider: Any, *, cache_root: str | Path) -> None:
        self.provider = provider
        self.cache_root = Path(cache_root).expanduser().resolve(strict=False)
        self.cache_root.mkdir(parents=True, exist_ok=True)
        self._provider_directory = self.cache_root / _sha({
            "contract": "persistent-packing-provider-directory-v1",
            "provider_id": self.provider_id,
        })
        self._provider_directory.mkdir(parents=True, exist_ok=True)
        self._memory: dict[str, Mapping[str, Any]] = {}
        self._evidence_directory = (
            self.cache_root.parent
            / "on_demand_packing_evidence"
            / _sha({
                "contract": "provider-evidence-directory-v1",
                "provider_id": self.provider_id,
            })
        )
        self.memory_hit_count = 0
        self.disk_hit_count = 0
        self.miss_count = 0
        self.write_count = 0

    @property
    def provider_id(self) -> str:
        return str(self.provider.provider_id)

    @property
    def persistent_cache_enabled(self) -> bool:
        return True

    def _record(
        self,
        *,
        query_key: str,
        query_identity: Mapping[str, Any],
        decision: OnDemandPackingDecision,
    ) -> dict[str, Any]:
        core = {
            "contract": PERSISTENT_PACKING_CACHE_CONTRACT,
            "query_key": query_key,
            "query_identity": dict(query_identity),
            "provider_id": self.provider_id,
            "feasible": bool(decision.feasible),
            "reason": str(decision.reason),
            "packing_fingerprints": list(decision.packing_fingerprints),
            "evaluated_candidate_count": int(decision.evaluated_candidate_count),
            "source_decision_fingerprint": str(decision.decision_fingerprint),
        }
        return {**core, "record_fingerprint": _sha(core)}

    def _validate_record(
        self,
        value: Any,
        *,
        query_key: str,
        query_identity: Mapping[str, Any],
    ) -> Mapping[str, Any]:
        if not isinstance(value, Mapping) \
                or value.get("contract") != PERSISTENT_PACKING_CACHE_CONTRACT \
                or value.get("query_key") != query_key \
                or value.get("query_identity") != dict(query_identity) \
                or value.get("provider_id") != self.provider_id:
            raise OnDemandPackingError("persistent packing cache record identity differs")
        core = {key: item for key, item in value.items() if key != "record_fingerprint"}
        if value.get("record_fingerprint") != _sha(core):
            raise OnDemandPackingError("persistent packing cache record fingerprint differs")
        packings = value.get("packing_fingerprints")
        if not isinstance(packings, list) \
                or bool(value.get("feasible")) != bool(packings) \
                or any(not isinstance(item, str) or len(item) != 64 for item in packings):
            raise OnDemandPackingError("persistent packing cache physical result differs")
        return value

    def _rebind(
        self, request: OnDemandPackingRequest, record: Mapping[str, Any],
    ) -> OnDemandPackingDecision:
        # request_fingerprint contains search-path bookkeeping. Recreate the
        # decision so an identical physical query can be reused across paths/runs.
        return OnDemandPackingDecision.create(
            request=request,
            provider_id=self.provider_id,
            feasible=bool(record["feasible"]),
            reason=str(record["reason"]),
            packing_fingerprints=tuple(str(value) for value in record["packing_fingerprints"]),
            evaluated_candidate_count=int(record["evaluated_candidate_count"]),
        )

    def _persist_evidence(
        self,
        request: OnDemandPackingRequest,
        geometry: StaticGeometryContext,
        decision: OnDemandPackingDecision,
    ) -> str:
        evidence = build_provider_decision_evidence(
            request=request,
            decision=decision,
            geometry_fingerprint=geometry.geometry_fingerprint,
        )
        fingerprint = str(evidence["evidence_fingerprint"])
        self._evidence_directory.mkdir(parents=True, exist_ok=True)
        path = self._evidence_directory / f"{fingerprint}.json"
        payload = canonical(evidence)
        if path.exists():
            if path.read_bytes() != payload:
                raise OnDemandPackingError(
                    "provider evidence content-addressed collision"
                )
            return fingerprint
        temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        try:
            os.replace(temporary, path)
        finally:
            if temporary.exists():
                temporary.unlink()
        return fingerprint

    def _notify_cache_hit(self, request, geometry, decision, query_key):
        hook = getattr(self.provider, "record_persistent_cache_hit", None)
        if callable(hook):
            hook(request=request, geometry=geometry, decision=decision, query_key=query_key)
        return decision

    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision:
        identity = _query_identity(request, geometry, self.provider_id)
        query_key = _sha(identity)
        incumbent = self._memory.get(query_key)
        if incumbent is not None:
            self.memory_hit_count += 1
            decision = self._rebind(request, incumbent)
            self._persist_evidence(request, geometry, decision)
            return self._notify_cache_hit(request, geometry, decision, query_key)
        path = self._provider_directory / f"{query_key}.json"
        if path.is_file():
            try:
                value = json.loads(path.read_text(encoding="utf-8"))
            except (OSError, json.JSONDecodeError) as error:
                raise OnDemandPackingError(
                    f"persistent packing cache is unreadable: {error}"
                ) from error
            record = self._validate_record(
                value, query_key=query_key, query_identity=identity,
            )
            self._memory[query_key] = record
            self.disk_hit_count += 1
            decision = self._rebind(request, record)
            self._persist_evidence(request, geometry, decision)
            return self._notify_cache_hit(request, geometry, decision, query_key)

        self.miss_count += 1
        decision = self.provider.evaluate(request, geometry)
        # SHADOW_EFFECTIVE_PROVIDER_IDENTITY_ACCEPTED: a non-interfering
        # shadow wrapper intentionally returns its first-tier decision.
        effective_provider_id = str(getattr(
            self.provider, "effective_provider_id", self.provider_id,
        ))
        if decision.request_fingerprint != request.request_fingerprint \
                or str(decision.provider_id) not in {self.provider_id, effective_provider_id}:
            raise OnDemandPackingError("persistent cache provider decision identity differs")
        record = self._record(
            query_key=query_key, query_identity=identity, decision=decision,
        )
        payload = canonical(record)
        if path.exists():
            existing = self._validate_record(
                json.loads(path.read_text(encoding="utf-8")),
                query_key=query_key, query_identity=identity,
            )
            if canonical(existing) != payload:
                raise OnDemandPackingError("conflicting persistent packing decision")
            record = existing
        else:
            temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            try:
                os.replace(temporary, path)
            finally:
                if temporary.exists():
                    temporary.unlink()
            self.write_count += 1
        self._memory[query_key] = record
        self._persist_evidence(request, geometry, decision)
        return decision

    def terminal_packing_evidence(self, fingerprint: str, sequence: str) -> Any:
        method = getattr(self.provider, "terminal_packing_evidence", None)
        if not callable(method):
            raise OnDemandPackingError("wrapped terminal packing evidence is unavailable")
        return method(fingerprint, sequence)

    def statistics(self) -> dict[str, Any]:
        return {
            "persistent_packing_cache_enabled": True,
            "persistent_packing_cache_root": str(self.cache_root),
            "persistent_packing_memory_hit_count": self.memory_hit_count,
            "persistent_packing_disk_hit_count": self.disk_hit_count,
            "persistent_packing_miss_count": self.miss_count,
            "persistent_packing_write_count": self.write_count,
            "persistent_packing_resident_entry_count": len(self._memory),
        }

    def close(self) -> None:
        close = getattr(self.provider, "close", None)
        if callable(close):
            close()


__all__ = [
    "PERSISTENT_PACKING_CACHE_CONTRACT", "PersistentOnDemandPackingProvider",
]
