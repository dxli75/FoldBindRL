"""Resumable PUCT simulation waves and persistent terminal-candidate ledger."""

from __future__ import annotations

import hashlib
import math
from dataclasses import dataclass
from typing import Any, Callable, Mapping, Sequence

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.packing_puct_executor import (
    AMINO_ACID_ORDER,
    PackingPUCTError,
    PackingPUCTTree,
    SearchNode,
    TERMINAL_REQUEST_CONTRACT,
    sha,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree


TERMINAL_CANDIDATE_LEDGER_CONTRACT = "interleaved-terminal-candidate-ledger-v1"
RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT = "resumable-packing-puct-wave-result-v1"
INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT = (
    "interleaved-internal-node-evidence-collection-v1"
)


class ResumableSearchWaveError(ValueError):
    """Raised when a search wave cannot continue reproducibly."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True)
class TerminalCandidateLedger:
    run_id: str
    issued_request_ids: tuple[str, ...]
    issued_node_ids: tuple[str, ...]
    issued_context_sequence_keys: tuple[str, ...]
    ledger_fingerprint: str

    @classmethod
    def create(
        cls, *, run_id: str, issued_request_ids: Sequence[str] = (),
        issued_node_ids: Sequence[str] = (),
        issued_context_sequence_keys: Sequence[str] = (),
    ) -> "TerminalCandidateLedger":
        run = str(run_id).strip()
        if not run:
            raise ResumableSearchWaveError("terminal candidate ledger run_id is empty")
        request_ids = tuple(sorted(set(str(value) for value in issued_request_ids)))
        node_ids = tuple(sorted(set(str(value) for value in issued_node_ids)))
        keys = tuple(sorted(set(str(value) for value in issued_context_sequence_keys)))
        core = {
            "contract": TERMINAL_CANDIDATE_LEDGER_CONTRACT,
            "run_id": run,
            "issued_request_ids": list(request_ids),
            "issued_node_ids": list(node_ids),
            "issued_context_sequence_keys": list(keys),
        }
        return cls(run, request_ids, node_ids, keys, _sha(core))

    def extend(self, requests: Sequence[Mapping[str, Any]]) -> "TerminalCandidateLedger":
        request_ids = set(self.issued_request_ids)
        node_ids = set(self.issued_node_ids)
        keys = set(self.issued_context_sequence_keys)
        for request in requests:
            request_id = str(request["request_id"])
            node_id = str(request["node_id"])
            key = str(request["context_sequence_key"])
            if request_id in request_ids or node_id in node_ids:
                raise ResumableSearchWaveError(
                    "terminal candidate ledger received an already-issued search path"
                )
            request_ids.add(request_id); node_ids.add(node_id); keys.add(key)
        return TerminalCandidateLedger.create(
            run_id=self.run_id, issued_request_ids=request_ids,
            issued_node_ids=node_ids, issued_context_sequence_keys=keys,
        )

    def to_dict(self) -> dict[str, Any]:
        return {
            "contract": TERMINAL_CANDIDATE_LEDGER_CONTRACT,
            "run_id": self.run_id,
            "issued_request_ids": list(self.issued_request_ids),
            "issued_node_ids": list(self.issued_node_ids),
            "issued_context_sequence_keys": list(self.issued_context_sequence_keys),
            "issued_candidate_count": len(self.issued_request_ids),
            "ledger_fingerprint": self.ledger_fingerprint,
        }


def _fallback_value(tree: PackingPUCTTree, leaf: SearchNode) -> float:
    value = leaf.cached_value
    if value is None and leaf.parent is not None:
        value = leaf.parent.cached_value
    if value is None:
        value = float(tree.task["known_root_value_target"])
    result = float(value)
    if not math.isfinite(result) or not -1.0 <= result <= 1.0:
        raise ResumableSearchWaveError("fallback leaf value is invalid")
    return result


def _root_policy(tree: PackingPUCTTree) -> list[dict[str, Any]]:
    children = sorted(tree.root.children.values(), key=lambda value: (
        -value.visits, -value.mean_value,
        value.action_from_parent.key if value.action_from_parent else "",
    ))
    total = sum(value.visits for value in children)
    return [{
        "position": child.action_from_parent.position,
        "amino_acid": child.action_from_parent.amino_acid,
        "visit_count": child.visits,
        "visit_probability": child.visits / total if total else 0.0,
        "mean_value": child.mean_value,
    } for child in children if child.action_from_parent is not None]


def _candidate_requests(
    tree: PackingPUCTTree, ledger: TerminalCandidateLedger,
) -> list[dict[str, Any]]:
    candidates = [node for node in tree.nodes.values() if (
        node.mutation_history and node.terminal_compatible_packing_fingerprints
    )]
    candidates.sort(key=lambda value: (-value.visits, -value.mean_value, value.node_id))
    result = []
    for node in candidates:
        context_sequence_key = _sha({
            "contract": "interleaved-context-sequence-key-v1",
            "context_id": node.context_id, "sequence": node.sequence,
        })
        if node.node_id in ledger.issued_node_ids:
            continue
        path = [value.node_id for value in node.path()]
        identity = {
            "contract": "mcts-novel-terminal-request-identity-v1",
            "task_id": tree.task["task_id"], "node_id": node.node_id,
            "sequence": node.sequence, "path_fingerprint": sha(path),
        }
        request_id = sha(identity)
        if request_id in ledger.issued_request_ids:
            continue
        result.append({
            "contract": TERMINAL_REQUEST_CONTRACT,
            "request_id": request_id, "task_id": tree.task["task_id"],
            "root_id": tree.task["root_id"], "context_id": node.context_id,
            "scaffold_id": tree.task["scaffold_id"], "pose_id": tree.task["pose_id"],
            "node_id": node.node_id, "context_sequence_key": context_sequence_key,
            "sequence": node.sequence,
            "mutation_history": [list(value) for value in node.mutation_history],
            "remaining_budget": node.remaining_budget,
            "terminal_compatible_packing_fingerprints": list(
                node.terminal_compatible_packing_fingerprints
            ),
            "search_path_node_ids": path, "path_fingerprint": sha(path),
            "node_visit_count": node.visits,
            "node_mean_current_value": node.mean_value,
            "structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
            "native_terminal_backup_status": "BLOCKED_PENDING_TERMINAL_TRUTH",
        })
    return result


def _round_robin_candidates(
    trees: Sequence[PackingPUCTTree], ledger: TerminalCandidateLedger,
    *, global_limit: int, per_root_limit: int,
) -> list[dict[str, Any]]:
    queues = {
        str(tree.task["root_id"]): _candidate_requests(tree, ledger)[:per_root_limit]
        for tree in trees
    }
    selected = []
    selected_request_ids = set(ledger.issued_request_ids)
    selected_context_sequence_keys = set(ledger.issued_context_sequence_keys)
    while len(selected) < global_limit:
        progressed = False
        for root_id in sorted(queues):
            while queues[root_id] and len(selected) < global_limit:
                candidate = queues[root_id].pop(0)
                request_id = str(candidate["request_id"])
                context_sequence_key = str(candidate["context_sequence_key"])
                if request_id in selected_request_ids:
                    continue
                selected.append(candidate)
                selected_request_ids.add(request_id)
                progressed = True
                break
        if not progressed:
            break
    request_ids = {value["request_id"] for value in selected}
    scoped_node_ids = {(value["task_id"], value["node_id"]) for value in selected}
    scoped_paths = {(value["task_id"], value["path_fingerprint"]) for value in selected}
    if len(request_ids) != len(selected) or len(scoped_node_ids) != len(selected) \
            or len(scoped_paths) != len(selected):
        raise ResumableSearchWaveError("fresh terminal tree-scoped search-path identity collision")
    return selected



def _prepare_childless_expanded_retry(node, attempted_node_ids: set[str]) -> bool:
    # Reopen a childless-expanded node at most once per wave when mutation
    # budget remains. This repairs legacy poisoned snapshots without creating
    # an every-simulation retry loop for a truly action-exhausted node.
    if bool(getattr(node, "packing_frontier_exhausted", False)):
        return False
    if (
        not bool(node.expanded)
        or bool(node.children)
        or int(node.remaining_budget) <= 0
    ):
        return False

    node_id = str(node.node_id)
    if node_id in attempted_node_ids:
        return False

    attempted_node_ids.add(node_id)
    node.expanded = False
    return True


def execute_resumable_search_wave(
    *, trees: Sequence[PackingPUCTTree],
    encode_leaf: Callable[[PackingPUCTTree, SearchNode], Any | None],
    infer_batch: Callable[[Sequence[Any]], Sequence[tuple[np.ndarray, float]]],
    ledger: TerminalCandidateLedger, target_id: str, cycle_id: str,
    run_id: str, wave_index: int, search_workplan_sha256: str,
    checkpoint_sha256: str, simulations_per_root: int, inference_batch_size: int,
    terminal_candidate_budget: int, maximum_candidates_per_root: int,
    root_policy_transform: Callable[
        [PackingPUCTTree, SearchNode, Any, np.ndarray], np.ndarray
    ] | None = None,
) -> Mapping[str, Any]:
    values = tuple(trees)
    if not values or ledger.run_id != run_id:
        raise ResumableSearchWaveError("tree inventory or terminal ledger run identity differs")
    for label, number in (
        ("simulations_per_root", simulations_per_root),
        ("inference_batch_size", inference_batch_size),
        ("terminal_candidate_budget", terminal_candidate_budget),
        ("maximum_candidates_per_root", maximum_candidates_per_root),
    ):
        if isinstance(number, bool) or int(number) < 1:
            raise ResumableSearchWaveError(f"{label} must be positive")
    roots = [str(tree.task["root_id"]) for tree in values]
    if len(roots) != len(set(roots)):
        raise ResumableSearchWaveError("search wave root identities are duplicated")
    before = {
        root_id: {
            "root_visits": tree.root.visits,
            "total_backups": tree.total_leaf_backup_count,
            "node_count": len(tree.nodes),
        }
        for root_id, tree in zip(roots, values, strict=True)
    }

    internal_node_evidence_records = []
    for _ in range(int(simulations_per_root)):
        pending = []
        immediate = []
        childless_retry_attempted: set[str] = set()
        for tree in values:
            leaf, path = tree.select_leaf()
            if leaf.expanded and not leaf.children:
                if not _prepare_childless_expanded_retry(leaf, childless_retry_attempted):
                    immediate.append((tree, path, _fallback_value(tree, leaf)))
                    continue
            sample = encode_leaf(tree, leaf)
            if sample is None:
                leaf.expanded = True
                leaf.cached_value = _fallback_value(tree, leaf)
                immediate.append((tree, path, leaf.cached_value))
            else:
                pending.append((tree, leaf, path, sample))
        for tree, path, value in immediate:
            tree.backup(path, value, source="INHERITED_TERMINAL_FALLBACK")
        for start in range(0, len(pending), int(inference_batch_size)):
            group = pending[start:start + int(inference_batch_size)]
            outputs = tuple(infer_batch([value[3] for value in group]))
            if len(outputs) != len(group):
                raise ResumableSearchWaveError("inference output batch size differs")
            for (tree, leaf, path, sample), (policy, value) in zip(
                group, outputs, strict=True
            ):
                array = np.asarray(policy, dtype=np.float64)
                if array.shape != (len(leaf.sequence), len(AMINO_ACID_ORDER)) \
                        or not np.isfinite(array).all() or (array < 0.0).any():
                    raise ResumableSearchWaveError("inference policy is not finite non-negative Lx20")
                scalar = float(value)
                if not math.isfinite(scalar) or not -1.0 <= scalar <= 1.0:
                    raise ResumableSearchWaveError("inference value is invalid")
                if root_policy_transform is not None and leaf is tree.root:
                    transformed = np.asarray(
                        root_policy_transform(
                            tree, leaf, sample, np.array(array, copy=True)
                        ),
                        dtype=np.float64,
                    )
                    if transformed.shape != array.shape \
                            or not np.isfinite(transformed).all() \
                            or (transformed < 0.0).any() \
                            or float(transformed.sum()) <= 0.0:
                        raise ResumableSearchWaveError(
                            "root policy transform returned an invalid policy"
                        )
                    array = transformed
                leaf.cached_value = scalar
                evidence = tree.expand(
                    leaf,
                    array,
                    inference_sample=sample,
                    inference_value=scalar,
                )
                if evidence is not None:
                    internal_node_evidence_records.append(evidence)
                tree.backup(path, scalar, source="NEURAL_FORWARD")

    expected_delta = int(simulations_per_root)
    per_root = []
    for root_id, tree in zip(roots, values, strict=True):
        prior = before[root_id]
        if tree.root.visits - prior["root_visits"] != expected_delta \
                or tree.total_leaf_backup_count - prior["total_backups"] != expected_delta:
            raise ResumableSearchWaveError("search wave simulation/backup ledger differs")
        per_root.append({
            "root_id": root_id,
            "root_visit_count_before": prior["root_visits"],
            "root_visit_count_after": tree.root.visits,
            "bootstrap_backup_count_delta": expected_delta,
            "expanded_node_count_before": prior["node_count"],
            "expanded_node_count_after": len(tree.nodes),
            "root_policy_target": _root_policy(tree),
        })
    requests = _round_robin_candidates(
        values, ledger, global_limit=int(terminal_candidate_budget),
        per_root_limit=int(maximum_candidates_per_root),
    )
    next_ledger = ledger.extend(requests)
    snapshots = [snapshot_tree(
        tree=tree, target_id=target_id, cycle_id=cycle_id, run_id=run_id,
        wave_index=wave_index, search_workplan_sha256=search_workplan_sha256,
        checkpoint_sha256=checkpoint_sha256,
    ) for tree in values]
    core = {
        "contract": RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT,
        "target_id": target_id, "cycle_id": cycle_id, "run_id": run_id,
        "wave_index": int(wave_index),
        "search_workplan_sha256": search_workplan_sha256,
        "checkpoint_sha256": checkpoint_sha256,
        "root_count": len(values),
        "simulations_per_root": int(simulations_per_root),
        "total_simulation_count": len(values) * int(simulations_per_root),
        "fresh_terminal_request_count": len(requests),
        "terminal_requests": requests,
        "terminal_candidate_ledger": next_ledger.to_dict(),
        "per_root_results": per_root,
        "internal_node_evidence": {
            "contract": INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
            "record_count": len(internal_node_evidence_records),
            "records": internal_node_evidence_records,
            "collection_fingerprint": sha({
                "contract": INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
                "records": internal_node_evidence_records,
            }),
        },
        "tree_snapshots": snapshots,
        "tree_snapshot_fingerprints": sorted(
            str(value["snapshot_fingerprint"]) for value in snapshots
        ),
    }
    return {**core, "wave_result_fingerprint": _sha(core)}


__all__ = [
    "INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT",
    "RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT", "TERMINAL_CANDIDATE_LEDGER_CONTRACT",
    "ResumableSearchWaveError", "TerminalCandidateLedger",
    "execute_resumable_search_wave",
]
