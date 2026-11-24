from __future__ import annotations
import json,os,tempfile
from pathlib import Path
class CycleOrchestratorError(RuntimeError):pass
def atomic(path:Path,doc):
 path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent);os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def run(*,cycle_id:str,checkpoint_sha256:str,state_path:Path,wave_runner,training_runner):
 state={'contract':'generation4-five-wave-plus-rl-cycle-state-v1','status':'RUNNING','cycle_id':cycle_id,'checkpoint_sha256':checkpoint_sha256,'completed_cycle_waves':[],'training_completed':False}
 if state_path.is_file():state=json.loads(state_path.read_text())
 if state.get('checkpoint_sha256')!=checkpoint_sha256:raise CycleOrchestratorError('checkpoint changed inside five-wave cycle')
 for wave in range(5):
  if wave in state['completed_cycle_waves']:continue
  result=wave_runner(wave,checkpoint_sha256)
  if result.get('status')!='PASS' or result.get('cycle_id')!=cycle_id or int(result.get('cycle_wave_index',-1))!=wave:raise CycleOrchestratorError('wave transaction failed or identity differs')
  if result.get('checkpoint_sha256')!=checkpoint_sha256:raise CycleOrchestratorError('wave checkpoint differs')
  state['completed_cycle_waves'].append(wave);atomic(state_path,state)
 if not state['training_completed']:
  result=training_runner(checkpoint_sha256)
  if result.get('status')!='PASS' or result.get('parent_checkpoint_sha256')!=checkpoint_sha256:raise CycleOrchestratorError('RL transaction failed')
  state['training_completed']=True;state['candidate_checkpoint_sha256']=result['candidate_checkpoint_sha256'];atomic(state_path,state)
 state['status']='PASS';atomic(state_path,state);return state
