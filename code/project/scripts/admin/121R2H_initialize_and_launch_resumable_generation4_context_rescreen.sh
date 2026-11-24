#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
WORKPLAN="${WORKPLAN:-$PROJECT/cache/generation4_context_rescreen_workplans/3d575d0f0b71827b6acab7dd1a17fcf4aa200e7b1149e52a63fe47258f1dadbf.json}"
RUNNER="$PROJECT/scripts/data/execute_generation4_context_rescreen.py"
LAUNCHER="$PROJECT/scripts/run/launch_r2h_generation4_context_rescreen.sh"
SUMMARY="$TMP_ROOT/121R2H_LAUNCH_SUMMARY.txt"
LOG="$TMP_ROOT/121R2H_initialize_and_launch_resumable_generation4_context_rescreen.log"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="$1" reason="$2"
  {
    echo "STAGE_121R2H_LAUNCH_STATUS=FAIL"
    echo "RC=$rc"
    echo "REASON=$reason"
    echo "MODEL_AND_CHECKPOINT_CHANGED=false"
    echo "TRAINING_RESUMED=false"
    echo "LOG=$LOG"
  } | tee "$SUMMARY"
  exit "$rc"
}

for path in "$PYTHON" "$WORKPLAN" \
  "$PROJECT/src/foldbindrl/mcts/production_adaptive_effective.py" \
  "$PROJECT/scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"; do
  test -e "$path" || fail 129 "REQUIRED_INPUT_MISSING:$path"
done

cat >"$RUNNER" <<'PY'
#!/usr/bin/env python3
from __future__ import annotations
import argparse,concurrent.futures,hashlib,json,os,sys,time
from collections import Counter
from pathlib import Path

from foldbindrl.mcts.adaptive_on_demand_query import QueryTierConfig
from foldbindrl.mcts.on_demand_packing_contract import OnDemandPackingRequest
from foldbindrl.mcts.on_demand_rotamer_packing import BBDepOnDemandPackingProvider,OnDemandRotamerPackingConfig
from foldbindrl.mcts.production_adaptive_effective import build_production_effective_provider
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver

G={}
def canonical(v): return json.dumps(v,sort_keys=True,separators=(",",":"),ensure_ascii=False).encode()
def sha(v): return hashlib.sha256(canonical(v)).hexdigest()
def atomic(path,payload):
    path.parent.mkdir(parents=True,exist_ok=True); tmp=path.with_name(path.name+f".tmp.{os.getpid()}")
    tmp.write_bytes(canonical(payload)+b"\n"); os.replace(tmp,path)

def init_worker(config):
    global G
    p={k:Path(v) if k.endswith("_path") or k.endswith("_root") else v for k,v in config.items()}
    resolver=StaticGeometryResolver(project_root=p["project_root"],context_artifact=p["context_path"],
        verified_context_artifact=p["verified_path"],field_artifact=p["field_path"],
        scaffold_root=p["scaffold_root"],receptor_path=p["receptor_path"])
    first=BBDepOnDemandPackingProvider(project_root=p["project_root"],resolver=resolver,
        context_artifact=p["context_path"],verified_context_artifact=p["verified_path"],
        index_artifact=p["index_path"],geometry_audit_artifact=p["audit_path"],
        config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=16,
            cumulative_probability=0.99,maximum_active_positions=16))
    second=BBDepOnDemandPackingProvider(project_root=p["project_root"],resolver=resolver,
        context_artifact=p["context_path"],verified_context_artifact=p["verified_path"],
        index_artifact=p["index_path"],geometry_audit_artifact=p["audit_path"],
        config=OnDemandRotamerPackingConfig(maximum_candidates_per_amino_acid=32,
            cumulative_probability=0.995,maximum_active_positions=16))
    provider=build_production_effective_provider(first_tier_provider=first,second_tier_provider=second,
        exact_trace_runtime=p["trace_path"],first_tier_config=QueryTierConfig(16,0.99,16),
        second_tier_config=QueryTierConfig(32,0.995,16))
    G={"resolver":resolver,"provider":provider,"shard_root":p["shard_root"]}

def evaluate_context(payload):
    context,actions=payload; context_id=str(context["context_id"])
    out=G["shard_root"]/f"{context_id}.json"
    if out.is_file():
        old=json.loads(out.read_text(encoding="utf-8"))
        if old.get("status")=="PASS" and old.get("context_rescreen_identity")==context["context_rescreen_identity"]:
            return {"context_id":context_id,"status":"CACHE_HIT","path":str(out),
                "action_count":old["action_count"],"feasible_count":old["feasible_count"],
                "second_tier_call_count":old["second_tier_call_count"],"rescued_feasible_count":old["rescued_feasible_count"]}
    geometry=G["resolver"].resolve(context_id); records=[]
    for action in actions:
        request=OnDemandPackingRequest.create(context_id=context_id,
            scaffold_id=str(action["scaffold_id"]),pose_id=str(action["pose_id"]),
            current_sequence=str(action["current_sequence"]),position=int(action["position"]),
            target_amino_acid=str(action["target_amino_acid"]),remaining_budget=int(action["remaining_budget"]),
            mutation_history=action["mutation_history"])
        decision,receipt=G["provider"].evaluate_with_receipt(request,geometry)
        records.append({"action_identity":action["action_identity"],
            "request_fingerprint":request.request_fingerprint,"position":request.position,
            "target_amino_acid":request.target_amino_acid,"feasible":bool(decision.feasible),
            "decision_reason":str(decision.reason),"decision_fingerprint":decision.decision_fingerprint,
            "packing_fingerprints":list(decision.packing_fingerprints),"receipt":receipt.to_document()})
    doc={"contract":"generation4-context-effective-adaptive-rescreen-shard-v1","status":"PASS",
        "context_id":context_id,"context_rescreen_identity":context["context_rescreen_identity"],
        "action_count":len(records),"feasible_count":sum(x["feasible"] for x in records),
        "second_tier_call_count":sum(x["receipt"]["second_tier_called"] for x in records),
        "rescued_feasible_count":sum(x["receipt"]["rescued_feasible"] for x in records),"records":records}
    doc["shard_fingerprint"]=sha(doc); atomic(out,doc)
    return {"context_id":context_id,"status":"CREATED","path":str(out),
        "action_count":doc["action_count"],"feasible_count":doc["feasible_count"],
        "second_tier_call_count":doc["second_tier_call_count"],"rescued_feasible_count":doc["rescued_feasible_count"]}

def main():
    ap=argparse.ArgumentParser(); ap.add_argument("--project-root",required=True,type=Path)
    ap.add_argument("--workplan",required=True,type=Path); ap.add_argument("--output-root",required=True,type=Path)
    ap.add_argument("--workers",type=int,default=4); ap.add_argument("--summary",required=True,type=Path)
    args=ap.parse_args(); project=args.project_root.resolve(); work=json.loads(args.workplan.read_text())
    if work.get("status")!="PASS" or work.get("context_count")!=512: raise RuntimeError("workplan authority differs")
    by_context={str(x["context_id"]):[] for x in work["contexts"]}
    for action in work["actions"]: by_context[str(action["context_id"])].append(action)
    payload=[(x,by_context[str(x["context_id"])]) for x in work["contexts"]]
    config={"project_root":str(project),
      "context_path":str(project/"cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"),
      "verified_path":str(project/"cache/rotamer_verified_contexts/8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8.json"),
      "field_path":str(project/"cache/interaction_fields/de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json"),
      "index_path":str(project/"cache/rotamer_index_manifests/090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9.json"),
      "audit_path":str(project/"cache/sidechain_geometry_source_audits/2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9.json"),
      "scaffold_root":str(project/"resources/scaffold_library/raw/cao_2021/scaffolds"),
      "receptor_path":str(project/"resources/targets/pdl1_generic_v1/normalized/clean_pdl1_generic_v1.pdb"),
      "trace_path":str(project/"scripts/diagnostics/audit_exact_on_demand_rejection_substages.py"),
      "shard_root":str(args.output_root.resolve()/"shards")}
    started=time.time(); results=[]
    with concurrent.futures.ProcessPoolExecutor(max_workers=max(1,args.workers),initializer=init_worker,initargs=(config,)) as pool:
        futures=[pool.submit(evaluate_context,x) for x in payload]
        for index,future in enumerate(concurrent.futures.as_completed(futures),1):
            value=future.result(); results.append(value)
            if index==1 or index%8==0 or index==len(futures):
                progress={"status":"RUNNING" if index<len(futures) else "PASS","completed_context_count":index,
                    "total_context_count":len(futures),"completed_action_count":sum(x["action_count"] for x in results),
                    "feasible_count":sum(x["feasible_count"] for x in results),"elapsed_seconds":round(time.time()-started,3)}
                atomic(args.summary.resolve(),progress); print(json.dumps(progress,sort_keys=True),flush=True)
    final=json.loads(args.summary.read_text()); final.update({"status":"PASS","contract":"generation4-full-context-rescreen-summary-v1",
        "workplan_fingerprint":work["workplan_fingerprint"],"second_tier_call_count":sum(x["second_tier_call_count"] for x in results),
        "rescued_feasible_count":sum(x["rescued_feasible_count"] for x in results),"cache_hit_context_count":sum(x["status"]=="CACHE_HIT" for x in results),
        "next_stage":"121R2I_BUILD_GENERATION4_FRESH_MCTS_ROOTS"}); atomic(args.summary.resolve(),final)
    print(json.dumps(final,sort_keys=True)); return 0
if __name__=="__main__": raise SystemExit(main())
PY

chmod 750 "$RUNNER" || fail 129 "RUNNER_INSTALL_FAILED"
"$PYTHON" -m py_compile "$RUNNER" || fail 129 "RUNNER_SYNTAX_FAILED"

cat >"$LAUNCHER" <<'SH'
#!/usr/bin/env bash
set -uo pipefail
PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
TMP_ROOT="${TMP_ROOT:-/tmp/a_x}"
WORKPLAN="${WORKPLAN:-$PROJECT/cache/generation4_context_rescreen_workplans/3d575d0f0b71827b6acab7dd1a17fcf4aa200e7b1149e52a63fe47258f1dadbf.json}"
OUTPUT="$PROJECT/runs/data_processing/pdl1_generic_v1/generation4/context_rescreen"
RESULT="$TMP_ROOT/121R2H_PROGRESS.json"
PYTHONPATH="$PROJECT/src" "$PYTHON" "$PROJECT/scripts/data/execute_generation4_context_rescreen.py" \
 --project-root "$PROJECT" --workplan "$WORKPLAN" --output-root "$OUTPUT" \
 --workers "${R2H_WORKERS:-4}" --summary "$RESULT"
RC=$?
if [ "$RC" -eq 0 ]; then
  echo "STAGE_121R2H_STATUS=PASS" >"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "GENERATION4_CONTEXT_RESCREEN_COMPLETE=true" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "RESULT=$RESULT" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "NEXT_STAGE=121R2I_BUILD_GENERATION4_FRESH_MCTS_ROOTS" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
else
  echo "STAGE_121R2H_STATUS=FAIL" >"$TMP_ROOT/121R2H_SUMMARY.txt"
  echo "RC=$RC" >>"$TMP_ROOT/121R2H_SUMMARY.txt"
fi
exit "$RC"
SH
chmod 750 "$LAUNCHER" || fail 129 "LAUNCHER_INSTALL_FAILED"

NOHUP="$TMP_ROOT/121R2H_generation4_context_rescreen.nohup"
PID_FILE="$TMP_ROOT/121R2H_generation4_context_rescreen.pid"
rm -f "$PID_FILE" "$TMP_ROOT/121R2H_SUMMARY.txt"
nohup env PROJECT="$PROJECT" PYTHON="$PYTHON" TMP_ROOT="$TMP_ROOT" \
  bash "$LAUNCHER" >"$NOHUP" 2>&1 &
PID=$!; printf '%s\n' "$PID" >"$PID_FILE"; sleep 1
if ! kill -0 "$PID" 2>/dev/null && test ! -f "$TMP_ROOT/121R2H_SUMMARY.txt"; then fail 129 "BACKGROUND_RESCREEN_DID_NOT_START"; fi

{
  echo "STAGE_121R2H_LAUNCH_STATUS=PASS"
  echo "BACKGROUND_RESUMABLE_GENERATION4_CONTEXT_RESCREEN_LAUNCHED=true"
  echo "PID=$PID"
  echo "PID_FILE=$PID_FILE"
  echo "NOHUP_LOG=$NOHUP"
  echo "PROGRESS=$TMP_ROOT/121R2H_PROGRESS.json"
  echo "CONTEXT_COUNT=512"
  echo "ACTION_COUNT=79097"
  echo "WORKER_COUNT=${R2H_WORKERS:-4}"
  echo "GPU_REQUIRED=false"
  echo "MODEL_AND_CHECKPOINT_CHANGED=false"
  echo "TRAINING_RESUMED=false"
  echo "NEXT_STAGE_AFTER_PASS=121R2I_BUILD_GENERATION4_FRESH_MCTS_ROOTS"
} | tee "$SUMMARY"
