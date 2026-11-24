#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26A
#
# Read-only contract audit for the post-Boltz2 terminal evaluation chain:
#   Boltz2 Complex Run
#     -> Complex Interface Evidence
#     -> Complex Validity Gate
#     -> Interface Chemistry
#     -> Anchor Realization
#     -> Frozen Terminal Reward Mapping
#
# It also verifies that the 3 Monomer-Gate failures remain terminal negatives
# and that only the 2 Monomer-PASS candidates own Boltz2 evidence.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26A_audit_complex_interface_terminal_evaluation_contracts.sh
#
# READ ONLY:
#   no ESMFold, no Boltz2 execution, no AF3, no MCTS backup, no RL update,
#   no source modification.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local monomer_gate_sha="58175867873605a1d65f8fe338d64fb7fd269df1de5b7b7aff68e606908e5470"
    local boltz_workplan_sha="1c4308f7019206c970438efa20bd024666c2752c0586bef74bea1a9b2c98a8fb"
    local boltz_run_sha="71ea9a0b875297420c8aacd2366a0f5a4e79835d1355195590d32400c305edd3"
    local metric_sha="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local monomer_gate="$project/cache/mcts_portfolio_monomer_gates/$monomer_gate_sha.json"
    local boltz_workplan="$project/cache/boltz2_complex_workplans/$boltz_workplan_sha.json"
    local boltz_run="$project/cache/boltz2_complex_runs/$boltz_run_sha.json"
    local metric_source="$project/cache/terminal_workplans/$metric_sha.json"
    local target_manifest="$project/resources/targets/pdl1_generic_v1/manifests/target_manifest.json"
    local pointer="$project/releases/model_registry/pdl1_generic_v1/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local summary="$log_root/120F26A_SUMMARY.txt"
    local report="$log_root/120F26A_complex_interface_terminal_evaluation_contracts.txt"
    local log_file="$log_root/120F26A_audit_complex_interface_terminal_evaluation_contracts.log"

    local rc=0
    mkdir -p "$log_root"
    : > "$report"
    : > "$log_file"

    for required in \
        "$python_bin" "$portfolio" "$monomer_gate" \
        "$boltz_workplan" "$boltz_run" "$metric_source" \
        "$target_manifest" "$pointer" "$checkpoint"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26A_STATUS=FAIL"
            echo "RC=122601"
            echo "REASON=F26A_PREREQUISITE_MISSING"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local portfolio_before gate_before workplan_before run_before metric_before manifest_before pointer_before checkpoint_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    gate_before="$(sha256sum "$monomer_gate" | awk '{print $1}')"
    workplan_before="$(sha256sum "$boltz_workplan" | awk '{print $1}')"
    run_before="$(sha256sum "$boltz_run" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric_source" | awk '{print $1}')"
    manifest_before="$(sha256sum "$target_manifest" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$portfolio" "$monomer_gate" \
        "$boltz_workplan" "$boltz_run" "$metric_source" \
        "$target_manifest" \
        "$portfolio_sha" "$monomer_gate_sha" \
        "$boltz_workplan_sha" "$boltz_run_sha" "$metric_sha" \
        > "$report" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    portfolio_s,
    monomer_gate_s,
    boltz_workplan_s,
    boltz_run_s,
    metric_source_s,
    target_manifest_s,
    portfolio_sha,
    monomer_gate_sha,
    boltz_workplan_sha,
    boltz_run_sha,
    metric_sha,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
gate_path = Path(monomer_gate_s).resolve()
workplan_path = Path(boltz_workplan_s).resolve()
run_path = Path(boltz_run_s).resolve()
metric_path = Path(metric_source_s).resolve()
target_manifest_path = Path(target_manifest_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

for path, expected in (
    (portfolio_path, portfolio_sha),
    (gate_path, monomer_gate_sha),
    (workplan_path, boltz_workplan_sha),
    (run_path, boltz_run_sha),
    (metric_path, metric_sha),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F26A_CONTENT_ADDRESS_HASH_DIFFERS:{path}:"
            f"actual={actual}:expected={expected}"
        )

portfolio = load(portfolio_path)
gate = load(gate_path)
workplan = load(workplan_path)
run = load(run_path)
metric = load(metric_path)
target_manifest = load(target_manifest_path)

print("STAGE_120F26A_MODE=READ_ONLY")

# ------------------------------------------------------------------
# 1. Verify lifecycle binding up to Boltz2.
# ------------------------------------------------------------------
checks = {
    "portfolio_target": (
        portfolio.get("target_id"), "pdl1_generic_v1"
    ),
    "gate_contract": (
        gate.get("contract"),
        "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    ),
    "gate_portfolio": (
        gate.get("source_portfolio_sha256"), portfolio_sha
    ),
    "gate_candidate_count": (
        int(gate.get("candidate_count", -1)), 5
    ),
    "gate_pass_count": (
        int(gate.get("monomer_gate_pass_count", -1)), 2
    ),
    "gate_fail_count": (
        int(gate.get("monomer_gate_fail_count", -1)), 3
    ),
    "boltz_workplan_contract": (
        workplan.get("contract"),
        "boltz2-complex-execution-workplan-v1",
    ),
    "boltz_workplan_gate": (
        workplan.get("mcts_portfolio_monomer_gate_sha256"),
        monomer_gate_sha,
    ),
    "boltz_task_count": (
        int(workplan.get("task_count", -1)), 2
    ),
    "boltz_run_contract": (
        run.get("contract"),
        "boltz2-complex-batch-run-v1",
    ),
    "boltz_run_workplan": (
        run.get("boltz2_workplan_sha256"), boltz_workplan_sha
    ),
    "boltz_run_task_count": (
        int(run.get("total_workplan_task_count", -1)), 2
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F26A_LIFECYCLE_BINDING_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

# ------------------------------------------------------------------
# 2. Explicitly preserve 3 monomer negatives + 2 Boltz2 candidates.
# ------------------------------------------------------------------
gate_rows = gate.get("results")
if not isinstance(gate_rows, list) or len(gate_rows) != 5:
    raise SystemExit("F26A_MONOMER_GATE_RESULT_INVENTORY_DIFFERS")

def row_passed(row):
    if "passed" in row:
        return bool(row["passed"])
    if "monomer_gate_pass" in row:
        return bool(row["monomer_gate_pass"])
    failures = row.get("failure_reasons", row.get("failures", []))
    return isinstance(failures, list) and len(failures) == 0

monomer_pass = {}
monomer_fail = {}
for row in gate_rows:
    cid = str(row.get("candidate_id", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", cid):
        raise SystemExit("F26A_GATE_CANDIDATE_ID_INVALID")
    if row_passed(row):
        monomer_pass[cid] = row
    else:
        monomer_fail[cid] = row

if len(monomer_pass) != 2 or len(monomer_fail) != 3:
    raise SystemExit("F26A_MONOMER_PASS_FAIL_PARTITION_DIFFERS")

workplan_candidate_ids = set()
for task in workplan.get("tasks", []):
    for cid in task.get("candidate_ids", []):
        workplan_candidate_ids.add(str(cid))

if workplan_candidate_ids != set(monomer_pass):
    raise SystemExit(
        "F26A_BOLTZ2_CANDIDATE_SET_DIFFERS_FROM_MONOMER_PASS_SET"
    )

print()
print("===== TERMINAL CANDIDATE PARTITION =====")
print("MONOMER_FAIL_TERMINAL_NEGATIVE_COUNT=3")
for cid in sorted(monomer_fail):
    row = monomer_fail[cid]
    reasons = row.get("failure_reasons", row.get("failures", []))
    print(
        f"MONOMER_FAIL_CANDIDATE_ID={cid} "
        f"FAILURE_REASONS={json.dumps(reasons, sort_keys=True)}"
    )
print("BOLTZ2_COMPLEX_EVALUATION_CANDIDATE_COUNT=2")
for cid in sorted(monomer_pass):
    print(f"BOLTZ2_CANDIDATE_ID={cid}")

# ------------------------------------------------------------------
# 3. Discover Stage 120F16/F17/F18 production scripts.
# ------------------------------------------------------------------
print()
print("===== STAGE 120F16-F18 ADMIN DISCOVERY =====")
admin = project / "scripts/admin"
stage_files = []
for prefix in ("120F16", "120F17", "120F18"):
    matches = sorted(admin.glob(f"{prefix}*.sh"))
    print(f"{prefix}_MATCH_COUNT={len(matches)}")
    for p in matches:
        stage_files.append(p.resolve())
        print(f"{prefix}_SCRIPT={p.resolve()}")

# ------------------------------------------------------------------
# 4. Discover Python/data/run entrypoints for complex evidence,
#    validity, chemistry, anchors, terminal truth/reward.
# ------------------------------------------------------------------
keywords = (
    "complex_interface",
    "interface_evidence",
    "complex_valid",
    "interface_chem",
    "anchor_real",
    "terminal_reward",
    "terminal_truth",
    "terminal_metric",
    "complex_evaluation",
)
roots = (
    project / "scripts/data",
    project / "scripts/run",
    project / "scripts/diagnostics",
)
python_files = set()
print()
print("===== POST-BOLTZ PYTHON SCRIPT DISCOVERY =====")
for root in roots:
    if not root.is_dir():
        continue
    for p in root.rglob("*.py"):
        low = p.name.lower()
        if any(k in low for k in keywords):
            python_files.add(p.resolve())
for p in sorted(python_files):
    print(f"PYTHON_SCRIPT={p}")

# Also inspect files explicitly named by F16-F18 shell scripts.
referenced_python = set()
path_pattern = re.compile(r'(?:(?:\$project)|/public/ldx/x_proj/FoldBindRL_next)/([A-Za-z0-9_./-]+\.py)')
for sh in stage_files:
    text = sh.read_text(encoding="utf-8", errors="replace")
    for match in path_pattern.finditer(text):
        candidate = (project / match.group(1)).resolve()
        if candidate.is_file():
            referenced_python.add(candidate)
for p in sorted(referenced_python):
    python_files.add(p)
    print(f"STAGE_REFERENCED_PYTHON={p}")

def cli_contract(path: Path):
    source = path.read_text(encoding="utf-8", errors="replace")
    tree = ast.parse(source, filename=str(path))
    options = []
    funcs = []
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            funcs.append(node.name)
        if isinstance(node, ast.Call):
            if isinstance(node.func, ast.Attribute) and node.func.attr == "add_argument":
                args = []
                for a in node.args:
                    if isinstance(a, ast.Constant) and isinstance(a.value, str):
                        args.append(a.value)
                if args:
                    options.append(args)
    return source, sorted(set(funcs)), options

print()
print("===== POST-BOLTZ PYTHON CLI CONTRACTS =====")
for p in sorted(python_files):
    try:
        source, funcs, options = cli_contract(p)
    except Exception as exc:
        print(
            f"FILE={p} AST_STATUS=FAIL "
            f"ERROR={type(exc).__name__}:{exc}"
        )
        continue
    print(f"--- FILE={p}")
    print(f"FUNCTIONS={','.join(funcs)}")
    print("ARGPARSE_OPTIONS=" + json.dumps(options))
    for i, line in enumerate(source.splitlines(), 1):
        if (
            "ArgumentParser" in line
            or "add_argument" in line
            or "contract" in line.lower()
            or "metric_config" in line
            or "terminal_reward" in line
            or "terminal_truth" in line
            or "anchor" in line.lower()
            or "chemistry" in line.lower()
            or "validity" in line.lower()
        ):
            print(f"{i}:{line}")

# ------------------------------------------------------------------
# 5. Inspect F16-F18 shell source around bindings / expected contracts.
# ------------------------------------------------------------------
for sh in stage_files:
    print()
    print(f"===== ADMIN SOURCE={sh.name} =====")
    text = sh.read_text(encoding="utf-8", errors="replace")
    for i, line in enumerate(text.splitlines(), 1):
        low = line.lower()
        if any(
            token in low
            for token in (
                "boltz",
                "interface",
                "valid",
                "chem",
                "anchor",
                "terminal",
                "reward",
                "truth",
                "target_patch",
                "target_manifest",
                "candidate",
                "write",
                "sha",
            )
        ):
            print(f"{i}:{line}")

# ------------------------------------------------------------------
# 6. Discover core src/foldbindrl modules by semantic source scan.
# ------------------------------------------------------------------
print()
print("===== SRC/FOLDBINDRL POST-BOLTZ CORE DISCOVERY =====")
src_root = project / "src/foldbindrl"
core_matches = []
if src_root.is_dir():
    for p in src_root.rglob("*.py"):
        try:
            text = p.read_text(encoding="utf-8", errors="replace")
        except Exception:
            continue
        low = text.lower()
        score = sum(
            1 for token in (
                "complex interface",
                "complex_interface",
                "interface chemistry",
                "interface_chem",
                "anchor realization",
                "anchor_real",
                "terminal reward",
                "terminal_reward",
                "terminal truth",
                "terminal_truth",
                "complex validity",
                "complex_valid",
            )
            if token in low
        )
        if score:
            core_matches.append((score, p.resolve()))

for score, p in sorted(core_matches, key=lambda x: (-x[0], str(x[1]))):
    print(f"SRC_CORE_SCORE={score} FILE={p}")

# ------------------------------------------------------------------
# 7. Target manifest / target patch provenance discovery.
# ------------------------------------------------------------------
print()
print("===== TARGET RESOURCE DISCOVERY =====")
target_root = project / "resources/targets/pdl1_generic_v1"
for p in sorted(target_root.rglob("*.json")) if target_root.is_dir() else []:
    try:
        doc = load(p)
    except Exception:
        continue
    rendered = json.dumps(doc, sort_keys=True).lower()
    if any(token in rendered for token in ("patch", "anchor", "receptor", "structure")):
        print(f"TARGET_JSON={p} SHA256={sha256(p)}")
        if isinstance(doc, dict):
            for key in sorted(doc):
                if any(token in key.lower() for token in ("patch", "anchor", "receptor", "structure")):
                    print(
                        f"  FIELD {key}="
                        + json.dumps(doc[key], sort_keys=True)[:4000]
                    )

# ------------------------------------------------------------------
# 8. Frozen metric / terminal mapping authority hints.
# ------------------------------------------------------------------
print()
print("===== FROZEN METRIC SOURCE AUTHORITY =====")
print(f"METRIC_SOURCE={metric_path}")
print(f"METRIC_SOURCE_SHA256={sha256(metric_path)}")
print(f"METRIC_CONTRACT={metric.get('contract')!r}")
print(f"METRIC_TARGET={metric.get('target_id')!r}")
print(f"METRIC_CONFIG_FINGERPRINT={metric.get('metric_config_fingerprint')!r}")

for key in sorted(metric):
    low = key.lower()
    if any(token in low for token in ("metric", "reward", "threshold", "gate", "anchor", "chem", "complex")):
        print(
            f"METRIC_FIELD {key}="
            + json.dumps(metric[key], sort_keys=True)[:6000]
        )

print()
print("F26A_CURRENT_TERMINAL_PARTITION_VERIFIED=true")
print("F26A_THREE_MONOMER_NEGATIVES_PRESERVED=true")
print("F26A_TWO_BOLTZ2_CANDIDATES_VERIFIED=true")
print("F26A_POST_BOLTZ_ENTRYPOINT_AUDIT_COMPLETE=true")
print("F26A_SRC_CORE_DISCOVERY_COMPLETE=true")
print("F26A_READY_TO_BUILD_EXACT_F26B=true")
print("GPU_REQUIRED=false")
print("ESMFOLD_STARTED=false")
print("BOLTZ2_STARTED=false")
print("AF3_STARTED=false")
print("MCTS_BACKUP_STARTED=false")
print("PRODUCTION_CODE_MODIFIED=false")
print("SOURCE_ARTIFACTS_UNCHANGED=true")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("TERMINAL_REWARD_UNCHANGED=true")
print("EXACTLY_ONCE_BACKUP_UNCHANGED=true")
print("TRAINING_LOSS_UNCHANGED=true")
print("PROMOTION_THRESHOLDS_UNCHANGED=true")
PY

    local portfolio_after gate_after workplan_after run_after metric_after manifest_after pointer_after checkpoint_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    gate_after="$(sha256sum "$monomer_gate" | awk '{print $1}')"
    workplan_after="$(sha256sum "$boltz_workplan" | awk '{print $1}')"
    run_after="$(sha256sum "$boltz_run" | awk '{print $1}')"
    metric_after="$(sha256sum "$metric_source" | awk '{print $1}')"
    manifest_after="$(sha256sum "$target_manifest" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    if [ "$portfolio_before" != "$portfolio_after" ] \
        || [ "$gate_before" != "$gate_after" ] \
        || [ "$workplan_before" != "$workplan_after" ] \
        || [ "$run_before" != "$run_after" ] \
        || [ "$metric_before" != "$metric_after" ] \
        || [ "$manifest_before" != "$manifest_after" ] \
        || [ "$pointer_before" != "$pointer_after" ] \
        || [ "$checkpoint_before" != "$checkpoint_after" ]; then
        echo "F26A_IMMUTABLE_INPUT_CHANGED=true" >> "$log_file"
        rc=1
    fi

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26A_STATUS=FAIL"
            echo "RC=122609"
            echo "AUDIT_RC=$rc"
            echo "REASON=F26A_CONTRACT_AUDIT_FAILED"
            echo "GPU_REQUIRED=false"
            echo "BOLTZ2_STARTED=false"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    {
        echo "STAGE_120F26A_STATUS=PASS"
        echo "TERMINAL_CANDIDATE_COUNT=5"
        echo "MONOMER_HARD_GATE_NEGATIVE_COUNT=3"
        echo "BOLTZ2_COMPLEX_CANDIDATE_COUNT=2"
        echo "CURRENT_BOLTZ2_RUN_SHA256=$boltz_run_sha"
        echo "POST_BOLTZ_ENTRYPOINT_AUDIT_COMPLETE=true"
        echo "SRC_FOLDBINDRL_CORE_DISCOVERY_COMPLETE=true"
        echo "GPU_REQUIRED=false"
        echo "ESMFOLD_STARTED=false"
        echo "BOLTZ2_STARTED=false"
        echo "AF3_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=F26B_BUILD_COMPLEX_INTERFACE_EVIDENCE_AND_FROZEN_TERMINAL_EVALUATION"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
