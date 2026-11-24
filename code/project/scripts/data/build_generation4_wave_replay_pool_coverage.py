#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, os, tempfile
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
def select_authorities(project):
    authorities=[]
    for p in (project/"cache/generation4_production_wave_authorities").glob("*.json"):
        if valid_ca(p):
            d=load(p)
            if d.get("contract")=="generation4-production-mixed-tier-wave-authority-v1" and len(d.get("waves",[]))==23: authorities.append((p,d))
    coverages=[]
    for p in (project/"cache/generation4_production_coverage_ledgers").glob("*.json"):
        if valid_ca(p):
            d=load(p)
            if int(d.get("next_wave_index",-1))==1 and "0" in d.get("replay_by_wave",{}): coverages.append((p,d))
    pairs=[(ap,a,cp,c) for ap,a in authorities for cp,c in coverages if a.get("authority_fingerprint")==c.get("authority_fingerprint")]
    if len(pairs)!=1: raise RuntimeError(f"unique Wave1 authority/coverage pair unresolved: {len(pairs)}")
    return pairs[0]
def main():
    p=argparse.ArgumentParser();p.add_argument("--project",type=Path,required=True);p.add_argument("--run-root",type=Path,required=True);p.add_argument("--result",type=Path,required=True);a=p.parse_args();project=a.project.resolve();root=a.run_root.resolve()
    commit=load(root/"14_atomic_write.json");search=load(root/"01_search.json");ledger=load(Path(commit["exactly_once_ledger"]));ap,authority,cp,coverage=select_authorities(project)
    if commit.get("status")!="PASS" or int(commit.get("wave_index",-1))!=1 or int(commit.get("native_backup_applied_count",-1))!=37: raise RuntimeError("Wave1 atomic commit differs")
    events=[x for x in ledger.get("events",[]) if int(x.get("first_committed_wave_index",-1))==1]
    if len(events)!=37: raise RuntimeError("Wave1 committed event inventory differs")
    wave=authority["waves"][1];tasks=wave.get("tasks",[])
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
    base={"contract":"generation4-wave-policy-value-replay-dataset-v1","status":"PASS","target_id":str(search.get("target_id","pdl1_generic_v1")),"wave_index":1,"records":records,"rl_replay_record_count":len(records),"policy_supervision_record_count":len(records),"value_supervision_record_count":len(records),"policy_training_eligible":True,"value_training_eligible":True,"combined_policy_value_training_eligible":True,"training_executed":False};replay={**base,"dataset_fingerprint":sha(base)};rb=enc(replay);rs=hashlib.sha256(rb).hexdigest();rp=project/"cache/generation4_multi_wave_policy_value_replays"/(rs+".json");put(rp,rb)
    old_sha=str(coverage["replay_by_wave"]["0"]);old_path=project/"cache/generation4_multi_wave_policy_value_replays"/(old_sha+".json")
    if not valid_ca(old_path): raise RuntimeError("Wave0 replay authority differs")
    pool=build_replay_pool(wave_replays=[(old_sha,load(old_path)),(rs,replay)]);pb=enc(pool);ps=hashlib.sha256(pb).hexdigest();pp=project/"cache/generation4_multi_wave_replay_pools"/(ps+".json");put(pp,pb)
    covered=set(map(str,coverage.get("covered_tier_b_root_ids",[])));covered.update(str(x["root_id"]) for x in tasks if str(x.get("root_tier"))=="TIER_B_UNVERIFIED_QUERYABLE")
    checkpoint=str(search.get("checkpoint_sha256",""));
    if len(checkpoint)!=64: raise RuntimeError("Wave1 checkpoint authority absent")
    c0={"contract":"generation4-production-coverage-ledger-v1","authority_fingerprint":authority["authority_fingerprint"],"coverage_epoch":int(coverage.get("coverage_epoch",0)),"next_wave_index":2,"committed_wave_fingerprints":list(coverage.get("committed_wave_fingerprints",[]))+[wave["wave_fingerprint"]],"covered_tier_b_root_ids":sorted(covered),"rewarded_snapshot_by_tree_id":{**dict(coverage.get("rewarded_snapshot_by_tree_id",{})),**{k:v["artifact_sha256"] for k,v in outs.items()}},"checkpoint_by_wave":{**dict(coverage.get("checkpoint_by_wave",{})),"1":checkpoint},"replay_by_wave":{**dict(coverage.get("replay_by_wave",{})),"1":rs}};cn={**c0,"ledger_fingerprint":sha(c0)};cb=enc(cn);cs=hashlib.sha256(cb).hexdigest();cpath=project/"cache/generation4_production_coverage_ledgers"/(cs+".json");put(cpath,cb)
    out={"contract":"stage-r49-wave1-replay-pool-coverage-v1","status":"PASS","wave_index":1,"wave_replay":str(rp),"wave_replay_sha256":rs,"wave_replay_record_count":len(records),"replay_pool":str(pp),"replay_pool_sha256":ps,"replay_pool_source_wave_count":2,"replay_pool_record_count":int(pool["record_count"]),"multi_wave_training_eligible":bool(pool["multi_wave_training_eligible"]),"source_coverage_ledger":str(cp),"next_coverage_ledger":str(cpath),"next_coverage_ledger_sha256":cs,"next_wave_index":2,"wave2_activation_eligible":True,"training_executed":False,"next_stage":"R50_INTEGRATE_DYNAMIC_FULL_WAVE_AND_LAUNCH_WAVE2"};a.result.write_text(json.dumps(out,sort_keys=True)+"\n");print(json.dumps(out,sort_keys=True))
if __name__=="__main__":main()
