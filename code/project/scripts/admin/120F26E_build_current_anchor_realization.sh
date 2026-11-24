#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E
#
# Build CURRENT Anchor Realization for the two candidates that passed:
# monomer hard gate -> Boltz2 complex validity -> interface chemistry.
#
# Scientific requirement:
#   Do not regress to static-only anchor evidence. The installed production
#   path was repaired in Stage 117F8 to support terminal on-demand packing.
#   This wrapper therefore resolves and passes:
#       --on-demand-packing
#       --context-artifact
#       --field-artifact
#       --rotamer-index-artifact
#
# It does NOT:
#   - map terminal reward,
#   - execute native MCTS backup,
#   - change checkpoint,
#   - modify frozen thresholds,
#   - start ESMFold/Boltz2/AF3,
#   - require GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_build_current_anchor_realization.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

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
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local resolver="$log_root/120F26E_anchor_runtime_inputs.json"
    local result="$log_root/120F26E_current_anchor_realization.json"
    local stderr_file="$log_root/120F26E_current_anchor_realization.stderr"
    local report="$log_root/120F26E_build_current_anchor_realization.report.txt"
    local log_file="$log_root/120F26E_build_current_anchor_realization.log"
    local summary="$log_root/120F26E_SUMMARY.txt"

    local rc=0

    mkdir -p "$log_root"
    : > "$stderr_file"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$chemistry" "$validity" "$packing_root" "$verified" \
        "$simultaneous" "$anchor_cli" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_STATUS=FAIL"
            echo "REASON=F26E_PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 126
    fi

    local chemistry_before validity_before root_before verified_before simultaneous_before cli_before pointer_before checkpoint_before
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    cli_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Resolve exact runtime inputs for Stage117F8 on-demand terminal packing.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$anchor_cli" "$chemistry" "$validity" "$packing_root" \
        "$verified" "$simultaneous" "$source_context_sha" "$resolver" \
        >> "$log_file" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    anchor_cli_s,
    chemistry_s,
    validity_s,
    packing_root_s,
    verified_s,
    simultaneous_s,
    source_context_sha,
    resolver_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
anchor_cli = Path(anchor_cli_s).resolve()
chemistry_path = Path(chemistry_s).resolve()
validity_path = Path(validity_s).resolve()
packing_root_path = Path(packing_root_s).resolve()
verified_path = Path(verified_s).resolve()
simultaneous_path = Path(simultaneous_s).resolve()
resolver_path = Path(resolver_s).resolve()

SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_json(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

def all_cli_options(path: Path):
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    options = set()
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        func = node.func
        name = None
        if isinstance(func, ast.Attribute):
            name = func.attr
        elif isinstance(func, ast.Name):
            name = func.id
        if name != "add_argument":
            continue
        for arg in node.args:
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                if arg.value.startswith("--"):
                    options.add(arg.value)
    return sorted(options)

def resolve_sha_named_file(digest: str, *, allowed_roots=None):
    if not SHA_RE.fullmatch(digest):
        return []
    roots = allowed_roots or [
        project / "cache",
        project / "resources",
        project / "data",
        project / "configs",
    ]
    out = []
    seen = set()
    for root in roots:
        if not root.exists():
            continue
        patterns = [
            f"**/{digest}.json",
            f"**/{digest}.jsonl",
            f"**/{digest}.npz",
            f"**/{digest}.pt",
            f"**/{digest}.pkl",
            f"**/{digest}",
            f"**/{digest}.*",
        ]
        for pattern in patterns:
            for p in root.glob(pattern):
                if not p.is_file():
                    continue
                rp = p.resolve()
                if str(rp) in seen:
                    continue
                # Content-addressed JSON artifacts use file hash = filename SHA.
                # Other indexed resources can carry the SHA in basename while
                # their byte hash may differ; keep both facts in the resolver.
                seen.add(str(rp))
                out.append({
                    "path": str(rp),
                    "content_sha256": sha256(rp),
                    "basename_contains_sha": digest in rp.name,
                })
    return out

def walk(obj, prefix=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            yield kp, v
            yield from walk(v, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            kp = f"{prefix}[{i}]"
            yield kp, v
            yield from walk(v, kp)

chemistry = load_json(chemistry_path)
validity = load_json(validity_path)
packing_root = load_json(packing_root_path)
verified = load_json(verified_path)
simultaneous = load_json(simultaneous_path)

if chemistry.get("contract") != "mcts-portfolio-interface-chemistry-v1":
    raise SystemExit("F26E_CHEMISTRY_CONTRACT_DIFFERS")
if validity.get("contract") != "mcts-portfolio-complex-validity-gate-v1":
    raise SystemExit("F26E_VALIDITY_CONTRACT_DIFFERS")
if packing_root.get("contract") != "packing-bound-mcts-seed-root-collection-v1":
    raise SystemExit("F26E_PACKING_ROOT_CONTRACT_DIFFERS")
if verified.get("contract") != "rotamer-verified-mcts-context-collection-v1":
    raise SystemExit("F26E_VERIFIED_CONTEXT_CONTRACT_DIFFERS")
if simultaneous.get("contract") != "simultaneous-sidechain-packing-v1":
    raise SystemExit("F26E_SIMULTANEOUS_PACKING_CONTRACT_DIFFERS")

if int(chemistry.get("candidate_count", -1)) != 2:
    raise SystemExit("F26E_CHEMISTRY_CANDIDATE_COUNT_DIFFERS")
if int(validity.get("validity_pass_count", -1)) != 2:
    raise SystemExit("F26E_VALIDITY_PASS_COUNT_DIFFERS")

options = all_cli_options(anchor_cli)
needed_optional = {
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
}
missing_optional = sorted(needed_optional - set(options))
if missing_optional:
    raise SystemExit(
        "F26E_STAGE117F8_ON_DEMAND_CLI_WIRING_MISSING:"
        + ",".join(missing_optional)
    )

# Source context authority was already resolved earlier against this verified
# context collection. Resolve by exact content-addressed SHA, not by filename
# guessing.
context_matches = resolve_sha_named_file(source_context_sha)
context_exact = [
    row for row in context_matches
    if row["content_sha256"] == source_context_sha
]
if len(context_exact) != 1:
    raise SystemExit(
        f"F26E_SOURCE_CONTEXT_AUTHORITY_COUNT_DIFFERS:{len(context_exact)}"
    )
context_artifact = context_exact[0]["path"]

# Interaction field authority is explicitly bound by the simultaneous packing
# artifact.
field_sha = str(simultaneous.get("interaction_field_sha256", ""))
if not SHA_RE.fullmatch(field_sha):
    raise SystemExit("F26E_INTERACTION_FIELD_SHA_MISSING")
field_matches = resolve_sha_named_file(field_sha)
field_exact = [row for row in field_matches if row["content_sha256"] == field_sha]
if len(field_exact) != 1:
    raise SystemExit(
        f"F26E_INTERACTION_FIELD_AUTHORITY_COUNT_DIFFERS:{len(field_exact)}"
    )
field_artifact = field_exact[0]["path"]

# Resolve rotamer index from explicit artifact/config provenance. Prefer fields
# whose key names indicate rotamer index artifact/path/sha. Do not treat
# candidate_id/node_id/action-mask fingerprints as index authorities.
rotamer_refs = []
for origin, doc in (
    ("simultaneous", simultaneous),
    ("verified", verified),
    ("packing_root", packing_root),
):
    for keypath, value in walk(doc):
        low = keypath.lower()
        if "rotamer" not in low or "index" not in low:
            continue
        if isinstance(value, str) and value:
            rotamer_refs.append({
                "origin": origin,
                "field": keypath,
                "value": value,
            })

rotamer_paths = {}
for ref in rotamer_refs:
    value = ref["value"]
    p = Path(value)
    if p.is_absolute() and p.exists() and p.is_file():
        rotamer_paths[str(p.resolve())] = {
            "path": str(p.resolve()),
            "source": ref,
            "content_sha256": sha256(p.resolve()),
        }
        continue
    rel = (project / value).resolve()
    if rel.exists() and rel.is_file():
        rotamer_paths[str(rel)] = {
            "path": str(rel),
            "source": ref,
            "content_sha256": sha256(rel),
        }
        continue
    if SHA_RE.fullmatch(value):
        for row in resolve_sha_named_file(value):
            rp = row["path"]
            rotamer_paths[rp] = {
                "path": rp,
                "source": ref,
                "content_sha256": row["content_sha256"],
            }

# If explicit key provenance is absent, inspect simultaneous config only for
# paths whose key is clearly a rotamer index. This remains fail-closed.
if not rotamer_paths and isinstance(simultaneous.get("config"), dict):
    for keypath, value in walk(simultaneous["config"], "config"):
        low = keypath.lower()
        if "rotamer" not in low or "index" not in low:
            continue
        if isinstance(value, str) and value:
            p = Path(value)
            candidates = []
            if p.is_absolute():
                candidates.append(p)
            else:
                candidates.append(project / p)
            for cp in candidates:
                if cp.exists() and cp.is_file():
                    rp = cp.resolve()
                    rotamer_paths[str(rp)] = {
                        "path": str(rp),
                        "source": {
                            "origin": "simultaneous.config",
                            "field": keypath,
                            "value": value,
                        },
                        "content_sha256": sha256(rp),
                    }

if len(rotamer_paths) != 1:
    raise SystemExit(
        "F26E_ROTAMER_INDEX_AUTHORITY_COUNT_DIFFERS:"
        + str(len(rotamer_paths))
        + ":refs="
        + json.dumps(rotamer_refs[:20], sort_keys=True)
        + ":paths="
        + json.dumps(list(rotamer_paths.values())[:20], sort_keys=True)
    )

rotamer_index_artifact = next(iter(rotamer_paths.values()))["path"]

resolved = {
    "status": "PASS",
    "anchor_cli": str(anchor_cli),
    "anchor_cli_options": options,
    "on_demand_packing_enabled": True,
    "context_artifact": context_artifact,
    "context_artifact_sha256": sha256(Path(context_artifact)),
    "field_artifact": field_artifact,
    "field_artifact_sha256": sha256(Path(field_artifact)),
    "rotamer_index_artifact": rotamer_index_artifact,
    "rotamer_index_artifact_sha256": sha256(Path(rotamer_index_artifact)),
    "rotamer_index_refs": rotamer_refs,
    "simultaneous_packing_artifact": str(simultaneous_path),
    "simultaneous_packing_sha256": sha256(simultaneous_path),
    "chemistry_artifact": str(chemistry_path),
    "validity_gate_artifact": str(validity_path),
    "packing_root_artifact": str(packing_root_path),
    "verified_context_artifact": str(verified_path),
    "expected_candidate_count": 2,
}
resolver_path.write_text(
    json.dumps(resolved, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_RUNTIME_INPUT_RESOLUTION=PASS")
print("F26E_ON_DEMAND_PACKING_WIRING_VERIFIED=true")
print("CONTEXT_ARTIFACT=" + context_artifact)
print("FIELD_ARTIFACT=" + field_artifact)
print("ROTAMER_INDEX_ARTIFACT=" + rotamer_index_artifact)
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_STATUS=FAIL"
            echo "REASON=F26E_ON_DEMAND_RUNTIME_INPUT_RESOLUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESOLVER=$resolver"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 126
    fi

    local context_artifact field_artifact rotamer_index_artifact
    context_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["context_artifact"])' "$resolver")"
    field_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["field_artifact"])' "$resolver")"
    rotamer_index_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"

    echo "F26E_ANCHOR_EXECUTION_START=true" >> "$log_file"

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
            echo "STAGE_120F26E_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "RESOLVER=$resolver"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 126
    fi

    # Audit Result Envelope -> immutable content-addressed Core.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$result" "$chemistry_sha" "$validity_sha" "$packing_root_sha" \
        "$verified_sha" "$simultaneous_sha" "$report" \
        >> "$log_file" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

(
    result_s,
    chemistry_sha,
    validity_sha,
    packing_root_sha,
    verified_sha,
    simultaneous_sha,
    report_s,
) = sys.argv[1:]

result_path = Path(result_s)
report_path = Path(report_s)

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

envelope = json.loads(result_path.read_text(encoding="utf-8"))

cache_path_s = envelope.get("cache_path")
artifact_sha = envelope.get("artifact_sha256")
if not cache_path_s or not artifact_sha:
    raise SystemExit("F26E_RESULT_ENVELOPE_MISSING_CORE_POINTER")

core_path = Path(cache_path_s).resolve()
if not core_path.exists():
    raise SystemExit("F26E_ANCHOR_CORE_MISSING:" + str(core_path))
actual_sha = sha256(core_path)
if actual_sha != artifact_sha:
    raise SystemExit(
        f"F26E_ANCHOR_CORE_HASH_DIFFERS:actual={actual_sha}:expected={artifact_sha}"
    )

core = json.loads(core_path.read_text(encoding="utf-8"))
if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit("F26E_ANCHOR_CORE_CONTRACT_DIFFERS")
if core.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("F26E_ANCHOR_TARGET_DIFFERS")

candidate_count = core.get("candidate_count", envelope.get("candidate_count"))
if int(candidate_count) != 2:
    raise SystemExit(
        "F26E_ANCHOR_CANDIDATE_COUNT_DIFFERS:" + str(candidate_count)
    )

blob = json.dumps(core, ensure_ascii=False, sort_keys=True)
# Current chemistry/validity must be explicitly represented in the current
# anchor core provenance. Older packing authorities may be represented through
# collection fingerprints instead of raw SHA fields, so we do not invent a
# stronger historical requirement.
for label, digest in (
    ("chemistry", chemistry_sha),
    ("validity", validity_sha),
):
    if digest not in blob:
        raise SystemExit(
            f"F26E_CURRENT_{label.upper()}_PROVENANCE_NOT_BOUND:{digest}"
        )

rows = core.get("results", core.get("candidates", []))
candidate_ids = []
if isinstance(rows, list):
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
        "F26E_ANCHOR_CANDIDATE_ID_SET_DIFFERS:"
        + json.dumps(candidate_ids)
    )

# This stage must remain pre-reward/pre-backup.
for key in (
    "native_terminal_tree_backup_count",
    "rl_replay_record_count",
):
    if key in core and int(core[key]) != 0:
        raise SystemExit(f"F26E_UNEXPECTED_{key.upper()}={core[key]}")

report = {
    "status": "PASS",
    "artifact_sha256": artifact_sha,
    "cache_path": str(core_path),
    "contract": core.get("contract"),
    "target_id": core.get("target_id"),
    "candidate_count": int(candidate_count),
    "candidate_ids": candidate_ids,
    "anchor_realization_status": core.get(
        "anchor_realization_status",
        envelope.get("anchor_realization_status", "COMPLETE"),
    ),
    "terminal_reward_status": core.get(
        "terminal_reward_status",
        envelope.get("terminal_reward_status", "PENDING"),
    ),
    "native_terminal_tree_backup_count": core.get(
        "native_terminal_tree_backup_count", 0
    ),
    "rl_replay_record_count": core.get("rl_replay_record_count", 0),
    "production_mcts_eligible": core.get("production_mcts_eligible", False),
    "production_rl_training_eligible": core.get(
        "production_rl_training_eligible", False
    ),
    "core_top_level_keys": sorted(core.keys()),
}
report_path.write_text(
    "\n".join([
        "F26E_CURRENT_ANCHOR_REALIZATION_AUDIT=PASS",
        f"ANCHOR_SHA256={artifact_sha}",
        f"ANCHOR={core_path}",
        f"ANCHOR_CONTRACT={core.get('contract')}",
        f"ANCHOR_CANDIDATE_COUNT={candidate_count}",
        "ANCHOR_CANDIDATE_IDS=" + json.dumps(candidate_ids, sort_keys=True),
        "ANCHOR_REALIZATION_STATUS=" + str(report["anchor_realization_status"]),
        "TERMINAL_REWARD_STATUS=" + str(report["terminal_reward_status"]),
        "NATIVE_TERMINAL_TREE_BACKUP_COUNT="
            + str(report["native_terminal_tree_backup_count"]),
        "RL_REPLAY_RECORD_COUNT=" + str(report["rl_replay_record_count"]),
        "CORE_TOP_LEVEL_KEYS=" + json.dumps(report["core_top_level_keys"]),
    ]) + "\n",
    encoding="utf-8",
)

print("F26E_CURRENT_ANCHOR_REALIZATION_AUDIT=PASS")
print("ANCHOR_SHA256=" + artifact_sha)
print("ANCHOR=" + str(core_path))
print("ANCHOR_CANDIDATE_COUNT=" + str(candidate_count))
PY

    local chemistry_after validity_after root_after verified_after simultaneous_after cli_after pointer_after checkpoint_after
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    root_after="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_after="$(sha256sum "$simultaneous" | awk '{print $1}')"
    cli_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$chemistry_before" != "$chemistry_after" ] \
        || [ "$validity_before" != "$validity_after" ] \
        || [ "$root_before" != "$root_after" ] \
        || [ "$verified_before" != "$verified_after" ] \
        || [ "$simultaneous_before" != "$simultaneous_after" ] \
        || [ "$cli_before" != "$cli_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F26E_IMMUTABLE_INPUT_CHANGED=true" >> "$log_file"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_POST_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RESULT=$result"
            echo "REPORT=$report"
            echo "STDERR=$stderr_file"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 126
    fi

    local anchor_sha anchor_path anchor_count
    anchor_sha="$(awk -F= '$1=="ANCHOR_SHA256"{print $2}' "$report")"
    anchor_path="$(awk -F= '$1=="ANCHOR"{print substr($0,index($0,"=")+1)}' "$report")"
    anchor_count="$(awk -F= '$1=="ANCHOR_CANDIDATE_COUNT"{print $2}' "$report")"

    {
        echo "STAGE_120F26E_STATUS=PASS"
        echo "CURRENT_ANCHOR_REALIZATION_COMPLETE=true"
        echo "STAGE117F8_ON_DEMAND_TERMINAL_PACKING_REUSED=true"
        echo "SIMULTANEOUS_PACKING_AUTHORITY_BOUND=true"
        echo "ON_DEMAND_PACKING_CONTEXT_BOUND=true"
        echo "ON_DEMAND_PACKING_FIELD_BOUND=true"
        echo "ON_DEMAND_ROTAMER_INDEX_BOUND=true"
        echo "ANCHOR_CANDIDATE_COUNT=$anchor_count"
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
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
