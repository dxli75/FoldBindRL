"""Private transaction stage dispatch. Disabled until every adapter is supplied."""
import hashlib
import json
import os
from pathlib import Path

REQUIRED = (
 'materialize_generation4_v3_delayed_credit.py',
 'build_generation4_reward_v4_no_anchor_semantic_replay.py',
 'run_generation4_reward_v4_no_anchor_search.py',
 'build_generation4_v3_counterfactual_branch_plan.py',
 'materialize_generation4_single_iteration_dynamic_root_tensors_v4.py',
 'merge_generation4_v3_counterfactual_credit.py',
 'materialize_generation4_reward_v4_no_anchor_semantic_tensors.py',
 'build_generation4_v3_counterfactual_cumulative_training_manifest.py',
 'compile_generation4_v3_counterfactual_training_snapshot.py',
 'train_generation4_v3_counterfactual.py',
 'promote_generation4_v3_counterfactual_isolated.py',
 'advance_generation4_v3_counterfactual_parent_fallback.py',
)

def sha(path):return hashlib.sha256(path.read_bytes()).hexdigest()

def configuration():
    path=Path(__file__).with_name('transaction_routes.json')
    data=json.loads(path.read_text())
    if data.get('contract')!='PDL1_RESTART_V2_TRANSACTION_ROUTES':raise RuntimeError('Route contract differs')
    return data

def validate_runtime(project,state_path):
    config=configuration()
    if config.get('training_enabled') is not True:
        raise RuntimeError('Restart transaction installed but NOT ACTIVATED; adapters/runner incomplete')
    project=Path(project).resolve()
    run_root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    run_root.relative_to(project/'runs/pdl1_restart_v2')
    if run_root==project/'runs/pdl1_restart_v2':raise RuntimeError('Unique run directory required')
    Path(state_path).resolve().relative_to(run_root)
    for name in REQUIRED:
        route=config['routes'].get(name)
        if not route:raise RuntimeError('Required adapter missing: '+name)
        path=Path(route['path']).resolve()
        path.relative_to(project/'scripts/experimental/pdl1_restart_v2')
        if sha(path)!=route['sha256']:raise RuntimeError('Adapter changed: '+name)
    if os.environ.get('CUDA_VISIBLE_DEVICES')!='0':
        raise RuntimeError('This restart is bound to physical GPU2')

def rewrite(argv):
    args=[str(x) for x in argv]
    if len(args)<2 or Path(args[1]).name not in REQUIRED:return args
    config=configuration()
    if config.get('training_enabled') is not True:raise RuntimeError('Transaction routes not activated')
    name=Path(args[1]).name;route=config['routes'].get(name)
    if not route:raise RuntimeError('No old-script fallback for '+name)
    path=Path(route['path']).resolve()
    if sha(path)!=route['sha256']:raise RuntimeError('Adapter hash changed')
    args[1]=str(path)
    args.extend(route.get('extra_arguments',[]))
    return args
