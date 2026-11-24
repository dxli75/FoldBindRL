#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
WAVE="${WAVE:-$PROJECT/cache/interleaved_mcts_wave_runs/0683c1b6f0c78e503989c17e614d2a37b81ec2e598ff58db8fd99cd9feff74fc.json}"
RUNNER="$PROJECT/scripts/run/run_r1d_terminal_evaluation_and_native_backup.py"
LOG=/tmp/a_x/121R1D_terminal_evaluation_and_native_backup.nohup
PID_FILE=/tmp/a_x/121R1D_terminal_evaluation_and_native_backup.pid
mkdir -p /tmp/a_x
[ -f "$WAVE" ] || { echo "STAGE_121R1D_LAUNCH_STATUS=FAIL"; echo "REASON=WAVE_MANIFEST_MISSING"; exit 121; }

cat >"$RUNNER" <<'PY'
#!/usr/bin/env python3
import json, os, subprocess, sys
from pathlib import Path

P=Path(os.environ.get("PROJECT","/public/ldx/x_proj/FoldBindRL_next")); W=Path(os.environ["WAVE"])
C=json.loads((P/"configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json").read_text())
PY=Path(C["python"]); O=Path("/tmp/a_x/121R1D_steps"); O.mkdir(parents=True,exist_ok=True)
env=dict(os.environ); env["PYTHONPATH"]=str(P/"src")+(":"+env["PYTHONPATH"] if env.get("PYTHONPATH") else ""); env["CUDA_VISIBLE_DEVICES"]="3"
state={"status":"RUNNING","wave_manifest":str(W),"steps":{}}
S=Path("/tmp/a_x/121R1D_STATE.json"); SUMMARY=Path("/tmp/a_x/121R1D_SUMMARY.txt")
def save():
 t=S.with_suffix(".tmp"); t.write_text(json.dumps(state,sort_keys=True,indent=2)+"\n"); os.replace(t,S)
def run(name, rel, args):
 out=O/f"{name}.json"; err=O/f"{name}.stderr"; cmd=[str(PY),str(P/rel),*map(str,args)]
 with out.open("w") as a,err.open("w") as b: rc=subprocess.run(cmd,env=env,stdout=a,stderr=b).returncode
 try: val=json.loads(out.read_text())
 except Exception as e: val={"status":"FAIL","reason":f"invalid JSON: {e}"}
 state["steps"][name]={"rc":rc,"result":val,"stdout":str(out),"stderr":str(err)}; save()
 if rc or val.get("status")!="PASS": raise RuntimeError(f"{name} failed: {val.get('reason','unknown')}")
 return val
def path(v):
 q=Path(v); return q if q.is_absolute() else P/q
try:
 wave=json.loads(W.read_text()); expected=int(wave["fresh_terminal_request_count"]); wp=P/"cache/interleaved_mcts_canary_workplans"/(wave["search_workplan_sha256"]+".json")
 a=C["artifacts"]; od=C["on_demand_packing"]; pf=C["portfolio"]; ef=C["esmfold"]
 portfolio=run("04_terminal_portfolio","scripts/data/build_interleaved_wave_terminal_portfolio.py",["--project-root",P,"--wave-manifest",W,"--maximum-candidate-count",pf["maximum_candidate_count"],"--maximum-candidates-per-context",pf["maximum_candidates_per_context"],"--maximum-candidates-per-root",pf["maximum_candidates_per_root"],"--esmfold-num-recycles",ef["num_recycles"],"--esmfold-chunk-size",ef["chunk_size"],"--esmfold-max-tokens-per-batch",ef["max_tokens_per_batch"],"--expected-candidate-count",expected,"--write"]); pp=portfolio["cache_path"]
 ew=run("05_esmfold_workplan","scripts/data/build_mcts_portfolio_esmfold_workplan.py",["--project-root",P,"--portfolio",pp,"--write"]); ewp=ew["cache_path"]
 er=run("06_gpu3_esmfold","scripts/run/run_terminal_workplan_esmfold.py",["--project-root",P,"--terminal-workplan",ewp,"--esm-fold",C["esm_fold"],"--mkdssp",C["mkdssp"],"--work-root","/tmp/a_x","--physical-gpu-id",3,"--request-limit",0,"--timeout",ef["timeout_seconds"],"--write"]); erp=er["cache_path"]
 mon=run("07_monomer_gate","scripts/data/evaluate_mcts_portfolio_monomer_gate.py",["--project-root",P,"--portfolio",pp,"--esmfold-workplan",ewp,"--esmfold-run",erp,"--context-artifact",path(a["context"]),"--verified-context-artifact",path(a["verified_contexts"]),"--metric-source-workplan",path(a["metric_source_workplan"]),"--scaffold-root",path(a["scaffold_root"]),"--mkdssp",C["mkdssp"],"--expected-candidate-count",expected,"--write"]); mp=mon["cache_path"]; passed=int(mon["monomer_gate_pass_count"])
 bw=run("08_boltz2_workplan","scripts/data/build_mcts_portfolio_boltz2_workplan.py",["--project-root",P,"--monomer-gate-artifact",mp,"--metric-source-workplan",path(a["metric_source_workplan"]),"--target-manifest",path(a["target_manifest"]),"--expected-candidate-count",passed,"--write"]); bwp=bw["cache_path"]
 br=run("09_gpu3_boltz2","scripts/run/run_boltz2_complex_workplan.py",["--project-root",P,"--workplan",bwp,"--boltz-python",C["boltz_python"],"--boltz-executable",C["boltz_executable"],"--boltz-cache",C["boltz_cache"],"--work-root","/tmp/a_x","--physical-gpu-id",3,"--task-limit",0,"--timeout",C["boltz2"]["timeout_seconds"],"--write"]); brp=br["cache_path"]
 inter=run("10_complex_interface","scripts/data/cache_mcts_portfolio_complex_interface_evidence.py",["--project-root",P,"--boltz-run-artifact",brp,"--boltz-workplan",bwp,"--monomer-gate-artifact",mp,"--target-manifest",path(a["target_manifest"]),"--target-patch",path(a["target_patch"]),"--expected-candidate-count",passed,"--write"]); ip=inter["cache_path"]; ic=int(inter["candidate_count"])
 valid=run("11_complex_validity","scripts/data/cache_mcts_portfolio_complex_validity_gate.py",["--project-root",P,"--interface-evidence-artifact",ip,"--expected-candidate-count",ic,"--write"]); vp=valid["cache_path"]; vpass=int(valid["validity_pass_count"])
 chem=run("12_interface_chemistry","scripts/data/cache_mcts_portfolio_interface_chemistry.py",["--project-root",P,"--interface-evidence-artifact",ip,"--validity-gate-artifact",vp,"--target-manifest",path(a["target_manifest"]),"--target-patch",path(a["target_patch"]),"--expected-passing-count",vpass,"--write"]); cp=chem["cache_path"]
 anchor=run("13_anchor_realization","scripts/data/cache_mcts_portfolio_anchor_realization.py",["--project-root",P,"--chemistry-artifact",cp,"--validity-gate-artifact",vp,"--packing-root-artifact",path(a["packing_roots"]),"--verified-context-artifact",path(a["verified_contexts"]),"--simultaneous-packing-artifact",path(a["simultaneous_packing"]),"--on-demand-packing","--context-artifact",path(a["context"]),"--field-artifact",path(a["field"]),"--rotamer-index-artifact",path(od["rotamer_index_artifact"]),"--geometry-audit",path(od["geometry_audit"]),"--scaffold-root",path(a["scaffold_root"]),"--receptor",path(od["receptor"]),"--on-demand-candidate-limit",od["candidate_limit"],"--on-demand-cumulative-probability",od["cumulative_probability"],"--expected-candidate-count",vpass,"--write"]); ap=anchor["cache_path"]
 term=run("14_terminal_evaluation","scripts/data/cache_mcts_portfolio_terminal_evaluations.py",["--project-root",P,"--portfolio-artifact",pp,"--monomer-gate-artifact",mp,"--interface-evidence-artifact",ip,"--validity-gate-artifact",vp,"--chemistry-artifact",cp,"--anchor-realization-artifact",ap,"--expected-candidate-count",expected,"--write"]); tp=term["cache_path"]
 back=run("15_interleaved_exactly_once_backup","scripts/data/commit_interleaved_native_terminal_backups.py",["--project-root",P,"--wave-manifest",W,"--search-workplan",wp,"--terminal-evaluations",tp,"--packing-root-artifact",path(a["packing_roots"]),"--context-artifact",path(a["context"]),"--verified-context-artifact",path(a["verified_contexts"]),"--field-artifact",path(a["field"]),"--rotamer-index-artifact",path(od["rotamer_index_artifact"]),"--geometry-audit",path(od["geometry_audit"]),"--scaffold-root",path(a["scaffold_root"]),"--receptor",path(od["receptor"]),"--on-demand-candidate-limit",od["candidate_limit"],"--on-demand-cumulative-probability",od["cumulative_probability"],"--expected-event-count",expected,"--write"])
 state.update(status="PASS",terminal_candidate_count=expected,native_backup_commit=back["cache_path"],next_wave_status=back["next_wave_status"]); save()
 lines=["STAGE_121R1D_STATUS=PASS","END_TO_END_TERMINAL_EVALUATION_COMPLETE=true","EXACTLY_ONCE_NATIVE_BACKUP_COMPLETE=true",f"TERMINAL_EVENT_COUNT={back['terminal_event_count']}",f"UPDATED_TREE_SNAPSHOT_COUNT={back['updated_tree_snapshot_count']}",f"NATIVE_BACKUP_COMMIT={back['cache_path']}","NEXT_WAVE_STATUS=READY","REPLAY_BUILT=false","TRAINING_RESUMED=false","NEXT_STAGE=121R1E_EXECUTE_CONTINUATION_WAVE"]
except Exception as e:
 state.update(status="FAIL",reason=str(e)); save(); lines=["STAGE_121R1D_STATUS=FAIL",f"REASON={e}","TREE_SNAPSHOTS_PRESERVED=true","NATIVE_BACKUP_PARTIAL_COMMIT=false","TRAINING_RESUMED=false"]
SUMMARY.write_text("\n".join(lines)+"\n"); print("\n".join(lines)); raise SystemExit(0 if state["status"]=="PASS" else 121)
PY
chmod 750 "$RUNNER"
rm -f "$LOG" "$PID_FILE" /tmp/a_x/121R1D_SUMMARY.txt
nohup env PROJECT="$PROJECT" WAVE="$WAVE" PYTHONPATH="$PROJECT/src" "$PYTHON" "$RUNNER" >"$LOG" 2>&1 &
PID=$!; printf '%s\n' "$PID" >"$PID_FILE"
echo "STAGE_121R1D_LAUNCH_STATUS=PASS"
echo "BACKGROUND_TERMINAL_PIPELINE_LAUNCHED=true"
echo "PID=$PID"
echo "LOG=$LOG"
echo "SUMMARY=/tmp/a_x/121R1D_SUMMARY.txt"
echo "NO_FOREIGN_PROCESS_TERMINATED=true"
echo "TRAINING_RESUMED=false"
