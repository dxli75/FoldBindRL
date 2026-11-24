from __future__ import annotations

import hashlib
import json
from pathlib import Path


class CycleTrainingTransactionError(RuntimeError):
    pass


def _load(path: Path) -> dict:
    return json.loads(path.read_text())


def _sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def qualify(
    *,
    cycle_id: str,
    checkpoint_sha256: str,
    cycle_state_path: Path,
    training_authority_path: Path,
    tensor_result_path: Path,
) -> dict:
    state = _load(cycle_state_path)
    if state.get("contract") != "generation4-five-wave-plus-rl-cycle-state-v1":
        raise CycleTrainingTransactionError("cycle state contract differs")
    if state.get("cycle_id") != cycle_id:
        raise CycleTrainingTransactionError("cycle identity differs")
    if state.get("checkpoint_sha256") != checkpoint_sha256:
        raise CycleTrainingTransactionError("cycle checkpoint differs")
    if sorted(int(x) for x in state.get("completed_cycle_waves", [])) != [0, 1, 2, 3, 4]:
        raise CycleTrainingTransactionError("five cycle waves are not complete")
    if state.get("training_completed"):
        raise CycleTrainingTransactionError("cycle training already committed")

    authority = _load(training_authority_path)
    if authority.get("status") != "PASS" or authority.get("cycle_id") != cycle_id:
        raise CycleTrainingTransactionError("cycle training authority differs")
    if int(authority.get("completed_cycle_wave_index", -1)) != 4:
        raise CycleTrainingTransactionError("training authority is not complete through wave4")
    if not authority.get("records"):
        raise CycleTrainingTransactionError("training authority has no records")
    if abs(float(authority.get("sample_weight_sum", 0.0)) - 1.0) > 1e-10:
        raise CycleTrainingTransactionError("sequence-balanced weights do not sum to one")

    tensors = _load(tensor_result_path)
    if tensors.get("status") != "PASS" or not tensors.get("normalized_weighted_trainer_ready"):
        raise CycleTrainingTransactionError("dynamic tensor authority is not ready")
    tensor_authority = Path(tensors["tensor_authority"])
    tensor_archive = Path(tensors["tensor_archive"])
    if _sha(tensor_authority) != tensors["tensor_authority_sha256"]:
        raise CycleTrainingTransactionError("tensor authority content differs")
    if _sha(tensor_archive) != tensors["tensor_archive_sha256"]:
        raise CycleTrainingTransactionError("tensor archive content differs")

    return {
        "contract": "generation4-checkpoint-scoped-cycle-training-transaction-qualification-v1",
        "status": "PASS",
        "cycle_id": cycle_id,
        "parent_checkpoint_sha256": checkpoint_sha256,
        "completed_cycle_waves": [0, 1, 2, 3, 4],
        "training_authority": str(training_authority_path),
        "training_authority_sha256": _sha(training_authority_path),
        "training_record_count": len(authority["records"]),
        "unique_sequence_count": int(authority["unique_sequence_count"]),
        "tensor_result": str(tensor_result_path),
        "tensor_authority": str(tensor_authority),
        "tensor_authority_sha256": tensors["tensor_authority_sha256"],
        "tensor_archive": str(tensor_archive),
        "tensor_archive_sha256": tensors["tensor_archive_sha256"],
        "legacy_r70_manifest_allowed": False,
        "global_wave5_gate_allowed": False,
        "training_exactly_once_required": True,
        "validation_required_before_promotion": True,
        "atomic_promotion_required": True,
    }
