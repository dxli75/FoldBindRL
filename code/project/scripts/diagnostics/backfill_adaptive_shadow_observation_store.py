#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import inspect
import json
from pathlib import Path

from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
from foldbindrl.mcts.adaptive_shadow_observation_store import AdaptiveShadowObservationStore


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0o-result", required=True, type=Path)
    parser.add_argument("--store-root", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    raw = args.r0o_result.resolve().read_bytes()
    source = json.loads(raw)
    records = source.get("records")
    if source.get("status") != "PASS" or not isinstance(records, list) or len(records) != 4:
        raise RuntimeError("R0O observation inventory differs")
    signature = inspect.signature(ShadowAdaptiveOnDemandProvider.__init__)
    if "observation_sink" not in signature.parameters:
        raise RuntimeError("shadow wrapper persistent sink is absent")
    store = AdaptiveShadowObservationStore(args.store_root)
    receipts = []
    roundtrip = 0
    for record in records:
        document = record.get("observation")
        if not isinstance(document, dict):
            raise RuntimeError("R0O shadow observation document is absent")
        receipt = store.put_document(document)
        loaded = store.load(
            adaptive_provider_id=document["adaptive_provider_id"],
            observation_fingerprint=document["observation_fingerprint"],
        )
        if loaded.to_document() != document:
            raise RuntimeError("persistent observation roundtrip differs")
        roundtrip += 1
        receipts.append({
            "observation_fingerprint": receipt.observation_fingerprint,
            "document_sha256": receipt.document_sha256,
            "path": receipt.path,
            "created": receipt.created,
            "cache_hit": receipt.cache_hit,
        })
    result = {
        "contract": "stage121r0p-persistent-adaptive-shadow-store-v1",
        "status": "PASS",
        "source_r0o_sha256": hashlib.sha256(raw).hexdigest(),
        "store_root": str(args.store_root.resolve()),
        "source_observation_count": len(records),
        "roundtrip_verified_count": roundtrip,
        "created_count": sum(item["created"] for item in receipts),
        "cache_hit_count": sum(item["cache_hit"] for item in receipts),
        "store_inventory_count": len(store.inventory()),
        "wrapper_observation_sink_ready": True,
        "atomic_content_addressed_write_ready": True,
        "persistent_store_ready": True,
        "effective_decision_behavior_changed": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0Q_WIRE_ADAPTIVE_PROVIDER_AS_PRODUCTION_SHADOW_OBSERVER",
        "receipts": receipts,
    }
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS", "created_count": result["created_count"],
        "cache_hit_count": result["cache_hit_count"],
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
