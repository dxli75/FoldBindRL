#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
TARGET="$PROJECT/scripts/run/run_production_learning_cycle.py";CONFIG="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json";CLI="$PROJECT/scripts/data/commit_production_wave_rewarded_snapshots.py"
INDEX="$PROJECT/cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json";AUDIT="$PROJECT/cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json";RECEPTOR="$PROJECT/resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"
RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R3_on_demand_production_flow.json";SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R3_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R3.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R3_restore_on_demand_rotamer_production_flow_and_resume.log";BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R3_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$OUT_ROOT" "$BACKUP";exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R20_R4_R7_R3_STATUS=FAIL\nRC=1563\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nBACKUP=%s\nSTDERR=%s\nLOG=%s\n' "$1" "$BACKUP" "$STDERR" "$LOG"|tee "$SUMMARY";exit 156; }
for f in "$TARGET" "$CONFIG" "$CLI" "$INDEX" "$AUDIT" "$RECEPTOR";do [[ -f "$f" ]]||fail "REQUIRED_AUTHORITY_ABSENT:$f";done
cp -p "$TARGET" "$BACKUP/run_production_learning_cycle.py";cp -p "$CONFIG" "$BACKUP/pdl1_generic_v1.json"
set +e
"$PYTHON" - "$TARGET" "$CONFIG" "$INDEX" "$AUDIT" "$RECEPTOR" "$RESULT" 2>"$STDERR" <<'PY'
import ast,hashlib,json,pathlib,sys
target,config_path,index,audit,receptor,result=map(pathlib.Path,sys.argv[1:]);source=target.read_text();before=hashlib.sha256(source.encode()).hexdigest()
setup_marker='on_demand_packing_config = config.get("on_demand_packing", {})'
if setup_marker not in source:
 anchor='        search = runner.run("03_gpu3_mcts_search", _command('
 if source.count(anchor)!=1:raise RuntimeError("stage03 insertion anchor differs")
 setup='''        on_demand_packing_config = config.get("on_demand_packing", {})
        required_on_demand_keys = (
            "rotamer_index_artifact", "geometry_audit", "receptor",
            "candidate_limit", "cumulative_probability", "proposal_multiplier",
        )
        missing_on_demand_keys = [key for key in required_on_demand_keys if key not in on_demand_packing_config]
        if on_demand_packing_config.get("enabled") is not True or missing_on_demand_keys:
            raise ProductionLearningCycleError(
                f"production on-demand packing is required and incomplete: {missing_on_demand_keys}"
            )
        on_demand_search_arguments = [
            "--on-demand-packing",
            "--rotamer-index-artifact", require_path(on_demand_packing_config["rotamer_index_artifact"], "rotamer index artifact"),
            "--geometry-audit", require_path(on_demand_packing_config["geometry_audit"], "sidechain geometry audit"),
            "--receptor", require_path(on_demand_packing_config["receptor"], "normalized receptor"),
            "--on-demand-candidate-limit", on_demand_packing_config["candidate_limit"],
            "--on-demand-cumulative-probability", on_demand_packing_config["cumulative_probability"],
            "--on-demand-proposal-multiplier", on_demand_packing_config["proposal_multiplier"],
        ]

'''
 source=source.replace(anchor,setup+anchor,1)
stage_start=source.index('runner.run("03_gpu3_mcts_search"');stage_end=source.index('search_path = require_path',stage_start);segment=source[stage_start:stage_end]
if '*on_demand_search_arguments' not in segment:
 old='"--physical-gpu-id", gpu, "--write",'
 if segment.count(old)!=1:raise RuntimeError("stage03 physical GPU/write anchor differs")
 segment=segment.replace(old,'"--physical-gpu-id", gpu, *on_demand_search_arguments, "--write",',1);source=source[:stage_start]+segment+source[stage_end:]
if 'runner.run("16b_rewarded_tree_snapshots"' not in source:
 anchor='replay_path = require_path(replay["cache_path"], "RL replay dataset")'
 if source.count(anchor)!=1:raise RuntimeError("replay insertion anchor differs")
 block='''replay_path = require_path(replay["cache_path"], "RL replay dataset")
        rewarded = runner.run("16b_rewarded_tree_snapshots", _command(
            python, project, "scripts/data/commit_production_wave_rewarded_snapshots.py",
            "--project-root", project, "--search-run", search_path, "--search-workplan", workplan_path,
            "--terminal-evaluation", terminal_path, "--native-backup", backup_path, "--replay", replay_path,
            "--packing-root-artifact", paths["packing_roots"], "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"], "--field-artifact", paths["field"],
            "--rotamer-index-artifact", require_path(on_demand_packing_config["rotamer_index_artifact"], "rotamer index artifact"),
            "--geometry-audit", require_path(on_demand_packing_config["geometry_audit"], "sidechain geometry audit"),
            "--scaffold-root", paths["scaffold_root"],
            "--receptor", require_path(on_demand_packing_config["receptor"], "normalized receptor"),
            "--on-demand-candidate-limit", on_demand_packing_config["candidate_limit"],
            "--on-demand-cumulative-probability", on_demand_packing_config["cumulative_probability"],
            "--ledger", cycle_root / "multi_wave_terminal_backup_ledger.json", "--write",
        ))
        if rewarded.get("exactly_once_backup_complete") is not True:
            raise ProductionLearningCycleBlocked("rewarded tree snapshot commit is incomplete")
        rewarded_snapshots = rewarded.get("output_tree_snapshots")
        if not isinstance(rewarded_snapshots, list) or not rewarded_snapshots:
            raise ProductionLearningCycleBlocked("rewarded tree snapshot inventory is empty")
        state["rewarded_tree_snapshots"] = rewarded_snapshots
        state["rewarded_snapshot_commit_sha256"] = str(rewarded["commit_sha256"])'''
 source=source.replace(anchor,block,1)
ast.parse(source);target.write_text(source);after=hashlib.sha256(source.encode()).hexdigest()
config=json.loads(config_path.read_text());config["on_demand_packing"]={"enabled":True,"rotamer_index_artifact":str(index.resolve()),"geometry_audit":str(audit.resolve()),"receptor":str(receptor.resolve()),"candidate_limit":16,"cumulative_probability":0.99,"proposal_multiplier":4,"role":"PHYSICAL_FEASIBILITY_VALIDATOR_AND_PERSISTED_PACKING_EVIDENCE_PROVIDER"};config_path.write_text(json.dumps(config,sort_keys=True,indent=2)+"\n")
names=('"03_gpu3_mcts_search"','"15_exactly_once_backup"','"16_rl_replay"','"16b_rewarded_tree_snapshots"','if args.stop_after_wave_commit:','"17_gpu3_policy_value_training"');positions=[source.index(x) for x in names]
if positions!=sorted(positions):raise RuntimeError("production multi-wave ordering differs")
doc={"contract":"stage121r3g-b-b-r20-r4-r7-r3-on-demand-production-flow-v1","status":"PASS","target_sha256_before":before,"target_sha256_after":after,"on_demand_rotamer_enabled_in_stage03":True,"on_demand_provider_reused_in_stage16b":True,"rotamer_index_artifact":str(index),"geometry_audit":str(audit),"receptor":str(receptor),"candidate_limit":16,"cumulative_probability":0.99,"proposal_multiplier":4,"packing_evidence_persistence_required":True,"production_wave_started":False,"training_executed":False,"model_and_checkpoint_changed":False,"next_stage":"121R3G_B_B_R20_R4_R8_RUN_DRY_PRODUCTION_WAVE_WIRING_PREFLIGHT"};result.write_text(json.dumps(doc,sort_keys=True,separators=(",",":"))+"\n");print(json.dumps(doc,sort_keys=True))
PY
rc=$?;set -e
if ((rc!=0));then cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";cp -p "$BACKUP/pdl1_generic_v1.json" "$CONFIG";fail ON_DEMAND_PRODUCTION_FLOW_RESTORE_FAILED;fi
PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$TARGET" 2>>"$STDERR"||{ cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";cp -p "$BACKUP/pdl1_generic_v1.json" "$CONFIG";fail PATCHED_RUNNER_COMPILE_FAILED; }
help=$(PYTHONPATH="$PROJECT/src" "$PYTHON" "$TARGET" --help 2>>"$STDERR")||{ cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";cp -p "$BACKUP/pdl1_generic_v1.json" "$CONFIG";fail PATCHED_RUNNER_HELP_FAILED; };grep -q -- '--stop-after-wave-commit'<<<"$help"||fail STOP_BOUNDARY_ARGUMENT_LOST
printf 'STAGE_121R3G_B_B_R20_R4_R7_R3_STATUS=PASS\nON_DEMAND_ROTAMER_ENABLED_IN_STAGE03=true\nON_DEMAND_PROVIDER_REUSED_IN_STAGE16B=true\nPACKING_EVIDENCE_PERSISTENCE_REQUIRED=true\nREWARDED_SNAPSHOT_COMMIT_WIRED=true\nSTOP_BOUNDARY_BEFORE_TRAINING=true\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nCONFIG=%s\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R8_RUN_DRY_PRODUCTION_WAVE_WIRING_PREFLIGHT\nBACKUP=%s\nLOG=%s\n' "$CONFIG" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"

