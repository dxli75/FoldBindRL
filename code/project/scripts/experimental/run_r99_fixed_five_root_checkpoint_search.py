#!/usr/bin/env python3
import argparse, hashlib, json, math, os, subprocess, tempfile, time
from pathlib import Path

CHECKPOINTS=(
 ("original", "0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91"),
 ("generation01", "75d6d234d3f4ce113b4686f9fc63bbe6fb63fb5e459c7ef6837f3a933dd89972"),
 ("generation05", "5d16df3202111f79025d9017c8a12c171c6871c6ea07d4c13e0dbdeecf82c073"),
 ("generation10", "302a27f3e79c36f2aab5032fc7535686ef4fdd22f82da5a6b5bf75ec0482a940"),
)
QUEUE='generation4_reward_v4_no_anchor_train_queue_a4403733a4f50cf4aad2bccc9b1b72e11993672dff811aa5c2fbda4ee1ea7879.json'; REWARD='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(path):return json.loads(Path(path).read_text())
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def entropy(values):
 values=[float(x) for x in values if isinstance(x,(int,float)) and float(x)>0];total=sum(values)
 return -sum((x/total)*math.log(x/total) for x in values) if total else None
def policy_values(target):
 if isinstance(target,dict):return list(target.values())
 if isinstance(target,list):
  if all(isinstance(x,(int,float)) for x in target):return target
  values=[]
  for item in target:
   if isinstance(item,dict):
    for key in ('visit_probability','probability','value'):
     if isinstance(item.get(key),(int,float)):values.append(item[key]);break
  return values
 return []
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--python',type=Path,required=True);ap.add_argument('--search',type=Path,required=True);ap.add_argument('--builder',type=Path,required=True);ap.add_argument('--physical-gpu-id',type=int,required=True);ap.add_argument('--work-root',type=Path,required=True);ap.add_argument('--progress',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();work=a.work_root.resolve();work.mkdir(parents=True,exist_ok=True);queue=p/'configs/training'/QUEUE;config=p/'configs/learning_cycles/pdl1_generic_v1.json';native=p/load(config)['artifacts']['packing_features'];env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id),'R99_PACKING_CACHE_ROOT':str(work/'isolated_packing_cache'),'R99_SEARCH_CACHE_ROOT':str(work/'isolated_search_cache')}
 summaries=[];source_ids=None;sequence_sets={};started=time.time()
 for index,(label,digest) in enumerate(CHECKPOINTS,1):
  cp=p/'checkpoints/mcts_policy_value'/(digest+'.pt')
  if not cp.is_file():
   candidates=list((p/'cache/generation4_reward_v4_no_anchor_joint_policy_value_v2_quarantined_candidates').glob(digest+'.pt'))
   if len(candidates)!=1:raise RuntimeError('checkpoint resolution failed for '+digest+'; canonical='+str(cp)+' quarantine_matches='+str(len(candidates)))
   cp=candidates[0]
  if hashlib.sha256(cp.read_bytes()).hexdigest()!=digest:raise RuntimeError('checkpoint digest differs for '+str(cp))
  stage=work/f'{label}_{digest[:12]}';stage.mkdir(parents=True,exist_ok=True);state=stage/'state.json';binding=stage/'binding.json';output=stage/'search.json';stdout=stage/'search.stdout';stderr=stage/'search.stderr';identity='r107-fixed-five-roots-'+digest
  atomic(state,{'iteration_id':identity,'queue':str(queue),'queue_cursor':0,'successful_root_target':5,'parent_checkpoint_sha256':digest,'reward_version':REWARD})
  subprocess.run([str(a.python),str(a.builder),'--project',str(p),'--transaction-state',str(state),'--output-root',str(work/'bindings'),'--result',str(binding)],env=env,check=True)
  bind=load(binding);authority=load(bind['collection_authority']);current=authority['selected_source_root_ids']
  if source_ids is None:source_ids=current
  if current!=source_ids:raise RuntimeError('fixed source root identity differs across checkpoints')
  reusable=False
  if output.is_file():
   try: reusable=load(output).get('status')=='PASS'
   except Exception: reusable=False
  if not reusable:
   with stdout.open('w') as out,stderr.open('w') as err:subprocess.run([str(a.python),str(a.search),'--project',str(p),'--authority',bind['collection_authority'],'--ledger',bind['search_ledger'],'--config',str(config),'--checkpoint',str(cp),'--native_feature',str(native),'--output',str(output),'--wave-index','0','--physical-gpu-id',str(a.physical_gpu_id)],env=env,stdout=out,stderr=err,check=True)
  doc=load(output);requests=doc.get('terminal_requests') or [];sequences={str(x.get('sequence')) for x in requests if x.get('sequence')};sequence_sets[label]=sequences;per_root=doc.get('per_root_results') or [];entropies=[entropy(policy_values(x.get('root_policy_target'))) for x in per_root];entropies=[x for x in entropies if x is not None];snapshots=doc.get('tree_snapshots') or [];nodes=[node for snap in snapshots for node in (snap.get('nodes') or [])]
  summary={'checkpoint_label':label,'checkpoint_sha256':digest,'checkpoint_path':str(cp),'reused_completed_search':reusable,'status':doc.get('status'),'root_count':doc.get('root_count'),'simulations_per_root':doc.get('simulations_per_root'),'total_simulation_count':doc.get('total_simulation_count'),'terminal_request_count':len(requests),'unique_terminal_sequence_count':len(sequences),'fresh_terminal_request_count':doc.get('fresh_terminal_request_count'),'packing_disk_hit_count':doc.get('persistent_packing_disk_hit_count'),'packing_memory_hit_count':doc.get('persistent_packing_memory_hit_count'),'packing_miss_count':doc.get('persistent_packing_miss_count'),'packing_write_count':doc.get('persistent_packing_write_count'),'tree_snapshot_count':len(snapshots),'tree_node_count':len(nodes),'mean_root_policy_entropy':sum(entropies)/len(entropies) if entropies else None,'search_result':str(output),'search_result_sha256':hashlib.sha256(output.read_bytes()).hexdigest()};summaries.append(summary);atomic(a.progress,{'contract':'r107-fixed-root-search-progress-v1','status':'RUNNING','completed_checkpoint_count':index,'total_checkpoint_count':len(CHECKPOINTS),'latest':summary,'fixed_source_root_ids':source_ids,'elapsed_seconds':time.time()-started})
 overlaps=[]
 labels=[x[0] for x in CHECKPOINTS]
 for li,left in enumerate(labels):
  for right in labels[li+1:]:
   aseq=sequence_sets[left];bseq=sequence_sets[right];union=aseq|bseq;overlaps.append({'left':left,'right':right,'intersection_count':len(aseq&bseq),'union_count':len(union),'jaccard':len(aseq&bseq)/len(union) if union else None})
 report={'contract':'r107-fixed-five-root-four-checkpoint-mcts-comparison-v1','status':'PASS','physical_gpu_id':a.physical_gpu_id,'fixed_source_root_ids':source_ids,'checkpoint_count':len(CHECKPOINTS),'root_count_per_checkpoint':5,'simulations_per_root':12,'total_expected_simulations':len(CHECKPOINTS)*5*12,'search_executed':True,'structure_prediction_executed':False,'reward_executed':False,'training_executed':False,'checkpoint_written':False,'promotion_executed':False,'production_pointer_mutated':False,'production_packing_cache_mutated':False,'isolated_packing_cache':str(work/'isolated_packing_cache'),'summaries':summaries,'terminal_sequence_overlaps':overlaps,'elapsed_seconds':time.time()-started};atomic(a.result,report);atomic(a.progress,{'contract':'r107-fixed-root-search-progress-v1','status':'PASS','completed_checkpoint_count':len(CHECKPOINTS),'total_checkpoint_count':len(CHECKPOINTS),'result':str(a.result),'elapsed_seconds':time.time()-started});print(json.dumps(report,sort_keys=True))
if __name__=='__main__':main()
