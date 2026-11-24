"""Exercise the actual trainer helper functions without loading CUDA modules."""
import ast
from pathlib import Path
from types import SimpleNamespace
import unittest
import torch
from supervision import masked_value_loss


def helpers():
    source = ast.parse(Path(__file__).with_name('train_integrated.py').read_text())
    names = {'supervised_value_loss', 'hard_nonregression'}
    selected = [n for n in source.body if isinstance(n, ast.FunctionDef) and n.name in names]
    if len(selected) != len(names): raise RuntimeError('Trainer helper boundary differs')
    scope = {'SimpleNamespace': SimpleNamespace, 'masked_value_loss': masked_value_loss,
             'value_loss': None}
    exec(compile(ast.Module(body=selected, type_ignores=[]), '<trainer-helpers>', 'exec'), scope)
    return scope


class TrainerRegressions(unittest.TestCase):
    def test_policy_only_does_not_decay_value(self):
        f = helpers()['supervised_value_loss']
        value = torch.nn.Parameter(torch.tensor([1.0]))
        policy = torch.nn.Parameter(torch.tensor([1.0]))
        optimizer = torch.optim.AdamW([value, policy], lr=.1, weight_decay=.1)
        # Existing momentum must also not move the unsupervised parameter.
        (value.square()+policy.square()).sum().backward()
        optimizer.step()
        optimizer.zero_grad(set_to_none=True)
        before = value.detach().clone()
        rows = [{'supervision_mode':'POLICY_ONLY', 'policy_target':[1]}]
        terms = f({'value':value*2}, rows, torch.device('cpu'))
        (terms.total+policy.square().sum()).backward()
        self.assertIsNone(value.grad)
        optimizer.step()
        self.assertTrue(torch.equal(value, before))

    def metrics(self, rank):
        return dict(rmse=1., failure_stage_accuracy=.8, prediction_std=.5,
                    target_std=1., spearman=rank)

    def test_zero_correlation_is_valid(self):
        self.assertTrue(helpers()['hard_nonregression'](self.metrics(0.), self.metrics(-.01)))

    def test_zero_baseline_is_not_missing(self):
        self.assertFalse(helpers()['hard_nonregression'](self.metrics(-.1), self.metrics(0.)))
