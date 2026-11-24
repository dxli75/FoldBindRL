#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26F
#
# Materialize the dry-run-validated mixed terminal evaluation for the current
# 5-candidate F22 portfolio.
#
# Safety:
# - no Anchor rerun
# - no ESMFold / Boltz2
# - no MCTS backup / tree mutation
# - no RL replay / training / promotion
# - no source/config modification
# - fail closed on provenance/config/content-address/status mismatch
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F26F_write_frozen_mixed_terminal_evaluations.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local monomer_sha="58175867873605a1d65f8fe338d64fb7fd269df1de5b7b7aff68e606908e5470"
    local interface_sha="2197932b8aa05b355d4ace0587c90336d1f47f1440bad420f1bf8ac0a003b237"
    local validity_sha="334d2c3ff665da0c163f0a1cb61b593e9e61d578337639c8dea6e9abf3574df0"
    local chemistry_sha="7fdae7ddde19845dbbc80dfacacd773e15ba7b8a2f216136530a7c28fefdc140"
    local anchor_sha="2c7def3d116c741699a957b59a3d7bd40abc8467659398101fcd4c037594eb05"
    local reward_config_fp="9ba9e72b67ed01317fedc8613389a01beaa7eac9d4706b895911f8182ccff03b"
    local structure_gate_config_fp="f9947e2cc3aeeac4f03a21b3240b2914083c86c8532d49b89e783ab2c526f675"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local monomer="$project/cache/mcts_portfolio_monomer_gates/$monomer_sha.json"
    local interface="$project/cache/mcts_portfolio_complex_interface_evidence/$interface_sha.json"
    local validity="$project/cache/mcts_portfolio_complex_validity_gates/$validity_sha.json"
    local chemistry="$project/cache/mcts_portfolio_interface_chemistry/$chemistry_sha.json"
    local anchor="$project/cache/mcts_portfolio_anchor_realization/$anchor_sha.json"
    local workplan="$project/cache/terminal_workplans/9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be.json"

    local cli="$project/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"
    local evaluator_src="$project/src/foldbindrl/terminal/portfolio_terminal_evaluator.py"
    local metric_src="$project/src/foldbindrl/terminal/production_terminal_evaluator.py"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local registry="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"

    local preflight="$tmp/120F26F_preflight.json"
    local result="$tmp/120F26F_terminal_evaluation_result.json"
    local stderr_file="$tmp/120F26F_terminal_evaluation.stderr"
    local report="$tmp/120F26F_terminal_evaluation_report.json"
    local log="$tmp/120F26F_terminal_evaluation.log"
    local summary="$tmp/120F26F_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$stderr_file"
    : > "$summary"

    local rc=0
    for p in \
        "$python_bin" "$portfolio" "$monomer" "$interface" "$validity" \
        "$chemistry" "$anchor" "$workplan" "$cli" "$evaluator_src" \
        "$metric_src" "$checkpoint" "$registry"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26F_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "TERMINAL_EVALUATION_WRITTEN=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local portfolio_before monomer_before interface_before validity_before
    local chemistry_before anchor_before workplan_before cli_before evaluator_before
    local metric_before checkpoint_before registry_before

    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    monomer_before="$(sha256sum "$monomer" | awk '{print $1}')"
    interface_before="$(sha256sum "$interface" | awk '{print $1}')"
    validity_before="$(sha256sum "$validity" | awk '{print $1}')"
    chemistry_before="$(sha256sum "$chemistry" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor" | awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    cli_before="$(sha256sum "$cli" | awk '{print $1}')"
    evaluator_before="$(sha256sum "$evaluator_src" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric_src" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"
    registry_before="$(sha256sum "$registry" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$portfolio" "$monomer" "$interface" "$validity" "$chemistry" "$anchor" \
      "$workplan" "$reward_config_fp" "$structure_gate_config_fp" "$preflight" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import sha256_file
from foldbindrl.terminal.production_terminal_evaluator import ProductionTerminalMetricConfig

(
    portfolio_p,
    monomer_p,
    interface_p,
    validity_p,
    chemistry_p,
    anchor_p,
    workplan_p,
) = map(Path, sys.argv[1:8])
expected_reward_fp = sys.argv[8]
expected_structure_gate_fp = sys.argv[9]
out_p = Path(sys.argv[10])

def load(path):
    return json.loads(path.read_text(encoding="utf-8"))

def require_content_addressed(path):
    if not path.is_file():
        raise SystemExit("F26F_ARTIFACT_MISSING:" + str(path))
    if len(path.stem) != 64:
        raise SystemExit("F26F_ARTIFACT_STEM_NOT_SHA256:" + str(path))
    if sha256_file(path) != path.stem:
        raise SystemExit("F26F_CONTENT_ADDRESS_MISMATCH:" + str(path))

for p in (portfolio_p, monomer_p, interface_p, validity_p, chemistry_p, anchor_p, workplan_p):
    require_content_addressed(p)

portfolio = load(portfolio_p)
monomer = load(monomer_p)
interface = load(interface_p)
validity = load(validity_p)
chemistry = load(chemistry_p)
anchor = load(anchor_p)
workplan = load(workplan_p)

checks = {
    "MONOMER_FROM_PORTFOLIO": monomer.get("source_portfolio_sha256") == portfolio_p.stem,
    "INTERFACE_FROM_MONOMER": interface.get("source_monomer_gate_sha256") == monomer_p.stem,
    "VALIDITY_FROM_INTERFACE": validity.get("source_interface_evidence_sha256") == interface_p.stem,
    "CHEMISTRY_FROM_VALIDITY": chemistry.get("source_validity_gate_sha256") == validity_p.stem,
    "ANCHOR_FROM_CHEMISTRY": anchor.get("source_chemistry_artifact_sha256") == chemistry_p.stem,
    "ANCHOR_FROM_VALIDITY": anchor.get("source_validity_gate_sha256") == validity_p.stem,
}
if not all(checks.values()):
    raise SystemExit("F26F_PROVENANCE_CHAIN_FAILED:" + json.dumps(checks, sort_keys=True))

if int(portfolio.get("selected_candidate_count", -1)) != 5:
    raise SystemExit("F26F_PORTFOLIO_COUNT_DIFFERS")
if int(monomer.get("candidate_count", -1)) != 5:
    raise SystemExit("F26F_MONOMER_COUNT_DIFFERS")
if int(interface.get("candidate_count", -1)) != 2:
    raise SystemExit("F26F_INTERFACE_COUNT_DIFFERS")
if int(validity.get("candidate_count", -1)) != 2 or int(validity.get("validity_pass_count", -1)) != 2:
    raise SystemExit("F26F_VALIDITY_COUNTS_DIFFER")
if int(chemistry.get("candidate_count", -1)) != 2:
    raise SystemExit("F26F_CHEMISTRY_COUNT_DIFFERS")
if int(anchor.get("candidate_count", -1)) != 2:
    raise SystemExit("F26F_ANCHOR_COUNT_DIFFERS")
if anchor.get("anchor_realization_status") != "COMPLETE":
    raise SystemExit("F26F_ANCHOR_NOT_COMPLETE")
if anchor.get("terminal_packing_evidence_mode") != "ON_DEMAND_DETERMINISTIC_REPLAY":
    raise SystemExit("F26F_ANCHOR_PACKING_MODE_DIFFERS")
if int(anchor.get("on_demand_terminal_replay_count", 0)) != 2:
    raise SystemExit("F26F_ANCHOR_REPLAY_COUNT_DIFFERS")

for label, doc in (
    ("PORTFOLIO", portfolio), ("MONOMER", monomer), ("INTERFACE", interface),
    ("VALIDITY", validity), ("CHEMISTRY", chemistry), ("ANCHOR", anchor),
):
    if int(doc.get("native_terminal_tree_backup_count", 0)) != 0:
        raise SystemExit("F26F_" + label + "_ALREADY_HAS_NATIVE_BACKUP")
    if int(doc.get("rl_replay_record_count", 0)) != 0:
        raise SystemExit("F26F_" + label + "_ALREADY_HAS_RL_REPLAY")

if str(workplan.get("metric_config_fingerprint", "")) != expected_structure_gate_fp:
    raise SystemExit("F26F_STRUCTURE_GATE_CONFIG_AUTHORITY_DIFFERS")

cfg = ProductionTerminalMetricConfig()
cfg.validate()
if cfg.fingerprint != expected_reward_fp:
    raise SystemExit("F26F_TERMINAL_REWARD_CONFIG_AUTHORITY_DIFFERS:" + cfg.fingerprint)

payload = {
    "status": "PASS",
    "contract": "stage-120f26f-preflight-v1",
    "candidate_count": 5,
    "complex_candidate_count": 2,
    "validity_pass_count": 2,
    "anchor_terminal_replay_count": 2,
    "structure_gate_metric_config_fingerprint": expected_structure_gate_fp,
    "terminal_reward_metric_config_fingerprint": expected_reward_fp,
    "provenance_checks": checks,
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
out_p.write_text(json.dumps(payload, ensure_ascii=False, sort_keys=True, indent=2) + "\n", encoding="utf-8")

print("F26F_PREFLIGHT=PASS")
print("CANDIDATE_COUNT=5")
print("COMPLEX_PASS_CANDIDATE_COUNT=2")
print("STRUCTURE_GATE_CONFIG_FINGERPRINT=" + expected_structure_gate_fp)
print("TERMINAL_REWARD_CONFIG_FINGERPRINT=" + expected_reward_fp)
print("MCTS_BACKUP_STARTED=false")
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26F_STATUS=FAIL"
            echo "REASON=TERMINAL_MAPPING_PREFLIGHT_FAILED"
            echo "TERMINAL_EVALUATION_WRITTEN=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "PREFLIGHT=$preflight"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" "$cli" \
      --project-root "$project" \
      --portfolio-artifact "$portfolio" \
      --monomer-gate-artifact "$monomer" \
      --interface-evidence-artifact "$interface" \
      --validity-gate-artifact "$validity" \
      --chemistry-artifact "$chemistry" \
      --anchor-realization-artifact "$anchor" \
      --expected-candidate-count 5 \
      --write \
      > "$result" 2> "$stderr_file" || rc=$?

    if [ "$rc" -ne 0 ]; then
        local reason
        reason="$("$python_bin" - "$result" <<'PY'
import json, pathlib, sys
p=pathlib.Path(sys.argv[1])
try:
    d=json.loads(p.read_text(encoding="utf-8"))
    print(d.get("reason","UNKNOWN"))
except Exception:
    print("UNKNOWN")
PY
)"
        {
            echo "STAGE_120F26F_STATUS=FAIL"
            echo "REASON=TERMINAL_EVALUATOR_EXECUTION_FAILED"
            echo "TERMINAL_RUNTIME_REASON=$reason"
            echo "TERMINAL_EVALUATION_WRITTEN=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$result"
            echo "STDERR=$stderr_file"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
      "$result" "$report" "$portfolio_sha" "$monomer_sha" "$interface_sha" \
      "$validity_sha" "$chemistry_sha" "$anchor_sha" "$reward_config_fp" \
      >> "$log" 2>&1 <<'PY' || rc=$?
import hashlib
import json
import math
import sys
from collections import Counter
from pathlib import Path

result_p = Path(sys.argv[1])
report_p = Path(sys.argv[2])
portfolio_sha, monomer_sha, interface_sha, validity_sha, chemistry_sha, anchor_sha, reward_fp = sys.argv[3:]

def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()

env = json.loads(result_p.read_text(encoding="utf-8"))
if env.get("status") != "PASS":
    raise SystemExit("F26F_RESULT_NOT_PASS")
if int(env.get("candidate_count", -1)) != 5:
    raise SystemExit("F26F_RESULT_CANDIDATE_COUNT_DIFFERS")
if int(env.get("rewarded_candidate_count", -1)) != 2:
    raise SystemExit("F26F_RESULT_REWARDED_COUNT_DIFFERS")
if int(env.get("backup_ready_count", -1)) != 5:
    raise SystemExit("F26F_RESULT_BACKUP_READY_COUNT_DIFFERS")
if env.get("terminal_metric_mapping_status") != "FROZEN":
    raise SystemExit("F26F_RESULT_METRIC_STATUS_DIFFERS")
if env.get("production_terminal_evaluator_status") != "COMPLETE":
    raise SystemExit("F26F_RESULT_EVALUATOR_STATUS_DIFFERS")
if env.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise SystemExit("F26F_RESULT_BACKUP_STATUS_DIFFERS")
if int(env.get("native_terminal_tree_backup_count", -1)) != 0:
    raise SystemExit("F26F_RESULT_ALREADY_HAS_NATIVE_BACKUP")
if int(env.get("rl_replay_record_count", -1)) != 0:
    raise SystemExit("F26F_RESULT_ALREADY_HAS_RL_REPLAY")
if env.get("roundtrip_verified") is not True:
    raise SystemExit("F26F_RESULT_ROUNDTRIP_NOT_VERIFIED")

artifact_sha = str(env.get("artifact_sha256", ""))
cache_path = Path(str(env.get("cache_path", ""))).resolve()
if len(artifact_sha) != 64 or not cache_path.is_file():
    raise SystemExit("F26F_TERMINAL_ARTIFACT_POINTER_MISSING")
if cache_path.stem != artifact_sha or sha256_file(cache_path) != artifact_sha:
    raise SystemExit("F26F_TERMINAL_ARTIFACT_CONTENT_ADDRESS_DIFFERS")

doc = json.loads(cache_path.read_text(encoding="utf-8"))
if doc.get("contract") != "mcts-portfolio-terminal-evaluation-v1":
    raise SystemExit("F26F_TERMINAL_CONTRACT_DIFFERS")
for field, expected in (
    ("source_portfolio_sha256", portfolio_sha),
    ("source_monomer_gate_sha256", monomer_sha),
    ("source_interface_evidence_sha256", interface_sha),
    ("source_validity_gate_sha256", validity_sha),
    ("source_chemistry_artifact_sha256", chemistry_sha),
    ("source_anchor_realization_sha256", anchor_sha),
    ("metric_config_fingerprint", reward_fp),
):
    if doc.get(field) != expected:
        raise SystemExit("F26F_PROVENANCE_FIELD_DIFFERS:" + field)

if int(doc.get("candidate_count", -1)) != 5:
    raise SystemExit("F26F_ARTIFACT_CANDIDATE_COUNT_DIFFERS")
if int(doc.get("rewarded_candidate_count", -1)) != 2:
    raise SystemExit("F26F_ARTIFACT_REWARDED_COUNT_DIFFERS")
if int(doc.get("backup_ready_count", -1)) != 5:
    raise SystemExit("F26F_ARTIFACT_BACKUP_READY_COUNT_DIFFERS")
if int(doc.get("native_terminal_tree_backup_count", -1)) != 0:
    raise SystemExit("F26F_ARTIFACT_ALREADY_HAS_NATIVE_BACKUP")
if int(doc.get("rl_replay_record_count", -1)) != 0:
    raise SystemExit("F26F_ARTIFACT_ALREADY_HAS_RL_REPLAY")
if doc.get("terminal_metric_mapping_status") != "FROZEN":
    raise SystemExit("F26F_ARTIFACT_METRIC_STATUS_DIFFERS")
if doc.get("production_terminal_evaluator_status") != "COMPLETE":
    raise SystemExit("F26F_ARTIFACT_EVALUATOR_STATUS_DIFFERS")
if doc.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise SystemExit("F26F_ARTIFACT_BACKUP_STATUS_DIFFERS")

decisions = doc.get("decisions")
if not isinstance(decisions, list) or len(decisions) != 5:
    raise SystemExit("F26F_DECISION_INVENTORY_DIFFERS")
if len({str(x.get("candidate_id", "")) for x in decisions}) != 5:
    raise SystemExit("F26F_DECISION_CANDIDATE_IDS_DUPLICATED")
if len({str(x.get("decision_fingerprint", "")) for x in decisions}) != 5:
    raise SystemExit("F26F_DECISION_FINGERPRINTS_DUPLICATED")

counts = Counter(str(x.get("terminal_status", "")) for x in decisions)
if counts != Counter({"FAIL_MONOMER_GATE": 3, "PASS_REWARD_READY": 2}):
    raise SystemExit("F26F_TERMINAL_STATUS_COUNTS_DIFFER:" + json.dumps(dict(counts), sort_keys=True))

hard_fail = [x for x in decisions if x["terminal_status"] == "FAIL_MONOMER_GATE"]
rewarded = [x for x in decisions if x["terminal_status"] == "PASS_REWARD_READY"]

for row in hard_fail:
    if float(row.get("terminal_reward", 1.0)) != 0.0:
        raise SystemExit("F26F_HARD_FAIL_REWARD_NOT_ZERO")
    if float(row.get("backup_value", 0.0)) != -1.0:
        raise SystemExit("F26F_HARD_FAIL_BACKUP_NOT_MINUS_ONE")
    if row.get("failure_stage") != "MONOMER":
        raise SystemExit("F26F_HARD_FAIL_STAGE_DIFFERS")
    if row.get("backup_ready") is not True or row.get("backup_applied") is not False:
        raise SystemExit("F26F_HARD_FAIL_BACKUP_STATE_DIFFERS")

reward_values = []
backup_values = []
for row in rewarded:
    reward = float(row["terminal_reward"])
    backup = float(row["backup_value"])
    if not (0.0 <= reward <= 1.0):
        raise SystemExit("F26F_REWARD_OUTSIDE_ZERO_ONE")
    if not (-1.0 <= backup <= 1.0):
        raise SystemExit("F26F_BACKUP_OUTSIDE_MINUS_ONE_ONE")
    if not math.isclose(backup, 2.0 * reward - 1.0, abs_tol=1e-12):
        raise SystemExit("F26F_REWARD_BACKUP_MAPPING_DIFFERS")
    metrics = row.get("terminal_metrics")
    if not isinstance(metrics, dict) or metrics.get("metric_config_fingerprint") != reward_fp:
        raise SystemExit("F26F_REWARDED_METRIC_AUTHORITY_DIFFERS")
    if row.get("backup_ready") is not True or row.get("backup_applied") is not False:
        raise SystemExit("F26F_REWARDED_BACKUP_STATE_DIFFERS")
    reward_values.append(reward)
    backup_values.append(backup)

report = {
    "status": "PASS",
    "contract": "stage-120f26f-terminal-evaluation-audit-v1",
    "artifact_sha256": artifact_sha,
    "cache_path": str(cache_path),
    "candidate_count": 5,
    "terminal_status_counts": dict(sorted(counts.items())),
    "hard_fail_monomer_count": 3,
    "rewarded_candidate_count": 2,
    "backup_ready_count": 5,
    "backup_applied_count": 0,
    "terminal_reward_metric_config_fingerprint": reward_fp,
    "rewarded_terminal_rewards": sorted(reward_values),
    "rewarded_backup_values": sorted(backup_values),
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
    "exactly_once_backup_status": "PENDING_LEDGER_COMMIT",
}
report_p.write_text(json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n", encoding="utf-8")

print("F26F_POST_AUDIT=PASS")
print("TERMINAL_EVALUATION_SHA256=" + artifact_sha)
print("TERMINAL_EVALUATION=" + str(cache_path))
print("TERMINAL_STATUS_FAIL_MONOMER_GATE=3")
print("TERMINAL_STATUS_PASS_REWARD_READY=2")
print("BACKUP_READY_COUNT=5")
print("BACKUP_APPLIED_COUNT=0")
print("TERMINAL_REWARD_MINIMUM=" + str(min(reward_values)))
print("TERMINAL_REWARD_MAXIMUM=" + str(max(reward_values)))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26F_STATUS=FAIL"
            echo "REASON=TERMINAL_EVALUATION_POST_AUDIT_FAILED"
            echo "TERMINAL_EVALUATION_WRITTEN=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "RESULT=$result"
            echo "REPORT=$report"
            echo "STDERR=$stderr_file"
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

    check_same portfolio "$portfolio" "$portfolio_before"
    check_same monomer "$monomer" "$monomer_before"
    check_same interface "$interface" "$interface_before"
    check_same validity "$validity" "$validity_before"
    check_same chemistry "$chemistry" "$chemistry_before"
    check_same anchor "$anchor" "$anchor_before"
    check_same workplan "$workplan" "$workplan_before"
    check_same cli "$cli" "$cli_before"
    check_same evaluator "$evaluator_src" "$evaluator_before"
    check_same metric "$metric_src" "$metric_before"
    check_same checkpoint "$checkpoint" "$checkpoint_before"
    check_same registry "$registry" "$registry_before"

    if [ "$immutable_fail" -ne 0 ]; then
        {
            echo "STAGE_120F26F_STATUS=FAIL"
            echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
            echo "TERMINAL_EVALUATION_WRITTEN=true"
            echo "MCTS_BACKUP_STARTED=false"
            echo "RL_REPLAY_STARTED=false"
            echo "TRAINING_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local terminal_sha terminal_path reward_min reward_max
    terminal_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["artifact_sha256"])' "$report")"
    terminal_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["cache_path"])' "$report")"
    reward_min="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(min(d["rewarded_terminal_rewards"]))' "$report")"
    reward_max="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(max(d["rewarded_terminal_rewards"]))' "$report")"

    {
        echo "STAGE_120F26F_STATUS=PASS"
        echo "TERMINAL_EVALUATION_WRITTEN=true"
        echo "TERMINAL_EVALUATION_SHA256=$terminal_sha"
        echo "TERMINAL_EVALUATION=$terminal_path"
        echo "CANDIDATE_COUNT=5"
        echo "FAIL_MONOMER_GATE_COUNT=3"
        echo "PASS_REWARD_READY_COUNT=2"
        echo "BACKUP_READY_COUNT=5"
        echo "BACKUP_APPLIED_COUNT=0"
        echo "TERMINAL_REWARD_MINIMUM=$reward_min"
        echo "TERMINAL_REWARD_MAXIMUM=$reward_max"
        echo "STRUCTURE_GATE_CONFIG_FINGERPRINT=$structure_gate_config_fp"
        echo "TERMINAL_REWARD_CONFIG_FINGERPRINT=$reward_config_fp"
        echo "TERMINAL_METRIC_MAPPING_STATUS=FROZEN"
        echo "EXACTLY_ONCE_BACKUP_STATUS=PENDING_LEDGER_COMMIT"
        echo "MCTS_BACKUP_STARTED=false"
        echo "RL_REPLAY_STARTED=false"
        echo "TRAINING_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_CONTRACT_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "PREFLIGHT=$preflight"
        echo "REPORT=$report"
        echo "LOG=$log"
        echo "NEXT=120F27_EXACTLY_ONCE_NATIVE_TERMINAL_BACKUP"
    } | tee "$summary"

    return 0
}

main "$@"
