#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local IE="$P/cache/mcts_portfolio_complex_interface_evidence/787b44a4082ed15569c3826ac8fa69eb27cd15b5c62c5348abea53aa3e8dbea5.json" VG="$P/cache/mcts_portfolio_complex_validity_gates/81391bfa775b35c01cb1be3908bf22960d6058074c1196c4f213256f4d9294c1.json" MAN="$P/resources/targets/pdl1_generic_v1/manifests/target_manifest.json" PATCH="$P/resources/target_patches/pdl1_generic_v1/design_patch.yaml" BUILDER="$P/scripts/data/cache_mcts_portfolio_interface_chemistry.py" RESULT="$T/121R3B_interface_chemistry.json" STDERR="$T/121R3B_interface_chemistry.stderr" SUMMARY="$T/121R3B_SUMMARY.txt" LOG="$T/121R3B_build_wave0_interface_chemistry.log"
 :>"$LOG";:>"$STDERR";for x in "$PY" "$IE" "$VG" "$MAN" "$PATCH" "$BUILDER";do [ -e "$x" ]||rc=1;done
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3B_STATUS=FAIL\nRC=147\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 147;}
 PYTHONPATH="$P/src" "$PY" "$BUILDER" --project-root "$P" --interface-evidence-artifact "$IE" --validity-gate-artifact "$VG" --target-manifest "$MAN" --target-patch "$PATCH" --expected-passing-count 3 --write >"$RESULT" 2>"$STDERR"||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3B_STATUS=FAIL\nRC=147\nREASON=INTERFACE_CHEMISTRY_FAILED\nSTDERR=%s\n' "$STDERR"|tee "$SUMMARY";return 147;}
 local art count;art="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$RESULT")";count="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["candidate_count"])' "$RESULT")"
 "$PY" - "$RESULT" <<'PY' >>"$LOG" 2>&1||rc=$?
import json,sys
v=json.load(open(sys.argv[1]));assert v['status']=='PASS' and v['candidate_count']==3 and v['roundtrip_verified'] is True
print('WAVE0_INTERFACE_CHEMISTRY_AUDIT=PASS')
PY
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3B_STATUS=FAIL\nRC=147\nREASON=INTERFACE_CHEMISTRY_AUDIT_FAILED\n'|tee "$SUMMARY";return 147;}
 { echo 'STAGE_121R3B_STATUS=PASS';echo 'WAVE0_INTERFACE_CHEMISTRY_COMPLETE=true';echo "CHEMISTRY_CANDIDATE_COUNT=$count";echo "INTERFACE_CHEMISTRY=$art";echo 'ANCHOR_REALIZATION_BUILT=false';echo 'TERMINAL_REWARD_BUILT=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3C_BUILD_ANCHOR_REALIZATION_AND_TERMINAL_REWARD';echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
