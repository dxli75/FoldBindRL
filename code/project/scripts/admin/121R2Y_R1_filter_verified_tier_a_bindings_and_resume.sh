#!/usr/bin/env bash
set -uo pipefail

main() {
  local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
  local PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
  local DSSP="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
  local ESM="${ESM_FOLD:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
  local T=/tmp/a_x
  local ROOTS="$P/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json"
  local SOURCE_RESULT="$T/121R2X_compatibility_portfolio.json"
  local CONTEXT="$P/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
  local VERIFIED="$P/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json"
  local METRIC="$P/cache/terminal_workplans/9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be.json"
  local SCAFFOLD="$P/resources/scaffold_library/raw/cao_2021/scaffolds"
  local TARGET="$P/resources/targets/pdl1_generic_v1/manifests/target_manifest.json"
  local ADAPT="$T/121R2Y_R1_tier_a_portfolio.json"
  local EWP_R="$T/121R2Y_R1_esmfold_workplan.json"
  local ERUN_R="$T/121R2Y_R1_esmfold_run.json"
  local GATE_R="$T/121R2Y_R1_monomer_gate.json"
  local BOLTZ_R="$T/121R2Y_R1_boltz_workplan.json"
  local STDERR="$T/121R2Y_R1.stderr" LOG="$T/121R2Y_R1_filter_verified_tier_a_bindings_and_resume.log"
  local SUMMARY="$T/121R2Y_R1_SUMMARY.txt"
  local rc=0 portfolio ewp erun gate passed failed bwp='' tasks=0
  : > "$LOG"; : > "$STDERR"
  for x in "$PY" "$DSSP" "$ESM"; do [ -x "$x" ] || { echo "MISSING_EXECUTABLE:$x" > "$STDERR"; rc=1; }; done
  for x in "$ROOTS" "$SOURCE_RESULT" "$CONTEXT" "$VERIFIED" "$METRIC" "$TARGET"; do [ -f "$x" ] || { echo "MISSING:$x" >> "$STDERR"; rc=1; }; done
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R2Y_R1_STATUS=FAIL\nRC=1441\nREASON=PREREQUISITE_MISSING\n' | tee "$SUMMARY"; return 144; }

  "$PY" - "$P" "$SOURCE_RESULT" "$ROOTS" "$VERIFIED" "$ADAPT" <<'PY' >> "$LOG" 2>&1 || rc=$?
import hashlib,json,pathlib,sys
p=pathlib.Path(sys.argv[1]); sr=json.load(open(sys.argv[2])); roots=json.load(open(sys.argv[3])); verified=json.load(open(sys.argv[4])); out=pathlib.Path(sys.argv[5])
src_path=pathlib.Path(sr['cache_path']); src=json.load(open(src_path)); rb={str(x['root_id']):x for x in roots['roots']}; vb={str(x['context_id']):x for x in verified['contexts']}
kept=[]; deferred=[]
for c in src['candidates']:
    row=rb.get(str(c['root_id']))
    if c.get('root_tier')!='TIER_A_VERIFIED_PRIMARY': deferred.append(c['candidate_id']); continue
    vid=str(row.get('verified_context_id','')) if row else ''
    if vid not in vb: raise SystemExit('Tier A root has no authoritative verified context')
    v=vb[vid]
    if v.get('pose_id')!=c.get('pose_id') or v.get('scaffold_id')!=c.get('scaffold_id'): raise SystemExit('Tier A verified geometry binding differs')
    n=dict(c); n['source_context_id']=c.get('context_id'); n['context_id']=vid; kept.append(n)
ids={x['candidate_id'] for x in kept}; req=[]
for r in src['monomer_requests']:
    bound=sorted(set(r['candidate_ids'])&ids)
    if bound: n=dict(r); n['candidate_ids']=bound; req.append(n)
if len(kept)!=6 or len(deferred)!=2 or len(req)!=6: raise SystemExit(f'Tier split differs:{len(kept)}/{len(deferred)}/{len(req)}')
doc=dict(src); doc.update({'bridge_contract':'generation4-wave0-tier-a-verified-terminal-portfolio-v1','candidates':kept,'monomer_requests':req,'selected_candidate_count':6,'unique_monomer_sequence_count':6,'deferred_unverified_candidate_ids':sorted(deferred),'deferred_unverified_candidate_count':2})
payload=json.dumps(doc,sort_keys=True,separators=(',',':')).encode(); sha=hashlib.sha256(payload).hexdigest(); root=p/'cache/mcts_terminal_candidate_portfolios'; root.mkdir(parents=True,exist_ok=True); dest=root/(sha+'.json'); dest.write_bytes(payload) if not dest.exists() else None
out.write_text(json.dumps({'status':'PASS','cache_path':str(dest),'artifact_sha256':sha,'selected_candidate_count':6,'deferred_unverified_candidate_count':2})+'\n')
print('TIER_A_VERIFIED_PORTFOLIO_BINDING=PASS')
PY
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R2Y_R1_STATUS=FAIL\nRC=1441\nREASON=TIER_A_BINDING_FAILED\n' | tee "$SUMMARY"; return 144; }
  portfolio="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$ADAPT")"

  PYTHONPATH="$P/src" "$PY" "$P/scripts/data/build_mcts_portfolio_esmfold_workplan.py" --project-root "$P" --portfolio "$portfolio" --write > "$EWP_R" 2>> "$STDERR" || rc=$?
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R2Y_R1_STATUS=FAIL\nRC=1441\nREASON=ESMFOLD_WORKPLAN_FAILED\n' | tee "$SUMMARY"; return 144; }
  ewp="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$EWP_R")"
  CUDA_VISIBLE_DEVICES=3 PYTHONPATH="$P/src" "$PY" "$P/scripts/run/run_terminal_workplan_esmfold.py" --project-root "$P" --terminal-workplan "$ewp" --esm-fold "$ESM" --mkdssp "$DSSP" --work-root "$T" --physical-gpu-id 3 --request-limit 0 --timeout 7200 --write > "$ERUN_R" 2>> "$STDERR" || rc=$?
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R2Y_R1_STATUS=FAIL\nRC=1441\nREASON=CACHE_BOUND_ESMFOLD_RUN_FAILED\n' | tee "$SUMMARY"; return 144; }
  erun="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$ERUN_R")"

  PYTHONPATH="$P/src" "$PY" "$P/scripts/data/evaluate_mcts_portfolio_monomer_gate.py" --project-root "$P" --portfolio "$portfolio" --esmfold-workplan "$ewp" --esmfold-run "$erun" --context-artifact "$CONTEXT" --verified-context-artifact "$VERIFIED" --metric-source-workplan "$METRIC" --scaffold-root "$SCAFFOLD" --mkdssp "$DSSP" --expected-candidate-count 6 --write > "$GATE_R" 2>> "$STDERR" || rc=$?
  [ "$rc" -eq 0 ] || { printf 'STAGE_121R2Y_R1_STATUS=FAIL\nRC=1441\nREASON=MONOMER_GATE_FAILED\nSTDERR=%s\n' "$STDERR" | tee "$SUMMARY"; return 144; }
  gate="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$GATE_R")"; passed="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$GATE_R")"; failed=$((6-passed))
  if [ "$passed" -gt 0 ]; then
    PYTHONPATH="$P/src" "$PY" "$P/scripts/data/build_mcts_portfolio_boltz2_workplan.py" --project-root "$P" --monomer-gate-artifact "$gate" --metric-source-workplan "$METRIC" --target-manifest "$TARGET" --expected-candidate-count "$passed" --write > "$BOLTZ_R" 2>> "$STDERR" || rc=$?
    [ "$rc" -eq 0 ] || { printf 'STAGE_121R2Y_R1_STATUS=FAIL\nRC=1441\nREASON=BOLTZ_WORKPLAN_FAILED\n' | tee "$SUMMARY"; return 144; }
    bwp="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$BOLTZ_R")"; tasks="$("$PY" -c 'import json,sys;print(json.load(open(sys.argv[1]))["task_count"])' "$BOLTZ_R")"
  fi
  {
    echo 'STAGE_121R2Y_R1_STATUS=PASS'; echo 'TIER_A_VERIFIED_MONOMER_GATE_COMPLETE=true'; echo 'TIER_A_CANDIDATE_COUNT=6'; echo 'TIER_B_DEFERRED_COUNT=2'; echo 'TIER_B_DEFERRED_IS_NEGATIVE=false'; echo "MONOMER_GATE_PASS_COUNT=$passed"; echo "MONOMER_GATE_FAIL_COUNT=$failed"; echo "MONOMER_GATE=$gate"; echo "BOLTZ_WORKPLAN=$bwp"; echo "BOLTZ_TASK_COUNT=$tasks"; echo 'BOLTZ_EXECUTED=false'; echo 'NATIVE_BACKUP_EXECUTED=false'; echo 'REPLAY_BUILT=false'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION'; echo "STDERR=$STDERR"; echo "LOG=$LOG"
  } | tee "$SUMMARY"
}
main "$@"
