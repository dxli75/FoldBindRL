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
import argparse
def main():
 q=argparse.ArgumentParser();q.add_argument("--parent",type=Path,required=True);q.add_argument("--candidate",type=Path,required=True);q.add_argument("--result",type=Path,required=True);a=q.parse_args();p=load(a.parent);c=load(a.candidate);keys=("source_root_ids","root_seed_map","search_seed","simulation_budget_by_root")
 if any(p.get(k)!=c.get(k) for k in keys):raise RuntimeError("matched validation identity differs")
 if p.get("split")!="VALIDATION" or c.get("split")!="VALIDATION" or p.get("reward_version")!=VERSION or c.get("reward_version")!=VERSION:raise RuntimeError("validation semantics differ")
 out={"contract":"generation4-reward-v4-no-anchor-matched-validation-arms-v1","status":"PASS","matched":True,"training_executed":False,"replay_written":False};a.result.write_text(json.dumps(out,sort_keys=True)+"\n");print(json.dumps(out,sort_keys=True))
if __name__=="__main__":main()
