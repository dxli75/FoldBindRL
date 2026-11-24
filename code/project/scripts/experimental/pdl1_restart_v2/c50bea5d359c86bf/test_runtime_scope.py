import tempfile
import unittest
from pathlib import Path
from runtime_scope import validate_scope

class Scope(unittest.TestCase):
    def test_private_run(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d);r=p/'runs/pdl1_restart_v2/run-1'
            self.assertEqual(validate_scope(p,r,[r/'progress.json']),r.resolve())

    def test_shared_cache_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d);r=p/'runs/pdl1_restart_v2/run-1'
            with self.assertRaises(ValueError):validate_scope(p,r,[p/'cache/output.pt'])

    def test_broad_run_root_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)
            with self.assertRaises(ValueError):validate_scope(p,p/'runs/pdl1_restart_v2',[])

    def test_parent_escape_rejected(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d);r=p/'runs/pdl1_restart_v2/run-1'
            with self.assertRaises(ValueError):validate_scope(p,r,[r/'../other/out.json'])
