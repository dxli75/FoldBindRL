from __future__ import annotations
import hashlib,json
from pathlib import Path
from foldbindrl.runtime.generation4_strict_cycle_frontier import classify_snapshot

def canonical(x):return (json.dumps(x,sort_keys=True,separators=(',',':'))+'\n').encode()
def digest(x):return hashlib.sha256(canonical(x)).hexdigest()
def load(p):return json.loads(Path(p).read_text())
def put(root,doc):
 b=canonical(doc);h=hashlib.sha256(b).hexdigest();root.mkdir(parents=True,exist_ok=True);p=root/(h+'.json')
 if p.exists() and p.read_bytes()!=b:raise RuntimeError('content collision')
 p.write_bytes(b);return p,h
def _snapshot_sha(value):return str(value.get('artifact_sha256')) if isinstance(value,dict) else str(value)
def _source_root(task):return str(task.get('source_root_id') or task.get('source_lineage',{}).get('old_root_id') or task.get('root_id'))
def _dynamic_candidates(snapshot,old):
 initial=str(old.get('initial_sequence') or old.get('seed_sequence') or '')
 rows=[]
 for node in snapshot.get('nodes',[]):
  sequence=str(node.get('sequence') or '')
  visits=int(node.get('visits',0));history=list(node.get('mutation_history') or [])
  if visits<1 or not history or not sequence or sequence==initial:continue
  mean=float(node.get('value_sum',0.0))/visits
  rows.append((mean,len(history),visits,str(node['node_id']),sequence))
 rows.sort(reverse=True)
 return rows

def advance(project:Path,*,previous_authority:Path,previous_atomic_result:Path,next_cycle_wave_index:int):
 authority=load(previous_authority);atomic=load(previous_atomic_result);cycle_id=str(authority['cycle_id']);previous=int(authority.get('cycle_wave_index',0))
 if next_cycle_wave_index!=previous+1 or next_cycle_wave_index not in range(1,5):raise RuntimeError('next Cycle Wave index differs')
 if atomic.get('status')!='PASS' or str(atomic.get('cycle_id'))!=cycle_id or int(atomic.get('cycle_wave_index',-1))!=previous:raise RuntimeError('previous atomic result differs')
 raw=dict(atomic.get('output_snapshots_by_tree',{}));snapshots={str(k):_snapshot_sha(v) for k,v in raw.items()};old_by={str(x['tree_id']):x for x in authority['tasks']}
 if set(snapshots)!=set(old_by):raise RuntimeError('complete rewarded snapshot mapping unresolved')
 prod=load(authority['source_production_authority']);portfolio=load(project/'cache/generation4_mcts_root_portfolios'/(str(prod['portfolio_sha256'])+'.json'))
 used=set(str(x) for x in authority.get('cycle_used_source_root_ids',()))
 if not used:used={_source_root(x) for x in authority['tasks']}
 available={}
 for root in portfolio['roots']:
  rid=str(root['root_id']);tier=str(root.get('root_tier',root.get('tier')))
  if rid not in used:available.setdefault(tier,[]).append(root)
 for values in available.values():values.sort(key=lambda x:str(x['root_id']))
 classified={}
 for tree_id in sorted(old_by):
  old=old_by[tree_id];snap=snapshots[tree_id];path=project/'cache/generation4_resumable_puct_tree_snapshots'/(snap+'.json')
  if not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest()!=snap:raise RuntimeError('rewarded snapshot content identity differs')
  document=load(path);decision=classify_snapshot(document);classified[tree_id]=(document,decision,_dynamic_candidates(document,old))
 # Trees without a usable mutated descendant consume the finite static pool first.
 # This reserves dynamic continuation for trees where it is actually auditable.
 order=sorted(old_by,key=lambda tid:(str(old_by[tid]['root_tier']),bool(classified[tid][2]),tid))
 tasks=[];frontier=[];replacement=[];restored=[];retry=[];dynamic_count=0;static_count=0
 for tree_id in order:
  old=old_by[tree_id];snap=snapshots[tree_id];document,decision,dynamic=classified[tree_id];status=str(decision['tree_frontier_status']);frontier.append({'tree_id':tree_id,'snapshot_sha256':snap,'status':status,'dynamic_seed_candidate_count':len(dynamic)})
  if status=='BLOCKED':raise RuntimeError('tree frontier classification blocked')
  if status!='EXHAUSTED':
   row=dict(old);row['previous_rewarded_snapshot_required']=True;row['activation_mode']='RESTORE_TREE_FROM_PREVIOUS_CYCLE_WAVE';row['source_cycle_wave_index']=previous;tasks.append(row);restored.append(tree_id)
   if status=='RETRY_REQUIRED':row['frontier_probe_required']=True;retry.append(tree_id)
   continue
  tier=str(old['root_tier']);pool=available.get(tier,[]);origin='STATIC_UNUSED_SAME_TIER_ROOT'
  if pool:
   fresh=pool.pop(0);source_root_id=str(fresh['root_id']);source_context_id=str(fresh['source_context_id']);initial_sequence=str(fresh['initial_sequence']);seed_lineage={};static_count+=1
  else:
   if not dynamic:raise RuntimeError('same-tier static pool exhausted and no auditable mutated descendant: '+tier+':'+tree_id)
   mean,depth,visits,source_node_id,initial_sequence=dynamic[0];source_context_id=str(old.get('source_context_id') or old.get('context_id'));source_root_id=digest({'contract':'generation4-dynamic-rewarded-descendant-root-v1','cycle_id':cycle_id,'source_cycle_wave_index':previous,'source_tree_id':tree_id,'source_node_id':source_node_id,'source_snapshot_sha256':snap,'sequence':initial_sequence});origin='DYNAMIC_REWARDED_DESCENDANT_SAME_TREE';dynamic_count+=1
   seed_lineage={'dynamic_seed_source_tree_id':tree_id,'dynamic_seed_source_node_id':source_node_id,'dynamic_seed_source_snapshot_sha256':snap,'dynamic_seed_sequence_sha256':hashlib.sha256(initial_sequence.encode()).hexdigest(),'dynamic_seed_mean_value':mean,'dynamic_seed_visits':visits,'dynamic_seed_mutation_depth':depth,'ancestral_source_root_id':_source_root(old),'ancestral_initial_sequence':str(old.get('initial_sequence') or '')}
  used.add(source_root_id)
  identity={'contract':'generation4-cycle-frontier-replacement-v2','cycle_id':cycle_id,'wave_index':next_cycle_wave_index,'replaced_tree_id':tree_id,'replaced_snapshot_sha256':snap,'source_root_id':source_root_id,'seed_origin':origin}
  lineage={**identity,'reason':'FRONTIER_EXHAUSTED','replaced_root_id':str(old['root_id']),'replaced_source_root_id':_source_root(old),**seed_lineage}
  row=dict(old);row.update({'tree_id':digest({**identity,'kind':'tree'}),'root_id':digest({**identity,'kind':'root'}),'source_root_id':source_root_id,'source_context_id':source_context_id,'initial_sequence':initial_sequence,'root_tier':tier,'activation_mode':'INITIALIZE_TREE_FROM_FRESH_ROOT','previous_rewarded_snapshot_required':False,'source_cycle_wave_index':previous,'replacement_lineage':lineage})
  row.pop('frontier_probe_required',None);tasks.append(row);replacement.append({'old_tree_id':tree_id,'new_tree_id':row['tree_id'],'old_root_id':str(old['root_id']),'new_root_id':row['root_id'],'source_root_id':source_root_id,'root_tier':tier,'snapshot_sha256':snap,'seed_origin':origin,'replacement_lineage':lineage})
 out={'contract':'generation4-checkpoint-scoped-cycle-wave-authority-v2','status':'PASS','cycle_id':cycle_id,'cycle_wave_index':next_cycle_wave_index,'active_checkpoint_sha256':authority.get('active_checkpoint_sha256',authority.get('checkpoint_sha256')),'source_production_authority':authority['source_production_authority'],'source_lineage_authority':authority.get('source_lineage_authority'),'tasks':tasks,'task_count':len(tasks),'fresh_tree_count':len(replacement),'static_fresh_tree_count':static_count,'dynamic_descendant_fresh_tree_count':dynamic_count,'restored_tree_count':len(restored),'retry_tree_count':len(retry),'frontier_decisions':frontier,'tree_replacements':replacement,'cycle_used_source_root_ids':sorted(used),'same_tier_replacement_required':True,'dynamic_same_tree_descendant_replenishment':True,'old_cross_cycle_tree_statistics_inherited':False}
 if len(tasks)!=32 or len({str(x['tree_id']) for x in tasks})!=32 or len({str(x['root_id']) for x in tasks})!=32:raise RuntimeError('mixed Cycle Wave task identity differs')
 ap,ah=put(project/'cache/generation4_cycle_wave_authorities',out);rewarded={tree_id:snapshots[tree_id] for tree_id in restored};ledger={'contract':'generation4-checkpoint-scoped-cycle-search-bootstrap-ledger-v2','status':'PASS','cycle_id':cycle_id,'completed_cycle_wave_index':previous,'next_cycle_wave_index':next_cycle_wave_index,'checkpoint_sha256':out['active_checkpoint_sha256'],'rewarded_snapshot_by_tree_id':rewarded,'restored_tree_ids':sorted(restored),'fresh_tree_ids':sorted(x['new_tree_id'] for x in replacement),'replacement_lineage':replacement};ledger['ledger_fingerprint']=digest(ledger);lp,lh=put(project/'cache/generation4_checkpoint_scoped_cycle_search_ledgers',ledger)
 return {'status':'PASS','cycle_id':cycle_id,'cycle_wave_index':next_cycle_wave_index,'authority':str(ap),'authority_sha256':ah,'search_ledger':str(lp),'search_ledger_sha256':lh,'task_count':len(tasks),'restored_tree_count':len(restored),'fresh_tree_count':len(replacement),'retry_tree_count':len(retry),'replacement_count':len(replacement)}
