#!/usr/bin/env python3
import argparse, hashlib, json, os, tempfile
from pathlib import Path
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def atomic(path,doc):
 path=Path(path);fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.');os.close(fd);Path(tmp).write_text(json.dumps(doc,indent=2,sort_keys=True)+'\n');os.replace(tmp,path)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--state',type=Path,required=True);ap.add_argument('--training-result',type=Path,required=True);ap.add_argument('--gate',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();state=json.loads(a.state.read_text());gate=json.loads(a.gate.read_text());training=json.loads(a.training_result.read_text());pointer_path=p/'releases/model_registry/pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_counterfactual_v1/CURRENT.json';pointer=json.loads(pointer_path.read_text());generation=int(state['parent_generation'])
 if int(pointer['generation'])!=generation:raise RuntimeError('fallback pointer generation mismatch')
 checkpoint=Path(state['parent_checkpoint']);digest=sha(checkpoint)
 if pointer['checkpoint_sha256']!=digest or Path(pointer['checkpoint_path']).resolve()!=checkpoint.resolve():raise RuntimeError('fallback checkpoint is not exact active parent')
 zero_steps=all(training.get(k)==0 for k in ('stage_a_best_step','stage_b_best_step','stage_c_best_step'))
 if gate.get('promotion_preflight_eligible') is not False and not zero_steps:raise RuntimeError('fallback requires ineligible gate or exact all-stage step-zero selection')
 updated=dict(pointer);updated['generation']=generation+1;updated['checkpoint_path']=str(checkpoint);updated['checkpoint_sha256']=digest;updated['last_iteration_transition']='PARENT_CHECKPOINT_FALLBACK';updated['last_iteration_id']=state['iteration_id'];updated['parameter_update_executed']=False
 record={'contract':'generation4-v3-counterfactual-parent-checkpoint-fallback-lineage-advance-v1','status':'PASS','iteration_id':state['iteration_id'],'from_generation':generation,'to_generation':generation+1,'checkpoint_path':str(checkpoint),'checkpoint_sha256':digest,'parameter_update_executed':False,'candidate_rejected':True,'fallback_reason':'ALL_STAGE_STEP_ZERO_OR_NO_SAFE_CANDIDATE','next_iteration_eligible':True,'production_v2_pointer_mutated':False};atomic(a.result,record);updated['promotion_manifest_sha256']=sha(a.result);atomic(pointer_path,updated);print(json.dumps(record,sort_keys=True))
if __name__=='__main__':main()
