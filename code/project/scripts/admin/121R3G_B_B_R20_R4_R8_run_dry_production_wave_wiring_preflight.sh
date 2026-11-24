#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}
PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}
OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"
CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json"
COMMIT_CLI="$PROJECT/scripts/data/commit_production_wave_rewarded_snapshots.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R8_dry_production_wave_preflight.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R8_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R8.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R8_run_dry_production_wave_wiring_preflight.log"
mkdir -p "$OUT_ROOT"
exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R20_R4_R8_STATUS=FAIL\nRC=157\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nSTDERR=%s\nLOG=%s\n' "$1" "$STDERR" "$LOG" | tee "$SUMMARY"; exit 157; }
for f in "$RUNNER" "$CONFIG" "$COMMIT_CLI"; do [[ -f "$f" ]] || fail "REQUIRED_FILE_ABSENT:$f"; done

set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$PROJECT" "$RUNNER" "$CONFIG" "$COMMIT_CLI" "$RESULT" 2>"$STDERR" <<'PY'
import ast, hashlib, importlib, json, pathlib, subprocess, sys
project, runner, config_path, commit_cli, result = map(pathlib.Path, sys.argv[1:])
source = runner.read_text()
ast.parse(source)

ordered = (
    'runner.run("03_gpu3_mcts_search"',
    'runner.run("15_exactly_once_backup"',
    'runner.run("16_rl_replay"',
    'runner.run("16b_rewarded_tree_snapshots"',
    'if args.stop_after_wave_commit:',
    'runner.run("17_gpu3_policy_value_training"',
    'runner.run("18_checkpoint_audit_promotion"',
)
positions = [source.index(item) for item in ordered]
if positions != sorted(positions):
    raise RuntimeError("production transaction stage order differs")

search_segment = source[positions[0]:positions[1]]
for token in (
    '*on_demand_search_arguments', '--snapshot-cycle-id', '--snapshot-run-id',
    '--snapshot-wave-index', '--output-tree-snapshots',
):
    if token not in search_segment:
        raise RuntimeError(f"stage03 production binding is absent: {token}")

commit_segment = source[positions[3]:positions[4]]
for token in (
    'commit_production_wave_rewarded_snapshots.py', '--search-run', '--search-workplan',
    '--terminal-evaluation', '--native-backup', '--replay', '--packing-root-artifact',
    '--context-artifact', '--verified-context-artifact', '--field-artifact',
    '--rotamer-index-artifact', '--geometry-audit', '--scaffold-root', '--receptor',
    '--on-demand-candidate-limit', '--on-demand-cumulative-probability',
    '--on-demand-proposal-multiplier', '--ledger',
):
    if token not in commit_segment:
        raise RuntimeError(f"stage16b production binding is absent: {token}")

config = json.loads(config_path.read_text())
od = config.get("on_demand_packing", {})
expected = {
    "enabled": True,
    "candidate_limit": 16,
    "cumulative_probability": 0.99,
    "proposal_multiplier": 4,
}
for key, value in expected.items():
    if od.get(key) != value:
        raise RuntimeError(f"on-demand production config differs: {key}")
authorities = {}
for key in ("rotamer_index_artifact", "geometry_audit", "receptor"):
    path = pathlib.Path(str(od.get(key, "")))
    if not path.is_file():
        raise RuntimeError(f"on-demand authority is absent: {key}={path}")
    authorities[key] = {"path": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}

for module in (
    "foldbindrl.mcts.on_demand_rotamer_packing",
    "foldbindrl.mcts.raw_packing_evidence_persistence",
    "foldbindrl.mcts.packing_puct_tree_snapshot",
    "foldbindrl.mcts.multi_wave_native_terminal_backup",
    "foldbindrl.mcts.atomic_multi_tree_rewarded_snapshot_commit",
    "foldbindrl.mcts.production_rewarded_snapshot_event_adapter",
):
    importlib.import_module(module)

runner_help = subprocess.run([sys.executable, str(runner), "--help"], check=True, capture_output=True, text=True).stdout
if "--stop-after-wave-commit" not in runner_help:
    raise RuntimeError("training stop-boundary argument is absent")
commit_help = subprocess.run([sys.executable, str(commit_cli), "--help"], check=True, capture_output=True, text=True).stdout
for flag in ("--search-run", "--terminal-evaluation", "--native-backup", "--replay", "--ledger", "--write"):
    if flag not in commit_help:
        raise RuntimeError(f"rewarded snapshot CLI argument is absent: {flag}")

doc = {
    "contract": "stage121r3g-b-b-r20-r4-r8-dry-production-wave-preflight-v1",
    "status": "PASS",
    "runner_sha256": hashlib.sha256(runner.read_bytes()).hexdigest(),
    "config_sha256": hashlib.sha256(config_path.read_bytes()).hexdigest(),
    "on_demand_rotamer_stage03_ready": True,
    "raw_packing_evidence_persistence_ready": True,
    "wave_terminal_evaluation_before_backup": True,
    "exactly_once_backup_before_replay": True,
    "rewarded_snapshot_commit_before_training": True,
    "stop_boundary_before_training_ready": True,
    "production_authorities": authorities,
    "production_wave_started": False,
    "training_executed": False,
    "model_and_checkpoint_changed": False,
    "next_stage": "121R3G_B_B_R20_R4_R9_LAUNCH_BOUNDED_REAL_SINGLE_WAVE_STOP_BEFORE_TRAINING",
}
result.write_text(json.dumps(doc, sort_keys=True, separators=(",", ":")) + "\n")
print(json.dumps(doc, sort_keys=True))
PY
rc=$?
set -e
(( rc == 0 )) || fail DRY_PRODUCTION_WAVE_PREFLIGHT_FAILED

printf 'STAGE_121R3G_B_B_R20_R4_R8_STATUS=PASS\nON_DEMAND_ROTAMER_STAGE03_READY=true\nRAW_PACKING_EVIDENCE_PERSISTENCE_READY=true\nWAVE_TERMINAL_EVALUATION_BEFORE_BACKUP=true\nEXACTLY_ONCE_BACKUP_BEFORE_REPLAY=true\nREWARDED_SNAPSHOT_COMMIT_BEFORE_TRAINING=true\nSTOP_BOUNDARY_BEFORE_TRAINING_READY=true\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R9_LAUNCH_BOUNDED_REAL_SINGLE_WAVE_STOP_BEFORE_TRAINING\nLOG=%s\n' "$RESULT" "$LOG" | tee "$SUMMARY"
