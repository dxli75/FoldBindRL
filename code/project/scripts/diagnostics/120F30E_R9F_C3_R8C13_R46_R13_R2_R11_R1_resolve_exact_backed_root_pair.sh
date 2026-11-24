#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R2_R11_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_resolve_exact_backed_root_pair_${STAMP}"
REPORT="$OUT/r46_r13_r2_r11_r1_exact_pair.json"
DETAILS="$OUT/r46_r13_r2_r11_r1_exact_pair.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R11="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R2_R11_audit_backed_root_original_provenance_route_*/r46_r13_r2_r11_backed_root_route.json' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
    -name '120F30E_R9F_C3_R8C13_R46_R13_R2_R1_single_event_terminal_view_preflight_*' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R11" ] || fail 2 "R46_R13_R2_R11_REPORT_NOT_FOUND"
[ -n "${LATEST_R1:-}" ] && [ -d "$LATEST_R1" ] \
  || fail 2 "R46_R13_R2_R1_RUN_DIR_NOT_FOUND"

BASE_PREP="$LATEST_R1/preflight_inputs.json"
COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

for f in "$BASE_PREP" "$COMMIT_SCRIPT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_INPUT_NOT_FOUND:$f"
done

"$PYTHON" - \
  "$PROJECT" "$LATEST_R11" "$BASE_PREP" "$COMMIT_SCRIPT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import importlib.util
import json
import pathlib
import re
import sys
from typing import Any

P=pathlib.Path(sys.argv[1]).resolve()
R11=pathlib.Path(sys.argv[2]).resolve()
BASE_PREP=pathlib.Path(sys.argv[3]).resolve()
COMMIT=pathlib.Path(sys.argv[4]).resolve()

def load_obj(path:pathlib.Path)->dict:
    x=json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(x,dict):
        raise RuntimeError(f"expected JSON object: {path}")
    return x

def walk(x:Any,path=()):
    if isinstance(x,dict):
        yield path,x
        for k,v in x.items():
            yield from walk(v,path+(str(k),))
    elif isinstance(x,list):
        for i,v in enumerate(x):
            yield from walk(v,path+(str(i),))

def ids(doc:Any,key:str):
    return sorted({
        str(row.get(key))
        for _,row in walk(doc)
        if isinstance(row,dict) and row.get(key)
    })

def string_leaves(doc:Any):
    rows=[]
    def rec(x,path=()):
        if isinstance(x,dict):
            for k,v in x.items():
                rec(v,path+(str(k),))
        elif isinstance(x,list):
            for i,v in enumerate(x):
                rec(v,path+(str(i),))
        elif isinstance(x,str):
            rows.append((".".join(path),x))
    rec(doc)
    return rows

r11=load_obj(R11)
base=load_obj(BASE_PREP)

if r11.get("classification") not in (
    "SUPPORTED_BACKED_ROOT_PARTITION_ROUTE_AND_CANDIDATE_PAIR_RESOLVED",
    "SUPPORTED_BACKED_ROOT_PARTITION_ROUTE_PRESENT_BUT_ARTIFACT_PAIR_NOT_YET_RESOLVED",
):
    raise RuntimeError(f"R11 route classification differs: {r11.get('classification')}")

missing_roots=sorted(r11["missing_wave_roots_from_primary_workplan"])
missing_set=set(missing_roots)
if len(missing_roots)!=2:
    raise RuntimeError(f"expected 2 missing roots, got {len(missing_roots)}")

original_wave_path=pathlib.Path(r11["original_wave_path"]).resolve()
original_workplan_path=pathlib.Path(r11["original_workplan_path"]).resolve()
original_wave=load_obj(original_wave_path)
original_workplan=load_obj(original_workplan_path)

target_id=original_wave.get("target_id")
checkpoint_sha=original_wave.get("checkpoint_sha256")
if not target_id or not checkpoint_sha:
    raise RuntimeError("original wave target/checkpoint missing")

selected_snapshot=str(r11["selected_snapshot_sha256"])
snapshot_path=P/"cache/interleaved_mcts_tree_snapshots"/f"{selected_snapshot}.json"
snapshot=load_obj(snapshot_path)
if snapshot.get("search_workplan_sha256") != original_workplan_path.stem:
    raise RuntimeError("source snapshot no longer bound to original workplan")
if snapshot.get("checkpoint_sha256") != checkpoint_sha:
    raise RuntimeError("source snapshot checkpoint differs from original wave")

# Import exact runtime contract constants.
sys.path.insert(0,str(P/"src"))
sys.path.insert(0,str(P))
spec=importlib.util.spec_from_file_location(
    "foldbindrl_r46_r13_exact_pair_entrypoint",
    COMMIT,
)
module=importlib.util.module_from_spec(spec)
assert spec.loader is not None
spec.loader.exec_module(module)

backed_commit_contract=getattr(module,"BACKED_ROOT_COMMIT_CONTRACT",None)
if not isinstance(backed_commit_contract,str) or not backed_commit_contract:
    backed_commit_contract=getattr(module,"INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT",None)
if not isinstance(backed_commit_contract,str) or not backed_commit_contract:
    raise RuntimeError("backed commit contract unresolved")

# The backed workplan contract is resolved from production source/runtime
# surfaces. Prefer canary workplan because the CLI calls it backed-root-workplan
# and R11 found exact two-root canary workplans.
candidate_workplan_contracts=set()
for name,value in vars(module).items():
    if not isinstance(value,str) or "CONTRACT" not in name.upper():
        continue
    up=name.upper()
    if "WORKPLAN" in up and ("CANARY" in up or "BACKED" in up):
        candidate_workplan_contracts.add(value)

commit_text=COMMIT.read_text(encoding="utf-8",errors="ignore")
tree=ast.parse(commit_text)

# Extract source functions/ifs that simultaneously mention backed workplan and
# backed commit, so later stages can see the exact production validation surface.
backed_validation_surfaces=[]
for node in ast.walk(tree):
    if not isinstance(node,(ast.FunctionDef,ast.If)):
        continue
    try:
        src=ast.get_source_segment(commit_text,node) or ast.unparse(node)
    except Exception:
        continue
    low=src.lower()
    if "backed_workplan" in low and "backed_commit" in low:
        backed_validation_surfaces.append({
            "type":type(node).__name__,
            "line":getattr(node,"lineno",None),
            "source":src[:24000],
        })

# Resolve exact-contract workplans only from the intended production cache.
workplan_dir=P/"cache/interleaved_mcts_canary_workplans"
commit_dir=P/"cache/interleaved_native_terminal_backup_commits"

workplan_candidates=[]
if workplan_dir.exists():
    for path in sorted(workplan_dir.glob("*.json")):
        try:
            doc=load_obj(path)
        except Exception:
            continue
        roots=set(ids(doc,"root_id"))
        if roots != missing_set:
            continue
        contract=doc.get("contract")
        if candidate_workplan_contracts and contract not in candidate_workplan_contracts:
            continue

        workplan_candidates.append({
            "path":str(path),
            "sha256":path.stem,
            "contract":contract,
            "doc":doc,
            "root_ids":sorted(roots),
            "target_id":doc.get("target_id"),
            "checkpoint_sha256":doc.get("checkpoint_sha256"),
        })

commit_candidates=[]
if commit_dir.exists():
    for path in sorted(commit_dir.glob("*.json")):
        try:
            doc=load_obj(path)
        except Exception:
            continue
        roots=set(ids(doc,"root_id"))
        if roots != missing_set:
            continue
        if doc.get("contract") != backed_commit_contract:
            continue
        if doc.get("exactly_once_backup_status") != "COMPLETE":
            continue
        if doc.get("next_wave_status") != "READY":
            continue
        if doc.get("duplicate_retry_rejected") is not True:
            continue
        if doc.get("same_run_q_visit_update_status") != "COMPLETE":
            continue
        if doc.get("model_and_checkpoint_unchanged") is not True:
            continue

        commit_candidates.append({
            "path":str(path),
            "sha256":path.stem,
            "contract":doc.get("contract"),
            "doc":doc,
            "root_ids":sorted(roots),
            "target_id":doc.get("target_id"),
            "checkpoint_sha256":doc.get("checkpoint_sha256"),
            "source_search_workplan_sha256":doc.get("source_search_workplan_sha256"),
            "search_workplan_sha256":doc.get("search_workplan_sha256"),
            "source_wave_manifest_sha256":doc.get("source_wave_manifest_sha256"),
            "source_wave_sha256":doc.get("source_wave_sha256"),
            "source_wave_result_sha256":doc.get("source_wave_result_sha256"),
        })

# Strictly evaluate pair provenance. Root-set equality alone is insufficient.
pairs=[]
for w in workplan_candidates:
    wdoc=w["doc"]
    wleaves=string_leaves(wdoc)
    for c in commit_candidates:
        cdoc=c["doc"]
        cleaves=string_leaves(cdoc)

        checks={
            "workplan_root_set_exact_missing":set(w["root_ids"])==missing_set,
            "commit_root_set_exact_missing":set(c["root_ids"])==missing_set,
            "commit_status_complete":cdoc.get("exactly_once_backup_status")=="COMPLETE",
            "commit_next_ready":cdoc.get("next_wave_status")=="READY",
            "commit_duplicate_guard_complete":cdoc.get("duplicate_retry_rejected") is True,
            "commit_same_run_update_complete":cdoc.get("same_run_q_visit_update_status")=="COMPLETE",
            "commit_model_checkpoint_unchanged":cdoc.get("model_and_checkpoint_unchanged") is True,
        }

        # Target/checkpoint: only require equality where the artifact explicitly
        # carries the field. Absence is not silently treated as equality.
        checks["workplan_target_compatible"]=(
            wdoc.get("target_id") in (None,target_id)
        )
        checks["commit_target_compatible"]=(
            cdoc.get("target_id") in (None,target_id)
        )
        checks["workplan_checkpoint_compatible"]=(
            wdoc.get("checkpoint_sha256") in (None,checkpoint_sha)
        )
        checks["commit_checkpoint_compatible"]=(
            cdoc.get("checkpoint_sha256") in (None,checkpoint_sha)
        )

        # Strong explicit linkage: one artifact literally references the other's
        # SHA anywhere in its JSON value graph.
        commit_refs_workplan=[
            path for path,value in cleaves if value==w["sha256"]
        ]
        workplan_refs_commit=[
            path for path,value in wleaves if value==c["sha256"]
        ]
        explicit_cross_link=bool(commit_refs_workplan or workplan_refs_commit)

        # Strong lineage linkage through tree snapshots. Compare commit input
        # snapshot hashes against workplan snapshot hashes when both expose them.
        def sha_values(doc):
            vals=set()
            for path,value in string_leaves(doc):
                if re.fullmatch(r"[0-9a-f]{64}",value):
                    low=path.lower()
                    if "snapshot" in low:
                        vals.add(value)
            return vals

        w_snaps=sha_values(wdoc)
        c_snaps=sha_values(cdoc)
        common_snapshot_refs=sorted(w_snaps & c_snaps)
        snapshot_lineage_link=bool(common_snapshot_refs)

        # Strong wave/workplan linkage: commit references a wave/search artifact
        # whose own JSON points at this exact workplan SHA.
        referenced_artifact_links=[]
        for path,value in cleaves:
            if not re.fullmatch(r"[0-9a-f]{64}",value):
                continue
            low=path.lower()
            if not any(tok in low for tok in ("wave","workplan","search","source")):
                continue
            for root in (
                P/"cache/interleaved_mcts_wave_runs",
                P/"cache/interleaved_mcts_expanded_wave_runs",
                P/"cache/interleaved_mcts_canary_workplans",
                P/"cache/interleaved_mcts_expanded_root_workplans",
            ):
                candidate=root/f"{value}.json"
                if not candidate.exists():
                    continue
                try:
                    adoc=load_obj(candidate)
                except Exception:
                    continue
                aleaves=string_leaves(adoc)
                if any(v==w["sha256"] for _,v in aleaves):
                    referenced_artifact_links.append({
                        "commit_field":path,
                        "artifact_path":str(candidate),
                        "artifact_sha256":value,
                    })

        transitive_workplan_link=bool(referenced_artifact_links)

        base_checks_pass=all(checks.values())
        strong_link_count=sum((
            explicit_cross_link,
            snapshot_lineage_link,
            transitive_workplan_link,
        ))

        pairs.append({
            "workplan_path":w["path"],
            "workplan_sha256":w["sha256"],
            "workplan_contract":w["contract"],
            "commit_path":c["path"],
            "commit_sha256":c["sha256"],
            "commit_contract":c["contract"],
            "checks":checks,
            "base_checks_pass":base_checks_pass,
            "commit_refs_workplan":commit_refs_workplan,
            "workplan_refs_commit":workplan_refs_commit,
            "explicit_cross_link":explicit_cross_link,
            "common_snapshot_refs":common_snapshot_refs,
            "snapshot_lineage_link":snapshot_lineage_link,
            "referenced_artifact_links":referenced_artifact_links,
            "transitive_workplan_link":transitive_workplan_link,
            "strong_link_count":strong_link_count,
        })

strict_pairs=[
    p for p in pairs
    if p["base_checks_pass"] and p["strong_link_count"]>0
]
strict_pairs.sort(
    key=lambda p:(
        -p["strong_link_count"],
        not p["explicit_cross_link"],
        not p["transitive_workplan_link"],
        not p["snapshot_lineage_link"],
        p["workplan_sha256"],
        p["commit_sha256"],
    )
)

# Unique exact pair requires a unique best provenance score, not merely a
# unique root-set pairing.
resolved_pair=None
if strict_pairs:
    best_score=strict_pairs[0]["strong_link_count"]
    best=[p for p in strict_pairs if p["strong_link_count"]==best_score]
    # Additional preference for explicit direct link.
    if len(best)>1:
        best_exp=[p for p in best if p["explicit_cross_link"]]
        if len(best_exp)==1:
            best=best_exp
    if len(best)>1:
        best_trans=[p for p in best if p["transitive_workplan_link"]]
        if len(best_trans)==1:
            best=best_trans
    if len(best)==1:
        resolved_pair=best[0]

if resolved_pair is not None:
    classification="EXACT_BACKED_ROOT_WORKPLAN_COMMIT_PAIR_UNIQUELY_RESOLVED"
elif strict_pairs:
    classification="MULTIPLE_PROVENANCE_VALID_BACKED_ROOT_PAIRS_REMAIN"
else:
    classification="NO_PROVENANCE_VALID_BACKED_ROOT_PAIR_RESOLVED"

result={
    "contract":"r46-r13-r2-r11-r1-exact-backed-root-pair-resolver-v1",
    "audit_mode":"READ_ONLY",
    "classification":classification,
    "target_id":target_id,
    "checkpoint_sha256":checkpoint_sha,
    "missing_root_ids":missing_roots,
    "missing_root_count":len(missing_roots),
    "selected_root_id":r11["selected_root_id"],
    "selected_snapshot_sha256":selected_snapshot,
    "source_snapshot_original_workplan_binding_preserved":True,
    "original_workplan_sha256":original_workplan_path.stem,
    "original_wave_sha256":original_wave_path.stem,
    "accepted_backed_workplan_contracts":sorted(candidate_workplan_contracts),
    "accepted_backed_commit_contract":backed_commit_contract,
    "workplan_candidate_count":len(workplan_candidates),
    "commit_candidate_count":len(commit_candidates),
    "strict_pair_count":len(strict_pairs),
    "resolved_pair":resolved_pair,
    "strict_pairs":strict_pairs[:20],
    "backed_validation_surfaces":backed_validation_surfaces[:20],
    "source_modified":False,
    "cache_modified":False,
    "tree_modified":False,
    "ledger_modified":False,
    "native_backup_executed":False,
    "persistent_write_executed":False,
    "same_tree_continuation_started":False,
    "replay_modified":False,
    "training_started":False,
}
print(json.dumps(result,indent=2,sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json,sys
d=json.load(open(sys.argv[1]))

print("RESOLUTION_CLASSIFICATION="+str(d["classification"]))
print("MISSING_ROOT_COUNT="+str(d["missing_root_count"]))
print("MISSING_ROOT_IDS="+",".join(d["missing_root_ids"]))
print("ORIGINAL_WORKPLAN_SHA256="+str(d["original_workplan_sha256"]))
print("ORIGINAL_WAVE_SHA256="+str(d["original_wave_sha256"]))
print(
    "SOURCE_SNAPSHOT_ORIGINAL_WORKPLAN_BINDING_PRESERVED="
    +str(bool(d["source_snapshot_original_workplan_binding_preserved"])).lower()
)
print("ACCEPTED_BACKED_WORKPLAN_CONTRACTS="+",".join(d["accepted_backed_workplan_contracts"]))
print("ACCEPTED_BACKED_COMMIT_CONTRACT="+str(d["accepted_backed_commit_contract"]))
print("WORKPLAN_CANDIDATE_COUNT="+str(d["workplan_candidate_count"]))
print("COMMIT_CANDIDATE_COUNT="+str(d["commit_candidate_count"]))
print("STRICT_PAIR_COUNT="+str(d["strict_pair_count"]))

r=d.get("resolved_pair")
if r:
    print("RESOLVED_BACKED_WORKPLAN="+r["workplan_path"])
    print("RESOLVED_BACKED_WORKPLAN_SHA256="+r["workplan_sha256"])
    print("RESOLVED_BACKED_COMMIT="+r["commit_path"])
    print("RESOLVED_BACKED_COMMIT_SHA256="+r["commit_sha256"])
    print("RESOLVED_STRONG_LINK_COUNT="+str(r["strong_link_count"]))
    print("RESOLVED_EXPLICIT_CROSS_LINK="+str(bool(r["explicit_cross_link"])).lower())
    print("RESOLVED_SNAPSHOT_LINEAGE_LINK="+str(bool(r["snapshot_lineage_link"])).lower())
    print("RESOLVED_TRANSITIVE_WORKPLAN_LINK="+str(bool(r["transitive_workplan_link"])).lower())
    for path in r["commit_refs_workplan"]:
        print("RESOLVED_COMMIT_REFS_WORKPLAN path="+path)
    for row in r["referenced_artifact_links"]:
        print(
            "RESOLVED_TRANSITIVE_LINK "
            f"commit_field={row['commit_field']} "
            f"artifact_sha256={row['artifact_sha256']} "
            f"artifact_path={row['artifact_path']}"
        )

for i,row in enumerate(d["strict_pairs"],start=1):
    print(
        "STRICT_PAIR "
        f"rank={i} "
        f"workplan_sha={row['workplan_sha256']} "
        f"commit_sha={row['commit_sha256']} "
        f"strong_links={row['strong_link_count']} "
        f"explicit={str(bool(row['explicit_cross_link'])).lower()} "
        f"snapshot={str(bool(row['snapshot_lineage_link'])).lower()} "
        f"transitive={str(bool(row['transitive_workplan_link'])).lower()}"
    )
PY

RESOLUTION="$(
  grep '^RESOLUTION_CLASSIFICATION=' "$DETAILS" | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R2_R11_R1_EXACT_BACKED_ROOT_PAIR_RESOLVER_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  echo "RESOLUTION_CLASSIFICATION=$RESOLUTION"

  grep -E \
'^(MISSING_ROOT_COUNT|MISSING_ROOT_IDS|ORIGINAL_WORKPLAN_SHA256|ORIGINAL_WAVE_SHA256|SOURCE_SNAPSHOT_ORIGINAL_WORKPLAN_BINDING_PRESERVED|ACCEPTED_BACKED_WORKPLAN_CONTRACTS|ACCEPTED_BACKED_COMMIT_CONTRACT|WORKPLAN_CANDIDATE_COUNT|COMMIT_CANDIDATE_COUNT|STRICT_PAIR_COUNT|RESOLVED_BACKED_WORKPLAN|RESOLVED_BACKED_WORKPLAN_SHA256|RESOLVED_BACKED_COMMIT|RESOLVED_BACKED_COMMIT_SHA256|RESOLVED_STRONG_LINK_COUNT|RESOLVED_EXPLICIT_CROSS_LINK|RESOLVED_SNAPSHOT_LINEAGE_LINK|RESOLVED_TRANSITIVE_WORKPLAN_LINK|RESOLVED_COMMIT_REFS_WORKPLAN|RESOLVED_TRANSITIVE_LINK|STRICT_PAIR)' \
    "$DETAILS" || true

  if [ "$RESOLUTION" = "EXACT_BACKED_ROOT_WORKPLAN_COMMIT_PAIR_UNIQUELY_RESOLVED" ]; then
    echo "R46_R13_R2_EXACT_BACKED_PAIR_READY=true"
    echo "NEXT=R46_R13_R2_R12_PREFLIGHT_ORIGINAL_WORKPLAN_WAVE_WITH_EXACT_BACKED_PAIR_AND_SINGLE_EVENT_TERMINAL_NO_WRITE"
  elif [ "$RESOLUTION" = "MULTIPLE_PROVENANCE_VALID_BACKED_ROOT_PAIRS_REMAIN" ]; then
    echo "R46_R13_R2_EXACT_BACKED_PAIR_READY=false"
    echo "NEXT=R46_R13_R2_R11_R2_DISAMBIGUATE_BACKED_PAIR_USING_PRODUCTION_VALIDATION_FIELDS"
  else
    echo "R46_R13_R2_EXACT_BACKED_PAIR_READY=false"
    echo "NEXT=R46_R13_R2_R11_R2_AUDIT_BACKED_PAIR_PROVENANCE_FIELDS_AND_IMPORTED_VALIDATOR"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R2_R11_R1_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
