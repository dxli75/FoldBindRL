#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F24C
# Materialize the current 5-request cache-only ESMFold run and apply the
# frozen scaffold-conditioned monomer hard gate.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F24C_materialize_cached_esmfold_and_run_frozen_monomer_gate.sh
#
# Scientific behavior:
#   Current F23 workplan reports 5/5 ESMFold cache hits and 0 pending.
#   Therefore this stage MUST remain cache-only for ESMFold. It may execute
#   DSSP/monomer metrics, but must not perform real ESMFold inference.
#
# Fail-closed reuse rule:
#   The Stage-120F13 context / verified-context / frozen metric-source artifacts
#   may be reused only if they provably contain every current candidate context
#   and the frozen metric configuration validates. Otherwise this stage stops
#   before monomer-gate evaluation; it does not substitute old candidate truth.
#
# No Boltz2. No MCTS backup. No RL update.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local esm_fold="${ESM_FOLD:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
    local mkdssp="${DSSP:-/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local target_id="pdl1_generic_v1"
    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local workplan_sha="cdcbf4c405a82d85c329f808d68bce44da614c37c0287b8a45128d6c7efe72f9"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local runner="$project/scripts/run/run_terminal_workplan_esmfold.py"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    local f13="$project/scripts/admin/120F13_evaluate_real_interleaved_monomer_gate.sh"

    local esmfold_result="$log_root/120F24C_cached_expanded_esmfold_run.json"
    local esmfold_stderr="$log_root/120F24C_cached_expanded_esmfold_run.stderr"
    local gate_result="$log_root/120F24C_expanded_monomer_gate.json"
    local gate_stderr="$log_root/120F24C_expanded_monomer_gate.stderr"
    local resolver_result="$log_root/120F24C_resolved_gate_authorities.json"
    local summary="$log_root/120F24C_SUMMARY.txt"
    local report="$log_root/120F24C_materialize_cached_esmfold_and_run_frozen_monomer_gate.report.txt"
    local log_file="$log_root/120F24C_materialize_cached_esmfold_and_run_frozen_monomer_gate.log"
    local work_root="$log_root/120F24C_esmfold_work"

    local preflight_rc=0 resolve_rc=0 esmfold_rc=0 gate_rc=0 audit_rc=0

    mkdir -p "$log_root" "$work_root"
    : > "$report"
    : > "$log_file"
    : > "$esmfold_stderr"
    : > "$gate_stderr"

    for required in \
        "$python_bin" "$esm_fold" "$mkdssp" \
        "$portfolio" "$workplan" "$pointer" "$checkpoint" \
        "$runner" "$evaluator" "$f13"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24C_STATUS=FAIL"
            echo "RC=122431"
            echo "REASON=F24C_PREREQUISITE_MISSING"
            echo "ESMFOLD_REINFERENCE_ALLOWED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # Immutable-source hashes before this stage.
    local portfolio_before workplan_before pointer_before checkpoint_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Resolve the existing frozen gate authorities from F13, but reuse them
    # only after proving they cover the CURRENT expanded candidate contexts.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$f13" "$portfolio" "$workplan" \
        "$portfolio_sha" "$workplan_sha" "$checkpoint_sha" \
        > "$resolver_result" 2>> "$log_file" <<'PY' || resolve_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

from foldbindrl.terminal.production_monomer_gate import frozen_monomer_config

(
    project_s,
    f13_s,
    portfolio_s,
    workplan_s,
    portfolio_sha,
    workplan_sha,
    checkpoint_sha,
) = sys.argv[1:]

project = Path(project_s).resolve()
f13 = Path(f13_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
workplan_path = Path(workplan_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

if sha256(portfolio_path) != portfolio_sha:
    raise SystemExit("F24C_PORTFOLIO_SHA_DIFFERS")
if sha256(workplan_path) != workplan_sha:
    raise SystemExit("F24C_WORKPLAN_SHA_DIFFERS")

portfolio = json.loads(portfolio_path.read_text(encoding="utf-8"))
workplan = json.loads(workplan_path.read_text(encoding="utf-8"))
text = f13.read_text(encoding="utf-8", errors="replace")

if portfolio.get("source_checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F24C_PORTFOLIO_CHECKPOINT_DIFFERS")
if workplan.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha:
    raise SystemExit("F24C_WORKPLAN_PORTFOLIO_BINDING_DIFFERS")

requests = workplan.get("monomer_requests")
candidates = portfolio.get("candidates")
if not isinstance(requests, list) or len(requests) != 5:
    raise SystemExit("F24C_MONOMER_REQUEST_COUNT_DIFFERS")
if not isinstance(candidates, list) or len(candidates) != 5:
    raise SystemExit("F24C_CANDIDATE_COUNT_DIFFERS")

# Cache-only is a hard prerequisite.
if int(workplan.get("monomer_prediction_request_count", -1)) != 5:
    raise SystemExit("F24C_WORKPLAN_REQUEST_ACCOUNTING_DIFFERS")

# Extract frozen authority variables from the already-proven F13 production
# script instead of inventing new thresholds or source artifacts.
def local_value(name: str) -> str:
    patterns = (
        rf'^\s*local\s+{re.escape(name)}=([^\s#]+)\s*$',
        rf'^\s*local\s+{re.escape(name)}="([^"]+)"\s*$',
        rf"^\s*local\s+{re.escape(name)}='([^']+)'\s*$",
    )
    for pattern in patterns:
        m = re.search(pattern, text, flags=re.M)
        if m:
            return m.group(1).strip('"').strip("'")
    raise SystemExit(f"F24C_F13_LOCAL_NOT_FOUND:{name}")

context_sha = local_value("context_sha")
verified_sha = local_value("verified_sha")
metric_sha = local_value("metric_sha")

# Resolve scaffold_root assignment conservatively.
m = re.search(
    r'^\s*local\s+scaffold_root=(?:"([^"]+)"|\'([^\']+)\'|([^\s#]+))\s*$',
    text,
    flags=re.M,
)
if not m:
    raise SystemExit("F24C_F13_LOCAL_NOT_FOUND:scaffold_root")
raw_scaffold = next(value for value in m.groups() if value is not None)
raw_scaffold = raw_scaffold.replace("${project}", str(project)).replace("$project", str(project))
scaffold_root = Path(raw_scaffold).resolve()

context = project / "cache/generalized_scaffold_pose_contexts" / f"{context_sha}.json"
verified = project / "cache/rotamer_verified_contexts" / f"{verified_sha}.json"
metric = project / "cache/terminal_workplans" / f"{metric_sha}.json"

for p in (context, verified, metric, scaffold_root):
    if not p.exists():
        raise SystemExit(f"F24C_FROZEN_AUTHORITY_MISSING:{p}")

context_doc = json.loads(context.read_text(encoding="utf-8"))
verified_doc = json.loads(verified.read_text(encoding="utf-8"))
metric_doc = json.loads(metric.read_text(encoding="utf-8"))

# Validate frozen metric configuration through production code.
cfg = frozen_monomer_config(metric_doc)

candidate_context_ids = {str(x.get("context_id", "")) for x in candidates}
if "" in candidate_context_ids or len(candidate_context_ids) != int(portfolio.get("selected_context_count", -1)):
    raise SystemExit("F24C_CANDIDATE_CONTEXT_INVENTORY_DIFFERS")

def contains_string(obj, target: str) -> bool:
    if isinstance(obj, dict):
        return any(
            contains_string(k, target) or contains_string(v, target)
            for k, v in obj.items()
        )
    if isinstance(obj, list):
        return any(contains_string(v, target) for v in obj)
    return isinstance(obj, str) and obj == target

missing_context = sorted(
    cid for cid in candidate_context_ids if not contains_string(context_doc, cid)
)
missing_verified = sorted(
    cid for cid in candidate_context_ids if not contains_string(verified_doc, cid)
)

if missing_context:
    raise SystemExit(
        "F24C_CURRENT_CONTEXT_NOT_COVERED_BY_FROZEN_CONTEXT_ARTIFACT:"
        + ",".join(missing_context)
    )
if missing_verified:
    raise SystemExit(
        "F24C_CURRENT_CONTEXT_NOT_COVERED_BY_VERIFIED_CONTEXT_ARTIFACT:"
        + ",".join(missing_verified)
    )

# Exact 5 cached record/PDB pairs must exist now.
provider = "fair-esm-esmfold-cli-batch-v1"
record_root = project / "cache/monomer_predictions" / provider
pdb_root = project / "cache/monomer_structures" / provider
for req in requests:
    key = str(req.get("request_cache_key", ""))
    if not re.fullmatch(r"[0-9a-f]{64}", key):
        raise SystemExit("F24C_REQUEST_CACHE_KEY_INVALID")
    rec = record_root / f"{key}.json"
    pdb = pdb_root / f"{key}.pdb"
    if not rec.is_file() or not pdb.is_file():
        raise SystemExit(f"F24C_REQUIRED_CACHE_PAIR_MISSING:{key}")
    rec_doc = json.loads(rec.read_text(encoding="utf-8"))
    if rec_doc.get("request_cache_key") != key \
            or rec_doc.get("contract") != "esmfold-monomer-evidence-v1":
        raise SystemExit(f"F24C_REQUIRED_CACHE_RECORD_INVALID:{key}")

result = {
    "status": "PASS",
    "context_sha256": context_sha,
    "context_path": str(context),
    "verified_context_sha256": verified_sha,
    "verified_context_path": str(verified),
    "metric_source_workplan_sha256": metric_sha,
    "metric_source_workplan_path": str(metric),
    "scaffold_root": str(scaffold_root),
    "candidate_context_count": len(candidate_context_ids),
    "all_current_contexts_covered": True,
    "frozen_metric_config_valid": True,
    "exact_cached_esmfold_pair_count": 5,
}
print(json.dumps(result, sort_keys=True, separators=(",", ":")))
PY

    if [ "$resolve_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24C_STATUS=FAIL"
            echo "RC=122432"
            echo "RESOLVE_RC=$resolve_rc"
            echo "REASON=CURRENT_EXPANDED_CONTEXTS_NOT_PROVEN_COMPATIBLE_WITH_FROZEN_GATE_AUTHORITIES"
            echo "ESMFOLD_REINFERENCE_STARTED=false"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "RESOLVER_RESULT=$resolver_result"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local context verified metric_source scaffold_root
    context="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["context_path"])' "$resolver_result")"
    verified="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["verified_context_path"])' "$resolver_result")"
    metric_source="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["metric_source_workplan_path"])' "$resolver_result")"
    scaffold_root="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["scaffold_root"])' "$resolver_result")"

    # Materialize the standard workplan-bound ESMFold run. Because all 5
    # requests are cached, the output audit below requires real_esmfold_called
    # to remain false.
    CUDA_VISIBLE_DEVICES=3 \
    PYTHONPATH="$project/src" \
    "$python_bin" "$runner" \
        --project-root "$project" \
        --terminal-workplan "$workplan" \
        --esm-fold "$esm_fold" \
        --mkdssp "$mkdssp" \
        --work-root "$work_root" \
        --physical-gpu-id 3 \
        --request-limit 0 \
        --timeout 7200 \
        --write \
        > "$esmfold_result" \
        2> "$esmfold_stderr" || esmfold_rc=$?

    if [ "$esmfold_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24C_STATUS=FAIL"
            echo "RC=122433"
            echo "ESMFOLD_RUN_RC=$esmfold_rc"
            echo "REASON=CACHE_ONLY_ESMFOLD_RUN_MATERIALIZATION_FAILED"
            echo "REAL_ESMFOLD_INFERENCE_MUST_REMAIN_FALSE=true"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "ESMFOLD_STDERR=$esmfold_stderr"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local esmfold_run_path esmfold_run_sha
    esmfold_run_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$esmfold_result")"
    esmfold_run_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$esmfold_result")"

    # Fail closed if the supposedly cache-only materialization called ESMFold.
    "$python_bin" - "$esmfold_result" "$workplan_sha" <<'PY' \
        >> "$log_file" 2>&1 || esmfold_rc=$?
import json
import sys

result = json.load(open(sys.argv[1]))
workplan_sha = sys.argv[2]

if result.get("status") != "PASS":
    raise SystemExit("F24C_ESMFOLD_RUN_STATUS_NOT_PASS")
if result.get("contract") != "terminal-workplan-esmfold-batch-run-v1":
    raise SystemExit("F24C_ESMFOLD_RUN_CONTRACT_DIFFERS")
if result.get("terminal_workplan_sha256") != workplan_sha:
    raise SystemExit("F24C_ESMFOLD_RUN_WORKPLAN_BINDING_DIFFERS")
if result.get("real_esmfold_called") is not False:
    raise SystemExit("F24C_CACHE_ONLY_BOUNDARY_VIOLATED_REAL_ESMFOLD_CALLED")
if int(result.get("cache_hit_count_before_execution", -1)) != 5:
    raise SystemExit("F24C_ESMFOLD_CACHE_HIT_COUNT_DIFFERS")
keys = result.get("request_cache_keys")
if not isinstance(keys, list) or len(keys) != 5 or len(set(keys)) != 5:
    raise SystemExit("F24C_ESMFOLD_RUN_REQUEST_INVENTORY_DIFFERS")
print("F24C_CACHE_ONLY_ESMFOLD_RUN_AUDIT=PASS")
PY

    if [ "$esmfold_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24C_STATUS=FAIL"
            echo "RC=122434"
            echo "REASON=CACHE_ONLY_ESMFOLD_RUN_AUDIT_FAILED"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # Apply the current 5-candidate portfolio gate using the same frozen
    # metric authority and context provenance validated above.
    PYTHONPATH="$project/src" \
    "$python_bin" "$evaluator" \
        --project-root "$project" \
        --portfolio "$portfolio" \
        --esmfold-workplan "$workplan" \
        --esmfold-run "$esmfold_run_path" \
        --context-artifact "$context" \
        --verified-context-artifact "$verified" \
        --metric-source-workplan "$metric_source" \
        --scaffold-root "$scaffold_root" \
        --mkdssp "$mkdssp" \
        --expected-candidate-count 5 \
        --write \
        > "$gate_result" \
        2> "$gate_stderr" || gate_rc=$?

    # Immutable hashes after scientific evaluation.
    local portfolio_after workplan_after pointer_after checkpoint_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    workplan_after="$(sha256sum "$workplan" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$gate_result" \
        "$portfolio_sha" "$workplan_sha" "$esmfold_run_sha" \
        "$portfolio_before" "$portfolio_after" \
        "$workplan_before" "$workplan_after" \
        "$pointer_before" "$pointer_after" \
        "$checkpoint_before" "$checkpoint_after" \
        "$gate_rc" \
        > "$report" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    gate_result_s,
    portfolio_sha,
    workplan_sha,
    esmfold_run_sha,
    portfolio_before,
    portfolio_after,
    workplan_before,
    workplan_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    gate_rc,
) = sys.argv[1:]

project = Path(project_s).resolve()
gate_result_path = Path(gate_result_s).resolve()

if portfolio_before != portfolio_after:
    raise SystemExit("F24C_SOURCE_PORTFOLIO_CHANGED")
if workplan_before != workplan_after:
    raise SystemExit("F24C_SOURCE_WORKPLAN_CHANGED")
if pointer_before != pointer_after:
    raise SystemExit("F24C_ACTIVE_POINTER_CHANGED")
if checkpoint_before != checkpoint_after:
    raise SystemExit("F24C_ACTIVE_CHECKPOINT_CHANGED")

print("F24C_SOURCE_ARTIFACT_IMMUTABILITY=PASS")
print("F24C_ACTIVE_MODEL_IMMUTABILITY=PASS")

if int(gate_rc) != 0:
    raise SystemExit(f"F24C_MONOMER_GATE_EXECUTION_FAILED:rc={gate_rc}")
if not gate_result_path.is_file():
    raise SystemExit("F24C_MONOMER_GATE_RESULT_MISSING")

result = json.loads(gate_result_path.read_text(encoding="utf-8"))
if result.get("status") != "PASS":
    raise SystemExit("F24C_MONOMER_GATE_RESULT_NOT_PASS")
if result.get("contract") != "mcts-portfolio-scaffold-conditioned-monomer-gate-v1":
    raise SystemExit("F24C_MONOMER_GATE_CONTRACT_DIFFERS")
if result.get("source_portfolio_sha256") != portfolio_sha:
    raise SystemExit("F24C_MONOMER_GATE_PORTFOLIO_BINDING_DIFFERS")
if result.get("esmfold_workplan_sha256") != workplan_sha:
    raise SystemExit("F24C_MONOMER_GATE_WORKPLAN_BINDING_DIFFERS")
if result.get("esmfold_run_sha256") != esmfold_run_sha:
    raise SystemExit("F24C_MONOMER_GATE_ESMFOLD_RUN_BINDING_DIFFERS")

passed = int(result.get("monomer_gate_pass_count", -1))
failed = int(result.get("monomer_gate_fail_count", -1))
if passed < 0 or failed < 0 or passed + failed != 5:
    raise SystemExit(
        f"F24C_MONOMER_GATE_ACCOUNTING_DIFFERS:pass={passed}:fail={failed}"
    )
if result.get("production_monomer_gate_status") != "COMPLETE":
    raise SystemExit("F24C_MONOMER_GATE_LIFECYCLE_DIFFERS")

expected_boltz = "READY_AFTER_MONOMER_GATE" if passed else "NO_ELIGIBLE_CANDIDATES"
if result.get("real_boltz_execution_status") != expected_boltz:
    raise SystemExit(
        "F24C_BOLTZ_READINESS_DIFFERS:"
        f"actual={result.get('real_boltz_execution_status')!r}:"
        f"expected={expected_boltz!r}"
    )

digest = str(result.get("artifact_sha256", ""))
cache_path = Path(str(result.get("cache_path", ""))).resolve()
root = (project / "cache/mcts_portfolio_monomer_gates").resolve()
if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F24C_MONOMER_GATE_SHA_INVALID")
if cache_path != root / f"{digest}.json":
    raise SystemExit("F24C_MONOMER_GATE_CACHE_PATH_DIFFERS")
if not cache_path.is_file():
    raise SystemExit("F24C_MONOMER_GATE_CORE_MISSING")
if hashlib.sha256(cache_path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F24C_MONOMER_GATE_CORE_HASH_DIFFERS")

print("F24C_REAL_MONOMER_GATE_AUDIT=PASS")
print(f"F24C_MONOMER_GATE_PASS_COUNT={passed}")
print(f"F24C_MONOMER_GATE_FAIL_COUNT={failed}")
print(f"F24C_BOLTZ_READINESS={expected_boltz}")
print(f"F24C_MONOMER_GATE_SHA256={digest}")
print(f"F24C_MONOMER_GATE_PATH={cache_path}")
PY

    if [ "$gate_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24C_STATUS=FAIL"
            echo "RC=122439"
            echo "GATE_RC=$gate_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=MONOMER_GATE_OR_POST_AUDIT_FAILED"
            echo "SOURCE_ARTIFACTS_UNCHANGED=$([ "$portfolio_before" = "$portfolio_after" ] && [ "$workplan_before" = "$workplan_after" ] && echo true || echo false)"
            echo "ACTIVE_CHECKPOINT_UNCHANGED=$([ "$checkpoint_before" = "$checkpoint_after" ] && echo true || echo false)"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "ESMFOLD_STDERR=$esmfold_stderr"
            echo "MONOMER_GATE_RESULT=$gate_result"
            echo "MONOMER_GATE_STDERR=$gate_stderr"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local pass_count fail_count boltz_status gate_sha gate_path dssp_missing
    pass_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$gate_result")"
    fail_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_fail_count"])' "$gate_result")"
    boltz_status="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["real_boltz_execution_status"])' "$gate_result")"
    gate_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$gate_result")"
    gate_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$gate_result")"
    dssp_missing="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1])).get("dssp_missing_annotation_record_count",0))' "$gate_result")"

    local next_stage
    if [ "$pass_count" -gt 0 ]; then
        next_stage="F25_BUILD_AND_EXECUTE_OFFLINE_BOLTZ2_FOR_MONOMER_PASS"
    else
        next_stage="F26_MAP_MONOMER_HARD_GATE_NEGATIVES_WITHOUT_BOLTZ2"
    fi

    {
        echo "STAGE_120F24C_STATUS=PASS"
        echo "CACHE_ONLY_ESMFOLD_RUN_MATERIALIZED=true"
        echo "REAL_ESMFOLD_CALLED=false"
        echo "ESMFOLD_REQUEST_COUNT=5"
        echo "ESMFOLD_CACHE_HIT_COUNT=5"
        echo "FROZEN_MONOMER_GATE_COMPLETE=true"
        echo "MONOMER_GATE_PASS_COUNT=$pass_count"
        echo "MONOMER_GATE_FAIL_COUNT=$fail_count"
        echo "DSSP_MISSING_ANNOTATION_RECORD_COUNT=$dssp_missing"
        echo "BOLTZ2_STATUS=$boltz_status"
        echo "BOLTZ2_STARTED=false"
        echo "NEW_NATIVE_TERMINAL_BACKUP_COUNT=0"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "ESMFOLD_RUN_SHA256=$esmfold_run_sha"
        echo "ESMFOLD_RUN=$esmfold_run_path"
        echo "MONOMER_GATE_SHA256=$gate_sha"
        echo "MONOMER_GATE=$gate_path"
        echo "NEXT=$next_stage"
        echo "RESOLVER_RESULT=$resolver_result"
        echo "ESMFOLD_RESULT=$esmfold_result"
        echo "MONOMER_GATE_RESULT=$gate_result"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
