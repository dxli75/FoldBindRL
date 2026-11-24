import copy
import unittest
from fresh_replay_contract import assemble, HELDOUT
from search_input_capture import digest

def fragment(ordinal=1):
    entries=[]
    for i,sid in enumerate(('train-scaffold',HELDOUT[0])):
        sample={'base':{'root_id':str(i),'scaffold_id':sid,'encoded':{'input_fingerprint':'x','values':[i]}},'packing_features_current':True}
        row={'training_sample_id':str(ordinal)+'-'+str(i),'root_id':str(i),'scaffold_id':sid,
             'supervision_mode':'POLICY_ONLY','counterfactual_credit_applied':True,
             'policy_target':[{'position':0,'amino_acid_index':1,'visit_probability':1.,'reward_advantage':.2}]}
        entries.append({'row':row,'sample':sample,'sample_sha256':digest(sample)})
    f={'contract':'PDL1_RESTART_V2_FRESH_FRAGMENT','run_id':'new-run','iteration_ordinal':ordinal,
       'collection_root_ids':[str(ordinal)+'r'+str(i) for i in range(32)],'records':entries}
    return seal(f)

def seal(f):
    f['artifact_sha256']=digest({k:v for k,v in f.items() if k!='artifact_sha256'});return f

class Replay(unittest.TestCase):
    def test_labels_retained(self):
        rows,_,train,val=assemble('new-run',[fragment()])
        self.assertEqual(len(rows),2);self.assertEqual(len(train),1);self.assertEqual(len(val),1)
        self.assertEqual(rows[0]['policy_target'][0]['reward_advantage'],.2)
    def test_old_run_refused(self):
        with self.assertRaises(ValueError):assemble('other',[fragment()])
    def test_missing_round_refused(self):
        with self.assertRaises(ValueError):assemble('new-run',[fragment(2)])
    def test_reused_roots_refused(self):
        f=fragment(2);f['collection_root_ids']=fragment()['collection_root_ids']
        with self.assertRaises(ValueError):assemble('new-run',[fragment(),seal(f)])
    def test_fake_value_refused(self):
        f=fragment();f['records'][0]['row']['value_target']=.3
        with self.assertRaises(ValueError):assemble('new-run',[seal(f)])
    def test_conflicting_credit_refused(self):
        f=fragment(2);f['records'][0]['row']['policy_target'][0]['reward_advantage']=.4
        with self.assertRaises(ValueError):assemble('new-run',[fragment(),seal(f)])
    def test_corruption_refused(self):
        f=fragment();f['records'][0]['row']['scaffold_id']='changed'
        with self.assertRaises(ValueError):assemble('new-run',[f])
