import argparse
import hashlib
import json
import os
from collections import defaultdict
from pathlib import Path


AA_ORDER = "ACDEFGHIKLMNPQRSTVWY"


def canonical(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":")) + "\n").encode()


def digest(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def load(path):
    return json.loads(Path(path).read_text())


def components(rows):
    graph = defaultdict(set)
    for row in rows:
        scaffold = "scaffold:" + str(row["scaffold_id"])
        sequences = row.get("terminal_sequences") or [row["terminal_sequence"]]
        for terminal_sequence in sequences:
            sequence = "sequence:" + str(terminal_sequence)
            graph[scaffold].add(sequence)
            graph[sequence].add(scaffold)
    seen = set()
    output = []
    for start in sorted(graph):
        if start in seen:
            continue
        stack = [start]
        component = set()
        while stack:
            node = stack.pop()
            if node in seen:
                continue
            seen.add(node); component.add(node); stack.extend(graph[node] - seen)
        output.append(component)
    return output


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--result", type=Path, required=True)
    parser.add_argument("--cycle-id", required=True)
    parser.add_argument("--training-authority", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    view_path = args.training_authority.resolve()
    if sha(view_path) != view_path.stem:
        raise RuntimeError("Cycle training authority content identity differs")
    source = load(view_path)
    if source.get("status") != "PASS" or source.get("cycle_id") != args.cycle_id:
        raise RuntimeError("Cycle training authority differs")
    if int(source.get("completed_cycle_wave_index", -1)) != 0:
        raise RuntimeError("single MCTS training authority is not collection zero")
    if source.get("reward_version") != "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE":
        raise RuntimeError("single MCTS training authority reward version differs")
    rows = source["records"]
    adapted = []
    state_policy = {}
    for event_index, old in enumerate(rows):
        root_id = str(old["root_id"])
        snapshot = str(old["state_snapshot_fingerprint"])
        if len(root_id) != 64 or len(snapshot) != 64:
            raise RuntimeError("dynamic training state identity is invalid")
        sample_id = digest({
            "contract": "generation4-no-anchor-v4-dynamic-training-sample-id-v1",
            "root_id": root_id,
            "state_snapshot_fingerprint": snapshot,
        })
        target = []
        for action in old["policy_target"]:
            value = dict(action)
            amino_acid = str(value.get("amino_acid", ""))
            if amino_acid not in AA_ORDER:
                raise RuntimeError("policy target amino acid is invalid")
            index = AA_ORDER.index(amino_acid)
            if value.get("amino_acid_index") not in (None, index):
                raise RuntimeError("policy target amino-acid index differs")
            value["amino_acid_index"] = index
            target.append(value)
        policy_fp = digest({"policy_target": target})
        previous = state_policy.setdefault(sample_id, policy_fp)
        if previous != policy_fp:
            raise RuntimeError("one dynamic state has conflicting policy targets")
        row = dict(old)
        row.update({
            "contract": "generation4-no-anchor-v4-dynamic-state-policy-value-record-v1",
            "event_index": event_index,
            "training_sample_id": sample_id,
            "policy_target": target,
            "policy_target_with_index_fingerprint": policy_fp,
        })
        adapted.append(row)
    # V4: one input state has exactly one policy target and one aggregated value target.
    grouped = defaultdict(list)
    for row in adapted:
        grouped[str(row["training_sample_id"])].append(row)
    collapsed = []
    for sample_id, event_rows in sorted(grouped.items()):
        policy_fingerprints = {str(x["policy_target_with_index_fingerprint"]) for x in event_rows}
        if len(policy_fingerprints) != 1:
            raise RuntimeError("one dynamic state has conflicting policy targets")
        rewards = [float(x["value_target"]) for x in event_rows]
        row = dict(event_rows[0])
        row["contract"] = "generation4-structure-only-v4-one-state-one-target-record-v1"
        row["value_target"] = sum(rewards) / len(rewards)
        row["value_target_aggregation"] = "ARITHMETIC_MEAN_OF_TERMINAL_EVENT_RETURNS"
        row["value_target_event_count"] = len(rewards)
        row["value_target_event_values"] = rewards
        row["terminal_event_ids"] = [str(x.get("terminal_event_id", "")) for x in event_rows]
        row["terminal_sequences"] = sorted({str(x["terminal_sequence"]) for x in event_rows})
        row["terminal_sequence"] = row["terminal_sequences"][0]
        collapsed.append(row)
    adapted = collapsed
    sequence_groups = defaultdict(list)
    for row in adapted:
        sequence_groups[tuple(row["terminal_sequences"])].append(row)
    for rows_for_sequence in sequence_groups.values():
        for row in rows_for_sequence:
            row["sample_weight"] = 1.0 / (len(sequence_groups) * len(rows_for_sequence))
    weight_sum = sum(float(x["sample_weight"]) for x in adapted)
    if abs(weight_sum - 1.0) > 1e-10:
        raise RuntimeError("sequence-balanced weights differ")
    groups = components(adapted)
    if len(groups) < 2:
        raise RuntimeError("leakage-safe validation split is impossible")
    ordered = sorted(groups, key=lambda x: digest({"nodes": sorted(x)}))
    validation = ordered[0]
    validation_scaffolds = {x.split(":", 1)[1] for x in validation if x.startswith("scaffold:")}
    for row in adapted:
        row["split"] = "VALIDATION" if row["scaffold_id"] in validation_scaffolds else "TRAIN"
    train = [x for x in adapted if x["split"] == "TRAIN"]
    valid = [x for x in adapted if x["split"] == "VALIDATION"]
    if not train or not valid:
        raise RuntimeError("train/validation inventory is empty")
    train_sequences = {x["terminal_sequence"] for x in train}
    valid_sequences = {x["terminal_sequence"] for x in valid}
    train_scaffolds = {x["scaffold_id"] for x in train}
    if train_sequences & valid_sequences or train_scaffolds & validation_scaffolds:
        raise RuntimeError("sequence/scaffold validation leakage detected")
    document = {
        "contract": "generation4-single-iteration-structure-only-v4-one-state-one-target-dataset-v1",
        "status": "PASS",
        "cycle_id": args.cycle_id,
        "source_training_view": str(view_path),
        "source_training_view_sha256": view_path.stem,
        "amino_acid_order": AA_ORDER,
        "records": adapted,
        "record_count": len(adapted),
        "dynamic_training_sample_count": len(state_policy),
        "root_count": len({x["root_id"] for x in adapted}),
        "state_snapshot_count": len({x["state_snapshot_fingerprint"] for x in adapted}),
        "unique_sequence_count": len({x["terminal_sequence"] for x in adapted}),
        "train_record_count": len(train),
        "validation_record_count": len(valid),
        "train_scaffold_count": len(train_scaffolds),
        "validation_scaffold_count": len(validation_scaffolds),
        "sequence_and_scaffold_leakage_free": True,
        "sequence_balanced_sample_weight_sum": weight_sum,
        "historical_replay_mutated": False,
        "checkpoint_written": False,
        "training_executed": False,
    }
    payload = canonical(document)
    artifact_sha = hashlib.sha256(payload).hexdigest()
    root = project / "cache/generation4_single_iteration_reward_v4_datasets"
    root.mkdir(parents=True, exist_ok=True)
    artifact = root / (artifact_sha + ".json")
    if artifact.exists() and artifact.read_bytes() != payload:
        raise RuntimeError("dynamic training dataset collision")
    if not artifact.exists():
        temporary = artifact.with_suffix(artifact.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, artifact)
    output = {
        "status": "PASS",
        "contract": "generation4-single-iteration-reward-v4-dataset-binding-v1",
        "cycle_id": args.cycle_id,
        "dataset": str(artifact),
        "dataset_sha256": artifact_sha,
        "record_count": len(adapted),
        "root_count": document["root_count"],
        "state_snapshot_count": document["state_snapshot_count"],
        "dynamic_training_sample_count": document["dynamic_training_sample_count"],
        "unique_sequence_count": document["unique_sequence_count"],
        "train_record_count": len(train),
        "validation_record_count": len(valid),
        "amino_acid_indices_restored": True,
        "sequence_and_scaffold_leakage_free": True,
        "sample_weight_sum": weight_sum,
        "historical_replay_mutated": False,
        "legacy_replay_used": False,
        "reward_version": "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE",
        "checkpoint_written": False,
        "training_executed": False,
        "wave5_started": False,
        "next_stage": "R73_R16_R2_R1_MATERIALIZE_CYCLE_DYNAMIC_STATE_TENSORS",
    }
    args.result.write_text(json.dumps(output, sort_keys=True) + "\n")
    print(json.dumps(output, sort_keys=True))


if __name__ == "__main__":
    main()
