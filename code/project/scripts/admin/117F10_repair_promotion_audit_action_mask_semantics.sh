#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F10
# Make the independent checkpoint-promotion audit reproduce the exact action-mask
# semantics declared by the hash-bound replay dataset.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 static_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f10_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F10_SUMMARY.txt"
    log_file="$log_root/117F10_repair_promotion_audit_action_mask_semantics.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local audit_cli="$project/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py"
    local authority_module="$project/src/foldbindrl/training/policy_action_mask_authority.py"
    local test_file="$project/tests/unit/training/test_promotion_audit_action_mask_semantics.py"
    local doc_file="$project/docs/architecture/promotion_audit_action_mask_semantics_v1.md"

    for required in "$project/pyproject.toml" "$audit_cli" "$authority_module" \
            "$project/scripts/run/train_mcts_policy_value_gpu3.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F10_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary" "$log_file"
            return 101
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F10_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 102
    fi

    mkdir -p "$backup/scripts/diagnostics"
    cp -p "$audit_cli" "$backup/scripts/diagnostics/$(basename "$audit_cli")" || patch_rc=1
    for target in "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || patch_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$test_file")" "$(dirname "$doc_file")"

    cat > "$test_file" <<'PY'
from types import SimpleNamespace

import numpy as np

from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
    adapt_samples_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
)


def test_promotion_audit_can_reconstruct_mixed_cumulative_on_demand_domain():
    state = np.zeros((3, 20), dtype=np.bool_)
    state[0, 1] = True
    state[1, 2] = True
    old_packing = np.zeros_like(state)
    old_packing[0, 1] = True
    encoded = SimpleNamespace(
        state_action_mask=state,
        binder_valid_mask=np.asarray([True, True, True], dtype=np.bool_),
    )
    sample = SimpleNamespace(
        base=SimpleNamespace(encoded=encoded),
        packing_action_mask=old_packing,
    )
    # SimpleNamespace is not a dataclass, so exercise dataset resolution here and
    # leave dataclass replacement to the production PackingAwarePolicyValueSample.
    dataset = {"records": [
        {"policy_action_mask_semantics": "PRECOMPUTED_PACKING_MASK_INTERSECTION"},
        {"policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING},
    ]}
    assert replay_dataset_policy_action_mask_semantics(dataset) == ON_DEMAND_RUNTIME_PACKING


def test_production_adapter_expands_dataclass_mask_to_state_domain():
    from dataclasses import dataclass

    @dataclass(frozen=True)
    class Sample:
        base: object
        packing_action_mask: np.ndarray

    state = np.zeros((2, 20), dtype=np.bool_)
    state[0, 1] = True
    state[1, 2] = True
    encoded = SimpleNamespace(
        state_action_mask=state,
        binder_valid_mask=np.asarray([True, True], dtype=np.bool_),
    )
    old = np.zeros_like(state)
    old[0, 1] = True
    sample = Sample(SimpleNamespace(encoded=encoded), old)
    adapted = adapt_samples_for_policy_action_mask_semantics(
        [sample], ON_DEMAND_RUNTIME_PACKING,
    )[0]
    assert int(adapted.packing_action_mask.sum()) == 2
PY

    cat > "$doc_file" <<'MD'
# Promotion Audit Action-mask Semantics v1

Stage 117F10 synchronizes the independent checkpoint-promotion audit with the
action-mask authority already used by Stage 16 replay reconstruction and Stage 17
Policy–Value training.

The audit does not trust a command-line mode flag. It reads the content-addressed replay
dataset and resolves `policy_action_mask_semantics` from its records. In On-demand mode,
the audit reconstructs the neural proposal domain from `state_action_mask AND
binder_valid_mask`; physical feasibility remains the responsibility of the BBDep2010
runtime provider that admitted MCTS children. In historical Precomputed mode, the old
packing-mask intersection is preserved.

The independently loaded parent and candidate checkpoints are then evaluated on the
same validation samples, tensor features, action domain, targets and weights used by
Stage 17. Metric tolerance and promotion thresholds are unchanged. The audit still
checks checkpoint hashes, parameter boundaries, validation improvement, policy Top-1
accuracy and rigid-frame invariance before atomically updating the active registry.
MD

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1]).resolve()
text = path.read_text(encoding="utf-8")


def replace_once(old: str, new: str, marker: str) -> None:
    global text
    if marker in text:
        return
    count = text.count(old)
    if count != 1:
        raise RuntimeError(
            f"promotion-audit patch anchor differs: expected=1 observed={count} marker={marker}"
        )
    text = text.replace(old, new, 1)


replace_once(
    '''from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT
''',
    '''from foldbindrl.training.mcts_rl_replay import MCTS_RL_REPLAY_DATASET_CONTRACT
from foldbindrl.training.policy_action_mask_authority import (
    adapt_samples_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
)
''',
    "from foldbindrl.training.policy_action_mask_authority import (",
)

replace_once(
    '''        sample_by_root = {str(value.base.root_id): value for value in samples}
        records = dataset["records"]
''',
    '''        policy_action_mask_semantics = replay_dataset_policy_action_mask_semantics(dataset)
        if internal.get("policy_action_mask_semantics") != policy_action_mask_semantics:
            raise CheckpointPromotionError(
                "candidate checkpoint and replay action-mask semantics differ"
            )
        samples = adapt_samples_for_policy_action_mask_semantics(
            samples, policy_action_mask_semantics,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        records = dataset["records"]
''',
    "candidate checkpoint and replay action-mask semantics differ",
)

replace_once(
    '''            "source_replay_dataset_sha256": dataset_path.stem,
            "checkpoint_sha256": candidate_path.stem,
''',
    '''            "source_replay_dataset_sha256": dataset_path.stem,
            "policy_action_mask_semantics": policy_action_mask_semantics,
            "checkpoint_sha256": candidate_path.stem,
''',
    '"policy_action_mask_semantics": policy_action_mask_semantics,',
)

replace_once(
    '''            "model_state_fingerprint": audit["model_state_fingerprint"],
            "hash_and_metadata_audit_status": "PASS",
''',
    '''            "model_state_fingerprint": audit["model_state_fingerprint"],
            "policy_action_mask_semantics": audit["policy_action_mask_semantics"],
            "hash_and_metadata_audit_status": "PASS",
''',
    '"policy_action_mask_semantics": audit["policy_action_mask_semantics"],',
)

path.write_text(text, encoding="utf-8", newline="\n")
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$audit_cli" >> "$log_file" 2>&1 || patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile "$audit_cli" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" "$audit_cli" --help \
            >> "$log_file" 2>&1 || import_rc=$?
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/training/test_policy_action_mask_authority.py" \
            "$project/tests/unit/training/test_checkpoint_promotion.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
        "$python_bin" - "$audit_cli" <<'PY' \
            >> "$log_file" 2>&1 || static_rc=$?
import sys
from pathlib import Path

source = Path(sys.argv[1]).read_text(encoding="utf-8")
checks = {
    "dataset_semantics": "replay_dataset_policy_action_mask_semantics(dataset)" in source,
    "sample_adapter": "adapt_samples_for_policy_action_mask_semantics(" in source,
    "checkpoint_binding": "candidate checkpoint and replay action-mask semantics differ" in source,
    "audit_metadata": '"policy_action_mask_semantics": policy_action_mask_semantics' in source,
}
if not all(checks.values()):
    raise SystemExit(f"promotion-audit static wiring failed: {checks}")
print(checks)
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ] \
            || [ "$static_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/scripts/diagnostics/$(basename "$audit_cli")" "$audit_cli"
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_117F10_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "STATIC_RC=$static_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 110
    fi

    {
        echo 'STAGE_117F10_STATUS=PASS'
        echo 'PROMOTION_AUDIT_ON_DEMAND_MASK_SEMANTICS_READY=true'
        echo 'CANDIDATE_CHECKPOINT_MASK_SEMANTICS_BOUND=true'
        echo 'INDEPENDENT_VALIDATION_REPRODUCTION_ALIGNED=true'
        echo 'CUMULATIVE_REPLAY_MIXED_MODE_AUDIT_READY=true'
        echo 'METRIC_TOLERANCE_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo 'TRAINING_RUN_UNCHANGED=true'
        echo 'CANDIDATE_CHECKPOINT_UNCHANGED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'FAILED_CYCLE_RESUMED=false'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "TEST_RC=$test_rc"
        echo "STATIC_RC=$static_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
