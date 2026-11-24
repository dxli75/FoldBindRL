#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R5B
# READ-ONLY: resolve the exact search-time vs replay packing-fingerprint mismatch.
# No Anchor replay, no packing writes, no reward, no backup, no training, no GPU.
#
# Server:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26E_R5B_audit_exact_search_vs_replay_packing_fingerprints.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"
    local cache_src="$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
    local provider_src="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local r5_resolver="$tmp/120F26E_R5_exact_runtime_inputs.json"
    local r5_result="$tmp/120F26E_R5_current_anchor_realization.json"

    local report="$tmp/120F26E_R5B_search_vs_replay_fingerprints.json"
    local detail="$tmp/120F26E_R5B_search_vs_replay_fingerprints.txt"
    local log="$tmp/120F26E_R5B_audit.log"
    local summary="$tmp/120F26E_R5B_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$detail"

    local rc=0
    for f in "$python_bin" "$portfolio" "$chemistry" "$replay_src" "$cache_src" \
             "$provider_src" "$r5_resolver" "$r5_result"
    do
        if [ ! -e "$f" ]; then
            echo "MISSING=$f" >> "$log"
            rc=1
        fi
    done
    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5B_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local portfolio_before chemistry_before replay_before cache_before provider_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    replay_before="$(sha256sum "$replay_src" | awk '{print $1}')"
    cache_before="$(sha256sum "$cache_src" | awk '{print $1}')"
    provider_before="$(sha256sum "$provider_src" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$project" "$portfolio" "$chemistry" "$replay_src" "$cache_src" \
      "$provider_src" "$r5_resolver" "$r5_result" \
      "$portfolio_sha" "$chemistry_sha" "$report" "$detail" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import ast, hashlib, json, re, sys
from pathlib import Path
from collections import defaultdict

(
    project_s, portfolio_s, chemistry_s, replay_src_s, cache_src_s,
    provider_src_s, resolver_s, r5_result_s, portfolio_sha, chemistry_sha,
    report_s, detail_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_p = Path(portfolio_s).resolve()
chemistry_p = Path(chemistry_s).resolve()
replay_src = Path(replay_src_s).resolve()
cache_src = Path(cache_src_s).resolve()
provider_src = Path(provider_src_s).resolve()
resolver_p = Path(resolver_s).resolve()
r5_result_p = Path(r5_result_s).resolve()
report_p = Path(report_s).resolve()
detail_p = Path(detail_s).resolve()

FAIL_REASON = "replayed terminal packing fingerprints differ from the search record"
SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def sha256(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()

def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))

def walk(obj, prefix=""):
    if isinstance(obj, dict):
        yield prefix, obj
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            yield from walk(v, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            yield from walk(v, f"{prefix}[{i}]")

def cand_hits(doc, cid):
    return [(p, d) for p, d in walk(doc) if isinstance(d, dict) and str(d.get("candidate_id","")) == cid]

def first_str(rows, keys):
    for _, d in rows:
        for k in keys:
            v = d.get(k)
            if isinstance(v, str) and v:
                return v
    return ""

if sha256(portfolio_p) != portfolio_sha:
    raise SystemExit("R5B_PORTFOLIO_SHA_DIFFERS")
if sha256(chemistry_p) != chemistry_sha:
    raise SystemExit("R5B_CHEMISTRY_SHA_DIFFERS")

portfolio = load(portfolio_p)
chemistry = load(chemistry_p)
resolver = load(resolver_p)
r5_result = load(r5_result_p)

if r5_result.get("status") != "FAIL" or r5_result.get("reason") != FAIL_REASON:
    raise SystemExit("R5B_R5_FAILURE_SIGNATURE_DIFFERS")

# Exact installed replay comparison.
src = replay_src.read_text(encoding="utf-8", errors="replace")
tree = ast.parse(src, filename=str(replay_src))
parents = {}
for n in ast.walk(tree):
    for c in ast.iter_child_nodes(n):
        parents[c] = n

raise_node = None
for n in ast.walk(tree):
    if isinstance(n, ast.Raise):
        try:
            rendered = ast.unparse(n)
        except Exception:
            rendered = ast.dump(n)
        if FAIL_REASON in rendered:
            raise_node = n
            break
if raise_node is None:
    raise SystemExit("R5B_REAL_REPLAY_RAISE_NOT_FOUND")

cur = raise_node
if_node = None
func_node = None
while cur in parents:
    cur = parents[cur]
    if if_node is None and isinstance(cur, ast.If):
        if_node = cur
    if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
        func_node = cur
        break
if if_node is None or func_node is None:
    raise SystemExit("R5B_REPLAY_COMPARE_CONTEXT_NOT_FOUND")

compare_expr = ast.unparse(if_node.test)
lines = src.splitlines()
lo = max(1, if_node.lineno - 18)
hi = min(len(lines), raise_node.lineno + 14)
excerpt = [f"{i}:{lines[i-1]}" for i in range(lo, hi+1)]

# Current two chemistry-pass candidates.
chem_rows = chemistry.get("results", [])
if not isinstance(chem_rows, list) or len(chem_rows) != 2:
    raise SystemExit("R5B_CHEMISTRY_RESULT_COUNT_DIFFERS")
candidate_ids = sorted({str(x.get("candidate_id","")) for x in chem_rows})
if len(candidate_ids) != 2 or any(not SHA_RE.fullmatch(x) for x in candidate_ids):
    raise SystemExit("R5B_CURRENT_CANDIDATE_SET_INVALID")

candidates = {}
for cid in candidate_ids:
    rows = cand_hits(portfolio, cid)
    rows += cand_hits(chemistry, cid)
    if not rows:
        raise SystemExit("R5B_CANDIDATE_NOT_FOUND:" + cid)

    packing_rows = [(p,d) for p,d in rows if isinstance(d.get("terminal_compatible_packing_fingerprints"), list)]
    if not packing_rows:
        raise SystemExit("R5B_EXPECTED_PACKING_SET_MISSING:" + cid)
    p0, d0 = packing_rows[0]
    expected = tuple(sorted(set(str(x) for x in d0["terminal_compatible_packing_fingerprints"])))
    if not expected or any(not SHA_RE.fullmatch(x) for x in expected):
        raise SystemExit("R5B_EXPECTED_PACKING_SET_INVALID:" + cid)

    candidates[cid] = {
        "candidate_id": cid,
        "record_path": p0,
        "root_id": first_str(rows, ("root_id",)),
        "context_id": first_str(rows, ("context_id",)),
        "scaffold_id": first_str(rows, ("scaffold_id",)),
        "sequence": first_str(rows, ("binder_sequence","sequence")),
        "path_fingerprint": first_str(rows, ("path_fingerprint","search_path_fingerprint")),
        "expected": list(expected),
    }
    if not candidates[cid]["context_id"] or not candidates[cid]["sequence"]:
        raise SystemExit("R5B_CANDIDATE_IDENTITY_INCOMPLETE:" + cid)

# Verify serialization/provider sources are readable and syntactically valid.
cache_text = cache_src.read_text(encoding="utf-8", errors="replace")
provider_text = provider_src.read_text(encoding="utf-8", errors="replace")
ast.parse(cache_text, filename=str(cache_src))
ast.parse(provider_text, filename=str(provider_src))

# Scan persistent decision cache for same context+sequence.
decision_root = project / "cache/on_demand_packing_decisions"
decision_hits = defaultdict(list)
scanned = 0
if decision_root.exists():
    for fp in decision_root.rglob("*.json"):
        if not fp.is_file():
            continue
        try:
            if fp.stat().st_size > 32*1024*1024:
                continue
            raw = fp.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        scanned += 1
        relevant = [
            cid for cid, info in candidates.items()
            if info["context_id"] in raw and info["sequence"] in raw
        ]
        if not relevant:
            continue
        try:
            doc = json.loads(raw)
        except Exception:
            continue

        all_dicts = list(walk(doc))
        for cid in relevant:
            info = candidates[cid]
            for kp, d in all_dicts:
                if not isinstance(d, dict):
                    continue
                blob = json.dumps(d, ensure_ascii=False, sort_keys=True)
                if info["context_id"] not in blob or info["sequence"] not in blob:
                    continue
                fps = d.get("packing_fingerprints")
                if not isinstance(fps, list):
                    continue
                decision_hits[cid].append({
                    "path": str(fp.resolve()),
                    "record_path": kp,
                    "file_sha256": sha256(fp),
                    "request_key": d.get("request_key", d.get("runtime_request_key")),
                    "provider_id": d.get("provider_id"),
                    "config_fingerprint": d.get("config_fingerprint"),
                    "feasible": d.get("feasible"),
                    "reason": d.get("reason"),
                    "packing_fingerprints": sorted(set(str(x) for x in fps)),
                })

# Also scan current wave/tree files to capture search-time provider/config/request fields.
search_hits = defaultdict(list)
search_scanned = 0
for base in (
    project / "cache/interleaved_mcts_expanded_wave_runs",
    project / "cache/interleaved_mcts_wave_runs",
    project / "cache/interleaved_mcts_tree_snapshots",
):
    if not base.exists():
        continue
    for fp in base.rglob("*.json"):
        if not fp.is_file():
            continue
        try:
            if fp.stat().st_size > 64*1024*1024:
                continue
            raw = fp.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        search_scanned += 1
        rel = [cid for cid, info in candidates.items() if cid in raw or (
            info["context_id"] in raw and info["sequence"] in raw
        )]
        if not rel:
            continue
        try:
            doc = json.loads(raw)
        except Exception:
            continue
        interesting = []
        def collect(x, prefix=""):
            if isinstance(x, dict):
                for k,v in x.items():
                    kp = f"{prefix}.{k}" if prefix else str(k)
                    lk = str(k).lower()
                    if any(t in lk for t in (
                        "packing_fingerprint", "request_key", "config_fingerprint",
                        "terminal_compatible_packing_fingerprints", "path_fingerprint"
                    )):
                        interesting.append({"keypath": kp, "value": v})
                    collect(v, kp)
            elif isinstance(x, list):
                for i,v in enumerate(x):
                    collect(v, f"{prefix}[{i}]")
        collect(doc)
        for cid in rel:
            search_hits[cid].append({
                "path": str(fp.resolve()),
                "file_sha256": sha256(fp),
                "fields": interesting[:300],
            })

# Classify exact candidate mismatch.
classification = {}
for cid in candidate_ids:
    expected = tuple(candidates[cid]["expected"])
    observed = sorted({
        tuple(hit["packing_fingerprints"])
        for hit in decision_hits[cid]
        if hit.get("packing_fingerprints")
    })
    matching = [x for x in observed if x == expected]
    differing = [x for x in observed if x != expected]
    if matching and not differing:
        label = "CACHE_MATCHES_SEARCH_R5_RUNTIME_REQUEST_SELECTION_DRIFT"
    elif matching and differing:
        label = "MULTIPLE_CACHE_DECISIONS_FOR_SAME_CONTEXT_SEQUENCE"
    elif differing:
        label = "SEARCH_RECORD_DIFFERS_FROM_PERSISTED_DECISION_SET"
    else:
        label = "NO_PERSISTED_DECISION_FOR_EXACT_CONTEXT_SEQUENCE"
    classification[cid] = {
        "label": label,
        "expected": list(expected),
        "observed_unique_sets": [list(x) for x in observed],
        "decision_hit_count": len(decision_hits[cid]),
    }

labels = {v["label"] for v in classification.values()}
aggregate = next(iter(labels)) if len(labels) == 1 else "MIXED:" + ",".join(sorted(labels))

result = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "real_replay_source": str(replay_src),
    "real_replay_source_sha256": sha256(replay_src),
    "real_replay_function": func_node.name,
    "real_replay_compare": compare_expr,
    "source_excerpt": excerpt,
    "r5_runtime": resolver,
    "candidates": candidates,
    "decision_cache_root": str(decision_root),
    "decision_cache_json_scanned": scanned,
    "decision_hits": decision_hits,
    "search_artifact_json_scanned": search_scanned,
    "search_hits": search_hits,
    "classification": classification,
    "aggregate_classification": aggregate,
}
report_p.write_text(json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2)+"\n", encoding="utf-8")

with detail_p.open("w", encoding="utf-8") as f:
    f.write("===== REAL REPLAY SOURCE =====\n")
    f.write(f"FILE={replay_src}\nFUNCTION={func_node.name}\nCOMPARE={compare_expr}\n")
    for x in excerpt:
        f.write(x+"\n")
    for cid in candidate_ids:
        f.write("\n===== CANDIDATE "+cid+" =====\n")
        f.write("SEARCH="+json.dumps(candidates[cid], ensure_ascii=False, sort_keys=True)+"\n")
        f.write("CLASS="+json.dumps(classification[cid], ensure_ascii=False, sort_keys=True)+"\n")
        f.write("DECISION_HITS=\n")
        for h in decision_hits[cid]:
            f.write(json.dumps(h, ensure_ascii=False, sort_keys=True)+"\n")
        f.write("SEARCH_HITS=\n")
        for h in search_hits[cid]:
            f.write(json.dumps(h, ensure_ascii=False, sort_keys=True)+"\n")

print("F26E_R5B_AUDIT=PASS")
print("REAL_REPLAY_SOURCE="+str(replay_src))
print("REAL_REPLAY_FUNCTION="+func_node.name)
print("REAL_REPLAY_COMPARE="+compare_expr)
print("CURRENT_CANDIDATE_COUNT="+str(len(candidate_ids)))
print("DECISION_CACHE_JSON_SCANNED="+str(scanned))
print("SEARCH_ARTIFACT_JSON_SCANNED="+str(search_scanned))
for cid in candidate_ids:
    c = classification[cid]
    print("CANDIDATE="+cid+
          " EXPECTED_COUNT="+str(len(c["expected"]))+
          " OBSERVED_SET_COUNT="+str(len(c["observed_unique_sets"]))+
          " CLASSIFICATION="+c["label"])
print("AGGREGATE_CLASSIFICATION="+aggregate)
print("REPORT="+str(report_p))
print("DETAIL="+str(detail_p))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5B_STATUS=FAIL"
            echo "REASON=EXACT_SEARCH_VS_REPLAY_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local portfolio_after chemistry_after replay_after cache_after provider_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    replay_after="$(sha256sum "$replay_src" | awk '{print $1}')"
    cache_after="$(sha256sum "$cache_src" | awk '{print $1}')"
    provider_after="$(sha256sum "$provider_src" | awk '{print $1}')"

    if [ "$portfolio_before" != "$portfolio_after" ] \
       || [ "$chemistry_before" != "$chemistry_after" ] \
       || [ "$replay_before" != "$replay_after" ] \
       || [ "$cache_before" != "$cache_after" ] \
       || [ "$provider_before" != "$provider_after" ]; then
        {
            echo "STAGE_120F26E_R5B_STATUS=FAIL"
            echo "REASON=IMMUTABLE_INPUT_CHANGED_DURING_READ_ONLY_AUDIT"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local aggregate
    aggregate="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["aggregate_classification"])' "$report")"

    {
        echo "STAGE_120F26E_R5B_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "REAL_REPLAY_COMPARE_CONFIRMED=true"
        echo "AGGREGATE_CLASSIFICATION=$aggregate"
        echo "ANCHOR_REALIZATION_STARTED=false"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=120F26E_R6_REPAIR_EXACT_PACKING_REPLAY_IDENTITY"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
