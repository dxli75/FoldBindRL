#!/usr/bin/env python3
import argparse, copy, hashlib, importlib.util, json, os, random
from pathlib import Path
import numpy as np
import torch
import torch.nn.functional as F

def mod(path, name):
    s=importlib.util.spec_from_file_location(name,path); m=importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
def sha(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()
def explicit_policy(name):
    return name.startswith("geometry_network.policy_delta.") or name.startswith("packing_action_encoder.") or name.startswith("packing_action_head.")
def value_head(name): return name.startswith("geometry_network.value_head.") or name.startswith("packing_value_head.")
def digest(named):
    h=hashlib.sha256()
    for n,p in named: h.update(n.encode()); h.update(p.detach().cpu().contiguous().numpy().tobytes())
    return h.hexdigest()
def load_candidate(original, project, checkpoint, device):
    payload=torch.load(checkpoint,map_location="cpu",weights_only=False); meta=payload.get("metadata") or {}
    base_sha=meta.get("architecture_parent_checkpoint_sha256") or meta.get("parent_checkpoint_sha256")
    base=project/"checkpoints/mcts_policy_value"/(str(base_sha)+".pt")
    if not base.is_file() or sha(base)!=base_sha: raise RuntimeError("architecture parent unresolved")
    model=original.load_production_policy_value_provider(base,device=device).model
    model.load_state_dict(payload["model_state_dict"],strict=True); return model,base_sha
def batch(original, rows, samples, device):
    return original.collate_packing_policy_value_inputs([samples[str(r["training_sample_id"])] for r in rows]).to(device)
def evaluate(original, model, teacher, rows, samples, device, size):
    model.eval(); teacher.eval(); pp=[]; yy=[]; drift=[]
    with torch.no_grad():
        for i in range(0,len(rows),size):
            part=rows[i:i+size]; b=batch(original,part,samples,device); o=model(b); t=teacher(b)
            pp.extend(float(x) for x in o["value"].reshape(-1).cpu()); yy.extend(float(r["value_target"]) for r in part)
            mask=o["effective_action_mask"]
            drift.append(float(torch.mean(torch.abs(o["policy_probability"][mask]-t["policy_probability"][mask]))))
    p=np.asarray(pp); y=np.asarray(yy); fail=y==-1.; ok=~fail
    return {"rmse":float(np.sqrt(np.mean((p-y)**2))),"mae":float(np.mean(np.abs(p-y))),
      "prediction_mean":float(p.mean()),"prediction_std":float(p.std()),"target_mean":float(y.mean()),"target_std":float(y.std()),
      "pearson":original.correlation(p,y),"spearman":original.correlation(p,y,ranked=True),
      "failure_prediction_mean":float(p[fail].mean()),"reward_ready_prediction_mean":float(p[ok].mean()),
      "class_mean_separation":float(p[ok].mean()-p[fail].mean()),"policy_probability_mae_from_teacher":float(np.mean(drift))}
def objective(x):
    return x["rmse"]+.5*abs(x["prediction_std"]-x["target_std"])+.25*abs(x["prediction_mean"]-x["target_mean"])+10*x["policy_probability_mae_from_teacher"]-.05*(x["spearman"] or 0.)
def main():
    a=argparse.ArgumentParser(); a.add_argument("--project",type=Path,required=True); a.add_argument("--dataset",type=Path,required=True); a.add_argument("--tensor-authority",type=Path,required=True); a.add_argument("--parent-checkpoint",type=Path,required=True); a.add_argument("--gpu",default="0"); a.add_argument("--epochs",type=int,default=60); a.add_argument("--batch-size",type=int,default=32); a.add_argument("--result",type=Path,required=True); z=a.parse_args()
    project=z.project.resolve(); original=mod(project/"scripts/run/train_generation4_reward_v4_no_anchor_full_network.py","original")
    if sha(z.dataset)!=z.dataset.stem or sha(z.tensor_authority)!=z.tensor_authority.stem or sha(z.parent_checkpoint)!=z.parent_checkpoint.stem: raise RuntimeError("content address mismatch")
    dataset,authority,samples,digests,conflicts=original.prepare(z.dataset,z.tensor_authority); rows,samples=original.collapse_model_input_equivalence(dataset["records"],samples,digests)
    if len(rows)!=348 or conflicts: raise RuntimeError("semantic population differs")
    device=torch.device("cuda:"+z.gpu); seed=20260830; torch.manual_seed(seed); np.random.seed(seed); random.seed(seed)
    model,base_sha=load_candidate(original,project,z.parent_checkpoint,device); teacher=copy.deepcopy(model).eval()
    for p in teacher.parameters(): p.requires_grad=False
    frozen=[]; shared=[]; heads=[]
    for n,p in model.named_parameters():
        if explicit_policy(n): p.requires_grad=False; frozen.append((n,p))
        elif value_head(n): p.requires_grad=True; heads.append((n,p))
        else: p.requires_grad=True; shared.append((n,p))
    frozen_before=digest(frozen); before=evaluate(original,model,teacher,rows,samples,device,z.batch_size)
    opt=torch.optim.AdamW([{"params":[p for _,p in shared],"lr":1e-5},{"params":[p for _,p in heads],"lr":2e-4}],weight_decay=1e-4)
    best=None; best_state=None; history=[]; steps=0
    for epoch in range(1,z.epochs+1):
        order=list(range(len(rows))); random.Random(seed+epoch).shuffle(order); losses=[]; norms=[]
        for i in range(0,len(order),z.batch_size):
            part=[rows[j] for j in order[i:i+z.batch_size]]; b=batch(original,part,samples,device); model.train(); opt.zero_grad(set_to_none=True); o=model(b)
            with torch.no_grad(): t=teacher(b)
            y=torch.tensor([float(r["value_target"]) for r in part],device=device); pred=o["value"]
            mse=F.mse_loss(pred,y); centered=pred-pred.mean(); yc=y-y.mean(); moment=(pred.mean()-y.mean()).square()+(pred.std(unbiased=False)-y.std(unbiased=False)).square()
            delta=y[:,None]-y[None,:]; pd=pred[:,None]-pred[None,:]; valid=delta.abs()>.1; rank=F.softplus(-torch.sign(delta[valid])*pd[valid]*4).mean() if valid.any() else mse*0
            mask=o["effective_action_mask"]; distill=F.mse_loss(o["policy_probability"][mask],t["policy_probability"][mask])
            loss=mse+.25*rank+moment+10*distill; loss.backward(); norm=float(torch.nn.utils.clip_grad_norm_([p for p in model.parameters() if p.requires_grad],5.0)); opt.step(); steps+=1; losses.append(float(loss)); norms.append(norm)
        met=evaluate(original,model,teacher,rows,samples,device,z.batch_size); score=objective(met)
        history.append({"epoch":epoch,"optimizer_step_count":steps,"objective":score,"loss_mean":float(np.mean(losses)),"gradient_norm_preclip_mean":float(np.mean(norms)),**met})
        if best is None or score<best: best=score; best_state={k:v.detach().cpu().clone() for k,v in model.state_dict().items()}; best_epoch=epoch
    model.load_state_dict(best_state,strict=True); after=evaluate(original,model,teacher,rows,samples,device,z.batch_size)
    if digest(frozen)!=frozen_before: raise RuntimeError("explicit Policy heads changed")
    metadata={"contract":"generation4-v4-shared-value-ranking-scale-trainer-v1","parent_checkpoint_sha256":z.parent_checkpoint.stem,"architecture_parent_checkpoint_sha256":base_sha,"dataset_sha256":z.dataset.stem,"tensor_authority_sha256":z.tensor_authority.stem,"epochs":z.epochs,"best_epoch":best_epoch,"optimizer_step_count":steps,"shared_learning_rate":1e-5,"value_head_learning_rate":2e-4,"natural_mse_weight":1.0,"pairwise_ranking_weight":.25,"moment_calibration_weight":1.0,"policy_distillation_weight":10.0,"explicit_policy_heads_frozen":True,"promotion_eligible":False}
    root=project/"cache/generation4_reward_v4_no_anchor_quarantined_training_candidates"; root.mkdir(parents=True,exist_ok=True); tmp=root/("tmp.r46."+str(os.getpid())+".pt"); torch.save({"metadata":metadata,"model_state_dict":best_state},tmp); h=sha(tmp); ck=root/(h+".pt"); os.replace(tmp,ck)
    result={"contract":"r73-r89-r46-shared-value-ranking-scale-candidate-v1","status":"PASS",**metadata,"before":before,"after":after,"history":history,"candidate_checkpoint":str(ck),"candidate_checkpoint_sha256":h,"candidate_quarantined":True,"production_binding_changed":False,"promotion_executed":False,"next_stage":"AUDIT_R46_THEN_BIND_FORMAL_ITERATION2_TRAINER"}; z.result.write_text(json.dumps(result,sort_keys=True)+"\n"); print(json.dumps(result,sort_keys=True))
if __name__=="__main__": main()
