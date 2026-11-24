#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R7D
#
# Purpose
# -------
# Resume ONLY the in-flight F22 terminal Anchor stage with the exact historical
# BBDep provider authority that created the two current terminal candidates.
#
# Historical search authority (proven by read-only preflight):
#   provider_id =
#     bbdep2010-on-demand-packing-provider-v1:
#     dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1
#   maximum_candidates_per_amino_acid = 8
#   cumulative_probability            = 0.95
#
# Current cycle config is intentionally NOT modified (it remains 16 / 0.99).
# This script is a compatibility resume for historical F22 evidence only.
#
# Safety
# ------
# - fail closed unless both current candidates replay exactly under historical
#   search-time provider authority;
# - no production source/config modification;
# - no terminal reward mapping;
# - no MCTS backup;
# - no replay/training/promotion;
# - no ESMFold/Boltz/AF3/GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R7D_resume_anchor_with_historical_search_provider_authority.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local expected_provider_id="bbdep2010-on-demand-packing-provider-v1:dea025ce2dc74fd5cb8486d8b5f7265106cc5e7856f4ccb728a9f4493f62e2b1"
    local historical_candidate_limit="8"
    local historical_cumulative_probability="0.95"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local packing_root_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local simultaneous_sha="4ef37b8636aac094cb0d946b3a2cdb02ef6c14d5f4f9446480ac775b2d5a802a"
    local context_sha="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"
    local field_sha="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local packing_root="$project/cache/packing_bound_seed_roots/$packing_root_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local simultaneous="$project/cache/simultaneous_sidechain_packings/$simultaneous_sha.json"
    local context="$project/cache/generalized_scaffold_pose_contexts/$context_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"

    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"
    local provider_src="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local r5="$tmp/120F26E_R5_exact_runtime_inputs.json"

    local preflight="$tmp/120F26E_R7D_historical_provider_preflight.json"
    local result="$tmp/120F26E_R7D_anchor_result.json"
    local stderr_file="$tmp/120F26E_R7D_anchor.stderr"
    local report="$tmp/120F26E_R7D_anchor_report.json"
    local log="$tmp/120F26E_R7D_resume_anchor.log"
    local summary="$tmp/120F26E_R7D_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$stderr_file"
    : > "$log"
    : > "$summary"

    local rc=0
    for p in \
        "$python_bin" "$portfolio" "$chemistry" "$validity" "$packing_root" \
        "$verified" "$simultaneous" "$context" "$field" "$checkpoint" "$registry" \
        "$anchor_cli" "$replay_src" "$provider_src" "$r5"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7D_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=false"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local portfolio_before chemistry_before validity_before root_before verified_before
    local simultaneous_before context_before field_before checkpoint_before registry_before
    local anchor_before replay_before provider_before

    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    root_before="$(sha256sum "$packing_root" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    simultaneous_before="$(sha256sum "$simultaneous" | awk '{print $1}')"
    context_before="$(sha256sum "$context" | awk '{print $1}')"
    field_before="$(sha256sum "$field" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"
    registry_before="$(sha256sum "$registry" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    replay_before="$(sha256sum "$replay_src" | awk '{print $1}')"
    provider_before="$(sha256sum "$provider_src" | awk '{print $1}')"

    # ---------------------------------------------------------------
    # 1. Reproduce historical provider authority and exact replay.
    # ---------------------------------------------------------------
    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$project" "$portfolio" "$packing_root" "$verified" "$r5" \
      "$expected_provider_id" "$historical_candidate_limit" \
      "$historical_cumulative_probability" "$preflight" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import json
import sys
from pathlib import Path

from foldbindrl.mcts.on_demand_terminal_replay import (
    OnDemandTerminalPackingReplayer,
)

project = Path(sys.argv[1]).resolve()
portfolio_p = Path(sys.argv[2]).resolve()
roots_p = Path(sys.argv[3]).resolve()
verified_p = Path(sys.argv[4]).resolve()
r5_p = Path(sys.argv[5]).resolve()
expected_provider_id = sys.argv[6]
candidate_limit = int(sys.argv[7])
cumulative_probability = float(sys.argv[8])
out_p = Path(sys.argv[9]).resolve()

candidate_ids = {
    "80b78bd9bb219e2f95b5c63f30f5c513fd6c063f02ef3648dac7e3b94f535963",
    "93eba90d26e789b1f772458ab434f4ebc4aa029fcb9347f023fb0e4bd6ccc388",
}

def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

def walk(obj):
    if isinstance(obj, dict):
        yield obj
        for value in obj.values():
            yield from walk(value)
    elif isinstance(obj, list):
        for value in obj:
            yield from walk(value)

portfolio = load(portfolio_p)
roots_doc = load(roots_p)
r5 = load(r5_p)

candidates = {}
for row in walk(portfolio):
    cid = str(row.get("candidate_id", ""))
    if cid not in candidate_ids:
        continue
    if not isinstance(row.get("mutation_history"), list):
        continue
    if not row.get("terminal_compatible_packing_fingerprints"):
        continue
    incumbent = candidates.get(cid)
    if incumbent is not None and incumbent != row:
        # Multiple semantically distinct candidate records would make authority
        # ambiguous; fail closed rather than choosing by traversal order.
        keys = (
            "root_id", "context_id", "scaffold_id", "pose_id", "sequence",
            "mutation_history", "terminal_compatible_packing_fingerprints",
        )
        if any(incumbent.get(k) != row.get(k) for k in keys):
            raise SystemExit("R7D_CANDIDATE_RECORD_AMBIGUOUS:" + cid)
    candidates[cid] = row

if set(candidates) != candidate_ids:
    raise SystemExit(
        "R7D_CANDIDATE_RESOLUTION_FAILED:" + json.dumps(sorted(candidates))
    )

roots = {}
for row in walk(roots_doc):
    rid = str(row.get("root_id", ""))
    if not rid:
        continue
    incumbent = roots.get(rid)
    if incumbent is not None:
        keys = ("context_id", "sequence", "initial_mcts_state")
        if any(incumbent.get(k) != row.get(k) for k in keys):
            raise SystemExit("R7D_SEED_ROOT_AMBIGUOUS:" + rid)
    roots[rid] = row

replayer = OnDemandTerminalPackingReplayer(
    project_root=project,
    context_artifact=r5["context_artifact"],
    verified_context_artifact=verified_p,
    field_artifact=r5["interaction_field_artifact"],
    rotamer_index_artifact=r5["rotamer_index_artifact"],
    geometry_audit=r5["geometry_audit"],
    scaffold_root=r5["scaffold_root"],
    receptor=r5["receptor"],
    candidate_limit=candidate_limit,
    cumulative_probability=cumulative_probability,
)

try:
    provider_id = str(replayer.provider.provider_id)
    if provider_id != expected_provider_id:
        raise SystemExit(
            "R7D_HISTORICAL_PROVIDER_ID_DIFFERS:"
            + provider_id
            + ":expected="
            + expected_provider_id
        )

    rows = {}
    for cid in sorted(candidate_ids):
        candidate = candidates[cid]
        rid = str(candidate.get("root_id", ""))
        seed_root = roots.get(rid)
        if seed_root is None:
            raise SystemExit("R7D_SEED_ROOT_NOT_FOUND:" + cid + ":" + rid)

        expected = tuple(sorted(
            str(x)
            for x in candidate.get(
                "terminal_compatible_packing_fingerprints", ()
            )
        ))
        if not expected:
            raise SystemExit("R7D_EXPECTED_TERMINAL_PACKINGS_MISSING:" + cid)

        replay = replayer.replay(candidate, seed_root=seed_root)
        observed = tuple(sorted(
            str(x)
            for x in replay["root"]["compatible_packing_fingerprints"]
        ))
        if observed != expected:
            raise SystemExit(
                "R7D_HISTORICAL_REPLAY_PACKINGS_DIFFER:" + cid
            )

        rows[cid] = {
            "root_id": rid,
            "context_id": str(candidate.get("context_id", "")),
            "expected_packing_fingerprints": list(expected),
            "observed_packing_fingerprints": list(observed),
            "replay_fingerprint": str(replay["replay_fingerprint"]),
            "match": True,
        }

    result = {
        "status": "PASS",
        "contract": "stage-120f26e-r7d-historical-provider-preflight-v1",
        "historical_provider_id": provider_id,
        "candidate_limit": candidate_limit,
        "cumulative_probability": cumulative_probability,
        "candidate_count": len(rows),
        "candidate_results": rows,
    }
    out_p.write_text(
        json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
        encoding="utf-8",
    )

    print("R7D_HISTORICAL_PROVIDER_PREFLIGHT=PASS")
    print("HISTORICAL_PROVIDER_ID=" + provider_id)
    print("HISTORICAL_CANDIDATE_LIMIT=" + str(candidate_limit))
    print(
        "HISTORICAL_CUMULATIVE_PROBABILITY="
        + str(cumulative_probability)
    )
    print("CANDIDATE_REPLAY_PASS_COUNT=" + str(len(rows)))
finally:
    replayer.close()
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7D_STATUS=FAIL"
            echo "REASON=HISTORICAL_PROVIDER_PREFLIGHT_FAILED"
            echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=false"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "PREFLIGHT=$preflight"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    # Resolve immutable Stage13 runtime paths from the previously audited R5
    # runtime authority. Only candidate-selection parameters are historical.
    local rotamer geometry receptor scaffold_root
    rotamer="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$r5")"
    geometry="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["geometry_audit"])' "$r5")"
    receptor="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["receptor"])' "$r5")"
    scaffold_root="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["scaffold_root"])' "$r5")"

    for p in "$rotamer" "$geometry" "$receptor" "$scaffold_root"; do
        if [ ! -e "$p" ]; then
            {
                echo "STAGE_120F26E_R7D_STATUS=FAIL"
                echo "REASON=HISTORICAL_RUNTIME_PATH_MISSING"
                echo "MISSING=$p"
                echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=true"
                echo "ANCHOR_REALIZATION_STARTED=false"
                echo "TERMINAL_REWARD_MAPPING_STARTED=false"
                echo "MCTS_BACKUP_STARTED=false"
                echo "GPU_REQUIRED=false"
                echo "LOG=$log"
            } | tee "$summary"
            return 126
        fi
    done

    local rotamer_before geometry_before receptor_before
    rotamer_before="$(sha256sum "$rotamer" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry" | awk '{print $1}')"
    receptor_before="$(sha256sum "$receptor" | awk '{print $1}')"

    # ---------------------------------------------------------------
    # 2. Resume current Anchor with historical search-time authority.
    # ---------------------------------------------------------------
    echo "R7D_ANCHOR_EXECUTION_START=true" >> "$log"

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
      --on-demand-candidate-limit "$historical_candidate_limit" \
      --on-demand-cumulative-probability "$historical_cumulative_probability" \
      --expected-candidate-count 2 \
      --write \
      > "$result" 2> "$stderr_file" || rc=$?

    if [ "$rc" -ne 0 ]; then
        local runtime_reason
        runtime_reason="$("$python_bin" - "$result" <<'PY'
import json
import pathlib
import sys
p = pathlib.Path(sys.argv[1])
try:
    d = json.loads(p.read_text(encoding="utf-8"))
    print(d.get("reason", "UNKNOWN"))
except Exception:
    print("UNKNOWN")
PY
)"
        {
            echo "STAGE_120F26E_R7D_STATUS=FAIL"
            echo "REASON=ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_RUNTIME_REASON=$runtime_reason"
            echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=true"
            echo "ANCHOR_REALIZATION_STARTED=true"
            echo "ANCHOR_REALIZATION_COMPLETE=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "PREFLIGHT=$preflight"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    # ---------------------------------------------------------------
    # 3. Audit the written Anchor artifact before allowing F26F.
    # ---------------------------------------------------------------
    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$result" "$report" "$expected_provider_id" \
      "$chemistry_sha" "$validity_sha" "$field_sha" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import sys
from pathlib import Path

result_p = Path(sys.argv[1]).resolve()
report_p = Path(sys.argv[2]).resolve()
expected_provider_id = sys.argv[3]
chemistry_sha = sys.argv[4]
validity_sha = sys.argv[5]
field_sha = sys.argv[6]

def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

env = json.loads(result_p.read_text(encoding="utf-8"))
if env.get("status") != "PASS":
    raise SystemExit("R7D_ANCHOR_ENVELOPE_NOT_PASS")

artifact_sha = str(env.get("artifact_sha256", ""))
cache_path_text = str(env.get("cache_path", ""))
if not artifact_sha or not cache_path_text:
    raise SystemExit("R7D_ANCHOR_POINTER_MISSING")

cache_path = Path(cache_path_text).resolve()
if not cache_path.is_file():
    raise SystemExit("R7D_ANCHOR_CACHE_PATH_MISSING")
if sha256(cache_path) != artifact_sha:
    raise SystemExit("R7D_ANCHOR_BYTE_SHA_DIFFERS")

core = json.loads(cache_path.read_text(encoding="utf-8"))

if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit("R7D_ANCHOR_CONTRACT_DIFFERS")

candidate_count = int(core.get(
    "candidate_count",
    env.get("candidate_count", -1),
))
if candidate_count != 2:
    raise SystemExit("R7D_ANCHOR_CANDIDATE_COUNT_DIFFERS")

if core.get("terminal_packing_evidence_mode") != \
        "ON_DEMAND_DETERMINISTIC_REPLAY":
    raise SystemExit("R7D_TERMINAL_PACKING_MODE_DIFFERS")

replay_count = int(core.get("on_demand_terminal_replay_count", 0))
if replay_count != 2:
    raise SystemExit(
        "R7D_ON_DEMAND_REPLAY_COUNT_DIFFERS:" + str(replay_count)
    )

blob = json.dumps(core, ensure_ascii=False, sort_keys=True)

# Provider authority should be provenance-bound somewhere in the resulting
# artifact/replay payload. Refuse to continue if the historical provider ID is
# absent.
if expected_provider_id not in blob:
    raise SystemExit("R7D_HISTORICAL_PROVIDER_ID_NOT_BOUND_IN_ANCHOR")

for label, digest in (
    ("CHEMISTRY", chemistry_sha),
    ("VALIDITY", validity_sha),
    ("FIELD", field_sha),
):
    if digest not in blob:
        raise SystemExit("R7D_" + label + "_PROVENANCE_NOT_BOUND")

# Anchor stage must not create downstream learning evidence.
if int(core.get("native_terminal_tree_backup_count", 0)) != 0:
    raise SystemExit("R7D_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count", 0)) != 0:
    raise SystemExit("R7D_UNEXPECTED_RL_REPLAY")

report = {
    "status": "PASS",
    "contract": "stage-120f26e-r7d-anchor-audit-v1",
    "anchor_sha256": artifact_sha,
    "anchor_path": str(cache_path),
    "candidate_count": candidate_count,
    "terminal_packing_evidence_mode": core.get(
        "terminal_packing_evidence_mode"
    ),
    "on_demand_terminal_replay_count": replay_count,
    "historical_provider_id": expected_provider_id,
    "historical_provider_bound": True,
    "terminal_reward_mapping_started": False,
    "mcts_backup_started": False,
}
report_p.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("R7D_ANCHOR_POST_AUDIT=PASS")
print("ANCHOR_SHA256=" + artifact_sha)
print("ANCHOR=" + str(cache_path))
print("ANCHOR_CANDIDATE_COUNT=" + str(candidate_count))
print("ON_DEMAND_TERMINAL_REPLAY_COUNT=" + str(replay_count))
print("HISTORICAL_PROVIDER_BOUND=true")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7D_STATUS=FAIL"
            echo "REASON=ANCHOR_POST_AUDIT_FAILED"
            echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=true"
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

    # ---------------------------------------------------------------
    # 4. Immutable source/authority recheck.
    # ---------------------------------------------------------------
    local immutable_fail=0
    check_same() {
        local label="$1"
        local path="$2"
        local before="$3"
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

    check_same portfolio "$portfolio" "$portfolio_before"
    check_same chemistry "$chemistry" "$chemistry_before"
    check_same validity "$validity" "$validity_before"
    check_same packing_root "$packing_root" "$root_before"
    check_same verified "$verified" "$verified_before"
    check_same simultaneous "$simultaneous" "$simultaneous_before"
    check_same context "$context" "$context_before"
    check_same field "$field" "$field_before"
    check_same checkpoint "$checkpoint" "$checkpoint_before"
    check_same registry "$registry" "$registry_before"
    check_same anchor_cli "$anchor_cli" "$anchor_before"
    check_same replay_src "$replay_src" "$replay_before"
    check_same provider_src "$provider_src" "$provider_before"
    check_same rotamer "$rotamer" "$rotamer_before"
    check_same geometry "$geometry" "$geometry_before"
    check_same receptor "$receptor" "$receptor_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R7D_STATUS=FAIL"
            echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
            echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=true"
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
    anchor_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["anchor_sha256"])' "$report")"
    anchor_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["anchor_path"])' "$report")"
    replay_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["on_demand_terminal_replay_count"])' "$report")"

    {
        echo "STAGE_120F26E_R7D_STATUS=PASS"
        echo "HISTORICAL_PROVIDER_PREFLIGHT_PASS=true"
        echo "HISTORICAL_SEARCH_PROVIDER_AUTHORITY_RESTORED=true"
        echo "HISTORICAL_PROVIDER_ID=$expected_provider_id"
        echo "HISTORICAL_CANDIDATE_LIMIT=$historical_candidate_limit"
        echo "HISTORICAL_CUMULATIVE_PROBABILITY=$historical_cumulative_probability"
        echo "CURRENT_CYCLE_CONFIG_MODIFIED=false"
        echo "ANCHOR_REALIZATION_COMPLETE=true"
        echo "ANCHOR_CANDIDATE_COUNT=2"
        echo "ON_DEMAND_TERMINAL_REPLAY_COUNT=$replay_count"
        echo "ANCHOR_SHA256=$anchor_sha"
        echo "ANCHOR=$anchor_path"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "PREFLIGHT=$preflight"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    } | tee "$summary"

    return 0
}

main "$@"
