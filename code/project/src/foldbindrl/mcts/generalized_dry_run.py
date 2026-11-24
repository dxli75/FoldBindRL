"""Deterministic PUCT search plumbing with heuristic leaves and no native terminal claims."""

from __future__ import annotations

import hashlib
import math
import os
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file


class DryRunMCTSError(ValueError):
    pass


@dataclass(frozen=True, slots=True)
class DryRunSearchConfig:
    simulations: int = 64
    maximum_branching: int = 16
    c_puct: float = 1.5

    def __post_init__(self) -> None:
        if self.simulations < 1:
            raise DryRunMCTSError("simulation count must be positive")
        if self.maximum_branching < 1:
            raise DryRunMCTSError("maximum branching must be positive")
        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0:
            raise DryRunMCTSError("c_puct must be finite and positive")


@dataclass(frozen=True, slots=True)
class MutationAction:
    position: int
    amino_acid: str
    heuristic_prior: float

    @property
    def key(self) -> str:
        return f"{self.position}:{self.amino_acid}"


@dataclass(frozen=True, slots=True)
class SearchState:
    context_id: str
    sequence: str
    mutation_history: tuple[tuple[int, str, str], ...]
    remaining_budget: int

    @property
    def state_id(self) -> str:
        return hashlib.sha256(canonical({
            "contract": "generalized-dry-run-mcts-state-v1",
            "context_id": self.context_id, "sequence": self.sequence,
            "mutation_history": self.mutation_history,
            "remaining_budget": self.remaining_budget,
        })).hexdigest()


@dataclass(frozen=True, slots=True)
class ResolvedDesignContext:
    context_id: str
    amino_acid_order: str
    legal_action_mask: tuple[tuple[bool, ...], ...]
    interaction_opportunity: tuple[tuple[float, ...], ...]

    def __post_init__(self) -> None:
        length = len(self.legal_action_mask)
        if not self.context_id or self.amino_acid_order != "ACDEFGHIKLMNPQRSTVWY":
            raise DryRunMCTSError("invalid resolved context identity or amino-acid order")
        if length < 1 or len(self.interaction_opportunity) != length:
            raise DryRunMCTSError("legal mask and opportunity lengths differ")
        if any(len(row) != 20 or not any(row) for row in self.legal_action_mask):
            raise DryRunMCTSError("legal action mask must be non-empty Lx20")
        if any(len(row) != 20 or any(not math.isfinite(value) or value < 0.0 for value in row)
               for row in self.interaction_opportunity):
            raise DryRunMCTSError("interaction opportunity must be finite non-negative Lx20")


@dataclass(slots=True)
class _Node:
    state: SearchState
    prior: float
    action_from_parent: MutationAction | None = None
    visits: int = 0
    value_sum: float = 0.0
    expanded: bool = False
    children: dict[str, "_Node"] = field(default_factory=dict)

    @property
    def mean_value(self) -> float:
        return self.value_sum / self.visits if self.visits else 0.0


@dataclass(frozen=True, slots=True)
class DryRunSearchResult:
    root_id: str
    context_id: str
    initial_state_id: str
    simulation_count: int
    root_visit_count: int
    expanded_node_count: int
    maximum_depth: int
    terminal_leaf_count: int
    heuristic_leaf_backup_count: int
    native_terminal_backup_count: int
    best_action: Mapping[str, Any] | None
    child_statistics: tuple[Mapping[str, Any], ...]
    search_fingerprint: str


class DeterministicPUCTDryRun:
    """Exercises MCTS mechanics; heuristic values are not affinity or production rewards."""

    def __init__(self, config: DryRunSearchConfig | None = None) -> None:
        self.config = config or DryRunSearchConfig()

    def legal_actions(self, context: ResolvedDesignContext, state: SearchState) -> tuple[MutationAction, ...]:
        if state.context_id != context.context_id or len(state.sequence) != len(context.legal_action_mask):
            raise DryRunMCTSError("state/context alignment mismatch")
        if state.remaining_budget <= 0:
            return ()
        scored = []
        for position, (current, legal_row, opportunity_row) in enumerate(zip(
            state.sequence, context.legal_action_mask, context.interaction_opportunity, strict=True,
        )):
            for column, (amino_acid, allowed) in enumerate(zip(
                context.amino_acid_order, legal_row, strict=True,
            )):
                if allowed and amino_acid != current:
                    scored.append((float(opportunity_row[column]), position, amino_acid))
        scored.sort(key=lambda item: (-item[0], item[1], item[2]))
        retained = scored[:self.config.maximum_branching]
        if not retained:
            return ()
        raw = [score + 1.0e-9 for score, _, _ in retained]
        denominator = sum(raw)
        return tuple(
            MutationAction(position, amino_acid, score / denominator)
            for score, (_, position, amino_acid) in zip(raw, retained, strict=True)
        )

    @staticmethod
    def transition(context: ResolvedDesignContext, state: SearchState, action: MutationAction) -> SearchState:
        if state.remaining_budget <= 0:
            raise DryRunMCTSError("cannot mutate a budget-terminal state")
        if action.position < 0 or action.position >= len(state.sequence):
            raise DryRunMCTSError("mutation position is outside the sequence")
        column = context.amino_acid_order.find(action.amino_acid)
        if column < 0 or not context.legal_action_mask[action.position][column]:
            raise DryRunMCTSError("mutation action violates hard legal mask")
        previous = state.sequence[action.position]
        if previous == action.amino_acid:
            raise DryRunMCTSError("no-op mutation is forbidden")
        sequence = list(state.sequence)
        sequence[action.position] = action.amino_acid
        return SearchState(
            state.context_id, "".join(sequence),
            state.mutation_history + ((action.position, previous, action.amino_acid),),
            state.remaining_budget - 1,
        )

    @staticmethod
    def heuristic_value(context: ResolvedDesignContext, state: SearchState) -> float:
        selected = 0.0
        maximum = 0.0
        for position, amino_acid in enumerate(state.sequence):
            row = context.interaction_opportunity[position]
            selected += row[context.amino_acid_order.index(amino_acid)]
            maximum += max(row)
        return selected / maximum if maximum > 0.0 else 0.0

    def _expand(self, context: ResolvedDesignContext, node: _Node) -> None:
        actions = self.legal_actions(context, node.state)
        for action in actions:
            child_state = self.transition(context, node.state, action)
            node.children[action.key] = _Node(child_state, action.heuristic_prior, action)
        node.expanded = True

    def _select(self, node: _Node) -> _Node:
        scale = math.sqrt(max(1, node.visits))
        ranked = []
        for key, child in node.children.items():
            score = child.mean_value + self.config.c_puct * child.prior * scale / (1 + child.visits)
            ranked.append((score, child.prior, key, child))
        if not ranked:
            raise DryRunMCTSError("cannot select from an empty expanded node")
        ranked.sort(key=lambda item: (-item[0], -item[1], item[2]))
        return ranked[0][3]

    @staticmethod
    def _tree_metrics(root: _Node) -> tuple[int, int]:
        count, maximum_depth = 0, 0
        stack = [(root, 0)]
        while stack:
            node, depth = stack.pop()
            count += 1
            maximum_depth = max(maximum_depth, depth)
            stack.extend((child, depth + 1) for child in node.children.values())
        return count, maximum_depth

    def search(
        self, *, root_id: str, context: ResolvedDesignContext, initial_state: SearchState,
    ) -> DryRunSearchResult:
        if not root_id or initial_state.context_id != context.context_id:
            raise DryRunMCTSError("root/context identity mismatch")
        root = _Node(initial_state, 1.0)
        backup_ledger = set()
        terminal_leaf_count = 0
        for simulation_id in range(self.config.simulations):
            node = root
            path = [root]
            while node.expanded and node.children and node.state.remaining_budget > 0:
                node = self._select(node)
                path.append(node)
            actions = self.legal_actions(context, node.state)
            if node.state.remaining_budget <= 0 or not actions:
                terminal_leaf_count += 1
                node.expanded = True
            elif not node.expanded:
                self._expand(context, node)
            value = self.heuristic_value(context, node.state)
            if simulation_id in backup_ledger:
                raise DryRunMCTSError("simulation received more than one heuristic backup")
            for visited in path:
                visited.visits += 1
                visited.value_sum += value
            backup_ledger.add(simulation_id)
        if len(backup_ledger) != self.config.simulations or root.visits != self.config.simulations:
            raise DryRunMCTSError("heuristic backup ledger is incomplete")
        children = sorted(root.children.values(), key=lambda child: (
            -child.visits, -child.mean_value, -child.prior,
            child.action_from_parent.key if child.action_from_parent else "",
        ))
        child_statistics = tuple({
            "action": {
                "position": child.action_from_parent.position,
                "amino_acid": child.action_from_parent.amino_acid,
            },
            "visit_count": child.visits,
            "mean_heuristic_value": round(child.mean_value, 10),
            "heuristic_prior": round(child.prior, 10),
            "state_id": child.state.state_id,
        } for child in children)
        best_action = child_statistics[0]["action"] if child_statistics else None
        node_count, maximum_depth = self._tree_metrics(root)
        core = {
            "contract": "generalized-mcts-dry-run-result-v1",
            "root_id": root_id, "context_id": context.context_id,
            "initial_state_id": initial_state.state_id,
            "config": {
                "simulations": self.config.simulations,
                "maximum_branching": self.config.maximum_branching,
                "c_puct": self.config.c_puct,
            },
            "root_visit_count": root.visits,
            "expanded_node_count": node_count,
            "maximum_depth": maximum_depth,
            "terminal_leaf_count": terminal_leaf_count,
            "heuristic_leaf_backup_count": len(backup_ledger),
            "native_terminal_backup_count": 0,
            "best_action": best_action,
            "child_statistics": child_statistics,
        }
        fingerprint = hashlib.sha256(canonical(core)).hexdigest()
        return DryRunSearchResult(
            root_id, context.context_id, initial_state.state_id,
            self.config.simulations, root.visits, node_count, maximum_depth,
            terminal_leaf_count, len(backup_ledger), 0,
            best_action, child_statistics, fingerprint,
        )


@dataclass(frozen=True, slots=True)
class StoredDryRunMCTSBatch:
    artifact_sha256: str
    cache_path: Path
    batch_fingerprint: str
    roundtrip_verified: bool


class DryRunMCTSBatchStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "mcts_dry_runs"

    def write(self, document: Mapping[str, Any]) -> StoredDryRunMCTSBatch:
        if document.get("contract") != "generalized-mcts-dry-run-batch-v1":
            raise DryRunMCTSError("unsupported dry-run MCTS batch contract")
        eligibility = document.get("eligibility")
        if not isinstance(eligibility, Mapping) or eligibility.get("production_mcts_eligible") is not False \
                or eligibility.get("rl_experience_eligible") is not False:
            raise DryRunMCTSError("dry-run batch cannot be production or replay eligible")
        results = document.get("results")
        if not isinstance(results, list) or len(results) != int(document.get("searched_root_count", -1)):
            raise DryRunMCTSError("dry-run result inventory mismatch")
        if any(int(item.get("native_terminal_backup_count", -1)) != 0 for item in results):
            raise DryRunMCTSError("dry-run result falsely claims native terminal backup")
        core = dict(document)
        supplied = str(core.pop("batch_fingerprint", ""))
        expected = hashlib.sha256(canonical(core)).hexdigest()
        if supplied != expected:
            raise DryRunMCTSError("dry-run batch fingerprint mismatch")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise DryRunMCTSError("content-addressed dry-run collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        if sha256_file(output) != digest:
            raise DryRunMCTSError("dry-run artifact roundtrip failed")
        return StoredDryRunMCTSBatch(digest, output, supplied, True)
