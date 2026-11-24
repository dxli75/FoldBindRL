#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F3
# Real BBDep -> coordinate expansion -> coarse/directional geometry -> simultaneous
# side-chain packing provider behind the Stage 117F1 on-demand contract.
# Production MCTS remains untouched until Stage 117F4.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report staged backup summary
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f3_${stamp}"
    staged="$report/staged"
    backup="$report/backup"
    summary="$log_root/117F3_SUMMARY.txt"

    mkdir -p "$staged/src/foldbindrl/mcts" "$staged/scripts/diagnostics" \
        "$staged/tests/unit/mcts" "$staged/docs/architecture" "$backup" "$log_root"
    : >"$report/install.log"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F3_STATUS=FAIL'
            echo 'REASON=PROJECT_OR_PYTHON_INVALID'
            echo "PROJECT=$project"
            echo "PYTHON=$python_bin"
            echo "REPORT=$report"
        } | tee "$summary"
        return 11731
    fi
    for required in \
        src/foldbindrl/runtime/static_geometry.py \
        src/foldbindrl/runtime/static_geometry_resolver.py \
        src/foldbindrl/mcts/on_demand_packing_contract.py \
        src/foldbindrl/rotamer_library/bbdep_candidate.py \
        src/foldbindrl/rotamer_library/coordinate_expander.py \
        src/foldbindrl/rotamer_library/geometric_screen.py \
        src/foldbindrl/rotamer_library/directional_geometry.py \
        src/foldbindrl/rotamer_library/simultaneous_packing.py; do
        if [ ! -f "$project/$required" ]; then
            {
                echo 'STAGE_117F3_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
                echo "REPORT=$report"
            } | tee "$summary"
            return 11732
        fi
    done

    cat >"$staged/src/foldbindrl/mcts/on_demand_rotamer_packing.py" <<'PY'
"""Real on-demand physical feasibility provider for bounded MCTS proposals.

For one dynamic sequence-state mutation, the provider reconstructs context-wide
side-chain candidates from the audited BBDep2010 index, expands explicit heavy-atom
coordinates, applies coarse and directional target geometry, and invokes the existing
SimultaneousSidechainPacker. A proposal is feasible only when a returned simultaneous
packing explicitly contains the requested position/amino-acid assignment.
"""

from __future__ import annotations

import hashlib
import json
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.rotamer_library.bbdep_candidate import (
    BBDepCandidateProvider, candidate_to_document,
)
from foldbindrl.rotamer_library.coordinate_expander import (
    BiopythonRotamerCoordinateExpander, expanded_rotamer_to_document,
)
from foldbindrl.rotamer_library.directional_geometry import (
    DirectionalInteractionEvaluator, INTERACTION_PASS_STATUS,
    receptor_aromatic_normals,
)
from foldbindrl.rotamer_library.geometric_screen import (
    ExplicitRotamerGeometricScreen, GeometricAnchor, HeavyAtom, PASS_STATUS,
)
from foldbindrl.rotamer_library.simultaneous_packing import (
    SimultaneousPackingConfig, SimultaneousSidechainPacker,
)
from foldbindrl.runtime.static_geometry import StaticGeometryContext
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

from .on_demand_packing_contract import (
    OnDemandPackingDecision, OnDemandPackingDecisionCache,
    OnDemandPackingError, OnDemandPackingRequest,
)


ON_DEMAND_ROTAMER_PACKING_PROVIDER_CONTRACT = "bbdep2010-on-demand-packing-provider-v1"
GENERALIZED_CONTEXT_CONTRACT = "generalized-multi-scaffold-pose-context-collection-v1"
VERIFIED_CONTEXT_CONTRACT = "rotamer-verified-mcts-context-collection-v1"


class OnDemandRotamerPackingError(OnDemandPackingError):
    pass


def _load_content_addressed(path: str | Path, contract: str) -> tuple[Path, Mapping[str, Any]]:
    source = Path(path).expanduser().resolve(strict=False)
    if not source.is_file() or len(source.stem) != 64 or sha256_file(source) != source.stem:
        raise OnDemandRotamerPackingError("artifact is absent or not content addressed")
    try:
        value = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise OnDemandRotamerPackingError(f"artifact is not valid JSON: {error}") from error
    if not isinstance(value, dict) or value.get("contract") != contract:
        raise OnDemandRotamerPackingError("artifact contract differs")
    return source, value


@dataclass(frozen=True, slots=True)
class OnDemandRotamerPackingConfig:
    maximum_candidates_per_amino_acid: int = 8
    cumulative_probability: float = 0.95
    probability_floor: float = 0.0
    maximum_active_positions: int = 16
    hard_clash_distance_angstrom: float = 1.80
    minimum_packed_positions: int = 2
    maximum_candidates_per_position: int = 12
    solution_limit_per_request: int = 16
    search_node_limit_per_request: int = 500000

    def __post_init__(self) -> None:
        if min(
            self.maximum_candidates_per_amino_acid, self.maximum_active_positions,
            self.minimum_packed_positions, self.maximum_candidates_per_position,
            self.solution_limit_per_request, self.search_node_limit_per_request,
        ) < 1:
            raise OnDemandRotamerPackingError("provider integer limits must be positive")
        if not 0.0 < self.cumulative_probability <= 1.0:
            raise OnDemandRotamerPackingError("cumulative probability must be in (0, 1]")
        if not 0.0 <= self.probability_floor <= 1.0:
            raise OnDemandRotamerPackingError("probability floor must be in [0, 1]")
        if self.hard_clash_distance_angstrom <= 0.0:
            raise OnDemandRotamerPackingError("hard-clash threshold must be positive")


def _proposal_solution_fingerprints(
    packed: Mapping[str, Any], *, position: int, amino_acid: str,
) -> tuple[str, ...]:
    """Return only real packing solutions that explicitly contain the proposal."""
    nodes = {str(value["node_id"]): value for value in packed.get("nodes", ())}
    result = []
    for solution in packed.get("solutions", ()):
        matched = False
        for node_id in solution.get("candidate_node_ids", ()):
            node = nodes.get(str(node_id))
            if node is not None \
                    and int(node["residue_index_zero_based"]) == int(position) \
                    and str(node["amino_acid"]) == str(amino_acid):
                matched = True
                break
        if matched:
            result.append(str(solution["packing_fingerprint"]))
    return tuple(sorted(set(result)))


class BBDepOnDemandPackingProvider:
    """Sequence-conditioned real physical-feasibility provider.

    It receives bounded proposals; it never enumerates the MCTS legal action universe.
    """

    def __init__(
        self,
        *,
        project_root: str | Path,
        resolver: StaticGeometryResolver,
        context_artifact: str | Path,
        verified_context_artifact: str | Path,
        index_artifact: str | Path,
        geometry_audit_artifact: str | Path,
        config: OnDemandRotamerPackingConfig | None = None,
    ) -> None:
        self.project_root = Path(project_root).expanduser().resolve(strict=False)
        self.resolver = resolver
        self.config = config or OnDemandRotamerPackingConfig()
        context_path, contexts = _load_content_addressed(
            context_artifact, GENERALIZED_CONTEXT_CONTRACT,
        )
        _, verified = _load_content_addressed(
            verified_context_artifact, VERIFIED_CONTEXT_CONTRACT,
        )
        if verified.get("source_context_artifact_sha256") != context_path.stem:
            raise OnDemandRotamerPackingError("verified/source context provenance differs")
        source_values = contexts.get("contexts")
        static_values = contexts.get("scaffolds")
        verified_values = verified.get("contexts")
        if not all(isinstance(value, list) for value in (
            source_values, static_values, verified_values,
        )):
            raise OnDemandRotamerPackingError("context inventories are absent")
        self._sources = {str(value["context_id"]): value for value in source_values}
        self._statics = {str(value["scaffold_static_id"]): value for value in static_values}
        self._verified = {str(value["context_id"]): value for value in verified_values}
        if len(self._sources) != len(source_values) or len(self._statics) != len(static_values) \
                or len(self._verified) != len(verified_values):
            raise OnDemandRotamerPackingError("context identities are duplicated")

        self._candidate_provider = BBDepCandidateProvider(
            project_root=self.project_root, index_artifact=index_artifact,
        )
        self._expander = BiopythonRotamerCoordinateExpander(
            project_root=self.project_root,
            geometry_audit_artifact=geometry_audit_artifact,
        )
        self._coarse = ExplicitRotamerGeometricScreen()
        self._directional = DirectionalInteractionEvaluator()
        self._packer = SimultaneousSidechainPacker(SimultaneousPackingConfig(
            hard_clash_distance_angstrom=self.config.hard_clash_distance_angstrom,
            minimum_packed_positions=self.config.minimum_packed_positions,
            maximum_candidates_per_position=self.config.maximum_candidates_per_position,
            solution_limit_per_context=self.config.solution_limit_per_request,
            search_node_limit_per_context=self.config.search_node_limit_per_request,
        ))
        self._aromatic_normals = receptor_aromatic_normals(self.resolver.receptor_path)
        identity = {
            "contract": ON_DEMAND_ROTAMER_PACKING_PROVIDER_CONTRACT,
            "context_artifact_sha256": context_path.stem,
            "verified_context_artifact_sha256": Path(verified_context_artifact).stem,
            "index_artifact_sha256": self._candidate_provider.artifact_sha256,
            "geometry_audit_sha256": self._expander.geometry_audit_sha256,
            "interaction_field_sha256": self.resolver.field.artifact_sha256,
            "config": asdict(self.config),
        }
        self._provider_fingerprint = hashlib.sha256(canonical(identity)).hexdigest()
        self._provider_id = (
            f"{ON_DEMAND_ROTAMER_PACKING_PROVIDER_CONTRACT}:"
            f"{self._provider_fingerprint}"
        )

    @property
    def provider_id(self) -> str:
        return self._provider_id

    @property
    def provider_fingerprint(self) -> str:
        return self._provider_fingerprint

    def close(self) -> None:
        self._candidate_provider.close()

    def __enter__(self) -> "BBDepOnDemandPackingProvider":
        return self

    def __exit__(self, *_: object) -> None:
        self.close()

    def _documents(
        self, request: OnDemandPackingRequest,
    ) -> tuple[Mapping[str, Any], Mapping[str, Any], Mapping[str, Any]]:
        verified = self._verified.get(request.context_id)
        if verified is None:
            raise OnDemandRotamerPackingError("request does not reference a verified context")
        source_id = str(verified.get("source_context_id", ""))
        source = self._sources.get(source_id)
        if source is None:
            raise OnDemandRotamerPackingError("verified source context is absent")
        static = self._statics.get(str(source.get("scaffold_static_id", "")))
        if static is None:
            raise OnDemandRotamerPackingError("source static scaffold is absent")
        if request.scaffold_id != str(source.get("scaffold_id")) \
                or request.pose_id != str(source.get("pose_id")):
            raise OnDemandRotamerPackingError("request context/scaffold/pose identity differs")
        return verified, source, static

    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision:
        if geometry.context_id != request.context_id \
                or geometry.scaffold_id != request.scaffold_id \
                or geometry.pose_id != request.pose_id:
            raise OnDemandRotamerPackingError("request/static geometry identity differs")
        verified, source, static = self._documents(request)
        bundle = self.resolver.resolve_bundle(request.context_id)
        if bundle.context.geometry_fingerprint != geometry.geometry_fingerprint:
            raise OnDemandRotamerPackingError("provided/resolved static geometry differs")

        sequence = request.current_sequence
        length = int(static.get("length", len(sequence)))
        order = str(static.get("amino_acid_order", ""))
        legal_mask = static.get("legal_action_mask")
        opportunity = source.get("interaction_opportunity")
        labels = source.get("residue_labels")
        if len(sequence) != length or order != "ACDEFGHIKLMNPQRSTVWY" \
                or not isinstance(legal_mask, list) or not isinstance(opportunity, list) \
                or not isinstance(labels, list) \
                or len(legal_mask) != length or len(opportunity) != length \
                or len(labels) != length:
            raise OnDemandRotamerPackingError("dynamic sequence/context Lx20 dimensions differ")
        aa_index = order.index(request.target_amino_acid)
        if not bool(legal_mask[request.position][aa_index]):
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_TOPOLOGY_LEGAL_MASK", evaluated_candidate_count=0,
            )
        if float(opportunity[request.position][aa_index]) <= 0.0:
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_NO_TARGET_INTERACTION_OPPORTUNITY", evaluated_candidate_count=0,
            )

        proposed = sequence[:request.position] + request.target_amino_acid + sequence[request.position + 1:]
        eligible = []
        for position, amino_acid in enumerate(proposed):
            index = order.index(amino_acid)
            if position <= 0 or position >= length - 1:
                continue
            if bool(legal_mask[position][index]) and float(opportunity[position][index]) > 0.0:
                eligible.append((float(opportunity[position][index]), position, amino_acid))
        if not any(position == request.position for _, position, _ in eligible):
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_PROPOSAL_NOT_CONTEXT_ACTIVE", evaluated_candidate_count=0,
            )
        eligible.sort(key=lambda value: (
            value[1] != request.position, -value[0], value[1], value[2],
        ))
        eligible = eligible[:self.config.maximum_active_positions]

        receptor_atoms = tuple(HeavyAtom(
            f"{value.chain_id}:{value.residue_label}:{value.atom_name}",
            value.element, value.xyz,
        ) for value in geometry.receptor_atoms)
        anchors = tuple(GeometricAnchor(
            anchor.candidate_id, anchor.interaction_kind.value,
            tuple(anchor.partner_amino_acids), anchor.position.as_tuple(),
            float(anchor.distance_tolerance), float(anchor.weight),
            anchor.direction is not None,
        ) for anchor in self.resolver.field.anchors)

        directional_ready = []
        evaluated_count = 0
        for opportunity_value, position, amino_acid in eligible:
            residue_geometry = bundle.residues[position]
            if residue_geometry.phi_degrees is None or residue_geometry.psi_degrees is None:
                continue
            frame = geometry.scaffold_backbone[position]
            excluded_label = frame.residue_label
            scaffold_atoms = tuple(HeavyAtom(
                f"{value.residue_label}:{value.atom_name}", value.element, value.xyz,
            ) for value in bundle.scaffold_backbone_atoms
                if not (
                    value.residue_label == excluded_label
                    and value.atom_name in {"N", "CA", "C"}
                ))
            collection = self._candidate_provider.select(
                amino_acid,
                residue_geometry.phi_degrees,
                residue_geometry.psi_degrees,
                maximum_candidates=self.config.maximum_candidates_per_amino_acid,
                cumulative_probability=self.config.cumulative_probability,
                probability_floor=self.config.probability_floor,
            )
            for candidate in collection.candidates:
                evaluated_count += 1
                expanded = self._expander.expand(
                    candidate, n_xyz=frame.n_xyz, ca_xyz=frame.ca_xyz, c_xyz=frame.c_xyz,
                )
                coarse = self._coarse.screen(
                    expanded, receptor_atoms=receptor_atoms,
                    scaffold_backbone_atoms=scaffold_atoms, anchors=anchors,
                )
                if coarse.status != PASS_STATUS:
                    continue
                record = {
                    "context_id": request.context_id,
                    "scaffold_id": request.scaffold_id,
                    "pose_id": request.pose_id,
                    "residue_index_zero_based": position,
                    "residue_label": str(labels[position]),
                    "amino_acid": amino_acid,
                    "opportunity": opportunity_value,
                    "candidate": candidate_to_document(candidate),
                    "expanded_rotamer": expanded_rotamer_to_document(expanded),
                    "coarse_decision": asdict(coarse),
                }
                directional = self._directional.evaluate(
                    record, anchors=self.resolver.field.anchors,
                    target_aromatic_normals=self._aromatic_normals,
                )
                if directional["status"] == INTERACTION_PASS_STATUS:
                    record["directional_evaluation"] = directional
                    directional_ready.append(record)

        if not any(
            int(value["residue_index_zero_based"]) == request.position
            and str(value["amino_acid"]) == request.target_amino_acid
            for value in directional_ready
        ):
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_PROPOSED_ROTAMER_GEOMETRY",
                evaluated_candidate_count=evaluated_count,
            )
        if len({int(value["residue_index_zero_based"]) for value in directional_ready}) \
                < self.config.minimum_packed_positions:
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_INSUFFICIENT_SIMULTANEOUS_POSITIONS",
                evaluated_candidate_count=evaluated_count,
            )
        packed = self._packer.pack_context(directional_ready)
        fingerprints = _proposal_solution_fingerprints(
            packed, position=request.position, amino_acid=request.target_amino_acid,
        )
        if not fingerprints:
            return OnDemandPackingDecision.create(
                request=request, provider_id=self.provider_id, feasible=False,
                reason="REJECT_NO_PROPOSAL_CONTAINING_SIMULTANEOUS_PACKING",
                evaluated_candidate_count=evaluated_count,
            )
        return OnDemandPackingDecision.create(
            request=request, provider_id=self.provider_id, feasible=True,
            reason="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
            packing_fingerprints=fingerprints,
            evaluated_candidate_count=evaluated_count,
        )


class CachedOnDemandPackingProvider:
    """Run-local deterministic cache over the real provider."""

    def __init__(
        self, provider: BBDepOnDemandPackingProvider,
        cache: OnDemandPackingDecisionCache | None = None,
    ) -> None:
        self.provider = provider
        self.cache = cache or OnDemandPackingDecisionCache()

    @property
    def provider_id(self) -> str:
        return self.provider.provider_id

    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision:
        incumbent = self.cache.get(request)
        if incumbent is not None:
            return incumbent
        return self.cache.put(request, self.provider.evaluate(request, geometry))


__all__ = [
    "ON_DEMAND_ROTAMER_PACKING_PROVIDER_CONTRACT",
    "OnDemandRotamerPackingError", "OnDemandRotamerPackingConfig",
    "BBDepOnDemandPackingProvider", "CachedOnDemandPackingProvider",
]
PY

    cat >"$staged/scripts/diagnostics/smoke_real_on_demand_packing.py" <<'PY'
#!/usr/bin/env python3
"""Execute real on-demand packing on legal actions outside the old packing mask."""

from __future__ import annotations

import argparse
import json
import statistics
import sys
from collections import Counter
from pathlib import Path

from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def load(path: Path) -> dict:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError("artifact must contain one JSON object")
    return value


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--request-limit", default=8, type=int)
    parser.add_argument("--candidate-limit", default=8, type=int)
    parser.add_argument("--cumulative-probability", default=0.95, type=float)
    args = parser.parse_args(argv)
    try:
        if args.request_limit < 1:
            raise ValueError("request limit must be positive")
        contexts = load(args.context_artifact.resolve())
        verified = load(args.verified_context_artifact.resolve())
        roots = load(args.packing_root_artifact.resolve())
        source_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
        static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
        verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        root_values = sorted(roots["roots"], key=lambda value: str(value["root_id"]))
        requests = []
        for root in root_values:
            context_id = str(root["context_id"])
            verified_context = verified_by_id[context_id]
            source = source_by_id[str(verified_context["source_context_id"])]
            static = static_by_id[str(source["scaffold_static_id"])]
            order = str(static["amino_acid_order"])
            old_mask = verified_context["rotamer_verified_action_mask"]
            sequence = str(root["sequence"])
            options = []
            for position, row in enumerate(static["legal_action_mask"]):
                if position <= 0 or position >= len(sequence) - 1:
                    continue
                for aa_index, allowed in enumerate(row):
                    aa = order[aa_index]
                    score = float(source["interaction_opportunity"][position][aa_index])
                    if allowed and score > 0.0 and aa != sequence[position]:
                        outside_old_mask = not bool(old_mask[position][aa_index])
                        options.append((not outside_old_mask, -score, position, aa))
            if not options:
                continue
            _, _, position, aa = sorted(options)[0]
            requests.append(OnDemandPackingRequest.create(
                context_id=context_id,
                scaffold_id=str(root["scaffold_id"]),
                pose_id=str(root["pose_id"]),
                current_sequence=sequence,
                position=position,
                target_amino_acid=aa,
                remaining_budget=int(root["initial_mcts_state"]["remaining_budget"]),
                mutation_history=tuple(root["initial_mcts_state"].get("mutation_history", ())),
            ))
            if len(requests) >= args.request_limit:
                break
        if not requests:
            raise ValueError("no legal positive-opportunity smoke requests were found")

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
            decisions = []
            for request in requests:
                geometry = resolver.resolve(request.context_id)
                first = provider.evaluate(request, geometry)
                second = provider.evaluate(request, geometry)
                if first.decision_fingerprint != second.decision_fingerprint:
                    raise ValueError("cached on-demand decision is non-deterministic")
                decisions.append((request, first))
            reasons = Counter(value.reason for _, value in decisions)
            counts = [value.evaluated_candidate_count for _, value in decisions]
            result = {
                "status": "PASS",
                "provider_id": provider.provider_id,
                "request_count": len(decisions),
                "distinct_context_count": len({value.context_id for value, _ in decisions}),
                "feasible_count": sum(value.feasible for _, value in decisions),
                "infeasible_count": sum(not value.feasible for _, value in decisions),
                "decision_reason_counts": dict(sorted(reasons.items())),
                "evaluated_candidate_count_total": sum(counts),
                "evaluated_candidate_count_median": statistics.median(counts),
                "real_bbdep_called": sum(counts) > 0,
                "real_simultaneous_packing_observed": any(value.feasible for _, value in decisions),
                "decision_cache_count": len(provider.cache),
                "packing_role": "PHYSICAL_FEASIBILITY_VALIDATOR_NOT_ACTION_UNIVERSE",
                "production_mcts_wired": False,
                "packing_action_mask_behavior_changed": False,
            }
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, ensure_ascii=False))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$staged/tests/unit/mcts/test_on_demand_rotamer_packing.py" <<'PY'
import pytest

from foldbindrl.mcts.on_demand_rotamer_packing import (
    OnDemandRotamerPackingConfig, OnDemandRotamerPackingError,
    _proposal_solution_fingerprints,
)


def test_only_solutions_containing_requested_assignment_are_returned():
    packed = {
        "nodes": [
            {"node_id": "a", "residue_index_zero_based": 3, "amino_acid": "K"},
            {"node_id": "b", "residue_index_zero_based": 7, "amino_acid": "E"},
            {"node_id": "c", "residue_index_zero_based": 3, "amino_acid": "R"},
        ],
        "solutions": [
            {"packing_fingerprint": "1" * 64, "candidate_node_ids": ["a", "b"]},
            {"packing_fingerprint": "2" * 64, "candidate_node_ids": ["b", "c"]},
        ],
    }
    assert _proposal_solution_fingerprints(packed, position=3, amino_acid="K") == ("1" * 64,)
    assert _proposal_solution_fingerprints(packed, position=3, amino_acid="R") == ("2" * 64,)
    assert _proposal_solution_fingerprints(packed, position=5, amino_acid="K") == ()


def test_provider_config_rejects_unbounded_or_invalid_sampling():
    with pytest.raises(OnDemandRotamerPackingError):
        OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=0)
    with pytest.raises(OnDemandRotamerPackingError):
        OnDemandRotamerPackingConfig(cumulative_probability=1.1)
PY

    cat >"$staged/docs/architecture/real_on_demand_rotamer_packing_provider_v1.md" <<'MD'
# Real On-demand Rotamer/Packing Provider v1

Stage 117F3 implements the Stage 117F1 provider protocol using the already audited
production component chain:

`BBDep2010 query -> explicit heavy-atom coordinate expansion -> coarse clash/anchor
screen -> directional interaction geometry -> SimultaneousSidechainPacker.pack_context`.

The request binds the full current sequence, mutation history and proposed action. The
provider changes the requested residue in a private proposed sequence, regenerates
rotamers for every currently active positive-opportunity position, and runs simultaneous
packing. A decision is feasible only when a real returned solution explicitly contains
the requested position/amino-acid. A packing created only by other positions cannot
approve the action.

This provider validates a bounded action set selected by Policy/PUCT. It does not define
the legal action universe. Stage 117F3 does not change `packing_puct_executor.py`, the
old packing action mask, terminal rewards, backups, replay, training or promotion. Stage
117F4 must wire bounded proposal evaluation into Production MCTS before Explore02 resumes.
MD

    local relative target
    for relative in \
        src/foldbindrl/mcts/on_demand_rotamer_packing.py \
        scripts/diagnostics/smoke_real_on_demand_packing.py \
        tests/unit/mcts/test_on_demand_rotamer_packing.py \
        docs/architecture/real_on_demand_rotamer_packing_provider_v1.md; do
        target="$project/$relative"
        mkdir -p "$(dirname "$target")"
        if [ -f "$target" ]; then
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "$relative" >>"$backup/CREATED_FILES.txt"
        fi
        install -m 0644 "$staged/$relative" "$target" >>"$report/install.log" 2>&1 || install_rc=1
    done
    chmod 750 "$project/scripts/diagnostics/smoke_real_on_demand_packing.py" \
        >>"$report/install.log" 2>&1 || install_rc=1

    cat >"$report/activate_exports.py" <<'PY'
from pathlib import Path
import shutil
import sys

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()
relative = "src/foldbindrl/mcts/__init__.py"
path = project / relative
addition = '''
# Stage 117F3 real on-demand rotamer/packing provider exports.
from .on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider,
    CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
    OnDemandRotamerPackingError,
)
'''
text = path.read_text(encoding="utf-8") if path.exists() else ""
marker = addition.strip().splitlines()[0]
if marker not in text:
    destination = backup / relative
    destination.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        shutil.copy2(path, destination)
    else:
        (backup / "CREATED_FILES.txt").open("a", encoding="utf-8").write(relative + "\n")
    path.write_text(text.rstrip() + "\n\n" + addition.strip() + "\n", encoding="utf-8", newline="\n")
PY
    "$python_bin" "$report/activate_exports.py" "$project" "$backup" \
        >>"$report/install.log" 2>&1 || install_rc=1

    if [ "$install_rc" -eq 0 ]; then
        "$python_bin" -m py_compile \
            "$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py" \
            "$project/scripts/diagnostics/smoke_real_on_demand_packing.py" \
            "$project/tests/unit/mcts/test_on_demand_rotamer_packing.py" \
            >"$report/syntax.log" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >"$report/import.log" 2>&1 || import_rc=$?
from foldbindrl.mcts import (
    BBDepOnDemandPackingProvider,
    CachedOnDemandPackingProvider,
    OnDemandRotamerPackingConfig,
)
print("REAL_ON_DEMAND_PACKING_PROVIDER_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/runtime/test_static_geometry_runtime.py" \
            "$project/tests/unit/runtime/test_static_geometry_resolver.py" \
            "$project/tests/unit/mcts/test_on_demand_packing_contract.py" \
            "$project/tests/unit/mcts/test_on_demand_rotamer_packing.py" \
            >"$report/tests.log" 2>&1 || test_rc=$?
    fi

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done <"$backup/CREATED_FILES.txt"
        fi
        if [ -d "$backup" ]; then
            while IFS= read -r -d '' target; do
                relative="${target#"$backup/"}"
                [ "$relative" = "CREATED_FILES.txt" ] && continue
                mkdir -p "$(dirname "$project/$relative")"
                cp -p "$target" "$project/$relative"
            done < <(find "$backup" -type f -print0)
        fi
        {
            echo 'STAGE_117F3_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
            echo "SUMMARY=$summary"
        } | tee "$summary"
        return 11733
    fi

    {
        echo 'STAGE_117F3_STATUS=PASS'
        echo 'REAL_BBDEP_ON_DEMAND_PROVIDER_READY=true'
        echo 'EXPLICIT_SIDECHAIN_COORDINATE_EXPANSION_READY=true'
        echo 'COARSE_AND_DIRECTIONAL_GEOMETRY_READY=true'
        echo 'SIMULTANEOUS_PACK_CONTEXT_READY=true'
        echo 'PROPOSAL_CONTAINMENT_GATE_READY=true'
        echo 'FULL_SEQUENCE_STATE_CONDITIONING_READY=true'
        echo 'RUN_LOCAL_DECISION_CACHE_READY=true'
        echo 'REAL_PROVIDER_SMOKE_PENDING=true'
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
