#!/usr/bin/env python3
"""Commit one production wave's terminal rewards into content-addressed tree snapshots."""
from __future__ import annotations
import argparse,hashlib,json,sys
from pathlib import Path
from typing import Any,Mapping
from foldbindrl.mcts.atomic_multi_tree_rewarded_snapshot_commit import commit_rewarded_snapshot_bundle
from foldbindrl.mcts.production_rewarded_snapshot_event_adapter import build_commit_inputs
from foldbindrl.mcts.packing_puct_tree_snapshot import restore_tree,snapshot_tree
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
from foldbindrl.mcts.persistent_on_demand_packing_cache import PersistentOnDemandPackingProvider
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

class ProductionRewardedSnapshotCLIError(RuntimeError):pass
def load(path:Path):
 p=path.resolve();doc=json.loads(p.read_text());return p,doc
def sha(path:Path)->str:
 return hashlib.sha256(path.read_bytes()).hexdigest()
def node_index(tree):
 out={};stack=[tree.root]
 while stack:
  node=stack.pop();identity=str(getattr(node,"node_id","") or getattr(node,"id",""))
  if identity:out[identity]=node
  children=getattr(node,"children",{})
  stack.extend(children.values() if isinstance(children,Mapping) else list(children or ()))
 return out
def main(argv=None)->int:
 ap=argparse.ArgumentParser(description=__doc__)
 ap.add_argument("--project-root",required=True,type=Path);ap.add_argument("--search-run",required=True,type=Path);ap.add_argument("--search-workplan",required=True,type=Path);ap.add_argument("--terminal-evaluation",required=True,type=Path);ap.add_argument("--native-backup",required=True,type=Path);ap.add_argument("--replay",required=True,type=Path)
 ap.add_argument("--packing-root-artifact",required=True,type=Path);ap.add_argument("--context-artifact",required=True,type=Path);ap.add_argument("--verified-context-artifact",required=True,type=Path);ap.add_argument("--field-artifact",required=True,type=Path);ap.add_argument("--rotamer-index-artifact",required=True,type=Path);ap.add_argument("--geometry-audit",required=True,type=Path);ap.add_argument("--scaffold-root",required=True,type=Path);ap.add_argument("--receptor",required=True,type=Path)
 ap.add_argument("--ledger",required=True,type=Path);ap.add_argument("--on-demand-candidate-limit",type=int,default=8);ap.add_argument("--on-demand-cumulative-probability",type=float,default=.95);ap.add_argument("--write",action="store_true")
 args=ap.parse_args(argv)
 try:
  project=args.project_root.resolve();search_path,search=load(args.search_run);workplan_path,workplan=load(args.search_workplan);terminal_path,terminal=load(args.terminal_evaluation);_,backup=load(args.native_backup);_,replay=load(args.replay);_,roots=load(args.packing_root_artifact);_,verified=load(args.verified_context_artifact)
  adapted=build_commit_inputs(search_run=search,terminal_evaluation=terminal,native_backup=backup,replay=replay,search_run_sha256=sha(search_path),terminal_evaluation_sha256=sha(terminal_path))
  tasks={str(x["root_id"]):x for x in workplan["tasks"]};root_rows={str(x["root_id"]):x for x in roots["roots"]};contexts={str(x["context_id"]):x for x in verified["contexts"]}
  resolver=StaticGeometryResolver(project_root=project,context_artifact=args.context_artifact,verified_context_artifact=args.verified_context_artifact,field_artifact=args.field_artifact,scaffold_root=args.scaffold_root,receptor_path=args.receptor)
  raw=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=args.context_artifact,verified_context_artifact=args.verified_context_artifact,index_artifact=args.rotamer_index_artifact,geometry_audit_artifact=args.geometry_audit,config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,cumulative_probability=args.on_demand_cumulative_probability))
  provider=PersistentOnDemandPackingProvider(raw,cache_root=project/"cache"/"on_demand_packing_decisions")
  def load_tree(row):
   location=row.get("cache_path") or row.get("path");p=Path(str(location)).resolve()
   allowed=(project/"cache"/"generation4_resumable_puct_tree_snapshots").resolve()
   if not p.is_file() or allowed not in p.parents:raise ProductionRewardedSnapshotCLIError("snapshot location is not authoritative")
   doc=json.loads(p.read_text());root_id=str(row["root_id"]);task=tasks.get(root_id);root=root_rows.get(root_id)
   if task is None or root is None:raise ProductionRewardedSnapshotCLIError("snapshot root runtime is absent")
   context_id=str(task["context_id"]);context=contexts.get(context_id)
   if context is None:raise ProductionRewardedSnapshotCLIError("snapshot context runtime is absent")
   return restore_tree(doc,task=task,root_record=root,verified_context=context,expected_search_workplan_sha256=sha(workplan_path),expected_checkpoint_sha256=str(search["checkpoint_sha256"]),packing_provider=provider,static_geometry=resolver.resolve(context_id))
  def resolve_path(tree,ids):
   index=node_index(tree);path=[]
   for identity in map(str,ids):
    if identity not in index:raise ProductionRewardedSnapshotCLIError("terminal backup node is absent from restored tree")
    path.append(index[identity])
   return path
  def make_snapshot(tree,row):
   return snapshot_tree(tree=tree,target_id=str(search["target_id"]),cycle_id=str(search["cycle_id"]),run_id=str(search["run_id"]),wave_index=int(search.get("wave_index",0)),search_workplan_sha256=sha(workplan_path),checkpoint_sha256=str(search["checkpoint_sha256"]))
  if not args.write:raise ProductionRewardedSnapshotCLIError("production rewarded snapshot commit requires --write")
  result=commit_rewarded_snapshot_bundle(input_snapshots=adapted["input_snapshots"],terminal_events=adapted["terminal_events"],ledger_path=str(args.ledger),tree_loader=load_tree,path_resolver=resolve_path,snapshotter=make_snapshot,output_root=str(project/"cache"/"generation4_resumable_puct_tree_snapshots"))
  out={"status":"PASS","contract":"production-wave-rewarded-snapshot-commit-cli-v1","adapter_receipt_sha256":adapted["adapter_receipt_sha256"],**result};print(json.dumps(out,sort_keys=True));return 0
 except (KeyError,OSError,ValueError,ProductionRewardedSnapshotCLIError) as e:print(json.dumps({"status":"FAIL","reason":str(e)},sort_keys=True));return 1
if __name__=="__main__":sys.exit(main())
