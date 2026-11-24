"""Bind the transaction's legacy CLI to the isolated restart trainer."""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import sys

def main():
    parser=argparse.ArgumentParser(add_help=False)
    parser.add_argument('--project',type=Path,required=True)
    args,rest=parser.parse_known_args()
    root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    root.relative_to(args.project.resolve()/'runs/pdl1_restart_v2')
    if os.environ.get('CUDA_VISIBLE_DEVICES')!='0':raise RuntimeError('Physical GPU2 required')
    if '--run-root' in rest:raise RuntimeError('Run root must come from the supervisor')
    trainer=args.project/'scripts/experimental/pdl1_restart_v2/c50bea5d359c86bf/train_integrated.py'
    if hashlib.sha256(trainer.read_bytes()).hexdigest()!='e991da9c011ede80fefb5a4793707f41c3dcfb3f256127e40ca18d3be27a268f':
        raise RuntimeError('Installed trainer changed')
    subprocess.run([sys.executable,str(trainer),'--project',str(args.project),'--run-root',str(root),*rest],check=True)

if __name__=='__main__':main()
