#!/usr/bin/env bash
set -uo pipefail

STAGE="120F30E_R9F_C3_R8C13_R46_R5B1"
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
MAIN_PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
BOLTZ_PY="${BOLTZ_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python}"
BOLTZ_BIN="${BOLTZ_EXECUTABLE:-/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz}"
ESMFOLD_PY="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
DSSP_BIN="${DSSP_EXECUTABLE:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_readonly_${STAMP}"
mkdir -p "$OUT"
status=PASS

for x in "$MAIN_PY" "$BOLTZ_PY" "$BOLTZ_BIN" "$ESMFOLD_PY" "$DSSP_BIN"; do
    if [ ! -x "$x" ]; then
        echo "[ERROR] executable missing: $x" >&2
        status=FAIL
    fi
done
if [ ! -d "$PROJECT" ]; then
    echo "[ERROR] project missing: $PROJECT" >&2
    status=FAIL
fi
if [ "$status" != PASS ]; then
    echo "STAGE_${STAGE}_STATUS=FAIL"
    echo "REPORT_DIR=$OUT"
    exit 2
fi

###############################################################################
# A. ESMFold closure: recompute executable AST evidence only.
###############################################################################
"$MAIN_PY" - "$PROJECT" >"$OUT/01_esmfold_closure.txt" 2>&1 <<'PY'
import ast, pathlib, re, sys
P=pathlib.Path(sys.argv[1]).resolve()
bridge=P/'src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py'
client=P/'src/foldbindrl/runtime/esmfold_resident_worker_client.py'
entry=P/'scripts/run/run_controlled_terminal_only_evaluation.py'
for path in (bridge,client,entry):
    if not path.is_file():
        print(f'MISSING={path}')
        raise SystemExit(2)

def cname(n):
    if isinstance(n, ast.Name): return n.id
    if isinstance(n, ast.Attribute): return cname(n.value)+'.'+n.attr
    return type(n).__name__

def calls(path):
    text=path.read_text(encoding='utf-8',errors='ignore')
    tree=ast.parse(text)
    return text,tree,[(n.lineno,cname(n.func),ast.get_source_segment(text,n) or '') for n in ast.walk(tree) if isinstance(n,ast.Call)]

bt,tree,bc=calls(bridge)
ct,ctree,cc=calls(client)
et,etree,ec=calls(entry)
direct=re.compile(r'(^|\.)(infer|infer_pdb|output_to_pdb|esmfold_v1|load_model|load_from_checkpoint)$|^esm\.pretrained|^torch\.load$',re.I)
bridge_direct=[r for r in bc if direct.search(r[1])]
bridge_proc=[r for r in bc if re.search(r'(^|\.)(Popen|run|check_call|check_output)$',r[1]) and ('subprocess' in r[1] or r[1].endswith('Popen'))]
bridge_adapter=[r for r in bc if r[1].endswith('predict_many_or_request')]
string_hits=[]
for n in ast.walk(tree):
    if isinstance(n,ast.Constant) and isinstance(n.value,str) and 'esm-fold' in n.value.lower():
        string_hits.append((getattr(n,'lineno',0),n.value.strip().splitlines()[0] if n.value.strip() else ''))
client_methods=set()
for n in ast.walk(ctree):
    if isinstance(n,ast.ClassDef):
        names={x.name for x in n.body if isinstance(x,(ast.FunctionDef,ast.AsyncFunctionDef))}
        if 'predict_records' in names and 'start' in names and ({'close','stop','shutdown'} & names):
            client_methods.add(n.name)
entry_ctor=[r for r in ec if r[1].endswith('ESMFoldResidentWorkerClient')]
entry_predict=[r for r in ec if r[1].endswith('predict_records')]
ready=(not bridge_direct and not bridge_proc and bool(bridge_adapter) and bool(string_hits) and bool(client_methods) and bool(entry_ctor) and bool(entry_predict))
print(f'ESMFOLD_BRIDGE_EXECUTABLE_DIRECT_MODEL_CALL_COUNT={len(bridge_direct)}')
print(f'ESMFOLD_BRIDGE_SUBPROCESS_CALL_COUNT={len(bridge_proc)}')
print(f'ESMFOLD_BRIDGE_ADAPTER_PREDICT_CALL_COUNT={len(bridge_adapter)}')
print(f'ESMFOLD_BRIDGE_ESM_FOLD_STRING_LITERAL_COUNT={len(string_hits)}')
for line,text in string_hits:
    print(f'ESMFOLD_FALSE_TRIGGER_SOURCE line={line} text={text[:300]}')
print(f'ESMFOLD_CLIENT_LIFECYCLE_CLASS_COUNT={len(client_methods)}')
print(f'ESMFOLD_ENTRYPOINT_CLIENT_CONSTRUCTOR_CALL_COUNT={len(entry_ctor)}')
print(f'ESMFOLD_ENTRYPOINT_CLIENT_PREDICT_RECORDS_CALL_COUNT={len(entry_predict)}')
print(f'ESMFOLD_R46_R5_FALSE_NEGATIVE_CONFIRMED={str(ready).lower()}')
print(f'ESMFOLD_RUNTIME_CLOSED_FOR_R46_R6={str(ready).lower()}')
PY
ESM_RC=$?

###############################################################################
# B. Exact project Boltz subprocess semantics with Name -> assignment resolution.
###############################################################################
"$MAIN_PY" - "$PROJECT" >"$OUT/02_boltz_project_runner.txt" 2>&1 <<'PY'
import ast, hashlib, pathlib, sys
P=pathlib.Path(sys.argv[1]).resolve()
runner=P/'scripts/run/run_boltz2_complex_workplan.py'
module=P/'src/foldbindrl/workers/boltz2_cli_complex.py'
if not runner.is_file():
    print(f'BOLTZ_RUNNER_MISSING={runner}')
    raise SystemExit(2)
text=runner.read_text(encoding='utf-8',errors='ignore')
tree=ast.parse(text)
print(f'BOLTZ_RUNNER={runner}')
print(f'BOLTZ_RUNNER_SHA256={hashlib.sha256(runner.read_bytes()).hexdigest()}')
if module.is_file():
    print(f'BOLTZ_RUNTIME_MODULE={module}')
    print(f'BOLTZ_RUNTIME_MODULE_SHA256={hashlib.sha256(module.read_bytes()).hexdigest()}')
parent={}
for n in ast.walk(tree):
    for c in ast.iter_child_nodes(n): parent[c]=n

def cname(n):
    if isinstance(n,ast.Name): return n.id
    if isinstance(n,ast.Attribute): return cname(n.value)+'.'+n.attr
    return type(n).__name__

def ancestors(n):
    out=[]
    while n in parent:
        n=parent[n]; out.append(n)
    return out

def owner_function(n):
    for a in ancestors(n):
        if isinstance(a,(ast.FunctionDef,ast.AsyncFunctionDef)): return a
    return None

def loop_depth(n, fn):
    d=0; cur=n
    while cur in parent:
        cur=parent[cur]
        if cur is fn: break
        if isinstance(cur,(ast.For,ast.AsyncFor,ast.While)): d+=1
    return d

def resolve_name_before(fn,name,lineno):
    best=None
    for n in ast.walk(fn):
        if not isinstance(n,(ast.Assign,ast.AnnAssign)) or getattr(n,'lineno',10**9)>=lineno: continue
        targets=n.targets if isinstance(n,ast.Assign) else [n.target]
        value=n.value
        for t in targets:
            if isinstance(t,ast.Name) and t.id==name and (best is None or n.lineno>best[0]):
                best=(n.lineno,value)
    return best

def expr_text(node):
    try: return ast.unparse(node)
    except Exception: return ''

records=[]
for n in ast.walk(tree):
    if not isinstance(n,ast.Call): continue
    callname=cname(n.func)
    if not (callname=='subprocess.run' or callname=='subprocess.Popen'):
        continue
    fn=owner_function(n)
    arg=n.args[0] if n.args else None
    resolved_line=None; resolved=arg
    if isinstance(arg,ast.Name) and fn is not None:
        hit=resolve_name_before(fn,arg.id,n.lineno)
        if hit: resolved_line,resolved=hit
    direct=expr_text(arg) if arg is not None else ''
    resolved_text=expr_text(resolved) if resolved is not None else ''
    low=resolved_text.lower()
    kind='OTHER'
    has_predict=("'predict'" in low or '"predict"' in low)
    if has_predict and ('boltz_executable' in low or 'boltz' in low): kind='INFERENCE'
    if ("'--help'" in low or '"--help"' in low or "'-c'" in low or '"-c"' in low or 'version' in low) and kind!='INFERENCE':
        kind='NONINFERENCE'
    records.append({'line':n.lineno,'call':callname,'function':fn.name if fn else '<module>','loop_depth':loop_depth(n,fn) if fn else 0,'direct':direct,'resolved_line':resolved_line,'resolved':resolved_text,'kind':kind})

for r in records:
    print('PROCESS_CALL ' + ' '.join([
        f"kind={r['kind']}",f"line={r['line']}",f"function={r['function']}",f"loop_depth={r['loop_depth']}",
        f"resolved_assignment_line={r['resolved_line'] if r['resolved_line'] else 0}",
        f"direct={r['direct'][:700]!r}",f"resolved={r['resolved'][:1800]!r}",
    ]))
inf=[r for r in records if r['kind']=='INFERENCE']
non=[r for r in records if r['kind']=='NONINFERENCE']
other=[r for r in records if r['kind']=='OTHER']
mode='WORKPLAN_SCOPED_SINGLE_INFERENCE_PROCESS' if len(inf)==1 and inf[0]['loop_depth']==0 else 'REVIEW_REQUIRED'
print(f'BOLTZ_RUNNER_PROCESS_CALL_COUNT={len(records)}')
print(f'BOLTZ_RUNNER_INFERENCE_PROCESS_CALL_COUNT={len(inf)}')
print(f'BOLTZ_RUNNER_NONINFERENCE_PROCESS_CALL_COUNT={len(non)}')
print(f'BOLTZ_RUNNER_OTHER_PROCESS_CALL_COUNT={len(other)}')
print(f'BOLTZ_SELECTED_WORKPLAN_RUNTIME_MODE_EXACT={mode}')
print(f'BOLTZ_WORKPLAN_BATCHES_PENDING_INPUTS_BEFORE_SINGLE_PROCESS={str(len(inf)==1 and inf[0]["loop_depth"]==0 and "input_root" in inf[0]["resolved"]).lower()}')
print('BOLTZ_CURRENT_RUN_SCOPED_RESIDENT=false')
PY
BPROJ_RC=$?

###############################################################################
# C. Installed Boltz 2.2.1: exact predict callback, load sites, Trainer boundary.
# No import of boltz model modules and no model/checkpoint loading.
###############################################################################
CUDA_VISIBLE_DEVICES="" "$BOLTZ_PY" - "$BOLTZ_BIN" "$OUT" >"$OUT/03_boltz_installed_predict_api.txt" 2>&1 <<'PY'
import ast, hashlib, importlib.metadata as md, pathlib, re, sys
exe=pathlib.Path(sys.argv[1]); out=pathlib.Path(sys.argv[2])
dist=md.distribution('boltz')
print(f'BOLTZ_INSTALLED_VERSION={dist.version}')
eps=[ep for ep in dist.entry_points if ep.group=='console_scripts' and ep.name=='boltz']
print(f'BOLTZ_CONSOLE_ENTRYPOINT_COUNT={len(eps)}')
for ep in eps: print(f'BOLTZ_CONSOLE_ENTRYPOINT={ep.value}')
root=None
for f in dist.files or []:
    s=str(f).replace('\\','/')
    if s.endswith('boltz/__init__.py'):
        root=pathlib.Path(dist.locate_file(f)).resolve().parent; break
print(f'BOLTZ_PACKAGE_ROOT={root if root else ""}')
if root is None: raise SystemExit(2)
main=root/'main.py'
if not main.is_file(): print(f'BOLTZ_MAIN_MISSING={main}'); raise SystemExit(3)
text=main.read_text(encoding='utf-8',errors='ignore'); tree=ast.parse(text)
print(f'BOLTZ_MAIN={main}')
print(f'BOLTZ_MAIN_SHA256={hashlib.sha256(main.read_bytes()).hexdigest()}')

def cname(n):
    if isinstance(n,ast.Name): return n.id
    if isinstance(n,ast.Attribute): return cname(n.value)+'.'+n.attr
    return type(n).__name__

predict_nodes=[n for n in tree.body if isinstance(n,(ast.FunctionDef,ast.AsyncFunctionDef)) and n.name=='predict']
print(f'BOLTZ_TOPLEVEL_PREDICT_FUNCTION_COUNT={len(predict_nodes)}')
if not predict_nodes: raise SystemExit(4)
pred=predict_nodes[0]; end=getattr(pred,'end_lineno',pred.lineno)
print(f'BOLTZ_PREDICT_SOURCE_RANGE={pred.lineno}:{end}')
source='\n'.join(text.splitlines()[pred.lineno-1:end])+'\n'
(out/'boltz_predict_source_excerpt.py').write_text(source,encoding='utf-8')
print(f'BOLTZ_PREDICT_SOURCE_SHA256={hashlib.sha256(source.encode()).hexdigest()}')
loads=[]; trainer_ctor=[]; trainer_predict=[]; model_refs=[]
for n in ast.walk(pred):
    if not isinstance(n,ast.Call): continue
    name=cname(n.func); seg=ast.get_source_segment(text,n) or ''
    if name.endswith('load_from_checkpoint') or name=='torch.load' or name.endswith('.load_state_dict'): loads.append((n.lineno,name,seg))
    if name.endswith('Trainer') or name=='Trainer': trainer_ctor.append((n.lineno,name,seg))
    if name.endswith('.predict') and ('trainer' in name.lower() or 'trainer' in seg.lower()): trainer_predict.append((n.lineno,name,seg))
    if re.search(r'Boltz1|Boltz2|model_cls|model_module',seg): model_refs.append((n.lineno,name,seg))
print(f'BOLTZ_PREDICT_MODEL_LOAD_CALL_COUNT={len(loads)}')
print(f'BOLTZ_PREDICT_TRAINER_CONSTRUCTOR_COUNT={len(trainer_ctor)}')
print(f'BOLTZ_PREDICT_TRAINER_PREDICT_CALL_COUNT={len(trainer_predict)}')
for tag,rows in [('PREDICT_MODEL_LOAD',loads),('PREDICT_TRAINER_CTOR',trainer_ctor),('PREDICT_TRAINER_PREDICT',trainer_predict),('PREDICT_MODEL_REF',model_refs[:30])]:
    for line,name,seg in rows:
        print(f'{tag} line={line} call={name} text={" ".join(seg.split())[:1800]}')

all_sites=[]
for path in root.rglob('*.py'):
    try: t=path.read_text(encoding='utf-8',errors='ignore'); tr=ast.parse(t)
    except Exception: continue
    parent={}
    for n in ast.walk(tr):
        for c in ast.iter_child_nodes(n): parent[c]=n
    for n in ast.walk(tr):
        if not isinstance(n,ast.Call): continue
        name=cname(n.func)
        if not (name.endswith('load_from_checkpoint') or name=='torch.load' or name.endswith('.load_state_dict')): continue
        owner='<module>'; cur=n
        while cur in parent:
            cur=parent[cur]
            if isinstance(cur,(ast.FunctionDef,ast.AsyncFunctionDef,ast.ClassDef)): owner=cur.name; break
        all_sites.append((path,n.lineno,name,owner,ast.get_source_segment(t,n) or ''))
print(f'BOLTZ_PACKAGE_MODEL_LOAD_CALLSITE_COUNT={len(all_sites)}')
with (out/'boltz_model_load_callsites.txt').open('w',encoding='utf-8') as h:
    for path,line,name,owner,seg in all_sites:
        row=f'{path}:{line} owner={owner} call={name} text={" ".join(seg.split())[:2400]}'
        print('MODEL_LOAD_SITE '+row); h.write(row+'\n')
ready=(dist.version=='2.2.1' and len(predict_nodes)==1 and len(loads)>=1 and len(trainer_predict)>=1)
print(f'BOLTZ_INSTALLED_PREDICT_MODEL_LIFECYCLE_RESOLVED={str(ready).lower()}')
print(f'BOLTZ_RESIDENT_EXTRACTION_REQUIRES_INPROCESS_MODEL_RETENTION={str(ready).lower()}')
PY
BAPI_RC=$?

###############################################################################
# D. Resolve current run-level integration owner candidates and artifact seam.
###############################################################################
"$MAIN_PY" - "$PROJECT" >"$OUT/04_run_lifecycle_owner.txt" 2>&1 <<'PY'
import ast, pathlib, re, sys
P=pathlib.Path(sys.argv[1]).resolve()
files=[]
for root in (P/'src',P/'scripts'):
    if root.is_dir(): files.extend(root.rglob('*.py'))
terms=('build_run_scoped_resident_esmfold_adapter','TerminalDynamicArtifactProvenancePlanner','--boltz-run-artifact','run_boltz2_complex_workplan','Boltz2EvidenceStore','current_run_boltz_artifact_bound','terminal_post_esmfold_downstream_adapter')
refs=[]
for path in files:
    try: lines=path.read_text(encoding='utf-8',errors='ignore').splitlines()
    except OSError: continue
    for i,line in enumerate(lines,1):
        if any(t.lower() in line.lower() for t in terms): refs.append((path,i,line.strip()))
print(f'BOLTZ_RUN_LIFECYCLE_REFERENCE_COUNT={len(refs)}')
for path,i,line in refs[:220]: print(f'LIFECYCLE_REF {path.relative_to(P)}:{i} {line[:700]}')
entry=P/'scripts/run/run_controlled_terminal_only_evaluation.py'; entry_score=0
if entry.is_file():
    text=entry.read_text(encoding='utf-8',errors='ignore')
    for token,weight in [('build_run_scoped_resident_esmfold_adapter',5),('TerminalDynamicArtifactProvenancePlanner',4),('terminal_workplan',2),('downstream',2),('finally',1),('close(',1)]:
        if token in text: entry_score+=weight
print(f'BOLTZ_PRIMARY_RUN_OWNER_CANDIDATE={"scripts/run/run_controlled_terminal_only_evaluation.py" if entry.is_file() else ""}')
print(f'BOLTZ_PRIMARY_RUN_OWNER_EVIDENCE_SCORE={entry_score}')
print(f'BOLTZ_PRIMARY_RUN_OWNER_EXISTS={str(entry.is_file()).lower()}')
candidates=[]
for path in files:
    try: text=path.read_text(encoding='utf-8',errors='ignore'); tree=ast.parse(text)
    except Exception: continue
    has_finally=any(isinstance(n,ast.Try) and n.finalbody for n in ast.walk(tree))
    has_close=bool(re.search(r'\.close\s*\(',text)); has_terminal=bool(re.search(r'terminal|workplan|resident',text,re.I))
    if has_finally and has_close and has_terminal: candidates.append(path)
print(f'RUN_LIFECYCLE_FINALLY_CLOSE_CANDIDATE_COUNT={len(candidates)}')
for path in candidates[:80]: print(f'RUN_LIFECYCLE_CANDIDATE={path.relative_to(P)}')
PY
OWNER_RC=$?

###############################################################################
# E. FoldBindRL_next isolation contract:
#    - old /public/ldx/x_proj/FoldBindRL runtime/cache/results are forbidden;
#    - conda/runtime executables may be reused;
#    - all generated requests/results/artifacts/caches belong to FoldBindRL_next.
###############################################################################
"$MAIN_PY" - "$PROJECT" "$MAIN_PY" "$ESMFOLD_PY" "$BOLTZ_PY" "$BOLTZ_BIN" "$DSSP_BIN" \
>"$OUT/05_foldbindrl_next_isolation_contract.txt" 2>&1 <<'PY'
import pathlib, re, sys

P = pathlib.Path(sys.argv[1]).resolve()
main_py = pathlib.Path(sys.argv[2]).resolve()
esm_py = pathlib.Path(sys.argv[3]).resolve()
boltz_py = pathlib.Path(sys.argv[4]).resolve()
boltz_bin = pathlib.Path(sys.argv[5]).resolve()
dssp_bin = pathlib.Path(sys.argv[6]).resolve()

OLD = pathlib.Path("/public/ldx/x_proj/FoldBindRL")
ENV_ROOT = pathlib.Path("/public/ldx/program/miniconda3/envs")

print(f"FOLDBINDRL_NEXT_PROJECT_ROOT={P}")
print(f"FOLDBINDRL_NEXT_PROJECT_ROOT_EXACT={str(str(P) == '/public/ldx/x_proj/FoldBindRL_next').lower()}")
print("OLD_FOLDBINDRL_PROJECT_RUNTIME_REUSE_ALLOWED=false")
print("OLD_FOLDBINDRL_PROJECT_DATA_REUSE_ALLOWED=false")
print("OLD_FOLDBINDRL_PROJECT_CACHE_REUSE_ALLOWED=false")
print("OLD_FOLDBINDRL_PROJECT_RESULT_REUSE_ALLOWED=false")
print("CONDA_RUNTIME_ENV_REUSE_ALLOWED=true")

runtime_paths = {
    "MAIN_PYTHON": main_py,
    "ESMFOLD_PYTHON": esm_py,
    "BOLTZ_PYTHON": boltz_py,
    "BOLTZ_EXECUTABLE": boltz_bin,
    "DSSP_EXECUTABLE": dssp_bin,
}
env_ok = True
for name, path in runtime_paths.items():
    under_env = False
    try:
        path.relative_to(ENV_ROOT)
        under_env = True
    except ValueError:
        pass
    exists = path.is_file()
    print(f"{name}={path}")
    print(f"{name}_EXISTS={str(exists).lower()}")
    print(f"{name}_UNDER_CONDA_ENV_ROOT={str(under_env).lower()}")
    env_ok = env_ok and exists and under_env

print(f"EXTERNAL_RUNTIME_ENVIRONMENT_CONTRACT_READY={str(env_ok).lower()}")

# Runtime-relevant project sources only. Historical diagnostics are not runtime blockers.
roots = [
    P / "src",
    P / "scripts" / "run",
    P / "scripts" / "workers",
    P / "scripts" / "data",
    P / "configs",
]
old_project_pattern = re.compile(r"/public/ldx/x_proj/FoldBindRL(?:/|$)")
old_data_pattern = re.compile(
    r"/public/ldx/x_proj/FoldBindRL/(?:outputs|cache|results|runs|data)(?:/|$)",
    re.I,
)
refs = []
data_refs = []
for root in roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        try:
            if path.stat().st_size > 5_000_000:
                continue
            lines = path.read_text(encoding="utf-8", errors="ignore").splitlines()
        except OSError:
            continue
        for i, line in enumerate(lines, 1):
            if old_project_pattern.search(line):
                refs.append((path, i, line.strip()))
            if old_data_pattern.search(line):
                data_refs.append((path, i, line.strip()))

print(f"OLD_FOLDBINDRL_RUNTIME_REFERENCE_COUNT={len(refs)}")
for path, i, line in refs[:120]:
    print(f"OLD_RUNTIME_REF {path.relative_to(P)}:{i} {line[:800]}")
print(f"OLD_FOLDBINDRL_DATA_REFERENCE_COUNT={len(data_refs)}")
for path, i, line in data_refs[:120]:
    print(f"OLD_DATA_REF {path.relative_to(P)}:{i} {line[:800]}")

project_local = (len(refs) == 0 and len(data_refs) == 0)
print(f"FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY={str(project_local).lower()}")

# Local Boltz immutable asset cache. We only inspect FoldBindRL_next.
local_cache = P / "cache" / "boltz2"
ckpt = local_cache / "boltz2_conf.ckpt"
mols = local_cache / "mols.tar"
local_asset_ready = ckpt.is_file() and mols.is_file()

print(f"BOLTZ_NEXT_LOCAL_ASSET_CACHE={local_cache}")
print(f"BOLTZ_NEXT_LOCAL_ASSET_CACHE_EXISTS={str(local_cache.is_dir()).lower()}")
print(f"BOLTZ_NEXT_LOCAL_CKPT={ckpt}")
print(f"BOLTZ_NEXT_LOCAL_CKPT_EXISTS={str(ckpt.is_file()).lower()}")
print(f"BOLTZ_NEXT_LOCAL_CKPT_SIZE={ckpt.stat().st_size if ckpt.is_file() else 0}")
print(f"BOLTZ_NEXT_LOCAL_MOLS={mols}")
print(f"BOLTZ_NEXT_LOCAL_MOLS_EXISTS={str(mols.is_file()).lower()}")
print(f"BOLTZ_NEXT_LOCAL_MOLS_SIZE={mols.stat().st_size if mols.is_file() else 0}")
print(f"BOLTZ_NEXT_LOCAL_ASSET_CACHE_READY={str(local_asset_ready).lower()}")
print(f"BOLTZ_NEXT_LOCAL_ASSET_INITIALIZATION_REQUIRED={str(not local_asset_ready).lower()}")

# Freeze generated-data locations for later implementation/smoke.
generated_roots = {
    "BOLTZ_GENERATED_RUN_ROOT": P / "outputs" / "runs",
    "BOLTZ_GENERATED_CACHE_ROOT": P / "outputs" / "cache" / "boltz2_resident",
    "BOLTZ_GENERATED_DIAGNOSTIC_ROOT": P / "outputs" / "diagnostics",
}
for name, path in generated_roots.items():
    print(f"{name}={path}")
    try:
        path.resolve().relative_to(P)
        under_project = True
    except ValueError:
        under_project = False
    print(f"{name}_UNDER_FOLDBINDRL_NEXT={str(under_project).lower()}")

print("BOLTZ_GENERATED_RESULTS_MUST_BE_PROJECT_LOCAL=true")
print("BOLTZ_GENERATED_REQUESTS_MUST_BE_PROJECT_LOCAL=true")
print("BOLTZ_GENERATED_RUNTIME_CACHE_MUST_BE_PROJECT_LOCAL=true")
print("BOLTZ_OLD_PROJECT_SYMLINK_FORBIDDEN=true")
print("BOLTZ_OLD_PROJECT_RUNTIME_READ_FORBIDDEN=true")
print("BOLTZ_OLD_PROJECT_RUNTIME_WRITE_FORBIDDEN=true")
print("BOLTZ_SILENT_NETWORK_DOWNLOAD_MUST_REMAIN_FORBIDDEN=true")

# Asset readiness is intentionally separate from source implementation readiness.
# R46_R6 is nonexecuting and may proceed even when local immutable assets still need staging.
print(f"FIRST_REAL_BOLTZ_SMOKE_ASSET_READY={str(local_asset_ready).lower()}")
PY
ISOLATION_RC=$?

ESM_READY=$(grep -E '^ESMFOLD_RUNTIME_CLOSED_FOR_R46_R6=' "$OUT/01_esmfold_closure.txt" | tail -1 | cut -d= -f2 || true)
BMODE=$(grep -E '^BOLTZ_SELECTED_WORKPLAN_RUNTIME_MODE_EXACT=' "$OUT/02_boltz_project_runner.txt" | tail -1 | cut -d= -f2- || true)
BLIFE=$(grep -E '^BOLTZ_INSTALLED_PREDICT_MODEL_LIFECYCLE_RESOLVED=' "$OUT/03_boltz_installed_predict_api.txt" | tail -1 | cut -d= -f2 || true)
OWNER=$(grep -E '^BOLTZ_PRIMARY_RUN_OWNER_EXISTS=' "$OUT/04_run_lifecycle_owner.txt" | tail -1 | cut -d= -f2 || true)
ISOLATION=$(grep -E '^FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY=' "$OUT/05_foldbindrl_next_isolation_contract.txt" | tail -1 | cut -d= -f2 || true)
ENV_READY=$(grep -E '^EXTERNAL_RUNTIME_ENVIRONMENT_CONTRACT_READY=' "$OUT/05_foldbindrl_next_isolation_contract.txt" | tail -1 | cut -d= -f2 || true)
ASSET_READY=$(grep -E '^FIRST_REAL_BOLTZ_SMOKE_ASSET_READY=' "$OUT/05_foldbindrl_next_isolation_contract.txt" | tail -1 | cut -d= -f2 || true)
IMPLEMENT_READY=false
if [ "$ESM_READY" = true ] && [ "$BMODE" = WORKPLAN_SCOPED_SINGLE_INFERENCE_PROCESS ] && [ "$BLIFE" = true ] && [ "$OWNER" = true ] && [ "$ISOLATION" = true ] && [ "$ENV_READY" = true ]; then
    IMPLEMENT_READY=true
fi
if [ "$ESM_RC" -ne 0 ] || [ "$BPROJ_RC" -ne 0 ] || [ "$BAPI_RC" -ne 0 ] || [ "$OWNER_RC" -ne 0 ] || [ "$ISOLATION_RC" -ne 0 ]; then status=REVIEW; fi

{
    echo "CLASSIFICATION=R46_R5B1_ESMFOLD_CLOSED_BOLTZ_RUNTIME_SEAM_AUDITED_FOLDBINDRL_NEXT_PROJECT_ISOLATION_ENFORCED"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "PROJECT_DIAGNOSTIC_OUTPUT_WRITTEN=true"
    echo "OLD_FOLDBINDRL_PROJECT_DATA_USED=false"
    echo "GPU_USED=false"
    echo "ESMFOLD_MODEL_LOADED=false"
    echo "ESMFOLD_INFERENCE_EXECUTED=false"
    echo "BOLTZ_MODEL_LOADED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "MCTS_USED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"
    grep -E '^(ESMFOLD_R46_R5_FALSE_NEGATIVE_CONFIRMED|ESMFOLD_RUNTIME_CLOSED_FOR_R46_R6)=' "$OUT/01_esmfold_closure.txt" || true
    grep -E '^(BOLTZ_RUNNER_INFERENCE_PROCESS_CALL_COUNT|BOLTZ_RUNNER_NONINFERENCE_PROCESS_CALL_COUNT|BOLTZ_SELECTED_WORKPLAN_RUNTIME_MODE_EXACT|BOLTZ_WORKPLAN_BATCHES_PENDING_INPUTS_BEFORE_SINGLE_PROCESS|BOLTZ_CURRENT_RUN_SCOPED_RESIDENT)=' "$OUT/02_boltz_project_runner.txt" || true
    grep -E '^(BOLTZ_INSTALLED_VERSION|BOLTZ_CONSOLE_ENTRYPOINT|BOLTZ_PREDICT_SOURCE_RANGE|BOLTZ_PREDICT_MODEL_LOAD_CALL_COUNT|BOLTZ_PREDICT_TRAINER_CONSTRUCTOR_COUNT|BOLTZ_PREDICT_TRAINER_PREDICT_CALL_COUNT|BOLTZ_PACKAGE_MODEL_LOAD_CALLSITE_COUNT|BOLTZ_INSTALLED_PREDICT_MODEL_LIFECYCLE_RESOLVED|BOLTZ_RESIDENT_EXTRACTION_REQUIRES_INPROCESS_MODEL_RETENTION)=' "$OUT/03_boltz_installed_predict_api.txt" || true
    grep -E '^(BOLTZ_PRIMARY_RUN_OWNER_CANDIDATE|BOLTZ_PRIMARY_RUN_OWNER_EVIDENCE_SCORE|BOLTZ_PRIMARY_RUN_OWNER_EXISTS|RUN_LIFECYCLE_FINALLY_CLOSE_CANDIDATE_COUNT)=' "$OUT/04_run_lifecycle_owner.txt" || true
    grep -E '^(FOLDBINDRL_NEXT_PROJECT_ROOT_EXACT|EXTERNAL_RUNTIME_ENVIRONMENT_CONTRACT_READY|OLD_FOLDBINDRL_RUNTIME_REFERENCE_COUNT|OLD_FOLDBINDRL_DATA_REFERENCE_COUNT|FOLDBINDRL_NEXT_RUNTIME_PROJECT_ISOLATION_READY|BOLTZ_NEXT_LOCAL_ASSET_CACHE_READY|BOLTZ_NEXT_LOCAL_ASSET_INITIALIZATION_REQUIRED|FIRST_REAL_BOLTZ_SMOKE_ASSET_READY|BOLTZ_GENERATED_RESULTS_MUST_BE_PROJECT_LOCAL|BOLTZ_OLD_PROJECT_SYMLINK_FORBIDDEN|BOLTZ_SILENT_NETWORK_DOWNLOAD_MUST_REMAIN_FORBIDDEN)=' "$OUT/05_foldbindrl_next_isolation_contract.txt" || true
    echo "R46_R6_SOURCE_IMPLEMENTATION_INPUTS_READY=$IMPLEMENT_READY"
    echo "FIRST_REAL_BOLTZ_SMOKE_ASSET_READY=${ASSET_READY:-false}"
    if [ "$IMPLEMENT_READY" = true ]; then
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R6_BACKUP_IMPLEMENT_PROJECT_LOCAL_RUN_SCOPED_RESIDENT_BOLTZ_WORKER_CLIENT_ARTIFACT_ADAPTER_AND_RUN_OWNER_BINDING_NONEXECUTING"
    else
        echo "NEXT=R46_R5B1_REVIEW_REPORT_DETAILS_BEFORE_SOURCE_MODIFICATION"
    fi
    echo "STAGE_${STAGE}_STATUS=$status"
    echo "REPORT_DIR=$OUT"
    echo "BOLTZ_PREDICT_SOURCE_EXCERPT=$OUT/boltz_predict_source_excerpt.py"
    echo "BOLTZ_MODEL_LOAD_CALLSITES=$OUT/boltz_model_load_callsites.txt"
} | tee "$OUT/summary.txt"
