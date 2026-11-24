"""Private ten-round controller. Prepare never activates transaction routes."""
import argparse,hashlib,json,os,subprocess,sys,tempfile,time
from pathlib import Path
INITIAL='0792b7b44a31fb990ba470725a57382dd8f91b2a7bc0dcbd26d9484664760f91'
QUEUE='configs/training/generation4_reward_v4_no_anchor_train_queue_a4403733a4f50cf4aad2bccc9b1b72e11993672dff811aa5c2fbda4ee1ea7879.json'
REWARD='GENERATION4_STRUCTURE_ONLY_REWARD_V4_NO_ANCHOR_OBJECTIVE'
def load(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def digest(d):return hashlib.sha256(json.dumps(d,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def atomic(p,d):
    p.parent.mkdir(parents=True,exist_ok=True);fd,tmp=tempfile.mkstemp(dir=p.parent,prefix='.control-')
    with os.fdopen(fd,'w') as f:json.dump(d,f,sort_keys=True);f.write('\n');f.flush();os.fsync(f.fileno())
    os.replace(tmp,p)
def routes(project):
    t=project/'scripts/experimental/pdl1_restart_v2/transaction-f233262740d96d0d'
    c=load(t/'transaction_routes.json')
    if c.get('contract')!='PDL1_RESTART_V2_TRANSACTION_ROUTES' or any(not v for v in c['routes'].values()):raise ValueError('Routes incomplete')
    for v in c['routes'].values():
        f=Path(v['path']).resolve();f.relative_to(project/'scripts/experimental/pdl1_restart_v2')
        if sha(f)!=v['sha256']:raise ValueError('Installed route changed')
    return t,c
def initialize_state(run,pointer,ordinal):
    if type(ordinal) is not int or not 1<=ordinal<=10 or pointer['generation']!=ordinal-1:raise ValueError('Ordinal/parent generation differs')
    identity=dict(contract='PDL1_RESTART_V2_TRANSACTION_ID',run_id=run['run_id'],iteration_ordinal=ordinal,
        parent_checkpoint_sha256=pointer['checkpoint_sha256'],queue_sha256=run['queue_sha256'])
    iid=digest(identity)
    return dict(contract='generation4-v3-counterfactual-transaction-state-v1',phase='INITIALIZED',
        run_id=run['run_id'],iteration_id=iid,iteration_ordinal=ordinal,
        registry_branch='PDL1_RESTART_V2_PRIVATE',parent_generation=ordinal-1,
        parent_checkpoint=pointer['checkpoint_path'],parent_checkpoint_sha256=pointer['checkpoint_sha256'],
        reward_version=REWARD,queue=run['queue'],queue_sha256=run['queue_sha256'],queue_root_count=run['queue_root_count'],
        queue_cursor=(ordinal-1)*32,queue_window_index=ordinal-1,queue_window_count=10,queue_window_cycle=0,
        roots_reused_from_earlier_iteration=False,successful_root_target=32,simulations_per_root=12,c_puct=2.5,
        fresh_tree_each_iteration=True,delayed_reward_credit_required=True,single_policy_target_required=True,
        q_action_head='EXCLUDED',locked_test_opened=False,search_started=False,training_started=False,promotion_started=False)
def prepare(project):
    t,c=routes(project)
    if c.get('training_enabled') is not False:raise ValueError('Preparation requires disabled routes')
    cp=project/'checkpoints/mcts_policy_value'/(INITIAL+'.pt')
    if sha(cp)!=INITIAL:raise ValueError('Original checkpoint differs')
    qp=project/QUEUE;q=load(qp);rows=q['roots'][:320];ids=[r['root_id'] for r in rows]
    if len(ids)!=320 or len(set(ids))!=320:raise ValueError('320 unique source roots required')
    if q.get('contract')!='generation4-reward-v4-no-anchor-exhaustion-safe-train-root-queue-v1':raise ValueError('Queue contract differs')
    parent=project/'runs/pdl1_restart_v2';parent.mkdir(parents=True,exist_ok=True)
    root=Path(tempfile.mkdtemp(dir=parent,prefix='fresh10-'));root.resolve().relative_to(parent.resolve())
    run=dict(contract='PDL1_RESTART_V2_RUN_MANIFEST',run_id=root.name,iteration_count=10,
        queue=str(qp),queue_sha256=sha(qp),queue_root_count=len(q['roots']),
        collection_windows=[ids[i:i+32] for i in range(0,320,32)],initial_checkpoint=str(cp),
        initial_checkpoint_sha256=INITIAL,physical_gpu_id=0,simulations_per_root=12,
        route_fingerprint=digest(c['routes']),router_sha256=sha(t/'transaction_router.py'),
        transaction_sha256=sha(t/'full_transaction_private.py'))
    atomic(root/'RUN.json',run)
    pointer=dict(contract='PDL1_RESTART_V2_PRIVATE_POINTER',generation=0,checkpoint_path=str(cp),checkpoint_sha256=INITIAL)
    atomic(root/'checkpoints/CURRENT.json',pointer)
    state=initialize_state(run,pointer,1);atomic(root/'round01/transaction.state.json',state)
    atomic(root/'PROGRESS.json',dict(status='PREPARED_NOT_STARTED',training_started=False,iteration_count=10))
    return dict(status='PASS',scope='TEN_ROUND_PRIVATE_RUN_PREPARED',run_root=str(root),initial_state=str(root/'round01/transaction.state.json'),
        training_started=False,search_started=False,gpu_used=False,shared_pointers_changed=False,
        end_to_end_verified=False,activation_required=True)
def execute(project,root,python):
    import fcntl
    allowed=project/'runs/pdl1_restart_v2';root.relative_to(allowed)
    if root==allowed:raise ValueError('Private run child required')
    with (root/'supervisor.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        run=load(root/'RUN.json');t,c=routes(project)
        if c.get('training_enabled') is not True:raise ValueError('NOT ACTIVATED: full-chain acceptance required')
        if digest(c['routes'])!=run['route_fingerprint'] or sha(t/'transaction_router.py')!=run['router_sha256'] or sha(t/'full_transaction_private.py')!=run['transaction_sha256']:
            raise ValueError('Runtime changed since preparation')
        if sha(Path(run['queue']))!=run['queue_sha256']:raise ValueError('Queue changed')
        env={**os.environ,'PYTHONPATH':str(project/'src'),'CUDA_VISIBLE_DEVICES':'0','PDL1_RESTART_V2_RUN_ROOT':str(root)}
        for ordinal in range(1,11):
            folder=root/f'round{ordinal:02d}';sp=folder/'transaction.state.json';rp=folder/'full_transaction.complete.json'
            pointer=load(root/'checkpoints/CURRENT.json')
            if rp.exists():
                complete=load(rp);state=load(sp)
                if complete.get('status')!='PASS' or not complete.get('next_iteration_eligible') or complete['iteration_id']!=state['iteration_id'] or pointer['generation']<ordinal:
                    raise ValueError('Completion/pointer mismatch')
                continue
            if not sp.exists():atomic(sp,initialize_state(run,pointer,ordinal))
            state=load(sp)
            if state['run_id']!=run['run_id'] or state['iteration_ordinal']!=ordinal:raise ValueError('State mismatch')
            if pointer['generation'] not in (ordinal-1,ordinal):raise ValueError('Unexpected pointer generation')
            if pointer['generation']==ordinal and pointer.get('last_iteration_id')!=state['iteration_id']:raise ValueError('Foreign transition')
            if sha(Path(state['parent_checkpoint']))!=state['parent_checkpoint_sha256']:raise ValueError('Parent checkpoint changed')
            atomic(root/'PROGRESS.json',dict(status='RUNNING',ordinal=ordinal,state=str(sp)))
            subprocess.run([str(python),str(t/'full_transaction_private.py'),'--project',str(project),'--python',str(python),
                '--state',str(sp),'--physical-gpu-id','0','--result',str(rp)],env=env,check=True)
            done=load(rp);pointer=load(root/'checkpoints/CURRENT.json')
            if done.get('status')!='PASS' or not done.get('next_iteration_eligible') or pointer['generation']!=ordinal or pointer.get('last_iteration_id')!=state['iteration_id']:
                raise ValueError('Round did not complete a private transition')
        atomic(root/'PROGRESS.json',dict(status='PASS',completed_iterations=10))
def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True);q.add_argument('--prepare',action='store_true')
    q.add_argument('--run-root',type=Path);q.add_argument('--python',type=Path,default=Path(sys.executable));a=q.parse_args();p=a.project.resolve()
    if a.prepare:print(json.dumps(prepare(p)))
    elif a.run_root:execute(p,a.run_root.resolve(),a.python.resolve())
    else:q.error('--prepare or --run-root required')
if __name__=='__main__':main()
