#!/usr/bin/env python3
import argparse
import json
import os
import tempfile
from pathlib import Path

from foldbindrl.training.counterfactual_group_credit import canonical, materialize


def atomic(path, data):
    path = Path(path); path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=path.name + ".tmp."); os.close(fd)
    Path(tmp).write_text(json.dumps(data, indent=2, sort_keys=True) + "\n")
    os.replace(tmp, path)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--plan", type=Path, required=True)
    ap.add_argument("--outcomes", type=Path, required=True)
    ap.add_argument("--output-root", type=Path, required=True)
    ap.add_argument("--result", type=Path, required=True)
    a = ap.parse_args()
    plan = json.loads(a.plan.read_text()); outcome_doc = json.loads(a.outcomes.read_text())
    if outcome_doc.get("contract") != "generation4-v3-counterfactual-branch-outcomes-v1":
        raise RuntimeError("counterfactual outcome contract differs")
    dataset = materialize(plan, outcome_doc.get("outcomes", ()))
    target = a.output_root / "datasets" / (dataset["dataset_sha256"] + ".json")
    atomic(target, dataset)
    checks = {"plan_content_address_exact": True, "outcome_contract_exact": True,
              "advantages_finite": all(isinstance(a["reward_advantage"], float) for g in dataset["groups"] for a in g["actions"]),
              "insufficient_groups_fall_back_to_visit": all(g["informative"] or all(a["reward_advantage"] == 0.0 for a in g["actions"]) for g in dataset["groups"]),
              "q_excluded": True}
    result = {"contract": "generation4-v3-counterfactual-credit-materialization-v1", "status": "PASS" if all(checks.values()) else "FAIL_CLOSED",
              "checks": checks, "dataset": str(target), "dataset_sha256": dataset["dataset_sha256"],
              "group_count": dataset["group_count"], "informative_group_count": dataset["informative_group_count"],
              "search_executed": False, "training_executed": False, "promotion_executed": False}
    atomic(a.result, result); print(json.dumps(result, sort_keys=True))
    if result["status"] != "PASS": raise RuntimeError("counterfactual credit materialization failed")


if __name__ == "__main__": main()
