#!/usr/bin/env python3
import argparse, hashlib, json, os
from pathlib import Path
import numpy as np

CONTRACT='generation4-single-iteration-corrected-semantic-state-replay-v4'
AUTH_CONTRACT='generation4-single-iteration-structure-only-v4-tensor-authority-v1'
REWARD='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
KEYS=('root_id','source_context_id','sequence','mutation_history','remaining_budget')
def load(p): return json.loads(Path(p).read_text())
def canon(x): return json.dumps(x,sort_keys=True,separators=(',',':')).encode()
def digest(x): return hashlib.sha256(canon(x)).hexdigest()
def file_sha(p): return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def semantic_from_record(r):
 return {'root_id':str(r['root_id']),'source_context_id':str(r['source_context_id']),'sequence':str(r['state_sequence']),'mutation_history':r.get('state_mutation_history',[]),'remaining_budget':int(r['state_remaining_budget'])}
def tensor_digest(archive,prefix,keys):
 h=hashlib.sha256()
 for key in sorted(keys):
  arr=np.asarray(archive[prefix+'__'+key]);h.update(key.encode());h.update(str(arr.dtype).encode());h.update(canon(list(arr.shape)));h.update(arr.tobytes(order='C'))
 return h.hexdigest()
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);ap.add_argument('--cycle-id',required=True);ap.add_argument('--dataset',type=Path,required=True);ap.add_argument('--cycle-authority',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();dp=a.dataset.resolve()
 data=load(dp)
 if file_sha(dp)!=dp.stem or data.get('contract')!=CONTRACT or data.get('cycle_id')!=a.cycle_id or data.get('reward_version')!=REWARD: raise RuntimeError('semantic replay identity differs')
 source=Path(data['source_snapshot_tensor_authority']).resolve();auth=load(source)
 if file_sha(source)!=source.stem or auth.get('contract')!=AUTH_CONTRACT or auth.get('cycle_id')!=a.cycle_id or auth.get('status')!='PASS': raise RuntimeError('snapshot tensor authority differs')
 archive_path=Path(auth['tensor_archive']).resolve()
 if file_sha(archive_path)!=auth['tensor_archive_sha256']: raise RuntimeError('snapshot tensor archive differs')
 index={}
 for r in auth['records']: index.setdefault(digest(semantic_from_record(r)),[]).append(r)
 arrays={};records=[];bindings=[]
 with np.load(archive_path,allow_pickle=False) as src:
  for row in data['records']:
   sid=str(row['training_sample_id']);sem=dict(row['semantic_state']);sem['root_id']=str(sem['root_id']);sem['source_context_id']=str(sem['source_context_id']);sem['sequence']=str(sem['sequence']);sem['remaining_budget']=int(sem['remaining_budget'])
   members=index.get(digest(sem),[])
   if not members: raise RuntimeError('semantic state absent from snapshot tensors: '+sid)
   member_digests={tensor_digest(src,str(m['training_sample_id']),m['tensor_keys']) for m in members}
   if len(member_digests)!=1: raise RuntimeError('equivalent semantic state has non-equivalent tensors: '+sid)
   chosen=sorted(members,key=lambda x:str(x['training_sample_id']))[0];old=str(chosen['training_sample_id'])
   for key in chosen['tensor_keys']: arrays[sid+'__'+key]=np.asarray(src[old+'__'+key])
   if row.get('failure_stage') not in ('PASS','MONOMER_FAIL','COMPLEX_FAIL'):raise RuntimeError('explicit failure stage absent: '+sid)
   rec=dict(chosen);rec.update({'tensor_root_id':sid,'training_sample_id':sid,'semantic_state_id':str(row['semantic_state_id']),'terminal_status':str(row['terminal_status']),'failure_stage':str(row['failure_stage']),'failure_stage_source':str(row['failure_stage_source']),'source_snapshot_training_sample_ids':sorted(str(x['training_sample_id']) for x in members),'source_snapshot_count':len(members),'source_tensor_digest':next(iter(member_digests))})
   records.append(rec);bindings.append({'training_sample_id':sid,'tensor_root_id':sid,'semantic_state_id':str(row['semantic_state_id']),'root_id':str(row['root_id'])})
 if len(records)!=int(data['record_count']) or len({x['training_sample_id'] for x in records})!=len(records): raise RuntimeError('one semantic state one tensor invariant failed')
 outdir=p/'cache/generation4_reward_v4_no_anchor_semantic_tensors';outdir.mkdir(parents=True,exist_ok=True);tmp=outdir/('tmp.'+str(os.getpid())+'.npz');np.savez_compressed(tmp,**arrays);th=file_sha(tmp);tensor=outdir/(th+'.npz');os.replace(tmp,tensor)
 stage_counts={x:sum(r['failure_stage']==x for r in records) for x in ('PASS','MONOMER_FAIL','COMPLEX_FAIL')}
 core={'contract':'generation4-corrected-semantic-state-tensor-authority-v4','status':'PASS','cycle_id':a.cycle_id,'cycle_wave_index':0,'dataset_sha256':dp.stem,'source_snapshot_tensor_authority':str(source),'tensor_archive':str(tensor),'tensor_archive_sha256':th,'tensor_root_count':len(records),'dynamic_state_binding_count':len(bindings),'failure_stage_counts':stage_counts,'failure_stage_supervision_present':True,'records':records,'state_bindings':bindings,'reward_version':REWARD,'legacy_replay_used':False,'legacy_tier_selection_used':False,'training_executed':False}
 payload=canon(core);mh=hashlib.sha256(payload).hexdigest();manifest=outdir/(mh+'.json');manifest.write_bytes(payload)
 out={'contract':'generation4-corrected-semantic-state-tensor-materialization-v4','status':'PASS','cycle_id':a.cycle_id,'tensor_authority':str(manifest),'tensor_authority_sha256':mh,'tensor_archive':str(tensor),'tensor_archive_sha256':th,'training_record_count':len(records),'dynamic_state_binding_count':len(bindings),'tensor_root_count':len(records),'failure_stage_counts':stage_counts,'failure_stage_supervision_present':True,'semantic_state_rekeyed':True,'source_tensor_equivalence_verified':True,'legacy_tier_selection_used':False,'normalized_weighted_trainer_ready':True,'reward_version':REWARD,'legacy_replay_used':False,'checkpoint_written':False,'training_executed':False,'next_stage':'SINGLE_ITERATION_WEIGHTED_TRAINING_PREFLIGHT'}
 a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
