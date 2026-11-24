#!/usr/bin/env bash
set -euo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
OUT=/tmp/a_x
DRIVER="$PROJECT/scripts/diagnostics/run_r2v_r4_wave0_tier_a_gpu_search.py"
PID_FILE="$OUT/121R2V_R4_wave0_tier_a.pid"
NOHUP_LOG="$OUT/121R2V_R4_wave0_tier_a.nohup"
cd "$PROJECT"

"$PYTHON" - "$DRIVER" <<'PY'
from pathlib import Path
import sys
Path(sys.argv[1]).write_text(r'''from __future__ import annotations
import json,os,sys
from pathlib import Path
from foldbindrl.context.generalized_multi_scaffold import load_content_addressed
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder,PackingPUCTTree
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.model.active_policy_value_provider import load_production_policy_value_provider
from foldbindrl.model.packing_aware_policy_value import collate_packing_policy_value_inputs,load_real_packing_policy_value_samples
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

def main():
 project=Path(os.environ['PROJECT']);out=Path('/tmp/a_x')
 cfg=json.loads((project/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json').read_text());a=cfg['artifacts'];p=cfg['on_demand_packing']
 activation=json.loads((project/'cache/generation4_mixed_tier_wave_activations/8c099ee217fbe42395b70c801c9a39c48a16651250fcdddb826b33f30d277ca5.json').read_text())
 rows=[x for x in activation['activations'] if x['root_tier']=='TIER_A_VERIFIED_PRIMARY']
 if len(rows)!=4 or any(int(x['simulation_budget'])!=4 for x in rows):raise RuntimeError('Wave0 Tier A activation differs')
 context_path=project/a['context'];verified_path=project/a['verified_contexts'];roots_path=project/a['packing_roots'];features_path=project/a['packing_features'];field_path=project/a['field'];scaffold=project/a['scaffold_root']
 _,roots=load_content_addressed(roots_path,'packing-bound-mcts-seed-root-collection-v1');_,verified=load_content_addressed(verified_path,'rotamer-verified-mcts-context-collection-v1')
 root_by={str(x['root_id']):x for x in roots['roots']};context_by={str(x['context_id']):x for x in verified['contexts']}
 samples=load_real_packing_policy_value_samples(context_artifact=context_path,verified_context_artifact=verified_path,packing_seed_root_artifact=roots_path,packing_feature_artifact=features_path,field_artifact=field_path,scaffold_root=scaffold)
 sample_by={str(x.base.root_id):x for x in samples};wanted=[str(x['root_id']) for x in rows]
 if any(x not in root_by or x not in sample_by for x in wanted):raise RuntimeError('Tier A activation is not bound to packing roots/model inputs')
 mask_path=project/'cache/geometry_bound_design_position_masks/efa4458ee12862f26842f0b8c40e97ca56a70f3f7dae17699419465b55bc6f85.json';masks=json.loads(mask_path.read_text());mask_by={str(x['context_id']):x for x in masks['records']}
 resolver=StaticGeometryResolver(project_root=project,context_artifact=context_path,verified_context_artifact=verified_path,field_artifact=field_path,scaffold_root=scaffold,receptor_path=p['receptor'])
 packing=BBDepOnDemandPackingProvider(project_root=project,resolver=resolver,context_artifact=context_path,verified_context_artifact=verified_path,index_artifact=p['rotamer_index_artifact'],geometry_audit_artifact=p['geometry_audit'],config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,cumulative_probability=.995,maximum_active_positions=16))
 checkpoint=project/'checkpoints/mcts_policy_value/bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a.pt';model=load_production_policy_value_provider(checkpoint,device='cuda:0')
 trees=[]
 for row in rows:
  rid=str(row['root_id']);root=root_by[rid];cid=str(root['context_id']);ctx=context_by[cid];source=str(ctx['source_context_id'])
  state=root['initial_mcts_state'];task={'task_id':'generation4-wave0-'+rid,'root_id':rid,'context_id':cid,'scaffold_id':str(root['scaffold_id']),'pose_id':source,'initial_state':state,'known_root_value_target':0.0}
  trees.append(PackingPUCTTree(task=task,root_record=root,verified_context=ctx,maximum_branching=16,c_puct=2.5,packing_provider=packing,static_geometry=resolver.resolve(cid),maximum_on_demand_proposals=64,geometry_designable_positions=tuple(int(x) for x in mask_by[source]['designable_interface_positions']),geometry_design_mask_sha256=mask_path.stem))
 encoder=DynamicPackingSampleEncoder(on_demand_mode=True);initial_budget=int(roots['config']['initial_mcts_mutation_budget'])
 for _ in range(4):
  pending=[];immediate=[]
  for tree in trees:
   leaf,path=tree.select_leaf()
   if leaf.expanded and not leaf.children:
    value=leaf.cached_value if leaf.cached_value is not None else 0.0;immediate.append((tree,path,float(value)));continue
   sample=encoder.encode(initial_sample=sample_by[str(tree.task['root_id'])],parent_sequence=str(tree.root_record['parent_sequence']),context=tree.context,node=leaf,initial_budget=initial_budget)
   if sample is None:
    leaf.expanded=True;leaf.cached_value=0.0;immediate.append((tree,path,0.0))
   else:pending.append((tree,leaf,path,sample))
  for tree,path,value in immediate:tree.backup(path,value,source='INHERITED_TERMINAL_FALLBACK')
  if pending:
   batch=collate_packing_policy_value_inputs([x[3] for x in pending]);pred=model.predict(batch);policies=pred['policy_probability'].detach().cpu().numpy();values=pred['value'].detach().cpu().tolist()
   for (tree,leaf,path,sample),policy,value in zip(pending,policies,values,strict=True):
    leaf.cached_value=float(value);tree.expand(leaf,policy,inference_sample=sample,inference_value=float(value));tree.backup(path,float(value),source='NEURAL_FORWARD')
 if any(t.root.visits!=4 or t.total_leaf_backup_count!=4 for t in trees):raise RuntimeError('Tier A simulation/backup ledger differs')
 snapshots=[snapshot_tree(tree=t,target_id='pdl1_generic_v1',cycle_id='generation4',run_id='121R2V',wave_index=0,search_workplan_sha256='650f263759fef4a09df7d86afb9235f20795d6d49adf6abd21d381b0be395aae',checkpoint_sha256=checkpoint.stem) for t in trees]
 store=project/'cache/generation4_resumable_puct_tree_snapshots';store.mkdir(parents=True,exist_ok=True);paths=[]
 for s in snapshots:
  payload=json.dumps(s,sort_keys=True,separators=(',',':')).encode();dest=store/(s['snapshot_fingerprint']+'.json')
  if dest.exists() and dest.read_bytes()!=payload:raise RuntimeError('snapshot collision')
  if not dest.exists():tmp=dest.with_suffix(dest.suffix+f'.tmp.{os.getpid()}');tmp.write_bytes(payload);os.replace(tmp,dest)
  paths.append(str(dest))
 result={'status':'PASS','contract':'stage121r2v-r4-wave0-tier-a-gpu-search-v1','tier_a_tree_count':4,'simulations_per_tree':4,'total_simulation_count':16,'snapshot_count':4,'snapshot_paths':paths,'snapshot_fingerprints':[x['snapshot_fingerprint'] for x in snapshots],'root_ids':wanted,'terminal_truth_ledger_used':False,'terminal_evaluation_executed':False,'native_backup_executed':False,'replay_built':False,'model_and_checkpoint_changed':False,'training_resumed':False,'next_stage':'121R2V_R5_COMPLETE_TIER_B_BUDGET_AND_ASSEMBLE_WAVE0_RECEIPTS'}
 (out/'121R2V_R4_wave0_tier_a_gpu_search.json').write_text(json.dumps(result,sort_keys=True)+'\n');(out/'121R2V_R4_SUMMARY.txt').write_text('STAGE_121R2V_R4_STATUS=PASS\nWAVE0_TIER_A_GPU_SEARCH_COMPLETE=true\nTIER_A_TREE_COUNT=4\nSIMULATIONS_PER_TREE=4\nTOTAL_SIMULATION_COUNT=16\nTREE_SNAPSHOT_COUNT=4\nTERMINAL_TRUTH_LEDGER_USED=false\nTERMINAL_EVALUATION_EXECUTED=false\nNATIVE_BACKUP_EXECUTED=false\nREPLAY_BUILT=false\nMODEL_AND_CHECKPOINT_CHANGED=false\nTRAINING_RESUMED=false\nNEXT_STAGE=121R2V_R5_COMPLETE_TIER_B_BUDGET_AND_ASSEMBLE_WAVE0_RECEIPTS\n')
 packing.close()
if __name__=='__main__':main()
''',encoding='utf-8')
PY
"$PYTHON" -m py_compile "$DRIVER"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" CUDA_VISIBLE_DEVICES=3 "$PYTHON" "$DRIVER" >"$NOHUP_LOG" 2>&1 &
PID=$!;printf '%s\n' "$PID" >"$PID_FILE"
cat > "$OUT/121R2V_R4_LAUNCH_SUMMARY.txt" <<EOF
STAGE_121R2V_R4_LAUNCH_STATUS=PASS
BACKGROUND_WAVE0_TIER_A_GPU_SEARCH_LAUNCHED=true
PID=$PID
PID_FILE=$PID_FILE
NOHUP_LOG=$NOHUP_LOG
TIER_A_TREE_COUNT=4
SIMULATIONS_PER_TREE=4
NO_FOREIGN_PROCESS_TERMINATED=true
MODEL_AND_CHECKPOINT_CHANGED=false
TRAINING_RESUMED=false
EOF
cat "$OUT/121R2V_R4_LAUNCH_SUMMARY.txt"
