#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, math, os, re, shutil, tempfile
from pathlib import Path

def canonical(x): return json.dumps(x, sort_keys=True, separators=(",", ":")).encode()
def digest(x): return hashlib.sha256(canonical(x)).hexdigest()
def load(p): return json.loads(Path(p).read_text())
def artifact(result):
    row=load(result); p=Path(row["cache_path"])
    if row.get("status")!="PASS" or not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest()!=p.stem: raise RuntimeError("content-addressed result differs")
    return p,load(p)
def snapshot(row):
    if isinstance(row.get("snapshot"),dict): return dict(row["snapshot"])
    if isinstance(row.get("nodes"),list): return dict(row)
    p=Path(str(row.get("cache_path") or row.get("path") or ""))
    if p.is_file(): return load(p)
    raise RuntimeError("snapshot authority absent")
def path_to_root(node_id,nodes):
    out=[];seen=set();cur=node_id
    while cur:
        if cur in seen or cur not in nodes: raise RuntimeError("snapshot ancestry incomplete")
        seen.add(cur);out.append(cur);parent=nodes[cur].get("parent_node_id");cur="" if parent is None else str(parent)
    out.reverse();return out
def event_id(cycle_id,cycle_wave_index,tree,node,candidate,terminal_sha,mapping_sha,repair_attempt_id=""):
    payload={"cycle_id":cycle_id,"cycle_wave_index":cycle_wave_index,"tree_id":tree,"node_id":node,"candidate_id":candidate,"terminal_evaluation_fingerprint":terminal_sha,"reward_mapping_fingerprint":mapping_sha}
    if repair_attempt_id: payload["repair_attempt_id"]=repair_attempt_id
    return digest(payload)
def mapping_fingerprint(doc):
    return str(doc.get("reward_mapping_fingerprint") or doc.get("terminal_metric_mapping_fingerprint") or digest({"contract":doc.get("contract"),"target_id":doc.get("target_id"),"terminal_metric_mapping_status":doc.get("terminal_metric_mapping_status"),"mapping":doc.get("terminal_metric_mapping") or doc.get("reward_mapping")}))
def fsync_write(path,payload):
    with path.open("wb") as f:f.write(payload);f.flush();os.fsync(f.fileno())

def main():
    q=argparse.ArgumentParser();q.add_argument("--project",type=Path,required=True);q.add_argument("--run-root",type=Path,required=True);q.add_argument("--preflight",type=Path,required=True);q.add_argument("--result",type=Path,required=True);q.add_argument("--wave-index",type=int,required=True);q.add_argument("--cycle-id",required=True);q.add_argument("--cycle-wave-index",type=int,required=True);a=q.parse_args()
    project=a.project.resolve();root=a.run_root.resolve();wave=int(a.wave_index);pre=load(a.preflight);search=load(root/"01_search.json");tp,terminal=artifact(root/"12_terminal_reward.json");fp,fanout=artifact(root/"13_reward_fanout.json")
    repair_attempt_id=os.environ.get("CYCLE_REPAIR_ATTEMPT_ID","").strip()
    if repair_attempt_id and not re.fullmatch(r"[A-Za-z0-9._-]+",repair_attempt_id): raise RuntimeError("invalid repair attempt identity")
    if pre.get("status")!="PASS" or pre.get("atomic_write_eligible") is not True or pre.get("terminal_evaluation_sha256")!=tp.stem or pre.get("fanout_plan_sha256")!=fp.stem: raise RuntimeError("R48 preflight authority differs")
    if int(search.get("cycle_wave_index",-1))!=a.cycle_wave_index or str(search.get("cycle_id"))!=a.cycle_id: raise RuntimeError("search cycle identity differs")
    rows=search.get("tree_snapshots",[]);records=fanout.get("records",[]);decisions={str(x["candidate_id"]):x for x in terminal.get("decisions",[])}
    if not rows or len(records)!=len(fanout.get("records",[])) or len(decisions)!=int(terminal.get("candidate_count",-1)): raise RuntimeError("dynamic write inventory differs")
    trees={};source_fp={}
    for row in rows:
        doc=snapshot(row);tid=str(doc.get("tree_id") or row.get("tree_id") or "")
        if not tid or tid in trees: raise RuntimeError("tree identity absent or duplicated")
        trees[tid]=doc;source_fp[tid]=str(doc.get("snapshot_fingerprint",""))
    mapping_sha=mapping_fingerprint(terminal);events=[]
    for row in records:
        tid,nid,cid=str(row.get("tree_id","")),str(row.get("node_id","")),str(row.get("candidate_id",""));decision=decisions.get(cid)
        if tid not in trees or decision is None: raise RuntimeError("fanout identity unresolved")
        reward=row.get("backup_value",decision.get("backup_value"))
        if not isinstance(reward,(int,float)): reward=2.0*float(row.get("terminal_reward",decision["terminal_reward"]))-1.0
        reward=float(reward)
        if not math.isfinite(reward) or not -1.0<=reward<=1.0: raise RuntimeError("backup value outside [-1,1]")
        eid=event_id(a.cycle_id,a.cycle_wave_index,tid,nid,cid,tp.stem,mapping_sha,repair_attempt_id);event={"backup_event_id":eid,"cycle_id":a.cycle_id,"cycle_wave_index":a.cycle_wave_index,"tree_id":tid,"node_id":nid,"candidate_id":cid,"terminal_evaluation_fingerprint":tp.stem,"reward_mapping_fingerprint":mapping_sha,"terminal_reward":reward,"first_committed_wave_index":wave,"request_id":str(row.get("request_id",""))}
        if repair_attempt_id: event["repair_attempt_id"]=repair_attempt_id
        events.append(event)
    if len({x["backup_event_id"] for x in events})!=len(records): raise RuntimeError("exactly-once event inventory differs")
    ledger_path=project/"cache/generation4_checkpoint_scoped_cycle_terminal_backup_ledgers"/(a.cycle_id+".json");ledger_path.parent.mkdir(parents=True,exist_ok=True);old=load(ledger_path) if ledger_path.is_file() else {"contract":"generation4-checkpoint-scoped-cycle-exactly-once-ledger-v1","status":"PASS","cycle_id":a.cycle_id,"events":[],"applied_event_ids":[]}
    old_events=list(old.get("events",[]));old_ids={str(x["backup_event_id"]) for x in old_events}
    commit_dir=project/"cache/generation4_wave_rewarded_snapshot_commits";commit_dir.mkdir(parents=True,exist_ok=True)
    pointer_name=(f"cycle_{a.cycle_id}_attempt_{repair_attempt_id}_wave{a.cycle_wave_index}.json" if repair_attempt_id else f"cycle_{a.cycle_id}_wave{a.cycle_wave_index}.json")
    pointer=commit_dir/pointer_name;same_scope=[x for x in old_events if int(x.get("cycle_wave_index",-1))==a.cycle_wave_index and str(x.get("repair_attempt_id",""))==repair_attempt_id];expected_ids={x["backup_event_id"] for x in events}
    if same_scope:
        if {str(x.get("backup_event_id")) for x in same_scope}!=expected_ids: raise RuntimeError("existing scoped wave events conflict with requested commit")
        if not pointer.is_file(): raise RuntimeError("scoped wave events exist without commit pointer")
        prior=load(pointer)
        if prior.get("status")!="PASS" or prior.get("cycle_id")!=a.cycle_id or int(prior.get("cycle_wave_index",-1))!=a.cycle_wave_index or int(prior.get("terminal_event_count",-1))!=len(events) or prior.get("terminal_evaluation_sha256")!=tp.stem or prior.get("fanout_plan_sha256")!=fp.stem or str(prior.get("repair_attempt_id",""))!=repair_attempt_id: raise RuntimeError("scoped commit pointer identity mismatch")
        a.result.write_text(json.dumps(prior,sort_keys=True)+"\n");(root/"reward_backup_replay.complete.json").write_text(json.dumps({"status":"PASS","atomic_write":str(a.result),"next_stage":prior["next_stage"]},sort_keys=True)+"\n");print(json.dumps(prior,sort_keys=True));return
    if old_ids.intersection(expected_ids): raise RuntimeError("existing ledger event identity collision")
    applied={};lengths=[]
    for event in events:
        tree=trees[event["tree_id"]];nodes={str(x.get("node_id","")):x for x in tree.get("nodes",[])};chain=path_to_root(event["node_id"],nodes);lengths.append(len(chain))
        for nid in chain:
            node=nodes[nid];node["visits"]=int(node.get("visits",0))+1;node["value_sum"]=float(node.get("value_sum",0.0))+event["terminal_reward"];node.pop("node_record_fingerprint",None);node["node_record_fingerprint"]=digest(node)
        counters=tree.get("counters");
        if not isinstance(counters,dict): raise RuntimeError("tree backup counters absent")
        counters["total_leaf_backup_count"]=int(counters.get("total_leaf_backup_count",0))+1;counters["native_terminal_backup_count"]=int(counters.get("native_terminal_backup_count",0))+1
        ids=set(map(str,tree.get("applied_terminal_event_ids",[])))
        if event["backup_event_id"] in ids: raise RuntimeError("input tree already contains wave event")
        ids.add(event["backup_event_id"]);tree["applied_terminal_event_ids"]=sorted(ids);applied.setdefault(event["tree_id"],[]).append(event["backup_event_id"])
    snapshot_root=project/"cache/generation4_resumable_puct_tree_snapshots";payloads={};outputs={}
    for tid,tree in trees.items():
        if tid in applied: tree.pop("snapshot_fingerprint",None);tree["snapshot_fingerprint"]=digest(tree)
        payload=canonical(tree);sha=hashlib.sha256(payload).hexdigest();payloads[sha]=payload;outputs[tid]={"snapshot_fingerprint":tree.get("snapshot_fingerprint",source_fp[tid]),"artifact_sha256":sha,"cache_path":str(snapshot_root/(sha+".json")),"terminal_event_count":len(applied.get(tid,[])),"changed":tid in applied}
    ledger={**old,"events":sorted(old_events+events,key=lambda x:x["backup_event_id"]),"applied_event_ids":sorted(old_ids|{x["backup_event_id"] for x in events})};ledger.pop("ledger_fingerprint",None);ledger["ledger_fingerprint"]=digest(ledger)
    core={"contract":"generation4-checkpoint-scoped-cycle-exactly-once-rewarded-snapshot-commit-v1","status":"PASS","cycle_id":a.cycle_id,"cycle_wave_index":a.cycle_wave_index,"wave_index":wave,"terminal_evaluation_sha256":tp.stem,"fanout_plan_sha256":fp.stem,"input_tree_count":len(rows),"updated_tree_count":len(applied),"unchanged_tree_count":len(rows)-len(applied),"terminal_event_count":len(events),"native_backup_applied_count":len(events),"duplicate_backup_skipped_count":0,"existing_event_count_before_commit":len(old_events),"final_event_count":len(old_events)+len(events),"full_ancestry_reconstructed":True,"minimum_backup_path_length":min(lengths),"maximum_backup_path_length":max(lengths),"exactly_once_ledger":str(ledger_path),"exactly_once_ledger_sha256":hashlib.sha256(canonical(ledger)).hexdigest(),"output_snapshots_by_tree":outputs,"rewarded_snapshot_count":len(rows),"next_stage":"GENERIC_WAVE_REPLAY_POOL_AND_COVERAGE"}
    if repair_attempt_id: core["repair_attempt_id"]=repair_attempt_id
    result={**core,"commit_sha256":digest(core)}
    snapshot_root.mkdir(parents=True,exist_ok=True);work=Path(tempfile.mkdtemp(prefix="r73-attempt-wave.",dir=str(commit_dir.parent)))
    try:
        for sha,payload in payloads.items():
            target=snapshot_root/(sha+".json")
            if target.exists() and target.read_bytes()!=payload: raise RuntimeError("rewarded snapshot collision")
            if not target.exists(): staged=work/(sha+".json");fsync_write(staged,payload);os.replace(staged,target)
        sl=work/"ledger.json";sc=work/"commit.json";fsync_write(sl,canonical(ledger));fsync_write(sc,canonical(result));os.replace(sl,ledger_path);os.replace(sc,pointer)
        a.result.write_text(json.dumps(result,sort_keys=True)+"\n");(root/"reward_backup_replay.complete.json").write_text(json.dumps({"status":"PASS","atomic_write":str(a.result),"next_stage":result["next_stage"]},sort_keys=True)+"\n");print(json.dumps(result,sort_keys=True))
    finally: shutil.rmtree(work,ignore_errors=True)
if __name__=="__main__": main()
