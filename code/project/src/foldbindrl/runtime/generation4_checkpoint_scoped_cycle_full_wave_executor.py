from __future__ import annotations
import json,os,subprocess,tempfile
from pathlib import Path
class CycleWaveError(RuntimeError):pass
def run(*,plan,state_path,environment):
 state={"contract":"generation4-checkpoint-scoped-cycle-full-wave-state-v1","status":"RUNNING","cycle_id":plan["cycle_id"],"cycle_wave_index":plan["cycle_wave_index"],"completed_stages":[]}
 if state_path.is_file(): state=json.loads(state_path.read_text())
 for stage in plan["stages"]:
  if stage["name"] in state.get("completed_stages",[]):continue
  if not stage.get("argv"):raise CycleWaveError("unbound stage: "+stage["name"])
  p=subprocess.run(stage["argv"],env={**os.environ,**environment})
  if p.returncode:raise CycleWaveError("stage failed: "+stage["name"])
  state["completed_stages"].append(stage["name"]);state["current_stage"]=None
  state_path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=state_path.parent);os.close(fd);Path(tmp).write_text(json.dumps(state,sort_keys=True)+"\n");os.replace(tmp,state_path)
 state["status"]="PASS";state_path.write_text(json.dumps(state,sort_keys=True)+"\n");return state
