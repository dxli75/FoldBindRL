"""Policy-only categorical draw. Input is the full flattened effective legal domain."""
import hashlib
import math
import random

def paired_seed(root_id, attempt):
    if type(attempt) is not int or not 0 <= attempt < 8:
        raise ValueError('Attempt outside frozen budget')
    return int.from_bytes(hashlib.sha256(('PDL1_POLICY64_V1|'+root_id+'|'+str(attempt)).encode()).digest()[:8], 'big')

def choose(logits, legal, rng, temperature=1.0):
    if len(logits) != len(legal) or not logits:
        raise ValueError('Invalid action domain')
    if any(type(x) is not bool for x in legal):
        raise ValueError('Explicit Boolean effective legal mask required')
    if not math.isfinite(temperature) or temperature <= 0:
        raise ValueError('Invalid temperature')
    indices=[i for i,ok in enumerate(legal) if ok]
    if not indices:
        return None
    values=[float(logits[i])/temperature for i in indices]
    if not all(math.isfinite(x) for x in values):
        raise ValueError('Nonfinite legal logit')
    maximum=max(values)
    weights=[math.exp(x-maximum) for x in values]
    total=math.fsum(weights)
    draw=rng.random()*total
    cumulative=0.0
    for i,w in zip(indices,weights):
        cumulative+=w
        if draw < cumulative:return i
    return indices[-1]
