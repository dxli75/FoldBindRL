#!/usr/bin/env bash
# FoldBindRL_next Stage 10AK: GPU3 packing-aware PUCT search and terminal request emission.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/92_initialize_gpu3_packing_puct_executor.log"
    local payload="${log_root}/payload.92.$$"
    local import_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AK_STATUS=FAIL\nRC=921\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 921
    fi
    for required in \
        src/foldbindrl/mcts/production_workplan.py \
        src/foldbindrl/model/bootstrap_value_provider.py \
        src/foldbindrl/context/rotamer_verified.py \
        src/foldbindrl/model/packing_policy_features.py \
        src/foldbindrl/model/packing_aware_policy_value.py; do
        if [ ! -f "$project/$required" ]; then
            printf 'STAGE_10AK_STATUS=FAIL\nRC=922\nREASON=STAGE_10AJ_OR_DYNAMIC_PACKING_PREREQUISITE_MISSING\nMISSING=%s\nLOG=%s\n' "$required" "$log_file"
            return 922
        fi
    done
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" "$python_bin" -c \
        'import numpy, torch; from foldbindrl.context.rotamer_verified import PackingConstraintTransition; from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider' \
        >>"$log_file" 2>&1 || import_rc=$?
    if [ "$import_rc" -ne 0 ]; then
        printf 'STAGE_10AK_STATUS=FAIL\nRC=923\nREASON=PYTORCH_NUMPY_OR_PROJECT_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$import_rc" "$log_file"
        return 923
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/run" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 924

    cat >"$payload/src/foldbindrl/mcts/packing_puct_executor.py" <<'PY'
"""Packing-aware PUCT mechanics with neural leaves and pending native terminals."""

from __future__ import annotations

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

    def __init__(self) -> None:
        self.packing_encoder = PackingPolicyFeatureEncoder()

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
        packing = self.packing_encoder.encode(
            context=context,
            sequence=node.sequence,
            viable_packing_fingerprints=node.viable_packing_fingerprints,
            rotamer_assignments=node.rotamer_assignments,
        )
        packing_mask = packing.packing_action_mask.copy()
        for position, _ in node.rotamer_assignments:
            packing_mask[position, :] = False
        effective = state_action & packing_mask
        if node.remaining_budget <= 0 or not bool(effective.any()):
            node.terminal_compatible_packing_fingerprints = \
                packing.terminal_compatible_packing_fingerprints
            return None
        identity = {
            "contract": "dynamic-packing-policy-value-input-v1",
            "root_input_fingerprint": source.input_fingerprint,
            "node_id": node.node_id,
            "packing_feature_fingerprint": packing.feature_fingerprint,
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
        node.terminal_compatible_packing_fingerprints = \
            packing.terminal_compatible_packing_fingerprints
        return PackingAwarePolicyValueSample(
            base=PolicyValueSample(
                initial_sample.base.root_id, node.context_id,
                initial_sample.base.scaffold_id, initial_sample.base.pose_id, encoded,
            ),
            packing_action_mask=packing_mask,
            packing_action_features=packing.packing_action_features,
            packing_state_features=packing.packing_state_features,
            packing_feature_fingerprint=sha(identity),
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
    ) -> None:
        state = task["initial_state"]
        self.task = task
        self.root_record = root_record
        self.context = verified_context
        self.maximum_branching = int(maximum_branching)
        self.c_puct = float(c_puct)
        self.transition = PackingConstraintTransition()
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

    def expand(self, node: SearchNode, probabilities: np.ndarray) -> None:
        if node.expanded:
            raise PackingPUCTError("MCTS node expanded more than once")
        committed = {position for position, _ in node.rotamer_assignments}
        candidates = []
        for position in range(len(node.sequence)):
            if position in committed:
                continue
            for column, amino_acid in enumerate(AMINO_ACID_ORDER):
                probability = float(probabilities[position, column])
                if probability > 0.0 and amino_acid != node.sequence[position]:
                    candidates.append((probability, position, amino_acid))
        candidates.sort(key=lambda value: (-value[0], value[1], value[2]))
        candidates = candidates[:self.maximum_branching]
        prior_total = sum(value[0] for value in candidates)
        for probability, position, amino_acid in candidates:
            packing_state = ViablePackingState(
                node.context_id, node.viable_packing_fingerprints, node.rotamer_assignments,
            )
            next_packing = self.transition.transition(
                self.context, packing_state, position, amino_acid,
            )
            previous = node.sequence[position]
            sequence = node.sequence[:position] + amino_acid + node.sequence[position + 1:]
            action = SearchAction(position, amino_acid, probability / max(prior_total, 1e-12))
            child = SearchNode(
                context_id=node.context_id, sequence=sequence,
                mutation_history=node.mutation_history + ((position, previous, amino_acid),),
                remaining_budget=node.remaining_budget - 1,
                viable_packing_fingerprints=next_packing.viable_packing_fingerprints,
                rotamer_assignments=next_packing.rotamer_assignments,
                prior=action.prior, parent=node, action_from_parent=action,
            )
            if child.node_id in self.nodes:
                continue
            node.children[action.key] = child
            self.nodes[child.node_id] = child
        node.expanded = True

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
            "root_policy_target_status": "PROVISIONAL_PENDING_NATIVE_TERMINAL",
            "root_policy_target": policy_target,
            "terminal_request_count": len(requests), "terminal_requests": requests,
        }
PY

    cat >"$payload/scripts/run/run_gpu3_packing_puct_search.py" <<'PY'
#!/usr/bin/env python3
"""Execute batched independent-root PUCT rounds on one explicitly selected GPU."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT, DynamicPackingSampleEncoder,
    PackingPUCTError, PackingPUCTTree,
)
from foldbindrl.mcts.production_workplan import PRODUCTION_MCTS_WORKPLAN_CONTRACT
from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    collate_packing_policy_value_inputs, load_real_packing_policy_value_samples,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "production_mcts_search_runs"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PackingPUCTError("content-addressed production search collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--workplan", required=True, type=Path)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise PackingPUCTError("exactly the requested physical GPU must be visible")
        workplan_path, workplan = load_content_addressed(args.workplan, PRODUCTION_MCTS_WORKPLAN_CONTRACT)
        if workplan.get("workplan_status") != "READY" or workplan.get("execution_status") != "PENDING" \
                or int(workplan["search_config"]["physical_gpu_id"]) != args.physical_gpu_id:
            raise PackingPUCTError("production MCTS workplan is not ready for this GPU")
        if args.checkpoint.stem != workplan.get("checkpoint_sha256"):
            raise PackingPUCTError("workplan and checkpoint identity differ")
        provider = BootstrapValueProvider.load(args.checkpoint, device="cuda:0")
        verified_path, verified = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        roots_path, roots = load_content_addressed(
            args.packing_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
        )
        if roots_path.stem != workplan.get("source_packing_root_artifact_sha256") \
                or roots.get("verified_context_artifact_sha256") != verified_path.stem:
            raise PackingPUCTError("workplan, packing roots and verified contexts differ")
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
        )
        sample_by_root = {value.base.root_id: value for value in samples}
        root_by_id = {str(value["root_id"]): value for value in roots["roots"]}
        context_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
        if set(sample_by_root) != set(root_by_id):
            raise PackingPUCTError("real tensor samples and packing roots differ")
        config = workplan["search_config"]
        trees = []
        for task in workplan["tasks"]:
            root = root_by_id[str(task["root_id"])]
            context = context_by_id[str(task["context_id"])]
            trees.append(PackingPUCTTree(
                task=task, root_record=root, verified_context=context,
                maximum_branching=int(config["maximum_branching"]), c_puct=float(config["c_puct"]),
            ))
        encoder = DynamicPackingSampleEncoder()
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        simulations = int(config["simulations_per_root"])
        for _ in range(simulations):
            pending = []
            immediate = []
            for tree in trees:
                leaf, path = tree.select_leaf()
                if leaf.expanded and not leaf.children:
                    fallback = leaf.cached_value
                    if fallback is None and leaf.parent is not None:
                        fallback = leaf.parent.cached_value
                    if fallback is None:
                        fallback = float(tree.task["known_root_value_target"])
                    immediate.append((tree, leaf, path, fallback))
                    continue
                sample = encoder.encode(
                    initial_sample=sample_by_root[str(tree.task["root_id"])],
                    parent_sequence=str(tree.root_record["parent_sequence"]),
                    context=tree.context, node=leaf, initial_budget=initial_budget,
                )
                if sample is None:
                    leaf.expanded = True
                    fallback = leaf.cached_value
                    if fallback is None and leaf.parent is not None:
                        fallback = leaf.parent.cached_value
                    if fallback is None:
                        fallback = float(tree.task["known_root_value_target"])
                    leaf.cached_value = float(fallback)
                    immediate.append((tree, leaf, path, leaf.cached_value))
                else:
                    pending.append((tree, leaf, path, sample))
            for tree, leaf, path, value in immediate:
                tree.backup(path, float(value), source="INHERITED_TERMINAL_FALLBACK")
            batch_size = int(config["inference_batch_size"])
            for start in range(0, len(pending), batch_size):
                group = pending[start:start + batch_size]
                batch = collate_packing_policy_value_inputs([value[3] for value in group])
                output = provider.predict(batch)
                probabilities = output["policy_probability"].detach().cpu().numpy()
                values = output["value"].detach().cpu().tolist()
                for (tree, leaf, path, _), policy, value in zip(group, probabilities, values, strict=True):
                    leaf.cached_value = float(value)
                    tree.expand(leaf, policy)
                    tree.backup(path, float(value), source="NEURAL_FORWARD")
        results = [tree.result(int(config["maximum_pending_terminal_requests_per_root"])) for tree in trees]
        total_backups = sum(value["total_bootstrap_leaf_backup_count"] for value in results)
        neural_backups = sum(value["neural_forward_leaf_backup_count"] for value in results)
        fallback_backups = sum(value["inherited_terminal_fallback_backup_count"] for value in results)
        requests = [request for result in results for request in result["terminal_requests"]]
        expected = len(trees) * simulations
        if total_backups != expected or neural_backups + fallback_backups != expected \
                or any(value["root_visit_count"] != simulations for value in results):
            raise PackingPUCTError("bootstrap backup or root visit ledger is incomplete")
        if len({value["request_id"] for value in requests}) != len(requests):
            raise PackingPUCTError("terminal request identity collision")
        core = {
            "contract": PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
            "target_id": workplan["target_id"], "source_workplan_sha256": workplan_path.stem,
            "checkpoint_sha256": provider.checkpoint_path.stem,
            "physical_gpu_id": args.physical_gpu_id,
            "search_count": len(results), "simulation_count_per_root": simulations,
            "total_simulation_count": expected, "total_bootstrap_leaf_backup_count": total_backups,
            "neural_forward_leaf_backup_count": neural_backups,
            "inherited_terminal_fallback_backup_count": fallback_backups,
            "native_terminal_tree_backup_count": 0,
            "provisional_policy_target_count": len(results),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests), "results": results,
            "terminal_requests": requests,
            "search_execution_status": "COMPLETE",
            "terminal_structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
        }
        document = {**core, "search_run_fingerprint": hashlib.sha256(canonical(core)).hexdigest()}
        cache_path = artifact_sha = None; roundtrip = False
        if args.write: cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "search_run_fingerprint": document["search_run_fingerprint"],
            "search_count": len(results), "total_simulation_count": expected,
            "total_bootstrap_leaf_backup_count": total_backups,
            "neural_forward_leaf_backup_count": neural_backups,
            "inherited_terminal_fallback_backup_count": fallback_backups,
            "native_terminal_tree_backup_count": 0,
            "provisional_policy_target_count": len(results),
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "novel_terminal_request_count": len(requests),
            "search_execution_status": "COMPLETE",
            "terminal_structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (PackingPUCTError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_packing_puct_executor.py" <<'PY'
from foldbindrl.mcts.packing_puct_executor import SearchNode


def test_node_path_identity_and_backup_statistics_are_deterministic():
    root = SearchNode("c", "AAA", (), 2, ("p",), ())
    child = SearchNode(
        "c", "KAA", ((0, "A", "K"),), 1, ("p",), ((0, "K"),),
        parent=root,
    )
    assert child.path() == (root, child)
    assert len(root.node_id) == 64 and len(child.node_id) == 64
    assert root.node_id != child.node_id
    root.visits = 2; root.value_sum = 1.0
    assert root.mean_value == 0.5
PY

    cat >"$payload/docs/architecture/gpu3_packing_puct_executor.md" <<'MD'
# GPU3 packing-aware PUCT executor

Stage 10AK runs one simulation round across independent roots and batches the
unexpanded leaves for GPU inference. Dynamic packing transitions monotonically
filter viable simultaneous side-chain alternatives. Already committed packing
positions cannot be reassigned, and the topology mask, no-op mask and packing mask
are intersected before policy selection.

Every simulation performs exactly one bootstrap leaf backup. A node with legal actions
uses a real neural forward; an exhausted node awaiting structure truth inherits its
nearest available neural estimate and is counted separately. Neither source is native
terminal truth. Nodes whose current sequence matches a complete
packing become pending structure requests with their full root-to-leaf node path.
Their root visit distributions remain provisional until ESMFold/Boltz terminal truth
returns and an exactly-once native receipt is committed.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10AK_STATUS=FAIL\nRC=925\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"
        return 925
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    chmod 750 "$project/scripts/run/run_gpu3_packing_puct_search.py" >>"$log_file" 2>&1 || install_rc=1
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10AK_STATUS=FAIL\nRC=926\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 926
    fi
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?; rm -rf "$payload" >>"$log_file" 2>&1
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AK_STATUS=FAIL\nRC=927\nTEST_RC=%s\nREASON=PACKING_PUCT_EXECUTOR_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"
        return 927
    fi
    printf '%s\n' \
        'STAGE_10AK_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'GPU3_BATCHED_BOOTSTRAP_VALUE_READY=true' 'PACKING_AWARE_PUCT_READY=true' \
        'DYNAMIC_VIABLE_PACKING_TRANSITION_READY=true' 'FULL_SEARCH_PATH_RECORDING_READY=true' \
        'NOVEL_TERMINAL_REQUEST_EMISSION_READY=true' 'REAL_GPU3_SEARCH_EXECUTION_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
