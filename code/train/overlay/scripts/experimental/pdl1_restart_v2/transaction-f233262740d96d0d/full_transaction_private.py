#!/usr/bin/env python3
import argparse, hashlib, json, os, subprocess, tempfile
from pathlib import Path
from transaction_router import validate_runtime, rewrite

V="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
def rank_or_missing(value):return -1 if value is None else value

def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def atomic(path,doc):
 path=Path(path);path.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,sort_keys=True)+'\n');os.replace(tmp,path)
def passed(p):
 try:return load(p).get('status')=='PASS'
 except Exception:return False
def result_value(p,key):return load(p)[key]
def run(argv,stdout,stderr,env,materialize=None):
 argv=rewrite(argv);stdout=Path(stdout);stderr=Path(stderr);stdout.parent.mkdir(parents=True,exist_ok=True)
 with stdout.open('w') as out,stderr.open('w') as err:subprocess.run([str(x) for x in argv],stdout=out,stderr=err,env=env,check=True)
 if materialize:
  lines=[x for x in stdout.read_text().splitlines() if x.strip()]
  if not lines:raise RuntimeError('stage emitted no JSON: '+str(stdout))
  doc=None
  for line in reversed(lines):
   try:doc=json.loads(line);break
   except Exception:continue
  if not isinstance(doc,dict):raise RuntimeError('stage emitted no parseable JSON: '+str(stdout))
  atomic(materialize,doc)
def stage(root,name,argv,env,materialize=False):
 result=root/(name+'.json')
 print('STAGE '+str(root.name)+'/'+name+(' [reuse]' if passed(result) else ' [execute]'),flush=True)
 if not passed(result):run(argv,root/(name+'.stdout'),root/(name+'.stderr'),env,result if materialize else None)
 if not passed(result):raise RuntimeError(name+' did not produce PASS')
 return result
def phase(sp,name,**updates):
 d=load(sp);d.update(updates);d['phase']=name;atomic(sp,d)
def structure_tail(project,python,root,authority,ledger,checkpoint,config,gpu,env):
 search=stage(root,'01_search',[python,project/'scripts/run/run_generation4_reward_v4_no_anchor_search.py','--project',project,'--authority',authority,'--ledger',ledger,'--config',config,'--checkpoint',checkpoint,'--native_feature',project/load(config)['artifacts']['packing_features'],'--output',root/'01_search.json','--wave-index','0','--physical-gpu-id',gpu],env)
 portfolio=stage(root,'02_terminal_portfolio',[python,project/'scripts/data/build_generation4_checkpoint_scoped_cycle_terminal_portfolio.py','--project',project,'--repaired-search',result_value(search,'cache_path'),'--authority',authority,'--config',config,'--output',root/'02_terminal_portfolio.json'],env)
 wp=stage(root,'03_esmfold_workplan',[python,project/'scripts/data/build_mcts_portfolio_esmfold_workplan.py','--project-root',project,'--portfolio',result_value(portfolio,'portfolio'),'--write'],env,True)
 cfg=load(config)
 stage(root,'04_esmfold_run',[python,project/'scripts/run/run_terminal_workplan_esmfold.py','--project-root',project,'--terminal-workplan',result_value(wp,'cache_path'),'--esm-fold',cfg['esm_fold'],'--mkdssp',cfg['mkdssp'],'--work-root',root/'esmfold_work','--physical-gpu-id',gpu,'--request-limit','0','--timeout',cfg['esmfold']['timeout_seconds'],'--write'],env,True)
 complete=root/'reward_stages.complete.json'
 if not passed(complete):
  renv={**env,'PROJECT':str(project),'PYTHON':str(python),'RUN_ROOT':str(root),'WAVE_INDEX':'0','PHYSICAL_GPU_ID':str(gpu),'REWARD_PIPELINE_VERSION':V,'MATCHED_EVALUATION_ONLY':'1','REWARD_RUNTIME_CONFIG':str(config)}
  run(['bash',project/'scripts/run/run_generation4_dynamic_wave_reward_tail.sh'],root/'reward_tail.stdout',root/'reward_tail.stderr',renv)
 if not passed(complete):raise RuntimeError('reward tail did not complete')
 return search,complete
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--python',type=Path,required=True);q.add_argument('--state',type=Path,required=True);q.add_argument('--physical-gpu-id',type=int,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();py=a.python.resolve();sp=a.state.resolve();s=load(sp);root=sp.parent
 validate_runtime(p,sp)
 if s.get('reward_version')!=V or s.get('phase') not in ('INITIALIZED','COLLECTING','COLLECTION_COMPLETE','REWARD_V4_COMMITTED','SEMANTIC_REPLAY_V4_COMMITTED','DELAYED_CREDIT_COMMITTED','TENSORS_V4_COMMITTED','CUMULATIVE_DELAYED_CREDIT_COMMITTED','COMPILED_SNAPSHOT_COMMITTED','TRAINING_COMPLETE','VALIDATION_COMPLETE','PROMOTION_COMPLETE'):raise RuntimeError('full transaction requires a resumable pre-tensor V4 state')
 initial_phase=str(s['phase'])
 config=Path(os.environ['FOLDBINDRL_DEPLOYMENT_CONFIG']);protocol=p/'configs/training/generation4_reward_v4_no_anchor_execution_protocol.json';env={**os.environ,'PYTHONPATH':str(p/'src'),'CUDA_VISIBLE_DEVICES':str(a.physical_gpu_id)}
 binding=root/'00_collection_authority_binding.json'
 if not passed(binding):stage(root,'00_collection_authority_binding',[py,p/'scripts/run/build_generation4_reward_v4_no_anchor_collection_authority.py','--project',p,'--transaction-state',sp,'--result',binding],env)
 b=load(binding);authority=Path(b['collection_authority']);ledger=Path(b['search_ledger']);checkpoint=Path(s['parent_checkpoint']);train_root=root/'train_collection0000'
 if initial_phase in ('INITIALIZED','COLLECTING'):
  phase(sp,'COLLECTING',collection_authority=str(authority),search_ledger=str(ledger),search_started=True)
  search,completion=structure_tail(p,py,train_root,authority,ledger,checkpoint,config,a.physical_gpu_id,env);phase(sp,'COLLECTION_COMPLETE',collection_complete=True)
 else:
  search=train_root/'01_search.json';completion=train_root/'reward_stages.complete.json'
  if not passed(search) or not passed(completion):raise RuntimeError('committed resume search/reward artifacts are incomplete')
 c=load(completion)
 cf_plan=stage(root,'05cf_branch_plan',[py,p/'scripts/data/build_generation4_v3_counterfactual_branch_plan.py','--search',result_value(search,'cache_path'),'--output-root',p/'cache/generation4_v3_counterfactual_branch_plans','--result',root/'05cf_branch_plan.json'],env);plan_path=Path(result_value(cf_plan,'plan'));plan_doc=load(plan_path)
 if int(result_value(cf_plan,'branch_count'))>0:
  cf_binding=stage(root,'06cf_branch_authority',[py,p/'scripts/data/build_generation4_v3_counterfactual_branch_authority.py','--project',p,'--source-authority',authority,'--plan',plan_path,'--result',root/'06cf_branch_authority.json'],env);cf_root=root/'counterfactual_collection0000';cf_search,cf_complete=structure_tail(p,py,cf_root,Path(result_value(cf_binding,'authority')),Path(result_value(cf_binding,'ledger')),checkpoint,config,a.physical_gpu_id,env);cf_c=load(cf_complete);cf_portfolio=load(cf_root/'02_terminal_portfolio.json')['portfolio'];cf_outcomes=stage(root,'07cf_branch_outcomes',[py,p/'scripts/data/materialize_generation4_v3_counterfactual_branch_outcomes.py','--authority',result_value(cf_binding,'authority'),'--portfolio',cf_portfolio,'--terminal-evaluation',cf_c['terminal_evaluation'],'--result',root/'07cf_branch_outcomes.json'],env)
 else:
  atomic(root/'07cf_branch_outcomes.json',{'contract':'generation4-v3-counterfactual-branch-outcomes-v1','status':'PASS','outcome_count':0,'structure_reward_count':0,'structure_failure_reward_count':0,'outcomes':[]});cf_outcomes=root/'07cf_branch_outcomes.json'
 cf_credit=stage(root,'08cf_counterfactual_credit',[py,p/'scripts/data/materialize_generation4_v3_counterfactual_credit.py','--plan',plan_path,'--outcomes',cf_outcomes,'--output-root',Path(os.environ['PDL1_RESTART_V2_RUN_ROOT'])/'cache/counterfactual_credit','--result',root/'08cf_counterfactual_credit.json'],env)
 events=root/'20_train_events.json';commit=root/'21_reward_commit.json'
 if initial_phase not in ('REWARD_V4_COMMITTED','SEMANTIC_REPLAY_V4_COMMITTED','DELAYED_CREDIT_COMMITTED','TENSORS_V4_COMMITTED','CUMULATIVE_DELAYED_CREDIT_COMMITTED','COMPILED_SNAPSHOT_COMMITTED','TRAINING_COMPLETE','VALIDATION_COMPLETE'):
  events=stage(root,'20_train_events',[py,p/'scripts/data/adapt_generation4_reward_v4_no_anchor_events.py','--search',search,'--fanout',c['reward_fanout'],'--terminal',c['terminal_evaluation'],'--split','TRAIN','--result',events],env)
  commit=stage(root,'21_reward_commit',[py,p/'scripts/data/commit_generation4_reward_v4_no_anchor_exactly_once.py','--project',p,'--cycle-id',s['iteration_id'],'--events',events,'--result',commit],env);phase(sp,'REWARD_V4_COMMITTED',reward_v4_committed=True)
 elif not passed(events) or not passed(commit):raise RuntimeError('REWARD_V4_COMMITTED artifacts are incomplete')
 ta=stage(root,'22_training_authority',[py,p/'scripts/data/build_generation4_reward_v4_no_anchor_fresh_training_authority.py','--project',p,'--cycle-id',s['iteration_id'],'--ledger',result_value(commit,'ledger'),'--result',root/'22_training_authority.json'],env)
 snap=stage(root,'23_snapshot_dataset',[py,p/'scripts/data/build_generation4_reward_v4_no_anchor_state_dataset.py','--project',p,'--cycle-id',s['iteration_id'],'--training-authority',result_value(ta,'training_authority'),'--result',root/'23_snapshot_dataset.json'],env)
 st=stage(root,'24_snapshot_tensors',[py,p/'scripts/data/materialize_generation4_single_iteration_dynamic_root_tensors_v4.py','--project',p,'--cycle-id',s['iteration_id'],'--dataset',result_value(snap,'dataset'),'--cycle-authority',authority,'--result',root/'24_snapshot_tensors.json'],env)
 replay=stage(root,'25_semantic_replay',[py,p/'scripts/data/build_generation4_reward_v4_no_anchor_semantic_replay.py','--project',p,'--snapshot-dataset',result_value(snap,'dataset'),'--snapshot-tensor-authority',result_value(st,'tensor_authority'),'--result',root/'25_semantic_replay.json'],env);phase(sp,'SEMANTIC_REPLAY_V4_COMMITTED',semantic_replay_v4_committed=True)
 credit=stage(root,'25b_delayed_credit',[py,p/'scripts/data/materialize_generation4_v3_delayed_credit.py','--semantic-dataset',result_value(replay,'dataset'),'--output-root',p/'cache/generation4_v3_delayed_credit_replays','--result',root/'25b_delayed_credit.json'],env);phase(sp,'DELAYED_CREDIT_COMMITTED',delayed_credit_committed=True,delayed_credit_dataset=result_value(credit,'dataset'))
 enriched=stage(root,'25c_counterfactual_enriched_credit',[py,p/'scripts/data/merge_generation4_v3_counterfactual_credit.py','--delayed-dataset',result_value(credit,'dataset'),'--plan',plan_path,'--credit-dataset',result_value(cf_credit,'dataset'),'--output-root',p/'cache/generation4_v3_counterfactual_enriched_replays','--result',root/'25c_counterfactual_enriched_credit.json'],env)
 tensors=stage(root,'26_semantic_tensors',[py,p/'scripts/data/materialize_generation4_reward_v4_no_anchor_semantic_tensors.py','--project',p,'--cycle-id',s['iteration_id'],'--dataset',result_value(enriched,'dataset'),'--cycle-authority',authority,'--result',root/'26_semantic_tensors.json'],env);phase(sp,'TENSORS_V4_COMMITTED',tensors_v4_committed=True)
 cumulative=stage(root,'26b_cumulative_delayed_credit',[py,p/'scripts/data/build_generation4_v3_counterfactual_cumulative_training_manifest.py','--project',p,'--output-root',p/'cache/generation4_v3_cumulative_delayed_credit','--current-dataset',result_value(enriched,'dataset'),'--current-tensor-authority',result_value(tensors,'tensor_authority'),'--current-state',sp,'--result',root/'26b_cumulative_delayed_credit.json'],env);phase(sp,'CUMULATIVE_DELAYED_CREDIT_COMMITTED',cumulative_delayed_credit_committed=True,cumulative_manifest=result_value(cumulative,'manifest'))
 compiled=stage(root,'26c_compiled_training_snapshot',[py,p/'scripts/data/compile_generation4_v3_counterfactual_training_snapshot.py','--project',p,'--manifest',result_value(cumulative,'manifest'),'--output',root/'26c_compiled_training_snapshot.pt','--result',root/'26c_compiled_training_snapshot.json','--progress',root/'training.progress.json'],env);phase(sp,'COMPILED_SNAPSHOT_COMMITTED',compiled_snapshot=result_value(compiled,'snapshot'),compiled_snapshot_sha256=result_value(compiled,'snapshot_sha256'))
 training=stage(root,'27_training',[py,p/'scripts/run/train_generation4_v3_counterfactual.py','--project',p,'--compiled-snapshot',result_value(compiled,'snapshot'),'--progress',root/'training.progress.json','--parent-checkpoint',checkpoint,'--parent-generation',str(s['parent_generation']),'--gpu','0','--result',root/'27_training.json'],env);candidate=Path(result_value(training,'candidate_checkpoint'));phase(sp,'TRAINING_COMPLETE',training_started=True,training_complete=True,candidate_checkpoint=str(candidate))
 train_doc=load(training)
 def finite_metrics(section):
  row=train_doc.get(section) or {}
  required=('mae','rmse','prediction_std','target_std','failure_stage_accuracy','policy_cross_entropy','policy_kl_from_parent')
  return all(isinstance(row.get(k),(int,float)) and not isinstance(row.get(k),bool) and float('-inf')<float(row[k])<float('inf') for k in required)
 health_checks={'training_status_pass':train_doc.get('status')=='PASS','training_executed':train_doc.get('training_executed') is True,'candidate_checkpoint_exists':candidate.is_file(),'candidate_checkpoint_content_address':candidate.is_file() and sha(candidate)==candidate.stem,'train_metrics_finite':finite_metrics('after_train'),'validation_metrics_finite':finite_metrics('after_validation'),'train_pair_count_positive':int((train_doc.get('after_train') or {}).get('pair_count',0))>0,'validation_pair_count_positive':int((train_doc.get('after_validation') or {}).get('pair_count',0))>0,'stage_a_best_eligible_or_parent_step_zero':train_doc.get('stage_a_best_step') is not None,'stage_b_best_eligible_or_zero_step':train_doc.get('stage_b_best_step') is not None,'stage_c_accepted_or_b_fallback':train_doc.get('stage_c_selection') in ('BEST_ELIGIBLE','FALLBACK'),'prediction_scale_noncollapsed':float((train_doc.get('after_validation') or {}).get('prediction_std',0))>=0.15*float((train_doc.get('after_validation') or {}).get('target_std',1)),'parent_relative_rmse_nonregression':float((train_doc.get('after_validation') or {}).get('rmse',999))<=float((train_doc.get('before_validation') or {}).get('rmse',-1))*1.005,'parent_relative_failure_accuracy_nonregression':float((train_doc.get('after_validation') or {}).get('failure_stage_accuracy',-1))>=float((train_doc.get('before_validation') or {}).get('failure_stage_accuracy',2))-0.02,'parent_relative_spearman_noncatastrophic':rank_or_missing((train_doc.get('after_validation') or {}).get('spearman'))>=rank_or_missing((train_doc.get('before_validation') or {}).get('spearman'))-0.05,'parent_policy_kl_within_0_10':float((train_doc.get('after_validation') or {}).get('policy_kl_from_parent',999))<=0.10}
 eligible=all(health_checks.values())
 skipped={'contract':'generation4-reward-v4-no-anchor-transaction-validation-skipped-v1','status':'PASS','mode':'TRAINING_HEALTH_ONLY','scientific_model_effect_validation_performed':False,'mcts_validation_executed':False,'structure_validation_executed':False,'independent_validation_required_after_training':True,'locked_test_opened':False};atomic(root/'28_matched_arms.json',skipped)
 gate_doc={'contract':'generation4-reward-v4-no-anchor-development-training-health-gate-v1','status':'PASS','promotion_preflight_eligible':eligible,'gate_semantics':'UNIFIED_STAGE_AND_FINAL_NONINFERIORITY_V1','thresholds':{'rmse_relative_margin':0.005,'failure_accuracy_absolute_margin':0.02,'spearman_absolute_margin':0.05,'policy_kl_maximum':0.10,'policy_ce_minimum_absolute_improvement':1e-5},'health_checks':health_checks,'mcts_validation_executed':False,'structure_validation_executed':False,'scientific_claim_forbidden':True,'independent_validation_required_after_training':True,'locked_test_opened':False};atomic(root/'29_validation_gate.json',gate_doc);gate=root/'29_validation_gate.json';phase(sp,'VALIDATION_COMPLETE',validation_started=False,validation_complete=True,validation_mode='TRAINING_HEALTH_ONLY',promotion_preflight_eligible=eligible)
 promoted=False;promotion=None;parent_fallback=False
 training_doc=load(training);parameter_changed=any((training_doc.get(k) or 0)>0 for k in ('stage_a_best_step','stage_b_best_step','stage_c_best_step'))
 if load(gate)['promotion_preflight_eligible'] and parameter_changed:
  promotion=stage(root,'30_promotion',[py,p/'scripts/run/promote_generation4_v3_counterfactual_isolated.py','--project',p,'--gate',gate,'--candidate-checkpoint',candidate,'--training-result',training,'--result',root/'30_promotion.json'],env);promoted=True;phase(sp,'PROMOTION_COMPLETE',promotion_started=True,promotion_complete=True,parameter_update_executed=True)
 else:
  promotion=stage(root,'30_parent_checkpoint_fallback',[py,p/'scripts/run/advance_generation4_v3_counterfactual_parent_fallback.py','--project',p,'--state',sp,'--training-result',training,'--gate',gate,'--result',root/'30_parent_checkpoint_fallback.json'],env);parent_fallback=True;phase(sp,'PROMOTION_COMPLETE',promotion_started=False,promotion_complete=True,parameter_update_executed=False,parent_checkpoint_fallback=True)
 out={'contract':'generation4-v3-counterfactual-real-one-pid-full-transaction-v1','status':'PASS','iteration_id':s['iteration_id'],'parent_generation':s['parent_generation'],'candidate_checkpoint':str(candidate),'validation_gate':str(gate),'promotion_executed':promoted,'parent_checkpoint_fallback_executed':parent_fallback,'parameter_update_executed':promoted,'promotion_result':str(promotion) if promotion else None,'next_iteration_eligible':promoted or parent_fallback,'legacy_pointer_mutated':False,'production_v2_pointer_mutated':False,'delayed_credit_dataset':result_value(enriched,'dataset'),'counterfactual_credit_dataset':result_value(cf_credit,'dataset'),'counterfactual_branch_plan':str(plan_path)};atomic(a.result,out);print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
