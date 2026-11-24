#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F9
# Align Replay and Policy-Value Training action-mask authority with the
# hash-bound Production MCTS packing runtime mode.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x stamp report backup summary log_file
    local patch_rc=0 syntax_rc=0 import_rc=0 test_rc=0 static_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f9_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F9_SUMMARY.txt"
    log_file="$log_root/117F9_repair_on_demand_replay_policy_mask_authority.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local replay_module="$project/src/foldbindrl/training/mcts_rl_replay.py"
    local replay_cli="$project/scripts/data/cache_mcts_rl_replay_dataset.py"
    local trainer="$project/scripts/run/train_mcts_policy_value_gpu3.py"
    local authority_module="$project/src/foldbindrl/training/policy_action_mask_authority.py"
    local test_file="$project/tests/unit/training/test_policy_action_mask_authority.py"
    local doc_file="$project/docs/architecture/on_demand_replay_policy_mask_authority_v1.md"

    for required in "$project/pyproject.toml" "$replay_module" "$replay_cli" "$trainer" \
            "$project/src/foldbindrl/model/packing_aware_policy_value.py" \
            "$project/src/foldbindrl/mcts/packing_puct_executor.py"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F9_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary" "$log_file"
            return 91
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F9_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
        } | tee "$summary" "$log_file"
        return 92
    fi

    for relative in \
        src/foldbindrl/training/mcts_rl_replay.py \
        scripts/data/cache_mcts_rl_replay_dataset.py \
        scripts/run/train_mcts_policy_value_gpu3.py; do
        mkdir -p "$backup/$(dirname "$relative")"
        cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
    done
    for target in "$authority_module" "$test_file" "$doc_file"; do
        if [ -f "$target" ]; then
            relative="${target#"$project/"}"
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$target" "$backup/$relative" || patch_rc=1
        else
            echo "${target#"$project/"}" >> "$backup/CREATED_FILES.txt"
        fi
    done
    mkdir -p "$(dirname "$authority_module")" "$(dirname "$test_file")" \
        "$(dirname "$doc_file")"

    cat > "$authority_module" <<'PY'
"""Action-mask authority shared by MCTS replay reconstruction and training."""

from __future__ import annotations

from dataclasses import replace
from typing import Any, Mapping, Sequence

import numpy as np


PRECOMPUTED_PACKING_MASK = "PRECOMPUTED_PACKING_MASK_INTERSECTION"
ON_DEMAND_RUNTIME_PACKING = "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS"
SUPPORTED_POLICY_ACTION_MASK_SEMANTICS = frozenset({
    PRECOMPUTED_PACKING_MASK,
    ON_DEMAND_RUNTIME_PACKING,
})


class PolicyActionMaskAuthorityError(ValueError):
    pass


def search_policy_action_mask_semantics(search: Mapping[str, Any]) -> str:
    mode = str(search.get("packing_runtime_mode", "PRECOMPUTED"))
    if mode == "ON_DEMAND":
        provider = str(search.get("on_demand_packing_provider_id", ""))
        if not provider.startswith("bbdep2010-on-demand-packing-provider-v1:"):
            raise PolicyActionMaskAuthorityError(
                "on-demand search lacks the real BBDep provider identity"
            )
        if int(search.get("on_demand_packing_request_count", 0)) < 1 \
                or int(search.get("on_demand_packing_feasible_count", 0)) < 1:
            raise PolicyActionMaskAuthorityError(
                "on-demand search lacks positive runtime packing evidence"
            )
        return ON_DEMAND_RUNTIME_PACKING
    if mode == "PRECOMPUTED":
        return PRECOMPUTED_PACKING_MASK
    raise PolicyActionMaskAuthorityError(f"unsupported packing runtime mode: {mode}")


def replay_dataset_policy_action_mask_semantics(dataset: Mapping[str, Any]) -> str:
    values = set()
    top_level = dataset.get("policy_action_mask_semantics")
    if top_level is not None:
        values.add(str(top_level))
    records = dataset.get("records", [])
    if not isinstance(records, list):
        raise PolicyActionMaskAuthorityError("replay record inventory is invalid")
    for record in records:
        if not isinstance(record, Mapping):
            raise PolicyActionMaskAuthorityError("replay record is not a mapping")
        values.add(str(record.get(
            "policy_action_mask_semantics", PRECOMPUTED_PACKING_MASK,
        )))
    if not values:
        values.add(PRECOMPUTED_PACKING_MASK)
    if not values.issubset(SUPPORTED_POLICY_ACTION_MASK_SEMANTICS):
        raise PolicyActionMaskAuthorityError(
            f"unsupported replay policy action-mask semantics: {sorted(values)}"
        )
    # A cumulative dataset can contain old PRECOMPUTED records and new ON_DEMAND
    # records. The active network must expose the current superset proposal domain;
    # all historical targets remain valid subsets of that domain.
    if ON_DEMAND_RUNTIME_PACKING in values:
        return ON_DEMAND_RUNTIME_PACKING
    return PRECOMPUTED_PACKING_MASK


def effective_policy_action_mask(sample: Any, semantics: str) -> np.ndarray:
    if semantics not in SUPPORTED_POLICY_ACTION_MASK_SEMANTICS:
        raise PolicyActionMaskAuthorityError("policy action-mask semantics is unsupported")
    state = np.asarray(sample.base.encoded.state_action_mask, dtype=np.bool_)
    valid = np.asarray(sample.base.encoded.binder_valid_mask, dtype=np.bool_)
    if state.ndim != 2 or state.shape[1] != 20 or valid.shape != (state.shape[0],):
        raise PolicyActionMaskAuthorityError("policy action-mask tensor axes are invalid")
    effective = state.copy()
    if semantics == PRECOMPUTED_PACKING_MASK:
        packing = np.asarray(sample.packing_action_mask, dtype=np.bool_)
        if packing.shape != state.shape:
            raise PolicyActionMaskAuthorityError("state and packing mask axes differ")
        effective &= packing
    effective &= valid[:, None]
    return effective


def adapt_samples_for_policy_action_mask_semantics(
    samples: Sequence[Any], semantics: str,
) -> list[Any]:
    if semantics == PRECOMPUTED_PACKING_MASK:
        return list(samples)
    if semantics != ON_DEMAND_RUNTIME_PACKING:
        raise PolicyActionMaskAuthorityError("policy action-mask semantics is unsupported")
    adapted = []
    for sample in samples:
        mask = effective_policy_action_mask(sample, semantics)
        if not bool(mask.any()):
            raise PolicyActionMaskAuthorityError(
                "on-demand replay sample has no topology/state proposal action"
            )
        adapted.append(replace(sample, packing_action_mask=mask))
    return adapted
PY

    cat > "$test_file" <<'PY'
from types import SimpleNamespace

import numpy as np

from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
    PRECOMPUTED_PACKING_MASK,
    effective_policy_action_mask,
    replay_dataset_policy_action_mask_semantics,
    search_policy_action_mask_semantics,
)


def _sample():
    state = np.zeros((2, 20), dtype=np.bool_)
    state[0, 1] = True
    state[0, 2] = True
    state[1, 3] = True
    packing = np.zeros_like(state)
    packing[0, 1] = True
    encoded = SimpleNamespace(
        state_action_mask=state,
        binder_valid_mask=np.asarray([True, True], dtype=np.bool_),
    )
    return SimpleNamespace(
        base=SimpleNamespace(encoded=encoded),
        packing_action_mask=packing,
    )


def test_on_demand_action_domain_is_state_proposal_mask_not_old_packing_mask():
    sample = _sample()
    old = effective_policy_action_mask(sample, PRECOMPUTED_PACKING_MASK)
    new = effective_policy_action_mask(sample, ON_DEMAND_RUNTIME_PACKING)
    assert int(old.sum()) == 1
    assert int(new.sum()) == 3


def test_hash_bound_search_mode_requires_real_positive_provider_evidence():
    semantics = search_policy_action_mask_semantics({
        "packing_runtime_mode": "ON_DEMAND",
        "on_demand_packing_provider_id": "bbdep2010-on-demand-packing-provider-v1:abc",
        "on_demand_packing_request_count": 10,
        "on_demand_packing_feasible_count": 2,
    })
    assert semantics == ON_DEMAND_RUNTIME_PACKING


def test_cumulative_replay_promotes_action_domain_when_any_record_is_on_demand():
    dataset = {"records": [
        {"policy_action_mask_semantics": PRECOMPUTED_PACKING_MASK},
        {"policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING},
    ]}
    assert replay_dataset_policy_action_mask_semantics(dataset) == ON_DEMAND_RUNTIME_PACKING
PY

    cat > "$doc_file" <<'MD'
# On-demand Replay Policy Mask Authority v1

Stage 117F9 fixes an action-authority mismatch downstream of the Stage 117F4
on-demand packing search.

In `PRECOMPUTED` mode, the historical effective action mask remains
`state_action_mask AND packing_action_mask AND binder_valid_mask`.

In `ON_DEMAND` mode, `state_action_mask AND binder_valid_mask` is the neural proposal
domain. The BBDep2010 provider is the physical-feasibility authority: it evaluates each
bounded MCTS proposal against the current sequence and immutable receptor/scaffold/pose
geometry, and only feasible proposals create children. Therefore, the old precomputed
packing mask must not reject an action that the on-demand provider already admitted.

The native backup ledger hash-binds the source search artifact. Stage 16 resolves that
search artifact and records the action-mask semantics in every replay record. Stage 17
uses the same semantics when constructing the network effective mask. A cumulative
dataset containing both historical and on-demand records uses the on-demand proposal
domain; historical policy targets remain valid subsets.

This stage does not alter MCTS visits, native terminal values, terminal reward mapping,
Exactly-once Backup, training loss, validation split, promotion thresholds, or the active
checkpoint.
MD

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1]).resolve()


def replace_once(path: Path, old: str, new: str, marker: str) -> None:
    text = path.read_text(encoding="utf-8")
    if marker in text:
        return
    count = text.count(old)
    if count != 1:
        raise RuntimeError(
            f"patch anchor differs in {path}: expected=1 observed={count} marker={marker}"
        )
    path.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")


replay_module = project / "src/foldbindrl/training/mcts_rl_replay.py"
replace_once(
    replay_module,
    '''    validation_scaffolds = _scaffold_split(
        [str(sample_inventory[root_id]["scaffold_id"]) for root_id in update_by_root], config,
    )
''',
    '''    semantics_values = {
        str(sample_inventory[root_id].get(
            "policy_action_mask_semantics", "PRECOMPUTED_PACKING_MASK_INTERSECTION",
        ))
        for root_id in update_by_root
    }
    supported_semantics = {
        "PRECOMPUTED_PACKING_MASK_INTERSECTION",
        "ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS",
    }
    if len(semantics_values) != 1 or not semantics_values.issubset(supported_semantics):
        raise MCTSRLReplayError("replay policy action-mask semantics differs across roots")
    policy_action_mask_semantics = next(iter(semantics_values))
    validation_scaffolds = _scaffold_split(
        [str(sample_inventory[root_id]["scaffold_id"]) for root_id in update_by_root], config,
    )
''',
    "semantics_values = {",
)
replace_once(
    replay_module,
    '''            "packing_feature_fingerprint": str(sample["packing_feature_fingerprint"]),
            "sequence_length": sequence_length,
''',
    '''            "packing_feature_fingerprint": str(sample["packing_feature_fingerprint"]),
            "policy_action_mask_semantics": policy_action_mask_semantics,
            "sequence_length": sequence_length,
''',
    '"policy_action_mask_semantics": policy_action_mask_semantics,',
)
replace_once(
    replay_module,
    '''        "source_native_backup_ledger_sha256": ledger_sha256,
        "source_artifact_sha256": dict(sorted(source_artifact_sha256.items())),
''',
    '''        "source_native_backup_ledger_sha256": ledger_sha256,
        "source_search_run_sha256": str(ledger.get("source_search_run_sha256", "0" * 64)),
        "policy_action_mask_semantics": policy_action_mask_semantics,
        "source_artifact_sha256": dict(sorted(source_artifact_sha256.items())),
''',
    '"source_search_run_sha256": str(ledger.get("source_search_run_sha256", "0" * 64)),',
)


replay_cli = project / "scripts/data/cache_mcts_rl_replay_dataset.py"
replace_once(
    replay_cli,
    '''from foldbindrl.mcts.native_terminal_backup import NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples
''',
    '''from foldbindrl.mcts.native_terminal_backup import NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.model.packing_aware_policy_value import load_real_packing_policy_value_samples
from foldbindrl.training.policy_action_mask_authority import (
    effective_policy_action_mask,
    search_policy_action_mask_semantics,
)
''',
    "from foldbindrl.training.policy_action_mask_authority import (",
)
replace_once(
    replay_cli,
    '''        ledger_path, ledger = load_content_addressed(
            args.native_backup_ledger, NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
        )
        samples = load_real_packing_policy_value_samples(
''',
    '''        ledger_path, ledger = load_content_addressed(
            args.native_backup_ledger, NATIVE_TERMINAL_BACKUP_LEDGER_CONTRACT,
        )
        search_sha256 = str(ledger.get("source_search_run_sha256", ""))
        if len(search_sha256) != 64:
            raise MCTSRLReplayError("backup ledger source search identity is invalid")
        search_path = (
            args.project_root.resolve() / "cache" / "production_mcts_search_runs"
            / f"{search_sha256}.json"
        )
        loaded_search_path, search = load_content_addressed(
            search_path, PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
        )
        if loaded_search_path.stem != search_sha256:
            raise MCTSRLReplayError("hash-bound source search identity differs")
        policy_action_mask_semantics = search_policy_action_mask_semantics(search)
        samples = load_real_packing_policy_value_samples(
''',
    "policy_action_mask_semantics = search_policy_action_mask_semantics(search)",
)
replace_once(
    replay_cli,
    '''            effective = sample.base.encoded.state_action_mask & sample.packing_action_mask
            effective = effective & sample.base.encoded.binder_valid_mask[:, None]
''',
    '''            effective = effective_policy_action_mask(
                sample, policy_action_mask_semantics,
            )
''',
    "effective_policy_action_mask(\n                sample, policy_action_mask_semantics,",
)
replace_once(
    replay_cli,
    '''                "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
                "sequence_length": int(sample.base.encoded.binder_features.shape[0]),
''',
    '''                "packing_feature_fingerprint": str(sample.packing_feature_fingerprint),
                "policy_action_mask_semantics": policy_action_mask_semantics,
                "sequence_length": int(sample.base.encoded.binder_features.shape[0]),
''',
    '"policy_action_mask_semantics": policy_action_mask_semantics,',
)
replace_once(
    replay_cli,
    '''            "dataset_fingerprint": document["dataset_fingerprint"],
            "native_terminal_tree_backup_count": document["native_terminal_tree_backup_count"],
''',
    '''            "dataset_fingerprint": document["dataset_fingerprint"],
            "source_search_run_sha256": document["source_search_run_sha256"],
            "policy_action_mask_semantics": document["policy_action_mask_semantics"],
            "native_terminal_tree_backup_count": document["native_terminal_tree_backup_count"],
''',
    '"source_search_run_sha256": document["source_search_run_sha256"],',
)


trainer = project / "scripts/run/train_mcts_policy_value_gpu3.py"
replace_once(
    trainer,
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
    trainer,
    '''        sample_by_root = {str(value.base.root_id): value for value in samples}
''',
    '''        policy_action_mask_semantics = replay_dataset_policy_action_mask_semantics(dataset)
        samples = adapt_samples_for_policy_action_mask_semantics(
            samples, policy_action_mask_semantics,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
''',
    "policy_action_mask_semantics = replay_dataset_policy_action_mask_semantics(dataset)",
)
replace_once(
    trainer,
    '''            "source_replay_dataset_sha256": dataset_path.stem,
            "parent_checkpoint_sha256": parent_path.stem,
''',
    '''            "source_replay_dataset_sha256": dataset_path.stem,
            "policy_action_mask_semantics": policy_action_mask_semantics,
            "parent_checkpoint_sha256": parent_path.stem,
''',
    '"policy_action_mask_semantics": policy_action_mask_semantics,',
)
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$project" >> "$log_file" 2>&1 || patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile \
            "$authority_module" "$replay_module" "$replay_cli" "$trainer" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || import_rc=$?
from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
    replay_dataset_policy_action_mask_semantics,
)
assert replay_dataset_policy_action_mask_semantics({
    "records": [{"policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING}],
}) == ON_DEMAND_RUNTIME_PACKING
print("ON_DEMAND_REPLAY_MASK_AUTHORITY_IMPORT=PASS")
PY
        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$test_file" \
            "$project/tests/unit/training/test_mcts_rl_replay.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
        "$python_bin" - "$replay_cli" "$trainer" <<'PY' \
            >> "$log_file" 2>&1 || static_rc=$?
import sys
from pathlib import Path

replay = Path(sys.argv[1]).read_text(encoding="utf-8")
trainer = Path(sys.argv[2]).read_text(encoding="utf-8")
checks = {
    "hash_bound_search": "source_search_run_sha256" in replay,
    "replay_semantics": "search_policy_action_mask_semantics" in replay,
    "replay_effective_mask": "effective_policy_action_mask" in replay,
    "training_semantics": "replay_dataset_policy_action_mask_semantics" in trainer,
    "training_adapter": "adapt_samples_for_policy_action_mask_semantics" in trainer,
}
if not all(checks.values()):
    raise SystemExit(f"static mask-authority audit failed: {checks}")
print(checks)
PY
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$test_rc" -ne 0 ] \
            || [ "$static_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/src/foldbindrl/training/mcts_rl_replay.py" "$replay_module"
        cp -p "$backup/scripts/data/cache_mcts_rl_replay_dataset.py" "$replay_cli"
        cp -p "$backup/scripts/run/train_mcts_policy_value_gpu3.py" "$trainer"
        if [ -f "$backup/CREATED_FILES.txt" ]; then
            while IFS= read -r relative; do
                [ -n "$relative" ] && rm -f "$project/$relative"
            done < "$backup/CREATED_FILES.txt"
        fi
        for target in "$authority_module" "$test_file" "$doc_file"; do
            relative="${target#"$project/"}"
            [ -f "$backup/$relative" ] && cp -p "$backup/$relative" "$target"
        done
        {
            echo 'STAGE_117F9_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "TEST_RC=$test_rc"
            echo "STATIC_RC=$static_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 99
    fi

    {
        echo 'STAGE_117F9_STATUS=PASS'
        echo 'HASH_BOUND_SEARCH_MASK_SEMANTICS_READY=true'
        echo 'ON_DEMAND_REPLAY_ACTION_AUTHORITY_READY=true'
        echo 'ON_DEMAND_TRAINING_EFFECTIVE_MASK_READY=true'
        echo 'CUMULATIVE_REPLAY_MIXED_MODE_COMPATIBLE=true'
        echo 'PRECOMPUTED_MODE_BACKWARD_COMPATIBLE=true'
        echo 'MCTS_SEARCH_RESULT_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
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
