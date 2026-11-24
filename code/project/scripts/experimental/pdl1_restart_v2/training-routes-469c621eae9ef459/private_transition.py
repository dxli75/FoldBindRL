"""Advance only a private restart pointer; recover idempotently after a crash."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

def load(p):return json.loads(p.read_text())
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def atomic(path,doc):
    path.parent.mkdir(parents=True,exist_ok=True)
    fd,tmp=tempfile.mkstemp(dir=path.parent,prefix='.transition-')
    with os.fdopen(fd,'w') as f:json.dump(doc,f,sort_keys=True);f.write('\n');f.flush();os.fsync(f.fileno())
    os.replace(tmp,path)

def decision(mode,state,old,training,gate,candidate_sha=None,metadata=None):
    if old['generation']!=state['parent_generation'] or old['checkpoint_sha256']!=state['parent_checkpoint_sha256']:
        raise ValueError('Active parent differs from transaction')
    if training.get('status')!='PASS' or training.get('training_executed') is not True:
        raise ValueError('Successful training evidence required')
    steps=[training.get(k) for k in ('stage_a_best_step','stage_b_best_step','stage_c_best_step')]
    if any(isinstance(x,bool) or not isinstance(x,int) or x<0 for x in steps):raise ValueError('Invalid selected steps')
    eligible=gate.get('promotion_preflight_eligible')
    if gate.get('status')!='PASS' or type(eligible) is not bool:raise ValueError('Invalid gate result')
    changed=any(steps)
    if mode=='promote':
        if not eligible or not changed:raise ValueError('Promotion requires eligible changed parameters')
        checks=gate.get('health_checks')
        if not checks or not all(v is True for v in checks.values()):raise ValueError('Health checks failed')
        if training.get('candidate_checkpoint_sha256')!=candidate_sha:raise ValueError('Candidate differs')
        if not metadata or metadata.get('parent_checkpoint_sha256')!=old['checkpoint_sha256']:
            raise ValueError('Candidate has another parent')
        if metadata.get('generation')!=old['generation']+1:raise ValueError('Candidate generation differs')
    elif mode=='fallback':
        if eligible and changed:raise ValueError('Eligible changed candidate cannot silently fall back')
    else:raise ValueError('Unknown transition mode')
    return changed

def main(mode):
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True)
    q.add_argument('--state',type=Path);q.add_argument('--candidate-checkpoint',type=Path)
    q.add_argument('--training-result',type=Path,required=True);q.add_argument('--gate',type=Path,required=True)
    q.add_argument('--result',type=Path,required=True);a=q.parse_args()
    project=a.project.resolve();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    root.relative_to(project/'runs/pdl1_restart_v2')
    if root==project/'runs/pdl1_restart_v2':raise ValueError('Unique run directory required')
    state_path=a.state or a.training_result.parent/'transaction.state.json'
    for path in (state_path,a.training_result,a.gate,a.result):path.resolve().relative_to(root)
    state=load(state_path);training=load(a.training_result);gate=load(a.gate)
    pointer=root/'checkpoints/CURRENT.json'
    # No pointer initialization here: only the new-run supervisor may create it.
    if not pointer.is_file():raise ValueError('Private run pointer has not been initialized')
    import fcntl
    with (pointer.parent/'transition.lock').open('a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        old=load(pointer)
        if old.get('last_iteration_id')==state['iteration_id']:
            receipt=old['last_transition_receipt']
            if receipt['mode']!=mode or receipt['training_sha256']!=sha(a.training_result) or receipt['gate_sha256']!=sha(a.gate):
                raise ValueError('Retry evidence differs')
            atomic(a.result,receipt);print(json.dumps(receipt));return
        parent=Path(state['parent_checkpoint']).resolve()
        if sha(parent)!=state['parent_checkpoint_sha256'] or Path(old['checkpoint_path']).resolve()!=parent:
            raise ValueError('Parent checkpoint bytes or path differ')
        candidate=None;meta=None
        if mode=='promote':
            if a.candidate_checkpoint is None:raise ValueError('Candidate required')
            candidate=a.candidate_checkpoint.resolve();candidate.relative_to(root)
            if sha(candidate)!=candidate.stem:raise ValueError('Candidate checksum differs')
            if Path(training['candidate_checkpoint']).resolve()!=candidate:raise ValueError('Training candidate path differs')
            meta=load(candidate.with_suffix('.json'))
        decision(mode,state,old,training,gate,candidate.stem if candidate else None,meta)
        chosen=candidate or parent
        receipt={'contract':'PDL1_RESTART_V2_PRIVATE_TRANSITION','status':'PASS','mode':mode,
                 'iteration_id':state['iteration_id'],'previous_generation':old['generation'],
                 'promotion_generation':old['generation']+1,'promotion_executed':mode=='promote',
                 'parent_checkpoint_fallback_executed':mode=='fallback','checkpoint_path':str(chosen),
                 'checkpoint_sha256':sha(chosen),'next_iteration_eligible':True,
                 'training_sha256':sha(a.training_result),'gate_sha256':sha(a.gate),
                 'shared_model_pointers_mutated':False}
        updated={**old,'generation':old['generation']+1,'checkpoint_path':str(chosen),
                 'checkpoint_sha256':receipt['checkpoint_sha256'],'last_iteration_id':state['iteration_id'],
                 'last_transition_receipt':receipt}
        atomic(pointer,updated);atomic(a.result,receipt);print(json.dumps(receipt))
