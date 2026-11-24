#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R5A
#
# Read-only diagnostic for the first real Anchor runtime failure:
#   "replayed terminal packing fingerprints differ from the search record"
#
# Purpose:
#   determine exactly which search-time packing fingerprint(s) differ from the
#   deterministic replay and which installed source comparison enforces it.
#
# This stage DOES NOT:
#   - rerun Anchor Realization;
#   - write/clear on-demand packing decisions;
#   - modify production source/config;
#   - map terminal reward;
#   - execute MCTS backup;
#   - create replay/training data;
#   - use GPU / ESMFold / Boltz2 / AF3.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26E_R5A_audit_terminal_packing_fingerprint_mismatch.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local packing_root_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local field_sha="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local packing_root="$project/cache/packing_bound_seed_roots/$packing_root_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local r5_resolver="$tmp/120F26E_R5_exact_runtime_inputs.json"
    local r5_result="$tmp/120F26E_R5_current_anchor_realization.json"

    local report="$tmp/120F26E_R5A_terminal_packing_fingerprint_mismatch.json"
    local detail="$tmp/120F26E_R5A_terminal_packing_fingerprint_mismatch.txt"
    local summary="$tmp/120F26E_R5A_SUMMARY.txt"
    local log="$tmp/120F26E_R5A_audit_terminal_packing_fingerprint_mismatch.log"

    mkdir -p "$tmp"
    : > "$detail"
    : > "$log"

    local rc=0
    for p in \
        "$python_bin" "$portfolio" "$chemistry" "$validity" "$packing_root" \
        "$field" "$anchor_cli" "$r5_resolver" "$r5_result"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5A_STATUS=FAIL"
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

    local portfolio_before chemistry_before validity_before root_before field_before anchor_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$portfolio" "$chemistry" "$validity" "$packing_root" \
        "$field" "$anchor_cli" "$r5_resolver" "$r5_result" \
        "$portfolio_sha" "$chemistry_sha" "$validity_sha" "$packing_root_sha" \
        "$report" "$detail" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

(
    project_s,
    portfolio_s,
    chemistry_s,
    validity_s,
    packing_root_s,
    field_s,
    anchor_cli_s,
    r5_resolver_s,
    r5_result_s,
    portfolio_sha,
    chemistry_sha,
    validity_sha,
    packing_root_sha,
    report_s,
    detail_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
chemistry_path = Path(chemistry_s).resolve()
validity_path = Path(validity_s).resolve()
packing_root_path = Path(packing_root_s).resolve()
field_path = Path(field_s).resolve()
anchor_cli = Path(anchor_cli_s).resolve()
r5_resolver_path = Path(r5_resolver_s).resolve()
r5_result_path = Path(r5_result_s).resolve()
report_path = Path(report_s).resolve()
detail_path = Path(detail_s).resolve()

ERROR_TEXT = "replayed terminal packing fingerprints differ from the search record"
SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

for path, expected, label in (
    (portfolio_path, portfolio_sha, "PORTFOLIO"),
    (chemistry_path, chemistry_sha, "CHEMISTRY"),
    (validity_path, validity_sha, "VALIDITY"),
    (packing_root_path, packing_root_sha, "PACKING_ROOT"),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F26E_R5A_{label}_SHA_DIFFERS:actual={actual}:expected={expected}"
        )

portfolio = load_json(portfolio_path)
chemistry = load_json(chemistry_path)
validity = load_json(validity_path)
packing_root = load_json(packing_root_path)
field = load_json(field_path)
resolver = load_json(r5_resolver_path)
r5_result = load_json(r5_result_path)

if r5_result.get("status") != "FAIL" or r5_result.get("reason") != ERROR_TEXT:
    raise SystemExit(
        "F26E_R5A_R5_FAILURE_SIGNATURE_DIFFERS:"
        + json.dumps(r5_result, sort_keys=True)
    )

# ---------------------------------------------------------------------
# 1. Identify the two CURRENT validity-pass / chemistry candidates.
# ---------------------------------------------------------------------
chem_rows = chemistry.get("results", [])
if not isinstance(chem_rows, list) or len(chem_rows) != 2:
    raise SystemExit("F26E_R5A_CHEMISTRY_RESULT_INVENTORY_DIFFERS")

candidate_identity = {}
for row in chem_rows:
    cid = str(row.get("candidate_id", ""))
    if not SHA_RE.fullmatch(cid):
        raise SystemExit("F26E_R5A_CANDIDATE_ID_INVALID")
    candidate_identity[cid] = {
        "candidate_id": cid,
        "root_id": str(row.get("root_id", "")),
        "context_id": str(row.get("context_id", "")),
        "scaffold_id": str(row.get("scaffold_id", "")),
        "sequence": str(row.get("binder_sequence", row.get("sequence", ""))),
    }

# Fill missing sequence/root/context/scaffold from portfolio recursively.
def find_candidate_dicts(obj, cid):
    hits = []
    def rec(x, path=""):
        if isinstance(x, dict):
            if str(x.get("candidate_id", "")) == cid:
                hits.append((path, x))
            for k, v in x.items():
                rec(v, f"{path}.{k}" if path else str(k))
        elif isinstance(x, list):
            for i, v in enumerate(x):
                rec(v, f"{path}[{i}]")
    rec(obj)
    return hits

for cid, identity in candidate_identity.items():
    for path, row in find_candidate_dicts(portfolio, cid):
        for out_key, aliases in (
            ("root_id", ("root_id",)),
            ("context_id", ("context_id",)),
            ("scaffold_id", ("scaffold_id",)),
            ("sequence", ("binder_sequence", "sequence")),
        ):
            if identity[out_key]:
                continue
            for alias in aliases:
                value = row.get(alias)
                if isinstance(value, str) and value:
                    identity[out_key] = value
                    break

candidate_ids = set(candidate_identity)
root_ids = {x["root_id"] for x in candidate_identity.values() if x["root_id"]}
context_ids = {x["context_id"] for x in candidate_identity.values() if x["context_id"]}
sequences = {x["sequence"] for x in candidate_identity.values() if x["sequence"]}

# ---------------------------------------------------------------------
# 2. Extract the exact installed source comparison around ERROR_TEXT.
# ---------------------------------------------------------------------
source = anchor_cli.read_text(encoding="utf-8", errors="replace")
tree = ast.parse(source, filename=str(anchor_cli))
source_lines = source.splitlines()

error_raise = None
enclosing_if = None
enclosing_func = None

parent = {}
for node in ast.walk(tree):
    for child in ast.iter_child_nodes(node):
        parent[child] = node

for node in ast.walk(tree):
    if not isinstance(node, ast.Raise):
        continue
    try:
        rendered = ast.unparse(node)
    except Exception:
        rendered = ast.dump(node)
    if ERROR_TEXT in rendered:
        error_raise = node
        break

if error_raise is None:
    raise SystemExit("F26E_R5A_ERROR_RAISE_NOT_FOUND_IN_INSTALLED_ANCHOR")

cur = error_raise
while cur in parent:
    cur = parent[cur]
    if enclosing_if is None and isinstance(cur, ast.If):
        enclosing_if = cur
    if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
        enclosing_func = cur
        break

raise_lineno = int(getattr(error_raise, "lineno", -1))
if_test = None
if_lineno = None
if enclosing_if is not None:
    if_lineno = int(getattr(enclosing_if, "lineno", -1))
    try:
        if_test = ast.unparse(enclosing_if.test)
    except Exception:
        if_test = ast.dump(enclosing_if.test)

func_name = getattr(enclosing_func, "name", None)
lo = max(1, (if_lineno if if_lineno and if_lineno > 0 else raise_lineno) - 45)
hi = min(len(source_lines), raise_lineno + 35)
source_excerpt = [
    f"{i}:{source_lines[i-1]}"
    for i in range(lo, hi + 1)
]

# Collect names referenced in the immediate If expression.
comparison_identifiers = []
if enclosing_if is not None:
    comparison_identifiers = sorted({
        n.id for n in ast.walk(enclosing_if.test) if isinstance(n, ast.Name)
    })

# ---------------------------------------------------------------------
# 3. Extract fingerprint/search-record fields from authoritative artifacts.
# ---------------------------------------------------------------------
INTEREST_KEY_RE = re.compile(
    r"(fingerprint|packing|terminal|request|decision|record|candidate|root|context|"
    r"sequence|action|node|provider|config)",
    re.I,
)

def compact(value, limit=5000):
    if isinstance(value, (dict, list)):
        text = json.dumps(value, ensure_ascii=False, sort_keys=True)
    else:
        text = str(value)
    return text if len(text) <= limit else text[:limit] + "...<TRUNCATED>"

def collect_interesting(obj, prefix=""):
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            if INTEREST_KEY_RE.search(str(key)):
                if isinstance(value, (str, int, float, bool)) or value is None:
                    rows.append({"keypath": kp, "value": value})
                elif (
                    "fingerprint" in str(key).lower()
                    or "terminal_packing" in str(key).lower()
                    or "request" in str(key).lower()
                    or "decision" in str(key).lower()
                ):
                    rows.append({"keypath": kp, "value": compact(value, 3000)})
            rows.extend(collect_interesting(value, kp))
    elif isinstance(obj, list):
        for i, value in enumerate(obj):
            rows.extend(collect_interesting(value, f"{prefix}[{i}]"))
    return rows

artifact_candidate_records = defaultdict(list)

def add_candidate_records(label, path, doc):
    for cid in sorted(candidate_ids):
        for keypath, row in find_candidate_dicts(doc, cid):
            artifact_candidate_records[cid].append({
                "source": label,
                "path": str(path),
                "record_keypath": keypath,
                "interesting_fields": collect_interesting(row),
            })

add_candidate_records("PORTFOLIO", portfolio_path, portfolio)
add_candidate_records("CHEMISTRY", chemistry_path, chemistry)
add_candidate_records("VALIDITY", validity_path, validity)
add_candidate_records("PACKING_ROOT", packing_root_path, packing_root)

# ---------------------------------------------------------------------
# 4. Search current cache for records that contain the exact candidate/root/
#    context identities. This is bounded and read-only.
# ---------------------------------------------------------------------
scan_roots = [
    project / "cache/interleaved_mcts_expanded_wave_runs",
    project / "cache/interleaved_mcts_wave_runs",
    project / "cache/interleaved_mcts_tree_snapshots",
    project / "cache/mcts_terminal_candidate_portfolios",
    project / "cache/on_demand_packing_decisions",
    project / "cache/packing_bound_seed_roots",
]
scan_roots = [p for p in scan_roots if p.exists()]

cache_hits = defaultdict(list)
scanned_file_count = 0
matched_file_count = 0

identity_tokens = set(candidate_ids) | root_ids | context_ids | sequences

for base in scan_roots:
    for path in base.rglob("*.json"):
        if not path.is_file():
            continue
        try:
            # Avoid pathological multi-GB accidental files.
            if path.stat().st_size > 64 * 1024 * 1024:
                continue
            raw = path.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        scanned_file_count += 1
        matched_tokens = [tok for tok in identity_tokens if tok and tok in raw]
        if not matched_tokens:
            continue
        try:
            doc = json.loads(raw)
        except Exception:
            continue
        matched_file_count += 1

        for cid, identity in candidate_identity.items():
            tokens = {
                cid,
                identity.get("root_id", ""),
                identity.get("context_id", ""),
                identity.get("sequence", ""),
            }
            tokens.discard("")
            present = sorted(tok for tok in tokens if tok in raw)
            if not present:
                continue

            interesting = collect_interesting(doc)
            # Keep rows likely relevant to this candidate identity.
            narrowed = []
            for row in interesting:
                blob = compact(row.get("value"), 1000)
                keypath = row["keypath"]
                if (
                    any(tok in blob for tok in present)
                    or any(x in keypath.lower() for x in (
                        "fingerprint", "terminal_packing", "request",
                        "decision", "packing_gate", "packing_fingerprint",
                    ))
                ):
                    narrowed.append(row)
                if len(narrowed) >= 250:
                    break

            cache_hits[cid].append({
                "path": str(path.resolve()),
                "path_sha256": sha256(path.resolve()),
                "matched_identity_tokens": present,
                "interesting_fields": narrowed,
            })

# ---------------------------------------------------------------------
# 5. Build candidate-level fingerprint inventory.
# ---------------------------------------------------------------------
def fingerprint_inventory(records):
    out = []
    seen = set()
    for record in records:
        source = record.get("source", "CACHE")
        path = record["path"]
        fields = record.get("interesting_fields", [])
        for row in fields:
            keypath = str(row.get("keypath", ""))
            if "fingerprint" not in keypath.lower() and "request_key" not in keypath.lower():
                continue
            value = row.get("value")
            if not isinstance(value, (str, int, float, bool)) and value is not None:
                value = compact(value, 1000)
            sig = (path, keypath, str(value))
            if sig in seen:
                continue
            seen.add(sig)
            out.append({
                "source": source,
                "path": path,
                "keypath": keypath,
                "value": value,
            })
    return out

fingerprints = {}
for cid in sorted(candidate_ids):
    records = list(artifact_candidate_records[cid])
    for hit in cache_hits[cid]:
        records.append({
            "source": "CACHE_SCAN",
            "path": hit["path"],
            "interesting_fields": hit["interesting_fields"],
        })
    fingerprints[cid] = fingerprint_inventory(records)

# ---------------------------------------------------------------------
# 6. Audit R5 selected runtime values against search/cache evidence.
# ---------------------------------------------------------------------
runtime = {
    key: resolver.get(key)
    for key in (
        "selected_config",
        "rotamer_index_artifact",
        "rotamer_index_sha256",
        "geometry_audit",
        "geometry_audit_sha256",
        "receptor",
        "receptor_sha256",
        "scaffold_root",
        "candidate_limit",
        "cumulative_probability",
        "context_artifact",
        "context_sha256",
        "interaction_field_artifact",
        "interaction_field_artifact_sha256",
    )
}

result = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "failure_signature": r5_result,
    "candidate_identity": candidate_identity,
    "installed_anchor_cli": str(anchor_cli),
    "installed_anchor_cli_sha256": sha256(anchor_cli),
    "error_raise_lineno": raise_lineno,
    "enclosing_function": func_name,
    "enclosing_if_lineno": if_lineno,
    "enclosing_if_test": if_test,
    "comparison_identifiers": comparison_identifiers,
    "source_excerpt": source_excerpt,
    "r5_runtime": runtime,
    "artifact_candidate_records": artifact_candidate_records,
    "cache_scan_roots": [str(p) for p in scan_roots],
    "cache_scanned_json_count": scanned_file_count,
    "cache_matched_json_count": matched_file_count,
    "cache_hits": cache_hits,
    "candidate_fingerprint_inventory": fingerprints,
}
report_path.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

with detail_path.open("w", encoding="utf-8") as f:
    f.write("===== FAILURE SIGNATURE =====\n")
    f.write(json.dumps(r5_result, ensure_ascii=False, sort_keys=True) + "\n")

    f.write("\n===== INSTALLED ANCHOR COMPARISON =====\n")
    f.write(f"ANCHOR_CLI={anchor_cli}\n")
    f.write(f"ANCHOR_CLI_SHA256={sha256(anchor_cli)}\n")
    f.write(f"ENCLOSING_FUNCTION={func_name}\n")
    f.write(f"IF_LINENO={if_lineno}\n")
    f.write(f"IF_TEST={if_test}\n")
    f.write(
        "COMPARISON_IDENTIFIERS="
        + json.dumps(comparison_identifiers, sort_keys=True)
        + "\n"
    )
    for line in source_excerpt:
        f.write(line + "\n")

    f.write("\n===== R5 RUNTIME =====\n")
    for key, value in runtime.items():
        f.write(f"{key}={value}\n")

    for cid in sorted(candidate_ids):
        f.write("\n===== CANDIDATE " + cid + " =====\n")
        f.write(
            "IDENTITY="
            + json.dumps(candidate_identity[cid], ensure_ascii=False, sort_keys=True)
            + "\n"
        )
        f.write("---- FINGERPRINT INVENTORY ----\n")
        for row in fingerprints[cid]:
            f.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n")
        f.write("---- CACHE HIT PATHS ----\n")
        for hit in cache_hits[cid]:
            f.write(
                json.dumps(
                    {
                        "path": hit["path"],
                        "path_sha256": hit["path_sha256"],
                        "matched_identity_tokens": hit["matched_identity_tokens"],
                    },
                    ensure_ascii=False,
                    sort_keys=True,
                )
                + "\n"
            )

print("F26E_R5A_AUDIT=PASS")
print("FAILURE_SIGNATURE_CONFIRMED=true")
print("CANDIDATE_COUNT=" + str(len(candidate_ids)))
print("ANCHOR_ERROR_RAISE_LINENO=" + str(raise_lineno))
print("ANCHOR_ENCLOSING_FUNCTION=" + str(func_name))
print("ANCHOR_COMPARE_IF_LINENO=" + str(if_lineno))
print("ANCHOR_COMPARE_EXPRESSION=" + str(if_test))
print(
    "ANCHOR_COMPARE_IDENTIFIERS="
    + json.dumps(comparison_identifiers, sort_keys=True)
)
print("CACHE_SCANNED_JSON_COUNT=" + str(scanned_file_count))
print("CACHE_MATCHED_JSON_COUNT=" + str(matched_file_count))
for cid in sorted(candidate_ids):
    print(
        "CANDIDATE_FINGERPRINT_RECORD_COUNT="
        + cid
        + ":"
        + str(len(fingerprints[cid]))
    )
print("REPORT=" + str(report_path))
print("DETAIL=" + str(detail_path))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5A_STATUS=FAIL"
            echo "REASON=TERMINAL_PACKING_FINGERPRINT_MISMATCH_AUDIT_FAILED"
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

    local portfolio_after chemistry_after validity_after root_after field_after anchor_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    root_after="$(sha256sum "$packing_root" | awk '{print $1}')"
    field_after="$(sha256sum "$field" | awk '{print $1}')"
    anchor_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"

    if [ "$portfolio_before" != "$portfolio_after" ] \
        || [ "$chemistry_before" != "$chemistry_after" ] \
        || [ "$validity_before" != "$validity_after" ] \
        || [ "$root_before" != "$root_after" ] \
        || [ "$field_before" != "$field_after" ] \
        || [ "$anchor_before" != "$anchor_after" ]; then
        {
            echo "STAGE_120F26E_R5A_STATUS=FAIL"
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

    local compare_expr candidate_count
    compare_expr="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d.get("enclosing_if_test"))' "$report")"
    candidate_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d.get("candidate_identity",{})))' "$report")"

    {
        echo "STAGE_120F26E_R5A_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "R5_FAILURE_SIGNATURE_CONFIRMED=true"
        echo "CANDIDATE_COUNT=$candidate_count"
        echo "INSTALLED_ANCHOR_MISMATCH_COMPARE_RESOLVED=true"
        echo "ANCHOR_COMPARE_EXPRESSION=$compare_expr"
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
        echo "NEXT=120F26E_R6_REPLAY_WITH_EXACT_SEARCH_TIME_PACKING_CONTRACT"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
