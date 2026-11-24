#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R30"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_patch_formal_runner_authority_${STAMP}"
REPORT="$OUT/r46_r14_r4_r3_r3_r6_r30_patch.json"
DETAILS="$OUT/r46_r14_r4_r3_r3_r6_r30_details.txt"
BEFORE="$OUT/run_gpu3_interleaved_continuation_wave.py.before"
CANDIDATE="$OUT/run_gpu3_interleaved_continuation_wave.py.candidate"

FORMAL="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CANARY="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_latest_snapshot_visit_canary.py"

EXPECTED_FORMAL_BEFORE_SHA="f36eebd3088da924bd4ac5bb76912b07c508043034575f8fc4b5e4804385ed8e"
EXPECTED_CANARY_SHA="0964de4bc0f658b7ff51dca12c9b0d39a7f6c6d38303071721314865d7edb691"
EXPECTED_MIGRATION_PLAN_SHA="5092c90b4e767bdbeaf0bfc492fd5ec2e0dc7ba1f84c1a57e665acbc1d79f754"
EXPECTED_MIGRATION_PLAN_FP="47f2c7d923c6d4bdaa796ce757be212b8d92638cd6263990e489a3edd7342d1a"
EXPECTED_WAVE4_FIXTURE_SHA="cf919d86e1c3fc7a0559abadb7c27297bdf5a02cd9e4f2cfc849c7bf5eb8b239"
EXPECTED_WAVE4_FIXTURE_FP="beda18de51220b24b2a66c26aa81341d40a633f5091c306acafff6f3913c4090"

mkdir -p "$OUT"

fail(){ local rc="$1"; shift; echo "ERROR=$*"; exit "$rc"; }

latest_dir() {
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name "$1" -printf '%T@ %p\n' 2>/dev/null | sort -nr | head -1 | cut -d' ' -f2-
}

R29_DIR="$(latest_dir '120F30E_R9F_C3_R8C13_R46_R14_R4_R3_R3_R6_R29_audit_formal_runner_migration_*')"
[ -n "$R29_DIR" ] && [ -d "$R29_DIR" ] || fail 2 "R29_DIR_NOT_FOUND"

MIGRATION_PLAN="$R29_DIR/formal_runner_authority_migration_plan.json"
WAVE4_FIXTURE="$R29_DIR/wave4_runtime_verified_fixture.json"
R29_REPORT="$R29_DIR/r46_r14_r4_r3_r3_r6_r29_formal_runner_migration.json"

for f in "$FORMAL" "$CANARY" "$MIGRATION_PLAN" "$WAVE4_FIXTURE" "$R29_REPORT" "$PYTHON"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

[ "$(sha256sum "$FORMAL" | awk '{print $1}')" = "$EXPECTED_FORMAL_BEFORE_SHA" ] || fail 2 "FORMAL_BEFORE_SHA_DIFFERS"
[ "$(sha256sum "$CANARY" | awk '{print $1}')" = "$EXPECTED_CANARY_SHA" ] || fail 2 "CANARY_SHA_DIFFERS"
[ "$(sha256sum "$MIGRATION_PLAN" | awk '{print $1}')" = "$EXPECTED_MIGRATION_PLAN_SHA" ] || fail 2 "MIGRATION_PLAN_SHA_DIFFERS"
[ "$(sha256sum "$WAVE4_FIXTURE" | awk '{print $1}')" = "$EXPECTED_WAVE4_FIXTURE_SHA" ] || fail 2 "WAVE4_FIXTURE_SHA_DIFFERS"

cp -p "$FORMAL" "$BEFORE"

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$FORMAL" "$CANARY" "$MIGRATION_PLAN" "$WAVE4_FIXTURE" "$R29_REPORT" \
  "$CANDIDATE" "$REPORT" "$EXPECTED_MIGRATION_PLAN_FP" "$EXPECTED_WAVE4_FIXTURE_FP" <<'PY_PATCH'
from __future__ import annotations
import ast, difflib, hashlib, json, os, pathlib, sys

FORMAL=pathlib.Path(sys.argv[1]).resolve()
CANARY=pathlib.Path(sys.argv[2]).resolve()
MIGRATION=pathlib.Path(sys.argv[3]).resolve()
FIXTURE=pathlib.Path(sys.argv[4]).resolve()
R29=pathlib.Path(sys.argv[5]).resolve()
CANDIDATE=pathlib.Path(sys.argv[6]).resolve()
REPORT=pathlib.Path(sys.argv[7]).resolve()
EXPECTED_MIGRATION_FP=sys.argv[8]
EXPECTED_FIXTURE_FP=sys.argv[9]

ALLOWED=(
 "latest_snapshot","latest-snapshot","_r46_load_latest_snapshot_manifest",
 "_r46_snapshot_root_visits","restored_start_visit_counts",
 "expected_restore_workplan_sha256","expected_restore_checkpoint_sha256",
 'document["search_workplan_sha256"]','document["checkpoint_sha256"]',
 "wave_start_snapshots","committed_snapshots=wave_start_snapshots",
 "input_root_visit_counts","_R46Path","_r46_json","_r46_file_sha256",
 "_r46_snapshot_docs_by_root","_r46_manifest_wave_index","_r46_manifest_sha256",
)

def obj(p):
    v=json.loads(p.read_text(encoding="utf-8"))
    if not isinstance(v,dict): raise RuntimeError(f"expected object: {p}")
    return v
def sha(p): return hashlib.sha256(p.read_bytes()).hexdigest()
def parse(text,label):
    t=ast.parse(text,filename=label); compile(t,label,"exec"); return t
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
def cli(text):
    t=ast.parse(text); out=[]
    for n in ast.walk(t):
        if not isinstance(n,ast.Call): continue
        try: fn=ast.unparse(n.func)
        except Exception: continue
        if not fn.endswith(".add_argument"): continue
        for a in n.args:
            if isinstance(a,ast.Constant) and isinstance(a.value,str):
                out.append(a.value); break
    return out
def wording_only(lines):
    meaningful=[]; triple=False
    dq=chr(34)*3; sq=chr(39)*3
    for line in lines:
        s=line.strip()
        if not s or s.startswith("#"): continue
        if s.startswith(dq) or s.startswith(sq):
            marker=dq if s.startswith(dq) else sq
            if s.count(marker)<2: triple=not triple
            continue
        if triple:
            if dq in s or sq in s: triple=False
            continue
        meaningful.append(s)
    return not meaningful

if os.environ.get("CUDA_VISIBLE_DEVICES","")!="":
    raise RuntimeError("R30 requires CUDA hidden")

migration=obj(MIGRATION); fixture=obj(FIXTURE); r29=obj(R29)
if migration.get("migration_plan_fingerprint")!=EXPECTED_MIGRATION_FP:
    raise RuntimeError("migration fingerprint differs")
if fixture.get("fixture_fingerprint")!=EXPECTED_FIXTURE_FP:
    raise RuntimeError("fixture fingerprint differs")
if migration.get("status")!="FROZEN_NOT_APPLIED":
    raise RuntimeError("migration status differs")
if migration.get("allowed_patch_scope",{}).get("modify") != [str(FORMAL)]:
    raise RuntimeError("patch scope differs")
if migration.get("execution_contract",{}).get("formal_runner_execution_allowed_now") is not False:
    raise RuntimeError("terminal barrier differs")
if migration.get("execution_contract",{}).get("fresh_terminal_request_count") != 4:
    raise RuntimeError("fresh terminal barrier differs")
if r29.get("checks",{}).get("formal_missing_exact_six_authority_features") is not True:
    raise RuntimeError("R29 prerequisite differs")

formal=FORMAL.read_text(encoding="utf-8")
canary=CANARY.read_text(encoding="utf-8")
parse(formal,str(FORMAL)); parse(canary,str(CANARY))
fb=flags(formal); cf=flags(canary)
if any(fb.values()): raise RuntimeError(f"formal prepatch flags differ: {fb}")
if not all(cf.values()): raise RuntimeError("canary authority incomplete")

formal_cli=set(cli(formal)); canary_cli=set(cli(canary))
if canary_cli-formal_cli != {"--latest-snapshot-manifest"}:
    raise RuntimeError(f"CLI delta differs: {sorted(canary_cli-formal_cli)}")
if formal_cli-canary_cli:
    raise RuntimeError(f"formal-only CLI args exist: {sorted(formal_cli-canary_cli)}")

a=formal.splitlines(keepends=True); b=canary.splitlines(keepends=True)
sm=difflib.SequenceMatcher(a=a,b=b,autojunk=False)
out=[]; accepted=[]; wording=[]; rejected=[]
for tag,i1,i2,j1,j2 in sm.get_opcodes():
    if tag=="equal":
        out.extend(a[i1:i2]); continue
    old=a[i1:i2]; new=b[j1:j2]; combined="".join(old+new)
    row={"tag":tag,"formal_range":[i1+1,i2],"canary_range":[j1+1,j2],
         "old":"".join(old),"new":"".join(new)}
    if any(tok in combined for tok in ALLOWED):
        out.extend(new); accepted.append(row)
    elif wording_only(old+new):
        out.extend(old); wording.append(row)
    else:
        rejected.append(row)

if rejected:
    raise RuntimeError(f"non-authority diff hunks={len(rejected)}")
if not accepted:
    raise RuntimeError("no authority hunks identified")

candidate="".join(out)
parse(candidate,str(CANDIDATE))
af=flags(candidate)
if not all(af.values()): raise RuntimeError(f"candidate flags incomplete: {af}")
if set(cli(candidate)) != canary_cli:
    raise RuntimeError("candidate CLI differs from canary")

for h in accepted:
    changed="\n".join(
      sorted((set(h["old"].splitlines())-set(h["new"].splitlines())) |
             (set(h["new"].splitlines())-set(h["old"].splitlines())))
    ).lower()
    if any(x in changed for x in ("training_loss","promotion_threshold","terminal_value","reward_weight")):
        raise RuntimeError("protected semantic token changed")

CANDIDATE.write_text(candidate,encoding="utf-8")
before_sha=sha(FORMAL); candidate_sha=sha(CANDIDATE)

tmp=FORMAL.with_name(FORMAL.name+".r30.tmp")
tmp.write_text(candidate,encoding="utf-8")
os.chmod(tmp,FORMAL.stat().st_mode & 0o777)
os.replace(tmp,FORMAL)

after=FORMAL.read_text(encoding="utf-8")
parse(after,str(FORMAL))
after_sha=sha(FORMAL); aff=flags(after)
if after_sha!=candidate_sha or not all(aff.values()):
    raise RuntimeError("post-replace verification failed")

report={
 "contract":"r46-r14-r4-r3-r3-r6-r30-formal-runner-authority-patch-v1",
 "classification":
   "FORMAL_RUNNER_PATCHED_WITH_ALL_SIX_VALIDATED_AUTHORITY_FEATURES_"
   "NO_EXECUTION_TERMINAL_BARRIER_REMAINS_ACTIVE",
 "next_action":
   "R46_R14_R4_R3_R3_R6_R31_REGRESSION_AUDIT_PATCHED_FORMAL_RUNNER_"
   "AND_ROUTE_FOUR_FRESH_TERMINALS",
 "checks":{
   "migration_plan_exact":True,"wave4_fixture_exact":True,
   "prepatch_missing_all_six":not any(fb.values()),
   "canary_has_all_six":all(cf.values()),
   "cli_delta_latest_snapshot_manifest_only":True,
   "all_functional_diff_hunks_authority_scoped":not rejected,
   "candidate_ast_compile_pass":True,
   "candidate_has_all_six":all(af.values()),
   "formal_after_has_all_six":all(aff.values()),
   "formal_after_sha_equals_candidate":after_sha==candidate_sha,
   "formal_execution_not_performed":True,
   "terminal_barrier_still_active":True,
   "fresh_terminal_request_count_exact_4":True,
   "src_foldbindrl_modified":False,
   "gpu_hidden":os.environ.get("CUDA_VISIBLE_DEVICES","")=="",
   "gpu_not_executed":True,"search_not_executed":True,
 },
 "formal_runner":{"path":str(FORMAL),"sha256_before":before_sha,"sha256_after":after_sha},
 "candidate":{"path":str(CANDIDATE),"sha256":candidate_sha},
 "authority_features_before":fb,"authority_features_after":aff,
 "accepted_authority_hunk_count":len(accepted),
 "preserved_wording_hunk_count":len(wording),
 "accepted_authority_hunks":accepted,
 "terminal_barrier":{
   "fresh_terminal_request_count":4,
   "formal_continuation_execution_allowed":False,
 },
 "formal_runner_modified":True,"source_modified":False,
 "gpu_used":False,"search_executed":False,
 "replay_modified":False,"training_started":False,
}
REPORT.write_text(json.dumps(report,indent=2,sort_keys=True),encoding="utf-8")
PY_PATCH

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" "$PYTHON" -m py_compile "$FORMAL"
CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" "$PYTHON" "$FORMAL" --help >"$OUT/formal_runner.help.txt"

CUDA_VISIBLE_DEVICES="" PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$REPORT" "$BEFORE" >"$DETAILS" <<'PY_SUMMARY'
import hashlib,json,pathlib,sys
r=pathlib.Path(sys.argv[1]); b=pathlib.Path(sys.argv[2])
d=json.loads(r.read_text())
sha=lambda p:hashlib.sha256(p.read_bytes()).hexdigest()
print("CLASSIFICATION="+d["classification"])
print("NEXT_ACTION="+d["next_action"])
for k,v in sorted(d["checks"].items()):
    print("CHECK %s=%s"%(k,str(bool(v)).lower()))
print("FORMAL_RUNNER="+d["formal_runner"]["path"])
print("FORMAL_SHA_BEFORE="+d["formal_runner"]["sha256_before"])
print("FORMAL_SHA_AFTER="+d["formal_runner"]["sha256_after"])
print("BACKUP_COPY="+str(b))
print("BACKUP_COPY_SHA256="+sha(b))
print("AUTHORITY_FEATURES_AFTER="+json.dumps(d["authority_features_after"],sort_keys=True))
print("ACCEPTED_AUTHORITY_HUNK_COUNT="+str(d["accepted_authority_hunk_count"]))
print("PRESERVED_WORDING_HUNK_COUNT="+str(d["preserved_wording_hunk_count"]))
print("FRESH_TERMINAL_REQUEST_COUNT=4")
print("FORMAL_CONTINUATION_EXECUTION_ALLOWED=false")
PY_SUMMARY

{
 echo "CLASSIFICATION=R46_R14_R4_R3_R3_R6_R30_$(grep '^CLASSIFICATION=' "$DETAILS" | cut -d= -f2-)"
 echo "AUDIT_MODE=FORMAL_RUNNER_AUTHORITY_PATCH_NO_EXECUTION"
 echo "SOURCE_MODIFIED=false"
 echo "FORMAL_RUNNER_MODIFIED=true"
 echo "GPU_USED=false"
 echo "SEARCH_EXECUTED=false"
 echo "REPLAY_MODIFIED=false"
 echo "TRAINING_STARTED=false"
 grep -E '^(NEXT_ACTION|CHECK |FORMAL_RUNNER|FORMAL_SHA_BEFORE|FORMAL_SHA_AFTER|BACKUP_COPY|BACKUP_COPY_SHA256|AUTHORITY_FEATURES_AFTER|ACCEPTED_AUTHORITY_HUNK_COUNT|PRESERVED_WORDING_HUNK_COUNT|FRESH_TERMINAL_REQUEST_COUNT|FORMAL_CONTINUATION_EXECUTION_ALLOWED)' "$DETAILS" || true
 echo "HELP_OUTPUT=$OUT/formal_runner.help.txt"
 echo "REPORT=$REPORT"
 echo "DETAILS=$DETAILS"
 echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
