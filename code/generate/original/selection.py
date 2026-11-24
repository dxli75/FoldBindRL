"""Frozen four-proposal rule; no resampling after physical rejection."""
import inspect
import math
import textwrap

def proposals(choose, logits, mask, rng):
    remaining=list(mask);out=[]
    for _ in range(min(4,sum(bool(x) for x in remaining))):
        index=choose(logits,remaining,rng)
        if index is None or not remaining[index] or index in out:
            raise ValueError('Invalid without-replacement proposal')
        out.append(index);remaining[index]=False
    return out

def winner(candidates):
    feasible=[i for i,c in enumerate(candidates) if c['decision']['feasible']]
    if not feasible:return None,False
    if any(not math.isfinite(candidates[i]['value']) for i in feasible):
        raise ValueError('Nonfinite official Value')
    best=max(candidates[i]['value'] for i in feasible)
    tied=[i for i in feasible if candidates[i]['value']==best]
    return tied[0],len(tied)>1

def audit_selection(result):
    if result.get('strategy')!='POLICY_VALUE4_GPU1_V1':
        raise ValueError('Wrong generation strategy')
    for step in result['trajectory']:
        candidates=step['proposals']
        if not 1<=len(candidates)<=4 or len({c['action_index'] for c in candidates})!=len(candidates):
            raise ValueError('Proposal inventory differs')
        selected,tie=winner(candidates)
        if step['selected_proposal_rank']!=selected or step['best_value_tied']!=tie:
            raise ValueError('Value selection mismatch')
        chosen=candidates[selected if selected is not None else 0]
        if step['request']!=chosen['request'] or step['decision']!=chosen['decision']:
            raise ValueError('Chosen transition differs')
        for rank,c in enumerate(candidates):
            if c['proposal_rank']!=rank or c['request']['current_sequence']!=step['sequence_before']:
                raise ValueError('Proposal parent differs')

def value_encoder(cls):
    # Same pinned encoder with only its search-terminal early return removed.
    # Preserve remaining_budget=0, masks, sequence, and all feature channels.
    source=textwrap.dedent(inspect.getsource(cls.encode))
    guard='if node.remaining_budget <= 0 or not bool(effective.any()):'
    if source.count(guard)!=1:raise ValueError('Terminal encoder guard drift')
    source=source.replace(guard,'if False: # Value-only terminal encoding')
    namespace=dict(cls.encode.__globals__)
    exec(compile(source,'<isolated_value_encoder>','exec'),namespace)
    encoder=cls(on_demand_mode=True)
    encoder.encode=namespace['encode'].__get__(encoder,cls)
    return encoder
