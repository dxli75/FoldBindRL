#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26B
#
# Current expanded-wave post-Boltz2 evaluation:
#   current Boltz2 run
#     -> MCTS portfolio complex-interface evidence
#     -> frozen non-compensatory complex-validity gate
#
# This stage deliberately stops BEFORE interface chemistry / anchor realization
# so that the exact validity-pass count determines the scientifically legal
# next branch:
#   pass_count == 0  -> zero-pass hard-gate terminal mapping
#   pass_count > 0   -> chemistry -> anchor -> frozen terminal mapping
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26B_build_current_complex_interface_and_validity_gate.sh
#
# No ESMFold, no Boltz2 inference, no AF3, no MCTS backup, no RL update.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local monomer_gate_sha="58175867873605a1d65f8fe338d64fb7fd269df1de5b7b7aff68e606908e5470"
    local boltz_workplan_sha="1c4308f7019206c970438efa20bd024666c2752c0586bef74bea1a9b2c98a8fb"
    local boltz_run_sha="71ea9a0b875297420c8aacd2366a0f5a4e79835d1355195590d32400c305edd3"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local monomer_gate="$project/cache/mcts_portfolio_monomer_gates/$monomer_gate_sha.json"
    local boltz_workplan="$project/cache/boltz2_complex_workplans/$boltz_workplan_sha.json"
    local boltz_run="$project/cache/boltz2_complex_runs/$boltz_run_sha.json"

    local target_manifest="$project/resources/targets/$target_id/manifests/target_manifest.json"
    local target_patch="$project/resources/target_patches/$target_id/design_patch.yaml"

    local interface_cli="$project/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py"
    local validity_cli="$project/scripts/data/cache_mcts_portfolio_complex_validity_gate.py"

    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local interface_result="$log_root/120F26B_current_complex_interface_evidence.json"
    local interface_stderr="$log_root/120F26B_current_complex_interface_evidence.stderr"
    local validity_result="$log_root/120F26B_current_complex_validity_gate.json"
    local validity_stderr="$log_root/120F26B_current_complex_validity_gate.stderr"
    local report="$log_root/120F26B_build_current_complex_interface_and_validity_gate.report.txt"
    local summary="$log_root/120F26B_SUMMARY.txt"
    local log_file="$log_root/120F26B_build_current_complex_interface_and_validity_gate.log"

    local preflight_rc=0 interface_rc=0 validity_rc=0 audit_rc=0

    mkdir -p "$log_root"
    : > "$interface_stderr"
    : > "$validity_stderr"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$portfolio" "$monomer_gate" \
        "$boltz_workplan" "$boltz_run" \
        "$target_manifest" "$target_patch" \
        "$interface_cli" "$validity_cli" \
        "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26B_STATUS=FAIL"
            echo "RC=122611"
            echo "REASON=F26B_PREREQUISITE_MISSING"
            echo "COMPLEX_INTERFACE_STARTED=false"
            echo "COMPLEX_VALIDITY_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local portfolio_before gate_before workplan_before run_before manifest_before patch_before interface_cli_before validity_cli_before pointer_before checkpoint_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    gate_before="$(sha256sum "$monomer_gate" | awk '{print $1}')"
    workplan_before="$(sha256sum "$boltz_workplan" | awk '{print $1}')"
    run_before="$(sha256sum "$boltz_run" | awk '{print $1}')"
    manifest_before="$(sha256sum "$target_manifest" | awk '{print $1}')"
    patch_before="$(sha256sum "$target_patch" | awk '{print $1}')"
    interface_cli_before="$(sha256sum "$interface_cli" | awk '{print $1}')"
    validity_cli_before="$(sha256sum "$validity_cli" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Fail-closed lineage preflight before creating new evidence.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$portfolio" "$monomer_gate" "$boltz_workplan" "$boltz_run" \
        "$portfolio_sha" "$monomer_gate_sha" "$boltz_workplan_sha" "$boltz_run_sha" \
        >> "$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

(
    portfolio_s, gate_s, workplan_s, run_s,
    portfolio_sha, gate_sha, workplan_sha, run_sha,
) = sys.argv[1:]

def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

for path, expected in (
    (portfolio_s, portfolio_sha),
    (gate_s, gate_sha),
    (workplan_s, workplan_sha),
    (run_s, run_sha),
):
    if sha256(path) != expected:
        raise SystemExit(f"F26B_PREFLIGHT_HASH_DIFFERS:{path}")

portfolio = load(portfolio_s)
gate = load(gate_s)
workplan = load(workplan_s)
run = load(run_s)

checks = {
    "portfolio_target": (portfolio.get("target_id"), "pdl1_generic_v1"),
    "gate_contract": (
        gate.get("contract"),
        "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    ),
    "gate_portfolio": (gate.get("source_portfolio_sha256"), portfolio_sha),
    "gate_candidates": (int(gate.get("candidate_count", -1)), 5),
    "gate_pass": (int(gate.get("monomer_gate_pass_count", -1)), 2),
    "gate_fail": (int(gate.get("monomer_gate_fail_count", -1)), 3),
    "workplan_contract": (
        workplan.get("contract"),
        "boltz2-complex-execution-workplan-v1",
    ),
    "workplan_gate": (
        workplan.get("mcts_portfolio_monomer_gate_sha256"), gate_sha,
    ),
    "workplan_tasks": (int(workplan.get("task_count", -1)), 2),
    "run_contract": (run.get("contract"), "boltz2-complex-batch-run-v1"),
    "run_workplan": (run.get("boltz2_workplan_sha256"), workplan_sha),
    "run_tasks": (int(run.get("total_workplan_task_count", -1)), 2),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F26B_PREFLIGHT_DIFFERS:{label}:actual={actual!r}:expected={expected!r}"
        )

# Boltz2 candidate inventory must equal monomer-pass inventory exactly.
rows = gate.get("results", [])
if not isinstance(rows, list) or len(rows) != 5:
    raise SystemExit("F26B_GATE_RESULT_INVENTORY_DIFFERS")

def passed(row):
    if "passed" in row:
        return bool(row["passed"])
    if "monomer_gate_pass" in row:
        return bool(row["monomer_gate_pass"])
    failures = row.get("failure_reasons", row.get("failures", []))
    return isinstance(failures, list) and not failures

monomer_pass = {
    str(row["candidate_id"]) for row in rows if passed(row)
}
task_candidates = {
    str(cid)
    for task in workplan.get("tasks", [])
    for cid in task.get("candidate_ids", [])
}
if len(monomer_pass) != 2 or task_candidates != monomer_pass:
    raise SystemExit("F26B_MONOMER_PASS_BOLTZ2_CANDIDATE_SET_DIFFERS")

print("F26B_LINEAGE_PREFLIGHT=PASS")
print("F26B_MONOMER_PASS_CANDIDATE_COUNT=2")
print("F26B_MONOMER_FAIL_TERMINAL_NEGATIVE_COUNT=3")
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26B_STATUS=FAIL"
            echo "RC=122612"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=CURRENT_TERMINAL_LINEAGE_PREFLIGHT_FAILED"
            echo "COMPLEX_INTERFACE_STARTED=false"
            echo "COMPLEX_VALIDITY_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # 1) Current MCTS portfolio complex-interface evidence.
    PYTHONPATH="$project/src" \
    "$python_bin" "$interface_cli" \
        --project-root "$project" \
        --boltz-run-artifact "$boltz_run" \
        --boltz-workplan "$boltz_workplan" \
        --monomer-gate-artifact "$monomer_gate" \
        --target-manifest "$target_manifest" \
        --target-patch "$target_patch" \
        --expected-candidate-count 2 \
        --write \
        > "$interface_result" \
        2> "$interface_stderr" || interface_rc=$?

    if [ "$interface_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26B_STATUS=FAIL"
            echo "RC=122613"
            echo "INTERFACE_RC=$interface_rc"
            echo "REASON=CURRENT_COMPLEX_INTERFACE_EVIDENCE_FAILED"
            echo "COMPLEX_VALIDITY_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "INTERFACE_RESULT=$interface_result"
            echo "INTERFACE_STDERR=$interface_stderr"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local interface_sha interface_path
    interface_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$interface_result")"
    interface_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$interface_result")"

    # 2) Frozen non-compensatory complex-validity gate.
    PYTHONPATH="$project/src" \
    "$python_bin" "$validity_cli" \
        --project-root "$project" \
        --interface-evidence-artifact "$interface_path" \
        --expected-candidate-count 2 \
        --write \
        > "$validity_result" \
        2> "$validity_stderr" || validity_rc=$?

    local portfolio_after gate_after workplan_after run_after manifest_after patch_after interface_cli_after validity_cli_after pointer_after checkpoint_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    gate_after="$(sha256sum "$monomer_gate" | awk '{print $1}')"
    workplan_after="$(sha256sum "$boltz_workplan" | awk '{print $1}')"
    run_after="$(sha256sum "$boltz_run" | awk '{print $1}')"
    manifest_after="$(sha256sum "$target_manifest" | awk '{print $1}')"
    patch_after="$(sha256sum "$target_patch" | awk '{print $1}')"
    interface_cli_after="$(sha256sum "$interface_cli" | awk '{print $1}')"
    validity_cli_after="$(sha256sum "$validity_cli" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$interface_result" "$validity_result" \
        "$portfolio_sha" "$monomer_gate_sha" "$boltz_workplan_sha" "$boltz_run_sha" \
        "$interface_sha" \
        "$portfolio_before" "$portfolio_after" \
        "$gate_before" "$gate_after" \
        "$workplan_before" "$workplan_after" \
        "$run_before" "$run_after" \
        "$manifest_before" "$manifest_after" \
        "$patch_before" "$patch_after" \
        "$interface_cli_before" "$interface_cli_after" \
        "$validity_cli_before" "$validity_cli_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$validity_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    interface_result_s,
    validity_result_s,
    portfolio_sha,
    monomer_gate_sha,
    boltz_workplan_sha,
    boltz_run_sha,
    interface_sha,
    portfolio_before, portfolio_after,
    gate_before, gate_after,
    workplan_before, workplan_after,
    run_before, run_after,
    manifest_before, manifest_after,
    patch_before, patch_after,
    interface_cli_before, interface_cli_after,
    validity_cli_before, validity_cli_after,
    pointer_before, pointer_after,
    checkpoint_before, checkpoint_after,
    validity_rc_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
interface_result_path = Path(interface_result_s).resolve()
validity_result_path = Path(validity_result_s).resolve()
validity_rc = int(validity_rc_s)

for label, before, after in (
    ("PORTFOLIO", portfolio_before, portfolio_after),
    ("MONOMER_GATE", gate_before, gate_after),
    ("BOLTZ_WORKPLAN", workplan_before, workplan_after),
    ("BOLTZ_RUN", run_before, run_after),
    ("TARGET_MANIFEST", manifest_before, manifest_after),
    ("TARGET_PATCH", patch_before, patch_after),
    ("INTERFACE_CLI", interface_cli_before, interface_cli_after),
    ("VALIDITY_CLI", validity_cli_before, validity_cli_after),
    ("ACTIVE_POINTER", pointer_before, pointer_after),
    ("ACTIVE_CHECKPOINT", checkpoint_before, checkpoint_after),
):
    if before != after:
        raise SystemExit(f"F26B_IMMUTABLE_INPUT_CHANGED:{label}")

print("F26B_IMMUTABLE_INPUTS=PASS")

if validity_rc != 0:
    raise SystemExit(f"F26B_VALIDITY_CLI_FAILED:rc={validity_rc}")

def load(path):
    return json.loads(Path(path).read_text(encoding="utf-8"))

def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()

interface_env = load(interface_result_path)
validity_env = load(validity_result_path)

# Result envelopes.
if interface_env.get("status") != "PASS":
    raise SystemExit("F26B_INTERFACE_ENVELOPE_NOT_PASS")
if int(interface_env.get("candidate_count", -1)) != 2:
    raise SystemExit("F26B_INTERFACE_CANDIDATE_COUNT_DIFFERS")
if interface_env.get("complex_interface_geometry_status") != "COMPLETE":
    raise SystemExit("F26B_INTERFACE_GEOMETRY_NOT_COMPLETE")
if interface_env.get("candidate_provenance_status") != "CURRENT_MCTS_WORKPLAN_BOUND":
    raise SystemExit("F26B_INTERFACE_PROVENANCE_STATUS_DIFFERS")

if validity_env.get("status") != "PASS":
    raise SystemExit("F26B_VALIDITY_ENVELOPE_NOT_PASS")
candidate_count = int(validity_env.get("candidate_count", -1))
passed = int(validity_env.get("validity_pass_count", -1))
failed = int(validity_env.get("validity_fail_count", -1))
if candidate_count != 2 or passed < 0 or failed < 0 or passed + failed != 2:
    raise SystemExit(
        f"F26B_VALIDITY_ACCOUNTING_DIFFERS:"
        f"candidate={candidate_count}:pass={passed}:fail={failed}"
    )
if validity_env.get("thresholds_frozen_for_validity_gate") is not True:
    raise SystemExit("F26B_VALIDITY_THRESHOLDS_NOT_FROZEN")

# Interface content-addressed core.
interface_digest = str(interface_env.get("artifact_sha256", ""))
if interface_digest != interface_sha or not re.fullmatch(r"[0-9a-f]{64}", interface_digest):
    raise SystemExit("F26B_INTERFACE_SHA_DIFFERS")
interface_core_path = Path(str(interface_env.get("cache_path", ""))).resolve()
expected_interface = (
    project / "cache/mcts_portfolio_complex_interface_evidence"
    / f"{interface_digest}.json"
).resolve()
if interface_core_path != expected_interface or not interface_core_path.is_file():
    raise SystemExit("F26B_INTERFACE_CORE_PATH_DIFFERS")
if sha256(interface_core_path) != interface_digest:
    raise SystemExit("F26B_INTERFACE_CORE_HASH_DIFFERS")

interface = load(interface_core_path)
interface_checks = {
    "contract": (
        interface.get("contract"),
        "mcts-portfolio-complex-interface-evidence-v1",
    ),
    "source_boltz_run_sha256": (
        interface.get("source_boltz_run_sha256"), boltz_run_sha,
    ),
    "source_boltz_workplan_sha256": (
        interface.get("source_boltz_workplan_sha256"), boltz_workplan_sha,
    ),
    "source_monomer_gate_sha256": (
        interface.get("source_monomer_gate_sha256"), monomer_gate_sha,
    ),
    "source_portfolio_sha256": (
        interface.get("source_portfolio_sha256"), portfolio_sha,
    ),
    "candidate_count": (int(interface.get("candidate_count", -1)), 2),
    "complex_interface_geometry_status": (
        interface.get("complex_interface_geometry_status"), "COMPLETE",
    ),
    "candidate_provenance_status": (
        interface.get("candidate_provenance_status"),
        "CURRENT_MCTS_WORKPLAN_BOUND",
    ),
    "complex_validity_gate_status": (
        interface.get("complex_validity_gate_status"), "PENDING",
    ),
    "terminal_reward_status": (
        interface.get("terminal_reward_status"), "PENDING",
    ),
    "native_terminal_tree_backup_count": (
        int(interface.get("native_terminal_tree_backup_count", -1)), 0,
    ),
}
for label, (actual, expected) in interface_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F26B_INTERFACE_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

interface_rows = interface.get("results")
if not isinstance(interface_rows, list) or len(interface_rows) != 2:
    raise SystemExit("F26B_INTERFACE_RESULT_INVENTORY_DIFFERS")
interface_ids = [str(row.get("candidate_id", "")) for row in interface_rows]
if len(set(interface_ids)) != 2 or any(
    not re.fullmatch(r"[0-9a-f]{64}", cid) for cid in interface_ids
):
    raise SystemExit("F26B_INTERFACE_CANDIDATE_IDENTITY_DIFFERS")

# Validity content-addressed core.
validity_digest = str(validity_env.get("artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", validity_digest):
    raise SystemExit("F26B_VALIDITY_SHA_INVALID")
validity_core_path = Path(str(validity_env.get("cache_path", ""))).resolve()
expected_validity = (
    project / "cache/mcts_portfolio_complex_validity_gates"
    / f"{validity_digest}.json"
).resolve()
if validity_core_path != expected_validity or not validity_core_path.is_file():
    raise SystemExit("F26B_VALIDITY_CORE_PATH_DIFFERS")
if sha256(validity_core_path) != validity_digest:
    raise SystemExit("F26B_VALIDITY_CORE_HASH_DIFFERS")

validity = load(validity_core_path)
validity_checks = {
    "contract": (
        validity.get("contract"),
        "mcts-portfolio-complex-validity-gate-v1",
    ),
    "source_interface_evidence_sha256": (
        validity.get("source_interface_evidence_sha256"), interface_digest,
    ),
    "source_boltz_run_sha256": (
        validity.get("source_boltz_run_sha256"), boltz_run_sha,
    ),
    "source_boltz_workplan_sha256": (
        validity.get("source_boltz_workplan_sha256"), boltz_workplan_sha,
    ),
    "source_monomer_gate_sha256": (
        validity.get("source_monomer_gate_sha256"), monomer_gate_sha,
    ),
    "source_portfolio_sha256": (
        validity.get("source_portfolio_sha256"), portfolio_sha,
    ),
    "candidate_count": (int(validity.get("candidate_count", -1)), 2),
    "validity_pass_count": (
        int(validity.get("validity_pass_count", -1)), passed,
    ),
    "validity_fail_count": (
        int(validity.get("validity_fail_count", -1)), failed,
    ),
    "threshold_policy": (
        validity.get("threshold_policy"),
        "FROZEN_INSTALLED_STRUCTURE_REWARD_VALIDITY_THRESHOLDS",
    ),
    "thresholds_frozen_for_validity_gate": (
        validity.get("thresholds_frozen_for_validity_gate"), True,
    ),
    "gate_semantics": (
        validity.get("gate_semantics"),
        "NON_COMPENSATORY_CANDIDATE_COMPLEX_VALIDITY_NOT_AFFINITY",
    ),
    "native_terminal_tree_backup_count": (
        int(validity.get("native_terminal_tree_backup_count", -1)), 0,
    ),
}
for label, (actual, expected) in validity_checks.items():
    if actual != expected:
        raise SystemExit(
            f"F26B_VALIDITY_CORE_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

decisions = validity.get("decisions")
if not isinstance(decisions, list) or len(decisions) != 2:
    raise SystemExit("F26B_VALIDITY_DECISION_INVENTORY_DIFFERS")

status_counts = {"PASS": 0, "FAIL": 0}
for decision in decisions:
    status = str(decision.get("validity_status", ""))
    if status not in status_counts:
        raise SystemExit(f"F26B_VALIDITY_STATUS_INVALID:{status}")
    status_counts[status] += 1
    cid = str(decision.get("candidate_id", ""))
    if cid not in set(interface_ids):
        raise SystemExit("F26B_VALIDITY_CANDIDATE_NOT_IN_INTERFACE")
    reasons = decision.get("failure_reasons", [])
    backup_status = decision.get("native_terminal_backup_status")
    if status == "PASS":
        if reasons or backup_status != "PENDING_INTERFACE_CHEMISTRY":
            raise SystemExit("F26B_PASS_VALIDITY_STATE_DIFFERS")
    else:
        if not reasons or backup_status != "PENDING_HARD_GATE_BACKUP":
            raise SystemExit("F26B_FAIL_VALIDITY_STATE_DIFFERS")

if status_counts["PASS"] != passed or status_counts["FAIL"] != failed:
    raise SystemExit("F26B_VALIDITY_PER_CANDIDATE_ACCOUNTING_DIFFERS")

print("F26B_CURRENT_COMPLEX_INTERFACE_AUDIT=PASS")
print("F26B_CURRENT_COMPLEX_VALIDITY_AUDIT=PASS")
print(f"INTERFACE_EVIDENCE_SHA256={interface_digest}")
print(f"INTERFACE_EVIDENCE={interface_core_path}")
print(f"COMPLEX_VALIDITY_SHA256={validity_digest}")
print(f"COMPLEX_VALIDITY_GATE={validity_core_path}")
print(f"VALIDITY_PASS_COUNT={passed}")
print(f"VALIDITY_FAIL_COUNT={failed}")
print("VALIDITY_STATUS_COUNTS=" + json.dumps(status_counts, sort_keys=True))
for decision in sorted(decisions, key=lambda row: str(row.get("candidate_id", ""))):
    print(
        "VALIDITY_DECISION="
        + json.dumps(
            {
                "candidate_id": decision.get("candidate_id"),
                "validity_status": decision.get("validity_status"),
                "failure_reasons": decision.get("failure_reasons", []),
                "runtime_request_key": decision.get("runtime_request_key"),
                "native_terminal_backup_status": decision.get(
                    "native_terminal_backup_status"
                ),
            },
            sort_keys=True,
            separators=(",", ":"),
        )
    )
PY

    if [ "$validity_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F26B_STATUS=FAIL"
            echo "RC=122619"
            echo "VALIDITY_RC=$validity_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=CURRENT_COMPLEX_VALIDITY_OR_POST_AUDIT_FAILED"
            echo "MCTS_BACKUP_STARTED=false"
            echo "INTERFACE_RESULT=$interface_result"
            echo "VALIDITY_RESULT=$validity_result"
            echo "INTERFACE_STDERR=$interface_stderr"
            echo "VALIDITY_STDERR=$validity_stderr"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local validity_sha validity_path pass_count fail_count
    validity_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$validity_result")"
    validity_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$validity_result")"
    pass_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["validity_pass_count"])' "$validity_result")"
    fail_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["validity_fail_count"])' "$validity_result")"

    local next
    if [ "$pass_count" -eq 0 ]; then
        next="F26C_ZERO_PASS_TERMINAL_MAPPING_FOR_ALL_5_CANDIDATES"
    else
        next="F26C_BUILD_INTERFACE_CHEMISTRY_ANCHOR_AND_FULL_TERMINAL_MAPPING"
    fi

    {
        echo "STAGE_120F26B_STATUS=PASS"
        echo "CURRENT_COMPLEX_INTERFACE_EVIDENCE_COMPLETE=true"
        echo "CURRENT_COMPLEX_VALIDITY_GATE_COMPLETE=true"
        echo "FROZEN_NON_COMPENSATORY_COMPLEX_GATE_VERIFIED=true"
        echo "TERMINAL_CANDIDATE_COUNT=5"
        echo "MONOMER_HARD_GATE_NEGATIVE_COUNT=3"
        echo "COMPLEX_EVALUATED_CANDIDATE_COUNT=2"
        echo "VALIDITY_PASS_COUNT=$pass_count"
        echo "VALIDITY_FAIL_COUNT=$fail_count"
        echo "CHEMISTRY_STARTED=false"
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
        echo "INTERFACE_EVIDENCE_SHA256=$interface_sha"
        echo "INTERFACE_EVIDENCE=$interface_path"
        echo "COMPLEX_VALIDITY_SHA256=$validity_sha"
        echo "COMPLEX_VALIDITY_GATE=$validity_path"
        echo "NEXT=$next"
        echo "INTERFACE_RESULT=$interface_result"
        echo "VALIDITY_RESULT=$validity_result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
