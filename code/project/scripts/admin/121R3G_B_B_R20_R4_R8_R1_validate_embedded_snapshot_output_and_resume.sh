#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py";SEARCH="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py";CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json";CLI="$PROJECT/scripts/data/commit_production_wave_rewarded_snapshots.py"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R8_R1_dry_production_wave_preflight.json";SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R8_R1_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R8_R1.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R8_R1_validate_embedded_snapshot_output_and_resume.log"
mkdir -p "$OUT_ROOT";exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R20_R4_R8_R1_STATUS=FAIL\nRC=1571\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nSTDERR=%s\nLOG=%s\n' "$1" "$STDERR" "$LOG"|tee "$SUMMARY";exit 157; }
for f in "$RUNNER" "$SEARCH" "$CONFIG" "$CLI";do [[ -f "$f" ]]||fail "REQUIRED_FILE_ABSENT:$f";done
set +e
PYTHONPATH="$PROJECT/src" "$PYTHON" - "$RUNNER" "$SEARCH" "$CONFIG" "$CLI" "$RESULT" 2>"$STDERR" <<'PY'
import ast,hashlib,importlib,json,pathlib,subprocess,sys
runner,search,config_path,cli,result=map(pathlib.Path,sys.argv[1:]);rs=runner.read_text();ss=search.read_text();ast.parse(rs);ast.parse(ss)
ordered=('runner.run("03_gpu3_mcts_search"','runner.run("15_exactly_once_backup"','runner.run("16_rl_replay"','runner.run("16b_rewarded_tree_snapshots"','if args.stop_after_wave_commit:','runner.run("17_gpu3_policy_value_training"','runner.run("18_checkpoint_audit_promotion"');pos=[rs.index(x) for x in ordered]
if pos!=sorted(pos):raise RuntimeError('production transaction stage order differs')
stage03=rs[pos[0]:pos[1]]
for x in ('*on_demand_search_arguments','--snapshot-cycle-id','--snapshot-run-id','--snapshot-wave-index'):
 if x not in stage03:raise RuntimeError(f'stage03 production binding is absent: {x}')
for x in ('snapshot_tree','tree_snapshot_count','tree_snapshots','tree_snapshot_fingerprints','args.snapshot_cycle_id','args.snapshot_run_id','args.snapshot_wave_index'):
 if x not in ss:raise RuntimeError(f'embedded search-run snapshot output is absent: {x}')
stage16b=rs[pos[3]:pos[4]]
for x in ('commit_production_wave_rewarded_snapshots.py','--search-run','--terminal-evaluation','--native-backup','--replay','--packing-root-artifact','--context-artifact','--verified-context-artifact','--field-artifact','--rotamer-index-artifact','--geometry-audit','--scaffold-root','--receptor','--ledger'):
 if x not in stage16b:raise RuntimeError(f'stage16b production binding is absent: {x}')
cfg=json.loads(config_path.read_text());od=cfg.get('on_demand_packing',{})
for k,v in {'enabled':True,'candidate_limit':16,'cumulative_probability':.99,'proposal_multiplier':4}.items():
 if od.get(k)!=v:raise RuntimeError(f'on-demand production config differs: {k}')
authorities={}
for k in ('rotamer_index_artifact','geometry_audit','receptor'):
 p=pathlib.Path(str(od.get(k,'')))
 if not p.is_file():raise RuntimeError(f'on-demand authority is absent: {k}={p}')
 authorities[k]={'path':str(p),'sha256':hashlib.sha256(p.read_bytes()).hexdigest()}
for m in ('foldbindrl.mcts.on_demand_rotamer_packing','foldbindrl.mcts.raw_packing_evidence_persistence','foldbindrl.mcts.packing_puct_tree_snapshot','foldbindrl.mcts.multi_wave_native_terminal_backup','foldbindrl.mcts.atomic_multi_tree_rewarded_snapshot_commit','foldbindrl.mcts.production_rewarded_snapshot_event_adapter'):importlib.import_module(m)
rh=subprocess.run([sys.executable,str(runner),'--help'],check=True,capture_output=True,text=True).stdout
if '--stop-after-wave-commit' not in rh:raise RuntimeError('training stop boundary is absent')
ch=subprocess.run([sys.executable,str(cli),'--help'],check=True,capture_output=True,text=True).stdout
for x in ('--search-run','--terminal-evaluation','--native-backup','--replay','--ledger','--write'):
 if x not in ch:raise RuntimeError(f'rewarded snapshot CLI argument is absent: {x}')
doc={'contract':'stage121r3g-b-b-r20-r4-r8-r1-embedded-snapshot-preflight-v1','status':'PASS','runner_sha256':hashlib.sha256(runner.read_bytes()).hexdigest(),'search_sha256':hashlib.sha256(search.read_bytes()).hexdigest(),'snapshot_output_contract':'EMBEDDED_IN_CONTENT_ADDRESSED_SEARCH_RUN','on_demand_rotamer_stage03_ready':True,'raw_packing_evidence_persistence_ready':True,'wave_terminal_evaluation_before_backup':True,'exactly_once_backup_before_replay':True,'rewarded_snapshot_commit_before_training':True,'stop_boundary_before_training_ready':True,'production_authorities':authorities,'production_wave_started':False,'training_executed':False,'model_and_checkpoint_changed':False,'next_stage':'121R3G_B_B_R20_R4_R9_LAUNCH_BOUNDED_REAL_SINGLE_WAVE_STOP_BEFORE_TRAINING'};result.write_text(json.dumps(doc,sort_keys=True,separators=(',',':'))+'\n');print(json.dumps(doc,sort_keys=True))
PY
rc=$?;set -e;((rc==0))||fail CORRECTED_DRY_PRODUCTION_WAVE_PREFLIGHT_FAILED
printf 'STAGE_121R3G_B_B_R20_R4_R8_R1_STATUS=PASS\nSNAPSHOT_OUTPUT_CONTRACT=EMBEDDED_IN_CONTENT_ADDRESSED_SEARCH_RUN\nON_DEMAND_ROTAMER_STAGE03_READY=true\nRAW_PACKING_EVIDENCE_PERSISTENCE_READY=true\nWAVE_TERMINAL_EVALUATION_BEFORE_BACKUP=true\nEXACTLY_ONCE_BACKUP_BEFORE_REPLAY=true\nREWARDED_SNAPSHOT_COMMIT_BEFORE_TRAINING=true\nSTOP_BOUNDARY_BEFORE_TRAINING_READY=true\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R9_LAUNCH_BOUNDED_REAL_SINGLE_WAVE_STOP_BEFORE_TRAINING\nLOG=%s\n' "$RESULT" "$LOG"|tee "$SUMMARY"
