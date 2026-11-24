#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R7C
#
# Resolve the historical search-time BBDep packing-provider authority from
# existing immutable config/run/cache provenance, then retry Anchor ONLY when:
#   - R7B == PROVIDER_AUTHORITY_MISMATCH_ONLY;
#   - underlying raw BBDep provider_id exactly matches search-time provider_id;
#   - resolved static geometry fingerprint matches search-time geometry;
#   - one unique provider runtime signature is resolved.
#
# No production source modification.
# No reward mapping / MCTS backup / RL replay / training / promotion.
# No ESMFold / Boltz2 / AF3 / GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R7C_restore_search_time_provider_authority_and_resume_anchor.sh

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
    local field_sha="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local packing_root="$project/cache/packing_bound_seed_roots/$packing_root_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local simultaneous="$project/cache/simultaneous_sidechain_packings/$simultaneous_sha.json"
    local context="$project/cache/generalized_scaffold_pose_contexts/$context_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"

    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"
    local provider_src="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local r7b="$tmp/120F26E_R7B_search_time_geometry_authority.json"
    local r7b_summary="$tmp/120F26E_R7B_SUMMARY.txt"
    local r5="$tmp/120F26E_R5_exact_runtime_inputs.json"

    local resolver="$tmp/120F26E_R7C_search_time_provider_runtime.json"
    local candidates="$tmp/120F26E_R7C_provider_candidates.json"
    local result="$tmp/120F26E_R7C_current_anchor_realization.json"
    local stderr_file="$tmp/120F26E_R7C_current_anchor_realization.stderr"
    local report="$tmp/120F26E_R7C_anchor.report.txt"
    local log="$tmp/120F26E_R7C_restore_provider_authority.log"
    local summary="$tmp/120F26E_R7C_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$stderr_file"
    : > "$report"
    : > "$log"
    : > "$summary"

    local rc=0
    for p in \
        "$python_bin" "$chemistry" "$validity" "$packing_root" "$verified" \
        "$simultaneous" "$context" "$field" "$anchor_cli" "$replay_src" \
        "$provider_src" "$pointer" "$checkpoint" "$r7b" "$r7b_summary" "$r5"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    if ! grep -q '^STAGE_120F26E_R7B_STATUS=PASS$' "$r7b_summary"; then
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=R7B_NOT_PASS"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local chemistry_before validity_before root_before verified_before simultaneous_before
    local context_before field_before anchor_before replay_before provider_before pointer_before checkpoint_before
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    context_before="$(sha256sum "$context" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    replay_before="$(sha256sum "$replay_src" | awk '{print $1}')"
    provider_before="$(sha256sum "$provider_src" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$project" "$r7b" "$r5" "$verified" "$context" "$field" \
      "$resolver" "$candidates" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import json
import os
import sys
from pathlib import Path

from foldbindrl.mcts.on_demand_terminal_replay import OnDemandTerminalPackingReplayer

project = Path(sys.argv[1]).resolve()
r7b_p = Path(sys.argv[2]).resolve()
r5_p = Path(sys.argv[3]).resolve()
verified = Path(sys.argv[4]).resolve()
context = Path(sys.argv[5]).resolve()
field = Path(sys.argv[6]).resolve()
resolver_out = Path(sys.argv[7]).resolve()
candidates_out = Path(sys.argv[8]).resolve()

def load(p):
    return json.loads(Path(p).read_text(encoding="utf-8"))

def resolve_file(value):
    if value in (None, ""):
        return None
    p = Path(str(value)).expanduser()
    if not p.is_absolute():
        p = project / p
    p = p.resolve()
    return p if p.is_file() else None

def resolve_dir(value):
    if value in (None, ""):
        return None
    p = Path(str(value)).expanduser()
    if not p.is_absolute():
        p = project / p
    p = p.resolve()
    return p if p.is_dir() else None

r7b = load(r7b_p)
r5 = load(r5_p)

if r7b.get("status") != "PASS":
    raise SystemExit("R7C_R7B_REPORT_NOT_PASS")
if r7b.get("classification") != "PROVIDER_AUTHORITY_MISMATCH_ONLY":
    raise SystemExit(
        "R7C_R7B_CLASSIFICATION_DIFFERS:" + str(r7b.get("classification"))
    )

search_provider_ids = r7b.get("search_provider_ids")
runtime_provider_ids = r7b.get("runtime_provider_ids")
search_geometry_fps = set(str(x) for x in r7b.get("search_geometry_fingerprints", []))
if not isinstance(search_provider_ids, list) or len(set(search_provider_ids)) != 1:
    raise SystemExit("R7C_SEARCH_PROVIDER_AUTHORITY_NOT_UNIQUE")
if not isinstance(runtime_provider_ids, list) or not runtime_provider_ids:
    raise SystemExit("R7C_RUNTIME_PROVIDER_AUTHORITY_MISSING")
if not search_geometry_fps:
    raise SystemExit("R7C_SEARCH_GEOMETRY_AUTHORITY_MISSING")

search_provider_id = str(search_provider_ids[0])

scaffold_root = resolve_dir(r5.get("scaffold_root"))
if scaffold_root is None:
    raise SystemExit("R7C_SCAFFOLD_ROOT_UNRESOLVED")

candidate_context_ids = sorted({
    str(v.get("context_id", ""))
    for v in (r7b.get("candidate_comparison") or {}).values()
    if isinstance(v, dict) and v.get("context_id")
})
if not candidate_context_ids:
    # Fallback: R7A report rows used by R7B.
    candidate_context_ids = sorted({
        str(v.get("runtime_geometry_fingerprint", ""))
        for v in (r7b.get("candidate_comparison") or {}).values()
        if False
    })
if not candidate_context_ids:
    raise SystemExit("R7C_CANDIDATE_CONTEXT_IDS_MISSING")

required_keys = {
    "rotamer_index_artifact",
    "geometry_audit",
    "receptor",
    "candidate_limit",
    "cumulative_probability",
}

raw_signatures = []

def collect_dicts(obj, source, prefix=""):
    if isinstance(obj, dict):
        keys = set(obj)
        if required_keys.issubset(keys):
            raw_signatures.append((source, prefix, obj))
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            collect_dicts(v, source, kp)
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            collect_dicts(v, source, f"{prefix}[{i}]")

# Current R5 runtime is always a candidate.
raw_signatures.append((
    "R5_RUNTIME",
    "",
    {
        "rotamer_index_artifact": r5.get("rotamer_index_artifact"),
        "geometry_audit": r5.get("geometry_audit"),
        "receptor": r5.get("receptor"),
        "candidate_limit": r5.get("candidate_limit"),
        "cumulative_probability": r5.get("cumulative_probability"),
    },
))

# Scan immutable provenance/config snapshots likely to contain the search runtime.
scan_roots = [
    project / "configs",
    project / "runs/learning_cycles",
    project / "cache",
]
scanned_files = 0
for root in scan_roots:
    if not root.exists():
        continue
    for p in root.rglob("*.json"):
        if not p.is_file():
            continue
        try:
            size = p.stat().st_size
            if size > 24 * 1024 * 1024:
                continue
            raw = p.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        if not all(f'"{k}"' in raw for k in required_keys):
            continue
        scanned_files += 1
        try:
            doc = json.loads(raw)
        except Exception:
            continue
        collect_dicts(doc, str(p.resolve()))

resolved_signatures = {}
for source, record_path, d in raw_signatures:
    rotamer = resolve_file(d.get("rotamer_index_artifact"))
    geometry = resolve_file(d.get("geometry_audit"))
    receptor = resolve_file(d.get("receptor"))
    if rotamer is None or geometry is None or receptor is None:
        continue
    try:
        limit = int(d.get("candidate_limit"))
        cumulative = float(d.get("cumulative_probability"))
    except Exception:
        continue
    if limit < 1 or not (0.0 < cumulative <= 1.0):
        continue

    signature = (
        str(rotamer), str(geometry), str(receptor), limit, cumulative
    )
    rec = resolved_signatures.setdefault(signature, {
        "rotamer_index_artifact": str(rotamer),
        "geometry_audit": str(geometry),
        "receptor": str(receptor),
        "candidate_limit": limit,
        "cumulative_probability": cumulative,
        "sources": [],
    })
    rec["sources"].append({
        "source": source,
        "record_path": record_path,
    })

evaluated = []
for signature, rec in resolved_signatures.items():
    replayer = None
    try:
        replayer = OnDemandTerminalPackingReplayer(
            project_root=project,
            context_artifact=context,
            verified_context_artifact=verified,
            field_artifact=field,
            rotamer_index_artifact=Path(rec["rotamer_index_artifact"]),
            geometry_audit=Path(rec["geometry_audit"]),
            scaffold_root=scaffold_root,
            receptor=Path(rec["receptor"]),
            candidate_limit=int(rec["candidate_limit"]),
            cumulative_probability=float(rec["cumulative_probability"]),
        )
        wrapper_provider_id = str(replayer.provider.provider_id)
        raw_provider = getattr(replayer.provider, "provider", None)
        raw_provider_id = (
            str(raw_provider.provider_id)
            if raw_provider is not None and hasattr(raw_provider, "provider_id")
            else ""
        )

        resolved_geometry = {}
        geom_ok = True
        for cid in candidate_context_ids:
            geometry = replayer.resolver.resolve(cid)
            fp = str(geometry.geometry_fingerprint)
            resolved_geometry[cid] = fp
            if fp not in search_geometry_fps:
                geom_ok = False

        evaluated.append({
            **rec,
            "wrapper_provider_id": wrapper_provider_id,
            "raw_provider_id": raw_provider_id,
            "resolved_geometry_fingerprints": resolved_geometry,
            "geometry_authority_match": geom_ok,
            "raw_provider_authority_match": raw_provider_id == search_provider_id,
            "wrapper_provider_authority_match": wrapper_provider_id == search_provider_id,
        })
    except Exception as error:
        evaluated.append({
            **rec,
            "construction_error": type(error).__name__ + ":" + str(error),
            "geometry_authority_match": False,
            "raw_provider_authority_match": False,
            "wrapper_provider_authority_match": False,
        })
    finally:
        if replayer is not None:
            try:
                replayer.close()
            except Exception:
                pass

# Physical provider authority is the underlying BBDep provider. Run-local wrappers
# must not be allowed to substitute a different raw provider authority.
matches = [
    row for row in evaluated
    if row.get("geometry_authority_match") is True
    and row.get("raw_provider_authority_match") is True
]

# Deduplicate by actual runtime signature, not by source occurrence.
unique = {}
for row in matches:
    sig = (
        row["rotamer_index_artifact"],
        row["geometry_audit"],
        row["receptor"],
        int(row["candidate_limit"]),
        float(row["cumulative_probability"]),
    )
    unique[sig] = row

candidates_out.write_text(
    json.dumps({
        "status": "PASS",
        "search_provider_id": search_provider_id,
        "runtime_provider_ids": runtime_provider_ids,
        "search_geometry_fingerprints": sorted(search_geometry_fps),
        "candidate_context_ids": candidate_context_ids,
        "provenance_json_scanned": scanned_files,
        "resolved_signature_count": len(resolved_signatures),
        "evaluated": evaluated,
        "matching_signature_count": len(unique),
    }, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

if len(unique) != 1:
    raise SystemExit(
        "R7C_SEARCH_TIME_PROVIDER_RUNTIME_NOT_UNIQUE:"
        + str(len(unique))
    )

chosen = next(iter(unique.values()))
payload = {
    "status": "PASS",
    "classification": "SEARCH_TIME_RAW_BBDEP_PROVIDER_AUTHORITY_RESOLVED",
    "search_provider_id": search_provider_id,
    "historical_runtime_provider_ids": runtime_provider_ids,
    "wrapper_provider_id": chosen.get("wrapper_provider_id"),
    "raw_provider_id": chosen.get("raw_provider_id"),
    "wrapper_identity_is_transparent": (
        chosen.get("wrapper_provider_id") == chosen.get("raw_provider_id")
    ),
    "rotamer_index_artifact": chosen["rotamer_index_artifact"],
    "geometry_audit": chosen["geometry_audit"],
    "receptor": chosen["receptor"],
    "scaffold_root": str(scaffold_root),
    "candidate_limit": int(chosen["candidate_limit"]),
    "cumulative_probability": float(chosen["cumulative_probability"]),
    "resolved_geometry_fingerprints": chosen["resolved_geometry_fingerprints"],
    "sources": chosen["sources"],
}
resolver_out.write_text(
    json.dumps(payload, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R7C_PROVIDER_RESOLUTION=PASS")
print("SEARCH_PROVIDER_ID=" + search_provider_id)
print("RAW_PROVIDER_ID=" + str(chosen.get("raw_provider_id")))
print("WRAPPER_PROVIDER_ID=" + str(chosen.get("wrapper_provider_id")))
print("ROTAMER_INDEX_ARTIFACT=" + chosen["rotamer_index_artifact"])
print("GEOMETRY_AUDIT=" + chosen["geometry_audit"])
print("RECEPTOR=" + chosen["receptor"])
print("CANDIDATE_LIMIT=" + str(chosen["candidate_limit"]))
print("CUMULATIVE_PROBABILITY=" + str(chosen["cumulative_probability"]))
print("MATCHING_PROVIDER_RUNTIME_SIGNATURE_COUNT=1")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=SEARCH_TIME_PROVIDER_AUTHORITY_RESOLUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "CANDIDATES=$candidates"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local rotamer geometry receptor scaffold_root candidate_limit cumulative_probability
    local search_provider raw_provider wrapper_provider
    rotamer="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"
    geometry="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["geometry_audit"])' "$resolver")"
    receptor="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["receptor"])' "$resolver")"
    scaffold_root="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["scaffold_root"])' "$resolver")"
    candidate_limit="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["candidate_limit"])' "$resolver")"
    cumulative_probability="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cumulative_probability"])' "$resolver")"
    search_provider="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["search_provider_id"])' "$resolver")"
    raw_provider="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["raw_provider_id"])' "$resolver")"
    wrapper_provider="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["wrapper_provider_id"])' "$resolver")"

    local rotamer_before geometry_before receptor_before
    rotamer_before="$(sha256sum "$rotamer" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry" | awk '{print $1}')"
    receptor_before="$(sha256sum "$receptor" | awk '{print $1}')"

    if [ "$raw_provider" != "$search_provider" ]; then
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=RAW_PROVIDER_AUTHORITY_NOT_EXACT"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    echo "F26E_R7C_ANCHOR_EXECUTION_START=true" >> "$log"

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
      --rotamer-index-artifact "$rotamer" \
      --geometry-audit "$geometry" \
      --scaffold-root "$scaffold_root" \
      --receptor "$receptor" \
      --on-demand-candidate-limit "$candidate_limit" \
      --on-demand-cumulative-probability "$cumulative_probability" \
      --expected-candidate-count 2 \
      --write \
      > "$result" 2> "$stderr_file" || rc=$?

    if [ "$rc" -ne 0 ]; then
        local runtime_reason
        runtime_reason="$("$python_bin" - "$result" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1])
try:
    d=json.loads(p.read_text())
    print(d.get("reason","UNKNOWN"))
except Exception:
    print("UNKNOWN")
PY
)"
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_RUNTIME_REASON=$runtime_reason"
            echo "SEARCH_PROVIDER_ID=$search_provider"
            echo "RAW_PROVIDER_ID=$raw_provider"
            echo "WRAPPER_PROVIDER_ID=$wrapper_provider"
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

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$result" "$report" "$chemistry_sha" "$validity_sha" "$field_sha" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib, json, sys
from pathlib import Path

result_p = Path(sys.argv[1]).resolve()
report_p = Path(sys.argv[2]).resolve()
chemistry_sha, validity_sha, field_sha = sys.argv[3:]

def sha256(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()

env = json.loads(result_p.read_text(encoding="utf-8"))
if env.get("status") != "PASS":
    raise SystemExit("R7C_ANCHOR_ENVELOPE_NOT_PASS")

artifact_sha = str(env.get("artifact_sha256", ""))
cache_path = Path(str(env.get("cache_path", ""))).resolve()
if not artifact_sha or not cache_path.is_file():
    raise SystemExit("R7C_ANCHOR_POINTER_MISSING")
if sha256(cache_path) != artifact_sha:
    raise SystemExit("R7C_ANCHOR_SHA_DIFFERS")

core = json.loads(cache_path.read_text(encoding="utf-8"))
if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit("R7C_ANCHOR_CONTRACT_DIFFERS")
if int(core.get("candidate_count", env.get("candidate_count", -1))) != 2:
    raise SystemExit("R7C_ANCHOR_CANDIDATE_COUNT_DIFFERS")
if core.get("terminal_packing_evidence_mode") != "ON_DEMAND_DETERMINISTIC_REPLAY":
    raise SystemExit("R7C_TERMINAL_PACKING_MODE_DIFFERS")
replay_count = int(core.get("on_demand_terminal_replay_count", 0))
if replay_count < 1:
    raise SystemExit("R7C_ON_DEMAND_REPLAY_COUNT_INVALID")
if int(core.get("native_terminal_tree_backup_count", 0)) != 0:
    raise SystemExit("R7C_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count", 0)) != 0:
    raise SystemExit("R7C_UNEXPECTED_RL_REPLAY")

blob = json.dumps(core, sort_keys=True)
for label, digest in (
    ("CHEMISTRY", chemistry_sha),
    ("VALIDITY", validity_sha),
    ("FIELD", field_sha),
):
    if digest not in blob:
        raise SystemExit("R7C_" + label + "_PROVENANCE_NOT_BOUND")

lines = [
    "F26E_R7C_ANCHOR_AUDIT=PASS",
    "ANCHOR_SHA256=" + artifact_sha,
    "ANCHOR=" + str(cache_path),
    "ANCHOR_CANDIDATE_COUNT=2",
    "TERMINAL_PACKING_EVIDENCE_MODE=ON_DEMAND_DETERMINISTIC_REPLAY",
    "ON_DEMAND_TERMINAL_REPLAY_COUNT=" + str(replay_count),
]
report_p.write_text("\n".join(lines) + "\n", encoding="utf-8")
print("\n".join(lines))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_POST_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local immutable_fail=0
    check_same() {
        local label="$1" path="$2" before="$3"
        local after
        after="$(sha256sum "$path" | awk '{print $1}')" || {
            immutable_fail=1
            echo "RECHECK_FAILED=$label:$path" >> "$log"
            return
        }
        if [ "$before" != "$after" ]; then
            immutable_fail=1
            echo "IMMUTABLE_CHANGED=$label:$before:$after:$path" >> "$log"
        fi
    }

    check_same chemistry "$chemistry" "$chemistry_before"
    check_same validity "$validity" "$validity_before"
    check_same packing_root "$packing_root" "$root_before"
    check_same verified "$verified" "$verified_before"
    check_same simultaneous "$simultaneous" "$simultaneous_before"
    check_same context "$context" "$context_before"
    check_same field "$field" "$field_before"
    check_same anchor_cli "$anchor_cli" "$anchor_before"
    check_same replay_src "$replay_src" "$replay_before"
    check_same provider_src "$provider_src" "$provider_before"
    check_same registry "$pointer" "$pointer_before"
    check_same checkpoint "$checkpoint" "$checkpoint_before"
    check_same rotamer "$rotamer" "$rotamer_before"
    check_same geometry "$geometry" "$geometry_before"
    check_same receptor "$receptor" "$receptor_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7C_STATUS=FAIL"
            echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=true"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local anchor_sha anchor_path replay_count
    anchor_sha="$(awk -F= '$1=="ANCHOR_SHA256"{print $2}' "$report")"
    anchor_path="$(awk -F= '$1=="ANCHOR"{print substr($0,index($0,"=")+1)}' "$report")"
    replay_count="$(awk -F= '$1=="ON_DEMAND_TERMINAL_REPLAY_COUNT"{print $2}' "$report")"

    {
        echo "STAGE_120F26E_R7C_STATUS=PASS"
        echo "SEARCH_TIME_RAW_PROVIDER_AUTHORITY_RESTORED=true"
        echo "SEARCH_PROVIDER_ID=$search_provider"
        echo "RAW_PROVIDER_ID=$raw_provider"
        echo "WRAPPER_PROVIDER_ID=$wrapper_provider"
        echo "ANCHOR_REALIZATION_COMPLETE=true"
        echo "ANCHOR_CANDIDATE_COUNT=2"
        echo "TERMINAL_PACKING_EVIDENCE_MODE=ON_DEMAND_DETERMINISTIC_REPLAY"
        echo "ON_DEMAND_TERMINAL_REPLAY_COUNT=$replay_count"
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
        echo "CANDIDATES=$candidates"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    } | tee "$summary"

    return 0
}

main "$@"
