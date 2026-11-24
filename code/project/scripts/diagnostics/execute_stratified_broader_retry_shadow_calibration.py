#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import sys
from collections import Counter, defaultdict, deque
from pathlib import Path
from typing import Any

from foldbindrl.mcts.dynamic_atom_feasibility_adapter import OnDemandProviderEvidenceAdapter
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def canonical(value: object) -> bytes:
    return json.dumps(
        value, sort_keys=True, separators=(",", ":"), ensure_ascii=False,
    ).encode("utf-8")


def sha(value: object) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def load(path: Path, *, require_pass: bool = True) -> tuple[bytes, dict[str, Any]]:
    raw = path.read_bytes()
    value = json.loads(raw)
    if not isinstance(value, dict):
        raise RuntimeError(f"JSON object required: {path}")
    if require_pass and value.get("status") != "PASS":
        raise RuntimeError(f"PASS artifact required: {path}")
    return raw, value


def import_module(path: Path, name: str) -> Any:
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise RuntimeError(f"cannot import diagnostic: {path}")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


def select_stratified(records: list[dict[str, Any]], limit: int) -> list[dict[str, Any]]:
    groups: dict[tuple[str, str], deque[dict[str, Any]]] = defaultdict(deque)
    for record in sorted(
        records,
        key=lambda item: (
            str(item["target_amino_acid"]), str(item["context_id"]),
            int(item["position"]), str(item["dynamic_request_fingerprint"]),
        ),
    ):
        groups[(str(record["target_amino_acid"]), str(record["context_id"]))].append(record)
    selected = []
    keys = sorted(groups)
    while len(selected) < limit and any(groups[key] for key in keys):
        for key in keys:
            if groups[key] and len(selected) < limit:
                selected.append(groups[key].popleft())
    if len(selected) != limit:
        raise RuntimeError(f"stratified inventory cannot satisfy limit {limit}")
    return selected


def stratum_summary(records: list[dict[str, Any]]) -> dict[str, Any]:
    yields = Counter(str(item["retry_yield_classification"]) for item in records)
    reasons = Counter(str(item["broader_decision"]["reason"]) for item in records)
    rescued = int(yields["RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"])
    return {
        "request_count": len(records),
        "rescued_feasible_count": rescued,
        "rescued_feasible_fraction": rescued / len(records) if records else 0.0,
        "retry_yield_counts": dict(sorted(yields.items())),
        "decision_reason_counts": dict(sorted(reasons.items())),
        "distinct_context_count": len({item["context_id"] for item in records}),
        "distinct_amino_acid_count": len({item["target_amino_acid"] for item in records}),
        "amino_acid_counts": dict(sorted(Counter(
            str(item["target_amino_acid"]) for item in records
        ).items())),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--r0h-result", required=True, type=Path)
    parser.add_argument("--r0j-result", required=True, type=Path)
    parser.add_argument("--provider-evidence-root", required=True, type=Path)
    parser.add_argument("--r0b-diagnostic", required=True, type=Path)
    parser.add_argument("--r0i-diagnostic", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--tier-b-count", type=int, default=12)
    parser.add_argument("--tier-c-count", type=int, default=12)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    project = args.project_root.resolve()
    r0h_raw, r0h = load(args.r0h_result.resolve())
    r0j_raw, r0j = load(args.r0j_result.resolve())
    expected_r0h_sha = r0j.get("source_sha256", {}).get("r0h")
    if hashlib.sha256(r0h_raw).hexdigest() != expected_r0h_sha:
        raise RuntimeError("R0J is not bound to current R0H")
    calibration = r0j.get("recommended_calibration")
    expected_calibration = {
        "tier_b_shadow_sample_count": args.tier_b_count,
        "tier_c_control_sample_count": args.tier_c_count,
        "maximum_candidates_per_amino_acid": 32,
        "cumulative_probability": 0.995,
        "maximum_active_positions": 16,
        "execution_scope": "STRATIFIED_SHADOW_NO_TREE_MUTATION",
    }
    if calibration != expected_calibration:
        raise RuntimeError("R0J calibration contract differs")
    tier_b_all = r0h.get("tier_b_deferred")
    tier_c_all = r0h.get("tier_c_control_pool")
    if not isinstance(tier_b_all, list) or len(tier_b_all) != 28:
        raise RuntimeError("Tier-B source inventory differs")
    if not isinstance(tier_c_all, list) or len(tier_c_all) != 38:
        raise RuntimeError("Tier-C source inventory differs")
    tier_b = select_stratified(tier_b_all, args.tier_b_count)
    tier_c = select_stratified(tier_c_all, args.tier_c_count)
    selected = [("TIER_B", item) for item in tier_b] + [
        ("TIER_C_CONTROL", item) for item in tier_c
    ]
    dynamic_ids = [str(item["dynamic_request_fingerprint"]) for _, item in selected]
    provider_evidence_ids = [str(item["provider_evidence_fingerprint"]) for _, item in selected]
    if len(set(dynamic_ids)) != len(selected) or len(set(provider_evidence_ids)) != len(selected):
        raise RuntimeError("selected calibration identities are not unique")

    r0i = import_module(args.r0i_diagnostic.resolve(), "stage121r0i_shadow_runtime")
    r0b = r0i.import_r0b(args.r0b_diagnostic.resolve())
    r0i.install_metric_trace(r0b)
    resolver = StaticGeometryResolver(
        project_root=project,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        field_artifact=args.field_artifact.resolve(),
        scaffold_root=args.scaffold_root.resolve(),
        receptor_path=args.receptor.resolve(),
    )
    provider_config = OnDemandRotamerPackingConfig(
        maximum_candidates_per_amino_acid=32,
        cumulative_probability=0.995,
        maximum_active_positions=16,
    )
    if provider_config.minimum_packed_positions != 2:
        raise RuntimeError("installed physical packing threshold differs")
    provider = BBDepOnDemandPackingProvider(
        project_root=project,
        resolver=resolver,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        index_artifact=args.index_artifact.resolve(),
        geometry_audit_artifact=args.geometry_audit.resolve(),
        config=provider_config,
    )
    trace = r0b.TraceSession()
    provider._candidate_provider = r0b.CandidateProviderTrace(provider._candidate_provider, trace)
    provider._expander = r0b.ExpanderTrace(provider._expander, trace)
    provider._coarse = r0b.CoarseTrace(provider._coarse, trace)
    provider._directional = r0b.DirectionalTrace(provider._directional, trace)
    provider._packer = r0b.PackerTrace(provider._packer, trace)
    adapter = OnDemandProviderEvidenceAdapter()

    output_records = []
    try:
        for ordinal, (stratum, baseline) in enumerate(selected, start=1):
            provider_fp = str(baseline["provider_evidence_fingerprint"])
            evidence_path = args.provider_evidence_root.resolve() / f"{provider_fp}.json"
            _, historical_doc = load(evidence_path, require_pass=False)
            if str(historical_doc.get("evidence_fingerprint")) != provider_fp:
                raise RuntimeError("historical provider evidence fingerprint differs")
            action = historical_doc["request_action_identity"]
            sequence = str(action["current_sequence"])
            if str(action["context_id"]) != str(baseline["context_id"]):
                raise RuntimeError("selected context provenance differs")
            if hashlib.sha256(sequence.encode("utf-8")).hexdigest() \
                    != str(baseline["current_sequence_sha256"]):
                raise RuntimeError("selected dynamic sequence provenance differs")
            request = OnDemandPackingRequest.create(
                context_id=str(action["context_id"]),
                scaffold_id=str(action["scaffold_id"]),
                pose_id=str(action["pose_id"]),
                current_sequence=sequence,
                position=int(action["position"]),
                target_amino_acid=str(action["target_amino_acid"]),
                remaining_budget=int(action["remaining_budget"]),
                mutation_history=action["mutation_history"],
            )
            if request.request_fingerprint != str(action["request_fingerprint"]):
                raise RuntimeError("native request reconstruction differs")
            if request.position != int(baseline["position"]) \
                    or request.target_amino_acid != str(baseline["target_amino_acid"]):
                raise RuntimeError("selected action provenance differs")
            trace.prepare(provider, request)
            geometry = resolver.resolve(request.context_id)
            if geometry.geometry_fingerprint != str(action["geometry_fingerprint"]):
                raise RuntimeError("static geometry provenance differs")
            decision = provider.evaluate(request, geometry)
            if trace.query_index != len(trace.query_queue):
                raise RuntimeError("provider query inventory was not consumed")
            summaries = [r0b.summarize_query(item) for item in trace.queries]
            proposed = [item for item in summaries if item["is_proposed_action"]]
            if len(proposed) != 1:
                raise RuntimeError("exactly one proposed action trace is required")
            proposed_trace = proposed[0]
            decision_doc = r0i.decision_document(decision)
            dynamic = adapter.adapt(
                request_action_identity=action,
                decision_evidence=decision_doc,
                proposed_action_trace=proposed_trace,
                authoritative_exhaustion=False,
            )
            if dynamic.hard_mask_eligible:
                raise RuntimeError("bounded calibration became hard-mask eligible")
            outcome = r0i.classify_yield(
                baseline=baseline, decision=decision, trace=proposed_trace,
            )
            output_records.append({
                "ordinal": ordinal,
                "calibration_stratum": stratum,
                "root_id": str(baseline["root_id"]),
                "node_id": str(baseline["node_id"]),
                "context_id": request.context_id,
                "target_amino_acid": request.target_amino_acid,
                "position": request.position,
                "request_fingerprint": request.request_fingerprint,
                "historical_provider_evidence_fingerprint": provider_fp,
                "historical_tier": str(baseline["tier"]),
                "historical_candidate_count": int(baseline["candidate_count"]),
                "historical_directional_pass_count": int(baseline["directional_pass_count"]),
                "broader_decision": decision_doc,
                "broader_proposed_action_trace": proposed_trace,
                "broader_dynamic_evidence": dynamic.to_document(),
                "retry_yield_classification": outcome,
                "eligible_query_count": len(summaries),
                "packer_calls": list(trace.packer_calls),
            })
            print(
                f"[{ordinal}/{len(selected)}] {stratum} "
                f"{request.request_fingerprint[:12]} {outcome} {decision.reason}",
                file=sys.stderr, flush=True,
            )
    finally:
        provider.close()

    b_records = [item for item in output_records if item["calibration_stratum"] == "TIER_B"]
    c_records = [item for item in output_records if item["calibration_stratum"] == "TIER_C_CONTROL"]
    total = stratum_summary(output_records)
    result = {
        "contract": "stage121r0k-stratified-broader-retry-shadow-calibration-v1",
        "status": "PASS",
        "source_processing": "STRATIFIED_PROVENANCE_BOUND_SHADOW_RETRY",
        "source_r0h_sha256": hashlib.sha256(r0h_raw).hexdigest(),
        "source_r0j_sha256": hashlib.sha256(r0j_raw).hexdigest(),
        "selection_contract": "CONTEXT_AND_AMINO_ACID_ROUND_ROBIN_V1",
        "calibration_config": expected_calibration,
        "broader_provider_id": provider.provider_id,
        "selected_request_count": len(output_records),
        "tier_b": stratum_summary(b_records),
        "tier_c_control": stratum_summary(c_records),
        "total": total,
        "hard_mask_eligible_evidence_count": 0,
        "stratified_calibration_executed": True,
        "shadow_mode": True,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
        "next_stage": "121R0L_CLASSIFY_STRATIFIED_CALIBRATION_AND_ADAPTIVE_QUERY_READINESS",
        "records": output_records,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("records")
    result["audit_fingerprint"] = sha(fingerprint_source)
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS",
        "selected_request_count": len(output_records),
        "tier_b_rescued_feasible_count": result["tier_b"]["rescued_feasible_count"],
        "tier_c_rescued_feasible_count": result["tier_c_control"]["rescued_feasible_count"],
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
