"""Transaction-compatible CLI for the installed private fragment compiler."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

def main():
    q=argparse.ArgumentParser();q.add_argument('--project',type=Path,required=True)
    for name in ('manifest','output','result','progress'):q.add_argument('--'+name,type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    root.relative_to(a.project.resolve()/'runs/pdl1_restart_v2')
    if root==a.project.resolve()/'runs/pdl1_restart_v2':raise ValueError('Private run subdirectory required')
    for path in (a.manifest,a.output,a.result,a.progress):path.resolve().relative_to(root)
    core=a.project/'scripts/experimental/pdl1_restart_v2/data-core-4210ceecf1897885'
    inventory=json.loads((core/'data_core_manifest.json').read_text())['files']
    for name,h in inventory.items():
        if Path(name).name!=name or hashlib.sha256((core/name).read_bytes()).hexdigest()!=h:
            raise ValueError('Installed data core changed')
    a.progress.parent.mkdir(parents=True,exist_ok=True)
    a.progress.write_text(json.dumps({'status':'RUNNING','event':'FRESH_FRAGMENT_COMPILE'})+'\n')
    subprocess.run([sys.executable,str(core/'compile_fresh_replay.py'),'--project',str(a.project),
        '--run-root',str(root),'--manifest',str(a.manifest),'--output',str(a.output)],check=True)
    h=hashlib.sha256(a.output.read_bytes()).hexdigest()
    report={'status':'PASS','snapshot':str(a.output),'snapshot_sha256':h,
            'manifest':str(a.manifest),'training_executed':False}
    a.result.parent.mkdir(parents=True,exist_ok=True)
    a.result.write_text(json.dumps(report)+'\n')
    a.progress.write_text(json.dumps({'status':'PASS','event':'FRESH_FRAGMENT_COMPILE_COMPLETE'})+'\n')
    print(json.dumps(report))

if __name__=='__main__':main()
