#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
from collections import defaultdict
from pathlib import Path


PORTFOLIO_CONTRACT = "mcts-terminal-candidate-portfolio-v1"


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def sha(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))


def terminal_bootstrap_value(record):
    import math

    value = record.get("node_mean_current_value")
    visits = record.get("node_visit_count")
    if not isinstance(value, (int, float)) or isinstance(value, bool) or not math.isfinite(float(value)):
        raise RuntimeError("terminal request has no finite node_mean_current_value")
    if not isinstance(visits, int) or isinstance(visits, bool) or visits <= 0:
        raise RuntimeError("terminal request has no positive node_visit_count")
    return float(value), "node_mean_current_value"


def store(project: Path, relative_root: str, document: dict):
    payload = canonical(document)
    fingerprint = hashlib.sha256(payload).hexdigest()
    path = project / relative_root / f"{fingerprint}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and path.read_bytes() != payload:
        raise RuntimeError("content-addressed artifact collision")
    path.write_bytes(payload)
    return path, fingerprint


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--project", required=True, type=Path)
    p.add_argument("--repaired-search", required=True, type=Path)
    p.add_argument("--authority", required=True, type=Path)
    p.add_argument("--config", required=True, type=Path)
    p.add_argument("--output", required=True, type=Path)
    a = p.parse_args(); project = a.project.resolve()
    search = load(a.repaired_search); authority = load(a.authority); config = load(a.config)
    if search.get("status") != "PASS" or not search.get("terminal_requests"):
        raise RuntimeError("formal wave search has no terminal requests")
    if authority.get("contract") != "generation4-production-mixed-tier-wave-authority-v1":
        raise RuntimeError("R21 production authority differs")
    portfolio_path = project / "cache/generation4_mcts_root_portfolios" / (authority["portfolio_sha256"] + ".json")
    source_path = project / config["artifacts"]["context"]
    roots = load(portfolio_path); source = load(source_path)
    root_by = {str(x["root_id"]): x for x in roots["roots"]}
    context_by = {str(x["context_id"]): x for x in source["contexts"]}
    static_by = {str(x["scaffold_static_id"]): x for x in source["scaffolds"]}
    tier_by_root = {}
    context_by_root = {}
    tree_by_root = {}
    for wave in authority["waves"]:
        for task in wave["tasks"]:
            rid = str(task["root_id"])
            tier_by_root[rid] = str(task["root_tier"])
            context_by_root[rid] = str(task["source_context_id"])
            tree_by_root[rid] = str(task["tree_id"])

    enriched = []
    for request in search["terminal_requests"]:
        row = dict(request); rid = str(row["root_id"])
        if rid not in root_by or rid not in context_by_root:
            raise RuntimeError("terminal request root is outside R21 authority")
        cid = context_by_root[rid]
        if str(row["context_id"]) != cid or cid not in context_by:
            raise RuntimeError("terminal request context differs from R21 authority")
        context = context_by[cid]; static = static_by[str(context["scaffold_static_id"])]
        row["scaffold_id"] = str(static["scaffold_id"])
        row["pose_id"] = str(context["pose_id"])
        row["tree_id"] = tree_by_root[rid]
        row["root_tier"] = tier_by_root[rid]
        enriched.append(row)

    groups = defaultdict(list)
    for row in enriched:
        groups[(str(row["context_id"]), str(row["sequence"]))].append(row)
    if not groups:
        raise RuntimeError("physical terminal candidate inventory is empty")
    candidates = []
    fanout = []
    for rank, ((cid, sequence), paths) in enumerate(sorted(groups.items()), start=1):
        paths.sort(key=lambda row: (-int(row["node_visit_count"]), str(row["node_id"])))
        representative = paths[0]
        physical_key = str(representative["context_sequence_key"])
        candidate_id = sha({"contract": "generation4-physical-terminal-candidate-v1",
                            "source_search_sha256": a.repaired_search.stem,
                            "context_sequence_key": physical_key})
        candidates.append({
            "candidate_id": candidate_id, "portfolio_rank": rank,
            "complex_evaluation_identity": physical_key,
            "source_request_id": representative["request_id"],
            "source_request_ids": sorted(str(x["request_id"]) for x in paths),
            "root_id": representative["root_id"], "task_id": representative["task_id"],
            "tree_id": representative["tree_id"], "root_tier": representative["root_tier"],
            "context_id": cid, "scaffold_id": representative["scaffold_id"],
            "pose_id": representative["pose_id"], "sequence": sequence,
            "sequence_sha256": hashlib.sha256(sequence.encode()).hexdigest(),
            "mutation_history": representative["mutation_history"],
            "terminal_compatible_packing_fingerprints": representative["terminal_compatible_packing_fingerprints"],
            "search_path_node_ids": representative["search_path_node_ids"],
            "path_fingerprint": representative["path_fingerprint"],
            "bootstrap_value": terminal_bootstrap_value(representative)[0],
            "bootstrap_value_source_field": terminal_bootstrap_value(representative)[1],
            "visit_count": int(representative["node_visit_count"]),
            "selection_score_semantics": "ALL_PHYSICAL_CANDIDATES_NO_TERMINAL_BUDGET",
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_backup_status": "PENDING_STRUCTURE_TRUTH",
        })
        for path in paths:
            fanout.append({"candidate_id": candidate_id, "context_sequence_key": physical_key,
                           "request_id": path["request_id"], "tree_id": path["tree_id"],
                           "root_id": path["root_id"], "task_id": path["task_id"],
                           "node_id": path["node_id"], "search_path_node_ids": path["search_path_node_ids"],
                           "path_fingerprint": path["path_fingerprint"]})
    if len(fanout) != len(enriched) or len({x["node_id"] for x in fanout}) != len(enriched):
        raise RuntimeError("terminal reward fan-out path inventory differs")

    esm = {"num_recycles": int(config["esmfold"]["num_recycles"]),
           "chunk_size": int(config["esmfold"]["chunk_size"]),
           "max_tokens_per_batch": int(config["esmfold"]["max_tokens_per_batch"])}
    sequence_groups = defaultdict(list)
    for row in candidates: sequence_groups[row["sequence"]].append(row["candidate_id"])
    monomer_requests = []
    for sequence, ids in sorted(sequence_groups.items()):
        identity = {"contract": "mcts-portfolio-esmfold-request-identity-v1",
                    "sequence": sequence, "esmfold_config": esm}
        monomer_requests.append({"request_id": sha(identity), "sequence": sequence,
                                 "candidate_ids": sorted(ids), "execution_status": "PENDING"})
    core = {"contract": PORTFOLIO_CONTRACT, "target_id": authority["target_id"],
            "source_search_run_sha256": a.repaired_search.stem,
            "config": {"maximum_candidate_count": len(candidates), "maximum_candidates_per_context": len(candidates),
                       "maximum_candidates_per_root": len(candidates), "esmfold_num_recycles": esm["num_recycles"],
                       "esmfold_chunk_size": esm["chunk_size"],
                       "esmfold_max_tokens_per_batch": esm["max_tokens_per_batch"]},
            "config_fingerprint": sha({"contract": "generation4-all-terminal-portfolio-config-v1", **esm}),
            "source_terminal_request_count": len(enriched), "selected_candidate_count": len(candidates),
            "deduplicated_context_sequence_count": len(candidates),
            "selected_context_count": len({x["context_id"] for x in candidates}),
            "selected_root_count": len({x["root_id"] for x in candidates}),
            "unique_monomer_sequence_count": len(monomer_requests),
            "cross_generation_excluded_terminal_request_count": 0,
            "novel_terminal_request_count_after_cross_generation_exclusion": len(enriched),
            "candidates": candidates, "monomer_requests": monomer_requests,
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_tree_backup_count": 0, "policy_supervision_record_count": 0,
            "rl_replay_record_count": 0, "production_mcts_eligible": False,
            "production_rl_training_eligible": False}
    portfolio = {**core, "portfolio_fingerprint": sha(core)}
    portfolio_artifact, portfolio_sha = store(project, "cache/mcts_terminal_candidate_portfolios", portfolio)
    fanout_core = {"contract": "generation4-terminal-reward-path-fanout-v1", "status": "PASS",
                   "source_search_sha256": a.repaired_search.stem, "physical_candidate_count": len(candidates),
                   "search_path_count": len(enriched), "duplicate_path_reuse_count": len(enriched)-len(candidates), "records": fanout}
    fanout_doc = {**fanout_core, "fanout_fingerprint": sha(fanout_core)}
    fanout_artifact, fanout_sha = store(project, "cache/generation4_terminal_reward_path_fanouts", fanout_doc)
    result = {"contract": "stage121r3g-b-b-r27-terminal-portfolio-v1", "status": "PASS",
              "portfolio": str(portfolio_artifact), "portfolio_sha256": portfolio_sha,
              "fanout": str(fanout_artifact), "fanout_sha256": fanout_sha,
              "physical_candidate_count": len(candidates), "search_path_count": len(enriched),
              "unique_monomer_sequence_count": len(monomer_requests)}
    a.output.write_text(json.dumps(result, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__": main()
