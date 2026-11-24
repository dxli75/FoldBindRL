import argparse
import hashlib
import json
import os
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples


AA_ORDER = "ACDEFGHIKLMNPQRSTVWY"
CONTRACTS = {
    "contexts": "generalized-multi-scaffold-pose-context-collection-v1",
    "verified": "rotamer-verified-mcts-context-collection-v1",
    "roots": "packing-bound-mcts-seed-root-collection-v1",
}


def load(path):
    return json.loads(Path(path).read_text())


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def json_by_contract(project, contract):
    found = []
    for path in (project / "cache").rglob("*.json"):
        try:
            if path.stat().st_size > 128 * 1024 * 1024:
                continue
            value = load(path)
        except (OSError, ValueError):
            continue
        if isinstance(value, dict) and value.get("contract") == contract:
            found.append((path.resolve(), value))
    return found


def locate_stem(project, stem):
    values = []
    for path in project.rglob(stem + ".*"):
        if path.is_file() and sha(path) == stem:
            values.append(path.resolve())
    if len(values) != 1:
        raise RuntimeError(f"unique content artifact unresolved: {stem}: {len(values)}")
    return values[0]


def scaffold_roots(project, contexts):
    relative = [Path(x["relative_path"]) for x in contexts.get("scaffolds", [])]
    if not relative:
        return []
    candidates = {
        project.resolve(), (project / "data").resolve(),
        (project / "data/scaffolds").resolve(), (project / "cache").resolve(),
    }
    first = relative[0]
    for path in project.rglob(first.name):
        if not path.is_file():
            continue
        root = path.resolve()
        for _ in first.parts:
            root = root.parent
        candidates.add(root)
    valid = []
    for root in candidates:
        if all((root / rel).is_file() for rel in relative):
            valid.append(root)
    return sorted(set(valid))


def write_content_addressed(project, document):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project / "cache/generation4_reward_v2_tensor_authorities"
    root.mkdir(parents=True, exist_ok=True)
    destination = root / (digest + ".json")
    if destination.exists() and destination.read_bytes() != payload:
        raise RuntimeError("tensor authority content-address collision")
    if not destination.exists():
        temporary = destination.with_suffix(destination.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, destination)
    return destination, digest


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--project", type=Path, required=True)
    parser.add_argument("--result", type=Path, required=True)
    args = parser.parse_args()
    project = args.project.resolve()
    pointer = load(project / "cache/generation4_reward_v2_training_authorities/production.json")
    view_path = Path(pointer["training_view"])
    if sha(view_path) != pointer["training_view_sha256"]:
        raise RuntimeError("Reward V2 training pointer differs")
    view = load(view_path)
    rows = view["records"]
    wanted = {str(x["root_id"]) for x in rows}
    for row in rows:
        for action in row["policy_target"]:
            amino_acid = str(action.get("amino_acid", ""))
            if amino_acid not in AA_ORDER:
                raise RuntimeError("policy target amino-acid authority unresolved")
            declared = action.get("amino_acid_index")
            if declared is not None and int(declared) != AA_ORDER.index(amino_acid):
                raise RuntimeError("declared amino-acid index differs")
    contexts = json_by_contract(project, CONTRACTS["contexts"])
    verified = json_by_contract(project, CONTRACTS["verified"])
    roots = json_by_contract(project, CONTRACTS["roots"])
    feature_candidates = []
    for path in (project / "cache").rglob("*.json"):
        try:
            value = load(path)
        except (OSError, ValueError):
            continue
        if isinstance(value, dict) and isinstance(value.get("records"), list) \
                and value.get("packing_seed_root_artifact_sha256"):
            feature_candidates.append((path.resolve(), value))
    resolved = {}
    resolved_identity = {}
    chain_sources = {}
    failures = []
    for root_path, root_doc in roots:
        root_ids = {str(x["root_id"]) for x in root_doc.get("roots", [])}
        overlap = wanted & root_ids
        if not overlap:
            continue
        verified_sha = str(root_doc.get("verified_context_artifact_sha256", ""))
        for verified_path, verified_doc in verified:
            if verified_path.stem != verified_sha:
                continue
            context_sha = str(verified_doc.get("source_context_artifact_sha256", ""))
            for context_path, context_doc in contexts:
                if context_path.stem != context_sha:
                    continue
                for feature_path, feature_doc in feature_candidates:
                    if str(feature_doc.get("packing_seed_root_artifact_sha256")) != root_path.stem \
                            or str(feature_doc.get("verified_context_artifact_sha256")) != verified_path.stem:
                        continue
                    field_sha = str(context_doc.get("source_artifacts", {}).get("interaction_field_sha256", ""))
                    if len(field_sha) != 64:
                        continue
                    try:
                        field_path = locate_stem(project, field_sha)
                    except RuntimeError as error:
                        failures.append(str(error)); continue
                    for scaffold_root in scaffold_roots(project, context_doc):
                        try:
                            samples = load_real_packing_policy_value_samples(
                                context_artifact=context_path,
                                verified_context_artifact=verified_path,
                                packing_seed_root_artifact=root_path,
                                packing_feature_artifact=feature_path,
                                field_artifact=field_path,
                                scaffold_root=scaffold_root,
                            )
                        except Exception as error:
                            failures.append(type(error).__name__ + ":" + str(error)); continue
                        by_root = {str(x.base.root_id): x for x in samples}
                        for root_id in sorted(overlap & set(by_root)):
                            sample = by_root[root_id]
                            identity = (
                                str(sample.base.encoded.input_fingerprint),
                                str(sample.packing_feature_fingerprint),
                            )
                            if root_id in resolved_identity and resolved_identity[root_id] != identity:
                                raise RuntimeError(f"native tensor identity collision: {root_id}")
                            source_id = hashlib.sha256(json.dumps({
                                "generalized_contexts": context_path.stem,
                                "verified_contexts": verified_path.stem,
                                "packing_roots": root_path.stem,
                                "packing_features": feature_path.stem,
                                "interaction_field": field_path.stem,
                                "scaffold_root": str(scaffold_root),
                            }, sort_keys=True).encode()).hexdigest()
                            resolved[root_id] = sample
                            resolved_identity[root_id] = identity
                            chain_sources[root_id] = {
                                "source_chain_id": source_id,
                                "source_artifact_sha256": {
                                    "generalized_contexts": context_path.stem,
                                    "verified_contexts": verified_path.stem,
                                    "packing_roots": root_path.stem,
                                    "packing_features": feature_path.stem,
                                    "interaction_field": field_path.stem,
                                },
                                "source_artifact_paths": {
                                    "generalized_contexts": str(context_path),
                                    "verified_contexts": str(verified_path),
                                    "packing_roots": str(root_path),
                                    "packing_features": str(feature_path),
                                    "interaction_field": str(field_path),
                                },
                                "scaffold_root": str(scaffold_root),
                            }
    if set(resolved) != wanted:
        raise RuntimeError(
            f"native tensor roots unresolved: resolved={len(resolved)} required={len(wanted)} "
            f"missing={sorted(wanted-set(resolved))}; failures={failures[-5:]}"
        )
    records = []
    for root_id in sorted(wanted):
        sample = resolved[root_id]
        records.append({
            "root_id": root_id,
            "context_id": str(sample.base.context_id),
            "scaffold_id": str(sample.base.scaffold_id),
            "pose_id": str(sample.base.pose_id),
            "sequence_length": int(sample.base.encoded.binder_features.shape[0]),
            "input_fingerprint": str(sample.base.encoded.input_fingerprint),
            "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
            **chain_sources[root_id],
        })
    document = {
        "contract": "generation4-reward-v2-native-tensor-authority-v2-multi-source",
        "status": "PASS",
        "training_view_sha256": view_path.stem,
        "amino_acid_order": AA_ORDER,
        "source_chain_count": len({x["source_chain_id"] for x in chain_sources.values()}),
        "record_count": len(records),
        "records": records,
        "training_executed": False,
    }
    artifact, digest = write_content_addressed(project, document)
    output = {
        "status": "PASS",
        "contract": "stage-r70-r4-r1-generation4-multi-source-native-tensor-authority-binding-v1",
        "tensor_authority": str(artifact),
        "tensor_authority_sha256": digest,
        "training_view": str(view_path),
        "training_record_count": len(rows),
        "required_root_count": len(wanted),
        "resolved_root_count": len(records),
        "source_chain_count": document["source_chain_count"],
        "amino_acid_order": AA_ORDER,
        "amino_acid_index_mapping": {aa: i for i, aa in enumerate(AA_ORDER)},
        "historical_replay_mutated": False,
        "checkpoint_written": False,
        "training_executed": False,
        "wave5_started": False,
        "next_stage": "R70_R5_BUILD_IMMUTABLE_REWARD_V2_POLICY_VALUE_DATASET_AND_NORMALIZED_TRAINER",
    }
    args.result.write_text(json.dumps(output, sort_keys=True) + "\n")
    print(json.dumps(output, sort_keys=True))


if __name__ == "__main__":
    main()
