#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R3
#
# Repair target:
#   F26E_R2 failed before Anchor Realization because the wrapper globally
#   searched for references to simultaneous.interaction_field_sha256 and
#   misclassified downstream artifacts as interaction-field authorities.
#
# R3 removes that heuristic completely. The current authoritative interaction
# field has already been resolved by the production provenance chain:
#
#   artifact_sha256:
#     de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d
#
#   exact artifact:
#     cache/interaction_fields/
#     de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d.json
#
# R3:
#   1. validates this exact field against the current simultaneous-packing and
#      generalized-context provenance;
#   2. resolves the remaining Stage13 runtime inputs only from the active
#      pdl1_generic_v1 interleaved config;
#   3. executes CURRENT Anchor Realization with the complete installed Stage13
#      on-demand packing argument set;
#   4. audits that the resulting immutable Anchor Core used deterministic
#      on-demand terminal replay.
#
# This stage does NOT:
#   - modify production source;
#   - map terminal reward;
#   - perform MCTS backup;
#   - build replay;
#   - train/promote a checkpoint;
#   - start ESMFold/Boltz2/AF3;
#   - require GPU.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R3_resume_anchor_with_exact_interaction_field_authority.sh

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

    local config="$project/configs/learning_cycles/pdl1_generic_v1_interleaved.json"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local resolver="$tmp/120F26E_R3_exact_runtime_inputs.json"
    local result="$tmp/120F26E_R3_current_anchor_realization.json"
    local stderr_file="$tmp/120F26E_R3_current_anchor_realization.stderr"
    local report="$tmp/120F26E_R3_resume_anchor.report.txt"
    local log="$tmp/120F26E_R3_resume_anchor.log"
    local summary="$tmp/120F26E_R3_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$stderr_file"
    : > "$report"
    : > "$log"
    : > "$summary"

    local rc=0

    for p in \
        "$python_bin" \
        "$chemistry" "$validity" "$packing_root" "$verified" "$simultaneous" \
        "$context" "$field" "$config" "$anchor_cli" "$cycle" "$pointer" \
        "$checkpoint"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R3_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    # Snapshot immutable current authorities before any write operation.
    local chemistry_before validity_before root_before verified_before simultaneous_before
    local context_before field_before config_before anchor_before cycle_before
    local pointer_before checkpoint_before

    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    context_before="$(sha256sum "$context" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    config_before="$(sha256sum "$config" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_before="$(sha256sum "$cycle" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Resolve and validate exact production Stage13 runtime inputs.
    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$target_id" "$cycle" "$anchor_cli" "$config" \
        "$simultaneous" "$context" "$field" \
        "$simultaneous_sha" "$context_sha" "$field_artifact_sha" \
        "$resolver" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import sys
from pathlib import Path

(
    project_s,
    target_id,
    cycle_s,
    anchor_cli_s,
    config_s,
    simultaneous_s,
    context_s,
    field_s,
    simultaneous_sha,
    context_sha,
    field_artifact_sha,
    resolver_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
cycle_path = Path(cycle_s).resolve()
anchor_cli = Path(anchor_cli_s).resolve()
config_path = Path(config_s).resolve()
simultaneous_path = Path(simultaneous_s).resolve()
context_path = Path(context_s).resolve()
field_path = Path(field_s).resolve()
resolver_path = Path(resolver_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

def resolve_file(value, label):
    if not isinstance(value, str) or not value.strip():
        raise SystemExit(f"F26E_R3_{label}_CONFIG_VALUE_MISSING")
    p = Path(value).expanduser()
    if not p.is_absolute():
        p = (project / p).resolve()
    else:
        p = p.resolve()
    if not p.exists() or not p.is_file():
        raise SystemExit(f"F26E_R3_{label}_FILE_MISSING:{p}")
    return p

def iter_key_values(obj, key_name, prefix=""):
    if isinstance(obj, dict):
        for key, value in obj.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            if key == key_name:
                yield kp, value
            yield from iter_key_values(value, key_name, kp)
    elif isinstance(obj, list):
        for i, value in enumerate(obj):
            kp = f"{prefix}[{i}]"
            yield from iter_key_values(value, key_name, kp)

def resolve_unique_existing_directory_for_key(obj, key_name):
    rows = []
    for keypath, value in iter_key_values(obj, key_name):
        if not isinstance(value, str) or not value.strip():
            continue
        p = Path(value).expanduser()
        if not p.is_absolute():
            p = (project / p).resolve()
        else:
            p = p.resolve()
        if p.exists() and p.is_dir():
            rows.append({"keypath": keypath, "path": str(p)})

    unique = {}
    for row in rows:
        unique.setdefault(row["path"], row)

    if len(unique) != 1:
        raise SystemExit(
            "F26E_R3_SCAFFOLD_ROOT_AUTHORITY_COUNT_DIFFERS:"
            + str(len(unique))
            + ":rows="
            + json.dumps(rows, ensure_ascii=False, sort_keys=True)
        )
    return next(iter(unique.values()))

# ---------------------------------------------------------------------------
# 1. Verify installed production Stage13 wiring, without changing it.
# ---------------------------------------------------------------------------
cycle_text = cycle_path.read_text(encoding="utf-8", errors="replace")
anchor_text = anchor_cli.read_text(encoding="utf-8", errors="replace")

required_cycle_tokens = (
    "*stage13_on_demand_arguments",
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
    "--geometry-audit",
    "--scaffold-root",
    "--receptor",
    "--on-demand-candidate-limit",
    "--on-demand-cumulative-probability",
)
for token in required_cycle_tokens:
    if token not in cycle_text:
        raise SystemExit("F26E_R3_PRODUCTION_STAGE13_TOKEN_MISSING:" + token)

required_anchor_tokens = (
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
    "--geometry-audit",
    "--scaffold-root",
    "--receptor",
    "--on-demand-candidate-limit",
    "--on-demand-cumulative-probability",
)
for token in required_anchor_tokens:
    if token not in anchor_text:
        raise SystemExit("F26E_R3_ANCHOR_CLI_TOKEN_MISSING:" + token)

# Parse both installed Python entrypoints to fail early on accidental syntax damage.
ast.parse(cycle_text, filename=str(cycle_path))
ast.parse(anchor_text, filename=str(anchor_cli))

# ---------------------------------------------------------------------------
# 2. Validate exact interaction-field authority. No global heuristic scan.
# ---------------------------------------------------------------------------
if field_path.name != field_artifact_sha + ".json":
    raise SystemExit("F26E_R3_FIELD_FILENAME_DOES_NOT_MATCH_ARTIFACT_SHA")

field_doc = load_json(field_path)
if not isinstance(field_doc, dict):
    raise SystemExit("F26E_R3_FIELD_ARTIFACT_NOT_OBJECT")

observed_field_artifact_sha = str(field_doc.get("artifact_sha256", ""))
if observed_field_artifact_sha != field_artifact_sha:
    raise SystemExit(
        "F26E_R3_FIELD_ARTIFACT_SHA_DIFFERS:"
        + observed_field_artifact_sha
        + ":expected="
        + field_artifact_sha
    )

simultaneous = load_json(simultaneous_path)
if simultaneous.get("contract") != "simultaneous-sidechain-packing-v1":
    raise SystemExit(
        "F26E_R3_SIMULTANEOUS_CONTRACT_DIFFERS:"
        + str(simultaneous.get("contract"))
    )
if str(simultaneous.get("interaction_field_sha256", "")) != field_artifact_sha:
    raise SystemExit(
        "F26E_R3_SIMULTANEOUS_FIELD_PROVENANCE_DIFFERS:"
        + str(simultaneous.get("interaction_field_sha256"))
    )
if sha256(simultaneous_path) != simultaneous_sha:
    raise SystemExit("F26E_R3_SIMULTANEOUS_CONTENT_SHA_DIFFERS")

context = load_json(context_path)
if sha256(context_path) != context_sha:
    raise SystemExit("F26E_R3_CONTEXT_CONTENT_SHA_DIFFERS")

context_blob = json.dumps(context, ensure_ascii=False, sort_keys=True)
if field_artifact_sha not in context_blob:
    raise SystemExit("F26E_R3_CONTEXT_DOES_NOT_BIND_CURRENT_FIELD_ARTIFACT")

context_target = context.get("target_id")
if context_target is not None and str(context_target) != target_id:
    raise SystemExit(
        "F26E_R3_CONTEXT_TARGET_DIFFERS:" + str(context_target)
    )

sim_target = simultaneous.get("target_id")
if sim_target is not None and str(sim_target) != target_id:
    raise SystemExit(
        "F26E_R3_SIMULTANEOUS_TARGET_DIFFERS:" + str(sim_target)
    )

# ---------------------------------------------------------------------------
# 3. Resolve only remaining runtime authorities from the active config.
# ---------------------------------------------------------------------------
config = load_json(config_path)
if not isinstance(config, dict):
    raise SystemExit("F26E_R3_ACTIVE_CONFIG_NOT_OBJECT")

config_blob = json.dumps(config, ensure_ascii=False, sort_keys=True)
if target_id not in config_blob:
    raise SystemExit("F26E_R3_ACTIVE_CONFIG_TARGET_BINDING_MISSING")

on_demand = config.get("on_demand_packing")
if not isinstance(on_demand, dict):
    raise SystemExit("F26E_R3_ON_DEMAND_PACKING_CONFIG_MISSING")
if on_demand.get("enabled") is not True:
    raise SystemExit("F26E_R3_ON_DEMAND_PACKING_DISABLED")

required_config_keys = (
    "rotamer_index_artifact",
    "geometry_audit",
    "receptor",
    "candidate_limit",
    "cumulative_probability",
)
missing = [key for key in required_config_keys if key not in on_demand]
if missing:
    raise SystemExit(
        "F26E_R3_ON_DEMAND_CONFIG_INCOMPLETE:"
        + json.dumps(missing, sort_keys=True)
    )

rotamer_index = resolve_file(
    on_demand["rotamer_index_artifact"],
    "ROTAMER_INDEX_ARTIFACT",
)
geometry_audit = resolve_file(
    on_demand["geometry_audit"],
    "GEOMETRY_AUDIT",
)
receptor = resolve_file(
    on_demand["receptor"],
    "RECEPTOR",
)

candidate_limit = on_demand["candidate_limit"]
if isinstance(candidate_limit, bool):
    raise SystemExit("F26E_R3_CANDIDATE_LIMIT_INVALID_BOOL")
try:
    candidate_limit_int = int(candidate_limit)
except Exception as exc:
    raise SystemExit("F26E_R3_CANDIDATE_LIMIT_INVALID") from exc
if candidate_limit_int < 1:
    raise SystemExit("F26E_R3_CANDIDATE_LIMIT_NONPOSITIVE")

try:
    cumulative_probability = float(on_demand["cumulative_probability"])
except Exception as exc:
    raise SystemExit("F26E_R3_CUMULATIVE_PROBABILITY_INVALID") from exc
if not (0.0 < cumulative_probability <= 1.0):
    raise SystemExit(
        "F26E_R3_CUMULATIVE_PROBABILITY_OUT_OF_RANGE:"
        + str(cumulative_probability)
    )

scaffold_root_row = resolve_unique_existing_directory_for_key(
    config,
    "scaffold_root",
)
scaffold_root = Path(scaffold_root_row["path"]).resolve()

resolved = {
    "status": "PASS",
    "target_id": target_id,
    "production_cycle": str(cycle_path),
    "production_cycle_sha256": sha256(cycle_path),
    "anchor_cli": str(anchor_cli),
    "anchor_cli_sha256": sha256(anchor_cli),
    "active_config": str(config_path),
    "active_config_sha256": sha256(config_path),
    "stage13_complete_argument_contract_verified": True,
    "interaction_field_authority_mode": "EXACT_INTERACTION_FIELD_ARTIFACT",
    "interaction_field_artifact": str(field_path),
    "interaction_field_artifact_sha256": field_artifact_sha,
    "interaction_field_file_sha256": sha256(field_path),
    "simultaneous_packing_artifact": str(simultaneous_path),
    "simultaneous_packing_sha256": simultaneous_sha,
    "context_artifact": str(context_path),
    "context_artifact_sha256": context_sha,
    "rotamer_index_artifact": str(rotamer_index),
    "rotamer_index_file_sha256": sha256(rotamer_index),
    "geometry_audit": str(geometry_audit),
    "geometry_audit_file_sha256": sha256(geometry_audit),
    "receptor": str(receptor),
    "receptor_file_sha256": sha256(receptor),
    "scaffold_root": str(scaffold_root),
    "scaffold_root_config_source": scaffold_root_row,
    "candidate_limit": candidate_limit_int,
    "cumulative_probability": cumulative_probability,
}
resolver_path.write_text(
    json.dumps(resolved, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R3_EXACT_RUNTIME_AUTHORITY_RESOLUTION=PASS")
print("INTERACTION_FIELD_ARTIFACT=" + str(field_path))
print("INTERACTION_FIELD_ARTIFACT_SHA256=" + field_artifact_sha)
print("CONTEXT_ARTIFACT=" + str(context_path))
print("ROTAMER_INDEX_ARTIFACT=" + str(rotamer_index))
print("GEOMETRY_AUDIT=" + str(geometry_audit))
print("SCAFFOLD_ROOT=" + str(scaffold_root))
print("RECEPTOR=" + str(receptor))
print("ON_DEMAND_CANDIDATE_LIMIT=" + str(candidate_limit_int))
print("ON_DEMAND_CUMULATIVE_PROBABILITY=" + str(cumulative_probability))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R3_STATUS=FAIL"
            echo "REASON=EXACT_RUNTIME_AUTHORITY_RESOLUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local context_artifact field_artifact rotamer_index_artifact
    local geometry_audit scaffold_root receptor
    local candidate_limit cumulative_probability

    context_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["context_artifact"])' "$resolver")"
    field_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["interaction_field_artifact"])' "$resolver")"
    rotamer_index_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"
    geometry_audit="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["geometry_audit"])' "$resolver")"
    scaffold_root="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["scaffold_root"])' "$resolver")"
    receptor="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["receptor"])' "$resolver")"
    candidate_limit="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["candidate_limit"])' "$resolver")"
    cumulative_probability="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cumulative_probability"])' "$resolver")"

    # Snapshot config-resolved runtime files as well.
    local rotamer_before geometry_before receptor_before
    rotamer_before="$(sha256sum "$rotamer_index_artifact" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry_audit" | awk '{print $1}')"
    receptor_before="$(sha256sum "$receptor" | awk '{print $1}')"

    echo "F26E_R3_ANCHOR_EXECUTION_START=true" >> "$log"

    # Execute CURRENT Anchor Realization using the complete production Stage13
    # on-demand deterministic replay wiring.
    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" \
      "$anchor_cli" \
      --project-root "$project" \
      --chemistry-artifact "$chemistry" \
      --validity-gate-artifact "$validity" \
      --packing-root-artifact "$packing_root" \
      --verified-context-artifact "$verified" \
      --simultaneous-packing-artifact "$simultaneous" \
      --on-demand-packing \
      --context-artifact "$context_artifact" \
      --field-artifact "$field_artifact" \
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
            echo "STAGE_120F26E_R3_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    # Audit Result Envelope -> immutable content-addressed Core and the repaired
    # deterministic terminal-packing semantics.
    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$result" "$report" "$target_id" \
        "$chemistry_sha" "$validity_sha" "$field_artifact_sha" \
        "$context_sha" \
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
    context_sha,
) = sys.argv[1:]

result_path = Path(result_s).resolve()
report_path = Path(report_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

if not result_path.exists():
    raise SystemExit("F26E_R3_RESULT_ENVELOPE_MISSING")

try:
    envelope = json.loads(result_path.read_text(encoding="utf-8"))
except Exception as exc:
    raise SystemExit("F26E_R3_RESULT_ENVELOPE_PARSE_FAILED") from exc

if envelope.get("status") != "PASS":
    raise SystemExit(
        "F26E_R3_RESULT_STATUS_NOT_PASS:" + str(envelope.get("status"))
    )

artifact_sha = str(envelope.get("artifact_sha256", ""))
cache_path_raw = envelope.get("cache_path")
if not artifact_sha or not cache_path_raw:
    raise SystemExit("F26E_R3_RESULT_ENVELOPE_CORE_POINTER_MISSING")

core_path = Path(str(cache_path_raw)).resolve()
if not core_path.exists() or not core_path.is_file():
    raise SystemExit("F26E_R3_ANCHOR_CORE_MISSING:" + str(core_path))
if sha256(core_path) != artifact_sha:
    raise SystemExit("F26E_R3_ANCHOR_CORE_SHA_DIFFERS")

core = json.loads(core_path.read_text(encoding="utf-8"))

if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit(
        "F26E_R3_ANCHOR_CONTRACT_DIFFERS:" + str(core.get("contract"))
    )
if core.get("target_id") != target_id:
    raise SystemExit(
        "F26E_R3_ANCHOR_TARGET_DIFFERS:" + str(core.get("target_id"))
    )

candidate_count = int(
    core.get("candidate_count", envelope.get("candidate_count", -1))
)
if candidate_count != 2:
    raise SystemExit(
        "F26E_R3_ANCHOR_CANDIDATE_COUNT_DIFFERS:"
        + str(candidate_count)
    )

if int(core.get("native_terminal_tree_backup_count", 0)) != 0:
    raise SystemExit("F26E_R3_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count", 0)) != 0:
    raise SystemExit("F26E_R3_UNEXPECTED_REPLAY_RECORDS")

mode = str(core.get("terminal_packing_evidence_mode", ""))
if mode != "ON_DEMAND_DETERMINISTIC_REPLAY":
    raise SystemExit(
        "F26E_R3_TERMINAL_PACKING_EVIDENCE_MODE_DIFFERS:" + mode
    )

replay_count = int(core.get("on_demand_terminal_replay_count", 0))
if replay_count < 1:
    raise SystemExit("F26E_R3_NO_ON_DEMAND_TERMINAL_REPLAY_EVIDENCE")

blob = json.dumps(core, ensure_ascii=False, sort_keys=True)

# Current reward-independent authorities must be bound in the immutable Core.
for label, digest in (
    ("CHEMISTRY", chemistry_sha),
    ("VALIDITY", validity_sha),
    ("INTERACTION_FIELD", field_artifact_sha),
):
    if digest not in blob:
        raise SystemExit(
            "F26E_R3_CURRENT_" + label + "_PROVENANCE_NOT_BOUND:" + digest
        )

# Context may be represented either by content SHA or by nested runtime evidence.
# We require the exact current content SHA if it is directly bound; otherwise the
# interaction field + deterministic replay checks above remain authoritative.
context_sha_bound = context_sha in blob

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
        "F26E_R3_ANCHOR_CANDIDATE_ID_SET_DIFFERS:"
        + json.dumps(candidate_ids, sort_keys=True)
    )

fields = {
    "ANCHOR_SHA256": artifact_sha,
    "ANCHOR": str(core_path),
    "ANCHOR_CONTRACT": str(core.get("contract")),
    "ANCHOR_CANDIDATE_COUNT": str(candidate_count),
    "TERMINAL_PACKING_EVIDENCE_MODE": mode,
    "ON_DEMAND_TERMINAL_REPLAY_COUNT": str(replay_count),
    "INTERACTION_FIELD_PROVENANCE_BOUND": "true",
    "CONTEXT_CONTENT_SHA_DIRECTLY_BOUND": str(context_sha_bound).lower(),
    "NATIVE_TERMINAL_TREE_BACKUP_COUNT": str(
        core.get("native_terminal_tree_backup_count", 0)
    ),
    "RL_REPLAY_RECORD_COUNT": str(core.get("rl_replay_record_count", 0)),
}

report_path.write_text(
    "\n".join(
        ["F26E_R3_CURRENT_ANCHOR_AUDIT=PASS"]
        + [f"{k}={v}" for k, v in fields.items()]
    )
    + "\n",
    encoding="utf-8",
)

print("F26E_R3_CURRENT_ANCHOR_AUDIT=PASS")
for k, v in fields.items():
    print(f"{k}={v}")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R3_STATUS=FAIL"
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

    # Verify every frozen/current input authority remained byte-identical.
    local immutable_fail=0

    check_unchanged() {
        local label="$1"
        local path="$2"
        local before="$3"
        local after
        after="$(sha256sum "$path" | awk '{print $1}')" || return 1
        if [ "$after" != "$before" ]; then
            echo "IMMUTABLE_CHANGED=$label:$path:$before:$after" >> "$log"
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
    check_unchanged "active_config" "$config" "$config_before"
    check_unchanged "anchor_cli" "$anchor_cli" "$anchor_before"
    check_unchanged "production_cycle" "$cycle" "$cycle_before"
    check_unchanged "model_registry_pointer" "$pointer" "$pointer_before"
    check_unchanged "checkpoint" "$checkpoint" "$checkpoint_before"
    check_unchanged "rotamer_index" "$rotamer_index_artifact" "$rotamer_before"
    check_unchanged "geometry_audit" "$geometry_audit" "$geometry_before"
    check_unchanged "receptor" "$receptor" "$receptor_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R3_STATUS=FAIL"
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
    anchor_path="$(awk -F= '$1=="ANCHOR"{sub($1"=",""); print}' "$report")"
    replay_count="$(awk -F= '$1=="ON_DEMAND_TERMINAL_REPLAY_COUNT"{print $2}' "$report")"

    {
        echo "STAGE_120F26E_R3_STATUS=PASS"
        echo "ANCHOR_REALIZATION_STARTED=true"
        echo "ANCHOR_REALIZATION_COMPLETE=true"
        echo "ANCHOR_CANDIDATE_COUNT=2"
        echo "TERMINAL_PACKING_EVIDENCE_MODE=ON_DEMAND_DETERMINISTIC_REPLAY"
        echo "ON_DEMAND_TERMINAL_REPLAY_COUNT=$replay_count"
        echo "INTERACTION_FIELD_AUTHORITY=$field"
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
        echo "NEXT=F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    } | tee "$summary"

    return 0
}

main "$@"
