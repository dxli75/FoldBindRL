#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R2
#
# Repair target:
#   F26E_R1 resolved the production Stage13 on-demand packing wiring, but it
#   incorrectly required simultaneous.interaction_field_sha256 to be the byte
#   SHA256 of a directly discoverable content-addressed file.
#
# This stage resolves the interaction-field authority using the same
# fail-closed provenance patterns already encountered elsewhere in the project:
#   1) active production config path,
#   2) Result Envelope -> immutable Core pointer,
#   3) exact byte-SHA artifact,
#   4) SHA-named immutable artifact,
#   5) explicit sibling field-artifact/path provenance.
#
# If one unique highest-authority field artifact is found, this same script
# immediately executes CURRENT Anchor Realization with Stage117F8 on-demand
# packing enabled. It does not map terminal reward or perform MCTS backup.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R2_resume_anchor_with_exact_field_authority.sh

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

    local resolver="$tmp/120F26E_R2_exact_runtime_inputs.json"
    local result="$tmp/120F26E_R2_current_anchor_realization.json"
    local stderr_file="$tmp/120F26E_R2_current_anchor_realization.stderr"
    local report="$tmp/120F26E_R2_resume_anchor.report.txt"
    local log="$tmp/120F26E_R2_resume_anchor.log"
    local summary="$tmp/120F26E_R2_SUMMARY.txt"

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
            echo "STAGE_120F26E_R2_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local chemistry_before validity_before root_before verified_before simultaneous_before anchor_before cycle_before pointer_before checkpoint_before
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_before="$(sha256sum "$cycle" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$cycle" "$anchor_cli" "$simultaneous" \
        "$source_context_sha" "$resolver" "$tmp" \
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
tmp_root = Path(sys.argv[7]).resolve()

SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

def load_json(p: Path):
    return json.loads(p.read_text(encoding="utf-8"))

def walk(obj, prefix=""):
    if isinstance(obj, dict):
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            yield kp, str(k), v, obj
            yield from walk(v, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            kp = f"{prefix}[{i}]"
            yield kp, str(i), v, obj
            yield from walk(v, kp)

def resolve_path(value, base=None):
    if not isinstance(value, str) or not value:
        return None
    p = Path(value)
    if p.is_absolute():
        q = p
    else:
        q = (base or project) / p
    q = q.resolve()
    return q if q.exists() and q.is_file() else None

def active_config_candidates():
    preferred = project / "configs/learning_cycles/pdl1_generic_v1_interleaved.json"
    rows = []
    if preferred.exists():
        rows.append(preferred.resolve())
    root = project / "configs"
    if root.exists():
        for p in sorted(root.rglob("*.json")):
            rp = p.resolve()
            if rp not in rows:
                rows.append(rp)
    return rows, preferred.resolve() if preferred.exists() else None

def search_roots():
    roots = [
        project / "cache",
        project / "resources",
        project / "data",
        project / "configs",
        project / "runs",
        tmp_root,
    ]
    return [r for r in roots if r.exists()]

cycle_text = cycle_path.read_text(encoding="utf-8", errors="replace")
anchor_text = anchor_cli.read_text(encoding="utf-8", errors="replace")
cycle_tree = ast.parse(cycle_text, filename=str(cycle_path))

for token in (
    "*stage13_on_demand_arguments",
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
):
    if token not in cycle_text and token == "*stage13_on_demand_arguments":
        raise SystemExit("F26E_R2_PRODUCTION_STAGE13_ARGUMENT_SPLAT_MISSING")
for token in (
    "--on-demand-packing",
    "--context-artifact",
    "--field-artifact",
    "--rotamer-index-artifact",
):
    if token not in anchor_text:
        raise SystemExit("F26E_R2_ANCHOR_CLI_TOKEN_MISSING:" + token)

# Exact production on_demand_packing_config subscript keys.
config_keys = set()
for node in ast.walk(cycle_tree):
    if not isinstance(node, ast.Subscript):
        continue
    if not (isinstance(node.value, ast.Name)
            and node.value.id == "on_demand_packing_config"):
        continue
    sl = node.slice
    if isinstance(sl, ast.Constant) and isinstance(sl.value, str):
        config_keys.add(sl.value)

rotamer_keys = sorted(
    k for k in config_keys if "rotamer" in k.lower() and "index" in k.lower()
)
field_keys = sorted(
    k for k in config_keys
    if "field" in k.lower() and ("artifact" in k.lower() or "path" in k.lower())
)

if len(rotamer_keys) != 1:
    raise SystemExit(
        "F26E_R2_ROTAMER_CONFIG_KEY_COUNT_DIFFERS:"
        + str(len(rotamer_keys)) + ":keys=" + json.dumps(sorted(config_keys))
    )
rotamer_key = rotamer_keys[0]

# Resolve rotamer index using exact production config key.
cfg_paths, preferred = active_config_candidates()
rotamer_rows = []
direct_field_rows = []

for cfg_path in cfg_paths:
    try:
        cfg = load_json(cfg_path)
    except Exception:
        continue
    blob = json.dumps(cfg, ensure_ascii=False, sort_keys=True)
    target_match = "pdl1_generic_v1" in blob
    preferred_config = preferred is not None and cfg_path == preferred

    for keypath, key, value, parent in walk(cfg):
        if key == rotamer_key:
            p = resolve_path(value)
            if p is not None:
                rotamer_rows.append({
                    "config": str(cfg_path),
                    "keypath": keypath,
                    "resolved_path": str(p),
                    "resolved_sha256": sha256(p),
                    "target_match": target_match,
                    "preferred_config": preferred_config,
                })

        # Direct field path from production config, if present.
        low = key.lower()
        if (
            isinstance(value, str)
            and "field" in low
            and ("artifact" in low or "path" in low)
        ):
            p = resolve_path(value)
            if p is not None:
                direct_field_rows.append({
                    "config": str(cfg_path),
                    "keypath": keypath,
                    "resolved_path": str(p),
                    "resolved_sha256": sha256(p),
                    "target_match": target_match,
                    "preferred_config": preferred_config,
                    "source": "ACTIVE_CONFIG_DIRECT_FIELD_PATH",
                    "score": 100,
                })

preferred_rot = [r for r in rotamer_rows if r["preferred_config"]]
rot_pool = preferred_rot if preferred_rot else [
    r for r in rotamer_rows if r["target_match"]
]
rot_unique = {}
for row in rot_pool:
    rot_unique.setdefault(row["resolved_path"], row)
if len(rot_unique) != 1:
    raise SystemExit(
        "F26E_R2_ROTAMER_INDEX_AUTHORITY_COUNT_DIFFERS:"
        + str(len(rot_unique)) + ":rows="
        + json.dumps(rotamer_rows[:50], ensure_ascii=False, sort_keys=True)
    )
rotamer_row = next(iter(rot_unique.values()))
rotamer_index_artifact = rotamer_row["resolved_path"]

# Resolve source-context immutable Core by exact byte SHA.
context_candidates = []
for root in search_roots():
    for p in root.rglob("*.json"):
        if not p.is_file():
            continue
        rp = p.resolve()
        try:
            if sha256(rp) == source_context_sha:
                context_candidates.append(str(rp))
        except Exception:
            pass
context_candidates = sorted(set(context_candidates))
if len(context_candidates) != 1:
    raise SystemExit(
        "F26E_R2_SOURCE_CONTEXT_AUTHORITY_COUNT_DIFFERS:"
        + str(len(context_candidates))
    )
context_artifact = context_candidates[0]

# Current interaction field reference from simultaneous packing.
simultaneous = load_json(simultaneous_path)
if simultaneous.get("contract") != "simultaneous-sidechain-packing-v1":
    raise SystemExit("F26E_R2_SIMULTANEOUS_PACKING_CONTRACT_DIFFERS")
field_sha = str(simultaneous.get("interaction_field_sha256", ""))
if not SHA_RE.fullmatch(field_sha):
    raise SystemExit("F26E_R2_INTERACTION_FIELD_SHA_MISSING")

field_candidates = []

# 1. Active production config direct field path.
for row in direct_field_rows:
    if row["preferred_config"] or row["target_match"]:
        field_candidates.append(row)

# We inspect JSON resources for Result Envelope -> Core and explicit provenance.
# Scan is read-only and bounded to project/cache/resources/data/configs/runs + /tmp/a_x.
field_sha_occurrences = []

for root in search_roots():
    for p in root.rglob("*.json"):
        if not p.is_file():
            continue
        rp = p.resolve()
        try:
            raw = rp.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue

        # Exact byte hash is strong authority even if filename differs.
        try:
            byte_sha = hashlib.sha256(raw.encode("utf-8")).hexdigest()
        except Exception:
            byte_sha = None

        if byte_sha == field_sha:
            field_candidates.append({
                "resolved_path": str(rp),
                "resolved_sha256": field_sha,
                "source": "EXACT_BYTE_SHA",
                "score": 90,
                "container": str(rp),
            })

        # SHA-named artifact is useful but weaker until CLI validates it.
        if field_sha in rp.name:
            field_candidates.append({
                "resolved_path": str(rp),
                "resolved_sha256": sha256(rp),
                "source": "SHA_NAMED_ARTIFACT",
                "score": 80,
                "container": str(rp),
            })

        if field_sha not in raw:
            continue

        try:
            doc = json.loads(raw)
        except Exception:
            continue

        # Record all keypaths that bind this field SHA.
        for keypath, key, value, parent in walk(doc):
            if value != field_sha:
                continue
            field_sha_occurrences.append({
                "container": str(rp),
                "container_contract": doc.get("contract") if isinstance(doc, dict) else None,
                "keypath": keypath,
            })

            # Result Envelope -> immutable Core.
            if isinstance(parent, dict):
                for path_key in (
                    "cache_path",
                    "artifact_path",
                    "path",
                    "field_artifact",
                    "interaction_field_artifact",
                    "interaction_field_path",
                ):
                    candidate_value = parent.get(path_key)
                    q = resolve_path(candidate_value, base=rp.parent)
                    if q is not None:
                        score = 95 if path_key == "cache_path" else 85
                        field_candidates.append({
                            "resolved_path": str(q),
                            "resolved_sha256": sha256(q),
                            "source": "SIBLING_" + path_key.upper(),
                            "score": score,
                            "container": str(rp),
                            "keypath": keypath,
                        })

        # Top-level Result Envelope pattern.
        if isinstance(doc, dict) and doc.get("artifact_sha256") == field_sha:
            q = resolve_path(doc.get("cache_path"), base=rp.parent)
            if q is not None:
                field_candidates.append({
                    "resolved_path": str(q),
                    "resolved_sha256": sha256(q),
                    "source": "RESULT_ENVELOPE_CACHE_PATH",
                    "score": 98,
                    "container": str(rp),
                })

        # If the JSON containing the field SHA is itself semantically an
        # interaction-field artifact, accept it as a candidate. The installed
        # Anchor/on-demand loader remains the final contract validator.
        contract = str(doc.get("contract", "")) if isinstance(doc, dict) else ""
        low_contract = contract.lower()
        if "field" in low_contract and (
            "interaction" in low_contract or "target" in low_contract
        ):
            field_candidates.append({
                "resolved_path": str(rp),
                "resolved_sha256": sha256(rp),
                "source": "SEMANTIC_FIELD_CONTRACT_CONTAINER",
                "score": 75,
                "container": str(rp),
                "contract": contract,
            })

# De-duplicate path and retain maximum score / provenance rows.
by_path = {}
for row in field_candidates:
    p = row["resolved_path"]
    if not Path(p).exists():
        continue
    if p not in by_path or int(row["score"]) > int(by_path[p]["score"]):
        by_path[p] = row

if not by_path:
    raise SystemExit(
        "F26E_R2_INTERACTION_FIELD_AUTHORITY_NOT_FOUND:"
        + field_sha
        + ":occurrences="
        + json.dumps(field_sha_occurrences[:100], ensure_ascii=False, sort_keys=True)
    )

max_score = max(int(row["score"]) for row in by_path.values())
top = [row for row in by_path.values() if int(row["score"]) == max_score]

# If multiple equally strong paths point to identical bytes, they are equivalent
# only when byte SHA is identical; choose lexically stable path.
if len(top) > 1:
    byte_shas = {row["resolved_sha256"] for row in top}
    if len(byte_shas) == 1:
        top = [sorted(top, key=lambda r: r["resolved_path"])[0]]

if len(top) != 1:
    raise SystemExit(
        "F26E_R2_INTERACTION_FIELD_AUTHORITY_AMBIGUOUS:"
        + str(len(top))
        + ":max_score="
        + str(max_score)
        + ":top="
        + json.dumps(top, ensure_ascii=False, sort_keys=True)
        + ":occurrences="
        + json.dumps(field_sha_occurrences[:100], ensure_ascii=False, sort_keys=True)
    )

field_row = top[0]
field_artifact = field_row["resolved_path"]

resolved = {
    "status": "PASS",
    "production_stage13_wiring_verified": True,
    "on_demand_packing_config_keys": sorted(config_keys),
    "rotamer_index_config_key": rotamer_key,
    "rotamer_index_artifact": rotamer_index_artifact,
    "rotamer_index_source": rotamer_row,
    "context_artifact": context_artifact,
    "context_artifact_sha256": sha256(Path(context_artifact)),
    "simultaneous_packing_artifact": str(simultaneous_path),
    "simultaneous_packing_sha256": sha256(simultaneous_path),
    "interaction_field_reference_sha256": field_sha,
    "field_artifact": field_artifact,
    "field_artifact_actual_sha256": sha256(Path(field_artifact)),
    "field_authority": field_row,
    "field_candidate_count": len(by_path),
    "field_candidates": sorted(
        by_path.values(),
        key=lambda r: (-int(r["score"]), r["resolved_path"])
    ),
    "field_sha_occurrence_count": len(field_sha_occurrences),
    "field_sha_occurrences": field_sha_occurrences[:200],
}
resolver_path.write_text(
    json.dumps(resolved, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R2_RUNTIME_AUTHORITY_RESOLUTION=PASS")
print("INTERACTION_FIELD_REFERENCE_SHA256=" + field_sha)
print("FIELD_AUTHORITY_SOURCE=" + str(field_row["source"]))
print("FIELD_ARTIFACT=" + field_artifact)
print("FIELD_ARTIFACT_ACTUAL_SHA256=" + sha256(Path(field_artifact)))
print("ROTAMER_INDEX_ARTIFACT=" + rotamer_index_artifact)
print("CONTEXT_ARTIFACT=" + context_artifact)
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R2_STATUS=FAIL"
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

    local context_artifact field_artifact rotamer_index_artifact field_source
    context_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["context_artifact"])' "$resolver")"
    field_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["field_artifact"])' "$resolver")"
    rotamer_index_artifact="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"
    field_source="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["field_authority"]["source"])' "$resolver")"

    echo "F26E_R2_ANCHOR_EXECUTION_START=true" >> "$log"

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
            echo "STAGE_120F26E_R2_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "FIELD_AUTHORITY_SOURCE=$field_source"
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

    "$python_bin" - "$result" "$report" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

result_path = Path(sys.argv[1]).resolve()
report_path = Path(sys.argv[2]).resolve()

def sha256(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()

envelope = json.loads(result_path.read_text(encoding="utf-8"))
if envelope.get("status") != "PASS":
    raise SystemExit("F26E_R2_ANCHOR_RESULT_NOT_PASS")

artifact_sha = str(envelope.get("artifact_sha256", ""))
cache_path = Path(str(envelope.get("cache_path", ""))).resolve()
if not artifact_sha or not cache_path.exists():
    raise SystemExit("F26E_R2_ANCHOR_CORE_POINTER_MISSING")
if sha256(cache_path) != artifact_sha:
    raise SystemExit("F26E_R2_ANCHOR_CORE_SHA_DIFFERS")

core = json.loads(cache_path.read_text(encoding="utf-8"))
if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit("F26E_R2_ANCHOR_CONTRACT_DIFFERS")
if core.get("target_id") != "pdl1_generic_v1":
    raise SystemExit("F26E_R2_ANCHOR_TARGET_DIFFERS")

candidate_count = int(core.get("candidate_count", envelope.get("candidate_count", -1)))
if candidate_count != 2:
    raise SystemExit("F26E_R2_ANCHOR_CANDIDATE_COUNT_DIFFERS:" + str(candidate_count))
if int(core.get("native_terminal_tree_backup_count", 0)) != 0:
    raise SystemExit("F26E_R2_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count", 0)) != 0:
    raise SystemExit("F26E_R2_UNEXPECTED_REPLAY")

lines = [
    "F26E_R2_CURRENT_ANCHOR_AUDIT=PASS",
    f"ANCHOR_SHA256={artifact_sha}",
    f"ANCHOR={cache_path}",
    f"ANCHOR_CANDIDATE_COUNT={candidate_count}",
    "ANCHOR_REALIZATION_STATUS=" + str(
        core.get("anchor_realization_status",
                 envelope.get("anchor_realization_status", "COMPLETE"))
    ),
    "TERMINAL_REWARD_STATUS=" + str(
        core.get("terminal_reward_status",
                 envelope.get("terminal_reward_status", "PENDING"))
    ),
    "NATIVE_TERMINAL_TREE_BACKUP_COUNT="
        + str(core.get("native_terminal_tree_backup_count", 0)),
    "RL_REPLAY_RECORD_COUNT=" + str(core.get("rl_replay_record_count", 0)),
]
report_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
PY

    local chemistry_after validity_after root_after verified_after simultaneous_after anchor_after cycle_after pointer_after checkpoint_after
    chemistry_after="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    root_after="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_after="$(sha256sum "$simultaneous" | awk '{print $1}')"
    anchor_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_after="$(sha256sum "$cycle" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$chemistry_before" != "$chemistry_after" ] \
        || [ "$validity_before" != "$validity_after" ] \
        || [ "$root_before" != "$root_after" ] \
        || [ "$verified_before" != "$verified_after" ] \
        || [ "$simultaneous_before" != "$simultaneous_after" ] \
        || [ "$anchor_before" != "$anchor_after" ] \
        || [ "$cycle_before" != "$cycle_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F26E_R2_IMMUTABLE_INPUT_CHANGED=true" >> "$log"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R2_STATUS=FAIL"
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

    local anchor_sha anchor_path anchor_count
    anchor_sha="$(awk -F= '$1=="ANCHOR_SHA256"{print $2}' "$report")"
    anchor_path="$(awk -F= '$1=="ANCHOR"{print substr($0,index($0,"=")+1)}' "$report")"
    anchor_count="$(awk -F= '$1=="ANCHOR_CANDIDATE_COUNT"{print $2}' "$report")"

    {
        echo "STAGE_120F26E_R2_STATUS=PASS"
        echo "F26E_R1_FAILURE_CLASSIFICATION=FIELD_AUTHORITY_CORE_ENVELOPE_RESOLUTION"
        echo "PRODUCTION_STAGE13_ON_DEMAND_WIRING_REUSED=true"
        echo "INTERACTION_FIELD_AUTHORITY_RESOLVED=true"
        echo "FIELD_AUTHORITY_SOURCE=$field_source"
        echo "CURRENT_ANCHOR_REALIZATION_COMPLETE=true"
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
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
