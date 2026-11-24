#!/usr/bin/env bash
# FoldBindRL_next Stage 10AI: hash-bound bootstrap value provider and real GPU audit.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/90_initialize_bootstrap_value_provider.log"
    local payload="${log_root}/payload.90.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=901\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 901
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=902\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 902
    fi
    if [ ! -f "$project/src/foldbindrl/model/packing_aware_policy_value.py" ] || \
       [ ! -f "$project/src/foldbindrl/training/value_warm_start.py" ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=903\nREASON=STAGE_10V_OR_10AH_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 903
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import torch; from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=904\nREASON=PYTORCH_OR_PROJECT_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"
        return 904
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/model" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/model" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 905

    cat >"$payload/src/foldbindrl/model/bootstrap_value_provider.py" <<'PY'
"""Strict loader for a value-warm-start checkpoint with a fixed opportunity policy."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import torch

from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.value_warm_start import (
    ValueWarmStartError,
    policy_residuals_are_exactly_zero,
    zero_and_freeze_policy_residuals,
)


VALUE_WARM_START_CHECKPOINT_CONTRACT = "packing-aware-value-warm-start-checkpoint-v1"
BOOTSTRAP_VALUE_PROVIDER_ID = "value-warm-start-fixed-opportunity-bootstrap-provider-v1"


def model_state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, tensor in sorted(model.state_dict().items()):
        digest.update(name.encode())
        digest.update(tensor.detach().cpu().contiguous().numpy().tobytes())
    return digest.hexdigest()


def _read_metadata(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueWarmStartError(f"cannot read checkpoint metadata: {error}") from error
    if not isinstance(value, dict):
        raise ValueWarmStartError("checkpoint metadata must be an object")
    return value


@dataclass(slots=True)
class BootstrapValueProvider:
    """Inference-only value model; policy remains the immutable opportunity prior."""

    model: PackingAwarePolicyValueNetwork
    metadata: dict[str, Any]
    checkpoint_path: Path
    device: torch.device

    provider_id = BOOTSTRAP_VALUE_PROVIDER_ID

    @classmethod
    def load(
        cls,
        checkpoint: str | Path,
        *,
        metadata: str | Path | None = None,
        device: str | torch.device = "cpu",
    ) -> "BootstrapValueProvider":
        checkpoint_path = Path(checkpoint).resolve()
        if not checkpoint_path.is_file() or checkpoint_path.suffix != ".pt":
            raise ValueWarmStartError("value checkpoint must be an existing .pt file")
        digest = sha256_file(checkpoint_path)
        if checkpoint_path.stem != digest:
            raise ValueWarmStartError("checkpoint filename and content SHA256 differ")
        metadata_path = Path(metadata).resolve() if metadata else checkpoint_path.with_suffix(".json")
        if metadata_path.parent != checkpoint_path.parent or metadata_path.stem != digest:
            raise ValueWarmStartError("checkpoint metadata is not hash-bound to checkpoint")
        external = _read_metadata(metadata_path)
        if external.get("contract") != VALUE_WARM_START_CHECKPOINT_CONTRACT \
                or external.get("checkpoint_sha256") != digest:
            raise ValueWarmStartError("checkpoint metadata contract or SHA256 differs")
        if external.get("value_weights_trained") is not True \
                or external.get("policy_weights_trained") is not False \
                or external.get("policy_source") != "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR" \
                or int(external.get("rl_replay_record_count", -1)) != 0:
            raise ValueWarmStartError("checkpoint readiness semantics differ from value warm start")

        try:
            payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        except (OSError, RuntimeError, TypeError, ValueError) as error:
            raise ValueWarmStartError(f"cannot load value checkpoint: {error}") from error
        if not isinstance(payload, dict) or set(payload) != {"metadata", "model_state_dict"}:
            raise ValueWarmStartError("checkpoint payload keys differ from contract")
        internal = payload["metadata"]
        if not isinstance(internal, dict) or internal != {
            key: value for key, value in external.items() if key != "checkpoint_sha256"
        }:
            raise ValueWarmStartError("internal and external checkpoint metadata differ")
        if not isinstance(payload["model_state_dict"], dict):
            raise ValueWarmStartError("checkpoint model state is invalid")

        model = PackingAwarePolicyValueNetwork()
        zero_and_freeze_policy_residuals(model)
        try:
            model.load_state_dict(payload["model_state_dict"], strict=True)
        except RuntimeError as error:
            raise ValueWarmStartError(f"checkpoint architecture differs: {error}") from error
        if not policy_residuals_are_exactly_zero(model):
            raise ValueWarmStartError("loaded policy residual is not exactly zero and frozen")
        observed = model_state_fingerprint(model)
        if observed != external.get("model_state_fingerprint"):
            raise ValueWarmStartError("loaded model-state fingerprint differs")
        resolved_device = torch.device(device)
        model.to(resolved_device).eval()
        return cls(model=model, metadata=external, checkpoint_path=checkpoint_path, device=resolved_device)

    @property
    def readiness(self) -> dict[str, Any]:
        return {
            "provider_id": self.provider_id,
            "value_weights_trained": True,
            "policy_weights_trained": False,
            "policy_source": "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR",
            "bootstrap_puct_value_ready": True,
            "native_terminal_backup_ready": False,
            "rl_experience_eligible": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }

    def predict(self, batch: Any) -> dict[str, torch.Tensor]:
        with torch.inference_mode():
            return self.model(batch.to(self.device))
PY

    cat >"$payload/scripts/diagnostics/audit_bootstrap_value_provider.py" <<'PY'
#!/usr/bin/env python3
"""Audit checkpoint identity and reproduce validation inference on the requested GPU."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.value_warm_start import VALUE_WARM_START_DATASET_CONTRACT, ValueWarmStartError


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "bootstrap_value_provider_audits"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise ValueWarmStartError("content-addressed bootstrap audit collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--checkpoint", required=True, type=Path)
    parser.add_argument("--dataset", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", required=True, type=int)
    parser.add_argument("--sample-limit", type=int, default=0)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        visible = [value.strip() for value in os.environ.get("CUDA_VISIBLE_DEVICES", "").split(",") if value.strip()]
        if visible != [str(args.physical_gpu_id)] or not torch.cuda.is_available():
            raise ValueWarmStartError("exactly the requested physical GPU must be visible")
        device = torch.device("cuda:0")
        provider = BootstrapValueProvider.load(args.checkpoint, device=device)
        dataset_path, dataset = load_content_addressed(args.dataset, VALUE_WARM_START_DATASET_CONTRACT)
        if provider.metadata.get("source_dataset_sha256") != dataset_path.stem \
                or provider.metadata.get("target_id") != dataset.get("target_id"):
            raise ValueWarmStartError("checkpoint and value dataset provenance differ")
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        sample_by_root = {value.base.root_id: value for value in samples}
        rows = [value for value in dataset["records"] if value["split"] == "VALIDATION"]
        if args.sample_limit > 0:
            rows = rows[:args.sample_limit]
        if not rows or any(str(value["root_id"]) not in sample_by_root for value in rows):
            raise ValueWarmStartError("validation roots and tensorized samples differ")
        batch = collate_packing_policy_value_inputs(
            [sample_by_root[str(value["root_id"])] for value in rows]
        )
        output = provider.predict(batch)
        probability = output["policy_probability"]
        effective = output["effective_action_mask"]
        values = output["value"]
        if not torch.isfinite(probability).all() or not torch.isfinite(values).all():
            raise ValueWarmStartError("bootstrap provider produced non-finite output")
        sums = probability.flatten(1).sum(-1)
        if not torch.allclose(sums, torch.ones_like(sums), atol=1e-6, rtol=1e-6) \
                or torch.count_nonzero(probability.masked_select(~effective)):
            raise ValueWarmStartError("bootstrap policy normalization or mask audit failed")
        base = batch.to(device).base
        floor = provider.model.geometry_network.config.opportunity_prior_floor
        expected_logits = torch.log(base.interaction_opportunity.clamp_min(0.0) + floor)
        expected_logits = expected_logits.masked_fill(~effective, -1e9)
        expected = torch.softmax(expected_logits.flatten(1), dim=-1)
        expected = expected * effective.flatten(1).to(expected.dtype)
        expected = expected / expected.sum(-1, keepdim=True).clamp_min(1e-12)
        expected = expected.view_as(probability)
        prior_error = float((probability - expected).abs().max().item())
        if prior_error > 1e-7:
            raise ValueWarmStartError("policy differs from fixed target-conditioned opportunity prior")
        target = torch.tensor([float(value["value_target"]) for value in rows], device=device)
        validation_mae = float((values - target).abs().mean().item())
        if args.sample_limit == 0 and abs(validation_mae - float(provider.metadata["validation_mae"])) > 1e-6:
            raise ValueWarmStartError("reproduced validation MAE differs from checkpoint metadata")
        document = {
            "contract": "bootstrap-value-provider-audit-v1",
            "target_id": dataset["target_id"],
            "provider_id": provider.provider_id,
            "checkpoint_sha256": provider.checkpoint_path.stem,
            "source_dataset_sha256": dataset_path.stem,
            "model_state_fingerprint": provider.metadata["model_state_fingerprint"],
            "physical_gpu_id": args.physical_gpu_id,
            "device": str(device),
            "sample_count": len(rows),
            "value_minimum": float(values.min().item()),
            "value_maximum": float(values.max().item()),
            "validation_mae_reproduced": validation_mae,
            "policy_prior_maximum_absolute_error": prior_error,
            "policy_probability_sum_minimum": float(sums.min().item()),
            "policy_probability_sum_maximum": float(sums.max().item()),
            "checkpoint_hash_verified": True,
            "model_state_fingerprint_verified": True,
            "policy_residual_zero_verified": True,
            "fixed_opportunity_policy_verified": True,
            "bootstrap_puct_value_ready": True,
            "production_mcts_runner_status": "PENDING_SEARCH_PATH_INTEGRATION",
            "native_terminal_tree_backup_count": 0,
            "rl_replay_record_count": 0,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **document,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (ValueWarmStartError, KeyError, OSError, RuntimeError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/model/test_bootstrap_value_provider.py" <<'PY'
import torch

from foldbindrl.model.bootstrap_value_provider import (
    BOOTSTRAP_VALUE_PROVIDER_ID,
    BootstrapValueProvider,
    model_state_fingerprint,
)
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.value_warm_start import (
    policy_residuals_are_exactly_zero,
    zero_and_freeze_policy_residuals,
)


def test_bootstrap_provider_contract_keeps_policy_zero_and_frozen():
    torch.manual_seed(17)
    model = PackingAwarePolicyValueNetwork()
    zero_and_freeze_policy_residuals(model)
    first = model_state_fingerprint(model)
    second = model_state_fingerprint(model)
    assert first == second and len(first) == 64
    assert policy_residuals_are_exactly_zero(model)
    provider = BootstrapValueProvider(
        model=model,
        metadata={},
        checkpoint_path=__import__("pathlib").Path("dummy.pt"),
        device=torch.device("cpu"),
    )
    assert provider.provider_id == BOOTSTRAP_VALUE_PROVIDER_ID
    assert provider.readiness["bootstrap_puct_value_ready"] is True
    assert provider.readiness["production_mcts_eligible"] is False
PY

    cat >"$payload/docs/architecture/bootstrap_value_provider.md" <<'MD'
# Bootstrap value provider

Stage 10AI converts the Stage 10AH value-only checkpoint into an inference provider.
The loader verifies the checkpoint byte SHA256, external/internal metadata identity,
strict model state keys, model-state fingerprint, and exact-zero frozen policy residuals.

The provider has two deliberately different outputs:

- value: trained from immutable terminal truth and usable as a bootstrap PUCT leaf estimate;
- policy: still the fixed target-conditioned opportunity prior, not a learned policy.

This stage does not create a native MCTS tree backup, policy target, replay record, or
production-RL eligibility. Production MCTS remains blocked until a runner binds real
search paths, terminal evaluation requests, exactly-once backup receipts, and replay
emission. The real GPU audit reproduces held-out value MAE and proves the policy remains
the fixed masked opportunity distribution.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"
            conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=906\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"
        return 906
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    chmod 750 "$project/scripts/diagnostics/audit_bootstrap_value_provider.py" >>"$log_file" 2>&1 || install_rc=1
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=907\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"
        return 907
    fi
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?
    rm -rf "$payload" >>"$log_file" 2>&1
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AI_STATUS=FAIL\nRC=908\nTEST_RC=%s\nREASON=BOOTSTRAP_VALUE_PROVIDER_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"
        return 908
    fi
    printf '%s\n' \
        'STAGE_10AI_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'HASH_BOUND_VALUE_CHECKPOINT_LOADER_READY=true' \
        'MODEL_STATE_FINGERPRINT_AUDIT_READY=true' \
        'FIXED_OPPORTUNITY_POLICY_AUDIT_READY=true' \
        'BOOTSTRAP_PUCT_VALUE_PROVIDER_READY=true' \
        'REAL_GPU3_FORWARD_AUDIT_PENDING=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
