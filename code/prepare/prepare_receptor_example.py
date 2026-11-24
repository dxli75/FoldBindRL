"""Normalize original 4ZQK with the packaged original PD-L1 preparation code."""
import argparse
import hashlib
import shutil
import sys
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--source',type=Path,required=True,help='Original 4ZQK.pdb (RCSB entry 4ZQK)')
    p.add_argument('--destination',type=Path,required=True,help='New preparation directory')
    a=p.parse_args()
    if hashlib.sha256(a.source.read_bytes()).hexdigest()!='e0514bc4c74cd1a2fbcb22e023893bf0d69e7b3bab796dbb7fa0acb7b96fa8ad':
        raise RuntimeError('Original 4ZQK bytes differ; do not substitute a different receptor silently')
    a.destination.mkdir(parents=True,exist_ok=False)
    package=Path(__file__).resolve().parents[2]
    project=package/'code/project'
    sys.path.insert(0,str(project/'src'))
    from foldbindrl.input.target_design_spec import TargetDesignSpecLoader
    from foldbindrl.input.receptor_preparation import ReceptorPreparer
    target=a.destination/'resources/targets/pdl1/source/4ZQK.pdb'
    target.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(a.source,target)
    spec=TargetDesignSpecLoader().load(project/'configs/targets/pdl1_generic_v1.yaml',project_root=a.destination)
    result=ReceptorPreparer().prepare(spec,project_root=a.destination,write=True)
    expected='c4d98de0a99f010e60e0330fec9695dc8c7076a822266f5a47b4ec6a81dc2e30'
    if result.normalized_sha256!=expected or hashlib.sha256(result.normalized_path.read_bytes()).hexdigest()!=expected:
        raise RuntimeError('Normalized receptor differs from the pinned example')
    print('PASS: receptor:',result.normalized_path)

if __name__=='__main__':main()
