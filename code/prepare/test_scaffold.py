import argparse, hashlib, json, os, subprocess, sys, tempfile
from pathlib import Path

q=argparse.ArgumentParser()
q.add_argument('--project', type=Path, required=True)
q.add_argument('--scaffold-id', default='HHH_ems_00334')
q.add_argument('--chain', default='A')
a=q.parse_args()
p=a.project.resolve()
package=Path(__file__).resolve().parent
assert (p/'pyproject.toml').is_file(), 'Invalid project'
hashes=json.loads((package/'source_hashes.json').read_text())
for rel, expected in hashes.items():
    assert hashlib.sha256((package/'original'/rel).read_bytes()).hexdigest()==expected, rel
scaffolds=p/'resources/scaffold_library/raw/cao_2021/scaffolds'
matches=list(scaffolds.rglob(a.scaffold_id+'.pdb'))
assert len(matches)==1, f'Expected one scaffold, found {len(matches)}'
manifest=p/'resources/targets/pdl1_generic_v1/manifests/target_manifest.json'
patch=p/'resources/target_patches/pdl1_generic_v1/design_patch.yaml'
dssp=p/'deployment_tools/mkdssp'
for item in (manifest, patch, dssp):
    assert item.is_file(), str(item)
parent=p.parent/'entry_tests'
parent.mkdir(exist_ok=True)
out=Path(tempfile.mkdtemp(prefix='scaffold_',dir=parent))
env=dict(os.environ, PYTHONPATH=str(p/'src'), PYTHONDONTWRITEBYTECODE='1')
rel='scripts/diagnostics/smoke_pose_admission_gate.py'
cmd=[sys.executable,str(package/'original'/rel),'--project-root',str(p),
     '--manifest',str(manifest),'--patch',str(patch),'--scaffold',str(matches[0]),
     '--chain',a.chain,'--mkdssp',str(dssp)]
(out/'command.json').write_text(json.dumps(cmd,indent=2))
print('Running original scaffold/target geometry smoke test:',out,flush=True)
with (out/'stdout.log').open('w') as so, (out/'stderr.log').open('w') as se:
    result=subprocess.run(cmd,cwd=p,env=env,stdout=so,stderr=se)
text=(out/'stdout.log').read_text()
print(text[-12000:])
if result.returncode:
    print((out/'stderr.log').read_text()[-6000:])
report={'scope':'ORIGINAL_SINGLE_SCAFFOLD_GEOMETRY_SMOKE_ONLY',
        'returncode':result.returncode,'full_library_screen_verified':False,
        'direct_generation_verified':False,'algorithm_modified':False,
        'script_sha256':hashes[rel]}
if result.returncode==0:
    data=json.loads(text)
    assert data['status']=='PASS'
    report['result']=data
(out/'report.json').write_text(json.dumps(report,indent=2))
print('Report:',out/'report.json')
raise SystemExit(result.returncode)
