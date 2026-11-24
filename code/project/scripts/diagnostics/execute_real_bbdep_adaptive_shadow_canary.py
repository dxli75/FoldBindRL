#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import math
import sys
from pathlib import Path
from typing import Any

from foldbindrl.mcts.adaptive_on_demand_provider import ShadowAdaptiveOnDemandProvider
from foldbindrl.mcts.adaptive_on_demand_query import (
    DEFAULT_FIRST_TIER,
    InitialQueryTraceSummary,
)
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


class PreparedFirstTierProvider:
    def __init__(self, base: Any, trace: Any) -> None:
        self.base = base
        self.trace = trace

    @property
    def provider_id(self) -> str:
        return self.base.provider_id

    def evaluate(self, request: Any, geometry: Any) -> Any:
        self.trace.prepare(self.base, request)
        return self.base.evaluate(request, geometry)

    def close(self) -> None:
        self.base.close()


class RealInitialTraceSource:
    def __init__(self, r0b: Any, trace: Any) -> None:
        self.r0b = r0b
        self.trace = trace

    def summarize(
        self, *, request: Any, geometry: Any, initial_decision: Any,
    ) -> InitialQueryTraceSummary:
        if self.trace.query_index != len(self.trace.query_queue):
            raise RuntimeError("first-tier provider did not consume trace inventory")
        summaries = [self.r0b.summarize_query(item) for item in self.trace.queries]
        proposed = [item for item in summaries if item["is_proposed_action"]]
        if len(proposed) != 1:
            raise RuntimeError("exactly one first-tier proposed trace is required")
        value = proposed[0]
        candidates = value.get("candidate_metrics")
        if not isinstance(candidates, list) or not candidates:
            raise RuntimeError("first-tier proposed candidate metrics are absent")
        hard_clash = sum(
            item.get("coarse_status") == "FAIL_HARD_CLASH" for item in candidates
        )
        margins = []
        for item in candidates:
            if item.get("coarse_status") == "FAIL_HARD_CLASH":
                continue
            closest = item.get("closest_to_satisfied_anchor")
            if not isinstance(closest, dict):
                continue
            excess = closest.get("distance_excess_angstrom")
            if isinstance(excess, (int, float)) and math.isfinite(float(excess)):
                margins.append(float(excess))
        return InitialQueryTraceSummary.create(
            request_fingerprint=request.request_fingerprint,
            geometry_fingerprint=geometry.geometry_fingerprint,
            provider_id=initial_decision.provider_id,
            provider_config_fingerprint=DEFAULT_FIRST_TIER.config_fingerprint,
            retained_candidate_count=len(candidates),
            hard_clash_candidate_count=hard_clash,
            coarse_pass_count=int(value.get("coarse_pass_count", 0)),
            directional_pass_count=int(value.get("directional_pass_count", 0)),
            best_nonclashing_anchor_excess_angstrom=min(margins) if margins else None,
            all_top_candidates_clash=hard_clash == len(candidates),
        )


def choose_cases(r0i: dict[str, Any], r0k: dict[str, Any]) -> list[tuple[str, dict[str, Any]]]:
    a_records = r0i.get("records")
    k_records = r0k.get("records")
    if not isinstance(a_records, list) or len(a_records) != 9:
        raise RuntimeError("R0I canary inventory differs")
    if not isinstance(k_records, list) or len(k_records) != 24:
        raise RuntimeError("R0K calibration inventory differs")
    a_rescue = [item for item in a_records if item["retry_yield_classification"] \
                == "RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"]
    a_reject = [item for item in a_records if item["retry_yield_classification"] \
                == "EXPANDED_ROTAMER_INVENTORY_NO_PHYSICAL_GAIN"]
    b_rescue = [item for item in k_records if item["calibration_stratum"] == "TIER_B" \
                and item["retry_yield_classification"] \
                == "RESCUED_FEASIBLE_SIMULTANEOUS_PACKING"]
    c_control = [item for item in k_records if item["calibration_stratum"] \
                 == "TIER_C_CONTROL"]
    if len(a_rescue) != 1 or len(b_rescue) != 1 or not a_reject or not c_control:
        raise RuntimeError("real canary case inventory differs")
    a_reject.sort(key=lambda item: item["historical_provider_evidence_fingerprint"])
    c_control.sort(key=lambda item: item["historical_provider_evidence_fingerprint"])
    return [
        ("TIER_A_RESCUE", a_rescue[0]),
        ("TIER_A_REJECT", a_reject[0]),
        ("TIER_B_RESCUE", b_rescue[0]),
        ("TIER_C_CONTROL", c_control[0]),
    ]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--r0n-result", required=True, type=Path)
    parser.add_argument("--r0i-result", required=True, type=Path)
    parser.add_argument("--r0k-result", required=True, type=Path)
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
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()

    project = args.project_root.resolve()
    r0n_raw, r0n = load(args.r0n_result.resolve())
    r0i_raw, r0i = load(args.r0i_result.resolve())
    r0k_raw, r0k = load(args.r0k_result.resolve())
    if r0n.get("real_bbdep_shadow_canary_executed") is not False:
        raise RuntimeError("R0N real-canary boundary differs")
    cases = choose_cases(r0i, r0k)
    evidence_ids = [item["historical_provider_evidence_fingerprint"] for _, item in cases]
    if len(set(evidence_ids)) != 4:
        raise RuntimeError("real canary evidence identities are not unique")

    r0i_module = import_module(args.r0i_diagnostic.resolve(), "stage121r0i_real_canary")
    r0b = r0i_module.import_r0b(args.r0b_diagnostic.resolve())
    r0i_module.install_metric_trace(r0b)
    resolver = StaticGeometryResolver(
        project_root=project,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        field_artifact=args.field_artifact.resolve(),
        scaffold_root=args.scaffold_root.resolve(),
        receptor_path=args.receptor.resolve(),
    )
    first_base = BBDepOnDemandPackingProvider(
        project_root=project, resolver=resolver,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        index_artifact=args.index_artifact.resolve(),
        geometry_audit_artifact=args.geometry_audit.resolve(),
        config=OnDemandRotamerPackingConfig(
            maximum_candidates_per_amino_acid=8,
            cumulative_probability=0.95,
            maximum_active_positions=16,
        ),
    )
    trace = r0b.TraceSession()
    first_base._candidate_provider = r0b.CandidateProviderTrace(first_base._candidate_provider, trace)
    first_base._expander = r0b.ExpanderTrace(first_base._expander, trace)
    first_base._coarse = r0b.CoarseTrace(first_base._coarse, trace)
    first_base._directional = r0b.DirectionalTrace(first_base._directional, trace)
    first_base._packer = r0b.PackerTrace(first_base._packer, trace)
    first = PreparedFirstTierProvider(first_base, trace)
    second = BBDepOnDemandPackingProvider(
        project_root=project, resolver=resolver,
        context_artifact=args.context_artifact.resolve(),
        verified_context_artifact=args.verified_context_artifact.resolve(),
        index_artifact=args.index_artifact.resolve(),
        geometry_audit_artifact=args.geometry_audit.resolve(),
        config=OnDemandRotamerPackingConfig(
            maximum_candidates_per_amino_acid=32,
            cumulative_probability=0.995,
            maximum_active_positions=16,
        ),
    )
    wrapper = ShadowAdaptiveOnDemandProvider(
        first_tier_provider=first,
        second_tier_provider=second,
        trace_source=RealInitialTraceSource(r0b, trace),
    )

    outputs = []
    initial_matches = 0
    second_matches = 0
    effective_changes = 0
    try:
        for ordinal, (case_name, source) in enumerate(cases, start=1):
            provider_fp = str(source["historical_provider_evidence_fingerprint"])
            _, historical_doc = load(
                args.provider_evidence_root.resolve() / f"{provider_fp}.json",
                require_pass=False,
            )
            action = historical_doc["request_action_identity"]
            historical_decision = historical_doc["decision_evidence"]
            request = OnDemandPackingRequest.create(
                context_id=str(action["context_id"]),
                scaffold_id=str(action["scaffold_id"]),
                pose_id=str(action["pose_id"]),
                current_sequence=str(action["current_sequence"]),
                position=int(action["position"]),
                target_amino_acid=str(action["target_amino_acid"]),
                remaining_budget=int(action["remaining_budget"]),
                mutation_history=action["mutation_history"],
            )
            if request.request_fingerprint != str(action["request_fingerprint"]):
                raise RuntimeError("native request reconstruction differs")
            geometry = resolver.resolve(request.context_id)
            effective, observation = wrapper.evaluate_with_observation(request, geometry)
            initial_exact = effective.decision_fingerprint \
                == str(historical_decision["decision_fingerprint"])
            if not initial_exact:
                raise RuntimeError(f"{case_name} initial decision differs")
            initial_matches += 1
            expected_second = source["broader_decision"]
            if case_name != "TIER_C_CONTROL":
                if not observation.second_tier_called:
                    raise RuntimeError(f"{case_name} did not escalate")
                if observation.second_tier_decision_fingerprint \
                        != str(expected_second["decision_fingerprint"]):
                    raise RuntimeError(f"{case_name} second-tier decision differs")
                second_matches += 1
            elif observation.second_tier_called:
                raise RuntimeError("Tier-C control unexpectedly escalated")
            expected_class = str(source["historical_tier"])
            if observation.escalation_class != expected_class:
                raise RuntimeError(
                    f"{case_name} escalation class differs: "
                    f"{observation.escalation_class}:{expected_class}"
                )
            changed = observation.effective_decision_fingerprint \
                != str(historical_decision["decision_fingerprint"])
            effective_changes += int(changed)
            outputs.append({
                "ordinal": ordinal,
                "case": case_name,
                "request_fingerprint": request.request_fingerprint,
                "historical_provider_evidence_fingerprint": provider_fp,
                "initial_decision_exactly_reproduced": initial_exact,
                "second_tier_decision_exactly_reproduced": (
                    None if case_name == "TIER_C_CONTROL" else True
                ),
                "effective_decision_changed": changed,
                "observation": observation.to_document(),
            })
            print(
                f"[{ordinal}/4] {case_name} class={observation.escalation_class} "
                f"second={observation.second_tier_called} "
                f"rescued={observation.rescued_feasible_in_shadow}",
                file=sys.stderr, flush=True,
            )
    finally:
        wrapper.close()

    rescue_count = sum(
        item["observation"]["rescued_feasible_in_shadow"] for item in outputs
    )
    result = {
        "contract": "stage121r0o-real-bbdep-adaptive-shadow-canary-v1",
        "status": "PASS",
        "source_r0n_sha256": hashlib.sha256(r0n_raw).hexdigest(),
        "source_r0i_sha256": hashlib.sha256(r0i_raw).hexdigest(),
        "source_r0k_sha256": hashlib.sha256(r0k_raw).hexdigest(),
        "canary_case_count": len(outputs),
        "first_tier_exact_reproduction_count": initial_matches,
        "second_tier_expected_call_count": 3,
        "second_tier_exact_reproduction_count": second_matches,
        "tier_c_second_tier_call_count": 0,
        "shadow_rescued_feasible_count": rescue_count,
        "effective_decision_change_count": effective_changes,
        "adaptive_provider_id": wrapper.provider_id,
        "in_memory_observation_count": len(wrapper.observations),
        "real_bbdep_shadow_canary_executed": True,
        "persistent_cache_written": False,
        "adaptive_query_runtime_wired": False,
        "production_mcts_wired": False,
        "model_input_wired": False,
        "model_and_checkpoint_changed": False,
        "training_resumed": False,
        "gpu_required": False,
        "next_stage": "121R0P_INITIALIZE_PERSISTENT_ADAPTIVE_SHADOW_OBSERVATION_STORE",
        "records": outputs,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("records")
    result["audit_fingerprint"] = sha(fingerprint_source)
    args.output.resolve().write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": "PASS", "canary_case_count": len(outputs),
        "shadow_rescued_feasible_count": rescue_count,
        "effective_decision_change_count": effective_changes,
        "output": str(args.output.resolve()),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
