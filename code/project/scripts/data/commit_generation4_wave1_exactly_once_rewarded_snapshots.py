#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, math, os, shutil, tempfile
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
def event_id(tree,node,candidate,terminal_sha,mapping_sha):
    return digest({"tree_id":tree,"node_id":node,"candidate_id":candidate,"terminal_evaluation_fingerprint":terminal_sha,"reward_mapping_fingerprint":mapping_sha})
def mapping_fingerprint(doc):
    return str(doc.get("reward_mapping_fingerprint") or doc.get("terminal_metric_mapping_fingerprint") or digest({"contract":doc.get("contract"),"target_id":doc.get("target_id"),"terminal_metric_mapping_status":doc.get("terminal_metric_mapping_status"),"mapping":doc.get("terminal_metric_mapping") or doc.get("reward_mapping")}))
def fsync_write(path,payload):
    with path.open("wb") as f:f.write(payload);f.flush();os.fsync(f.fileno())

def main():
    q=argparse.ArgumentParser();q.add_argument("--project",type=Path,required=True);q.add_argument("--run-root",type=Path,required=True);q.add_argument("--preflight",type=Path,required=True);q.add_argument("--result",type=Path,required=True);a=q.parse_args()
    project=a.project.resolve();root=a.run_root.resolve();pre=load(a.preflight);search=load(root/"01_search.json");tp,terminal=artifact(root/"12_terminal_reward.json");fp,fanout=artifact(root/"13_reward_fanout.json")
    if pre.get("status")!="PASS" or pre.get("atomic_write_eligible") is not True or pre.get("terminal_evaluation_sha256")!=tp.stem or pre.get("fanout_plan_sha256")!=fp.stem: raise RuntimeError("R48 preflight authority differs")
    if int(search.get("wave_index",-1))!=1: raise RuntimeError("Wave1 search identity differs")
    rows=search.get("tree_snapshots",[]);records=fanout.get("records",[]);decisions={str(x["candidate_id"]):x for x in terminal.get("decisions",[])}
    if len(rows)!=32 or len(records)!=37 or len(decisions)!=31: raise RuntimeError("Wave1 frozen dynamic inventory differs")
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
        eid=event_id(tid,nid,cid,tp.stem,mapping_sha);events.append({"backup_event_id":eid,"tree_id":tid,"node_id":nid,"candidate_id":cid,"terminal_evaluation_fingerprint":tp.stem,"reward_mapping_fingerprint":mapping_sha,"terminal_reward":reward,"first_committed_wave_index":1,"request_id":str(row.get("request_id",""))})
    if len({x["backup_event_id"] for x in events})!=37: raise RuntimeError("Wave1 exactly-once event inventory differs")
    ledger_path=project/"cache/generation4_multi_wave_terminal_backup_ledgers/production_generation4.json";old=load(ledger_path)
    old_events=list(old.get("events",[]));old_ids={str(x["backup_event_id"]) for x in old_events}
    if len(old_events)!=47 or old_ids.intersection(x["backup_event_id"] for x in events): raise RuntimeError("existing ledger cannot accept Wave1 events")
    applied={};lengths=[]
    for event in events:
        tree=trees[event["tree_id"]];nodes={str(x.get("node_id","")):x for x in tree.get("nodes",[])};chain=path_to_root(event["node_id"],nodes);lengths.append(len(chain))
        for nid in chain:
            node=nodes[nid];node["visits"]=int(node.get("visits",0))+1;node["value_sum"]=float(node.get("value_sum",0.0))+event["terminal_reward"];node.pop("node_record_fingerprint",None);node["node_record_fingerprint"]=digest(node)
        counters=tree.get("counters");
        if not isinstance(counters,dict): raise RuntimeError("tree backup counters absent")
        counters["total_leaf_backup_count"]=int(counters.get("total_leaf_backup_count",0))+1;counters["native_terminal_backup_count"]=int(counters.get("native_terminal_backup_count",0))+1
        ids=set(map(str,tree.get("applied_terminal_event_ids",[])))
        if event["backup_event_id"] in ids: raise RuntimeError("input tree already contains Wave1 event")
        ids.add(event["backup_event_id"]);tree["applied_terminal_event_ids"]=sorted(ids);applied.setdefault(event["tree_id"],[]).append(event["backup_event_id"])
    snapshot_root=project/"cache/generation4_resumable_puct_tree_snapshots";payloads={};outputs={}
    for tid,tree in trees.items():
        if tid in applied: tree.pop("snapshot_fingerprint",None);tree["snapshot_fingerprint"]=digest(tree)
        payload=canonical(tree);sha=hashlib.sha256(payload).hexdigest();payloads[sha]=payload;outputs[tid]={"snapshot_fingerprint":tree.get("snapshot_fingerprint",source_fp[tid]),"artifact_sha256":sha,"cache_path":str(snapshot_root/(sha+".json")),"terminal_event_count":len(applied.get(tid,[])),"changed":tid in applied}
    ledger={**old,"events":sorted(old_events+events,key=lambda x:x["backup_event_id"]),"applied_event_ids":sorted(old_ids|{x["backup_event_id"] for x in events})};ledger.pop("ledger_fingerprint",None);ledger["ledger_fingerprint"]=digest(ledger)
    core={"contract":"stage-r48-r1-wave1-exactly-once-rewarded-snapshot-commit-v1","status":"PASS","wave_index":1,"terminal_evaluation_sha256":tp.stem,"fanout_plan_sha256":fp.stem,"input_tree_count":32,"updated_tree_count":len(applied),"unchanged_tree_count":32-len(applied),"terminal_event_count":37,"native_backup_applied_count":37,"duplicate_backup_skipped_count":0,"existing_event_count_before_commit":47,"final_event_count":84,"full_ancestry_reconstructed":True,"minimum_backup_path_length":min(lengths),"maximum_backup_path_length":max(lengths),"exactly_once_ledger":str(ledger_path),"exactly_once_ledger_sha256":hashlib.sha256(canonical(ledger)).hexdigest(),"output_snapshots_by_tree":outputs,"rewarded_snapshot_count":32,"next_stage":"R49_BUILD_WAVE1_REPLAY_POOL_AND_COVERAGE"};result={**core,"commit_sha256":digest(core)}
    commit_dir=project/"cache/generation4_wave_rewarded_snapshot_commits";pointer=commit_dir/"production_wave1.json";snapshot_root.mkdir(parents=True,exist_ok=True);commit_dir.mkdir(parents=True,exist_ok=True);work=Path(tempfile.mkdtemp(prefix="r48-wave1.",dir=str(commit_dir.parent)))
    try:
        for sha,payload in payloads.items():
            target=snapshot_root/(sha+".json")
            if target.exists() and target.read_bytes()!=payload: raise RuntimeError("rewarded snapshot collision")
            if not target.exists(): staged=work/(sha+".json");fsync_write(staged,payload);os.replace(staged,target)
        sl=work/"ledger.json";sc=work/"commit.json";fsync_write(sl,canonical(ledger));fsync_write(sc,canonical(result));os.replace(sl,ledger_path);os.replace(sc,pointer)
        a.result.write_text(json.dumps(result,sort_keys=True)+"\n");(root/"reward_backup_replay.complete.json").write_text(json.dumps({"status":"PASS","atomic_write":str(a.result),"next_stage":result["next_stage"]},sort_keys=True)+"\n");print(json.dumps(result,sort_keys=True))
    finally: shutil.rmtree(work,ignore_errors=True)
if __name__=="__main__": main()
