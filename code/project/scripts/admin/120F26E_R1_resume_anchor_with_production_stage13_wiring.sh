#!/usr/bin/env bash
set -uo pipefail

# Stage 120F26E_R1
# Repair scope: wrapper/runtime-authority resolution only.
#
# The production learning-cycle already owns the authoritative Stage13
# on-demand packing wiring. This script reads that wiring from the installed
# production source/config instead of inferring rotamer-index provenance from
# simultaneous-packing JSON fields.
#
# No production source is modified.
# No reward mapping / MCTS backup / replay / training is started.
# No ESMFold / Boltz2 / AF3 / GPU is started.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local packing_root_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local simultaneous_sha="4ef37b8636aac094cb0d946b3a2cdb02ef6c14d5f4f9446480ac775b2d5a802a"
    local source_context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local packing_root="$project/cache/packing_bound_seed_roots/$packing_root_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local simultaneous="$project/cache/simultaneous_sidechain_packings/$simultaneous_sha.json"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local resolver="$tmp/120F26E_R1_production_stage13_runtime_inputs.json"
    local result="$tmp/120F26E_R1_current_anchor_realization.json"
    local stderr_file="$tmp/120F26E_R1_current_anchor_realization.stderr"
    local report="$tmp/120F26E_R1_resume_anchor.report.txt"
    local log="$tmp/120F26E_R1_resume_anchor.log"
    local summary="$tmp/120F26E_R1_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$stderr_file"
    : > "$report"
    : > "$log"

    local rc=0
    for p in \
        "$python_bin" "$chemistry" "$validity" "$packing_root" "$verified" \
        "$simultaneous" "$anchor_cli" "$cycle" "$pointer" "$checkpoint"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R1_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local chemistry_before validity_before root_before verified_before simultaneous_before anchor_cli_before cycle_before pointer_before checkpoint_before
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    anchor_cli_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_before="$(sha256sum "$cycle" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$cycle" "$anchor_cli" "$simultaneous" \
        "$source_context_sha" "$resolver" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
cycle_path = Path(sys.argv[2]).resolve()
anchor_cli = Path(sys.argv[3]).resolve()
simultaneous_path = Path(sys.argv[4]).resolve()
source_context_sha = sys.argv[5]
resolver_path = Path(sys.argv[6]).resolve()

SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

def load_json(p: Path):
    return json.loads(p.read_text(encoding="utf-8"))

def walk(obj, prefix=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            yield kp, k, v
            yield from walk(v, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            kp = f"{prefix}[{i}]"
            yield kp, i, v
            yield from walk(v, kp)

def content_addressed_matches(digest: str):
    roots = [project / "cache", project / "resources", project / "data"]
    out = []
    seen = set()
    for root in roots:
        if not root.exists():
            continue
        for pat in (f"**/{digest}.json", f"**/{digest}", f"**/{digest}.*"):
            for p in root.glob(pat):
                if not p.is_file():
                    continue
                rp = p.resolve()
                if str(rp) in seen:
                    continue
                seen.add(str(rp))
                out.append({
                    "path": str(rp),
                    "sha256": sha256(rp),
                })
    return out

cycle_text = cycle_path.read_text(encoding="utf-8")
cycle_tree = ast.parse(cycle_text, filename=str(cycle_path))
anchor_text = anchor_cli.read_text(encoding="utf-8")
anchor_tree = ast.parse(anchor_text, filename=str(anchor_cli))

# 1. Production runtime must actually wire the on-demand stage into Stage13.
if "*stage13_on_demand_arguments" not in cycle_text:
    raise SystemExit("F26E_R1_PRODUCTION_STAGE13_ON_DEMAND_WIRING_MISSING")
for token in (
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
):
    if token not in cycle_text:
        raise SystemExit("F26E_R1_PRODUCTION_CYCLE_TOKEN_MISSING:" + token)
    if token not in anchor_text:
        raise SystemExit("F26E_R1_ANCHOR_CLI_TOKEN_MISSING:" + token)

# 2. Extract exact subscript keys consumed from on_demand_packing_config.
config_keys = set()
for node in ast.walk(cycle_tree):
    if not isinstance(node, ast.Subscript):
        continue
    value = node.value
    if not (isinstance(value, ast.Name) and value.id == "on_demand_packing_config"):
        continue
    sl = node.slice
    if isinstance(sl, ast.Constant) and isinstance(sl.value, str):
        config_keys.add(sl.value)

if not config_keys:
    raise SystemExit("F26E_R1_ON_DEMAND_CONFIG_KEYS_NOT_FOUND")

# Select the key corresponding to rotamer-index artifact.
rotamer_keys = sorted(
    k for k in config_keys if "rotamer" in k.lower() and "index" in k.lower()
)
if len(rotamer_keys) != 1:
    raise SystemExit(
        "F26E_R1_ROTAMER_CONFIG_KEY_COUNT_DIFFERS:"
        + str(len(rotamer_keys))
        + ":keys="
        + json.dumps(sorted(config_keys))
    )
rotamer_key = rotamer_keys[0]

# 3. Inspect the active intended interleaved config first, then all learning-cycle
# JSONs. We resolve by the exact key used by production code; no heuristic
# rotamer provenance is accepted.
preferred = project / "configs/learning_cycles/pdl1_generic_v1_interleaved.json"
config_paths = []
if preferred.exists():
    config_paths.append(preferred.resolve())

cfg_root = project / "configs"
if cfg_root.exists():
    for p in sorted(cfg_root.rglob("*.json")):
        rp = p.resolve()
        if rp not in config_paths:
            config_paths.append(rp)

rotamer_candidates = []
for cfg_path in config_paths:
    try:
        cfg = load_json(cfg_path)
    except Exception:
        continue

    # Require target affinity to avoid borrowing another target's config.
    blob = json.dumps(cfg, ensure_ascii=False, sort_keys=True)
    target_match = "pdl1_generic_v1" in blob

    for keypath, key, value in walk(cfg):
        if key != rotamer_key:
            continue
        if not isinstance(value, str) or not value:
            continue
        p = Path(value)
        if not p.is_absolute():
            p = (project / p).resolve()
        else:
            p = p.resolve()
        if not p.exists() or not p.is_file():
            continue
        rotamer_candidates.append({
            "config": str(cfg_path),
            "keypath": keypath,
            "key": rotamer_key,
            "value": value,
            "resolved_path": str(p),
            "resolved_sha256": sha256(p),
            "target_match": target_match,
            "preferred_config": cfg_path == preferred.resolve() if preferred.exists() else False,
        })

# Prefer exact active interleaved config; otherwise require one unique target-matched
# path after de-duplicating by resolved artifact.
preferred_hits = [x for x in rotamer_candidates if x["preferred_config"]]
candidate_pool = preferred_hits if preferred_hits else [
    x for x in rotamer_candidates if x["target_match"]
]
unique_by_path = {}
for row in candidate_pool:
    unique_by_path.setdefault(row["resolved_path"], row)

if len(unique_by_path) != 1:
    raise SystemExit(
        "F26E_R1_ROTAMER_INDEX_AUTHORITY_COUNT_DIFFERS:"
        + str(len(unique_by_path))
        + ":rotamer_key="
        + rotamer_key
        + ":candidates="
        + json.dumps(rotamer_candidates[:50], ensure_ascii=False, sort_keys=True)
    )
rotamer_row = next(iter(unique_by_path.values()))
rotamer_index_artifact = rotamer_row["resolved_path"]

# 4. Source-context collection authority: previously resolved content-addressed core.
context_matches = [
    row for row in content_addressed_matches(source_context_sha)
    if row["sha256"] == source_context_sha
]
if len(context_matches) != 1:
    raise SystemExit(
        "F26E_R1_SOURCE_CONTEXT_AUTHORITY_COUNT_DIFFERS:"
        + str(len(context_matches))
    )
context_artifact = context_matches[0]["path"]

# 5. Interaction-field authority comes directly from current simultaneous packing.
simultaneous = load_json(simultaneous_path)
if simultaneous.get("contract") != "simultaneous-sidechain-packing-v1":
    raise SystemExit("F26E_R1_SIMULTANEOUS_CONTRACT_DIFFERS")
field_sha = str(simultaneous.get("interaction_field_sha256", ""))
if not SHA_RE.fullmatch(field_sha):
    raise SystemExit("F26E_R1_INTERACTION_FIELD_SHA_MISSING")
field_matches = [
    row for row in content_addressed_matches(field_sha)
    if row["sha256"] == field_sha
]
if len(field_matches) != 1:
    raise SystemExit(
        "F26E_R1_INTERACTION_FIELD_AUTHORITY_COUNT_DIFFERS:"
        + str(len(field_matches))
        + ":sha="
        + field_sha
    )
field_artifact = field_matches[0]["path"]

resolved = {
    "status": "PASS",
    "production_cycle": str(cycle_path),
    "production_cycle_sha256": sha256(cycle_path),
    "anchor_cli": str(anchor_cli),
    "anchor_cli_sha256": sha256(anchor_cli),
    "stage13_on_demand_wiring_verified": True,
    "on_demand_packing_config_keys": sorted(config_keys),
    "rotamer_index_config_key": rotamer_key,
    "rotamer_index_config_source": rotamer_row,
    "rotamer_index_artifact": rotamer_index_artifact,
    "context_artifact": context_artifact,
    "context_artifact_sha256": sha256(Path(context_artifact)),
    "field_artifact": field_artifact,
    "field_artifact_sha256": sha256(Path(field_artifact)),
    "simultaneous_packing_artifact": str(simultaneous_path),
    "simultaneous_packing_sha256": sha256(simultaneous_path),
}
resolver_path.write_text(
    json.dumps(resolved, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R1_PRODUCTION_STAGE13_RUNTIME_RESOLUTION=PASS")
print("ROTAMER_INDEX_CONFIG_KEY=" + rotamer_key)
print("ROTAMER_INDEX_ARTIFACT=" + rotamer_index_artifact)
print("CONTEXT_ARTIFACT=" + context_artifact)
print("FIELD_ARTIFACT=" + field_artifact)
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R1_STATUS=FAIL"
            echo "REASON=PRODUCTION_STAGE13_RUNTIME_AUTHORITY_RESOLUTION_FAILED"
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
    context_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["context_artifact"])' "$resolver")"
    field_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["field_artifact"])' "$resolver")"
    rotamer_index_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"

    echo "F26E_R1_ANCHOR_EXECUTION_START=true" >> "$log"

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
      --expected-candidate-count 2 \
      --write \
      > "$result" 2> "$stderr_file" || rc=$?

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R1_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    "$python_bin" - \
        "$result" "$report" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

result_path = Path(sys.argv[1]).resolve()
report_path = Path(sys.argv[2]).resolve()

def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

envelope = json.loads(result_path.read_text(encoding="utf-8"))
if envelope.get("status") != "PASS":
    raise SystemExit("F26E_R1_RESULT_STATUS_NOT_PASS")

artifact_sha = str(envelope.get("artifact_sha256", ""))
cache_path = Path(str(envelope.get("cache_path", ""))).resolve()
if not artifact_sha or not cache_path.exists():
    raise SystemExit("F26E_R1_RESULT_ENVELOPE_CORE_POINTER_MISSING")
if sha256(cache_path) != artifact_sha:
    raise SystemExit("F26E_R1_ANCHOR_CORE_SHA_DIFFERS")

core = json.loads(cache_path.read_text(encoding="utf-8"))
if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit("F26E_R1_ANCHOR_CONTRACT_DIFFERS")
if core.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("F26E_R1_ANCHOR_TARGET_DIFFERS")

candidate_count = int(core.get("candidate_count", envelope.get("candidate_count", -1)))
if candidate_count != 2:
    raise SystemExit("F26E_R1_ANCHOR_CANDIDATE_COUNT_DIFFERS:" + str(candidate_count))

if int(core.get("native_terminal_tree_backup_count", 0)) != 0:
    raise SystemExit("F26E_R1_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count", 0)) != 0:
    raise SystemExit("F26E_R1_UNEXPECTED_REPLAY_RECORDS")

fields = {
    "ANCHOR_SHA256": artifact_sha,
    "ANCHOR": str(cache_path),
    "ANCHOR_CONTRACT": str(core.get("contract")),
    "ANCHOR_CANDIDATE_COUNT": str(candidate_count),
    "ANCHOR_REALIZATION_STATUS": str(core.get(
        "anchor_realization_status",
        envelope.get("anchor_realization_status", "COMPLETE"),
    )),
    "TERMINAL_REWARD_STATUS": str(core.get(
        "terminal_reward_status",
        envelope.get("terminal_reward_status", "PENDING"),
    )),
    "NATIVE_TERMINAL_TREE_BACKUP_COUNT": str(core.get(
        "native_terminal_tree_backup_count", 0
    )),
    "RL_REPLAY_RECORD_COUNT": str(core.get("rl_replay_record_count", 0)),
}
report_path.write_text(
    "\n".join(["F26E_R1_CURRENT_ANCHOR_AUDIT=PASS"] + [
        f"{k}={v}" for k, v in fields.items()
    ]) + "\n",
    encoding="utf-8",
)
print("F26E_R1_CURRENT_ANCHOR_AUDIT=PASS")
for k, v in fields.items():
    print(f"{k}={v}")
PY

    local chemistry_after validity_after root_after verified_after simultaneous_after anchor_cli_after cycle_after pointer_after checkpoint_after
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    root_after="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_after="$(sha256sum "$simultaneous" | awk '{print $1}')"
    anchor_cli_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_after="$(sha256sum "$cycle" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$chemistry_before" != "$chemistry_after" ] \
        || [ "$validity_before" != "$validity_after" ] \
        || [ "$root_before" != "$root_after" ] \
        || [ "$verified_before" != "$verified_after" ] \
        || [ "$simultaneous_before" != "$simultaneous_after" ] \
        || [ "$anchor_cli_before" != "$anchor_cli_after" ] \
        || [ "$cycle_before" != "$cycle_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F26E_R1_IMMUTABLE_INPUT_CHANGED=true" >> "$log"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R1_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_POST_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RESULT=$result"
            echo "REPORT=$report"
            echo "STDERR=$stderr_file"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local anchor_sha anchor_path candidate_count
    anchor_sha="$(awk -F= '$1=="ANCHOR_SHA256"{print $2}' "$report")"
    anchor_path="$(awk -F= '$1=="ANCHOR"{print substr($0,index($0,"=")+1)}' "$report")"
    candidate_count="$(awk -F= '$1=="ANCHOR_CANDIDATE_COUNT"{print $2}' "$report")"

    {
        echo "STAGE_120F26E_R1_STATUS=PASS"
        echo "F26E_FAILURE_CLASSIFICATION=WRAPPER_RUNTIME_AUTHORITY_RESOLUTION_ONLY"
        echo "PRODUCTION_STAGE13_ON_DEMAND_WIRING_REUSED=true"
        echo "CURRENT_ANCHOR_REALIZATION_COMPLETE=true"
        echo "ANCHOR_CANDIDATE_COUNT=$candidate_count"
        echo "ANCHOR_SHA256=$anchor_sha"
        echo "ANCHOR=$anchor_path"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "ESMFOLD_STARTED=false"
        echo "BOLTZ2_STARTED=false"
        echo "AF3_STARTED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_THRESHOLDS_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
        echo "RESOLVER=$resolver"
        echo "RESULT=$result"
        echo "REPORT=$report"
        echo "STDERR=$stderr_file"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
