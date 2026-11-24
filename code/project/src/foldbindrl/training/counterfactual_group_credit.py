"""Exact same-state counterfactual reward credit for the isolated V3 branch."""
from __future__ import annotations

import hashlib
import json
import math
from collections import defaultdict

CONTRACT = "generation4-v3-counterfactual-group-credit-v1"
COMPARABLE = {"STRUCTURE_REWARD", "STRUCTURE_FAILURE_REWARD", "PACKING_FAILURE_REWARD"}


class CounterfactualCreditError(ValueError):
    pass


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)


def digest(value):
    return hashlib.sha256(canonical(value).encode()).hexdigest()


def _action_key(row):
    return int(row["position"]), str(row["amino_acid"])


def materialize_group(plan_group, outcomes, *, shrink_prior=4.0, clip=2.0):
    if str(plan_group.get("group_sha256")) != digest({k: v for k, v in plan_group.items() if k != "group_sha256"}):
        raise CounterfactualCreditError("branch group content identity differs")
    planned = {_action_key(x): x for x in plan_group.get("actions", ())}
    observed = {}
    for row in outcomes:
        key = _action_key(row)
        if key not in planned or key in observed:
            raise CounterfactualCreditError("outcome action is absent or duplicated")
        status = str(row.get("outcome_type"))
        reward = row.get("terminal_reward")
        if status in COMPARABLE:
            if not isinstance(reward, (int, float)) or isinstance(reward, bool) or not math.isfinite(float(reward)):
                raise CounterfactualCreditError("comparable outcome has no finite reward")
            reward = float(reward)
        else:
            reward = None
        observed[key] = {**dict(row), "terminal_reward": reward}
    comparable = {key: row for key, row in observed.items() if row.get("outcome_type") in COMPARABLE}
    informative = len(comparable) >= 2
    if informative:
        weights = {key: max(float(planned[key].get("behavior_visit_probability", 0.0)), 0.0) for key in comparable}
        total = sum(weights.values())
        if total <= 0:
            weights = {key: 1.0 for key in comparable}; total = float(len(comparable))
        baseline = sum(comparable[key]["terminal_reward"] * weights[key] / total for key in comparable)
        raw = {key: comparable[key]["terminal_reward"] - baseline for key in comparable}
        reliability = len(comparable) / (len(comparable) + float(shrink_prior))
    else:
        baseline = 0.0; raw = {}; reliability = 0.0
    actions = []
    for key, proposal in planned.items():
        advantage = max(-float(clip), min(float(clip), raw.get(key, 0.0) * reliability))
        actions.append({**dict(proposal), "reward_advantage": advantage,
                        "counterfactual_terminal_reward": None if key not in comparable else comparable[key]["terminal_reward"],
                        "counterfactual_outcome_type": None if key not in observed else observed[key].get("outcome_type")})
    core = {"contract": CONTRACT, "root_id": str(plan_group["root_id"]), "node_id": str(plan_group["node_id"]),
            "source_group_sha256": str(plan_group["group_sha256"]), "comparable_action_count": len(comparable),
            "informative": informative, "visit_weighted_reward_baseline": baseline,
            "reliability": reliability, "actions": actions,
            "rejection_reasons": [str(x.get("reason")) for x in observed.values() if x.get("outcome_type") not in COMPARABLE]}
    return {**core, "credit_group_sha256": digest(core)}


def materialize(plan, outcomes):
    if plan.get("contract") != "generation4-v3-counterfactual-branch-plan-v1":
        raise CounterfactualCreditError("branch plan contract differs")
    if str(plan.get("plan_sha256")) != digest({k: v for k, v in plan.items() if k != "plan_sha256"}):
        raise CounterfactualCreditError("branch plan identity differs")
    by_group = defaultdict(list)
    for row in outcomes:
        by_group[str(row["group_sha256"])].append(row)
    groups = [materialize_group(group, by_group.get(str(group["group_sha256"]), ())) for group in plan.get("groups", ())]
    core = {"contract": "generation4-v3-counterfactual-credit-dataset-v1", "source_plan_sha256": plan["plan_sha256"],
            "group_count": len(groups), "informative_group_count": sum(bool(x["informative"]) for x in groups), "groups": groups}
    return {**core, "dataset_sha256": digest(core)}

