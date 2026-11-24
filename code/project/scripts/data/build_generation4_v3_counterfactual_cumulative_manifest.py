#!/usr/bin/env python3
import argparse, hashlib, json, os, tempfile
from pathlib import Path
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def logical(doc,field):return hashlib.sha256(json.dumps({k:v for k,v in doc.items() if k!=field},sort_keys=True,separators=(',',':'),ensure_ascii=False).encode()).hexdigest()
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--current-dataset',type=Path,required=True);ap.add_argument('--previous-manifest',type=Path);ap.add_argument('--output-root',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();current=json.loads(a.current_dataset.read_text())
 if current.get('contract')!='generation4-v3-counterfactual-credit-dataset-v1' or current.get('dataset_sha256')!=logical(current,'dataset_sha256') or a.current_dataset.stem!=current.get('dataset_sha256'):raise RuntimeError('counterfactual dataset content address differs')
 entries=[]
 if a.previous_manifest:
  previous=json.loads(a.previous_manifest.read_text())
  if previous.get('contract')!='generation4-v3-counterfactual-cumulative-manifest-v1' or previous.get('manifest_sha256')!=logical(previous,'manifest_sha256') or a.previous_manifest.stem!=previous.get('manifest_sha256'):raise RuntimeError('previous counterfactual manifest differs')
  entries=list(previous['entries'])
 row={'dataset':str(a.current_dataset.resolve()),'dataset_sha256':str(current['dataset_sha256']),'dataset_file_sha256':sha(a.current_dataset),'group_count':int(current['group_count']),'informative_group_count':int(current['informative_group_count'])}
 if row['dataset_sha256'] not in {x['dataset_sha256'] for x in entries}:entries.append(row)
 core={'contract':'generation4-v3-counterfactual-cumulative-manifest-v1','namespace':'V3_COUNTERFACTUAL_V1_ONLY','entry_count':len(entries),'entries':entries,'legacy_replay_count':0,'v2_replay_count':0,'original_v3_replay_count':0}
 identity=hashlib.sha256(json.dumps(core,sort_keys=True,separators=(',',':'),ensure_ascii=False).encode()).hexdigest();doc={**core,'manifest_sha256':identity}
 target=a.output_root/'manifests'/(identity+'.json');atomic(target,doc)
 result={'contract':'generation4-v3-counterfactual-cumulative-manifest-build-v1','status':'PASS','manifest':str(target),'manifest_sha256':identity,'entry_count':len(entries),'informative_group_count':sum(x['informative_group_count'] for x in entries),'v2_replay_count':0,'original_v3_replay_count':0,'training_executed':False,'promotion_executed':False};atomic(a.result,result);print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
