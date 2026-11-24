"""CLI-compatible entry for the private exact-input search."""
import os
from pathlib import Path
import runpy

if __name__=='__main__':
    root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    if os.environ.get('CUDA_VISIBLE_DEVICES')!='0':
        raise RuntimeError('GPU2 restart binding required')
    os.environ['PDL1_RESTART_V2_CAPTURE_WORK']=str(root)
    runpy.run_path(str(Path(__file__).with_name('search_with_capture.py')),run_name='__main__')
