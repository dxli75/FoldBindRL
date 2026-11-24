import unittest,random
from pathlib import Path
from types import SimpleNamespace
from selection import proposals,winner,value_encoder,audit_selection

class Dummy:
    def __init__(self,**kwargs):pass
    def encode(self,node):
        effective=SimpleNamespace(any=lambda:False)
        if node.remaining_budget <= 0 or not bool(effective.any()):
            return None
        return node.remaining_budget

class Tests(unittest.TestCase):
    def test_distinct_fixed_proposals(self):
        draws=[]
        def choose(logits,mask,rng):
            result=next(i for i,x in enumerate(mask) if x);draws.append(result);return result
        self.assertEqual(proposals(choose,[0]*7,[True]*7,None),[0,1,2,3])
        self.assertEqual(len(draws),4)
    def test_small_and_empty_domain(self):
        choose=lambda l,m,r:next(i for i,x in enumerate(m) if x)
        self.assertEqual(proposals(choose,[0,0],[False,True],None),[1])
        self.assertEqual(proposals(choose,[],[],None),[])
    def test_tie_uses_proposal_order(self):
        c=[{'decision':{'feasible':True},'value':1.0} for _ in range(4)]
        self.assertEqual(winner(c),(0,True))
    def test_exclude_failed(self):
        self.assertEqual(winner([{'decision':{'feasible':False},'value':None},{'decision':{'feasible':True},'value':-.2}]),(1,False))
    def test_all_failed_ends(self):
        self.assertEqual(winner([{'decision':{'feasible':False},'value':None}]*4),(None,False))
    def test_nonfinite_fails(self):
        with self.assertRaises(ValueError):winner([{'decision':{'feasible':True},'value':float('nan')}])
    def test_terminal_budget_not_fabricated(self):
        node=SimpleNamespace(remaining_budget=0)
        self.assertIsNone(Dummy().encode(node))
        self.assertEqual(value_encoder(Dummy).encode(node),0)
        self.assertIsNone(Dummy().encode(node))
    def test_wrong_winner_rejected(self):
        cs=[{'action_index':i,'proposal_rank':i,'request':{'current_sequence':'A'},'decision':{'feasible':True},'value':float(i)} for i in range(2)]
        row={'proposals':cs,'selected_proposal_rank':0,'best_value_tied':False,'request':cs[0]['request'],'decision':cs[0]['decision'],'sequence_before':'A'}
        with self.assertRaises(ValueError):audit_selection({'strategy':'POLICY_VALUE4_GPU1_V1','trajectory':[row]})
    def test_physical_device_and_no_old_merge(self):
        root=Path(__file__).parent
        for name in ('gpu0_policy_real_smoke/run.py','gpu0_policy_formal37_monomer/run.py','gpu0_policy_formal37_complex/run.py'):
            source=(root/name).read_text()
            self.assertNotIn("CUDA_VISIBLE_DEVICES='1'",source)
            self.assertNotIn("CUDA_VISIBLE_DEVICES']='1'",source)
            self.assertNotIn("'--physical-gpu-id','1'",source)
        source=(root/'launch.py').read_text()
        self.assertNotIn("manifest['old_rewards']",source)
        self.assertIn("POLICY_VALUE4_4090_DEPLOYMENT_TEST_V1",source)

if __name__=='__main__':unittest.main()
