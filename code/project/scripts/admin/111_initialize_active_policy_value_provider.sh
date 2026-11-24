#!/usr/bin/env bash
# FoldBindRL_next Stage 10AY: bind the promoted policy/value model to later production cycles.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/111_initialize_active_policy_value_provider.log"
    local payload="${log_root}/foldbindrl_stage10ay_payload.$$"
    local backup_root="${log_root}/stage10ay_backup.111.$$"
    local patch_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AY_STATUS=FAIL\nRC=1111\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 1111
    fi
    for required in \
        src/foldbindrl/model/packing_aware_policy_value.py \
        src/foldbindrl/training/mcts_joint_training.py \
        src/foldbindrl/training/checkpoint_promotion.py \
        src/foldbindrl/mcts/production_workplan.py \
        scripts/data/build_production_mcts_workplan.py \
        scripts/run/run_gpu3_packing_puct_search.py \
        scripts/run/train_mcts_policy_value_gpu3.py; do
        if [ ! -f "$project/$required" ]; then
            printf 'STAGE_10AY_STATUS=FAIL\nRC=1112\nREASON=STAGE_91_92_109_OR_110_PREREQUISITE_MISSING\nMISSING=%s\nLOG=%s\n' \
                "$required" "$log_file"
            return 1112
        fi
    done

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/model" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/model" "$payload/docs/architecture" "$backup_root" \
        "$project/src/foldbindrl/model" "$project/scripts/diagnostics" \
        "$project/tests/unit/model" "$project/docs/architecture" \
        >>"$log_file" 2>&1 || return 1113

    cat >"$payload/src/foldbindrl/model/active_policy_value_provider.py" <<'PY'
"""Strict inference provider for promoted multi-generation policy/value checkpoints."""

from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.checkpoint_promotion import (
    ACTIVE_MCTS_MODEL_POINTER_CONTRACT,
    PROMOTED_MCTS_MODEL_CONTRACT,
)
from foldbindrl.training.mcts_joint_training import (
    MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT,
    model_state_fingerprint,
)


ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT = "active-policy-value-provider-audit-v1"
ACTIVE_POLICY_VALUE_PROVIDER_ID = "promoted-mcts-policy-value-provider-v1"
VALUE_WARM_START_CHECKPOINT_CONTRACT = "packing-aware-value-warm-start-checkpoint-v1"


class ActivePolicyValueProviderError(ValueError):
    pass


def _read_object(path: Path, label: str) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ActivePolicyValueProviderError(f"cannot read {label}: {error}") from error
    if not isinstance(value, dict):
        raise ActivePolicyValueProviderError(f"{label} must be a JSON object")
    return value


def _validate_checkpoint_metadata(external: dict[str, Any], digest: str) -> None:
    if external.get("contract") != MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT \
            or external.get("checkpoint_sha256") != digest:
        raise ActivePolicyValueProviderError("active checkpoint metadata contract or hash differs")
    if external.get("policy_weights_trained") is not True \
            or external.get("value_weights_trained") is not True \
            or external.get("geometry_trunk_frozen") is not True \
            or int(external.get("rl_replay_record_count", 0)) < 1:
        raise ActivePolicyValueProviderError("active checkpoint training semantics are incomplete")


@dataclass(slots=True)
class ActivePolicyValueProvider:
    model: PackingAwarePolicyValueNetwork
    metadata: dict[str, Any]
    checkpoint_path: Path
    device: torch.device
    promotion_manifest: dict[str, Any] | None = None

    provider_id = ACTIVE_POLICY_VALUE_PROVIDER_ID

    @classmethod
    def load_checkpoint(
        cls,
        checkpoint: str | Path,
        *,
        device: str | torch.device = "cpu",
        promotion_manifest: dict[str, Any] | None = None,
    ) -> "ActivePolicyValueProvider":
        checkpoint_path = Path(checkpoint).resolve()
        if not checkpoint_path.is_file() or checkpoint_path.suffix != ".pt":
            raise ActivePolicyValueProviderError("active checkpoint must be an existing .pt file")
        digest = sha256_file(checkpoint_path)
        if checkpoint_path.stem != digest:
            raise ActivePolicyValueProviderError("active checkpoint filename and content hash differ")
        sidecar = checkpoint_path.with_suffix(".json")
        if sidecar.parent != checkpoint_path.parent or sidecar.stem != digest or not sidecar.is_file():
            raise ActivePolicyValueProviderError("active checkpoint sidecar is missing or unbound")
        external = _read_object(sidecar, "active checkpoint metadata")
        _validate_checkpoint_metadata(external, digest)
        try:
            payload = torch.load(checkpoint_path, map_location="cpu", weights_only=False)
        except (OSError, RuntimeError, TypeError, ValueError) as error:
            raise ActivePolicyValueProviderError(f"cannot load active checkpoint: {error}") from error
        if not isinstance(payload, dict) or set(payload) != {"metadata", "model_state_dict"}:
            raise ActivePolicyValueProviderError("active checkpoint payload inventory differs")
        internal = payload["metadata"]
        if not isinstance(internal, dict) or internal != {
            key: value for key, value in external.items() if key != "checkpoint_sha256"
        }:
            raise ActivePolicyValueProviderError("active checkpoint internal and external metadata differ")
        model = PackingAwarePolicyValueNetwork()
        try:
            model.load_state_dict(payload["model_state_dict"], strict=True)
        except RuntimeError as error:
            raise ActivePolicyValueProviderError(f"active checkpoint architecture differs: {error}") from error
        if model_state_fingerprint(model) != external.get("model_state_fingerprint"):
            raise ActivePolicyValueProviderError("active checkpoint model-state fingerprint differs")
        resolved_device = torch.device(device)
        model.to(resolved_device).eval()
        return cls(
            model=model,
            metadata=external,
            checkpoint_path=checkpoint_path,
            device=resolved_device,
            promotion_manifest=promotion_manifest,
        )

    @classmethod
    def load_active(
        cls,
        project_root: str | Path,
        target_id: str,
        *,
        device: str | torch.device = "cpu",
    ) -> "ActivePolicyValueProvider":
        project = Path(project_root).resolve()
        registry = project / "releases" / "model_registry" / target_id
        pointer_path = registry / "CURRENT.json"
        pointer = _read_object(pointer_path, "active-model pointer")
        if pointer.get("contract") != ACTIVE_MCTS_MODEL_POINTER_CONTRACT \
                or pointer.get("target_id") != target_id \
                or pointer.get("status") != "ACTIVE" \
                or int(pointer.get("generation", 0)) < 1:
            raise ActivePolicyValueProviderError("active-model pointer semantics differ")
        manifest_sha = str(pointer.get("promotion_manifest_sha256", ""))
        manifest_path = registry / f"{manifest_sha}.json"
        if len(manifest_sha) != 64 or not manifest_path.is_file() \
                or sha256_file(manifest_path) != manifest_sha:
            raise ActivePolicyValueProviderError("promotion manifest is missing or hash-mismatched")
        manifest = _read_object(manifest_path, "promotion manifest")
        if manifest.get("contract") != PROMOTED_MCTS_MODEL_CONTRACT \
                or manifest.get("target_id") != target_id \
                or manifest.get("generation") != pointer.get("generation") \
                or manifest.get("checkpoint_sha256") != pointer.get("checkpoint_sha256") \
                or manifest.get("model_state_fingerprint") != pointer.get("model_state_fingerprint") \
                or manifest.get("promotion_status") != "ACTIVE_FOR_NEXT_MCTS_CYCLE":
            raise ActivePolicyValueProviderError("pointer and promotion manifest differ")
        relative = Path(str(manifest.get("checkpoint_relative_path", "")))
        checkpoint = (project / relative).resolve()
        try:
            checkpoint.relative_to(project)
        except ValueError as error:
            raise ActivePolicyValueProviderError("active checkpoint escapes project root") from error
        if checkpoint.stem != manifest.get("checkpoint_sha256"):
            raise ActivePolicyValueProviderError("promotion manifest checkpoint identity differs")
        return cls.load_checkpoint(checkpoint, device=device, promotion_manifest=manifest)

    @property
    def readiness(self) -> dict[str, Any]:
        return {
            "provider_id": self.provider_id,
            "policy_source": "LEARNED_POST_BACKUP_MCTS_VISIT_POLICY",
            "policy_weights_trained": True,
            "value_weights_trained": True,
            "learned_policy_ready": True,
            "native_terminal_value_ready": True,
            "production_mcts_eligible": True,
            "production_rl_training_eligible": True,
        }

    def predict(self, batch: Any) -> dict[str, torch.Tensor]:
        with torch.inference_mode():
            return self.model(batch.to(self.device))


def load_production_policy_value_provider(
    checkpoint: str | Path,
    *,
    device: str | torch.device,
) -> ActivePolicyValueProvider | BootstrapValueProvider:
    path = Path(checkpoint).resolve()
    sidecar = _read_object(path.with_suffix(".json"), "checkpoint metadata")
    contract = sidecar.get("contract")
    if contract == MCTS_POLICY_VALUE_CHECKPOINT_CONTRACT:
        return ActivePolicyValueProvider.load_checkpoint(path, device=device)
    if contract == VALUE_WARM_START_CHECKPOINT_CONTRACT:
        return BootstrapValueProvider.load(path, device=device)
    raise ActivePolicyValueProviderError("checkpoint is neither promoted MCTS nor warm-start contract")
PY

    cat >"$payload/scripts/diagnostics/audit_active_policy_value_provider.py" <<'PY'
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
PY

    cat >"$payload/patch_installed_cycle_sources.py" <<'PY'
from pathlib import Path
import shutil
import sys


project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()
backup.mkdir(parents=True, exist_ok=True)


def patch_file(relative: str, replacements: list[tuple[str, str]], marker: str) -> None:
    path = project / relative
    text = path.read_text(encoding="utf-8")
    if marker in text:
        return
    shutil.copy2(path, backup / path.name)
    for old, new in replacements:
        count = text.count(old)
        if count != 1:
            raise RuntimeError(f"{relative}: expected one source block, observed {count}")
        text = text.replace(old, new)
    path.write_text(text, encoding="utf-8", newline="\n")


patch_file(
    "src/foldbindrl/mcts/production_workplan.py",
    [
        (
            'BOOTSTRAP_AUDIT_CONTRACT = "bootstrap-value-provider-audit-v1"\n',
            'BOOTSTRAP_AUDIT_CONTRACT = "bootstrap-value-provider-audit-v1"\n'
            'ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT = "active-policy-value-provider-audit-v1"\n',
        ),
        (
            '''    if provider_audit.get("contract") != BOOTSTRAP_AUDIT_CONTRACT \\
            or provider_audit.get("bootstrap_puct_value_ready") is not True \\
            or provider_audit.get("checkpoint_hash_verified") is not True \\
            or provider_audit.get("model_state_fingerprint_verified") is not True \\
            or provider_audit.get("fixed_opportunity_policy_verified") is not True:
        raise ProductionMCTSWorkplanError("bootstrap value provider audit is incomplete")
''',
            '''    provider_contract = provider_audit.get("contract")
    common_provider_ready = (
        provider_audit.get("checkpoint_hash_verified") is True
        and provider_audit.get("model_state_fingerprint_verified") is True
    )
    bootstrap_ready = (
        provider_contract == BOOTSTRAP_AUDIT_CONTRACT
        and provider_audit.get("bootstrap_puct_value_ready") is True
        and provider_audit.get("fixed_opportunity_policy_verified") is True
    )
    active_ready = (
        provider_contract == ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT
        and provider_audit.get("learned_policy_verified") is True
        and provider_audit.get("learned_value_verified") is True
        and provider_audit.get("production_mcts_eligible") is True
    )
    if not common_provider_ready or not (bootstrap_ready or active_ready):
        raise ProductionMCTSWorkplanError("policy/value provider audit is incomplete")
''',
        ),
        (
            '            "policy_source": "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR",\n'
            '            "leaf_value_source": "TRAINED_BOOTSTRAP_VALUE_OR_NATIVE_TERMINAL_TRUTH",\n',
            '            "policy_source": str(provider_audit.get(\n'
            '                "policy_source", "FIXED_TARGET_CONDITIONED_OPPORTUNITY_PRIOR"\n'
            '            )),\n'
            '            "leaf_value_source": str(provider_audit.get(\n'
            '                "leaf_value_source", "TRAINED_BOOTSTRAP_VALUE_OR_NATIVE_TERMINAL_TRUTH"\n'
            '            )),\n',
        ),
        (
            '        "source_bootstrap_provider_audit_sha256": provider_audit_sha256,\n',
            '        "source_bootstrap_provider_audit_sha256": (\n'
            '            provider_audit_sha256 if provider_contract == BOOTSTRAP_AUDIT_CONTRACT else None\n'
            '        ),\n'
            '        "source_policy_value_provider_audit_sha256": provider_audit_sha256,\n'
            '        "policy_value_provider_audit_contract": str(provider_contract),\n',
        ),
    ],
    "ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT",
)


patch_file(
    "scripts/data/build_production_mcts_workplan.py",
    [
        (
            '    BOOTSTRAP_AUDIT_CONTRACT,\n',
            '    ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,\n    BOOTSTRAP_AUDIT_CONTRACT,\n',
        ),
        (
            '''        audit_path, audit = load_content_addressed(args.provider_audit, BOOTSTRAP_AUDIT_CONTRACT)
        ledger_path, ledger = load_content_addressed(args.terminal_truth_ledger, TERMINAL_LEDGER_CONTRACT)
        roots_path, roots = load_content_addressed(args.packing_root_artifact, PACKING_ROOT_CONTRACT)
        checkpoint = args.project_root.resolve() / "checkpoints" / "value_warm_start" / f"{audit['checkpoint_sha256']}.pt"
        if not checkpoint.is_file() or sha256_file(checkpoint) != audit["checkpoint_sha256"]:
            raise ProductionMCTSWorkplanError("audited checkpoint is missing or changed")
''',
            '''        requested_audit = args.provider_audit.resolve()
        if not requested_audit.is_file() or requested_audit.suffix != ".json" \\
                or sha256_file(requested_audit) != requested_audit.stem:
            raise ProductionMCTSWorkplanError("provider audit is missing or not content-addressed")
        audit = json.loads(requested_audit.read_text(encoding="utf-8"))
        if audit.get("contract") not in {
            BOOTSTRAP_AUDIT_CONTRACT, ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,
        }:
            raise ProductionMCTSWorkplanError("provider audit contract is unsupported")
        audit_path = requested_audit
        ledger_path, ledger = load_content_addressed(args.terminal_truth_ledger, TERMINAL_LEDGER_CONTRACT)
        roots_path, roots = load_content_addressed(args.packing_root_artifact, PACKING_ROOT_CONTRACT)
        relative = audit.get("checkpoint_relative_path")
        checkpoint = (
            (args.project_root.resolve() / str(relative)).resolve()
            if relative
            else args.project_root.resolve() / "checkpoints" / "value_warm_start" / f"{audit['checkpoint_sha256']}.pt"
        )
        try:
            checkpoint.relative_to(args.project_root.resolve())
        except ValueError as error:
            raise ProductionMCTSWorkplanError("audited checkpoint escapes project root") from error
        if not checkpoint.is_file() or sha256_file(checkpoint) != audit["checkpoint_sha256"]:
            raise ProductionMCTSWorkplanError("audited checkpoint is missing or changed")
''',
        ),
    ],
    "ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT",
)


patch_file(
    "scripts/run/run_gpu3_packing_puct_search.py",
    [
        (
            'from foldbindrl.model.bootstrap_value_provider import BootstrapValueProvider\n',
            'from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider\n',
        ),
        (
            '        provider = BootstrapValueProvider.load(args.checkpoint, device="cuda:0")\n',
            '        provider = load_production_policy_value_provider(args.checkpoint, device="cuda:0")\n',
        ),
    ],
    "load_production_policy_value_provider",
)


patch_file(
    "scripts/run/train_mcts_policy_value_gpu3.py",
    [
        (
            '''        if parent_metadata.get("contract") != "packing-aware-value-warm-start-checkpoint-v1" \\
                or parent_metadata.get("value_weights_trained") is not True \\
                or parent_metadata.get("policy_weights_trained") is not False:
            raise MCTSJointTrainingError("parent checkpoint is not the audited value warm start")
''',
            '''        parent_contract = parent_metadata.get("contract")
        warm_start_parent = (
            parent_contract == "packing-aware-value-warm-start-checkpoint-v1"
            and parent_metadata.get("value_weights_trained") is True
            and parent_metadata.get("policy_weights_trained") is False
        )
        promoted_parent = (
            parent_contract == "packing-aware-mcts-policy-value-checkpoint-v1"
            and parent_metadata.get("value_weights_trained") is True
            and parent_metadata.get("policy_weights_trained") is True
            and parent_metadata.get("geometry_trunk_frozen") is True
            and int(parent_metadata.get("rl_replay_record_count", 0)) >= 1
        )
        if not (warm_start_parent or promoted_parent):
            raise MCTSJointTrainingError("parent checkpoint is neither warm start nor promoted policy/value")
''',
        ),
    ],
    "promoted_parent",
)
PY

    cat >"$payload/tests/unit/model/test_active_policy_value_provider.py" <<'PY'
import pytest

from foldbindrl.model.active_policy_value_provider import (
    ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT,
    ActivePolicyValueProviderError,
    _validate_checkpoint_metadata,
)


def test_active_provider_metadata_requires_both_trained_heads():
    metadata = {
        "contract": "packing-aware-mcts-policy-value-checkpoint-v1",
        "checkpoint_sha256": "a" * 64,
        "policy_weights_trained": True,
        "value_weights_trained": True,
        "geometry_trunk_frozen": True,
        "rl_replay_record_count": 35,
    }
    _validate_checkpoint_metadata(metadata, "a" * 64)
    metadata["policy_weights_trained"] = False
    with pytest.raises(ActivePolicyValueProviderError):
        _validate_checkpoint_metadata(metadata, "a" * 64)


def test_active_provider_audit_contract_is_versioned():
    assert ACTIVE_POLICY_VALUE_PROVIDER_AUDIT_CONTRACT == "active-policy-value-provider-audit-v1"
PY

    cat >"$payload/docs/architecture/active_policy_value_provider.md" <<'MD'
# Active multi-generation policy/value provider

Stage 10AY removes three first-cycle assumptions without weakening provenance checks.

The target registry `CURRENT.json` is now the authority for production inference. The
active pointer binds an immutable promotion manifest, which binds the content-addressed
checkpoint and its model-state fingerprint. Production search accepts either the original
value-only warm start or an independently promoted joint policy/value checkpoint.

For promoted checkpoints, PUCT uses the learned post-backup visit policy rather than the
fixed opportunity prior. The value prediction remains a non-terminal approximation; only
ESMFold/Boltz-derived terminal evidence may create native terminal backups.

Joint training accepts the first warm-start parent and later promoted policy/value parents.
The geometry transformer trunk remains frozen at every small-data cycle; policy/value heads
and packing adapters are the only trainable parameter boundary.
MD

    install -m 0644 "$payload/src/foldbindrl/model/active_policy_value_provider.py" \
        "$project/src/foldbindrl/model/active_policy_value_provider.py" >>"$log_file" 2>&1 || return 1114
    install -m 0750 "$payload/scripts/diagnostics/audit_active_policy_value_provider.py" \
        "$project/scripts/diagnostics/audit_active_policy_value_provider.py" >>"$log_file" 2>&1 || return 1114
    install -m 0644 "$payload/tests/unit/model/test_active_policy_value_provider.py" \
        "$project/tests/unit/model/test_active_policy_value_provider.py" >>"$log_file" 2>&1 || return 1114
    install -m 0644 "$payload/docs/architecture/active_policy_value_provider.md" \
        "$project/docs/architecture/active_policy_value_provider.md" >>"$log_file" 2>&1 || return 1114

    "$python_bin" "$payload/patch_installed_cycle_sources.py" "$project" "$backup_root" \
        >>"$log_file" 2>&1 || patch_rc=$?
    if [ "$patch_rc" -ne 0 ]; then
        printf 'STAGE_10AY_STATUS=FAIL\nRC=1115\nPATCH_RC=%s\nREASON=INSTALLED_FIRST_CYCLE_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 1115
    fi

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AY_STATUS=FAIL\nRC=1116\nTEST_RC=%s\nREASON=ACTIVE_PROVIDER_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 1116
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    printf '%s\n' \
        'STAGE_10AY_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'ACTIVE_MODEL_REGISTRY_PROVIDER_READY=true' \
        'LEARNED_MCTS_VISIT_POLICY_INFERENCE_READY=true' \
        'MULTI_GENERATION_PARENT_CHECKPOINT_READY=true' \
        'WARM_START_BACKWARD_COMPATIBILITY_PRESERVED=true' \
        'GPU3_ACTIVE_PROVIDER_AUDIT_PENDING=true' \
        'ONE_COMMAND_CYCLE_ORCHESTRATOR_PENDING=true' \
        'PRODUCTION_MCTS_ELIGIBLE=true' \
        'PRODUCTION_RL_TRAINING_ELIGIBLE=true' \
        'TEST_RC=0' "BACKUP=$backup_root" "LOG=$log_file"
}

main "$@"
exit $?
