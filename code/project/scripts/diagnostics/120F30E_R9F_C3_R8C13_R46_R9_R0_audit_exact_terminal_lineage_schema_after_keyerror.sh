#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R9_R0"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_terminal_lineage_schema_audit_${STAMP}"
REPORT="$OUT/terminal_lineage_schema_audit.json"

mkdir -p "$OUT"

[ -d "$PROJECT" ] || {
    echo "ERROR=PROJECT_NOT_FOUND"
    exit 2
}
[ -x "$PYTHON" ] || {
    echo "ERROR=PYTHON_NOT_EXECUTABLE"
    exit 2
}

LATEST_R8_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R8_R3_fully_cached_current_run_artifact_interface_chain_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

[ -n "${LATEST_R8_SUMMARY:-}" ] && [ -s "$LATEST_R8_SUMMARY" ] || {
    echo "ERROR=R46_R8_R3_PASS_SUMMARY_NOT_FOUND"
    exit 3
}

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R8_R3_STATUS=PASS$' "$LATEST_R8_SUMMARY" || {
    echo "ERROR=R46_R8_R3_NOT_PASS"
    exit 3
}

INTERFACE_ARTIFACT="$(
    grep -E '^INTERFACE_EVIDENCE_ARTIFACT=' "$LATEST_R8_SUMMARY" \
    | tail -1 | cut -d= -f2-
)"
RUN_ARTIFACT="$(
    grep -E '^CURRENT_RUN_BOLTZ_ARTIFACT=' "$LATEST_R8_SUMMARY" \
    | tail -1 | cut -d= -f2-
)"

[ -s "$INTERFACE_ARTIFACT" ] || {
    echo "ERROR=R8_INTERFACE_ARTIFACT_MISSING"
    exit 3
}
[ -s "$RUN_ARTIFACT" ] || {
    echo "ERROR=R8_BOLTZ_RUN_ARTIFACT_MISSING"
    exit 3
}

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$INTERFACE_ARTIFACT" \
  "$RUN_ARTIFACT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import hashlib
import json
import pathlib
import sys

P = pathlib.Path(sys.argv[1]).resolve()
interface_arg = pathlib.Path(sys.argv[2]).resolve()
run_arg = pathlib.Path(sys.argv[3]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

GENERIC_BOLTZ_WORKPLAN_BRIDGE = ""
PORTFOLIO_BOLTZ_WORKPLAN_BRIDGE = (
    "mcts-portfolio-boltz2-workplan-bridge-v1"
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
    raise SystemExit("R46_R9_R0_INTERFACE_RUN_SHA_DIFFERS")

boltz_workplan_sha = str(interface.get("source_boltz_workplan_sha256", ""))
if len(boltz_workplan_sha) != 64:
    raise SystemExit("R46_R9_R0_BOLTZ_WORKPLAN_SHA_MISSING")

boltz_workplan_path = (
    P / "cache" / "boltz2_complex_workplans"
    / f"{boltz_workplan_sha}.json"
)
bw_path, bw = load_content_addressed(
    boltz_workplan_path,
    "boltz2-complex-execution-workplan-v1",
)

bridge_contract = bw.get("bridge_contract")
keys = sorted(str(k) for k in bw)

classification = "UNKNOWN_BOLTZ_WORKPLAN_LINEAGE"
resolved = {}
missing = []
cli_inventory = {}

def add_artifact(
    label: str,
    path: pathlib.Path,
    contract: str,
):
    if not path.is_file():
        missing.append(f"{label}:{path}")
        resolved[label] = {
            "path": str(path),
            "exists": False,
            "contract_expected": contract,
        }
        return None, None

    p, doc = load_content_addressed(path, contract)
    resolved[label] = {
        "path": str(p),
        "sha256": p.stem,
        "exists": True,
        "contract": doc.get("contract"),
        "keys": sorted(str(k) for k in doc),
        "target_id": doc.get("target_id"),
    }
    return p, doc


if bridge_contract == PORTFOLIO_BOLTZ_WORKPLAN_BRIDGE:
    classification = "MCTS_PORTFOLIO_TERMINAL_CHAIN"

    monomer_sha = str(
        bw.get("mcts_portfolio_monomer_gate_sha256", "")
    )
    metric_sha = str(
        bw.get("metric_source_workplan_sha256", "")
    )
    portfolio_sha = str(
        bw.get("source_portfolio_sha256", "")
    )

    if len(monomer_sha) != 64:
        missing.append(
            "FIELD:mcts_portfolio_monomer_gate_sha256"
        )
    if len(metric_sha) != 64:
        missing.append(
            "FIELD:metric_source_workplan_sha256"
        )
    if len(portfolio_sha) != 64:
        missing.append(
            "FIELD:source_portfolio_sha256"
        )

    if len(monomer_sha) == 64:
        add_artifact(
            "mcts_portfolio_monomer_gate",
            (
                P / "cache" / "mcts_portfolio_monomer_gates"
                / f"{monomer_sha}.json"
            ),
            "mcts-portfolio-monomer-gate-v1",
        )

    if len(metric_sha) == 64:
        add_artifact(
            "metric_source_workplan",
            (
                P / "cache" / "terminal_workplans"
                / f"{metric_sha}.json"
            ),
            "packing-bound-structure-terminal-workplan-v1",
        )

    if len(portfolio_sha) == 64:
        add_artifact(
            "mcts_terminal_candidate_portfolio",
            (
                P / "cache"
                / "mcts_terminal_candidate_portfolios"
                / f"{portfolio_sha}.json"
            ),
            "mcts-terminal-candidate-portfolio-v1",
        )

    cli_paths = {
        "portfolio_interface":
            P / "scripts" / "data"
            / "cache_mcts_portfolio_complex_interface_evidence.py",
        "portfolio_validity":
            P / "scripts" / "data"
            / "cache_mcts_portfolio_complex_validity_gate.py",
        "portfolio_chemistry":
            P / "scripts" / "data"
            / "cache_mcts_portfolio_interface_chemistry.py",
        "portfolio_anchor":
            P / "scripts" / "data"
            / "cache_mcts_portfolio_anchor_realization.py",
        "portfolio_terminal":
            P / "scripts" / "data"
            / "cache_mcts_portfolio_terminal_evaluations.py",
    }

    for label, path in cli_paths.items():
        cli_inventory[label] = {
            "path": str(path),
            "exists": path.is_file(),
            "sha256": (
                hashlib.sha256(path.read_bytes()).hexdigest()
                if path.is_file() else None
            ),
        }
        if not path.is_file():
            missing.append(f"CLI:{label}:{path}")

elif (
    "terminal_workplan_sha256" in bw
    and "production_monomer_gate_sha256" in bw
):
    classification = "GENERIC_PRODUCTION_TERMINAL_CHAIN"

    terminal_sha = str(bw["terminal_workplan_sha256"])
    monomer_sha = str(bw["production_monomer_gate_sha256"])

    add_artifact(
        "generic_terminal_workplan",
        (
            P / "cache" / "terminal_workplans"
            / f"{terminal_sha}.json"
        ),
        "packing-bound-structure-terminal-workplan-v1",
    )
    add_artifact(
        "generic_production_monomer_gate",
        (
            P / "cache" / "production_monomer_gates"
            / f"{monomer_sha}.json"
        ),
        "production-scaffold-conditioned-monomer-gate-v1",
    )

else:
    classification = "UNRESOLVED_BOLTZ_WORKPLAN_LINEAGE"

target_ids = {
    value.get("target_id")
    for value in resolved.values()
    if value.get("target_id") is not None
}
target_ids.add(bw.get("target_id"))
target_ids.discard(None)

target_consistent = len(target_ids) <= 1

# The R46_R8_R3 interface is generic. For an MCTS portfolio workplan,
# it is geometry-valid but is not the candidate-bound terminal interface
# contract required by portfolio terminal evaluation.
r8_interface_terminal_compatible = (
    classification == "GENERIC_PRODUCTION_TERMINAL_CHAIN"
)

portfolio_chain_ready = (
    classification == "MCTS_PORTFOLIO_TERMINAL_CHAIN"
    and not missing
    and target_consistent
    and all(
        row["exists"]
        for row in cli_inventory.values()
    )
)

generic_chain_ready = (
    classification == "GENERIC_PRODUCTION_TERMINAL_CHAIN"
    and not missing
    and target_consistent
)

doc = {
    "contract":
        "r46-r9-r0-exact-terminal-lineage-schema-audit-v1",
    "interface_artifact": str(interface_path),
    "interface_contract": interface.get("contract"),
    "interface_sha256": interface_path.stem,
    "run_artifact": str(run_path),
    "run_sha256": run_path.stem,
    "boltz_workplan": str(bw_path),
    "boltz_workplan_sha256": bw_path.stem,
    "boltz_workplan_bridge_contract": bridge_contract,
    "boltz_workplan_keys": keys,
    "terminal_lineage_classification": classification,
    "resolved_artifacts": resolved,
    "cli_inventory": cli_inventory,
    "missing_requirements": missing,
    "target_ids": sorted(str(x) for x in target_ids),
    "target_identity_consistent": target_consistent,
    "r46_r8_generic_interface_terminal_compatible":
        r8_interface_terminal_compatible,
    "mcts_portfolio_chain_ready": portfolio_chain_ready,
    "generic_chain_ready": generic_chain_ready,
    "r46_r9_original_assumption_valid":
        classification == "GENERIC_PRODUCTION_TERMINAL_CHAIN",
    "r46_r9_original_key_terminal_workplan_present":
        "terminal_workplan_sha256" in bw,
    "r46_r9_original_key_production_monomer_present":
        "production_monomer_gate_sha256" in bw,
    "portfolio_key_monomer_present":
        "mcts_portfolio_monomer_gate_sha256" in bw,
    "portfolio_key_metric_source_present":
        "metric_source_workplan_sha256" in bw,
    "portfolio_key_source_portfolio_present":
        "source_portfolio_sha256" in bw,
    "source_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
}
print(json.dumps(doc, indent=2, sort_keys=True))
PY

RC=$?

CLASSIFICATION="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("terminal_lineage_classification",""))' \
      "$REPORT" 2>/dev/null || true
)"
BRIDGE="$(
    "$PYTHON" -c \
      'import json,sys; print(json.load(open(sys.argv[1])).get("boltz_workplan_bridge_contract",""))' \
      "$REPORT" 2>/dev/null || true
)"
PORTFOLIO_READY="$(
    "$PYTHON" -c \
      'import json,sys; print(str(json.load(open(sys.argv[1])).get("mcts_portfolio_chain_ready",False)).lower())' \
      "$REPORT" 2>/dev/null || true
)"
GENERIC_READY="$(
    "$PYTHON" -c \
      'import json,sys; print(str(json.load(open(sys.argv[1])).get("generic_chain_ready",False)).lower())' \
      "$REPORT" 2>/dev/null || true
)"
ORIGINAL_ASSUMPTION="$(
    "$PYTHON" -c \
      'import json,sys; print(str(json.load(open(sys.argv[1])).get("r46_r9_original_assumption_valid",False)).lower())' \
      "$REPORT" 2>/dev/null || true
)"
MISSING_COUNT="$(
    "$PYTHON" -c \
      'import json,sys; print(len(json.load(open(sys.argv[1])).get("missing_requirements",[])))' \
      "$REPORT" 2>/dev/null || true
)"

{
    echo "CLASSIFICATION=R46_R9_R0_EXACT_TERMINAL_LINEAGE_SCHEMA_AUDITED_AFTER_PRESTART_KEYERROR"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"

    echo "TERMINAL_LINEAGE_CLASSIFICATION=$CLASSIFICATION"
    echo "BOLTZ_WORKPLAN_BRIDGE_CONTRACT=$BRIDGE"
    echo "MCTS_PORTFOLIO_CHAIN_READY=$PORTFOLIO_READY"
    echo "GENERIC_TERMINAL_CHAIN_READY=$GENERIC_READY"
    echo "R46_R9_ORIGINAL_GENERIC_ASSUMPTION_VALID=$ORIGINAL_ASSUMPTION"
    echo "MISSING_REQUIREMENT_COUNT=${MISSING_COUNT:-}"

    "$PYTHON" - "$REPORT" <<'PY'
import json
import sys

d = json.load(open(sys.argv[1]))

for key in (
    "r46_r9_original_key_terminal_workplan_present",
    "r46_r9_original_key_production_monomer_present",
    "portfolio_key_monomer_present",
    "portfolio_key_metric_source_present",
    "portfolio_key_source_portfolio_present",
    "r46_r8_generic_interface_terminal_compatible",
    "target_identity_consistent",
):
    print(f"{key.upper()}={str(bool(d.get(key))).lower()}")

for label, row in sorted(
    d.get("resolved_artifacts", {}).items()
):
    print(
        f"RESOLVED_ARTIFACT "
        f"label={label} "
        f"exists={str(bool(row.get('exists'))).lower()} "
        f"contract={row.get('contract')} "
        f"sha256={row.get('sha256')} "
        f"path={row.get('path')}"
    )

for label, row in sorted(
    d.get("cli_inventory", {}).items()
):
    print(
        f"TERMINAL_CHAIN_CLI "
        f"label={label} "
        f"exists={str(bool(row.get('exists'))).lower()} "
        f"sha256={row.get('sha256')} "
        f"path={row.get('path')}"
    )

for item in d.get("missing_requirements", []):
    print(f"MISSING_REQUIREMENT={item}")
PY

    if [ "$PORTFOLIO_READY" = "true" ]; then
        echo "R46_R9_R1_CORRECTED_EXECUTION_INPUT_READY=true"
        echo "NEXT=R46_R9_R1_EXECUTE_MCTS_PORTFOLIO_INTERFACE_VALIDITY_CHEMISTRY_ANCHOR_AND_TERMINAL_WITH_NATIVE_BACKUP_DISABLED"
    elif [ "$GENERIC_READY" = "true" ]; then
        echo "R46_R9_R1_CORRECTED_EXECUTION_INPUT_READY=true"
        echo "NEXT=R46_R9_R1_REPAIR_GENERIC_LINEAGE_KEYS_AND_RETRY_BACKUP_DISABLED"
    else
        echo "R46_R9_R1_CORRECTED_EXECUTION_INPUT_READY=false"
        echo "NEXT=REVIEW_MISSING_TERMINAL_LINEAGE_REQUIREMENTS"
    fi

    echo "AUDIT_RC=$RC"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R0_STATUS=$([ "$RC" -eq 0 ] && echo PASS || echo REVIEW)"
    echo "REPORT=$REPORT"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
