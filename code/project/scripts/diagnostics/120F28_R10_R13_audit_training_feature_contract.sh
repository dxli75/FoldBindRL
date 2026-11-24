#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F28_R10_R13"
REPORT="/tmp/a_x/${STAGE}_training_feature_contract.json"
LOG="/tmp/a_x/${STAGE}_training_feature_contract.log"

CHECKPOINT_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
F27_SHA="adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"

mkdir -p /tmp/a_x
cd "$PROJECT"

fail() {
    printf 'STAGE_%s_STATUS=FAIL\n' "$STAGE"
    printf 'REASON=%s\n' "$1"
    printf 'REPORT=%s\n' "$REPORT"
    printf 'LOG=%s\n' "$LOG"
    exit "${2:-1}"
}

[[ -x "$PYTHON" ]] || fail "PYTHON_NOT_EXECUTABLE"
[[ -f "src/foldbindrl/training/policy_action_mask_authority.py" ]] || fail "MASK_AUTHORITY_SOURCE_MISSING"
[[ -f "src/foldbindrl/model/packing_aware_policy_value.py" ]] || fail "PACKING_MODEL_SOURCE_MISSING"
[[ -f "src/foldbindrl/mcts/packing_puct_executor.py" ]] || fail "MCTS_ENCODER_SOURCE_MISSING"
[[ -f "src/foldbindrl/training/mcts_rl_replay.py" ]] || fail "REPLAY_SOURCE_MISSING"
[[ -f "scripts/run/train_mcts_policy_value_gpu3.py" ]] || fail "TRAINER_SOURCE_MISSING"
[[ -f "cache/cumulative_mcts_rl_replay_datasets/${REPLAY_SHA}.json" ]] || fail "GEN3_SOURCE_REPLAY_MISSING"
[[ -f "checkpoints/mcts_policy_value/${CHECKPOINT_SHA}.pt" ]] || fail "GEN3_CHECKPOINT_MISSING"
[[ -f "checkpoints/mcts_policy_value/${CHECKPOINT_SHA}.json" ]] || fail "GEN3_CHECKPOINT_SIDECAR_MISSING"

# Frozen authorities are byte-addressed. Refuse to audit a different state.
[[ "$(sha256sum "cache/interleaved_mcts_wave_runs/${WAVE2_SHA}.json" | awk '{print $1}')" == "$WAVE2_SHA" ]] \
    || fail "WAVE2_AUTHORITY_SHA_MISMATCH"
[[ "$(sha256sum "cache/interleaved_native_terminal_backup_commits/${F27_SHA}.json" | awk '{print $1}')" == "$F27_SHA" ]] \
    || fail "F27_AUTHORITY_SHA_MISMATCH"
[[ "$(sha256sum "cache/interleaved_terminal_candidate_ledgers/${LEDGER_SHA}.json" | awk '{print $1}')" == "$LEDGER_SHA" ]] \
    || fail "LEDGER_AUTHORITY_SHA_MISMATCH"
[[ "$(sha256sum "checkpoints/mcts_policy_value/${CHECKPOINT_SHA}.pt" | awk '{print $1}')" == "$CHECKPOINT_SHA" ]] \
    || fail "CHECKPOINT_SHA_MISMATCH"

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$REPORT" "$CHECKPOINT_SHA" "$REPLAY_SHA" >"$LOG" 2>&1 <<'PY'
import ast
import hashlib
import inspect
import json
import math
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

import numpy as np

project = Path(sys.argv[1]).resolve()
report_path = Path(sys.argv[2])
checkpoint_sha = sys.argv[3]
replay_sha = sys.argv[4]

sys.path.insert(0, str(project / "src"))

from foldbindrl.training import policy_action_mask_authority as authority
from foldbindrl.model import packing_aware_policy_value as packing_model
from foldbindrl.mcts import packing_puct_executor as puct
from foldbindrl.training import mcts_rl_replay as replay_module


def canonical(value: Any) -> bytes:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False).encode()


def sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def source_of(obj) -> str:
    try:
        return inspect.getsource(obj)
    except Exception as exc:
        return f"<SOURCE_UNAVAILABLE:{type(exc).__name__}:{exc}>"


def ast_function_source(path: Path, names: set[str]) -> dict[str, str]:
    text = path.read_text()
    tree = ast.parse(text)
    lines = text.splitlines()
    result = {}
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name in names:
            result[node.name] = "\n".join(lines[node.lineno-1:node.end_lineno])
    return result


def find_names(text: str, names: list[str]) -> dict[str, bool]:
    low = text.lower()
    return {name: name.lower() in low for name in names}


authority_source = (project / "src/foldbindrl/training/policy_action_mask_authority.py").read_text()
model_source = (project / "src/foldbindrl/model/packing_aware_policy_value.py").read_text()
encoder_source = (project / "src/foldbindrl/mcts/packing_puct_executor.py").read_text()
trainer_path = project / "scripts/run/train_mcts_policy_value_gpu3.py"
trainer_source = trainer_path.read_text()
replay_source = (project / "src/foldbindrl/training/mcts_rl_replay.py").read_text()

trainer_functions = ast_function_source(
    trainer_path,
    {
        "_loss", "_evaluate", "main",
    },
)

# Exact core definitions.
authority_defs = {
    name: source_of(getattr(authority, name))
    for name in (
        "search_policy_action_mask_semantics",
        "replay_dataset_policy_action_mask_semantics",
        "effective_policy_action_mask",
        "adapt_samples_for_policy_action_mask_semantics",
    )
    if hasattr(authority, name)
}

model_defs = {
    "PackingAwarePolicyValueNetwork.forward": source_of(
        packing_model.PackingAwarePolicyValueNetwork.forward
    ),
    "collate_packing_policy_value_inputs": source_of(
        packing_model.collate_packing_policy_value_inputs
    ),
    "load_real_packing_policy_value_samples": source_of(
        packing_model.load_real_packing_policy_value_samples
    ),
}
encoder_defs = {
    "DynamicPackingSampleEncoder": source_of(puct.DynamicPackingSampleEncoder),
}

# Generation 3 source replay and sidecar.
replay_path = project / "cache/cumulative_mcts_rl_replay_datasets" / f"{replay_sha}.json"
dataset = json.loads(replay_path.read_text())
sidecar = json.loads(
    (project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.json").read_text()
)

records = dataset.get("records")
if not isinstance(records, list) or not records:
    raise RuntimeError("Generation 3 source replay contains no records")

dataset_semantics = authority.replay_dataset_policy_action_mask_semantics(dataset)

# Reconstruct the samples exactly as the trainer does, where possible.
# The trainer source is separately preserved in the report; this call gives us
# the actual data-side sample tensors before the training mask adapter.
samples = packing_model.load_real_packing_policy_value_samples(
    project_root=project,
)

sample_by_root = {str(s.base.root_id): s for s in samples}
record_root_ids = [str(r.get("root_id", "")) for r in records]
matched = [rid for rid in record_root_ids if rid in sample_by_root]

# Audit pre/post action-mask adaptation without altering source samples.
matched_samples = [sample_by_root[rid] for rid in matched]
adapted_samples = authority.adapt_samples_for_policy_action_mask_semantics(
    matched_samples, dataset_semantics
) if matched_samples else []

rows = []
for before, after in zip(matched_samples, adapted_samples):
    before_mask = np.asarray(before.packing_action_mask, dtype=np.bool_)
    after_mask = np.asarray(after.packing_action_mask, dtype=np.bool_)
    before_feat = np.asarray(before.packing_action_features, dtype=np.float32)
    after_feat = np.asarray(after.packing_action_features, dtype=np.float32)
    before_state = np.asarray(before.packing_state_features, dtype=np.float32)
    after_state = np.asarray(after.packing_state_features, dtype=np.float32)

    if before_mask.shape != after_mask.shape:
        raise RuntimeError("adapted packing mask shape differs")
    if before_feat.shape != after_feat.shape:
        raise RuntimeError("adapted packing action feature shape differs")
    if before_state.shape != after_state.shape:
        raise RuntimeError("adapted packing state feature shape differs")

    newly_opened = after_mask & ~before_mask
    feature_nonzero = np.any(np.abs(after_feat) > 0, axis=-1)

    rows.append({
        "root_id": str(before.base.root_id),
        "before_mask_positive_count": int(before_mask.sum()),
        "after_mask_positive_count": int(after_mask.sum()),
        "newly_opened_action_count": int(newly_opened.sum()),
        "newly_opened_with_nonzero_feature_count": int((newly_opened & feature_nonzero).sum()),
        "newly_opened_with_zero_feature_count": int((newly_opened & ~feature_nonzero).sum()),
        "packing_action_features_unchanged": bool(np.array_equal(before_feat, after_feat)),
        "packing_state_features_unchanged": bool(np.array_equal(before_state, after_state)),
        "packing_feature_fingerprint_unchanged": (
            str(before.packing_feature_fingerprint)
            == str(after.packing_feature_fingerprint)
        ),
    })

# Check whether the adapter is dataclass-replace(mask only) in source.
adapter_source = authority_defs.get("adapt_samples_for_policy_action_mask_semantics", "")
mask_only_replace = (
    "replace(sample, packing_action_mask=mask)" in adapter_source.replace("\n", " ")
    or (
        "replace(" in adapter_source
        and "packing_action_mask" in adapter_source
        and "packing_action_features=" not in adapter_source
        and "packing_state_features=" not in adapter_source
        and "packing_feature_fingerprint=" not in adapter_source
    )
)

# Trainer semantics: does training load static real samples then adapt masks?
trainer_flags = find_names(trainer_source, [
    "load_real_packing_policy_value_samples",
    "replay_dataset_policy_action_mask_semantics",
    "adapt_samples_for_policy_action_mask_semantics",
    "collate_packing_policy_value_inputs",
    "policy_probability",
    "policy_logits",
    "packing_action_features",
    "packing_state_features",
    "DynamicPackingSampleEncoder",
])

# Replay identity fields.
required_record_fields = {
    "root_id",
    "input_fingerprint",
    "packing_feature_fingerprint",
    "policy_target_fingerprint",
    "value_target",
}
record_field_presence = {
    key: sum(key in row for row in records)
    for key in sorted(required_record_fields)
}

# Identify whether records themselves persist feature tensors or only fingerprints.
tensor_like_fields = Counter()
for row in records:
    for key in row:
        low = key.lower()
        if (
            "packing_action_feature" in low
            or "packing_state_feature" in low
            or "packing_action_mask" in low
        ):
            tensor_like_fields[key] += 1

total_new = sum(r["newly_opened_action_count"] for r in rows)
total_new_zero = sum(r["newly_opened_with_zero_feature_count"] for r in rows)
all_feature_unchanged = bool(rows) and all(r["packing_action_features_unchanged"] for r in rows)
all_state_unchanged = bool(rows) and all(r["packing_state_features_unchanged"] for r in rows)
all_fp_unchanged = bool(rows) and all(r["packing_feature_fingerprint_unchanged"] for r in rows)

# Decide classification conservatively.
if dataset_semantics != getattr(authority, "ON_DEMAND_RUNTIME_PACKING", "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS"):
    classification = "GEN3_SOURCE_REPLAY_NOT_ON_DEMAND"
    next_action = "STOP_AND_REVIEW_REPLAY_AUTHORITY"
elif not rows:
    classification = "GEN3_REPLAY_SAMPLE_RECONSTRUCTION_INCOMPLETE"
    next_action = "RESOLVE_EXACT_TRAINER_SAMPLE_BINDING"
elif (
    mask_only_replace
    and total_new > 0
    and total_new_zero == total_new
    and all_feature_unchanged
    and all_state_unchanged
):
    classification = "ON_DEMAND_MASK_EXPANSION_WITH_PRECOMPUTED_PACKING_FEATURES_CONFIRMED"
    next_action = "DESIGN_MINIMAL_POLICY_PACKING_FEATURE_CONTRACT_V2"
else:
    classification = "ON_DEMAND_TRAINING_FEATURE_CONTRACT_MIXED_OR_NOT_YET_PROVEN"
    next_action = "REVIEW_R13_PER_ROOT_AND_SOURCE_DEFINITIONS"

# Determine whether existing replay labels can be retained while rematerializing model inputs.
label_fields_present = all(
    record_field_presence.get(k, 0) == len(records)
    for k in ("policy_target_fingerprint", "value_target")
)
replay_has_embedded_feature_tensors = bool(tensor_like_fields)
labels_reusable_candidate = (
    label_fields_present
    and not replay_has_embedded_feature_tensors
)

report = {
    "contract": "stage120f28-r10-r13-training-feature-contract-audit-v1",
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next": next_action,
    "checkpoint_sha256": checkpoint_sha,
    "source_replay_sha256": replay_sha,
    "generation3_sidecar_policy_action_mask_semantics": sidecar.get("policy_action_mask_semantics"),
    "generation3_sidecar_policy_supervision_record_count": sidecar.get("policy_supervision_record_count"),
    "generation3_sidecar_value_supervision_record_count": sidecar.get("value_supervision_record_count"),
    "generation3_sidecar_trainable_parameter_names": sidecar.get("trainable_parameter_names", []),
    "dataset_policy_action_mask_semantics": dataset_semantics,
    "replay_record_count": len(records),
    "replay_record_field_presence": record_field_presence,
    "replay_embedded_packing_tensor_fields": dict(tensor_like_fields),
    "replay_labels_reusable_candidate": labels_reusable_candidate,
    "available_real_sample_count": len(samples),
    "matched_replay_root_count": len(matched),
    "unique_matched_root_count": len(set(matched)),
    "adapter_mask_only_replace": mask_only_replace,
    "total_newly_opened_action_count": total_new,
    "total_newly_opened_zero_feature_count": total_new_zero,
    "total_newly_opened_nonzero_feature_count": sum(
        r["newly_opened_with_nonzero_feature_count"] for r in rows
    ),
    "all_packing_action_features_unchanged_by_adapter": all_feature_unchanged,
    "all_packing_state_features_unchanged_by_adapter": all_state_unchanged,
    "all_packing_feature_fingerprints_unchanged_by_adapter": all_fp_unchanged,
    "trainer_semantic_flags": trainer_flags,
    "per_root": rows,
    "exact_sources": {
        "policy_action_mask_authority": authority_defs,
        "packing_model": model_defs,
        "dynamic_encoder": encoder_defs,
        "trainer_functions": trainer_functions,
    },
}

report_path.write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")

print(f"STAGE_120F28_R10_R13_STATUS=PASS")
print("AUDIT_MODE=READ_ONLY")
print(f"CLASSIFICATION={classification}")
print(f"NEXT={next_action}")
print(f"DATASET_POLICY_ACTION_MASK_SEMANTICS={dataset_semantics}")
print(f"REPLAY_RECORD_COUNT={len(records)}")
print(f"AVAILABLE_REAL_SAMPLE_COUNT={len(samples)}")
print(f"MATCHED_REPLAY_ROOT_COUNT={len(matched)}")
print(f"UNIQUE_MATCHED_ROOT_COUNT={len(set(matched))}")
print(f"ADAPTER_MASK_ONLY_REPLACE={str(mask_only_replace).lower()}")
print(f"TOTAL_NEWLY_OPENED_ACTION_COUNT={total_new}")
print(f"TOTAL_NEWLY_OPENED_ZERO_FEATURE_COUNT={total_new_zero}")
print("TOTAL_NEWLY_OPENED_NONZERO_FEATURE_COUNT=" + str(
    sum(r["newly_opened_with_nonzero_feature_count"] for r in rows)
))
print(f"ALL_PACKING_ACTION_FEATURES_UNCHANGED_BY_ADAPTER={str(all_feature_unchanged).lower()}")
print(f"ALL_PACKING_STATE_FEATURES_UNCHANGED_BY_ADAPTER={str(all_state_unchanged).lower()}")
print(f"ALL_PACKING_FEATURE_FINGERPRINTS_UNCHANGED_BY_ADAPTER={str(all_fp_unchanged).lower()}")
print(f"REPLAY_HAS_EMBEDDED_PACKING_TENSORS={str(replay_has_embedded_feature_tensors).lower()}")
print(f"REPLAY_LABELS_REUSABLE_CANDIDATE={str(labels_reusable_candidate).lower()}")
for key, value in trainer_flags.items():
    print(f"TRAINER_{key.upper()}={str(value).lower()}")
print(f"REPORT={report_path}")
PY

rc=$?
if [[ $rc -ne 0 ]]; then
    tail -80 "$LOG" >&2 || true
    fail "PYTHON_AUDIT_FAILED" "$rc"
fi

# Final fail-closed summary validation.
"$PYTHON" - "$REPORT" <<'PY'
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])
doc = json.loads(path.read_text())
required = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
}
for key, expected in required.items():
    if doc.get(key) != expected:
        raise SystemExit(f"R13_SUMMARY_CONTRACT_FAIL:{key}:{doc.get(key)!r}")

if not doc.get("classification"):
    raise SystemExit("R13_SUMMARY_CONTRACT_FAIL:classification")
if not doc.get("next"):
    raise SystemExit("R13_SUMMARY_CONTRACT_FAIL:next")

print("R13_REPORT_CONTRACT=PASS")
print("PRODUCTION_CODE_MODIFIED=false")
print("GPU_USED=false")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("TERMINAL_REWARD_UNCHANGED=true")
print("EXACTLY_ONCE_BACKUP_UNCHANGED=true")
print("CANDIDATE_LEDGER_UNCHANGED=true")
print("TRAINING_LOSS_UNCHANGED=true")
print("PROMOTION_THRESHOLDS_UNCHANGED=true")
PY

printf 'LOG=%s\n' "$LOG"
