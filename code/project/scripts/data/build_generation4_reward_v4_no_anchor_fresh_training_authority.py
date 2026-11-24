#!/usr/bin/env python3
import hashlib,json,os,tempfile
from pathlib import Path
VERSION="GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE"
def canonical(x):return (json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode()
def digest(x):return hashlib.sha256(canonical(x)).hexdigest()
def load(p):return json.loads(Path(p).read_text())
def atomic(p,b):
 p=Path(p);p.parent.mkdir(parents=True,exist_ok=True);fd,t=tempfile.mkstemp(dir=p.parent,prefix=p.name+".tmp.");os.close(fd);Path(t).write_bytes(b);os.replace(t,p)
def put(root,doc):
 b=canonical(doc);h=hashlib.sha256(b).hexdigest();p=Path(root)/(h+".json")
 if p.exists() and p.read_bytes()!=b:raise RuntimeError("content collision")
 if not p.exists():atomic(p,b)
 return p,h
import argparse,collections
def main():
 q=argparse.ArgumentParser();q.add_argument("--project",type=Path,required=True);q.add_argument("--cycle-id",required=True);q.add_argument("--ledger",type=Path,required=True);q.add_argument("--result",type=Path,required=True);a=q.parse_args();d=load(a.ledger)
 if d.get("reward_version")!=VERSION:raise RuntimeError("ledger version differs")
 groups=collections.defaultdict(list)
 for x in d.get("events",[]):
  if x.get("split")!="TRAIN":raise RuntimeError("non-TRAIN event entered authority")
  key=(str(x["root_id"]),str(x["state_snapshot_fingerprint"]),str(x.get("current_sequence","")),int(x["remaining_budget"]),str(x["context_id"]))
  groups[key].append(x)
 rows=[]
 for key,m in sorted(groups.items()):
  r=dict(m[0]);r["value_target"]=sum(float(x["value_target"]) for x in m)/len(m);r["value_target_event_count"]=len(m);r["terminal_event_ids"]=sorted(str(x["terminal_event_id"]) for x in m);rows.append(r)
 doc={"contract":"generation4-reward-v4-no-anchor-fresh-training-authority-v1","status":"PASS","cycle_id":a.cycle_id,"completed_cycle_wave_index":0,"reward_version":VERSION,"legacy_replay_used":False,"records":rows,"record_count":len(rows)};p,h=put(a.project/"cache/generation4_reward_v4_no_anchor_fresh_training_authorities",doc);out={"status":"PASS","training_authority":str(p),"training_authority_sha256":h,"record_count":len(rows)};a.result.write_text(json.dumps(out,sort_keys=True)+"\n");print(json.dumps(out,sort_keys=True))
if __name__=="__main__":main()
