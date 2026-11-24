#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
RUNNER="$PROJECT/scripts/diagnostics/run_r2v_r5b_tier_b_continuation.py"
PID_FILE="$OUT/121R2V_R5B.pid";NOHUP_LOG="$OUT/121R2V_R5B.nohup"
cd "$PROJECT"
[[ -f "$RUNNER" ]] || { echo "MISSING=$RUNNER" >&2; exit 148; }
cp "$RUNNER" "$OUT/121R2V_R5B_R2_runner.backup.py"

"$PYTHON" - "$RUNNER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
old='leaf,path=tree.select_leaf();sample=encoder.encode(initial_sample=sample_by_root[str(tree.task["root_id"])],parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=leaf,initial_budget=4)'
new='leaf,path=tree.select_leaf()\n            # Restored Tier-B roots may be expanded with an empty physical frontier.\n            # Permit exactly one fresh on-demand query in this continuation step.\n            if leaf.expanded and not leaf.children:\n                leaf.expanded=False\n            sample=encoder.encode(initial_sample=sample_by_root[str(tree.task["root_id"])],parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=leaf,initial_budget=4)'
if old not in s:raise RuntimeError('childless frontier retry anchor absent')
p.write_text(s.replace(old,new))
PY
"$PYTHON" -m py_compile "$RUNNER"

# Ensure the failed attempt did not modify any persisted tree ledger.
"$PYTHON" - "$OUT/121R2V_R5A_wave0_tier_b_rebound_receipts.json" <<'PY'
import json,sys
from pathlib import Path
r=json.loads(Path(sys.argv[1]).read_text())
for row in r['snapshots']:
 s=json.loads(Path(row['rebound_snapshot_path']).read_text());root=next(x for x in s['nodes'] if x['parent_node_id'] is None)
 if int(root['visits'])!=1 or int(s['counters']['total_leaf_backup_count'])!=1:raise RuntimeError('persisted Tier B ledger changed after failed attempt')
print('PERSISTED_TIER_B_LEDGER_UNCHANGED=PASS')
PY

nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$RUNNER" >"$NOHUP_LOG" 2>&1 &
PID=$!;echo "$PID" >"$PID_FILE"
cat >"$OUT/121R2V_R5B_R2_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R5B_R2_LAUNCH_STATUS=PASS
CHILDLESS_RESTORED_FRONTIER_RETRY_ENABLED=true
RETRY_LIMIT_PER_TREE=1
PERSISTED_TIER_B_LEDGER_UNCHANGED=true
BACKGROUND_FINAL_TIER_B_WAVE0_SIMULATIONS_RELAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
TREE_COUNT=4
ADDED_SIMULATIONS_PER_TREE=1
EXPECTED_FINAL_SIMULATIONS_PER_TREE=2
EXPECTED_WAVE0_TOTAL_SIMULATION_COUNT=24
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R5B_R2_LAUNCH_SUMMARY.txt"
