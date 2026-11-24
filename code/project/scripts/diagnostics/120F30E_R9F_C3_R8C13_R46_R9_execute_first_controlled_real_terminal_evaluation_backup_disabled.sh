#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R9"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_first_controlled_real_terminal_evaluation_${STAMP}"

VALIDITY_STDOUT="$OUT/validity.stdout.json"
VALIDITY_STDERR="$OUT/validity.stderr.log"
CHEMISTRY_STDOUT="$OUT/chemistry.stdout.json"
CHEMISTRY_STDERR="$OUT/chemistry.stderr.log"
ANCHOR_STDOUT="$OUT/anchor.stdout.json"
ANCHOR_STDERR="$OUT/anchor.stderr.log"
TERMINAL_STDOUT="$OUT/terminal.stdout.json"
TERMINAL_STDERR="$OUT/terminal.stderr.log"
LINEAGE="$OUT/lineage.json"
FINAL_AUDIT="$OUT/final_audit.json"

VALIDITY_CLI="$PROJECT/scripts/data/cache_complex_validity_gate.py"
CHEMISTRY_CLI="$PROJECT/scripts/data/cache_complex_interface_chemistry.py"
ANCHOR_CLI="$PROJECT/scripts/data/cache_anchor_realization_evidence.py"
TERMINAL_CLI="$PROJECT/scripts/data/cache_production_terminal_evaluations.py"
TERMINAL_METRIC_SRC="$PROJECT/src/foldbindrl/terminal/production_terminal_evaluator.py"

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
# Preflight: latest R46_R8_R3 must be PASS.
###############################################################################

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "PYTHON_NOT_EXECUTABLE"

for f in \
    "$VALIDITY_CLI" \
    "$CHEMISTRY_CLI" \
    "$ANCHOR_CLI" \
    "$TERMINAL_CLI" \
    "$TERMINAL_METRIC_SRC"
do
    [ -s "$f" ] || fail 3 "REQUIRED_TERMINAL_SOURCE_MISSING:$f"
done

LATEST_R8_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R8_R3_fully_cached_current_run_artifact_interface_chain_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

[ -n "${LATEST_R8_SUMMARY:-}" ] && [ -s "$LATEST_R8_SUMMARY" ] \
    || fail 4 "R46_R8_R3_PASS_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=PASS$' "$LATEST_R8_SUMMARY" \
    || fail 4 "R46_R8_R3_NOT_PASS"
grep -q '^R46_R9_CONTROLLED_TERMINAL_EVALUATION_INPUT_READY=true$' "$LATEST_R8_SUMMARY" \
    || fail 4 "R46_R9_INPUT_NOT_READY"

INTERFACE_ARTIFACT="$(
    grep -E '^INTERFACE_EVIDENCE_ARTIFACT=' "$LATEST_R8_SUMMARY" \
    | tail -1 | cut -d= -f2-
)"
RUN_ARTIFACT="$(
    grep -E '^CURRENT_RUN_BOLTZ_ARTIFACT=' "$LATEST_R8_SUMMARY" \
    | tail -1 | cut -d= -f2-
)"

[ -s "$INTERFACE_ARTIFACT" ] || fail 4 "R8_INTERFACE_ARTIFACT_MISSING"
[ -s "$RUN_ARTIFACT" ] || fail 4 "R8_BOLTZ_RUN_ARTIFACT_MISSING"

###############################################################################
# Freeze source hashes before evaluation.
###############################################################################

VALIDITY_SHA_BEFORE="$(sha "$VALIDITY_CLI")"
CHEMISTRY_SHA_BEFORE="$(sha "$CHEMISTRY_CLI")"
ANCHOR_SHA_BEFORE="$(sha "$ANCHOR_CLI")"
TERMINAL_CLI_SHA_BEFORE="$(sha "$TERMINAL_CLI")"
TERMINAL_METRIC_SHA_BEFORE="$(sha "$TERMINAL_METRIC_SRC")"

REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
REGISTRY_PRESENT=false
REGISTRY_SHA_BEFORE=""
if [ -s "$REGISTRY" ]; then
    REGISTRY_PRESENT=true
    REGISTRY_SHA_BEFORE="$(sha "$REGISTRY")"
fi

###############################################################################
# Resolve exact lineage from the new R46_R8 current-run interface artifact.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$INTERFACE_ARTIFACT" \
  "$RUN_ARTIFACT" \
  >"$LINEAGE" <<'PY'
from __future__ import annotations

import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
interface_arg = pathlib.Path(sys.argv[2]).resolve()
run_arg = pathlib.Path(sys.argv[3]).resolve()

sys.path.insert(0, str(P / "src"))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

interface_path, interface = load_content_addressed(
    interface_arg,
    "boltz2-complex-interface-evidence-collection-v1",
)
run_path, run = load_content_addressed(
    run_arg,
    "boltz2-complex-batch-run-v1",
)

if interface.get("source_boltz_run_sha256") != run_path.stem:
    raise SystemExit("R46_R9_INTERFACE_RUN_PROVENANCE_DIFFERS")

boltz_workplan_sha = str(interface["source_boltz_workplan_sha256"])
boltz_workplan_path = (
    P / "cache" / "boltz2_complex_workplans"
    / f"{boltz_workplan_sha}.json"
)
bw_path, bw = load_content_addressed(
    boltz_workplan_path,
    "boltz2-complex-execution-workplan-v1",
)

terminal_workplan_sha = str(bw["terminal_workplan_sha256"])
monomer_sha = str(bw["production_monomer_gate_sha256"])

terminal_workplan_path = (
    P / "cache" / "terminal_workplans"
    / f"{terminal_workplan_sha}.json"
)
monomer_path = (
    P / "cache" / "production_monomer_gates"
    / f"{monomer_sha}.json"
)

tw_path, tw = load_content_addressed(
    terminal_workplan_path,
    "packing-bound-structure-terminal-workplan-v1",
)
mg_path, mg = load_content_addressed(
    monomer_path,
    "production-scaffold-conditioned-monomer-gate-v1",
)

if mg.get("terminal_workplan_sha256") != tw_path.stem:
    raise SystemExit("R46_R9_MONOMER_TERMINAL_WORKPLAN_PROVENANCE_DIFFERS")

if bw.get("production_monomer_gate_sha256") != mg_path.stem:
    raise SystemExit("R46_R9_BOLTZ_MONOMER_GATE_PROVENANCE_DIFFERS")

target_ids = {
    str(interface.get("target_id")),
    str(bw.get("target_id")),
    str(tw.get("target_id")),
    str(mg.get("target_id")),
}
if len(target_ids) != 1:
    raise SystemExit("R46_R9_TARGET_ID_PROVENANCE_DIFFERS")

target_id = next(iter(target_ids))

verified_sha = str(tw["verified_context_artifact_sha256"])
packing_root_sha = str(tw["packing_seed_root_artifact_sha256"])

verified_path = (
    P / "cache" / "rotamer_verified_contexts"
    / f"{verified_sha}.json"
)
packing_root_path = (
    P / "cache" / "packing_bound_seed_roots"
    / f"{packing_root_sha}.json"
)

vc_path, vc = load_content_addressed(
    verified_path,
    "rotamer-verified-mcts-context-collection-v1",
)
pr_path, pr = load_content_addressed(
    packing_root_path,
    "packing-bound-mcts-seed-root-collection-v1",
)

if pr.get("verified_context_artifact_sha256") != vc_path.stem:
    raise SystemExit("R46_R9_PACKING_ROOT_VERIFIED_CONTEXT_PROVENANCE_DIFFERS")

simultaneous_packing_sha = str(vc["packing_artifact_sha256"])
simultaneous_packing_path = (
    P / "cache" / "simultaneous_sidechain_packings"
    / f"{simultaneous_packing_sha}.json"
)
sp_path, sp = load_content_addressed(
    simultaneous_packing_path,
    "simultaneous-sidechain-packing-v1",
)

if vc.get("packing_artifact_sha256") != sp_path.stem:
    raise SystemExit("R46_R9_VERIFIED_CONTEXT_PACKING_PROVENANCE_DIFFERS")

target_manifest = (
    P / "resources" / "targets" / target_id
    / "manifests" / "target_manifest.json"
)
target_patch = (
    P / "resources" / "target_patches"
    / target_id / "design_patch.yaml"
)

if not target_manifest.is_file():
    raise SystemExit(f"R46_R9_TARGET_MANIFEST_MISSING:{target_manifest}")
if not target_patch.is_file():
    raise SystemExit(f"R46_R9_TARGET_PATCH_MISSING:{target_patch}")

candidate_count = int(tw["candidate_count"])
monomer_count = int(mg["candidate_count"])
interface_count = int(interface["record_count"])

if candidate_count <= 0 or monomer_count != candidate_count:
    raise SystemExit("R46_R9_TERMINAL_MONOMER_CANDIDATE_INVENTORY_DIFFERS")

doc = {
    "contract": "r46-r9-controlled-terminal-lineage-v1",
    "target_id": target_id,
    "interface_artifact": str(interface_path),
    "interface_sha256": interface_path.stem,
    "boltz_run_artifact": str(run_path),
    "boltz_run_sha256": run_path.stem,
    "boltz_workplan_artifact": str(bw_path),
    "boltz_workplan_sha256": bw_path.stem,
    "terminal_workplan_artifact": str(tw_path),
    "terminal_workplan_sha256": tw_path.stem,
    "monomer_gate_artifact": str(mg_path),
    "monomer_gate_sha256": mg_path.stem,
    "verified_context_artifact": str(vc_path),
    "verified_context_sha256": vc_path.stem,
    "packing_root_artifact": str(pr_path),
    "packing_root_sha256": pr_path.stem,
    "simultaneous_packing_artifact": str(sp_path),
    "simultaneous_packing_sha256": sp_path.stem,
    "target_manifest": str(target_manifest),
    "target_patch": str(target_patch),
    "terminal_candidate_count": candidate_count,
    "interface_record_count": interface_count,
    "mcts_backup_count": 0,
    "rl_replay_record_count": 0,
    "terminal_evaluation_started": False,
}
print(json.dumps(doc, indent=2, sort_keys=True))
PY

TARGET_ID="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["target_id"])' \
      "$LINEAGE"
)"
TERMINAL_WORKPLAN="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_workplan_artifact"])' \
      "$LINEAGE"
)"
MONOMER_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["monomer_gate_artifact"])' \
      "$LINEAGE"
)"
VERIFIED_CONTEXT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["verified_context_artifact"])' \
      "$LINEAGE"
)"
PACKING_ROOT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["packing_root_artifact"])' \
      "$LINEAGE"
)"
SIMULTANEOUS_PACKING="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["simultaneous_packing_artifact"])' \
      "$LINEAGE"
)"
TARGET_MANIFEST="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["target_manifest"])' \
      "$LINEAGE"
)"
TARGET_PATCH="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["target_patch"])' \
      "$LINEAGE"
)"
TERMINAL_CANDIDATE_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_candidate_count"])' \
      "$LINEAGE"
)"
INTERFACE_RECORD_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["interface_record_count"])' \
      "$LINEAGE"
)"

###############################################################################
# 1. Real complex-validity gate over the R46_R8 interface artifact.
###############################################################################

VALIDITY_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$VALIDITY_CLI" \
    --project-root "$PROJECT" \
    --interface-evidence-artifact "$INTERFACE_ARTIFACT" \
    --expected-record-count "$INTERFACE_RECORD_COUNT" \
    --write \
    >"$VALIDITY_STDOUT" \
    2>"$VALIDITY_STDERR" \
    || VALIDITY_RC=$?

if [ "$VALIDITY_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_COMPLEX_VALIDITY_EXECUTION_FAILED"
        echo "VALIDITY_RC=$VALIDITY_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "MCTS_USED=false"
        echo "TRAINING_STARTED=false"
        echo "VALIDITY_STDOUT=$VALIDITY_STDOUT"
        echo "VALIDITY_STDERR=$VALIDITY_STDERR"
        echo "NEXT=R46_R9_R1_AUDIT_VALIDITY_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 20
fi

VALIDITY_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$VALIDITY_STDOUT"
)"
VALIDITY_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$VALIDITY_STDOUT"
)"
VALIDITY_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$VALIDITY_STDOUT"
)"
VALIDITY_PASS_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("validity_pass_count",0))' \
      "$VALIDITY_STDOUT"
)"
VALIDITY_FAIL_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("validity_fail_count",0))' \
      "$VALIDITY_STDOUT"
)"

[ "$VALIDITY_STATUS" = "PASS" ] || fail 21 "VALIDITY_STATUS_NOT_PASS"
[ -s "$VALIDITY_ARTIFACT" ] || fail 21 "VALIDITY_ARTIFACT_MISSING"

###############################################################################
# Fail closed if there are zero validity-passing complexes.
#
# Existing generic chemistry/anchor producers are non-empty-passing-set
# producers. Do not fabricate empty chemistry or anchor documents merely to
# force the production terminal evaluator through.
###############################################################################

if [ "$VALIDITY_PASS_COUNT" -eq 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_ZERO_VALIDITY_PASS_REQUIRES_FROZEN_ZERO_PASS_TERMINAL_ROUTE"
        echo "SOURCE_MODIFIED=false"
        echo "CACHE_MODIFIED=true"
        echo "GPU_USED=false"
        echo "BOLTZ_INFERENCE_EXECUTED=false"
        echo "VALIDITY_GATE_EXECUTED=true"
        echo "VALIDITY_GATE_ARTIFACT=$VALIDITY_ARTIFACT"
        echo "VALIDITY_GATE_ARTIFACT_SHA256=$VALIDITY_SHA"
        echo "VALIDITY_PASS_COUNT=0"
        echo "VALIDITY_FAIL_COUNT=$VALIDITY_FAIL_COUNT"
        echo "CHEMISTRY_EXECUTED=false"
        echo "ANCHOR_REALIZATION_EXECUTED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "TERMINAL_EVALUATION_WRITTEN=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "MCTS_USED=false"
        echo "REPLAY_MODIFIED=false"
        echo "TRAINING_STARTED=false"
        echo "CHECKPOINT_MODIFIED=false"
        echo "REAL_TERMINAL_EXECUTION_ALLOWED=false"
        echo "NEXT=R46_R9_R1_BIND_CURRENT_GENERIC_VALIDITY_ZERO_PASS_TO_FROZEN_HARD_GATE_TERMINAL_ROUTE_WITH_BACKUP_DISABLED"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=BLOCKED_ZERO_PASS"
        echo "LINEAGE=$LINEAGE"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 0
fi

###############################################################################
# 2. Real observed interface chemistry for validity-passing complexes.
###############################################################################

CHEMISTRY_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$CHEMISTRY_CLI" \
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
        echo "CLASSIFICATION=R46_R9_INTERFACE_CHEMISTRY_EXECUTION_FAILED"
        echo "VALIDITY_RC=0"
        echo "CHEMISTRY_RC=$CHEMISTRY_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "CHEMISTRY_STDOUT=$CHEMISTRY_STDOUT"
        echo "CHEMISTRY_STDERR=$CHEMISTRY_STDERR"
        echo "NEXT=R46_R9_R1_AUDIT_CHEMISTRY_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 22
fi

CHEMISTRY_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$CHEMISTRY_STDOUT"
)"
CHEMISTRY_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$CHEMISTRY_STDOUT"
)"
CHEMISTRY_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$CHEMISTRY_STDOUT"
)"

[ "$CHEMISTRY_STATUS" = "PASS" ] || fail 23 "CHEMISTRY_STATUS_NOT_PASS"
[ -s "$CHEMISTRY_ARTIFACT" ] || fail 23 "CHEMISTRY_ARTIFACT_MISSING"

###############################################################################
# 3. Real anchor realization against the same packing/context provenance.
###############################################################################

ANCHOR_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$ANCHOR_CLI" \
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
        echo "CLASSIFICATION=R46_R9_ANCHOR_REALIZATION_EXECUTION_FAILED"
        echo "VALIDITY_RC=0"
        echo "CHEMISTRY_RC=0"
        echo "ANCHOR_RC=$ANCHOR_RC"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "ANCHOR_STDOUT=$ANCHOR_STDOUT"
        echo "ANCHOR_STDERR=$ANCHOR_STDERR"
        echo "NEXT=R46_R9_R1_AUDIT_ANCHOR_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 24
fi

ANCHOR_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$ANCHOR_STDOUT"
)"
ANCHOR_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$ANCHOR_STDOUT"
)"
ANCHOR_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$ANCHOR_STDOUT"
)"

[ "$ANCHOR_STATUS" = "PASS" ] || fail 25 "ANCHOR_STATUS_NOT_PASS"
[ -s "$ANCHOR_ARTIFACT" ] || fail 25 "ANCHOR_ARTIFACT_MISSING"

###############################################################################
# 4. First controlled real production terminal evaluation.
#
# This writes decisions and pending_backup_payload only.
# It does NOT apply any native MCTS backup.
###############################################################################

TERMINAL_RC=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" "$TERMINAL_CLI" \
    --project-root "$PROJECT" \
    --terminal-workplan "$TERMINAL_WORKPLAN" \
    --monomer-gate-artifact "$MONOMER_ARTIFACT" \
    --interface-evidence-artifact "$INTERFACE_ARTIFACT" \
    --validity-gate-artifact "$VALIDITY_ARTIFACT" \
    --chemistry-artifact "$CHEMISTRY_ARTIFACT" \
    --anchor-realization-artifact "$ANCHOR_ARTIFACT" \
    --expected-candidate-count "$TERMINAL_CANDIDATE_COUNT" \
    --write \
    >"$TERMINAL_STDOUT" \
    2>"$TERMINAL_STDERR" \
    || TERMINAL_RC=$?

if [ "$TERMINAL_RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_PRODUCTION_TERMINAL_EVALUATION_FAILED"
        echo "VALIDITY_RC=0"
        echo "CHEMISTRY_RC=0"
        echo "ANCHOR_RC=0"
        echo "TERMINAL_RC=$TERMINAL_RC"
        echo "TERMINAL_EVALUATION_STARTED=true"
        echo "TERMINAL_EVALUATION_WRITTEN=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "TERMINAL_STDOUT=$TERMINAL_STDOUT"
        echo "TERMINAL_STDERR=$TERMINAL_STDERR"
        echo "NEXT=R46_R9_R1_AUDIT_TERMINAL_EVALUATOR_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit 26
fi

TERMINAL_STATUS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' \
      "$TERMINAL_STDOUT"
)"
TERMINAL_ARTIFACT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("cache_path") or "")' \
      "$TERMINAL_STDOUT"
)"
TERMINAL_SHA="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("artifact_sha256") or "")' \
      "$TERMINAL_STDOUT"
)"
REWARDED_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("rewarded_candidate_count",0))' \
      "$TERMINAL_STDOUT"
)"
BACKUP_READY_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("backup_ready_count",0))' \
      "$TERMINAL_STDOUT"
)"

[ "$TERMINAL_STATUS" = "PASS" ] || fail 27 "TERMINAL_STATUS_NOT_PASS"
[ -s "$TERMINAL_ARTIFACT" ] || fail 27 "TERMINAL_ARTIFACT_MISSING"

###############################################################################
# Final audit: exact provenance, terminal decisions, zero applied backups.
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
interface_arg = pathlib.Path(sys.argv[3]).resolve()
validity_arg = pathlib.Path(sys.argv[4]).resolve()
chemistry_arg = pathlib.Path(sys.argv[5]).resolve()
anchor_arg = pathlib.Path(sys.argv[6]).resolve()
terminal_arg = pathlib.Path(sys.argv[7]).resolve()

sys.path.insert(0, str(P / "src"))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

interface_path, interface = load_content_addressed(
    interface_arg,
    "boltz2-complex-interface-evidence-collection-v1",
)
validity_path, validity = load_content_addressed(
    validity_arg,
    "boltz2-complex-validity-gate-collection-v1",
)
chemistry_path, chemistry = load_content_addressed(
    chemistry_arg,
    "boltz2-validity-passing-interface-chemistry-collection-v1",
)
anchor_path, anchor = load_content_addressed(
    anchor_arg,
    "predicted-complex-anchor-realization-collection-v1",
)
terminal_path, terminal = load_content_addressed(
    terminal_arg,
    "production-structure-terminal-evaluation-collection-v1",
)

expected_terminal_workplan_sha = lineage["terminal_workplan_sha256"]
expected_monomer_sha = lineage["monomer_gate_sha256"]
candidate_count = int(lineage["terminal_candidate_count"])

decisions = terminal.get("decisions")
if not isinstance(decisions, list):
    decisions = []

all_decisions_backup_ready = (
    len(decisions) == candidate_count
    and all(row.get("backup_ready") is True for row in decisions)
)
all_decisions_unapplied = (
    len(decisions) == candidate_count
    and all(row.get("backup_applied") is False for row in decisions)
    and all(int(row.get("mcts_backup_count", -1)) == 0 for row in decisions)
    and all(int(row.get("rl_replay_record_count", -1)) == 0 for row in decisions)
)

pending_payload_ready = (
    len(decisions) == candidate_count
    and all(
        isinstance(row.get("pending_backup_payload"), dict)
        and row["pending_backup_payload"].get("root_id") == row.get("root_id")
        and float(row["pending_backup_payload"].get("target_value"))
            == float(row.get("backup_value"))
        for row in decisions
    )
)

provenance_ready = (
    validity.get("source_interface_evidence_sha256")
        == interface_path.stem
    and chemistry.get("source_interface_evidence_sha256")
        == interface_path.stem
    and chemistry.get("source_validity_gate_sha256")
        == validity_path.stem
    and anchor.get("source_chemistry_artifact_sha256")
        == chemistry_path.stem
    and anchor.get("source_validity_gate_sha256")
        == validity_path.stem
    and terminal.get("source_terminal_workplan_sha256")
        == expected_terminal_workplan_sha
    and terminal.get("source_monomer_gate_sha256")
        == expected_monomer_sha
    and terminal.get("source_interface_evidence_sha256")
        == interface_path.stem
    and terminal.get("source_validity_gate_sha256")
        == validity_path.stem
    and terminal.get("source_chemistry_artifact_sha256")
        == chemistry_path.stem
    and terminal.get("source_anchor_realization_sha256")
        == anchor_path.stem
)

terminal_ready = (
    terminal_path.stem == terminal_arg.stem
    and int(terminal.get("candidate_count", -1)) == candidate_count
    and int(terminal.get("rewarded_candidate_count", -1)) > 0
    and int(terminal.get("backup_ready_count", -1)) == candidate_count
    and terminal.get("terminal_metric_mapping_status") == "FROZEN"
    and terminal.get("production_terminal_evaluator_status") == "COMPLETE"
    and terminal.get("exactly_once_backup_status") == "PENDING_LEDGER_COMMIT"
    and int(terminal.get("mcts_backup_count", -1)) == 0
    and int(terminal.get("rl_replay_record_count", -1)) == 0
    and terminal.get("production_mcts_eligible") is False
    and terminal.get("production_rl_training_eligible") is False
    and all_decisions_backup_ready
    and all_decisions_unapplied
    and pending_payload_ready
    and provenance_ready
)

status_counts = terminal.get("terminal_status_counts", {})

print(json.dumps({
    "terminal_artifact_sha256": terminal_path.stem,
    "candidate_count": candidate_count,
    "terminal_status_counts": status_counts,
    "rewarded_candidate_count":
        int(terminal.get("rewarded_candidate_count", -1)),
    "backup_ready_count":
        int(terminal.get("backup_ready_count", -1)),
    "terminal_reward_minimum":
        terminal.get("terminal_reward_minimum"),
    "terminal_reward_median":
        terminal.get("terminal_reward_median"),
    "terminal_reward_maximum":
        terminal.get("terminal_reward_maximum"),
    "metric_config_fingerprint":
        terminal.get("metric_config_fingerprint"),
    "all_decisions_backup_ready": all_decisions_backup_ready,
    "all_decisions_unapplied": all_decisions_unapplied,
    "pending_backup_payload_ready": pending_payload_ready,
    "provenance_ready": provenance_ready,
    "mcts_backup_count":
        int(terminal.get("mcts_backup_count", -1)),
    "rl_replay_record_count":
        int(terminal.get("rl_replay_record_count", -1)),
    "first_controlled_real_terminal_evaluation_ready":
        terminal_ready,
}, indent=2, sort_keys=True))
PY

grep -q '"first_controlled_real_terminal_evaluation_ready": true' \
    "$FINAL_AUDIT" \
    || fail 28 "R46_R9_FINAL_TERMINAL_AUDIT_FAILED"

###############################################################################
# Frozen source / registry postflight.
###############################################################################

VALIDITY_SHA_AFTER="$(sha "$VALIDITY_CLI")"
CHEMISTRY_SHA_AFTER="$(sha "$CHEMISTRY_CLI")"
ANCHOR_SHA_AFTER="$(sha "$ANCHOR_CLI")"
TERMINAL_CLI_SHA_AFTER="$(sha "$TERMINAL_CLI")"
TERMINAL_METRIC_SHA_AFTER="$(sha "$TERMINAL_METRIC_SRC")"

REGISTRY_UNCHANGED=true
if [ "$REGISTRY_PRESENT" = true ]; then
    REGISTRY_SHA_AFTER="$(sha "$REGISTRY")"
    if [ "$REGISTRY_SHA_BEFORE" != "$REGISTRY_SHA_AFTER" ]; then
        REGISTRY_UNCHANGED=false
    fi
fi

SOURCE_UNCHANGED=true
for pair in \
    "$VALIDITY_SHA_BEFORE:$VALIDITY_SHA_AFTER" \
    "$CHEMISTRY_SHA_BEFORE:$CHEMISTRY_SHA_AFTER" \
    "$ANCHOR_SHA_BEFORE:$ANCHOR_SHA_AFTER" \
    "$TERMINAL_CLI_SHA_BEFORE:$TERMINAL_CLI_SHA_AFTER" \
    "$TERMINAL_METRIC_SHA_BEFORE:$TERMINAL_METRIC_SHA_AFTER"
do
    before="${pair%%:*}"
    after="${pair##*:}"
    if [ "$before" != "$after" ]; then
        SOURCE_UNCHANGED=false
    fi
done

FINAL_READY=false
if [ "$SOURCE_UNCHANGED" = true ] && [ "$REGISTRY_UNCHANGED" = true ]; then
    FINAL_READY=true
fi

TERMINAL_REWARD_MIN="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_reward_minimum"])' \
      "$FINAL_AUDIT"
)"
TERMINAL_REWARD_MED="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_reward_median"])' \
      "$FINAL_AUDIT"
)"
TERMINAL_REWARD_MAX="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["terminal_reward_maximum"])' \
      "$FINAL_AUDIT"
)"
METRIC_FP="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1]))["metric_config_fingerprint"])' \
      "$FINAL_AUDIT"
)"
STATUS_COUNTS="$(
    "$PYTHON" -c \
      'import json,sys; print(json.dumps(json.load(open(sys.argv[1]))["terminal_status_counts"], separators=(",",":")))' \
      "$FINAL_AUDIT"
)"

{
    if [ "$FINAL_READY" = true ]; then
        echo "CLASSIFICATION=R46_R9_FIRST_CONTROLLED_REAL_PRODUCTION_TERMINAL_EVALUATION_PROVEN_WITH_NATIVE_BACKUP_DISABLED"
    else
        echo "CLASSIFICATION=R46_R9_POSTFLIGHT_SOURCE_OR_REGISTRY_REVIEW_REQUIRED"
    fi

    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=true"
    echo "GPU_USED=false"
    echo "ESMFOLD_INFERENCE_EXECUTED=false"
    echo "BOLTZ_INFERENCE_EXECUTED=false"

    echo "VALIDITY_GATE_EXECUTED=true"
    echo "VALIDITY_GATE_ARTIFACT=$VALIDITY_ARTIFACT"
    echo "VALIDITY_GATE_ARTIFACT_SHA256=$VALIDITY_SHA"
    echo "VALIDITY_PASS_COUNT=$VALIDITY_PASS_COUNT"
    echo "VALIDITY_FAIL_COUNT=$VALIDITY_FAIL_COUNT"

    echo "CHEMISTRY_EXECUTED=true"
    echo "CHEMISTRY_ARTIFACT=$CHEMISTRY_ARTIFACT"
    echo "CHEMISTRY_ARTIFACT_SHA256=$CHEMISTRY_SHA"

    echo "ANCHOR_REALIZATION_EXECUTED=true"
    echo "ANCHOR_ARTIFACT=$ANCHOR_ARTIFACT"
    echo "ANCHOR_ARTIFACT_SHA256=$ANCHOR_SHA"

    echo "TERMINAL_EVALUATION_STARTED=true"
    echo "TERMINAL_EVALUATION_WRITTEN=true"
    echo "TERMINAL_EVALUATION_ARTIFACT=$TERMINAL_ARTIFACT"
    echo "TERMINAL_EVALUATION_ARTIFACT_SHA256=$TERMINAL_SHA"
    echo "TERMINAL_CANDIDATE_COUNT=$TERMINAL_CANDIDATE_COUNT"
    echo "TERMINAL_STATUS_COUNTS=$STATUS_COUNTS"
    echo "REWARDED_CANDIDATE_COUNT=$REWARDED_COUNT"
    echo "BACKUP_READY_COUNT=$BACKUP_READY_COUNT"
    echo "TERMINAL_REWARD_MINIMUM=$TERMINAL_REWARD_MIN"
    echo "TERMINAL_REWARD_MEDIAN=$TERMINAL_REWARD_MED"
    echo "TERMINAL_REWARD_MAXIMUM=$TERMINAL_REWARD_MAX"
    echo "TERMINAL_METRIC_CONFIG_FINGERPRINT=$METRIC_FP"

    echo "TERMINAL_METRIC_MAPPING_STATUS=FROZEN"
    echo "PRODUCTION_TERMINAL_EVALUATOR_STATUS=COMPLETE"
    echo "EXACTLY_ONCE_BACKUP_STATUS=PENDING_LEDGER_COMMIT"

    echo "NATIVE_BACKUP_STARTED=false"
    echo "NATIVE_BACKUP_APPLIED=false"
    echo "MCTS_USED=false"
    echo "SAME_TREE_CONTINUATION_STARTED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"
    echo "PROMOTION_STARTED=false"
    echo "CHECKPOINT_MODIFIED=false"
    echo "REGISTRY_MODIFIED=$([ "$REGISTRY_UNCHANGED" = true ] && echo false || echo true)"

    echo "PENDING_BACKUP_PAYLOAD_READY=true"
    echo "FIRST_CONTROLLED_REAL_TERMINAL_EVALUATION_READY=true"
    echo "REAL_TERMINAL_EXECUTION_ALLOWED=true"

    echo "TERMINAL_SOURCES_UNCHANGED=$SOURCE_UNCHANGED"
    echo "MODEL_REGISTRY_UNCHANGED=$REGISTRY_UNCHANGED"

    if [ "$FINAL_READY" = true ]; then
        echo "R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_INPUT_READY=true"
        echo "NEXT=120F30E_R9F_C3_R8C13_R46_R10_AUDIT_PENDING_BACKUP_PAYLOAD_AND_EXACTLY_ONCE_NATIVE_TREE_COMMIT_BOUNDARY_BEFORE_ANY_BACKUP"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=PASS"
    else
        echo "R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_INPUT_READY=false"
        echo "NEXT=R46_R9_R1_AUDIT_POSTFLIGHT_IMMUTABILITY_FAILURE"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_STATUS=FAIL"
    fi

    echo "LINEAGE=$LINEAGE"
    echo "FINAL_AUDIT=$FINAL_AUDIT"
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
