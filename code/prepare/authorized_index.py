"""Build local restricted assets using the original parser and index builder."""
import hashlib
import importlib.util
import json
from pathlib import Path

NORMALIZED_SHA = 'bb15209e2e5f7974667434d461f1a01e23c96478f1c96751a26637b61bc8ba3e'

def build(project, source, work):
    from foldbindrl.rotamer_library.bbdep2010 import parse_bbdep2010_simple18
    from foldbindrl.rotamer_library.bbdep_index import BBDepIndexBuilder, sha256_file
    script=project/'scripts/data/import_bbdep2010_simple18.py'
    spec=importlib.util.spec_from_file_location('original_bbdep_importer',script)
    importer=importlib.util.module_from_spec(spec)
    spec.loader.exec_module(importer)
    work.mkdir(parents=True,exist_ok=False)
    table=importer.extract_table(source,work)
    normalized=work/'statistics.jsonl'
    with table.open('r',encoding='utf-8',newline='') as incoming, normalized.open('wb') as outgoing:
        audit=parse_bbdep2010_simple18(incoming,outgoing)
    if sha256_file(normalized)!=NORMALIZED_SHA or audit.normalized_sha256!=NORMALIZED_SHA:
        raise RuntimeError('Authorized release statistics differ from the historical example')
    if sha256_file(table)!=audit.source_table_sha256:
        raise RuntimeError('Source table changed during parsing')
    manifest={
        'contract':'local-authorized-import-v1',
        'source_sha256':sha256_file(source),
        'normalized_statistics_sha256':NORMALIZED_SHA,
        'record_count':audit.record_count,
    }
    raw=json.dumps(manifest,sort_keys=True,separators=(',',':')).encode()
    (work/'manifest.json').write_bytes(raw)
    database=work/'rotamers.sqlite'
    BBDepIndexBuilder().build(normalized_path=normalized,index_path=database,
        source_manifest_sha256=hashlib.sha256(raw).hexdigest(),
        expected_normalized_sha256=NORMALIZED_SHA,expected_record_count=audit.record_count)
    return database
