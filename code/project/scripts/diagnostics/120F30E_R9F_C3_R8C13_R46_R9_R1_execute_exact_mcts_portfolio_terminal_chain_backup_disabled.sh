#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R9_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_first_real_mcts_portfolio_terminal_evaluation_${STAMP}"

LINEAGE="$OUT/lineage.json"
INTERFACE_STDOUT="$OUT/portfolio_interface.stdout.json"
INTERFACE_STDERR="$OUT/portfolio_interface.stderr.log"
VALIDITY_STDOUT="$OUT/portfolio_validity.stdout.json"
VALIDITY_STDERR="$OUT/portfolio_validity.stderr.log"
CHEMISTRY_STDOUT="$OUT/portfolio_chemistry.stdout.json"
CHEMISTRY_STDERR="$OUT/portfolio_chemistry.stderr.log"
ANCHOR_STDOUT="$OUT/portfolio_anchor.stdout.json"
ANCHOR_STDERR="$OUT/portfolio_anchor.stderr.log"
TERMINAL_STDOUT="$OUT/portfolio_terminal.stdout.json"
TERMINAL_STDERR="$OUT/portfolio_terminal.stderr.log"
FINAL_AUDIT="$OUT/final_audit.json"

PORTFOLIO_INTERFACE_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_complex_interface_evidence.py"
PORTFOLIO_VALIDITY_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
PORTFOLIO_CHEMISTRY_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_interface_chemistry.py"
PORTFOLIO_ANCHOR_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_anchor_realization.py"
PORTFOLIO_TERMINAL_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

sha() {
    sha256sum "$1" | awk '{print $1}'
}

###############################################################################
# Preflight: R46_R8_R3 and R46_R9_R0A must be PASS.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "PYTHON_NOT_EXECUTABLE"

for f in \
    "$PORTFOLIO_INTERFACE_CLI" \
    "$PORTFOLIO_VALIDITY_CLI" \
    "$PORTFOLIO_CHEMISTRY_CLI" \
    "$PORTFOLIO_ANCHOR_CLI" \
    "$PORTFOLIO_TERMINAL_CLI"
do
    [ -s "$f" ] || fail 3 "PORTFOLIO_TERMINAL_CLI_MISSING:$f"
done

LATEST_R8_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R8_R3_fully_cached_current_run_artifact_interface_chain_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

LATEST_R0A_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R9_R0A_exact_portfolio_lineage_and_cli_contracts_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

[ -n "${LATEST_R8_SUMMARY:-}" ] && [ -s "$LATEST_R8_SUMMARY" ] \
    || fail 4 "R46_R8_R3_PASS_SUMMARY_NOT_FOUND"
[ -n "${LATEST_R0A_SUMMARY:-}" ] && [ -s "$LATEST_R0A_SUMMARY" ] \
    || fail 4 "R46_R9_R0A_PASS_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=PASS$' "$LATEST_R8_SUMMARY" \
    || fail 4 "R46_R8_R3_NOT_PASS"
grep -q '^R46_R9_R1_CORRECTED_EXECUTION_INPUT_READY=true$' "$LATEST_R0A_SUMMARY" \
    || fail 4 "R46_R9_R0A_INPUT_NOT_READY"
grep -q '^TERMINAL_LINEAGE_CLASSIFICATION=MCTS_PORTFOLIO_TERMINAL_CHAIN$' "$LATEST_R0A_SUMMARY" \
    || fail 4 "R46_R9_R0A_LINEAGE_NOT_PORTFOLIO"
grep -q '^MCTS_PORTFOLIO_CHAIN_READY=true$' "$LATEST_R0A_SUMMARY" \
    || fail 4 "R46_R9_R0A_PORTFOLIO_CHAIN_NOT_READY"

BOLTZ_RUN_ARTIFACT="$(
    grep -E '^CURRENT_RUN_BOLTZ_ARTIFACT=' "$LATEST_R8_SUMMARY" \
    | tail -1 | cut -d= -f2-
)"
[ -s "$BOLTZ_RUN_ARTIFACT" ] \
    || fail 4 "R46_R8_CURRENT_RUN_BOLTZ_ARTIFACT_MISSING"

###############################################################################
# Snapshot frozen source / active pointers.
###############################################################################

INTERFACE_SHA_BEFORE="$(sha "$PORTFOLIO_INTERFACE_CLI")"
VALIDITY_SHA_BEFORE="$(sha "$PORTFOLIO_VALIDITY_CLI")"
CHEMISTRY_SHA_BEFORE="$(sha "$PORTFOLIO_CHEMISTRY_CLI")"
ANCHOR_SHA_BEFORE="$(sha "$PORTFOLIO_ANCHOR_CLI")"
TERMINAL_SHA_BEFORE="$(sha "$PORTFOLIO_TERMINAL_CLI")"

REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
REGISTRY_PRESENT=false
REGISTRY_SHA_BEFORE=""
if [ -s "$REGISTRY" ]; then
    REGISTRY_PRESENT=true
    REGISTRY_SHA_BEFORE="$(sha "$REGISTRY")"
fi

###############################################################################
# Resolve the exact MCTS-portfolio lineage from the current Boltz run.
# Artifact contracts are read from actual JSON and content-address verified.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - "$PROJECT" "$BOLTZ_RUN_ARTIFACT" >"$LINEAGE" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
run_arg = pathlib.Path(sys.argv[2]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

def raw(path: pathlib.Path):
    doc = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(doc, dict):
        raise RuntimeError(f"artifact is not an object: {path}")
    return doc

def load_dynamic(path: pathlib.Path):
    doc = raw(path)
    contract = doc.get("contract")
    if not isinstance(contract, str) or not contract:
        raise RuntimeError(f"artifact contract missing: {path}")
    return load_content_addressed(path, contract)

def locate_sha(sha: str):
    if len(sha) != 64:
        raise RuntimeError(f"invalid artifact sha: {sha!r}")
    matches = sorted(
        {
            p.resolve()
            for p in (P / "cache").rglob(f"{sha}.json")
            if p.is_file()
        }
    )
    if len(matches) != 1:
        raise RuntimeError(
            f"artifact sha {sha} match count={len(matches)}: "
            + " | ".join(map(str, matches[:20]))
        )
    return matches[0]

run_path, run = load_content_addressed(
    run_arg,
    "boltz2-complex-batch-run-v1",
)

workplan_sha = str(run.get("boltz2_workplan_sha256", ""))
if len(workplan_sha) != 64:
    raise RuntimeError("current run lacks boltz2_workplan_sha256")

workplan_path = (
    P / "cache" / "boltz2_complex_workplans"
    / f"{workplan_sha}.json"
)
bw_path, bw = load_content_addressed(
    workplan_path,
    "boltz2-complex-execution-workplan-v1",
)

if bw.get("bridge_contract") != "mcts-portfolio-boltz2-workplan-bridge-v1":
    raise RuntimeError("Boltz workplan is not the MCTS portfolio bridge")

monomer_sha = str(bw.get("mcts_portfolio_monomer_gate_sha256", ""))
metric_sha = str(bw.get("metric_source_workplan_sha256", ""))
portfolio_sha = str(bw.get("source_portfolio_sha256", ""))

monomer_path = locate_sha(monomer_sha)
metric_path = locate_sha(metric_sha)
portfolio_path = locate_sha(portfolio_sha)

mg_path, mg = load_dynamic(monomer_path)
mw_path, mw = load_dynamic(metric_path)
pf_path, pf = load_dynamic(portfolio_path)

if mg.get("contract") != "mcts-portfolio-scaffold-conditioned-monomer-gate-v1":
    raise RuntimeError("actual MCTS portfolio monomer contract differs")

if mg.get("source_portfolio_sha256") != pf_path.stem:
    raise RuntimeError("monomer/portfolio provenance differs")
if bw.get("mcts_portfolio_monomer_gate_sha256") != mg_path.stem:
    raise RuntimeError("workplan/monomer provenance differs")
if bw.get("metric_source_workplan_sha256") != mw_path.stem:
    raise RuntimeError("workplan/metric-source provenance differs")
if bw.get("source_portfolio_sha256") != pf_path.stem:
    raise RuntimeError("workplan/portfolio provenance differs")

target_ids = {
    str(value)
    for value in (
        run.get("target_id"),
        bw.get("target_id"),
        mg.get("target_id"),
        mw.get("target_id"),
        pf.get("target_id"),
    )
}
if len(target_ids) != 1:
    raise RuntimeError(f"target identity differs: {sorted(target_ids)}")
target_id = next(iter(target_ids))

portfolio_count = int(pf.get("selected_candidate_count", -1))
monomer_count = int(mg.get("candidate_count", -1))
eligible_count = int(bw.get("eligible_candidate_count", -1))
task_count = int(bw.get("task_count", -1))

if portfolio_count <= 0 or monomer_count != portfolio_count:
    raise RuntimeError("portfolio/monomer candidate inventory differs")
if eligible_count <= 0 or task_count <= 0 or eligible_count != task_count:
    raise RuntimeError("MCTS portfolio Boltz eligible/task inventory differs")
if int(run.get("total_workplan_task_count", -1)) != task_count:
    raise RuntimeError("current run/workplan task inventory differs")
if int(run.get("verified_record_count", -1)) != task_count:
    raise RuntimeError("current run Boltz records are incomplete")

# Anchor realization uses the metric-source workplan packing provenance.
verified_sha = str(mw.get("verified_context_artifact_sha256", ""))
packing_root_sha = str(mw.get("packing_seed_root_artifact_sha256", ""))
verified_path = locate_sha(verified_sha)
packing_root_path = locate_sha(packing_root_sha)
vc_path, vc = load_dynamic(verified_path)
pr_path, pr = load_dynamic(packing_root_path)

if pr.get("verified_context_artifact_sha256") != vc_path.stem:
    raise RuntimeError("packing-root / verified-context provenance differs")

simultaneous_sha = str(vc.get("packing_artifact_sha256", ""))
simultaneous_path = locate_sha(simultaneous_sha)
sp_path, sp = load_dynamic(simultaneous_path)

if vc.get("packing_artifact_sha256") != sp_path.stem:
    raise RuntimeError("verified-context / simultaneous-packing provenance differs")

target_manifest = (
    P / "resources" / "targets" / target_id
    / "manifests" / "target_manifest.json"
)
target_patch = (
    P / "resources" / "target_patches"
    / target_id / "design_patch.yaml"
)
if not target_manifest.is_file():
    raise RuntimeError(f"target manifest missing: {target_manifest}")
if not target_patch.is_file():
    raise RuntimeError(f"target patch missing: {target_patch}")

# All upstream learning-state counters must still be zero.
for label, doc in (
    ("portfolio", pf),
    ("monomer", mg),
    ("workplan", bw),
    ("run", run),
):
    if int(doc.get("native_terminal_tree_backup_count", 0)) != 0:
        raise RuntimeError(f"{label} already contains native backup state")
    if int(doc.get("rl_replay_record_count", 0)) != 0:
        raise RuntimeError(f"{label} already contains replay state")

result = {
    "contract": "r46-r9-r1-exact-mcts-portfolio-terminal-lineage-v1",
    "target_id": target_id,
    "boltz_run_artifact": str(run_path),
    "boltz_run_sha256": run_path.stem,
    "boltz_workplan_artifact": str(bw_path),
    "boltz_workplan_sha256": bw_path.stem,
    "portfolio_artifact": str(pf_path),
    "portfolio_sha256": pf_path.stem,
    "portfolio_contract": pf.get("contract"),
    "monomer_gate_artifact": str(mg_path),
    "monomer_gate_sha256": mg_path.stem,
    "monomer_gate_contract": mg.get("contract"),
    "metric_source_workplan_artifact": str(mw_path),
    "metric_source_workplan_sha256": mw_path.stem,
    "metric_source_workplan_contract": mw.get("contract"),
    "verified_context_artifact": str(vc_path),
    "verified_context_sha256": vc_path.stem,
    "packing_root_artifact": str(pr_path),
    "packing_root_sha256": pr_path.stem,
    "simultaneous_packing_artifact": str(sp_path),
    "simultaneous_packing_sha256": sp_path.stem,
    "target_manifest": str(target_manifest),
    "target_patch": str(target_patch),
    "portfolio_candidate_count": portfolio_count,
    "monomer_candidate_count": monomer_count,
    "complex_candidate_count": eligible_count,
    "boltz_task_count": task_count,
    "native_terminal_tree_backup_count": 0,
    "rl_replay_record_count": 0,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

TARGET_ID="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["target_id"])' "$LINEAGE")"
BOLTZ_WORKPLAN="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["boltz_workplan_artifact"])' "$LINEAGE")"
PORTFOLIO_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["portfolio_artifact"])' "$LINEAGE")"
MONOMER_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["monomer_gate_artifact"])' "$LINEAGE")"
VERIFIED_CONTEXT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["verified_context_artifact"])' "$LINEAGE")"
PACKING_ROOT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["packing_root_artifact"])' "$LINEAGE")"
SIMULTANEOUS_PACKING="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["simultaneous_packing_artifact"])' "$LINEAGE")"
TARGET_MANIFEST="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["target_manifest"])' "$LINEAGE")"
TARGET_PATCH="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["target_patch"])' "$LINEAGE")"
PORTFOLIO_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["portfolio_candidate_count"])' "$LINEAGE")"
COMPLEX_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["complex_candidate_count"])' "$LINEAGE")"

###############################################################################
# 1. Candidate-bound MCTS-portfolio interface evidence.
#    Reuses the current Boltz run; no Boltz inference here.
###############################################################################

INTERFACE_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$PORTFOLIO_INTERFACE_CLI" \
    --project-root "$PROJECT" \
    --boltz-run-artifact "$BOLTZ_RUN_ARTIFACT" \
    --boltz-workplan "$BOLTZ_WORKPLAN" \
    --monomer-gate-artifact "$MONOMER_ARTIFACT" \
    --target-manifest "$TARGET_MANIFEST" \
    --target-patch "$TARGET_PATCH" \
    --expected-candidate-count "$COMPLEX_COUNT" \
    --write \
    >"$INTERFACE_STDOUT" \
    2>"$INTERFACE_STDERR" \
    || INTERFACE_RC=$?

if [ "$INTERFACE_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R1_PORTFOLIO_INTERFACE_BINDING_FAILED"
        echo "INTERFACE_RC=$INTERFACE_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "INTERFACE_STDOUT=$INTERFACE_STDOUT"
        echo "INTERFACE_STDERR=$INTERFACE_STDERR"
        echo "NEXT=R46_R9_R2_AUDIT_PORTFOLIO_INTERFACE_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 20
fi

INTERFACE_STATUS="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$INTERFACE_STDOUT")"
INTERFACE_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("cache_path") or "")' "$INTERFACE_STDOUT")"
INTERFACE_SHA="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' "$INTERFACE_STDOUT")"
INTERFACE_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("candidate_count",0))' "$INTERFACE_STDOUT")"

[ "$INTERFACE_STATUS" = "PASS" ] || fail 21 "PORTFOLIO_INTERFACE_STATUS_NOT_PASS"
[ -s "$INTERFACE_ARTIFACT" ] || fail 21 "PORTFOLIO_INTERFACE_ARTIFACT_MISSING"
[ "$INTERFACE_COUNT" -eq "$COMPLEX_COUNT" ] || fail 21 "PORTFOLIO_INTERFACE_COUNT_DIFFERS"

###############################################################################
# 2. Portfolio complex validity gate.
###############################################################################

VALIDITY_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$PORTFOLIO_VALIDITY_CLI" \
    --project-root "$PROJECT" \
    --interface-evidence-artifact "$INTERFACE_ARTIFACT" \
    --expected-candidate-count "$INTERFACE_COUNT" \
    --write \
    >"$VALIDITY_STDOUT" \
    2>"$VALIDITY_STDERR" \
    || VALIDITY_RC=$?

if [ "$VALIDITY_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R1_PORTFOLIO_VALIDITY_FAILED"
        echo "INTERFACE_RC=0"
        echo "VALIDITY_RC=$VALIDITY_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "VALIDITY_STDOUT=$VALIDITY_STDOUT"
        echo "VALIDITY_STDERR=$VALIDITY_STDERR"
        echo "NEXT=R46_R9_R2_AUDIT_PORTFOLIO_VALIDITY_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 22
fi

VALIDITY_STATUS="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$VALIDITY_STDOUT")"
VALIDITY_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("cache_path") or "")' "$VALIDITY_STDOUT")"
VALIDITY_SHA="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' "$VALIDITY_STDOUT")"
VALIDITY_PASS_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("validity_pass_count",0))' "$VALIDITY_STDOUT")"
VALIDITY_FAIL_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("validity_fail_count",0))' "$VALIDITY_STDOUT")"

[ "$VALIDITY_STATUS" = "PASS" ] || fail 23 "PORTFOLIO_VALIDITY_STATUS_NOT_PASS"
[ -s "$VALIDITY_ARTIFACT" ] || fail 23 "PORTFOLIO_VALIDITY_ARTIFACT_MISSING"

# Existing portfolio chemistry/terminal writer requires at least one rewarded
# passing complex. Preserve a hard fail-closed branch if this batch has none.
if [ "$VALIDITY_PASS_COUNT" -eq 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R1_ZERO_PORTFOLIO_VALIDITY_PASS_REQUIRES_NEGATIVE_ONLY_TERMINAL_ROUTE"
        echo "SOURCE_MODIFIED=false"
        echo "CACHE_MODIFIED=true"
        echo "GPU_USED=false"
        echo "BOLTZ_INFERENCE_EXECUTED=false"
        echo "PORTFOLIO_INTERFACE_EXECUTED=true"
        echo "PORTFOLIO_INTERFACE_ARTIFACT=$INTERFACE_ARTIFACT"
        echo "PORTFOLIO_VALIDITY_EXECUTED=true"
        echo "PORTFOLIO_VALIDITY_ARTIFACT=$VALIDITY_ARTIFACT"
        echo "VALIDITY_PASS_COUNT=0"
        echo "VALIDITY_FAIL_COUNT=$VALIDITY_FAIL_COUNT"
        echo "CHEMISTRY_EXECUTED=false"
        echo "ANCHOR_REALIZATION_EXECUTED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "MCTS_USED=false"
        echo "REPLAY_MODIFIED=false"
        echo "TRAINING_STARTED=false"
        echo "NEXT=R46_R9_R2_BIND_ZERO_VALIDITY_PASS_TO_NEGATIVE_ONLY_PORTFOLIO_TERMINAL_ROUTE_WITH_BACKUP_DISABLED"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=BLOCKED_ZERO_PASS"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 0
fi

###############################################################################
# 3. Portfolio interface chemistry for validity-passing candidates.
###############################################################################

CHEMISTRY_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$PORTFOLIO_CHEMISTRY_CLI" \
    --project-root "$PROJECT" \
    --interface-evidence-artifact "$INTERFACE_ARTIFACT" \
    --validity-gate-artifact "$VALIDITY_ARTIFACT" \
    --target-manifest "$TARGET_MANIFEST" \
    --target-patch "$TARGET_PATCH" \
    --expected-passing-count "$VALIDITY_PASS_COUNT" \
    --write \
    >"$CHEMISTRY_STDOUT" \
    2>"$CHEMISTRY_STDERR" \
    || CHEMISTRY_RC=$?

if [ "$CHEMISTRY_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R1_PORTFOLIO_CHEMISTRY_FAILED"
        echo "CHEMISTRY_RC=$CHEMISTRY_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "CHEMISTRY_STDOUT=$CHEMISTRY_STDOUT"
        echo "CHEMISTRY_STDERR=$CHEMISTRY_STDERR"
        echo "NEXT=R46_R9_R2_AUDIT_PORTFOLIO_CHEMISTRY_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 24
fi

CHEMISTRY_STATUS="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$CHEMISTRY_STDOUT")"
CHEMISTRY_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("cache_path") or "")' "$CHEMISTRY_STDOUT")"
CHEMISTRY_SHA="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' "$CHEMISTRY_STDOUT")"
CHEMISTRY_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("candidate_count",0))' "$CHEMISTRY_STDOUT")"

[ "$CHEMISTRY_STATUS" = "PASS" ] || fail 25 "PORTFOLIO_CHEMISTRY_STATUS_NOT_PASS"
[ -s "$CHEMISTRY_ARTIFACT" ] || fail 25 "PORTFOLIO_CHEMISTRY_ARTIFACT_MISSING"
[ "$CHEMISTRY_COUNT" -eq "$VALIDITY_PASS_COUNT" ] || fail 25 "PORTFOLIO_CHEMISTRY_COUNT_DIFFERS"

###############################################################################
# 4. Portfolio anchor realization against exact packing provenance.
###############################################################################

ANCHOR_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$PORTFOLIO_ANCHOR_CLI" \
    --project-root "$PROJECT" \
    --chemistry-artifact "$CHEMISTRY_ARTIFACT" \
    --validity-gate-artifact "$VALIDITY_ARTIFACT" \
    --packing-root-artifact "$PACKING_ROOT" \
    --verified-context-artifact "$VERIFIED_CONTEXT" \
    --simultaneous-packing-artifact "$SIMULTANEOUS_PACKING" \
    --expected-candidate-count "$VALIDITY_PASS_COUNT" \
    --write \
    >"$ANCHOR_STDOUT" \
    2>"$ANCHOR_STDERR" \
    || ANCHOR_RC=$?

if [ "$ANCHOR_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R1_PORTFOLIO_ANCHOR_FAILED"
        echo "ANCHOR_RC=$ANCHOR_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "ANCHOR_STDOUT=$ANCHOR_STDOUT"
        echo "ANCHOR_STDERR=$ANCHOR_STDERR"
        echo "NEXT=R46_R9_R2_AUDIT_PORTFOLIO_ANCHOR_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 26
fi

ANCHOR_STATUS="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$ANCHOR_STDOUT")"
ANCHOR_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("cache_path") or "")' "$ANCHOR_STDOUT")"
ANCHOR_SHA="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' "$ANCHOR_STDOUT")"
ANCHOR_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("candidate_count",0))' "$ANCHOR_STDOUT")"

[ "$ANCHOR_STATUS" = "PASS" ] || fail 27 "PORTFOLIO_ANCHOR_STATUS_NOT_PASS"
[ -s "$ANCHOR_ARTIFACT" ] || fail 27 "PORTFOLIO_ANCHOR_ARTIFACT_MISSING"
[ "$ANCHOR_COUNT" -eq "$VALIDITY_PASS_COUNT" ] || fail 27 "PORTFOLIO_ANCHOR_COUNT_DIFFERS"

###############################################################################
# 5. First controlled real MCTS-portfolio terminal evaluation.
#    This generates pending_backup_payload only; no native tree mutation.
###############################################################################

TERMINAL_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$PORTFOLIO_TERMINAL_CLI" \
    --project-root "$PROJECT" \
    --portfolio-artifact "$PORTFOLIO_ARTIFACT" \
    --monomer-gate-artifact "$MONOMER_ARTIFACT" \
    --interface-evidence-artifact "$INTERFACE_ARTIFACT" \
    --validity-gate-artifact "$VALIDITY_ARTIFACT" \
    --chemistry-artifact "$CHEMISTRY_ARTIFACT" \
    --anchor-realization-artifact "$ANCHOR_ARTIFACT" \
    --expected-candidate-count "$PORTFOLIO_COUNT" \
    --write \
    >"$TERMINAL_STDOUT" \
    2>"$TERMINAL_STDERR" \
    || TERMINAL_RC=$?

if [ "$TERMINAL_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R1_MCTS_PORTFOLIO_TERMINAL_EVALUATION_FAILED"
        echo "TERMINAL_RC=$TERMINAL_RC"
        echo "TERMINAL_EVALUATION_STARTED=true"
        echo "TERMINAL_EVALUATION_WRITTEN=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "TERMINAL_STDOUT=$TERMINAL_STDOUT"
        echo "TERMINAL_STDERR=$TERMINAL_STDERR"
        echo "NEXT=R46_R9_R2_AUDIT_MCTS_PORTFOLIO_TERMINAL_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 28
fi

TERMINAL_STATUS="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("status",""))' "$TERMINAL_STDOUT")"
TERMINAL_ARTIFACT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("cache_path") or "")' "$TERMINAL_STDOUT")"
TERMINAL_ARTIFACT_SHA="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' "$TERMINAL_STDOUT")"
REWARDED_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("rewarded_candidate_count",0))' "$TERMINAL_STDOUT")"
BACKUP_READY_COUNT="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1])).get("backup_ready_count",0))' "$TERMINAL_STDOUT")"

[ "$TERMINAL_STATUS" = "PASS" ] || fail 29 "PORTFOLIO_TERMINAL_STATUS_NOT_PASS"
[ -s "$TERMINAL_ARTIFACT" ] || fail 29 "PORTFOLIO_TERMINAL_ARTIFACT_MISSING"

###############################################################################
# Final exact audit: provenance, candidate coverage, pending backup payload,
# and zero applied learning state.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$LINEAGE" \
  "$INTERFACE_ARTIFACT" \
  "$VALIDITY_ARTIFACT" \
  "$CHEMISTRY_ARTIFACT" \
  "$ANCHOR_ARTIFACT" \
  "$TERMINAL_ARTIFACT" \
  >"$FINAL_AUDIT" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
lineage = json.loads(pathlib.Path(sys.argv[2]).read_text(encoding="utf-8"))
paths = [pathlib.Path(x).resolve() for x in sys.argv[3:]]

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

contracts = [
    "mcts-portfolio-complex-interface-evidence-v1",
    "mcts-portfolio-complex-validity-gate-v1",
    "mcts-portfolio-interface-chemistry-v1",
    "mcts-portfolio-anchor-realization-v1",
    "mcts-portfolio-terminal-evaluation-v1",
]
loaded = [
    load_content_addressed(path, contract)
    for path, contract in zip(paths, contracts)
]

(interface_path, interface), (validity_path, validity), \
(chemistry_path, chemistry), (anchor_path, anchor), \
(terminal_path, terminal) = loaded

# Load portfolio/monomer dynamically from exact lineage.
def load_dynamic(path_string):
    path = pathlib.Path(path_string).resolve()
    doc = json.loads(path.read_text(encoding="utf-8"))
    return load_content_addressed(path, doc["contract"])

portfolio_path, portfolio = load_dynamic(lineage["portfolio_artifact"])
monomer_path, monomer = load_dynamic(lineage["monomer_gate_artifact"])

portfolio_count = int(lineage["portfolio_candidate_count"])
complex_count = int(lineage["complex_candidate_count"])
validity_pass = int(validity.get("validity_pass_count", -1))

provenance_ready = (
    monomer.get("source_portfolio_sha256") == portfolio_path.stem
    and interface.get("source_monomer_gate_sha256") == monomer_path.stem
    and interface.get("source_portfolio_sha256") == portfolio_path.stem
    and interface.get("source_boltz_run_sha256") == lineage["boltz_run_sha256"]
    and interface.get("source_boltz_workplan_sha256")
        == lineage["boltz_workplan_sha256"]
    and validity.get("source_interface_evidence_sha256") == interface_path.stem
    and chemistry.get("source_interface_evidence_sha256") == interface_path.stem
    and chemistry.get("source_validity_gate_sha256") == validity_path.stem
    and anchor.get("source_chemistry_artifact_sha256") == chemistry_path.stem
    and anchor.get("source_validity_gate_sha256") == validity_path.stem
    and terminal.get("source_portfolio_sha256") == portfolio_path.stem
    and terminal.get("source_monomer_gate_sha256") == monomer_path.stem
    and terminal.get("source_interface_evidence_sha256") == interface_path.stem
    and terminal.get("source_validity_gate_sha256") == validity_path.stem
    and terminal.get("source_chemistry_artifact_sha256") == chemistry_path.stem
    and terminal.get("source_anchor_realization_sha256") == anchor_path.stem
)

coverage_ready = (
    int(portfolio.get("selected_candidate_count", -1)) == portfolio_count
    and int(monomer.get("candidate_count", -1)) == portfolio_count
    and int(interface.get("candidate_count", -1)) == complex_count
    and int(validity.get("candidate_count", -1)) == complex_count
    and int(chemistry.get("candidate_count", -1)) == validity_pass
    and int(anchor.get("candidate_count", -1)) == validity_pass
    and int(terminal.get("candidate_count", -1)) == portfolio_count
)

decisions = terminal.get("decisions")
if not isinstance(decisions, list):
    decisions = []

decision_ids = [str(x.get("candidate_id", "")) for x in decisions]
fingerprints = [str(x.get("decision_fingerprint", "")) for x in decisions]

decisions_ready = (
    len(decisions) == portfolio_count
    and "" not in decision_ids
    and len(set(decision_ids)) == portfolio_count
    and "" not in fingerprints
    and len(set(fingerprints)) == portfolio_count
    and all(x.get("backup_ready") is True for x in decisions)
    and all(x.get("backup_applied") is False for x in decisions)
    and all(int(x.get("native_terminal_tree_backup_count", -1)) == 0 for x in decisions)
    and all(int(x.get("rl_replay_record_count", -1)) == 0 for x in decisions)
)

payload_ready = (
    decisions_ready
    and all(
        isinstance(x.get("pending_backup_payload"), dict)
        and x["pending_backup_payload"].get("candidate_id") == x.get("candidate_id")
        and x["pending_backup_payload"].get("root_id") == x.get("root_id")
        and x["pending_backup_payload"].get("task_id") == x.get("task_id")
        and x["pending_backup_payload"].get("terminal_node_id")
            == x.get("search_path_node_ids", [])[-1]
        and x["pending_backup_payload"].get("search_path_node_ids")
            == x.get("search_path_node_ids")
        and x["pending_backup_payload"].get("path_fingerprint")
            == x.get("path_fingerprint")
        and float(x["pending_backup_payload"].get("target_value"))
            == float(x.get("backup_value"))
        and x["pending_backup_payload"].get(
            "source_terminal_decision_fingerprint"
        ) == x.get("decision_fingerprint")
        for x in decisions
    )
)

sources = (portfolio, monomer, interface, validity, chemistry, anchor, terminal)
learning_state_clean = all(
    int(x.get("native_terminal_tree_backup_count", 0)) == 0
    and int(x.get("rl_replay_record_count", 0)) == 0
    for x in sources
)

terminal_ready = (
    terminal_path.stem == pathlib.Path(sys.argv[7]).stem
    and int(terminal.get("candidate_count", -1)) == portfolio_count
    and int(terminal.get("rewarded_candidate_count", -1)) > 0
    and int(terminal.get("backup_ready_count", -1)) == portfolio_count
    and terminal.get("terminal_metric_mapping_status") == "FROZEN"
    and terminal.get("production_terminal_evaluator_status") == "COMPLETE"
    and terminal.get("exactly_once_backup_status") == "PENDING_LEDGER_COMMIT"
    and terminal.get("production_mcts_eligible") is False
    and terminal.get("production_rl_training_eligible") is False
    and provenance_ready
    and coverage_ready
    and decisions_ready
    and payload_ready
    and learning_state_clean
)

print(json.dumps({
    "portfolio_candidate_count": portfolio_count,
    "complex_candidate_count": complex_count,
    "validity_pass_count": validity_pass,
    "validity_fail_count": int(validity.get("validity_fail_count", -1)),
    "terminal_status_counts": terminal.get("terminal_status_counts", {}),
    "rewarded_candidate_count": int(terminal.get("rewarded_candidate_count", -1)),
    "backup_ready_count": int(terminal.get("backup_ready_count", -1)),
    "terminal_reward_minimum": terminal.get("terminal_reward_minimum"),
    "terminal_reward_median": terminal.get("terminal_reward_median"),
    "terminal_reward_maximum": terminal.get("terminal_reward_maximum"),
    "metric_config_fingerprint": terminal.get("metric_config_fingerprint"),
    "provenance_ready": provenance_ready,
    "candidate_coverage_ready": coverage_ready,
    "terminal_decisions_ready": decisions_ready,
    "pending_backup_payload_ready": payload_ready,
    "learning_state_clean": learning_state_clean,
    "native_terminal_tree_backup_count":
        int(terminal.get("native_terminal_tree_backup_count", -1)),
    "rl_replay_record_count":
        int(terminal.get("rl_replay_record_count", -1)),
    "first_controlled_real_mcts_portfolio_terminal_evaluation_ready":
        terminal_ready,
}, indent=2, sort_keys=True))
PY

grep -q '"first_controlled_real_mcts_portfolio_terminal_evaluation_ready": true' \
    "$FINAL_AUDIT" \
    || fail 30 "R46_R9_R1_FINAL_TERMINAL_AUDIT_FAILED"

###############################################################################
# Source/registry postflight.
###############################################################################

INTERFACE_SHA_AFTER="$(sha "$PORTFOLIO_INTERFACE_CLI")"
VALIDITY_SHA_AFTER="$(sha "$PORTFOLIO_VALIDITY_CLI")"
CHEMISTRY_SHA_AFTER="$(sha "$PORTFOLIO_CHEMISTRY_CLI")"
ANCHOR_SHA_AFTER="$(sha "$PORTFOLIO_ANCHOR_CLI")"
TERMINAL_SHA_AFTER="$(sha "$PORTFOLIO_TERMINAL_CLI")"

SOURCE_UNCHANGED=true
for pair in \
    "$INTERFACE_SHA_BEFORE:$INTERFACE_SHA_AFTER" \
    "$VALIDITY_SHA_BEFORE:$VALIDITY_SHA_AFTER" \
    "$CHEMISTRY_SHA_BEFORE:$CHEMISTRY_SHA_AFTER" \
    "$ANCHOR_SHA_BEFORE:$ANCHOR_SHA_AFTER" \
    "$TERMINAL_SHA_BEFORE:$TERMINAL_SHA_AFTER"
do
    before="${pair%%:*}"
    after="${pair##*:}"
    [ "$before" = "$after" ] || SOURCE_UNCHANGED=false
done

REGISTRY_UNCHANGED=true
if [ "$REGISTRY_PRESENT" = true ]; then
    REGISTRY_SHA_AFTER="$(sha "$REGISTRY")"
    [ "$REGISTRY_SHA_BEFORE" = "$REGISTRY_SHA_AFTER" ] \
        || REGISTRY_UNCHANGED=false
fi

FINAL_READY=false
if [ "$SOURCE_UNCHANGED" = true ] && [ "$REGISTRY_UNCHANGED" = true ]; then
    FINAL_READY=true
fi

STATUS_COUNTS="$("$PYTHON" -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1]))["terminal_status_counts"],separators=(",",":")))' "$FINAL_AUDIT")"
REWARD_MIN="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["terminal_reward_minimum"])' "$FINAL_AUDIT")"
REWARD_MED="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["terminal_reward_median"])' "$FINAL_AUDIT")"
REWARD_MAX="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["terminal_reward_maximum"])' "$FINAL_AUDIT")"
METRIC_FP="$("$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["metric_config_fingerprint"])' "$FINAL_AUDIT")"

{
    if [ "$FINAL_READY" = "true" ]; then
        echo "CLASSIFICATION=R46_R9_R1_FIRST_CONTROLLED_REAL_MCTS_PORTFOLIO_TERMINAL_EVALUATION_PROVEN_WITH_NATIVE_BACKUP_DISABLED"
    else
        echo "CLASSIFICATION=R46_R9_R1_POSTFLIGHT_SOURCE_OR_REGISTRY_REVIEW_REQUIRED"
    fi

    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=true"
    echo "GPU_USED=false"
    echo "ESMFOLD_INFERENCE_EXECUTED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"

    echo "PORTFOLIO_INTERFACE_EXECUTED=true"
    echo "PORTFOLIO_INTERFACE_ARTIFACT=$INTERFACE_ARTIFACT"
    echo "PORTFOLIO_INTERFACE_ARTIFACT_SHA256=$INTERFACE_SHA"
    echo "PORTFOLIO_INTERFACE_CANDIDATE_COUNT=$INTERFACE_COUNT"

    echo "PORTFOLIO_VALIDITY_EXECUTED=true"
    echo "PORTFOLIO_VALIDITY_ARTIFACT=$VALIDITY_ARTIFACT"
    echo "PORTFOLIO_VALIDITY_ARTIFACT_SHA256=$VALIDITY_SHA"
    echo "VALIDITY_PASS_COUNT=$VALIDITY_PASS_COUNT"
    echo "VALIDITY_FAIL_COUNT=$VALIDITY_FAIL_COUNT"

    echo "PORTFOLIO_CHEMISTRY_EXECUTED=true"
    echo "PORTFOLIO_CHEMISTRY_ARTIFACT=$CHEMISTRY_ARTIFACT"
    echo "PORTFOLIO_CHEMISTRY_ARTIFACT_SHA256=$CHEMISTRY_SHA"

    echo "PORTFOLIO_ANCHOR_REALIZATION_EXECUTED=true"
    echo "PORTFOLIO_ANCHOR_ARTIFACT=$ANCHOR_ARTIFACT"
    echo "PORTFOLIO_ANCHOR_ARTIFACT_SHA256=$ANCHOR_SHA"

    echo "TERMINAL_EVALUATION_STARTED=true"
    echo "TERMINAL_EVALUATION_WRITTEN=true"
    echo "TERMINAL_EVALUATION_ARTIFACT=$TERMINAL_ARTIFACT"
    echo "TERMINAL_EVALUATION_ARTIFACT_SHA256=$TERMINAL_ARTIFACT_SHA"
    echo "TERMINAL_CANDIDATE_COUNT=$PORTFOLIO_COUNT"
    echo "TERMINAL_STATUS_COUNTS=$STATUS_COUNTS"
    echo "REWARDED_CANDIDATE_COUNT=$REWARDED_COUNT"
    echo "BACKUP_READY_COUNT=$BACKUP_READY_COUNT"
    echo "TERMINAL_REWARD_MINIMUM=$REWARD_MIN"
    echo "TERMINAL_REWARD_MEDIAN=$REWARD_MED"
    echo "TERMINAL_REWARD_MAXIMUM=$REWARD_MAX"
    echo "TERMINAL_METRIC_CONFIG_FINGERPRINT=$METRIC_FP"

    echo "TERMINAL_METRIC_MAPPING_STATUS=FROZEN"
    echo "PRODUCTION_TERMINAL_EVALUATOR_STATUS=COMPLETE"
    echo "EXACTLY_ONCE_BACKUP_STATUS=PENDING_LEDGER_COMMIT"

    echo "PENDING_BACKUP_PAYLOAD_READY=true"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "NATIVE_BACKUP_APPLIED=false"
    echo "MCTS_USED=false"
    echo "SAME_TREE_CONTINUATION_STARTED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"
    echo "CHECKPOINT_MODIFIED=false"
    echo "REGISTRY_MODIFIED=$([ "$REGISTRY_UNCHANGED" = true ] && echo false || echo true)"

    echo "TERMINAL_SOURCES_UNCHANGED=$SOURCE_UNCHANGED"
    echo "MODEL_REGISTRY_UNCHANGED=$REGISTRY_UNCHANGED"

    if [ "$FINAL_READY" = "true" ]; then
        echo "FIRST_CONTROLLED_REAL_TERMINAL_EVALUATION_READY=true"
        echo "R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_INPUT_READY=true"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R10_AUDIT_PENDING_BACKUP_PAYLOAD_AND_EXACTLY_ONCE_NATIVE_TREE_COMMIT_BOUNDARY_BEFORE_ANY_BACKUP"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=PASS"
    else
        echo "FIRST_CONTROLLED_REAL_TERMINAL_EVALUATION_READY=false"
        echo "R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_INPUT_READY=false"
        echo "NEXT=R46_R9_R2_AUDIT_POSTFLIGHT_IMMUTABILITY_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R1_STATUS=FAIL"
    fi

    echo "LINEAGE=$LINEAGE"
    echo "FINAL_AUDIT=$FINAL_AUDIT"
    echo "INTERFACE_STDOUT=$INTERFACE_STDOUT"
    echo "INTERFACE_STDERR=$INTERFACE_STDERR"
    echo "VALIDITY_STDOUT=$VALIDITY_STDOUT"
    echo "VALIDITY_STDERR=$VALIDITY_STDERR"
    echo "CHEMISTRY_STDOUT=$CHEMISTRY_STDOUT"
    echo "CHEMISTRY_STDERR=$CHEMISTRY_STDERR"
    echo "ANCHOR_STDOUT=$ANCHOR_STDOUT"
    echo "ANCHOR_STDERR=$ANCHOR_STDERR"
    echo "TERMINAL_STDOUT=$TERMINAL_STDOUT"
    echo "TERMINAL_STDERR=$TERMINAL_STDERR"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"

[ "$FINAL_READY" = true ]
