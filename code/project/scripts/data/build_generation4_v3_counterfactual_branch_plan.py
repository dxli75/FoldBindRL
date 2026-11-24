#!/usr/bin/env python3
import argparse, json, os, tempfile
from pathlib import Path
from foldbindrl.mcts.counterfactual_branching import build_plan

def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--search',type=Path,required=True);ap.add_argument('--output-root',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();source=json.loads(a.search.read_text())
 evidence=source.get('internal_node_evidence') or {};records=evidence.get('records') or []
 if int(evidence.get('record_count',-1))!=len(records):raise RuntimeError('internal-node evidence count differs')
 plan=build_plan(records,maximum_states_per_root=1,maximum_actions_per_state=2,threshold=.25)
 raw=(json.dumps(plan,sort_keys=True,separators=(',',':'))+'\n').encode();target=a.output_root/'plans'/(plan['plan_sha256']+'.json');target.parent.mkdir(parents=True,exist_ok=True)
 if target.exists() and target.read_bytes()!=raw:raise RuntimeError('counterfactual plan collision')
 target.write_bytes(raw)
 result={'contract':'generation4-v3-counterfactual-branch-plan-build-v1','status':'PASS','plan':str(target),'plan_sha256':plan['plan_sha256'],'source_search':str(a.search.resolve()),'group_count':len(plan['groups']),'branch_count':sum(len(x['branches']) for x in plan['groups']),'maximum_states_per_root':1,'maximum_actions_per_state':2,'search_executed':False,'training_executed':False,'promotion_executed':False};atomic(a.result,result);print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
