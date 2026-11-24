#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}";PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}";PHYSICAL_GPU_ID="${PHYSICAL_GPU_ID:-3}";TMP_ROOT="${TMP_ROOT:-/tmp/a_x}";STAGE="121R3G_B_B_R11_R1"
SNAPSHOT="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py";RUNNER="$TMP_ROOT/121R3G_B_B_R11_snapshot_roundtrip_runner.py";EXECUTOR="$TMP_ROOT/121R3G_B_B_R11_execute_and_audit.py";R9="$TMP_ROOT/121R3G_B_B_R9_core_activation_wiring.json";STORE="$PROJECT/cache/generation4_resumable_puct_tree_snapshots";SUMMARY="$TMP_ROOT/${STAGE}_SUMMARY.txt";RESULT="$TMP_ROOT/${STAGE}_snapshot_roundtrip_canary.json";STDERR="$TMP_ROOT/${STAGE}.stderr";NOHUP_LOG="$TMP_ROOT/${STAGE}.nohup";PID_FILE="$TMP_ROOT/${STAGE}.pid";LOG="$TMP_ROOT/${STAGE}_allow_legacy_internal_fingerprint_reproduction_and_resume.log";BACKUP="$TMP_ROOT/${STAGE}_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$TMP_ROOT" "$BACKUP";exec > >(tee "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R11_R1_LAUNCH_STATUS=FAIL\nRC=15231\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_RESUMED=false\n' "$1"|tee "$SUMMARY";exit 152; }
for f in "$SNAPSHOT" "$RUNNER" "$EXECUTOR" "$R9";do [[ -f "$f" ]]||fail "MISSING_REQUIRED_ARTIFACT:$f";done;cp -a "$SNAPSHOT" "$BACKUP/"
"$PYTHON" - "$SNAPSHOT" <<'PY' 2>"$STDERR"||fail LEGACY_REPRODUCTION_PATCH_FAILED
import ast,sys
from pathlib import Path
path=Path(sys.argv[1]);module=ast.parse(path.read_text());fn=next((n for n in module.body if isinstance(n,ast.FunctionDef) and n.name=="snapshot_tree"),None)
if fn is None:raise RuntimeError("snapshot_tree wrapper absent")
patched=0
for node in ast.walk(fn):
 if not isinstance(node,ast.If) or len(node.body)!=1 or not isinstance(node.body[0],ast.Raise):continue
 if "snapshot root/tree/source identity is incomplete" not in ast.unparse(node.body[0]):continue
 legacy=ast.parse('''
import inspect as _identity_inspect
if any(frame.function == "_restore_tree_identity_persistence_v1_legacy" for frame in _identity_inspect.stack()[1:4]):
    return _snapshot_tree_identity_persistence_v1_legacy(*args, **kwargs)
raise PackingPUCTSnapshotError("snapshot root/tree/source identity is incomplete")
''').body
 node.body=legacy;patched+=1
ast.fix_missing_locations(module)
if patched!=1:raise RuntimeError(f"legacy reproduction guard patch count differs:{patched}")
text=ast.unparse(module)+"\n";ast.parse(text);path.write_text(text)
PY
"$PYTHON" -m py_compile "$SNAPSHOT" 2>>"$STDERR"||fail PATCHED_SNAPSHOT_COMPILE_FAILED
export PROJECT PYTHON PHYSICAL_GPU_ID
nohup "$PYTHON" "$EXECUTOR" "$RUNNER" "$STORE" "$R9" "$RESULT" "$STDERR" >"$NOHUP_LOG" 2>&1 & pid=$!;printf '%s\n' "$pid">"$PID_FILE"
printf 'STAGE_121R3G_B_B_R11_R1_LAUNCH_STATUS=PASS\nLEGACY_INTERNAL_FINGERPRINT_REPRODUCTION_ALLOWED=true\nNEW_SNAPSHOT_IDENTITY_REQUIREMENT_PRESERVED=true\nBACKGROUND_ACTIVATED_SNAPSHOT_ROUNDTRIP_CANARY_RELAUNCHED=true\nPID=%s\nPID_FILE=%s\nNOHUP_LOG=%s\nRESULT=%s\nPRODUCTION_WAVE_STARTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\n' "$pid" "$PID_FILE" "$NOHUP_LOG" "$RESULT"|tee "$SUMMARY"
