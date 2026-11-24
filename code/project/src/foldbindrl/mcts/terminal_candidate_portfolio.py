"""Diverse selection of packing-valid MCTS terminals before expensive structure inference."""

from __future__ import annotations

import hashlib
import math
from collections import defaultdict, deque
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
    TERMINAL_REQUEST_CONTRACT,
)
from foldbindrl.mcts.exploration.portfolio_exclusion import CrossGenerationPortfolioExclusion
from foldbindrl.mcts.exploration.cross_generation_portfolio import stable_complex_evaluation_identity


TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT = "mcts-terminal-candidate-portfolio-v1"


class TerminalCandidatePortfolioError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True, slots=True)
class TerminalPortfolioConfig:
    maximum_candidate_count: int = 64
    maximum_candidates_per_context: int = 6
    maximum_candidates_per_root: int = 2
    esmfold_num_recycles: int = 4
    esmfold_chunk_size: int = 128
    esmfold_max_tokens_per_batch: int = 1024

    def validate(self) -> None:
        if min(asdict(self).values()) < 1 \
                or self.maximum_candidates_per_context > self.maximum_candidate_count \
                or self.maximum_candidates_per_root > self.maximum_candidates_per_context:
            raise TerminalCandidatePortfolioError("terminal portfolio configuration is invalid")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({"contract": "mcts-terminal-portfolio-config-v1", **asdict(self)})


def _validate_search(search: Mapping[str, Any]) -> list[Mapping[str, Any]]:
    if search.get("contract") != PRODUCTION_MCTS_SEARCH_RUN_CONTRACT \
            or search.get("search_execution_status") != "COMPLETE" \
            or search.get("terminal_structure_evaluation_status") != "PENDING_ESMFOLD_THEN_BOLTZ" \
            or int(search.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(search.get("rl_replay_record_count", -1)) != 0:
        raise TerminalCandidatePortfolioError("production search run is incomplete or already mutated")
    total = int(search.get("total_simulation_count", -1))
    backup = int(search.get("total_bootstrap_leaf_backup_count", -1))
    neural = int(search.get("neural_forward_leaf_backup_count", -1))
    inherited = int(search.get("inherited_terminal_fallback_backup_count", -1))
    if total < 1 or backup != total or neural + inherited != total:
        raise TerminalCandidatePortfolioError("bootstrap backup accounting differs from simulations")
    requests = search.get("terminal_requests")
    if not isinstance(requests, Sequence) or isinstance(requests, (str, bytes)) \
            or len(requests) != int(search.get("novel_terminal_request_count", -1)):
        raise TerminalCandidatePortfolioError("terminal request inventory differs")
    results = search.get("results")
    if not isinstance(results, Sequence) or isinstance(results, (str, bytes)):
        raise TerminalCandidatePortfolioError("search result inventory is invalid")
    result_by_task = {str(value["task_id"]): value for value in results}
    seen = set()
    for request in requests:
        request_id = str(request.get("request_id", ""))
        task_id = str(request.get("task_id", ""))
        path = request.get("search_path_node_ids")
        if request.get("contract") != TERMINAL_REQUEST_CONTRACT \
                or len(request_id) != 64 or request_id in seen \
                or task_id not in result_by_task \
                or not isinstance(path, list) or not path \
                or any(len(str(value)) != 64 for value in path) \
                or len(set(path)) != len(path) \
                or str(request.get("path_fingerprint")) != _sha(path) \
                or str(path[0]) != str(result_by_task[task_id]["root_node_id"]) \
                or request.get("structure_evaluation_status") != "PENDING_ESMFOLD_THEN_BOLTZ" \
                or not request.get("terminal_compatible_packing_fingerprints"):
            raise TerminalCandidatePortfolioError("terminal request identity, path or packing support differs")
        seen.add(request_id)
    return list(requests)


def build_terminal_candidate_portfolio(
    *, search: Mapping[str, Any], source_search_sha256: str,
    config: TerminalPortfolioConfig,
    excluded_complex_evaluation_identities: frozenset[str] = frozenset(),
    source_exclusion_index_sha256: str | None = None,
) -> dict[str, Any]:
    config.validate()
    if len(source_search_sha256) != 64:
        raise TerminalCandidatePortfolioError("source search digest is invalid")
    if source_exclusion_index_sha256 is not None and len(str(source_exclusion_index_sha256)) != 64:
        raise TerminalCandidatePortfolioError("source exclusion-index digest is invalid")
    requests = _validate_search(search)
    exclusion = CrossGenerationPortfolioExclusion.from_candidate_ids(
        excluded_complex_evaluation_identities
    )
    novel_requests = []
    excluded_request_count = 0
    for request in requests:
        complex_identity = stable_complex_evaluation_identity(
            context_id=str(request["context_id"]), sequence=str(request["sequence"])
        )
        if exclusion.is_excluded(complex_identity):
            excluded_request_count += 1
            continue
        novel_requests.append(request)
    if not novel_requests:
        raise TerminalCandidatePortfolioError(
            "cross-generation exclusion removed every terminal request; collect genuinely novel MCTS candidates"
        )
    fallback = int(search["inherited_terminal_fallback_backup_count"])
    total = int(search["total_simulation_count"])
    fallback_fraction = fallback / total

    # Context+sequence is the complex-evaluation identity at this stage. Keep the
    # strongest deterministic representative if the search emitted duplicates.
    representatives: dict[tuple[str, str], Mapping[str, Any]] = {}
    for request in novel_requests:
        key = (str(request["context_id"]), str(request["sequence"]))
        incumbent = representatives.get(key)
        rank = (
            -float(request["node_mean_bootstrap_value"]),
            len(request["mutation_history"]),
            -int(request["node_visit_count"]),
            str(request["request_id"]),
        )
        if incumbent is None:
            representatives[key] = request
        else:
            incumbent_rank = (
                -float(incumbent["node_mean_bootstrap_value"]),
                len(incumbent["mutation_history"]),
                -int(incumbent["node_visit_count"]),
                str(incumbent["request_id"]),
            )
            if rank < incumbent_rank:
                representatives[key] = request

    by_context: dict[str, deque[Mapping[str, Any]]] = {}
    for context_id in sorted({value[0] for value in representatives}):
        values = [value for (context, _), value in representatives.items() if context == context_id]
        values.sort(key=lambda value: (
            -float(value["node_mean_bootstrap_value"]),
            len(value["mutation_history"]),
            -int(value["node_visit_count"]),
            str(value["request_id"]),
        ))
        by_context[context_id] = deque(values)
    selected = []
    per_context = defaultdict(int)
    per_root = defaultdict(int)
    while len(selected) < config.maximum_candidate_count:
        advanced = False
        for context_id in sorted(by_context):
            if len(selected) >= config.maximum_candidate_count:
                break
            if per_context[context_id] >= config.maximum_candidates_per_context:
                continue
            queue = by_context[context_id]
            choice = None
            while queue:
                value = queue.popleft()
                if per_root[str(value["root_id"])] < config.maximum_candidates_per_root:
                    choice = value; break
            if choice is None:
                continue
            selected.append(choice)
            per_context[context_id] += 1
            per_root[str(choice["root_id"])] += 1
            advanced = True
        if not advanced:
            break
    if not selected:
        raise TerminalCandidatePortfolioError("portfolio selection produced no candidates")
    expected_contexts = {str(value["context_id"]) for value in novel_requests}
    selected_contexts = {str(value["context_id"]) for value in selected}
    if selected_contexts != expected_contexts:
        raise TerminalCandidatePortfolioError("diverse portfolio failed to cover every source context")

    candidates = []
    for rank, request in enumerate(selected, start=1):
        identity = {
            "contract": "mcts-terminal-candidate-identity-v1",
            "source_search_sha256": source_search_sha256,
            "request_id": request["request_id"],
        }
        complex_evaluation_identity = stable_complex_evaluation_identity(
            context_id=str(request["context_id"]), sequence=str(request["sequence"])
        )
        candidates.append({
            "candidate_id": _sha(identity), "portfolio_rank": rank,
            "complex_evaluation_identity": complex_evaluation_identity,
            "source_request_id": request["request_id"],
            "root_id": request["root_id"], "task_id": request["task_id"],
            "context_id": request["context_id"], "scaffold_id": request["scaffold_id"],
            "pose_id": request["pose_id"], "sequence": request["sequence"],
            "sequence_sha256": hashlib.sha256(str(request["sequence"]).encode()).hexdigest(),
            "mutation_history": request["mutation_history"],
            "terminal_compatible_packing_fingerprints": request["terminal_compatible_packing_fingerprints"],
            "search_path_node_ids": request["search_path_node_ids"],
            "path_fingerprint": request["path_fingerprint"],
            "bootstrap_value": float(request["node_mean_bootstrap_value"]),
            "visit_count": int(request["node_visit_count"]),
            "selection_score_semantics": "DIVERSITY_FIRST_BOOTSTRAP_VALUE_NOT_AFFINITY",
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_backup_status": "PENDING_STRUCTURE_TRUTH",
        })
    sequence_groups = defaultdict(list)
    for candidate in candidates:
        sequence_groups[str(candidate["sequence"])].append(candidate["candidate_id"])
    esmfold_config = {
        "num_recycles": config.esmfold_num_recycles,
        "chunk_size": config.esmfold_chunk_size,
        "max_tokens_per_batch": config.esmfold_max_tokens_per_batch,
    }
    monomer_requests = []
    for sequence in sorted(sequence_groups):
        identity = {
            "contract": "mcts-portfolio-esmfold-request-identity-v1",
            "sequence": sequence, "esmfold_config": esmfold_config,
        }
        monomer_requests.append({
            "request_id": _sha(identity), "sequence": sequence,
            "candidate_ids": sorted(sequence_groups[sequence]),
            "execution_status": "PENDING",
        })
    core = {
        "contract": TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        "target_id": search["target_id"], "source_search_run_sha256": source_search_sha256,
        "config": asdict(config), "config_fingerprint": config.fingerprint,
        "source_terminal_request_count": len(requests),
        "source_exclusion_index_sha256": source_exclusion_index_sha256,
        "historical_complex_evaluation_identity_count": len(excluded_complex_evaluation_identities),
        "cross_generation_excluded_terminal_request_count": excluded_request_count,
        "novel_terminal_request_count_after_cross_generation_exclusion": len(novel_requests),
        "cross_generation_exclusion_status": (
            "ACTIVE" if source_exclusion_index_sha256 is not None else "DISABLED"
        ),
        "cross_generation_exclusion_identity_semantics": "CONTEXT_ID_PLUS_SEQUENCE",
        "deduplicated_context_sequence_count": len(representatives),
        "selected_candidate_count": len(candidates),
        "selected_context_count": len(selected_contexts),
        "selected_root_count": len({value["root_id"] for value in candidates}),
        "unique_monomer_sequence_count": len(monomer_requests),
        "inherited_terminal_fallback_fraction": fallback_fraction,
        "search_budget_diagnostic": (
            "SHALLOW_TREE_SATURATED_SIMULATION_BUDGET"
            if fallback_fraction >= 0.90 else "SEARCH_BUDGET_NOT_SATURATED"
        ),
        "candidates": candidates, "monomer_requests": monomer_requests,
        "monomer_evaluation_status": "PENDING_ESMFOLD",
        "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
        "native_terminal_tree_backup_count": 0,
        "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
        "production_mcts_eligible": False, "production_rl_training_eligible": False,
    }
    return {**core, "portfolio_fingerprint": _sha(core)}
