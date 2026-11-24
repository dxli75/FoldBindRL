"""Build a private search entry point; never overwrite the active project."""
import argparse
import hashlib
import json
from pathlib import Path

EXPECTED = 'e24328a0afe8323472f7d908256713610be47c83fc898cf23055e44a677f2070'

def transform(source):
    old = '''    def encode_leaf(tree,node):
        return dynamic.encode(initial_sample=initial_samples[str(tree.task["root_id"])],
            parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=node,initial_budget=int(tree.root_record["initial_mcts_state"]["initial_budget"]))'''
    new = '''    from search_input_capture import InputLedger
    capture_ledger = InputLedger(str(cycle_authority['cycle_id']), sha256_file(a.checkpoint))
    def encode_leaf(tree,node):
        sample = dynamic.encode(initial_sample=initial_samples[str(tree.task["root_id"])],
            parent_sequence=str(tree.root_record["parent_sequence"]),context=tree.context,node=node,initial_budget=int(tree.root_record["initial_mcts_state"]["initial_budget"]))
        capture_ledger.capture(str(tree.task['task_id']), node.node_id, sample)
        return sample'''
    marker = '    payload=canonical(result); artifact_sha='
    extra = '''    from capture_search_result import persist_capture
    result = persist_capture(capture_ledger, result, Path(a.output))
'''
    if source.count(old) != 1 or source.count(marker) != 1:
        raise ValueError('Search integration boundary differs')
    patched = source.replace(old, new).replace(marker, extra+marker)
    # This entry point is deliberately unusable outside its explicit work directory.
    guard = '''
    capture_work = os.environ.get('PDL1_RESTART_V2_CAPTURE_WORK')
    if not capture_work:
        raise RuntimeError('Dedicated capture work directory is required')
    Path(a.output).resolve().relative_to(Path(capture_work).resolve())
'''
    # Guard before dynamic search rather than after GPU allocation is preferred;
    # a dedicated supervisor must validate its output before launching this entry.
    patched = patched.replace('    dynamic=DynamicPackingSampleEncoder(on_demand_mode=True)',
                              guard+'    dynamic=DynamicPackingSampleEncoder(on_demand_mode=True)')
    compile(patched, '<isolated-search>', 'exec')
    return patched

def main():
    q=argparse.ArgumentParser()
    q.add_argument('--project',type=Path,required=True)
    a=q.parse_args()
    source=a.project/'scripts/run/run_generation4_reward_v4_no_anchor_search.py'
    raw=source.read_bytes()
    observed=hashlib.sha256(raw).hexdigest()
    if observed != EXPECTED:
        raise ValueError('Active search source differs: '+observed)
    out=Path(__file__).resolve().parent/'search_with_capture.py'
    if out.exists(): raise ValueError('Use a new extraction directory')
    out.write_text(transform(raw.decode().replace('\r\n','\n')),encoding='utf-8')
    report={'status':'PASS','scope':'ISOLATED_SEARCH_SOURCE_INTEGRATION',
            'source_sha256':observed,'isolated_search':str(out),
            'isolated_search_sha256':hashlib.sha256(out.read_bytes()).hexdigest(),
            'search_started':False,'training_started':False,'project_files_changed':False,
            'gpu_used':False,'end_to_end_verified':False}
    (out.parent/'search_integration_report.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report))

if __name__=='__main__':main()
