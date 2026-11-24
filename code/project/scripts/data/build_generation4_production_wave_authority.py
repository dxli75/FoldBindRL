#!/usr/bin/env python3
from __future__ import annotations
import argparse, hashlib, json, os
from pathlib import Path
from foldbindrl.mcts.generation4_production_wave_authority import (
    build_authority, canonical, initial_coverage_ledger,
)

def publish(root: Path, document):
    payload=canonical(document); digest=hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True,exist_ok=True); path=root/(digest+".json")
    if path.exists() and path.read_bytes()!=payload: raise RuntimeError("content-address collision")
    if not path.exists():
        tmp=path.with_suffix(path.suffix+f".tmp.{os.getpid()}");tmp.write_bytes(payload);os.replace(tmp,path)
    return path,digest

ap=argparse.ArgumentParser()
ap.add_argument("--project-root",required=True,type=Path)
ap.add_argument("--portfolio",required=True,type=Path)
ap.add_argument("--geometry-mask",required=True,type=Path)
ap.add_argument("--queryable-contexts",required=True,type=Path)
ap.add_argument("--verified-contexts",required=True,type=Path)
ap.add_argument("--tier-b-batch-size",type=int,default=22)
ap.add_argument("--tier-a-budget",type=int,default=12)
ap.add_argument("--tier-b-budget",type=int,default=4)
ap.add_argument("--write",action="store_true")
a=ap.parse_args()
authority=build_authority(portfolio_path=a.portfolio.resolve(),mask_path=a.geometry_mask.resolve(),queryable_path=a.queryable_contexts.resolve(),verified_path=a.verified_contexts.resolve(),tier_b_batch_size=a.tier_b_batch_size,tier_a_budget=a.tier_a_budget,tier_b_budget=a.tier_b_budget)
ledger=initial_coverage_ledger(authority)
result={"status":"PASS","contract":"stage121r3g-b-b-r21-production-authority-build-v1","wave_count":authority["wave_count"],"tier_a_root_count":10,"tier_b_root_count":502,"tier_b_batch_size":a.tier_b_batch_size,"tier_a_budget":a.tier_a_budget,"tier_b_budget":a.tier_b_budget,"legacy_41_root_runner_forbidden":True,"production_wave_started":False,"training_executed":False}
if a.write:
    apath,asha=publish(a.project_root/"cache/generation4_production_wave_authorities",authority)
    lpath,lsha=publish(a.project_root/"cache/generation4_production_coverage_ledgers",ledger)
    result.update({"authority":str(apath),"authority_sha256":asha,"coverage_ledger":str(lpath),"coverage_ledger_sha256":lsha})
print(json.dumps(result,sort_keys=True))
