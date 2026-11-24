from __future__ import annotations
import json,os,subprocess,tempfile
from pathlib import Path
from typing import Any,Mapping,Sequence
CONTRACT='generation4-generic-atomic-replay-coverage-write-executor-v1'
class GenericWriteExecutorError(RuntimeError):pass
def _write(path:Path,doc:Mapping[str,Any]):
 path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(prefix='.'+path.name,dir=path.parent)
 try:
  with os.fdopen(fd,'w') as f:json.dump(doc,f,sort_keys=True);f.write('\n');f.flush();os.fsync(f.fileno())
  os.replace(tmp,path)
 finally:
  if os.path.exists(tmp):os.unlink(tmp)
def run(*,wave_index:int,stages:Sequence[Mapping[str,Any]],state_path:Path,environment:Mapping[str,str]|None=None)->dict[str,Any]:
 if wave_index<0 or [str(x.get('name')) for x in stages]!=['atomic_backup_and_rewarded_snapshots','wave_replay_pool_and_coverage']:raise GenericWriteExecutorError('generic write stage order differs')
 state={'contract':CONTRACT,'status':'RUNNING','wave_index':wave_index,'completed_stages':[],'current_stage':None}
 if state_path.is_file():
  prior=json.loads(state_path.read_text())
  if int(prior.get('wave_index',-1))!=wave_index:raise GenericWriteExecutorError('write state wave differs')
  state=prior
 env={**os.environ,**dict(environment or {})}
 for stage in stages:
  name=str(stage['name']);result=Path(stage['result'])
  if name in state.get('completed_stages',[]):
   if not result.is_file() or json.loads(result.read_text()).get('status')!='PASS':raise GenericWriteExecutorError('completed write result differs')
   continue
  state={**state,'status':'RUNNING','current_stage':name};_write(state_path,state)
  proc=subprocess.run(list(stage['argv']),capture_output=True,text=True,env=env);Path(str(state_path)+'.'+name+'.stdout').write_text(proc.stdout);Path(str(state_path)+'.'+name+'.stderr').write_text(proc.stderr)
  if proc.returncode or not result.is_file():raise GenericWriteExecutorError(f'write stage failed: {name} rc={proc.returncode}')
  doc=json.loads(result.read_text())
  if doc.get('status')!='PASS' or int(doc.get('wave_index',-1))!=wave_index:raise GenericWriteExecutorError('write result contract differs')
  state={**state,'completed_stages':state.get('completed_stages',[])+[name],'current_stage':None};_write(state_path,state)
 state={**state,'status':'PASS','current_stage':None,'next_wave_index':wave_index+1};_write(state_path,state);return state
__all__=['CONTRACT','GenericWriteExecutorError','run']
