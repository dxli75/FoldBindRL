#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" T=/tmp/a_x rc=0
 local RUN="$P/cache/boltz2_complex_runs/04dbb2f4e7d8f7947d8a3c03784bd07f631d174c75d649df042c11affccacbbc.json" WP="$P/cache/boltz2_complex_workplans/b281a00cdace696cb5e1cc2d4756f0d40cd1798e8a8c65fb77dc2ad9f0dae841.json" GATE="$P/cache/mcts_portfolio_monomer_gates/2bce817ed9f244e6fd1fbc76e041c4d69e62020adf46ab5c3150f6240e936573.json" MAN="$P/resources/targets/pdl1_generic_v1/manifests/target_manifest.json" PATCH="$P/resources/target_patches/pdl1_generic_v1/design_patch.yaml" IE="$P/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py" VE="$P/scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
 local IR="$T/121R3A_complex_interface_evidence.json" VR="$T/121R3A_complex_validity_gate.json" STDERR="$T/121R3A.stderr" SUMMARY="$T/121R3A_SUMMARY.txt" LOG="$T/121R3A_build_wave0_complex_interface_evidence_and_validity_gate.log"
 :>"$LOG";:>"$STDERR"
 for x in "$PY" "$RUN" "$WP" "$GATE" "$MAN" "$PATCH" "$IE" "$VE";do [ -e "$x" ]||rc=1;done;[ "$rc" -eq 0 ]||{ printf 'STAGE_121R3A_STATUS=FAIL\nRC=146\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 146;}
 PYTHONPATH="$P/src" "$PY" "$IE" --project-root "$P" --boltz-run-artifact "$RUN" --boltz-workplan "$WP" --monomer-gate-artifact "$GATE" --target-manifest "$MAN" --target-patch "$PATCH" --expected-candidate-count 6 --write >"$IR" 2>>"$STDERR"||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3A_STATUS=FAIL\nRC=146\nREASON=COMPLEX_INTERFACE_EVIDENCE_FAILED\nSTDERR=%s\n' "$STDERR"|tee "$SUMMARY";return 146;}
 local interface;interface="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$IR")"
 PYTHONPATH="$P/src" "$PY" "$VE" --project-root "$P" --interface-evidence-artifact "$interface" --expected-candidate-count 6 --write >"$VR" 2>>"$STDERR"||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3A_STATUS=FAIL\nRC=146\nREASON=COMPLEX_VALIDITY_GATE_FAILED\nSTDERR=%s\n' "$STDERR"|tee "$SUMMARY";return 146;}
 local validity pass fail;validity="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$VR")";pass="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["validity_pass_count"])' "$VR")";fail=$((6-pass))
 "$PY" - "$IR" "$VR" <<'PY' >>"$LOG" 2>&1||rc=$?
import json,sys
i=json.load(open(sys.argv[1]));v=json.load(open(sys.argv[2]))
assert i['status']=='PASS' and i['candidate_count']==6 and i['roundtrip_verified'] is True
assert v['status']=='PASS' and v['candidate_count']==6 and v['validity_pass_count']+v['validity_fail_count']==6 and v['roundtrip_verified'] is True
print('WAVE0_COMPLEX_INTERFACE_AND_VALIDITY_AUDIT=PASS')
PY
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R3A_STATUS=FAIL\nRC=146\nREASON=POST_BUILD_AUDIT_FAILED\n'|tee "$SUMMARY";return 146;}
 { echo 'STAGE_121R3A_STATUS=PASS';echo 'WAVE0_COMPLEX_INTERFACE_EVIDENCE_COMPLETE=true';echo 'WAVE0_COMPLEX_VALIDITY_GATE_COMPLETE=true';echo 'BOLTZ_CANDIDATE_COUNT=6';echo "VALIDITY_PASS_COUNT=$pass";echo "VALIDITY_FAIL_COUNT=$fail";echo "INTERFACE_EVIDENCE=$interface";echo "VALIDITY_GATE=$validity";echo 'TERMINAL_REWARD_BUILT=false';echo 'NATIVE_BACKUP_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R3B_BUILD_INTERFACE_CHEMISTRY_ANCHOR_REALIZATION_AND_TERMINAL_REWARD';echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
