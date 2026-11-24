#!/usr/bin/env bash
# FoldBindRL_next Stage 9N: framework-independent policy-value input tensor contract.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/45_initialize_policy_value_input_encoder.log"
    local payload="${log_root}/payload.45.$$"
    local dependency_rc=0 conflict_count=0 install_rc=0 test_rc=0
    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -d "$project" ] || [ ! -f "$project/pyproject.toml" ]; then
        printf 'STAGE_9N_STATUS=FAIL\nRC=254\nREASON=PROJECT_OR_PYPROJECT_MISSING\nLOG=%s\n' "$log_file"; return 254
    fi
    if [ ! -x "$python_bin" ]; then
        printf 'STAGE_9N_STATUS=FAIL\nRC=255\nREASON=PYTHON_NOT_EXECUTABLE\nLOG=%s\n' "$log_file"; return 255
    fi
    if [ ! -f "$project/src/foldbindrl/context/generalized_multi_scaffold.py" ] || \
       [ ! -f "$project/src/foldbindrl/seed/generalized_seed_roots.py" ] || \
       [ ! -f "$project/src/foldbindrl/mcts/generalized_dry_run.py" ] || \
       [ ! -f "$project/src/foldbindrl/interaction_field/field_cache.py" ]; then
        printf 'STAGE_9N_STATUS=FAIL\nRC=351\nREASON=STAGE_9K_9L_9M_OR_FIELD_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"; return 351
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -c 'import numpy, pytest; from foldbindrl.input.structure_loader import StructureLoader; from foldbindrl.interaction_field.field_cache import FieldCache' \
        >>"$log_file" 2>&1 || dependency_rc=$?
    if [ "$dependency_rc" -ne 0 ]; then
        printf 'STAGE_9N_STATUS=FAIL\nRC=352\nREASON=NUMPY_OR_PROJECT_DEPENDENCY_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$dependency_rc" "$log_file"; return 352
    fi
    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/model" "$payload/scripts/diagnostics" \
        "$payload/tests/unit/model" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 353

    cat >"$payload/src/foldbindrl/model/policy_value_input.py" <<'PY'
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
PY

    cat >"$payload/scripts/diagnostics/smoke_policy_value_input_encoder.py" <<'PY'
#!/usr/bin/env python3
"""Tensorize distinct real generalized roots without creating replay or training labels."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed, sha256_file
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.interaction_field.field_cache import FieldCache
from foldbindrl.interaction_field.geometry import Vector3
from foldbindrl.model.policy_value_input import (
    PolicyValueInputEncoder, PolicyValueInputError, PolicyValueInputManifestStore,
)
from foldbindrl.pose.rigid_transform import Matrix3, RigidTransform


def _ca_positions(structure, chain_id: str):
    result = []
    for residue in structure.first_model[chain_id]:
        if str(residue.id[0]).strip() not in {"", " "} or "CA" not in residue:
            continue
        result.append(Vector3(*(float(value) for value in residue["CA"].coord)))
    return tuple(result)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--seed-root-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--sample-limit", type=int, default=32)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        if args.sample_limit < 1:
            raise PolicyValueInputError("sample limit must be positive")
        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        root_path, roots = load_content_addressed(
            args.seed_root_artifact, "generalized-multi-scaffold-seed-root-collection-v1",
        )
        if roots.get("source_context_artifact_sha256") != context_path.stem:
            raise PolicyValueInputError("seed roots do not bind supplied contexts")
        source_field_sha = str(contexts["source_artifacts"]["interaction_field_sha256"])
        field_path = args.field_artifact.resolve()
        if not field_path.is_file() or field_path.stem != source_field_sha:
            raise PolicyValueInputError("field artifact path does not match context provenance")
        field = FieldCache(field_path.parent).load(source_field_sha)
        if field.artifact_sha256 != source_field_sha or field.receptor_sha256 != contexts["receptor_sha256"]:
            raise PolicyValueInputError("field artifact content differs from generalized target")
        anchors = [{
            "interaction_kind": anchor.interaction_kind.value,
            "partner_amino_acids": list(anchor.partner_amino_acids),
            "position": list(anchor.position.as_tuple()),
            "direction": list(anchor.direction.as_tuple()) if anchor.direction else None,
            "weight": anchor.weight, "distance_tolerance": anchor.distance_tolerance,
            "angular_tolerance_degrees": anchor.angular_tolerance_degrees,
        } for anchor in field.anchors]
        static_by_id = {str(item["scaffold_static_id"]): item for item in contexts["scaffolds"]}
        context_by_id = {str(item["context_id"]): item for item in contexts["contexts"]}
        selected = []
        seen_contexts = set()
        for root in sorted(roots["roots"], key=lambda item: (
            int(item["global_refine_rank"]), int(item["seed_mutation_count"]), str(item["root_id"]),
        )):
            context_id = str(root["context_id"])
            if context_id not in seen_contexts:
                selected.append(root); seen_contexts.add(context_id)
                if len(selected) >= args.sample_limit:
                    break
        scaffold_root = args.scaffold_root.resolve()
        loader, encoder = StructureLoader(), PolicyValueInputEncoder()
        ca_cache = {}
        samples = []
        for root in selected:
            context = context_by_id[str(root["context_id"])]
            static = static_by_id[str(context["scaffold_static_id"])]
            scaffold_id = str(static["scaffold_id"])
            if scaffold_id not in ca_cache:
                structure_path = (scaffold_root / str(static["relative_path"])).resolve()
                if not structure_path.is_relative_to(scaffold_root) or not structure_path.is_file() \
                        or sha256_file(structure_path) != str(static["structure_sha256"]):
                    raise PolicyValueInputError(f"unsafe or mismatched scaffold: {scaffold_id}")
                ca_cache[scaffold_id] = _ca_positions(loader.load(structure_path), str(static["chain_id"]))
            ca = ca_cache[scaffold_id]
            if len(ca) != int(static["length"]):
                raise PolicyValueInputError(f"CA/sequence length mismatch: {scaffold_id}")
            rigid = context["rigid_body_transform"]
            transform = RigidTransform(
                Matrix3(tuple(tuple(float(value) for value in row) for row in rigid["rotation"])),
                Vector3(*(float(value) for value in rigid["translation"])),
            )
            transformed = [list(transform.apply_position(value).as_tuple()) for value in ca]
            initial = root["initial_mcts_state"]
            encoded = encoder.encode(
                sequence=str(initial["sequence"]), parent_sequence=str(root["parent_sequence"]),
                residue_roles=static["residue_roles"],
                legal_action_mask=static["legal_action_mask"],
                interaction_opportunity=context["interaction_opportunity"],
                binder_coordinates=transformed, target_anchors=anchors,
                rotation=rigid["rotation"], translation=rigid["translation"],
                interface_separation=float(context["interface_separation"]),
                minimum_distance=float(context["minimum_distance"]),
                contacting_scaffold_atom_count=int(context["contacting_scaffold_atom_count"]),
                normalized_coarse_score=float(context["normalized_coarse_score"]),
                remaining_budget=int(initial["remaining_budget"]),
                initial_budget=int(roots["config"]["initial_mcts_mutation_budget"]),
                mutation_history=initial["mutation_history"],
            )
            samples.append({
                "root_id": root["root_id"], "context_id": root["context_id"],
                "scaffold_id": scaffold_id, "pose_id": context["pose_id"],
                "sequence_length": len(initial["sequence"]), "anchor_count": len(anchors),
                "shapes": encoded.shape_document(),
                "legal_action_count": int(encoded.state_action_mask.sum()),
                "input_fingerprint": encoded.input_fingerprint,
            })
        if not samples:
            raise PolicyValueInputError("no policy-value inputs were encoded")
        document = {
            "contract": "policy-value-input-manifest-v1",
            "target_id": contexts["target_id"],
            "source_context_artifact_sha256": context_path.stem,
            "source_seed_root_artifact_sha256": root_path.stem,
            "source_interaction_field_artifact_sha256": source_field_sha,
            "feature_schema": encoder.schema_document(),
            "sample_selection": "ONE_PARENT_PREFERRED_ROOT_PER_GLOBAL_REFINE_RANKED_CONTEXT",
            "sample_count": len(samples), "samples": samples,
            "eligibility": {
                "tensor_contract_ready": True,
                "pytorch_adapter_pending": True,
                "policy_value_network_pending": True,
                "training_labels_present": False,
                "rl_experience_eligible": False,
                "production_rl_training_eligible": False,
            },
        }
        core = dict(document)
        document["manifest_fingerprint"] = hashlib.sha256(
            json.dumps(core, sort_keys=True, separators=(",", ":"), allow_nan=False).encode(),
        ).hexdigest()
        stored = PolicyValueInputManifestStore(args.project_root).write(document) if args.write else None
        lengths = [item["sequence_length"] for item in samples]
        legal_counts = [item["legal_action_count"] for item in samples]
        print(json.dumps({
            "status": "PASS", "target_id": contexts["target_id"],
            "sample_count": len(samples), "distinct_context_count": len(seen_contexts),
            "distinct_scaffold_count": len({item["scaffold_id"] for item in samples}),
            "sequence_length_minimum": min(lengths), "sequence_length_maximum": max(lengths),
            "target_anchor_count": len(anchors),
            "binder_feature_dimension": encoder.binder_feature_dimension,
            "target_anchor_feature_dimension": encoder.target_anchor_feature_dimension,
            "policy_output_axis": "Lx20", "value_output_axis": "SCALAR",
            "legal_action_count_minimum": min(legal_counts),
            "legal_action_count_maximum": max(legal_counts),
            "coordinate_frame": "TARGET_RECEPTOR_GLOBAL_FRAME_ANGSTROM",
            "numpy_tensor_contract_ready": True,
            "pytorch_adapter_pending": True, "policy_value_network_pending": True,
            "training_labels_present": False, "rl_experience_eligible": False,
            "production_rl_training_eligible": False,
            "manifest_fingerprint": document["manifest_fingerprint"],
            "artifact_sha256": stored.artifact_sha256 if stored else None,
            "cache_path": str(stored.cache_path) if stored else None,
            "roundtrip_verified": stored.roundtrip_verified if stored else None,
        }, sort_keys=True)); return 0
    except (PolicyValueInputError, OSError, TypeError, ValueError, KeyError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/model/test_policy_value_input.py" <<'PY'
import numpy as np

from foldbindrl.model.policy_value_input import PolicyValueInputEncoder


def _encoded(sequence="AAA"):
    order = "ACDEFGHIKLMNPQRSTVWY"
    legal = [[False] * 20 for _ in range(3)]
    opportunity = [[0.0] * 20 for _ in range(3)]
    for index in range(3):
        legal[index][order.index("A")] = True
        legal[index][order.index("K")] = True
    opportunity[1][order.index("K")] = 1.0
    return PolicyValueInputEncoder().encode(
        sequence=sequence, parent_sequence="AAA",
        residue_roles=["CORE", "SURFACE", "TERMINAL"],
        legal_action_mask=legal, interaction_opportunity=opportunity,
        binder_coordinates=[[0.0, 0.0, 0.0], [1.0, 0.0, 0.0], [2.0, 0.0, 0.0]],
        target_anchors=[{
            "interaction_kind": "NEGATIVE_CHARGE", "partner_amino_acids": ["K", "R"],
            "position": [1.0, 2.0, 3.0], "direction": None,
            "weight": 1.5, "distance_tolerance": 1.0,
            "angular_tolerance_degrees": None,
        }],
        rotation=[[1.0, 0.0, 0.0], [0.0, 1.0, 0.0], [0.0, 0.0, 1.0]],
        translation=[0.0, 0.0, 0.0], interface_separation=14.0,
        minimum_distance=3.2, contacting_scaffold_atom_count=10,
        normalized_coarse_score=0.8, remaining_budget=12,
        initial_budget=12, mutation_history=[],
    )


def test_policy_value_tensor_shapes_and_dtypes_are_frozen() -> None:
    encoded = _encoded()
    assert encoded.binder_features.shape == (3, 50)
    assert encoded.target_anchor_features.shape == (1, 33)
    assert encoded.interaction_opportunity.shape == (3, 20)
    assert encoded.pose_features.shape == (16,) and encoded.state_features.shape == (2,)
    assert encoded.binder_features.dtype == np.float32
    assert encoded.state_action_mask.dtype == np.bool_


def test_state_action_mask_removes_no_op_but_preserves_other_legal_actions() -> None:
    encoded = _encoded()
    order = "ACDEFGHIKLMNPQRSTVWY"
    assert not encoded.state_action_mask[0, order.index("A")]
    assert encoded.state_action_mask[0, order.index("K")]
    assert not encoded.state_action_mask[0, order.index("D")]


def test_encoding_is_deterministic_and_marks_seed_mutation() -> None:
    first, second = _encoded("AKA"), _encoded("AKA")
    assert first.input_fingerprint == second.input_fingerprint
    mutated_scalar_column = 20 + 20 + 5 + 1
    assert first.binder_features[1, mutated_scalar_column] == 1.0
PY

    cat >"$payload/docs/architecture/policy_value_input_encoder.md" <<'MD'
# Policy-Value Input Encoder

Stage 9N freezes framework-independent NumPy inputs before introducing a trainable model:

```text
current/parent sequence + HHH roles + hard mask + opportunity + posed CA coordinates
                                      |
                              binder tensor Lx50

target interaction anchors: chemistry + direction + tolerances + coordinates
                                      |
                              target tensor Kx33

pose transform/geometry -> 16 global features
MCTS budget/history      -> 2 state features
hard legal mask minus current residue -> policy action mask Lx20
```

Binder CA coordinates are transformed by the selected rigid pose into the receptor global frame, the same frame used by
target-anchor coordinates. This supports future cross-interface attention without duplicating static structure per MCTS
node. Variable lengths use explicit valid masks; the future policy head is Lx20 and the value head is scalar.

The diagnostic persists only a content-addressed shape/fingerprint manifest, not redundant tensor blobs. No labels are
invented from heuristic dry-run values, and no sample is admitted to RL replay. PyTorch batching, neural architecture,
terminal labels, and training are separate later stages.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_9N_STATUS=FAIL\nRC=354\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"; return 354
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_9N_STATUS=FAIL\nRC=355\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 355
    fi
    chmod 750 "$project/scripts/diagnostics/smoke_policy_value_input_encoder.py" >>"$log_file" 2>&1 || true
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
        printf 'STAGE_9N_STATUS=FAIL\nRC=356\nTEST_RC=%s\nREASON=POLICY_VALUE_INPUT_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 356
    fi
    printf 'STAGE_9N_STATUS=PASS\nRC=0\nPROJECT=%s\nPYTHON=%s\nNUMPY_POLICY_VALUE_INPUT_READY=true\nBINDER_L50_FEATURE_CONTRACT_READY=true\nTARGET_ANCHOR_K33_FEATURE_CONTRACT_READY=true\nCROSS_INTERFACE_COORDINATE_FRAME_READY=true\nSTATE_ACTION_MASK_L20_READY=true\nVARIABLE_LENGTH_VALID_MASK_READY=true\nPYTORCH_ADAPTER_PENDING=true\nPOLICY_VALUE_NETWORK_PENDING=true\nTRAINING_LABELS_PRESENT=false\nRL_EXPERIENCE_ELIGIBLE=false\nPRODUCTION_RL_TRAINING_ELIGIBLE=false\nTEST_RC=0\nLOG=%s\n' "$project" "$python_bin" "$log_file"
}

main "$@"
