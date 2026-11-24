import importlib.util
import os
import unittest
from pathlib import Path
import torch
from supervision import masked_value_loss, value_indices

class LossIsolation(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        project = Path(os.environ['PROJECT'])
        path = project/'src/foldbindrl/training/joint_policy_value_v2_objective.py'
        spec = importlib.util.spec_from_file_location('verified_value_objective', path)
        import sys
        cls.module = importlib.util.module_from_spec(spec)
        sys.modules[spec.name] = cls.module
        spec.loader.exec_module(cls.module)

    def test_unlabelled_rows_have_zero_value_gradient(self):
        # NaN in unsupervised predictions must not contaminate the Value objective.
        pred = torch.tensor([.2, float('nan')], requires_grad=True)
        logits = torch.zeros(2, 3, requires_grad=True)
        rows = [{'value_target':.4,'failure_stage':'PASS'},
                {'supervision_mode':'POLICY_ONLY','policy_target':[{'position':0}]}]
        loss = masked_value_loss({'value':pred,'failure_stage_logits':logits}, rows,
                                 torch.device('cpu'), self.module.value_loss)
        self.assertTrue(torch.isfinite(loss.total))
        loss.total.backward()
        self.assertEqual(pred.grad[1].item(), 0)
        self.assertEqual(logits.grad[1].abs().sum().item(), 0)

    def test_all_policy_only_skips_value(self):
        rows=[{'supervision_mode':'POLICY_ONLY','policy_target':[1]}]
        self.assertIsNone(masked_value_loss({},rows,torch.device('cpu'),self.module.value_loss))

    def test_fake_value_rejected(self):
        with self.assertRaises(ValueError):
            value_indices([{'supervision_mode':'POLICY_ONLY','policy_target':[1],'value_target':0}])

    def test_legacy_loss_unchanged(self):
        rows=[{'value_target':.4,'failure_stage':'PASS'}, {'value_target':-.2,'failure_stage':'MONOMER_FAIL'}]
        output={'value':torch.tensor([.1,.2]),'failure_stage_logits':torch.zeros(2,3)}
        before=self.module.value_loss(output,rows,torch.device('cpu'))
        after=masked_value_loss(output,rows,torch.device('cpu'),self.module.value_loss)
        torch.testing.assert_close(before.total,after.total)

if __name__=='__main__':unittest.main()
