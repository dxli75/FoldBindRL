from pathlib import Path
import argparse,json,hashlib,shutil,ast
p=argparse.ArgumentParser();p.add_argument('--project',type=Path,required=True);a=p.parse_args()
root=a.project.resolve();allowed=Path('/mnt/shared/xxy/foldbindrl_deployment').resolve()
assert root.is_relative_to(allowed) and (root/'pyproject.toml').is_file(),'Not an isolated deployment project'
here=Path(__file__).resolve().parent;m=json.loads((here/'patch.json').read_text());dest=root/m['relative'];data=dest.read_bytes();digest=hashlib.sha256(data).hexdigest()
assert digest in (m['original_sha256'],m['patched_sha256']),'Source differs; patch refused'
new=(here/'bbdep_candidate.py').read_bytes();assert hashlib.sha256(new).hexdigest()==m['patched_sha256'];ast.parse(new)
backup=dest.with_suffix('.py.server-original')
if digest==m['original_sha256']:
 if backup.exists():assert backup.read_bytes()==data
 else:shutil.copyfile(dest,backup)
 dest.write_bytes(new)
launcher=root/'run_local_python.sh'
content='#!/usr/bin/env bash\nset -euo pipefail\nPROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"\nexport PYTHONPATH="$PROJECT_DIR/src${PYTHONPATH:+:$PYTHONPATH}"\nexec "${FOLDBINDRL_PYTHON:-/home/hrl/foldbindrl_envs/main_restore/bin/python}" "$@"\n'
if launcher.exists():assert launcher.read_text()==content,'Launcher exists with different content'
else:launcher.write_text(content)
(root/'deployment_path_patch.json').write_text(json.dumps(m,indent=2))
print('PASS: path patch installed; database hash checks retained')
print('Launcher:',launcher)
