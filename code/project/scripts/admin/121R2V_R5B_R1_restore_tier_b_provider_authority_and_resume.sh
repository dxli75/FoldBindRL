#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT="${OUT:-/tmp/a_x}"
RUNNER="$PROJECT/scripts/diagnostics/run_r2v_r5b_tier_b_continuation.py"
PID_FILE="$OUT/121R2V_R5B.pid";NOHUP_LOG="$OUT/121R2V_R5B.nohup"
cd "$PROJECT"
[[ -f "$RUNNER" ]] || { echo "MISSING=$RUNNER" >&2; exit 147; }
cp "$RUNNER" "$OUT/121R2V_R5B_R1_runner.backup.py"

"$PYTHON" - "$RUNNER" <<'PY'
from pathlib import Path
import sys
p=Path(sys.argv[1]);s=p.read_text()
old='verified_path=project/"cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"'
new='verified_path=project/a["verified_contexts"]'
if old not in s:raise RuntimeError('Tier B provider authority anchor absent')
s=s.replace(old,new)
p.write_text(s)
PY
"$PYTHON" -m py_compile "$RUNNER"

# Cold preflight: provider identity must match every rebound Tier B snapshot.
"$PYTHON" - "$PROJECT" "$OUT/121R2V_R5A_wave0_tier_b_rebound_receipts.json" <<'PY'
import json,sys
from pathlib import Path
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
p=Path(sys.argv[1]);receipt=json.loads(Path(sys.argv[2]).read_text());cfg=json.loads((p/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts'];pc=cfg['on_demand_packing'];verified=p/a['verified_contexts']
resolver=StaticGeometryResolver(project_root=p,context_artifact=p/a['context'],verified_context_artifact=verified,field_artifact=p/a['field'],scaffold_root=p/a['scaffold_root'],receptor_path=pc['receptor'])
provider=BBDepOnDemandPackingProvider(project_root=p,resolver=resolver,context_artifact=p/a['context'],verified_context_artifact=verified,index_artifact=pc['rotamer_index_artifact'],geometry_audit_artifact=pc['geometry_audit'],config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,cumulative_probability=.995))
try:
 for row in receipt['snapshots']:
  snap=json.loads(Path(row['rebound_snapshot_path']).read_text())
  if str(snap['packing_provider_id'])!=str(provider.provider_id):raise RuntimeError('Tier B provider identity still differs')
  geometry=resolver.resolve(str(snap['context_id']))
  if str(snap['static_geometry_fingerprint'])!=str(geometry.geometry_fingerprint):raise RuntimeError('Tier B geometry identity differs')
finally:provider.close()
print('TIER_B_PROVIDER_AND_GEOMETRY_PREFLIGHT=PASS')
PY

nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$RUNNER" >"$NOHUP_LOG" 2>&1 &
PID=$!;echo "$PID" >"$PID_FILE"
cat >"$OUT/121R2V_R5B_R1_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R5B_R1_LAUNCH_STATUS=PASS
TIER_B_ORIGINAL_PROVIDER_AUTHORITY_RESTORED=true
TIER_B_PROVIDER_IDENTITY_PREFLIGHT=PASS
TIER_B_STATIC_GEOMETRY_PREFLIGHT=PASS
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
cat "$OUT/121R2V_R5B_R1_LAUNCH_SUMMARY.txt"
