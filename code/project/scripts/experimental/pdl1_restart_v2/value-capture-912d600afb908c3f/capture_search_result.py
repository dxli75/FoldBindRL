"""Bind every emitted inference evidence record to its exact captured input."""
import json
import os
import tempfile
from pathlib import Path
from search_input_capture import digest

def persist_capture(ledger, result, output):
    records=result['internal_node_evidence']['records']
    if not records:raise ValueError('Search emitted no input evidence')
    bound=[ledger.bind(e) for e in records]
    body=ledger.document()
    body['bound_evidence_count']=len(bound)
    body.pop('artifact_sha256')
    body['artifact_sha256']=digest(body)
    directory=Path(output).resolve().parent/'exact_search_inputs'
    directory.mkdir(parents=True,exist_ok=True)
    path=directory/(body['artifact_sha256']+'.json')
    payload=json.dumps(body,sort_keys=True,allow_nan=False)+'\n'
    if path.exists():
        if path.read_text()!=payload:raise ValueError('Existing capture content differs')
    else:
        fd,tmp=tempfile.mkstemp(dir=directory,prefix='.capture-')
        with os.fdopen(fd,'w') as f:f.write(payload)
        os.replace(tmp,path)
    return {**result,'exact_search_inputs':{'path':str(path),
            'artifact_sha256':body['artifact_sha256'],'bound_evidence_count':len(bound),
            'contract':'PDL1_RESTART_V2_EXACT_SEARCH_INPUTS'}}
