#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F3-R2
# Add a real known-packing positive-control audit for the F3 on-demand provider.
# This stage does not wire Production MCTS and does not use GPU.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report staged backup summary
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f3_r2_${stamp}"
    staged="$report/staged"
    backup="$report/backup"
    summary="$log_root/117F3_R2_SUMMARY.txt"

    mkdir -p "$staged/src/foldbindrl/mcts" "$staged/scripts/diagnostics" \
        "$staged/tests/unit/mcts" "$staged/docs/architecture" "$backup" "$log_root"

    for required in \
        pyproject.toml \
        src/foldbindrl/mcts/on_demand_packing_contract.py \
        src/foldbindrl/mcts/on_demand_rotamer_packing.py \
        src/foldbindrl/runtime/static_geometry_resolver.py; do
        if [ ! -f "$project/$required" ]; then
            {
                echo 'STAGE_117F3_R2_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
                echo "REPORT=$report"
            } | tee "$summary"
            return 41
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F3_R2_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
            echo "PYTHON=$python_bin"
        } | tee "$summary"
        return 42
    fi

    cat > "$staged/src/foldbindrl/mcts/on_demand_packing_positive_control.py" <<'PY'
"""Known-packing positive controls for the real on-demand packing provider."""

from __future__ import annotations

from dataclasses import dataclass
from typing import Any, Mapping, Sequence

from .on_demand_packing_contract import OnDemandPackingRequest


@dataclass(frozen=True, slots=True)
class KnownPackingPositiveControl:
    request: OnDemandPackingRequest
    source_packing_fingerprint: str
    source_packing_rank: int
    source_packing_score: float
    source_packed_position_count: int


def _first_valid_donor(
    *, target: str, parent: str, position: int, order: str,
    legal_mask: Sequence[Sequence[object]],
    opportunity: Sequence[Sequence[object]],
) -> str | None:
    candidates = [parent]
    candidates.extend(
        order[index]
        for index, allowed in enumerate(legal_mask[position])
        if bool(allowed) and float(opportunity[position][index]) > 0.0
    )
    for amino_acid in candidates:
        if amino_acid != target and amino_acid in order:
            return amino_acid
    return None


def build_known_packing_positive_controls(
    *, generalized_contexts: Mapping[str, Any],
    verified_contexts: Mapping[str, Any], request_limit: int = 32,
) -> tuple[KnownPackingPositiveControl, ...]:
    """Build one-step proposals whose resulting sequence has known packing support."""
    if request_limit < 1:
        raise ValueError("positive-control request limit must be positive")
    sources = generalized_contexts.get("contexts")
    statics = generalized_contexts.get("scaffolds")
    verified = verified_contexts.get("contexts")
    if not all(isinstance(value, list) for value in (sources, statics, verified)):
        raise ValueError("positive-control context inventories are absent")
    source_by_id = {str(value["context_id"]): value for value in sources}
    static_by_id = {str(value["scaffold_static_id"]): value for value in statics}
    result: list[KnownPackingPositiveControl] = []
    observed_requests: set[str] = set()
    ordered_contexts = sorted(
        verified,
        key=lambda value: (int(value.get("packing_rank", 10**9)), str(value["context_id"])),
    )
    for context in ordered_contexts:
        source = source_by_id.get(str(context.get("source_context_id", "")))
        if source is None:
            raise ValueError("verified context source is absent")
        static = static_by_id.get(str(source.get("scaffold_static_id", "")))
        if static is None:
            raise ValueError("verified context static scaffold is absent")
        parent = str(context["parent_sequence"])
        order = str(context["amino_acid_order"])
        legal_mask = static["legal_action_mask"]
        opportunity = source["interaction_opportunity"]
        alternatives = sorted(
            context["packing_alternatives"],
            key=lambda value: (
                -int(value["packed_position_count"]),
                -float(value["packing_score"]),
                str(value["packing_fingerprint"]),
            ),
        )
        for alternative in alternatives:
            proposed_values = list(parent)
            assignments = sorted(
                alternative["assignments"],
                key=lambda value: int(value["residue_index_zero_based"]),
            )
            for assignment in assignments:
                proposed_values[int(assignment["residue_index_zero_based"])] = str(
                    assignment["amino_acid"]
                )
            proposed = "".join(proposed_values)
            for assignment in assignments:
                position = int(assignment["residue_index_zero_based"])
                target = str(assignment["amino_acid"])
                if position <= 0 or position >= len(proposed) - 1:
                    continue
                donor = _first_valid_donor(
                    target=target, parent=parent[position], position=position, order=order,
                    legal_mask=legal_mask, opportunity=opportunity,
                )
                if donor is None:
                    continue
                current_values = list(proposed)
                current_values[position] = donor
                request = OnDemandPackingRequest.create(
                    context_id=str(context["context_id"]),
                    scaffold_id=str(context["scaffold_id"]),
                    pose_id=str(context["pose_id"]),
                    current_sequence="".join(current_values),
                    position=position,
                    target_amino_acid=target,
                    remaining_budget=12,
                    mutation_history=(),
                )
                if request.request_fingerprint in observed_requests:
                    continue
                observed_requests.add(request.request_fingerprint)
                result.append(KnownPackingPositiveControl(
                    request=request,
                    source_packing_fingerprint=str(alternative["packing_fingerprint"]),
                    source_packing_rank=int(context.get("packing_rank", 0)),
                    source_packing_score=float(alternative["packing_score"]),
                    source_packed_position_count=int(alternative["packed_position_count"]),
                ))
                if len(result) >= request_limit:
                    return tuple(result)
    if not result:
        raise ValueError("no one-step known-packing positive controls were found")
    return tuple(result)
PY

    cat > "$staged/scripts/diagnostics/audit_on_demand_packing_positive_controls.py" <<'PY'
#!/usr/bin/env python3
"""Audit recovery of known simultaneous packings through the F3 runtime chain."""

from __future__ import annotations

import argparse
from collections import Counter
import json
from pathlib import Path
import statistics
import sys

from foldbindrl.mcts.on_demand_packing_positive_control import (
    build_known_packing_positive_controls,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path: Path):
    with path.open(encoding="utf-8") as handle:
        value = json.load(handle)
    if not isinstance(value, dict):
        raise ValueError("artifact root must be an object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--request-limit", default=32, type=int)
    parser.add_argument("--minimum-feasible-count", default=1, type=int)
    parser.add_argument("--candidate-limit", default=16, type=int)
    parser.add_argument("--cumulative-probability", default=0.99, type=float)
    args = parser.parse_args(argv)
    try:
        if args.minimum_feasible_count < 1:
            raise ValueError("minimum feasible count must be positive")
        contexts = load(args.context_artifact.resolve())
        verified = load(args.verified_context_artifact.resolve())
        controls = build_known_packing_positive_controls(
            generalized_contexts=contexts,
            verified_contexts=verified,
            request_limit=args.request_limit,
        )
        resolver = StaticGeometryResolver(
            project_root=args.project_root,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        config = OnDemandRotamerPackingConfig(
            maximum_candidates_per_amino_acid=args.candidate_limit,
            cumulative_probability=args.cumulative_probability,
        )
        with BBDepOnDemandPackingProvider(
            project_root=args.project_root,
            resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=config,
        ) as raw:
            provider = CachedOnDemandPackingProvider(raw)
            evaluated = []
            for control in controls:
                geometry = resolver.resolve(control.request.context_id)
                first = provider.evaluate(control.request, geometry)
                second = provider.evaluate(control.request, geometry)
                if first.decision_fingerprint != second.decision_fingerprint:
                    raise ValueError("positive-control cache replay is non-deterministic")
                evaluated.append((control, first))
        feasible = [(control, value) for control, value in evaluated if value.feasible]
        if len(feasible) < args.minimum_feasible_count:
            raise ValueError(
                "known-packing positive controls were not recovered: "
                f"feasible={len(feasible)}, required={args.minimum_feasible_count}, "
                f"reasons={dict(Counter(value.reason for _, value in evaluated))}"
            )
        reasons = Counter(value.reason for _, value in evaluated)
        candidate_counts = [value.evaluated_candidate_count for _, value in evaluated]
        result = {
            "status": "PASS",
            "audit_contract": "known-packing-on-demand-positive-control-audit-v1",
            "provider_id": provider.provider_id,
            "positive_control_request_count": len(evaluated),
            "positive_control_feasible_count": len(feasible),
            "positive_control_infeasible_count": len(evaluated) - len(feasible),
            "positive_control_recovery_fraction": len(feasible) / len(evaluated),
            "decision_reason_counts": dict(sorted(reasons.items())),
            "distinct_context_count": len({x.request.context_id for x, _ in evaluated}),
            "real_bbdep_called": sum(candidate_counts) > 0,
            "real_simultaneous_packing_observed": True,
            "proposal_containment_gate_observed": all(
                value.packing_fingerprints for _, value in feasible
            ),
            "evaluated_candidate_count_total": sum(candidate_counts),
            "evaluated_candidate_count_median": statistics.median(candidate_counts),
            "source_packing_fingerprint_count": len({
                control.source_packing_fingerprint for control, _ in evaluated
            }),
            "recovered_context_ids": sorted({
                control.request.context_id for control, _ in feasible
            }),
            "recovered_request_fingerprints": sorted(
                control.request.request_fingerprint for control, _ in feasible
            ),
            "production_mcts_wired": False,
            "packing_action_mask_behavior_changed": False,
            "gpu_required": False,
        }
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat > "$staged/tests/unit/mcts/test_on_demand_packing_positive_control.py" <<'PY'
from foldbindrl.mcts.on_demand_packing_positive_control import (
    build_known_packing_positive_controls,
)


def test_positive_control_proposal_reconstructs_known_packing_sequence():
    generalized = {
        "contexts": [{
            "context_id": "source", "scaffold_static_id": "static",
            "interaction_opportunity": [[0.0] * 20 for _ in range(4)],
        }],
        "scaffolds": [{
            "scaffold_static_id": "static", "amino_acid_order": "ACDEFGHIKLMNPQRSTVWY",
            "legal_action_mask": [[True] * 20 for _ in range(4)],
        }],
    }
    order = "ACDEFGHIKLMNPQRSTVWY"
    generalized["contexts"][0]["interaction_opportunity"][1][order.index("E")] = 1.0
    generalized["contexts"][0]["interaction_opportunity"][1][order.index("A")] = 0.5
    generalized["contexts"][0]["interaction_opportunity"][2][order.index("R")] = 1.0
    verified = {"contexts": [{
        "context_id": "verified", "source_context_id": "source",
        "scaffold_id": "HHH", "pose_id": "pose", "packing_rank": 1,
        "parent_sequence": "AAAA", "amino_acid_order": order,
        "packing_alternatives": [{
            "packing_fingerprint": "f" * 64, "packing_score": 2.0,
            "packed_position_count": 2,
            "assignments": [
                {"residue_index_zero_based": 1, "amino_acid": "E"},
                {"residue_index_zero_based": 2, "amino_acid": "R"},
            ],
        }],
    }]}
    controls = build_known_packing_positive_controls(
        generalized_contexts=generalized, verified_contexts=verified, request_limit=4,
    )
    assert controls
    first = controls[0].request
    proposed = (
        first.current_sequence[:first.position] + first.target_amino_acid
        + first.current_sequence[first.position + 1:]
    )
    assert proposed == "AERA"
    assert controls[0].source_packing_fingerprint == "f" * 64
PY

    cat > "$staged/docs/architecture/on_demand_packing_positive_control_audit_v1.md" <<'MD'
# On-demand Packing Positive-control Audit v1

Stage 117F3-R2 validates the success branch of the F3 runtime without changing any
physical threshold. It reads the immutable packing alternatives in the eleven
rotamer-verified contexts, reconstructs each sequence supported by a historical real
simultaneous packing, and creates a one-step mutation whose proposed sequence returns to
that known-supported state.

The audit then recomputes BBDep candidates, explicit side-chain coordinates, coarse and
directional geometry, and simultaneous packing using `candidate_limit=16` and
`cumulative_probability=0.99`, matching the deep rotamer coverage stage. Passing requires
at least one proposal-containing real packing. Historical fingerprints are provenance,
not substituted as new runtime decisions.

This is a CPU audit. It does not wire Production MCTS, change the packing action mask,
resume Explore02, alter terminal rewards, create replay, train a model, or promote a
checkpoint. Stage 117F4 remains the Production MCTS integration boundary.
MD

    local relative target
    for relative in \
        src/foldbindrl/mcts/on_demand_packing_positive_control.py \
        scripts/diagnostics/audit_on_demand_packing_positive_controls.py \
        tests/unit/mcts/test_on_demand_packing_positive_control.py \
        docs/architecture/on_demand_packing_positive_control_audit_v1.md; do
        target="$project/$relative"
        mkdir -p "$(dirname "$target")"
        if [ -f "$target" ]; then
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "$relative" >> "$backup/CREATED_FILES.txt"
        fi
        install -m 0644 "$staged/$relative" "$target" || install_rc=1
    done
    chmod 750 "$project/scripts/diagnostics/audit_on_demand_packing_positive_controls.py" \
        || install_rc=1

    if [ "$install_rc" -eq 0 ]; then
        "$python_bin" -m py_compile \
            "$project/src/foldbindrl/mcts/on_demand_packing_positive_control.py" \
            "$project/scripts/diagnostics/audit_on_demand_packing_positive_controls.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_positive_control.py" \
            > "$report/syntax.log" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            > "$report/import.log" 2>&1 || import_rc=$?
from foldbindrl.mcts.on_demand_packing_positive_control import (
    KnownPackingPositiveControl, build_known_packing_positive_controls,
)
print("KNOWN_PACKING_POSITIVE_CONTROL_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            "$project/tests/unit/mcts/test_on_demand_rotamer_packing.py" \
            "$project/tests/unit/mcts/test_on_demand_rotamer_runtime_document.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_positive_control.py" \
            > "$report/tests.log" 2>&1 || test_rc=$?
    fi

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        while IFS= read -r -d '' target; do
            relative="${target#"$backup/"}"
            [ "$relative" = "CREATED_FILES.txt" ] && continue
            mkdir -p "$(dirname "$project/$relative")"
            cp -p "$target" "$project/$relative"
        done < <(find "$backup" -type f -print0)
        {
            echo 'STAGE_117F3_R2_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
        } | tee "$summary"
        return 43
    fi

    {
        echo 'STAGE_117F3_R2_STATUS=PASS'
        echo 'KNOWN_PACKING_POSITIVE_CONTROL_BUILDER_READY=true'
        echo 'REAL_SUCCESS_BRANCH_AUDIT_READY=true'
        echo 'DEEP_ROTAMER_COVERAGE_PARAMETERS_REUSED=true'
        echo 'HISTORICAL_PACKING_FINGERPRINTS_PROVENANCE_ONLY=true'
        echo 'REAL_POSITIVE_CONTROL_EXECUTION_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'PACKING_ACTION_MASK_BEHAVIOR_UNCHANGED=true'
        echo 'EXPLORE02_RESUMED=false'
        echo 'GPU_REQUIRED=false'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
    } | tee "$summary"
}

main "$@"
exit $?
