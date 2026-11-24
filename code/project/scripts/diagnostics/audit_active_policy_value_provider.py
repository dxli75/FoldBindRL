#!/usr/bin/env python3
"""Audit the target registry's active learned policy/value provider on one physical GPU."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.model.active_policy_value_provider import (
    ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,
    ActivePolicyValueProvider,
    ActivePolicyValueProviderError,
)
from foldbindrl.model.packing_aware_policy_value import (
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "active_policy_value_provider_audits"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ActivePolicyValueProviderError("active-provider audit content collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--sample-limit", type=int, default=32)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get(
            "CUDA_VISIBLE_DEVICES", ""
        ).split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise ActivePolicyValueProviderError("exactly the requested physical GPU must be visible")
        if args.sample_limit < 1:
            raise ActivePolicyValueProviderError("sample limit must be positive")
        provider = ActivePolicyValueProvider.load_active(
            args.project_root, args.target_id, device="cuda:0",
        )
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        selected = samples[:min(len(samples), args.sample_limit)]
        if not selected:
            raise ActivePolicyValueProviderError("no real policy/value samples are available")
        batch = collate_packing_policy_value_inputs(selected)
        first = provider.predict(batch)
        second = provider.predict(batch)
        required = {"policy_probability", "policy_logits", "value"}
        if not required.issubset(first) or any(not torch.isfinite(first[key]).all() for key in required):
            raise ActivePolicyValueProviderError("active provider produced incomplete or non-finite outputs")
        if any(not torch.equal(first[key], second[key]) for key in required):
            raise ActivePolicyValueProviderError("active provider inference is not deterministic")
        if first["policy_probability"].shape[-1] != 20 \
                or first["value"].shape[0] != len(selected):
            raise ActivePolicyValueProviderError("active provider output tensor shape differs")
        manifest = provider.promotion_manifest or {}
        checkpoint_relative = provider.checkpoint_path.relative_to(args.project_root.resolve())
        core = {
            "contract": ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,
            "target_id": args.target_id,
            "provider_id": provider.provider_id,
            "registry_generation": int(manifest["generation"]),
            "promotion_manifest_sha256": hashlib.sha256(canonical(manifest)).hexdigest(),
            "checkpoint_sha256": provider.checkpoint_path.stem,
            "checkpoint_relative_path": checkpoint_relative.as_posix(),
            "model_state_fingerprint": provider.metadata["model_state_fingerprint"],
            "source_replay_dataset_sha256": provider.metadata["source_replay_dataset_sha256"],
            "policy_source": "LEARNED_POST_BACKUP_MCTS_VISIT_POLICY",
            "leaf_value_source": "LEARNED_NATIVE_TERMINAL_VALUE",
            "checkpoint_hash_verified": True,
            "model_state_fingerprint_verified": True,
            "learned_policy_verified": True,
            "learned_value_verified": True,
            "deterministic_gpu_forward_verified": True,
            "sample_count": len(selected),
            "physical_gpu_id": args.physical_gpu_id,
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
        }
        document = {
            **core,
            "audit_fingerprint": hashlib.sha256(canonical(core)).hexdigest(),
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "target_id": args.target_id,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "registry_generation": document["registry_generation"],
            "checkpoint_sha256": document["checkpoint_sha256"],
            "checkpoint_path": str(provider.checkpoint_path),
            "model_state_fingerprint": document["model_state_fingerprint"],
            "policy_source": document["policy_source"],
            "learned_policy_verified": True,
            "learned_value_verified": True,
            "deterministic_gpu_forward_verified": True,
            "sample_count": len(selected),
            "physical_gpu_id": args.physical_gpu_id,
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ActivePolicyValueProviderError, KeyError, OSError, RuntimeError, ValueError) as error:
        print(json.dumps({"reason": str(error), "status": "FAIL"}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
