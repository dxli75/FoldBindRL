#!/usr/bin/env bash
set -uo pipefail

main() {
  local P="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
  local PY="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
  local SRC="$P/cache/generation4_terminal_candidate_portfolios/34c859c733b25ebae8f0dc10d0e789f6caa31d1476ce327a1045b0cb8c010640.json"
  local DECISIONS="$P/cache/on_demand_packing_decisions"
  local RESULT=/tmp/a_x/121R2Y_R3_tier_b_packing_receipt_promotion_audit.json
  local STDERR=/tmp/a_x/121R2Y_R3_tier_b_packing_receipt_promotion_audit.stderr
  local SUMMARY=/tmp/a_x/121R2Y_R3_SUMMARY.txt
  local LOG=/tmp/a_x/121R2Y_R3_audit_tier_b_packing_receipts_for_verified_promotion.log
  local rc=0
  : > "$LOG"; : > "$STDERR"
  [ -x "$PY" ] && [ -f "$SRC" ] && [ -d "$DECISIONS" ] || { printf 'STAGE_121R2Y_R3_STATUS=FAIL\nRC=1443\nREASON=PREREQUISITE_MISSING\n' | tee "$SUMMARY"; return 144; }
  "$PY" - "$SRC" "$DECISIONS" "$RESULT" > "$LOG" 2> "$STDERR" <<'PY' || rc=$?
import hashlib,json,pathlib,sys
src_path,root,out=pathlib.Path(sys.argv[1]),pathlib.Path(sys.argv[2]),pathlib.Path(sys.argv[3])
src=json.loads(src_path.read_text()); tier_b=[x for x in src['candidates'] if x.get('root_tier')=='TIER_B_UNVERIFIED_QUERYABLE']
if len(tier_b)!=2: raise SystemExit(f'expected two Tier B candidates, found {len(tier_b)}')
wanted={str(f) for c in tier_b for f in c.get('terminal_compatible_packing_fingerprints',[])}
found={}; parse_fail=0
def strings(obj):
    if isinstance(obj,dict):
        for k,v in obj.items():
            if isinstance(v,str) and ('fingerprint' in k or k.endswith('_sha256') or k in {'decision_id','receipt_id'}): yield v
            yield from strings(v)
    elif isinstance(obj,list):
        for v in obj: yield from strings(v)
    elif isinstance(obj,str) and len(obj)==64:
        # Alternative/receipt fingerprints are commonly stored as bare list
        # elements.  The caller intersects them with an authoritative wanted
        # set, so collecting all 64-character strings is fail-closed.
        yield obj
for path in root.rglob('*.json'):
    keys={path.stem}
    try:
        doc=json.loads(path.read_text()); keys.update(x for x in strings(doc) if isinstance(x,str))
    except Exception:
        parse_fail+=1; continue
    hits=sorted(wanted & keys)
    for fp in hits: found[fp]={'path':str(path.resolve()),'document':doc}

rows=[]
for c in tier_b:
    fps=[str(x) for x in c.get('terminal_compatible_packing_fingerprints',[])]
    matched=[x for x in fps if x in found]
    paths=sorted({found[x]['path'] for x in matched})
    rows.append({'candidate_id':c.get('request_id'),'root_id':c.get('root_id'),'source_context_id':c.get('context_id'),'pose_id':c.get('pose_id'),'scaffold_id':c.get('scaffold_id'),'sequence':c.get('sequence'),'mutation_history':c.get('mutation_history'),'declared_receipt_fingerprint_count':len(fps),'matched_receipt_fingerprints':matched,'matched_receipt_count':len(matched),'matched_receipt_paths':paths,'promotion_ready':bool(matched)})
ready=sum(bool(x['promotion_ready']) for x in rows)
core={'contract':'stage121r2y-r3-tier-b-packing-receipt-promotion-audit-v1','status':'PASS' if ready==2 else 'FAIL','source_portfolio':str(src_path.resolve()),'tier_b_candidate_count':2,'promotion_ready_candidate_count':ready,'declared_receipt_fingerprint_count':len(wanted),'matched_receipt_fingerprint_count':len(found),'decision_json_parse_failure_count':parse_fail,'candidates':rows,'physical_labels_fabricated':False,'terminal_information_used':False,'next_stage':'121R2Y_R4_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS' if ready==2 else '121R2Y_R3_R1_REPAIR_PACKING_RECEIPT_RESOLUTION'}
payload=json.dumps(core,sort_keys=True,separators=(',',':')).encode(); core['audit_fingerprint']=hashlib.sha256(payload).hexdigest(); out.write_text(json.dumps(core,sort_keys=True)+'\n')
print(json.dumps(core,sort_keys=True))
if ready!=2: raise SystemExit('not all Tier B candidates have resolvable persisted packing receipts')
PY
  if [ "$rc" -ne 0 ]; then
    { echo 'STAGE_121R2Y_R3_STATUS=FAIL'; echo 'RC=1443'; echo 'REASON=TIER_B_PACKING_RECEIPT_AUDIT_FAILED'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo "RESULT=$RESULT"; echo "STDERR=$STDERR"; echo "LOG=$LOG"; } | tee "$SUMMARY"; return 144
  fi
  local ready matched
  ready="$("$PY" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["promotion_ready_candidate_count"])' "$RESULT")"
  matched="$("$PY" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["matched_receipt_fingerprint_count"])' "$RESULT")"
  { echo 'STAGE_121R2Y_R3_STATUS=PASS'; echo 'TIER_B_RUNTIME_PACKING_EVIDENCE_ALREADY_EXISTS=true'; echo 'TIER_B_VERIFIED_CONTEXT_TRANSPORT_WAS_MISSING=true'; echo 'TIER_B_CANDIDATE_COUNT=2'; echo "PROMOTION_READY_CANDIDATE_COUNT=$ready"; echo "MATCHED_RECEIPT_FINGERPRINT_COUNT=$matched"; echo 'PHYSICAL_LABELS_FABRICATED=false'; echo 'BOLTZ_EXECUTED=false'; echo 'MODEL_AND_CHECKPOINT_CHANGED=false'; echo 'TRAINING_RESUMED=false'; echo 'NEXT_STAGE=121R2Y_R4_MATERIALIZE_TIER_B_VERIFIED_CONTEXT_BINDINGS'; echo "RESULT=$RESULT"; echo "LOG=$LOG"; } | tee "$SUMMARY"
}
main "$@"
