"""Route the pinned delayed-credit implementation into a private run."""
import argparse,hashlib,json,os,runpy,sys
from pathlib import Path
SOURCE_SHA='9dc3734849a1287d9ea0f9f2be6f8684a4149208837e50c03aac76f2faf05898'
def load(p):return json.loads(p.read_text())
def main():
    q=argparse.ArgumentParser()
    for name in ('semantic-dataset','output-root','result'):q.add_argument('--'+name,type=Path,required=True)
    a=q.parse_args();root=Path(os.environ['PDL1_RESTART_V2_RUN_ROOT']).resolve()
    # Derive the project only from the exact restart directory layout.
    if root.parent.name!='pdl1_restart_v2' or root.parent.parent.name!='runs':raise ValueError('Private run layout required')
    project=root.parent.parent.parent
    for path in (a.semantic_dataset,a.result):path.resolve().relative_to(root)
    run=load(root/'RUN.json');txn=a.result.resolve().parent;state=load(txn/'transaction.state.json')
    if run.get('contract')!='PDL1_RESTART_V2_RUN_MANIFEST' or state['run_id']!=run['run_id']:raise ValueError('Run identity differs')
    receipt=load(txn/'25_semantic_replay.json')
    if receipt.get('status')!='PASS' or Path(receipt['dataset']).resolve()!=a.semantic_dataset.resolve():raise ValueError('Replay receipt differs')
    if hashlib.sha256(a.semantic_dataset.read_bytes()).hexdigest()!=receipt['dataset_sha256']:raise ValueError('Replay content differs')
    if load(a.semantic_dataset).get('cycle_id')!=state['iteration_id']:raise ValueError('Replay belongs to another cycle')
    source=project/'scripts/data/materialize_generation4_v3_delayed_credit.py'
    if hashlib.sha256(source.read_bytes()).hexdigest()!=SOURCE_SHA:raise ValueError('Delayed-credit source changed; audit required')
    output=root/'cache/delayed_credit_replays';output.resolve().relative_to(root)
    a.result.parent.mkdir(parents=True,exist_ok=True)
    sys.argv=[str(source),'--semantic-dataset',str(a.semantic_dataset.resolve()),'--output-root',str(output),'--result',str(a.result.resolve())]
    runpy.run_path(str(source),run_name='__main__')
    result=load(a.result);Path(result['dataset']).resolve().relative_to(output)
if __name__=='__main__':main()
