#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import statistics
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

from foldbindrl.mcts.dynamic_atom_feasibility import (
    FEATURE_NAMES,
    SparseDynamicAtomFeasibilityView,
)
from foldbindrl.mcts.dynamic_atom_feasibility_adapter import OnDemandProviderEvidenceAdapter


def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    return value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--r0c-result", required=True)
    parser.add_argument("--evidence-root", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    r0c_path = Path(args.r0c_result).resolve()
    r0c_bytes = r0c_path.read_bytes()
    r0c = json.loads(r0c_bytes)
    records = r0c.get("records")
    if r0c.get("status") != "PASS" or not isinstance(records, list) or len(records) != 80:
        raise RuntimeError("R0C source is not a complete PASS artifact")
    evidence_root = Path(args.evidence_root).resolve()
    adapter = OnDemandProviderEvidenceAdapter()

    evidence_items = []
    evidence_documents = []
    linked_fingerprints = set()
    for record in records:
        evidence_fingerprint = str(record["provider_evidence_fingerprint"])
        matches = list(evidence_root.glob(f"*/{evidence_fingerprint}.json"))
        if len(matches) != 1:
            raise RuntimeError(
                f"expected exactly one provider evidence document for {evidence_fingerprint}; "
                f"observed={len(matches)}"
            )
        document = load_json(matches[0])
        if document.get("evidence_fingerprint") != evidence_fingerprint:
            raise RuntimeError("provider evidence filename/document identity differs")
        request = document.get("request_action_identity")
        decision = document.get("decision_evidence")
        if not isinstance(request, dict) or not isinstance(decision, dict):
            raise RuntimeError("provider evidence contract fields are missing")
        if str(request.get("request_fingerprint")) != str(record["request_fingerprint"]):
            raise RuntimeError("R0C/provider request fingerprint differs")
        item = adapter.adapt(
            request_action_identity=request,
            decision_evidence=decision,
            proposed_action_trace=record["proposed_action_trace"],
            authoritative_exhaustion=False,
        )
        evidence_items.append(item)
        evidence_documents.append({
            "node_id": record["node_id"],
            "root_id": record["root_id"],
            "provider_evidence_fingerprint": evidence_fingerprint,
            "dynamic_evidence": item.to_document(),
        })
        linked_fingerprints.add(evidence_fingerprint)

    if len(linked_fingerprints) != 80:
        raise RuntimeError("provider evidence links are not unique")
    cache_entries = {}
    duplicate_dynamic_request_count = 0
    for item in evidence_items:
        incumbent = cache_entries.get(item.request_fingerprint)
        if incumbent is None:
            cache_entries[item.request_fingerprint] = item
        else:
            duplicate_dynamic_request_count += 1
            if incumbent.evidence_fingerprint != item.evidence_fingerprint:
                raise RuntimeError(
                    "same dynamic feasibility cache identity produced conflicting evidence"
                )

    grouped: dict[tuple[str, str, str], list[tuple[Any, dict[str, Any]]]] = defaultdict(list)
    for item, record in zip(evidence_items, records):
        grouped[(item.context_id, item.current_sequence_sha256, str(record["node_id"]))].append(
            (item, record)
        )

    views = []
    unknown_action_count = 0
    topology_cell_count = 0
    for (_, _, node_id), pairs in sorted(grouped.items()):
        items = [pair[0] for pair in pairs]
        source_document = next(
            document for document in evidence_documents
            if document["node_id"] == node_id
        )
        sequence_sha = items[0].current_sequence_sha256
        provider_fp = source_document["provider_evidence_fingerprint"]
        provider_doc = load_json(next(evidence_root.glob(f"*/{provider_fp}.json")))
        length = len(str(provider_doc["request_action_identity"]["current_sequence"]))
        view = SparseDynamicAtomFeasibilityView(length=length, evidence=items)
        topology_cell_count += length * 20
        unknown_action_count += length * 20 - len(items)
        views.append({
            "node_id": node_id,
            "evaluated_action_count": len(items),
            "unknown_action_count": length * 20 - len(items),
            **view.to_document(),
        })

    states = Counter(item.state.value for item in evidence_items)
    reasons = Counter(item.reason for item in evidence_items)
    hard_mask_count = sum(item.hard_mask_eligible for item in evidence_items)
    feature_columns = list(zip(*(item.feature_vector() for item in evidence_items)))
    feature_summaries = {
        name: {
            "minimum": min(column),
            "median": statistics.median(column),
            "maximum": max(column),
        }
        for name, column in zip(FEATURE_NAMES, feature_columns)
    }
    result = {
        "contract": "stage121r0g-dynamic-atom-feasibility-shadow-view-v1",
        "status": "PASS",
        "source_processing": "READ_ONLY_PROVENANCE_LINKED_SHADOW_ADAPTATION",
        "source_r0c_sha256": hashlib.sha256(r0c_bytes).hexdigest(),
        "provider_evidence_link_count": len(linked_fingerprints),
        "dynamic_evidence_count": len(evidence_items),
        "unique_dynamic_request_count": len(cache_entries),
        "unique_dynamic_evidence_count": len({
            item.evidence_fingerprint for item in cache_entries.values()
        }),
        "duplicate_dynamic_request_count": duplicate_dynamic_request_count,
        "shadow_view_count": len(views),
        "feature_shape": "SPARSE_Lx20x10",
        "feature_names": list(FEATURE_NAMES),
        "evidence_state_counts": dict(sorted(states.items())),
        "decision_reason_counts": dict(sorted(reasons.items())),
        "hard_mask_eligible_evidence_count": hard_mask_count,
        "bounded_negative_preserved_as_soft_evidence_count": states.get("INFEASIBLE_BOUNDED", 0),
        "unknown_action_count": unknown_action_count,
        "total_lx20_action_cell_count": topology_cell_count,
        "feature_summaries": feature_summaries,
        "shadow_mode": True,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "gpu_required": False,
        "next_stage": "121R0H_AUDIT_SHADOW_FEATURE_INFORMATION_AND_RETRY_COVERAGE",
        "views": views,
        "evidence": evidence_documents,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("views")
    fingerprint_source.pop("evidence")
    result["audit_fingerprint"] = hashlib.sha256(
        json.dumps(fingerprint_source, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()
    Path(args.output).write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": result["status"],
        "provider_evidence_link_count": result["provider_evidence_link_count"],
        "dynamic_evidence_count": result["dynamic_evidence_count"],
        "unique_dynamic_request_count": result["unique_dynamic_request_count"],
        "duplicate_dynamic_request_count": result["duplicate_dynamic_request_count"],
        "shadow_view_count": result["shadow_view_count"],
        "evidence_state_counts": result["evidence_state_counts"],
        "hard_mask_eligible_evidence_count": result["hard_mask_eligible_evidence_count"],
        "output": str(Path(args.output)),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
