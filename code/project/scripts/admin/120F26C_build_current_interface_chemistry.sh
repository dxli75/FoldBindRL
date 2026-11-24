#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26C
#
# Current expanded-wave post-validity evaluation:
#   2 validity-PASS candidates
#       -> observed heavy-atom interface chemistry
#
# This stage deliberately stops BEFORE anchor realization because anchor
# realization requires exact packing-root / verified-context /
# simultaneous-packing authorities. Those will be bound in the next stage.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26C_build_current_interface_chemistry.sh
#
# No ESMFold, no Boltz2 inference, no AF3, no MCTS backup, no RL update.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local interface_sha="2197932b8aa05b355d4ace0587c90336d1f47f1440bad420f1bf8ac0a003b237"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local interface="$project/cache/mcts_portfolio_complex_interface_evidence/$interface_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local target_manifest="$project/resources/targets/$target_id/manifests/target_manifest.json"
    local target_patch="$project/resources/target_patches/$target_id/design_patch.yaml"
    local chemistry_cli="$project/scripts/data/cache_mcts_portfolio_interface_chemistry.py"
    local chemistry_module="$project/src/foldbindrl/mcts/portfolio_interface_chemistry.py"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local result="$log_root/120F26C_current_interface_chemistry.json"
    local stderr_file="$log_root/120F26C_current_interface_chemistry.stderr"
    local report="$log_root/120F26C_build_current_interface_chemistry.report.txt"
    local summary="$log_root/120F26C_SUMMARY.txt"
    local log_file="$log_root/120F26C_build_current_interface_chemistry.log"

    local preflight_rc=0 run_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$stderr_file"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$interface" "$validity" \
        "$target_manifest" "$target_patch" \
        "$chemistry_cli" "$chemistry_module" \
        "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26C_STATUS=FAIL"
            echo "RC=122621"
            echo "REASON=F26C_PREREQUISITE_MISSING"
            echo "CHEMISTRY_STARTED=false"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local interface_before validity_before manifest_before patch_before cli_before module_before pointer_before checkpoint_before
    interface_before="$(sha256sum "$interface" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    manifest_before="$(sha256sum "$target_manifest" | awk '{print $1}')"
    patch_before="$(sha256sum "$target_patch" | awk '{print $1}')"
    cli_before="$(sha256sum "$chemistry_cli" | awk '{print $1}')"
    module_before="$(sha256sum "$chemistry_module" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Exact preflight against current interface + validity artifacts and the
    # installed chemistry contract constant. No contract string is guessed.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$interface" "$validity" "$interface_sha" "$validity_sha" \
        >> "$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.mcts.portfolio_complex_interface import (
    MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT,
)
from foldbindrl.mcts.portfolio_complex_validity import (
    MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT,
)
from foldbindrl.mcts.portfolio_interface_chemistry import (
    MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
)

interface_s, validity_s, interface_sha, validity_sha = sys.argv[1:]

def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

if sha256(interface_s) != interface_sha:
    raise SystemExit("F26C_INTERFACE_HASH_DIFFERS")
if sha256(validity_s) != validity_sha:
    raise SystemExit("F26C_VALIDITY_HASH_DIFFERS")

interface = load(interface_s)
validity = load(validity_s)

if interface.get("contract") != MCTS_PORTFOLIO_COMPLEX_INTERFACE_CONTRACT:
    raise SystemExit("F26C_INTERFACE_CONTRACT_DIFFERS")
if validity.get("contract") != MCTS_PORTFOLIO_COMPLEX_VALIDITY_GATE_CONTRACT:
    raise SystemExit("F26C_VALIDITY_CONTRACT_DIFFERS")
if validity.get("source_interface_evidence_sha256") != interface_sha:
    raise SystemExit("F26C_VALIDITY_INTERFACE_BINDING_DIFFERS")
if int(interface.get("candidate_count", -1)) != 2:
    raise SystemExit("F26C_INTERFACE_CANDIDATE_COUNT_DIFFERS")
if int(validity.get("candidate_count", -1)) != 2:
    raise SystemExit("F26C_VALIDITY_CANDIDATE_COUNT_DIFFERS")
if int(validity.get("validity_pass_count", -1)) != 2:
    raise SystemExit("F26C_EXPECTED_TWO_VALIDITY_PASS_CANDIDATES")
if int(validity.get("validity_fail_count", -1)) != 0:
    raise SystemExit("F26C_UNEXPECTED_VALIDITY_FAILURE")
if validity.get("thresholds_frozen_for_validity_gate") is not True:
    raise SystemExit("F26C_VALIDITY_THRESHOLDS_NOT_FROZEN")

decisions = validity.get("decisions", [])
if not isinstance(decisions, list) or len(decisions) != 2:
    raise SystemExit("F26C_VALIDITY_DECISION_INVENTORY_DIFFERS")
for row in decisions:
    if row.get("validity_status") != "PASS":
        raise SystemExit("F26C_NONPASS_DECISION_PRESENT")
    if row.get("failure_reasons"):
        raise SystemExit("F26C_PASS_DECISION_HAS_FAILURE_REASON")
    if row.get("native_terminal_backup_status") != "PENDING_INTERFACE_CHEMISTRY":
        raise SystemExit("F26C_PASS_DECISION_BACKUP_STATE_DIFFERS")

print("F26C_CURRENT_VALIDITY_PREFLIGHT=PASS")
print(
    "F26C_INSTALLED_CHEMISTRY_CONTRACT="
    + MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT
)
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26C_STATUS=FAIL"
            echo "RC=122622"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=CURRENT_VALIDITY_OR_CHEMISTRY_CONTRACT_PREFLIGHT_FAILED"
            echo "CHEMISTRY_STARTED=false"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    PYTHONPATH="$project/src" \
    "$python_bin" "$chemistry_cli" \
        --project-root "$project" \
        --interface-evidence-artifact "$interface" \
        --validity-gate-artifact "$validity" \
        --target-manifest "$target_manifest" \
        --target-patch "$target_patch" \
        --expected-passing-count 2 \
        --write \
        > "$result" \
        2> "$stderr_file" || run_rc=$?

    local interface_after validity_after manifest_after patch_after cli_after module_after pointer_after checkpoint_after
    interface_after="$(sha256sum "$interface" | awk '{print $1}')"
    validity_after="$(sha256sum "$validity" | awk '{print $1}')"
    manifest_after="$(sha256sum "$target_manifest" | awk '{print $1}')"
    patch_after="$(sha256sum "$target_patch" | awk '{print $1}')"
    cli_after="$(sha256sum "$chemistry_cli" | awk '{print $1}')"
    module_after="$(sha256sum "$chemistry_module" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$result" "$interface_sha" "$validity_sha" \
        "$interface_before" "$interface_after" \
        "$validity_before" "$validity_after" \
        "$manifest_before" "$manifest_after" \
        "$patch_before" "$patch_after" \
        "$cli_before" "$cli_after" \
        "$module_before" "$module_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$run_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

from foldbindrl.mcts.portfolio_interface_chemistry import (
    MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
)

(
    project_s,
    result_s,
    interface_sha,
    validity_sha,
    interface_before, interface_after,
    validity_before, validity_after,
    manifest_before, manifest_after,
    patch_before, patch_after,
    cli_before, cli_after,
    module_before, module_after,
    pointer_before, pointer_after,
    checkpoint_before, checkpoint_after,
    run_rc_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
result_path = Path(result_s).resolve()
run_rc = int(run_rc_s)

for label, before, after in (
    ("INTERFACE", interface_before, interface_after),
    ("VALIDITY", validity_before, validity_after),
    ("TARGET_MANIFEST", manifest_before, manifest_after),
    ("TARGET_PATCH", patch_before, patch_after),
    ("CHEMISTRY_CLI", cli_before, cli_after),
    ("CHEMISTRY_MODULE", module_before, module_after),
    ("ACTIVE_POINTER", pointer_before, pointer_after),
    ("ACTIVE_CHECKPOINT", checkpoint_before, checkpoint_after),
):
    if before != after:
        raise SystemExit(f"F26C_IMMUTABLE_INPUT_CHANGED:{label}")

print("F26C_IMMUTABLE_INPUTS=PASS")

if run_rc != 0:
    raise SystemExit(f"F26C_CHEMISTRY_CLI_FAILED:rc={run_rc}")
if not result_path.is_file():
    raise SystemExit("F26C_CHEMISTRY_RESULT_MISSING")

env = json.loads(result_path.read_text(encoding="utf-8"))

if env.get("status") != "PASS":
    raise SystemExit("F26C_CHEMISTRY_ENVELOPE_NOT_PASS")
if int(env.get("candidate_count", -1)) != 2:
    raise SystemExit("F26C_CHEMISTRY_CANDIDATE_COUNT_DIFFERS")
if env.get("observed_interface_chemistry_status") != "COMPLETE":
    raise SystemExit("F26C_CHEMISTRY_STATUS_DIFFERS")
if env.get("anchor_realization_status") != "PENDING":
    raise SystemExit("F26C_ANCHOR_LIFECYCLE_DIFFERS")

digest = str(env.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F26C_CHEMISTRY_SHA_INVALID")
core_path = Path(str(env.get("cache_path", ""))).resolve()
expected = (
    project / "cache/mcts_portfolio_interface_chemistry" / f"{digest}.json"
).resolve()
if core_path != expected or not core_path.is_file():
    raise SystemExit("F26C_CHEMISTRY_CORE_PATH_DIFFERS")
if hashlib.sha256(core_path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F26C_CHEMISTRY_CORE_HASH_DIFFERS")

core = json.loads(core_path.read_text(encoding="utf-8"))
checks = {
    "contract": (
        core.get("contract"),
        MCTS_PORTFOLIO_INTERFACE_CHEMISTRY_CONTRACT,
    ),
    "source_interface_evidence_sha256": (
        core.get("source_interface_evidence_sha256"), interface_sha,
    ),
    "source_validity_gate_sha256": (
        core.get("source_validity_gate_sha256"), validity_sha,
    ),
    "candidate_count": (int(core.get("candidate_count", -1)), 2),
    "observed_interface_chemistry_status": (
        core.get("observed_interface_chemistry_status"), "COMPLETE",
    ),
    "score_semantics": (
        core.get("score_semantics"),
        "OBSERVED_INTERFACE_CHEMISTRY_NOT_AFFINITY",
    ),
    "anchor_realization_status": (
        core.get("anchor_realization_status"), "PENDING",
    ),
    "terminal_reward_status": (
        core.get("terminal_reward_status"), "PENDING",
    ),
    "native_terminal_tree_backup_count": (
        int(core.get("native_terminal_tree_backup_count", -1)), 0,
    ),
}
for label, (actual, expected_value) in checks.items():
    if actual != expected_value:
        raise SystemExit(
            f"F26C_CHEMISTRY_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected_value!r}"
        )

rows = core.get("results")
if not isinstance(rows, list) or len(rows) != 2:
    raise SystemExit("F26C_CHEMISTRY_RESULT_INVENTORY_DIFFERS")

candidate_ids = []
for row in rows:
    cid = str(row.get("candidate_id", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", cid):
        raise SystemExit("F26C_CHEMISTRY_CANDIDATE_ID_INVALID")
    candidate_ids.append(cid)
    chemistry = row.get("chemistry")
    if not isinstance(chemistry, dict):
        raise SystemExit("F26C_CHEMISTRY_PAYLOAD_MISSING")
    for key in (
        "chemical_support_fraction",
        "target_patch_chemical_coverage",
        "contact_residue_pair_count",
        "chemistry_fingerprint",
        "interaction_inventory",
    ):
        if key not in chemistry:
            raise SystemExit(f"F26C_CHEMISTRY_FIELD_MISSING:{key}")
    if row.get("native_terminal_backup_status") != "PENDING_ANCHOR_REALIZATION":
        raise SystemExit("F26C_CHEMISTRY_BACKUP_STATE_DIFFERS")

if len(set(candidate_ids)) != 2:
    raise SystemExit("F26C_CHEMISTRY_CANDIDATE_ID_DUPLICATED")

for key in (
    "chemical_support_fraction_minimum",
    "chemical_support_fraction_median",
    "chemical_support_fraction_maximum",
    "target_patch_chemical_coverage_minimum",
    "target_patch_chemical_coverage_median",
    "target_patch_chemical_coverage_maximum",
):
    value = env.get(key)
    if not isinstance(value, (int, float)):
        raise SystemExit(f"F26C_CHEMISTRY_SUMMARY_MISSING:{key}")
    if not 0.0 <= float(value) <= 1.0:
        raise SystemExit(f"F26C_CHEMISTRY_SUMMARY_OUT_OF_RANGE:{key}")

print("F26C_CURRENT_INTERFACE_CHEMISTRY_AUDIT=PASS")
print(f"CHEMISTRY_SHA256={digest}")
print(f"CHEMISTRY={core_path}")
print(
    "CHEMICAL_SUPPORT_FRACTION_MINIMUM="
    + str(env["chemical_support_fraction_minimum"])
)
print(
    "CHEMICAL_SUPPORT_FRACTION_MEDIAN="
    + str(env["chemical_support_fraction_median"])
)
print(
    "CHEMICAL_SUPPORT_FRACTION_MAXIMUM="
    + str(env["chemical_support_fraction_maximum"])
)
print(
    "TARGET_PATCH_CHEMICAL_COVERAGE_MINIMUM="
    + str(env["target_patch_chemical_coverage_minimum"])
)
print(
    "TARGET_PATCH_CHEMICAL_COVERAGE_MEDIAN="
    + str(env["target_patch_chemical_coverage_median"])
)
print(
    "TARGET_PATCH_CHEMICAL_COVERAGE_MAXIMUM="
    + str(env["target_patch_chemical_coverage_maximum"])
)
PY

    if [ "$run_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26C_STATUS=FAIL"
            echo "RC=122629"
            echo "RUN_RC=$run_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=CURRENT_INTERFACE_CHEMISTRY_OR_POST_AUDIT_FAILED"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local chemistry_sha chemistry_path support_min support_med support_max patch_min patch_med patch_max
    chemistry_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$result")"
    chemistry_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$result")"
    support_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["chemical_support_fraction_minimum"])' "$result")"
    support_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["chemical_support_fraction_median"])' "$result")"
    support_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["chemical_support_fraction_maximum"])' "$result")"
    patch_min="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["target_patch_chemical_coverage_minimum"])' "$result")"
    patch_med="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["target_patch_chemical_coverage_median"])' "$result")"
    patch_max="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["target_patch_chemical_coverage_maximum"])' "$result")"

    {
        echo "STAGE_120F26C_STATUS=PASS"
        echo "CURRENT_INTERFACE_CHEMISTRY_COMPLETE=true"
        echo "CHEMISTRY_SEMANTICS=OBSERVED_INTERFACE_CHEMISTRY_NOT_AFFINITY"
        echo "VALIDITY_PASS_CANDIDATE_COUNT=2"
        echo "CHEMICAL_SUPPORT_FRACTION_MINIMUM=$support_min"
        echo "CHEMICAL_SUPPORT_FRACTION_MEDIAN=$support_med"
        echo "CHEMICAL_SUPPORT_FRACTION_MAXIMUM=$support_max"
        echo "TARGET_PATCH_CHEMICAL_COVERAGE_MINIMUM=$patch_min"
        echo "TARGET_PATCH_CHEMICAL_COVERAGE_MEDIAN=$patch_med"
        echo "TARGET_PATCH_CHEMICAL_COVERAGE_MAXIMUM=$patch_max"
        echo "ANCHOR_REALIZATION_STARTED=false"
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
        echo "CHEMISTRY_SHA256=$chemistry_sha"
        echo "CHEMISTRY=$chemistry_path"
        echo "NEXT=F26D_BIND_CURRENT_PACKING_AUTHORITIES_AND_BUILD_ANCHOR_REALIZATION"
        echo "RESULT=$result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
