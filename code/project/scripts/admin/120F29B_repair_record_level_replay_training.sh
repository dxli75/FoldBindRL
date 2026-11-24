#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F29B"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BACKUP_ROOT="$PROJECT/backups/stage${STAGE}/${STAMP}"
LOG="/tmp/a_x/${STAGE}_record_level_replay_training.log"
REPORT="/tmp/a_x/${STAGE}_record_level_replay_training.json"

AUTHORITY="$PROJECT/src/foldbindrl/training/policy_action_mask_authority.py"
MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
EXECUTOR="$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
PROMOTION="$PROJECT/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py"
TEST_AUTH="$PROJECT/tests/unit/training/test_policy_action_mask_authority.py"
TEST_RECORD="$PROJECT/tests/unit/training/test_record_level_replay_training.py"

EXPECTED_AUTHORITY_SHA="8c0f731a868916057367a5e15faf480cd018ac8c4e591cfc826b0c0e285fc623"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
EXPECTED_EXECUTOR_SHA="45319c230ad3851c0230cb58e9a681c9c699000893ed35ba0765c48f747d9516"
EXPECTED_TRAINER_SHA="2716de83052262903c9fe7d5b661151cc941176a2df6b88e706e2c3ffdff3c1c"
EXPECTED_PROMOTION_SHA="7ef0a10c03ae78c2af083c6eae22c8f0d1735f1d12a650b04de4f7a733448512"
EXPECTED_TEST_AUTH_SHA="aaed2de4452090338e8a5caf327a585ad8a670252ebbdc0072d5582e20edccd2"

REPLAY="$PROJECT/cache/cumulative_mcts_rl_replay_datasets/8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44.json"
CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
VERIFIED="$PROJECT/cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"
ROOTS="$PROJECT/cache/packing_bound_seed_roots/30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93.json"
FEATURES="$PROJECT/cache/packing_policy_features/5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9.json"
FIELD="$PROJECT/cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"
SCAFFOLD_ROOT="${SCAFFOLD_ROOT:-$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds}"

WAVE="$PROJECT/cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json"
BACKUP_COMMIT="$PROJECT/cache/interleaved_native_terminal_backup_commits/adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c.json"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json"
CHECKPOINT="$PROJECT/checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt"

mkdir -p /tmp/a_x
: > "$LOG"

sha_of() { sha256sum "$1" | awk '{print $1}'; }

fail() {
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REASON=$1"
    echo "BACKUP_ROOT=$BACKUP_ROOT"
    echo "LOG=$LOG"
    exit 1
}

require_sha() {
    local path="$1"
    local expected="$2"
    [ -f "$path" ] || fail "MISSING_FILE:$path"
    local observed
    observed="$(sha_of "$path")"
    [ "$observed" = "$expected" ] || fail "BASELINE_SHA_MISMATCH:$path:$observed"
}

rollback() {
    set +e
    if [ -d "$BACKUP_ROOT" ]; then
        [ -f "$BACKUP_ROOT/scripts/run/train_mcts_policy_value_gpu3.py" ] && \
            cp -p "$BACKUP_ROOT/scripts/run/train_mcts_policy_value_gpu3.py" "$TRAINER"
        [ -f "$BACKUP_ROOT/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py" ] && \
            cp -p "$BACKUP_ROOT/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py" "$PROMOTION"
        if [ -f "$BACKUP_ROOT/TEST_RECORD_ABSENT" ]; then
            rm -f "$TEST_RECORD"
        elif [ -f "$BACKUP_ROOT/tests/unit/training/test_record_level_replay_training.py" ]; then
            cp -p "$BACKUP_ROOT/tests/unit/training/test_record_level_replay_training.py" "$TEST_RECORD"
        fi
    fi
    echo "ROLLBACK_COMPLETE=true" | tee -a "$LOG"
}

trap 'rc=$?; if [ "$rc" -ne 0 ]; then rollback; fi' EXIT

cd "$PROJECT" || fail "PROJECT_NOT_FOUND"

require_sha "$AUTHORITY" "$EXPECTED_AUTHORITY_SHA"
require_sha "$MODEL" "$EXPECTED_MODEL_SHA"
require_sha "$EXECUTOR" "$EXPECTED_EXECUTOR_SHA"
require_sha "$TRAINER" "$EXPECTED_TRAINER_SHA"
require_sha "$PROMOTION" "$EXPECTED_PROMOTION_SHA"
require_sha "$TEST_AUTH" "$EXPECTED_TEST_AUTH_SHA"

for path in "$REPLAY" "$CONTEXT" "$VERIFIED" "$ROOTS" "$FEATURES" "$FIELD" \
            "$WAVE" "$BACKUP_COMMIT" "$LEDGER" "$CHECKPOINT"; do
    [ -f "$path" ] || fail "MISSING_AUTHORITY_OR_INPUT:$path"
done
[ -d "$SCAFFOLD_ROOT" ] || fail "SCAFFOLD_ROOT_NOT_FOUND:$SCAFFOLD_ROOT"

mkdir -p \
    "$BACKUP_ROOT/scripts/run" \
    "$BACKUP_ROOT/scripts/diagnostics" \
    "$BACKUP_ROOT/tests/unit/training"

cp -p "$TRAINER" "$BACKUP_ROOT/scripts/run/train_mcts_policy_value_gpu3.py"
cp -p "$PROMOTION" "$BACKUP_ROOT/scripts/diagnostics/audit_promote_mcts_policy_value_checkpoint.py"
if [ -f "$TEST_RECORD" ]; then
    cp -p "$TEST_RECORD" "$BACKUP_ROOT/tests/unit/training/test_record_level_replay_training.py"
else
    : > "$BACKUP_ROOT/TEST_RECORD_ABSENT"
fi

PYTHONPATH="$PROJECT/src" "$PYTHON" - "$TRAINER" "$PROMOTION" <<'PY' >>"$LOG" 2>&1
from pathlib import Path
import sys

trainer_path = Path(sys.argv[1])
promotion_path = Path(sys.argv[2])

def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected one anchor, observed {count}")
    return text.replace(old, new, 1)

text = trainer_path.read_text()

text = replace_once(
    text,
    '''from foldbindrl.training.policy_action_mask_authority import (
    adapt_samples_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
)
''',
    '''from foldbindrl.training.policy_action_mask_authority import (
    RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    adapt_sample_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
)
''',
    "trainer imports",
)

text = replace_once(
    text,
    'AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"\n\n\n',
    '''AMINO_ACID_ORDER = "ACDEFGHIKLMNPQRSTVWY"


def _record_sample(row, sample_by_root):
    root_id = str(row["root_id"])
    sample = sample_by_root.get(root_id)
    if sample is None:
        raise MCTSJointTrainingError(
            f"replay root lacks reconstructed tensor: {root_id}"
        )
    semantics = replay_record_policy_action_mask_semantics(row)
    return adapt_sample_for_policy_action_mask_semantics(sample, semantics)


def _record_samples(rows, sample_by_root):
    return [_record_sample(row, sample_by_root) for row in rows]


def _record_semantics_counts(records):
    counts = {}
    for row in records:
        semantics = replay_record_policy_action_mask_semantics(row)
        counts[semantics] = counts.get(semantics, 0) + 1
    return dict(sorted(counts.items()))


''',
    "trainer helpers",
)

old_inner = '[sample_by_root[str(value["root_id"])] for value in batch_rows]'
if text.count(old_inner) != 2:
    raise RuntimeError(
        f"trainer batch sample anchor expected 2, observed {text.count(old_inner)}"
    )
text = text.replace(old_inner, '_record_samples(batch_rows, sample_by_root)')

text = replace_once(
    text,
    '''        samples = adapt_samples_for_policy_action_mask_semantics(
            samples, policy_action_mask_semantics,
        )
''',
    '',
    "trainer dataset-wide adapter removal",
)

text = replace_once(
    text,
    '''                raise MCTSJointTrainingError("replay record and reconstructed tensor identity differ")
        train_rows = [value for value in records if value["split"] == "TRAIN"]
''',
    '''                raise MCTSJointTrainingError("replay record and reconstructed tensor identity differ")
            adapted = _record_sample(row, sample_by_root)
            if adapted.packing_feature_fingerprint != sample.packing_feature_fingerprint:
                raise MCTSJointTrainingError(
                    "record proposal view changed packing feature fingerprint"
                )
            if len(adapted.policy_action_view_fingerprint) != 64:
                raise MCTSJointTrainingError(
                    "record proposal view lacks content fingerprint"
                )
        record_semantics_counts = _record_semantics_counts(records)
        train_rows = [value for value in records if value["split"] == "TRAIN"]
''',
    "trainer per-record audit",
)

text = replace_once(
    text,
    '''            "policy_action_mask_semantics": policy_action_mask_semantics,
            "parent_checkpoint_sha256": parent_path.stem,
''',
    '''            "policy_action_mask_semantics": policy_action_mask_semantics,
            "policy_action_view_contract": RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
            "record_policy_action_mask_semantics_counts": record_semantics_counts,
            "parent_checkpoint_sha256": parent_path.stem,
''',
    "trainer metadata",
)

trainer_path.write_text(text)

text = promotion_path.read_text()

text = replace_once(
    text,
    '''from foldbindrl.training.policy_action_mask_authority import (
    adapt_samples_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
)
''',
    '''from foldbindrl.training.policy_action_mask_authority import (
    RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    adapt_sample_for_policy_action_mask_semantics,
    adapt_samples_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
)
''',
    "promotion imports",
)

text = replace_once(
    text,
    'def _targets(rows, output, device):\n',
    '''def _audit_sample(row, sample_by_root, *, record_level):
    root_id = str(row["root_id"])
    sample = sample_by_root.get(root_id)
    if sample is None:
        raise CheckpointPromotionError(
            f"audit replay root lacks reconstructed tensor: {root_id}"
        )
    if not record_level:
        return sample
    semantics = replay_record_policy_action_mask_semantics(row)
    return adapt_sample_for_policy_action_mask_semantics(sample, semantics)


def _audit_samples(rows, sample_by_root, *, record_level):
    return [
        _audit_sample(row, sample_by_root, record_level=record_level)
        for row in rows
    ]


def _targets(rows, output, device):
''',
    "promotion helpers",
)

text = replace_once(
    text,
    'def _metrics(model, rows, sample_by_root, batch_size, device, policy_weight, value_weight):\n',
    '''def _metrics(
    model, rows, sample_by_root, batch_size, device, policy_weight, value_weight,
    *, record_level,
):
''',
    "promotion metrics signature",
)

text = replace_once(
    text,
    '''[
                sample_by_root[str(value["root_id"])] for value in batch_rows
            ]''',
    '''(
                _audit_samples(
                    batch_rows, sample_by_root, record_level=record_level,
                )
            )''',
    "promotion metrics sample list",
)

text = replace_once(
    text,
    '''        samples = adapt_samples_for_policy_action_mask_semantics(
            samples, policy_action_mask_semantics,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        records = dataset["records"]
''',
    '''        record_level = (
            internal.get("policy_action_view_contract")
            == RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT
        )
        if not record_level:
            samples = adapt_samples_for_policy_action_mask_semantics(
                samples, policy_action_mask_semantics,
            )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        records = dataset["records"]
''',
    "promotion legacy compatibility branch",
)

text = replace_once(
    text,
    '''                raise CheckpointPromotionError("audit tensor and replay identity differ")
        device = torch.device("cuda:0")
''',
    '''                raise CheckpointPromotionError("audit tensor and replay identity differ")
            if record_level:
                adapted = _audit_sample(
                    row, sample_by_root, record_level=True,
                )
                if adapted.packing_feature_fingerprint != sample.packing_feature_fingerprint:
                    raise CheckpointPromotionError(
                        "record-level audit view changed packing evidence identity"
                    )
                if len(adapted.policy_action_view_fingerprint) != 64:
                    raise CheckpointPromotionError(
                        "record-level audit view lacks content fingerprint"
                    )
        device = torch.device("cuda:0")
''',
    "promotion per-record audit",
)

text = replace_once(
    text,
    '''        reproduced_initial = _metrics(
            parent_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight,
        )
        reproduced_final = _metrics(
            candidate_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight,
        )
''',
    '''        reproduced_initial = _metrics(
            parent_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight, record_level=record_level,
        )
        reproduced_final = _metrics(
            candidate_model, validation, sample_by_root, batch_size, device,
            policy_weight, value_weight, record_level=record_level,
        )
''',
    "promotion metrics calls",
)

text = replace_once(
    text,
    '''[
            sample_by_root[str(value["root_id"])] for value in audit_rows
        ]''',
    '''(
            _audit_samples(
                audit_rows, sample_by_root, record_level=record_level,
            )
        )''',
    "promotion audit batch",
)

promotion_path.write_text(text)
PY

cat > "$TEST_RECORD" <<'PY'
from dataclasses import dataclass
from types import SimpleNamespace

import numpy as np

from foldbindrl.training.policy_action_mask_authority import (
    ON_DEMAND_RUNTIME_PACKING,
    PRECOMPUTED_PACKING_MASK,
    RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    adapt_sample_for_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
)


@dataclass(frozen=True)
class _Sample:
    base: object
    packing_action_mask: np.ndarray
    packing_feature_fingerprint: str = "packing-feature"
    proposal_action_mask: np.ndarray | None = None
    packing_features_current: bool = True
    policy_action_view_fingerprint: str = ""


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
        input_fingerprint="input",
    )
    return _Sample(
        base=SimpleNamespace(root_id="root", encoded=encoded),
        packing_action_mask=packing,
    )


def test_mixed_replay_records_keep_individual_action_domains():
    sample = _sample()
    pre_row = {
        "root_id": "root",
        "policy_action_mask_semantics": PRECOMPUTED_PACKING_MASK,
    }
    on_row = {
        "root_id": "root",
        "policy_action_mask_semantics": ON_DEMAND_RUNTIME_PACKING,
    }
    pre = adapt_sample_for_policy_action_mask_semantics(
        sample, replay_record_policy_action_mask_semantics(pre_row),
    )
    ond = adapt_sample_for_policy_action_mask_semantics(
        sample, replay_record_policy_action_mask_semantics(on_row),
    )
    assert int(pre.proposal_action_mask.sum()) == 1
    assert int(ond.proposal_action_mask.sum()) == 3
    np.testing.assert_array_equal(pre.packing_action_mask, sample.packing_action_mask)
    np.testing.assert_array_equal(ond.packing_action_mask, sample.packing_action_mask)
    assert pre.packing_feature_fingerprint == sample.packing_feature_fingerprint
    assert ond.packing_feature_fingerprint == sample.packing_feature_fingerprint
    assert pre.policy_action_view_fingerprint != ond.policy_action_view_fingerprint
    assert RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT == "record-level-policy-action-view-v1"
PY

PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile \
    "$TRAINER" "$PROMOTION" "$TEST_RECORD" >>"$LOG" 2>&1

PYTHONPATH="$PROJECT/src" "$PYTHON" -m pytest -q \
    "$TEST_AUTH" \
    "$TEST_RECORD" \
    "$PROJECT/tests/unit/model/test_on_demand_packing_feature_semantics.py" \
    "$PROJECT/tests/unit/model/test_packing_aware_policy_value.py" \
    "$PROJECT/tests/unit/mcts/test_on_demand_puct_wiring.py" \
    >>"$LOG" 2>&1

echo "UNIT_TESTS=PASS" >>"$LOG"

PYTHONPATH="$PROJECT/src" "$PYTHON" - \
    "$REPLAY" "$CONTEXT" "$VERIFIED" "$ROOTS" "$FEATURES" "$FIELD" \
    "$SCAFFOLD_ROOT" "$REPORT" <<'PY' >>"$LOG" 2>&1
import json
from collections import Counter
from pathlib import Path
import sys

import numpy as np

from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.training.policy_action_mask_authority import (
    RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    adapt_sample_for_policy_action_mask_semantics,
    replay_dataset_policy_action_mask_semantics,
    replay_record_policy_action_mask_semantics,
)

replay_path = Path(sys.argv[1])
context_path = Path(sys.argv[2])
verified_path = Path(sys.argv[3])
roots_path = Path(sys.argv[4])
features_path = Path(sys.argv[5])
field_path = Path(sys.argv[6])
scaffold_root = Path(sys.argv[7])
report_path = Path(sys.argv[8])

dataset = json.loads(replay_path.read_text())
records = dataset.get("records")
if not isinstance(records, list) or not records:
    raise RuntimeError("real cumulative replay has no records")

samples = load_real_packing_policy_value_samples(
    context_artifact=context_path,
    verified_context_artifact=verified_path,
    packing_seed_root_artifact=roots_path,
    packing_feature_artifact=features_path,
    field_artifact=field_path,
    scaffold_root=scaffold_root,
)
sample_by_root = {str(value.base.root_id): value for value in samples}
if len(sample_by_root) != len(samples):
    raise RuntimeError("real sample root identity collision")

semantics_counts = Counter()
invalid_target_action_count = 0
packing_mask_mutation_count = 0
packing_fingerprint_mutation_count = 0
missing_view_fingerprint_count = 0

for row in records:
    root_id = str(row["root_id"])
    sample = sample_by_root.get(root_id)
    if sample is None:
        raise RuntimeError(f"replay root missing reconstructed sample: {root_id}")
    if row["input_fingerprint"] != sample.base.encoded.input_fingerprint:
        raise RuntimeError("record input fingerprint differs")
    if row["packing_feature_fingerprint"] != sample.packing_feature_fingerprint:
        raise RuntimeError("record packing feature fingerprint differs")

    semantics = replay_record_policy_action_mask_semantics(row)
    semantics_counts[semantics] += 1
    adapted = adapt_sample_for_policy_action_mask_semantics(sample, semantics)

    if not np.array_equal(adapted.packing_action_mask, sample.packing_action_mask):
        packing_mask_mutation_count += 1
    if adapted.packing_feature_fingerprint != sample.packing_feature_fingerprint:
        packing_fingerprint_mutation_count += 1
    if len(str(adapted.policy_action_view_fingerprint)) != 64:
        missing_view_fingerprint_count += 1

    effective = (
        np.asarray(adapted.base.encoded.state_action_mask, dtype=np.bool_)
        & np.asarray(adapted.proposal_action_mask, dtype=np.bool_)
        & np.asarray(adapted.base.encoded.binder_valid_mask, dtype=np.bool_)[:, None]
    )
    for action in row["policy_target"]:
        position = int(action["position"])
        amino_acid_index = int(action["amino_acid_index"])
        probability = float(action["visit_probability"])
        if probability > 0.0 and not bool(effective[position, amino_acid_index]):
            invalid_target_action_count += 1

if invalid_target_action_count:
    raise RuntimeError(
        f"record-level action domain masks {invalid_target_action_count} supervised actions"
    )
if packing_mask_mutation_count or packing_fingerprint_mutation_count:
    raise RuntimeError("record-level proposal views mutate packing evidence identity")
if missing_view_fingerprint_count:
    raise RuntimeError("record-level proposal view lacks content identity")

report = {
    "contract": "stage120F29B-record-level-replay-training-audit-v1",
    "status": "PASS",
    "source_replay_sha256": replay_path.stem,
    "replay_record_count": len(records),
    "dataset_semantics_summary": replay_dataset_policy_action_mask_semantics(dataset),
    "policy_action_view_contract": RECORD_LEVEL_POLICY_ACTION_VIEW_CONTRACT,
    "record_semantics_counts": dict(sorted(semantics_counts.items())),
    "invalid_policy_target_action_count": invalid_target_action_count,
    "packing_action_mask_mutation_count": packing_mask_mutation_count,
    "packing_feature_fingerprint_mutation_count": packing_fingerprint_mutation_count,
    "missing_policy_action_view_fingerprint_count": missing_view_fingerprint_count,
    "training_started": False,
    "gpu_used": False,
}
report_path.write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")
print(json.dumps(report, sort_keys=True))
PY

"$PYTHON" - "$REPORT" <<'PY' >>"$LOG" 2>&1
import json
import sys
from pathlib import Path

value = json.loads(Path(sys.argv[1]).read_text())
if value.get("status") != "PASS":
    raise SystemExit("F29B_REAL_REPLAY_AUDIT_NOT_PASS")
if int(value.get("invalid_policy_target_action_count", -1)) != 0:
    raise SystemExit("F29B_POLICY_TARGET_DOMAIN_MISMATCH")
counts = value.get("record_semantics_counts", {})
if counts.get("PRECOMPUTED_PACKING_MASK_INTERSECTION") != 98:
    raise SystemExit("F29B_PRECOMPUTED_RECORD_COUNT_CHANGED")
if counts.get("ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS") != 2:
    raise SystemExit("F29B_ON_DEMAND_RECORD_COUNT_CHANGED")
PY

if [ -f "$PROJECT/scripts/run/train_mcts_policy_value_gpu3_retry.py" ]; then
    if grep -qE 'adapt_samples_for_policy_action_mask_semantics|replay_dataset_policy_action_mask_semantics' \
        "$PROJECT/scripts/run/train_mcts_policy_value_gpu3_retry.py"; then
        fail "RETRY_TRAINER_CONTAINS_INDEPENDENT_STALE_ACTION_DOMAIN_LOGIC"
    fi
fi

[ "$(sha_of "$MODEL")" = "$EXPECTED_MODEL_SHA" ] || fail "F29A_MODEL_SOURCE_CHANGED"
[ "$(sha_of "$EXECUTOR")" = "$EXPECTED_EXECUTOR_SHA" ] || fail "F29A_EXECUTOR_SOURCE_CHANGED"
[ "$(sha_of "$AUTHORITY")" = "$EXPECTED_AUTHORITY_SHA" ] || fail "F29A_AUTHORITY_SOURCE_CHANGED"

[ "$(sha_of "$WAVE")" = "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99" ] \
    || fail "WAVE2_AUTHORITY_CHANGED"
[ "$(sha_of "$BACKUP_COMMIT")" = "adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c" ] \
    || fail "F27_BACKUP_AUTHORITY_CHANGED"
[ "$(sha_of "$LEDGER")" = "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d" ] \
    || fail "TERMINAL_LEDGER_CHANGED"
[ "$(sha_of "$CHECKPOINT")" = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a" ] \
    || fail "GEN3_CHECKPOINT_CHANGED"

TRAINER_SHA="$(sha_of "$TRAINER")"
PROMOTION_SHA="$(sha_of "$PROMOTION")"
TEST_RECORD_SHA="$(sha_of "$TEST_RECORD")"

trap - EXIT

echo "STAGE_${STAGE}_STATUS=PASS"
echo "CLASSIFICATION=RECORD_LEVEL_REPLAY_ACTION_DOMAIN_TRAINING_AND_AUDIT_READY"
echo "MIXED_REPLAY_DATASET_LEVEL_PROMOTION_REMOVED_FROM_TRAINING=true"
echo "PRECOMPUTED_RECORD_COUNT=98"
echo "ON_DEMAND_RECORD_COUNT=2"
echo "INVALID_POLICY_TARGET_ACTION_COUNT=0"
echo "PACKING_EVIDENCE_IDENTITY_PRESERVED=true"
echo "POLICY_ACTION_VIEW_FINGERPRINT_READY=true"
echo "LEGACY_PROMOTION_AUDIT_COMPATIBILITY_PRESERVED=true"
echo "TRAINING_STARTED=false"
echo "GPU_USED=false"
echo "GEN3_CHECKPOINT_UNCHANGED=true"
echo "OLD_WAVE_RESUME_ALLOWED=false"
echo "TRAINER_SHA256=$TRAINER_SHA"
echo "PROMOTION_AUDIT_SHA256=$PROMOTION_SHA"
echo "TEST_RECORD_SHA256=$TEST_RECORD_SHA"
echo "BACKUP_ROOT=$BACKUP_ROOT"
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo "NEXT=120F30_INTERNAL_NODE_AND_PROVIDER_EVIDENCE_PERSISTENCE_CONTRACT"
