"""Compile explicitly listed, private new-run fragments without dropping labels."""
import argparse
import json
import os
from pathlib import Path
import tempfile
from fresh_replay_contract import assemble, HELDOUT
from runtime_scope import validate_scope
from restore_search_input import restore

def main():
    q=argparse.ArgumentParser()
    q.add_argument('--project',type=Path,required=True)
    q.add_argument('--run-root',type=Path,required=True)
    q.add_argument('--manifest',type=Path,required=True)
    q.add_argument('--output',type=Path,required=True)
    a=q.parse_args();root=validate_scope(a.project,a.run_root,[a.manifest,a.output])
    manifest=json.loads(a.manifest.read_text())
    if manifest['contract']!='PDL1_RESTART_V2_EXPLICIT_FRAGMENT_MANIFEST':raise ValueError('Wrong manifest')
    parts=[]
    from search_input_capture import digest
    for item in manifest['fragments']:
        path=Path(item['path']).resolve();path.relative_to(root)
        part=json.loads(path.read_text())
        if part['artifact_sha256']!=item['artifact_sha256']:raise ValueError('Manifest binding differs')
        parts.append(part)
    rows,entries,train,validation=assemble(manifest['run_id'],parts)
    import torch
    samples={key:restore(entry) for key,entry in entries.items()}
    snapshot={'contract':'PDL1_RESTART_V2_COMPILED','run_id':manifest['run_id'],
              'rows':rows,'samples':samples,'train':train,'validation':validation,
              'policy_train':[r for r in train if r.get('policy_target')],
              'policy_validation':[r for r in validation if r.get('policy_target')],
              'split':{'validation_scaffolds':list(HELDOUT),'train_count':len(train),
                       'validation_count':len(validation),'method':'FIXED_SCAFFOLD'},
              'manifest_sha256':digest(manifest),
              'collapse_policy':'KEEP_OBSERVATIONS_REJECT_CONFLICTING_CF_NO_LABEL_DROPPING'}
    a.output.parent.mkdir(parents=True,exist_ok=True)
    if a.output.exists():raise ValueError('Existing snapshot will not be overwritten')
    fd,tmp=tempfile.mkstemp(dir=a.output.parent,prefix='.snapshot-');os.close(fd)
    with open(tmp, 'wb') as stream:
        torch.save(snapshot, stream)
        stream.flush()
        os.fsync(stream.fileno())
    os.rename(tmp,a.output)
    print(json.dumps({'status':'PASS','snapshot':str(a.output),'rows':len(rows),
                     'training_started':False,'end_to_end_verified':False}))

if __name__=='__main__':main()
