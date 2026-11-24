#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26D
#
# Read-only authority resolver before anchor realization.
#
# Current state:
#   5 terminal candidates
#   3 monomer hard-gate negatives
#   2 complex-validity PASS candidates
#   2 chemistry records
#
# This stage resolves the exact packing-root / verified-context /
# simultaneous-packing authorities required by the installed
# cache_mcts_portfolio_anchor_realization.py.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26D_audit_current_anchor_realization_authorities.sh
#
# READ ONLY:
#   no source modification
#   no anchor execution
#   no terminal reward mapping
#   no MCTS backup
#   no GPU

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local summary="$log_root/120F26D_SUMMARY.txt"
    local report="$log_root/120F26D_current_anchor_realization_authorities.json"
    local detail="$log_root/120F26D_current_anchor_realization_authorities.txt"
    local log_file="$log_root/120F26D_audit_current_anchor_realization_authorities.log"

    local rc=0

    mkdir -p "$log_root"
    : > "$detail"
    : > "$log_file"

    for required in \
        "$python_bin" "$chemistry" "$validity" "$verified" \
        "$anchor_cli" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26D_STATUS=FAIL"
            echo "RC=122631"
            echo "REASON=F26D_PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local chemistry_before validity_before verified_before cli_before pointer_before checkpoint_before
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    cli_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$chemistry" "$validity" "$verified" "$anchor_cli" \
        "$chemistry_sha" "$validity_sha" "$verified_sha" \
        "$report" "$detail" \
        >> "$log_file" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

(
    project_s,
    chemistry_s,
    validity_s,
    verified_s,
    anchor_cli_s,
    chemistry_sha,
    validity_sha,
    verified_sha,
    report_s,
    detail_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
chemistry_path = Path(chemistry_s).resolve()
validity_path = Path(validity_s).resolve()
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
    (verified_path, verified_sha),
):
    if sha256(path) != expected:
        raise SystemExit(
            f"F26D_CONTENT_ADDRESS_HASH_DIFFERS:{path}:"
            f"actual={sha256(path)}:expected={expected}"
        )

chemistry = load_json(chemistry_path)
validity = load_json(validity_path)
verified = load_json(verified_path)

# Parse installed anchor CLI. We use the currently installed code as authority.
anchor_source = anchor_cli_path.read_text(encoding="utf-8", errors="replace")
anchor_tree = ast.parse(anchor_source, filename=str(anchor_cli_path))

required_options = {
    "--project-root",
    "--chemistry-artifact",
    "--validity-gate-artifact",
    "--packing-root-artifact",
    "--verified-context-artifact",
    "--simultaneous-packing-artifact",
    "--expected-candidate-count",
    "--write",
}
actual_options = set()
for node in ast.walk(anchor_tree):
    if isinstance(node, ast.Call):
        if isinstance(node.func, ast.Attribute) and node.func.attr == "add_argument":
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    if arg.value.startswith("--"):
                        actual_options.add(arg.value)
if not required_options.issubset(actual_options):
    missing = sorted(required_options - actual_options)
    raise SystemExit("F26D_ANCHOR_CLI_OPTIONS_MISSING:" + ",".join(missing))

# Current chemistry/validity truth.
if int(chemistry.get("candidate_count", -1)) != 2:
    raise SystemExit("F26D_CHEMISTRY_CANDIDATE_COUNT_DIFFERS")
if int(validity.get("validity_pass_count", -1)) != 2:
    raise SystemExit("F26D_VALIDITY_PASS_COUNT_DIFFERS")
if chemistry.get("source_validity_gate_sha256") != validity_sha:
    raise SystemExit("F26D_CHEMISTRY_VALIDITY_BINDING_DIFFERS")

chem_rows = chemistry.get("results")
if not isinstance(chem_rows, list) or len(chem_rows) != 2:
    raise SystemExit("F26D_CHEMISTRY_RESULT_INVENTORY_DIFFERS")

candidate_ids = set()
root_ids = set()
context_ids = set()
scaffold_ids = set()

for row in chem_rows:
    cid = str(row.get("candidate_id", ""))
    rid = str(row.get("root_id", ""))
    ctx = str(row.get("context_id", ""))
    sid = str(row.get("scaffold_id", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", cid):
        raise SystemExit("F26D_CANDIDATE_ID_INVALID")
    if not re.fullmatch(r"[0-9a-f]{64}", rid):
        raise SystemExit(
            f"F26D_CHEMISTRY_ROOT_ID_MISSING_OR_INVALID:candidate={cid}:root={rid!r}"
        )
    if not re.fullmatch(r"[0-9a-f]{64}", ctx):
        raise SystemExit(
            f"F26D_CHEMISTRY_CONTEXT_ID_MISSING_OR_INVALID:candidate={cid}:context={ctx!r}"
        )
    if not sid:
        raise SystemExit(f"F26D_CHEMISTRY_SCAFFOLD_ID_MISSING:candidate={cid}")
    candidate_ids.add(cid)
    root_ids.add(rid)
    context_ids.add(ctx)
    scaffold_ids.add(sid)

if len(candidate_ids) != 2 or len(root_ids) != 2:
    raise SystemExit("F26D_CANDIDATE_ROOT_CARDINALITY_DIFFERS")

# Verified-context authority must cover current chemistry context IDs.
verified_rows = verified.get("contexts")
if not isinstance(verified_rows, list):
    raise SystemExit("F26D_VERIFIED_CONTEXT_INVENTORY_MISSING")
verified_by_id = {
    str(row.get("context_id", "")): row
    for row in verified_rows
    if isinstance(row, dict)
}
if not context_ids.issubset(set(verified_by_id)):
    missing = sorted(context_ids - set(verified_by_id))
    raise SystemExit(
        "F26D_CURRENT_CONTEXT_NOT_IN_VERIFIED_AUTHORITY:"
        + ",".join(missing)
    )

# Candidate hints that should appear in packing-root authorities.
identity_tokens = candidate_ids | root_ids | context_ids | scaffold_ids

# Search JSON artifacts in likely packing roots. We do not infer from filename
# alone; we inspect content and require current identities to be represented.
cache = project / "cache"
name_hints = (
    "packing",
    "root",
    "mcts",
)
candidate_files = []
for p in cache.rglob("*.json"):
    low = str(p).lower()
    if not any(token in low for token in name_hints):
        continue
    candidate_files.append(p.resolve())

# Bound scan to existing cache artifacts and avoid large irrelevant manifests.
packing_root_matches = []
simultaneous_matches = []
all_identity_matches = []

def object_contains_tokens(obj, tokens):
    text = json.dumps(obj, ensure_ascii=False, sort_keys=True)
    return {tok for tok in tokens if tok in text}

for p in candidate_files:
    try:
        doc = load_json(p)
    except Exception:
        continue
    if not isinstance(doc, dict):
        continue
    contract = str(doc.get("contract", ""))
    hits = object_contains_tokens(doc, identity_tokens)
    root_hits = root_ids & hits
    context_hits = context_ids & hits

    if root_hits or context_hits:
        all_identity_matches.append(
            {
                "path": str(p),
                "sha256": sha256(p),
                "contract": contract,
                "root_hits": sorted(root_hits),
                "context_hits": sorted(context_hits),
                "candidate_hits": sorted(candidate_ids & hits),
                "scaffold_hits": sorted(scaffold_ids & hits),
            }
        )

    low_contract = contract.lower()
    low_path = str(p).lower()

    if (
        ("packing" in low_contract and "root" in low_contract)
        or ("packing" in low_path and "root" in low_path)
    ):
        if root_ids.issubset(root_hits):
            packing_root_matches.append(
                {
                    "path": str(p),
                    "sha256": sha256(p),
                    "contract": contract,
                    "root_hits": sorted(root_hits),
                    "context_hits": sorted(context_hits),
                }
            )

    if (
        "simultaneous" in low_contract
        or "simultaneous_packing" in low_path
        or "simultaneous-packing" in low_path
    ):
        # Simultaneous packing is context/scaffold bound; require all current
        # context IDs OR all current roots if the artifact stores roots.
        if context_ids.issubset(context_hits) or root_ids.issubset(root_hits):
            simultaneous_matches.append(
                {
                    "path": str(p),
                    "sha256": sha256(p),
                    "contract": contract,
                    "root_hits": sorted(root_hits),
                    "context_hits": sorted(context_hits),
                }
            )

# Extract literal contract expectations and load_content_addressed call context
# from the installed anchor CLI for diagnosis.
load_calls = []
for i, line in enumerate(anchor_source.splitlines(), 1):
    if (
        "load_content_addressed" in line
        or "packing-root-artifact" in line
        or "verified-context-artifact" in line
        or "simultaneous-packing-artifact" in line
        or "MCTS_PORTFOLIO_" in line
        or "PACKING" in line
    ):
        load_calls.append(f"{i}:{line}")

result = {
    "status": "PASS",
    "chemistry_sha256": chemistry_sha,
    "validity_sha256": validity_sha,
    "verified_context_sha256": verified_sha,
    "candidate_ids": sorted(candidate_ids),
    "root_ids": sorted(root_ids),
    "context_ids": sorted(context_ids),
    "scaffold_ids": sorted(scaffold_ids),
    "verified_current_context_count": len(context_ids),
    "packing_root_match_count": len(packing_root_matches),
    "packing_root_matches": packing_root_matches,
    "simultaneous_packing_match_count": len(simultaneous_matches),
    "simultaneous_packing_matches": simultaneous_matches,
    "identity_match_count": len(all_identity_matches),
    "identity_matches": all_identity_matches,
    "anchor_cli_required_options": sorted(required_options),
    "anchor_cli_contract_source_excerpt": load_calls,
}

report_path.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

with detail_path.open("w", encoding="utf-8") as f:
    f.write("===== CURRENT CANDIDATE ROOT/CONTEXT BINDING =====\n")
    for row in sorted(chem_rows, key=lambda x: str(x.get("candidate_id", ""))):
        f.write(
            f"CANDIDATE_ID={row.get('candidate_id')} "
            f"ROOT_ID={row.get('root_id')} "
            f"CONTEXT_ID={row.get('context_id')} "
            f"SCAFFOLD_ID={row.get('scaffold_id')}\n"
        )

    f.write("\n===== VERIFIED CONTEXT AUTHORITY =====\n")
    f.write(f"VERIFIED_SHA256={verified_sha}\n")
    f.write(f"VERIFIED_PATH={verified_path}\n")
    for ctx in sorted(context_ids):
        row = verified_by_id[ctx]
        f.write(
            f"VERIFIED_CONTEXT_ID={ctx} "
            f"SOURCE_CONTEXT_ID={row.get('source_context_id')} "
            f"SCAFFOLD_STATIC_ID={row.get('scaffold_static_id')} "
            f"SCAFFOLD_ID={row.get('scaffold_id')}\n"
        )

    f.write("\n===== PACKING ROOT MATCHES =====\n")
    for row in packing_root_matches:
        f.write(json.dumps(row, sort_keys=True) + "\n")

    f.write("\n===== SIMULTANEOUS PACKING MATCHES =====\n")
    for row in simultaneous_matches:
        f.write(json.dumps(row, sort_keys=True) + "\n")

    f.write("\n===== ALL CURRENT-IDENTITY CACHE MATCHES =====\n")
    for row in all_identity_matches:
        f.write(json.dumps(row, sort_keys=True) + "\n")

    f.write("\n===== INSTALLED ANCHOR CLI CONTRACT EXCERPT =====\n")
    for line in load_calls:
        f.write(line + "\n")

print("F26D_CURRENT_CANDIDATE_IDENTITY_RESOLUTION=PASS")
print(f"F26D_CURRENT_ROOT_COUNT={len(root_ids)}")
print(f"F26D_CURRENT_CONTEXT_COUNT={len(context_ids)}")
print(f"F26D_PACKING_ROOT_MATCH_COUNT={len(packing_root_matches)}")
print(
    "F26D_SIMULTANEOUS_PACKING_MATCH_COUNT="
    + str(len(simultaneous_matches))
)
print(f"F26D_VERIFIED_CONTEXT_SHA256={verified_sha}")

# Do not claim readiness unless both mutable authority classes are uniquely
# resolved. Multiple matches require another provenance discriminator.
ready = (
    len(packing_root_matches) == 1
    and len(simultaneous_matches) == 1
)
print("F26D_ANCHOR_AUTHORITIES_UNIQUELY_RESOLVED=" + str(ready).lower())
PY

    local chemistry_after validity_after verified_after cli_after pointer_after checkpoint_after
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    cli_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$chemistry_before" != "$chemistry_after" ] \
        || [ "$validity_before" != "$validity_after" ] \
        || [ "$verified_before" != "$verified_after" ] \
        || [ "$cli_before" != "$cli_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F26D_IMMUTABLE_INPUT_CHANGED=true" >> "$log_file"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26D_STATUS=FAIL"
            echo "RC=122639"
            echo "AUDIT_RC=$rc"
            echo "REASON=ANCHOR_AUTHORITY_RESOLUTION_OR_IMMUTABILITY_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local root_count context_count packing_matches simultaneous_matches unique
    root_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d["root_ids"]))' "$report")"
    context_count="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d["context_ids"]))' "$report")"
    packing_matches="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["packing_root_match_count"])' "$report")"
    simultaneous_matches="$("$python_bin" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["simultaneous_packing_match_count"])' "$report")"

    if [ "$packing_matches" -eq 1 ] && [ "$simultaneous_matches" -eq 1 ]; then
        unique=true
        next="F26E_BUILD_CURRENT_ANCHOR_REALIZATION"
    else
        unique=false
        next="F26D_R1_DISAMBIGUATE_PACKING_AUTHORITIES"
    fi

    {
        echo "STAGE_120F26D_STATUS=PASS"
        echo "CURRENT_CHEMISTRY_SHA256=$chemistry_sha"
        echo "CURRENT_VALIDITY_SHA256=$validity_sha"
        echo "CURRENT_ROOT_COUNT=$root_count"
        echo "CURRENT_CONTEXT_COUNT=$context_count"
        echo "VERIFIED_CONTEXT_AUTHORITY_CONFIRMED=true"
        echo "VERIFIED_CONTEXT_SHA256=$verified_sha"
        echo "PACKING_ROOT_MATCH_COUNT=$packing_matches"
        echo "SIMULTANEOUS_PACKING_MATCH_COUNT=$simultaneous_matches"
        echo "ANCHOR_AUTHORITIES_UNIQUELY_RESOLVED=$unique"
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
