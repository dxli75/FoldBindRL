from __future__ import annotations
import hashlib,json,os,subprocess,tempfile
from pathlib import Path
from typing import Any,Mapping,Sequence

CONTRACT="generation4-resumable-full-wave-executor-v1"
class FullWaveExecutorError(RuntimeError): pass
def _canonical(v): return json.dumps(v,sort_keys=True,separators=(",",":")).encode()
def _sha(v): return hashlib.sha256(_canonical(v)).hexdigest()
def _atomic(path:Path,doc:Mapping[str,Any]):
 path.parent.mkdir(parents=True,exist_ok=True); fd,tmp=tempfile.mkstemp(dir=path.parent,prefix="."+path.name)
 try:
  with os.fdopen(fd,"wb") as f:f.write(_canonical(doc));f.flush();os.fsync(f.fileno())
  os.replace(tmp,path)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
def run(*,wave_index:int,stages:Sequence[Mapping[str,Any]],state_path:Path,environment:Mapping[str,str]|None=None)->dict:
 core=[{"name":str(x["name"]),"argv":list(map(str,x["argv"])),"result":str(x["result"])} for x in stages]
 identity=_sha({"wave_index":wave_index,"stages":core})
 if state_path.exists():
  state=json.loads(state_path.read_text())
  if state.get("plan_fingerprint")!=identity: raise FullWaveExecutorError("existing state belongs to a different plan")
 else:
  state={"contract":CONTRACT,"status":"RUNNING","wave_index":wave_index,"plan_fingerprint":identity,"completed_stages":[],"current_stage":None}
  _atomic(state_path,state)
 env={**os.environ,**dict(environment or {})}
 for stage in core:
  name=stage["name"]; result=Path(stage["result"])
  if name in state["completed_stages"]:
   if not result.is_file() or json.loads(result.read_text()).get("status")!="PASS": raise FullWaveExecutorError("committed stage result is absent or not PASS: "+name)
   continue
  state["current_stage"]=name;_atomic(state_path,state)
  proc=subprocess.run(stage["argv"],env=env,capture_output=True,text=True)
  Path(str(state_path)+"."+name+".stdout").write_text(proc.stdout)
  Path(str(state_path)+"."+name+".stderr").write_text(proc.stderr)
  if proc.returncode!=0 or not result.is_file(): raise FullWaveExecutorError(f"stage failed: {name} rc={proc.returncode}")
  doc=json.loads(result.read_text())
  if doc.get("status")!="PASS": raise FullWaveExecutorError("stage result is not PASS: "+name)
  state["completed_stages"].append(name);state["current_stage"]=None;_atomic(state_path,state)
 state["status"]="PASS";state["current_stage"]=None;_atomic(state_path,state);return state

__all__=["CONTRACT","FullWaveExecutorError","run"]
