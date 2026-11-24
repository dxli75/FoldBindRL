#!/usr/bin/env bash
# FoldBindRL_next Stage 9M: deterministic PUCT dry-run MCTS over generalized seed roots.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/44_initialize_generalized_mcts_dry_run.log"
    local payload="${log_root}/payload.44.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ] || \
       [ ! -f "$project/src/foldbindrl/seed/generalized_seed_roots.py" ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=341\nREASON=STAGE_9K_OR_9L_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 341
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import pytest; from foldbindrl.seed.generalized_seed_roots import GeneralizedSeedRootReader; from foldbindrl.schema import MCTSState' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=342\nREASON=DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 342
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 343

    cat >"$payload/src/foldbindrl/mcts/generalized_dry_run.py" <<'PY'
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
PY

    cat >"$payload/scripts/diagnostics/run_generalized_mcts_dry_run.py" <<'PY'
#!/usr/bin/env python3
"""Run a bounded deterministic PUCT smoke search over distinct generalized contexts."""

from __future__ import annotations

import argparse
import hashlib
import json
import statistics
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.generalized_dry_run import (
    DeterministicPUCTDryRun, DryRunMCTSBatchStore, DryRunMCTSError,
    DryRunSearchConfig, ResolvedDesignContext, SearchState,
)


def _result_document(result):
    return {
        "root_id": result.root_id, "context_id": result.context_id,
        "initial_state_id": result.initial_state_id,
        "simulation_count": result.simulation_count,
        "root_visit_count": result.root_visit_count,
        "expanded_node_count": result.expanded_node_count,
        "maximum_depth": result.maximum_depth,
        "terminal_leaf_count": result.terminal_leaf_count,
        "heuristic_leaf_backup_count": result.heuristic_leaf_backup_count,
        "native_terminal_backup_count": result.native_terminal_backup_count,
        "best_action": result.best_action,
        "child_statistics": list(result.child_statistics),
        "search_fingerprint": result.search_fingerprint,
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--root-limit", type=int, default=32)
    parser.add_argument("--simulations", type=int, default=64)
    parser.add_argument("--maximum-branching", type=int, default=16)
    parser.add_argument("--c-puct", type=float, default=1.5)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.root_limit < 1:
            raise DryRunMCTSError("root limit must be positive")
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        root_path, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem:
            raise DryRunMCTSError("seed roots do not bind the supplied context artifact")
        if roots.get("target_id") != contexts.get("target_id") \
                or roots.get("source_context_collection_fingerprint") != contexts.get("collection_fingerprint"):
            raise DryRunMCTSError("seed-root/context provenance mismatch")
        root_eligibility = roots.get("eligibility", {})
        if root_eligibility.get("dry_run_mcts_roots_ready") is not True \
                or root_eligibility.get("production_mcts_eligible") is not False:
            raise DryRunMCTSError("seed roots are not eligible for deferred dry-run search")
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected_roots = []
        seen_contexts = set()
        ordered_roots = sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        ))
        for root in ordered_roots:
            context_id = str(root["context_id"])
            if context_id not in seen_contexts:
                selected_roots.append(root)
                seen_contexts.add(context_id)
                if len(selected_roots) >= args.root_limit:
                    break
        if not selected_roots:
            raise DryRunMCTSError("no distinct contexts are available for dry-run search")
        config = DryRunSearchConfig(args.simulations, args.maximum_branching, args.c_puct)
        search = DeterministicPUCTDryRun(config)
        results = []
        for root in selected_roots:
            context_record = context_by_id.get(str(root["context_id"]))
            if context_record is None:
                raise DryRunMCTSError("root refers to unknown context")
            static = static_by_id.get(str(context_record["scaffold_static_id"]))
            if static is None:
                raise DryRunMCTSError("context refers to unknown static scaffold")
            resolved = ResolvedDesignContext(
                str(context_record["context_id"]), str(static["amino_acid_order"]),
                tuple(tuple(bool(value) for value in row) for row in static["legal_action_mask"]),
                tuple(tuple(float(value) for value in row)
                      for row in context_record["interaction_opportunity"]),
            )
            initial = root["initial_mcts_state"]
            state = SearchState(
                str(initial["context_id"]), str(initial["sequence"]),
                tuple((int(item["position"]), str(item["from"]), str(item["to"]))
                      for item in initial["mutation_history"]),
                int(initial["remaining_budget"]),
            )
            results.append(search.search(
                root_id=str(root["root_id"]), context=resolved, initial_state=state,
            ))
        result_documents = [_result_document(result) for result in results]
        document = {
            "contract": "generalized-mcts-dry-run-batch-v1",
            "target_id": contexts["target_id"],
            "source_context_artifact_sha256": context_path.stem,
            "source_seed_root_artifact_sha256": root_path.stem,
            "config": {
                "root_limit": args.root_limit, "simulations_per_root": config.simulations,
                "maximum_branching": config.maximum_branching, "c_puct": config.c_puct,
                "root_selection": "ONE_PARENT_PREFERRED_ROOT_PER_GLOBAL_REFINE_RANKED_CONTEXT",
            },
            "search_semantics": {
                "algorithm": "DETERMINISTIC_PUCT",
                "policy_source": "TARGET_CONDITIONED_OPPORTUNITY_HEURISTIC",
                "leaf_value_source": "NORMALIZED_SELECTED_OPPORTUNITY_HEURISTIC",
                "score_is_affinity": False,
                "policy_value_network_called": False,
                "terminal_evaluator_called": False,
                "native_terminal_backup_called": False,
            },
            "eligibility": {
                "rotamer_provider_readiness": "DEFERRED",
                "dry_run_mcts_complete": True,
                "production_mcts_eligible": False,
                "rl_experience_eligible": False,
                "production_rl_training_eligible": False,
                "next_required_components": [
                    "POLICY_VALUE_MODEL", "HIERARCHICAL_TERMINAL_EVALUATOR",
                    "EXACTLY_ONE_NATIVE_BACKUP_LEDGER", "REAL_ROTAMER_PROVIDER",
                    "MONOMER_PRESCREEN",
                ],
            },
            "available_root_count": int(roots["root_count"]),
            "searched_root_count": len(results), "results": result_documents,
        }
        fingerprint_core = dict(document)
        document["batch_fingerprint"] = hashlib.sha256(
            json.dumps(fingerprint_core, sort_keys=True, separators=(",", ":"), allow_nan=False).encode(),
        ).hexdigest()
        stored = DryRunMCTSBatchStore(args.project_root).write(document) if args.write else None
        nodes = [result.expanded_node_count for result in results]
        depths = [result.maximum_depth for result in results]
        terminals = [result.terminal_leaf_count for result in results]
        total_heuristic_backups = sum(result.heuristic_leaf_backup_count for result in results)
        print(json.dumps({
            "status": "PASS", "target_id": contexts["target_id"],
            "available_root_count": roots["root_count"],
            "searched_root_count": len(results),
            "distinct_context_count": len({result.context_id for result in results}),
            "simulations_per_root": config.simulations,
            "total_simulation_count": len(results) * config.simulations,
            "expanded_node_count_minimum": min(nodes),
            "expanded_node_count_median": statistics.median(nodes),
            "expanded_node_count_maximum": max(nodes),
            "maximum_depth_observed": max(depths),
            "terminal_leaf_count_total": sum(terminals),
            "heuristic_leaf_backup_count": total_heuristic_backups,
            "expected_heuristic_leaf_backup_count": len(results) * config.simulations,
            "native_terminal_backup_count": 0,
            "policy_source": "TARGET_CONDITIONED_OPPORTUNITY_HEURISTIC",
            "leaf_value_source": "NORMALIZED_SELECTED_OPPORTUNITY_HEURISTIC",
            "score_is_affinity": False,
            "policy_value_network_called": False,
            "terminal_evaluator_called": False,
            "dry_run_mcts_complete": True,
            "production_mcts_eligible": False,
            "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
            "batch_fingerprint": document["batch_fingerprint"],
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (DryRunMCTSError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_generalized_dry_run.py" <<'PY'
from foldbindrl.mcts.generalized_dry_run import (
    DeterministicPUCTDryRun, DryRunSearchConfig, MutationAction,
    ResolvedDesignContext, SearchState,
)


def _context():
    order = "ACDEFGHIKLMNPQRSTVWY"
    mask = [[False] * 20 for _ in range(3)]
    opportunity = [[0.0] * 20 for _ in range(3)]
    for position in range(3):
        mask[position][order.index("A")] = True
    mask[1][order.index("K")] = True
    opportunity[1][order.index("K")] = 1.0
    return ResolvedDesignContext(
        "context", order, tuple(tuple(row) for row in mask),
        tuple(tuple(row) for row in opportunity),
    )


def test_legal_action_and_transition_obey_mask_and_budget() -> None:
    context = _context()
    state = SearchState("context", "AAA", (), 3)
    search = DeterministicPUCTDryRun(DryRunSearchConfig(simulations=4, maximum_branching=4))
    actions = search.legal_actions(context, state)
    assert actions[0].position == 1 and actions[0].amino_acid == "K"
    changed = search.transition(context, state, actions[0])
    assert changed.sequence == "AKA" and changed.remaining_budget == 2
    assert changed.mutation_history == ((1, "A", "K"),)


def test_puct_dry_run_is_deterministic_and_backup_complete() -> None:
    context = _context()
    state = SearchState("context", "AAA", (), 3)
    search = DeterministicPUCTDryRun(DryRunSearchConfig(simulations=12, maximum_branching=4))
    first = search.search(root_id="root", context=context, initial_state=state)
    second = search.search(root_id="root", context=context, initial_state=state)
    assert first == second
    assert first.root_visit_count == 12
    assert first.heuristic_leaf_backup_count == 12
    assert first.native_terminal_backup_count == 0
    assert first.best_action == {"position": 1, "amino_acid": "K"}


def test_budget_terminal_has_no_legal_actions() -> None:
    state = SearchState("context", "AAA", (), 0)
    assert DeterministicPUCTDryRun().legal_actions(_context(), state) == ()
PY

    cat >"$payload/docs/architecture/generalized_mcts_dry_run.md" <<'MD'
# Generalized PUCT Dry-Run MCTS

Stage 9M is the first executable tree-search layer. It resolves each dynamic seed root against its immutable Stage 9K
context, enumerates hard-mask-legal substitutions, applies fixed-length transitions, and runs deterministic PUCT.

```text
MCTS root + context_id
          |
resolve static hard mask and target-conditioned opportunity
          |
selection -> expansion -> heuristic leaf evaluation -> path backup
          |
bounded deterministic dry-run trace
```

The policy prior and leaf value are opportunity heuristics, not a learned policy/value prediction, terminal evaluation,
energy, or affinity. Every simulation receives exactly one heuristic path backup. Native terminal backup remains zero and
is reserved for the later hierarchical terminal manager and exactly-once backup ledger.

The default real smoke selects 32 globally ranked distinct contexts, one parent-preferred root per context, and runs 64
simulations per root with at most 16 children per expansion. Its traces are diagnostic artifacts and are explicitly
ineligible for RL replay or production ranking.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=344\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 344
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=345\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 345
    fi
    chmod 750 "$project/scripts/diagnostics/run_generalized_mcts_dry_run.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9M_STATUS=FAIL\nRC=346\nTEST_RC=%s\nREASON=GENERALIZED_MCTS_DRY_RUN_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 346
    fi
    printf 'STAGE_9M_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nLEGAL_SUBSTITUTION_ENUMERATOR_READY=true\nFIXED_LENGTH_STATE_TRANSITION_READY=true\nDETERMINISTIC_PUCT_READY=true\nHEURISTIC_BACKUP_LEDGER_READY=true\nDRY_RUN_MCTS_EXECUTABLE=true\nPOLICY_VALUE_NETWORK_PENDING=true\nHIERARCHICAL_TERMINAL_EVALUATOR_PENDING=true\nNATIVE_TERMINAL_BACKUP_COUNT=0\nRL_EXPERIENCE_ELIGIBLE=false\nPRODUCTION_MCTS_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
