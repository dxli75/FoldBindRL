from __future__ import annotations
import hashlib,json
from pathlib import Path
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def qualify(*,iteration_state:Path,training_authority:Path,tensor_result:Path)->dict:
 state=load(iteration_state)
 if state.get('contract')!='generation4-single-mcts-rl-iteration-state-v1' or state.get('mcts_collection_completed') is not True or state.get('reward_completed') is not True or state.get('replay_committed') is not True:raise RuntimeError('single iteration data collection is incomplete')
 if state.get('training_completed') or state.get('promotion_completed'):raise RuntimeError('single iteration learning already committed')
 authority=load(training_authority)
 if authority.get('status')!='PASS' or int(authority.get('completed_cycle_wave_index',-1))!=0 or authority.get('cycle_id')!=state.get('iteration_id'):raise RuntimeError('single iteration training authority differs')
 if authority.get('reward_version') not in (None,'GENERATION4_STRUCTURE_ONLY_REWARD_V3') or not authority.get('records'):raise RuntimeError('single iteration reward/replay differs')
 tensors=load(tensor_result);ta=Path(tensors['tensor_authority']);archive=Path(tensors['tensor_archive'])
 if tensors.get('status')!='PASS' or tensors.get('reward_version')!='GENERATION4_STRUCTURE_ONLY_REWARD_V3' or tensors.get('legacy_replay_used') is not False or sha(ta)!=tensors['tensor_authority_sha256'] or sha(archive)!=tensors['tensor_archive_sha256']:raise RuntimeError('single iteration tensors differ')
 iid=state['iteration_id']
 return {'contract':'generation4-single-mcts-rl-training-qualification-v1','status':'PASS','iteration_id':iid,'cycle_id':iid,'parent_checkpoint_sha256':state['parent_checkpoint_sha256'],'collection_count':1,'training_authority':str(training_authority),'training_authority_sha256':sha(training_authority),'training_record_count':len(authority['records']),'unique_sequence_count':int(authority['unique_sequence_count']),'tensor_result':str(tensor_result),'tensor_authority':str(ta),'tensor_authority_sha256':tensors['tensor_authority_sha256'],'tensor_archive':str(archive),'tensor_archive_sha256':tensors['tensor_archive_sha256'],'reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V3','legacy_replay_allowed':False,'validation_required_before_promotion':True,'atomic_promotion_required':True}
