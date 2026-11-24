#!/usr/bin/env bash
set -uo pipefail
main(){
 local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}" PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}" DSSP="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}" T=/tmp/a_x rc=0
 local COMPAT="$T/121R2X_compatibility_portfolio.json" ROOTS="$P/cache/generation4_mcts_root_portfolios/afddc992110dca90b916f94b48d5ba4eb0890712003f1d357c4ed2c3e8e58c0d.json" BASEV="$P/cache/rotamer_verified_contexts/9ba0b72f635d486256dbba87945c44e7fec87a54bcebd7ff7edc7017ab9e0f89.json" TIERB="$P/cache/generation4_tier_b_verified_context_bindings/1b3d066c8fe28cf56ae65ce73c111668148e7a8b09f74684113934a3509ef001.json"
 local EWP="$P/cache/mcts_portfolio_esmfold_workplans/625c919ce40a1e135a19be7cdd7fd8928930531a776e03fbaafbbb46a8256774.json" ERUN="$P/cache/terminal_esmfold_runs/4fa2ddae119857bac5a615d921049c59b80fa57955ea93d10ffe616c29a6effe.json" CONTEXT="$P/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json" METRIC="$P/cache/terminal_workplans/9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be.json" SCAFFOLD="$P/resources/scaffold_library/raw/cao_2021/scaffolds" TARGET="$P/resources/targets/pdl1_generic_v1/manifests/target_manifest.json"
 local BUILD="$T/121R2Y_R6_combined_bindings.json" GATE_R="$T/121R2Y_R6_monomer_gate.json" BOLTZ_R="$T/121R2Y_R6_boltz_workplan.json" STDERR="$T/121R2Y_R6.stderr" SUMMARY="$T/121R2Y_R6_SUMMARY.txt" LOG="$T/121R2Y_R6_build_combined_verified_portfolio_and_boltz_workplan.log"
 :>"$LOG";:>"$STDERR"
 for x in "$PY" "$DSSP";do [ -x "$x" ]||rc=1;done;for x in "$COMPAT" "$ROOTS" "$BASEV" "$TIERB" "$EWP" "$ERUN" "$CONTEXT" "$METRIC" "$TARGET";do [ -f "$x" ]||rc=1;done;[ -d "$SCAFFOLD" ]||rc=1
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=PREREQUISITE_MISSING\n'|tee "$SUMMARY";return 144;}
 "$PY" - "$P" "$COMPAT" "$ROOTS" "$BASEV" "$TIERB" "$BUILD" >>"$LOG" 2>>"$STDERR" <<'PY' || rc=$?
import hashlib,json,os,pathlib,sys,tempfile
p=pathlib.Path(sys.argv[1]);cr=json.load(open(sys.argv[2]));portfolio=json.load(open(cr['cache_path']));roots=json.load(open(sys.argv[3]));base=json.load(open(sys.argv[4]));tb=json.load(open(sys.argv[5]));out=pathlib.Path(sys.argv[6])
def canon(x):return json.dumps(x,sort_keys=True,separators=(',',':'),ensure_ascii=False).encode()
if len(portfolio['candidates'])!=8 or len(base['contexts'])!=10 or len(tb['contexts'])!=2:raise RuntimeError('combined source inventory differs')
rb={str(x['root_id']):x for x in roots['roots']};base_by={str(x['context_id']):x for x in base['contexts']};tb_by={str(x['candidate_id']):x for x in tb['candidate_bindings']}
source_doc=json.load(open(p/'cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json'));source_by={str(x['context_id']):x for x in source_doc['contexts']};tierb_contexts=[]
for raw in tb['contexts']:
 v=dict(raw);source=source_by.get(str(v['source_context_id']))
 if source is None or str(source['pose_id'])!=str(v['pose_id']) or str(source['scaffold_id'])!=str(v['scaffold_id']):raise RuntimeError('Tier B verified/source pose identity differs')
 v['scaffold_static_id']=str(source['scaffold_static_id']);tierb_contexts.append(v)
allctx=list(base['contexts'])+tierb_contexts;candidate_ids=set();counts={'TIER_A':0,'TIER_B':0};combined=[]
for c in portfolio['candidates']:
 cid=str(c['candidate_id']);root=rb[str(c['root_id'])];n=dict(c);n['source_context_id']=str(c['context_id'])
 if c['root_tier']=='TIER_A_VERIFIED_PRIMARY':
  vid=str(root['verified_context_id']);v=base_by[vid];counts['TIER_A']+=1
 else:
  b=tb_by[cid];vid=str(b['verified_context_id']);counts['TIER_B']+=1
  if b['sequence']!=c['sequence'] or b['pose_id']!=c['pose_id']:raise RuntimeError('Tier B candidate binding differs')
 n['context_id']=vid;combined.append(n);candidate_ids.add(cid)
if counts!={'TIER_A':6,'TIER_B':2} or len(candidate_ids)!=8:raise RuntimeError('combined tier accounting differs')
vdoc=dict(base);vdoc['contexts']=allctx;vdoc['context_count']=len(allctx);vdoc['generation4_terminal_tier_b_binding_sha256']=pathlib.Path(sys.argv[5]).stem;vdoc['collection_fingerprint']=hashlib.sha256(canon({'contexts':allctx,'source':pathlib.Path(sys.argv[4]).stem,'tier_b':pathlib.Path(sys.argv[5]).stem})).hexdigest();vdoc.pop('artifact_sha256',None)
vpayload=canon(vdoc);vsha=hashlib.sha256(vpayload).hexdigest();vroot=p/'cache/rotamer_verified_contexts';vpath=vroot/(vsha+'.json');vpath.write_bytes(vpayload) if not vpath.exists() else None
pdoc=dict(portfolio);pdoc['candidates']=combined;pdoc['bridge_contract']='generation4-wave0-combined-eight-candidate-verified-portfolio-v1';pdoc['combined_verified_context_artifact_sha256']=vsha;pdoc['portfolio_fingerprint']=str(portfolio.get('portfolio_fingerprint') or portfolio.get('source_generation4_portfolio_sha256') or '');
if not pdoc['portfolio_fingerprint']:raise RuntimeError('source portfolio provenance fingerprint absent')
ppayload=canon(pdoc);psha=hashlib.sha256(ppayload).hexdigest();proot=p/'cache/mcts_terminal_candidate_portfolios';ppath=proot/(psha+'.json');ppath.write_bytes(ppayload) if not ppath.exists() else None
result={'status':'PASS','portfolio':str(ppath),'portfolio_sha256':psha,'verified_contexts':str(vpath),'verified_contexts_sha256':vsha,'candidate_count':8,'tier_a_count':6,'tier_b_count':2};out.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
PY
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=COMBINED_BINDING_BUILD_FAILED\n'|tee "$SUMMARY";return 144;}
 local portfolio verified gate passed failed bwp='' tasks=0;portfolio="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["portfolio"])' "$BUILD")";verified="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["verified_contexts"])' "$BUILD")"
 local REBOUND_EWP_R="$T/121R2Y_R6_R2_esmfold_workplan.json" REBOUND_ERUN_R="$T/121R2Y_R6_R2_esmfold_run.json" ESM="${ESM_FOLD:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
 [ -x "$ESM" ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=ESMFOLD_EXECUTABLE_MISSING\n'|tee "$SUMMARY";return 144;}
 PYTHONPATH="$P/src" "$PY" "$P/scripts/data/build_mcts_portfolio_esmfold_workplan.py" --project-root "$P" --portfolio "$portfolio" --write >"$REBOUND_EWP_R" 2>>"$STDERR"||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=REBOUND_ESMFOLD_WORKPLAN_FAILED\n'|tee "$SUMMARY";return 144;}
 EWP="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$REBOUND_EWP_R")"
 CUDA_VISIBLE_DEVICES="${PHYSICAL_GPU_ID:-3}" PYTHONPATH="$P/src" "$PY" "$P/scripts/run/run_terminal_workplan_esmfold.py" --project-root "$P" --terminal-workplan "$EWP" --esm-fold "$ESM" --mkdssp "$DSSP" --work-root "$T" --physical-gpu-id "${PHYSICAL_GPU_ID:-3}" --request-limit 0 --timeout 7200 --write >"$REBOUND_ERUN_R" 2>>"$STDERR"||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=CACHE_REBOUND_ESMFOLD_RUN_FAILED\n'|tee "$SUMMARY";return 144;}
 ERUN="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$REBOUND_ERUN_R")"
 PYTHONPATH="$P/src" "$PY" "$P/scripts/data/evaluate_mcts_portfolio_monomer_gate.py" --project-root "$P" --portfolio "$portfolio" --esmfold-workplan "$EWP" --esmfold-run "$ERUN" --context-artifact "$CONTEXT" --verified-context-artifact "$verified" --metric-source-workplan "$METRIC" --scaffold-root "$SCAFFOLD" --mkdssp "$DSSP" --expected-candidate-count 8 --write >"$GATE_R" 2>>"$STDERR"||rc=$?
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=COMBINED_MONOMER_GATE_FAILED\nSTDERR=%s\n' "$STDERR"|tee "$SUMMARY";return 144;}
 gate="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$GATE_R")";passed="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$GATE_R")";failed="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_fail_count"])' "$GATE_R")"
 if [ "$passed" -gt 0 ];then PYTHONPATH="$P/src" "$PY" "$P/scripts/data/build_mcts_portfolio_boltz2_workplan.py" --project-root "$P" --monomer-gate-artifact "$gate" --metric-source-workplan "$METRIC" --target-manifest "$TARGET" --expected-candidate-count "$passed" --write >"$BOLTZ_R" 2>>"$STDERR"||rc=$?;fi
 [ "$rc" -eq 0 ]||{ printf 'STAGE_121R2Y_R6_STATUS=FAIL\nRC=1446\nREASON=COMBINED_BOLTZ_WORKPLAN_FAILED\n'|tee "$SUMMARY";return 144;}
 if [ "$passed" -gt 0 ];then bwp="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["cache_path"])' "$BOLTZ_R")";tasks="$($PY -c 'import json,sys;print(json.load(open(sys.argv[1]))["task_count"])' "$BOLTZ_R")";fi
 { echo 'STAGE_121R2Y_R6_STATUS=PASS';echo 'COMBINED_WAVE0_VERIFIED_PORTFOLIO_READY=true';echo 'CANDIDATE_COUNT=8';echo 'TIER_A_CANDIDATE_COUNT=6';echo 'TIER_B_CANDIDATE_COUNT=2';echo 'ESMFOLD_RESULTS_REUSED=true';echo "MONOMER_GATE_PASS_COUNT=$passed";echo "MONOMER_GATE_FAIL_COUNT=$failed";echo "MONOMER_GATE=$gate";echo 'BOLTZ_WORKPLAN_READY=true';echo "BOLTZ_TASK_COUNT=$tasks";echo "BOLTZ_WORKPLAN=$bwp";echo 'BOLTZ_EXECUTED=false';echo 'MODEL_AND_CHECKPOINT_CHANGED=false';echo 'TRAINING_RESUMED=false';echo 'NEXT_STAGE=121R2Z_EXECUTE_WAVE0_BOLTZ_COMPLEX_EVALUATION';echo "LOG=$LOG";}|tee "$SUMMARY"
}
main "$@"
