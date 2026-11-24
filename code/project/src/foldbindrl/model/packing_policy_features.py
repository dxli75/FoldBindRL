"""Packing-aware dynamic action/state features for policy-value inference."""

from __future__ import annotations

import hashlib
import json
import math
import os
from collections import Counter
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Mapping, Sequence

import numpy as np

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.context.rotamer_verified import VERIFIED_CONTEXT_CONTRACT
from foldbindrl.model.policy_value_input import AMINO_ACID_ORDER
from foldbindrl.seed.packing_bound import PACKING_SEED_CONTRACT


PACKING_POLICY_FEATURE_CONTRACT = "packing-policy-value-feature-collection-v1"
ACTION_FEATURE_NAMES = (
    "viable_support_fraction",
    "terminal_support_fraction",
    "best_supporting_score_normalized",
    "maximum_supported_packed_position_fraction",
)
STATE_FEATURE_NAMES = (
    "viable_packing_fraction",
    "terminal_compatible_fraction",
    "normalized_log_viable_count",
    "best_viable_score_normalized",
    "maximum_viable_packed_position_fraction",
    "committed_position_fraction",
    "terminal_packing_ready",
)


class PackingPolicyFeatureError(ValueError):
    pass


def _fingerprint(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _array_digest(value: np.ndarray) -> str:
    contiguous = np.ascontiguousarray(value)
    header = canonical({"dtype": contiguous.dtype.str, "shape": list(contiguous.shape)})
    return hashlib.sha256(header + contiguous.tobytes(order="C")).hexdigest()


def _load_content_addressed(
    source: str | Path, expected_contract: str,
) -> tuple[Path, Mapping[str, Any]]:
    path = Path(source).resolve()
    if not path.is_file() or len(path.stem) != 64 or sha256_file(path) != path.stem:
        raise PackingPolicyFeatureError("artifact is absent or not content addressed")
    try:
        document = json.loads(path.read_bytes())
    except json.JSONDecodeError as error:
        raise PackingPolicyFeatureError("artifact is not valid JSON") from error
    if document.get("contract") != expected_contract:
        raise PackingPolicyFeatureError("artifact contract is unsupported")
    return path, document


def _assignment_map(alternative: Mapping[str, Any], length: int) -> dict[int, str]:
    result: dict[int, str] = {}
    assignments = alternative.get("assignments")
    if not isinstance(assignments, list) or not assignments:
        raise PackingPolicyFeatureError("packing alternative contains no assignments")
    for assignment in assignments:
        position = int(assignment["residue_index_zero_based"])
        amino_acid = str(assignment["amino_acid"])
        if position < 0 or position >= length or amino_acid not in AMINO_ACID_ORDER:
            raise PackingPolicyFeatureError("packing assignment is outside the sequence contract")
        if position in result:
            raise PackingPolicyFeatureError("packing alternative assigns one position twice")
        result[position] = amino_acid
    return result


@dataclass(frozen=True, slots=True)
class PackingPolicyFeatures:
    packing_action_mask: np.ndarray
    packing_action_features: np.ndarray
    packing_state_features: np.ndarray
    terminal_compatible_packing_fingerprints: tuple[str, ...]
    feature_fingerprint: str

    def shape_document(self) -> dict[str, list[int]]:
        return {
            "packing_action_mask": list(self.packing_action_mask.shape),
            "packing_action_features": list(self.packing_action_features.shape),
            "packing_state_features": list(self.packing_state_features.shape),
        }


class PackingPolicyFeatureEncoder:
    contract = "packing-policy-value-dynamic-features-v1"
    action_feature_dimension = len(ACTION_FEATURE_NAMES)
    state_feature_dimension = len(STATE_FEATURE_NAMES)

    def encode(
        self,
        *,
        context: Mapping[str, Any],
        sequence: str,
        viable_packing_fingerprints: Sequence[str],
        rotamer_assignments: Sequence[Sequence[Any]] = (),
    ) -> PackingPolicyFeatures:
        length = int(context["sequence_length"])
        if len(sequence) != length or any(value not in AMINO_ACID_ORDER for value in sequence):
            raise PackingPolicyFeatureError("packing feature sequence is invalid")
        alternatives_value = context.get("packing_alternatives")
        if not isinstance(alternatives_value, list) or not alternatives_value:
            raise PackingPolicyFeatureError("verified context contains no packing alternatives")
        alternatives: dict[str, Mapping[str, Any]] = {}
        assignments_by_fingerprint: dict[str, dict[int, str]] = {}
        scores = []
        for alternative in alternatives_value:
            fingerprint = str(alternative["packing_fingerprint"])
            if fingerprint in alternatives:
                raise PackingPolicyFeatureError("packing fingerprints are not unique")
            score = float(alternative["packing_score"])
            if not math.isfinite(score):
                raise PackingPolicyFeatureError("packing score is non-finite")
            alternatives[fingerprint] = alternative
            assignments_by_fingerprint[fingerprint] = _assignment_map(alternative, length)
            scores.append(score)
        viable = tuple(sorted(str(value) for value in viable_packing_fingerprints))
        if not viable or len(set(viable)) != len(viable) or any(
            value not in alternatives for value in viable
        ):
            raise PackingPolicyFeatureError("dynamic viable packing inventory is invalid")
        committed: dict[int, str] = {}
        for value in rotamer_assignments:
            if len(value) != 2:
                raise PackingPolicyFeatureError("rotamer assignment must contain position and amino acid")
            position, amino_acid = int(value[0]), str(value[1])
            if position < 0 or position >= length or amino_acid not in AMINO_ACID_ORDER:
                raise PackingPolicyFeatureError("rotamer assignment is invalid")
            if position in committed and committed[position] != amino_acid:
                raise PackingPolicyFeatureError("rotamer assignments conflict")
            committed[position] = amino_acid
        for position, amino_acid in committed.items():
            if sequence[position] != amino_acid:
                raise PackingPolicyFeatureError("sequence and committed rotamer assignment differ")
        minimum_score, maximum_score = min(scores), max(scores)

        def normalized_score(value: float) -> float:
            if maximum_score == minimum_score:
                return 1.0
            return (value - minimum_score) / (maximum_score - minimum_score)

        terminal_compatible = tuple(sorted(
            fingerprint for fingerprint in viable
            if all(
                sequence[position] == amino_acid
                for position, amino_acid in assignments_by_fingerprint[fingerprint].items()
            )
        ))
        action_mask = np.zeros((length, len(AMINO_ACID_ORDER)), dtype=np.bool_)
        action_features = np.zeros(
            (length, len(AMINO_ACID_ORDER), self.action_feature_dimension), dtype=np.float32,
        )
        viable_count = len(viable)
        for position in range(length):
            for column, amino_acid in enumerate(AMINO_ACID_ORDER):
                supporting = tuple(
                    fingerprint for fingerprint in viable
                    if assignments_by_fingerprint[fingerprint].get(position) == amino_acid
                )
                if not supporting:
                    continue
                action_mask[position, column] = True
                trial = sequence[:position] + amino_acid + sequence[position + 1:]
                terminal_support = tuple(
                    fingerprint for fingerprint in supporting
                    if all(
                        trial[index] == expected
                        for index, expected in assignments_by_fingerprint[fingerprint].items()
                    )
                )
                action_features[position, column] = np.asarray((
                    len(supporting) / viable_count,
                    len(terminal_support) / viable_count,
                    max(normalized_score(float(alternatives[value]["packing_score"])) for value in supporting),
                    max(int(alternatives[value]["packed_position_count"]) for value in supporting) / length,
                ), dtype=np.float32)
        viable_scores = [normalized_score(float(alternatives[value]["packing_score"])) for value in viable]
        viable_coverage = [
            int(alternatives[value]["packed_position_count"]) / length for value in viable
        ]
        state_features = np.asarray((
            viable_count / len(alternatives),
            len(terminal_compatible) / viable_count,
            math.log1p(viable_count) / math.log1p(len(alternatives)),
            max(viable_scores),
            max(viable_coverage),
            len(committed) / length,
            float(bool(terminal_compatible)),
        ), dtype=np.float32)
        arrays = {
            "packing_action_mask": action_mask,
            "packing_action_features": action_features,
            "packing_state_features": state_features,
        }
        identity = {
            "contract": self.contract,
            "context_id": context["context_id"],
            "sequence": sequence,
            "viable_packing_fingerprints": list(viable),
            "rotamer_assignments": [list(value) for value in sorted(committed.items())],
            "terminal_compatible_packing_fingerprints": list(terminal_compatible),
            "feature_schema": self.schema_document(),
            "array_digests": {name: _array_digest(value) for name, value in arrays.items()},
        }
        return PackingPolicyFeatures(
            **arrays,
            terminal_compatible_packing_fingerprints=terminal_compatible,
            feature_fingerprint=_fingerprint(identity),
        )

    @classmethod
    def schema_document(cls) -> dict[str, Any]:
        return {
            "contract": cls.contract,
            "amino_acid_order": AMINO_ACID_ORDER,
            "packing_action_mask_shape": "Lx20",
            "packing_action_feature_shape": f"Lx20x{cls.action_feature_dimension}",
            "packing_action_feature_names": list(ACTION_FEATURE_NAMES),
            "packing_state_feature_shape": str(cls.state_feature_dimension),
            "packing_state_feature_names": list(STATE_FEATURE_NAMES),
            "mask_semantics": "AT_LEAST_ONE_CURRENTLY_VIABLE_PACKING_EXPLICITLY_SUPPORTS_ACTION",
            "terminal_support_semantics": "FULL_SEQUENCE_MATCHES_COMPLETE_PACKING_AFTER_ACTION",
        }


class PackingPolicyFeatureCollectionBuilder:
    def build(
        self,
        *,
        verified_contexts: Mapping[str, Any],
        verified_context_sha256: str,
        seed_roots: Mapping[str, Any],
        seed_root_sha256: str,
    ) -> dict[str, Any]:
        if verified_contexts.get("contract") != VERIFIED_CONTEXT_CONTRACT:
            raise PackingPolicyFeatureError("unsupported verified-context contract")
        if seed_roots.get("contract") != PACKING_SEED_CONTRACT:
            raise PackingPolicyFeatureError("unsupported packing-seed contract")
        if seed_roots.get("verified_context_artifact_sha256") != verified_context_sha256:
            raise PackingPolicyFeatureError("packing roots do not bind supplied verified contexts")
        if seed_roots.get("target_id") != verified_contexts.get("target_id"):
            raise PackingPolicyFeatureError("packing roots and contexts target IDs differ")
        if seed_roots.get("mcts_seed_root_upgrade_status") != "COMPLETE" \
                or seed_roots.get("packing_terminal_consistency_gate_ready") is not True:
            raise PackingPolicyFeatureError("packing roots have not passed the Stage 10T gates")
        contexts = verified_contexts.get("contexts")
        roots = seed_roots.get("roots")
        if not isinstance(contexts, list) or not contexts or not isinstance(roots, list) or not roots:
            raise PackingPolicyFeatureError("verified contexts or packing roots are empty")
        context_by_id = {str(value["context_id"]): value for value in contexts}
        if len(context_by_id) != len(contexts):
            raise PackingPolicyFeatureError("verified context IDs are not unique")
        encoder = PackingPolicyFeatureEncoder()
        records = []
        total_supported_actions = 0
        terminal_ready_count = 0
        support_counts = []
        roots_per_context = Counter()
        for root in sorted(roots, key=lambda value: str(value["root_id"])):
            context_id = str(root["context_id"])
            context = context_by_id.get(context_id)
            if context is None:
                raise PackingPolicyFeatureError("packing root refers to an unknown verified context")
            state = root.get("initial_mcts_state")
            if not isinstance(state, Mapping) or state.get("context_id") != context_id:
                raise PackingPolicyFeatureError("packing root initial state is invalid")
            encoded = encoder.encode(
                context=context,
                sequence=str(state["sequence"]),
                viable_packing_fingerprints=state["viable_packing_fingerprints"],
                rotamer_assignments=state.get("rotamer_assignments", []),
            )
            supported_actions = int(encoded.packing_action_mask.sum())
            terminal_ready = bool(encoded.terminal_compatible_packing_fingerprints)
            if not supported_actions or not terminal_ready:
                raise PackingPolicyFeatureError(
                    "packing-bound seed lacks dynamic actions or terminal-compatible support"
                )
            record_core = {
                "root_id": root["root_id"],
                "context_id": context_id,
                "scaffold_id": root["scaffold_id"],
                "pose_id": root["pose_id"],
                "sequence_length": len(str(state["sequence"])),
                "sequence": state["sequence"],
                "viable_packing_fingerprints": list(state["viable_packing_fingerprints"]),
                "rotamer_assignments": list(state.get("rotamer_assignments", [])),
                "terminal_compatible_packing_fingerprints": list(
                    encoded.terminal_compatible_packing_fingerprints
                ),
                "packing_supported_action_count": supported_actions,
                "packing_action_mask": encoded.packing_action_mask.tolist(),
                "packing_action_features": np.round(
                    encoded.packing_action_features, decimals=8,
                ).tolist(),
                "packing_state_features": np.round(
                    encoded.packing_state_features, decimals=8,
                ).tolist(),
                "dynamic_feature_fingerprint": encoded.feature_fingerprint,
            }
            records.append({**record_core, "record_fingerprint": _fingerprint(record_core)})
            total_supported_actions += supported_actions
            terminal_ready_count += int(terminal_ready)
            support_counts.append(supported_actions)
            roots_per_context[context_id] += 1
        if len({value["root_id"] for value in records}) != len(records):
            raise PackingPolicyFeatureError("packing feature root IDs are not unique")
        core = {
            "contract": PACKING_POLICY_FEATURE_CONTRACT,
            "target_id": verified_contexts["target_id"],
            "verified_context_artifact_sha256": verified_context_sha256,
            "verified_context_collection_fingerprint": verified_contexts["collection_fingerprint"],
            "packing_seed_root_artifact_sha256": seed_root_sha256,
            "packing_seed_root_collection_fingerprint": seed_roots["collection_fingerprint"],
            "feature_schema": encoder.schema_document(),
            "root_count": len(records),
            "context_count": len(roots_per_context),
            "scaffold_count": len({value["scaffold_id"] for value in records}),
            "total_packing_supported_action_count": total_supported_actions,
            "terminal_ready_root_count": terminal_ready_count,
            "packing_supported_action_count_minimum": min(support_counts),
            "packing_supported_action_count_maximum": max(support_counts),
            "records": records,
            "policy_value_packing_feature_status": "COMPLETE",
            "packing_feature_network_fusion_status": "PENDING",
            "production_terminal_evaluator_status": "PENDING",
            "production_mcts_eligible": False,
            "production_rl_training_eligible": False,
            "rl_experience_eligible": False,
        }
        return {**core, "collection_fingerprint": _fingerprint(core)}


class PackingPolicyFeatureStore:
    def __init__(self, project_root: str | Path) -> None:
        self.root = Path(project_root).resolve() / "cache" / "packing_policy_features"

    def write(self, document: Mapping[str, Any]) -> tuple[Path, str]:
        if document.get("contract") != PACKING_POLICY_FEATURE_CONTRACT:
            raise PackingPolicyFeatureError("unsupported packing policy feature contract")
        payload = canonical(document)
        artifact_sha = hashlib.sha256(payload).hexdigest()
        self.root.mkdir(parents=True, exist_ok=True)
        path = self.root / f"{artifact_sha}.json"
        if path.exists():
            if path.read_bytes() != payload:
                raise PackingPolicyFeatureError("content-addressed feature cache collision")
        else:
            temporary = path.with_suffix(path.suffix + f".tmp.{os.getpid()}")
            temporary.write_bytes(payload)
            os.replace(temporary, path)
        if sha256_file(path) != artifact_sha:
            raise PackingPolicyFeatureError("packing feature round-trip digest mismatch")
        return path, artifact_sha


def load_inputs(
    verified_context_artifact: str | Path, packing_seed_root_artifact: str | Path,
) -> tuple[Path, Mapping[str, Any], Path, Mapping[str, Any]]:
    context_path, contexts = _load_content_addressed(
        verified_context_artifact, VERIFIED_CONTEXT_CONTRACT,
    )
    root_path, roots = _load_content_addressed(
        packing_seed_root_artifact, PACKING_SEED_CONTRACT,
    )
    return context_path, contexts, root_path, roots
