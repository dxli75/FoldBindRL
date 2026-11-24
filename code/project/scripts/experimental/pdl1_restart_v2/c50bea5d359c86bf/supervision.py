"""Explicit supervision isolation for parent Policy-only samples.

Integration API, not a replacement for the complete training runner.
"""
import torch

def value_indices(rows):
    indices = []
    for i, row in enumerate(rows):
        mode = row.get('supervision_mode')
        if mode == 'POLICY_ONLY':
            if row.get('value_target') is not None or row.get('failure_stage') is not None:
                raise ValueError('Policy-only row has unexpected Value/failure labels')
            if not row.get('policy_target'):
                raise ValueError('Policy-only row has no Policy target')
            continue
        if mode not in (None, 'POLICY_AND_VALUE', 'VALUE_ONLY'):
            raise ValueError('Unknown supervision mode')
        if row.get('value_target') is None or row.get('failure_stage') is None:
            raise ValueError('Value-supervised row lacks explicit labels')
        indices.append(i)
    return indices

def masked_value_loss(output, rows, device, original_loss):
    """Call unchanged legacy objective only on genuinely labelled samples.

    Returning None for an empty subset forces callers to skip the Value branch,
    avoiding NaN times zero and accidental optimizer updates for empty supervision.
    """
    indices = value_indices(rows)
    if not indices:
        return None
    selected = torch.tensor(indices, dtype=torch.long, device=device)
    subset = {k: output[k].index_select(0, selected)
              for k in ('value', 'failure_stage_logits')}
    return original_loss(subset, [rows[i] for i in indices], device)
