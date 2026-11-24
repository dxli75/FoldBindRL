import importlib.util,tempfile,unittest
from pathlib import Path
spec=importlib.util.spec_from_file_location('controller',Path(__file__).with_name('start.py'));c=importlib.util.module_from_spec(spec);spec.loader.exec_module(c)
class Tests(unittest.TestCase):
    def test_stage_commit(self):
        with tempfile.TemporaryDirectory() as d:
            c.WORK=Path(d);p=c.WORK/'monomer';p.mkdir();c.write(p/'report.json',{'status':'PASS'})
            self.assertFalse(c.verified('monomer'));c.commit('monomer');self.assertTrue(c.verified('monomer'))
            c.write(p/'report.json',{'status':'CHANGED'})
            with self.assertRaises(ValueError):c.verified('monomer')
    def test_empty_commit_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            c.WORK=Path(d)
            with self.assertRaises(ValueError):c.commit('missing')
    def test_budget(self):
        keys={(r,m,i) for r in range(37) for m in c.MODELS for i in range(8,64)}
        self.assertEqual(len(keys),6216);self.assertFalse(any(i<8 for _,_,i in keys))
    def test_seed_extension(self):
        for root in ('a','b'):
            values=[int.from_bytes(c.hashlib.sha256(('PDL1_POLICY64_V1|'+root+'|'+str(i)).encode()).digest()[:8],'big') for i in range(64)]
            self.assertEqual(len(set(values)),64);self.assertFalse(set(values[:8])&set(values[8:]))
    def test_atomic_json(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'x.json';c.write(p,{'v':1});self.assertEqual(c.load(p),{'v':1});self.assertFalse(p.with_suffix('.json.tmp').exists())
if __name__=='__main__':unittest.main()

