#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R9_R0A"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exact_portfolio_lineage_and_cli_contracts_${STAMP}"
REPORT="$OUT/exact_portfolio_lineage_and_cli_contracts.json"
DETAILS="$OUT/exact_portfolio_lineage_and_cli_contracts.txt"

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
  >"$REPORT" 2>"$OUT/python.stderr.log" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
INTERFACE_ARG = pathlib.Path(sys.argv[2]).resolve()
RUN_ARG = pathlib.Path(sys.argv[3]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

def sha256_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def raw_json(path: pathlib.Path) -> dict[str, Any]:
    doc = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(doc, dict):
        raise RuntimeError(f"artifact is not an object: {path}")
    return doc

def validate_dynamic_contract(path: pathlib.Path):
    doc = raw_json(path)
    contract = doc.get("contract")
    if not isinstance(contract, str) or not contract:
        raise RuntimeError(f"artifact contract missing: {path}")
    return load_content_addressed(path, contract)

def locate_sha(sha: str, preferred_roots: list[pathlib.Path]) -> pathlib.Path:
    if len(sha) != 64:
        raise RuntimeError(f"invalid artifact sha: {sha!r}")

    direct = []
    for root in preferred_roots:
        candidate = root / f"{sha}.json"
        if candidate.is_file():
            direct.append(candidate.resolve())

    if len(direct) == 1:
        return direct[0]
    if len(direct) > 1:
        raise RuntimeError(
            f"ambiguous preferred artifact sha {sha}: "
            + " | ".join(map(str, direct))
        )

    matches = [
        path.resolve()
        for path in (P / "cache").rglob(f"{sha}.json")
        if path.is_file()
    ]
    unique = sorted(set(matches))
    if len(unique) != 1:
        raise RuntimeError(
            f"artifact sha {sha} match count={len(unique)}: "
            + " | ".join(map(str, unique[:20]))
        )
    return unique[0]

def artifact_summary(label: str, path: pathlib.Path):
    validated_path, doc = validate_dynamic_contract(path)
    return {
        "label": label,
        "path": str(validated_path),
        "sha256": validated_path.stem,
        "contract": doc.get("contract"),
        "target_id": doc.get("target_id"),
        "top_level_keys": sorted(str(k) for k in doc.keys()),
        "candidate_count": doc.get("candidate_count"),
        "record_count": doc.get("record_count"),
        "task_count": doc.get("task_count"),
        "source_portfolio_sha256": doc.get("source_portfolio_sha256"),
        "metric_source_workplan_sha256":
            doc.get("metric_source_workplan_sha256"),
        "terminal_workplan_sha256":
            doc.get("terminal_workplan_sha256"),
        "source_monomer_gate_sha256":
            doc.get("source_monomer_gate_sha256"),
        "mcts_portfolio_monomer_gate_sha256":
            doc.get("mcts_portfolio_monomer_gate_sha256"),
    }

def cli_schema(path: pathlib.Path):
    if not path.is_file():
        return {
            "path": str(path),
            "exists": False,
            "sha256": None,
            "argparse_options": [],
            "contract_literals": [],
            "function_names": [],
        }

    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    options = []
    literals = set()
    funcs = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            funcs.append(node.name)

        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            value = node.value
            if (
                value.endswith("-v1")
                or value.startswith("mcts-portfolio")
                or value.startswith("production-")
            ):
                literals.add(value)

        if isinstance(node, ast.Call):
            func = node.func
            name = ""
            if isinstance(func, ast.Attribute):
                name = func.attr
            elif isinstance(func, ast.Name):
                name = func.id

            if name == "add_argument":
                flags = []
                for arg in node.args:
                    if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                        if arg.value.startswith("-"):
                            flags.append(arg.value)
                if flags:
                    entry = {
                        "flags": flags,
                        "required": None,
                        "default": None,
                        "action": None,
                    }
                    for kw in node.keywords:
                        if kw.arg in {"required", "default", "action"}:
                            try:
                                entry[kw.arg] = ast.literal_eval(kw.value)
                            except Exception:
                                try:
                                    entry[kw.arg] = ast.unparse(kw.value)
                                except Exception:
                                    entry[kw.arg] = "<dynamic>"
                    options.append(entry)

    return {
        "path": str(path),
        "exists": True,
        "sha256": sha256_file(path),
        "argparse_options": options,
        "contract_literals": sorted(literals),
        "function_names": sorted(set(funcs)),
    }

interface_path, interface = load_content_addressed(
    INTERFACE_ARG,
    "boltz2-complex-interface-evidence-collection-v1",
)
run_path, run = load_content_addressed(
    RUN_ARG,
    "boltz2-complex-batch-run-v1",
)

if interface.get("source_boltz_run_sha256") != run_path.stem:
    raise SystemExit("R46_R9_R0A_INTERFACE_RUN_PROVENANCE_DIFFERS")

boltz_workplan_sha = str(interface.get("source_boltz_workplan_sha256", ""))
if len(boltz_workplan_sha) != 64:
    raise SystemExit("R46_R9_R0A_BOLTZ_WORKPLAN_SHA_MISSING")

boltz_workplan_path = (
    P / "cache" / "boltz2_complex_workplans"
    / f"{boltz_workplan_sha}.json"
)
bw_path, bw = load_content_addressed(
    boltz_workplan_path,
    "boltz2-complex-execution-workplan-v1",
)

bridge_contract = bw.get("bridge_contract")
classification = "UNRESOLVED"
resolved_artifacts = {}
missing_requirements = []

if bridge_contract == "mcts-portfolio-boltz2-workplan-bridge-v1":
    classification = "MCTS_PORTFOLIO_TERMINAL_CHAIN"

    refs = {
        "mcts_portfolio_monomer_gate":
            str(bw.get("mcts_portfolio_monomer_gate_sha256", "")),
        "metric_source_workplan":
            str(bw.get("metric_source_workplan_sha256", "")),
        "mcts_terminal_candidate_portfolio":
            str(bw.get("source_portfolio_sha256", "")),
    }

    preferred = {
        "mcts_portfolio_monomer_gate": [
            P / "cache" / "mcts_portfolio_monomer_gates",
            P / "cache" / "mcts_portfolio_scaffold_conditioned_monomer_gates",
        ],
        "metric_source_workplan": [
            P / "cache" / "terminal_workplans",
        ],
        "mcts_terminal_candidate_portfolio": [
            P / "cache" / "mcts_terminal_candidate_portfolios",
        ],
    }

    for label, ref_sha in refs.items():
        if len(ref_sha) != 64:
            missing_requirements.append(f"FIELD:{label}:{ref_sha!r}")
            continue
        try:
            path = locate_sha(ref_sha, preferred[label])
            resolved_artifacts[label] = artifact_summary(label, path)
        except Exception as exc:
            missing_requirements.append(
                f"ARTIFACT:{label}:{type(exc).__name__}:{exc}"
            )

elif (
    "terminal_workplan_sha256" in bw
    and "production_monomer_gate_sha256" in bw
):
    classification = "GENERIC_PRODUCTION_TERMINAL_CHAIN"
else:
    classification = "UNKNOWN_BOLTZ_WORKPLAN_LINEAGE"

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
cli_inventory = {
    label: cli_schema(path)
    for label, path in cli_paths.items()
}

for label, row in cli_inventory.items():
    if not row["exists"]:
        missing_requirements.append(
            f"CLI:{label}:{row['path']}"
        )

monomer_contract = None
monomer_keys = []
if "mcts_portfolio_monomer_gate" in resolved_artifacts:
    monomer_contract = resolved_artifacts[
        "mcts_portfolio_monomer_gate"
    ]["contract"]
    monomer_keys = resolved_artifacts[
        "mcts_portfolio_monomer_gate"
    ]["top_level_keys"]

generic_interface_terminal_compatible = (
    classification == "GENERIC_PRODUCTION_TERMINAL_CHAIN"
)

portfolio_chain_ready = (
    classification == "MCTS_PORTFOLIO_TERMINAL_CHAIN"
    and not missing_requirements
    and monomer_contract is not None
    and all(row["exists"] for row in cli_inventory.values())
)

result = {
    "contract":
        "r46-r9-r0a-exact-portfolio-lineage-and-cli-contract-audit-v1",
    "interface_artifact": str(interface_path),
    "interface_contract": interface.get("contract"),
    "interface_sha256": interface_path.stem,
    "run_artifact": str(run_path),
    "run_contract": run.get("contract"),
    "run_sha256": run_path.stem,
    "boltz_workplan": str(bw_path),
    "boltz_workplan_sha256": bw_path.stem,
    "boltz_workplan_contract": bw.get("contract"),
    "boltz_workplan_bridge_contract": bridge_contract,
    "boltz_workplan_top_level_keys":
        sorted(str(k) for k in bw.keys()),
    "terminal_lineage_classification": classification,
    "resolved_artifacts": resolved_artifacts,
    "actual_mcts_portfolio_monomer_gate_contract":
        monomer_contract,
    "actual_mcts_portfolio_monomer_gate_keys":
        monomer_keys,
    "cli_inventory": cli_inventory,
    "missing_requirements": missing_requirements,
    "r46_r9_original_generic_assumption_valid":
        classification == "GENERIC_PRODUCTION_TERMINAL_CHAIN",
    "r46_r9_r0_wrong_monomer_contract_literal_confirmed":
        monomer_contract
        == "mcts-portfolio-scaffold-conditioned-monomer-gate-v1",
    "r46_r8_generic_interface_terminal_compatible":
        generic_interface_terminal_compatible,
    "portfolio_candidate_bound_interface_required":
        classification == "MCTS_PORTFOLIO_TERMINAL_CHAIN",
    "mcts_portfolio_chain_ready": portfolio_chain_ready,
    "source_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

RC=$?

if [ "$RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R9_R0A_EXACT_PORTFOLIO_LINEAGE_AUDIT_FAILED"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_MODIFIED=false"
        echo "CACHE_MODIFIED=false"
        echo "GPU_USED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "AUDIT_RC=$RC"
        echo "PYTHON_STDERR=$OUT/python.stderr.log"
        echo "REPORT=$REPORT"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R0A_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit "$RC"
fi

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json
import sys

d = json.load(open(sys.argv[1]))

print(
    "TERMINAL_LINEAGE_CLASSIFICATION="
    + str(d.get("terminal_lineage_classification"))
)
print(
    "BOLTZ_WORKPLAN_BRIDGE_CONTRACT="
    + str(d.get("boltz_workplan_bridge_contract"))
)
print(
    "ACTUAL_MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT="
    + str(d.get("actual_mcts_portfolio_monomer_gate_contract"))
)
print(
    "R46_R9_R0_WRONG_MONOMER_CONTRACT_LITERAL_CONFIRMED="
    + str(bool(
        d.get("r46_r9_r0_wrong_monomer_contract_literal_confirmed")
    )).lower()
)
print(
    "R46_R9_ORIGINAL_GENERIC_ASSUMPTION_VALID="
    + str(bool(
        d.get("r46_r9_original_generic_assumption_valid")
    )).lower()
)
print(
    "R46_R8_GENERIC_INTERFACE_TERMINAL_COMPATIBLE="
    + str(bool(
        d.get("r46_r8_generic_interface_terminal_compatible")
    )).lower()
)
print(
    "PORTFOLIO_CANDIDATE_BOUND_INTERFACE_REQUIRED="
    + str(bool(
        d.get("portfolio_candidate_bound_interface_required")
    )).lower()
)
print(
    "MCTS_PORTFOLIO_CHAIN_READY="
    + str(bool(d.get("mcts_portfolio_chain_ready"))).lower()
)
print(
    "MISSING_REQUIREMENT_COUNT="
    + str(len(d.get("missing_requirements", [])))
)

for label, row in sorted(
    d.get("resolved_artifacts", {}).items()
):
    print(
        "RESOLVED_ARTIFACT "
        f"label={label} "
        f"contract={row.get('contract')} "
        f"sha256={row.get('sha256')} "
        f"candidate_count={row.get('candidate_count')} "
        f"record_count={row.get('record_count')} "
        f"path={row.get('path')}"
    )

for label, row in sorted(
    d.get("cli_inventory", {}).items()
):
    print(
        "TERMINAL_CHAIN_CLI "
        f"label={label} "
        f"exists={str(bool(row.get('exists'))).lower()} "
        f"sha256={row.get('sha256')} "
        f"path={row.get('path')}"
    )
    for arg in row.get("argparse_options", []):
        print(
            "CLI_ARG "
            f"cli={label} "
            f"flags={','.join(arg.get('flags', []))} "
            f"required={arg.get('required')} "
            f"default={arg.get('default')} "
            f"action={arg.get('action')}"
        )
    for contract in row.get("contract_literals", []):
        print(
            f"CLI_CONTRACT_LITERAL cli={label} value={contract}"
        )

for item in d.get("missing_requirements", []):
    print(f"MISSING_REQUIREMENT={item}")
PY

LINEAGE="$(
    grep -E '^TERMINAL_LINEAGE_CLASSIFICATION=' "$DETAILS" \
    | tail -1 | cut -d= -f2-
)"
CHAIN_READY="$(
    grep -E '^MCTS_PORTFOLIO_CHAIN_READY=' "$DETAILS" \
    | tail -1 | cut -d= -f2-
)"
MISSING_COUNT="$(
    grep -E '^MISSING_REQUIREMENT_COUNT=' "$DETAILS" \
    | tail -1 | cut -d= -f2-
)"

{
    echo "CLASSIFICATION=R46_R9_R0A_EXACT_MCTS_PORTFOLIO_LINEAGE_AND_CLI_CONTRACTS_AUDITED"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"

    grep -E \
'^(TERMINAL_LINEAGE_CLASSIFICATION|BOLTZ_WORKPLAN_BRIDGE_CONTRACT|ACTUAL_MCTS_PORTFOLIO_MONOMER_GATE_CONTRACT|R46_R9_R0_WRONG_MONOMER_CONTRACT_LITERAL_CONFIRMED|R46_R9_ORIGINAL_GENERIC_ASSUMPTION_VALID|R46_R8_GENERIC_INTERFACE_TERMINAL_COMPATIBLE|PORTFOLIO_CANDIDATE_BOUND_INTERFACE_REQUIRED|MCTS_PORTFOLIO_CHAIN_READY|MISSING_REQUIREMENT_COUNT|RESOLVED_ARTIFACT|TERMINAL_CHAIN_CLI|CLI_ARG|CLI_CONTRACT_LITERAL|MISSING_REQUIREMENT)=' \
      "$DETAILS" || true

    if [ "$CHAIN_READY" = "true" ] && [ "${MISSING_COUNT:-1}" -eq 0 ] 2>/dev/null; then
        echo "R46_R9_R1_CORRECTED_EXECUTION_INPUT_READY=true"
        echo "NEXT=R46_R9_R1_EXECUTE_EXACT_MCTS_PORTFOLIO_TERMINAL_CHAIN_WITH_NATIVE_BACKUP_DISABLED"
    else
        echo "R46_R9_R1_CORRECTED_EXECUTION_INPUT_READY=false"
        echo "NEXT=REVIEW_EXACT_PORTFOLIO_LINEAGE_OR_CLI_REQUIREMENTS"
    fi

    echo "AUDIT_RC=$RC"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R0A_STATUS=PASS"
    echo "REPORT=$REPORT"
    echo "DETAILS=$DETAILS"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
