#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile
from pathlib import Path
TARGET='pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit_counterfactual_v1';REWARD='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def atomic(p,d):
 p=Path(p);p.parent.mkdir(parents=True,exist_ok=True);fd,t=tempfile.mkstemp(dir=p.parent,prefix=p.name+'.tmp.');os.close(fd);Path(t).write_text(json.dumps(d,sort_keys=True,separators=(',',':'))+'\n');os.replace(t,p)
def main():
 ap=argparse.ArgumentParser();ap.add_argument('--project',type=Path,required=True);ap.add_argument('--gate',type=Path,required=True);ap.add_argument('--candidate-checkpoint',type=Path,required=True);ap.add_argument('--training-result',type=Path,required=True);ap.add_argument('--result',type=Path,required=True);a=ap.parse_args();p=a.project.resolve();gate=load(a.gate);train=load(a.training_result);cp=a.candidate_checkpoint.resolve()
 if gate.get('status')!='PASS' or gate.get('promotion_preflight_eligible') is not True:raise RuntimeError('V3 promotion health gate not eligible')
 if train.get('contract')!='generation4-v3-counterfactual-training-v1' or train.get('status')!='PASS' or Path(train.get('candidate_checkpoint','')).resolve()!=cp:raise RuntimeError('V3 training result differs')
 if not cp.is_file() or sha(cp)!=cp.stem or not cp.with_suffix('.json').is_file():raise RuntimeError('V3 candidate content address or sidecar differs')
 pointer=p/'releases/model_registry'/TARGET/'CURRENT.json';old=load(pointer);v2=p/'releases/model_registry/pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v2/CURRENT.json';legacy=p/'releases/model_registry/pdl1_generic_v1/CURRENT.json';original_v3=p/'releases/model_registry/pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v3_delayed_credit/CURRENT.json';before={str(x):sha(x) for x in (v2,legacy,original_v3) if x.is_file()};generation=int(old['generation'])+1
 manifest={'contract':'generation4-v3-counterfactual-promotion-manifest-v1','status':'ACTIVE_FOR_NEXT_ITERATION','target_id':TARGET,'reward_version':REWARD,'generation':generation,'checkpoint_sha256':cp.stem,'checkpoint_path':str(cp),'parent_checkpoint_sha256':old['checkpoint_sha256'],'training_result_sha256':sha(a.training_result),'validation_gate_sha256':sha(a.gate),'simulations_per_root':48,'c_puct':2.5,'q_action_head':'EXCLUDED','locked_test_opened':False};mh=hashlib.sha256(json.dumps(manifest,sort_keys=True,separators=(',',':')).encode()).hexdigest();mp=pointer.parent/'promotions'/(mh+'.json');atomic(mp,manifest)
 new={'contract':'active-mcts-policy-value-model-pointer-v1','status':'ACTIVE','target_id':TARGET,'generation':generation,'checkpoint_sha256':cp.stem,'checkpoint_path':str(cp),'reward_version':REWARD,'promotion_manifest_sha256':mh,'registry_semantics':'V3_COUNTERFACTUAL_V1_ISOLATED_FROM_V2_AND_ORIGINAL_V3','q_action_head':'EXCLUDED','simulations_per_root':48,'c_puct':2.5};atomic(pointer,new);after={str(x):sha(x) for x in (v2,legacy,original_v3) if x.is_file()}
 if before!=after:raise RuntimeError('protected pointer changed during V3 promotion')
 out={'contract':'generation4-v3-delayed-credit-isolated-atomic-promotion-v1','status':'PASS','previous_generation':int(old['generation']),'promotion_generation':generation,'previous_checkpoint_sha256':old['checkpoint_sha256'],'promoted_checkpoint_sha256':cp.stem,'isolated_pointer':str(pointer),'promotion_manifest':str(mp),'v2_and_legacy_pointers_unchanged':True,'promotion_executed':True,'next_iteration_eligible':True};atomic(a.result,out);print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
