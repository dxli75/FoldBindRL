"""Generation-4 mixed-tier root/tree bridge.

This module only converts UNKNOWN_QUERYABLE context records into immutable
root/tree inputs. It does not fabricate rotamers, physical labels, tensors, or
terminal rewards. Actual actions remain conditional on an on-demand receipt.
"""
from __future__ import annotations
from dataclasses import dataclass
from typing import Any, Mapping
import hashlib, json

AA_ORDER = "ACDEFGHIKLMNPQRSTVWY"

def _sha(value: Any) -> str:
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(",", ":")).encode()).hexdigest()

@dataclass(frozen=True)
class MixedTierTreeInputs:
    task: Mapping[str, Any]
    root_record: Mapping[str, Any]
    context_record: Mapping[str, Any]
    geometry_designable_positions: tuple[int, ...]
    queryable_action_mask: tuple[tuple[bool, ...], ...]
    binding_fingerprint: str

def build_unknown_queryable_tree_inputs(record: Mapping[str, Any], *, mutation_budget: int) -> MixedTierTreeInputs:
    if mutation_budget < 1 or record.get("on_demand_packing_required") is not True:
        raise ValueError("queryable record or mutation budget is invalid")
    if record.get("unknown_action_is_negative") is not False or record.get("bounded_negative_is_hard_mask") is not False:
        raise ValueError("soft-negative semantics differ")
    sequence = str(record["initial_sequence"])
    context_id = str(record["context_id"])
    root_id = str(record["portfolio_root_id"])
    mask = tuple(tuple(bool(v) for v in row) for row in record["unknown_queryable_action_mask"])
    if len(mask) != len(sequence) or any(len(row) != len(AA_ORDER) for row in mask):
        raise ValueError("Lx20 queryable mask shape differs")
    positions = tuple(sorted({int(v) for v in record["geometry_designable_positions"]}))
    if not positions or any(v < 0 or v >= len(sequence) for v in positions):
        raise ValueError("geometry position inventory differs")
    if not any(mask[p][a] for p in positions for a in range(len(AA_ORDER))):
        raise ValueError("record contains no queryable action")
    initial_state = {"context_id": context_id, "sequence": sequence, "mutation_history": [],
                     "remaining_budget": int(mutation_budget), "viable_packing_fingerprints": [],
                     "rotamer_assignments": []}
    task = {"task_id": "generation4-queryable-" + root_id, "root_id": root_id,
            "context_id": context_id, "scaffold_id": str(record["scaffold_id"]),
            "pose_id": context_id, "initial_state": initial_state,
            "known_root_value_target": 0.0}
    root = {"root_id": root_id, "parent_sequence": sequence,
            "source_context_id": context_id, "initial_mcts_state": initial_state}
    context = {"context_id": context_id, "source_context_id": context_id,
               "packing_alternatives": [], "queryable_only": True}
    identity = _sha({"root_id": root_id, "context_id": context_id, "sequence": sequence,
                     "positions": positions, "mask": mask})
    return MixedTierTreeInputs(task, root, context, positions, mask, identity)
