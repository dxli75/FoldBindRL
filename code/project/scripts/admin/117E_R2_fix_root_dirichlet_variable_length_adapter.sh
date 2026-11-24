#!/usr/bin/env bash
# FoldBindRL_next Stage 117E-R2
# Fix Root Dirichlet Variable-length Batch Shape Adapter

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python
GPU_SEARCH="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
TEST_TARGET="$PROJECT/tests/unit/mcts/test_root_dirichlet_variable_length_adapter.py"
DOC_TARGET="$PROJECT/docs/architecture/root_dirichlet_variable_length_adapter_v1.md"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r2_root_dirichlet_shape_adapter_${STAMP}
BACKUP="$REPORT/backups"
STAGED="$REPORT/staged"

mkdir -p "$REPORT" "$BACKUP" "$STAGED/tests/unit/mcts" "$STAGED/docs/architecture"

STATUS=PASS
PATCH_RC=-1
SYNTAX_RC=-1
IMPORT_RC=-1
STATIC_RC=-1
TEST_RC=-1
ROLLBACK_APPLIED=false

TEST_STAGED="$STAGED/tests/unit/mcts/test_root_dirichlet_variable_length_adapter.py"
DOC_STAGED="$STAGED/docs/architecture/root_dirichlet_variable_length_adapter_v1.md"

for REQUIRED in \
  "$GPU_SEARCH" \
  "$PROJECT/src/foldbindrl/mcts/exploration/root_dirichlet.py" \
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py" \
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
do
  if [ ! -s "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" >> "$REPORT/preflight_errors.txt"
fi

cat > "$TEST_STAGED" <<'PY_TEST'
from __future__ import annotations

import importlib.util
from pathlib import Path
from types import SimpleNamespace

import numpy as np
import pytest

from foldbindrl.mcts.packing_puct_executor import PackingPUCTError


PROJECT = Path(__file__).resolve().parents[3]
RUNNER = PROJECT / "scripts" / "run" / "run_gpu3_packing_puct_search.py"


def _load_runner():
    spec = importlib.util.spec_from_file_location(
        "foldbindrl_test_gpu3_puct_runner",
        RUNNER,
    )
    assert spec is not None
    assert spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def _sample(length: int, invalid_position: int | None = None):
    state = np.ones((length, 20), dtype=bool)
    packing = np.ones((length, 20), dtype=bool)
    binder = np.ones((length,), dtype=bool)
    if invalid_position is not None:
        binder[invalid_position] = False

    return SimpleNamespace(
        base=SimpleNamespace(
            encoded=SimpleNamespace(
                state_action_mask=state,
                binder_valid_mask=binder,
            )
        ),
        packing_action_mask=packing,
    )


def test_adapter_slices_padded_policy_to_real_length():
    runner = _load_runner()
    sample = _sample(58)

    policy = np.zeros((62, 20), dtype=np.float64)
    policy[:58, :] = 1.0
    policy /= policy.sum()

    aligned, mask = runner._align_root_policy_and_effective_mask(
        policy,
        sample,
    )

    assert aligned.shape == (58, 20)
    assert mask.shape == (58, 20)


def test_adapter_matches_model_binder_valid_semantics():
    runner = _load_runner()
    sample = _sample(59, invalid_position=7)

    policy = np.ones((61, 20), dtype=np.float64)
    policy[59:, :] = 0.0

    aligned, mask = runner._align_root_policy_and_effective_mask(
        policy,
        sample,
    )

    assert aligned.shape == (59, 20)
    assert not mask[7, :].any()


def test_adapter_rejects_nonzero_padded_tail():
    runner = _load_runner()
    sample = _sample(58)

    policy = np.zeros((62, 20), dtype=np.float64)
    policy[:58, :] = 1.0
    policy[60, 3] = 0.01

    with pytest.raises(PackingPUCTError, match="padded policy tail"):
        runner._align_root_policy_and_effective_mask(policy, sample)


def test_adapter_rejects_short_policy():
    runner = _load_runner()
    sample = _sample(61)
    policy = np.zeros((58, 20), dtype=np.float64)

    with pytest.raises(PackingPUCTError, match="shorter than sample sequence"):
        runner._align_root_policy_and_effective_mask(policy, sample)
PY_TEST

cat > "$DOC_STAGED" <<'MD_DOC'
# Root Dirichlet Variable-length Adapter v1

Production batching supports variable-length binders.

`collate_packing_policy_value_inputs` pads each batch to the maximum
sequence length, so the model emits:

    policy_probability = [B, max_L, 20]

After iterating over the batch, one policy row is:

    [max_L, 20]

while the original sample masks remain:

    [L_i, 20]

For Root Dirichlet Noise, the adapter now:

1. verifies padded tail probability is approximately zero;
2. slices policy from `[max_L,20]` to `[L_i,20]`;
3. computes the same effective mask as model forward:

       state_action_mask
       AND packing_action_mask
       AND binder_valid_mask[:,None]

4. mixes Root Dirichlet Noise only after policy and mask shapes match.

Frozen invariants:
- non-root policy behavior unchanged;
- PUCT selection unchanged;
- terminal reward unchanged;
- exactly-once backup unchanged;
- replay targets unchanged;
- training loss unchanged;
- promotion gate unchanged;
- active checkpoint unchanged.
MD_DOC

for PAIR in \
  "$TEST_STAGED|$TEST_TARGET" \
  "$DOC_STAGED|$DOC_TARGET"
do
  STAGED_FILE="${PAIR%%|*}"
  TARGET_FILE="${PAIR#*|}"

  if [ -e "$TARGET_FILE" ] && ! cmp -s "$STAGED_FILE" "$TARGET_FILE"; then
    STATUS=FAIL
    echo "CONFLICT=$TARGET_FILE" >> "$REPORT/preflight_conflicts.txt"
  fi
done

PATCHER="$REPORT/patch_stage117e_r2.py"

cat > "$PATCHER" <<'PY_PATCH'
from __future__ import annotations

import shutil
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()

relative = "scripts/run/run_gpu3_packing_puct_search.py"
path = project / relative
text = path.read_text(encoding="utf-8")

if "def _align_root_policy_and_effective_mask" in text:
    print("gpu_search_adapter=ALREADY_PATCHED")
    raise SystemExit(0)

old_helper = """def _effective_action_mask(sample):
    \"\"\"Return state_action_mask AND packing_action_mask.\"\"\"
    mask = sample.base.encoded.state_action_mask & sample.packing_action_mask
    if hasattr(mask, \"detach\"):
        mask = mask.detach().cpu().numpy()
    return mask
"""

new_helper = """def _effective_action_mask(sample):
    \"\"\"
    Return the exact sample-level Effective Action Mask.

    Mirrors PackingAwarePolicyValueNetwork.forward:

        state_action_mask
        AND packing_action_mask
        AND binder_valid_mask[:, None]

    The sample is unpadded, so shape is [L,20].
    \"\"\"

    state = sample.base.encoded.state_action_mask
    packing = sample.packing_action_mask
    binder_valid = sample.base.encoded.binder_valid_mask

    if hasattr(state, \"detach\"):
        state = state.detach().cpu().numpy()

    if hasattr(packing, \"detach\"):
        packing = packing.detach().cpu().numpy()

    if hasattr(binder_valid, \"detach\"):
        binder_valid = binder_valid.detach().cpu().numpy()

    if state.shape != packing.shape:
        raise PackingPUCTError(
            \"sample state and packing masks differ in shape\"
        )

    if (
        len(state.shape) != 2
        or state.shape[1] != 20
        or binder_valid.shape != (state.shape[0],)
    ):
        raise PackingPUCTError(
            \"sample effective-action mask axes are invalid\"
        )

    return state & packing & binder_valid[:, None]


def _align_root_policy_and_effective_mask(policy, sample):
    \"\"\"
    Adapt padded batched policy to one variable-length root sample.

    policy_probability is [max_L,20], while this sample's true mask
    is [L_i,20].
    \"\"\"

    if hasattr(policy, \"detach\"):
        policy = policy.detach().cpu().numpy()

    mask = _effective_action_mask(sample)

    if len(policy.shape) != 2 or policy.shape[1] != 20:
        raise PackingPUCTError(
            \"root policy axes are invalid\"
        )

    length = mask.shape[0]

    if policy.shape[0] < length:
        raise PackingPUCTError(
            \"root policy is shorter than sample sequence\"
        )

    if policy.shape[0] > length:
        padded_tail = policy[length:, :]

        if (
            getattr(padded_tail, \"size\", 0)
            and float(abs(padded_tail).max()) > 1e-7
        ):
            raise PackingPUCTError(
                \"padded policy tail contains nonzero probability\"
            )

        policy = policy[:length, :]

    if policy.shape != mask.shape:
        raise PackingPUCTError(
            \"aligned root policy and effective mask differ in shape\"
        )

    return policy, mask
"""

if text.count(old_helper) != 1:
    raise RuntimeError(
        "expected exactly one Stage117D1 effective-mask helper"
    )

old_call = """                        policy = mix_root_prior_with_dirichlet(
                            policy,
                            _effective_action_mask(sample),
                            config=RootDirichletConfig(
"""

new_call = """                        (
                            root_policy,
                            root_effective_mask,
                        ) = _align_root_policy_and_effective_mask(
                            policy,
                            sample,
                        )

                        policy = mix_root_prior_with_dirichlet(
                            root_policy,
                            root_effective_mask,
                            config=RootDirichletConfig(
"""

if text.count(old_call) != 1:
    raise RuntimeError(
        "expected exactly one Stage117D1 root-noise call"
    )

backup_path = backup / relative
backup_path.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(path, backup_path)

text = text.replace(old_helper, new_helper, 1)
text = text.replace(old_call, new_call, 1)

path.write_text(
    text,
    encoding="utf-8",
    newline="\n",
)

print("gpu_search_adapter=PATCHED")
PY_PATCH

if [ "$STATUS" = PASS ]; then
  "$PYTHON" "$PATCHER" "$PROJECT" "$BACKUP" \
    > "$REPORT/patch.log" \
    2> "$REPORT/patch_error.log"

  PATCH_RC=$?

  if [ "$PATCH_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

CREATED_FILES="$REPORT/created_files.txt"

install_new_or_identical() {
  local STAGED_FILE="$1"
  local TARGET_FILE="$2"

  mkdir -p "$(dirname "$TARGET_FILE")"

  if [ ! -e "$TARGET_FILE" ]; then
    cp "$STAGED_FILE" "$TARGET_FILE" || return 1
    echo "$TARGET_FILE" >> "$CREATED_FILES"
    return 0
  fi

  if cmp -s "$STAGED_FILE" "$TARGET_FILE"; then
    return 0
  fi

  return 1
}

if [ "$STATUS" = PASS ]; then
  install_new_or_identical "$TEST_STAGED" "$TEST_TARGET" || STATUS=FAIL
  install_new_or_identical "$DOC_STAGED" "$DOC_TARGET" || STATUS=FAIL
fi

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$GPU_SEARCH" "$TEST_TARGET" <<'PY_SYNTAX' \
    > "$REPORT/syntax.log" \
    2> "$REPORT/syntax_error.log"
from __future__ import annotations
import sys
from pathlib import Path

for raw in sys.argv[1:]:
    path = Path(raw)
    compile(path.read_text(encoding="utf-8"), str(path), "exec")
    print(f"OK {path}")
PY_SYNTAX

  SYNTAX_RC=$?

  if [ "$SYNTAX_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$GPU_SEARCH" <<'PY_STATIC' \
    > "$REPORT/static_contract.json" \
    2> "$REPORT/static_contract_error.log"
from __future__ import annotations
import json
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")

checks = {
    "adapter_present":
        "def _align_root_policy_and_effective_mask" in text,
    "binder_valid_in_effective_mask":
        "binder_valid[:, None]" in text,
    "padded_tail_guard":
        "padded policy tail contains nonzero probability" in text,
    "root_noise_uses_aligned_policy":
        "root_effective_mask" in text
        and "mix_root_prior_with_dirichlet" in text,
    "root_only_guard_retained":
        "root_dirichlet_enabled and leaf is tree.root" in text,
}

ok = all(checks.values())

print(json.dumps(
    {
        "status": "PASS" if ok else "FAIL",
        "checks": checks,
    },
    indent=2,
    sort_keys=True,
))

raise SystemExit(0 if ok else 1)
PY_STATIC

  STATIC_RC=$?

  if [ "$STATIC_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

if [ "$STATUS" = PASS ]; then
  (
    cd /tmp 2>/dev/null || true
    env -u PYTHONPATH PYTHONDONTWRITEBYTECODE=1 \
      "$PYTHON" - "$GPU_SEARCH" <<'PY_IMPORT'
from __future__ import annotations
import importlib.util
import json
import sys
from pathlib import Path

path = Path(sys.argv[1])

spec = importlib.util.spec_from_file_location(
    "foldbindrl_gpu_search_shape_adapter_smoke",
    path,
)

if spec is None or spec.loader is None:
    raise SystemExit(1)

module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

ok = (
    hasattr(module, "_effective_action_mask")
    and hasattr(module, "_align_root_policy_and_effective_mask")
)

print(json.dumps(
    {
        "status": "PASS" if ok else "FAIL",
        "adapter_imported": ok,
    },
    sort_keys=True,
))

raise SystemExit(0 if ok else 1)
PY_IMPORT
  ) > "$REPORT/import_verification.json" \
    2> "$REPORT/import_verification_error.log"

  IMPORT_RC=$?

  if [ "$IMPORT_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

if [ "$STATUS" = PASS ]; then
  (
    cd "$PROJECT" 2>/dev/null || true

    env -u PYTHONPATH PYTHONDONTWRITEBYTECODE=1 \
      "$PYTHON" -m pytest \
      "$PROJECT/tests/unit/mcts/exploration" \
      "$PROJECT/tests/unit/mcts/test_production_root_dirichlet_wiring.py" \
      "$PROJECT/tests/unit/mcts/test_root_dirichlet_variable_length_adapter.py" \
      "$PROJECT/tests/unit/mcts/test_cross_generation_portfolio_wiring.py" \
      -q \
      -p no:cacheprovider
  ) > "$REPORT/pytest.log" \
    2> "$REPORT/pytest_error.log"

  TEST_RC=$?

  if [ "$TEST_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

if [ "$STATUS" != PASS ]; then
  if [ -d "$BACKUP" ]; then
    while IFS= read -r BACKUP_FILE; do
      RELATIVE="${BACKUP_FILE#"$BACKUP"/}"
      TARGET="$PROJECT/$RELATIVE"
      mkdir -p "$(dirname "$TARGET")"
      cp "$BACKUP_FILE" "$TARGET"
    done < <(find "$BACKUP" -type f -print)
  fi

  if [ -s "$CREATED_FILES" ]; then
    while IFS= read -r CREATED; do
      rm -f "$CREATED"
    done < "$CREATED_FILES"
  fi

  ROLLBACK_APPLIED=true
fi

TEST_SUMMARY=$(tail -n 1 "$REPORT/pytest.log" 2>/dev/null)

if [ "$STATUS" = PASS ]; then
  READY=true
else
  READY=false
fi

{
  echo "STAGE_117E_R2_STATUS=$STATUS"
  echo "ROOT_DIRICHLET_VARIABLE_LENGTH_ADAPTER_READY=$READY"
  echo "ROOT_POLICY_SOURCE=PADDED_BATCH_POLICY_PROBABILITY"
  echo "ROOT_POLICY_ADAPTER=SLICE_MAX_L_TO_SAMPLE_L"
  echo "EFFECTIVE_MASK_SEMANTICS=STATE_AND_PACKING_AND_BINDER_VALID"
  echo "PADDED_TAIL_ZERO_MASS_GUARD=true"
  echo "ROOT_NOISE_SCOPE=MCTS_ROOT_ONLY"
  echo "VARIABLE_LENGTH_HHH_SUPPORTED=true"
  echo "CROSS_GENERATION_PORTFOLIO_EXCLUSION_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "EXPLORE02_RESUMED=false"
  echo "ROLLBACK_APPLIED=$ROLLBACK_APPLIED"
  echo "PATCH_RC=$PATCH_RC"
  echo "SYNTAX_RC=$SYNTAX_RC"
  echo "IMPORT_RC=$IMPORT_RC"
  echo "STATIC_RC=$STATIC_RC"
  echo "TEST_RC=$TEST_RC"
  echo "TEST_SUMMARY=$TEST_SUMMARY"
  echo "BACKUP=$BACKUP"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
