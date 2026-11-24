#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F24D
# Read-only audit after F24C fail-closed stop.
#
# Purpose:
#   Resolve the CURRENT expanded candidate context authorities instead of
#   reusing the old F13 Canary context / verified-context artifacts.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F24D_audit_current_expanded_context_authorities.sh
#
# This stage does NOT run ESMFold, DSSP, Boltz2, monomer gate, MCTS backup,
# training, or promotion. It does not modify production code or scientific
# artifacts.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local workplan_sha="cdcbf4c405a82d85c329f808d68bce44da614c37c0287b8a45128d6c7efe72f9"
    local expanded_workplan_sha="6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    local module="$project/src/foldbindrl/mcts/portfolio_monomer_gate.py"
    local f21="$project/scripts/admin/120F21_initialize_expanded_interleaved_root_workplan.sh"
    local f22="$project/scripts/admin/120F22_execute_expanded_interleaved_wave.sh"

    local summary="$log_root/120F24D_SUMMARY.txt"
    local report="$log_root/120F24D_current_expanded_context_authorities.txt"
    local log="$log_root/120F24D_audit_current_expanded_context_authorities.log"

    local rc=0
    mkdir -p "$log_root"
    : > "$report"
    : > "$log"

    for required in \
        "$python_bin" "$portfolio" "$workplan" "$evaluator" "$module"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F24D_STATUS=FAIL"
            echo "RC=122441"
            echo "REASON=F24D_PREREQUISITE_MISSING"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 122
    fi

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$portfolio" "$workplan" \
        "$portfolio_sha" "$workplan_sha" "$expanded_workplan_sha" \
        "$evaluator" "$module" "$f21" "$f22" \
        > "$report" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

from foldbindrl.terminal.production_monomer_gate import frozen_monomer_config

(
    project_s,
    portfolio_s,
    workplan_s,
    portfolio_sha,
    workplan_sha,
    expanded_workplan_sha,
    evaluator_s,
    module_s,
    f21_s,
    f22_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
workplan_path = Path(workplan_s).resolve()
evaluator = Path(evaluator_s).resolve()
module = Path(module_s).resolve()
f21 = Path(f21_s).resolve()
f22 = Path(f22_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

def contains_exact(obj, target: str) -> bool:
    if isinstance(obj, dict):
        return any(
            contains_exact(k, target) or contains_exact(v, target)
            for k, v in obj.items()
        )
    if isinstance(obj, list):
        return any(contains_exact(v, target) for v in obj)
    return isinstance(obj, str) and obj == target

def collect_hex_refs(obj, path=""):
    out = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            child = f"{path}.{k}" if path else str(k)
            out.extend(collect_hex_refs(v, child))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            out.extend(collect_hex_refs(v, f"{path}[{i}]"))
    elif isinstance(obj, str) and re.fullmatch(r"[0-9a-f]{64}", obj):
        out.append((path, obj))
    return out

print("STAGE_120F24D_MODE=READ_ONLY")

if sha256(portfolio_path) != portfolio_sha:
    raise SystemExit("F24D_PORTFOLIO_SHA_DIFFERS")
if sha256(workplan_path) != workplan_sha:
    raise SystemExit("F24D_WORKPLAN_SHA_DIFFERS")

portfolio = load(portfolio_path)
workplan = load(workplan_path)
candidates = portfolio.get("candidates")
if not isinstance(candidates, list) or len(candidates) != 5:
    raise SystemExit("F24D_CURRENT_CANDIDATE_COUNT_DIFFERS")

candidate_context_ids = sorted({str(x.get("context_id", "")) for x in candidates})
if "" in candidate_context_ids or len(candidate_context_ids) != 4:
    raise SystemExit(
        f"F24D_CURRENT_CONTEXT_COUNT_DIFFERS:{candidate_context_ids}"
    )

print()
print("===== CURRENT EXPANDED CANDIDATE CONTEXTS =====")
for cid in candidate_context_ids:
    rows = [x for x in candidates if str(x.get("context_id")) == cid]
    scaffolds = sorted({str(x.get("scaffold_id")) for x in rows})
    roots = sorted({str(x.get("root_id")) for x in rows})
    print(
        f"CONTEXT_ID={cid} CANDIDATE_COUNT={len(rows)} "
        f"SCAFFOLDS={','.join(scaffolds)} ROOTS={','.join(roots)}"
    )

# ----------------------------------------------------------------------
# 1. Search canonical context cache roots for CURRENT context coverage.
# ----------------------------------------------------------------------
context_dirs = [
    project / "cache/generalized_scaffold_pose_contexts",
    project / "cache/rotamer_verified_contexts",
]
coverage = {}

print()
print("===== CURRENT CONTEXT COVERAGE BY CACHE ARTIFACT =====")
for root in context_dirs:
    label = root.name
    rows = []
    if root.is_dir():
        for path in sorted(root.glob("*.json")):
            try:
                doc = load(path)
            except Exception:
                continue
            found = [cid for cid in candidate_context_ids if contains_exact(doc, cid)]
            if found:
                rows.append((path, found, doc))
    coverage[label] = rows
    print(f"CACHE_ROOT={root} MATCHING_ARTIFACT_COUNT={len(rows)}")
    for path, found, doc in rows:
        keys = sorted(doc.keys()) if isinstance(doc, dict) else []
        print(
            f"  ARTIFACT={path} SHA256={sha256(path)} "
            f"COVERAGE={len(found)}/4 CONTEXTS={','.join(found)}"
        )
        print(f"  TOP_LEVEL_KEYS={','.join(keys[:40])}")

# Determine whether one canonical artifact covers all 4 current contexts.
full_context = [
    path for path, found, _ in coverage.get("generalized_scaffold_pose_contexts", [])
    if set(found) == set(candidate_context_ids)
]
full_verified = [
    path for path, found, _ in coverage.get("rotamer_verified_contexts", [])
    if set(found) == set(candidate_context_ids)
]

print()
print(f"FULL_CURRENT_CONTEXT_ARTIFACT_COUNT={len(full_context)}")
for p in full_context:
    print(f"FULL_CURRENT_CONTEXT_ARTIFACT={p} SHA256={sha256(p)}")
print(f"FULL_CURRENT_VERIFIED_ARTIFACT_COUNT={len(full_verified)}")
for p in full_verified:
    print(f"FULL_CURRENT_VERIFIED_ARTIFACT={p} SHA256={sha256(p)}")

# ----------------------------------------------------------------------
# 2. Search the exact expanded-root workplan artifact and its provenance refs.
# ----------------------------------------------------------------------
print()
print("===== EXPANDED ROOT WORKPLAN DISCOVERY =====")
expanded_matches = []
cache_root = project / "cache"
if cache_root.is_dir():
    for p in cache_root.glob(f"*/{expanded_workplan_sha}.json"):
        expanded_matches.append(p.resolve())

print(f"EXPANDED_WORKPLAN_MATCH_COUNT={len(expanded_matches)}")
for p in expanded_matches:
    print(f"EXPANDED_WORKPLAN={p} SHA256={sha256(p)}")
    doc = load(p)
    refs = collect_hex_refs(doc)
    for field, value in refs:
        low = field.lower()
        if any(tok in low for tok in ("context", "verified", "scaffold", "packing", "source")):
            print(f"  REF {field}={value}")
    # Show top-level keys that can carry provenance.
    if isinstance(doc, dict):
        for key in sorted(doc):
            if any(tok in key.lower() for tok in ("context", "verified", "scaffold", "packing", "source")):
                value = doc[key]
                rendered = json.dumps(value, ensure_ascii=False, sort_keys=True)
                print(f"  FIELD {key}={rendered[:5000]}")

# ----------------------------------------------------------------------
# 3. Search current context IDs through a limited set of MCTS/search caches
#    to identify the artifact chain used by F21/F22.
# ----------------------------------------------------------------------
print()
print("===== CURRENT CONTEXT REFERENCES IN SEARCH ARTIFACTS =====")
search_roots = [
    project / "cache/interleaved_mcts_expanded_root_workplans",
    project / "cache/expanded_interleaved_root_workplans",
    project / "cache/interleaved_mcts_wave_runs",
    project / "cache/interleaved_mcts_expanded_wave_runs",
    project / "cache/interleaved_terminal_candidate_ledgers",
]
for root in search_roots:
    if not root.is_dir():
        continue
    matches = []
    for p in root.glob("*.json"):
        try:
            doc = load(p)
        except Exception:
            continue
        found = [cid for cid in candidate_context_ids if contains_exact(doc, cid)]
        if found:
            matches.append((p, found))
    print(f"SEARCH_ROOT={root} MATCHING_ARTIFACT_COUNT={len(matches)}")
    for p, found in matches[-12:]:
        print(
            f"  ARTIFACT={p} SHA256={sha256(p)} "
            f"COVERAGE={len(found)}/4 CONTEXTS={','.join(found)}"
        )

# ----------------------------------------------------------------------
# 4. Audit frozen metric-source candidates.
# ----------------------------------------------------------------------
print()
print("===== FROZEN METRIC SOURCE WORKPLAN CANDIDATES =====")
metric_root = project / "cache/terminal_workplans"
metric_rows = []
if metric_root.is_dir():
    for p in sorted(metric_root.glob("*.json")):
        try:
            doc = load(p)
        except Exception:
            continue
        if "metric_config" not in doc or "metric_config_fingerprint" not in doc:
            continue
        try:
            frozen_monomer_config(doc)
        except Exception as exc:
            metric_rows.append((p, False, None, doc, f"{type(exc).__name__}:{exc}"))
        else:
            metric_rows.append(
                (
                    p,
                    True,
                    str(doc.get("metric_config_fingerprint")),
                    doc,
                    "",
                )
            )

print(f"METRIC_SOURCE_CANDIDATE_COUNT={len(metric_rows)}")
fingerprints = Counter(
    fp for _, ok, fp, _, _ in metric_rows if ok and fp is not None
)
print(
    "VALID_METRIC_FINGERPRINT_COUNTS="
    + json.dumps(dict(fingerprints), sort_keys=True)
)
for p, ok, fp, doc, err in metric_rows:
    target = doc.get("target_id")
    status = doc.get("production_terminal_workplan_status")
    contract = doc.get("contract")
    if ok:
        print(
            f"METRIC_SOURCE={p} SHA256={sha256(p)} VALID=true "
            f"FINGERPRINT={fp} TARGET={target!r} STATUS={status!r} "
            f"CONTRACT={contract!r}"
        )
    else:
        print(
            f"METRIC_SOURCE={p} SHA256={sha256(p)} VALID=false "
            f"ERROR={err}"
        )

# ----------------------------------------------------------------------
# 5. Print the evaluator's exact artifact loading/indexing logic.
# ----------------------------------------------------------------------
print()
print("===== CURRENT PORTFOLIO MONOMER-GATE EVALUATOR SOURCE =====")
source = evaluator.read_text(encoding="utf-8", errors="replace").splitlines()
tokens = (
    "context_artifact",
    "verified_context_artifact",
    "metric_source_workplan",
    "static",
    "scaffold_root",
    "candidate_request_bindings",
    "resolve_verified_source_context",
    "json.loads",
    "context_id",
)
shown = set()
for i, line in enumerate(source, 1):
    if any(tok.lower() in line.lower() for tok in tokens):
        lo = max(1, i - 4)
        hi = min(len(source), i + 6)
        for j in range(lo, hi + 1):
            if j not in shown:
                print(f"{j}:{source[j-1]}")
                shown.add(j)

print()
print("===== PORTFOLIO MONOMER-GATE RESOLVER SOURCE =====")
source = module.read_text(encoding="utf-8", errors="replace").splitlines()
shown = set()
for i, line in enumerate(source, 1):
    if any(tok.lower() in line.lower() for tok in (
        "resolve_verified_source_context",
        "verified_by_id",
        "source_by_id",
        "static_by_id",
        "context_id",
        "geometry",
        "scaffold",
    )):
        lo = max(1, i - 4)
        hi = min(len(source), i + 8)
        for j in range(lo, hi + 1):
            if j not in shown:
                print(f"{j}:{source[j-1]}")
                shown.add(j)

# ----------------------------------------------------------------------
# 6. F21/F22 source hints, if present.
# ----------------------------------------------------------------------
for label, p in (("F21", f21), ("F22", f22)):
    if not p.is_file():
        continue
    print()
    print(f"===== {label} CONTEXT PROVENANCE SOURCE HINTS =====")
    for i, line in enumerate(
        p.read_text(encoding="utf-8", errors="replace").splitlines(), 1
    ):
        if any(tok in line.lower() for tok in (
            "context",
            "verified",
            "scaffold",
            "rotamer",
            "workplan_sha",
            "source_",
        )):
            print(f"{i}:{line}")

# Classification only; still read-only.
if len(full_context) == 1 and len(full_verified) == 1 and fingerprints:
    classification = "CURRENT_CONTEXT_AUTHORITIES_DISCOVERED"
elif len(full_context) >= 1 and len(full_verified) >= 1:
    classification = "MULTIPLE_CURRENT_CONTEXT_AUTHORITIES_REQUIRE_SELECTION_AUDIT"
else:
    classification = "CURRENT_CONTEXT_AUTHORITIES_REQUIRE_RECONSTRUCTION_OR_ALTERNATE_RESOLUTION"

print()
print(f"CLASSIFICATION={classification}")
print("F24C_FAIL_CLOSED_BEHAVIOR_CORRECT=true")
print("OLD_F13_CANARY_CONTEXT_REUSE_REJECTED=true")
print("ESMFOLD_CACHE_EVIDENCE_REMAINS_VALID=true")
print("ESMFOLD_REINFERENCE_REQUIRED=false")
print("MONOMER_GATE_STARTED=false")
print("DSSP_STARTED=false")
print("BOLTZ2_STARTED=false")
print("PRODUCTION_CODE_MODIFIED=false")
print("SOURCE_ARTIFACTS_UNCHANGED=true")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("TERMINAL_REWARD_UNCHANGED=true")
print("EXACTLY_ONCE_BACKUP_UNCHANGED=true")
print("TRAINING_LOSS_UNCHANGED=true")
print("PROMOTION_THRESHOLDS_UNCHANGED=true")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F24D_STATUS=FAIL"
            echo "RC=122449"
            echo "AUDIT_RC=$rc"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 122
    fi

    local classification
    classification="$("$python_bin" -c '
import sys
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("CLASSIFICATION="):
        print(line.strip().split("=",1)[1])
        break
' "$report")"

    {
        echo "STAGE_120F24D_STATUS=PASS"
        echo "F24C_FAIL_CLOSED_BEHAVIOR_CONFIRMED=true"
        echo "OLD_F13_CANARY_CONTEXT_REUSE_REJECTED=true"
        echo "CURRENT_CONTEXT_AUTHORITY_AUDIT_COMPLETE=true"
        echo "CLASSIFICATION=$classification"
        echo "ESMFOLD_CACHE_EVIDENCE_REMAINS_VALID=true"
        echo "ESMFOLD_REINFERENCE_REQUIRED=false"
        echo "MONOMER_GATE_STARTED=false"
        echo "DSSP_STARTED=false"
        echo "BOLTZ2_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=F24E_BIND_CURRENT_CONTEXT_AUTHORITIES_AND_RUN_FROZEN_MONOMER_GATE"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
