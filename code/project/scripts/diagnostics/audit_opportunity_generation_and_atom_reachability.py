#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import inspect
import json
import math
import statistics
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterable

from foldbindrl.interaction_field.opportunity_map import (
    OpportunityMapBuilder,
    OpportunityMapConfig,
    _SIDECHAIN_REACH,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


CONTRACT = "stage121r0e-opportunity-generation-and-atom-reachability-audit-v1"


def canonical_bytes(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode("utf-8")


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def percentile(values: Iterable[float], q: float) -> float | None:
    ordered = sorted(float(value) for value in values if math.isfinite(float(value)))
    if not ordered:
        return None
    if len(ordered) == 1:
        return ordered[0]
    index = (len(ordered) - 1) * q
    low = math.floor(index)
    high = math.ceil(index)
    if low == high:
        return ordered[low]
    fraction = index - low
    return ordered[low] * (1.0 - fraction) + ordered[high] * fraction


def numeric_summary(values: Iterable[float]) -> dict[str, Any]:
    clean = [float(value) for value in values if math.isfinite(float(value))]
    if not clean:
        return {"count": 0, "minimum": None, "median": None, "p90": None, "maximum": None}
    return {
        "count": len(clean),
        "minimum": min(clean),
        "median": statistics.median(clean),
        "p90": percentile(clean, 0.90),
        "maximum": max(clean),
    }


def xyz(value: Any) -> tuple[float, float, float]:
    if hasattr(value, "as_tuple"):
        value = value.as_tuple()
    return tuple(float(item) for item in value)


def distance(left: Any, right: Any) -> float:
    a = xyz(left)
    b = xyz(right)
    return math.sqrt(sum((x - y) ** 2 for x, y in zip(a, b)))


def best_atom_margin(trace: dict[str, Any]) -> float | None:
    values = []
    for candidate in trace.get("candidate_metrics", []):
        if candidate.get("coarse_status") == "FAIL_HARD_CLASH":
            continue
        closest = candidate.get("closest_to_satisfied_anchor")
        if not isinstance(closest, dict):
            continue
        value = closest.get("distance_excess_angstrom")
        if isinstance(value, (int, float)) and math.isfinite(float(value)):
            values.append(float(value))
    return min(values) if values else None


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True)
    parser.add_argument("--r0c-result", required=True)
    parser.add_argument("--context-artifact", required=True)
    parser.add_argument("--verified-context-artifact", required=True)
    parser.add_argument("--field-artifact", required=True)
    parser.add_argument("--scaffold-root", required=True)
    parser.add_argument("--receptor", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    project = Path(args.project_root).resolve()
    r0c_path = Path(args.r0c_result).resolve()
    r0c_bytes = r0c_path.read_bytes()
    r0c = json.loads(r0c_bytes)
    records = r0c.get("records")
    if r0c.get("status") != "PASS" or not isinstance(records, list) or len(records) != 80:
        raise RuntimeError("R0C source is not a complete PASS artifact")

    context_path = Path(args.context_artifact).resolve()
    context_document = json.loads(context_path.read_text(encoding="utf-8"))
    context_inventory = context_document.get("contexts")
    if not isinstance(context_inventory, list):
        raise RuntimeError("generalized context inventory is missing")
    context_by_id = {str(item["context_id"]): item for item in context_inventory}

    resolver = StaticGeometryResolver(
        project_root=project,
        context_artifact=context_path,
        verified_context_artifact=args.verified_context_artifact,
        field_artifact=args.field_artifact,
        scaffold_root=args.scaffold_root,
        receptor_path=args.receptor,
    )
    config = OpportunityMapConfig()
    builder = OpportunityMapBuilder(config)
    builder_source = inspect.getsource(OpportunityMapBuilder)
    module_path = Path(inspect.getsourcefile(OpportunityMapBuilder) or "").resolve()

    semantic_checks = {
        "uses_ca_to_anchor_distance": "placed.distance_to(anchor.position)" in builder_source,
        "uses_fixed_amino_acid_sidechain_reach": "_SIDECHAIN_REACH" in builder_source,
        "uses_bounded_noisy_or": "residual" in builder_source and "1.0 - contribution" in builder_source,
        "uses_phi_psi": "phi" in builder_source.lower() or "psi" in builder_source.lower(),
        "uses_explicit_rotamer_coordinates": "rotamer" in builder_source.lower(),
        "uses_receptor_hard_clash": "receptor" in builder_source.lower() and "clash" in builder_source.lower(),
        "uses_scaffold_hard_clash": "scaffold" in builder_source.lower() and "clash" in builder_source.lower(),
        "uses_current_sequence": "current_sequence" in builder_source or "sequence" in builder_source.lower(),
        "uses_simultaneous_sidechain_packing": "simultaneous" in builder_source.lower() or "packing" in builder_source.lower(),
    }

    action_rows = []
    formula_errors = []
    ca_distances = []
    radial_errors = []
    atom_margins = []
    by_currency: dict[str, Counter[str]] = defaultdict(Counter)
    verified_source_resolution_count = 0

    for record in records:
        requested_context_id = str(record["context_id"])
        source_context_id, source_context, _ = resolver._source(requested_context_id)
        if source_context_id != requested_context_id:
            verified_source_resolution_count += 1
        if str(source_context.get("context_id")) != source_context_id:
            raise RuntimeError("resolved source context identity differs")
        if source_context_id not in context_by_id:
            raise RuntimeError("resolved source context is absent from generalized artifact")

        position = int(record["position"])
        amino_acid = str(record["target_amino_acid"])
        trace = record["proposed_action_trace"]
        stored_opportunity = float(source_context["interaction_opportunity"][position][
            str(source_context.get("amino_acid_order", "ACDEFGHIKLMNPQRSTVWY")).index(amino_acid)
        ])
        if abs(stored_opportunity - float(trace["opportunity"])) > 5.0e-8:
            raise RuntimeError("R0C/source opportunity value differs")

        bundle = resolver.resolve_bundle(requested_context_id)
        ca_xyz = bundle.context.scaffold_backbone[position].ca_xyz
        residual = 1.0
        contribution_count = 0
        closest_ca_anchor_distance = None
        smallest_radial_error = None
        closest_envelope = None
        for anchor in resolver.field.anchors:
            if amino_acid not in tuple(anchor.partner_amino_acids):
                continue
            ca_anchor_distance = distance(ca_xyz, anchor.position)
            reach = float(_SIDECHAIN_REACH[amino_acid])
            radial_error = abs(ca_anchor_distance - reach)
            envelope = float(anchor.distance_tolerance) + float(config.ca_geometry_slack)
            contribution = builder._contribution(anchor, amino_acid, ca_anchor_distance)
            if contribution:
                residual *= 1.0 - float(contribution)
                contribution_count += 1
            if smallest_radial_error is None or radial_error < smallest_radial_error:
                smallest_radial_error = radial_error
                closest_ca_anchor_distance = ca_anchor_distance
                closest_envelope = envelope
        recomputed_opportunity = round(1.0 - residual, config.serialization_decimals)
        formula_error = abs(recomputed_opportunity - stored_opportunity)
        formula_errors.append(formula_error)
        if closest_ca_anchor_distance is not None:
            ca_distances.append(closest_ca_anchor_distance)
        if smallest_radial_error is not None:
            radial_errors.append(smallest_radial_error)

        atom_margin = best_atom_margin(trace)
        if atom_margin is not None:
            atom_margins.append(atom_margin)
        actual_pass = any(
            candidate.get("coarse_status") == "PASS_COARSE_GEOMETRY"
            for candidate in trace.get("candidate_metrics", [])
        )
        radial_hostable = recomputed_opportunity > 0.0
        outcome = (
            "RADIAL_PRIOR_AND_ATOM_PASS" if radial_hostable and actual_pass
            else "RADIAL_PRIOR_BUT_ATOM_UNREACHABLE" if radial_hostable
            else "NO_RADIAL_PRIOR"
        )
        by_currency[str(bool(record.get("packing_features_current"))).lower()][outcome] += 1
        action_rows.append({
            "context_id": requested_context_id,
            "source_context_id": source_context_id,
            "root_id": record.get("root_id"),
            "node_id": record.get("node_id"),
            "position": position,
            "target_amino_acid": amino_acid,
            "packing_features_current": bool(record.get("packing_features_current")),
            "stored_opportunity": stored_opportunity,
            "recomputed_ca_radial_opportunity": recomputed_opportunity,
            "formula_absolute_error": formula_error,
            "contributing_anchor_count": contribution_count,
            "fixed_sidechain_reach_angstrom": float(_SIDECHAIN_REACH[amino_acid]),
            "closest_ca_anchor_distance_angstrom": closest_ca_anchor_distance,
            "smallest_ca_radial_error_angstrom": smallest_radial_error,
            "closest_radial_envelope_angstrom": closest_envelope,
            "best_atom_level_anchor_excess_angstrom": atom_margin,
            "actual_atom_level_action_pass": actual_pass,
            "classification": outcome,
        })

    formula_reproduction_count = sum(value <= 5.0e-8 for value in formula_errors)
    radial_but_unreachable = sum(
        item["classification"] == "RADIAL_PRIOR_BUT_ATOM_UNREACHABLE" for item in action_rows
    )
    radial_and_pass = sum(
        item["classification"] == "RADIAL_PRIOR_AND_ATOM_PASS" for item in action_rows
    )
    all_formula_reproduced = formula_reproduction_count == len(action_rows)
    semantics_confirmed = (
        all_formula_reproduced
        and semantic_checks["uses_ca_to_anchor_distance"]
        and semantic_checks["uses_fixed_amino_acid_sidechain_reach"]
        and not semantic_checks["uses_explicit_rotamer_coordinates"]
        and not semantic_checks["uses_receptor_hard_clash"]
        and not semantic_checks["uses_current_sequence"]
    )

    classification = {
        "primary": "OPPORTUNITY_IS_CA_RADIAL_HOSTABILITY_PRIOR_NOT_ATOM_LEVEL_FEASIBILITY",
        "original_opportunity_formula_exactly_reproduced": all_formula_reproduced,
        "feature_semantics_mismatch_confirmed": semantics_confirmed,
        "coordinate_transform_mismatch_demonstrated": False,
        "fixed_sidechain_reach_approximation_is_direction_blind": True,
        "rotamer_orientation_is_absent_from_opportunity": not semantic_checks["uses_explicit_rotamer_coordinates"],
        "hard_clash_is_absent_from_opportunity": not (
            semantic_checks["uses_receptor_hard_clash"] or semantic_checks["uses_scaffold_hard_clash"]
        ),
        "dynamic_sequence_is_absent_from_opportunity": not semantic_checks["uses_current_sequence"],
        "simultaneous_packing_is_absent_from_opportunity": not semantic_checks["uses_simultaneous_sidechain_packing"],
        "checkpoint_reset_recommended": False,
        "threshold_relaxation_recommended": False,
        "recommended_next_stage": "121R0F_DESIGN_DYNAMIC_ATOM_LEVEL_FEASIBILITY_FEATURE_CONTRACT",
        "training_should_remain_paused": True,
    }

    result = {
        "contract": CONTRACT,
        "status": "PASS",
        "source_processing": "READ_ONLY_FORMULA_REPRODUCTION_AND_ATOM_EVIDENCE_BINDING",
        "source_r0c_sha256": hashlib.sha256(r0c_bytes).hexdigest(),
        "context_artifact_sha256": sha256_file(context_path),
        "opportunity_builder_module_path": str(module_path),
        "opportunity_builder_module_sha256": sha256_file(module_path),
        "opportunity_config": {
            name: getattr(config, name) for name in config.__dataclass_fields__
        },
        "fixed_sidechain_reach_angstrom": dict(sorted(_SIDECHAIN_REACH.items())),
        "opportunity_source_semantic_checks": semantic_checks,
        "action_count": len(action_rows),
        "verified_to_generalized_source_resolution_count": verified_source_resolution_count,
        "formula_reproduction_count": formula_reproduction_count,
        "formula_absolute_error": numeric_summary(formula_errors),
        "ca_radial_hostability_action_count": radial_but_unreachable + radial_and_pass,
        "ca_radial_but_atom_unreachable_action_count": radial_but_unreachable,
        "ca_radial_and_atom_pass_action_count": radial_and_pass,
        "ca_radial_false_positive_fraction": radial_but_unreachable / len(action_rows),
        "closest_ca_anchor_distance_angstrom": numeric_summary(ca_distances),
        "smallest_ca_radial_error_angstrom": numeric_summary(radial_errors),
        "best_atom_level_anchor_excess_angstrom": numeric_summary(atom_margins),
        "outcomes_by_packing_feature_currency": {
            key: dict(sorted(value.items())) for key, value in sorted(by_currency.items())
        },
        "classification": classification,
        "model_and_checkpoint_changed": False,
        "policy_changed": False,
        "action_mask_changed": False,
        "physical_thresholds_changed": False,
        "terminal_reward_changed": False,
        "persistent_packing_cache_written": False,
        "gpu_required": False,
        "actions": action_rows,
    }
    fingerprint_source = dict(result)
    fingerprint_source.pop("actions")
    result["audit_fingerprint"] = hashlib.sha256(canonical_bytes(fingerprint_source)).hexdigest()
    Path(args.output).write_text(
        json.dumps(result, sort_keys=True, separators=(",", ":")) + "\n",
        encoding="utf-8",
    )
    print(json.dumps({
        "status": result["status"],
        "action_count": result["action_count"],
        "formula_reproduction_count": result["formula_reproduction_count"],
        "ca_radial_but_atom_unreachable_action_count": result["ca_radial_but_atom_unreachable_action_count"],
        "classification": classification,
        "output": str(Path(args.output)),
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
