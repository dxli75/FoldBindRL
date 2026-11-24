#!/usr/bin/env python3
import argparse,hashlib,json,os,tempfile
from pathlib import Path
import torch
V="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE";TARGET="pdl1_generic_v1_reward_v4_no_anchor_joint_policy_value_v2"
def load(p):return json.loads(Path(p).read_text())
def sha(p):return hashlib.sha256(Path(p).read_bytes()).hexdigest()
def atomic(p,b):
 p=Path(p);p.parent.mkdir(parents=True,exist_ok=True);fd,t=tempfile.mkstemp(dir=p.parent,prefix=p.name+'.tmp.');os.close(fd);Path(t).write_bytes(b);os.replace(t,p)
def main():
 q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--gate',type=Path,required=True);q.add_argument('--candidate-checkpoint',type=Path,required=True);q.add_argument('--training-result',type=Path,required=True);q.add_argument('--result',type=Path,required=True);a=q.parse_args();p=a.project.resolve();gate=load(a.gate);train=load(a.training_result);cp=a.candidate_checkpoint.resolve()
 if gate.get('status')!='PASS' or gate.get('promotion_preflight_eligible') is not True or gate.get('locked_test_opened') is not False:raise RuntimeError('prospective V4 gate differs')
 if sha(cp)!=cp.stem:raise RuntimeError('candidate content identity differs')
 payload=torch.load(cp,map_location='cpu',weights_only=False);meta=payload.get('metadata') or {}
 if meta.get('reward_version')!=V or meta.get('contract')!='generation4-reward-v4-no-anchor-joint-policy-value-v2-checkpoint-v1' or meta.get('training_scheme')!='ABC_BEST_ELIGIBLE_STEP_JOINT_POLICY_VALUE_V2' or meta.get('failure_stage_supervision') is not True:raise RuntimeError('candidate is not formal V2 ABC joint V4 no-anchor')
 registry=p/'releases/model_registry'/TARGET;pointer=registry/'CURRENT.json';old_bytes=pointer.read_bytes();old=load(pointer)
 legacy=p/'releases/model_registry/pdl1_generic_v1/CURRENT.json';legacy_before=sha(legacy)
 if old.get('checkpoint_sha256')!=meta.get('parent_checkpoint_sha256'):raise RuntimeError('isolated active parent changed after validation')
 generation=int(old['generation'])+1
 manifest={'contract':'generation4-reward-v4-no-anchor-promotion-manifest-v1','status':'ACTIVE_FOR_NEXT_ITERATION','target_id':TARGET,'reward_version':V,'generation':generation,'checkpoint_sha256':cp.stem,'parent_checkpoint_sha256':old['checkpoint_sha256'],'training_result_sha256':sha(a.training_result),'validation_gate_sha256':sha(a.gate),'locked_test_opened':False}
 mb=json.dumps(manifest,sort_keys=True,separators=(',',':')).encode()+b'\n';mh=hashlib.sha256(mb).hexdigest();mp=registry/(mh+'.json')
 if mp.exists() and mp.read_bytes()!=mb:raise RuntimeError('manifest collision')
 if not mp.exists():atomic(mp,mb)
 new={'contract':'active-mcts-policy-value-model-pointer-v1','status':'ACTIVE','target_id':TARGET,'generation':generation,'checkpoint_sha256':cp.stem,'reward_version':V,'promotion_manifest_sha256':mh,'registry_semantics':'JOINT_POLICY_VALUE_V2_ISOLATED_FROM_VALUE_ONLY_AND_LEGACY'}
 try:atomic(pointer,(json.dumps(new,sort_keys=True,separators=(',',':'))+'\n').encode())
 except Exception:atomic(pointer,old_bytes);raise
 if sha(legacy)!=legacy_before:atomic(pointer,old_bytes);raise RuntimeError('legacy pointer changed')
 out={'contract':'generation4-reward-v4-no-anchor-isolated-atomic-promotion-v1','status':'PASS','previous_generation':int(old['generation']),'promotion_generation':generation,'previous_checkpoint_sha256':old['checkpoint_sha256'],'promoted_checkpoint_sha256':cp.stem,'isolated_pointer':str(pointer),'promotion_manifest':str(mp),'legacy_pointer_unchanged_sha256':legacy_before,'promotion_executed':True,'next_iteration_eligible':True}
 a.result.write_text(json.dumps(out,sort_keys=True)+'\n');print(json.dumps(out,sort_keys=True))
if __name__=='__main__':main()
