#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:?}; PYTHON=${PYTHON:?}; RUN_ROOT=${RUN_ROOT:?}
CONFIG=$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json
ERR=$RUN_ROOT/47_reward_tail.stderr; : >"$ERR"
get(){ "$PYTHON" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d[sys.argv[2]])' "$1" "$2"; }
cfg(){ "$PYTHON" - "$CONFIG" "$1" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
for k in sys.argv[2].split('.'): d=d[k]
print(d)
PY
}
passpath(){ "$PYTHON" -c 'import json,sys;d=json.load(open(sys.argv[1]));assert d.get("status")=="PASS";print(d[sys.argv[2]])' "$1" "$2"; }
PORT_RESULT=$RUN_ROOT/02_terminal_portfolio.json; ESM_WP_RESULT=$RUN_ROOT/03_esmfold_workplan.json; ESM_RESULT=$RUN_ROOT/04_esmfold_run.json
PORT=$(passpath "$PORT_RESULT" portfolio); FANOUT=$(passpath "$PORT_RESULT" fanout); COUNT=$(get "$PORT_RESULT" physical_candidate_count)
ESM_WP=$(passpath "$ESM_WP_RESULT" cache_path); ESM=$(passpath "$ESM_RESULT" cache_path)
CONTEXT=$PROJECT/$(cfg artifacts.context); VERIFIED_RESULT=$RUN_ROOT/05_monomer_reference_alias.json; if [[ ! -f "$VERIFIED_RESULT" ]]; then "$PYTHON" "$PROJECT/scripts/data/build_generation4_monomer_reference_bindings.py" --project "$PROJECT" --portfolio "$PORT" --source-contexts "$CONTEXT" --base-verified "$PROJECT/$(cfg artifacts.verified_contexts)" --output "$VERIFIED_RESULT" 2>>"$ERR"; fi; VERIFIED=$(passpath "$VERIFIED_RESULT" artifact); METRIC=$PROJECT/$(cfg artifacts.metric_source_workplan); SCAFFOLD=$PROJECT/$(cfg artifacts.scaffold_root); TARGET=$PROJECT/$(cfg artifacts.target_manifest); PATCH=$PROJECT/$(cfg artifacts.target_patch); MKDSSP=$(cfg mkdssp)
MON=$RUN_ROOT/05_monomer_gate.json
if [[ ! -f "$MON" ]] || ! grep -q '"status": "PASS"' "$MON"; then "$PYTHON" "$PROJECT/scripts/data/evaluate_mcts_portfolio_monomer_gate.py" --project-root "$PROJECT" --portfolio "$PORT" --esmfold-workplan "$ESM_WP" --esmfold-run "$ESM" --context-artifact "$CONTEXT" --verified-context-artifact "$VERIFIED" --metric-source-workplan "$METRIC" --scaffold-root "$SCAFFOLD" --mkdssp "$MKDSSP" --expected-candidate-count "$COUNT" --write >"$MON" 2>>"$ERR"; fi
MONA=$(passpath "$MON" cache_path); PASS=$(get "$MON" monomer_gate_pass_count)
BWP=$RUN_ROOT/06_boltz_workplan.json
if [[ ! -f "$BWP" ]]; then "$PYTHON" "$PROJECT/scripts/data/build_mcts_portfolio_boltz2_workplan.py" --project-root "$PROJECT" --monomer-gate-artifact "$MONA" --metric-source-workplan "$METRIC" --target-manifest "$TARGET" --expected-candidate-count "$PASS" --write >"$BWP" 2>>"$ERR"; fi
BWPA=$(passpath "$BWP" cache_path); BR=$RUN_ROOT/07_boltz2.json
if [[ ! -f "$BR" ]]; then "$PYTHON" "$PROJECT/scripts/run/run_boltz2_complex_workplan.py" --project-root "$PROJECT" --workplan "$BWPA" --boltz-python "$(cfg boltz_python)" --boltz-executable "$(cfg boltz_executable)" --boltz-cache "$(cfg boltz_cache)" --work-root "$RUN_ROOT/boltz_work" --physical-gpu-id 3 --task-limit 0 --timeout "$(cfg boltz2.timeout_seconds)" --write >"$BR" 2>>"$ERR"; fi
BRA=$(passpath "$BR" cache_path); IN=$RUN_ROOT/08_interface.json
if [[ ! -f "$IN" ]]; then "$PYTHON" "$PROJECT/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py" --project-root "$PROJECT" --boltz-run-artifact "$BRA" --boltz-workplan "$BWPA" --monomer-gate-artifact "$MONA" --target-manifest "$TARGET" --target-patch "$PATCH" --expected-candidate-count "$PASS" --write >"$IN" 2>>"$ERR"; fi
INA=$(passpath "$IN" cache_path); VA=$RUN_ROOT/09_validity.json
if [[ ! -f "$VA" ]]; then "$PYTHON" "$PROJECT/scripts/data/cache_mcts_portfolio_complex_validity_gate.py" --project-root "$PROJECT" --interface-evidence-artifact "$INA" --expected-candidate-count "$PASS" --write >"$VA" 2>>"$ERR"; fi
VAA=$(passpath "$VA" cache_path); VP=$(get "$VA" validity_pass_count); CH=$RUN_ROOT/10_chemistry.json
if [[ ! -f "$CH" ]]; then "$PYTHON" "$PROJECT/scripts/data/cache_mcts_portfolio_interface_chemistry.py" --project-root "$PROJECT" --interface-evidence-artifact "$INA" --validity-gate-artifact "$VAA" --target-manifest "$TARGET" --target-patch "$PATCH" --expected-passing-count "$VP" --write >"$CH" 2>>"$ERR"; fi
CHA=$(passpath "$CH" cache_path); AN=$RUN_ROOT/11_anchor.json
if [[ ! -f "$AN" ]]; then "$PYTHON" "$PROJECT/scripts/data/build_raw_packing_bound_anchor_realization.py" --project-root "$PROJECT" --chemistry-artifact "$CHA" --validity-gate-artifact "$VAA" --expected-candidate-count "$VP" --write >"$AN" 2>>"$ERR"; fi
ANA=$(passpath "$AN" cache_path); TE=$RUN_ROOT/12_terminal_reward.json
if [[ ! -f "$TE" ]]; then "$PYTHON" "$PROJECT/scripts/data/cache_mcts_portfolio_terminal_evaluations.py" --project-root "$PROJECT" --portfolio-artifact "$PORT" --monomer-gate-artifact "$MONA" --interface-evidence-artifact "$INA" --validity-gate-artifact "$VAA" --chemistry-artifact "$CHA" --anchor-realization-artifact "$ANA" --expected-candidate-count "$COUNT" --write >"$TE" 2>>"$ERR"; fi
TEA=$(passpath "$TE" cache_path); FO=$RUN_ROOT/13_reward_fanout.json
if [[ ! -f "$FO" ]]; then "$PYTHON" "$PROJECT/scripts/data/build_generation4_terminal_reward_fanout_plan.py" --project-root "$PROJECT" --fanout "$FANOUT" --terminal-evaluation "$TEA" --write >"$FO" 2>>"$ERR"; fi
FOA=$(passpath "$FO" cache_path)
"$PYTHON" - "$RUN_ROOT/reward_stages.complete.json" "$COUNT" "$PASS" "$VP" "$TEA" "$FOA" <<'PY'
import json,sys
open(sys.argv[1],'w').write(json.dumps({'status':'PASS','physical_candidate_count':int(sys.argv[2]),'monomer_pass_count':int(sys.argv[3]),'validity_pass_count':int(sys.argv[4]),'terminal_evaluation':sys.argv[5],'reward_fanout':sys.argv[6]},sort_keys=True)+'\n')
PY
while [[ ! -f /tmp/a_x/121R3G_B_B_R48_wave1_atomic_write_plan.json ]]; do printf '{"status":"WAITING_R48_ATOMIC_WRITE_ADAPTER"}\n' >"$RUN_ROOT/atomic_write.wait.json"; sleep 10; done
"$PYTHON" - /tmp/a_x/121R3G_B_B_R48_wave1_atomic_write_plan.json <<'PY'
import json,subprocess,sys
p=json.load(open(sys.argv[1])); r=subprocess.run(p['argv']); raise SystemExit(r.returncode)
PY
