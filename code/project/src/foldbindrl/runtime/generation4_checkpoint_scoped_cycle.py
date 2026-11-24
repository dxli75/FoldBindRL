from __future__ import annotations
import hashlib, json
from pathlib import Path

CONTRACT="generation4-new-checkpoint-cycle-wave0-authority-v1"
def load(path): return json.loads(Path(path).read_text())
def sha(path): return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def validate(authority_path: Path, checkpoint_path: Path):
    a=load(authority_path)
    if a.get('contract')!=CONTRACT or a.get('status')!='PASS': raise RuntimeError('cycle authority differs')
    if sha(authority_path)!=authority_path.stem: raise RuntimeError('cycle authority content address differs')
    if sha(checkpoint_path)!=a.get('checkpoint_sha256'): raise RuntimeError('cycle checkpoint differs')
    tasks=a.get('tasks',[])
    if len(tasks)!=32 or len({x['root_id'] for x in tasks})!=32 or len({x['tree_id'] for x in tasks})!=32: raise RuntimeError('fresh tree identity differs')
    inherited=[x for x in tasks if x.get('activation_mode')=='INITIALIZE_TREE_FROM_LINEAGE_SEED']
    fresh=[x for x in tasks if x.get('activation_mode')=='INITIALIZE_FRESH_TREE']
    if len(inherited)!=10 or len(fresh)!=22: raise RuntimeError('cycle tier cardinality differs')
    if any(x.get('previous_rewarded_snapshot_required') or x.get('old_tree_statistics_inherited') for x in tasks): raise RuntimeError('old tree restore forbidden at cycle Wave0')
    if any(not x.get('initial_sequence') or not x.get('source_lineage') for x in inherited): raise RuntimeError('inherited seed lineage incomplete')
    return a

def run_root(project: Path, cycle_id: str, cycle_wave_index: int):
    if cycle_wave_index < 0: raise ValueError('negative cycle wave index')
    return project/'runs/generation4_checkpoint_scoped_cycles'/cycle_id/f'wave{cycle_wave_index:04d}'

def bootstrap_coverage(authority_path: Path, authority: dict):
    return {'contract':'generation4-checkpoint-scoped-cycle-coverage-v1','status':'PASS','cycle_id':authority['cycle_id'],
      'cycle_wave_index':0,'next_cycle_wave_index':0,'checkpoint_sha256':authority['checkpoint_sha256'],
      'authority_sha256':authority_path.stem,'replay_by_cycle_wave':{},'rewarded_snapshot_by_tree_id':{},
      'historical_replay_namespace':'PRESERVED_READ_ONLY','old_tree_restore_allowed':False}
