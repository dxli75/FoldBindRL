#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R7B
#
# READ-ONLY authority resolver after R7A:
#   REPLAY_RUNTIME_PROVIDER_OR_GEOMETRY_AUTHORITY_DIFFERS_FROM_SEARCH
#
# This stage does NOT guess which side differs. It reads R7A's exact per-candidate
# provider_id and geometry_fingerprint comparison, then traces the historical
# search-time geometry fingerprint through immutable project artifacts and the
# installed StaticGeometry implementation.
#
# No source/config/cache writes. No Anchor execution. No packing execution.
# No reward, MCTS backup, replay dataset, training, promotion, or GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26E_R7B_audit_exact_search_time_geometry_authority.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local r7a="$tmp/120F26E_R7A_persistent_authority_and_evidence.json"
    local static_geometry="$project/src/foldbindrl/runtime/static_geometry.py"
    local resolver_src="$project/src/foldbindrl/runtime/static_geometry_resolver.py"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"

    local report="$tmp/120F26E_R7B_search_time_geometry_authority.json"
    local detail="$tmp/120F26E_R7B_search_time_geometry_authority.txt"
    local log="$tmp/120F26E_R7B_audit.log"
    local summary="$tmp/120F26E_R7B_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$detail"
    : > "$summary"

    local rc=0
    for p in "$python_bin" "$r7a" "$static_geometry" "$resolver_src" "$replay_src"; do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7B_STATUS=FAIL"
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

    local sg_before resolver_before replay_before
    sg_before="$(sha256sum "$static_geometry" | awk '{print $1}')"
    resolver_before="$(sha256sum "$resolver_src" | awk '{print $1}')"
    replay_before="$(sha256sum "$replay_src" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$r7a" "$static_geometry" "$resolver_src" "$replay_src" \
        "$report" "$detail" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    r7a_s,
    static_geometry_s,
    resolver_s,
    replay_s,
    report_s,
    detail_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
r7a_p = Path(r7a_s).resolve()
static_geometry_p = Path(static_geometry_s).resolve()
resolver_p = Path(resolver_s).resolve()
replay_p = Path(replay_s).resolve()
report_p = Path(report_s).resolve()
detail_p = Path(detail_s).resolve()

SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def excerpt(text, lineno, before=10, after=25):
    lines = text.splitlines()
    if not lineno:
        return []
    lo = max(1, int(lineno) - before)
    hi = min(len(lines), int(lineno) + after)
    return [f"{i}:{lines[i-1]}" for i in range(lo, hi + 1)]

def unparse(node):
    try:
        return ast.unparse(node)
    except Exception:
        return ast.dump(node)

def walk_json(obj, prefix=""):
    if isinstance(obj, dict):
        yield prefix, obj
        for key, value in obj.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            yield from walk_json(value, kp)
    elif isinstance(obj, list):
        for i, value in enumerate(obj):
            yield from walk_json(value, f"{prefix}[{i}]")

r7a = load(r7a_p)
if r7a.get("status") != "PASS":
    raise SystemExit("R7B_R7A_REPORT_NOT_PASS")
if r7a.get("classification") != \
        "REPLAY_RUNTIME_PROVIDER_OR_GEOMETRY_AUTHORITY_DIFFERS_FROM_SEARCH":
    raise SystemExit(
        "R7B_R7A_CLASSIFICATION_DIFFERS:"
        + str(r7a.get("classification"))
    )

candidate_rows = r7a.get("candidate_results")
if not isinstance(candidate_rows, dict) or not candidate_rows:
    raise SystemExit("R7B_R7A_CANDIDATE_RESULTS_MISSING")

provider_mismatch = []
geometry_mismatch = []
search_geometry_fps = set()
runtime_geometry_fps = set()
search_provider_ids = set()
runtime_provider_ids = set()

for cid, row in sorted(candidate_rows.items()):
    if not isinstance(row, dict):
        raise SystemExit("R7B_R7A_CANDIDATE_ROW_INVALID:" + cid)

    search_provider = str(row.get("persistent_provider_id", ""))
    runtime_provider = str(row.get("runtime_provider_id", ""))
    search_geom = str(row.get("persistent_geometry_fingerprint", ""))
    runtime_geom = str(row.get("runtime_geometry_fingerprint", ""))

    if not search_provider or not runtime_provider:
        raise SystemExit("R7B_PROVIDER_ID_MISSING:" + cid)
    if not SHA_RE.fullmatch(search_geom) or not SHA_RE.fullmatch(runtime_geom):
        raise SystemExit("R7B_GEOMETRY_FINGERPRINT_INVALID:" + cid)

    search_provider_ids.add(search_provider)
    runtime_provider_ids.add(runtime_provider)
    search_geometry_fps.add(search_geom)
    runtime_geometry_fps.add(runtime_geom)

    if search_provider != runtime_provider:
        provider_mismatch.append(cid)
    if search_geom != runtime_geom:
        geometry_mismatch.append(cid)

if not provider_mismatch and not geometry_mismatch:
    raise SystemExit("R7B_R7A_CLASSIFICATION_NOT_REPRODUCED")

# ---------------------------------------------------------------------
# Inspect exact installed geometry fingerprint construction.
# ---------------------------------------------------------------------
sg_text = static_geometry_p.read_text(encoding="utf-8", errors="replace")
resolver_text = resolver_p.read_text(encoding="utf-8", errors="replace")
replay_text = replay_p.read_text(encoding="utf-8", errors="replace")

sg_tree = ast.parse(sg_text, filename=str(static_geometry_p))
resolver_tree = ast.parse(resolver_text, filename=str(resolver_p))
ast.parse(replay_text, filename=str(replay_p))

geometry_source_hits = []
for node in ast.walk(sg_tree):
    rendered = unparse(node)
    if "geometry_fingerprint" in rendered:
        geometry_source_hits.append({
            "node_type": type(node).__name__,
            "lineno": getattr(node, "lineno", None),
            "rendered": rendered[:4000],
            "excerpt": excerpt(sg_text, getattr(node, "lineno", None), 8, 30),
        })

resolver_source_hits = []
for node in ast.walk(resolver_tree):
    rendered = unparse(node)
    if "geometry_fingerprint" in rendered or "StaticGeometryContext" in rendered:
        resolver_source_hits.append({
            "node_type": type(node).__name__,
            "lineno": getattr(node, "lineno", None),
            "rendered": rendered[:4000],
            "excerpt": excerpt(resolver_text, getattr(node, "lineno", None), 8, 35),
        })

# ---------------------------------------------------------------------
# Search immutable/current JSON artifacts for exact historical geometry fp.
# Search broad cache/config/run roots, but only JSON and bounded size.
# ---------------------------------------------------------------------
scan_roots = [
    project / "cache",
    project / "configs",
    project / "runs",
    project / "releases",
]
scan_roots = [p for p in scan_roots if p.exists()]

interesting_key = re.compile(
    r"(geometry|context|scaffold|pose|field|receptor|verified|rotamer|provider|"
    r"artifact|path|sha|fingerprint|packing|target|config)",
    re.I,
)

historical_hits = {fp: [] for fp in sorted(search_geometry_fps)}
runtime_hits = {fp: [] for fp in sorted(runtime_geometry_fps)}
scanned_json = 0

def collect_nearby(obj, limit=300):
    rows = []
    for kp, value in walk_json(obj):
        if not isinstance(value, dict):
            continue
        for key, item in value.items():
            if interesting_key.search(str(key)):
                if isinstance(item, (str, int, float, bool)) or item is None:
                    rows.append({
                        "record_path": kp,
                        "key": str(key),
                        "value": item,
                    })
                    if len(rows) >= limit:
                        return rows
    return rows

all_fps = set(historical_hits) | set(runtime_hits)

for root in scan_roots:
    for path in root.rglob("*.json"):
        if not path.is_file():
            continue
        try:
            if path.stat().st_size > 64 * 1024 * 1024:
                continue
            raw = path.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        scanned_json += 1
        present = [fp for fp in all_fps if fp in raw]
        if not present:
            continue
        try:
            doc = json.loads(raw)
        except Exception:
            continue

        nearby = collect_nearby(doc)
        for fp in present:
            hit = {
                "path": str(path.resolve()),
                "file_sha256": sha256(path.resolve()),
                "nearby_fields": nearby,
            }
            if fp in historical_hits:
                historical_hits[fp].append(hit)
            if fp in runtime_hits:
                runtime_hits[fp].append(hit)

# Summarize possible authority-bearing artifacts. Persistent decision records
# alone prove the old fingerprint existed, but are not enough to reconstruct
# geometry authority. We prioritize hits with explicit path/artifact/receptor/
# field/scaffold/context data.
def authority_score(hit):
    score = 0
    keys = []
    for row in hit.get("nearby_fields", []):
        key = row.get("key", "").lower()
        keys.append(key)
        if "receptor" in key:
            score += 12
        if "field" in key:
            score += 10
        if "scaffold" in key:
            score += 10
        if "verified" in key:
            score += 8
        if "context" in key:
            score += 7
        if "artifact" in key or "path" in key:
            score += 5
        if "provider" in key:
            score += 4
    path = hit.get("path", "")
    if "on_demand_packing_decisions" in path:
        score -= 10
    return score

ranked_historical = {}
for fp, hits in historical_hits.items():
    rows = []
    for hit in hits:
        rows.append({**hit, "authority_score": authority_score(hit)})
    ranked_historical[fp] = sorted(
        rows,
        key=lambda x: (-x["authority_score"], x["path"]),
    )

# Classification used to choose the repair branch.
if provider_mismatch and geometry_mismatch:
    classification = "PROVIDER_AND_GEOMETRY_AUTHORITY_MISMATCH"
elif provider_mismatch:
    classification = "PROVIDER_AUTHORITY_MISMATCH_ONLY"
else:
    classification = "GEOMETRY_AUTHORITY_MISMATCH_ONLY"

historical_authority_reference_count = sum(
    1
    for rows in ranked_historical.values()
    for hit in rows
    if hit["authority_score"] > 0
)

if classification == "GEOMETRY_AUTHORITY_MISMATCH_ONLY":
    if historical_authority_reference_count > 0:
        next_stage = "120F26E_R7C_RESOLVE_AND_REPLAY_WITH_EXACT_SEARCH_TIME_GEOMETRY"
    else:
        next_stage = "120F26E_R7C_REPAIR_GEOMETRY_PROVENANCE_AND_GENERATE_FRESH_TERMINAL_EVENT"
elif classification == "PROVIDER_AUTHORITY_MISMATCH_ONLY":
    next_stage = "120F26E_R7C_RESTORE_SEARCH_TIME_PACKING_PROVIDER_AUTHORITY"
else:
    next_stage = "120F26E_R7C_RESTORE_SEARCH_TIME_PROVIDER_AND_GEOMETRY_AUTHORITY"

result = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "next_stage": next_stage,
    "provider_mismatch_candidates": provider_mismatch,
    "geometry_mismatch_candidates": geometry_mismatch,
    "search_provider_ids": sorted(search_provider_ids),
    "runtime_provider_ids": sorted(runtime_provider_ids),
    "search_geometry_fingerprints": sorted(search_geometry_fps),
    "runtime_geometry_fingerprints": sorted(runtime_geometry_fps),
    "candidate_comparison": candidate_rows,
    "static_geometry_fingerprint_source_hits": geometry_source_hits,
    "resolver_source_hits": resolver_source_hits,
    "json_scanned": scanned_json,
    "historical_geometry_hits": ranked_historical,
    "runtime_geometry_hits": runtime_hits,
    "historical_authority_reference_count": historical_authority_reference_count,
}
report_p.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

with detail_p.open("w", encoding="utf-8") as f:
    f.write("CLASSIFICATION=" + classification + "\n")
    f.write("NEXT=" + next_stage + "\n")
    f.write("PROVIDER_MISMATCH_CANDIDATES=" + json.dumps(provider_mismatch) + "\n")
    f.write("GEOMETRY_MISMATCH_CANDIDATES=" + json.dumps(geometry_mismatch) + "\n")
    f.write("SEARCH_PROVIDER_IDS=" + json.dumps(sorted(search_provider_ids)) + "\n")
    f.write("RUNTIME_PROVIDER_IDS=" + json.dumps(sorted(runtime_provider_ids)) + "\n")
    f.write("SEARCH_GEOMETRY_FINGERPRINTS=" + json.dumps(sorted(search_geometry_fps)) + "\n")
    f.write("RUNTIME_GEOMETRY_FINGERPRINTS=" + json.dumps(sorted(runtime_geometry_fps)) + "\n")
    f.write("HISTORICAL_AUTHORITY_REFERENCE_COUNT=" + str(historical_authority_reference_count) + "\n")

    for cid, row in sorted(candidate_rows.items()):
        f.write("\n===== CANDIDATE " + cid + " =====\n")
        f.write(json.dumps(row, ensure_ascii=False, sort_keys=True, indent=2) + "\n")

    f.write("\n===== STATIC GEOMETRY FINGERPRINT SOURCE =====\n")
    for hit in geometry_source_hits:
        for line in hit["excerpt"]:
            f.write(line + "\n")

    f.write("\n===== STATIC GEOMETRY RESOLVER SOURCE =====\n")
    for hit in resolver_source_hits[:20]:
        for line in hit["excerpt"]:
            f.write(line + "\n")

    for fp, hits in ranked_historical.items():
        f.write("\n===== HISTORICAL GEOMETRY " + fp + " =====\n")
        for hit in hits[:40]:
            f.write(
                "SCORE=" + str(hit["authority_score"])
                + " PATH=" + hit["path"] + "\n"
            )
            for row in hit["nearby_fields"][:80]:
                f.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n")

print("F26E_R7B_AUDIT=PASS")
print("CLASSIFICATION=" + classification)
print("PROVIDER_MISMATCH_COUNT=" + str(len(provider_mismatch)))
print("GEOMETRY_MISMATCH_COUNT=" + str(len(geometry_mismatch)))
print("SEARCH_PROVIDER_IDS=" + json.dumps(sorted(search_provider_ids)))
print("RUNTIME_PROVIDER_IDS=" + json.dumps(sorted(runtime_provider_ids)))
print("SEARCH_GEOMETRY_FINGERPRINTS=" + json.dumps(sorted(search_geometry_fps)))
print("RUNTIME_GEOMETRY_FINGERPRINTS=" + json.dumps(sorted(runtime_geometry_fps)))
print("HISTORICAL_AUTHORITY_REFERENCE_COUNT=" + str(historical_authority_reference_count))
for fp, hits in ranked_historical.items():
    print(
        "HISTORICAL_GEOMETRY_TOP_HIT="
        + fp + ":"
        + (
            (hits[0]["path"] + ":score=" + str(hits[0]["authority_score"]))
            if hits else "NONE"
        )
    )
print("NEXT=" + next_stage)
print("REPORT=" + str(report_p))
print("DETAIL=" + str(detail_p))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7B_STATUS=FAIL"
            echo "REASON=EXACT_SEARCH_TIME_GEOMETRY_AUTHORITY_AUDIT_FAILED"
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

    local sg_after resolver_after replay_after
    sg_after="$(sha256sum "$static_geometry" | awk '{print $1}')"
    resolver_after="$(sha256sum "$resolver_src" | awk '{print $1}')"
    replay_after="$(sha256sum "$replay_src" | awk '{print $1}')"

    if [ "$sg_before" != "$sg_after" ] \
       || [ "$resolver_before" != "$resolver_after" ] \
       || [ "$replay_before" != "$replay_after" ]; then
        {
            echo "STAGE_120F26E_R7B_STATUS=FAIL"
            echo "REASON=SOURCE_CHANGED_DURING_READ_ONLY_AUDIT"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local classification next_stage
    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_stage="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_stage"])' "$report")"

    {
        echo "STAGE_120F26E_R7B_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "CLASSIFICATION=$classification"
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
        echo "NEXT=$next_stage"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
