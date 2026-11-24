"""Obtain and verify the pinned Cao scaffold; no training or database changes."""
import argparse, hashlib, shutil, tarfile, urllib.request
from pathlib import Path, PurePosixPath
URL = "https://files.ipd.uw.edu/pub/robust_de_novo_design_minibinders_2021/supplemental_files/scaffolds.tar.gz"
REL = "HHH_ems/HHH_ems_03524.pdb"
EXPECTED = "adaf71962d8107ba500f5f35feb01e373ada7f437c8e3d96bae958ff209a222e"
def main():
    p=argparse.ArgumentParser()
    g=p.add_mutually_exclusive_group(required=True)
    g.add_argument("--library",type=Path,help="Already extracted Cao scaffolds root")
    g.add_argument("--archive",type=Path,help="Existing official scaffolds.tar.gz")
    g.add_argument("--download",type=Path,help="Download the full official archive to this path")
    p.add_argument("--destination",type=Path,required=True,help="Destination scaffold root")
    a=p.parse_args()
    if a.download:
        a.download.parent.mkdir(parents=True,exist_ok=True)
        if not a.download.exists():
            partial=a.download.with_name(a.download.name+".partial")
            if partial.exists():raise RuntimeError("Partial download exists; preserve or move it before retrying")
            print("Downloading full Cao archive; this may be large",flush=True)
            with urllib.request.urlopen(URL,timeout=120) as response,partial.open("xb") as f:
                shutil.copyfileobj(response,f,1024*1024)
            partial.rename(a.download)
        a.archive=a.download
    if a.library:
        source=a.library/REL
        raw=source.read_bytes()
    else:
        with tarfile.open(a.archive,"r:gz") as tar:
            matches=[m for m in tar.getmembers() if m.isfile() and PurePosixPath(m.name).parts[-2:]==tuple(REL.split("/"))]
            if len(matches)!=1:raise RuntimeError("Expected exactly one matching scaffold")
            with tar.extractfile(matches[0]) as f:raw=f.read()
    if hashlib.sha256(raw).hexdigest()!=EXPECTED:raise RuntimeError("Scaffold SHA256 mismatch; nothing installed")
    dest=a.destination/REL
    dest.parent.mkdir(parents=True,exist_ok=True)
    if dest.exists():
        if dest.read_bytes()!=raw:raise RuntimeError("Different destination exists; not overwritten")
    else:
        with dest.open("xb") as f:f.write(raw)
    print("PASS:",dest)
    print("Only the scaffold is ready; context, masks, and other runtime inputs remain required.")
if __name__=="__main__":main()
