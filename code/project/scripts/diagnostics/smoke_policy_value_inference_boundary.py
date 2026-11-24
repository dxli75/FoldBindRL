#!/usr/bin/env python3
"""Exercise root/child neural batches on an explicitly selected physical GPU in shadow mode."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

import numpy as np
import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.geometry_policy_value import (
    GeometryAwarePolicyValueNetwork, GeometryPolicyValueConfig,
)
from foldbindrl.model.policy_value_batch import (
    PolicyValueSample, load_real_policy_value_samples,
)
from foldbindrl.model.policy_value_inference import (
    UntrainedShadowPolicyValueProvider, restate_policy_value_input,
)
from foldbindrl.model.policy_value_input import AMINO_ACID_ORDER, PolicyValueInputError


def _write(project_root: Path, document: dict) -> tuple[str, Path, bool]:
    payload = canonical(document)
    artifact_sha256 = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "policy_value_inference_shadows"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{artifact_sha256}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PolicyValueInputError("content-addressed inference-shadow collision")
    if not output.exists():
        temporary = output.with_suffix(f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return artifact_sha256, output, sha256_file(output) == artifact_sha256


def _highest_legal_mutation(encoded, sequence: str) -> tuple[int, str]:
    ranked = []
    for position, current in enumerate(sequence):
        for column, amino_acid in enumerate(AMINO_ACID_ORDER):
            if encoded.state_action_mask[position, column]:
                ranked.append((float(encoded.interaction_opportunity[position, column]), position, amino_acid))
    if not ranked:
        raise PolicyValueInputError("sample contains no legal child mutation")
    ranked.sort(key=lambda item: (-item[0], item[1], item[2]))
    return ranked[0][1], ranked[0][2]


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--forward-smoke-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=16)
    parser.add_argument("--device", choices=("cpu", "cuda"), default="cuda")
    parser.add_argument("--physical-gpu-id", type=int)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        _, forward = load_content_addressed(
            args.forward_smoke_artifact, "geometry-aware-policy-value-forward-smoke-v1",
        )
        if forward.get("weights_trained") is not False or forward.get("rl_experience_eligible") is not False:
            raise PolicyValueInputError("Stage 9O forward artifact has unsafe eligibility state")
        visible = os.environ.get("CUDA_VISIBLE_DEVICES", "")
        if args.device == "cuda":
            if not torch.cuda.is_available():
                raise PolicyValueInputError("CUDA inference was requested but CUDA is unavailable")
            if args.physical_gpu_id is None:
                raise PolicyValueInputError("physical GPU id is required for CUDA inference")
            visible_ids = [value.strip() for value in visible.split(",") if value.strip()]
            if visible_ids != [str(args.physical_gpu_id)]:
                raise PolicyValueInputError(
                    "CUDA_VISIBLE_DEVICES must expose exactly the requested physical GPU",
                )
        _, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        root_by_id = {str(item["root_id"]): item for item in roots["roots"]}
        base_samples = load_real_policy_value_samples(
            context_artifact=args.context_artifact, seed_root_artifact=args.seed_root_artifact,
            field_artifact=args.field_artifact, scaffold_root=args.scaffold_root,
            sample_limit=args.sample_limit,
        )
        dynamic_samples = []
        pair_inventory = []
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])
        for sample in base_samples:
            root = root_by_id[sample.root_id]
            initial = root["initial_mcts_state"]
            sequence = str(initial["sequence"])
            root_encoded = restate_policy_value_input(
                sample.encoded, sequence=sequence, mutation_history=(),
                remaining_budget=int(initial["remaining_budget"]), initial_budget=initial_budget,
            )
            position, amino_acid = _highest_legal_mutation(root_encoded, sequence)
            child_sequence = list(sequence)
            previous = child_sequence[position]
            child_sequence[position] = amino_acid
            child_encoded = restate_policy_value_input(
                sample.encoded, sequence="".join(child_sequence),
                mutation_history=((position, previous, amino_acid),),
                remaining_budget=int(initial["remaining_budget"]) - 1,
                initial_budget=initial_budget,
            )
            dynamic_samples.extend((
                PolicyValueSample(sample.root_id + ":root", sample.context_id, sample.scaffold_id, sample.pose_id, root_encoded),
                PolicyValueSample(sample.root_id + ":child", sample.context_id, sample.scaffold_id, sample.pose_id, child_encoded),
            ))
            pair_inventory.append({
                "root_id": sample.root_id, "context_id": sample.context_id,
                "mutation": {"position": position, "from": previous, "to": amino_acid},
                "root_input_fingerprint": root_encoded.input_fingerprint,
                "child_input_fingerprint": child_encoded.input_fingerprint,
            })
        torch.manual_seed(20260810)
        if torch.cuda.is_available():
            torch.cuda.manual_seed_all(20260810)
        config = GeometryPolicyValueConfig()
        model = GeometryAwarePolicyValueNetwork(config)
        logical_device = torch.device("cuda:0" if args.device == "cuda" else "cpu")
        provider = UntrainedShadowPolicyValueProvider(model, logical_device)
        result = provider.evaluate(dynamic_samples)
        if result.model_state_fingerprint != str(forward["untrained_weight_fingerprint"]):
            raise PolicyValueInputError("untrained model fingerprint differs from Stage 9O")
        root_policy = result.policy_probability[0::2]
        child_policy = result.policy_probability[1::2]
        root_value, child_value = result.value[0::2], result.value[1::2]
        policy_l1 = np.abs(root_policy - child_policy).reshape(len(base_samples), -1).sum(axis=1)
        value_delta = np.abs(root_value - child_value)
        readiness = provider.readiness_document()
        if any((
            result.usable_for_puct_selection, result.usable_for_value_backup,
            result.usable_for_rl_replay, readiness["production_mcts_eligible"],
            readiness["production_rl_training_eligible"],
        )):
            raise PolicyValueInputError("untrained shadow output crossed a production gate")
        document = {
            "contract": "policy-value-inference-shadow-audit-v1",
            "target_id": forward["target_id"],
            "source_forward_smoke_sha256": args.forward_smoke_artifact.stem,
            "provider": readiness,
            "physical_gpu_id": args.physical_gpu_id if args.device == "cuda" else None,
            "cuda_visible_devices": visible if args.device == "cuda" else None,
            "logical_device": str(logical_device),
            "cuda_device_name": torch.cuda.get_device_name(0) if args.device == "cuda" else None,
            "torch_version": torch.__version__,
            "base_root_count": len(base_samples),
            "dynamic_state_count": len(dynamic_samples),
            "root_child_pairs": pair_inventory,
            "policy_root_child_l1_minimum": float(policy_l1.min()),
            "policy_root_child_l1_maximum": float(policy_l1.max()),
            "value_root_child_absolute_delta_minimum": float(value_delta.min()),
            "value_root_child_absolute_delta_maximum": float(value_delta.max()),
            "model_state_fingerprint": result.model_state_fingerprint,
            "network_inference_call_count": 1,
            "network_evaluated_state_count": len(dynamic_samples),
            "network_puct_selection_count": 0,
            "network_value_backup_count": 0,
            "rl_replay_record_count": 0,
            "weights_trained": False,
            "checkpoint_loaded": False,
            "production_mcts_eligible": False,
            "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
        }
        artifact_sha256 = cache_path = roundtrip = None
        if args.write:
            artifact_sha256, cache_path, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **{key: value for key, value in document.items() if key != "root_child_pairs"},
            "artifact_sha256": artifact_sha256,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
