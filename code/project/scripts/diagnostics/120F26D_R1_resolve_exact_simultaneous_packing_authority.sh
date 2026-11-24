#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26D_R1
#
# Read-only repair audit for the unresolved simultaneous-packing authority.
#
# F26D already proved:
#   packing-root authority:
#     30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
#   verified-context authority:
#     8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
#   current chemistry:
#     7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140
#
# F26D's broad filename/contract heuristic found zero simultaneous-packing
# matches. This stage does not guess. It resolves the exact installed anchor
# CLI contract, follows SHA provenance embedded in the verified/root artifacts,
# and audits prior production invocations.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26D_R1_resolve_exact_simultaneous_packing_authority.sh
#
# READ ONLY. No anchor realization, reward mapping, backup, GPU, or source edit.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local roots_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local summary="$log_root/120F26D_R1_SUMMARY.txt"
    local report="$log_root/120F26D_R1_exact_simultaneous_packing_authority.json"
    local detail="$log_root/120F26D_R1_exact_simultaneous_packing_authority.txt"
    local log_file="$log_root/120F26D_R1_resolve_exact_simultaneous_packing_authority.log"

    local rc=0

    mkdir -p "$log_root"
    : > "$detail"
    : > "$log_file"

    for required in \
        "$python_bin" "$chemistry" "$validity" "$roots" "$verified" \
        "$anchor_cli" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26D_R1_STATUS=FAIL"
            echo "RC=122641"
            echo "REASON=F26D_R1_PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local chemistry_before validity_before roots_before verified_before cli_before pointer_before checkpoint_before
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    roots_before="$(sha256sum "$roots" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    cli_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$chemistry" "$validity" "$roots" "$verified" "$anchor_cli" \
        "$chemistry_sha" "$validity_sha" "$roots_sha" "$verified_sha" \
        "$report" "$detail" \
        >> "$log_file" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import importlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    chemistry_s,
    validity_s,
    roots_s,
    verified_s,
    anchor_cli_s,
    chemistry_sha,
    validity_sha,
    roots_sha,
    verified_sha,
    report_s,
    detail_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
chemistry_path = Path(chemistry_s).resolve()
validity_path = Path(validity_s).resolve()
roots_path = Path(roots_s).resolve()
verified_path = Path(verified_s).resolve()
anchor_cli_path = Path(anchor_cli_s).resolve()
report_path = Path(report_s).resolve()
detail_path = Path(detail_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

for path, expected in (
    (chemistry_path, chemistry_sha),
    (validity_path, validity_sha),
    (roots_path, roots_sha),
    (verified_path, verified_sha),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F26D_R1_CONTENT_HASH_DIFFERS:{path}:actual={actual}:expected={expected}"
        )

chemistry = load_json(chemistry_path)
validity = load_json(validity_path)
roots = load_json(roots_path)
verified = load_json(verified_path)

if int(chemistry.get("candidate_count", -1)) != 2:
    raise SystemExit("F26D_R1_CHEMISTRY_CANDIDATE_COUNT_DIFFERS")
if int(validity.get("validity_pass_count", -1)) != 2:
    raise SystemExit("F26D_R1_VALIDITY_PASS_COUNT_DIFFERS")

chem_rows = chemistry.get("results", [])
candidate_ids = {str(x.get("candidate_id", "")) for x in chem_rows}
root_ids = {str(x.get("root_id", "")) for x in chem_rows}
context_ids = {str(x.get("context_id", "")) for x in chem_rows}
if len(candidate_ids) != 2 or len(root_ids) != 2 or len(context_ids) != 2:
    raise SystemExit("F26D_R1_CURRENT_IDENTITY_CARDINALITY_DIFFERS")

# -------------------------------------------------------------------------
# 1. Resolve exact contracts directly from installed anchor CLI.
# -------------------------------------------------------------------------
source = anchor_cli_path.read_text(encoding="utf-8", errors="replace")
tree = ast.parse(source, filename=str(anchor_cli_path))
source_lines = source.splitlines()

# Collect imports to expose the actual constants used by load_content_addressed.
imports = []
for node in tree.body:
    if isinstance(node, ast.ImportFrom):
        imports.append({
            "module": node.module,
            "names": [alias.name for alias in node.names],
        })

# Extract load_content_addressed calls and stringify AST arguments.
load_calls = []
for node in ast.walk(tree):
    if not isinstance(node, ast.Call):
        continue
    func = node.func
    is_load = (
        isinstance(func, ast.Name) and func.id == "load_content_addressed"
    ) or (
        isinstance(func, ast.Attribute) and func.attr == "load_content_addressed"
    )
    if not is_load:
        continue
    args = []
    for arg in node.args:
        try:
            args.append(ast.unparse(arg))
        except Exception:
            args.append(ast.dump(arg))
    load_calls.append({
        "lineno": getattr(node, "lineno", None),
        "args": args,
    })

# Find the simultaneous-packing load call and its contract expression.
sim_call = None
for call in load_calls:
    if call["args"] and "simultaneous_packing_artifact" in call["args"][0]:
        sim_call = call
        break
if sim_call is None or len(sim_call["args"]) < 2:
    raise SystemExit("F26D_R1_SIMULTANEOUS_PACKING_LOAD_CALL_NOT_FOUND")

sim_contract_expr = sim_call["args"][1]

# Resolve imported or module-level contract symbol value.
namespace = {}
exec(compile(tree, str(anchor_cli_path), "exec"), namespace, namespace)
try:
    sim_contract_value = eval(sim_contract_expr, namespace, namespace)
except Exception as exc:
    raise SystemExit(
        "F26D_R1_SIMULTANEOUS_PACKING_CONTRACT_RESOLUTION_FAILED:"
        + type(exc).__name__ + ":" + str(exc)
    )
if not isinstance(sim_contract_value, str) or not sim_contract_value:
    raise SystemExit("F26D_R1_SIMULTANEOUS_PACKING_CONTRACT_INVALID")

# Also resolve root/verified contracts for a full authority tuple.
def contract_for_arg(fragment):
    for call in load_calls:
        if call["args"] and fragment in call["args"][0] and len(call["args"]) >= 2:
            expr = call["args"][1]
            try:
                value = eval(expr, namespace, namespace)
            except Exception:
                value = None
            return {"expr": expr, "value": value, "lineno": call["lineno"]}
    return None

root_contract = contract_for_arg("packing_root_artifact")
verified_contract = contract_for_arg("verified_context_artifact")
sim_contract = contract_for_arg("simultaneous_packing_artifact")
if root_contract is None or verified_contract is None or sim_contract is None:
    raise SystemExit("F26D_R1_ANCHOR_AUTHORITY_LOAD_CONTRACT_INCOMPLETE")

# -------------------------------------------------------------------------
# 2. Follow explicit SHA provenance in current authoritative artifacts.
# -------------------------------------------------------------------------
sha_re = re.compile(r"^[0-9a-f]{64}$")

def collect_sha_fields(obj, prefix=""):
    rows = []
    if isinstance(obj, dict):
        for k, v in obj.items():
            keypath = f"{prefix}.{k}" if prefix else str(k)
            if isinstance(v, str) and sha_re.fullmatch(v):
                rows.append((keypath, v))
            else:
                rows.extend(collect_sha_fields(v, keypath))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            rows.extend(collect_sha_fields(v, f"{prefix}[{i}]"))
    return rows

verified_sha_fields = collect_sha_fields(verified)
roots_sha_fields = collect_sha_fields(roots)

packing_named_refs = []
for origin, fields in (
    ("verified", verified_sha_fields),
    ("roots", roots_sha_fields),
):
    for keypath, value in fields:
        low = keypath.lower()
        if "packing" in low or "rotamer" in low:
            packing_named_refs.append({
                "origin": origin,
                "field": keypath,
                "sha256": value,
            })

# Find exact content-addressed files by SHA filename anywhere under cache.
sha_to_paths = {}
for ref in packing_named_refs:
    digest = ref["sha256"]
    if digest in sha_to_paths:
        continue
    matches = sorted(project.glob(f"cache/**/{digest}.json"))
    valid = []
    for p in matches:
        p = p.resolve()
        if p.is_file() and sha256(p) == digest:
            try:
                doc = load_json(p)
            except Exception:
                doc = {}
            valid.append({
                "path": str(p),
                "contract": doc.get("contract"),
                "sha256": digest,
            })
    sha_to_paths[digest] = valid

# -------------------------------------------------------------------------
# 3. Exact contract scan. This fixes F26D's broad name heuristic.
# -------------------------------------------------------------------------
exact_contract_matches = []
for p in project.glob("cache/**/*.json"):
    p = p.resolve()
    try:
        doc = load_json(p)
    except Exception:
        continue
    if not isinstance(doc, dict):
        continue
    if doc.get("contract") == sim_contract_value:
        exact_contract_matches.append({
            "path": str(p),
            "sha256": sha256(p),
            "contract": sim_contract_value,
            "top_level_keys": sorted(doc.keys()),
        })

# -------------------------------------------------------------------------
# 4. Audit prior invocations of the exact CLI option.
# -------------------------------------------------------------------------
prior_invocations = []
search_roots = [
    project / "scripts",
    project / "docs",
    project / "tests",
]
for base in search_roots:
    if not base.exists():
        continue
    for p in base.rglob("*"):
        if not p.is_file() or p == anchor_cli_path:
            continue
        if p.suffix not in {".sh", ".py", ".md", ".txt", ".json", ".yaml", ".yml"}:
            continue
        try:
            text = p.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        if "--simultaneous-packing-artifact" not in text:
            continue
        snippets = []
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if "--simultaneous-packing-artifact" in line:
                lo, hi = max(0, i - 5), min(len(lines), i + 6)
                snippets.append("\n".join(
                    f"{j+1}:{lines[j]}" for j in range(lo, hi)
                ))
        prior_invocations.append({
            "path": str(p.resolve()),
            "sha256": sha256(p.resolve()),
            "snippets": snippets,
        })

# Extract explicit path or SHA tokens around prior invocation snippets.
prior_candidate_shas = set()
for item in prior_invocations:
    for snippet in item["snippets"]:
        for token in re.findall(r"\b[0-9a-f]{64}\b", snippet):
            prior_candidate_shas.add(token)

prior_sha_paths = {}
for digest in sorted(prior_candidate_shas):
    matches = sorted(project.glob(f"cache/**/{digest}.json"))
    valid = []
    for p in matches:
        p = p.resolve()
        if p.is_file() and sha256(p) == digest:
            try:
                doc = load_json(p)
            except Exception:
                doc = {}
            valid.append({
                "path": str(p),
                "contract": doc.get("contract"),
                "sha256": digest,
            })
    if valid:
        prior_sha_paths[digest] = valid

# -------------------------------------------------------------------------
# 5. Determine the current authority using provenance + exact contract.
# -------------------------------------------------------------------------
# Candidate set begins with all exact-contract artifacts.
candidates = []
for row in exact_contract_matches:
    p = Path(row["path"])
    doc = load_json(p)
    blob = json.dumps(doc, ensure_ascii=False, sort_keys=True)
    candidates.append({
        **row,
        "candidate_hits": sorted(cid for cid in candidate_ids if cid in blob),
        "root_hits": sorted(rid for rid in root_ids if rid in blob),
        "context_hits": sorted(ctx for ctx in context_ids if ctx in blob),
        "referenced_by_verified_or_roots": any(
            row["sha256"] == ref["sha256"] for ref in packing_named_refs
        ),
        "referenced_by_prior_invocation": row["sha256"] in prior_sha_paths,
    })

# Strong authority means exact contract plus an explicit provenance edge from
# current roots/verified artifact. Current root/context identity presence is
# supportive but not required because simultaneous-packing collections may use
# verified/source context identities rather than seed-root identities.
strong = [
    row for row in candidates
    if row["referenced_by_verified_or_roots"]
]
if len(strong) == 0:
    # Fallback: exact contract + full current context coverage.
    strong = [
        row for row in candidates
        if set(row["context_hits"]) == context_ids
    ]

unique = len(strong) == 1
selected = strong[0] if unique else None

result = {
    "status": "PASS",
    "chemistry_sha256": chemistry_sha,
    "validity_sha256": validity_sha,
    "packing_root_sha256": roots_sha,
    "verified_context_sha256": verified_sha,
    "candidate_ids": sorted(candidate_ids),
    "root_ids": sorted(root_ids),
    "context_ids": sorted(context_ids),
    "anchor_load_calls": load_calls,
    "packing_root_contract": root_contract,
    "verified_context_contract": verified_contract,
    "simultaneous_packing_contract": sim_contract,
    "simultaneous_packing_contract_value": sim_contract_value,
    "packing_named_sha_references": packing_named_refs,
    "packing_named_sha_resolutions": sha_to_paths,
    "exact_simultaneous_contract_match_count": len(exact_contract_matches),
    "exact_simultaneous_contract_matches": exact_contract_matches,
    "prior_invocation_count": len(prior_invocations),
    "prior_invocations": prior_invocations,
    "prior_sha_resolutions": prior_sha_paths,
    "current_authority_candidate_count": len(strong),
    "current_authority_candidates": strong,
    "authority_uniquely_resolved": unique,
    "selected_simultaneous_packing": selected,
}
report_path.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

with detail_path.open("w", encoding="utf-8") as f:
    f.write("===== EXACT INSTALLED ANCHOR LOAD CONTRACTS =====\n")
    f.write("PACKING_ROOT=" + json.dumps(root_contract, sort_keys=True) + "\n")
    f.write("VERIFIED_CONTEXT=" + json.dumps(verified_contract, sort_keys=True) + "\n")
    f.write("SIMULTANEOUS_PACKING=" + json.dumps(sim_contract, sort_keys=True) + "\n")
    f.write(f"SIMULTANEOUS_PACKING_CONTRACT_VALUE={sim_contract_value}\n")

    f.write("\n===== CURRENT ROOT/VERIFIED PACKING SHA REFERENCES =====\n")
    for ref in packing_named_refs:
        f.write(json.dumps(ref, sort_keys=True) + "\n")
        for resolved in sha_to_paths.get(ref["sha256"], []):
            f.write("  RESOLVED=" + json.dumps(resolved, sort_keys=True) + "\n")

    f.write("\n===== EXACT CONTRACT MATCHES =====\n")
    for row in candidates:
        f.write(json.dumps(row, sort_keys=True) + "\n")

    f.write("\n===== PRIOR ANCHOR INVOCATIONS =====\n")
    for row in prior_invocations:
        f.write(f"FILE={row['path']} SHA256={row['sha256']}\n")
        for snippet in row["snippets"]:
            f.write(snippet + "\n---\n")

    f.write("\n===== CURRENT AUTHORITY CANDIDATES =====\n")
    for row in strong:
        f.write(json.dumps(row, sort_keys=True) + "\n")

    if selected is not None:
        f.write("\n===== SELECTED CURRENT SIMULTANEOUS PACKING AUTHORITY =====\n")
        f.write(json.dumps(selected, sort_keys=True) + "\n")

print("F26D_R1_EXACT_ANCHOR_CONTRACT_RESOLUTION=PASS")
print(f"SIMULTANEOUS_PACKING_CONTRACT={sim_contract_value}")
print(
    "EXACT_SIMULTANEOUS_CONTRACT_MATCH_COUNT="
    + str(len(exact_contract_matches))
)
print("PACKING_NAMED_SHA_REFERENCE_COUNT=" + str(len(packing_named_refs)))
print("PRIOR_ANCHOR_INVOCATION_COUNT=" + str(len(prior_invocations)))
print("CURRENT_AUTHORITY_CANDIDATE_COUNT=" + str(len(strong)))
print("SIMULTANEOUS_PACKING_AUTHORITY_UNIQUELY_RESOLVED=" + str(unique).lower())
if selected is not None:
    print("SIMULTANEOUS_PACKING_SHA256=" + selected["sha256"])
    print("SIMULTANEOUS_PACKING=" + selected["path"])
PY

    local chemistry_after validity_after roots_after verified_after cli_after pointer_after checkpoint_after
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    roots_after="$(sha256sum "$roots" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    cli_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$chemistry_before" != "$chemistry_after" ] \
        || [ "$validity_before" != "$validity_after" ] \
        || [ "$roots_before" != "$roots_after" ] \
        || [ "$verified_before" != "$verified_after" ] \
        || [ "$cli_before" != "$cli_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F26D_R1_IMMUTABLE_INPUT_CHANGED=true" >> "$log_file"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26D_R1_STATUS=FAIL"
            echo "RC=122649"
            echo "AUDIT_RC=$rc"
            echo "REASON=EXACT_SIMULTANEOUS_PACKING_AUTHORITY_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local contract exact_count ref_count prior_count authority_count unique sim_sha sim_path next
    contract="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["simultaneous_packing_contract_value"])' "$report")"
    exact_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["exact_simultaneous_contract_match_count"])' "$report")"
    ref_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d["packing_named_sha_references"]))' "$report")"
    prior_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["prior_invocation_count"])' "$report")"
    authority_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["current_authority_candidate_count"])' "$report")"
    unique="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(str(bool(d["authority_uniquely_resolved"])).lower())' "$report")"

    if [ "$unique" = "true" ]; then
        sim_sha="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["selected_simultaneous_packing"]["sha256"])' "$report")"
        sim_path="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["selected_simultaneous_packing"]["path"])' "$report")"
        next="F26E_BUILD_CURRENT_ANCHOR_REALIZATION"
    else
        sim_sha="UNRESOLVED"
        sim_path="UNRESOLVED"
        next="F26D_R2_RESOLVE_SIMULTANEOUS_PACKING_PROVENANCE"
    fi

    {
        echo "STAGE_120F26D_R1_STATUS=PASS"
        echo "EXACT_INSTALLED_ANCHOR_CONTRACT_VERIFIED=true"
        echo "SIMULTANEOUS_PACKING_CONTRACT=$contract"
        echo "PACKING_ROOT_SHA256=$roots_sha"
        echo "VERIFIED_CONTEXT_SHA256=$verified_sha"
        echo "EXACT_SIMULTANEOUS_CONTRACT_MATCH_COUNT=$exact_count"
        echo "PACKING_NAMED_SHA_REFERENCE_COUNT=$ref_count"
        echo "PRIOR_ANCHOR_INVOCATION_COUNT=$prior_count"
        echo "CURRENT_AUTHORITY_CANDIDATE_COUNT=$authority_count"
        echo "SIMULTANEOUS_PACKING_AUTHORITY_UNIQUELY_RESOLVED=$unique"
        echo "SIMULTANEOUS_PACKING_SHA256=$sim_sha"
        echo "SIMULTANEOUS_PACKING=$sim_path"
        echo "ANCHOR_REALIZATION_STARTED=false"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_THRESHOLDS_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=$next"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
