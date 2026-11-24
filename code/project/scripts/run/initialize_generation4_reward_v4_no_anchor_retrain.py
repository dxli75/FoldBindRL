#!/usr/bin/env python3
import argparse,hashlib,json,os
from pathlib import Path
def canonical(v):return (json.dumps(v,sort_keys=True,separators=(",",":"))+"\n").encode()
def main():
 p=argparse.ArgumentParser();p.add_argument("--project",type=Path,required=True);p.add_argument("--protocol",type=Path,required=True);p.add_argument("--result",type=Path,required=True);a=p.parse_args();project=a.project.resolve();protocol=json.loads(a.protocol.read_text())
 if protocol.get("contract")!="generation4-reward-v4-no-anchor-fresh-retrain-protocol-v1":raise RuntimeError("protocol contract differs")
 expected=protocol.pop("protocol_sha256");actual=hashlib.sha256(canonical(protocol)).hexdigest();protocol["protocol_sha256"]=expected
 if actual!=expected:raise RuntimeError("protocol content address differs")
 root=project/"runs/generation4_reward_v4_no_anchor_retraining";root.mkdir(parents=True,exist_ok=True)
 state={"contract":"generation4-reward-v4-no-anchor-retrain-state-v1","status":"INITIALIZED","reward_version":protocol["reward_version"],"parent_generation":0,"parent_checkpoint_sha256":protocol["fresh_generation0_checkpoint_sha256"],"legacy_replay_allowed":False,"anchor_contributes_to_reward":False,"root_panel_resolved":False,"split_manifest_resolved":False,"collection_started":False,"training_started":False,"validation_started":False,"test_opened":False,"promotion_completed":False}
 payload=canonical(state);h=hashlib.sha256(payload).hexdigest();path=root/(h+".json")
 if not path.exists():
  tmp=path.with_suffix(".json.tmp."+str(os.getpid()));tmp.write_bytes(payload);os.replace(tmp,path)
 out={"contract":"generation4-reward-v4-no-anchor-retrain-initialization-v1","status":"PASS","state":str(path),"state_sha256":h,"search_executed":False,"training_executed":False,"promotion_executed":False,"next_stage":"RESOLVE_SCAFFOLD_DISJOINT_ROOT_PANEL_AND_FIXED_BUDGET"};a.result.write_text(json.dumps(out,sort_keys=True)+"\n");print(json.dumps(out,sort_keys=True))
if __name__=="__main__":main()
