"""Local integrity tests only; fixtures never represent model predictions."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import launch

class ResumeTests(unittest.TestCase):
    def test_committed_output_corruption_stops_reuse(self):
        with tempfile.TemporaryDirectory() as t:
            r=Path(t)
            launch.write(r/'generation/attempts.json',[])
            launch.commit(r,'generation')
            self.assertTrue(launch.verify_stage(r,'generation'))
            launch.write(r/'generation/attempts.json',[{'fixture':'changed'}])
            with self.assertRaisesRegex(RuntimeError,'Stage output changed'):
                launch.verify_stage(r,'generation')

    def test_uncommitted_stage_is_not_reused(self):
        with tempfile.TemporaryDirectory() as t:
            r=Path(t);launch.write(r/'generation/attempts.json',[])
            self.assertFalse(launch.verify_stage(r,'generation'))

    def test_scope_change_stops_before_input_or_gpu_access(self):
        with tempfile.TemporaryDirectory() as t:
            r=Path(t);launch.write(r/'RUN.json',{'attempt_indices':[8]})
            launch.write(r/'run_binding.json',{'sha256':launch.sha(r/'RUN.json')})
            launch.write(r/'RUN.json',{'attempt_indices':[9]})
            with patch.object(launch,'package_check'), self.assertRaisesRegex(RuntimeError,'binding changed'):
                launch.check_run(r)

if __name__=='__main__':unittest.main()
