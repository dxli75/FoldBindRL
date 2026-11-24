#!/usr/bin/env python3
import argparse,hashlib,json,os,shutil,time
from pathlib import Path
from foldbindrl.runtime.generation4_reward_v4_transaction import CONTRACT,REWARD_VERSION,atomic,digest,validate
TARGET='pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v2';PHYSICAL_TARGET='pdl1_generic_v1_reward_v4_no_anchor'
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def materialize_parent(project,checkpoint_sha):
 canonical=project/'checkpoints/mcts_policy_value'/(checkpoint_sha+'.pt');canonical_meta=canonical.with_suffix('.json');quarantine=project/'cache/generation4_reward_v4_no_anchor_joint_policy_value_v2_quarantined_candidates'/(checkpoint_sha+'.pt');quarantine_meta=quarantine.with_suffix('.json')
 if not canonical.is_file():
  if not quarantine.is_file() or sha(quarantine)!=checkpoint_sha:raise RuntimeError('isolated V4 parent artifact unresolved')
  canonical.parent.mkdir(parents=True,exist_ok=True);tmp=canonical.with_name(canonical.name+'.tmp.'+str(os.getpid()));shutil.copy2(quarantine,tmp);os.replace(tmp,canonical)
 if not canonical_meta.is_file():
  if not quarantine_meta.is_file():raise RuntimeError('isolated V4 parent metadata unresolved')
  metadata=json.loads(quarantine_meta.read_text())
  if metadata.get('checkpoint_sha256')!=checkpoint_sha:raise RuntimeError('isolated V4 parent metadata identity differs')
  tmp=canonical_meta.with_name(canonical_meta.name+'.tmp.'+str(os.getpid()));shutil.copy2(quarantine_meta,tmp);os.replace(tmp,canonical_meta)
 metadata=json.loads(canonical_meta.read_text())
 if sha(canonical)!=checkpoint_sha or metadata.get('checkpoint_sha256')!=checkpoint_sha:raise RuntimeError('materialized V4 parent pair differs')
 return canonical
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--queue',type=Path,required=True);q.add_argument('--iteration-ordinal',type=int,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve()
 if a.iteration_ordinal<1:raise RuntimeError('iteration ordinal must be positive')
 root_window_start=(a.iteration_ordinal-1)*32
 queue=json.loads(a.queue.read_text());pointer_path=p/'releases/model_registry'/TARGET/'CURRENT.json';pointer=json.loads(pointer_path.read_text());generation=int(pointer['generation']);cp=materialize_parent(p,pointer['checkpoint_sha256'])
 if queue.get('contract')!='generation4-reward-v4-no-anchor-exhaustion-safe-train-root-queue-v1' or int(queue.get('root_count',0))<root_window_start+32:raise RuntimeError('V4 train queue lacks next disjoint 32-root window')
 if pointer.get('reward_version')!=REWARD_VERSION or pointer.get('target_id')!=TARGET:raise RuntimeError('isolated V4 parent differs')
 identity={'contract':'generation4-reward-v4-no-anchor-joint-policy-value-v2-transaction-id-v1','queue_sha256':sha(a.queue),'queue_cursor':root_window_start,'parent_checkpoint_sha256':pointer['checkpoint_sha256'],'parent_generation':generation,'iteration_ordinal':a.iteration_ordinal,'reward_version':REWARD_VERSION,'successful_root_target':32,'joint_branch':'V2'}
 iid=digest(identity);root=p/'runs/generation4_reward_v4_no_anchor_joint_policy_value_v2_transactions'/('generation%04d'%generation)/iid;sp=root/'transaction.state.json'
 state={'contract':CONTRACT,'phase':'INITIALIZED','iteration_id':iid,'iteration_ordinal':a.iteration_ordinal,'target_id':PHYSICAL_TARGET,'registry_branch':TARGET,'parent_generation':generation,'parent_checkpoint':str(cp),'parent_checkpoint_sha256':pointer['checkpoint_sha256'],'reward_version':REWARD_VERSION,'queue':str(a.queue.resolve()),'queue_sha256':sha(a.queue),'queue_root_count':int(queue['root_count']),'queue_cursor':root_window_start,'attempted_root_ids':[],'packing_rejected_root_ids':[],'completed_root_ids':[],'successful_root_target':32,'per_root_mutation_budget_source':'QUEUE_ADAPTIVE_INTERFACE_DESIGNABLE_POSITIONS','fixed_global_mutation_budget_forbidden':True,'simulations_per_root':12,'per_root_simulation_budget_resolved':True,'frontier_exhaustion_confirmation_scans':2,'tree_exhaustion_semantics':'ADAPTIVE_MUTATION_BUDGET_REACHED_OR_NO_LEGAL_PACKING_COMPATIBLE_ACTION_CONFIRMED_TWICE','packing_rejection_semantics':'ADVANCE_TO_NEXT_UNSEEN_TRAIN_ROOT','legacy_replay_allowed':False,'v3_runner_allowed':False,'v3_dataset_tensor_training_commands_allowed':False,'semantic_value_target_required':True,'model_input_equivalence_aggregation_required':True,'validation_split':'VALIDATION','locked_test_opened':False,'promotion_requires_prospective_validation':True,'search_started':False,'training_started':False,'validation_started':False,'promotion_started':False,'created_unix':int(time.time())}
 validate(state)
 if sp.exists():
  existing=json.loads(sp.read_text())
  keys=('iteration_id','iteration_ordinal','parent_generation','parent_checkpoint_sha256','queue_sha256','queue_cursor','registry_branch')
  if any(existing.get(k)!=state.get(k) for k in keys):raise RuntimeError('transaction initialization collision')
  state=existing
 else:atomic(sp,state)
 out={'contract':'generation4-reward-v4-no-anchor-transaction-initialization-v3','status':'PASS','iteration_id':iid,'iteration_ordinal':a.iteration_ordinal,'parent_generation':generation,'parent_checkpoint_sha256':pointer['checkpoint_sha256'],'parent_checkpoint_metadata':str(cp.with_suffix('.json')),'state':str(sp),'state_sha256':sha(sp),'fresh_tree_required':True,'new_replay_namespace_required':True,'search_executed':False,'training_executed':False,'promotion_executed':False};a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
