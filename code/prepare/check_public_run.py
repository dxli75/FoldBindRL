"""Check explicit provenance and successful stage completion, not OS-level sandboxing."""
import argparse
import json
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--package',type=Path,required=True)
    p.add_argument('--test-root',type=Path,required=True)
    a=p.parse_args()
    root=a.test_root.resolve()
    run=Path((root/'run_path.txt').read_text().strip())
    build=json.loads((root/'deployment/BUILD.json').read_text())
    status=json.loads((run/'STATUS.json').read_text())
    binding=json.loads((run/'RUN.json').read_text())
    assert build['review_archive_used'] is False and build['old_deployment_used'] is False
    assert status['status']=='PASS' and status['end_to_end_evaluation_exercised'] is True,status
    assert status['training_executed'] is False and status['mcts_executed'] is False
    allowed=[root,a.package.resolve()]+[Path(v).resolve() for v in build['external_resources'].values()]
    for name in binding['input_hashes']:
        actual=Path(name).resolve()
        assert any(actual==base or actual.is_relative_to(base) for base in allowed),('Unexpected pinned input',name)
    result={'status':'PASS','review_archive_used':False,'old_deployment_used':False,
        'end_to_end_evaluation_exercised':True,'scope':status['scope'],
        'global_joint_packing_verified':False,
        'isolation_check':'Recorded inputs and audited preparation code; not an OS file-access trace'}
    (root/'PUBLIC_EXAMPLE_RESULT.json').write_text(json.dumps(result,indent=2))
    print(json.dumps(result,indent=2))

if __name__=='__main__':main()
