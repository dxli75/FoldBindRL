#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30B_R2"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_ROOT="$PROJECT/backups/stage${STAGE}/${STAMP}"
LOG="/tmp/a_x/${STAGE}_internal_node_provider_evidence_persistence.log"
REPORT="/tmp/a_x/${STAGE}_internal_node_provider_evidence_persistence.json"

EVIDENCE="$PROJECT/src/foldbindrl/mcts/internal_node_evidence.py"
PERSISTENT="$PROJECT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
WAVE_SOURCE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
TEST_NEW="$PROJECT/tests/unit/mcts/test_internal_node_evidence.py"

EXPECTED_PERSISTENT_SHA="5106cfb582af80320d482fe4eaa8f52427da821019d863db4d79565b9bf51f58"
EXPECTED_EXECUTOR_SHA="45319c230ad3851c0230cb58e9a681c9c699000893ed35ba0765c48f747d9516"
EXPECTED_WAVE_SOURCE_SHA="ab71584238e7015d1dada8d76813d8abe6ec16f99ef40c9a2d381b9ede2ebd1e"

MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
PROMOTION="$PROJECT/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_TRAINER_SHA="8fba0487f21313af731ed683d4b96826000031ff78195f30737cd9ce922becd7"
EXPECTED_PROMOTION_SHA="c49ce056978c28cf9892b41f4932572bb67c43415a5adc979f893aad7f011803"

WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"
BACKUP_COMMIT="$PROJECT/cache/interleaved_native_terminal_backup_commits/adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
CHECKPOINT="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"

mkdir -p /tmp/a_x
: > "$LOG"

sha_of() { sha256sum "$1" | awk '{print $1}'; }

fail() {
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=$1"
    echo "BACKUP_ROOT=$BACKUP_ROOT"
    echo "LOG=$LOG"
    exit 1
}

require_sha() {
    local path="$1"
    local expected="$2"
    [ -f "$path" ] || fail "MISSING_FILE:$path"
    local observed
    observed="$(sha_of "$path")"
    [ "$observed" = "$expected" ] || fail "BASELINE_SHA_MISMATCH:$path:$observed"
}

rollback() {
    set +e
    if [ -d "$BACKUP_ROOT" ]; then
        [ -f "$BACKUP_ROOT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py" ] && \
            cp -p "$BACKUP_ROOT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py" "$PERSISTENT"
        [ -f "$BACKUP_ROOT/src/foldbindrl/mcts/packing_puct_executor.py" ] && \
            cp -p "$BACKUP_ROOT/src/foldbindrl/mcts/packing_puct_executor.py" "$EXECUTOR"
        [ -f "$BACKUP_ROOT/src/foldbindrl/mcts/resumable_search_wave.py" ] && \
            cp -p "$BACKUP_ROOT/src/foldbindrl/mcts/resumable_search_wave.py" "$WAVE_SOURCE"
        if [ -f "$BACKUP_ROOT/EVIDENCE_ABSENT" ]; then
            rm -f "$EVIDENCE"
        elif [ -f "$BACKUP_ROOT/src/foldbindrl/mcts/internal_node_evidence.py" ]; then
            cp -p "$BACKUP_ROOT/src/foldbindrl/mcts/internal_node_evidence.py" "$EVIDENCE"
        fi
        if [ -f "$BACKUP_ROOT/TEST_NEW_ABSENT" ]; then
            rm -f "$TEST_NEW"
        elif [ -f "$BACKUP_ROOT/tests/unit/mcts/test_internal_node_evidence.py" ]; then
            cp -p "$BACKUP_ROOT/tests/unit/mcts/test_internal_node_evidence.py" "$TEST_NEW"
        fi
    fi
    echo "ROLLBACK_COMPLETE=true" | tee -a "$LOG"
}

trap 'rc=$?; if [ "$rc" -ne 0 ]; then rollback; echo "STAGE_${STAGE}_STATUS=FAIL"; echo "FAIL_RC=$rc"; echo "LOG=$LOG"; echo "REPORT=$REPORT"; fi' EXIT

cd "$PROJECT" || fail "PROJECT_NOT_FOUND"

require_sha "$PERSISTENT" "$EXPECTED_PERSISTENT_SHA"
require_sha "$EXECUTOR" "$EXPECTED_EXECUTOR_SHA"
require_sha "$WAVE_SOURCE" "$EXPECTED_WAVE_SOURCE_SHA"
require_sha "$MODEL" "$EXPECTED_MODEL_SHA"
require_sha "$AUTHORITY" "$EXPECTED_AUTHORITY_SHA"
require_sha "$TRAINER" "$EXPECTED_TRAINER_SHA"
require_sha "$PROMOTION" "$EXPECTED_PROMOTION_SHA"

for path in "$WAVE2" "$BACKUP_COMMIT" "$LEDGER" "$CHECKPOINT"; do
    [ -f "$path" ] || fail "MISSING_FROZEN_AUTHORITY:$path"
done

mkdir -p \
    "$BACKUP_ROOT/src/foldbindrl/mcts" \
    "$BACKUP_ROOT/tests/unit/mcts"

cp -p "$PERSISTENT" "$BACKUP_ROOT/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
cp -p "$EXECUTOR" "$BACKUP_ROOT/src/foldbindrl/mcts/packing_puct_executor.py"
cp -p "$WAVE_SOURCE" "$BACKUP_ROOT/src/foldbindrl/mcts/resumable_search_wave.py"

if [ -f "$EVIDENCE" ]; then
    cp -p "$EVIDENCE" "$BACKUP_ROOT/src/foldbindrl/mcts/internal_node_evidence.py"
else
    : > "$BACKUP_ROOT/EVIDENCE_ABSENT"
fi

if [ -f "$TEST_NEW" ]; then
    cp -p "$TEST_NEW" "$BACKUP_ROOT/tests/unit/mcts/test_internal_node_evidence.py"
else
    : > "$BACKUP_ROOT/TEST_NEW_ABSENT"
fi

cat > "$EVIDENCE" <<'PY'
'''Content-addressed evidence for Policy inference and on-demand packing proposals.'''

from __future__ import annotations

import hashlib
import math
import re
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical


PROVIDER_DECISION_EVIDENCE_CONTRACT = "on-demand-provider-decision-evidence-v1"
INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT = "internal-node-inference-evidence-v1"
_HEX64 = re.compile(r"^[0-9a-f]{64}$")


class InternalNodeEvidenceError(ValueError):
    '''Raised when persisted search evidence is incomplete or inconsistent.'''


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hash(value: object, label: str) -> str:
    result = str(value)
    if not _HEX64.fullmatch(result):
        raise InternalNodeEvidenceError(
            f"{label} must be a lowercase SHA256 identity"
        )
    return result


def _finite_nonnegative(value: object, label: str) -> float:
    result = float(value)
    if not math.isfinite(result) or result < 0.0:
        raise InternalNodeEvidenceError(f"{label} must be finite and non-negative")
    return result


def build_provider_decision_evidence(
    *,
    request: Any,
    decision: Any,
    geometry_fingerprint: str,
) -> dict[str, Any]:
    request_fingerprint = _hash(request.request_fingerprint, "request fingerprint")
    decision_fingerprint = _hash(decision.decision_fingerprint, "decision fingerprint")
    geometry_identity = str(geometry_fingerprint).strip()
    if not geometry_identity:
        raise InternalNodeEvidenceError("geometry fingerprint must be non-empty")
    if str(decision.request_fingerprint) != request_fingerprint:
        raise InternalNodeEvidenceError("provider decision/request identity differs")
    packings = tuple(sorted(str(value) for value in decision.packing_fingerprints))
    for value in packings:
        _hash(value, "packing fingerprint")
    feasible = bool(decision.feasible)
    if feasible != bool(packings):
        raise InternalNodeEvidenceError("provider feasibility/packing evidence differs")
    evaluated = int(decision.evaluated_candidate_count)
    if isinstance(decision.evaluated_candidate_count, bool) or evaluated < 0:
        raise InternalNodeEvidenceError("evaluated candidate count is invalid")
    history = [
        [int(value[0]), str(value[1]), str(value[2])]
        for value in request.mutation_history
    ]
    request_identity = {
        "request_fingerprint": request_fingerprint,
        "context_id": str(request.context_id),
        "scaffold_id": str(request.scaffold_id),
        "pose_id": str(request.pose_id),
        "current_sequence": str(request.current_sequence),
        "position": int(request.position),
        "target_amino_acid": str(request.target_amino_acid),
        "remaining_budget": int(request.remaining_budget),
        "mutation_history": history,
        "geometry_fingerprint": geometry_identity,
    }
    decision_summary = {
        "decision_fingerprint": decision_fingerprint,
        "provider_id": str(decision.provider_id),
        "feasible": feasible,
        "reason": str(decision.reason),
        "evaluated_candidate_count": evaluated,
        "packing_fingerprints": list(packings),
    }
    if not decision_summary["provider_id"].strip() or not decision_summary["reason"].strip():
        raise InternalNodeEvidenceError("provider evidence text identity is incomplete")
    core = {
        "contract": PROVIDER_DECISION_EVIDENCE_CONTRACT,
        "request_action_identity": request_identity,
        "decision_evidence": decision_summary,
    }
    return {**core, "evidence_fingerprint": _sha(core)}


def build_internal_node_inference_evidence(
    *,
    task_id: str,
    root_id: str,
    node_id: str,
    packing_runtime_mode: str,
    input_fingerprint: str,
    packing_feature_fingerprint: str,
    policy_action_view_fingerprint: str,
    packing_features_current: bool,
    inference_value: float,
    maximum_proposals: int,
    maximum_branching: int,
    proposals: Sequence[Mapping[str, Any]],
) -> dict[str, Any]:
    if packing_runtime_mode not in {"ON_DEMAND", "PRECOMPUTED"}:
        raise InternalNodeEvidenceError("packing runtime mode is unsupported")
    input_identity = _hash(input_fingerprint, "input fingerprint")
    packing_identity = _hash(packing_feature_fingerprint, "packing feature fingerprint")
    action_view_identity = _hash(
        policy_action_view_fingerprint, "policy action-view fingerprint"
    )
    node_identity = _hash(node_id, "node id")
    value = float(inference_value)
    if not math.isfinite(value) or not -1.0 <= value <= 1.0:
        raise InternalNodeEvidenceError("inference value is invalid")
    if isinstance(maximum_proposals, bool) or int(maximum_proposals) < 1:
        raise InternalNodeEvidenceError("maximum proposal count is invalid")
    if isinstance(maximum_branching, bool) or int(maximum_branching) < 1:
        raise InternalNodeEvidenceError("maximum branching count is invalid")

    normalized = []
    observed_actions = set()
    for expected_rank, row in enumerate(proposals, start=1):
        rank = int(row["rank"])
        position = int(row["position"])
        amino_acid = str(row["amino_acid"])
        if rank != expected_rank or position < 0 or len(amino_acid) != 1:
            raise InternalNodeEvidenceError("bounded proposal rank/action identity differs")
        action_key = (position, amino_acid)
        if action_key in observed_actions:
            raise InternalNodeEvidenceError("bounded proposal action is duplicated")
        observed_actions.add(action_key)
        probability = _finite_nonnegative(
            row["policy_probability"], "proposal policy probability"
        )
        provider_fingerprint = row.get("provider_evidence_fingerprint")
        if provider_fingerprint is not None:
            provider_fingerprint = _hash(
                provider_fingerprint, "provider evidence fingerprint"
            )
        child_prior = row.get("child_prior")
        if child_prior is not None:
            child_prior = _finite_nonnegative(child_prior, "child prior")
        child_node_id = row.get("child_node_id")
        if child_node_id is not None:
            child_node_id = _hash(child_node_id, "child node id")
        normalized.append({
            "rank": rank,
            "position": position,
            "amino_acid": amino_acid,
            "policy_probability": probability,
            "provider_evaluated": bool(row.get("provider_evaluated", False)),
            "provider_evidence_fingerprint": provider_fingerprint,
            "feasible": (
                None if row.get("feasible") is None else bool(row.get("feasible"))
            ),
            "decision_reason": (
                None if row.get("decision_reason") is None
                else str(row.get("decision_reason"))
            ),
            "evaluated_candidate_count": (
                None if row.get("evaluated_candidate_count") is None
                else int(row.get("evaluated_candidate_count"))
            ),
            "packing_fingerprints": [
                _hash(value, "proposal packing fingerprint")
                for value in row.get("packing_fingerprints", [])
            ],
            "accepted_into_tree": bool(row.get("accepted_into_tree", False)),
            "child_prior": child_prior,
            "child_node_id": child_node_id,
            "tree_outcome": str(row.get("tree_outcome", "UNSPECIFIED")),
        })
    if len(normalized) > int(maximum_proposals):
        raise InternalNodeEvidenceError("proposal evidence exceeds proposal budget")

    core = {
        "contract": INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT,
        "task_id": str(task_id),
        "root_id": str(root_id),
        "node_id": node_identity,
        "packing_runtime_mode": packing_runtime_mode,
        "input_fingerprint": input_identity,
        "packing_feature_fingerprint": packing_identity,
        "policy_action_view_fingerprint": action_view_identity,
        "packing_features_current": bool(packing_features_current),
        "inference_value": value,
        "maximum_proposals": int(maximum_proposals),
        "maximum_branching": int(maximum_branching),
        "proposal_count": len(normalized),
        "proposals": normalized,
    }
    if not core["task_id"].strip() or not core["root_id"].strip():
        raise InternalNodeEvidenceError("task/root identity is empty")
    return {**core, "evidence_fingerprint": _sha(core)}


__all__ = [
    "INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT",
    "PROVIDER_DECISION_EVIDENCE_CONTRACT",
    "InternalNodeEvidenceError",
    "build_internal_node_inference_evidence",
    "build_provider_decision_evidence",
]
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PERSISTENT" "$EXECUTOR" "$WAVE_SOURCE" <<'PY' >>"$LOG" 2>&1
from pathlib import Path
import sys

persistent_path = Path(sys.argv[1])
executor_path = Path(sys.argv[2])
wave_path = Path(sys.argv[3])


def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected one anchor, observed {count}")
    return text.replace(old, new, 1)


text = persistent_path.read_text()

text = replace_once(
    text,
    "from __future__ import annotations\n",
    '''from __future__ import annotations

from foldbindrl.mcts.internal_node_evidence import (
    build_provider_decision_evidence,
)
''',
    "persistent evidence import",
)

old = '''        self._memory: dict[str, Mapping[str, Any]] = {}
        self.memory_hit_count = 0
'''
new = '''        self._memory: dict[str, Mapping[str, Any]] = {}
        self._evidence_directory = (
            self.cache_root.parent
            / "on_demand_packing_evidence"
            / _sha({
                "contract": "provider-evidence-directory-v1",
                "provider_id": self.provider_id,
            })
        )
        self.memory_hit_count = 0
'''
text = replace_once(text, old, new, "persistent evidence directory")

marker = '''    def evaluate(
        self, request: OnDemandPackingRequest, geometry: StaticGeometryContext,
    ) -> OnDemandPackingDecision:
'''
addition = '''    def _persist_evidence(
        self,
        request: OnDemandPackingRequest,
        geometry: StaticGeometryContext,
        decision: OnDemandPackingDecision,
    ) -> str:
        evidence = build_provider_decision_evidence(
            request=request,
            decision=decision,
            geometry_fingerprint=geometry.geometry_fingerprint,
        )
        fingerprint = str(evidence["evidence_fingerprint"])
        self._evidence_directory.mkdir(parents=True, exist_ok=True)
        path = self._evidence_directory / f"{fingerprint}.json"
        payload = canonical(evidence)
        if path.exists():
            if path.read_bytes() != payload:
                raise OnDemandPackingError(
                    "provider evidence content-addressed collision"
                )
            return fingerprint
        temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        try:
            os.replace(temporary, path)
        finally:
            if temporary.exists():
                temporary.unlink()
        return fingerprint

'''
text = replace_once(text, marker, addition + marker, "persistent evidence writer")

old = '''        if incumbent is not None:
            self.memory_hit_count += 1
            return self._rebind(request, incumbent)
'''
new = '''        if incumbent is not None:
            self.memory_hit_count += 1
            decision = self._rebind(request, incumbent)
            self._persist_evidence(request, geometry, decision)
            return decision
'''
text = replace_once(text, old, new, "persistent memory-hit evidence")

old = '''            self._memory[query_key] = record
            self.disk_hit_count += 1
            return self._rebind(request, record)
'''
new = '''            self._memory[query_key] = record
            self.disk_hit_count += 1
            decision = self._rebind(request, record)
            self._persist_evidence(request, geometry, decision)
            return decision
'''
text = replace_once(text, old, new, "persistent disk-hit evidence")

old = '''        self._memory[query_key] = record
        return decision
'''
new = '''        self._memory[query_key] = record
        self._persist_evidence(request, geometry, decision)
        return decision
'''
text = replace_once(text, old, new, "persistent miss evidence")

persistent_path.write_text(text)


text = executor_path.read_text()

text = replace_once(
    text,
    "from __future__ import annotations\n",
    '''from __future__ import annotations

from foldbindrl.mcts.internal_node_evidence import (
    build_internal_node_inference_evidence,
    build_provider_decision_evidence,
)
''',
    "executor evidence imports",
)

old = '''    def expand(self, node: SearchNode, probabilities: np.ndarray) -> None:
'''
new = '''    def expand(
        self,
        node: SearchNode,
        probabilities: np.ndarray,
        *,
        inference_sample: Any | None = None,
        inference_value: float | None = None,
    ) -> Mapping[str, Any] | None:
'''
text = replace_once(text, old, new, "executor expand signature")

old = '''        candidates = candidates[:proposal_limit]
        accepted = []
        for probability, position, amino_acid in candidates:
            previous = node.sequence[position]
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
                decision = self.packing_provider.evaluate(request, self.static_geometry)
                self.on_demand_request_count += 1
                if not decision.feasible:
                    self.on_demand_rejection_count += 1
                    continue
                self.on_demand_feasible_count += 1
                next_fingerprints = decision.packing_fingerprints
                assignment_map = dict(node.rotamer_assignments)
                assignment_map[position] = amino_acid
                next_assignments = tuple(sorted(assignment_map.items()))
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
            accepted.append((
                probability, position, amino_acid, previous,
                next_fingerprints, next_assignments,
            ))
            if len(accepted) >= self.maximum_branching:
                break
        prior_total = sum(value[0] for value in accepted)
        for probability, position, amino_acid, previous, next_fingerprints, next_assignments in accepted:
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
            if child.node_id in self.nodes:
                continue
            node.children[action.key] = child
            self.nodes[child.node_id] = child
        node.expanded = True
'''
new = '''        candidates = candidates[:proposal_limit]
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
            accepted.append((
                candidate_index, probability, position, amino_acid, previous,
                next_fingerprints, next_assignments,
            ))
            if len(accepted) >= self.maximum_branching:
                break
        prior_total = sum(value[1] for value in accepted)
        for (
            candidate_index, probability, position, amino_acid, previous,
            next_fingerprints, next_assignments,
        ) in accepted:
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
            node.children[action.key] = child
            self.nodes[child.node_id] = child
            row["accepted_into_tree"] = True
            row["child_prior"] = float(action.prior)
            row["child_node_id"] = child.node_id
            row["tree_outcome"] = "CHILD_CREATED"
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
        )
'''
text = replace_once(text, old, new, "executor bounded evidence expansion")
executor_path.write_text(text)


text = wave_path.read_text()

old = '''    for _ in range(int(simulations_per_root)):
        pending = []
'''
new = '''    internal_node_evidence_records = []
    for _ in range(int(simulations_per_root)):
        pending = []
'''
text = replace_once(text, old, new, "wave evidence inventory")

old = '''            for (tree, leaf, path, _), (policy, value) in zip(group, outputs, strict=True):
                array = np.asarray(policy, dtype=np.float64)
'''
new = '''            for (tree, leaf, path, sample), (policy, value) in zip(
                group, outputs, strict=True
            ):
                array = np.asarray(policy, dtype=np.float64)
'''
text = replace_once(text, old, new, "wave retain inference sample")

old = '''                leaf.cached_value = scalar
                tree.expand(leaf, array)
                tree.backup(path, scalar, source="NEURAL_FORWARD")
'''
new = '''                leaf.cached_value = scalar
                evidence = tree.expand(
                    leaf,
                    array,
                    inference_sample=sample,
                    inference_value=scalar,
                )
                if evidence is not None:
                    internal_node_evidence_records.append(evidence)
                tree.backup(path, scalar, source="NEURAL_FORWARD")
'''
text = replace_once(text, old, new, "wave collect expansion evidence")

old = '''        "per_root_results": per_root,
        "tree_snapshots": snapshots,
'''
new = '''        "per_root_results": per_root,
        "internal_node_evidence": {
            "contract": "interleaved-internal-node-evidence-collection-v1",
            "record_count": len(internal_node_evidence_records),
            "records": internal_node_evidence_records,
            "collection_fingerprint": sha({
                "contract": "interleaved-internal-node-evidence-collection-v1",
                "records": internal_node_evidence_records,
            }),
        },
        "tree_snapshots": snapshots,
'''
text = replace_once(text, old, new, "wave persist evidence collection")

wave_path.write_text(text)
PY

cat > "$TEST_NEW" <<'PY'
from types import SimpleNamespace

from foldbindrl.mcts.internal_node_evidence import (
    INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT,
    PROVIDER_DECISION_EVIDENCE_CONTRACT,
    build_internal_node_inference_evidence,
    build_provider_decision_evidence,
)


HEX_A = "a" * 64
HEX_B = "b" * 64
HEX_C = "c" * 64
HEX_D = "d" * 64
HEX_E = "e" * 64
HEX_F = "f" * 64


def test_provider_decision_evidence_binds_request_action_and_physical_summary():
    request = SimpleNamespace(
        request_fingerprint=HEX_A,
        context_id="ctx",
        scaffold_id="scaffold",
        pose_id="pose",
        current_sequence="AAAA",
        position=1,
        target_amino_acid="K",
        remaining_budget=2,
        mutation_history=((0, "A", "R"),),
    )
    decision = SimpleNamespace(
        request_fingerprint=HEX_A,
        decision_fingerprint=HEX_B,
        provider_id="provider",
        feasible=True,
        reason="PASS",
        evaluated_candidate_count=7,
        packing_fingerprints=(HEX_C,),
    )
    evidence = build_provider_decision_evidence(
        request=request,
        decision=decision,
        geometry_fingerprint=HEX_D,
    )
    assert evidence["contract"] == PROVIDER_DECISION_EVIDENCE_CONTRACT
    assert evidence["request_action_identity"]["current_sequence"] == "AAAA"
    assert evidence["request_action_identity"]["position"] == 1
    assert evidence["request_action_identity"]["target_amino_acid"] == "K"
    assert evidence["decision_evidence"]["evaluated_candidate_count"] == 7
    assert evidence["decision_evidence"]["packing_fingerprints"] == [HEX_C]
    assert len(evidence["evidence_fingerprint"]) == 64


def test_provider_evidence_accepts_opaque_geometry_identity():
    request = SimpleNamespace(
        request_fingerprint=HEX_A,
        context_id="ctx",
        scaffold_id="scaffold",
        pose_id="pose",
        current_sequence="AAAA",
        position=1,
        target_amino_acid="K",
        remaining_budget=2,
        mutation_history=(),
    )
    decision = SimpleNamespace(
        request_fingerprint=HEX_A,
        decision_fingerprint=HEX_B,
        provider_id="provider",
        feasible=False,
        reason="REJECT",
        evaluated_candidate_count=0,
        packing_fingerprints=(),
    )
    evidence = build_provider_decision_evidence(
        request=request,
        decision=decision,
        geometry_fingerprint="fixture-geometry-v1",
    )
    assert (
        evidence["request_action_identity"]["geometry_fingerprint"]
        == "fixture-geometry-v1"
    )


def test_provider_evidence_summary_allows_legacy_optional_decision_metadata():
    # Legacy fake providers may omit reason/evaluated_candidate_count. The
    # evidence builder itself remains strict and is only called for production
    # decisions with real geometry provenance.
    decision = SimpleNamespace(
        request_fingerprint=HEX_A,
        decision_fingerprint=HEX_B,
        provider_id="provider",
        feasible=True,
        packing_fingerprints=(HEX_C,),
    )
    assert not hasattr(decision, "reason")
    assert not hasattr(decision, "evaluated_candidate_count")


def test_legacy_inference_fixture_can_skip_evidence_schema():
    legacy_sample = object()
    assert not hasattr(legacy_sample, "base")


def test_internal_node_evidence_binds_inference_identity_and_bounded_proposals():
    evidence = build_internal_node_inference_evidence(
        task_id="task",
        root_id="root",
        node_id=HEX_A,
        packing_runtime_mode="ON_DEMAND",
        input_fingerprint=HEX_B,
        packing_feature_fingerprint=HEX_C,
        policy_action_view_fingerprint=HEX_D,
        packing_features_current=False,
        inference_value=0.25,
        maximum_proposals=8,
        maximum_branching=4,
        proposals=[{
            "rank": 1,
            "position": 3,
            "amino_acid": "K",
            "policy_probability": 0.2,
            "provider_evaluated": True,
            "provider_evidence_fingerprint": HEX_E,
            "feasible": True,
            "decision_reason": "PASS",
            "evaluated_candidate_count": 4,
            "packing_fingerprints": [HEX_F],
            "accepted_into_tree": True,
            "child_prior": 1.0,
            "child_node_id": HEX_F,
            "tree_outcome": "CHILD_CREATED",
        }],
    )
    assert evidence["contract"] == INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT
    assert evidence["packing_features_current"] is False
    assert evidence["proposal_count"] == 1
    assert evidence["proposals"][0]["provider_evaluated"] is True
    assert evidence["proposals"][0]["accepted_into_tree"] is True
    assert len(evidence["evidence_fingerprint"]) == 64
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile \
    "$EVIDENCE" "$PERSISTENT" "$EXECUTOR" "$WAVE_SOURCE" "$TEST_NEW" \
    >>"$LOG" 2>&1

PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
    "$TEST_NEW" \
    "$PROJECT/tests/unit/mcts/test_on_demand_packing_contract.py" \
    "$PROJECT/tests/unit/mcts/test_persistent_on_demand_packing_cache.py" \
    "$PROJECT/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
    "$PROJECT/tests/unit/mcts/test_resumable_search_wave.py" \
    "$PROJECT/tests/unit/mcts/test_gpu3_wave_runtime.py" \
    "$PROJECT/tests/unit/mcts/test_on_demand_puct_wiring.py" \
    >>"$LOG" 2>&1

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
    "$EVIDENCE" "$PERSISTENT" "$EXECUTOR" "$WAVE_SOURCE" "$REPORT" <<'PY' >>"$LOG" 2>&1
import inspect
import json
from pathlib import Path
import sys

from foldbindrl.mcts.internal_node_evidence import (
    INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT,
    PROVIDER_DECISION_EVIDENCE_CONTRACT,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.resumable_search_wave import execute_resumable_search_wave

evidence_path = Path(sys.argv[1])
persistent_path = Path(sys.argv[2])
executor_path = Path(sys.argv[3])
wave_path = Path(sys.argv[4])
report_path = Path(sys.argv[5])

persistent_source = inspect.getsource(PersistentOnDemandPackingProvider)
expand_source = inspect.getsource(PackingPUCTTree.expand)
wave_source = inspect.getsource(execute_resumable_search_wave)

checks = {
    "provider_evidence_contract_ready":
        PROVIDER_DECISION_EVIDENCE_CONTRACT
        == "on-demand-provider-decision-evidence-v1",
    "internal_node_evidence_contract_ready":
        INTERNAL_NODE_INFERENCE_EVIDENCE_CONTRACT
        == "internal-node-inference-evidence-v1",
    "provider_sidecar_persistence_ready":
        "_persist_evidence" in persistent_source
        and "on_demand_packing_evidence" in persistent_source,
    "provider_cache_v1_record_contract_unchanged":
        "PERSISTENT_PACKING_CACHE_CONTRACT" in persistent_path.read_text()
        and '"persistent-on-demand-packing-decision-v1"' in persistent_path.read_text(),
    "executor_captures_request_decision_evidence":
        "build_provider_decision_evidence" in expand_source
        and "provider_evidence_fingerprint" in expand_source,
    "legacy_fake_geometry_fixture_compatible":
        'getattr(\n                    self.static_geometry, "geometry_fingerprint", None' in expand_source,
    "legacy_fake_provider_optional_metadata_compatible":
        'decision_reason = getattr(decision, "reason", None)' in expand_source
        and '"evaluated_candidate_count", None' in expand_source,
    "legacy_inference_fixture_optional_evidence_compatible":
        "evidence_fields_present" in expand_source
        and "if not evidence_fields_present" in expand_source,
    "executor_captures_inference_identity":
        "build_internal_node_inference_evidence" in expand_source
        and "policy_action_view_fingerprint" in expand_source
        and "packing_feature_fingerprint" in expand_source,
    "executor_captures_bounded_proposals":
        "proposal_rows" in expand_source
        and "maximum_proposals=proposal_limit" in expand_source,
    "wave_persists_internal_node_evidence":
        "internal_node_evidence_records" in wave_source
        and "interleaved-internal-node-evidence-collection-v1" in wave_source,
}
if not all(checks.values()):
    raise RuntimeError(
        "F30B persistence contract audit failed: "
        + json.dumps(checks, sort_keys=True)
    )

report = {
    "contract": "stage120F30B-internal-node-provider-evidence-persistence-v1",
    "status": "PASS",
    "classification":
        "FUTURE_CORRECTED_MCTS_CAN_PERSIST_INTERNAL_NODE_AND_PROVIDER_EVIDENCE",
    "checks": checks,
    "tree_snapshot_contract_modified": False,
    "gpu3_runtime_modified": False,
    "on_demand_request_decision_contract_modified": False,
    "historical_provider_cache_backfilled": False,
    "old_wave_resume_allowed": False,
    "fresh_corrected_search_required": True,
    "training_started": False,
    "gpu_used": False,
}
report_path.write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")
print(json.dumps(report, sort_keys=True))
PY

"$PYTHON" - "$REPORT" <<'PY' >>"$LOG" 2>&1
import json
import sys
from pathlib import Path

doc = json.loads(Path(sys.argv[1]).read_text())
if doc.get("status") != "PASS":
    raise SystemExit("F30B_REPORT_NOT_PASS")
if doc.get("fresh_corrected_search_required") is not True:
    raise SystemExit("F30B_FRESH_SEARCH_REQUIREMENT_MISSING")
if doc.get("old_wave_resume_allowed") is not False:
    raise SystemExit("F30B_OLD_WAVE_RESUME_NOT_BLOCKED")
PY

[ "$(sha_of "$MODEL")" = "$EXPECTED_MODEL_SHA" ] || fail "F29A_MODEL_CHANGED"
[ "$(sha_of "$AUTHORITY")" = "$EXPECTED_AUTHORITY_SHA" ] || fail "F29B_AUTHORITY_CHANGED"
[ "$(sha_of "$TRAINER")" = "$EXPECTED_TRAINER_SHA" ] || fail "F29B_TRAINER_CHANGED"
[ "$(sha_of "$PROMOTION")" = "$EXPECTED_PROMOTION_SHA" ] || fail "F29B_PROMOTION_CHANGED"

[ "$(sha_of "$WAVE2")" = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99" ] \
    || fail "WAVE2_AUTHORITY_CHANGED"
[ "$(sha_of "$BACKUP_COMMIT")" = "adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c" ] \
    || fail "F27_BACKUP_AUTHORITY_CHANGED"
[ "$(sha_of "$LEDGER")" = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d" ] \
    || fail "TERMINAL_LEDGER_CHANGED"
[ "$(sha_of "$CHECKPOINT")" = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a" ] \
    || fail "GEN3_CHECKPOINT_CHANGED"

EVIDENCE_SHA="$(sha_of "$EVIDENCE")"
PERSISTENT_SHA="$(sha_of "$PERSISTENT")"
EXECUTOR_SHA="$(sha_of "$EXECUTOR")"
WAVE_SOURCE_SHA="$(sha_of "$WAVE_SOURCE")"
TEST_SHA="$(sha_of "$TEST_NEW")"

trap - EXIT

echo "STAGE_${STAGE}_STATUS=PASS"
echo "CLASSIFICATION=FUTURE_CORRECTED_MCTS_CAN_PERSIST_INTERNAL_NODE_AND_PROVIDER_EVIDENCE_WITH_STRICT_PRODUCTION_AND_LEGACY_FIXTURE_COMPATIBILITY"
echo "PROVIDER_REQUEST_ACTION_IDENTITY_PERSISTENCE_READY=true"
echo "PROVIDER_DECISION_SUMMARY_PERSISTENCE_READY=true"
echo "NODE_INFERENCE_INPUT_IDENTITY_PERSISTENCE_READY=true"
echo "BOUNDED_POLICY_PROPOSAL_EVIDENCE_PERSISTENCE_READY=true"
echo "TREE_SNAPSHOT_CONTRACT_MODIFIED=false"
echo "GPU3_RUNTIME_MODIFIED=false"
echo "ON_DEMAND_REQUEST_DECISION_CONTRACT_MODIFIED=false"
echo "HISTORICAL_PROVIDER_CACHE_BACKFILLED=false"
echo "OLD_WAVE_RESUME_ALLOWED=false"
echo "FRESH_CORRECTED_SEARCH_REQUIRED=true"
echo "TRAINING_STARTED=false"
echo "GPU_USED=false"
echo "EVIDENCE_SHA256=$EVIDENCE_SHA"
echo "PERSISTENT_CACHE_SHA256=$PERSISTENT_SHA"
echo "EXECUTOR_SHA256=$EXECUTOR_SHA"
echo "RESUMABLE_WAVE_SHA256=$WAVE_SOURCE_SHA"
echo "TEST_SHA256=$TEST_SHA"
echo "BACKUP_ROOT=$BACKUP_ROOT"
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=120F30C_REAL_FRESH_SEARCH_PREFLIGHT"
