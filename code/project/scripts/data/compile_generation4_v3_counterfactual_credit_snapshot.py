#!/usr/bin/env python3
import argparse, hashlib, json, os, tempfile
from pathlib import Path
import torch
def sha(path):return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def atomic_json(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--manifest',type=Path,required=True);ap.add_argument('--output',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();manifest=json.loads(a.manifest.read_text())
 if manifest.get('contract')!='generation4-v3-counterfactual-cumulative-manifest-v1' or a.manifest.stem!=manifest.get('manifest_sha256'):raise RuntimeError('counterfactual manifest differs')
 groups=[]
 for entry in manifest['entries']:
  path=Path(entry['dataset']);doc=json.loads(path.read_text())
  if path.stem!=entry['dataset_sha256'] or doc.get('dataset_sha256')!=entry['dataset_sha256']:raise RuntimeError('counterfactual dataset identity differs')
  groups.extend(doc['groups'])
 flat=[]
 for gi,group in enumerate(groups):
  for action in group['actions']:flat.append({'group_index':gi,'root_id':group['root_id'],'node_id':group['node_id'],'position':int(action['position']),'amino_acid':str(action['amino_acid']),'behavior_visit_probability':float(action.get('behavior_visit_probability',0.0)),'reward_advantage':float(action.get('reward_advantage',0.0)),'group_reliability':float(group['reliability']),'informative':bool(group['informative'])})
 payload={'contract':'generation4-v3-counterfactual-compiled-credit-snapshot-v1','manifest_sha256':manifest['manifest_sha256'],'groups':groups,'actions':flat,'group_count':len(groups),'informative_group_count':sum(bool(x['informative']) for x in groups)}
 a.output.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=a.output.parent,prefix=a.output.name+'.tmp.');os.close(fd);torch.save(payload,tmp);os.replace(tmp,a.output);digest=sha(a.output)
 result={'contract':'generation4-v3-counterfactual-compiled-credit-snapshot-build-v1','status':'PASS','snapshot':str(a.output.resolve()),'snapshot_sha256':digest,'manifest_sha256':manifest['manifest_sha256'],'group_count':len(groups),'informative_group_count':payload['informative_group_count'],'action_count':len(flat),'continuous_pt_written':True,'training_executed':False,'promotion_executed':False};atomic_json(a.result,result);print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
