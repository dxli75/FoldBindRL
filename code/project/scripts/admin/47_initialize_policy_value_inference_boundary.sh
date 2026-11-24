#!/usr/bin/env bash
# FoldBindRL_next Stage 9P: neural policy-value inference boundary with strict untrained shadow state.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/47_initialize_policy_value_inference_boundary.log"
    local payload="${log_root}/payload.47.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/model/geometry_policy_value.py" ] || \
       [ ! -f "$project/src/foldbindrl/model/policy_value_batch.py" ] || \
       [ ! -f "$project/src/foldbindrl/model/policy_value_input.py" ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=371\nREASON=STAGE_9N_OR_9O_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 371
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import numpy, pytest, torch; from foldbindrl.model.geometry_policy_value import GeometryAwarePolicyValueNetwork' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=372\nREASON=PYTORCH_OR_PROJECT_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 372
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/model" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/model" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 373

    cat >"$payload/src/foldbindrl/model/policy_value_inference.py" <<'PY'
"""Strict neural inference boundary: untrained outputs are observable but never actionable."""

from __future__ import annotations

import hashlib
from dataclasses import dataclass
from typing import Sequence

import numpy as np
import torch

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.model.geometry_policy_value import GeometryAwarePolicyValueNetwork
from foldbindrl.model.policy_value_batch import (
    PolicyValueSample, collate_policy_value_inputs,
)
from foldbindrl.model.policy_value_input import (
    AMINO_ACID_ORDER, PolicyValueInput, PolicyValueInputError,
)


def _array_digest(value: np.ndarray) -> str:
    contiguous = np.ascontiguousarray(value)
    header = canonical({"dtype": contiguous.dtype.str, "shape": list(contiguous.shape)})
    return hashlib.sha256(header + contiguous.tobytes(order="C")).hexdigest()


def model_state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, value in sorted(model.state_dict().items()):
        array = value.detach().cpu().contiguous().numpy()
        digest.update(name.encode())
        digest.update(str(array.dtype).encode())
        digest.update(str(tuple(array.shape)).encode())
        digest.update(array.tobytes())
    return digest.hexdigest()


def restate_policy_value_input(
    base: PolicyValueInput, *, sequence: str, mutation_history: Sequence[object],
    remaining_budget: int, initial_budget: int,
) -> PolicyValueInput:
    length = base.binder_features.shape[0]
    if len(sequence) != length or any(value not in AMINO_ACID_ORDER for value in sequence):
        raise PolicyValueInputError("dynamic MCTS sequence is non-canonical or length-mismatched")
    if initial_budget < 1 or remaining_budget < 0 or remaining_budget > initial_budget:
        raise PolicyValueInputError("dynamic MCTS budget is invalid")
    binder = base.binder_features.copy()
    parent_block = binder[:, 20:40]
    if not np.allclose(parent_block.sum(axis=1), 1.0):
        raise PolicyValueInputError("parent one-hot block is invalid")
    parent_columns = parent_block.argmax(axis=1)
    binder[:, :20] = 0.0
    actions = base.legal_action_mask.copy()
    for index, amino_acid in enumerate(sequence):
        column = AMINO_ACID_ORDER.index(amino_acid)
        if not actions[index, column]:
            raise PolicyValueInputError("dynamic sequence violates the hard legal mask")
        binder[index, column] = 1.0
        binder[index, 46] = float(column != int(parent_columns[index]))
        actions[index, column] = False
    state = np.asarray([
        remaining_budget / initial_budget,
        min(1.0, len(mutation_history) / initial_budget),
    ], dtype=np.float32)
    arrays = {
        "binder_features": binder,
        "binder_coordinates": base.binder_coordinates,
        "target_anchor_features": base.target_anchor_features,
        "target_anchor_coordinates": base.target_anchor_coordinates,
        "interaction_opportunity": base.interaction_opportunity,
        "legal_action_mask": base.legal_action_mask,
        "state_action_mask": actions,
        "pose_features": base.pose_features,
        "state_features": state,
        "binder_valid_mask": base.binder_valid_mask,
        "target_anchor_valid_mask": base.target_anchor_valid_mask,
    }
    identity = {
        "contract": "dynamic-policy-value-input-v1",
        "base_input_fingerprint": base.input_fingerprint,
        "array_digests": {name: _array_digest(value) for name, value in arrays.items()},
    }
    fingerprint = hashlib.sha256(canonical(identity)).hexdigest()
    return PolicyValueInput(**arrays, input_fingerprint=fingerprint)


@dataclass(frozen=True, slots=True)
class ShadowInferenceResult:
    policy_probability: np.ndarray
    value: np.ndarray
    dynamic_input_fingerprints: tuple[str, ...]
    model_state_fingerprint: str
    provider_readiness: str
    usable_for_puct_selection: bool
    usable_for_value_backup: bool
    usable_for_rl_replay: bool


class UntrainedShadowPolicyValueProvider:
    """Runs real batched inference while structurally forbidding search/training use."""

    provider_id = "untrained-policy-value-shadow-provider-v1"
    provider_readiness = "UNTRAINED_SHADOW_ONLY"
    usable_for_puct_selection = False
    usable_for_value_backup = False
    usable_for_rl_replay = False

    def __init__(self, model: GeometryAwarePolicyValueNetwork, device: torch.device | str) -> None:
        self.model = model.to(device).eval()
        self.device = torch.device(device)
        if any(parameter.requires_grad is False for parameter in self.model.parameters()):
            raise PolicyValueInputError("shadow model unexpectedly contains frozen trainable parameters")

    def evaluate(self, samples: Sequence[PolicyValueSample]) -> ShadowInferenceResult:
        if not samples:
            raise PolicyValueInputError("shadow inference batch is empty")
        batch = collate_policy_value_inputs(samples).to(self.device)
        with torch.no_grad():
            output = self.model(batch)
        probability = output["policy_probability"].detach().cpu().numpy()
        value = output["value"].detach().cpu().numpy()
        if not np.isfinite(probability).all() or not np.isfinite(value).all():
            raise PolicyValueInputError("shadow inference produced non-finite output")
        if not np.allclose(probability.reshape(len(samples), -1).sum(axis=1), 1.0, atol=1e-6):
            raise PolicyValueInputError("shadow policy does not normalize globally")
        return ShadowInferenceResult(
            probability, value,
            tuple(sample.encoded.input_fingerprint for sample in samples),
            model_state_fingerprint(self.model), self.provider_readiness,
            self.usable_for_puct_selection, self.usable_for_value_backup,
            self.usable_for_rl_replay,
        )

    @classmethod
    def readiness_document(cls) -> dict[str, object]:
        return {
            "provider_id": cls.provider_id,
            "provider_readiness": cls.provider_readiness,
            "weights_trained": False,
            "checkpoint_loaded": False,
            "usable_for_puct_selection": cls.usable_for_puct_selection,
            "usable_for_value_backup": cls.usable_for_value_backup,
            "usable_for_rl_replay": cls.usable_for_rl_replay,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
PY

    cat >"$payload/scripts/diagnostics/smoke_policy_value_inference_boundary.py" <<'PY'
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
PY

    cat >"$payload/tests/unit/model/test_policy_value_inference.py" <<'PY'
import numpy as np

from foldbindrl.model.policy_value_inference import (
    UntrainedShadowPolicyValueProvider, restate_policy_value_input,
)
from foldbindrl.model.policy_value_input import AMINO_ACID_ORDER, PolicyValueInputEncoder


def _base():
    anchors = [{
        "interaction_kind": "HYDROPHOBIC", "partner_amino_acids": ["A", "V"],
        "position": [3.0, 2.0, 1.0], "direction": None,
        "weight": 1.0, "distance_tolerance": 2.0, "angular_tolerance_degrees": None,
    }]
    return PolicyValueInputEncoder().encode(
        sequence="AAAA", parent_sequence="AAAA", residue_roles=["SURFACE"] * 4,
        legal_action_mask=[[True] * 20 for _ in range(4)],
        interaction_opportunity=[[0.1] * 20 for _ in range(4)],
        binder_coordinates=[[float(index), 0.0, 0.0] for index in range(4)],
        target_anchors=anchors, rotation=np.eye(3).tolist(), translation=[0.0, 0.0, 0.0],
        interface_separation=14.0, minimum_distance=3.0,
        contacting_scaffold_atom_count=8, normalized_coarse_score=0.8,
        remaining_budget=12, initial_budget=12, mutation_history=[],
    )


def test_dynamic_restate_changes_only_state_dependent_blocks():
    base = _base()
    child = restate_policy_value_input(
        base, sequence="ACAA", mutation_history=((1, "A", "C"),),
        remaining_budget=11, initial_budget=12,
    )
    assert child.binder_features[1, AMINO_ACID_ORDER.index("C")] == 1.0
    assert child.binder_features[1, 46] == 1.0
    assert not child.state_action_mask[1, AMINO_ACID_ORDER.index("C")]
    np.testing.assert_allclose(child.state_features, [11 / 12, 1 / 12], atol=1e-7)
    np.testing.assert_array_equal(child.binder_coordinates, base.binder_coordinates)
    np.testing.assert_array_equal(child.interaction_opportunity, base.interaction_opportunity)
    assert child.input_fingerprint != base.input_fingerprint


def test_untrained_provider_can_never_cross_search_or_replay_gates():
    readiness = UntrainedShadowPolicyValueProvider.readiness_document()
    assert readiness["provider_readiness"] == "UNTRAINED_SHADOW_ONLY"
    assert readiness["weights_trained"] is False
    assert readiness["usable_for_puct_selection"] is False
    assert readiness["usable_for_value_backup"] is False
    assert readiness["usable_for_rl_replay"] is False
    assert readiness["production_mcts_eligible"] is False
    assert readiness["production_rl_training_eligible"] is False
PY

    cat >"$payload/docs/architecture/policy_value_inference_boundary.md" <<'MD'
# Policy-Value Inference Boundary

Stage 9P introduces dynamic MCTS state tensorization and a batched neural inference provider. The first provider is
deliberately `UNTRAINED_SHADOW_ONLY`: it may execute the real network on root/child states and expose diagnostics, but
its type-level readiness flags forbid PUCT selection, value backup, RL replay, production MCTS, and production training.

Static scaffold/pose/target tensors are reused by reference. Only current-sequence one-hot values, mutation flags,
current-action masks, and budget/history state features are rebuilt for each MCTS state. A one-call root/child batch
validates that GPU inference reacts to state changes without treating random values as scientific scores.

Physical GPU selection is an orchestration concern. Commands must set `CUDA_VISIBLE_DEVICES=3`; PyTorch then sees that
single physical card as logical `cuda:0`. The diagnostic records and validates both identifiers.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=374\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 374
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=375\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 375
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_policy_value_inference_boundary.py" >>"$log_file" 2>&1 || true
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" "$project/tests/unit/input" \
        "$project/tests/unit/scaffold_library" "$project/tests/unit/topology" \
        "$project/tests/unit/interaction_field" "$project/tests/unit/pose" \
        "$project/tests/unit/prior" "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_9P_STATUS=FAIL\nRC=376\nTEST_RC=%s\nREASON=INFERENCE_BOUNDARY_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 376
    fi
    printf 'STAGE_9P_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nDYNAMIC_MCTS_STATE_TENSORIZATION_READY=true\nBATCHED_POLICY_VALUE_INFERENCE_BOUNDARY_READY=true\nEXPLICIT_PHYSICAL_GPU_AUDIT_READY=true\nUNTRAINED_SHADOW_PROVIDER_READY=true\nNETWORK_PUCT_SELECTION_ALLOWED=false\nNETWORK_VALUE_BACKUP_ALLOWED=false\nRL_REPLAY_WRITE_ALLOWED=false\nTRAINED_CHECKPOINT_PENDING=true\nTERMINAL_LABELS_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
