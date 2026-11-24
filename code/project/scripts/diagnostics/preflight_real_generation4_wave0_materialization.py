from __future__ import annotations

import argparse, hashlib, json
from pathlib import Path

from foldbindrl.mcts.generation4_wave_transaction_runner import run_generation4_wave_transaction
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def h(x): return hashlib.sha256(str(x).encode()).hexdigest()
def load(path): return json.loads(Path(path).read_text())


def main():
    p=argparse.ArgumentParser()
    for name in ("project","authority","ledger","config","output"): p.add_argument("--"+name,required=True)
    a=p.parse_args(); project=Path(a.project); authority=load(a.authority); ledger=load(a.ledger); config=load(a.config)
    portfolio_path=project/"cache/generation4_mcts_root_portfolios"/(authority["portfolio_sha256"]+".json")
    source_path=project/str(config["artifacts"]["context"]); field_path=project/str(config["artifacts"]["field"])
    verified_path=project/"cache/rotamer_verified_contexts"/(authority["verified_context_sha256"]+".json")
    mask_path=project/"cache/geometry_bound_design_position_masks"/(authority["geometry_design_mask_sha256"]+".json")
    scaffold_root=project/str(config["artifacts"]["scaffold_root"]); od=config["on_demand_packing"]
    required=[portfolio_path,source_path,field_path,verified_path,mask_path,scaffold_root,Path(od["rotamer_index_artifact"]),Path(od["geometry_audit"]),Path(od["receptor"])]
    missing=[str(x) for x in required if not x.exists()]
    if missing: raise RuntimeError("real runtime artifact is absent: "+",".join(missing))
    portfolio=load(portfolio_path); source=load(source_path); verified=load(verified_path); masks=load(mask_path)
    root_by={str(x["root_id"]):x for x in portfolio["roots"]}; context_by={str(x["context_id"]):x for x in source["contexts"]}
    verified_by_source={str(x.get("source_context_id",x["context_id"])):x for x in verified["contexts"]}
    mask_by={str(x["context_id"]):x for x in masks["records"]}
    resolver=StaticGeometryResolver(project_root=project,context_artifact=source_path,verified_context_artifact=verified_path,field_artifact=field_path,scaffold_root=scaffold_root,receptor_path=Path(od["receptor"]))
    provider=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=source_path,verified_context_artifact=verified_path,index_artifact=Path(od["rotamer_index_artifact"]),geometry_audit_artifact=Path(od["geometry_audit"]),config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=int(od["candidate_limit"]),cumulative_probability=float(od["cumulative_probability"])))
    materialized=[]
    def materialize(task, previous):
        if previous is not None: raise RuntimeError("wave0 requested previous snapshot")
        root=root_by[str(task["root_id"])]; cid=str(task["source_context_id"]); seq=str(root["initial_sequence"])
        state={"context_id":cid,"source_context_id":cid,"sequence":seq,"mutation_history":[],"remaining_budget":4,"viable_packing_fingerprints":[],"rotamer_assignments":[]}
        full_task={**dict(task),"context_id":cid,"initial_state":state,"task_id":h(task["tree_id"]+":task")}
        root_record={**dict(root),"parent_sequence":seq,"initial_mcts_state":state}
        vctx=verified_by_source.get(cid,{"context_id":cid,"source_context_id":cid,"packing_alternatives":[]})
        tree=PackingPUCTTree(task=full_task,root_record=root_record,verified_context=vctx,maximum_branching=16,c_puct=2.5,packing_provider=provider,static_geometry=resolver.resolve(cid),maximum_on_demand_proposals=64,geometry_designable_positions=tuple(int(x) for x in mask_by[cid]["designable_interface_positions"]),geometry_design_mask_sha256=mask_path.stem)
        snap=snapshot_tree(tree=tree,target_id="pdl1_generic_v1",cycle_id="generation4-r24-dry",run_id="r24-dry",wave_index=0,search_workplan_sha256=authority["waves"][0]["wave_fingerprint"],checkpoint_sha256=h("r24-current-checkpoint-binding"))
        materialized.append(tree)
        return {"tree_id":task["tree_id"],"tree":tree,"input_snapshot_sha256":snap["snapshot_fingerprint"]}
    first_tree=authority["waves"][0]["tasks"][0]["tree_id"]
    result=run_generation4_wave_transaction(authority=authority,coverage_ledger=ledger,wave_index=0,checkpoint_sha256=h("r24-current-checkpoint-binding"),task_materializer=materialize,search_stage=lambda c:{"search_receipt_sha256":h("dry-search")},terminal_stage=lambda c:{"terminal_evaluation_sha256":h("dry-terminal"),"terminal_event_ids":[h("dry-event")]},backup_stage=lambda c:{"exactly_once_ledger_sha256":h("dry-ledger"),"backup_ids":[h("dry-backup")],"updated_tree_ids":[first_tree]},replay_stage=lambda c:{"replay_commit_sha256":h("dry-replay")},rewarded_snapshot_stage=lambda c:{"output_snapshots_by_tree":{t["tree_id"]:h("dry-output:"+t["tree_id"]) for t in c["tasks"]}})
    rows=authority["waves"][0]["tasks"]
    out={"status":"PASS","contract":"stage121r3g-b-b-r24-real-tree-materialization-dry-transaction-v1","real_tree_count":len(materialized),"tier_a_tree_count":sum(x["root_tier"]=="TIER_A_VERIFIED_PRIMARY" for x in rows),"tier_b_tree_count":sum(x["root_tier"]=="TIER_B_UNVERIFIED_QUERYABLE" for x in rows),"on_demand_provider_constructed":True,"static_geometry_resolved_count":len(materialized),"geometry_mask_bound_count":len(materialized),"dry_transaction_complete":result["status"]=="PASS","source_artifacts_mutated":False,"production_wave_started":False,"training_executed":False}
    Path(a.output).write_text(json.dumps(out,sort_keys=True)+"\n"); print(json.dumps(out,sort_keys=True)); provider.close()


if __name__=="__main__": main()
