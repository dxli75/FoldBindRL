#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R6
#
# Repair:
# R5 reached the real Anchor deterministic replay but omitted one production
# Stage13 argument:
#   --on-demand-proposal-multiplier
#
# The installed production cycle passes candidate_limit, cumulative_probability
# AND proposal_multiplier. R6 restores exact Stage13 runtime argument parity.
#
# No production source/config modification.
# No terminal reward / MCTS backup / replay / training.
# No ESMFold / Boltz2 / AF3 / GPU.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26E_R6_resume_anchor_with_full_production_stage13_argument_parity.sh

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
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local r5_resolver="$tmp/120F26E_R5_exact_runtime_inputs.json"
    local r5b_summary="$tmp/120F26E_R5B_SUMMARY.txt"

    local resolver="$tmp/120F26E_R6_exact_stage13_runtime.json"
    local result="$tmp/120F26E_R6_current_anchor_realization.json"
    local stderr_file="$tmp/120F26E_R6_current_anchor_realization.stderr"
    local report="$tmp/120F26E_R6_anchor.report.txt"
    local log="$tmp/120F26E_R6_resume_anchor.log"
    local summary="$tmp/120F26E_R6_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$stderr_file"
    : > "$report"
    : > "$log"
    : > "$summary"

    local rc=0
    for p in \
        "$python_bin" "$chemistry" "$validity" "$packing_root" "$verified" \
        "$simultaneous" "$context" "$field" "$anchor_cli" "$cycle" \
        "$pointer" "$checkpoint" "$r5_resolver" "$r5b_summary"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    if ! grep -q '^STAGE_120F26E_R5B_STATUS=PASS$' "$r5b_summary"; then
        {
            echo "STAGE_120F26E_R6_STATUS=FAIL"
            echo "REASON=R5B_READ_ONLY_AUDIT_NOT_PASS"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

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
      "$project" "$cycle" "$anchor_cli" "$r5_resolver" "$resolver" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
cycle_path = Path(sys.argv[2]).resolve()
anchor_path = Path(sys.argv[3]).resolve()
r5_resolver_path = Path(sys.argv[4]).resolve()
out_path = Path(sys.argv[5]).resolve()

def sha256(p):
    return hashlib.sha256(Path(p).read_bytes()).hexdigest()

def resolve_file(value, label):
    p = Path(str(value)).expanduser()
    if not p.is_absolute():
        p = project / p
    p = p.resolve()
    if not p.is_file():
        raise SystemExit(f"R6_{label}_MISSING:{p}")
    return p

def resolve_dir(value, label):
    p = Path(str(value)).expanduser()
    if not p.is_absolute():
        p = project / p
    p = p.resolve()
    if not p.is_dir():
        raise SystemExit(f"R6_{label}_MISSING:{p}")
    return p

cycle_text = cycle_path.read_text(encoding="utf-8", errors="replace")
anchor_text = anchor_path.read_text(encoding="utf-8", errors="replace")
ast.parse(cycle_text, filename=str(cycle_path))
ast.parse(anchor_text, filename=str(anchor_path))

# Exact production Stage13 contract that R5 missed.
for token in (
    '"--on-demand-candidate-limit"',
    '"--on-demand-cumulative-probability"',
    '"--on-demand-proposal-multiplier"',
    'on_demand_packing_config["candidate_limit"]',
    'on_demand_packing_config["cumulative_probability"]',
    'on_demand_packing_config["proposal_multiplier"]',
):
    if token not in cycle_text:
        raise SystemExit("R6_PRODUCTION_STAGE13_TOKEN_MISSING:" + token)

for token in (
    "--on-demand-candidate-limit",
    "--on-demand-cumulative-probability",
    "--on-demand-proposal-multiplier",
):
    if token not in anchor_text:
        raise SystemExit("R6_ANCHOR_CLI_TOKEN_MISSING:" + token)

r5 = json.loads(r5_resolver_path.read_text(encoding="utf-8"))
selected_config = resolve_file(r5.get("selected_config"), "SELECTED_CONFIG")
cfg = json.loads(selected_config.read_text(encoding="utf-8"))
od = cfg.get("on_demand_packing")
if not isinstance(od, dict) or od.get("enabled") is not True:
    raise SystemExit("R6_SELECTED_CONFIG_ON_DEMAND_DISABLED")

for key in (
    "rotamer_index_artifact",
    "geometry_audit",
    "receptor",
    "candidate_limit",
    "cumulative_probability",
    "proposal_multiplier",
):
    if key not in od:
        raise SystemExit("R6_SELECTED_CONFIG_KEY_MISSING:" + key)

rotamer = resolve_file(od["rotamer_index_artifact"], "ROTAMER_INDEX")
geometry = resolve_file(od["geometry_audit"], "GEOMETRY_AUDIT")
receptor = resolve_file(od["receptor"], "RECEPTOR")
scaffold_root = resolve_dir(r5.get("scaffold_root"), "SCAFFOLD_ROOT")

candidate_limit = int(od["candidate_limit"])
cumulative_probability = float(od["cumulative_probability"])
proposal_multiplier = int(od["proposal_multiplier"])

if candidate_limit < 1:
    raise SystemExit("R6_CANDIDATE_LIMIT_INVALID")
if not (0.0 < cumulative_probability <= 1.0):
    raise SystemExit("R6_CUMULATIVE_PROBABILITY_INVALID")
if proposal_multiplier < 1:
    raise SystemExit("R6_PROPOSAL_MULTIPLIER_INVALID")

# R5 should already agree on all parameters it did carry.
for key, observed in (
    ("candidate_limit", candidate_limit),
    ("cumulative_probability", cumulative_probability),
):
    prior = r5.get(key)
    if prior is None:
        raise SystemExit("R6_R5_RESOLVER_KEY_MISSING:" + key)
    if float(prior) != float(observed):
        raise SystemExit(
            f"R6_R5_CONFIG_DRIFT:{key}:r5={prior}:selected={observed}"
        )

payload = {
    "status": "PASS",
    "repair": "RESTORE_FULL_PRODUCTION_STAGE13_ARGUMENT_PARITY",
    "selected_config": str(selected_config),
    "selected_config_sha256": sha256(selected_config),
    "rotamer_index_artifact": str(rotamer),
    "rotamer_index_sha256": sha256(rotamer),
    "geometry_audit": str(geometry),
    "geometry_audit_sha256": sha256(geometry),
    "receptor": str(receptor),
    "receptor_sha256": sha256(receptor),
    "scaffold_root": str(scaffold_root),
    "candidate_limit": candidate_limit,
    "cumulative_probability": cumulative_probability,
    "proposal_multiplier": proposal_multiplier,
    "production_cycle": str(cycle_path),
    "production_cycle_sha256": sha256(cycle_path),
    "anchor_cli": str(anchor_path),
    "anchor_cli_sha256": sha256(anchor_path),
}
out_path.write_text(
    json.dumps(payload, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F26E_R6_STAGE13_ARGUMENT_PARITY=PASS")
print("SELECTED_CONFIG=" + str(selected_config))
print("ON_DEMAND_CANDIDATE_LIMIT=" + str(candidate_limit))
print("ON_DEMAND_CUMULATIVE_PROBABILITY=" + str(cumulative_probability))
print("ON_DEMAND_PROPOSAL_MULTIPLIER=" + str(proposal_multiplier))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6_STATUS=FAIL"
            echo "REASON=FULL_PRODUCTION_STAGE13_ARGUMENT_RESOLUTION_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESOLVER=$resolver"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local selected_config rotamer geometry receptor scaffold_root
    local candidate_limit cumulative_probability proposal_multiplier
    selected_config="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["selected_config"])' "$resolver")"
    rotamer="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["rotamer_index_artifact"])' "$resolver")"
    geometry="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["geometry_audit"])' "$resolver")"
    receptor="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["receptor"])' "$resolver")"
    scaffold_root="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["scaffold_root"])' "$resolver")"
    candidate_limit="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["candidate_limit"])' "$resolver")"
    cumulative_probability="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["cumulative_probability"])' "$resolver")"
    proposal_multiplier="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["proposal_multiplier"])' "$resolver")"

    local config_before rotamer_before geometry_before receptor_before
    config_before="$(sha256sum "$selected_config" | awk '{print $1}')"
    rotamer_before="$(sha256sum "$rotamer" | awk '{print $1}')"
    geometry_before="$(sha256sum "$geometry" | awk '{print $1}')"
    receptor_before="$(sha256sum "$receptor" | awk '{print $1}')"

    echo "F26E_R6_ANCHOR_EXECUTION_START=true" >> "$log"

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
      --on-demand-proposal-multiplier "$proposal_multiplier" \
      --expected-candidate-count 2 \
      --write \
      > "$result" 2> "$stderr_file" || rc=$?

    if [ "$rc" -ne 0 ]; then
        local runtime_reason
        runtime_reason="$("$python_bin" -c 'import json,sys,pathlib; p=pathlib.Path(sys.argv[1]); 
try:
 d=json.loads(p.read_text()); print(d.get("reason","UNKNOWN"))
except Exception: print("UNKNOWN")' "$result" 2>/dev/null || true)"
        {
            echo "STAGE_120F26E_R6_STATUS=FAIL"
            echo "REASON=CURRENT_ANCHOR_REALIZATION_EXECUTION_FAILED"
            echo "ANCHOR_RUNTIME_REASON=$runtime_reason"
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
    "$python_bin" - "$result" "$report" \
      "$chemistry_sha" "$validity_sha" "$field_sha" \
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
    raise SystemExit("R6_ANCHOR_ENVELOPE_NOT_PASS")

artifact_sha = str(env.get("artifact_sha256",""))
cache_path = Path(str(env.get("cache_path",""))).resolve()
if not artifact_sha or not cache_path.is_file():
    raise SystemExit("R6_ANCHOR_CORE_POINTER_MISSING")
if sha256(cache_path) != artifact_sha:
    raise SystemExit("R6_ANCHOR_CORE_SHA_DIFFERS")

core = json.loads(cache_path.read_text(encoding="utf-8"))
if core.get("contract") != "mcts-portfolio-anchor-realization-v1":
    raise SystemExit("R6_ANCHOR_CONTRACT_DIFFERS")
if int(core.get("candidate_count", env.get("candidate_count",-1))) != 2:
    raise SystemExit("R6_ANCHOR_CANDIDATE_COUNT_DIFFERS")
if core.get("terminal_packing_evidence_mode") != "ON_DEMAND_DETERMINISTIC_REPLAY":
    raise SystemExit("R6_TERMINAL_PACKING_MODE_DIFFERS")
replay_count = int(core.get("on_demand_terminal_replay_count",0))
if replay_count < 1:
    raise SystemExit("R6_ON_DEMAND_REPLAY_COUNT_INVALID")
if int(core.get("native_terminal_tree_backup_count",0)) != 0:
    raise SystemExit("R6_UNEXPECTED_NATIVE_BACKUP")
if int(core.get("rl_replay_record_count",0)) != 0:
    raise SystemExit("R6_UNEXPECTED_RL_REPLAY")

blob = json.dumps(core, sort_keys=True)
for label, digest in (
    ("CHEMISTRY", chemistry_sha),
    ("VALIDITY", validity_sha),
    ("FIELD", field_sha),
):
    if digest not in blob:
        raise SystemExit("R6_" + label + "_PROVENANCE_NOT_BOUND")

lines = [
    "F26E_R6_ANCHOR_AUDIT=PASS",
    "ANCHOR_SHA256="+artifact_sha,
    "ANCHOR="+str(cache_path),
    "ANCHOR_CANDIDATE_COUNT=2",
    "TERMINAL_PACKING_EVIDENCE_MODE=ON_DEMAND_DETERMINISTIC_REPLAY",
    "ON_DEMAND_TERMINAL_REPLAY_COUNT="+str(replay_count),
]
report_p.write_text("\n".join(lines)+"\n", encoding="utf-8")
print("\n".join(lines))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6_STATUS=FAIL"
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
    check_same production_cycle "$cycle" "$cycle_before"
    check_same registry "$pointer" "$pointer_before"
    check_same checkpoint "$checkpoint" "$checkpoint_before"
    check_same config "$selected_config" "$config_before"
    check_same rotamer "$rotamer" "$rotamer_before"
    check_same geometry "$geometry" "$geometry_before"
    check_same receptor "$receptor" "$receptor_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6_STATUS=FAIL"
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
        echo "STAGE_120F26E_R6_STATUS=PASS"
        echo "FULL_PRODUCTION_STAGE13_ARGUMENT_PARITY=true"
        echo "ON_DEMAND_PROPOSAL_MULTIPLIER=$proposal_multiplier"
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
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F26F_BUILD_FROZEN_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    } | tee "$summary"

    return 0
}

main "$@"
