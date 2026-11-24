#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R11"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_native_backup_owner_and_reward_scale_audit_${STAMP}"
REPORT="$OUT/r46_r11_audit.json"
DETAILS="$OUT/r46_r11_details.txt"
mkdir -p "$OUT"

fail(){ echo "ERROR=$2"; exit "$1"; }

LATEST_R10="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R10_exactly_once_native_backup_precheck_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R10" ] || fail 2 "R46_R10_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"
grep -q '^R46_R11_NATIVE_BACKUP_BINDING_AUDIT_INPUT_READY=true$' "$LATEST_R10" \
  || fail 2 "R46_R11_INPUT_NOT_READY"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$TERMINAL" >"$REPORT" <<'PY'
from __future__ import annotations
import ast, dataclasses, hashlib, importlib, inspect, json, pathlib, sys
from collections import defaultdict

P = pathlib.Path(sys.argv[1]).resolve()
T = pathlib.Path(sys.argv[2]).resolve()
sys.path.insert(0, str(P/"src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

raw = json.loads(T.read_text())
T, term = load_content_addressed(T, raw["contract"])
if term.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal artifact not pending ledger commit")
if int(term.get("native_terminal_tree_backup_count",-1)) != 0:
    raise RuntimeError("terminal artifact already backed up")

# ---------- reward audit ----------
reward_src = P/"src/foldbindrl/terminal/production_terminal_evaluator.py"
source = reward_src.read_text()
tree = ast.parse(source)
reward_lines = []
for i, line in enumerate(source.splitlines(),1):
    if any(k in line.lower() for k in (
        "terminal_reward","backup_value","pass_reward_ready",
        "fail_monomer_gate","fail_complex_validity_gate",
        "weight","scale","clip","floor","ceiling","penalty"
    )):
        reward_lines.append({"line":i,"text":line.rstrip()})

mod = importlib.import_module("foldbindrl.terminal.production_terminal_evaluator")
configs=[]
for name,obj in vars(mod).items():
    if inspect.isclass(obj) and dataclasses.is_dataclass(obj) and "config" in name.lower():
        try:
            inst=obj()
            configs.append({"class":name,"values":dataclasses.asdict(inst)})
        except Exception as e:
            configs.append({"class":name,"error":f"{type(e).__name__}:{e}"})

decisions=term.get("decisions",[])
stats=defaultdict(list)
backup_by_status=defaultdict(list)
for d in decisions:
    s=str(d.get("terminal_status"))
    r=d.get("terminal_reward")
    b=d.get("backup_value")
    if isinstance(r,(int,float)): stats[s].append(float(r))
    if isinstance(b,(int,float)): backup_by_status[s].append(float(b))

reward_stats={}
for s,vals in stats.items():
    reward_stats[s]={
        "n":len(vals),"min":min(vals),"mean":sum(vals)/len(vals),
        "max":max(vals),"values":sorted(vals)
    }

# ---------- native backup / ledger source audit ----------
defs=[]; calls=[]; files=[]
roots=[P/"src/foldbindrl",P/"scripts/run",P/"scripts/data"]
for root in roots:
    if not root.exists(): continue
    for path in root.rglob("*.py"):
        txt=path.read_text(encoding="utf-8",errors="ignore")
        low=txt.lower()
        if not any(k in low for k in (
            "backup_once","native_terminal_tree_backup","pending_backup_payload",
            "pending_ledger_commit","ledger","value_sum","visit_count"
        )):
            continue
        rel=str(path.relative_to(P))
        files.append({"path":rel,"sha256":sha(path)})
        try: tr=ast.parse(txt)
        except Exception: continue
        class_stack=[]
        class V(ast.NodeVisitor):
            def visit_ClassDef(self,node):
                class_stack.append(node.name)
                if any(k in node.name.lower() for k in ("mcts","tree","backup","ledger")):
                    defs.append({"path":rel,"line":node.lineno,"kind":"class",
                                 "owner":node.name,"name":node.name,"signature":None})
                self.generic_visit(node); class_stack.pop()
            def visit_FunctionDef(self,node):
                n=node.name.lower()
                if any(k in n for k in ("backup","ledger","commit","restore","resume","load_tree","continue")):
                    try: sig=ast.unparse(node.args)
                    except Exception: sig="<unparse-failed>"
                    defs.append({"path":rel,"line":node.lineno,
                                 "kind":"method" if class_stack else "function",
                                 "owner":class_stack[-1] if class_stack else None,
                                 "name":node.name,"signature":sig})
                self.generic_visit(node)
            visit_AsyncFunctionDef=visit_FunctionDef
            def visit_Call(self,node):
                try: s=ast.unparse(node)
                except Exception: s=""
                ls=s.lower()
                if "backup_once(" in ls or ".backup(" in ls or ("ledger" in ls and "commit" in ls):
                    calls.append({"path":rel,"line":getattr(node,"lineno",None),
                                  "owner":class_stack[-1] if class_stack else None,
                                  "source":s[:1600]})
                self.generic_visit(node)
        V().visit(tr)

backup_defs=[d for d in defs if "backup" in d["name"].lower()]
ledger_defs=[d for d in defs if "ledger" in d["name"].lower() or "commit" in d["name"].lower()]
resume_defs=[d for d in defs if any(k in d["name"].lower() for k in ("restore","resume","load_tree","continue"))]

def score(d):
    s=0; n=d["name"].lower(); p=d["path"].lower(); o=(d["owner"] or "").lower()
    if n=="backup_once": s+=100
    if "native" in n: s+=30
    if "backup" in n: s+=20
    if "mcts" in o: s+=20
    if "mcts" in p: s+=15
    return s
backup_defs=sorted(backup_defs,key=lambda d:(-score(d),d["path"],d["line"]))
owner=backup_defs[0] if backup_defs else None

result={
 "contract":"r46-r11-native-backup-owner-ledger-and-reward-scale-audit-v1",
 "audit_mode":"READ_ONLY",
 "terminal_artifact":str(T),
 "terminal_status_counts":term.get("terminal_status_counts"),
 "rewarded_candidate_count":term.get("rewarded_candidate_count"),
 "backup_ready_count":term.get("backup_ready_count"),
 "metric_config_fingerprint":term.get("metric_config_fingerprint"),
 "reward_evaluator_source":str(reward_src.relative_to(P)),
 "reward_evaluator_sha256":sha(reward_src),
 "reward_configs":configs,
 "reward_stats_by_status":reward_stats,
 "backup_values_by_status":{k:sorted(v) for k,v in backup_by_status.items()},
 "reward_source_lines":reward_lines,
 "backup_definitions":backup_defs,
 "ledger_definitions":ledger_defs,
 "resume_definitions":resume_defs,
 "backup_calls":calls,
 "selected_native_backup_owner":owner,
 "single_commit_smoke_source_ready":bool(owner and ledger_defs),
 "source_modified":False,"cache_modified":False,
 "tree_modified":False,"ledger_modified":False,
 "native_backup_executed":False,"safe_to_execute_native_backup_now":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))
print("TERMINAL_STATUS_COUNTS="+json.dumps(d["terminal_status_counts"],separators=(",",":")))
print("REWARDED_CANDIDATE_COUNT="+str(d["rewarded_candidate_count"]))
print("BACKUP_READY_COUNT="+str(d["backup_ready_count"]))
print("TERMINAL_METRIC_CONFIG_FINGERPRINT="+str(d["metric_config_fingerprint"]))
print("SINGLE_COMMIT_SMOKE_SOURCE_READY="+str(bool(d["single_commit_smoke_source_ready"])).lower())
o=d.get("selected_native_backup_owner")
if o:
 print("SELECTED_NATIVE_BACKUP_OWNER path=%s line=%s owner=%s name=%s signature=%s"%
       (o["path"],o["line"],o["owner"],o["name"],o["signature"]))
for s,v in sorted(d["reward_stats_by_status"].items()):
 print("REWARD_STATUS status=%s n=%s min=%s mean=%s max=%s values=%s"%
       (s,v["n"],v["min"],v["mean"],v["max"],v["values"]))
for s,v in sorted(d["backup_values_by_status"].items()):
 print("BACKUP_VALUES status=%s values=%s"%(s,v))
for row in d["reward_configs"]:
 print("REWARD_CONFIG class=%s values=%s error=%s"%
       (row.get("class"),json.dumps(row.get("values"),sort_keys=True,separators=(",",":"))
        if row.get("values") is not None else None,row.get("error")))
for row in d["reward_source_lines"]:
 print("REWARD_SOURCE line=%s text=%s"%(row["line"],row["text"]))
for row in d["backup_definitions"][:30]:
 print("BACKUP_DEF path=%s line=%s owner=%s name=%s signature=%s"%
       (row["path"],row["line"],row["owner"],row["name"],row["signature"]))
for row in d["ledger_definitions"][:30]:
 print("LEDGER_DEF path=%s line=%s owner=%s name=%s signature=%s"%
       (row["path"],row["line"],row["owner"],row["name"],row["signature"]))
for row in d["resume_definitions"][:30]:
 print("RESUME_DEF path=%s line=%s owner=%s name=%s signature=%s"%
       (row["path"],row["line"],row["owner"],row["name"],row["signature"]))
for row in d["backup_calls"][:30]:
 print("BACKUP_CALL path=%s line=%s owner=%s source=%s"%
       (row["path"],row["line"],row["owner"],row["source"].replace("\n"," ")))
PY

READY="$(grep '^SINGLE_COMMIT_SMOKE_SOURCE_READY=' "$DETAILS"|tail -1|cut -d= -f2-)"

{
 echo "CLASSIFICATION=R46_R11_EXACT_NATIVE_BACKUP_OWNER_LEDGER_API_AND_TERMINAL_REWARD_SCALE_AUDITED_READ_ONLY"
 echo "AUDIT_MODE=READ_ONLY"
 echo "SOURCE_MODIFIED=false"
 echo "CACHE_MODIFIED=false"
 echo "TREE_MODIFIED=false"
 echo "LEDGER_MODIFIED=false"
 echo "NATIVE_BACKUP_EXECUTED=false"
 echo "MCTS_CONTINUATION_STARTED=false"
 echo "REPLAY_MODIFIED=false"
 echo "TRAINING_STARTED=false"
 grep -E '^(TERMINAL_STATUS_COUNTS|REWARDED_CANDIDATE_COUNT|BACKUP_READY_COUNT|TERMINAL_METRIC_CONFIG_FINGERPRINT|SINGLE_COMMIT_SMOKE_SOURCE_READY|SELECTED_NATIVE_BACKUP_OWNER|REWARD_STATUS|BACKUP_VALUES|REWARD_CONFIG|BACKUP_DEF|LEDGER_DEF|RESUME_DEF|BACKUP_CALL)' "$DETAILS" || true
 echo "SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW=false"
 if [ "$READY" = true ]; then
   echo "R46_R12_SINGLE_NATIVE_BACKUP_COMMIT_SMOKE_INPUT_READY=true"
   echo "NEXT=R46_R12_BUILD_ONE_TERMINAL_EVENT_EXACTLY_ONCE_NATIVE_BACKUP_COMMIT_SMOKE_WITH_TREE_AND_LEDGER_BEFORE_AFTER_AUDIT"
 else
   echo "R46_R12_SINGLE_NATIVE_BACKUP_COMMIT_SMOKE_INPUT_READY=false"
   echo "NEXT=R46_R11_R1_REVIEW_NATIVE_BACKUP_OWNER_OR_LEDGER_API_GAP"
 fi
 echo "STAGE_120F30E_R9F_C3_R8C13_R46_R11_STATUS=PASS"
 echo "REPORT=$REPORT"
 echo "DETAILS=$DETAILS"
 echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
