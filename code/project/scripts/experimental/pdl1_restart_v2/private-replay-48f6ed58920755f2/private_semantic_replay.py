#!/usr/bin/env python3
import argparse,collections,hashlib,json,os
from pathlib import Path
def canonical(v):return (json.dumps(v,sort_keys=True,separators=(',',':'))+'\n').encode()
def digest(v):return hashlib.sha256(canonical(v)).hexdigest()
def load(p):return json.loads(Path(p).read_text())
def failure_stage(status):
 mapping={'PASS_REWARD_READY':'PASS','FAIL_MONOMER_GATE':'MONOMER_FAIL','FAIL_COMPLEX_VALIDITY_GATE':'COMPLEX_FAIL'}
 if status not in mapping:raise RuntimeError('unsupported terminal status '+str(status))
 return mapping[status]
def terminal_decisions(project):
 # Explicit ordinary collection completion only; never scan other transactions.
 completion=load(TXN/'train_collection0000/reward_stages.complete.json')
 if completion.get('status')!='PASS':raise RuntimeError('Collection incomplete')
 path=Path(completion['terminal_evaluation']).resolve();path.relative_to(project)
 index={}
 for row in load(path).get('decisions',[]):
  fp=str(row.get('decision_fingerprint') or '')
  if not fp:raise RuntimeError('Missing terminal decision identity')
  status=str(row.get('terminal_status') or '')
  value={'terminal_status':status,'failure_stage':failure_stage(status),'source':str(path)}
  if fp in index and index[fp]!=value:raise RuntimeError('Terminal decision conflict')
  index[fp]=value
 return index

def semantic(b):
 return {'root_id':str(b['root_id']),'source_context_id':str(b['source_context_id']),'sequence':str(b['state_sequence']),'mutation_history':b.get('state_mutation_history',[]),'remaining_budget':int(b['state_remaining_budget'])}
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--snapshot-dataset',type=Path,required=True);q.add_argument('--snapshot-tensor-authority',type=Path,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();data=load(a.snapshot_dataset);ta=load(a.snapshot_tensor_authority)
 global RUN,TXN
 RUN=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
 allowed=p/'runs/pdl1_restart_v2';RUN.relative_to(allowed)
 if RUN==allowed:raise RuntimeError('Private run child required')
 a.result.resolve().relative_to(RUN);TXN=a.result.resolve().parent
 a.snapshot_tensor_authority.resolve().relative_to(RUN)
 state=load(TXN/'transaction.state.json');run=load(RUN/'RUN.json')
 if state['run_id']!=run['run_id'] or state['iteration_id']!=data.get('cycle_id'):raise RuntimeError('Run/cycle mismatch')
 tensor_receipt=load(TXN/'24_snapshot_tensors.json')
 if tensor_receipt['tensor_authority_sha256']!=hashlib.sha256(a.snapshot_tensor_authority.read_bytes()).hexdigest():raise RuntimeError('Tensor authority changed')
 if ta.get('exact_state_history_verified') is not True or ta.get('private_search_binding_verified') is not True:raise RuntimeError('Legacy tensors refused')
 if data.get('contract')!='generation4-single-iteration-structure-only-v4-one-state-one-target-dataset-v1':raise RuntimeError('snapshot dataset contract differs')
 bind={str(x['training_sample_id']):x for x in ta['records']};snap_index={}
 receipt=load(TXN/'train_collection0000/01_search.json');search_path=Path(receipt['cache_path']).resolve();search_path.relative_to(RUN)
 search=load(search_path)
 if receipt.get('status')!='PASS' or search.get('cycle_id')!=data['cycle_id']:raise RuntimeError('Private search differs')
 for snap in search['tree_snapshots']:
  for node in snap['nodes']:
   fp=str(node['node_record_fingerprint'])
   if fp in snap_index and snap_index[fp]!=snap:raise RuntimeError('Ambiguous node snapshot')
   snap_index[fp]=snap
 decisions=terminal_decisions(p);groups=collections.defaultdict(list)
 for r in data['records']:
  b=bind[str(r['training_sample_id'])];key=json.dumps(semantic(b),sort_keys=True,separators=(',',':'));groups[key].append((r,b))
 out=[]
 for key,items in sorted(groups.items()):
  events={};candidates=[]
  for r,b in items:
   ids=list(r.get('terminal_event_ids') or []);vals=list(r.get('value_target_event_values') or [])
   if len(ids)!=len(vals) or not ids or not all(ids):raise RuntimeError('terminal event identities absent')
   for eid,val in zip(ids,vals):
    val=float(val)
    if eid in events and abs(events[eid]-val)>1e-12:raise RuntimeError('terminal event reward conflict '+eid)
    events[eid]=val
   snap=snap_index.get(str(r['state_snapshot_fingerprint']));visits=-1
   if snap:
    node={str(x['node_id']):x for x in snap.get('nodes',[])}.get(str(b['state_node_id']));visits=int(node.get('visits',-1)) if node else -1
   candidates.append((visits,int(r.get('value_target_event_count',0)),str(r['state_snapshot_fingerprint']),r,b))
  visits,_,_,chosen,b=max(candidates,key=lambda x:(x[0],x[1],x[2]));state=json.loads(key);sid=digest({'contract':'generation4-corrected-semantic-state-id-v1','state':state});row=dict(chosen)
  transition=list(row.get('policy_target') or []);sequence=str(state['sequence']);no_op=[];executable=[]
  for action in transition:
   pos=int(action['position']);aa=str(action['amino_acid'])
   if pos<0 or pos>=len(sequence):raise RuntimeError('policy target position outside state sequence')
   (no_op if sequence[pos]==aa else executable).append(action)
  if no_op and executable:raise RuntimeError('mixed parent-transition and current-state policy targets')
  supervision='VALUE_ONLY_TERMINAL_STATE' if no_op else 'POLICY_AND_VALUE'
  fingerprint=str(row.get('terminal_decision_fingerprint') or '');decision=decisions.get(fingerprint)
  if decision is None:raise RuntimeError('terminal decision fingerprint unresolved '+fingerprint)
  row.update({'contract':'generation4-corrected-semantic-state-policy-value-record-v4','training_sample_id':sid,'semantic_state_id':sid,'semantic_state':state,'state_snapshot_fingerprint':chosen['state_snapshot_fingerprint'],'source_snapshot_fingerprints':sorted(str(x[0]['state_snapshot_fingerprint']) for x in items),'source_snapshot_count':len(items),'policy_source_node_visits':visits,'policy_source_selection':'CURRENT_STATE_EXECUTABLE_OR_VALUE_ONLY_PARENT_TRANSITION','policy_supervision':supervision,'transition_action_from_parent':no_op,'policy_target':executable,'value_target':sum(events.values())/len(events),'value_target_aggregation':'ARITHMETIC_MEAN_OF_UNIQUE_TERMINAL_EVENT_RETURNS','value_target_event_count':len(events),'terminal_event_ids':sorted(events),'value_target_event_values':[events[x] for x in sorted(events)],'terminal_status':decision['terminal_status'],'failure_stage':decision['failure_stage'],'failure_stage_source':'TERMINAL_DECISION_FINGERPRINT_CONTENT_ADDRESS','reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'})
  out.append(row)
 roots=collections.defaultdict(list)
 for r in out:roots[str(r['root_id'])].append(r)
 for rows in roots.values():
  for r in rows:r['sample_weight']=1.0/(len(roots)*len(rows))
 train=[x for x in out if x['split']=='TRAIN'];valid=[x for x in out if x['split']=='VALIDATION']
 if not train or not valid:raise RuntimeError('semantic train/validation split empty')
 value_only=sum(x['policy_supervision']=='VALUE_ONLY_TERMINAL_STATE' for x in out)
 stage_counts=dict(collections.Counter(x['failure_stage'] for x in out))
 doc={'contract':'generation4-single-iteration-corrected-semantic-state-replay-v4','status':'PASS','cycle_id':data['cycle_id'],'source_snapshot_dataset':str(a.snapshot_dataset.resolve()),'source_snapshot_dataset_sha256':a.snapshot_dataset.stem,'source_snapshot_tensor_authority':str(a.snapshot_tensor_authority.resolve()),'records':out,'record_count':len(out),'semantic_state_count':len(out),'source_snapshot_record_count':len(data['records']),'collapsed_duplicate_snapshot_count':len(data['records'])-len(out),'root_count':len(roots),'train_record_count':len(train),'validation_record_count':len(valid),'sample_weight_sum':sum(x['sample_weight'] for x in out),'value_only_terminal_state_count':value_only,'policy_supervised_state_count':len(out)-value_only,'failure_stage_counts':stage_counts,'failure_stage_semantics':'PASS_OR_FIRST_TERMINAL_STRUCTURE_GATE_FAILURE_FROM_CONTENT_ADDRESSED_TERMINAL_DECISION','value_target_semantics':'MEAN_UNIQUE_TERMINAL_RETURN_PER_SEMANTIC_STATE','policy_target_semantics':'CURRENT_STATE_EXECUTABLE_ACTIONS_ONLY_PARENT_TRANSITIONS_RETAINED_AS_VALUE_ONLY','reward_version':'GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE','legacy_replay_used':False,'training_executed':False}
 payload=canonical(doc);h=hashlib.sha256(payload).hexdigest();root=RUN/'cache/semantic_replay_datasets';root.mkdir(parents=True,exist_ok=True);artifact=root/(h+'.json')
 if not artifact.exists():tmp=artifact.with_suffix('.json.tmp.'+str(os.getpid()));tmp.write_bytes(payload);os.replace(tmp,artifact)
 result={'contract':'generation4-corrected-semantic-replay-v4-binding-v1','status':'PASS','dataset':str(artifact),'dataset_sha256':h,'record_count':len(out),'semantic_state_count':len(out),'collapsed_duplicate_snapshot_count':doc['collapsed_duplicate_snapshot_count'],'train_record_count':len(train),'validation_record_count':len(valid),'sample_weight_sum':doc['sample_weight_sum'],'failure_stage_counts':stage_counts,'failure_stage_supervision_present':True,'reward_version':doc['reward_version'],'training_executed':False}
 a.result.write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
