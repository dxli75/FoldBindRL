#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

MODULE="$PROJECT/src/foldbindrl/training/packing_feasibility_supervision.py"
TEST="$PROJECT/tests/unit/training/test_packing_feasibility_supervision.py"
TRAINER="$PROJECT/scripts/run/train_mcts_policy_value_gpu3.py"
MODEL="$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"

EXPECTED_MODULE_SHA="6adf0c2544d1794aa90f684d7db2bde788a489ed23413bd451c190e83d027c5b"
EXPECTED_TEST_SHA="6cccd5fdee7e18e94c54f70852a10e67d9016e74686e5233275731736094d2f0"
EXPECTED_TRAINER_SHA="db5999be90326bc0291148003f97bbd2b0c858c30132448d0808c76a34cdd6a1"
EXPECTED_MODEL_SHA="e86fc6068103dafb9ac505d2fd5a50de09903d040479613c49d663d93a50ea60"
GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
HIST_REPLAY_SHA="8dae58fc3883270798793332edc28221c68605df69f28f534db24ed72b522d44"

REPORT="$LOG_ROOT/120F30E_R9D_R1_bootstrap_predicate_repair.json"
LOG="$LOG_ROOT/120F30E_R9D_R1_bootstrap_predicate_repair.log"
mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9D_R1_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

pre_rc=0
"$PYTHON" - "$MODULE" "$TEST" "$TRAINER" "$MODEL" \
 "$EXPECTED_MODULE_SHA" "$EXPECTED_TEST_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_MODEL_SHA" \
 "$PROJECT" "$GEN3_SHA" "$HIST_REPLAY_SHA" >>"$LOG" 2>&1 <<'PY' || pre_rc=$?
import hashlib,sys
from pathlib import Path
module,test,trainer,model=map(Path,sys.argv[1:5])
em,et,etr,emo=sys.argv[5:9]
project=Path(sys.argv[9]); gen3=sys.argv[10]; replay=sys.argv[11]
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
for p,e,n in ((module,em,"module"),(test,et,"test"),(trainer,etr,"trainer"),(model,emo,"model")):
    if not p.is_file() or sha(p)!=e:
        raise SystemExit(f"PRE_SHA_DIFFERS:{n}")
for p,e,n in (
    (project/"checkpoints/mcts_policy_value"/f"{gen3}.pt",gen3,"gen3"),
    (project/"cache/cumulative_mcts_rl_replay_datasets"/f"{replay}.json",replay,"historical_replay"),
):
    if not p.is_file() or sha(p)!=e:
        raise SystemExit(f"FROZEN_DIFFERS:{n}")
print("R9D_R1_PREFLIGHT=PASS")
PY
[ "$pre_rc" -eq 0 ] || fail 120 "PREFLIGHT_FAILED"

ts="$(date -u +%Y%m%dT%H%M%SZ)"
backup_root="$PROJECT/backups/stage120F30E_R9D_R1/$ts"
mkdir -p "$backup_root/src/foldbindrl/training" "$backup_root/tests/unit/training" || fail 120 "BACKUP_DIR_FAILED"
cp -a "$MODULE" "$backup_root/src/foldbindrl/training/packing_feasibility_supervision.py" || fail 120 "MODULE_BACKUP_FAILED"
cp -a "$TEST" "$backup_root/tests/unit/training/test_packing_feasibility_supervision.py" || fail 120 "TEST_BACKUP_FAILED"

rollback() {
  set +e
  cp -a "$backup_root/src/foldbindrl/training/packing_feasibility_supervision.py" "$MODULE"
  cp -a "$backup_root/tests/unit/training/test_packing_feasibility_supervision.py" "$TEST"
}

patch_rc=0
"$PYTHON" - "$MODULE" "$TEST" >>"$LOG" 2>&1 <<'PY' || patch_rc=$?
from pathlib import Path
import ast, sys

module_path = Path(sys.argv[1])
test_path = Path(sys.argv[2])
text = module_path.read_text(encoding="utf-8")

anchor = '''def _reset_module_parameters(module: nn.Module) -> None:
'''
insert = '''def packing_action_branch_has_zero_weight_serial_path(
    model: nn.Module,
) -> bool:
    named_weights = [
        (name, parameter)
        for module in (
            model.packing_action_encoder,
            model.packing_action_head,
        )
        for name, parameter in module.named_parameters()
        if name.endswith("weight")
    ]
    if not named_weights:
        raise PackingFeasibilitySupervisionError(
            "packing action branch has no weight tensors"
        )
    return all(
        bool((parameter.detach() == 0).all().item())
        for _, parameter in named_weights
    )


'''
if text.count(anchor) != 1:
    raise SystemExit("RESET_ANCHOR_DIFFERS")
text = text.replace(anchor, insert + anchor, 1)

old = '''    modules = (model.packing_action_encoder, model.packing_action_head)
    before_zero = packing_action_branch_is_exactly_zero(model)
    if not before_zero:
        return {
            "status": "ALREADY_NONZERO_NO_BOOTSTRAP",
            "seed": seed,
            "output_scale": float(output_scale),
            "before_exactly_zero": False,
            "after_exactly_zero": False,
        }
'''
new = '''    modules = (model.packing_action_encoder, model.packing_action_head)
    before_zero = packing_action_branch_is_exactly_zero(model)
    before_zero_weight_path = packing_action_branch_has_zero_weight_serial_path(
        model
    )
    if not before_zero_weight_path:
        return {
            "status": "ACTION_DEPENDENT_WEIGHTS_ALREADY_NONZERO_NO_BOOTSTRAP",
            "seed": seed,
            "output_scale": float(output_scale),
            "before_exactly_zero": before_zero,
            "before_zero_weight_serial_path": False,
            "after_exactly_zero": before_zero,
            "after_zero_weight_serial_path": False,
        }
'''
if text.count(old) != 1:
    raise SystemExit("BOOTSTRAP_GUARD_ANCHOR_DIFFERS")
text = text.replace(old, new, 1)

old2 = '''    after_zero = packing_action_branch_is_exactly_zero(model)
    if after_zero:
        raise PackingFeasibilitySupervisionError(
            "packing action bootstrap failed to break the zero serial path"
        )
'''
new2 = '''    after_zero = packing_action_branch_is_exactly_zero(model)
    after_zero_weight_path = packing_action_branch_has_zero_weight_serial_path(
        model
    )
    if after_zero_weight_path:
        raise PackingFeasibilitySupervisionError(
            "packing action bootstrap failed to break the zero-weight serial path"
        )
'''
if text.count(old2) != 1:
    raise SystemExit("AFTER_GUARD_ANCHOR_DIFFERS")
text = text.replace(old2, new2, 1)

old3 = '''    return {
        "status": "BOOTSTRAPPED_FROM_EXACT_ZERO",
        "seed": seed,
        "output_scale": float(output_scale),
        "before_exactly_zero": True,
        "after_exactly_zero": False,
        "maximum_parameter_abs": max_abs,
    }
'''
new3 = '''    return {
        "status": "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH",
        "seed": seed,
        "output_scale": float(output_scale),
        "before_exactly_zero": before_zero,
        "before_zero_weight_serial_path": before_zero_weight_path,
        "after_exactly_zero": after_zero,
        "after_zero_weight_serial_path": after_zero_weight_path,
        "maximum_parameter_abs": max_abs,
    }
'''
if text.count(old3) != 1:
    raise SystemExit("RETURN_ANCHOR_DIFFERS")
text = text.replace(old3, new3, 1)

ast.parse(text)
module_path.write_text(text, encoding="utf-8")

t = test_path.read_text(encoding="utf-8")
t = t.replace(
    "    packing_action_branch_is_exactly_zero,\n",
    "    packing_action_branch_has_zero_weight_serial_path,\n"
    "    packing_action_branch_is_exactly_zero,\n",
    1,
)
t = t.replace(
    'self.assertEqual(audit1["status"], "BOOTSTRAPPED_FROM_EXACT_ZERO")',
    'self.assertEqual(audit1["status"], "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH")',
    1,
)
marker = "    def test_auxiliary_loss_reaches_sparse_action_logits(self):\n"
extra = '''    def test_tiny_nonzero_bias_still_bootstraps_zero_weight_path(self):
        model = FakePackingModel()
        with torch.no_grad():
            model.packing_action_head[-1].bias.fill_(4.603447450790554e-05)
        self.assertFalse(packing_action_branch_is_exactly_zero(model))
        self.assertTrue(
            packing_action_branch_has_zero_weight_serial_path(model)
        )
        audit = bootstrap_zero_packing_action_branch_(
            model, seed=20260815, output_scale=1.0e-3
        )
        self.assertEqual(
            audit["status"], "BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH"
        )
        self.assertFalse(
            packing_action_branch_has_zero_weight_serial_path(model)
        )

'''
if marker not in t:
    raise SystemExit("TEST_INSERT_ANCHOR_DIFFERS")
t = t.replace(marker, extra + marker, 1)
ast.parse(t)
test_path.write_text(t, encoding="utf-8")
print("R9D_R1_PATCH=PASS")
PY
if [ "$patch_rc" -ne 0 ]; then
  rollback
  fail 120 "PATCH_FAILED"
fi

val_rc=0
"$PYTHON" -m py_compile "$MODULE" "$TEST" "$TRAINER" >>"$LOG" 2>&1 || val_rc=$?
if [ "$val_rc" -eq 0 ]; then
  PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" "$TEST" >>"$LOG" 2>&1 || val_rc=$?
fi

if [ "$val_rc" -eq 0 ]; then
  PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" - "$PROJECT" "$GEN3_SHA" >>"$LOG" 2>&1 <<'PY' || val_rc=$?
import sys, torch
from pathlib import Path
from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueNetwork
from foldbindrl.training.packing_feasibility_supervision import (
    packing_action_branch_has_zero_weight_serial_path,
    packing_action_branch_is_exactly_zero,
    bootstrap_zero_packing_action_branch_,
)
project=Path(sys.argv[1]); sha=sys.argv[2]
payload=torch.load(project/"checkpoints/mcts_policy_value"/f"{sha}.pt",map_location="cpu")
model=PackingAwarePolicyValueNetwork()
model.load_state_dict(payload["model_state_dict"],strict=True)
if packing_action_branch_is_exactly_zero(model):
    raise SystemExit("GEN3_EXPECTED_TINY_NONZERO_BIAS_NOT_FOUND")
if not packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("GEN3_ZERO_WEIGHT_SERIAL_PATH_NOT_DETECTED")
audit=bootstrap_zero_packing_action_branch_(model,seed=20260815,output_scale=1e-3)
if audit["status"]!="BOOTSTRAPPED_FROM_ZERO_WEIGHT_SERIAL_PATH":
    raise SystemExit("GEN3_BOOTSTRAP_DID_NOT_TRIGGER")
if packing_action_branch_has_zero_weight_serial_path(model):
    raise SystemExit("GEN3_BOOTSTRAP_DID_NOT_BREAK_DEAD_PATH")
print("GEN3_DEAD_PATH_DETECTED=true")
print("GEN3_SAFE_BOOTSTRAP_TRIGGERED=true")
PY
fi

if [ "$val_rc" -ne 0 ]; then
  rollback
  fail 120 "POST_PATCH_VALIDATION_FAILED"
fi

frozen_rc=0
"$PYTHON" - "$PROJECT" "$GEN3_SHA" "$HIST_REPLAY_SHA" "$EXPECTED_TRAINER_SHA" "$EXPECTED_MODEL_SHA" >>"$LOG" 2>&1 <<'PY' || frozen_rc=$?
import hashlib,sys
from pathlib import Path
p=Path(sys.argv[1]); gen3,replay,trainer_sha,model_sha=sys.argv[2:6]
def sha(x): return hashlib.sha256(x.read_bytes()).hexdigest()
for path,expected in (
    (p/"checkpoints/mcts_policy_value"/f"{gen3}.pt",gen3),
    (p/"cache/cumulative_mcts_rl_replay_datasets"/f"{replay}.json",replay),
    (p/"scripts/run/train_mcts_policy_value_gpu3.py",trainer_sha),
    (p/"src/foldbindrl/model/packing_aware_policy_value.py",model_sha),
):
    if sha(path)!=expected:
        raise SystemExit(f"FROZEN_CHANGED:{path}")
print("FROZEN=PASS")
PY
if [ "$frozen_rc" -ne 0 ]; then
  rollback
  fail 120 "FROZEN_VERIFICATION_FAILED"
fi

module_sha="$(sha256sum "$MODULE" | awk '{print $1}')"
test_sha="$(sha256sum "$TEST" | awk '{print $1}')"

"$PYTHON" - "$REPORT" "$backup_root" "$module_sha" "$test_sha" <<'PY'
import json,sys
from pathlib import Path
Path(sys.argv[1]).write_text(json.dumps({
  "stage":"120F30E_R9D_R1",
  "status":"PASS",
  "classification":"GEN3_TINY_BIAS_NO_LONGER_BYPASSES_ZERO_WEIGHT_SERIAL_PATH_BOOTSTRAP",
  "backup_root":sys.argv[2],
  "new_module_sha256":sys.argv[3],
  "new_test_sha256":sys.argv[4],
  "model_source_modified":False,
  "trainer_modified":False,
  "model_parameter_schema_changed":False,
  "gen3_checkpoint_modified":False,
  "historical_replay_modified":False,
  "gpu_used":False,
  "training_started":False,
  "next_stage":"120F30E_R9E_BUILD_PROVENANCE_BOUND_FEASIBILITY_DATASET_AND_CPU_GRADIENT_SMOKE"
},sort_keys=True,indent=2)+"\n")
PY

echo 'STAGE_120F30E_R9D_R1_STATUS=PASS'
echo 'CLASSIFICATION=GEN3_TINY_BIAS_NO_LONGER_BYPASSES_ZERO_WEIGHT_SERIAL_PATH_BOOTSTRAP'
echo "BACKUP_ROOT=$backup_root"
echo "NEW_MODULE_SHA256=$module_sha"
echo "NEW_TEST_SHA256=$test_sha"
echo 'GEN3_ZERO_WEIGHT_SERIAL_PATH_DETECTED=true'
echo 'GEN3_SAFE_BOOTSTRAP_TRIGGERED=true'
echo 'MODEL_SOURCE_MODIFIED=false'
echo 'TRAINER_MODIFIED=false'
echo 'MODEL_PARAMETER_SCHEMA_CHANGED=false'
echo 'GEN3_CHECKPOINT_UNCHANGED=true'
echo 'HISTORICAL_REPLAY_MODIFIED=false'
echo 'GPU_USED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "LOG=$LOG"
echo 'NEXT=120F30E_R9E_BUILD_PROVENANCE_BOUND_FEASIBILITY_DATASET_AND_CPU_GRADIENT_SMOKE'
