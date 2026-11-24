#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R5
#
# Purpose:
#   Resume CURRENT Anchor Realization after R3/R4 failed before Anchor because
#   they hard-required a non-existent preferred config path.
#
# R5 does NOT depend on:
#   configs/learning_cycles/pdl1_generic_v1_interleaved.json
#
# Instead it:
#   1) audits installed production Stage13 wiring;
#   2) scans existing configs/**/*.json for enabled on_demand_packing;
#   3) requires the exact production Stage13 keys:
#        rotamer_index_artifact
#        geometry_audit
#        receptor
#        candidate_limit
#        cumulative_probability
#   4) binds the config to the CURRENT simultaneous-packing receptor SHA;
#   5) requires one unique runtime signature (equivalent duplicate configs are OK);
#   6) resolves scaffold_root from the same authoritative config family;
#   7) binds the already-proven exact interaction-field artifact directly;
#   8) executes CURRENT Anchor Realization with full Stage13 on-demand arguments;
#   9) audits ON_DEMAND_DETERMINISTIC_REPLAY before allowing F26F.
#
# No source/config/checkpoint/reward/backup/training modification.
# No ESMFold/Boltz2/AF3. No GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R5_resume_anchor_with_dynamic_production_config_resolution.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"

    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local packing_root_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local simultaneous_sha="4ef37b8636aac094cb0d946b3a2cdb02ef6c14d5f4f9446480ac775b2d5a802a"
    local context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local field_artifact_sha="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local packing_root="$project/cache/packing_bound_seed_roots/$packing_root_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local simultaneous="$project/cache/simultaneous_sidechain_packings/$simultaneous_sha.json"
    local context="$project/cache/generalized_scaffold_pose_contexts/$context_sha.json"
    local field="$project/cache/interaction_fields/$field_artifact_sha.json"

    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local resolver="$tmp/120F26E_R5_exact_runtime_inputs.json"
    local result="$tmp/120F26E_R5_current_anchor_realization.json"
    local stderr_file="$tmp/120F26E_R5_current_anchor_realization.stderr"
    local report="$tmp/120F26E_R5_resume_anchor.report.txt"
    local log="$tmp/120F26E_R5_resume_anchor.log"
    local summary="$tmp/120F26E_R5_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$stderr_file"
    : > "$report"
    : > "$log"
    : > "$summary"

    local rc=0

    for p in \
        "$python_bin" "$chemistry" "$validity" "$packing_root" "$verified" \
        "$simultaneous" "$context" "$field" "$anchor_cli" "$cycle" \
        "$pointer" "$checkpoint"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    # Freeze hashes of every current authoritative input before Anchor write.
    local chemistry_before validity_before root_before verified_before simultaneous_before
    local context_before field_before anchor_before cycle_before pointer_before checkpoint_before

    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    context_before="$(sha256sum "$context" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_before="$(sha256sum "$cycle" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$target_id" "$cycle" "$anchor_cli" \
        "$chemistry" "$validity" "$packing_root" "$verified" \
        "$simultaneous" "$context" "$field" \
        "$chemistry_sha" "$validity_sha" "$packing_root_sha" "$verified_sha" \
        "$simultaneous_sha" "$context_sha" "$field_artifact_sha" \
        "$resolver" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import math
import re
import sys
from pathlib import Path

(
    project_s,
    target_id,
    cycle_s,
    anchor_cli_s,
    chemistry_s,
    validity_s,
    packing_root_s,
    verified_s,
    simultaneous_s,
    context_s,
    field_s,
    chemistry_sha,
    validity_sha,
    packing_root_sha,
    verified_sha,
    simultaneous_sha,
    context_sha,
    field_artifact_sha,
    resolver_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
cycle_path = Path(cycle_s).resolve()
anchor_cli = Path(anchor_cli_s).resolve()
chemistry_path = Path(chemistry_s).resolve()
validity_path = Path(validity_s).resolve()
packing_root_path = Path(packing_root_s).resolve()
verified_path = Path(verified_s).resolve()
simultaneous_path = Path(simultaneous_s).resolve()
context_path = Path(context_s).resolve()
field_path = Path(field_s).resolve()
resolver_path = Path(resolver_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

def resolve_file(value):
    if not isinstance(value, str) or not value.strip():
        return None
    p = Path(value).expanduser()
    if not p.is_absolute():
        p = project / p
    p = p.resolve()
    return p if p.exists() and p.is_file() else None

def resolve_dir(value):
    if not isinstance(value, str) or not value.strip():
        return None
    p = Path(value).expanduser()
    if not p.is_absolute():
        p = project / p
    p = p.resolve()
    return p if p.exists() and p.is_dir() else None

def walk(obj, prefix=""):
    if isinstance(obj, dict):
        for key, value in obj.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            yield kp, str(key), value
            yield from walk(value, kp)
    elif isinstance(obj, list):
        for i, value in enumerate(obj):
            kp = f"{prefix}[{i}]"
            yield from walk(value, kp)

def recursive_values_for_key(obj, exact_key):
    rows = []
    for keypath, key, value in walk(obj):
        if key == exact_key:
            rows.append((keypath, value))
    return rows

# -------------------------------------------------------------------------
# A. Verify immutable current artifact lineage.
# -------------------------------------------------------------------------
for path, expected, label in (
    (chemistry_path, chemistry_sha, "CHEMISTRY"),
    (validity_path, validity_sha, "VALIDITY"),
    (packing_root_path, packing_root_sha, "PACKING_ROOT"),
    (verified_path, verified_sha, "VERIFIED_CONTEXT"),
    (simultaneous_path, simultaneous_sha, "SIMULTANEOUS_PACKING"),
    (context_path, context_sha, "CONTEXT"),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F26E_R5_{label}_CONTENT_SHA_DIFFERS:"
            f"actual={actual}:expected={expected}"
        )

chemistry = load_json(chemistry_path)
validity = load_json(validity_path)
packing_root = load_json(packing_root_path)
verified = load_json(verified_path)
simultaneous = load_json(simultaneous_path)
context = load_json(context_path)
field = load_json(field_path)

if chemistry.get("contract") != "mcts-portfolio-interface-chemistry-v1":
    raise SystemExit("F26E_R5_CHEMISTRY_CONTRACT_DIFFERS")
if validity.get("contract") != "mcts-portfolio-complex-validity-gate-v1":
    raise SystemExit("F26E_R5_VALIDITY_CONTRACT_DIFFERS")
if packing_root.get("contract") != "packing-bound-mcts-seed-root-collection-v1":
    raise SystemExit("F26E_R5_PACKING_ROOT_CONTRACT_DIFFERS")
if verified.get("contract") != "rotamer-verified-mcts-context-collection-v1":
    raise SystemExit("F26E_R5_VERIFIED_CONTEXT_CONTRACT_DIFFERS")
if simultaneous.get("contract") != "simultaneous-sidechain-packing-v1":
    raise SystemExit("F26E_R5_SIMULTANEOUS_CONTRACT_DIFFERS")

if int(chemistry.get("candidate_count", -1)) != 2:
    raise SystemExit("F26E_R5_CHEMISTRY_CANDIDATE_COUNT_DIFFERS")
if int(validity.get("validity_pass_count", -1)) != 2:
    raise SystemExit("F26E_R5_VALIDITY_PASS_COUNT_DIFFERS")

if field_path.name != field_artifact_sha + ".json":
    raise SystemExit("F26E_R5_FIELD_FILENAME_DIFFERS")
if str(field.get("artifact_sha256", "")) != field_artifact_sha:
    raise SystemExit(
        "F26E_R5_FIELD_ARTIFACT_SHA_DIFFERS:"
        + str(field.get("artifact_sha256"))
    )
if str(simultaneous.get("interaction_field_sha256", "")) != field_artifact_sha:
    raise SystemExit(
        "F26E_R5_SIMULTANEOUS_FIELD_BINDING_DIFFERS:"
        + str(simultaneous.get("interaction_field_sha256"))
    )

context_blob = json.dumps(context, ensure_ascii=False, sort_keys=True)
if field_artifact_sha not in context_blob:
    raise SystemExit("F26E_R5_CONTEXT_FIELD_BINDING_MISSING")

# -------------------------------------------------------------------------
# B. Audit installed production Stage13 exact contract.
# -------------------------------------------------------------------------
cycle_text = cycle_path.read_text(encoding="utf-8", errors="replace")
anchor_text = anchor_cli.read_text(encoding="utf-8", errors="replace")
ast.parse(cycle_text, filename=str(cycle_path))
ast.parse(anchor_text, filename=str(anchor_cli))

for token in (
    'config.get("on_demand_packing", {})',
    "*stage13_on_demand_arguments",
    '"rotamer_index_artifact"',
    '"geometry_audit"',
    '"receptor"',
    '"candidate_limit"',
    '"cumulative_probability"',
    '"--on-demand-packing"',
    '"--context-artifact"',
    '"--field-artifact"',
    '"--rotamer-index-artifact"',
    '"--geometry-audit"',
    '"--scaffold-root"',
    '"--receptor"',
    '"--on-demand-candidate-limit"',
    '"--on-demand-cumulative-probability"',
):
    if token not in cycle_text:
        raise SystemExit("F26E_R5_PRODUCTION_STAGE13_TOKEN_MISSING:" + token)

for token in (
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
    "--geometry-audit",
    "--scaffold-root",
    "--receptor",
    "--on-demand-candidate-limit",
    "--on-demand-cumulative-probability",
):
    if token not in anchor_text:
        raise SystemExit("F26E_R5_ANCHOR_CLI_TOKEN_MISSING:" + token)

# -------------------------------------------------------------------------
# C. Discover real installed config(s); no preferred path is assumed.
# -------------------------------------------------------------------------
configs_root = project / "configs"
config_paths = sorted(configs_root.rglob("*.json")) if configs_root.exists() else []

required_keys = (
    "rotamer_index_artifact",
    "geometry_audit",
    "receptor",
    "candidate_limit",
    "cumulative_probability",
)

expected_receptor_sha = str(simultaneous.get("receptor_sha256", ""))
sha_re = re.compile(r"^[0-9a-f]{64}$")
if not sha_re.fullmatch(expected_receptor_sha):
    raise SystemExit("F26E_R5_SIMULTANEOUS_RECEPTOR_SHA_MISSING")

# Optional cross-check available in current simultaneous packing.
geometry_sha_refs = set()
for keypath, key, value in walk(simultaneous):
    if key == "geometry_audit_sha256" and isinstance(value, str) and sha_re.fullmatch(value):
        geometry_sha_refs.add(value)

rows = []
for cfg_path in config_paths:
    try:
        cfg = load_json(cfg_path)
    except Exception:
        continue
    if not isinstance(cfg, dict):
        continue

    od = cfg.get("on_demand_packing")
    if not isinstance(od, dict) or od.get("enabled") is not True:
        continue

    missing = [key for key in required_keys if key not in od]
    if missing:
        continue

    rotamer = resolve_file(od.get("rotamer_index_artifact"))
    geometry = resolve_file(od.get("geometry_audit"))
    receptor = resolve_file(od.get("receptor"))
    if rotamer is None or geometry is None or receptor is None:
        continue

    try:
        candidate_limit = int(od["candidate_limit"])
        cumulative_probability = float(od["cumulative_probability"])
    except Exception:
        continue

    if candidate_limit < 1:
        continue
    if not (0.0 < cumulative_probability <= 1.0):
        continue

    receptor_sha = sha256(receptor)
    if receptor_sha != expected_receptor_sha:
        continue

    blob = json.dumps(cfg, ensure_ascii=False, sort_keys=True)
    target_match = target_id in blob

    # Resolve scaffold_root values from this exact config.
    scaffold_rows = []
    for keypath, value in recursive_values_for_key(cfg, "scaffold_root"):
        root = resolve_dir(value)
        if root is not None:
            scaffold_rows.append({
                "keypath": keypath,
                "path": str(root),
            })

    unique_scaffolds = {}
    for item in scaffold_rows:
        unique_scaffolds.setdefault(item["path"], item)

    rows.append({
        "config": str(cfg_path.resolve()),
        "config_sha256": sha256(cfg_path.resolve()),
        "target_match": target_match,
        "rotamer_index_artifact": str(rotamer),
        "rotamer_index_sha256": sha256(rotamer),
        "geometry_audit": str(geometry),
        "geometry_audit_sha256": sha256(geometry),
        "geometry_sha_matches_simultaneous_reference": (
            not geometry_sha_refs or sha256(geometry) in geometry_sha_refs
        ),
        "receptor": str(receptor),
        "receptor_sha256": receptor_sha,
        "candidate_limit": candidate_limit,
        "cumulative_probability": cumulative_probability,
        "scaffold_roots": sorted(unique_scaffolds),
    })

if not rows:
    raise SystemExit(
        "F26E_R5_NO_CONFIG_MATCHES_CURRENT_RECEPTOR_AND_STAGE13_CONTRACT"
    )

target_rows = [row for row in rows if row["target_match"]]
pool = target_rows if target_rows else rows

# A runtime signature is the actual Stage13 config payload, not the filename.
signatures = {}
for row in pool:
    sig = (
        row["rotamer_index_artifact"],
        row["geometry_audit"],
        row["receptor"],
        row["candidate_limit"],
        format(row["cumulative_probability"], ".17g"),
    )
    signatures.setdefault(sig, []).append(row)

if len(signatures) != 1:
    raise SystemExit(
        "F26E_R5_RUNTIME_CONFIG_SIGNATURE_AMBIGUOUS:"
        + str(len(signatures))
        + ":candidates="
        + json.dumps(pool, ensure_ascii=False, sort_keys=True)
    )

signature, equivalent_rows = next(iter(signatures.items()))
selected = sorted(equivalent_rows, key=lambda row: row["config"])[0]

# -------------------------------------------------------------------------
# D. Resolve scaffold_root from equivalent authoritative config family.
# -------------------------------------------------------------------------
root_candidates = {}
for row in equivalent_rows:
    for root in row["scaffold_roots"]:
        root_candidates[root] = {
            "path": root,
            "source": "SELECTED_RUNTIME_CONFIG_FAMILY",
        }

# If the Stage13 config document does not carry scaffold_root itself, search
# target-bound configs for the exact paths["scaffold_root"] authority.
if not root_candidates:
    for cfg_path in config_paths:
        try:
            cfg = load_json(cfg_path)
        except Exception:
            continue
        if not isinstance(cfg, dict):
            continue
        blob = json.dumps(cfg, ensure_ascii=False, sort_keys=True)
        if target_id not in blob:
            continue
        for keypath, value in recursive_values_for_key(cfg, "scaffold_root"):
            root = resolve_dir(value)
            if root is not None:
                root_candidates[str(root)] = {
                    "path": str(root),
                    "source": "TARGET_BOUND_CONFIG",
                    "config": str(cfg_path.resolve()),
                    "keypath": keypath,
                }

if len(root_candidates) != 1:
    raise SystemExit(
        "F26E_R5_SCAFFOLD_ROOT_AUTHORITY_COUNT_DIFFERS:"
        + str(len(root_candidates))
        + ":roots="
        + json.dumps(
            list(root_candidates.values()),
            ensure_ascii=False,
            sort_keys=True,
        )
    )

scaffold_root_row = next(iter(root_candidates.values()))
scaffold_root = Path(scaffold_root_row["path"]).resolve()

# Current candidate scaffold IDs are used only as a consistency check.
current_scaffold_ids = sorted({
    str(row.get("scaffold_id", ""))
    for row in chemistry.get("results", [])
    if isinstance(row, dict) and row.get("scaffold_id")
})

scaffold_name_hits = {}
for sid in current_scaffold_ids:
    # Bound the check to names only; do not read scaffold contents.
    hits = []
    try:
        for p in scaffold_root.rglob("*" + sid + "*"):
            hits.append(str(p.resolve()))
            if len(hits) >= 20:
                break
    except Exception:
        hits = []
    scaffold_name_hits[sid] = hits

# This is diagnostic, not a hard failure: some scaffold roots use static IDs
# rather than human-readable scaffold IDs.

resolved = {
    "status": "PASS",
    "target_id": target_id,
    "production_cycle": str(cycle_path),
    "production_cycle_sha256": sha256(cycle_path),
    "anchor_cli": str(anchor_cli),
    "anchor_cli_sha256": sha256(anchor_cli),
    "preferred_config_required": False,
    "config_scan_count": len(config_paths),
    "stage13_matching_config_count": len(rows),
    "target_matching_config_count": len(target_rows),
    "runtime_signature_count": len(signatures),
    "selected_config": selected["config"],
    "selected_config_sha256": selected["config_sha256"],
    "equivalent_config_paths": sorted(row["config"] for row in equivalent_rows),
    "rotamer_index_artifact": selected["rotamer_index_artifact"],
    "rotamer_index_sha256": selected["rotamer_index_sha256"],
    "geometry_audit": selected["geometry_audit"],
    "geometry_audit_sha256": selected["geometry_audit_sha256"],
    "geometry_sha_matches_simultaneous_reference": selected[
        "geometry_sha_matches_simultaneous_reference"
    ],
    "receptor": selected["receptor"],
    "receptor_sha256": selected["receptor_sha256"],
    "simultaneous_receptor_sha256": expected_receptor_sha,
    "candidate_limit": selected["candidate_limit"],
    "cumulative_probability": selected["cumulative_probability"],
    "scaffold_root": str(scaffold_root),
    "scaffold_root_authority": scaffold_root_row,
    "current_scaffold_ids": current_scaffold_ids,
    "scaffold_name_hits": scaffold_name_hits,
    "context_artifact": str(context_path),
    "context_sha256": context_sha,
    "interaction_field_artifact": str(field_path),
    "interaction_field_artifact_sha256": field_artifact_sha,
    "interaction_field_file_sha256": sha256(field_path),
}
resolver_path.write_text(
    json.dumps(resolved, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R5_DYNAMIC_PRODUCTION_CONFIG_RESOLUTION=PASS")
print("SELECTED_CONFIG=" + selected["config"])
print("EQUIVALENT_CONFIG_COUNT=" + str(len(equivalent_rows)))
print("ROTAMER_INDEX_ARTIFACT=" + selected["rotamer_index_artifact"])
print("GEOMETRY_AUDIT=" + selected["geometry_audit"])
print("RECEPTOR=" + selected["receptor"])
print("SCAFFOLD_ROOT=" + str(scaffold_root))
print("ON_DEMAND_CANDIDATE_LIMIT=" + str(selected["candidate_limit"]))
print(
    "ON_DEMAND_CUMULATIVE_PROBABILITY="
    + str(selected["cumulative_probability"])
)
print("INTERACTION_FIELD_ARTIFACT=" + str(field_path))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5_STATUS=FAIL"
            echo "REASON=DYNAMIC_PRODUCTION_CONFIG_OR_RUNTIME_AUTHORITY_RESOLUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local selected_config rotamer_index_artifact geometry_audit receptor scaffold_root
    local candidate_limit cumulative_probability

    selected_config="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["selected_config"])' "$resolver")"
    rotamer_index_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"
    geometry_audit="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["geometry_audit"])' "$resolver")"
    receptor="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["receptor"])' "$resolver")"
    scaffold_root="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["scaffold_root"])' "$resolver")"
    candidate_limit="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["candidate_limit"])' "$resolver")"
    cumulative_probability="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cumulative_probability"])' "$resolver")"

    local selected_config_before rotamer_before geometry_before receptor_before
    selected_config_before="$(sha256sum "$selected_config" | awk '{print $1}')"
    rotamer_before="$(sha256sum "$rotamer_index_artifact" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry_audit" | awk '{print $1}')"
    receptor_before="$(sha256sum "$receptor" | awk '{print $1}')"

    echo "F26E_R5_ANCHOR_EXECUTION_START=true" >> "$log"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" "$anchor_cli" \
      --project-root "$project" \
      --chemistry-artifact "$chemistry" \
      --validity-gate-artifact "$validity" \
      --packing-root-artifact "$packing_root" \
      --verified-context-artifact "$verified" \
      --simultaneous-packing-artifact "$simultaneous" \
      --on-demand-packing \
      --context-artifact "$context" \
      --field-artifact "$field" \
      --rotamer-index-artifact "$rotamer_index_artifact" \
      --geometry-audit "$geometry_audit" \
      --scaffold-root "$scaffold_root" \
      --receptor "$receptor" \
      --on-demand-candidate-limit "$candidate_limit" \
      --on-demand-cumulative-probability "$cumulative_probability" \
      --expected-candidate-count 2 \
      --write \
      > "$result" 2> "$stderr_file" || rc=$?

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "SELECTED_CONFIG=$selected_config"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$result" "$report" "$target_id" \
        "$chemistry_sha" "$validity_sha" "$field_artifact_sha" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

(
    result_s,
    report_s,
    target_id,
    chemistry_sha,
    validity_sha,
    field_artifact_sha,
) = sys.argv[1:]

result_path = Path(result_s).resolve()
report_path = Path(report_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

if not result_path.is_file():
    raise SystemExit("F26E_R5_RESULT_ENVELOPE_MISSING")

envelope = json.loads(result_path.read_text(encoding="utf-8"))
if envelope.get("status") != "PASS":
    raise SystemExit(
        "F26E_R5_RESULT_STATUS_NOT_PASS:" + str(envelope.get("status"))
    )

artifact_sha = str(envelope.get("artifact_sha256", ""))
core_raw = envelope.get("cache_path")
if not artifact_sha or not core_raw:
    raise SystemExit("F26E_R5_RESULT_CORE_POINTER_MISSING")

core_path = Path(str(core_raw)).resolve()
if not core_path.is_file():
    raise SystemExit("F26E_R5_ANCHOR_CORE_MISSING:" + str(core_path))
if sha256(core_path) != artifact_sha:
    raise SystemExit("F26E_R5_ANCHOR_CORE_SHA_DIFFERS")

core = json.loads(core_path.read_text(encoding="utf-8"))

if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit(
        "F26E_R5_ANCHOR_CONTRACT_DIFFERS:" + str(core.get("contract"))
    )
if core.get("target_id") != target_id:
    raise SystemExit(
        "F26E_R5_ANCHOR_TARGET_DIFFERS:" + str(core.get("target_id"))
    )

candidate_count = int(
    core.get("candidate_count", envelope.get("candidate_count", -1))
)
if candidate_count != 2:
    raise SystemExit(
        "F26E_R5_ANCHOR_CANDIDATE_COUNT_DIFFERS:"
        + str(candidate_count)
    )

mode = str(core.get("terminal_packing_evidence_mode", ""))
if mode != "ON_DEMAND_DETERMINISTIC_REPLAY":
    raise SystemExit(
        "F26E_R5_TERMINAL_PACKING_EVIDENCE_MODE_DIFFERS:" + mode
    )

replay_count = int(core.get("on_demand_terminal_replay_count", 0))
if replay_count < 1:
    raise SystemExit("F26E_R5_ON_DEMAND_TERMINAL_REPLAY_MISSING")

if int(core.get("native_terminal_tree_backup_count", 0)) != 0:
    raise SystemExit("F26E_R5_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count", 0)) != 0:
    raise SystemExit("F26E_R5_UNEXPECTED_REPLAY_RECORD")

blob = json.dumps(core, ensure_ascii=False, sort_keys=True)
for label, digest in (
    ("CHEMISTRY", chemistry_sha),
    ("VALIDITY", validity_sha),
    ("INTERACTION_FIELD", field_artifact_sha),
):
    if digest not in blob:
        raise SystemExit(
            f"F26E_R5_{label}_PROVENANCE_NOT_BOUND:{digest}"
        )

candidate_ids = []
for key in ("results", "candidates"):
    rows = core.get(key)
    if not isinstance(rows, list):
        continue
    for row in rows:
        if isinstance(row, dict) and row.get("candidate_id"):
            candidate_ids.append(str(row["candidate_id"]))
candidate_ids = sorted(set(candidate_ids))

expected_ids = sorted([
    "80b78bd9bb219e2f95b5c63f30f5c513fd6c063f02ef3648dac7e3b94f535963",
    "93eba90d26e789b1f772458ab434f4ebc4aa029fcb9347f023fb0e4bd6ccc388",
])
if candidate_ids and candidate_ids != expected_ids:
    raise SystemExit(
        "F26E_R5_ANCHOR_CANDIDATE_ID_SET_DIFFERS:"
        + json.dumps(candidate_ids, sort_keys=True)
    )

lines = [
    "F26E_R5_CURRENT_ANCHOR_AUDIT=PASS",
    f"ANCHOR_SHA256={artifact_sha}",
    f"ANCHOR={core_path}",
    f"ANCHOR_CANDIDATE_COUNT={candidate_count}",
    f"TERMINAL_PACKING_EVIDENCE_MODE={mode}",
    f"ON_DEMAND_TERMINAL_REPLAY_COUNT={replay_count}",
    "NATIVE_TERMINAL_TREE_BACKUP_COUNT="
        + str(core.get("native_terminal_tree_backup_count", 0)),
    "RL_REPLAY_RECORD_COUNT="
        + str(core.get("rl_replay_record_count", 0)),
]
report_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_POST_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "REPORT=$report"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    # Immutable-input audit after Anchor cache write.
    local immutable_fail=0
    check_unchanged() {
        local label="$1"
        local path="$2"
        local before="$3"
        local after
        after="$(sha256sum "$path" | awk '{print $1}')" || {
            echo "IMMUTABLE_RECHECK_FAILED=$label:$path" >> "$log"
            immutable_fail=1
            return
        }
        if [ "$before" != "$after" ]; then
            echo "IMMUTABLE_CHANGED=$label:$before:$after:$path" >> "$log"
            immutable_fail=1
        fi
    }

    check_unchanged "chemistry" "$chemistry" "$chemistry_before"
    check_unchanged "validity" "$validity" "$validity_before"
    check_unchanged "packing_root" "$packing_root" "$root_before"
    check_unchanged "verified_context" "$verified" "$verified_before"
    check_unchanged "simultaneous_packing" "$simultaneous" "$simultaneous_before"
    check_unchanged "context" "$context" "$context_before"
    check_unchanged "interaction_field" "$field" "$field_before"
    check_unchanged "anchor_cli" "$anchor_cli" "$anchor_before"
    check_unchanged "production_cycle" "$cycle" "$cycle_before"
    check_unchanged "registry_pointer" "$pointer" "$pointer_before"
    check_unchanged "checkpoint" "$checkpoint" "$checkpoint_before"
    check_unchanged "selected_config" "$selected_config" "$selected_config_before"
    check_unchanged "rotamer_index" "$rotamer_index_artifact" "$rotamer_before"
    check_unchanged "geometry_audit" "$geometry_audit" "$geometry_before"
    check_unchanged "receptor" "$receptor" "$receptor_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R5_STATUS=FAIL"
            echo "REASON=FROZEN_OR_CURRENT_AUTHORITY_CHANGED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=true"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local anchor_sha anchor_path replay_count
    anchor_sha="$(awk -F= '$1=="ANCHOR_SHA256"{print $2}' "$report")"
    anchor_path="$(awk -F= '$1=="ANCHOR"{print substr($0,index($0,"=")+1)}' "$report")"
    replay_count="$(awk -F= '$1=="ON_DEMAND_TERMINAL_REPLAY_COUNT"{print $2}' "$report")"

    {
        echo "STAGE_120F26E_R5_STATUS=PASS"
        echo "DYNAMIC_PRODUCTION_CONFIG_RESOLUTION=true"
        echo "PREFERRED_CONFIG_REQUIRED=false"
        echo "SELECTED_CONFIG=$selected_config"
        echo "CURRENT_ANCHOR_REALIZATION_COMPLETE=true"
        echo "ANCHOR_CANDIDATE_COUNT=2"
        echo "TERMINAL_PACKING_EVIDENCE_MODE=ON_DEMAND_DETERMINISTIC_REPLAY"
        echo "ON_DEMAND_TERMINAL_REPLAY_COUNT=$replay_count"
        echo "INTERACTION_FIELD_ARTIFACT_SHA256=$field_artifact_sha"
        echo "ANCHOR_SHA256=$anchor_sha"
        echo "ANCHOR=$anchor_path"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "RESOLVER=$resolver"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    } | tee "$summary"

    return 0
}

main "$@"
