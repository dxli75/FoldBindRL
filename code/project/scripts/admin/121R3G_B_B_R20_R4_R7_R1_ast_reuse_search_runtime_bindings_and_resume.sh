#!/usr/bin/env bash
set -euo pipefail
PROJECT=${PROJECT:-/public/ldx/x_proj/FoldBindRL_next};PYTHON=${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python};OUT_ROOT=${OUT_ROOT:-/tmp/a_x}
TARGET="$PROJECT/scripts/run/run_production_learning_cycle.py";CLI="$PROJECT/scripts/data/commit_production_wave_rewarded_snapshots.py";RESULT="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R1_runner_rewarded_snapshot_wiring.json";SUMMARY="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R1_SUMMARY.txt";STDERR="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R1.stderr";LOG="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R1_ast_reuse_search_runtime_bindings_and_resume.log";BACKUP="$OUT_ROOT/121R3G_B_B_R20_R4_R7_R1_backup_$(date -u +%Y%m%dT%H%M%SZ)_$$"
mkdir -p "$OUT_ROOT" "$BACKUP";exec > >(tee -a "$LOG") 2>&1
fail(){ printf 'STAGE_121R3G_B_B_R20_R4_R7_R1_STATUS=FAIL\nRC=1561\nREASON=%s\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nBACKUP=%s\nSTDERR=%s\nLOG=%s\n' "$1" "$BACKUP" "$STDERR" "$LOG"|tee "$SUMMARY";exit 156; }
[[ -f "$TARGET" && -x "$CLI" ]]||fail PRODUCTION_RUNNER_OR_COMMIT_CLI_ABSENT
cp -p "$TARGET" "$BACKUP/run_production_learning_cycle.py"
set +e
"$PYTHON" - "$TARGET" "$RESULT" 2>"$STDERR" <<'PY'
import ast,hashlib,json,pathlib,sys
p=pathlib.Path(sys.argv[1]);result=pathlib.Path(sys.argv[2]);source=p.read_text();before=hashlib.sha256(source.encode()).hexdigest();tree=ast.parse(source)
stage=None
for node in ast.walk(tree):
 if isinstance(node,ast.Call) and node.args and isinstance(node.args[0],ast.Constant) and node.args[0].value=="03_gpu3_mcts_search":stage=node;break
if stage is None or len(stage.args)<2 or not isinstance(stage.args[1],ast.Call):raise RuntimeError("stage03 search command AST is absent")
command=stage.args[1];bindings={}
for index,arg in enumerate(command.args[:-1]):
 if isinstance(arg,ast.Constant) and isinstance(arg.value,str) and arg.value.startswith("--"):
  bindings[arg.value]=ast.get_source_segment(source,command.args[index+1])
required=("--rotamer-index-artifact","--geometry-audit","--receptor","--scaffold-root")
missing=[x for x in required if not bindings.get(x)]
if missing:raise RuntimeError("stage03 runtime bindings are absent: "+",".join(missing))
marker='runner.run("16b_rewarded_tree_snapshots"'
if marker not in source:
 anchor='replay_path = require_path(replay["cache_path"], "RL replay dataset")'
 if source.count(anchor)!=1:raise RuntimeError("replay boundary anchor differs")
 block='''replay_path = require_path(replay["cache_path"], "RL replay dataset")
        rewarded = runner.run("16b_rewarded_tree_snapshots", _command(
            python, project, "scripts/data/commit_production_wave_rewarded_snapshots.py",
            "--project-root", project, "--search-run", search_path,
            "--search-workplan", workplan_path,
            "--terminal-evaluation", terminal_path,
            "--native-backup", backup_path, "--replay", replay_path,
            "--packing-root-artifact", paths["packing_roots"],
            "--context-artifact", paths["context"],
            "--verified-context-artifact", paths["verified_contexts"],
            "--field-artifact", paths["field"],
            "--rotamer-index-artifact", __ROTAMER__,
            "--geometry-audit", __GEOMETRY__,
            "--scaffold-root", __SCAFFOLD__,
            "--receptor", __RECEPTOR__,
            "--ledger", cycle_root / "multi_wave_terminal_backup_ledger.json",
            "--write",
        ))
        if rewarded.get("exactly_once_backup_complete") is not True:
            raise ProductionLearningCycleBlocked("rewarded tree snapshot commit is incomplete")
        rewarded_snapshots = rewarded.get("output_tree_snapshots")
        if not isinstance(rewarded_snapshots, list) or not rewarded_snapshots:
            raise ProductionLearningCycleBlocked("rewarded tree snapshot inventory is empty")
        state["rewarded_tree_snapshots"] = rewarded_snapshots
        state["rewarded_snapshot_commit_sha256"] = str(rewarded["commit_sha256"])'''
 replacements={"__ROTAMER__":bindings["--rotamer-index-artifact"],"__GEOMETRY__":bindings["--geometry-audit"],"__SCAFFOLD__":bindings["--scaffold-root"],"__RECEPTOR__":bindings["--receptor"]}
 for key,value in replacements.items():block=block.replace(key,value)
 source=source.replace(anchor,block,1)
ast.parse(source)
names=('"15_exactly_once_backup"','"16_rl_replay"','"16b_rewarded_tree_snapshots"','if args.stop_after_wave_commit:','"17_gpu3_policy_value_training"');positions=[source.index(x) for x in names]
if positions!=sorted(positions):raise RuntimeError("production wave transaction ordering differs")
p.write_text(source);after=hashlib.sha256(source.encode()).hexdigest()
doc={"contract":"stage121r3g-b-b-r20-r4-r7-r1-ast-runtime-binding-reuse-v1","status":"PASS","target":str(p),"target_sha256_before":before,"target_sha256_after":after,"stage03_runtime_bindings_reused":{x:bindings[x] for x in required},"native_backup_before_replay":True,"replay_before_rewarded_snapshot_commit":True,"rewarded_snapshot_commit_before_stop_boundary":True,"stop_boundary_before_training":True,"production_commit_executed":False,"production_wave_started":False,"training_executed":False,"model_and_checkpoint_changed":False,"next_stage":"121R3G_B_B_R20_R4_R8_RUN_DRY_PRODUCTION_WAVE_WIRING_PREFLIGHT"};result.write_text(json.dumps(doc,sort_keys=True,separators=(",",":"))+"\n");print(json.dumps(doc,sort_keys=True))
PY
rc=$?;set -e
if ((rc!=0));then cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";fail AST_RUNTIME_BINDING_REUSE_FAILED;fi
PYTHONPATH="$PROJECT/src" "$PYTHON" -m py_compile "$TARGET" 2>>"$STDERR"||{ cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";fail PATCHED_RUNNER_COMPILE_FAILED; }
help=$(PYTHONPATH="$PROJECT/src" "$PYTHON" "$TARGET" --help 2>>"$STDERR")||{ cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";fail PATCHED_RUNNER_HELP_FAILED; };grep -q -- '--stop-after-wave-commit'<<<"$help"||{ cp -p "$BACKUP/run_production_learning_cycle.py" "$TARGET";fail STOP_BOUNDARY_ARGUMENT_LOST; }
printf 'STAGE_121R3G_B_B_R20_R4_R7_R1_STATUS=PASS\nSTAGE03_RUNTIME_BINDINGS_REUSED=true\nNATIVE_BACKUP_BEFORE_REPLAY=true\nREPLAY_BEFORE_REWARDED_SNAPSHOT_COMMIT=true\nREWARDED_SNAPSHOT_COMMIT_BEFORE_STOP_BOUNDARY=true\nSTOP_BOUNDARY_BEFORE_TRAINING=true\nPRODUCTION_COMMIT_EXECUTED=false\nPRODUCTION_WAVE_STARTED=false\nTRAINING_EXECUTED=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTARGET=%s\nRESULT=%s\nNEXT_STAGE=121R3G_B_B_R20_R4_R8_RUN_DRY_PRODUCTION_WAVE_WIRING_PREFLIGHT\nBACKUP=%s\nLOG=%s\n' "$TARGET" "$RESULT" "$BACKUP" "$LOG"|tee "$SUMMARY"

