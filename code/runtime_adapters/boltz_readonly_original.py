"""Run Boltz with Python filesystem writes to its shared asset cache denied."""
import os,runpy,sys
from pathlib import Path

def install_guard(root):
    root=Path(root).resolve()
    def protected(value):
        if not isinstance(value,(str,bytes,os.PathLike)):return False
        try:Path(os.fsdecode(value)).resolve().relative_to(root);return True
        except ValueError:return False
    def audit(event,args):
        paths=[]
        if event=='open':
            mode=args[1];flags=args[2] or 0
            if (isinstance(mode,str) and any(c in mode for c in 'wax+')) or flags & (os.O_WRONLY|os.O_RDWR|os.O_CREAT|os.O_TRUNC|os.O_APPEND):paths=[args[0]]
        elif event in ('os.remove','os.rmdir','os.mkdir','os.chmod','os.chown','os.truncate','os.utime'):paths=[args[0]]
        elif event in ('os.rename','os.link','os.symlink'):paths=list(args[:2])
        if any(protected(p) for p in paths):raise PermissionError('GPU0 shared Boltz assets are read-only: '+event)
    sys.addaudithook(audit)

if __name__=='__main__':
    import json
    settings=json.loads(Path(__file__).with_name('binding.json').read_text())
    install_guard(settings['cache'])
    sys.argv[0]=settings['entry']
    runpy.run_path(settings['entry'],run_name='__main__')
