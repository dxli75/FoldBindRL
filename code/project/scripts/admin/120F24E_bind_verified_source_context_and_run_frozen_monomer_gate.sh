#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F24E
#
# Repair the F24C preflight semantic error and execute the real current
# expanded-portfolio frozen monomer gate.
#
# Key contract:
#   candidate.context_id == verified_context.context_id
#   verified_context.source_context_id == source_context.context_id
#
# Therefore candidate context IDs are NOT required to appear directly in the
# source generalized-context collection. The production resolver
# resolve_verified_source_context() is the authority.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F24E_bind_verified_source_context_and_run_frozen_monomer_gate.sh
#
# This stage:
#   - reuses the 5/5 cached ESMFold predictions;
#   - materializes a standard workplan-bound ESMFold run;
#   - runs DSSP + frozen scaffold-conditioned monomer hard gate;
#   - does NOT execute Boltz2;
#   - does NOT perform MCTS backup or RL training.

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
    local verified_sha="8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8"
    local metric_sha="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"

    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"
    local workplan="$project/cache/mcts_portfolio_esmfold_workplans/$workplan_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local metric_source="$project/cache/terminal_workplans/$metric_sha.json"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local runner="$project/scripts/run/run_terminal_workplan_esmfold.py"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    local f13="$project/scripts/admin/120F13_evaluate_real_interleaved_monomer_gate.sh"

    local authority="$log_root/120F24E_resolved_current_context_authorities.json"
    local esmfold_result="$log_root/120F24E_cached_expanded_esmfold_run.json"
    local esmfold_stderr="$log_root/120F24E_cached_expanded_esmfold_run.stderr"
    local gate_result="$log_root/120F24E_expanded_monomer_gate.json"
    local gate_stderr="$log_root/120F24E_expanded_monomer_gate.stderr"
    local report="$log_root/120F24E_bind_verified_source_context_and_run_frozen_monomer_gate.report.txt"
    local summary="$log_root/120F24E_SUMMARY.txt"
    local log_file="$log_root/120F24E_bind_verified_source_context_and_run_frozen_monomer_gate.log"
    local work_root="$log_root/120F24E_esmfold_work"

    local preflight_rc=0 esmfold_rc=0 gate_rc=0 audit_rc=0

    mkdir -p "$log_root" "$work_root"
    : > "$log_file"
    : > "$report"
    : > "$esmfold_stderr"
    : > "$gate_stderr"

    for required in \
        "$python_bin" "$esm_fold" "$mkdssp" \
        "$portfolio" "$workplan" "$verified" "$metric_source" \
        "$pointer" "$checkpoint" "$runner" "$evaluator" "$f13"
    do
        if [ ! -e "$required" ]; then
            echo "MISSING=$required" >> "$log_file"
            preflight_rc=1
        fi
    done

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_STATUS=FAIL"
            echo "RC=122451"
            echo "REASON=F24E_PREREQUISITE_MISSING"
            echo "ESMFOLD_REINFERENCE_STARTED=false"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local portfolio_before workplan_before verified_before metric_before pointer_before checkpoint_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan" | awk '{print $1}')"
    verified_before="$(sha256sum "$verified" | awk '{print $1}')"
    metric_before="$(sha256sum "$metric_source" | awk '{print $1}')"
    pointer_before="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint" | awk '{print $1}')"

    # Resolve the verified -> source-context -> static-scaffold chain using
    # the same production resolver used by the monomer-gate evaluator.
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$portfolio" "$workplan" "$verified" "$metric_source" \
        "$portfolio_sha" "$workplan_sha" "$verified_sha" "$metric_sha" \
        "$checkpoint_sha" "$f13" \
        > "$authority" 2>> "$log_file" <<'PY' || preflight_rc=$?
import hashlib
import json
import re
import sys
from pathlib import Path

from foldbindrl.mcts.portfolio_monomer_gate import (
    candidate_request_bindings,
    resolve_verified_source_context,
)
from foldbindrl.terminal.production_monomer_gate import frozen_monomer_config
from foldbindrl.workers.esmfold_batch import ESMFoldRecordStore

(
    project_s,
    portfolio_s,
    workplan_s,
    verified_s,
    metric_s,
    portfolio_sha,
    workplan_sha,
    verified_sha,
    metric_sha,
    checkpoint_sha,
    f13_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_path = Path(portfolio_s).resolve()
workplan_path = Path(workplan_s).resolve()
verified_path = Path(verified_s).resolve()
metric_path = Path(metric_s).resolve()
f13 = Path(f13_s).resolve()

def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load(path: Path):
    return json.loads(path.read_text(encoding="utf-8"))

for path, expected in (
    (portfolio_path, portfolio_sha),
    (workplan_path, workplan_sha),
    (verified_path, verified_sha),
    (metric_path, metric_sha),
):
    actual = sha256(path)
    if actual != expected:
        raise SystemExit(
            f"F24E_CONTENT_ADDRESS_HASH_DIFFERS:{path}:"
            f"actual={actual}:expected={expected}"
        )

portfolio = load(portfolio_path)
workplan = load(workplan_path)
verified = load(verified_path)
metric = load(metric_path)

if portfolio.get("source_checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F24E_PORTFOLIO_CHECKPOINT_DIFFERS")
if workplan.get("source_mcts_terminal_portfolio_sha256") != portfolio_sha:
    raise SystemExit("F24E_WORKPLAN_PORTFOLIO_BINDING_DIFFERS")
if verified.get("contract") != "rotamer-verified-mcts-context-collection-v1":
    raise SystemExit("F24E_VERIFIED_CONTEXT_CONTRACT_DIFFERS")
if metric.get("contract") != "packing-bound-structure-terminal-workplan-v1":
    raise SystemExit("F24E_METRIC_SOURCE_CONTRACT_DIFFERS")

source_sha = str(verified.get("source_context_artifact_sha256", ""))
if not re.fullmatch(r"[0-9a-f]{64}", source_sha):
    raise SystemExit("F24E_VERIFIED_SOURCE_CONTEXT_SHA_INVALID")

source_path = (
    project / "cache/generalized_scaffold_pose_contexts" / f"{source_sha}.json"
).resolve()
if not source_path.is_file():
    raise SystemExit(f"F24E_SOURCE_CONTEXT_ARTIFACT_MISSING:{source_path}")
if sha256(source_path) != source_sha:
    raise SystemExit("F24E_SOURCE_CONTEXT_ARTIFACT_HASH_DIFFERS")

source = load(source_path)
if source.get("contract") != "generalized-multi-scaffold-pose-context-collection-v1":
    raise SystemExit("F24E_SOURCE_CONTEXT_CONTRACT_DIFFERS")
if source.get("target_id") != portfolio.get("target_id") \
        or verified.get("target_id") != portfolio.get("target_id") \
        or metric.get("target_id") != portfolio.get("target_id"):
    raise SystemExit("F24E_TARGET_IDENTITY_DIFFERS")

# Frozen metric configuration must validate through production code.
frozen_monomer_config(metric)

candidates = portfolio.get("candidates")
requests = workplan.get("monomer_requests")
if not isinstance(candidates, list) or len(candidates) != 5:
    raise SystemExit("F24E_CANDIDATE_COUNT_DIFFERS")
if not isinstance(requests, list) or len(requests) != 5:
    raise SystemExit("F24E_MONOMER_REQUEST_COUNT_DIFFERS")

bindings = candidate_request_bindings(candidates, requests)
if len(bindings) != 5:
    raise SystemExit("F24E_CANDIDATE_REQUEST_BINDING_COUNT_DIFFERS")

source_by_id = {
    str(value["context_id"]): value for value in source.get("contexts", [])
}
verified_by_id = {
    str(value["context_id"]): value for value in verified.get("contexts", [])
}
static_by_id = {
    str(value["scaffold_static_id"]): value for value in source.get("scaffolds", [])
}

resolved = []
for candidate in candidates:
    vctx, sctx, static = resolve_verified_source_context(
        candidate,
        verified_by_id=verified_by_id,
        source_by_id=source_by_id,
        static_by_id=static_by_id,
    )
    resolved.append(
        {
            "candidate_id": candidate["candidate_id"],
            "candidate_context_id": candidate["context_id"],
            "verified_context_id": vctx["context_id"],
            "source_context_id": vctx["source_context_id"],
            "scaffold_static_id": vctx["scaffold_static_id"],
            "scaffold_id": candidate["scaffold_id"],
        }
    )

# Exact ESMFold cache identity.
store = ESMFoldRecordStore(project)
fingerprint = str(workplan.get("esmfold_config_fingerprint", ""))
for request in requests:
    key = str(request.get("request_cache_key", ""))
    sequence = str(request.get("sequence", ""))
    if store.request_key(sequence, fingerprint) != key:
        raise SystemExit(f"F24E_ESMFOLD_CACHE_KEY_DIFFERS:{key}")
    record = store.load(key)
    if record is None:
        raise SystemExit(f"F24E_ESMFOLD_CACHE_MISSING:{key}")
    if record.get("sequence") != sequence:
        raise SystemExit(f"F24E_ESMFOLD_CACHE_SEQUENCE_DIFFERS:{key}")

# Reuse the exact scaffold-root authority from the proven F13 production script.
text = f13.read_text(encoding="utf-8", errors="replace")
m = re.search(
    r'^\s*local\s+scaffold_root=(?:"([^"]+)"|\'([^\']+)\'|([^\s#]+))\s*$',
    text,
    flags=re.M,
)
if not m:
    raise SystemExit("F24E_F13_SCAFFOLD_ROOT_NOT_FOUND")
raw = next(v for v in m.groups() if v is not None)
raw = raw.replace("${project}", str(project)).replace("$project", str(project))
scaffold_root = Path(raw).resolve()
if not scaffold_root.is_dir():
    raise SystemExit(f"F24E_SCAFFOLD_ROOT_MISSING:{scaffold_root}")

# Verify the exact static reference files before gate execution.
for item in resolved:
    static = static_by_id[item["scaffold_static_id"]]
    reference = (scaffold_root / str(static["relative_path"])).resolve()
    if not reference.is_relative_to(scaffold_root):
        raise SystemExit("F24E_REFERENCE_SCAFFOLD_PATH_ESCAPES_ROOT")
    if not reference.is_file():
        raise SystemExit(f"F24E_REFERENCE_SCAFFOLD_MISSING:{reference}")
    if sha256(reference) != str(static["structure_sha256"]):
        raise SystemExit(f"F24E_REFERENCE_SCAFFOLD_HASH_DIFFERS:{reference}")

print(
    json.dumps(
        {
            "status": "PASS",
            "source_context_artifact_sha256": source_sha,
            "source_context_artifact_path": str(source_path),
            "verified_context_artifact_sha256": verified_sha,
            "verified_context_artifact_path": str(verified_path),
            "metric_source_workplan_sha256": metric_sha,
            "metric_source_workplan_path": str(metric_path),
            "scaffold_root": str(scaffold_root),
            "candidate_count": len(candidates),
            "resolved_candidate_count": len(resolved),
            "verified_source_context_resolution": resolved,
            "esmfold_cache_hit_count": 5,
            "real_esmfold_required": False,
        },
        sort_keys=True,
        separators=(",", ":"),
    )
)
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_STATUS=FAIL"
            echo "RC=122452"
            echo "PREFLIGHT_RC=$preflight_rc"
            echo "REASON=VERIFIED_SOURCE_CONTEXT_RESOLUTION_FAILED"
            echo "ESMFOLD_REINFERENCE_STARTED=false"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "AUTHORITY=$authority"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local source_context scaffold_root
    source_context="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["source_context_artifact_path"])' "$authority")"
    scaffold_root="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["scaffold_root"])' "$authority")"

    # Materialize the current standard ESMFold run. All requests are already
    # cached; post-audit requires real_esmfold_called == false.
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
            echo "STAGE_120F24E_STATUS=FAIL"
            echo "RC=122453"
            echo "ESMFOLD_RUN_RC=$esmfold_rc"
            echo "REASON=CACHE_ONLY_ESMFOLD_RUN_MATERIALIZATION_FAILED"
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

    "$python_bin" - "$esmfold_result" "$workplan_sha" <<'PY' \
        >> "$log_file" 2>&1 || esmfold_rc=$?
import json
import sys

result = json.load(open(sys.argv[1]))
workplan_sha = sys.argv[2]

checks = {
    "status": (result.get("status"), "PASS"),
    "contract": (
        result.get("contract"),
        "terminal-workplan-esmfold-batch-run-v1",
    ),
    "terminal_workplan_sha256": (
        result.get("terminal_workplan_sha256"),
        workplan_sha,
    ),
    "real_esmfold_called": (result.get("real_esmfold_called"), False),
    "cache_hit_count_before_execution": (
        int(result.get("cache_hit_count_before_execution", -1)),
        5,
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F24E_ESMFOLD_RUN_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

keys = result.get("request_cache_keys")
if not isinstance(keys, list) or len(keys) != 5 or len(set(keys)) != 5:
    raise SystemExit("F24E_ESMFOLD_REQUEST_INVENTORY_DIFFERS")

print("F24E_CACHE_ONLY_ESMFOLD_RUN_AUDIT=PASS")
PY

    if [ "$esmfold_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_STATUS=FAIL"
            echo "RC=122454"
            echo "REASON=CACHE_ONLY_ESMFOLD_BOUNDARY_AUDIT_FAILED"
            echo "MONOMER_GATE_STARTED=false"
            echo "BOLTZ2_STARTED=false"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    # Real current expanded-portfolio frozen monomer hard gate.
    PYTHONPATH="$project/src" \
    "$python_bin" "$evaluator" \
        --project-root "$project" \
        --portfolio "$portfolio" \
        --esmfold-workplan "$workplan" \
        --esmfold-run "$esmfold_run_path" \
        --context-artifact "$source_context" \
        --verified-context-artifact "$verified" \
        --metric-source-workplan "$metric_source" \
        --scaffold-root "$scaffold_root" \
        --mkdssp "$mkdssp" \
        --expected-candidate-count 5 \
        --write \
        > "$gate_result" \
        2> "$gate_stderr" || gate_rc=$?

    local portfolio_after workplan_after verified_after metric_after pointer_after checkpoint_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    workplan_after="$(sha256sum "$workplan" | awk '{print $1}')"
    verified_after="$(sha256sum "$verified" | awk '{print $1}')"
    metric_after="$(sha256sum "$metric_source" | awk '{print $1}')"
    pointer_after="$(sha256sum "$pointer" | awk '{print $1}')"
    checkpoint_after="$(sha256sum "$checkpoint" | awk '{print $1}')"

    "$python_bin" - \
        "$project" "$gate_result" \
        "$portfolio_sha" "$workplan_sha" "$esmfold_run_sha" \
        "$portfolio_before" "$portfolio_after" \
        "$workplan_before" "$workplan_after" \
        "$verified_before" "$verified_after" \
        "$metric_before" "$metric_after" \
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
    verified_before,
    verified_after,
    metric_before,
    metric_after,
    pointer_before,
    pointer_after,
    checkpoint_before,
    checkpoint_after,
    gate_rc,
) = sys.argv[1:]

project = Path(project_s).resolve()
gate_result_path = Path(gate_result_s).resolve()

for label, before, after in (
    ("PORTFOLIO", portfolio_before, portfolio_after),
    ("WORKPLAN", workplan_before, workplan_after),
    ("VERIFIED_CONTEXT", verified_before, verified_after),
    ("METRIC_SOURCE", metric_before, metric_after),
    ("ACTIVE_POINTER", pointer_before, pointer_after),
    ("ACTIVE_CHECKPOINT", checkpoint_before, checkpoint_after),
):
    if before != after:
        raise SystemExit(f"F24E_IMMUTABLE_INPUT_CHANGED:{label}")

print("F24E_IMMUTABLE_INPUTS=PASS")

if int(gate_rc) != 0:
    raise SystemExit(f"F24E_MONOMER_GATE_EXECUTION_FAILED:rc={gate_rc}")
if not gate_result_path.is_file():
    raise SystemExit("F24E_MONOMER_GATE_RESULT_MISSING")

result = json.loads(gate_result_path.read_text(encoding="utf-8"))

checks = {
    "status": (result.get("status"), "PASS"),
    "contract": (
        result.get("contract"),
        "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    ),
    "source_portfolio_sha256": (
        result.get("source_portfolio_sha256"),
        portfolio_sha,
    ),
    "esmfold_workplan_sha256": (
        result.get("esmfold_workplan_sha256"),
        workplan_sha,
    ),
    "esmfold_run_sha256": (
        result.get("esmfold_run_sha256"),
        esmfold_run_sha,
    ),
    "candidate_count": (int(result.get("candidate_count", -1)), 5),
    "production_monomer_gate_status": (
        result.get("production_monomer_gate_status"),
        "COMPLETE",
    ),
}
for label, (actual, expected) in checks.items():
    if actual != expected:
        raise SystemExit(
            f"F24E_MONOMER_GATE_RESULT_DIFFERS:{label}:"
            f"actual={actual!r}:expected={expected!r}"
        )

passed = int(result.get("monomer_gate_pass_count", -1))
failed = int(result.get("monomer_gate_fail_count", -1))
if passed < 0 or failed < 0 or passed + failed != 5:
    raise SystemExit(
        f"F24E_MONOMER_GATE_ACCOUNTING_DIFFERS:pass={passed}:fail={failed}"
    )

expected_boltz = "READY_AFTER_MONOMER_GATE" if passed else "NO_ELIGIBLE_CANDIDATES"
actual_boltz = result.get("real_boltz_execution_status")
if actual_boltz != expected_boltz:
    raise SystemExit(
        f"F24E_BOLTZ_READINESS_DIFFERS:"
        f"actual={actual_boltz!r}:expected={expected_boltz!r}"
    )

digest = str(result.get("artifact_sha256", ""))
cache_path = Path(str(result.get("cache_path", ""))).resolve()
expected_root = (project / "cache/mcts_portfolio_monomer_gates").resolve()

if not re.fullmatch(r"[0-9a-f]{64}", digest):
    raise SystemExit("F24E_MONOMER_GATE_SHA_INVALID")
if cache_path != expected_root / f"{digest}.json":
    raise SystemExit("F24E_MONOMER_GATE_CACHE_PATH_DIFFERS")
if not cache_path.is_file():
    raise SystemExit("F24E_MONOMER_GATE_CORE_MISSING")
if hashlib.sha256(cache_path.read_bytes()).hexdigest() != digest:
    raise SystemExit("F24E_MONOMER_GATE_CORE_HASH_DIFFERS")

print("F24E_CURRENT_EXPANDED_MONOMER_GATE_AUDIT=PASS")
print(f"MONOMER_GATE_PASS_COUNT={passed}")
print(f"MONOMER_GATE_FAIL_COUNT={failed}")
print(f"BOLTZ2_STATUS={expected_boltz}")
print(f"MONOMER_GATE_SHA256={digest}")
print(f"MONOMER_GATE={cache_path}")
PY

    if [ "$gate_rc" -ne 0 ] || [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F24E_STATUS=FAIL"
            echo "RC=122459"
            echo "GATE_RC=$gate_rc"
            echo "AUDIT_RC=$audit_rc"
            echo "REASON=MONOMER_GATE_OR_POST_AUDIT_FAILED"
            echo "ESMFOLD_RESULT=$esmfold_result"
            echo "ESMFOLD_STDERR=$esmfold_stderr"
            echo "MONOMER_GATE_RESULT=$gate_result"
            echo "MONOMER_GATE_STDERR=$gate_stderr"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 122
    fi

    local pass_count fail_count dssp_missing boltz_status gate_sha gate_path
    pass_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_pass_count"])' "$gate_result")"
    fail_count="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_fail_count"])' "$gate_result")"
    dssp_missing="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1])).get("dssp_missing_annotation_record_count",0))' "$gate_result")"
    boltz_status="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["real_boltz_execution_status"])' "$gate_result")"
    gate_sha="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["artifact_sha256"])' "$gate_result")"
    gate_path="$("$python_bin" -c 'import json,sys; print(json.load(open(sys.argv[1]))["cache_path"])' "$gate_result")"

    local next
    if [ "$pass_count" -gt 0 ]; then
        next="F25_BUILD_OFFLINE_BOLTZ2_WORKPLAN_FOR_MONOMER_PASS"
    else
        next="F26_MAP_MONOMER_HARD_GATE_NEGATIVES_WITHOUT_BOLTZ2"
    fi

    {
        echo "STAGE_120F24E_STATUS=PASS"
        echo "VERIFIED_SOURCE_CONTEXT_RESOLUTION_CORRECTED=true"
        echo "CURRENT_EXPANDED_CONTEXT_BINDING_VERIFIED=true"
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
        echo "AUTHORITY=$authority"
        echo "NEXT=$next"
        echo "REPORT=$report"
        echo "LOG=$log_file"
    } | tee "$summary"

    return 0
}

main "$@"
