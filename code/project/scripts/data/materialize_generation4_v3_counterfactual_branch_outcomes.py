#!/usr/bin/env python3
import argparse, json, os, statistics, tempfile
from pathlib import Path

def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--authority',type=Path,required=True);ap.add_argument('--portfolio',type=Path,required=True);ap.add_argument('--terminal-evaluation',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();authority=json.loads(a.authority.read_text());portfolio=json.loads(a.portfolio.read_text());terminal=json.loads(a.terminal_evaluation.read_text())
 if authority.get('contract')!='generation4-v3-counterfactual-branch-search-authority-v1':raise RuntimeError('counterfactual authority differs')
 tasks={str(x['task_id']):x for x in authority['tasks']};candidates={str(x['candidate_id']):x for x in portfolio['candidates']};decisions={str(x['candidate_id']):x for x in terminal['decisions']}
 if set(candidates)!=set(decisions):raise RuntimeError('portfolio/terminal candidate coverage differs')
 by_task={key:[] for key in tasks}
 for cid,candidate in candidates.items():
  tid=str(candidate['task_id'])
  if tid not in by_task:raise RuntimeError('terminal candidate task absent from branch authority')
  by_task[tid].append(decisions[cid])
 outcomes=[]
 for tid,task in sorted(tasks.items()):
  state=dict(task['counterfactual_initial_state']);action=dict(state['forced_action']);rows=by_task[tid];passed=[float(x['terminal_reward']) for x in rows if x.get('terminal_status')=='PASS_REWARD_READY' and isinstance(x.get('terminal_reward'),(int,float))]
  if passed:kind='STRUCTURE_REWARD';reward=statistics.mean(passed);reason=None
  else:kind='STRUCTURE_FAILURE_REWARD';reward=-1.0;reason=';'.join(sorted({str(x.get('terminal_status')) for x in rows})) or 'NO_TERMINAL_CANDIDATE'
  outcomes.append({'group_sha256':task['counterfactual_group_sha256'],'branch_index':int(task['counterfactual_branch_index']),'counterfactual_root_id':task['root_id'],'source_root_id':task['source_root_id'],'task_id':tid,'tree_id':task['tree_id'],'state_sha256':state['state_sha256'],'position':int(action['position']),'amino_acid':str(action['amino_acid']),'outcome_type':kind,'terminal_reward':reward,'evaluated_terminal_count':len(rows),'passing_terminal_count':len(passed),'reason':reason})
 result={'contract':'generation4-v3-counterfactual-branch-outcomes-v1','status':'PASS','authority_sha256':a.authority.stem,'portfolio_sha256':a.portfolio.stem,'terminal_evaluation_sha256':a.terminal_evaluation.stem,'outcome_count':len(outcomes),'structure_reward_count':sum(x['outcome_type']=='STRUCTURE_REWARD' for x in outcomes),'structure_failure_reward_count':sum(x['outcome_type']=='STRUCTURE_FAILURE_REWARD' for x in outcomes),'outcomes':outcomes};atomic(a.result,result);print(json.dumps(result,sort_keys=True))
if __name__=='__main__':main()
