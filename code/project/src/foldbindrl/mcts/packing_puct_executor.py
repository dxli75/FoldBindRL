"""Packing-aware PUCT mechanics with neural leaves and pending native terminals."""

from __future__ import annotations
from foldbindrl.mcts.search_provenance_transport import bind_search_action_provenance

from foldbindrl.mcts.internal_node_evidence import (
    build_internal_node_inference_evidence,
    build_provider_decision_evidence,
)

import hashlib
import math
from dataclasses import dataclass, field
from typing import Any, Mapping, Sequence

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.context.rotamer_verified import PackingConstraintTransition, ViablePackingState
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample
from foldbindrl.model.packing_policy_features import PackingPolicyFeatureEncoder
from foldbindrl.model.policy_value_batch import PolicyValueSample
from foldbindrl.model.policy_value_input import PolicyValueInput
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest


PRODUCTION_MCTS_SEARCH_RUN_CONTRACT = "production-packing-puct-search-run-v1"
TERMINAL_REQUEST_CONTRACT = "mcts-novel-terminal-structure-request-v1"
AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


class PackingPUCTError(ValueError):
    pass


def sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True, slots=True)
class SearchAction:
    position: int
    amino_acid: str
    prior: float

    @property
    def key(self) -> str:
        return f"{self.position}:{self.amino_acid}"


@dataclass(slots=True)
class SearchNode:
    context_id: str
    sequence: str
    mutation_history: tuple[tuple[int, str, str], ...]
    remaining_budget: int
    viable_packing_fingerprints: tuple[str, ...]
    rotamer_assignments: tuple[tuple[int, str], ...]
    prior: float = 1.0
    parent: "SearchNode | None" = None
    action_from_parent: SearchAction | None = None
    visits: int = 0
    value_sum: float = 0.0
    cached_value: float | None = None
    expanded: bool = False
    terminal_compatible_packing_fingerprints: tuple[str, ...] = ()
    provider_rejected_actions: tuple[tuple[int, str], ...] = ()
    packing_frontier_exhausted: bool = False
    children: dict[str, "SearchNode"] = field(default_factory=dict)

    @property
    def node_id(self) -> str:
        return sha({
            "contract": "packing-puct-node-v1", "context_id": self.context_id,
            "sequence": self.sequence, "mutation_history": self.mutation_history,
            "remaining_budget": self.remaining_budget,
            "viable_packing_fingerprints": self.viable_packing_fingerprints,
            "rotamer_assignments": self.rotamer_assignments,
        })

    @property
    def mean_value(self) -> float:
        return self.value_sum / self.visits if self.visits else 0.0

    def path(self) -> tuple["SearchNode", ...]:
        result = []
        current: SearchNode | None = self
        while current is not None:
            result.append(current)
            current = current.parent
        result.reverse()
        if len({value.node_id for value in result}) != len(result):
            raise PackingPUCTError("search path is cyclic")
        return tuple(result)


class DynamicPackingSampleEncoder:
    """Update sequence/dynamic channels while preserving audited static geometry."""

    def __init__(self, *, on_demand_mode: bool = False) -> None:
        self.packing_encoder = PackingPolicyFeatureEncoder()
        self.on_demand_mode = bool(on_demand_mode)

    def encode(
        self,
        *,
        initial_sample: PackingAwarePolicyValueSample,
        parent_sequence: str,
        context: Mapping[str, Any],
        node: SearchNode,
        initial_budget: int,
    ) -> PackingAwarePolicyValueSample | None:
        if initial_budget < 1 or node.remaining_budget < 0 \
                or len(node.sequence) != len(parent_sequence):
            raise PackingPUCTError("dynamic MCTS sequence or budget is invalid")
        source = initial_sample.base.encoded
        length = len(node.sequence)
        binder = source.binder_features.copy()
        binder[:, :20] = 0.0
        for position, amino_acid in enumerate(node.sequence):
            binder[position, AMINO_ACID_ORDER.index(amino_acid)] = 1.0
        # Stage 9N binder scalar index 46 is mutated_from_parent.
        binder[:, 46] = np.asarray([
            float(value != parent_sequence[position])
            for position, value in enumerate(node.sequence)
        ], dtype=np.float32)
        state_action = source.legal_action_mask.copy()
        for position, amino_acid in enumerate(node.sequence):
            state_action[position, AMINO_ACID_ORDER.index(amino_acid)] = False
        state_features = np.asarray((
            node.remaining_budget / initial_budget,
            min(1.0, len(node.mutation_history) / initial_budget),
        ), dtype=np.float32)
        if self.on_demand_mode:
            # Stage 120F29A: Policy proposal domain and packing evidence are
            # separate. Root evidence is current only for the exact root
            # sequence. Mutated internal nodes must not inherit it as current.
            proposal_action_mask = state_action.copy()
            for position, _ in node.rotamer_assignments:
                proposal_action_mask[position, :] = False
            initial_sequence = "".join(
                AMINO_ACID_ORDER[int(np.argmax(source.binder_features[position, :20]))]
                for position in range(length)
            )
            packing_features_current = node.sequence == initial_sequence
            if packing_features_current:
                packing_mask = initial_sample.packing_action_mask.copy()
                packing_action_features = initial_sample.packing_action_features.copy()
                packing_state_features = initial_sample.packing_state_features.copy()
                source_packing_feature_fingerprint = (
                    initial_sample.packing_feature_fingerprint
                )
            else:
                packing_mask = np.zeros_like(
                    initial_sample.packing_action_mask, dtype=np.bool_,
                )
                packing_action_features = np.zeros_like(
                    initial_sample.packing_action_features, dtype=np.float32,
                )
                packing_state_features = np.zeros_like(
                    initial_sample.packing_state_features, dtype=np.float32,
                )
                source_packing_feature_fingerprint = None
            terminal_packings = node.viable_packing_fingerprints
            packing_feature_fingerprint = sha({
                "contract": "on-demand-dynamic-packing-feature-evidence-v2",
                "node_id": node.node_id,
                "packing_features_current": packing_features_current,
                "source_packing_feature_fingerprint":
                    source_packing_feature_fingerprint,
                "packing_action_mask": packing_mask.tolist(),
                "packing_action_features": np.round(
                    packing_action_features, decimals=8,
                ).tolist(),
                "packing_state_features": np.round(
                    packing_state_features, decimals=8,
                ).tolist(),
                "runtime_packing_fingerprints": list(terminal_packings),
            })
        else:
            packing = self.packing_encoder.encode(
                context=context,
                sequence=node.sequence,
                viable_packing_fingerprints=node.viable_packing_fingerprints,
                rotamer_assignments=node.rotamer_assignments,
            )
            packing_mask = packing.packing_action_mask.copy()
            for position, _ in node.rotamer_assignments:
                packing_mask[position, :] = False
            proposal_action_mask = packing_mask.copy()
            packing_action_features = packing.packing_action_features
            packing_state_features = packing.packing_state_features
            packing_features_current = True
            terminal_packings = packing.terminal_compatible_packing_fingerprints
            packing_feature_fingerprint = packing.feature_fingerprint
        effective = state_action & proposal_action_mask
        if node.remaining_budget <= 0 or not bool(effective.any()):
            node.terminal_compatible_packing_fingerprints = terminal_packings
            return None
        policy_action_view_fingerprint = sha({
            "contract": "dynamic-policy-action-view-v1",
            "node_id": node.node_id,
            "packing_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
            "proposal_action_mask": proposal_action_mask.tolist(),
        })
        identity = {
            "contract": "dynamic-packing-policy-value-input-v2",
            "root_input_fingerprint": source.input_fingerprint,
            "node_id": node.node_id,
            "packing_feature_fingerprint": packing_feature_fingerprint,
            "policy_action_view_fingerprint": policy_action_view_fingerprint,
            "packing_features_current": packing_features_current,
            "packing_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
        }
        encoded = PolicyValueInput(
            binder_features=binder,
            binder_coordinates=source.binder_coordinates,
            target_anchor_features=source.target_anchor_features,
            target_anchor_coordinates=source.target_anchor_coordinates,
            interaction_opportunity=source.interaction_opportunity,
            legal_action_mask=source.legal_action_mask,
            state_action_mask=state_action,
            pose_features=source.pose_features,
            state_features=state_features,
            binder_valid_mask=source.binder_valid_mask,
            target_anchor_valid_mask=source.target_anchor_valid_mask,
            input_fingerprint=sha(identity),
        )
        node.terminal_compatible_packing_fingerprints = terminal_packings
        return PackingAwarePolicyValueSample(
            base=PolicyValueSample(
                initial_sample.base.root_id, node.context_id,
                initial_sample.base.scaffold_id, initial_sample.base.pose_id, encoded,
            ),
            packing_action_mask=packing_mask,
            packing_action_features=packing_action_features,
            packing_state_features=packing_state_features,
            packing_feature_fingerprint=packing_feature_fingerprint,
            proposal_action_mask=proposal_action_mask,
            packing_features_current=packing_features_current,
            policy_action_view_fingerprint=policy_action_view_fingerprint,
        )


class PackingPUCTTree:
    def __init__(
        self,
        *,
        task: Mapping[str, Any],
        root_record: Mapping[str, Any],
        verified_context: Mapping[str, Any],
        maximum_branching: int,
        c_puct: float,
        packing_provider: Any | None = None,
        static_geometry: Any | None = None,
        maximum_on_demand_proposals: int | None = None,
        geometry_designable_positions: tuple[int, ...] | None = None,
        geometry_design_mask_sha256: str | None = None,
    packing_receipt_runtime: Any | None = None,
    ) -> None:
        state = task["initial_state"]
        self.task = task
        self.root_record = root_record
        self.context = verified_context
        self.maximum_branching = int(maximum_branching)
        self.c_puct = float(c_puct)
        self.transition = PackingConstraintTransition()
        self.packing_provider = packing_provider
        self.static_geometry = static_geometry
        self.packing_receipt_runtime = packing_receipt_runtime
        if self.packing_receipt_runtime is None:
            import os as _receipt_os
            _receipt_activation = _receipt_os.environ.get("FOLDBINDRL_PUCT_RECEIPT_ACTIVATION")
            if _receipt_activation:
                from .production_puct_receipt_activation import load_production_puct_receipt_runtime
                self.packing_receipt_runtime = load_production_puct_receipt_runtime(_receipt_activation)
        if self.packing_receipt_runtime is not None and self.packing_provider is None:
            raise PackingPUCTError("packing receipt runtime requires on-demand provider")
        self.on_demand_mode = packing_provider is not None
        if self.on_demand_mode and static_geometry is None:
            raise PackingPUCTError("on-demand packing requires resolved static geometry")
        self.maximum_on_demand_proposals = int(
            maximum_on_demand_proposals
            if maximum_on_demand_proposals is not None
            else max(self.maximum_branching, self.maximum_branching * 4)
        )
        if self.maximum_on_demand_proposals < self.maximum_branching:
            raise PackingPUCTError("on-demand proposal budget is below branching budget")
        if geometry_designable_positions is None:
            self.geometry_designable_positions = None
            self.geometry_design_mask_sha256 = None
        else:
            values = tuple(sorted({int(value) for value in geometry_designable_positions}))
            if not values or values[0] < 0 or values[-1] >= len(str(state["sequence"])):
                raise PackingPUCTError("geometry designable position inventory is invalid")
            digest = str(geometry_design_mask_sha256 or "")
            if len(digest) != 64 or any(value not in "0123456789abcdef" for value in digest):
                raise PackingPUCTError("geometry design mask identity is invalid")
            self.geometry_designable_positions = values
            self.geometry_design_mask_sha256 = digest
        self.on_demand_request_count = 0
        self.on_demand_feasible_count = 0
        self.on_demand_rejection_count = 0
        self.root = SearchNode(
            context_id=str(state["context_id"]), sequence=str(state["sequence"]),
            mutation_history=tuple(tuple(value) for value in state["mutation_history"]),
            remaining_budget=int(state["remaining_budget"]),
            viable_packing_fingerprints=tuple(state["viable_packing_fingerprints"]),
            rotamer_assignments=tuple(tuple(value) for value in state.get("rotamer_assignments", [])),
        )
        self.nodes: dict[str, SearchNode] = {self.root.node_id: self.root}
        self.total_leaf_backup_count = 0
        self.neural_forward_backup_count = 0
        self.inherited_terminal_fallback_backup_count = 0
        # Fresh trees must carry the same exactly-once terminal state as trees
        # restored from an interleaved snapshot.  Native rewards are still zero
        # until a verified terminal event is transactionally committed.
        self.native_terminal_backup_count = 0
        self.applied_terminal_event_ids: set[str] = set()

    def select_leaf(self) -> tuple[SearchNode, tuple[SearchNode, ...]]:
        node = self.root
        path = [node]
        while node.expanded and node.children:
            scale = math.sqrt(max(1, node.visits))
            ranked = []
            for key, child in node.children.items():
                score = child.mean_value + self.c_puct * child.prior * scale / (1 + child.visits)
                ranked.append((score, child.prior, key, child))
            ranked.sort(key=lambda value: (-value[0], -value[1], value[2]))
            node = ranked[0][3]
            path.append(node)
        return node, tuple(path)

    def expand(
        self,
        node: SearchNode,
        probabilities: np.ndarray,
        *,
        inference_sample: Any | None = None,
        inference_value: float | None = None,
    ) -> Mapping[str, Any] | None:
        if node.expanded:
            raise PackingPUCTError("MCTS node expanded more than once")
        committed = {position for position, _ in node.rotamer_assignments}
        candidates = []
        allowed_positions = (
            range(len(node.sequence))
            if self.geometry_designable_positions is None
            else self.geometry_designable_positions
        )
        for position in allowed_positions:
            if position in committed:
                continue
            for column, amino_acid in enumerate(AMINO_ACID_ORDER):
                probability = float(probabilities[position, column])
                if probability > 0.0 and amino_acid != node.sequence[position]:
                    candidates.append((probability, position, amino_acid))
        candidates.sort(key=lambda value: (-value[0], value[1], value[2]))
        proposal_limit = (
            self.maximum_on_demand_proposals if self.on_demand_mode
            else self.maximum_branching
        )
        rejected_actions = (
            set(node.provider_rejected_actions)
            if self.on_demand_mode else set()
        )
        if self.on_demand_mode and rejected_actions:
            candidates = [
                value
                for value in candidates
                if (int(value[1]), str(value[2])) not in rejected_actions
            ]
        unseen_candidate_count = len(candidates)
        candidates = candidates[:proposal_limit]
        proposal_rows = [{
            "rank": index + 1,
            "position": position,
            "amino_acid": amino_acid,
            "policy_probability": probability,
            "provider_evaluated": False,
            "provider_evidence_fingerprint": None,
            "feasible": None,
            "decision_reason": None,
            "evaluated_candidate_count": None,
            "packing_fingerprints": [],
            "accepted_into_tree": False,
            "child_prior": None,
            "child_node_id": None,
            "tree_outcome": "NOT_EVALUATED_BRANCHING_LIMIT",
        } for index, (probability, position, amino_acid) in enumerate(candidates)]
        accepted = []
        for candidate_index, (probability, position, amino_acid) in enumerate(candidates):
            previous = node.sequence[position]
            row = proposal_rows[candidate_index]
            if self.on_demand_mode:
                request = OnDemandPackingRequest.create(
                    context_id=node.context_id,
                    scaffold_id=str(self.task["scaffold_id"]),
                    pose_id=str(self.task["pose_id"]),
                    current_sequence=node.sequence,
                    position=position,
                    target_amino_acid=amino_acid,
                    remaining_budget=node.remaining_budget,
                    mutation_history=node.mutation_history,
                )
                with bind_search_action_provenance(
                    context_id=node.context_id, root_id=str(self.task["root_id"]),
                    node_id=str(node.node_id), current_sequence=node.sequence,
                    position=position, target_amino_acid=amino_acid,
                    mutation_depth=len(node.mutation_history),
                    input_fingerprint=inference_sample.base.encoded.input_fingerprint,
                    packing_feature_fingerprint=inference_sample.packing_feature_fingerprint,
                    policy_action_view_fingerprint=inference_sample.policy_action_view_fingerprint,
                    packing_features_current=bool(inference_sample.packing_features_current),
                ):
                    decision = self.packing_provider.evaluate(request, self.static_geometry)
                geometry_fingerprint = getattr(
                    self.static_geometry, "geometry_fingerprint", None,
                )
                provider_evidence = (
                    None
                    if geometry_fingerprint is None
                    else build_provider_decision_evidence(
                        request=request,
                        decision=decision,
                        geometry_fingerprint=geometry_fingerprint,
                    )
                )
                decision_reason = getattr(decision, "reason", None)
                evaluated_candidate_count = getattr(
                    decision, "evaluated_candidate_count", None,
                )
                row.update({
                    "provider_evaluated": True,
                    "provider_evidence_fingerprint": (
                        None if provider_evidence is None
                        else provider_evidence["evidence_fingerprint"]
                    ),
                    "feasible": bool(decision.feasible),
                    "decision_reason": (
                        None if decision_reason is None
                        else str(decision_reason)
                    ),
                    "evaluated_candidate_count": (
                        None if evaluated_candidate_count is None
                        else int(evaluated_candidate_count)
                    ),
                    "packing_fingerprints":
                        list(decision.packing_fingerprints),
                })
                self.on_demand_request_count += 1
                if not decision.feasible:
                    rejected_actions.add((int(position), str(amino_acid)))
                    row["tree_outcome"] = "PROVIDER_REJECTED"
                    self.on_demand_rejection_count += 1
                    continue
                self.on_demand_feasible_count += 1
                next_fingerprints = decision.packing_fingerprints
                assignment_map = dict(node.rotamer_assignments)
                assignment_map[position] = amino_acid
                next_assignments = tuple(sorted(assignment_map.items()))
                row["tree_outcome"] = "PHYSICALLY_FEASIBLE"
            else:
                packing_state = ViablePackingState(
                    node.context_id, node.viable_packing_fingerprints,
                    node.rotamer_assignments,
                )
                next_packing = self.transition.transition(
                    self.context, packing_state, position, amino_acid,
                )
                next_fingerprints = next_packing.viable_packing_fingerprints
                next_assignments = next_packing.rotamer_assignments
                row["feasible"] = True
                row["packing_fingerprints"] = list(next_fingerprints)
                row["tree_outcome"] = "PRECOMPUTED_FEASIBLE"
            accepted.append((candidate_index, probability, position, amino_acid, previous, next_fingerprints, next_assignments, request if self.on_demand_mode else None, decision if self.on_demand_mode else None))
            if len(accepted) >= self.maximum_branching:
                break
        prior_total = sum(value[1] for value in accepted)
        for (candidate_index, probability, position, amino_acid, previous, next_fingerprints, next_assignments, packing_request, packing_decision) in accepted:
            sequence = node.sequence[:position] + amino_acid + node.sequence[position + 1:]
            action = SearchAction(position, amino_acid, probability / max(prior_total, 1e-12))
            child = SearchNode(
                context_id=node.context_id, sequence=sequence,
                mutation_history=node.mutation_history + ((position, previous, amino_acid),),
                remaining_budget=node.remaining_budget - 1,
                viable_packing_fingerprints=tuple(next_fingerprints),
                rotamer_assignments=tuple(next_assignments),
                prior=action.prior, parent=node, action_from_parent=action,
                terminal_compatible_packing_fingerprints=tuple(next_fingerprints),
            )
            row = proposal_rows[candidate_index]
            if child.node_id in self.nodes:
                row["tree_outcome"] = "DUPLICATE_NODE"
                continue
            if self.packing_receipt_runtime is not None:
                self.packing_receipt_runtime.commit_feasible_child(
                    request=packing_request, decision=packing_decision,
                    tree=self, child=child, static_geometry=self.static_geometry,
                    provider=self.packing_provider,
                )
            node.children[action.key] = child
            self.nodes[child.node_id] = child
            row["accepted_into_tree"] = True
            row["child_prior"] = float(action.prior)
            row["child_node_id"] = child.node_id
            row["tree_outcome"] = "CHILD_CREATED"
        if self.on_demand_mode:
            node.provider_rejected_actions = tuple(sorted(rejected_actions))
            node.packing_frontier_exhausted = bool(
                not node.children
                and unseen_candidate_count <= proposal_limit
            )
        node.expanded = True
        if inference_sample is None:
            return None
        evidence_fields_present = (
            hasattr(inference_sample, "base")
            and hasattr(getattr(inference_sample, "base", None), "encoded")
            and hasattr(
                getattr(getattr(inference_sample, "base", None), "encoded", None),
                "input_fingerprint",
            )
            and hasattr(inference_sample, "packing_feature_fingerprint")
            and hasattr(inference_sample, "policy_action_view_fingerprint")
            and hasattr(inference_sample, "packing_features_current")
        )
        if not evidence_fields_present:
            # Compatibility path for legacy unit fixtures. Production
            # DynamicPackingSampleEncoder returns the full F29A sample schema,
            # and F30C must prove real evidence is emitted before fresh search.
            return None
        if inference_value is None:
            raise PackingPUCTError(
                "inference evidence requires the corresponding neural value"
            )
        return build_internal_node_inference_evidence(
            task_id=str(self.task["task_id"]),
            root_id=str(self.task["root_id"]),
            node_id=node.node_id,
            packing_runtime_mode=(
                "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED"
            ),
            input_fingerprint=inference_sample.base.encoded.input_fingerprint,
            packing_feature_fingerprint=
                inference_sample.packing_feature_fingerprint,
            policy_action_view_fingerprint=
                inference_sample.policy_action_view_fingerprint,
            packing_features_current=
                bool(inference_sample.packing_features_current),
            inference_value=float(inference_value),
            maximum_proposals=proposal_limit,
            maximum_branching=self.maximum_branching,
            proposals=proposal_rows,
            context_id=node.context_id,
            current_sequence=node.sequence,
            mutation_history=node.mutation_history,
            remaining_budget=node.remaining_budget,
            viable_packing_fingerprints=node.viable_packing_fingerprints,
            rotamer_assignments=node.rotamer_assignments,
        )

    def backup(self, path: Sequence[SearchNode], value: float, *, source: str) -> None:
        if not math.isfinite(value) or not -1.0 <= value <= 1.0:
            raise PackingPUCTError("neural leaf value is invalid")
        if not path or path[0] is not self.root:
            raise PackingPUCTError("backup path does not start at search root")
        for node in path:
            node.visits += 1
            node.value_sum += value
        self.total_leaf_backup_count += 1
        if source == "NEURAL_FORWARD":
            self.neural_forward_backup_count += 1
        elif source == "INHERITED_TERMINAL_FALLBACK":
            self.inherited_terminal_fallback_backup_count += 1
        else:
            raise PackingPUCTError("unknown bootstrap backup source")

    def result(self, maximum_terminal_requests: int) -> dict[str, Any]:
        children = sorted(self.root.children.values(), key=lambda value: (
            -value.visits, -value.mean_value,
            value.action_from_parent.key if value.action_from_parent else "",
        ))
        visit_total = sum(value.visits for value in children)
        policy_target = [{
            "position": value.action_from_parent.position,
            "amino_acid": value.action_from_parent.amino_acid,
            "visit_count": value.visits,
            "visit_probability": value.visits / visit_total if visit_total else 0.0,
            "mean_value": value.mean_value,
        } for value in children]
        candidates = [value for value in self.nodes.values() if (
            value.mutation_history and value.terminal_compatible_packing_fingerprints
        )]
        candidates.sort(key=lambda value: (-value.visits, -value.mean_value, value.node_id))
        requests = []
        seen_sequences = set()
        for node in candidates:
            if node.sequence in seen_sequences:
                continue
            seen_sequences.add(node.sequence)
            path = [value.node_id for value in node.path()]
            identity = {
                "contract": "mcts-novel-terminal-request-identity-v1",
                "task_id": self.task["task_id"], "node_id": node.node_id,
                "sequence": node.sequence, "path_fingerprint": sha(path),
            }
            requests.append({
                "contract": TERMINAL_REQUEST_CONTRACT,
                "request_id": sha(identity), "task_id": self.task["task_id"],
                "root_id": self.task["root_id"], "context_id": node.context_id,
                "scaffold_id": self.task["scaffold_id"], "pose_id": self.task["pose_id"],
                "sequence": node.sequence, "mutation_history": [list(value) for value in node.mutation_history],
                "remaining_budget": node.remaining_budget,
                "terminal_compatible_packing_fingerprints": list(node.terminal_compatible_packing_fingerprints),
                "search_path_node_ids": path, "path_fingerprint": sha(path),
                "node_visit_count": node.visits, "node_mean_bootstrap_value": node.mean_value,
                "structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
                "native_terminal_backup_status": "BLOCKED_PENDING_TERMINAL_TRUTH",
            })
            if len(requests) >= maximum_terminal_requests:
                break
        return {
            "task_id": self.task["task_id"], "root_id": self.task["root_id"],
            "context_id": self.root.context_id, "search_id": sha({
                "contract": "production-packing-puct-search-identity-v1",
                "task_id": self.task["task_id"], "root_node_id": self.root.node_id,
            }),
            "root_node_id": self.root.node_id, "root_visit_count": self.root.visits,
            "expanded_node_count": len(self.nodes),
            "total_bootstrap_leaf_backup_count": self.total_leaf_backup_count,
            "neural_forward_leaf_backup_count": self.neural_forward_backup_count,
            "inherited_terminal_fallback_backup_count": self.inherited_terminal_fallback_backup_count,
            "native_terminal_backup_count": 0,
            "packing_runtime_mode": "ON_DEMAND" if self.on_demand_mode else "PRECOMPUTED",
            "on_demand_packing_request_count": self.on_demand_request_count,
            "on_demand_packing_feasible_count": self.on_demand_feasible_count,
            "on_demand_packing_rejection_count": self.on_demand_rejection_count,
            "root_policy_target_status": "PROVISIONAL_PENDING_NATIVE_TERMINAL",
            "root_policy_target": policy_target,
            "terminal_request_count": len(requests), "terminal_requests": requests,
        }
