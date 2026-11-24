#!/usr/bin/env bash
# FoldBindRL_next Stage 10V: fuse dynamic packing features into the geometry-aware policy/value network.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/73_initialize_packing_aware_policy_value_fusion.log"
    local payload="${log_root}/foldbindrl_stage10v_payload.$$"
    local test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1

    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_10V_STATUS=FAIL\nRC=731\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"
        return 731
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_10V_STATUS=FAIL\nRC=732\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"
        return 732
    fi
    if [ ! -f "$project/src/foldbindrl/model/geometry_policy_value.py" ] || \
       [ ! -f "$project/src/foldbindrl/model/policy_value_batch.py" ] || \
       [ ! -f "$project/src/foldbindrl/model/packing_policy_features.py" ]; then
        printf 'STAGE_10V_STATUS=FAIL\nRC=733\nREASON=STAGE_9O_OR_10U_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 733
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c \
        'import numpy, pytest, torch; from foldbindrl.model.packing_policy_features import PackingPolicyFeatureEncoder' \
        >>"$log_file" 2>&1 || {
        printf 'STAGE_10V_STATUS=FAIL\nRC=734\nREASON=NUMPY_PYTEST_TORCH_OR_PACKING_FEATURE_IMPORT_FAILED\nLOG=%s\n' "$log_file"
        return 734
    }
    if [ -e "$payload" ]; then
        printf 'STAGE_10V_STATUS=FAIL\nRC=735\nREASON=UNEXPECTED_PAYLOAD_PATH_COLLISION\nLOG=%s\n' "$log_file"
        return 735
    fi
    mkdir -p "$payload/src/foldbindrl/model" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/model" "$payload/docs/architecture" \
        >>"$log_file" 2>&1 || return 735

    cat >"$payload/src/foldbindrl/model/packing_aware_policy_value.py" <<'PY'
"""Packing-aware fusion around the invariant geometry policy/value network."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

import numpy as np
import torch
from torch import nn

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.geometry_policy_value import (
    GeometryAwarePolicyValueNetwork,
    GeometryPolicyValueConfig,
)
from foldbindrl.model.packing_policy_features import (
    PACKING_POLICY_FEATURE_CONTRACT,
    PackingPolicyFeatureEncoder,
)
from foldbindrl.model.policy_value_batch import (
    PolicyValueBatch,
    PolicyValueSample,
    collate_policy_value_inputs,
)
from foldbindrl.model.policy_value_input import PolicyValueInputEncoder, PolicyValueInputError
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueSample:
    base: PolicyValueSample
    packing_action_mask: np.ndarray
    packing_action_features: np.ndarray
    packing_state_features: np.ndarray
    packing_feature_fingerprint: str


@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueBatch:
    base: PolicyValueBatch
    packing_action_mask: torch.Tensor
    packing_action_features: torch.Tensor
    packing_state_features: torch.Tensor

    @property
    def batch_size(self) -> int:
        return self.base.batch_size

    def to(self, device: torch.device | str) -> "PackingAwarePolicyValueBatch":
        return PackingAwarePolicyValueBatch(
            self.base.to(device),
            self.packing_action_mask.to(device),
            self.packing_action_features.to(device),
            self.packing_state_features.to(device),
        )


@dataclass(frozen=True, slots=True)
class PackingAwarePolicyValueConfig:
    fusion_dimension: int = 64
    dropout: float = 0.0

    def __post_init__(self) -> None:
        if self.fusion_dimension < 8 or self.dropout < 0.0 or self.dropout >= 1.0:
            raise ValueError("packing fusion dimension or dropout is invalid")


class PackingAwarePolicyValueNetwork(nn.Module):
    """Geometry logits/value plus a trainable dynamic packing residual and exact mask."""

    architecture = "packing-aware-geometry-two-stream-graph-transformer-v1"

    def __init__(
        self,
        geometry_config: GeometryPolicyValueConfig | None = None,
        packing_config: PackingAwarePolicyValueConfig | None = None,
        geometry_network: GeometryAwarePolicyValueNetwork | None = None,
    ) -> None:
        super().__init__()
        self.packing_config = packing_config or PackingAwarePolicyValueConfig()
        self.geometry_network = geometry_network or GeometryAwarePolicyValueNetwork(geometry_config)
        dimension = self.packing_config.fusion_dimension
        dropout = self.packing_config.dropout
        self.packing_action_encoder = nn.Sequential(
            nn.Linear(4, dimension), nn.SiLU(), nn.Dropout(dropout),
            nn.Linear(dimension, dimension),
        )
        self.packing_state_encoder = nn.Sequential(
            nn.Linear(7, dimension), nn.SiLU(), nn.Dropout(dropout),
            nn.Linear(dimension, dimension),
        )
        self.packing_action_head = nn.Sequential(
            nn.SiLU(), nn.LayerNorm(dimension), nn.Linear(dimension, 1),
        )
        self.packing_value_head = nn.Sequential(
            nn.SiLU(), nn.LayerNorm(dimension),
            nn.Linear(dimension, dimension // 2), nn.SiLU(),
            nn.Linear(dimension // 2, 1),
        )

    def forward(self, batch: PackingAwarePolicyValueBatch) -> dict[str, torch.Tensor]:
        base = batch.base
        if batch.packing_action_mask.shape != base.state_action_mask.shape:
            raise ValueError("packing and base action-mask axes differ")
        if batch.packing_action_features.shape != (*base.state_action_mask.shape, 4):
            raise ValueError("packing action feature tensor must be BxLx20x4")
        if batch.packing_state_features.shape != (base.batch_size, 7):
            raise ValueError("packing state feature tensor must be Bx7")
        if batch.packing_action_mask.dtype != torch.bool:
            raise ValueError("packing action mask must be boolean")
        effective_mask = base.state_action_mask & batch.packing_action_mask
        effective_mask = effective_mask & base.binder_valid_mask.unsqueeze(-1)
        if not effective_mask.flatten(1).any(dim=1).all():
            raise ValueError("one or more samples have no topology-and-packing legal action")
        base_output = self.geometry_network(base)
        state_embedding = self.packing_state_encoder(batch.packing_state_features)
        action_embedding = self.packing_action_encoder(batch.packing_action_features)
        action_embedding = action_embedding + state_embedding[:, None, None, :]
        packing_policy_delta = self.packing_action_head(action_embedding).squeeze(-1)
        policy_logits = base_output["policy_logits"] + packing_policy_delta
        policy_logits = policy_logits.masked_fill(~effective_mask, -1e9)
        flat_probability = torch.softmax(policy_logits.flatten(1), dim=-1)
        flat_probability = flat_probability * effective_mask.flatten(1).to(flat_probability.dtype)
        flat_probability = flat_probability / flat_probability.sum(dim=-1, keepdim=True).clamp_min(1e-12)
        policy_probability = flat_probability.view_as(policy_logits)
        packing_value_delta = self.packing_value_head(state_embedding).squeeze(-1)
        base_value_logit = torch.atanh(base_output["value"].clamp(-0.999999, 0.999999))
        value = torch.tanh(base_value_logit + packing_value_delta)
        return {
            "policy_logits": policy_logits,
            "policy_probability": policy_probability,
            "value": value,
            "base_value": base_output["value"],
            "packing_value_delta": packing_value_delta,
            "packing_policy_delta": packing_policy_delta,
            "effective_action_mask": effective_mask,
        }


def _ca_positions(structure: Any, chain_id: str) -> tuple[Vector3, ...]:
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        result.append(Vector3(*(float(value) for value in residue["CA"].coord)))
    return tuple(result)


def load_real_packing_policy_value_samples(
    *,
    context_artifact: str | Path,
    verified_context_artifact: str | Path,
    packing_seed_root_artifact: str | Path,
    packing_feature_artifact: str | Path,
    field_artifact: str | Path,
    scaffold_root: str | Path,
    sample_limit: int = 0,
) -> list[PackingAwarePolicyValueSample]:
    if sample_limit < 0:
        raise PolicyValueInputError("sample limit cannot be negative")
    context_path, contexts = load_content_addressed(
        context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
    )
    verified_path, verified = load_content_addressed(
        verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
    )
    root_path, roots = load_content_addressed(
        packing_seed_root_artifact, "packing-bound-mcts-seed-root-collection-v1",
    )
    feature_path, features = load_content_addressed(
        packing_feature_artifact, PACKING_POLICY_FEATURE_CONTRACT,
    )
    if verified.get("source_context_artifact_sha256") != context_path.stem:
        raise PolicyValueInputError("verified contexts do not bind supplied source contexts")
    if roots.get("verified_context_artifact_sha256") != verified_path.stem:
        raise PolicyValueInputError("packing roots do not bind supplied verified contexts")
    if features.get("verified_context_artifact_sha256") != verified_path.stem \
            or features.get("packing_seed_root_artifact_sha256") != root_path.stem:
        raise PolicyValueInputError("packing features do not bind supplied contexts and roots")
    target_ids = {contexts.get("target_id"), verified.get("target_id"), roots.get("target_id"), features.get("target_id")}
    if len(target_ids) != 1:
        raise PolicyValueInputError("packing-aware source target IDs differ")
    source_field_sha = str(contexts["source_artifacts"]["interaction_field_sha256"])
    field_path = Path(field_artifact).resolve()
    if not field_path.is_file() or field_path.stem != source_field_sha:
        raise PolicyValueInputError("field artifact path differs from source-context provenance")
    field = FieldCache(field_path.parent).load(source_field_sha)
    if field.artifact_sha256 != source_field_sha or field.receptor_sha256 != contexts["receptor_sha256"]:
        raise PolicyValueInputError("field artifact content differs from generalized target")
    anchors = [{
        "interaction_kind": anchor.interaction_kind.value,
        "partner_amino_acids": list(anchor.partner_amino_acids),
        "position": list(anchor.position.as_tuple()),
        "direction": list(anchor.direction.as_tuple()) if anchor.direction else None,
        "weight": anchor.weight,
        "distance_tolerance": anchor.distance_tolerance,
        "angular_tolerance_degrees": anchor.angular_tolerance_degrees,
    } for anchor in field.anchors]
    static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
    source_context_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
    verified_by_id = {str(value["context_id"]): value for value in verified["contexts"]}
    feature_by_root = {str(value["root_id"]): value for value in features["records"]}
    if len(feature_by_root) != len(features["records"]):
        raise PolicyValueInputError("packing feature records contain duplicate root IDs")
    selected_roots = sorted(roots["roots"], key=lambda value: (
        int(value["packing_rank"]), -int(value["packing_assignment_count"]), str(value["root_id"]),
    ))
    if sample_limit:
        selected_roots = selected_roots[:sample_limit]
    scaffold_root_path = Path(scaffold_root).resolve()
    if not scaffold_root_path.is_dir():
        raise PolicyValueInputError("scaffold root does not exist")
    loader = StructureLoader()
    base_encoder = PolicyValueInputEncoder()
    packing_encoder = PackingPolicyFeatureEncoder()
    ca_cache: dict[str, tuple[Vector3, ...]] = {}
    samples = []
    for root in selected_roots:
        root_id, verified_id = str(root["root_id"]), str(root["context_id"])
        verified_context = verified_by_id.get(verified_id)
        record = feature_by_root.get(root_id)
        if verified_context is None or record is None:
            raise PolicyValueInputError("root lacks verified context or packing feature record")
        source_id = str(verified_context["source_context_id"])
        source_context = source_context_by_id.get(source_id)
        if source_context is None or str(root["source_context_id"]) != source_id:
            raise PolicyValueInputError("packing root source-context reference is inconsistent")
        static_id = str(source_context["scaffold_static_id"])
        static = static_by_id.get(static_id)
        if static is None or str(root["scaffold_static_id"]) != static_id:
            raise PolicyValueInputError("packing root scaffold-static reference is inconsistent")
        scaffold_id = str(static["scaffold_id"])
        if scaffold_id not in ca_cache:
            structure_path = (scaffold_root_path / str(static["relative_path"])).resolve()
            if not structure_path.is_relative_to(scaffold_root_path) or not structure_path.is_file() \
                    or sha256_file(structure_path) != str(static["structure_sha256"]):
                raise PolicyValueInputError(f"unsafe or mismatched scaffold: {scaffold_id}")
            ca_cache[scaffold_id] = _ca_positions(
                loader.load(structure_path), str(static["chain_id"]),
            )
        ca = ca_cache[scaffold_id]
        if len(ca) != int(static["length"]):
            raise PolicyValueInputError(f"CA/sequence length mismatch: {scaffold_id}")
        rigid = source_context["rigid_body_transform"]
        transform = RigidTransform(
            Matrix3(tuple(tuple(float(value) for value in row) for row in rigid["rotation"])),
            Vector3(*(float(value) for value in rigid["translation"])),
        )
        transformed = [list(transform.apply_position(value).as_tuple()) for value in ca]
        state = root["initial_mcts_state"]
        base_encoded = base_encoder.encode(
            sequence=str(state["sequence"]), parent_sequence=str(root["parent_sequence"]),
            residue_roles=static["residue_roles"], legal_action_mask=static["legal_action_mask"],
            interaction_opportunity=source_context["interaction_opportunity"],
            binder_coordinates=transformed, target_anchors=anchors,
            rotation=rigid["rotation"], translation=rigid["translation"],
            interface_separation=float(source_context["interface_separation"]),
            minimum_distance=float(source_context["minimum_distance"]),
            contacting_scaffold_atom_count=int(source_context["contacting_scaffold_atom_count"]),
            normalized_coarse_score=float(source_context["normalized_coarse_score"]),
            remaining_budget=int(state["remaining_budget"]),
            initial_budget=int(roots["config"]["initial_mcts_mutation_budget"]),
            mutation_history=state["mutation_history"],
        )
        packing_encoded = packing_encoder.encode(
            context=verified_context,
            sequence=str(state["sequence"]),
            viable_packing_fingerprints=state["viable_packing_fingerprints"],
            rotamer_assignments=state.get("rotamer_assignments", []),
        )
        if record.get("dynamic_feature_fingerprint") != packing_encoded.feature_fingerprint \
                or record.get("sequence") != state["sequence"]:
            raise PolicyValueInputError("recomputed packing feature differs from cached record")
        samples.append(PackingAwarePolicyValueSample(
            base=PolicyValueSample(
                root_id, verified_id, scaffold_id, str(source_context["pose_id"]), base_encoded,
            ),
            packing_action_mask=packing_encoded.packing_action_mask,
            packing_action_features=packing_encoded.packing_action_features,
            packing_state_features=packing_encoded.packing_state_features,
            packing_feature_fingerprint=packing_encoded.feature_fingerprint,
        ))
    if not samples:
        raise PolicyValueInputError("no packing-aware policy/value samples were assembled")
    return samples


def collate_packing_policy_value_inputs(
    samples: Sequence[PackingAwarePolicyValueSample],
) -> PackingAwarePolicyValueBatch:
    if not samples:
        raise PolicyValueInputError("cannot collate an empty packing-aware batch")
    base = collate_policy_value_inputs([value.base for value in samples])
    batch_size, maximum_length = base.binder_features.shape[:2]
    mask = np.zeros((batch_size, maximum_length, 20), dtype=np.bool_)
    action = np.zeros((batch_size, maximum_length, 20, 4), dtype=np.float32)
    state = np.zeros((batch_size, 7), dtype=np.float32)
    for row, sample in enumerate(samples):
        length = sample.packing_action_mask.shape[0]
        if sample.packing_action_mask.shape != (length, 20) \
                or sample.packing_action_features.shape != (length, 20, 4) \
                or sample.packing_state_features.shape != (7,):
            raise PolicyValueInputError("packing-aware sample has invalid feature axes")
        if length != sample.base.encoded.binder_features.shape[0]:
            raise PolicyValueInputError("base and packing sequence axes differ")
        mask[row, :length] = sample.packing_action_mask
        action[row, :length] = sample.packing_action_features
        state[row] = sample.packing_state_features
    return PackingAwarePolicyValueBatch(
        base=base,
        packing_action_mask=torch.from_numpy(mask),
        packing_action_features=torch.from_numpy(action),
        packing_state_features=torch.from_numpy(state),
    )
PY

    cat >"$payload/scripts/diagnostics/smoke_packing_aware_policy_value_network.py" <<'PY'
#!/usr/bin/env python3
"""Run a real-artifact untrained packing-aware forward and rigid-frame invariance smoke."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import statistics
import sys
from dataclasses import replace
from pathlib import Path

import torch

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueNetwork,
    collate_packing_policy_value_inputs,
    load_real_packing_policy_value_samples,
)
from foldbindrl.model.policy_value_input import PolicyValueInputError


def _state_fingerprint(model: torch.nn.Module) -> str:
    digest = hashlib.sha256()
    for name, value in sorted(model.state_dict().items()):
        array = value.detach().cpu().contiguous().numpy()
        digest.update(name.encode())
        digest.update(str(array.dtype).encode())
        digest.update(str(tuple(array.shape)).encode())
        digest.update(array.tobytes())
    return digest.hexdigest()


def _write(project_root: Path, document: dict) -> tuple[str, Path, bool]:
    payload = canonical(document)
    artifact_sha256 = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "packing_policy_value_forward_smokes"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{artifact_sha256}.json"
    if output.exists() and output.read_bytes() != payload:
        raise PolicyValueInputError("content-addressed packing-aware smoke collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return artifact_sha256, output, sha256_file(output) == artifact_sha256


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-seed-root-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=0)
    parser.add_argument("--device", choices=("auto", "cpu", "cuda"), default="auto")
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        _, packing_feature_document = load_content_addressed(
            args.packing_feature_artifact, "packing-policy-value-feature-collection-v1",
        )
        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_seed_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            sample_limit=args.sample_limit,
        )
        device_name = "cuda" if args.device == "auto" and torch.cuda.is_available() else args.device
        if device_name == "auto":
            device_name = "cpu"
        if device_name == "cuda" and not torch.cuda.is_available():
            raise PolicyValueInputError("CUDA was requested but is unavailable")
        device = torch.device(device_name)
        torch.manual_seed(20260810)
        if torch.cuda.is_available():
            torch.cuda.manual_seed_all(20260810)
        batch = collate_packing_policy_value_inputs(samples).to(device)
        model = PackingAwarePolicyValueNetwork().to(device).eval()
        with torch.no_grad():
            output = model(batch)
            rotation = torch.tensor(
                [[0.0, -1.0, 0.0], [1.0, 0.0, 0.0], [0.0, 0.0, 1.0]],
                dtype=batch.base.binder_coordinates.dtype, device=device,
            )
            translation = torch.tensor(
                [17.0, -11.0, 5.0], dtype=batch.base.binder_coordinates.dtype, device=device,
            )
            target_features = batch.base.target_anchor_features.clone()
            target_features[..., 26:29] = target_features[..., 26:29] @ rotation.T
            transformed_base = replace(
                batch.base,
                binder_coordinates=batch.base.binder_coordinates @ rotation.T + translation,
                target_anchor_coordinates=batch.base.target_anchor_coordinates @ rotation.T + translation,
                target_anchor_features=target_features,
            )
            transformed_output = model(replace(batch, base=transformed_base))
        probability_sum = output["policy_probability"].flatten(1).sum(dim=-1)
        effective = output["effective_action_mask"]
        if not torch.isfinite(output["policy_logits"]).all() or not torch.isfinite(output["value"]).all():
            raise PolicyValueInputError("packing-aware forward produced non-finite output")
        if not torch.allclose(probability_sum, torch.ones_like(probability_sum), atol=1e-6, rtol=1e-6):
            raise PolicyValueInputError("packing-aware global policy does not normalize to one")
        if torch.count_nonzero(output["policy_probability"].masked_select(~effective)):
            raise PolicyValueInputError("packing-masked actions received nonzero probability")
        policy_error = float((
            output["policy_probability"] - transformed_output["policy_probability"]
        ).abs().max().item())
        value_error = float((output["value"] - transformed_output["value"]).abs().max().item())
        if policy_error > 1e-4 or value_error > 1e-4:
            raise PolicyValueInputError("packing-aware rigid-frame invariance check failed")
        action_counts = effective.flatten(1).sum(dim=-1).detach().cpu().tolist()
        document = {
            "contract": "packing-aware-policy-value-forward-smoke-v1",
            "target_id": packing_feature_document["target_id"],
            "architecture": model.architecture,
            "source_context_artifact_sha256": args.context_artifact.stem,
            "source_verified_context_artifact_sha256": args.verified_context_artifact.stem,
            "source_packing_seed_root_artifact_sha256": args.packing_seed_root_artifact.stem,
            "source_packing_feature_artifact_sha256": args.packing_feature_artifact.stem,
            "source_interaction_field_artifact_sha256": args.field_artifact.stem,
            "sample_count": len(samples),
            "distinct_context_count": len({value.base.context_id for value in samples}),
            "distinct_scaffold_count": len({value.base.scaffold_id for value in samples}),
            "parameter_count": sum(value.numel() for value in model.parameters()),
            "untrained_weight_fingerprint": _state_fingerprint(model),
            "device": str(device),
            "torch_version": torch.__version__,
            "cuda_available": torch.cuda.is_available(),
            "packing_action_feature_shape": list(batch.packing_action_features.shape),
            "packing_state_feature_shape": list(batch.packing_state_features.shape),
            "policy_shape": list(output["policy_probability"].shape),
            "value_shape": list(output["value"].shape),
            "effective_action_count_minimum": min(action_counts),
            "effective_action_count_median": statistics.median(action_counts),
            "effective_action_count_maximum": max(action_counts),
            "policy_probability_sum_minimum": float(probability_sum.min().item()),
            "policy_probability_sum_maximum": float(probability_sum.max().item()),
            "rigid_frame_policy_maximum_absolute_error": policy_error,
            "rigid_frame_value_maximum_absolute_error": value_error,
            "packing_feature_network_fusion_status": "COMPLETE",
            "policy_value_network_called": True,
            "weights_trained": False,
            "training_labels_present": False,
            "production_terminal_evaluator_status": "PENDING",
            "terminal_evaluator_called": False,
            "rl_experience_eligible": False,
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
        }
        artifact_sha = cache_path = roundtrip = None
        if args.write:
            artifact_sha, cache_path, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", **document,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError, RuntimeError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

    cat >"$payload/tests/unit/model/test_packing_aware_policy_value.py" <<'PY'
import torch

from foldbindrl.model.packing_aware_policy_value import (
    PackingAwarePolicyValueBatch,
    PackingAwarePolicyValueNetwork,
)
from foldbindrl.model.policy_value_batch import PolicyValueBatch


def _batch() -> PackingAwarePolicyValueBatch:
    batch, length, anchors = 2, 4, 3
    base = PolicyValueBatch(
        binder_features=torch.zeros(batch, length, 50),
        binder_coordinates=torch.randn(batch, length, 3),
        target_anchor_features=torch.zeros(batch, anchors, 33),
        target_anchor_coordinates=torch.randn(batch, anchors, 3),
        interaction_opportunity=torch.ones(batch, length, 20),
        legal_action_mask=torch.ones(batch, length, 20, dtype=torch.bool),
        state_action_mask=torch.ones(batch, length, 20, dtype=torch.bool),
        pose_features=torch.zeros(batch, 16),
        state_features=torch.zeros(batch, 2),
        binder_valid_mask=torch.ones(batch, length, dtype=torch.bool),
        target_anchor_valid_mask=torch.ones(batch, anchors, dtype=torch.bool),
    )
    packing_mask = torch.zeros(batch, length, 20, dtype=torch.bool)
    packing_mask[:, 0, 1] = True
    packing_mask[:, 2, 7] = True
    return PackingAwarePolicyValueBatch(
        base=base,
        packing_action_mask=packing_mask,
        packing_action_features=torch.rand(batch, length, 20, 4),
        packing_state_features=torch.rand(batch, 7),
    )


def test_packing_fusion_enforces_intersection_mask_and_global_normalization():
    torch.manual_seed(7)
    batch = _batch()
    model = PackingAwarePolicyValueNetwork().eval()
    output = model(batch)
    assert output["policy_probability"].shape == (2, 4, 20)
    assert output["value"].shape == (2,)
    assert torch.allclose(
        output["policy_probability"].flatten(1).sum(dim=-1), torch.ones(2), atol=1e-6,
    )
    assert not output["policy_probability"].masked_select(
        ~output["effective_action_mask"]
    ).any()


def test_packing_fusion_rejects_empty_mask_intersection():
    batch = _batch()
    batch = PackingAwarePolicyValueBatch(
        base=batch.base,
        packing_action_mask=torch.zeros_like(batch.packing_action_mask),
        packing_action_features=batch.packing_action_features,
        packing_state_features=batch.packing_state_features,
    )
    try:
        PackingAwarePolicyValueNetwork()(batch)
    except ValueError as error:
        assert "no topology-and-packing legal action" in str(error)
    else:
        raise AssertionError("empty effective action mask was accepted")
PY

    cat >"$payload/docs/architecture/packing_aware_policy_value_fusion.md" <<'MD'
# Packing-aware policy/value fusion

Stage 10V preserves the Stage 9O invariant two-stream graph Transformer and wraps it with a trainable packing branch.
The existing geometry network continues to encode binder residues, target interaction anchors, invariant distances,
directions, pose scalars and sequence-state scalars.

The packing branch encodes `L x 20 x 4` action features and seven state features. Its action residual is added to the
geometry policy logits, after which the existing topology/no-op action mask is intersected with the dynamic packing
mask. The state branch supplies a residual in value-logit space. This keeps policy normalization exact and guarantees
zero probability outside simultaneous-packing-supported actions.

The fusion smoke uses real artifacts and verifies content provenance, tensor reconstruction, global policy
normalization, exact masking and shared-rigid-frame invariance. Weights are intentionally untrained. Production MCTS
and RL remain blocked until a native structure terminal evaluator and training targets/experience are available.
MD

    install -m 0644 "$payload/src/foldbindrl/model/packing_aware_policy_value.py" \
        "$project/src/foldbindrl/model/packing_aware_policy_value.py" >>"$log_file" 2>&1 || return 736
    install -m 0750 "$payload/scripts/diagnostics/smoke_packing_aware_policy_value_network.py" \
        "$project/scripts/diagnostics/smoke_packing_aware_policy_value_network.py" >>"$log_file" 2>&1 || return 736
    install -m 0644 "$payload/tests/unit/model/test_packing_aware_policy_value.py" \
        "$project/tests/unit/model/test_packing_aware_policy_value.py" >>"$log_file" 2>&1 || return 736
    install -m 0644 "$payload/docs/architecture/packing_aware_policy_value_fusion.md" \
        "$project/docs/architecture/packing_aware_policy_value_fusion.md" >>"$log_file" 2>&1 || return 736

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/schema" "$project/tests/unit/runtime" \
        "$project/tests/unit/input" "$project/tests/unit/scaffold_library" \
        "$project/tests/unit/topology" "$project/tests/unit/interaction_field" \
        "$project/tests/unit/pose" "$project/tests/unit/prior" \
        "$project/tests/unit/context" "$project/tests/unit/seed" \
        "$project/tests/unit/mcts" "$project/tests/unit/model" \
        "$project/tests/unit/terminal" "$project/tests/unit/workers" \
        "$project/tests/unit/orchestration" "$project/tests/unit/ranking" \
        "$project/tests/unit/rotamer_library" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10V_STATUS=FAIL\nRC=737\nTEST_RC=%s\nREASON=PACKING_AWARE_FUSION_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' \
            "$test_rc" "$log_file"
        return 737
    fi
    rm -rf -- "$payload"
    printf 'STAGE_10V_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nGEOMETRY_NETWORK_PRESERVED=true\nPACKING_ACTION_RESIDUAL_READY=true\nPACKING_VALUE_RESIDUAL_READY=true\nTOPOLOGY_AND_PACKING_MASK_INTERSECTION_READY=true\nPACKING_AWARE_POLICY_NORMALIZATION_READY=true\nPACKING_AWARE_RIGID_INVARIANCE_TEST_READY=true\nREAL_PACKING_AWARE_FORWARD_PENDING=true\nWEIGHTS_TRAINED=false\nTRAINING_LABELS_PRESENT=false\nPRODUCTION_TERMINAL_EVALUATOR_PENDING=true\nPRODUCTION_MCTS_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' \
        "$project" "$python_bin" "$log_file"
}

main "$@"
