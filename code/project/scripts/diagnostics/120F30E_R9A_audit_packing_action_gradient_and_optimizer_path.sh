#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

R8="$LOG_ROOT/120F30E_R8_gen3_training_supervision_for_packing_feasibility.json"
REPORT="$LOG_ROOT/120F30E_R9A_packing_action_gradient_optimizer_path.json"
DETAILS="$LOG_ROOT/120F30E_R9A_packing_action_gradient_optimizer_path.txt"
LOG="$LOG_ROOT/120F30E_R9A_packing_action_gradient_optimizer_path.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

if [ ! -d "$PROJECT" ] || [ ! -x "$PYTHON" ]; then
  echo "STAGE_120F30E_R9A_STATUS=FAIL"
  echo "REASON=PROJECT_OR_PYTHON_MISSING"
  exit 120
fi

cd "$PROJECT" || exit 120

RC=0
CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$R8" "$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || RC=$?
import hashlib, json, sys
from pathlib import Path
import torch

project = Path(sys.argv[1]).resolve()
r8_path = Path(sys.argv[2]).resolve()
report_path = Path(sys.argv[3]).resolve()
details_path = Path(sys.argv[4]).resolve()

if not r8_path.is_file():
    raise SystemExit("R8_REPORT_MISSING")
r8 = json.loads(r8_path.read_text())
if r8.get("status") != "PASS":
    raise SystemExit("R8_NOT_PASS")
if r8.get("classification") != "GEN3_TRAINING_PATH_HAS_NO_EXPLICIT_DYNAMIC_PACKING_FEASIBILITY_SUPERVISION":
    raise SystemExit("R8_CLASSIFICATION_DIFFERS")

gen3_sha = r8["checkpoint_sha256"]
gen3 = project / "checkpoints/mcts_policy_value" / f"{gen3_sha}.pt"
if hashlib.sha256(gen3.read_bytes()).hexdigest() != gen3_sha:
    raise SystemExit("GEN3_SHA_DIFFERS")

states = r8.get("checkpoint_related_states", [])
if len(states) != 1:
    raise SystemExit(f"EXPECTED_ONE_GEN3_CYCLE:{len(states)}")
state = states[0]["state"]
gen2_sha = state["starting_checkpoint_sha256"]
gen2 = project / "checkpoints/mcts_policy_value" / f"{gen2_sha}.pt"
if hashlib.sha256(gen2.read_bytes()).hexdigest() != gen2_sha:
    raise SystemExit("GEN2_SHA_DIFFERS")

steps = state["steps"]
train_step = steps["17_gpu3_policy_value_training"]
replay_step = steps["16b_cumulative_rl_replay"]
promo_step = steps["18_checkpoint_audit_promotion"]
if train_step["result"]["checkpoint_sha256"] != gen3_sha:
    raise SystemExit("TRAIN_RESULT_NOT_GEN3")
if train_step["result"]["parent_checkpoint_sha256"] != gen2_sha:
    raise SystemExit("TRAIN_PARENT_NOT_GEN2")

# Bind to exact Stage17 replay.
cmd = train_step["command"]
replay_path = None
for i, tok in enumerate(cmd):
    if tok == "--replay-dataset" and i + 1 < len(cmd):
        replay_path = Path(cmd[i+1]).resolve()
        break
if replay_path is None or not replay_path.is_file():
    raise SystemExit("STAGE17_REPLAY_NOT_FOUND")
r8_replays = {Path(x["path"]).resolve() for x in r8["replay_artifacts"]}
if replay_path not in r8_replays:
    raise SystemExit("R8_DID_NOT_AUDIT_ACTUAL_STAGE17_REPLAY")

def load_sd(p):
    x = torch.load(p, map_location="cpu")
    if isinstance(x, dict):
        for k in ("model_state_dict","state_dict","model"):
            if isinstance(x.get(k), dict):
                return x[k]
        t = {k:v for k,v in x.items() if torch.is_tensor(v)}
        if t:
            return t
    raise RuntimeError(f"NO_STATE_DICT:{p}")

p2, p3 = load_sd(gen2), load_sd(gen3)
rows = []
for name in sorted(set(p2) & set(p3)):
    if "packing" not in name.lower():
        continue
    a = p2[name].detach().float().cpu()
    b = p3[name].detach().float().cpu()
    d = b-a
    rows.append({
        "name": name,
        "shape": list(a.shape),
        "gen2_l2": float(torch.linalg.vector_norm(a).item()) if a.numel() else 0.0,
        "gen3_l2": float(torch.linalg.vector_norm(b).item()) if b.numel() else 0.0,
        "delta_l2": float(torch.linalg.vector_norm(d).item()) if d.numel() else 0.0,
        "exact_equal": bool(torch.equal(a,b)),
        "gen2_all_zero": bool(torch.count_nonzero(a).item()==0),
        "gen3_all_zero": bool(torch.count_nonzero(b).item()==0),
    })

action = [r for r in rows if "packing_action" in r["name"].lower()]
action_weights = [r for r in action if r["name"].endswith(".weight")]
state_rows = [r for r in rows if "packing_state" in r["name"].lower()]
value_rows = [r for r in rows if "packing_value" in r["name"].lower()]

# Runtime trainability introspection, no writes/no optimizer step.
trainability = {
    "model_loaded": False,
    "freeze_helper_applied": False,
    "packing_action_parameter_count": 0,
    "requires_grad_true_count": 0,
    "requires_grad_false_count": 0,
    "error": None,
}
try:
    from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
    from foldbindrl.training.mcts_joint_training import freeze_geometry_trunk_and_enable_heads
    provider = load_production_policy_value_provider(gen3, device="cpu")
    model = provider if isinstance(provider, torch.nn.Module) else None
    if model is None:
        for attr in ("model","network","_model","policy_value_model"):
            obj = getattr(provider, attr, None)
            if isinstance(obj, torch.nn.Module):
                model = obj
                break
    if model is not None:
        trainability["model_loaded"] = True
        freeze_geometry_trunk_and_enable_heads(model)
        trainability["freeze_helper_applied"] = True
        for name, param in model.named_parameters():
            if "packing_action" in name.lower():
                trainability["packing_action_parameter_count"] += 1
                if param.requires_grad:
                    trainability["requires_grad_true_count"] += 1
                else:
                    trainability["requires_grad_false_count"] += 1
    else:
        trainability["error"] = "NO_TORCH_MODULE_FOUND"
except Exception as e:
    trainability["error"] = f"{type(e).__name__}:{e}"

sources = {
  "model": project/"src/foldbindrl/model/packing_aware_policy_value.py",
  "joint_training": project/"src/foldbindrl/training/mcts_joint_training.py",
  "replay": project/"src/foldbindrl/training/mcts_rl_replay.py",
  "mask_authority": project/"src/foldbindrl/training/policy_action_mask_authority.py",
  "trainer": project/"scripts/run/train_mcts_policy_value_gpu3.py",
  "trainer_retry": project/"scripts/run/train_mcts_policy_value_gpu3_retry.py",
}
source_audit = {}
for label,p in sources.items():
    if not p.is_file():
        raise SystemExit(f"SOURCE_MISSING:{label}:{p}")
    text = p.read_text()
    low = text.lower()
    source_audit[label] = {
      "path": str(p),
      "sha256": hashlib.sha256(p.read_bytes()).hexdigest(),
      "has_packing_action": "packing_action" in low,
      "has_requires_grad": "requires_grad" in low,
      "has_optimizer": "optimizer" in low or "adam" in low,
      "has_backward": ".backward(" in low,
      "has_optimizer_step": "optimizer.step(" in low,
      "has_policy_target": "policy_target" in low,
      "has_value_target": "value_target" in low,
      "has_feasibility": "feasibil" in low,
      "has_provider_evidence": "provider_evidence" in low,
    }

trainer_text = sources["trainer"].read_text().lower()
optimizer_static = ("requires_grad" in trainer_text and ("optimizer" in trainer_text or "adam" in trainer_text))
no_explicit_feas = (
    r8["replay_supervision_counts"]["provider_evidence_record_count"] == 0 and
    r8["replay_supervision_counts"]["explicit_feasibility_label_record_count"] == 0 and
    r8["explicit_dynamic_feasibility_loss_function_count"] == 0
)

action_changed = sum(not r["exact_equal"] for r in action)
action_weight_changed = sum(not r["exact_equal"] for r in action_weights)
action_weight_nonzero = sum(not r["gen3_all_zero"] for r in action_weights)
all_action_weights_zero = len(action_weights)>0 and action_weight_nonzero==0
all_action_weights_unchanged = len(action_weights)>0 and action_weight_changed==0

runtime_trainable = (
    trainability["model_loaded"] and
    trainability["freeze_helper_applied"] and
    trainability["packing_action_parameter_count"]>0 and
    trainability["requires_grad_false_count"]==0
)

if no_explicit_feas and all_action_weights_zero and all_action_weights_unchanged and runtime_trainable and optimizer_static:
    classification = "PACKING_ACTION_BRANCH_OPTIMIZER_ELIGIBLE_BUT_NO_EFFECTIVE_ACTION_LEVEL_LEARNING_SIGNAL"
    next_stage = "120F30E_R9B_DESIGN_FUTURE_ONLY_DYNAMIC_PACKING_FEASIBILITY_SUPERVISION"
elif no_explicit_feas and all_action_weights_zero and all_action_weights_unchanged:
    classification = "PACKING_ACTION_BRANCH_REMAINED_ZERO_WITH_NO_EXPLICIT_FEASIBILITY_SUPERVISION"
    next_stage = "120F30E_R9B_DESIGN_FUTURE_ONLY_DYNAMIC_PACKING_FEASIBILITY_SUPERVISION"
elif trainability["requires_grad_false_count"]>0:
    classification = "PACKING_ACTION_BRANCH_TRAINABILITY_WIRING_DEFECT"
    next_stage = "120F30E_R9B_REPAIR_PACKING_ACTION_TRAINABILITY"
else:
    classification = "MIXED_PACKING_ACTION_TRAINING_STATE_REQUIRES_REVIEW"
    next_stage = "STOP_AND_REVIEW_R9A_DETAILS"

frozen = {
  "gen3": (gen3, gen3_sha),
  "gen2": (gen2, gen2_sha),
  "wave2": (project/"cache/interleaved_mcts_wave_runs/b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99.json",
            "b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"),
  "ledger": (project/"cache/interleaved_terminal_candidate_ledgers/423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d.json",
             "423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"),
}
for label,(p,sha) in frozen.items():
    if not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest()!=sha:
        raise SystemExit(f"FROZEN_CHANGED:{label}")

report = {
  "stage":"120F30E_R9A",
  "status":"PASS",
  "audit_mode":"READ_ONLY",
  "classification":classification,
  "next_stage":next_stage,
  "cycle_id":state["cycle_id"],
  "gen2_parent_checkpoint_sha256":gen2_sha,
  "gen3_checkpoint_sha256":gen3_sha,
  "actual_stage17_replay_path":str(replay_path),
  "actual_stage17_replay_sha256":hashlib.sha256(replay_path.read_bytes()).hexdigest(),
  "actual_stage17_replay_was_audited_by_r8":True,
  "r8_no_explicit_dynamic_feasibility_supervision":no_explicit_feas,
  "packing_action_parameter_count":len(action),
  "packing_action_parameter_changed_count":action_changed,
  "packing_action_weight_parameter_count":len(action_weights),
  "packing_action_weight_changed_count":action_weight_changed,
  "packing_action_weight_nonzero_gen3_count":action_weight_nonzero,
  "packing_action_useful_weights_all_zero":all_action_weights_zero,
  "packing_action_useful_weights_unchanged_gen2_to_gen3":all_action_weights_unchanged,
  "packing_action_parameters":action,
  "packing_state_parameters":state_rows,
  "packing_value_parameters":value_rows,
  "trainability_runtime_introspection":trainability,
  "optimizer_uses_trainable_parameters_static_evidence":optimizer_static,
  "source_audit":source_audit,
  "promotion_changed_trainable_parameter_count":promo_step["result"].get("changed_trainable_parameter_count"),
  "promotion_changed_policy_parameter_count":promo_step["result"].get("changed_policy_parameter_count"),
  "promotion_changed_value_parameter_count":promo_step["result"].get("changed_value_parameter_count"),
  "production_code_modified":False,
  "checkpoint_modified":False,
  "replay_modified":False,
  "gpu_used":False,
  "provider_called":False,
  "mcts_used":False,
  "training_started":False,
}
report_path.write_text(json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n")

detail = [
 "F30E_R9A PACKING-ACTION GRADIENT / OPTIMIZER PATH AUDIT",
 "="*112,
 f"CLASSIFICATION={classification}",
 f"GEN2={gen2_sha}",
 f"GEN3={gen3_sha}",
 f"STAGE17_REPLAY={replay_path}",
 "",
 "PACKING ACTION PARAMETER DELTAS",
 "-"*112,
]
detail += [json.dumps(x,sort_keys=True) for x in action]
detail += ["","TRAINABILITY","-"*112,json.dumps(trainability,sort_keys=True,indent=2)]
detail += ["","SOURCE AUDIT","-"*112,json.dumps(source_audit,sort_keys=True,indent=2)]
details_path.write_text("\n".join(detail)+"\n")

print("CLASSIFICATION="+classification)
print("NEXT_STAGE="+next_stage)
print("PACKING_ACTION_PARAMETER_COUNT="+str(len(action)))
print("PACKING_ACTION_PARAMETER_CHANGED_COUNT="+str(action_changed))
print("PACKING_ACTION_WEIGHT_PARAMETER_COUNT="+str(len(action_weights)))
print("PACKING_ACTION_WEIGHT_CHANGED_COUNT="+str(action_weight_changed))
print("PACKING_ACTION_WEIGHT_NONZERO_GEN3_COUNT="+str(action_weight_nonzero))
print("PACKING_ACTION_USEFUL_WEIGHTS_ALL_ZERO="+str(all_action_weights_zero).lower())
print("PACKING_ACTION_USEFUL_WEIGHTS_UNCHANGED_GEN2_TO_GEN3="+str(all_action_weights_unchanged).lower())
print("PACKING_ACTION_REQUIRES_GRAD_TRUE_COUNT="+str(trainability["requires_grad_true_count"]))
print("PACKING_ACTION_REQUIRES_GRAD_FALSE_COUNT="+str(trainability["requires_grad_false_count"]))
print("OPTIMIZER_USES_TRAINABLE_PARAMETERS_STATIC_EVIDENCE="+str(optimizer_static).lower())
print("R8_NO_EXPLICIT_DYNAMIC_FEASIBILITY_SUPERVISION="+str(no_explicit_feas).lower())
PY

if [ "$RC" -ne 0 ]; then
  echo "STAGE_120F30E_R9A_STATUS=FAIL"
  echo "AUDIT_RC=$RC"
  echo "AUDIT_MODE=READ_ONLY"
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "GPU_USED=false"
  echo "TRAINING_STARTED=false"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "LOG=$LOG"
  exit 120
fi

read_field () {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print(d[sys.argv[2]])
PY
}

echo "STAGE_120F30E_R9A_STATUS=PASS"
echo "AUDIT_MODE=READ_ONLY"
echo "CLASSIFICATION=$(read_field classification)"
echo "PACKING_ACTION_PARAMETER_COUNT=$(read_field packing_action_parameter_count)"
echo "PACKING_ACTION_PARAMETER_CHANGED_COUNT=$(read_field packing_action_parameter_changed_count)"
echo "PACKING_ACTION_WEIGHT_PARAMETER_COUNT=$(read_field packing_action_weight_parameter_count)"
echo "PACKING_ACTION_WEIGHT_CHANGED_COUNT=$(read_field packing_action_weight_changed_count)"
echo "PACKING_ACTION_WEIGHT_NONZERO_GEN3_COUNT=$(read_field packing_action_weight_nonzero_gen3_count)"
echo "PACKING_ACTION_USEFUL_WEIGHTS_ALL_ZERO=$(read_field packing_action_useful_weights_all_zero)"
echo "PACKING_ACTION_USEFUL_WEIGHTS_UNCHANGED_GEN2_TO_GEN3=$(read_field packing_action_useful_weights_unchanged_gen2_to_gen3)"
echo "OLD_WAVE2_UNCHANGED=true"
echo "OLD_CANDIDATE_LEDGER_UNCHANGED=true"
echo "GEN2_PARENT_CHECKPOINT_UNCHANGED=true"
echo "GEN3_CHECKPOINT_UNCHANGED=true"
echo "PRODUCTION_CODE_MODIFIED=false"
echo "CHECKPOINT_MODIFIED=false"
echo "REPLAY_MODIFIED=false"
echo "GPU_USED=false"
echo "PROVIDER_CALLED=false"
echo "MCTS_USED=false"
echo "TRAINING_STARTED=false"
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "LOG=$LOG"
echo "NEXT=$(read_field next_stage)"
