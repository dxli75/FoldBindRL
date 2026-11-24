#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F5
# Resumable in-memory search waves with persistent terminal-candidate exclusion.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f5_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F5_SUMMARY.txt"
    log_file="$log_root/120F5_initialize_resumable_search_wave_executor.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    local test_file="$project/tests/unit/mcts/test_resumable_search_wave.py"
    local doc_file="$project/docs/architecture/resumable_search_wave_executor_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/mcts/packing_puct_executor.py" \
            "$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py" \
            "$project/src/foldbindrl/mcts/interleaved_wave_contract.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F5_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12051
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F5_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12052
    fi

    for target in "$module" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || install_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$module")" "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$module" <<'PY'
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
            if request_id in request_ids or node_id in node_ids or key in keys:
                raise ResumableSearchWaveError(
                    "terminal candidate ledger received an already-issued candidate"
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
        if node.node_id in ledger.issued_node_ids \
                or context_sequence_key in ledger.issued_context_sequence_keys:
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
    while len(selected) < global_limit:
        progressed = False
        for root_id in sorted(queues):
            if queues[root_id] and len(selected) < global_limit:
                selected.append(queues[root_id].pop(0)); progressed = True
        if not progressed:
            break
    if len({value["request_id"] for value in selected}) != len(selected) \
            or len({value["context_sequence_key"] for value in selected}) != len(selected):
        raise ResumableSearchWaveError("fresh terminal candidate identity collision")
    return selected


def execute_resumable_search_wave(
    *, trees: Sequence[PackingPUCTTree],
    encode_leaf: Callable[[PackingPUCTTree, SearchNode], Any | None],
    infer_batch: Callable[[Sequence[Any]], Sequence[tuple[np.ndarray, float]]],
    ledger: TerminalCandidateLedger, target_id: str, cycle_id: str,
    run_id: str, wave_index: int, search_workplan_sha256: str,
    checkpoint_sha256: str, simulations_per_root: int, inference_batch_size: int,
    terminal_candidate_budget: int, maximum_candidates_per_root: int,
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

    for _ in range(int(simulations_per_root)):
        pending = []
        immediate = []
        for tree in values:
            leaf, path = tree.select_leaf()
            if leaf.expanded and not leaf.children:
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
            for (tree, leaf, path, _), (policy, value) in zip(group, outputs, strict=True):
                array = np.asarray(policy, dtype=np.float64)
                if array.shape != (len(leaf.sequence), len(AMINO_ACID_ORDER)) \
                        or not np.isfinite(array).all() or (array < 0.0).any():
                    raise ResumableSearchWaveError("inference policy is not finite non-negative Lx20")
                scalar = float(value)
                if not math.isfinite(scalar) or not -1.0 <= scalar <= 1.0:
                    raise ResumableSearchWaveError("inference value is invalid")
                leaf.cached_value = scalar
                tree.expand(leaf, array)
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
        "tree_snapshots": snapshots,
        "tree_snapshot_fingerprints": sorted(
            str(value["snapshot_fingerprint"]) for value in snapshots
        ),
    }
    return {**core, "wave_result_fingerprint": _sha(core)}


__all__ = [
    "RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT", "TERMINAL_CANDIDATE_LEDGER_CONTRACT",
    "ResumableSearchWaveError", "TerminalCandidateLedger",
    "execute_resumable_search_wave",
]
PY

    cat > "$test_file" <<'PY'
import numpy as np

from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingDecision
from foldbindrl.mcts.packing_puct_executor import (
    AMINO_ACID_ORDER,
    PackingPUCTTree,
    SearchAction,
    SearchNode,
)
from foldbindrl.mcts.resumable_search_wave import (
    TerminalCandidateLedger,
    execute_resumable_search_wave,
)


class Provider:
    provider_id = "test-on-demand-provider-v1"

    def evaluate(self, request, geometry):
        return OnDemandPackingDecision.create(
            request=request, provider_id=self.provider_id, feasible=True,
            reason="PASS", packing_fingerprints=("f" * 64,),
            evaluated_candidate_count=1,
        )


def _tree(root_id, amino_acid):
    task = {
        "task_id": "task-" + root_id, "root_id": root_id, "context_id": "ctx-" + root_id,
        "scaffold_id": "HHH", "pose_id": "pose", "known_root_value_target": -0.5,
        "initial_state": {
            "context_id": "ctx-" + root_id, "sequence": "AAA", "mutation_history": [],
            "remaining_budget": 2, "viable_packing_fingerprints": ["a" * 64],
            "rotamer_assignments": [],
        },
    }
    tree = PackingPUCTTree(
        task=task, root_record={}, verified_context={}, maximum_branching=1,
        c_puct=1.5, packing_provider=Provider(), static_geometry=object(),
        maximum_on_demand_proposals=1,
    )
    child = SearchNode(
        context_id=task["context_id"], sequence="A" + amino_acid + "A",
        mutation_history=((1, "A", amino_acid),), remaining_budget=1,
        viable_packing_fingerprints=("b" * 64,),
        rotamer_assignments=((1, amino_acid),), prior=1.0, parent=tree.root,
        action_from_parent=SearchAction(1, amino_acid, 1.0),
        terminal_compatible_packing_fingerprints=("b" * 64,),
        cached_value=0.1, expanded=True,
    )
    tree.root.children[child.action_from_parent.key] = child
    tree.nodes[child.node_id] = child
    tree.root.expanded = True
    return tree


def _encode(tree, leaf):
    return None


def _infer(samples):
    raise AssertionError("terminal-only test wave must not call neural inference")


def _run(trees, ledger, wave):
    return execute_resumable_search_wave(
        trees=trees, encode_leaf=_encode, infer_batch=_infer, ledger=ledger,
        target_id="target", cycle_id="cycle", run_id="run", wave_index=wave,
        search_workplan_sha256="c" * 64, checkpoint_sha256="d" * 64,
        simulations_per_root=1, inference_batch_size=8,
        terminal_candidate_budget=8, maximum_candidates_per_root=2,
    )


def test_wave_updates_existing_tree_and_emits_diverse_fresh_candidates():
    first = _tree("root-1", "K")
    second = _tree("root-2", "R")
    result = _run((first, second), TerminalCandidateLedger.create(run_id="run"), 0)
    assert result["total_simulation_count"] == 2
    assert result["fresh_terminal_request_count"] == 2
    assert [value["root_id"] for value in result["terminal_requests"]] == ["root-1", "root-2"]
    assert first.root.visits == second.root.visits == 1
    assert len(result["tree_snapshots"]) == 2


def test_next_wave_does_not_reissue_nodes_already_in_terminal_ledger():
    tree = _tree("root-1", "K")
    first = _run((tree,), TerminalCandidateLedger.create(run_id="run"), 0)
    ledger_data = first["terminal_candidate_ledger"]
    ledger = TerminalCandidateLedger.create(
        run_id=ledger_data["run_id"],
        issued_request_ids=ledger_data["issued_request_ids"],
        issued_node_ids=ledger_data["issued_node_ids"],
        issued_context_sequence_keys=ledger_data["issued_context_sequence_keys"],
    )
    second = _run((tree,), ledger, 1)
    assert second["fresh_terminal_request_count"] == 0
    assert second["terminal_candidate_ledger"]["issued_candidate_count"] == 1


def test_neural_wave_can_expand_a_restored_root():
    task = {
        "task_id": "task", "root_id": "root", "context_id": "ctx",
        "scaffold_id": "HHH", "pose_id": "pose", "known_root_value_target": -0.5,
        "initial_state": {"context_id": "ctx", "sequence": "AAA",
            "mutation_history": [], "remaining_budget": 2,
            "viable_packing_fingerprints": ["a" * 64], "rotamer_assignments": []},
    }
    tree = PackingPUCTTree(
        task=task, root_record={}, verified_context={}, maximum_branching=1,
        c_puct=1.5, packing_provider=Provider(), static_geometry=object(),
        maximum_on_demand_proposals=1,
    )
    def encode(tree, leaf): return object()
    def infer(samples):
        policy = np.zeros((3, 20), dtype=np.float32)
        policy[1, AMINO_ACID_ORDER.index("K")] = 1.0
        return [(policy, 0.25) for _ in samples]
    result = execute_resumable_search_wave(
        trees=(tree,), encode_leaf=encode, infer_batch=infer,
        ledger=TerminalCandidateLedger.create(run_id="run"), target_id="target",
        cycle_id="cycle", run_id="run", wave_index=0,
        search_workplan_sha256="c" * 64, checkpoint_sha256="d" * 64,
        simulations_per_root=1, inference_batch_size=8,
        terminal_candidate_budget=4, maximum_candidates_per_root=2,
    )
    assert tree.root.visits == 1 and "1:K" in tree.root.children
    assert result["fresh_terminal_request_count"] == 1
PY

    cat > "$doc_file" <<'MD'
# Resumable Search Wave Executor v1

Stage 120F5 executes a bounded number of additional PUCT simulations on existing or
restored tree objects. It preserves all native terminal Q/visit updates already present
in those trees. The Policy-Value checkpoint remains fixed across waves.

A run-scoped TerminalCandidateLedger records every issued request, node and
context-sequence identity. Candidate extraction excludes this complete history, so a
leaf already submitted to ESMFold/Boltz2 is not presented as novel in the next wave.
Fresh candidates are selected by deterministic root round-robin before the global
micro-batch limit is applied.

Each wave emits updated per-root policy statistics, terminal requests, ledger state and
lossless tree snapshots. GPU checkpoint loading and production artifact persistence are
not wired in this foundation stage.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.resumable_search_wave import execute_resumable_search_wave; print("SEARCH_WAVE_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" \
        "$project/tests/unit/mcts/test_multi_root_native_terminal.py" \
        "$project/tests/unit/mcts/test_native_terminal_microbatch.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
        "$project/tests/unit/mcts/test_interleaved_wave_contract.py" \
        -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?

    if [ "$install_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$module" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_120F5_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 12059
    fi

    {
        echo 'STAGE_120F5_STATUS=PASS'
        echo 'RESUMABLE_SEARCH_WAVE_EXECUTOR_READY=true'
        echo 'EXISTING_NATIVE_Q_VISIT_REUSE_READY=true'
        echo 'BOUNDED_ADDITIONAL_SIMULATION_WAVE_READY=true'
        echo 'PERSISTENT_TERMINAL_CANDIDATE_LEDGER_READY=true'
        echo 'CROSS_WAVE_CANDIDATE_REISSUE_PREVENTED=true'
        echo 'DIVERSITY_FIRST_ROOT_ROUND_ROBIN_READY=true'
        echo 'UPDATED_TREE_SNAPSHOT_EMISSION_READY=true'
        echo 'GPU3_PRODUCTION_ADAPTER_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
