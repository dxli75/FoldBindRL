from __future__ import annotations
import argparse,json,os,subprocess,sys,time
from pathlib import Path
from foldbindrl.runtime.resumable_full_wave_executor import run

def call(argv,result,env):
 p=subprocess.run(argv,capture_output=True,text=True,env=env);Path(str(result)+".stdout").write_text(p.stdout);Path(str(result)+".stderr").write_text(p.stderr)
 if p.returncode:raise RuntimeError(f"command failed rc={p.returncode}: {argv[1]}")
 docs=[]
 for line in p.stdout.splitlines():
  try:
   x=json.loads(line)
   if isinstance(x,dict):docs.append(x)
  except json.JSONDecodeError:pass
 if not docs or docs[-1].get("status")!="PASS":raise RuntimeError("command emitted no terminal PASS JSON")
 result.write_text(json.dumps(docs[-1],sort_keys=True)+"\n");return docs[-1]
def main():
 ap=argparse.ArgumentParser();ap.add_argument("--project",required=True,type=Path);ap.add_argument("--run-root",required=True,type=Path);ap.add_argument("--result",required=True,type=Path);ap.add_argument("--continuation-plan",required=True,type=Path);a=ap.parse_args()
 project=a.project.resolve();root=a.run_root.resolve();python=sys.executable;config=project/"configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json";cfg=json.loads(config.read_text());auth=project/"cache/generation4_production_wave_authorities/c2e5ba0070b8ccdc69dea3d3386f12379719c71fc398559be266cdf7d0f079b2.json"
 search_wrapper=json.loads((root/"01_search.json").read_text());search=Path(search_wrapper["cache_path"]);env={**os.environ,"PYTHONPATH":str(project/"src"),"CUDA_VISIBLE_DEVICES":"3"}
 portfolio_result=root/"02_terminal_portfolio.json"
 if not portfolio_result.is_file():
  p=subprocess.run([python,str(project/"scripts/data/build_generation4_wave_terminal_portfolio.py"),"--project",str(project),"--repaired-search",str(search),"--authority",str(auth),"--config",str(config),"--output",str(portfolio_result)],capture_output=True,text=True,env=env)
  (root/"02_terminal_portfolio.stdout").write_text(p.stdout);(root/"02_terminal_portfolio.stderr").write_text(p.stderr)
  if p.returncode:raise RuntimeError("terminal portfolio build failed")
 portfolio_doc=json.loads(portfolio_result.read_text());portfolio=Path(portfolio_doc["portfolio"])
 wp_result=root/"03_esmfold_workplan.json"
 if not wp_result.is_file():wp=call([python,str(project/"scripts/data/build_mcts_portfolio_esmfold_workplan.py"),"--project-root",str(project),"--portfolio",str(portfolio),"--write"],wp_result,env)
 else:wp=json.loads(wp_result.read_text())
 workplan=Path(wp["cache_path"]);esm_result=root/"04_esmfold_run.json"
 if not esm_result.is_file():
  call([python,str(project/"scripts/run/run_terminal_workplan_esmfold.py"),"--project-root",str(project),"--terminal-workplan",str(workplan),"--esm-fold",str(cfg["esm_fold"]),"--mkdssp",str(cfg["mkdssp"]),"--work-root",str(root/"esmfold_work"),"--physical-gpu-id","3","--request-limit","0","--timeout",str(cfg["esmfold"]["timeout_seconds"]),"--write"],esm_result,env)
 early={"status":"PASS","portfolio_result":str(portfolio_result),"portfolio":str(portfolio),"esmfold_workplan_result":str(wp_result),"esmfold_workplan":str(workplan),"esmfold_run_result":str(esm_result)};(root/"structure_stages.complete.json").write_text(json.dumps(early,sort_keys=True)+"\n")
 deadline=time.time()+86400
 while not a.continuation_plan.is_file():
  (root/"continuation.wait.json").write_text(json.dumps({"status":"WAITING_R47_CONTINUATION_PLAN"})+"\n")
  if time.time()>deadline:raise RuntimeError("R47 continuation plan not installed within 24 hours")
  time.sleep(10)
 plan=json.loads(a.continuation_plan.read_text());final=run(wave_index=1,stages=plan["stages"],state_path=root/"reward_backup_replay.state.json",environment=env)
 a.result.write_text(json.dumps({"status":"PASS","structure_stages":early,"continuation_state":final},sort_keys=True)+"\n")
if __name__=="__main__":main()
