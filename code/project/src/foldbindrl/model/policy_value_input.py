"""Frozen NumPy tensor contract for binder/target/cross-interface policy-value inputs."""

from __future__ import annotations

import hashlib
import math
import os
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file


class PolicyValueInputError(ValueError):
    pass


AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"
ROLE_ORDER = ("CORE", "SURFACE", "SUPPORT", "LINKER", "TERMINAL")
ANCHOR_KIND_ORDER = (
    "AROMATIC", "HYDROGEN_BOND_ACCEPTOR", "HYDROGEN_BOND_DONOR",
    "HYDROPHOBIC", "NEGATIVE_CHARGE", "POSITIVE_CHARGE",
)
BINDER_SCALAR_FEATURES = (
    "normalized_position", "mutated_from_parent", "legal_action_fraction",
    "log1p_opportunity_total", "opportunity_maximum",
)
TARGET_SCALAR_FEATURES = (
    "has_direction", "anchor_weight", "distance_tolerance",
    "angular_tolerance_fraction_of_180",
)
POSE_FEATURES = (
    "rotation_00", "rotation_01", "rotation_02",
    "rotation_10", "rotation_11", "rotation_12",
    "rotation_20", "rotation_21", "rotation_22",
    "translation_x", "translation_y", "translation_z",
    "interface_separation", "minimum_distance",
    "log1p_contacting_scaffold_atom_count", "normalized_coarse_score",
)
STATE_FEATURES = ("remaining_budget_fraction", "mutation_count_fraction")


def _array_digest(value: np.ndarray) -> str:
    contiguous = np.ascontiguousarray(value)
    header = canonical({"dtype": contiguous.dtype.str, "shape": list(contiguous.shape)})
    return hashlib.sha256(header + contiguous.tobytes(order="C")).hexdigest()


@dataclass(frozen=True, slots=True)
class PolicyValueInput:
    binder_features: np.ndarray
    binder_coordinates: np.ndarray
    target_anchor_features: np.ndarray
    target_anchor_coordinates: np.ndarray
    interaction_opportunity: np.ndarray
    legal_action_mask: np.ndarray
    state_action_mask: np.ndarray
    pose_features: np.ndarray
    state_features: np.ndarray
    binder_valid_mask: np.ndarray
    target_anchor_valid_mask: np.ndarray
    input_fingerprint: str

    def shape_document(self) -> dict[str, list[int]]:
        return {
            name: list(getattr(self, name).shape)
            for name in (
                "binder_features", "binder_coordinates", "target_anchor_features",
                "target_anchor_coordinates", "interaction_opportunity",
                "legal_action_mask", "state_action_mask", "pose_features",
                "state_features", "binder_valid_mask", "target_anchor_valid_mask",
            )
        }


class PolicyValueInputEncoder:
    contract = "policy-value-input-tensors-v1"
    binder_feature_dimension = 20 + 20 + len(ROLE_ORDER) + len(BINDER_SCALAR_FEATURES)
    target_anchor_feature_dimension = len(ANCHOR_KIND_ORDER) + 20 + 3 + len(TARGET_SCALAR_FEATURES)

    def encode(
        self, *, sequence: str, parent_sequence: str, residue_roles: Sequence[str],
        legal_action_mask: Sequence[Sequence[bool]],
        interaction_opportunity: Sequence[Sequence[float]],
        binder_coordinates: Sequence[Sequence[float]],
        target_anchors: Sequence[Mapping[str, Any]],
        rotation: Sequence[Sequence[float]], translation: Sequence[float],
        interface_separation: float, minimum_distance: float,
        contacting_scaffold_atom_count: int, normalized_coarse_score: float,
        remaining_budget: int, initial_budget: int,
        mutation_history: Sequence[Any],
    ) -> PolicyValueInput:
        length = len(sequence)
        if length < 1 or len(parent_sequence) != length or any(
            value not in AMINO_ACID_ORDER for value in sequence + parent_sequence
        ):
            raise PolicyValueInputError("sequence pair is empty, non-canonical, or length-mismatched")
        if len(residue_roles) != length or len(legal_action_mask) != length \
                or len(interaction_opportunity) != length or len(binder_coordinates) != length:
            raise PolicyValueInputError("binder-aligned feature lengths differ")
        legal = np.asarray(legal_action_mask, dtype=np.bool_)
        opportunity = np.asarray(interaction_opportunity, dtype=np.float32)
        coordinates = np.asarray(binder_coordinates, dtype=np.float32)
        if legal.shape != (length, 20) or opportunity.shape != (length, 20) \
                or coordinates.shape != (length, 3):
            raise PolicyValueInputError("binder tensor axes must be Lx20/Lx3")
        if not legal.any(axis=1).all() or not np.isfinite(opportunity).all() \
                or np.any(opportunity < 0.0) or not np.isfinite(coordinates).all():
            raise PolicyValueInputError("binder tensors contain illegal, negative, or non-finite values")
        sequence_one_hot = np.zeros((length, 20), dtype=np.float32)
        parent_one_hot = np.zeros((length, 20), dtype=np.float32)
        role_one_hot = np.zeros((length, len(ROLE_ORDER)), dtype=np.float32)
        state_action_mask = legal.copy()
        for index, (amino_acid, parent, role) in enumerate(zip(
            sequence, parent_sequence, residue_roles, strict=True,
        )):
            column = AMINO_ACID_ORDER.index(amino_acid)
            parent_column = AMINO_ACID_ORDER.index(parent)
            if not legal[index, column]:
                raise PolicyValueInputError("current sequence violates hard legal action mask")
            try:
                role_column = ROLE_ORDER.index(str(role))
            except ValueError as error:
                raise PolicyValueInputError(f"unknown residue role: {role!r}") from error
            sequence_one_hot[index, column] = 1.0
            parent_one_hot[index, parent_column] = 1.0
            role_one_hot[index, role_column] = 1.0
            state_action_mask[index, column] = False
        denominator = max(1, length - 1)
        scalar = np.column_stack((
            np.arange(length, dtype=np.float32) / denominator,
            np.asarray([left != right for left, right in zip(sequence, parent_sequence, strict=True)], dtype=np.float32),
            legal.sum(axis=1, dtype=np.float32) / 20.0,
            np.log1p(opportunity.sum(axis=1, dtype=np.float32)),
            opportunity.max(axis=1),
        )).astype(np.float32, copy=False)
        binder_features = np.concatenate(
            (sequence_one_hot, parent_one_hot, role_one_hot, scalar), axis=1,
        ).astype(np.float32, copy=False)
        anchor_count = len(target_anchors)
        if anchor_count < 1:
            raise PolicyValueInputError("target interaction field contains no anchors")
        target_features = np.zeros((anchor_count, self.target_anchor_feature_dimension), dtype=np.float32)
        target_coordinates = np.zeros((anchor_count, 3), dtype=np.float32)
        for row, anchor in enumerate(target_anchors):
            kind = str(anchor["interaction_kind"])
            try:
                target_features[row, ANCHOR_KIND_ORDER.index(kind)] = 1.0
            except ValueError as error:
                raise PolicyValueInputError(f"unknown target anchor kind: {kind!r}") from error
            offset = len(ANCHOR_KIND_ORDER)
            partners = tuple(str(value) for value in anchor["partner_amino_acids"])
            if not partners or any(value not in AMINO_ACID_ORDER for value in partners):
                raise PolicyValueInputError("target anchor partner chemistry is invalid")
            for amino_acid in partners:
                target_features[row, offset + AMINO_ACID_ORDER.index(amino_acid)] = 1.0
            offset += 20
            direction = anchor.get("direction")
            if direction is not None:
                direction_array = np.asarray(direction, dtype=np.float32)
                if direction_array.shape != (3,) or not np.isfinite(direction_array).all():
                    raise PolicyValueInputError("target anchor direction is invalid")
                target_features[row, offset:offset + 3] = direction_array
                has_direction = 1.0
            else:
                has_direction = 0.0
            offset += 3
            angular = anchor.get("angular_tolerance_degrees")
            scalar_values = (
                has_direction, float(anchor["weight"]), float(anchor["distance_tolerance"]),
                float(angular) / 180.0 if angular is not None else 0.0,
            )
            if not all(math.isfinite(value) for value in scalar_values):
                raise PolicyValueInputError("target anchor scalar feature is non-finite")
            target_features[row, offset:offset + len(scalar_values)] = scalar_values
            position = np.asarray(anchor["position"], dtype=np.float32)
            if position.shape != (3,) or not np.isfinite(position).all():
                raise PolicyValueInputError("target anchor position is invalid")
            target_coordinates[row] = position
        rotation_array = np.asarray(rotation, dtype=np.float32)
        translation_array = np.asarray(translation, dtype=np.float32)
        if rotation_array.shape != (3, 3) or translation_array.shape != (3,):
            raise PolicyValueInputError("rigid transform has invalid shape")
        pose = np.asarray([
            *rotation_array.reshape(-1).tolist(), *translation_array.tolist(),
            float(interface_separation), float(minimum_distance),
            math.log1p(int(contacting_scaffold_atom_count)), float(normalized_coarse_score),
        ], dtype=np.float32)
        if pose.shape != (len(POSE_FEATURES),) or not np.isfinite(pose).all():
            raise PolicyValueInputError("pose feature vector is invalid")
        if initial_budget < 1 or remaining_budget < 0 or remaining_budget > initial_budget:
            raise PolicyValueInputError("MCTS budget fields are invalid")
        state_features = np.asarray([
            remaining_budget / initial_budget,
            min(1.0, len(mutation_history) / initial_budget),
        ], dtype=np.float32)
        arrays = {
            "binder_features": binder_features,
            "binder_coordinates": coordinates,
            "target_anchor_features": target_features,
            "target_anchor_coordinates": target_coordinates,
            "interaction_opportunity": opportunity,
            "legal_action_mask": legal,
            "state_action_mask": state_action_mask,
            "pose_features": pose,
            "state_features": state_features,
            "binder_valid_mask": np.ones(length, dtype=np.bool_),
            "target_anchor_valid_mask": np.ones(anchor_count, dtype=np.bool_),
        }
        identity = {
            "contract": self.contract,
            "feature_schema": self.schema_document(),
            "array_digests": {name: _array_digest(value) for name, value in arrays.items()},
        }
        fingerprint = hashlib.sha256(canonical(identity)).hexdigest()
        return PolicyValueInput(**arrays, input_fingerprint=fingerprint)

    @classmethod
    def schema_document(cls) -> dict[str, Any]:
        return {
            "contract": cls.contract,
            "amino_acid_order": AMINO_ACID_ORDER,
            "role_order": list(ROLE_ORDER),
            "anchor_kind_order": list(ANCHOR_KIND_ORDER),
            "binder_feature_blocks": {
                "current_sequence_one_hot": 20, "parent_sequence_one_hot": 20,
                "residue_role_one_hot": len(ROLE_ORDER),
                "scalars": list(BINDER_SCALAR_FEATURES),
            },
            "binder_feature_dimension": cls.binder_feature_dimension,
            "target_anchor_feature_blocks": {
                "interaction_kind_one_hot": len(ANCHOR_KIND_ORDER),
                "partner_amino_acid_mask": 20, "direction": 3,
                "scalars": list(TARGET_SCALAR_FEATURES),
            },
            "target_anchor_feature_dimension": cls.target_anchor_feature_dimension,
            "pose_features": list(POSE_FEATURES), "state_features": list(STATE_FEATURES),
            "policy_output_shape": "Lx20", "value_output_shape": "scalar",
            "variable_length_batching": "PAD_WITH_EXPLICIT_VALID_MASKS",
            "coordinate_frame": "TARGET_RECEPTOR_GLOBAL_FRAME_ANGSTROM",
        }


@dataclass(frozen=True, slots=True)
class StoredPolicyValueInputManifest:
    artifact_sha256: str
    cache_path: Path
    manifest_fingerprint: str
    roundtrip_verified: bool


class PolicyValueInputManifestStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "policy_value_input_manifests"

    def write(self, document: Mapping[str, Any]) -> StoredPolicyValueInputManifest:
        if document.get("contract") != "policy-value-input-manifest-v1":
            raise PolicyValueInputError("unsupported policy-value input manifest")
        eligibility = document.get("eligibility")
        if not isinstance(eligibility, Mapping) or eligibility.get("rl_experience_eligible") is not False \
                or eligibility.get("production_rl_training_eligible") is not False:
            raise PolicyValueInputError("input smoke manifest cannot be RL experience eligible")
        samples = document.get("samples")
        if not isinstance(samples, list) or len(samples) != int(document.get("sample_count", -1)):
            raise PolicyValueInputError("input sample inventory mismatch")
        sample_keys = [
            (str(item.get("root_id", "")), str(item.get("context_id", "")))
            for item in samples
        ]
        if any(not root_id or not context_id for root_id, context_id in sample_keys):
            raise PolicyValueInputError("policy-value sample identity is incomplete")
        if len(set(sample_keys)) != len(sample_keys):
            raise PolicyValueInputError("duplicate root/context sample identity")
        core = dict(document)
        supplied = str(core.pop("manifest_fingerprint", ""))
        expected = hashlib.sha256(canonical(core)).hexdigest()
        if supplied != expected:
            raise PolicyValueInputError("policy-value input manifest fingerprint mismatch")
        payload = canonical(document)
        digest = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        output = self.root / f"{digest}.json"
        if output.exists() and output.read_bytes() != payload:
            raise PolicyValueInputError("content-addressed input manifest collision")
        if not output.exists():
            temporary = output.with_suffix(f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, output)
        if sha256_file(output) != digest:
            raise PolicyValueInputError("input manifest roundtrip failed")
        return StoredPolicyValueInputManifest(digest, output, supplied, True)
