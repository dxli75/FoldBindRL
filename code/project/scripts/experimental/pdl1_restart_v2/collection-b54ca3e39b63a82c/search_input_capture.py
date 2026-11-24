"""Capture exact inference inputs; never reconstruct a parent from sequence edits.

This component is not a search launcher. The isolated runner must persist the
ledger alongside its search result and verify it before compiling parent rows.
"""
import copy
import dataclasses
import hashlib
import json


def normalize(value):
    if dataclasses.is_dataclass(value):
        return {f.name: normalize(getattr(value, f.name))
                for f in dataclasses.fields(value)}
    if isinstance(value, dict):
        return {str(k): normalize(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [normalize(v) for v in value]
    if hasattr(value, 'dtype') and hasattr(value, 'shape'):
        if value.dtype.kind not in 'biuf':
            raise ValueError('Unsupported inference array dtype')
        return {'dtype': str(value.dtype), 'shape': list(value.shape),
                'values': value.tolist()}
    if value is None or isinstance(value, (str, bool, int, float)):
        return value
    raise TypeError('Unsupported inference input type: '+type(value).__name__)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True,
        separators=(',', ':'), allow_nan=False).encode()).hexdigest()


class InputLedger:
    def __init__(self, run_id, checkpoint_sha256):
        if not run_id or len(checkpoint_sha256) != 64:
            raise ValueError('Run/checkpoint binding required')
        self.run_id = run_id
        self.checkpoint_sha256 = checkpoint_sha256
        self.records = {}

    def capture(self, task_id, node_id, sample):
        if sample is None:
            return
        payload = normalize(sample)
        base = payload['base']
        identity = {'task_id': str(task_id), 'root_id': str(base['root_id']),
                    'node_id': str(node_id)}
        key = digest(identity)
        record = {**identity, 'sample': payload, 'sample_sha256': digest(payload)}
        previous = self.records.get(key)
        if previous is not None and previous != record:
            raise ValueError('Same search state produced conflicting inputs')
        self.records[key] = record

    def bind(self, evidence):
        key = digest({k: str(evidence[k]) for k in ('task_id', 'root_id', 'node_id')})
        record = self.records[key]
        sample = record['sample']
        if digest(sample) != record['sample_sha256']:
            raise ValueError('Captured input content differs')
        for field, actual in (
            ('input_fingerprint', sample['base']['encoded']['input_fingerprint']),
            ('packing_feature_fingerprint', sample['packing_feature_fingerprint']),
            ('policy_action_view_fingerprint', sample['policy_action_view_fingerprint']),
        ):
            if evidence[field] != actual:
                raise ValueError('Captured input identity differs: '+field)
        return copy.deepcopy(record)

    def document(self):
        body = {'contract': 'PDL1_RESTART_V2_EXACT_SEARCH_INPUTS',
                'run_id': self.run_id, 'checkpoint_sha256': self.checkpoint_sha256,
                'records': [self.records[k] for k in sorted(self.records)]}
        return {**body, 'artifact_sha256': digest(body)}
