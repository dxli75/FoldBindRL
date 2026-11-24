#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-python}"
OUT_ROOT="${OUT_ROOT:-/tmp/a_x}"
TARGET="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R2_production_search_snapshot_output.json"
SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R2_SUMMARY.txt"
STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R2.stderr"
LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R2_add_multi_tree_snapshot_output_to_production_search.log"
BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R2_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$BACKUP"; cp -p "$TARGET" "$BACKUP/"; : >"$STDERR"; : >"$LOG"

set +e
"$PYTHON" - "$TARGET" "$RESULT" <<'PY' 2>"$STDERR" | tee -a "$LOG"
import ast, hashlib, json, sys
from pathlib import Path
path,result_path=map(Path,sys.argv[1:])
text=path.read_text(encoding="utf-8")
ast.parse(text)

import_anchor='from foldbindrl.mcts.packing_puct_executor import ('
if 'from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree' not in text:
    if import_anchor not in text: raise RuntimeError('packing executor import anchor differs')
    text=text.replace(import_anchor,
        'from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree\n'+import_anchor,1)

arg_anchor='    parser.add_argument("--write", action="store_true")'
arg_block='''    parser.add_argument("--snapshot-cycle-id")
    parser.add_argument("--snapshot-run-id")
    parser.add_argument("--snapshot-wave-index", type=int)
    parser.add_argument("--write", action="store_true")'''
if '--snapshot-cycle-id' not in text:
    if arg_anchor not in text: raise RuntimeError('write argument anchor differs')
    text=text.replace(arg_anchor,arg_block,1)

core_anchor='''        core = {
            "contract": PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,'''
snapshot_block='''        snapshot_arguments = (
            args.snapshot_cycle_id, args.snapshot_run_id, args.snapshot_wave_index
        )
        if any(value is not None for value in snapshot_arguments) \\
                and not all(value is not None for value in snapshot_arguments):
            raise PackingPUCTError("tree snapshot identity arguments are incomplete")
        tree_snapshots = []
        if all(value is not None for value in snapshot_arguments):
            tree_snapshots = [snapshot_tree(
                tree=tree, target_id=str(workplan["target_id"]),
                cycle_id=str(args.snapshot_cycle_id), run_id=str(args.snapshot_run_id),
                wave_index=int(args.snapshot_wave_index),
                search_workplan_sha256=workplan_path.stem,
                checkpoint_sha256=provider.checkpoint_path.stem,
            ) for tree in trees]
        core = {
            "contract": PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,'''
if 'snapshot_arguments = (' not in text:
    if core_anchor not in text: raise RuntimeError('search core anchor differs')
    text=text.replace(core_anchor,snapshot_block,1)

results_anchor='''            "novel_terminal_request_count": len(requests), "results": results,
            "terminal_requests": requests,'''
results_new='''            "novel_terminal_request_count": len(requests), "results": results,
            "terminal_requests": requests,
            "tree_snapshot_count": len(tree_snapshots),
            "tree_snapshots": tree_snapshots,
            "tree_snapshot_fingerprints": sorted(
                str(value["snapshot_fingerprint"]) for value in tree_snapshots
            ),'''
if '"tree_snapshot_count": len(tree_snapshots)' not in text:
    if results_anchor not in text: raise RuntimeError('terminal request result anchor differs')
    text=text.replace(results_anchor,results_new,1)

ast.parse(text); path.write_text(text,encoding="utf-8")
out={"contract":"stage121r3g-b-b-r20-r4-r2-production-search-snapshot-output-v1",
 "status":"PASS","target":str(path),
 "target_source_sha256":hashlib.sha256(path.read_bytes()).hexdigest(),
 "multi_tree_snapshot_output_ready":True,"snapshot_identity_arguments_required_together":True,
 "legacy_call_compatibility_preserved":True,"gpu_search_executed":False,
 "model_and_checkpoint_changed":False,"training_resumed":False,
 "next_stage":"121R3G_B_B_R20_R4_R3_PATCH_PRODUCTION_RUNNER_MULTI_TREE_TRANSACTION_AND_STOP_BOUNDARY"}
result_path.write_text(json.dumps(out,sort_keys=True,separators=(",",":"))+"\n")
print(json.dumps(out,sort_keys=True))
PY
PATCH_RC=${PIPESTATUS[0]}
if [[ "$PATCH_RC" -eq 0 ]]; then
  PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" "$PYTHON" "$TARGET" --help >>"$LOG" 2>>"$STDERR"
  HELP_RC=$?
else HELP_RC=1; fi
set -e
if [[ "$PATCH_RC" -ne 0 || "$HELP_RC" -ne 0 ]]; then
 cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R4_R2_STATUS=FAIL
RC=15242
PATCH_RC=$PATCH_RC
HELP_RC=$HELP_RC
REASON=PRODUCTION_SEARCH_MULTI_TREE_SNAPSHOT_PATCH_FAILED
GPU_SEARCH_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
BACKUP=$BACKUP
STDERR=$STDERR
LOG=$LOG
EOF
 cat "$SUMMARY"; exit 152
fi
cat >"$SUMMARY" <<EOF
STAGE_121R3G_B_B_R20_R4_R2_STATUS=PASS
PRODUCTION_SEARCH_MULTI_TREE_SNAPSHOT_OUTPUT_READY=true
SNAPSHOT_IDENTITY_ARGUMENTS_REQUIRED_TOGETHER=true
LEGACY_CALL_COMPATIBILITY_PRESERVED=true
GPU_SEARCH_EXECUTED=false
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
TARGET=$TARGET
RESULT=$RESULT
NEXT_STAGE=121R3G_B_B_R20_R4_R3_PATCH_PRODUCTION_RUNNER_MULTI_TREE_TRANSACTION_AND_STOP_BOUNDARY
BACKUP=$BACKUP
LOG=$LOG
EOF
cat "$SUMMARY"
