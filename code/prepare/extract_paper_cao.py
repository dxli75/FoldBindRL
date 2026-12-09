"""Extract the manuscript-referenced Cao scaffolds from a downloaded library."""
import argparse,csv,hashlib
from pathlib import Path
q=argparse.ArgumentParser(description=__doc__)
q.add_argument('--library',type=Path,required=True)
q.add_argument('--manifest',type=Path,required=True)
q.add_argument('--destination',type=Path,required=True)
a=q.parse_args()
AA=dict(zip('ALA ARG ASN ASP CYS GLN GLU GLY HIS ILE LEU LYS MET PHE PRO SER THR TRP TYR VAL'.split(),'ARNDCQEGHILKMFPSTWYV'))
def pdb_sequence(raw):
    residues={};chains=set()
    for line in raw.decode('ascii').splitlines():
        if line.startswith('ENDMDL'):break
        if not line.startswith('ATOM  '):continue
        chain=line[21];chains.add(chain)
        key=(chain,line[22:26],line[26]);resname=line[17:20].strip()
        if key in residues and residues[key]!=resname:raise ValueError('Conflicting residue names')
        residues[key]=resname
    if len(chains)!=1:raise ValueError('Expected one scaffold chain')
    return ''.join(AA.get(name,'X') for name in residues.values())
rows=list(csv.DictReader(a.manifest.open(encoding='utf-8-sig')))
prepared=[]
for row in rows:
 rel=Path(row['relative_path'])
 if rel.is_absolute() or '..' in rel.parts:raise ValueError('Unsafe relative path')
 src=a.library/rel;raw=src.read_bytes()
 if hashlib.sha256(raw).hexdigest()!=row['sha256']:raise ValueError('Hash mismatch: '+str(src))
 sequence=pdb_sequence(raw)
 if not sequence or 'X' in sequence:raise ValueError('Unknown sequence residue: '+str(src))
 dst=a.destination/rel
 if dst.exists() and dst.read_bytes()!=raw:raise ValueError('Destination differs: '+str(dst))
 prepared.append((dst,raw,row['scaffold_id'],sequence))
fasta=''.join('>'+sid+'\n'+seq+'\n' for _,_,sid,seq in prepared)
fp=a.destination/'initial_scaffolds.fasta'
if fp.exists() and fp.read_text()!=fasta:raise ValueError('Existing FASTA differs')
for dst,raw,_,_ in prepared:
 dst.parent.mkdir(parents=True,exist_ok=True);dst.write_bytes(raw)
fp.write_text(fasta,encoding='utf-8')
print('PASS:',len(prepared),'scaffolds; FASTA:',fp)
