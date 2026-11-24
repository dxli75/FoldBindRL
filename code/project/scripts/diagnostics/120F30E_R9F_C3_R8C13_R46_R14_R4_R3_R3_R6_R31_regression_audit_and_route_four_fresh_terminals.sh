#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R31"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_audit_formal_and_route_terminals_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r31_terminal_route_audit.json"
ROUTE_PLAN="$OUT/wave4_four_fresh_terminal_route_plan.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r31_details.txt"

FORMAL="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"

EXPECTED_FORMAL_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_OLD_FORMAL_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"

EXPECTED_CURRENT_LEDGER_SHA="109f26146acfbee43bd68791e1454b0f1270bdcb9ddfdd2374794e85c4489351"
EXPECTED_SOURCE_LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"

mkdir -p "$OUT"

fail(){ local rc="$1"; shift; echo "ERROR=$*"; exit "$rc"; }

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
}

R30_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R30_patch_formal_runner_authority_*')"
R29_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R29_audit_formal_runner_migration_*')"
R28_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R28_audit_env_bound_wave4_frontier_*')"

[ -n "$R30_DIR" ] && [ -d "$R30_DIR" ] || fail 2 "R30_DIR_NOT_FOUND"
[ -n "$R29_DIR" ] && [ -d "$R29_DIR" ] || fail 2 "R29_DIR_NOT_FOUND"
[ -n "$R28_DIR" ] && [ -d "$R28_DIR" ] || fail 2 "R28_DIR_NOT_FOUND"

R30_REPORT="$R30_DIR/r46_r14_r4_r3_r3_r6_r30_patch.json"
R30_BACKUP="$R30_DIR/run_gpu3_interleaved_continuation_wave.py.before"
R29_FIXTURE="$R29_DIR/wave4_runtime_verified_fixture.json"
R29_REPORT="$R29_DIR/r46_r14_r4_r3_r3_r6_r29_formal_runner_migration.json"
R28_REPORT="$R28_DIR/r46_r14_r4_r3_r3_r6_r28_wave4_frontier_audit.json"

CURRENT_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/${EXPECTED_CURRENT_LEDGER_SHA}.json"
SOURCE_LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/${EXPECTED_SOURCE_LEDGER_SHA}.json"

for f in "$FORMAL" "$CANARY" "$R30_REPORT" "$R30_BACKUP" "$R29_FIXTURE" \
         "$R29_REPORT" "$R28_REPORT" "$CURRENT_LEDGER" "$SOURCE_LEDGER" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$FORMAL" | awk '{print $1}')" = "$EXPECTED_FORMAL_SHA" ] || fail 2 "FORMAL_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$R30_BACKUP" | awk '{print $1}')" = "$EXPECTED_OLD_FORMAL_SHA" ] || fail 2 "R30_BACKUP_SHA_DIFFERS"
[ "$(sha256sum "$CURRENT_LEDGER" | awk '{print $1}')" = "$EXPECTED_CURRENT_LEDGER_SHA" ] || fail 2 "CURRENT_LEDGER_SHA_DIFFERS"
[ "$(sha256sum "$SOURCE_LEDGER" | awk '{print $1}')" = "$EXPECTED_SOURCE_LEDGER_SHA" ] || fail 2 "SOURCE_LEDGER_SHA_DIFFERS"

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$FORMAL" "$CANARY" "$R30_REPORT" "$R29_FIXTURE" \
  "$R29_REPORT" "$R28_REPORT" "$SOURCE_LEDGER" "$CURRENT_LEDGER" \
  "$ROUTE_PLAN" >"$REPORT" <<'PY_AUDIT'
from __future__ import annotations
import ast, collections, hashlib, json, os, pathlib, re, sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
FORMAL=pathlib.Path(sys.argv[2]).resolve()
CANARY=pathlib.Path(sys.argv[3]).resolve()
R30=pathlib.Path(sys.argv[4]).resolve()
FIXTURE=pathlib.Path(sys.argv[5]).resolve()
R29=pathlib.Path(sys.argv[6]).resolve()
R28=pathlib.Path(sys.argv[7]).resolve()
SOURCE_LEDGER=pathlib.Path(sys.argv[8]).resolve()
CURRENT_LEDGER=pathlib.Path(sys.argv[9]).resolve()
ROUTE_PLAN=pathlib.Path(sys.argv[10]).resolve()

FEATURES=(
 "has_latest_snapshot_manifest",
 "has_snapshot_document_workplan_binding",
 "has_snapshot_document_checkpoint_binding",
 "has_snapshot_start_visit_authority",
 "audit_wave_reuse_uses_wave_start_snapshots",
 "continuation_input_visits_use_wave_start_snapshots",
)

def obj(path):
    v=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(v,dict): raise RuntimeError(f"expected object: {path}")
    return v
def sha(path): return hashlib.sha256(path.read_bytes()).hexdigest()
def canon(v): return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
def fp(v): return hashlib.sha256(canon(v)).hexdigest()
def parse_compile(path):
    text=path.read_text(encoding="utf-8",errors="ignore")
    tree=ast.parse(text,filename=str(path)); compile(tree,str(path),"exec")
    return text,tree
def flags(text):
    return {
      "has_latest_snapshot_manifest":
        "--latest-snapshot-manifest" in text or "latest_snapshot_manifest" in text,
      "has_snapshot_document_workplan_binding":
        'document["search_workplan_sha256"]' in text or "document['search_workplan_sha256']" in text,
      "has_snapshot_document_checkpoint_binding":
        'document["checkpoint_sha256"]' in text or "document['checkpoint_sha256']" in text,
      "has_snapshot_start_visit_authority":
        "_r46_snapshot_root_visits" in text and "restored_start_visit_counts" in text,
      "audit_wave_reuse_uses_wave_start_snapshots":
        "committed_snapshots=wave_start_snapshots" in text,
      "continuation_input_visits_use_wave_start_snapshots":
        "input_root_visit_counts" in text and "for row in wave_start_snapshots" in text,
    }

def list_dict_paths(value:Any,path=()):
    rows=[]
    if isinstance(value,dict):
        for k,v in value.items():
            rows.extend(list_dict_paths(v,path+(str(k),)))
    elif isinstance(value,list):
        if all(isinstance(x,dict) for x in value):
            rows.append((path,value))
        for i,v in enumerate(value):
            rows.extend(list_dict_paths(v,path+(str(i),)))
    return rows

def row_counter(rows):
    return collections.Counter(hashlib.sha256(canon(row)).hexdigest() for row in rows)

def row_delta(old_rows,new_rows):
    oldc=row_counter(old_rows); newc=row_counter(new_rows)
    if any(newc[k] < v for k,v in oldc.items()):
        return None
    need=newc-oldc
    out=[]
    seen=collections.Counter()
    for row in new_rows:
        h=hashlib.sha256(canon(row)).hexdigest()
        if seen[h] < need[h]:
            out.append(row); seen[h]+=1
    return out

def compact_identity(row):
    preferred=(
      "request_id","candidate_id","terminal_request_id","terminal_candidate_id",
      "event_id","root_id","node_id","context_id","sequence","sequence_sha256",
      "candidate_fingerprint","request_fingerprint","terminal_candidate_fingerprint",
      "scaffold_id","pose_id","remaining_budget",
    )
    ident={}
    for key in preferred:
        if key in row and isinstance(row[key],(str,int,float,bool)):
            ident[key]=row[key]
    if not ident:
        for k,v in row.items():
            if isinstance(v,(str,int,float,bool)) and (
                k.endswith("_id") or "fingerprint" in k or "sequence" in k
            ):
                ident[k]=v
    return ident

def source_hits(needles):
    hits=[]
    for base in (P/"src",P/"scripts"):
        if not base.exists(): continue
        for path in base.rglob("*"):
            if not path.is_file() or path.suffix not in (".py",".sh"):
                continue
            try:
                if path.stat().st_size > 8_000_000: continue
                text=path.read_text(encoding="utf-8",errors="ignore")
            except Exception:
                continue
            matched=[n for n in needles if n and n in text]
            if not matched: continue
            lines=[]
            for i,line in enumerate(text.splitlines(),1):
                if any(n in line for n in matched):
                    lines.append({"line":i,"text":line[:5000]})
            score=0
            low=text.lower()
            if ledger_contract and ledger_contract in text: score+=20
            if "NEW_TERMINAL_PORTFOLIO" in text: score+=12
            if "terminal_candidate_ledger" in text: score+=10
            if "terminal-candidate-ledger" in text: score+=10
            if "terminal portfolio" in low or "terminal_portfolio" in low: score+=8
            if "esmfold" in low: score+=3
            if "monomer" in low: score+=3
            if "boltz" in low: score+=3
            if "pending backup" in low or "pending_backup" in low: score+=3
            if "native backup" in low or "native_backup" in low: score+=2
            hits.append({
              "path":str(path.resolve()),"sha256":sha(path),
              "matched_terms":matched,"score":score,"match_lines":lines[:100],
            })
    hits.sort(key=lambda r:(-r["score"],r["path"]))
    return hits

def argparse_for(path):
    if pathlib.Path(path).suffix!=".py": return []
    text=pathlib.Path(path).read_text(encoding="utf-8",errors="ignore")
    try: tree=ast.parse(text)
    except SyntaxError: return []
    rows=[]
    for n in ast.walk(tree):
        if not isinstance(n,ast.Call): continue
        try: fn=ast.unparse(n.func)
        except Exception: continue
        if not fn.endswith(".add_argument"): continue
        names=[]
        for a in n.args:
            if isinstance(a,ast.Constant) and isinstance(a.value,str): names.append(a.value)
        rows.append({"line":n.lineno,"names":names,"source":ast.get_source_segment(text,n) or ast.unparse(n)})
    return sorted(rows,key=lambda x:x["line"])

if os.environ.get("CUDA_VISIBLE_DEVICES","")!="":
    raise RuntimeError("R31 must run CUDA hidden")

formal_text,_=parse_compile(FORMAL)
canary_text,_=parse_compile(CANARY)
if FORMAL.read_bytes()!=CANARY.read_bytes():
    raise RuntimeError("patched formal runner is not byte-identical to validated canary")
formal_flags=flags(formal_text)
if not all(formal_flags.values()):
    raise RuntimeError(f"formal runner authority regression: {formal_flags}")

r30=obj(R30); fixture=obj(FIXTURE); r29=obj(R29); r28=obj(R28)
source_ledger=obj(SOURCE_LEDGER); current_ledger=obj(CURRENT_LEDGER)

if r30.get("classification") != (
 "FORMAL_RUNNER_PATCHED_WITH_ALL_SIX_VALIDATED_AUTHORITY_FEATURES_"
 "NO_EXECUTION_TERMINAL_BARRIER_REMAINS_ACTIVE"
):
    raise RuntimeError("R30 classification differs")
if r30.get("terminal_barrier",{}).get("formal_continuation_execution_allowed") is not False:
    raise RuntimeError("R30 terminal barrier differs")
if fixture.get("terminal_barrier",{}).get("fresh_terminal_request_count") != 4:
    raise RuntimeError("R29 fixture fresh terminal count differs")
if fixture.get("terminal_barrier",{}).get("candidate_ledger_issued_count_before") != 7:
    raise RuntimeError("fixture ledger before differs")
if fixture.get("terminal_barrier",{}).get("candidate_ledger_issued_count_after") != 11:
    raise RuntimeError("fixture ledger after differs")
if fixture.get("terminal_barrier",{}).get("preserved_native_terminal_backup_count") != 7:
    raise RuntimeError("fixture backup count differs")
if fixture.get("terminal_barrier",{}).get("next_stage") != "NEW_TERMINAL_PORTFOLIO":
    raise RuntimeError("fixture next stage differs")

# Find the unique list-of-dict container whose old 7 records are a multiset subset
# of the new 11 records, with exactly four new rows.
old_lists={p:rows for p,rows in list_dict_paths(source_ledger)}
new_lists={p:rows for p,rows in list_dict_paths(current_ledger)}
candidates=[]
for path,old_rows in old_lists.items():
    if path not in new_lists: continue
    new_rows=new_lists[path]
    delta=row_delta(old_rows,new_rows)
    if delta is None: continue
    if len(old_rows)==7 and len(new_rows)==11 and len(delta)==4:
        candidates.append((path,old_rows,new_rows,delta))

if len(candidates)!=1:
    raise RuntimeError(
      "terminal ledger 7->11 incremental record container not uniquely resolved: "
      f"count={len(candidates)} paths={[ '.'.join(x[0]) for x in candidates ]}"
    )

record_path,old_rows,new_rows,fresh_rows=candidates[0]
fresh_records=[]
for idx,row in enumerate(fresh_rows,1):
    fresh_records.append({
      "ordinal":idx,
      "record_fingerprint":hashlib.sha256(canon(row)).hexdigest(),
      "identity":compact_identity(row),
      "record":row,
    })

if len({r["record_fingerprint"] for r in fresh_records})!=4:
    raise RuntimeError("fresh terminal records are not unique")

ledger_contract=str(current_ledger.get("contract",""))
source_contract=str(source_ledger.get("contract",""))
if ledger_contract!=source_contract:
    raise RuntimeError("terminal ledger contract changed across 7->11")

needles=[
  ledger_contract,
  "NEW_TERMINAL_PORTFOLIO",
  "terminal_candidate_ledger",
  "terminal-candidate-ledger",
  "terminal_portfolio",
  "terminal portfolio",
]
hits=source_hits(needles)
for row in hits[:20]:
    row["argparse"]=argparse_for(row["path"])

exact_contract_consumers=[
  row for row in hits
  if ledger_contract and ledger_contract in row["matched_terms"]
  and pathlib.Path(row["path"]).resolve() not in (FORMAL,CANARY)
]
portfolio_candidates=[
  row for row in hits
  if ("NEW_TERMINAL_PORTFOLIO" in row["matched_terms"]
      or "terminal_portfolio" in row["matched_terms"]
      or "terminal portfolio" in row["matched_terms"])
]

# Routing is considered discovered when at least one non-runner source knows the
# exact ledger contract or the explicit NEW_TERMINAL_PORTFOLIO stage.
route_consumer_discovered=bool(exact_contract_consumers or portfolio_candidates)

route_core={
 "contract":"r46-r14-wave4-four-fresh-terminal-route-plan-v1",
 "status":"FROZEN_NOT_EXECUTED",
 "source_wave_index":4,
 "fresh_terminal_request_count":4,
 "source_candidate_ledger":{
   "path":str(SOURCE_LEDGER),"sha256":sha(SOURCE_LEDGER),
   "contract":source_contract,"record_count":7,
 },
 "current_candidate_ledger":{
   "path":str(CURRENT_LEDGER),"sha256":sha(CURRENT_LEDGER),
   "contract":ledger_contract,"record_count":11,
 },
 "increment_record_path":".".join(record_path),
 "fresh_terminal_requests":fresh_records,
 "preserved_native_terminal_backup_count":7,
 "formal_continuation_execution_allowed":False,
 "required_pipeline_order":[
   "terminal portfolio",
   "sequence gate",
   "ESMFold monomer",
   "monomer gate",
   "Boltz complex",
   "interface / target patch",
   "physics / PyRosetta",
   "production terminal value",
   "pending backup",
   "exactly-once native backup",
   "same-tree continuation unlock",
 ],
 "consumer_discovery":{
   "route_consumer_discovered":route_consumer_discovered,
   "exact_contract_consumer_paths":[r["path"] for r in exact_contract_consumers[:20]],
   "portfolio_candidate_paths":[r["path"] for r in portfolio_candidates[:20]],
 },
}
route_plan={**route_core,"route_plan_fingerprint":fp(route_core)}
ROUTE_PLAN.write_text(json.dumps(route_plan,indent=2,sort_keys=True),encoding="utf-8")

classification=(
 "PATCHED_FORMAL_RUNNER_REGRESSION_PASS_FOUR_FRESH_TERMINALS_EXACTLY_"
 "DIFFED_AND_ROUTE_CONSUMER_DISCOVERED"
 if route_consumer_discovered else
 "PATCHED_FORMAL_RUNNER_REGRESSION_PASS_FOUR_FRESH_TERMINALS_EXACTLY_"
 "DIFFED_ROUTE_CONSUMER_REQUIRES_ADAPTER_AUDIT"
)
next_action=(
 "R46_R14_R4_R3_R3_R6_R32_BUILD_FOUR_FRESH_TERMINAL_PORTFOLIO_WORKPLAN_NO_GPU"
 if route_consumer_discovered else
 "R46_R14_R4_R3_R3_R6_R32_AUDIT_TERMINAL_LEDGER_TO_PORTFOLIO_ADAPTER"
)

report={
 "contract":"r46-r14-r4-r3-r3-r6-r31-terminal-route-audit-v1",
 "audit_mode":"READ_ONLY_FORMAL_REGRESSION_AND_FRESH_TERMINAL_ROUTING",
 "classification":classification,
 "next_action":next_action,
 "checks":{
   "formal_runner_byte_identical_to_validated_canary":True,
   "formal_runner_has_all_six_authority_features":all(formal_flags.values()),
   "formal_runner_ast_compile_pass":True,
   "formal_runner_not_executed":True,
   "terminal_barrier_active":True,
   "formal_continuation_execution_allowed_false":True,
   "source_ledger_sha_exact":True,
   "current_ledger_sha_exact":True,
   "ledger_contract_unchanged":ledger_contract==source_contract,
   "ledger_issued_7_to_11":len(old_rows)==7 and len(new_rows)==11,
   "fresh_terminal_delta_exact_4":len(fresh_records)==4,
   "fresh_terminal_records_unique":len({r["record_fingerprint"] for r in fresh_records})==4,
   "preserved_native_backup_count_exact_7":True,
   "route_consumer_discovered":route_consumer_discovered,
   "route_plan_frozen":ROUTE_PLAN.is_file(),
   "gpu_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
   "gpu_not_executed":True,
   "search_not_executed":True,
   "replay_not_modified":True,
   "training_not_started":True,
 },
 "formal_runner":{
   "path":str(FORMAL),"sha256":sha(FORMAL),
   "authority_features":formal_flags,
 },
 "terminal_ledgers":{
   "source":{"path":str(SOURCE_LEDGER),"sha256":sha(SOURCE_LEDGER),"contract":source_contract},
   "current":{"path":str(CURRENT_LEDGER),"sha256":sha(CURRENT_LEDGER),"contract":ledger_contract},
   "increment_record_path":".".join(record_path),
 },
 "fresh_terminal_requests":fresh_records,
 "consumer_search":{
   "hit_count":len(hits),
   "exact_contract_consumers":exact_contract_consumers[:20],
   "portfolio_candidates":portfolio_candidates[:20],
   "top_hits":hits[:30],
 },
 "route_plan":{
   "path":str(ROUTE_PLAN),"sha256":sha(ROUTE_PLAN),
   "fingerprint":route_plan["route_plan_fingerprint"],
 },
 "source_modified":False,"formal_runner_modified":False,
 "production_cache_modified":False,"gpu_used":False,"search_executed":False,
 "replay_modified":False,"training_started":False,
}
print(json.dumps(report,indent=2,sort_keys=True))
PY_AUDIT

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY_SUMMARY'
import json,sys
d=json.load(open(sys.argv[1]))
print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for k,v in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(k,str(bool(v)).lower()))
print("FORMAL_SHA256="+d["formal_runner"]["sha256"])
print("TERMINAL_LEDGER_CONTRACT="+d["terminal_ledgers"]["current"]["contract"])
print("TERMINAL_RECORD_PATH="+d["terminal_ledgers"]["increment_record_path"])
print("SOURCE_LEDGER="+d["terminal_ledgers"]["source"]["path"])
print("CURRENT_LEDGER="+d["terminal_ledgers"]["current"]["path"])
print("FRESH_TERMINAL_REQUEST_COUNT="+str(len(d["fresh_terminal_requests"])))
for row in d["fresh_terminal_requests"]:
    print(
      "FRESH_TERMINAL "
      f"ordinal={row['ordinal']} fp={row['record_fingerprint']} "
      f"identity={json.dumps(row['identity'],sort_keys=True)}"
    )
print("EXACT_CONTRACT_CONSUMER_COUNT="+str(len(d["consumer_search"]["exact_contract_consumers"])))
for row in d["consumer_search"]["exact_contract_consumers"][:10]:
    print(
      "EXACT_CONSUMER "
      f"score={row['score']} path={row['path']} sha={row['sha256']} "
      f"args={json.dumps(row.get('argparse',[]),sort_keys=True)}"
    )
print("PORTFOLIO_CANDIDATE_COUNT="+str(len(d["consumer_search"]["portfolio_candidates"])))
for row in d["consumer_search"]["portfolio_candidates"][:10]:
    print(
      "PORTFOLIO_CANDIDATE "
      f"score={row['score']} path={row['path']} sha={row['sha256']} "
      f"args={json.dumps(row.get('argparse',[]),sort_keys=True)}"
    )
rp=d["route_plan"]
print("ROUTE_PLAN="+rp["path"])
print("ROUTE_PLAN_SHA256="+rp["sha256"])
print("ROUTE_PLAN_FINGERPRINT="+rp["fingerprint"])
print("FORMAL_CONTINUATION_EXECUTION_ALLOWED=false")
PY_SUMMARY

{
 echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R31_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
 echo "AUDIT_MODE=READ_ONLY_FORMAL_REGRESSION_AND_FRESH_TERMINAL_ROUTING"
 echo "SOURCE_MODIFIED=false"
 echo "FORMAL_RUNNER_MODIFIED=false"
 echo "GPU_USED=false"
 echo "SEARCH_EXECUTED=false"
 echo "REPLAY_MODIFIED=false"
 echo "TRAINING_STARTED=false"
 grep -E '^(NEXT_ACTION|CHECK |FORMAL_SHA256|TERMINAL_LEDGER_CONTRACT|TERMINAL_RECORD_PATH|SOURCE_LEDGER|CURRENT_LEDGER|FRESH_TERMINAL_REQUEST_COUNT|FRESH_TERMINAL |EXACT_CONTRACT_CONSUMER_COUNT|EXACT_CONSUMER |PORTFOLIO_CANDIDATE_COUNT|PORTFOLIO_CANDIDATE |ROUTE_PLAN|ROUTE_PLAN_SHA256|ROUTE_PLAN_FINGERPRINT|FORMAL_CONTINUATION_EXECUTION_ALLOWED)' "$DETAILS" || true
 echo "REPORT=$REPORT"
 echo "DETAILS=$DETAILS"
 echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
