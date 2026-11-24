import os,runpy,hashlib
from pathlib import Path
if __name__=='__main__':
    if os.environ.get('CUDA_VISIBLE_DEVICES')!='0':raise RuntimeError('GPU2 binding required')
    root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    import importlib.util
    source=Path(importlib.util.find_spec('foldbindrl.mcts.packing_puct_executor').origin)
    if hashlib.sha256(source.read_bytes()).hexdigest()!='3b939e083f04bbd0e00c2d9d02605cf3fd62db327960d12eb27b87f134ea710e':
        raise RuntimeError('Live encoder source changed')
    os.environ['PDL1_RESTART_V2_CAPTURE_WORK']=str(root)
    runpy.run_path(str(Path(__file__).with_name('search_with_value_capture.py')),run_name='__main__')
