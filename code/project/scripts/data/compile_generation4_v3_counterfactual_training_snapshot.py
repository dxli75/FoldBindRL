#!/usr/bin/env python3
import argparse, hashlib, importlib.util, json, math, os, sys, tempfile, time
from pathlib import Path
import numpy as np
import torch
VALIDATION_SCAFFOLDS=('HHH_bc_14026','HHH_ems_00334','HHH_ems_01688','HHH_ems_02374','HHH_ems_03688','HHH_ems_04467')
def module(path,name):
 spec=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(spec);sys.modules[name]=m;spec.loader.exec_module(m);return m
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def canonical(v):return json.dumps(v,sort_keys=True,separators=(',',':'))
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def progress(path,event,**kw):atomic(path,{'status':'RUNNING','event':event,'unix_time':time.time(),**kw})
def save_pt(path,doc):
 path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);torch.save(doc,tmp);os.replace(tmp,path)
def scaffold(row):
 for key in ('scaffold_id','source_scaffold_id','scaffold'):
  if row.get(key):return str(row[key])
 raise RuntimeError('row has no scaffold identity')
def rid(row):return str(row.get('training_sample_id') or row.get('record_id') or hashlib.sha256(canonical(row).encode()).hexdigest())
def stats(values):
 a=np.asarray(values,dtype=float);return (float(a.mean()),float(a.std())) if len(a) else (None,None)
def fixed_split(rows,cache_root):
 ids=[rid(x) for x in rows]
 if len(ids)!=len(set(ids)):raise RuntimeError('collapsed rows do not have unique stable identities')
 key=hashlib.sha256(canonical({'contract':'fixed-six-heldout-scaffolds-v1','validation_scaffolds':VALIDATION_SCAFFOLDS,'record_ids':sorted(ids)}).encode()).hexdigest();path=cache_root/(key+'.json');by_id={rid(x):x for x in rows}
 if path.is_file():
  doc=json.loads(path.read_text());train=[by_id[x] for x in doc['train_record_ids']];validation=[by_id[x] for x in doc['validation_record_ids']];hit=True
 else:
  held=set(VALIDATION_SCAFFOLDS);validation=[x for x in rows if scaffold(x) in held];train=[x for x in rows if scaffold(x) not in held]
  observed={scaffold(x) for x in validation}
  if not observed.issubset(held):raise RuntimeError('fixed held-out scaffold mapping differs: '+repr(sorted(observed-held)))
  if not train or not validation:raise RuntimeError('fixed split produced an empty partition')
  doc={'contract':'generation4-v3-fixed-scaffold-split-cache-v2','split_cache_key':key,'validation_scaffolds':list(VALIDATION_SCAFFOLDS),'observed_validation_scaffolds':sorted(observed),'absent_validation_scaffolds':sorted(held-observed),'train_record_ids':[rid(x) for x in train],'validation_record_ids':[rid(x) for x in validation]};atomic(path,doc);hit=False
 all_mean,all_std=stats([x['value_target'] for x in rows]);tm,ts=stats([x['value_target'] for x in train]);vm,vs=stats([x['value_target'] for x in validation]);split={'method':'FIXED_SIX_HELDOUT_SCAFFOLDS_DIRECT_MAPPING_V1','split_cache_key':key,'split_cache_hit':hit,'validation_scaffolds':list(VALIDATION_SCAFFOLDS),'train_count':len(train),'validation_count':len(validation),'train_scaffold_count':len({scaffold(x) for x in train}),'validation_scaffold_count':len({scaffold(x) for x in validation}),'global_target_mean':all_mean,'global_target_std':all_std,'train_target_mean':tm,'train_target_std':ts,'validation_target_mean':vm,'validation_target_std':vs};return train,validation,split,path,hit
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--manifest',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);ap.add_argument('--progress',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();started=time.time();manifest=json.loads(a.manifest.read_text());pairs=manifest.get('pairs') or []
 if manifest.get('contract')!='generation4-v3-only-cumulative-delayed-credit-manifest-v1':raise RuntimeError('V3 cumulative manifest contract differs')
 progress(a.progress,'DATA_PREP_START',pair_count=len(pairs),pairs_completed=0);base=module(p/'scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py','v3_fixed_base');support=module(p/'scripts/experimental/v3_cumulative_delayed_credit_tensor_support.py','v3_fixed_support');pair_cache=p/'cache/generation4_v3_counterfactual_compiled_pair_snapshots';parts=[];hits=0;misses=0
 for index,pair in enumerate(pairs,1):
  dataset=Path(pair['dataset']);authority=Path(pair['tensor_authority'])
  if sha(dataset)!=pair['dataset_sha256'] or sha(authority)!=pair['tensor_authority_sha256']:raise RuntimeError('pair checksum differs')
  key=hashlib.sha256((pair['dataset_sha256']+':'+pair['tensor_authority_sha256']).encode()).hexdigest();part_path=pair_cache/(key+'.pt')
  if part_path.is_file():part=torch.load(part_path,map_location='cpu',weights_only=False);hits+=1
  else:
   ds,auth,samples,digests,conflicts=base.prepare(dataset,authority);part={'contract':'generation4-v3-compiled-pair-fragment-v1','dataset_sha256':pair['dataset_sha256'],'tensor_authority_sha256':pair['tensor_authority_sha256'],'records':ds['records'],'samples':samples,'digests':digests,'conflicts':conflicts};save_pt(part_path,part);misses+=1
  parts.append(part);progress(a.progress,'DATA_PREP_PAIR',pair_count=len(pairs),pairs_completed=index,cache_hits=hits,cache_misses=misses,iteration_ordinal=pair.get('iteration_ordinal'))
 rows=[];samples={};digests={};conflicts={}
 for part in parts:
  rows.extend(part['records'])
  for key,value in part['samples'].items():
   if key in samples and digests[key]!=part['digests'][key]:raise RuntimeError('duplicate tensor digest differs')
   samples[key]=value;digests[key]=part['digests'][key]
  conflicts.update(part['conflicts'])
 if conflicts:raise RuntimeError('compiled pair conflicts present')
 progress(a.progress,'DATA_PREP_EQUIVALENCE_COLLAPSE',raw_record_count=len(rows));rows,samples=support.collapse_model_input_equivalence(rows,samples,digests);progress(a.progress,'DATA_PREP_FIXED_SCAFFOLD_SPLIT',unique_record_count=len(rows),algorithm='DIRECT_MAPPING');train,validation,split,split_path,split_hit=fixed_split(rows,p/'cache/generation4_v3_counterfactual_fixed_scaffold_splits');policy_train=[r for r in train if r.get('policy_target')];policy_validation=[r for r in validation if r.get('policy_target')];progress(a.progress,'DATA_PREP_SUBSETS',train_count=len(train),validation_count=len(validation),policy_train_count=len(policy_train),policy_validation_count=len(policy_validation),split_cache_hit=split_hit)
 snapshot={'contract':'generation4-v3-incremental-compiled-training-snapshot-v3','manifest_sha256':sha(a.manifest),'rows':rows,'samples':samples,'train':train,'validation':validation,'split':split,'policy_train':policy_train,'policy_validation':policy_validation};save_pt(a.output,snapshot);digest=sha(a.output);elapsed=time.time()-started;result={'contract':'generation4-v3-incremental-fixed-split-training-snapshot-result-v3','status':'PASS','snapshot':str(a.output),'snapshot_sha256':digest,'manifest_sha256':snapshot['manifest_sha256'],'pair_count':len(pairs),'pair_cache_hits':hits,'pair_cache_misses':misses,'split_cache':str(split_path),'split_cache_hit':split_hit,'fixed_validation_scaffolds':list(VALIDATION_SCAFFOLDS),'record_count':len(rows),'train_count':len(train),'validation_count':len(validation),'policy_train_count':len(policy_train),'policy_validation_count':len(policy_validation),'data_prep_seconds':elapsed,'incremental_pair_cache':True,'fixed_split_direct_mapping':True};atomic(a.result,result);atomic(a.progress,{'status':'PASS','event':'DATA_PREP_END','elapsed_seconds':elapsed,'pair_cache_hits':hits,'pair_cache_misses':misses,'split_cache_hit':split_hit,'snapshot_sha256':digest});print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
