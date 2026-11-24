"""Read existing formal predictions; evaluate geometry and chemistry on CPU."""
import hashlib
import json
import os
from pathlib import Path
import sys
import tarfile
import tempfile

M = Path('/public/ldx/x_proj/FoldBindRL_next')
P = M / 'scripts/experimental/pdl1_gpu0_full_domain/runtime-d4z2u44u/project'
SOURCE = Path(os.environ['EXPANSION_ROOT'])/'complex'
GATE = Path(os.environ['EXPANSION_ROOT'])/'gate/attempt_gate_results.json'
RUN_SHA = json.loads((SOURCE/'report.json').read_text())['boltz']['artifact_sha256']
WP_SHA = json.loads((SOURCE/'report.json').read_text())['boltz']['boltz2_workplan_sha256']

def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def load(p): return json.loads(p.read_text())
def write(p, obj): p.write_text(json.dumps(obj, indent=2, allow_nan=False) + '\n')
def check(p, digest):
    if sha(p) != digest: raise ValueError('Input/source changed: ' + str(p))

def execute(out):
    pins = {
        'complex_validity_gate.py': '4cb84d080602bb2996522768e4e9db8297a456a50c4524a140804648c3a5ed2e',
        'boltz2_complex_interface.py': '0e0a798939f3625f09757a4bae648aeee3821d3ef90f47045d13ab6e2d82c67c',
        'complex_interface_chemistry.py': 'b18f85c49e053413948724de4be0d5009c07a2b12ace5c5abc41cfbce18607ce',
    }
    for name, digest in pins.items(): check(P/'src/foldbindrl/evaluators'/name, digest)
    sys.path.insert(0, str(P/'src'))
    from foldbindrl.evaluators.boltz2_complex_interface import InterfaceGeometryConfig, evaluate_interface_geometry
    from foldbindrl.evaluators.complex_validity_gate import ComplexValidityGateConfig, evaluate_complex_validity
    from foldbindrl.evaluators.complex_interface_chemistry import InterfaceChemistryConfig, evaluate_interface_chemistry
    from foldbindrl.input.target_registry import TargetRegistryLoader
    from foldbindrl.runtime import ProjectPaths
    from foldbindrl.workers.boltz2_cli_complex import Boltz2EvidenceStore

    check(GATE,load(Path(os.environ['EXPANSION_ROOT'])/'gate_pins.json')['attempt_gate_results.json'])
    rows = [r for r in load(GATE) if r['monomer_gate']['gate_status'] == 'PASS']
    if load(SOURCE/'attempt_mapping.json') != rows: raise ValueError('Attempt mapping changed')
    run_path = SOURCE/'project/cache/boltz2_complex_runs'/(RUN_SHA+'.json')
    wp_path = SOURCE/(WP_SHA+'.json')
    check(run_path, RUN_SHA); check(wp_path, WP_SHA)
    run, wp = load(run_path), load(wp_path)
    if run['boltz2_workplan_sha256'] != WP_SHA: raise ValueError('Run/workplan mismatch')
    if wp['source_policy_gate_sha256'] != sha(GATE): raise ValueError('Gate binding mismatch')
    cfg_path = P/'configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json'
    check(cfg_path, 'f1f83b353fe2a239672b3e0f4f5371da48f4398fda7dca94aa68a3ec89ca9c15')
    cfg = load(cfg_path)
    target = TargetRegistryLoader(ProjectPaths.from_project_root(M)).load(
        manifest_path=M/cfg['artifacts']['target_manifest'], patch_path=M/cfg['artifacts']['target_patch'])
    if target.target_id != 'pdl1_generic_v1' or run['target_id'] != target.target_id or wp['target_id'] != target.target_id:
        raise ValueError('Target mismatch')
    tasks = {t['task_id']: t for t in wp['tasks']}
    keys = run['runtime_request_keys']
    if len(tasks) != len({r['sequence'] for r in rows}) or len(keys) != len(tasks) or len(set(keys)) != len(tasks):
        raise ValueError('Expected 309 complexes and 514 attempts')
    store = Boltz2EvidenceStore(SOURCE/'project')
    labels = tuple(r.label() for r in target.patch.residues)
    gc, vc, cc = InterfaceGeometryConfig(), ComplexValidityGateConfig(), InterfaceChemistryConfig()
    unique, seen = [], set()
    for key in sorted(keys):
        record = store.load(key)
        if record is None or record.get('prediction_status') != 'COMPLETE' or record.get('real_model_called') is not True:
            raise ValueError('Missing verified real prediction')
        base = record['base_request_cache_key']
        if base not in tasks or base in seen: raise ValueError('Ambiguous task mapping')
        seen.add(base); task = tasks[base]; sequence = task['binder_resource']['sequence']
        if record['receptor_sha256'] != target.receptor.sha256 or record['target_id'] != target.target_id or record['binder_sequence'] != sequence:
            raise ValueError('Prediction identity mismatch')
        expected = sorted(r['root_id']+':'+r['model']+':'+str(r['attempt_index']) for r in rows if r['sequence'] == sequence)
        if sorted(task['attempt_ids']) != expected: raise ValueError('Task/attempt mismatch')
        structure = store.structure_root/(key+'.cif'); check(structure, record['structure_sha256'])
        geometry = evaluate_interface_geometry(structure, target_patch_residue_labels=labels, config=gc)
        evidence = {'runtime_request_key': key, 'confidence_summary': record['confidence_summary'], 'geometry': geometry}
        validity = evaluate_complex_validity(evidence, config=vc)
        chemistry = None
        if validity['validity_status'] == 'PASS':
            chemistry = evaluate_interface_chemistry(structure, target_patch_residue_labels=labels, config=cc)
            if chemistry['contact_residue_pair_count'] != geometry['contact_residue_pair_count']:
                raise ValueError('Geometry/chemistry contacts differ')
        unique.append(dict(evidence, sequence=sequence, attempt_ids=expected, structure_sha256=record['structure_sha256'],
                           confidence_sha256=record['confidence_sha256'], validity=validity, chemistry=chemistry))
    if seen != set(tasks): raise ValueError('Incomplete task coverage')
    mapped = []
    for row in rows:
        matches = [u for u in unique if u['sequence'] == row['sequence']]
        if len(matches) != 1: raise ValueError('Non-unique result mapping')
        mapped.append(dict(row, complex_evaluation=matches[0]))
    write(out/'unique_results.json', unique); write(out/'attempt_results.json', mapped)
    report = {'status': 'FORMAL37_INTERFACE_VALIDITY_CHEMISTRY_COMPLETE', 'source': str(SOURCE),
        'source_run_sha256': RUN_SHA, 'source_workplan_sha256': WP_SHA,
        'target_registry_fingerprint': target.registry_fingerprint, 'target_patch_fingerprint': target.patch.patch_fingerprint,
        'source_pins': pins, 'geometry_config_fingerprint': gc.fingerprint, 'validity_config_fingerprint': vc.fingerprint,
        'chemistry_config_fingerprint': cc.fingerprint, 'unique_complexes': len(unique), 'mapped_attempts': len(mapped),
        'unique_validity_pass': sum(u['validity']['validity_status']=='PASS' for u in unique),
        'attempt_validity_pass': sum(r['complex_evaluation']['validity']['validity_status']=='PASS' for r in mapped),
        'gpu_used': False, 'prediction_reexecuted': False, 'training_started': False, 'test_generation_started': False,
        'source_files_modified': False, 'score_is_affinity': False,
        'remaining': ['FROZEN_REWARD_EVALUATION_AND_STATISTICS'],
        'limitations': ['Formal37 evaluation; total denominator remains 6216, 2072 per model',
            'Upstream failures remain in their original attempt ledger; these evaluated rows are not the full success-rate denominator',
            'Geometry validity and chemistry are not experimental binding evidence; final Reward not calculated']}
    report['by_model'] = {m: {'total_attempts':2072, 'complex_evaluated_attempts':sum(r['model']==m for r in mapped), 'validity_pass_attempts':sum(r['model']==m and r['complex_evaluation']['validity']['validity_status']=='PASS' for r in mapped)} for m in ('initial','round05','round10')}
    report['global_joint_packing_verified'] = False
    write(out/'report.json', report)
    return report

if __name__ == '__main__':
    sys.dont_write_bytecode = True
    os.environ['CUDA_VISIBLE_DEVICES'] = ''
    out = Path(os.environ['EXPANSION_ROOT'])/'interface';out.mkdir(parents=True,exist_ok=True)
    print('OUTPUT='+str(out), flush=True)
    try:
        report = execute(out)
        write(out/'PROGRESS.json', {'status': 'PASS'})
    except Exception as exc:
        write(out/'PROGRESS.json', {'status': 'FAILED', 'error': str(exc)})
        raise
    archive = out/'GPU1_POLICY_VALUE_FORMAL37_INTERFACE_RESULT.tar.gz'
    with tarfile.open(archive, 'w:gz') as tar:
        for path in sorted(out.glob('*.json')): tar.add(path, arcname=path.name)
    print(json.dumps(report, indent=2)); print('ARCHIVE='+str(archive))

