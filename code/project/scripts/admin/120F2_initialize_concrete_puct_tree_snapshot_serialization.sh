#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F2
# Lossless serialization/restoration for concrete PackingPUCTTree state.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local install_rc=0 syntax_rc=0 import_rc=0 test_rc=0 rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage120f2_${stamp}"
    backup="$report/backup"
    summary="$log_root/120F2_SUMMARY.txt"
    log_file="$log_root/120F2_initialize_concrete_puct_tree_snapshot_serialization.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local module="$project/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
    local test_file="$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py"
    local doc_file="$project/docs/architecture/packing_puct_tree_snapshot_v1.md"

    for required in "$project/pyproject.toml" \
            "$project/src/foldbindrl/mcts/packing_puct_executor.py" \
            "$project/src/foldbindrl/mcts/interleaved_wave_contract.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_120F2_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
            } | tee "$summary" "$log_file"
            return 12021
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_120F2_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 12022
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
"""Lossless content-addressed snapshots for concrete PackingPUCTTree objects."""

from __future__ import annotations

import hashlib
import math
import re
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.packing_puct_executor import (
    PackingPUCTError,
    PackingPUCTTree,
    SearchAction,
    SearchNode,
)


PACKING_PUCT_TREE_SNAPSHOT_CONTRACT = "packing-puct-tree-snapshot-v1"
PACKING_PUCT_TREE_NODE_CONTRACT = "packing-puct-tree-snapshot-node-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class PackingPUCTSnapshotError(ValueError):
    """Raised when a tree snapshot is incomplete or identity-inconsistent."""


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str, *, optional: bool = False) -> str | None:
    if value is None and optional:
        return None
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise PackingPUCTSnapshotError(f"{label} must be 64 lowercase hexadecimal characters")
    return result


def _text(value: object, label: str) -> str:
    result = str(value).strip()
    if not result:
        raise PackingPUCTSnapshotError(f"{label} must be non-empty")
    return result


def _count(value: object, label: str) -> int:
    if isinstance(value, bool):
        raise PackingPUCTSnapshotError(f"{label} must be a non-negative integer")
    result = int(value)
    if result < 0:
        raise PackingPUCTSnapshotError(f"{label} must be a non-negative integer")
    return result


def _finite(value: object, label: str) -> float:
    result = float(value)
    if not math.isfinite(result):
        raise PackingPUCTSnapshotError(f"{label} must be finite")
    return result


def _node_record(node: SearchNode) -> dict[str, Any]:
    action = None
    if node.action_from_parent is not None:
        action = {
            "position": int(node.action_from_parent.position),
            "amino_acid": str(node.action_from_parent.amino_acid),
            "prior": float(node.action_from_parent.prior),
            "key": node.action_from_parent.key,
        }
    core = {
        "contract": PACKING_PUCT_TREE_NODE_CONTRACT,
        "node_id": node.node_id,
        "parent_node_id": node.parent.node_id if node.parent is not None else None,
        "action_from_parent": action,
        "context_id": node.context_id,
        "sequence": node.sequence,
        "mutation_history": [list(value) for value in node.mutation_history],
        "remaining_budget": int(node.remaining_budget),
        "viable_packing_fingerprints": list(node.viable_packing_fingerprints),
        "rotamer_assignments": [list(value) for value in node.rotamer_assignments],
        "prior": float(node.prior),
        "visits": int(node.visits),
        "value_sum": float(node.value_sum),
        "cached_value": node.cached_value,
        "expanded": bool(node.expanded),
        "terminal_compatible_packing_fingerprints": list(
            node.terminal_compatible_packing_fingerprints
        ),
        "child_action_keys": sorted(node.children),
    }
    return {**core, "node_record_fingerprint": _sha(core)}


def snapshot_tree(
    *, tree: PackingPUCTTree, target_id: str, cycle_id: str, run_id: str,
    wave_index: int, search_workplan_sha256: str, checkpoint_sha256: str,
) -> dict[str, Any]:
    if isinstance(wave_index, bool) or wave_index < 0:
        raise PackingPUCTSnapshotError("wave_index must be a non-negative integer")
    if tree.root.node_id not in tree.nodes or tree.nodes[tree.root.node_id] is not tree.root:
        raise PackingPUCTSnapshotError("tree root is absent from node inventory")
    if len(tree.nodes) != len({node.node_id for node in tree.nodes.values()}):
        raise PackingPUCTSnapshotError("tree node identities are not unique")
    for key, node in tree.nodes.items():
        if key != node.node_id:
            raise PackingPUCTSnapshotError("tree node dictionary key differs from node identity")
        if node.parent is None and node is not tree.root:
            raise PackingPUCTSnapshotError("non-root tree node has no parent")
        for action_key, child in node.children.items():
            if child.parent is not node or child.action_from_parent is None \
                    or child.action_from_parent.key != action_key:
                raise PackingPUCTSnapshotError("tree child edge identity differs")
    records = [_node_record(tree.nodes[key]) for key in sorted(tree.nodes)]
    provider = getattr(tree, "packing_provider", None)
    provider_id = str(provider.provider_id) if provider is not None else None
    counters = {
        "total_leaf_backup_count": _count(tree.total_leaf_backup_count, "total backups"),
        "neural_forward_backup_count": _count(
            tree.neural_forward_backup_count, "neural backups"
        ),
        "inherited_terminal_fallback_backup_count": _count(
            tree.inherited_terminal_fallback_backup_count, "fallback backups"
        ),
        "native_terminal_backup_count": _count(
            getattr(tree, "native_terminal_backup_count", 0), "native backups"
        ),
        "on_demand_request_count": _count(
            getattr(tree, "on_demand_request_count", 0), "on-demand requests"
        ),
        "on_demand_feasible_count": _count(
            getattr(tree, "on_demand_feasible_count", 0), "on-demand feasible"
        ),
        "on_demand_rejection_count": _count(
            getattr(tree, "on_demand_rejection_count", 0), "on-demand rejections"
        ),
    }
    if counters["neural_forward_backup_count"] \
            + counters["inherited_terminal_fallback_backup_count"] \
            > counters["total_leaf_backup_count"]:
        raise PackingPUCTSnapshotError("bootstrap backup counter decomposition differs")
    core = {
        "contract": PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
        "target_id": _text(target_id, "target_id"),
        "cycle_id": _text(cycle_id, "cycle_id"),
        "run_id": _text(run_id, "run_id"),
        "wave_index": int(wave_index),
        "search_workplan_sha256": _hash(search_workplan_sha256, "search workplan"),
        "checkpoint_sha256": _hash(checkpoint_sha256, "checkpoint"),
        "task_id": _text(tree.task["task_id"], "task_id"),
        "root_id": _text(tree.task["root_id"], "root_id"),
        "context_id": tree.root.context_id,
        "root_node_id": tree.root.node_id,
        "maximum_branching": int(tree.maximum_branching),
        "c_puct": float(tree.c_puct),
        "packing_runtime_mode": "ON_DEMAND" if getattr(tree, "on_demand_mode", False)
                                else "PRECOMPUTED",
        "packing_provider_id": provider_id,
        "maximum_on_demand_proposals": int(
            getattr(tree, "maximum_on_demand_proposals", tree.maximum_branching)
        ),
        "applied_terminal_event_ids": sorted(
            str(value) for value in getattr(tree, "applied_terminal_event_ids", set())
        ),
        "counters": counters,
        "node_count": len(records),
        "nodes": records,
    }
    return {**core, "snapshot_fingerprint": _sha(core)}


def _validated_document(document: Mapping[str, Any]) -> Mapping[str, Any]:
    if document.get("contract") != PACKING_PUCT_TREE_SNAPSHOT_CONTRACT:
        raise PackingPUCTSnapshotError("tree snapshot contract differs")
    fingerprint = _hash(document.get("snapshot_fingerprint"), "snapshot fingerprint")
    core = {key: value for key, value in document.items() if key != "snapshot_fingerprint"}
    if fingerprint != _sha(core):
        raise PackingPUCTSnapshotError("tree snapshot fingerprint differs")
    rows = document.get("nodes")
    if not isinstance(rows, list) or int(document.get("node_count", -1)) != len(rows) \
            or not rows:
        raise PackingPUCTSnapshotError("tree snapshot node inventory differs")
    return document


def restore_tree(
    document: Mapping[str, Any], *, task: Mapping[str, Any],
    root_record: Mapping[str, Any], verified_context: Mapping[str, Any],
    expected_search_workplan_sha256: str, expected_checkpoint_sha256: str,
    packing_provider: Any | None = None, static_geometry: Any | None = None,
) -> PackingPUCTTree:
    value = _validated_document(document)
    if value["search_workplan_sha256"] != _hash(
        expected_search_workplan_sha256, "expected workplan"
    ) or value["checkpoint_sha256"] != _hash(
        expected_checkpoint_sha256, "expected checkpoint"
    ):
        raise PackingPUCTSnapshotError("tree snapshot workplan/checkpoint binding differs")
    if str(task.get("task_id")) != value["task_id"] \
            or str(task.get("root_id")) != value["root_id"]:
        raise PackingPUCTSnapshotError("tree snapshot task identity differs")
    on_demand = value["packing_runtime_mode"] == "ON_DEMAND"
    if on_demand:
        if packing_provider is None or static_geometry is None:
            raise PackingPUCTSnapshotError("on-demand tree restoration requires physical provider")
        if str(packing_provider.provider_id) != value["packing_provider_id"]:
            raise PackingPUCTSnapshotError("tree snapshot packing provider identity differs")
    elif packing_provider is not None or value.get("packing_provider_id") is not None:
        raise PackingPUCTSnapshotError("precomputed snapshot cannot bind an on-demand provider")
    tree = PackingPUCTTree(
        task=task, root_record=root_record, verified_context=verified_context,
        maximum_branching=int(value["maximum_branching"]),
        c_puct=_finite(value["c_puct"], "c_puct"),
        packing_provider=packing_provider, static_geometry=static_geometry,
        maximum_on_demand_proposals=int(value["maximum_on_demand_proposals"]),
    )
    nodes: dict[str, SearchNode] = {}
    rows_by_id: dict[str, Mapping[str, Any]] = {}
    for row in value["nodes"]:
        if not isinstance(row, Mapping) \
                or row.get("contract") != PACKING_PUCT_TREE_NODE_CONTRACT:
            raise PackingPUCTSnapshotError("tree snapshot node contract differs")
        row_core = {key: item for key, item in row.items() if key != "node_record_fingerprint"}
        if row.get("node_record_fingerprint") != _sha(row_core):
            raise PackingPUCTSnapshotError("tree snapshot node fingerprint differs")
        cached = row.get("cached_value")
        node = SearchNode(
            context_id=str(row["context_id"]), sequence=str(row["sequence"]),
            mutation_history=tuple(tuple(item) for item in row["mutation_history"]),
            remaining_budget=int(row["remaining_budget"]),
            viable_packing_fingerprints=tuple(row["viable_packing_fingerprints"]),
            rotamer_assignments=tuple(tuple(item) for item in row["rotamer_assignments"]),
            prior=_finite(row["prior"], "node prior"),
            visits=_count(row["visits"], "node visits"),
            value_sum=_finite(row["value_sum"], "node value sum"),
            cached_value=None if cached is None else _finite(cached, "cached value"),
            expanded=bool(row["expanded"]),
            terminal_compatible_packing_fingerprints=tuple(
                row["terminal_compatible_packing_fingerprints"]
            ),
        )
        node_id = _hash(row.get("node_id"), "node id")
        if node.node_id != node_id or node_id in nodes:
            raise PackingPUCTSnapshotError("restored node identity differs or is duplicated")
        nodes[node_id] = node
        rows_by_id[node_id] = row
    root_node_id = _hash(value.get("root_node_id"), "root node id")
    if root_node_id not in nodes:
        raise PackingPUCTSnapshotError("snapshot root node is absent")
    for node_id, row in rows_by_id.items():
        parent_id = row.get("parent_node_id")
        action_value = row.get("action_from_parent")
        node = nodes[node_id]
        if parent_id is None:
            if node_id != root_node_id or action_value is not None:
                raise PackingPUCTSnapshotError("snapshot root edge identity differs")
            continue
        parent_key = _hash(parent_id, "parent node id")
        if parent_key not in nodes or not isinstance(action_value, Mapping):
            raise PackingPUCTSnapshotError("snapshot parent/action edge is incomplete")
        action = SearchAction(
            int(action_value["position"]), str(action_value["amino_acid"]),
            _finite(action_value["prior"], "action prior"),
        )
        if action.key != action_value.get("key"):
            raise PackingPUCTSnapshotError("snapshot action key differs")
        parent = nodes[parent_key]
        if action.key in parent.children:
            raise PackingPUCTSnapshotError("snapshot parent has duplicate action edges")
        node.parent = parent
        node.action_from_parent = action
        parent.children[action.key] = node
    for node_id, row in rows_by_id.items():
        if sorted(nodes[node_id].children) != sorted(row.get("child_action_keys", [])):
            raise PackingPUCTSnapshotError("snapshot child action inventory differs")
    reachable: set[str] = set()
    pending = [nodes[root_node_id]]
    while pending:
        node = pending.pop()
        if node.node_id in reachable:
            raise PackingPUCTSnapshotError("restored tree contains a cycle")
        reachable.add(node.node_id)
        pending.extend(node.children.values())
    if reachable != set(nodes):
        raise PackingPUCTSnapshotError("restored tree contains unreachable nodes")
    counters = value["counters"]
    tree.root = nodes[root_node_id]
    tree.nodes = nodes
    tree.total_leaf_backup_count = _count(counters["total_leaf_backup_count"], "total backups")
    tree.neural_forward_backup_count = _count(
        counters["neural_forward_backup_count"], "neural backups"
    )
    tree.inherited_terminal_fallback_backup_count = _count(
        counters["inherited_terminal_fallback_backup_count"], "fallback backups"
    )
    tree.native_terminal_backup_count = _count(
        counters["native_terminal_backup_count"], "native backups"
    )
    tree.on_demand_request_count = _count(counters["on_demand_request_count"], "requests")
    tree.on_demand_feasible_count = _count(counters["on_demand_feasible_count"], "feasible")
    tree.on_demand_rejection_count = _count(counters["on_demand_rejection_count"], "rejections")
    event_ids = {_hash(item, "terminal event id") for item in value["applied_terminal_event_ids"]}
    if len(event_ids) != len(value["applied_terminal_event_ids"]):
        raise PackingPUCTSnapshotError("snapshot applied terminal event ids are duplicated")
    tree.applied_terminal_event_ids = event_ids
    if snapshot_tree(
        tree=tree, target_id=value["target_id"], cycle_id=value["cycle_id"],
        run_id=value["run_id"], wave_index=int(value["wave_index"]),
        search_workplan_sha256=value["search_workplan_sha256"],
        checkpoint_sha256=value["checkpoint_sha256"],
    )["snapshot_fingerprint"] != value["snapshot_fingerprint"]:
        raise PackingPUCTSnapshotError("restored tree does not reproduce snapshot fingerprint")
    return tree


__all__ = [
    "PACKING_PUCT_TREE_NODE_CONTRACT", "PACKING_PUCT_TREE_SNAPSHOT_CONTRACT",
    "PackingPUCTSnapshotError", "restore_tree", "snapshot_tree",
]
PY

    cat > "$test_file" <<'PY'
from copy import deepcopy

import pytest

from foldbindrl.mcts.packing_puct_executor import (
    PackingPUCTTree,
    SearchAction,
    SearchNode,
)
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PackingPUCTSnapshotError,
    restore_tree,
    snapshot_tree,
)


TASK = {
    "task_id": "task", "root_id": "seed", "context_id": "ctx",
    "scaffold_id": "HHH", "pose_id": "pose",
    "initial_state": {
        "context_id": "ctx", "sequence": "AAA", "mutation_history": [],
        "remaining_budget": 2, "viable_packing_fingerprints": ["a" * 64],
        "rotamer_assignments": [],
    },
}


def _tree():
    tree = PackingPUCTTree(
        task=TASK, root_record={}, verified_context={}, maximum_branching=2,
        c_puct=1.5,
    )
    root = tree.root
    root.visits = 7
    root.value_sum = 1.75
    root.cached_value = 0.2
    root.expanded = True
    child = SearchNode(
        context_id="ctx", sequence="AKA", mutation_history=((1, "A", "K"),),
        remaining_budget=1, viable_packing_fingerprints=("b" * 64,),
        rotamer_assignments=((1, "K"),), prior=0.7, parent=root,
        action_from_parent=SearchAction(1, "K", 0.7), visits=3,
        value_sum=1.2, cached_value=0.4, expanded=False,
        terminal_compatible_packing_fingerprints=("b" * 64,),
    )
    root.children[child.action_from_parent.key] = child
    tree.nodes[child.node_id] = child
    tree.total_leaf_backup_count = 7
    tree.neural_forward_backup_count = 5
    tree.inherited_terminal_fallback_backup_count = 2
    tree.native_terminal_backup_count = 1
    tree.applied_terminal_event_ids = {"e" * 64}
    return tree


def _snapshot(tree):
    return snapshot_tree(
        tree=tree, target_id="target", cycle_id="cycle", run_id="run",
        wave_index=1, search_workplan_sha256="c" * 64,
        checkpoint_sha256="d" * 64,
    )


def test_tree_roundtrip_preserves_nodes_edges_and_statistics():
    original = _tree()
    document = _snapshot(original)
    restored = restore_tree(
        document, task=TASK, root_record={}, verified_context={},
        expected_search_workplan_sha256="c" * 64,
        expected_checkpoint_sha256="d" * 64,
    )
    assert _snapshot(restored) == document
    assert restored.root.visits == 7
    assert restored.root.children["1:K"].sequence == "AKA"
    assert restored.native_terminal_backup_count == 1
    assert restored.applied_terminal_event_ids == {"e" * 64}


def test_modified_node_statistics_break_snapshot_fingerprint():
    document = _snapshot(_tree())
    damaged = deepcopy(document)
    damaged["nodes"][0]["visits"] += 1
    with pytest.raises(PackingPUCTSnapshotError, match="snapshot fingerprint differs"):
        restore_tree(
            damaged, task=TASK, root_record={}, verified_context={},
            expected_search_workplan_sha256="c" * 64,
            expected_checkpoint_sha256="d" * 64,
        )


def test_checkpoint_binding_cannot_change_at_restore():
    with pytest.raises(PackingPUCTSnapshotError, match="binding differs"):
        restore_tree(
            _snapshot(_tree()), task=TASK, root_record={}, verified_context={},
            expected_search_workplan_sha256="c" * 64,
            expected_checkpoint_sha256="f" * 64,
        )
PY

    cat > "$doc_file" <<'MD'
# Packing PUCT Tree Snapshot v1

Stage 120F2 serializes every concrete MCTS node, edge and mutable statistic needed to
continue the same search after a native terminal micro-batch backup. It preserves the
sequence state, mutation history, remaining budget, packing evidence, rotamer
assignments, priors, visit counts, value sums, cached neural values, expansion flags,
terminal-compatible packing inventory and parent/child action graph.

Snapshots are bound to target, cycle, run, wave, search workplan, Policy-Value
checkpoint and physical packing provider. Restoration rebuilds node objects and edges,
then reserializes the result and requires an identical content fingerprint.

This stage does not patch the GPU runner, write a real production snapshot or launch a
learning cycle. Native terminal event application and wave execution remain pending.
MD

    "$python_bin" -m py_compile "$module" "$test_file" \
        >> "$log_file" 2>&1 || syntax_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -c \
        'from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree, restore_tree; print("TREE_SNAPSHOT_IMPORT=PASS")' \
        >> "$log_file" 2>&1 || import_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_file" "$project/tests/unit/mcts/test_interleaved_wave_contract.py" \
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
            echo 'STAGE_120F2_STATUS=FAIL'
            echo "INSTALL_RC=$install_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 12029
    fi

    {
        echo 'STAGE_120F2_STATUS=PASS'
        echo 'CONCRETE_PUCT_TREE_SNAPSHOT_READY=true'
        echo 'LOSSLESS_NODE_AND_EDGE_SERIALIZATION_READY=true'
        echo 'VISIT_AND_VALUE_STATISTICS_PRESERVED=true'
        echo 'DYNAMIC_SEQUENCE_AND_PACKING_STATE_PRESERVED=true'
        echo 'TERMINAL_EVENT_DEDUPLICATION_STATE_PRESERVED=true'
        echo 'WORKPLAN_CHECKPOINT_PROVIDER_BINDING_READY=true'
        echo 'ROUNDTRIP_FINGERPRINT_VERIFICATION_READY=true'
        echo 'REAL_PRODUCTION_TREE_SNAPSHOT_PENDING=true'
        echo 'NATIVE_TERMINAL_EVENT_APPLICATION_PENDING=true'
        echo 'PRODUCTION_MCTS_WIRED=false'
        echo 'NEW_LEARNING_CYCLE_LAUNCHED=false'
        echo 'MODEL_AND_CHECKPOINT_UNCHANGED=true'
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
