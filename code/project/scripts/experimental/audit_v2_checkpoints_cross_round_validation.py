#!/usr/bin/env python3
import argparse, copy, hashlib, importlib.util, json, math, os, tempfile, time
from pathlib import Path
import numpy as np
import torch
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.training.joint_policy_value_v2_checkpoint import model_from_parent

CHECKPOINTS = (
    "75d6d234d3f4ce113b4686f9fc63bbe6fb63fb5e459c7ef6837f3a933dd89972",
    "6065bedbb2d35aaf8940b0ad4eed9e53920f8e550c64a981b3342507b9d853a7",
    "edf397abaab5ca2d598b5035afa6cf7f81cddea1d280139d0506ac098df28563",
    "ef418bb764aacec1afb52dcec00ad39d9ec90e06a19cd925e8469d64decec7b7",
    "5d16df3202111f79025d9017c8a12c171c6871c6ea07d4c13e0dbdeecf82c073",
)
ORIGINAL = "0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91"

def module(path, name):
    spec=importlib.util.spec_from_file_location(name,path); mod=importlib.util.module_from_spec(spec); spec.loader.exec_module(mod); return mod
def load(path): return json.loads(Path(path).read_text())
def sha(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def atomic(path, document):
    path=Path(path); path.parent.mkdir(parents=True,exist_ok=True); fd,tmp=tempfile.mkstemp(dir=path.parent,prefix=path.name+'.tmp.'); os.close(fd)
    Path(tmp).write_text(json.dumps(document,indent=2,sort_keys=True)+'\n'); os.replace(tmp,path)
def finite(value): return isinstance(value,(int,float)) and not isinstance(value,bool) and math.isfinite(float(value))
def mean(rows,key):
    values=[float(row[key]) for row in rows if finite(row.get(key))]
    return sum(values)/len(values) if values else None
def main():
    ap=argparse.ArgumentParser(); ap.add_argument('--project',type=Path,required=True); ap.add_argument('--gpu',default='0'); ap.add_argument('--batch-size',type=int,default=32); ap.add_argument('--progress',type=Path,required=True); ap.add_argument('--result',type=Path,required=True); a=ap.parse_args(); project=a.project.resolve()
    if not torch.cuda.is_available(): raise RuntimeError('CUDA unavailable')
    device=torch.device('cuda:'+a.gpu); trainer=module(project/'scripts/run/train_generation4_reward_v4_no_anchor_joint_policy_value_v2.py','r98_v2_trainer')
    old=module(project/'scripts/run/train_generation4_reward_v4_no_anchor_full_network.py','r98_legacy_helpers'); support=module(project/'scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py','r98_tensor_support')
    checkpoint_paths=[]
    for digest in (ORIGINAL,)+CHECKPOINTS:
        path=project/'checkpoints/mcts_policy_value'/(digest+'.pt')
        if not path.is_file() or sha(path)!=digest: raise RuntimeError('checkpoint pair unresolved: '+digest)
        checkpoint_paths.append(path)
    panels=[]; base=project/'runs/generation4_reward_v4_no_anchor_joint_policy_value_v2_transactions'
    for generation in range(5):
        completed=[]
        for root in (base/f'generation{generation:04d}').glob('*'):
            complete=root/'full_transaction.complete.json'
            if complete.is_file() and load(complete).get('status')=='PASS': completed.append(root)
        if len(completed)!=1: raise RuntimeError(f'generation {generation} completed transaction count differs: {len(completed)}')
        root=completed[0]; replay=load(root/'25_semantic_replay.json'); tensors=load(root/'26_semantic_tensors.json'); panels.append({'round':generation+1,'root':str(root),'dataset':replay['dataset'],'tensor_authority':tensors['tensor_authority']})
    models=[]
    for index,path in enumerate(checkpoint_paths):
        provider=load_production_policy_value_provider(path,device=device); model,migration=model_from_parent(provider.model); model.to(device).eval(); models.append((model,migration))
    rows=[]; total=len(CHECKPOINTS)*len(panels); completed_count=0; started=time.time()
    for checkpoint_index,digest in enumerate(CHECKPOINTS,1):
        model=models[checkpoint_index][0]; teacher=models[checkpoint_index-1][0]
        for panel in panels:
            dataset,authority,samples,digests,conflicts=support.prepare(Path(panel['dataset']),Path(panel['tensor_authority'])); collapsed,samples=support.collapse_model_input_equivalence(dataset['records'],samples,digests)
            if conflicts: raise RuntimeError('model input equivalence conflicts in panel '+str(panel['round']))
            train,validation,split=old.balanced_scaffold_split(collapsed)
            metrics=trainer.evaluate(old,support,model,teacher,validation,samples,device,a.batch_size)
            row={'checkpoint_generation':checkpoint_index,'checkpoint_sha256':digest,'parent_checkpoint_sha256':ORIGINAL if checkpoint_index==1 else CHECKPOINTS[checkpoint_index-2],'panel_round':panel['round'],'panel_root':panel['root'],'dataset':panel['dataset'],'tensor_authority':panel['tensor_authority'],'dataset_record_count':len(dataset['records']),'unique_model_input_count':len(collapsed),'validation_record_count':len(validation),'split':split,**metrics}
            rows.append(row); completed_count+=1; atomic(a.progress,{'contract':'r98-cross-round-v2-progress-v1','status':'RUNNING','completed_evaluation_count':completed_count,'total_evaluation_count':total,'checkpoint_generation':checkpoint_index,'panel_round':panel['round'],'latest':row,'elapsed_seconds':time.time()-started})
    summaries=[]
    for generation,digest in enumerate(CHECKPOINTS,1):
        subset=[row for row in rows if row['checkpoint_generation']==generation]; future=[row for row in subset if row['panel_round']>generation]; past=[row for row in subset if row['panel_round']<=generation]
        summaries.append({'checkpoint_generation':generation,'checkpoint_sha256':digest,'panel_count':len(subset),'mean_rmse':mean(subset,'rmse'),'mean_mae':mean(subset,'mae'),'mean_pearson':mean(subset,'pearson'),'mean_spearman':mean(subset,'spearman'),'mean_viable_spearman':mean(subset,'viable_spearman'),'mean_failure_stage_accuracy':mean(subset,'failure_stage_accuracy'),'mean_policy_cross_entropy':mean(subset,'policy_cross_entropy'),'mean_policy_kl_from_previous':mean(subset,'policy_kl_from_parent'),'mean_prediction_target_scale_ratio':sum(row['prediction_std']/row['target_std'] for row in subset if finite(row.get('prediction_std')) and finite(row.get('target_std')) and row['target_std']!=0)/len(subset),'future_panel_count':len(future),'future_mean_rmse':mean(future,'rmse'),'future_mean_spearman':mean(future,'spearman'),'future_mean_viable_spearman':mean(future,'viable_spearman'),'retention_panel_count':len(past),'retention_mean_rmse':mean(past,'rmse'),'retention_mean_spearman':mean(past,'spearman')})
    report={'contract':'r73-r89-r98-v2-checkpoint-cross-round-fixed-validation-v1','status':'PASS','read_only':True,'physical_cuda_device':str(device),'checkpoint_count':len(CHECKPOINTS),'panel_count':len(panels),'evaluation_count':len(rows),'search_executed':False,'structure_prediction_executed':False,'training_executed':False,'checkpoint_written':False,'promotion_executed':False,'pointer_mutated':False,'panels':panels,'summaries':summaries,'evaluations':rows,'elapsed_seconds':time.time()-started}
    atomic(a.result,report); atomic(a.progress,{'contract':'r98-cross-round-v2-progress-v1','status':'PASS','completed_evaluation_count':len(rows),'total_evaluation_count':total,'result':str(a.result),'elapsed_seconds':time.time()-started}); print(json.dumps(report,sort_keys=True))
if __name__=='__main__': main()
