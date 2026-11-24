"""Real on-demand physical feasibility provider for bounded MCTS proposals.

For one dynamic sequence-state mutation, the provider reconstructs context-wide
side-chain candidates from the audited BBDep2010 index, expands explicit heavy-atom
coordinates, applies coarse and directional target geometry, and invokes the existing
SimultaneousSidechainPacker. A proposal is feasible only when a returned simultaneous
packing explicitly contains the requested position/amino-acid assignment.
"""

from __future__ import annotations
from .raw_packing_evidence_persistence import persist_runtime_packing_evidence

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


def _runtime_expanded_rotamer_document(expanded: Any) -> dict[str, Any]:
    """Return the JSON-shaped document required by downstream evaluators.

    ``dataclasses.asdict`` preserves tuple-valued atom collections in memory,
    whereas the historical artifact pipeline converted them to JSON arrays.
    The directional evaluator intentionally consumes that JSON-shaped contract.
    """
    document = dict(expanded_rotamer_to_document(expanded))
    atoms = document.get("atoms", ())
    document["atoms"] = [dict(atom) for atom in atoms]
    return document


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
    maximum_candidates_per_amino_acid: int = 4
    cumulative_probability: float = 0.95
    probability_floor: float = 0.0
    maximum_active_positions: int = 6
    hard_clash_distance_angstrom: float = 1.80
    minimum_packed_positions: int = 2
    maximum_candidates_per_position: int = 4
    solution_limit_per_request: int = 16
    search_node_limit_per_request: int = 50000
    require_interaction_opportunity: bool = False
    require_legacy_anchor_directional_geometry: bool = False
    coarse_anchor_geometry_mode: str = "BYPASS_WHEN_LEGACY_ANCHOR_DISABLED"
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
        # Stage 117F8: run-local, immutable-by-fingerprint terminal evidence.
        self._terminal_packing_evidence: dict[tuple[str, str], dict[str, Any]] = {}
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
            source = self._sources.get(request.context_id)
            if source is None:
                raise OnDemandRotamerPackingError("request references neither a verified nor source context")
            source_id = request.context_id
            verified = {
                "context_id": request.context_id,
                "source_context_id": request.context_id,
                "packing_alternatives": [],
                "runtime_queryable_only": True,
            }
        else:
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
        if self.config.require_interaction_opportunity and float(opportunity[request.position][aa_index]) <= 0.0:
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
            if bool(legal_mask[position][index]) and (not self.config.require_interaction_opportunity or float(opportunity[position][index]) > 0.0):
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
        ) for anchor in (self.resolver.field.anchors if self.config.require_legacy_anchor_directional_geometry else ()))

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
                expanded_document = _runtime_expanded_rotamer_document(expanded)
                # Glycine has no side-chain heavy atoms. It is a normal
                # physically unsupported proposal here, not a runtime error.
                if not expanded_document["atoms"]:
                    continue
                coarse = self._coarse.screen(
                    expanded, receptor_atoms=receptor_atoms,
                    scaffold_backbone_atoms=scaffold_atoms, anchors=anchors,
                )
                if self.config.require_legacy_anchor_directional_geometry:
                    if coarse.status != PASS_STATUS:
                        continue
                elif coarse.status in {"FAIL_HARD_CLASH", "FAIL_PROLINE_RING_CLOSURE"}:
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
                    "expanded_rotamer": expanded_document,
                    "coarse_decision": asdict(coarse),
                }
                if not self.config.require_legacy_anchor_directional_geometry:

                    record["raw_interaction_opportunity"] = float(record["opportunity"])
                    if not self.config.require_interaction_opportunity:
                        record["opportunity"] = 1.0
                    bypass_identity = {
                        "mode": "NO_ANCHOR_DIRECTIONAL_BYPASS",
                        "candidate_id": record["candidate"]["candidate_id"],
                        "coordinate_fingerprint": record["expanded_rotamer"]["coordinate_fingerprint"],
                    }
                    record["directional_evaluation"] = {
                        "status": INTERACTION_PASS_STATUS,
                        "distance_hit_count": 0,
                        "interaction_pass_count": 0,
                        "interaction_geometry_score": 1.0,
                        "passed_interactions": [],
                        "failure_reason_counts": {},
                        "directional_geometry_ready": False,
                        "production_rotamer_feasibility_ready": False,
                        "legacy_anchor_directional_geometry_bypassed": True,
                        "evaluation_fingerprint": hashlib.sha256(canonical(bypass_identity)).hexdigest(),
                    }

                    directional_ready.append(record)

                else:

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
        nodes = {str(value["node_id"]): value for value in packed.get("nodes", ())}
        solutions = {
            str(value["packing_fingerprint"]): value
            for value in packed.get("solutions", ())
        }
        for fingerprint in fingerprints:
            solution = solutions.get(fingerprint)
            if solution is None:
                raise OnDemandRotamerPackingError(
                    "accepted packing fingerprint lacks runtime solution evidence"
                )
            selected_nodes = []
            assignments = []
            for node_id in solution.get("candidate_node_ids", ()):
                node = nodes.get(str(node_id))
                if node is None:
                    raise OnDemandRotamerPackingError(
                        "runtime packing solution references an unknown node"
                    )
                selected_nodes.append(node)
                assignments.append({
                    "residue_index_zero_based": int(node["residue_index_zero_based"]),
                    "residue_label": str(node["residue_label"]),
                    "amino_acid": str(node["amino_acid"]),
                    "node_id": str(node["node_id"]),
                    "candidate_id": str(node["candidate_id"]),
                    "coordinate_fingerprint": str(node["coordinate_fingerprint"]),
                })
            assignments.sort(key=lambda value: (
                int(value["residue_index_zero_based"]), value["node_id"],
            ))
            evidence = {
                "contract": "on-demand-terminal-packing-evidence-v1",
                "context_id": request.context_id,
                "provider_id": self.provider_id,
                "sequence": proposed,
                "packing_fingerprint": fingerprint,
                "packed_position_count": int(solution["packed_position_count"]),
                "packing_score": float(solution["packing_score"]),
                "minimum_inter_sidechain_distance_angstrom": solution.get(
                    "minimum_inter_sidechain_distance_angstrom"
                ),
                "assignments": assignments,
                "nodes": selected_nodes,
            }
            evidence_key = (fingerprint, proposed)
            incumbent = self._terminal_packing_evidence.get(evidence_key)
            if incumbent is not None and canonical(incumbent) != canonical(evidence):
                raise OnDemandRotamerPackingError(
                    "one packing fingerprint maps to conflicting runtime evidence"
                )
            self._terminal_packing_evidence.setdefault(evidence_key, evidence)
            persist_runtime_packing_evidence(evidence, declared_packing_fingerprint=str(evidence["packing_fingerprint"]), provider_evidence_key=evidence_key)
        return OnDemandPackingDecision.create(
            request=request, provider_id=self.provider_id, feasible=True,
            reason="PASS_REAL_ON_DEMAND_SIMULTANEOUS_PACKING",
            packing_fingerprints=fingerprints,
            evaluated_candidate_count=evaluated_count,
        )


    def terminal_packing_evidence(
        self, fingerprint: str, sequence: str,
    ) -> Mapping[str, Any]:
        value = self._terminal_packing_evidence.get((str(fingerprint), str(sequence)))
        if value is None:
            raise OnDemandRotamerPackingError(
                "runtime terminal packing evidence is absent"
            )
        return value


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
