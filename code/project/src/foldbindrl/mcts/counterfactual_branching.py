"""Deterministic selection and construction of delayed-credit counterfactual branches."""
from __future__ import annotations

import hashlib
import json
import math
from typing import Any, Mapping, Sequence

CONTRACT = "generation4-v3-counterfactual-branch-plan-v1"
AMINO_ACIDS = "ACDEFGHIKLMNPQRSTVWY"


class CounterfactualBranchError(ValueError):
    pass


def _canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":")).encode()


def _sha(value: Any) -> str:
    return hashlib.sha256(_canonical(value)).hexdigest()


def _entropy(probabilities: Sequence[float]) -> float:
    values = [float(x) for x in probabilities if float(x) > 0]
    total = sum(values)
    return 0.0 if total <= 0 else -sum((x / total) * math.log(x / total) for x in values)


def _js(left: Sequence[float], right: Sequence[float]) -> float:
    if len(left) != len(right):
        raise CounterfactualBranchError("Policy/Visit support differs")
    def normalize(values):
        values = [max(float(x), 0.0) for x in values]
        total = sum(values)
        return [x / total for x in values] if total > 0 else [0.0] * len(values)
    p, q = normalize(left), normalize(right)
    middle = [(a + b) / 2 for a, b in zip(p, q)]
    def kl(a, b):
        return sum(x * math.log(x / y) for x, y in zip(a, b) if x > 0 and y > 0)
    return 0.5 * kl(p, middle) + 0.5 * kl(q, middle)


def score_state(record: Mapping[str, Any]) -> float:
    proposals = [x for x in record.get("proposals", ()) if x.get("accepted_into_tree")]
    if len(proposals) < 2 or int(record["recoverable_state"]["remaining_budget"]) < 1:
        return 0.0
    visit = [max(float(x.get("visit_probability", x.get("child_prior", 0.0)) or 0), 0) for x in proposals]
    policy = [max(float(x.get("policy_probability", 0.0)), 0) for x in proposals]
    supported = sum(x >= 0.10 for x in visit)
    if supported < 2:
        return 0.0
    value_uncertainty = min(abs(float(record.get("inference_value", 0.0))), 1.0)
    reach = min(math.log1p(float(record.get("node_visit_count", 1))) / math.log(49), 1.0)
    return 0.35 * _entropy(visit) + 0.30 * _js(policy, visit) + 0.20 * (1-value_uncertainty) + 0.15 * reach


def choose_actions(record: Mapping[str, Any], maximum: int = 4) -> list[dict[str, Any]]:
    rows = [dict(x) for x in record.get("proposals", ())]
    feasible = [x for x in rows if x.get("accepted_into_tree") and x.get("feasible") is not False]
    if len(feasible) < 2:
        return []
    visit_rank = sorted(feasible, key=lambda x: (-float(x.get("visit_probability", x.get("child_prior", 0)) or 0), int(x["position"]), str(x["amino_acid"])))
    policy_rank = sorted(feasible, key=lambda x: (-float(x.get("policy_probability", 0)), int(x["position"]), str(x["amino_acid"])))
    selected = []
    def add(row, reason):
        key = (int(row["position"]), str(row["amino_acid"]))
        if key not in {(x["position"], x["amino_acid"]) for x in selected} and len(selected) < maximum:
            selected.append({"position": key[0], "amino_acid": key[1], "reason": reason,
                             "policy_probability": float(row.get("policy_probability", 0)),
                             "behavior_visit_probability": float(row.get("visit_probability", row.get("child_prior", 0)) or 0),
                             "packing_fingerprints": list(row.get("packing_fingerprints", ()))})
    add(visit_rank[0], "HIGHEST_VISIT")
    add(visit_rank[1], "COMPETING_VISIT")
    disagreement = sorted(feasible, key=lambda x: (-abs(float(x.get("policy_probability", 0))-float(x.get("visit_probability", x.get("child_prior", 0)) or 0)), int(x["position"]), str(x["amino_acid"])))
    add(disagreement[0], "POLICY_VISIT_DISAGREEMENT")
    for row in policy_rank:
        add(row, "PACKING_FEASIBLE_EXPLORATION")
    return selected


def apply_forced_action(state: Mapping[str, Any], action: Mapping[str, Any]) -> dict[str, Any]:
    sequence = str(state["sequence"])
    position = int(action["position"])
    amino = str(action["amino_acid"])
    if position < 0 or position >= len(sequence) or amino not in AMINO_ACIDS or amino == sequence[position]:
        raise CounterfactualBranchError("forced action is invalid")
    if int(state["remaining_budget"]) < 1:
        raise CounterfactualBranchError("forced action has no remaining budget")
    result = dict(state)
    result["sequence"] = sequence[:position] + amino + sequence[position+1:]
    result["mutation_history"] = [list(x) for x in state.get("mutation_history", ())] + [[position, sequence[position], amino]]
    result["remaining_budget"] = int(state["remaining_budget"]) - 1
    assignments = {int(x[0]): str(x[1]) for x in state.get("rotamer_assignments", ())}
    assignments[position] = amino
    result["rotamer_assignments"] = [[key, assignments[key]] for key in sorted(assignments)]
    result["viable_packing_fingerprints"] = list(action.get("packing_fingerprints", ()))
    result["forced_action"] = {"position": position, "amino_acid": amino}
    result["state_sha256"] = _sha({k: result[k] for k in result if k != "state_sha256"})
    return result


def build_plan(records: Sequence[Mapping[str, Any]], *, maximum_states_per_root: int = 2,
               maximum_actions_per_state: int = 4, threshold: float = 0.25) -> dict[str, Any]:
    by_root = {}
    for record in records:
        score = score_state(record)
        actions = choose_actions(record, maximum_actions_per_state)
        if score >= threshold and len(actions) >= 2:
            by_root.setdefault(str(record["root_id"]), []).append((score, record, actions))
    groups = []
    for root_id, candidates in sorted(by_root.items()):
        candidates.sort(key=lambda x: (-x[0], str(x[1]["node_id"])))
        for score, record, actions in candidates[:maximum_states_per_root]:
            state = dict(record["recoverable_state"])
            group = {"root_id": root_id, "node_id": str(record["node_id"]),
                     "state_sha256": str(record["recoverable_state_sha256"]),
                     "information_score": score, "actions": actions,
                     "branches": [apply_forced_action(state, action) for action in actions]}
            group["group_sha256"] = _sha(group)
            groups.append(group)
    core = {"contract": CONTRACT, "maximum_states_per_root": maximum_states_per_root,
            "maximum_actions_per_state": maximum_actions_per_state,
            "selection_threshold": threshold, "groups": groups}
    return {**core, "plan_sha256": _sha(core)}


__all__ = ["CONTRACT", "CounterfactualBranchError", "apply_forced_action", "build_plan", "choose_actions", "score_state"]
