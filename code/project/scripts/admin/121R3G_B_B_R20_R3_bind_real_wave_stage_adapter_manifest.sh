#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R3_real_wave_stage_adapter_manifest.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R3_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R3.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R3_bind_real_wave_stage_adapter_manifest.log"

mkdir -p "$PROJECT/cache/generation4_wave_stage_adapter_manifests"
: >"$STDERR"
: >"$LOG"

set +e
"$PYTHON" - "$PROJECT" "$RESULT" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import hashlib, json, sys
from pathlib import Path

project, result_path = map(Path, sys.argv[1:])

def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(",", ":"), ensure_ascii=False)

def sha(value):
    return hashlib.sha256(canonical(value).encode()).hexdigest()

inventory = {
    "search": "scripts/run/run_gpu3_packing_puct_search.py",
    "terminal_portfolio": "scripts/data/build_mcts_terminal_candidate_portfolio.py",
    "esmfold_workplan": "scripts/data/build_mcts_portfolio_esmfold_workplan.py",
    "esmfold_execution": "scripts/run/run_terminal_workplan_esmfold.py",
    "monomer_gate": "scripts/data/evaluate_mcts_portfolio_monomer_gate.py",
    "boltz2_workplan": "scripts/data/build_mcts_portfolio_boltz2_workplan.py",
    "boltz2_execution": "scripts/run/run_boltz2_complex_workplan.py",
    "complex_interface": "scripts/data/cache_mcts_portfolio_complex_interface_evidence.py",
    "complex_validity": "scripts/data/cache_mcts_portfolio_complex_validity_gate.py",
    "interface_chemistry": "scripts/data/cache_mcts_portfolio_interface_chemistry.py",
    "anchor_realization": "scripts/data/cache_mcts_portfolio_anchor_realization.py",
    "terminal_evaluation": "scripts/data/cache_mcts_portfolio_terminal_evaluations.py",
    "exactly_once_backup": "scripts/data/commit_mcts_portfolio_terminal_backups.py",
    "replay_commit": "scripts/data/cache_mcts_rl_replay_dataset.py",
    "snapshot_runtime": "src/foldbindrl/mcts/packing_puct_tree_snapshot.py",
    "terminal_event_snapshot_runtime": "src/foldbindrl/mcts/wave_terminal_transaction.py",
    "bounded_runtime": "src/foldbindrl/mcts/bounded_multi_wave_terminal_runtime.py",
}

entries = []
for role, relative in inventory.items():
    path = (project / relative).resolve()
    try:
        path.relative_to(project.resolve())
    except ValueError as error:
        raise RuntimeError(f"{role} entrypoint escapes project") from error
    if not path.is_file():
        raise RuntimeError(f"{role} entrypoint is missing: {path}")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    entries.append({"role": role, "path": str(path), "source_sha256": digest})

roles = {x["role"] for x in entries}
required = set(inventory)
if roles != required:
    raise RuntimeError("real wave adapter role inventory differs")

document = {
    "contract": "generation4-real-wave-stage-adapter-manifest-v1",
    "adapter_count": len(entries),
    "adapters": sorted(entries, key=lambda x: x["role"]),
    "phase_order": [
        "SEARCH", "TERMINAL_PORTFOLIO", "ESMFOLD_DSSP", "MONOMER_GATE",
        "BOLTZ2", "INTERFACE_EVIDENCE", "VALIDITY_CHEMISTRY_ANCHOR",
        "TERMINAL_REWARD", "EXACTLY_ONCE_BACKUP", "REPLAY_COMMIT",
        "REWARDED_SNAPSHOT_COMMIT",
    ],
    "next_wave_requires_rewarded_snapshot": True,
    "training_inside_wave": False,
    "status": "PASS",
}
artifact_sha = sha(document)
artifact = project / "cache/generation4_wave_stage_adapter_manifests" / f"{artifact_sha}.json"
payload = canonical(document) + "\n"
if artifact.exists() and artifact.read_text(encoding="utf-8") != payload:
    raise RuntimeError("real wave adapter manifest collision")
artifact.write_text(payload, encoding="utf-8")

out = {
    "contract": "stage121r3g-b-b-r20-r3-real-wave-stage-adapter-binding-v1",
    "status": "PASS",
    "real_wave_stage_adapters_bound": True,
    "adapter_count": len(entries),
    "manifest": str(artifact),
    "manifest_sha256": artifact_sha,
    "search_entrypoint_bound": True,
    "esmfold_dssp_entrypoints_bound": True,
    "boltz2_entrypoints_bound": True,
    "terminal_reward_entrypoint_bound": True,
    "exactly_once_backup_entrypoint_bound": True,
    "replay_commit_entrypoint_bound": True,
    "rewarded_snapshot_runtime_bound": True,
    "real_wave_executed": False,
    "production_artifacts_changed": False,
    "model_and_checkpoint_changed": False,
    "training_resumed": False,
    "next_stage": "121R3G_B_B_R20_R4_RUN_ONE_REAL_WAVE_TERMINAL_TRANSACTION_CANARY",
}
Path(result_path).write_text(canonical(out) + "\n", encoding="utf-8")
print(canonical(out))
PY
RC=${PIPESTATUS[0]}
set -e

if [[ "$RC" -ne 0 ]]; then
  cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R3_STATUS=FAIL
RC=1523
REASON=REAL_WAVE_STAGE_ADAPTER_BINDING_FAILED
REAL_WAVE_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
STDERR=$STDERR
LOG=$LOG
EOF
  cat "$SUMMARY"
  exit 152
fi

"$PYTHON" - "$RESULT" >"$SUMMARY" <<'PY'
import json, sys
d=json.load(open(sys.argv[1]))
print("STAGE_121R3G_B_B_R20_R3_STATUS=PASS")
print("REAL_WAVE_STAGE_ADAPTERS_BOUND=true")
print(f"ADAPTER_COUNT={d['adapter_count']}")
print("SEARCH_ENTRYPOINT_BOUND=true")
print("ESMFOLD_DSSP_ENTRYPOINTS_BOUND=true")
print("BOLTZ2_ENTRYPOINTS_BOUND=true")
print("TERMINAL_REWARD_ENTRYPOINT_BOUND=true")
print("EXACTLY_ONCE_BACKUP_ENTRYPOINT_BOUND=true")
print("REPLAY_COMMIT_ENTRYPOINT_BOUND=true")
print("REWARDED_SNAPSHOT_RUNTIME_BOUND=true")
print("REAL_WAVE_EXECUTED=false")
print("PRODUCTION_ARTIFACTS_CHANGED=false")
print("MODEL_AND_CHECKPOINT_CHANGED=false")
print("TRAINING_RESUMED=false")
print(f"MANIFEST={d['manifest']}")
print(f"NEXT_STAGE={d['next_stage']}")
PY
cat "$SUMMARY"
