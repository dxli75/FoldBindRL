"""Prepare the packaged historical example without a review archive or old deployment."""
import argparse
import hashlib
import json
import shutil
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
PACKAGE = HERE.parent.parent
DATABASE_SHA = '0244282c05ecab9f232a359571e5bc1b27e6fd02f2af09efb98eb28b03e8c3cb'
CONTEXT_ID = 'cb3473f9dcfc85fcc8ce6f46d5b1da0456ab4d5e21b3aee6bfb83d9e2ff06d3d'

def sha(path):
    h = hashlib.sha256()
    with Path(path).open('rb') as stream:
        for block in iter(lambda: stream.read(8*1024**2), b''):
            h.update(block)
    return h.hexdigest()

def require(ok, message):
    if not ok:
        raise RuntimeError(message)

def save(project, folder, document):
    raw = json.dumps(document, sort_keys=True, separators=(',', ':'), ensure_ascii=True).encode()
    p = project / 'cache' / folder / (hashlib.sha256(raw).hexdigest()+'.json')
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_bytes(raw)
    return str(p)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--settings', type=Path, required=True)
    parser.add_argument('--destination', type=Path, required=True)
    args = parser.parse_args()
    settings = json.loads(args.settings.read_text(encoding='utf-8'))
    require('review_archive' not in settings, 'Remove review_archive: this builder does not accept it')
    keys = ('receptor','scaffold_root','esmfold_python','esmfold_hub','boltz_python','boltz_entry','boltz_cache','dssp_binary','dssp_dictionary','dssp_resources')
    require(bool(settings.get('rotamer_database')) != bool(settings.get('rotamer_source')), 'Set exactly one of rotamer_database or rotamer_source')
    mode = 'rotamer_database' if settings.get('rotamer_database') else 'rotamer_source'
    paths = {k:Path(settings[k]).expanduser().resolve(strict=True) for k in (*keys, mode)}
    inputs = PACKAGE / 'data/pdl1_inputs'
    inventory = json.loads((inputs/'PUBLIC_INPUTS.json').read_text())
    for rel, expected in inventory['files'].items():
        require(sha(inputs/rel)==expected, 'Public input differs: '+rel)
    if mode == 'rotamer_database':
        require(sha(paths['rotamer_database'])==DATABASE_SHA, 'Database differs: use rotamer_source to rebuild from the authorized original release')
    dest = args.destination.resolve()
    require(not dest.exists(), 'Destination must be a new directory')
    dest.mkdir(parents=True)
    project = dest / 'project'
    shutil.copytree(PACKAGE/'code/project', project)
    for rel in inventory['files']:
        target = project/rel
        target.parent.mkdir(parents=True, exist_ok=True)
        require(not target.exists() or sha(target)==inventory['files'][rel], 'Conflicting public input: '+rel)
        shutil.copyfile(inputs/rel,target)
    cfg = json.loads((inputs/'runtime_config.template.json').read_text())
    cfg['artifacts'] = {k:str(project/v) for k,v in cfg['artifacts'].items()}
    cfg['on_demand_packing']['receptor'] = str(project/cfg['on_demand_packing']['receptor'])
    receptor = Path(cfg['on_demand_packing']['receptor'])
    context = json.loads(Path(cfg['artifacts']['context']).read_text())
    require(sha(paths['receptor'])==context['receptor_sha256'], 'Receptor differs')
    receptor.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(paths['receptor'],receptor)
    relative = 'HHH_ems/HHH_ems_03524.pdb'
    source = paths['scaffold_root']/relative
    require(sha(source)=='adaf71962d8107ba500f5f35feb01e373ada7f437c8e3d96bae958ff209a222e','Scaffold differs')
    target = Path(cfg['artifacts']['scaffold_root'])/relative
    target.parent.mkdir(parents=True,exist_ok=True)
    shutil.copyfile(source,target)
    patch = json.loads((PACKAGE/'code/path_patch/patch.json').read_text())
    target = project/patch['relative']
    require(sha(target) in (patch['original_sha256'],patch['patched_sha256']), 'Unexpected original index loader')
    shutil.copyfile(PACKAGE/'code/path_patch/bbdep_candidate.py',target)
    require(sha(target)==patch['patched_sha256'], 'Index loader patch differs')
    sys.path.insert(0,str(project/'src'))
    from foldbindrl.rotamer_library.bbdep_index import BBDepIndexReader
    from foldbindrl.rotamer_library.geometry_source import BiopythonGeometrySourceAuditor, audit_to_document
    from foldbindrl.rotamer_library.bbdep_candidate import BBDepCandidateProvider
    from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver
    if mode == 'rotamer_source':
        from authorized_index import build
        paths['rotamer_database'] = build(project, paths['rotamer_source'], dest/'private_generated')
    database_sha = sha(paths['rotamer_database'])
    # No statistics are exported: query the user's database locally to establish usability.
    with BBDepIndexReader(paths['rotamer_database']) as reader:
        for aa in ('L','S','Y'):
            require(bool(reader.query(aa,-60,-40,limit=1)), 'Database query failed: '+aa)
    target = project/'cache/rotamer_indices'/(database_sha+'.sqlite')
    target.parent.mkdir(parents=True,exist_ok=True)
    target.symlink_to(paths['rotamer_database'])
    cfg['on_demand_packing']['rotamer_index_artifact'] = save(project,'rotamer_index_manifests',{
        'contract':'bbdep2010-query-index-artifact-v1',
        'index_sha256':database_sha, 'random_access_query_ready':True,
        'coordinate_expansion_ready':False,
        'scope':'LOCAL_AUTHORIZED_INDEX_METADATA_NOT_GEOMETRIC_EVIDENCE',
    })
    cfg['on_demand_packing']['geometry_audit'] = save(project,'sidechain_geometry_source_audits',audit_to_document(BiopythonGeometrySourceAuditor().audit()))
    # This root already followed the original source-context branch. No verified
    # alternatives are supplied or fabricated; every proposed action is checked live.
    require(any(c['context_id']==CONTEXT_ID for c in context['contexts']), 'Historical source context absent')
    cfg['artifacts']['verified_contexts'] = save(project,'rotamer_verified_contexts',{
        'contract':'rotamer-verified-mcts-context-collection-v1',
        'source_context_artifact_sha256':Path(cfg['artifacts']['context']).stem,
        'contexts':[], 'context_count':0,
        'scope':'SOURCE_CONTEXT_ONLY_NO_PRECOMPUTED_PACKING_EVIDENCE',
    })
    with BBDepCandidateProvider(project_root=project,index_artifact=cfg['on_demand_packing']['rotamer_index_artifact']) as provider:
        provider.select('L',-60,-40,maximum_candidates=2)
    resolver=StaticGeometryResolver(project_root=project,context_artifact=cfg['artifacts']['context'],field_artifact=cfg['artifacts']['field'],scaffold_root=cfg['artifacts']['scaffold_root'],receptor_path=receptor,verified_context_artifact=cfg['artifacts']['verified_contexts'])
    geometry=resolver.resolve(CONTEXT_ID)
    tools = project/'deployment_tools'
    tools.mkdir(exist_ok=True)
    def executable(name,code,python):
        f=tools/name
        f.write_text('#!'+str(python)+'\n'+code,encoding='utf-8')
        f.chmod(0o755)
        return str(f)
    esm=(PACKAGE/'code/runtime_adapters/esm-fold').read_text().split('\n',1)[1]
    esm=esm.replace("'/home/hrl/foldbindrl_runtime_cache/torch/hub'",repr(str(paths['esmfold_hub'])))
    cfg['esm_fold']=executable('esm-fold',esm,paths['esmfold_python'])
    dssp=(HERE/'template_mkdssp.txt').read_text().split('\n',1)[1]
    for key,value in [('binary',paths['dssp_binary']),('dictionary',paths['dssp_dictionary']),('resources',paths['dssp_resources'])]:
        dssp='\n'.join(key+' = '+repr(str(value)) if x.startswith(key+' = ') else x for x in dssp.splitlines())+'\n'
    cfg['mkdssp']=executable('mkdssp',dssp,sys.executable)
    shutil.copyfile(HERE/'template_boltz_readonly.py.txt',tools/'boltz_readonly.py')
    (tools/'binding.json').write_text(json.dumps({'cache':str(paths['boltz_cache']),'entry':str(paths['boltz_entry'])}))
    cfg['boltz_executable']=executable('boltz',"import runpy\nfrom pathlib import Path\nrunpy.run_path(str(Path(__file__).with_name('boltz_readonly.py')),run_name='__main__')\n",paths['boltz_python'])
    cfg.update(python=sys.executable,boltz_python=str(paths['boltz_python']),boltz_cache=str(paths['boltz_cache']))
    (dest/'runtime_config.json').write_text(json.dumps(cfg,indent=2))
    (dest/'BUILD.json').write_text(json.dumps({
        'status':'PREPARED_NOT_GPU_VALIDATED','review_archive_used':False,'old_deployment_used':False,
        'external_resources':{k:str(v) for k,v in paths.items()},'copied_public_inputs':inventory['files'],
        'source_code':str(PACKAGE/'code/project'), 'source_context_id':CONTEXT_ID,
        'geometry_fingerprint':geometry.geometry_fingerprint,
        'restricted_derived_metadata_generated_locally':True,
    },indent=2))
    print('PREPARED:',dest)
    print('PASS: public inputs, authorized index queries, and source geometry checked; GPU run pending')

if __name__=='__main__':
    main()
