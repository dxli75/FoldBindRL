"""Authority-bound loader for isolated V3-only cumulative manifests."""
import importlib.util,json,math,sys
from pathlib import Path
from foldbindrl.model.packing_aware_policy_value import collate_packing_policy_value_inputs
def module(path,name):
 spec=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(spec);sys.modules[name]=m;spec.loader.exec_module(m);return m
def load(path):return json.loads(Path(path).read_text())
def _nonzero_advantage(value):
 if value is None:return False
 if isinstance(value,(int,float)):return math.isfinite(float(value)) and abs(float(value))>1e-12
 if isinstance(value,dict):
  candidate=value.get('reward_advantage',value.get('advantage'))
  return _nonzero_advantage(candidate)
 if isinstance(value,(list,tuple)):return any(_nonzero_advantage(x) for x in value)
 raise RuntimeError('unsupported reward-aware Policy advantage schema '+type(value).__name__)
def prepare(manifest_path,_authority_path):
 manifest=load(manifest_path)
 if manifest.get('contract')!='generation4-v3-only-cumulative-delayed-credit-manifest-v1' or manifest.get('v2_replay_count')!=0 or manifest.get('legacy_replay_count')!=0:raise RuntimeError('V3-only cumulative manifest boundary differs')
 project=Path(manifest['project']);base=module(project/'scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py','r193r1_base');rows=[];samples={};digests={};conflicts={};authorities=[]
 for pair in manifest['pairs']:
  if pair.get('provenance')!='ISOLATED_V3_ONLY':raise RuntimeError('non-V3 replay provenance')
  dataset,authority,part_samples,part_digests,part_conflicts=base.prepare(Path(pair['dataset']),Path(pair['tensor_authority']));rows.extend(dataset['records']);overlap=set(samples)&set(part_samples)
  for key in overlap:
   if digests[key]!=part_digests[key]:raise RuntimeError('duplicate tensor digest differs')
  samples.update(part_samples);digests.update(part_digests);conflicts.update(part_conflicts);authorities.append(authority)
 return {'contract':'generation4-v3-only-cumulative-dataset-view-v1','records':rows},{'authorities':authorities},samples,digests,conflicts
def collapse_model_input_equivalence(rows,samples,digests):
 project=Path('/public/ldx/x_proj/FoldBindRL_next');base=module(project/'scripts/data/train_generation4_reward_v4_no_anchor_tensor_support_v1.py','r193r1_collapse');groups={}
 for row in rows:groups.setdefault(digests[str(row['training_sample_id'])],[]).append(row)
 collapsed,collapsed_samples=base.collapse_model_input_equivalence(rows,samples,digests);by_id={str(x['training_sample_id']):x for x in collapsed}
 for digest,members in groups.items():
  informative=[x for x in members if x.get('reward_aware_policy_informative') or _nonzero_advantage(x.get('reward_aware_policy_advantage'))]
  if informative and digest in by_id:
   chosen=informative[0]
   for key in ('policy_target','policy_source_selection','policy_supervision','reward_aware_policy_advantage','reward_aware_policy_supervision','reward_aware_probability_source_preserved','reward_aware_source_parent_node_id','reward_aware_policy_informative'):
    if key in chosen:by_id[digest][key]=chosen[key]
 return collapsed,collapsed_samples
