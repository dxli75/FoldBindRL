"""Verify the deposited paper tables, coordinates, confidence files and weights offline."""
import argparse, csv, gzip, hashlib, json
from pathlib import Path

def digest(p):
    h=hashlib.sha256()
    with p.open('rb') as f:
        for b in iter(lambda:f.read(1024*1024),b''): h.update(b)
    return h.hexdigest()

def relative(root, value):
    p=Path(value)
    if p.is_absolute() or '..' in p.parts: raise ValueError('Invalid relative path: '+value)
    q=(root/p).resolve()
    if not q.is_relative_to(root.resolve()): raise ValueError('Path outside data directory')
    return q

def main():
    q=argparse.ArgumentParser(description=__doc__)
    q.add_argument('--repository',type=Path,default=Path(__file__).resolve().parents[2])
    q.add_argument('--output',type=Path)
    a=q.parse_args();root=a.repository.resolve();paper=root/'paper_data'
    count=0
    for line in (paper/'SHA256SUMS.txt').read_text(encoding='utf-8').splitlines():
        wanted,name=line.split('  ',1);p=relative(paper,name)
        if not p.is_file(): raise FileNotFoundError('Missing data asset: '+name+'; extract all three ZIP files in paper_data/structures at repository root (see paper_data/structures/README.md)')
        if digest(p)!=wanted: raise ValueError('Hash mismatch: '+name)
        count+=1
    with (paper/'results/structure_files.csv').open(encoding='utf-8-sig',newline='') as f: structures=list(csv.DictReader(f))
    index={r['path']:r for r in structures}
    if len(index)!=len(structures): raise ValueError('Duplicate structure manifest path')
    for row in structures:
        p=relative(paper,row['path']);h=hashlib.sha256();size=0
        with gzip.open(p,'rb') as f:
            for b in iter(lambda:f.read(1024*1024),b''): h.update(b);size+=len(b)
        if h.hexdigest()!=row['uncompressed_sha256'] or size!=int(row['uncompressed_bytes']): raise ValueError('Uncompressed file differs: '+row['path'])
    linked=0
    with (paper/'results/candidate_structure_links.csv').open(encoding='utf-8-sig',newline='') as f:
        for row in csv.DictReader(f):
            for key in ['af3_file','rosetta_file']:
                if row[key] and row[key] not in index: raise ValueError('Unlisted structure: '+row[key])
            linked+=1
    for name,key in [('Figure6_structure_records.json','structure_file'),('joint_cohort_confidence_links.json','confidence_file')]:
        for row in json.loads((paper/'results'/name).read_bytes()):
            if row[key] not in index: raise ValueError('Unlisted file: '+row[key])
    weights=json.loads((root/'data/checkpoints/manifest.json').read_bytes())
    for row in weights:
        pt=relative(root,row['file']);js=relative(root,row['sidecar'])
        if digest(pt)!=row['sha256'] or digest(js)!=row['sidecar_sha256']: raise ValueError('Checkpoint differs: '+row['experiment'])
        if json.loads(js.read_bytes())['checkpoint_sha256']!=row['sha256']: raise ValueError('Checkpoint metadata differs')
    report={'status':'PASS','paper_files_checked':count,'coordinate_and_confidence_files':len(structures),'method_sequence_links':linked,'checkpoints_verified':len(weights),'model_inference_executed':False}
    if a.output:
        a.output.parent.mkdir(parents=True,exist_ok=True);a.output.write_text(json.dumps(report,indent=2)+'\n',encoding='utf-8')
    print(json.dumps(report,indent=2))
if __name__=='__main__': main()
