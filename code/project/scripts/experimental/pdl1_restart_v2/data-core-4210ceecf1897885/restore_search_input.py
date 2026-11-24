"""Recreate the exact captured sample, including array dtype and shape."""
from search_input_capture import digest

def restore(record):
    import numpy as np
    from foldbindrl.model.policy_value_input import PolicyValueInput
    from foldbindrl.model.policy_value_batch import PolicyValueSample
    from foldbindrl.model.packing_aware_policy_value import PackingAwarePolicyValueSample
    payload = record['sample']
    if digest(payload) != record['sample_sha256']:
        raise ValueError('Captured sample checksum differs')
    def decode(v):
        if isinstance(v, dict):
            if set(v) == {'dtype', 'shape', 'values'}:
                dtype = np.dtype(v['dtype'])
                if dtype.kind not in 'biuf':
                    raise ValueError('Unsupported array dtype')
                a = np.asarray(v['values'], dtype=dtype)
                if list(a.shape) != v['shape'] or not np.isfinite(a).all():
                    raise ValueError('Array shape or finite-value check failed')
                return a
            return {k: decode(x) for k, x in v.items()}
        if isinstance(v, list): return [decode(x) for x in v]
        return v
    data = decode(payload)
    base = data.pop('base')
    encoded = PolicyValueInput(**base.pop('encoded'))
    return PackingAwarePolicyValueSample(base=PolicyValueSample(encoded=encoded, **base), **data)
