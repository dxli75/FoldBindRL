#!/usr/bin/env python3
import argparse, hashlib, json
from pathlib import Path
from foldbindrl.runtime.generation4_checkpoint_scoped_cycle import validate,run_root,bootstrap_coverage

def canon(x): return (json.dumps(x,sort_keys=True,separators=(",",":"))+"\n").encode()
def main():
    p=argparse.ArgumentParser(); p.add_argument('--project',type=Path,required=True); p.add_argument('--authority',type=Path,required=True); p.add_argument('--checkpoint',type=Path,required=True); p.add_argument('--cycle-wave-index',type=int,default=0); p.add_argument('--preflight-only',action='store_true'); a=p.parse_args()
    project=a.project.resolve(); authority=validate(a.authority,a.checkpoint)
    if a.cycle_wave_index!=0: raise RuntimeError('R73_R5 binds Cycle Wave0 only')
    root=run_root(project,authority['cycle_id'],a.cycle_wave_index)
    coverage=bootstrap_coverage(a.authority,authority); cb=canon(coverage); ch=hashlib.sha256(cb).hexdigest()
    result={'contract':'generation4-checkpoint-scoped-cycle-control-plane-preflight-v1','status':'PASS','cycle_id':authority['cycle_id'],
      'cycle_wave_index':0,'run_root':str(root),'bootstrap_coverage_sha256':ch,'task_count':32,
      'fresh_tree_restore_forbidden':True,'lineage_required':True,'search_bound':False,'terminal_transaction_bound':False,
      'write_transaction_bound':False,'launch_eligible':False,'execution_started':False}
    print(json.dumps(result,sort_keys=True))
if __name__=='__main__': main()
