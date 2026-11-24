#!/usr/bin/env python3
from __future__ import annotations

import argparse
import hashlib
import json
import os
import tempfile
from collections import Counter
from pathlib import Path

AA = set("ACDEFGHIKLMNPQRSTVWY")


def canonical(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n").encode()


def fingerprint(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def load(path):
    return json.loads(Path(path).read_text())


def put(root, document):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    target = root / (digest + ".json")
    if target.exists():
        if target.read_bytes() != payload:
            raise RuntimeError("content-addressed collision")
        return target, digest
    fd, temporary = tempfile.mkstemp(prefix="." + target.name, dir=root)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, target)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return target, digest


def valid_sequence(value):
    return isinstance(value, str) and len(value) >= 8 and set(value.upper()) <= AA


def find_sequences(value, candidate_id):
    found = []
    if isinstance(value, dict):
        identities = {
            str(v)
            for k, v in value.items()
            if k in {"candidate_id", "physical_candidate_id", "request_id", "terminal_request_id"} and v is not None
        }
        if candidate_id in identities:
            found.extend(v for k, v in value.items() if "sequence" in k.lower() and valid_sequence(v))
        for child in value.values():
            if isinstance(child, (dict, list)):
                found.extend(find_sequences(child, candidate_id))
    elif isinstance(value, list):
        for child in value:
            found.extend(find_sequences(child, candidate_id))
    return found


def decision_for(terminal, candidate_id):
    hits = [row for row in terminal.get("decisions", []) if str(row.get("candidate_id")) == candidate_id]
    if len(hits) != 1:
        raise RuntimeError("terminal decision identity is not unique: " + candidate_id)
    return hits[0]


def reward_metadata(decision):
    metrics = decision.get("terminal_metrics") or {}
    status = str(decision.get("terminal_status", ""))
    hard = status != "PASS_REWARD_READY"
    return {
        "terminal_status": status,
        "failure_stage": decision.get("failure_stage"),
        "failure_reasons": list(decision.get("failure_reasons") or []),
        "strict_terminal_reward": float(metrics.get("strict_terminal_reward", 0.0)),
        "reward_v2_terminal_reward": float(decision.get("terminal_reward", 0.0)),
        "anchor_realization_tier": str(metrics.get("anchor_realization_tier") or ("HARD_GATE_FAIL" if hard else "UNRESOLVED")),
        "expected_binder_position_engagement_fraction": float(metrics.get("expected_binder_position_engagement_fraction", 0.0)),
        "local_anchor_shaping_lambda": float(metrics.get("local_anchor_shaping_lambda", 0.02)),
        "reward_version": str(metrics.get("reward_version") or "GENERATION4_TERMINAL_REWARD_V2"),
        "terminal_metric_fingerprint": str(metrics.get("metric_fingerprint", "")),
    }


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--run-root", type=Path, required=True)
    parser.add_argument("--result", type=Path, required=True)
    parser.add_argument("--cycle-id", required=True)
    parser.add_argument("--cycle-wave-index", type=int, required=True)
    parser.add_argument("--checkpoint-sha256", required=True)
    parser.add_argument("--authority", type=Path, required=True)
    parser.add_argument("--prior-coverage", type=Path, required=True)
    parser.add_argument("--historical-training-view", type=Path, required=True)
    parser.add_argument("--lineage-authority", type=Path, required=True)
    args = parser.parse_args()

    project = args.project.resolve()
    run_root = args.run_root.resolve()
    wave_index = int(args.cycle_wave_index)
    authority = load(args.authority)
    coverage = load(args.prior_coverage)
    commit = load(run_root / "14_atomic_write.json")
    search = load(run_root / "01_search.json")
    terminal = load(Path(load(run_root / "12_terminal_reward.json")["cache_path"]))
    ledger = load(Path(commit["exactly_once_ledger"]))
    repair_attempt_id = str(commit.get("repair_attempt_id", ""))
    environment_attempt_id = os.environ.get("CYCLE_REPAIR_ATTEMPT_ID", "").strip()
    if environment_attempt_id != repair_attempt_id:
        raise RuntimeError("repair attempt identity differs between environment and atomic commit")

    if len(args.checkpoint_sha256) != 64 or str(search.get("checkpoint_sha256")) != args.checkpoint_sha256:
        raise RuntimeError("fixed checkpoint identity differs")
    for document, name in ((authority, "authority"), (coverage, "coverage"), (commit, "atomic commit"), (search, "search")):
        if str(document.get("cycle_id")) != args.cycle_id:
            raise RuntimeError(name + " cycle identity differs")
    if int(commit.get("cycle_wave_index", -1)) != wave_index or int(search.get("cycle_wave_index", -1)) != wave_index:
        raise RuntimeError("cycle wave identity differs")
    expected_previous = wave_index - 1
    if int(coverage.get("completed_cycle_wave_index", -1)) != expected_previous or int(coverage.get("next_cycle_wave_index", -1)) != wave_index:
        raise RuntimeError("cycle coverage is not contiguous")

    tasks = authority.get("tasks", [])
    by_tree = {str(row["tree_id"]): row for row in tasks}
    outputs = commit.get("output_snapshots_by_tree", {})
    if len(tasks) != 32 or set(by_tree) != set(outputs):
        raise RuntimeError("complete Cycle tree inventory differs")
    events = [
        row for row in ledger.get("events", [])
        if str(row.get("cycle_id")) == args.cycle_id
        and int(row.get("cycle_wave_index", -1)) == wave_index
        and str(row.get("repair_attempt_id", "")) == repair_attempt_id
    ]
    if len(events) != int(commit.get("native_backup_applied_count", -1)):
        raise RuntimeError("Cycle event inventory differs")
    grouped = {}
    for event in events:
        grouped.setdefault(str(event["tree_id"]), []).append(event)

    replay_records = []
    event_records = []
    for tree_id in sorted(grouped):
        output = outputs[tree_id]
        snapshot_path = Path(output["cache_path"] if isinstance(output, dict) else output)
        snapshot = load(snapshot_path)
        nodes = {str(row["node_id"]): row for row in snapshot["nodes"]}
        root_node = nodes[str(snapshot["root_node_id"])]
        children = [
            row for row in snapshot["nodes"]
            if str(row.get("parent_node_id", "")) == str(root_node["node_id"]) and int(row.get("visits", 0)) > 0
        ]
        total_visits = sum(int(row["visits"]) for row in children)
        if not children or total_visits < 1:
            raise RuntimeError("post-backup root policy is empty")
        policy = []
        for node in children:
            action = node["action_from_parent"]
            visits = int(node["visits"])
            policy.append({
                "position": int(action["position"]),
                "amino_acid": str(action["amino_acid"]),
                "visit_count": visits,
                "visit_probability": visits / total_visits,
                "mean_value": float(node["value_sum"]) / visits,
            })
        policy.sort(key=lambda row: (row["position"], row["amino_acid"]))
        values = [float(row["terminal_reward"]) for row in grouped[tree_id]]
        task = by_tree[tree_id]
        core = {
            "contract": "generation4-checkpoint-scoped-cycle-policy-value-replay-record-v1",
            "cycle_id": args.cycle_id,
            "cycle_wave_index": wave_index,
            "checkpoint_sha256": args.checkpoint_sha256,
            "tree_id": tree_id,
            "root_id": str(snapshot["root_id"]),
            "task_id": str(snapshot["task_id"]),
            "context_id": str(snapshot["context_id"]),
            "scaffold_id": str(task.get("scaffold_id", task["root_id"])),
            "root_tier": str(task.get("root_tier", "")),
            "initial_sequence": str(task.get("initial_sequence") or task.get("seed_sequence") or snapshot.get("initial_sequence") or ""),
            "source_root_id": str(task.get("source_root_id") or task.get("lineage_root_id") or task["root_id"]),
            "source_tree_id": task.get("source_tree_id"),
            "source_node_id": task.get("source_node_id"),
            "state_snapshot_fingerprint": str(snapshot["snapshot_fingerprint"]),
            "policy_action_mask_semantics": "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS",
            "policy_target": policy,
            "policy_target_fingerprint": fingerprint(policy),
            "value_target": sum(values) / len(values),
            "terminal_event_ids": sorted(str(row["backup_event_id"]) for row in grouped[tree_id]),
            "rl_replay_eligible": True,
        }
        if repair_attempt_id:
            core["repair_attempt_id"] = repair_attempt_id
        replay_records.append({**core, "replay_record_id": fingerprint(core)})
        for event in grouped[tree_id]:
            candidate_id = str(event["candidate_id"])
            sequences = set(find_sequences(terminal, candidate_id))
            if len(sequences) != 1:
                raise RuntimeError("terminal sequence is not unique: " + candidate_id)
            decision = decision_for(terminal, candidate_id)
            event_records.append({
                **{k: v for k, v in core.items() if k not in {"value_target", "terminal_event_ids"}},
                "source_replay_record_id": fingerprint(core),
                "terminal_event_id": str(event["backup_event_id"]),
                "historical_terminal_event_id": str(event["backup_event_id"]),
                "node_id": str(event["node_id"]),
                "candidate_id": candidate_id,
                "terminal_sequence": next(iter(sequences)),
                "value_target": float(event["terminal_reward"]),
                "reward_v2_backup_value": float(event["terminal_reward"]),
                "reward_mapping_fingerprint": str(event.get("reward_mapping_fingerprint", "")),
                **reward_metadata(decision),
            })

    replay = {
        "contract": "generation4-checkpoint-scoped-cycle-policy-value-replay-v1",
        "status": "PASS",
        "cycle_id": args.cycle_id,
        "cycle_wave_index": wave_index,
        "checkpoint_sha256": args.checkpoint_sha256,
        "record_count": len(replay_records),
        "records": replay_records,
        "training_executed": False,
    }
    if repair_attempt_id:
        replay["repair_attempt_id"] = repair_attempt_id
    replay_path, replay_sha = put(project / "cache/generation4_checkpoint_scoped_cycle_policy_value_replays", replay)

    from foldbindrl.runtime.generation4_checkpoint_scoped_cycle_cumulative_training import merge
    training_path, training_sha = merge(
        project,
        cycle_id=args.cycle_id,
        cycle_wave_index=wave_index,
        historical_view=args.historical_training_view,
        lineage_authority=args.lineage_authority,
        new_records=event_records,
    )
    training = load(training_path)
    replay_history = dict(coverage.get("replay_by_cycle_wave", {}))
    if str(wave_index) in replay_history and replay_history[str(wave_index)] != replay_sha:
        raise RuntimeError("Cycle replay identity already committed differently")
    replay_history[str(wave_index)] = replay_sha
    snapshot_history = dict(coverage.get("rewarded_snapshot_by_tree_id", {}))
    snapshot_history.update({
        tree_id: (row["artifact_sha256"] if isinstance(row, dict) else str(row))
        for tree_id, row in outputs.items()
    })
    next_coverage = {
        "contract": "generation4-checkpoint-scoped-cycle-coverage-v2",
        "status": "PASS",
        "cycle_id": args.cycle_id,
        "completed_cycle_wave_index": wave_index,
        "next_cycle_wave_index": wave_index + 1,
        "checkpoint_sha256": args.checkpoint_sha256,
        "replay_by_cycle_wave": replay_history,
        "rewarded_snapshot_by_tree_id": snapshot_history,
        "training_authority": str(training_path),
        "training_authority_sha256": training_sha,
        "historical_global_replay_mutated": False,
    }
    if repair_attempt_id:
        next_coverage["repair_attempt_id"] = repair_attempt_id
    coverage_path, coverage_sha = put(project / "cache/generation4_checkpoint_scoped_cycle_coverage_ledgers", next_coverage)
    result = {
        "contract": "generation4-checkpoint-scoped-cycle-replay-coverage-training-commit-v1",
        "status": "PASS",
        "cycle_id": args.cycle_id,
        "cycle_wave_index": wave_index,
        "wave_replay": str(replay_path),
        "wave_replay_sha256": replay_sha,
        "wave_replay_record_count": len(replay_records),
        "event_expanded_record_count": len(event_records),
        "training_authority": str(training_path),
        "training_authority_sha256": training_sha,
        "training_record_count": int(training["record_count"]),
        "unique_sequence_count": int(training["unique_sequence_count"]),
        "next_coverage_ledger": str(coverage_path),
        "next_coverage_ledger_sha256": coverage_sha,
        "next_cycle_wave_index": wave_index + 1,
        "historical_global_replay_mutated": False,
        "training_executed": False,
    }
    if repair_attempt_id:
        result["repair_attempt_id"] = repair_attempt_id
    args.result.write_text(json.dumps(result, sort_keys=True) + "\n")
    print(json.dumps(result, sort_keys=True))


if __name__ == "__main__":
    main()
