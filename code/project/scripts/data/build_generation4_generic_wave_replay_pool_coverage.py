#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, os, tempfile
from collections import Counter
from pathlib import Path
from foldbindrl.rl.generation4_multi_wave_replay_pool import build_replay_pool

def enc(x): return json.dumps(x,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
def sha(x): return hashlib.sha256(enc(x)).hexdigest()
def load(p): return json.loads(Path(p).read_text())
def put(path,payload):
    path=Path(path);path.parent.mkdir(parents=True,exist_ok=True)
    if path.exists():
        if path.read_bytes()!=payload: raise RuntimeError("content-addressed collision")
        return
    fd,tmp=tempfile.mkstemp(prefix="."+path.name,dir=path.parent)
    try:
        with os.fdopen(fd,"wb") as f:f.write(payload);f.flush();os.fsync(f.fileno())
        os.replace(tmp,path)
    finally:
        if os.path.exists(tmp):os.unlink(tmp)
def valid_ca(path): return path.is_file() and hashlib.sha256(path.read_bytes()).hexdigest()==path.stem
AA=set('ACDEFGHIKLMNPQRSTVWY')
BOOTSTRAP_REWARD_V2_VIEW='a8ba89f20d3262e2424bb9494fade59dcaeea81248a68a7f3b92077f0d18344e'
def isseq(v): return isinstance(v,str) and len(v)>=8 and set(v.upper())<=AA
def find_candidate_sequences(o,cid):
    out=[]
    if isinstance(o,dict):
        ids={str(v) for k,v in o.items() if k in {'candidate_id','physical_candidate_id','request_id','terminal_request_id'} and v is not None}
        if cid in ids:
            for k,v in o.items():
                if 'sequence' in k.lower() and isseq(v): out.append(v)
        for v in o.values():
            if isinstance(v,(dict,list)): out+=find_candidate_sequences(v,cid)
    elif isinstance(o,list):
        for v in o: out+=find_candidate_sequences(v,cid)
    return out
def terminal_decision(document,cid):
    hits=[x for x in document.get('decisions',[]) if str(x.get('candidate_id'))==cid]
    if len(hits)!=1: raise RuntimeError('terminal decision identity is not unique: '+cid)
    return hits[0]
def reward_provenance(decision):
    metrics=decision.get('terminal_metrics') or {}
    status=str(decision.get('terminal_status',''))
    hard=status!='PASS_REWARD_READY'
    return {
        'terminal_status':status,
        'failure_stage':decision.get('failure_stage'),
        'failure_reasons':list(decision.get('failure_reasons') or []),
        'strict_terminal_reward':float(metrics.get('strict_terminal_reward',0.0)),
        'reward_v2_terminal_reward':float(decision.get('terminal_reward',0.0)),
        'anchor_realization_tier':str(metrics.get('anchor_realization_tier') or ('HARD_GATE_FAIL' if hard else 'UNRESOLVED')),
        'expected_binder_position_engagement_fraction':float(metrics.get('expected_binder_position_engagement_fraction',0.0)),
        'local_anchor_shaping_lambda':float(metrics.get('local_anchor_shaping_lambda',0.02)),
        'reward_version':str(metrics.get('reward_version') or 'GENERATION4_TERMINAL_REWARD_V2'),
        'terminal_metric_fingerprint':str(metrics.get('metric_fingerprint','')),
    }
def build_reward_v2_training_view(project,coverage,records,events,wave_index):
    previous_sha=str(coverage.get('reward_v2_training_view_sha256') or '')
    if not previous_sha:
        if wave_index!=4: raise RuntimeError('Reward V2 training authority absent before non-bootstrap wave')
        previous_sha=BOOTSTRAP_REWARD_V2_VIEW
    previous_path=project/'cache/generation4_reward_v2_sequence_balanced_training_views'/(previous_sha+'.json')
    if not valid_ca(previous_path): raise RuntimeError('previous Reward V2 training authority differs')
    pointer=project/'cache/generation4_reward_v2_training_authorities/production.json'
    if pointer.is_file():
        binding=load(pointer)
        if str(binding.get('source_training_view_sha256'))==previous_sha:
            corrected_sha=str(binding.get('training_view_sha256',''))
            corrected=project/'cache/generation4_reward_v2_sequence_balanced_training_views'/(corrected_sha+'.json')
            if not valid_ca(corrected): raise RuntimeError('corrected Reward V2 training authority differs')
            previous_sha,previous_path=corrected_sha,corrected
    previous=load(previous_path)
    if previous.get('status')!='PASS' or previous.get('reward_version')!='GENERATION4_TERMINAL_REWARD_V2': raise RuntimeError('previous Reward V2 training contract differs')
    event_by_id={str(x['backup_event_id']):x for x in events}; cache={}; added=[]
    for source in records:
        for event_id in source.get('terminal_event_ids',[]):
            eid=str(event_id); event=event_by_id.get(eid)
            if event is None: raise RuntimeError('current wave terminal event authority absent: '+eid)
            fp=str(event['terminal_evaluation_fingerprint'])
            terminal=cache.setdefault(fp,load(project/'cache/mcts_portfolio_terminal_evaluations'/(fp+'.json')))
            cid=str(event['candidate_id']); hits=set(find_candidate_sequences(terminal,cid))
            if len(hits)!=1: raise RuntimeError('current wave terminal sequence is not unique: '+eid)
            provenance=reward_provenance(terminal_decision(terminal,cid))
            core={k:v for k,v in source.items() if k not in {'replay_record_id','value_target','terminal_event_ids','sample_weight'}}
            value=float(event['terminal_reward'])
            core.update({'source_replay_record_id':str(source['replay_record_id']),'terminal_event_id':eid,'historical_terminal_event_id':eid,'terminal_sequence':next(iter(hits)),'value_target':value,'reward_v2_backup_value':value,'reward_mapping_fingerprint':str(event.get('reward_mapping_fingerprint','')),'source_wave_index':wave_index,**provenance})
            added.append(core)
    if len(added)!=len(events): raise RuntimeError('current wave event-expanded inventory differs')
    rows=[{k:v for k,v in x.items() if k!='sample_weight'} for x in previous['records']]+added
    ids=[str(x['terminal_event_id']) for x in rows]
    if len(ids)!=len(set(ids)): raise RuntimeError('cumulative Reward V2 event identity duplicated')
    counts=Counter(str(x['terminal_sequence']) for x in rows); groups=len(counts)
    for row in rows: row['sample_weight']=1.0/(groups*counts[str(row['terminal_sequence'])])
    base={'contract':'generation4-terminal-event-expanded-sequence-balanced-reward-v2-training-view-v1','status':'PASS','reward_version':'GENERATION4_TERMINAL_REWARD_V2','previous_training_view_sha256':previous_sha,'appended_wave_index':wave_index,'appended_record_count':len(added),'records':rows,'record_count':len(rows),'unique_sequence_count':groups,'sample_weight_sum':sum(float(x['sample_weight']) for x in rows),'sequence_balanced':True,'historical_source_replay_mutated':False,'production_rl_training_eligible':True,'training_executed':False}
    payload=enc(base); digest=hashlib.sha256(payload).hexdigest(); dest=project/'cache/generation4_reward_v2_sequence_balanced_training_views'/(digest+'.json');put(dest,payload)
    return dest,digest,base
def select_authorities(project,wave_index):
    authorities=[]
    for p in (project/"cache/generation4_production_wave_authorities").glob("*.json"):
        if valid_ca(p):
            d=load(p)
            if d.get("contract")=="generation4-production-mixed-tier-wave-authority-v1" and len(d.get("waves",[]))==23: authorities.append((p,d))
    coverages=[]
    for p in (project/"cache/generation4_production_coverage_ledgers").glob("*.json"):
        if valid_ca(p):
            d=load(p)
            if int(d.get("next_wave_index",-1))==wave_index and "0" in d.get("replay_by_wave",{}): coverages.append((p,d))
    pairs=[(ap,a,cp,c) for ap,a in authorities for cp,c in coverages if a.get("authority_fingerprint")==c.get("authority_fingerprint")]
    if len(pairs)!=1: raise RuntimeError(f"unique Wave1 authority/coverage pair unresolved: {len(pairs)}")
    return pairs[0]
def main():
    p=argparse.ArgumentParser();p.add_argument("--project",type=Path,required=True);p.add_argument("--run-root",type=Path,required=True);p.add_argument("--result",type=Path,required=True);p.add_argument("--wave-index",type=int,required=True);a=p.parse_args();project=a.project.resolve();root=a.run_root.resolve();wave_index=int(a.wave_index)
    commit=load(root/"14_atomic_write.json");search=load(root/"01_search.json");ledger=load(Path(commit["exactly_once_ledger"]));ap,authority,cp,coverage=select_authorities(project,wave_index)
    if commit.get("status")!="PASS" or int(commit.get("wave_index",-1))!=wave_index or int(commit.get("native_backup_applied_count",-1))!=len(commit.get("output_snapshots_by_tree",{})) and int(commit.get("native_backup_applied_count",-1))<0: raise RuntimeError("Wave1 atomic commit differs")
    events=[x for x in ledger.get("events",[]) if int(x.get("first_committed_wave_index",-1))==wave_index]
    if len(events)!=int(commit.get("native_backup_applied_count",-1)): raise RuntimeError("committed event inventory differs")
    wave=authority["waves"][wave_index];tasks=wave.get("tasks",[])
    if len(tasks)!=32: raise RuntimeError("Wave1 task authority differs")
    bytree={str(x["tree_id"]):x for x in tasks};outs=commit["output_snapshots_by_tree"]
    if set(bytree)!=set(outs): raise RuntimeError("Wave1 rewarded snapshot coverage differs")
    grouped={}
    for e in events: grouped.setdefault(str(e["tree_id"]),[]).append(e)
    records=[]
    for tid in sorted(grouped):
        doc=load(outs[tid]["cache_path"]);nodes={str(x["node_id"]):x for x in doc["nodes"]};root_node=nodes[str(doc["root_node_id"])]
        children=[x for x in doc["nodes"] if str(x.get("parent_node_id",""))==str(root_node["node_id"]) and int(x.get("visits",0))>0];total=sum(int(x["visits"]) for x in children)
        if not children or total<1: raise RuntimeError("post-backup root visit policy is empty")
        policy=[]
        for node in children:
            action=node["action_from_parent"];visits=int(node["visits"]);policy.append({"position":int(action["position"]),"amino_acid":str(action["amino_acid"]),"visit_count":visits,"visit_probability":visits/total,"mean_value":float(node["value_sum"])/visits})
        policy.sort(key=lambda x:(x["position"],x["amino_acid"]));values=[float(x["terminal_reward"]) for x in grouped[tid]];task=bytree[tid]
        core={"contract":"generation4-wave-policy-value-replay-record-v1","tree_id":tid,"root_id":str(doc["root_id"]),"task_id":str(doc["task_id"]),"context_id":str(doc["context_id"]),"scaffold_id":str(task.get("scaffold_id",task["root_id"])),"root_tier":str(task.get("root_tier","")),"state_snapshot_fingerprint":doc["snapshot_fingerprint"],"policy_action_mask_semantics":"ON_DEMAND_RUNTIME_VALIDATED_STATE_ACTIONS","policy_target":policy,"policy_target_fingerprint":sha(policy),"value_target":sum(values)/len(values),"terminal_event_ids":sorted(x["backup_event_id"] for x in grouped[tid]),"rl_replay_eligible":True}
        records.append({**core,"replay_record_id":sha(core)})
    if len(records)!=int(commit.get("updated_tree_count",-1)): raise RuntimeError("Wave1 replay tree inventory differs")
    base={"contract":"generation4-wave-policy-value-replay-dataset-v1","status":"PASS","target_id":str(search.get("target_id","pdl1_generic_v1")),"wave_index":wave_index,"records":records,"rl_replay_record_count":len(records),"policy_supervision_record_count":len(records),"value_supervision_record_count":len(records),"policy_training_eligible":True,"value_training_eligible":True,"combined_policy_value_training_eligible":True,"training_executed":False};replay={**base,"dataset_fingerprint":sha(base)};rb=enc(replay);rs=hashlib.sha256(rb).hexdigest();rp=project/"cache/generation4_multi_wave_policy_value_replays"/(rs+".json");put(rp,rb)
    prior=[]
    expected=list(range(wave_index))
    observed=sorted(int(k) for k in coverage.get("replay_by_wave",{}))
    if observed!=expected: raise RuntimeError("historical replay wave sequence is not contiguous")
    for prior_wave in expected:
        prior_sha=str(coverage["replay_by_wave"][str(prior_wave)])
        prior_path=project/"cache/generation4_multi_wave_policy_value_replays"/(prior_sha+".json")
        if not valid_ca(prior_path): raise RuntimeError("historical replay authority differs")
        prior.append((prior_sha,load(prior_path)))
    pool=build_replay_pool(wave_replays=prior+[(rs,replay)]);pb=enc(pool);ps=hashlib.sha256(pb).hexdigest();pp=project/"cache/generation4_multi_wave_replay_pools"/(ps+".json");put(pp,pb)
    covered=set(map(str,coverage.get("covered_tier_b_root_ids",[])));covered.update(str(x["root_id"]) for x in tasks if str(x.get("root_tier"))=="TIER_B_UNVERIFIED_QUERYABLE")
    checkpoint=str(search.get("checkpoint_sha256",""));
    if len(checkpoint)!=64: raise RuntimeError("Wave1 checkpoint authority absent")
    training_path,training_sha,training=build_reward_v2_training_view(project,coverage,records,events,wave_index)
    history={**dict(coverage.get('reward_v2_training_view_by_wave',{})),str(wave_index):training_sha}
    c0={"contract":"generation4-production-coverage-ledger-v1","authority_fingerprint":authority["authority_fingerprint"],"coverage_epoch":int(coverage.get("coverage_epoch",0)),"next_wave_index":wave_index+1,"committed_wave_fingerprints":list(coverage.get("committed_wave_fingerprints",[]))+[wave["wave_fingerprint"]],"covered_tier_b_root_ids":sorted(covered),"rewarded_snapshot_by_tree_id":{**dict(coverage.get("rewarded_snapshot_by_tree_id",{})),**{k:v["artifact_sha256"] for k,v in outs.items()}},"checkpoint_by_wave":{**dict(coverage.get("checkpoint_by_wave",{})),str(wave_index):checkpoint},"replay_by_wave":{**dict(coverage.get("replay_by_wave",{})),str(wave_index):rs},"reward_v2_training_view_sha256":training_sha,"reward_v2_training_view_by_wave":history};cn={**c0,"ledger_fingerprint":sha(c0)};cb=enc(cn);cs=hashlib.sha256(cb).hexdigest();cpath=project/"cache/generation4_production_coverage_ledgers"/(cs+".json");put(cpath,cb)
    out={"contract":"generation4-generic-wave-replay-pool-coverage-v2","status":"PASS","wave_index":wave_index,"wave_replay":str(rp),"wave_replay_sha256":rs,"wave_replay_record_count":len(records),"replay_pool":str(pp),"replay_pool_sha256":ps,"replay_pool_source_wave_count":wave_index+1,"replay_pool_record_count":int(pool["record_count"]),"multi_wave_training_eligible":bool(pool["multi_wave_training_eligible"]),"reward_v2_training_view":str(training_path),"reward_v2_training_view_sha256":training_sha,"reward_v2_training_record_count":int(training['record_count']),"reward_v2_unique_sequence_count":int(training['unique_sequence_count']),"reward_v2_appended_record_count":int(training['appended_record_count']),"production_rl_training_eligible":True,"source_coverage_ledger":str(cp),"next_coverage_ledger":str(cpath),"next_coverage_ledger_sha256":cs,"next_wave_index":wave_index+1,"next_wave_activation_eligible":True,"training_executed":False,"next_stage":f"GENERATION4_WAVE_{wave_index + 1}_ACTIVATION"};a.result.write_text(json.dumps(out,sort_keys=True)+"\n");print(json.dumps(out,sort_keys=True))
if __name__=="__main__":main()
