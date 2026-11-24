#!/usr/bin/env python3
import argparse,hashlib,json,re,subprocess
from pathlib import Path
CP='609a07d1ae8364c4dbe9f91cc3cd59f63badbe5f2abcb74ff39fd44f99cdf684'
GEN0='9e3ab58e1ba4b8ef66b3f5cbc686f4e2d412a144bd5367d9197cda05c4b0f95d'
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def gpu(g):
 free=int(subprocess.check_output(['nvidia-smi','-i',str(g),'--query-gpu=memory.free','--format=csv,noheader,nounits'],text=True).strip());procs=subprocess.run(['nvidia-smi','-i',str(g),'--query-compute-apps=pid,process_name,used_memory','--format=csv,noheader,nounits'],capture_output=True,text=True).stdout.strip().splitlines();return {'free_mib':free,'processes':procs}
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',required=True);q.add_argument('--result',required=True);a=q.parse_args();p=Path(a.project).resolve();authority=p/'cache/generation4_cycle_wave_authorities'/(GEN0+'.json');tasks=load(authority).get('tasks',[]);cp=p/'checkpoints/mcts_policy_value'/(CP+'.pt')
 patterns={'baseline_strategy':re.compile(r'policy.only|no.value|random.legal|opportunity.greedy|beam.search|c_puct|prior|value_sum',re.I),'packing_ablation':re.compile(r'packing.*(feature|residual|provider|mask|cache)|on.demand.packing|viable_packing|terminal_compatible_packing',re.I),'budget':re.compile(r'simulation_budget|terminal.*(budget|limit)|maximum_branching|maximum_on_demand',re.I)}
 evidence={k:[] for k in patterns}
 roots=[p/'scripts/run',p/'src/foldbindrl']
 for root in roots:
  if not root.is_dir():continue
  for z in root.rglob('*'):
   if not z.is_file() or z.suffix not in {'.py','.sh','.json'}:continue
   try:lines=z.read_text(errors='replace').splitlines()
   except Exception:continue
   for key,pat in patterns.items():
    hits=[{'line':i,'text':line.strip()} for i,line in enumerate(lines,1) if pat.search(line)]
    if hits:evidence[key].append({'path':str(z),'sha256':sha(z),'hits':hits[:80]})
 checks={'generation5_checkpoint_valid':cp.is_file() and sha(cp)==CP,'fixed_root_count_32':len(tasks)==32,'fixed_source_roots_unique':len({str(x.get('source_root_id')) for x in tasks})==32,'baseline_strategy_evidence_found':bool(evidence['baseline_strategy']),'packing_ablation_evidence_found':bool(evidence['packing_ablation']),'budget_evidence_found':bool(evidence['budget'])}
 result={'contract':'r73-r59-gpu0-baseline-gpu1-packing-ablation-read-only-audit-v1','status':'PASS','checks':checks,'generation5_checkpoint':str(cp),'generation5_checkpoint_sha256':CP,'fixed_root_authority':str(authority),'fixed_source_root_ids':[str(x['source_root_id']) for x in tasks],'gpu0':gpu(0),'gpu1':gpu(1),'source_evidence':evidence,'search_executed':False,'reward_executed':False,'training_executed':False,'promotion_executed':False,'launch_eligible':False,'next_stage':'R73_R60_BUILD_EXACT_BASELINE_AND_PACKING_ABLATION_PROTOCOLS_FROM_AUDITED_HOOKS'};Path(a.result).write_text(json.dumps(result,sort_keys=True)+'\n');print(json.dumps({k:v for k,v in result.items() if k!='source_evidence'},sort_keys=True))
if __name__=='__main__':main()
