#!/usr/bin/env python3
import argparse, copy, hashlib, importlib.util, itertools, json, math, os, random, tempfile
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.training.mcts_joint_training import model_state_fingerprint

V = "GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"

def mod(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def group_digest(model, predicate):
    h = hashlib.sha256()
    count = 0
    for name, parameter in sorted(model.named_parameters()):
        if predicate(name):
            h.update(name.encode())
            h.update(parameter.detach().cpu().contiguous().numpy().tobytes())
            count += 1
    return h.hexdigest(), count

def explicit_policy(name):
    return (name.startswith("geometry_network.policy_delta.") or
            name.startswith("packing_action_encoder.") or
            name.startswith("packing_action_head."))

def value_head(name):
    return (name.startswith("geometry_network.value_head.") or
            name.startswith("packing_state_encoder.") or
            name.startswith("packing_value_head."))

def batch(support, rows, samples, device):
    return support.collate_packing_policy_value_inputs(
        [samples[str(row["training_sample_id"])] for row in rows]
    ).to(device)

def policy_targets(rows, output, device):
    target = torch.zeros_like(output["policy_probability"], device=device)
    supervised = torch.zeros(len(rows), dtype=torch.bool, device=device)
    for i, row in enumerate(rows):
        for item in row.get("policy_target") or []:
            target[i, int(item["position"]), int(item["amino_acid_index"])] = float(item["visit_probability"])
        supervised[i] = bool((row.get("policy_target") or []))
    mask = output["effective_action_mask"]
    if torch.count_nonzero(target.masked_select(~mask)):
        raise RuntimeError("policy target assigns mass to illegal action")
    totals = target.flatten(1).sum(1)
    if torch.any(supervised & (torch.abs(totals - 1.0) > 1e-4)):
        raise RuntimeError("policy target is not normalized")
    return target, supervised

def policy_stats(output, teacher_output, target, supervised):
    eps = 1e-8
    p = output["policy_probability"].flatten(1).clamp_min(eps)
    q = teacher_output["policy_probability"].flatten(1).clamp_min(eps)
    t = target.flatten(1)
    if supervised.any():
        ce = -(t[supervised] * p[supervised].log()).sum(1).mean()
        kl = (q[supervised] * (q[supervised].log() - p[supervised].log())).sum(1).mean()
        entropy = -(p[supervised] * p[supervised].log()).sum(1).mean()
        teacher_entropy = -(q[supervised] * q[supervised].log()).sum(1).mean()
    else:
        zero = output["value"].sum() * 0
        ce = kl = entropy = teacher_entropy = zero
    return ce, kl, entropy, teacher_entropy

def corr(a, b, ranked=False):
    a = np.asarray(a, dtype=np.float64); b = np.asarray(b, dtype=np.float64)
    if ranked:
        a = np.argsort(np.argsort(a)); b = np.argsort(np.argsort(b))
    if len(a) < 2 or np.std(a) == 0 or np.std(b) == 0:
        return None
    return float(np.corrcoef(a, b)[0, 1])

def evaluate(support, model, teacher, rows, samples, device, batch_size):
    model.eval(); teacher.eval()
    predictions, targets_v = [], []
    ces, kls, entropies, teacher_entropies, supervised_count = [], [], [], [], 0
    with torch.no_grad():
        for start in range(0, len(rows), batch_size):
            part = rows[start:start + batch_size]
            packed = batch(support, part, samples, device)
            output = model(packed); teacher_output = teacher(packed)
            target, supervised = policy_targets(part, output, device)
            ce, kl, entropy, teacher_entropy = policy_stats(output, teacher_output, target, supervised)
            count = int(supervised.sum())
            if count:
                ces.append((float(ce), count)); kls.append((float(kl), count))
                entropies.append((float(entropy), count)); teacher_entropies.append((float(teacher_entropy), count))
                supervised_count += count
            predictions.extend(float(x) for x in output["value"].reshape(-1).cpu())
            targets_v.extend(float(row["value_target"]) for row in part)
    p = np.asarray(predictions); y = np.asarray(targets_v)
    viable = y > -1.0 + 1e-8
    weighted = lambda xs: sum(v*n for v,n in xs) / sum(n for _,n in xs) if xs else None
    return {
        "pair_count": len(rows), "policy_supervised_count": supervised_count,
        "rmse": float(np.sqrt(np.mean((p-y)**2))), "mae": float(np.mean(np.abs(p-y))),
        "pearson": corr(p,y), "spearman": corr(p,y,True),
        "viable_count": int(viable.sum()),
        "viable_pearson": corr(p[viable],y[viable]) if viable.sum() >= 2 else None,
        "viable_spearman": corr(p[viable],y[viable],True) if viable.sum() >= 2 else None,
        "prediction_mean": float(p.mean()), "prediction_std": float(p.std()),
        "target_mean": float(y.mean()), "target_std": float(y.std()),
        "policy_cross_entropy": weighted(ces), "policy_kl_from_parent": weighted(kls),
        "policy_entropy": weighted(entropies), "parent_policy_entropy": weighted(teacher_entropies),
    }

def value_objective(metrics):
    scale = abs(metrics["prediction_std"] - metrics["target_std"])
    return metrics["rmse"] + 0.75 * metrics["mae"] + 0.75 * scale - 0.10 * (metrics["spearman"] or 0.0) - 0.20 * (metrics["viable_spearman"] or 0.0)

def transaction_compatible_metrics(metrics):
    row = dict(metrics)
    row["value_loss"] = float(row["rmse"]) ** 2
    row["policy_loss"] = float(row["policy_cross_entropy"])
    row["loss"] = row["value_loss"] + row["policy_loss"]
    return row

def value_loss(output, rows, device):
    y = torch.tensor([float(x["value_target"]) for x in rows], device=device)
    pred = output["value"]
    mse = F.mse_loss(pred, y)
    moment = (pred.mean()-y.mean()).square() + (pred.std(unbiased=False)-y.std(unbiased=False)).square()
    delta = y[:,None]-y[None,:]; pd = pred[:,None]-pred[None,:]
    failed = y <= -1.0 + 1e-8; viable = ~failed
    failure_pairs = (failed[:,None] & viable[None,:]) | (viable[:,None] & failed[None,:])
    viable_pairs = viable[:,None] & viable[None,:] & (delta.abs() >= 0.03)
    failure_rank = F.softplus(-torch.sign(delta[failure_pairs])*pd[failure_pairs]*4).mean() if failure_pairs.any() else mse*0
    viable_rank = F.softplus(-torch.sign(delta[viable_pairs])*pd[viable_pairs]*8).mean() if viable_pairs.any() else mse*0
    ranking = 0.25*failure_rank + 0.75*viable_rank
    return mse + ranking + 1.5*moment, mse, ranking, moment

def balanced_order(rows, seed):
    groups = {}
    for i,row in enumerate(rows):
        y=float(row["value_target"]); status="FAIL" if y <= -1.0+1e-8 else "VIABLE"
        reward_bin=-1 if status=="FAIL" else min(4,max(0,int((y+1.0)*2.5)))
        groups.setdefault((str(row["scaffold_id"]),status,reward_bin),[]).append(i)
    rng=random.Random(seed); keys=sorted(groups)
    weights=[1.0/len(groups[next(k for k,v in groups.items() if i in v)]) for i in range(len(rows))]
    return rng.choices(range(len(rows)),weights=weights,k=len(rows))

def development_subset(rows, limit):
    """Deterministic, without-replacement scaffold/status/reward stratification."""
    groups = {}
    for row in rows:
        y=float(row["value_target"]); status="FAIL" if y <= -1.0+1e-8 else "VIABLE"
        reward_bin=-1 if status=="FAIL" else min(4,max(0,int((y+1.0)*2.5)))
        groups.setdefault((str(row["scaffold_id"]),status,reward_bin),[]).append(row)
    for key in groups: groups[key].sort(key=lambda x:str(x["training_sample_id"]))
    output=[]; offset=0
    while len(output)<min(limit,len(rows)):
        changed=False
        for key in sorted(groups):
            if offset<len(groups[key]): output.append(groups[key][offset]); changed=True
            if len(output)>=limit: break
        if not changed: break
        offset+=1
    return output

def write_progress(path, stage, epoch, metrics):
    if path is None: return
    Path(path).write_text(json.dumps({"contract":"r76-real-network-preflight-progress-v1","status":"RUNNING","stage":stage,"epoch":epoch,"metrics":metrics},indent=2,sort_keys=True)+"\n")

def separate_gradients(loss, parameters, retain_graph):
    return torch.autograd.grad(loss, parameters, retain_graph=retain_graph, allow_unused=True)

def gradient_dot(left, right):
    total = None
    for parameter, a, b in zip(range(len(left)), left, right):
        if a is None or b is None: continue
        value = torch.sum(a*b)
        total = value if total is None else total + value
    return torch.tensor(0.0, device=next(x for x in left if x is not None).device) if total is None else total

def gradient_norm_square(values):
    total = None
    for value in values:
        if value is None: continue
        item = torch.sum(value*value)
        total = item if total is None else total + item
    return torch.tensor(0.0, device=next(x for x in values if x is not None).device) if total is None else total

def install_gradients(parameters, gradients):
    for parameter, gradient in zip(parameters, gradients):
        parameter.grad = None if gradient is None else gradient.detach().clone()

def balanced_scaffold_split(rows):
    by_scaffold = {}
    for row in rows:
        by_scaffold.setdefault(str(row["scaffold_id"]), []).append(row)
    names = sorted(by_scaffold)
    if len(names) < 6:
        raise RuntimeError("too few scaffolds for a disjoint technical split")
    all_y = np.asarray([float(x["value_target"]) for x in rows])
    all_policy = np.asarray([bool(x.get("policy_target")) for x in rows], dtype=float)
    target_n = 0.20 * len(rows)
    best = None
    for size in range(3, min(7, len(names))):
        for selected in itertools.combinations(names, size):
            subset = [x for name in selected for x in by_scaffold[name]]
            y = np.asarray([float(x["value_target"]) for x in subset])
            policy = np.asarray([bool(x.get("policy_target")) for x in subset], dtype=float)
            score = (2.0*abs(len(subset)-target_n)/len(rows)
                     + abs(float(y.mean()-all_y.mean()))/(float(all_y.std())+1e-8)
                     + 0.5*abs(float(y.std()-all_y.std()))/(float(all_y.std())+1e-8)
                     + 0.5*abs(float(policy.mean()-all_policy.mean())))
            candidate = (score, selected)
            if best is None or candidate < best:
                best = candidate
    validation_names = set(best[1])
    train = [x for x in rows if str(x["scaffold_id"]) not in validation_names]
    validation = [x for x in rows if str(x["scaffold_id"]) in validation_names]
    details = {
        "method":"DETERMINISTIC_EXHAUSTIVE_SCAFFOLD_BALANCED_SPLIT_V1",
        "validation_scaffolds":sorted(validation_names),
        "train_scaffold_count":len(names)-len(validation_names),
        "validation_scaffold_count":len(validation_names),
        "train_count":len(train), "validation_count":len(validation),
        "global_target_mean":float(all_y.mean()),
        "train_target_mean":float(np.mean([float(x["value_target"]) for x in train])),
        "validation_target_mean":float(np.mean([float(x["value_target"]) for x in validation])),
        "global_target_std":float(all_y.std()),
        "train_target_std":float(np.std([float(x["value_target"]) for x in train])),
        "validation_target_std":float(np.std([float(x["value_target"]) for x in validation])),
    }
    return train, validation, details

def balanced_scaffold_split(rows):
    """Linear-time deterministic held-out scaffold split (R66-R1 repair)."""
    by_scaffold={}
    for row in rows: by_scaffold.setdefault(str(row["scaffold_id"]),[]).append(row)
    names=sorted(by_scaffold,key=lambda x:hashlib.sha256(x.encode()).hexdigest())
    validation_names={name for index,name in enumerate(names) if index%5==0}
    if len(validation_names)<2: validation_names=set(names[:2])
    train=[row for row in rows if str(row["scaffold_id"]) not in validation_names]
    validation=[row for row in rows if str(row["scaffold_id"]) in validation_names]
    all_y=np.asarray([float(x["value_target"]) for x in rows]); train_y=np.asarray([float(x["value_target"]) for x in train]); validation_y=np.asarray([float(x["value_target"]) for x in validation])
    return train,validation,{"method":"LINEAR_TIME_DETERMINISTIC_HASH_ORDERED_SCAFFOLD_SPLIT_V1","validation_scaffolds":sorted(validation_names),"train_scaffold_count":len(names)-len(validation_names),"validation_scaffold_count":len(validation_names),"train_count":len(train),"validation_count":len(validation),"global_target_mean":float(all_y.mean()),"train_target_mean":float(train_y.mean()),"validation_target_mean":float(validation_y.mean()),"global_target_std":float(all_y.std()),"train_target_std":float(train_y.std()),"validation_target_std":float(validation_y.std())}

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--project", type=Path, required=True)
    ap.add_argument("--dataset", type=Path, required=True)
    ap.add_argument("--tensor-authority", type=Path, required=True)
    ap.add_argument("--parent-checkpoint", type=Path, required=True)
    ap.add_argument("--support", type=Path)
    ap.add_argument("--gpu", default="0")
    ap.add_argument("--warmup-epochs", type=int, default=16)
    ap.add_argument("--joint-epochs", type=int, default=6)
    ap.add_argument("--shared-joint-epochs", type=int, default=4)
    ap.add_argument("--batch-size", type=int, default=32)
    ap.add_argument("--development-record-limit", type=int, default=512)
    ap.add_argument("--progress", type=Path)
    ap.add_argument("--result", type=Path, required=True)
    args = ap.parse_args()
    project = args.project.resolve()
    support_path = args.support or (project/"scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py")
    if not support_path.is_file():
        raise RuntimeError("installed tensor support module is absent: "+str(support_path))
    support = mod(support_path, "joint_tensor_support")
    if sha(args.dataset) != args.dataset.stem or sha(args.tensor_authority) != args.tensor_authority.stem:
        raise RuntimeError("semantic artifact content address mismatch")
    if sha(args.parent_checkpoint) != args.parent_checkpoint.stem:
        raise RuntimeError("parent checkpoint content address mismatch")
    dataset, authority, samples, digests, conflicts = support.prepare(args.dataset, args.tensor_authority)
    rows, samples = support.collapse_model_input_equivalence(dataset["records"], samples, digests)
    if conflicts or not rows:
        raise RuntimeError("semantic input conflicts or empty population")
    source_record_count=len(rows)
    rows=development_subset(rows,args.development_record_limit)
    train, validation, split_details = balanced_scaffold_split(rows)
    if not train or len(validation) < 2:
        raise RuntimeError("technical scaffold split invalid")
    device = torch.device("cuda:" + args.gpu)
    if not torch.cuda.is_available():
        raise RuntimeError("CUDA unavailable")
    seed = 20260831
    torch.manual_seed(seed); np.random.seed(seed); random.seed(seed)
    provider = load_production_policy_value_provider(args.parent_checkpoint, device=device)
    model = provider.model
    teacher = copy.deepcopy(model).eval()
    for parameter in teacher.parameters(): parameter.requires_grad = False
    groups = {"policy": [], "value": [], "shared": []}
    for name, parameter in model.named_parameters():
        if explicit_policy(name): groups["policy"].append(parameter)
        elif value_head(name): groups["value"].append(parameter)
        else: groups["shared"].append(parameter)
        parameter.requires_grad = True
    before_hash = {key: group_digest(model, explicit_policy if key=="policy" else value_head if key=="value" else lambda n:not explicit_policy(n) and not value_head(n))[0] for key in groups}
    before_train = evaluate(support, model, teacher, train, samples, device, args.batch_size)
    before_validation = evaluate(support, model, teacher, validation, samples, device, args.batch_size)
    for parameter in groups["policy"]: parameter.requires_grad = False
    warmup_optimizer = torch.optim.AdamW([
        {"params": groups["shared"], "lr": 2e-5},
        {"params": groups["value"], "lr": 5e-4},
    ], weight_decay=1e-4)
    warmup_best_score = None; warmup_best_state = None; warmup_best_epoch = None
    history = []; steps = 0
    for epoch in range(1, args.warmup_epochs + 1):
        order = balanced_order(train, seed + epoch)
        loss_rows = []
        for start in range(0, len(order), args.batch_size):
            part = [train[i] for i in order[start:start + args.batch_size]]
            packed = batch(support, part, samples, device)
            model.train(); warmup_optimizer.zero_grad(set_to_none=True)
            output = model(packed)
            loss, mse, rank_loss, moment = value_loss(output, part, device)
            loss.backward()
            norms = {}
            for key in ("shared", "value"):
                params = groups[key]
                norm = torch.nn.utils.clip_grad_norm_(params, 5.0)
                norms[key] = float(norm)
                if not math.isfinite(norms[key]): raise RuntimeError(key + " gradient is nonfinite")
            warmup_optimizer.step(); steps += 1
            loss_rows.append({"loss":float(loss.detach()),"mse":float(mse.detach()),"ranking":float(rank_loss.detach()),"moment":float(moment.detach()),**{"grad_"+k:v for k,v in norms.items()}})
        metrics = evaluate(support, model, teacher, validation, samples, device, args.batch_size)
        score = value_objective(metrics)
        history.append({"stage":"VALUE_WARMUP","epoch":epoch,"optimizer_step_count":steps,"objective":score,
                        "loss_mean":float(np.mean([x["loss"] for x in loss_rows])),**metrics})
        write_progress(args.progress,"VALUE_WARMUP",epoch,metrics)
        noncollapsed = metrics["prediction_std"] >= 0.35 * metrics["target_std"]
        if noncollapsed and (warmup_best_score is None or score < warmup_best_score):
            warmup_best_score = score; warmup_best_epoch = epoch
            warmup_best_state = {k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
    if warmup_best_state is None:
        raise RuntimeError("value warmup never produced a non-collapsed held-out prediction distribution")
    model.load_state_dict(warmup_best_state, strict=True)
    warmup_train = evaluate(support, model, teacher, train, samples, device, args.batch_size)
    warmup_validation = evaluate(support, model, teacher, validation, samples, device, args.batch_size)

    # Stage B is deliberately gradient-decoupled: the already selected Value
    # solution is frozen while explicit Policy parameters learn MCTS targets.
    for parameter in groups["shared"] + groups["value"]: parameter.requires_grad = False
    for parameter in groups["policy"]: parameter.requires_grad = True
    joint_optimizer = torch.optim.AdamW([
        {"params": groups["policy"], "lr": 1e-5},
    ], weight_decay=1e-4)
    best_score = None; best_state = None; best_epoch = None
    for epoch in range(1, args.joint_epochs + 1):
        order = balanced_order(train, seed + 1000 + epoch)
        loss_rows = []
        for start in range(0, len(order), args.batch_size):
            part = [train[i] for i in order[start:start + args.batch_size]]
            packed = batch(support, part, samples, device)
            model.train(); joint_optimizer.zero_grad(set_to_none=True)
            output = model(packed)
            with torch.no_grad(): teacher_output = teacher(packed)
            target_policy, supervised = policy_targets(part, output, device)
            ce, kl, entropy, parent_entropy = policy_stats(output, teacher_output, target_policy, supervised)
            vloss, mse, rank_loss, moment = value_loss(output, part, device)
            loss = ce + 0.50*kl
            loss.backward()
            norms = {}
            for key in ("policy",):
                params = groups[key]
                norm = torch.nn.utils.clip_grad_norm_(params, 5.0)
                norms[key] = float(norm)
                if not math.isfinite(norms[key]): raise RuntimeError(key + " gradient is nonfinite")
            joint_optimizer.step(); steps += 1
            loss_rows.append({"loss":float(loss.detach()),"mse":float(mse.detach()),"policy_ce":float(ce.detach()),"policy_kl":float(kl.detach()),**{"grad_"+k:v for k,v in norms.items()}})
        metrics = evaluate(support, model, teacher, validation, samples, device, args.batch_size)
        eligible = (abs(metrics["rmse"]-warmup_validation["rmse"]) <= 1e-6 and
                    abs(metrics["mae"]-warmup_validation["mae"]) <= 1e-6 and
                    metrics["prediction_std"] >= 0.35 * metrics["target_std"] and
                    metrics["policy_cross_entropy"] < warmup_validation["policy_cross_entropy"] and
                    metrics["policy_kl_from_parent"] <= 0.10)
        score = value_objective(metrics) + 0.05*metrics["policy_cross_entropy"] + 0.25*metrics["policy_kl_from_parent"]
        history.append({"stage":"JOINT_FINE_TUNE","epoch":epoch,"optimizer_step_count":steps,
                        "eligible":eligible,"objective":score,"loss_mean":float(np.mean([x["loss"] for x in loss_rows])),**metrics})
        write_progress(args.progress,"POLICY_ADAPTER_AND_HEAD",epoch,metrics)
        if eligible and (best_score is None or score < best_score):
            best_score = score; best_epoch = epoch
            best_state = {k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
    joint_eligible_selected = best_state is not None
    if best_state is None:
        best_epoch = args.joint_epochs
        best_state = {k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
    model.load_state_dict(best_state, strict=True)
    stage_b_state = {k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
    stage_b_train = evaluate(support, model, teacher, train, samples, device, args.batch_size)
    stage_b_validation = evaluate(support, model, teacher, validation, samples, device, args.batch_size)

    # Stage C: Value-priority projected joint refinement.  Policy gradients may
    # enter the shared trunk only after A/B have opened a non-zero gradient
    # path.  When shared gradients conflict, remove the Policy component that
    # points against the Value gradient.
    for parameter in groups["shared"] + groups["value"] + groups["policy"]:
        parameter.requires_grad = True
    stage_c_optimizer = torch.optim.AdamW([
        {"params":groups["shared"],"lr":1e-6},
        {"params":groups["value"],"lr":1e-5},
        {"params":groups["policy"],"lr":3e-6},
    ], weight_decay=1e-4)
    stage_c_best_score = None; stage_c_best_state = None; stage_c_best_epoch = None
    stage_c_conflict_batches = 0; stage_c_batches = 0; stage_c_cosines = []
    for epoch in range(1, args.shared_joint_epochs + 1):
        order = balanced_order(train, seed + 2000 + epoch)
        epoch_conflicts = 0; epoch_cosines = []
        for start in range(0, len(order), args.batch_size):
            part = [train[i] for i in order[start:start + args.batch_size]]
            packed = batch(support, part, samples, device)
            model.train(); stage_c_optimizer.zero_grad(set_to_none=True)
            output = model(packed)
            with torch.no_grad(): teacher_output = teacher(packed)
            target_policy, supervised = policy_targets(part, output, device)
            ce, kl, entropy, parent_entropy = policy_stats(output, teacher_output, target_policy, supervised)
            vloss, mse, rank_loss, moment = value_loss(output, part, device)
            ploss = ce + 0.50*kl
            shared_v = separate_gradients(vloss, groups["shared"], True)
            shared_p = separate_gradients(ploss, groups["shared"], True)
            value_g = separate_gradients(vloss, groups["value"], True)
            policy_g = separate_gradients(ploss, groups["policy"], False)
            dot = gradient_dot(shared_v, shared_p)
            nv2 = gradient_norm_square(shared_v); np2 = gradient_norm_square(shared_p)
            cosine = float(dot/(torch.sqrt(nv2*np2).clamp_min(1e-20)))
            epoch_cosines.append(cosine); stage_c_cosines.append(cosine)
            conflict = float(dot) < 0.0 and float(nv2) > 0.0
            if conflict:
                coefficient = dot/nv2.clamp_min(1e-20)
                projected_p = [None if gp is None else gp-(torch.zeros_like(gp) if gv is None else coefficient*gv)
                               for gv,gp in zip(shared_v,shared_p)]
                epoch_conflicts += 1; stage_c_conflict_batches += 1
            else:
                projected_p = shared_p
            combined = [None if gv is None and gp is None else
                        (torch.zeros_like(gp) if gv is None else gv) + 0.10*(torch.zeros_like(gv) if gp is None else gp)
                        for gv,gp in zip(shared_v,projected_p)]
            install_gradients(groups["shared"], combined)
            install_gradients(groups["value"], value_g)
            install_gradients(groups["policy"], policy_g)
            for key, params in groups.items():
                norm = float(torch.nn.utils.clip_grad_norm_(params, 5.0))
                if not math.isfinite(norm): raise RuntimeError("stage C "+key+" gradient is nonfinite")
            stage_c_optimizer.step(); steps += 1; stage_c_batches += 1
        metrics = evaluate(support, model, teacher, validation, samples, device, args.batch_size)
        eligible = (metrics["rmse"] <= stage_b_validation["rmse"]*0.99 and
                    metrics["mae"] <= stage_b_validation["mae"]*1.02 and
                    (metrics["pearson"] or -1.0) >= (stage_b_validation["pearson"] or -1.0) and
                    (metrics["spearman"] or -1.0) >= (stage_b_validation["spearman"] or -1.0)-0.01 and
                    metrics["prediction_std"] >= 0.35*metrics["target_std"] and
                    (metrics["spearman"] or -1.0) >= -0.05 and
                    (metrics["viable_spearman"] or -1.0) >= 0.05 and
                    metrics["policy_cross_entropy"] <= stage_b_validation["policy_cross_entropy"] and
                    metrics["policy_kl_from_parent"] <= 0.10)
        score = value_objective(metrics)+0.05*metrics["policy_cross_entropy"]+0.25*metrics["policy_kl_from_parent"]
        history.append({"stage":"PROJECTED_SHARED_JOINT_REFINEMENT","epoch":epoch,
                        "optimizer_step_count":steps,"eligible":eligible,"objective":score,
                        "shared_gradient_conflict_batch_count":epoch_conflicts,
                        "shared_gradient_cosine_mean":float(np.mean(epoch_cosines)),**metrics})
        write_progress(args.progress,"PROJECTED_SHARED_JOINT_REFINEMENT",epoch,metrics)
        if eligible and (stage_c_best_score is None or score < stage_c_best_score):
            stage_c_best_score=score; stage_c_best_epoch=epoch
            stage_c_best_state={k:v.detach().cpu().clone() for k,v in model.state_dict().items()}
    stage_c_accepted = stage_c_best_state is not None
    best_state = stage_c_best_state if stage_c_accepted else stage_b_state
    model.load_state_dict(best_state, strict=True)
    after_train = evaluate(support, model, teacher, train, samples, device, args.batch_size)
    after_validation = evaluate(support, model, teacher, validation, samples, device, args.batch_size)
    after_hash = {key: group_digest(model, explicit_policy if key=="policy" else value_head if key=="value" else lambda n:not explicit_policy(n) and not value_head(n))[0] for key in groups}
    checks = {
        "joint_eligible_epoch_selected": joint_eligible_selected,
        "explicit_policy_changed": before_hash["policy"] != after_hash["policy"],
        "value_head_changed": before_hash["value"] != after_hash["value"],
        "shared_changed": before_hash["shared"] != after_hash["shared"],
        "value_rmse_improved": after_validation["rmse"] < before_validation["rmse"],
        "value_mae_improved": after_validation["mae"] < before_validation["mae"],
        "stage_c_accepted_or_stage_b_fallback": True,
        "stage_c_value_rmse_gate_or_fallback": (not stage_c_accepted) or after_validation["rmse"] <= stage_b_validation["rmse"]*0.99,
        "stage_c_value_mae_gate_or_fallback": (not stage_c_accepted) or after_validation["mae"] <= stage_b_validation["mae"]*1.02,
        "stage_c_pearson_gate_or_fallback": (not stage_c_accepted) or (after_validation["pearson"] or -1.0) >= (stage_b_validation["pearson"] or -1.0),
        "stage_c_spearman_gate_or_fallback": (not stage_c_accepted) or (after_validation["spearman"] or -1.0) >= (stage_b_validation["spearman"] or -1.0)-0.01,
        "policy_cross_entropy_improved_from_warmup": after_validation["policy_cross_entropy"] < warmup_validation["policy_cross_entropy"],
        "value_scale_not_collapsed": after_validation["prediction_std"] >= 0.35 * after_validation["target_std"],
        "all_spearman_acceptable": (after_validation["spearman"] or -1.0) >= -0.05,
        "viable_spearman_positive": (after_validation["viable_spearman"] or -1.0) >= 0.05,
        "policy_kl_finite": math.isfinite(after_validation["policy_kl_from_parent"]),
        "policy_kl_below_training_cap": after_validation["policy_kl_from_parent"] <= 0.10,
        "policy_supervision_present": after_train["policy_supervised_count"] > 0,
    }
    parent_payload = torch.load(args.parent_checkpoint,map_location="cpu",weights_only=False)
    parent_meta = parent_payload.get("metadata") or {}
    parent_generation = int(parent_meta.get("generation",parent_meta.get("fresh_parent_generation",0)))
    metadata = {"contract":"packing-aware-mcts-policy-value-checkpoint-v1","reward_version":V,
                "generation":parent_generation+1,"fresh_parent_generation":parent_generation,"parent_checkpoint_sha256":args.parent_checkpoint.stem,
                "dataset_sha256":args.dataset.stem,"tensor_authority_sha256":args.tensor_authority.stem,
                "training_scheme":"GENERATION4_ABC_PROJECTED_SHARED_JOINT_POLICY_VALUE_V1","policy_weights_trained":True,
                "explicit_policy_heads_trained":True,"value_weights_trained":True,"geometry_trunk_frozen":False,
                "rl_replay_record_count":len(rows),"source_cumulative_record_count":source_record_count,
                "value_aggregation":"MUTATION_DESIGNABLE_AWARE_PARAMETER_FREE_V1","joint_policy_value_training":True,
                "value_warmup_best_epoch":warmup_best_epoch,"policy_best_epoch":best_epoch,
                "stage_c_accepted":stage_c_accepted,"stage_c_best_epoch":stage_c_best_epoch,
                "optimizer_step_count":steps,"promotion_eligible":all(checks.values()),
                "model_state_fingerprint":model_state_fingerprint(model)}
    root = project/"cache/generation4_reward_v4_no_anchor_quarantined_training_candidates"
    root.mkdir(parents=True,exist_ok=True)
    fd,tmp = tempfile.mkstemp(dir=root,prefix="tmp.abc-joint-v1.",suffix=".pt"); os.close(fd)
    torch.save({"metadata":metadata,"model_state_dict":best_state},tmp)
    digest = sha(tmp); checkpoint = root/(digest+".pt"); os.replace(tmp,checkpoint)
    checkpoint.with_suffix(".json").write_text(json.dumps({**metadata,"checkpoint_sha256":digest},sort_keys=True)+"\n")
    load_production_policy_value_provider(checkpoint, device="cpu")
    checks["active_provider_loadable"] = True
    result = {"contract":"generation4-reward-v4-no-anchor-full-network-training-v1",
              "status":"PASS" if all(checks.values()) else "FAIL_CLOSED","read_only_inputs":True,
              "production_pointer_mutated":False,"promotion_executed":False,"training_executed":True,
              "dataset_record_count":source_record_count,"development_record_count":len(rows),"unique_model_input_count":len(rows),
              "train_count":len(train),"validation_count":len(validation),"split":split_details,"checks":checks,
              "before_train":transaction_compatible_metrics(before_train),"after_train":transaction_compatible_metrics(after_train),
              "before_validation":transaction_compatible_metrics(before_validation),"after_validation":transaction_compatible_metrics(after_validation),
              "warmup_train":transaction_compatible_metrics(warmup_train),"warmup_validation":transaction_compatible_metrics(warmup_validation),
              "stage_b_train":transaction_compatible_metrics(stage_b_train),"stage_b_validation":transaction_compatible_metrics(stage_b_validation),
              "value_warmup_best_epoch":warmup_best_epoch,"policy_best_epoch":best_epoch,
              "stage_c_accepted":stage_c_accepted,"stage_c_best_epoch":stage_c_best_epoch,
              "stage_c_batch_count":stage_c_batches,
              "stage_c_shared_gradient_conflict_batch_count":stage_c_conflict_batches,
              "stage_c_shared_gradient_cosine_mean":float(np.mean(stage_c_cosines)),
              "optimizer_step_count":steps,"history":history,
              "candidate_checkpoint":str(checkpoint),"candidate_checkpoint_sha256":digest,
              "candidate_quarantined":True,"parent_semantics":"CALLER_BOUND_CONTENT_ADDRESSED_PARENT_CHECKPOINT",
              "next_stage":"CANDIDATE_READY_FOR_CALLER_CONTROLLED_VALIDATION_OR_PROMOTION"}
    args.result.write_text(json.dumps(result,indent=2,sort_keys=True)+"\n")
    print(json.dumps(result,sort_keys=True))
    if result["status"] != "PASS": raise RuntimeError("ABC joint Policy-Value training failed closed")

if __name__ == "__main__": main()
