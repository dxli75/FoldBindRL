#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R9_R2"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_portfolio_anchor_failure_audit_${STAMP}"
REPORT="$OUT/portfolio_anchor_failure_audit.json"
DETAILS="$OUT/portfolio_anchor_failure_audit.txt"

mkdir -p "$OUT"

[ -d "$PROJECT" ] || {
    echo "ERROR=PROJECT_NOT_FOUND"
    exit 2
}
[ -x "$PYTHON" ] || {
    echo "ERROR=PYTHON_NOT_EXECUTABLE"
    exit 2
}

LATEST_R9="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 1 -type d \
      -name '120F30E_R9F_C3_R8C13_R46_R9_R1_first_real_mcts_portfolio_terminal_evaluation_*' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

[ -n "${LATEST_R9:-}" ] && [ -d "$LATEST_R9" ] || {
    echo "ERROR=R46_R9_R1_RUN_DIR_NOT_FOUND"
    exit 3
}

LINEAGE="$LATEST_R9/lineage.json"
INTERFACE_STDOUT="$LATEST_R9/portfolio_interface.stdout.json"
VALIDITY_STDOUT="$LATEST_R9/portfolio_validity.stdout.json"
CHEMISTRY_STDOUT="$LATEST_R9/portfolio_chemistry.stdout.json"
ANCHOR_STDOUT="$LATEST_R9/portfolio_anchor.stdout.json"
ANCHOR_STDERR="$LATEST_R9/portfolio_anchor.stderr.log"

ANCHOR_CLI="$PROJECT/scripts/data/cache_mcts_portfolio_anchor_realization.py"

for f in \
    "$LINEAGE" \
    "$INTERFACE_STDOUT" \
    "$VALIDITY_STDOUT" \
    "$CHEMISTRY_STDOUT" \
    "$ANCHOR_CLI"
do
    [ -s "$f" ] || {
        echo "ERROR=REQUIRED_R46_R9_R1_ARTIFACT_MISSING:$f"
        exit 3
    }
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$LINEAGE" \
  "$INTERFACE_STDOUT" \
  "$VALIDITY_STDOUT" \
  "$CHEMISTRY_STDOUT" \
  "$ANCHOR_STDOUT" \
  "$ANCHOR_STDERR" \
  "$ANCHOR_CLI" \
  >"$REPORT" 2>"$OUT/python.stderr.log" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
LINEAGE = pathlib.Path(sys.argv[2]).resolve()
INTERFACE_STDOUT = pathlib.Path(sys.argv[3]).resolve()
VALIDITY_STDOUT = pathlib.Path(sys.argv[4]).resolve()
CHEMISTRY_STDOUT = pathlib.Path(sys.argv[5]).resolve()
ANCHOR_STDOUT = pathlib.Path(sys.argv[6]).resolve()
ANCHOR_STDERR = pathlib.Path(sys.argv[7]).resolve()
ANCHOR_CLI = pathlib.Path(sys.argv[8]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import (
    load_content_addressed,
)

def read_json(path: pathlib.Path) -> dict[str, Any] | None:
    if not path.is_file() or path.stat().st_size == 0:
        return None
    try:
        doc = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
    except Exception:
        return None
    return doc if isinstance(doc, dict) else None

def sha256_file(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def load_dynamic(path: pathlib.Path):
    raw = json.loads(path.read_text(encoding="utf-8"))
    contract = raw.get("contract")
    if not isinstance(contract, str) or not contract:
        raise RuntimeError(f"contract missing: {path}")
    return load_content_addressed(path, contract)

lineage = read_json(LINEAGE)
interface_stdout = read_json(INTERFACE_STDOUT)
validity_stdout = read_json(VALIDITY_STDOUT)
chemistry_stdout = read_json(CHEMISTRY_STDOUT)
anchor_stdout = read_json(ANCHOR_STDOUT)

if lineage is None:
    raise RuntimeError("lineage JSON unreadable")
if interface_stdout is None:
    raise RuntimeError("portfolio interface stdout JSON unreadable")
if validity_stdout is None:
    raise RuntimeError("portfolio validity stdout JSON unreadable")
if chemistry_stdout is None:
    raise RuntimeError("portfolio chemistry stdout JSON unreadable")

stderr_text = (
    ANCHOR_STDERR.read_text(encoding="utf-8", errors="ignore")
    if ANCHOR_STDERR.is_file() else ""
)
stdout_text = (
    ANCHOR_STDOUT.read_text(encoding="utf-8", errors="ignore")
    if ANCHOR_STDOUT.is_file() else ""
)

chemistry_path = pathlib.Path(
    chemistry_stdout.get("cache_path", "")
).resolve()
validity_path = pathlib.Path(
    validity_stdout.get("cache_path", "")
).resolve()
interface_path = pathlib.Path(
    interface_stdout.get("cache_path", "")
).resolve()

for label, path in (
    ("interface", interface_path),
    ("validity", validity_path),
    ("chemistry", chemistry_path),
):
    if not path.is_file():
        raise RuntimeError(f"{label} artifact missing: {path}")

interface_resolved, interface = load_dynamic(interface_path)
validity_resolved, validity = load_dynamic(validity_path)
chemistry_resolved, chemistry = load_dynamic(chemistry_path)

packing_root_path = pathlib.Path(
    lineage["packing_root_artifact"]
).resolve()
verified_context_path = pathlib.Path(
    lineage["verified_context_artifact"]
).resolve()
simultaneous_path = pathlib.Path(
    lineage["simultaneous_packing_artifact"]
).resolve()

packing_root_resolved, packing_root = load_dynamic(packing_root_path)
verified_resolved, verified = load_dynamic(verified_context_path)
simultaneous_resolved, simultaneous = load_dynamic(simultaneous_path)

source = ANCHOR_CLI.read_text(encoding="utf-8", errors="ignore")
tree = ast.parse(source)

argparse_options = []
contract_literals = set()
raise_messages = []
load_contract_calls = []
key_literals = set()

for node in ast.walk(tree):
    if isinstance(node, ast.Call):
        fname = ""
        if isinstance(node.func, ast.Name):
            fname = node.func.id
        elif isinstance(node.func, ast.Attribute):
            fname = node.func.attr

        if fname == "add_argument":
            flags = []
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    if arg.value.startswith("-"):
                        flags.append(arg.value)
            if flags:
                item = {
                    "flags": flags,
                    "required": None,
                    "default": None,
                    "action": None,
                }
                for kw in node.keywords:
                    if kw.arg in {"required", "default", "action"}:
                        try:
                            item[kw.arg] = ast.literal_eval(kw.value)
                        except Exception:
                            try:
                                item[kw.arg] = ast.unparse(kw.value)
                            except Exception:
                                item[kw.arg] = "<dynamic>"
                argparse_options.append(item)

        if fname == "load_content_addressed":
            try:
                load_contract_calls.append(ast.unparse(node))
            except Exception:
                pass

    if isinstance(node, ast.Raise):
        try:
            raise_messages.append(ast.unparse(node))
        except Exception:
            pass

    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        value = node.value
        if value.endswith("-v1") or value.startswith("mcts-portfolio"):
            contract_literals.add(value)
        if (
            value.endswith("_sha256")
            or value.endswith("_count")
            or value in {
                "candidate_id",
                "root_id",
                "task_id",
                "context_id",
                "scaffold_id",
                "pose_id",
                "sequence",
                "path_fingerprint",
                "search_path_node_ids",
            }
        ):
            key_literals.add(value)

# Find traceback / exception signatures.
exception_lines = []
for line in (stderr_text + "\n" + stdout_text).splitlines():
    s = line.strip()
    if (
        s.startswith("Traceback")
        or s.startswith("File ")
        or s.startswith("raise ")
        or re.match(r"^[A-Za-z_][A-Za-z0-9_.]*(Error|Exception):", s)
        or s.startswith("E   ")
    ):
        exception_lines.append(s)

# Classify likely failure based on exact exception text.
joined = "\n".join(exception_lines + [stderr_text, stdout_text]).lower()

if "unrecognized arguments" in joined or "the following arguments are required" in joined:
    failure_class = "ANCHOR_CLI_ARGUMENT_SURFACE_MISMATCH"
elif "unsupported artifact contract" in joined:
    failure_class = "ANCHOR_ARTIFACT_CONTRACT_MISMATCH"
elif "sha" in joined and ("differs" in joined or "mismatch" in joined):
    failure_class = "ANCHOR_PROVENANCE_SHA_MISMATCH"
elif "candidate" in joined and ("count" in joined or "inventory" in joined):
    failure_class = "ANCHOR_CANDIDATE_INVENTORY_MISMATCH"
elif "keyerror" in joined:
    failure_class = "ANCHOR_EXPECTED_KEY_MISSING"
elif "assertionerror" in joined:
    failure_class = "ANCHOR_ASSERTION_MISMATCH"
else:
    failure_class = "ANCHOR_RUNTIME_CONTRACT_REQUIRES_DETAIL_REVIEW"

# Basic actual provenance relationships already known before the anchor CLI.
actual_relationships = {
    "chemistry_source_interface_matches": (
        chemistry.get("source_interface_evidence_sha256")
        == interface_resolved.stem
    ),
    "chemistry_source_validity_matches": (
        chemistry.get("source_validity_gate_sha256")
        == validity_resolved.stem
    ),
    "packing_root_verified_context_matches": (
        packing_root.get("verified_context_artifact_sha256")
        == verified_resolved.stem
    ),
    "verified_context_simultaneous_packing_matches": (
        verified.get("packing_artifact_sha256")
        == simultaneous_resolved.stem
    ),
}

chem_candidate_count = chemistry.get("candidate_count")
validity_pass_count = validity.get("validity_pass_count")

result = {
    "contract":
        "r46-r9-r2-portfolio-anchor-failure-audit-v1",
    "source_run_dir": str(LINEAGE.parent),
    "anchor_cli": str(ANCHOR_CLI),
    "anchor_cli_sha256": sha256_file(ANCHOR_CLI),
    "anchor_stdout_exists": ANCHOR_STDOUT.is_file(),
    "anchor_stdout_size":
        ANCHOR_STDOUT.stat().st_size if ANCHOR_STDOUT.is_file() else 0,
    "anchor_stdout_json": anchor_stdout,
    "anchor_stderr_exists": ANCHOR_STDERR.is_file(),
    "anchor_stderr_size":
        ANCHOR_STDERR.stat().st_size if ANCHOR_STDERR.is_file() else 0,
    "exception_lines": exception_lines,
    "failure_class": failure_class,
    "argparse_options": argparse_options,
    "contract_literals": sorted(contract_literals),
    "load_content_addressed_calls": load_contract_calls,
    "raise_statements": raise_messages,
    "key_literals": sorted(key_literals),
    "input_artifacts": {
        "interface": {
            "path": str(interface_resolved),
            "contract": interface.get("contract"),
            "sha256": interface_resolved.stem,
            "candidate_count": interface.get("candidate_count"),
            "keys": sorted(interface.keys()),
        },
        "validity": {
            "path": str(validity_resolved),
            "contract": validity.get("contract"),
            "sha256": validity_resolved.stem,
            "candidate_count": validity.get("candidate_count"),
            "validity_pass_count": validity.get("validity_pass_count"),
            "validity_fail_count": validity.get("validity_fail_count"),
            "keys": sorted(validity.keys()),
        },
        "chemistry": {
            "path": str(chemistry_resolved),
            "contract": chemistry.get("contract"),
            "sha256": chemistry_resolved.stem,
            "candidate_count": chemistry.get("candidate_count"),
            "keys": sorted(chemistry.keys()),
        },
        "packing_root": {
            "path": str(packing_root_resolved),
            "contract": packing_root.get("contract"),
            "sha256": packing_root_resolved.stem,
            "keys": sorted(packing_root.keys()),
        },
        "verified_context": {
            "path": str(verified_resolved),
            "contract": verified.get("contract"),
            "sha256": verified_resolved.stem,
            "keys": sorted(verified.keys()),
        },
        "simultaneous_packing": {
            "path": str(simultaneous_resolved),
            "contract": simultaneous.get("contract"),
            "sha256": simultaneous_resolved.stem,
            "keys": sorted(simultaneous.keys()),
        },
    },
    "actual_relationships": actual_relationships,
    "chemistry_candidate_count": chem_candidate_count,
    "validity_pass_count": validity_pass_count,
    "chemistry_validity_count_equal": (
        chem_candidate_count == validity_pass_count
    ),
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
        echo "CLASSIFICATION=R46_R9_R2_ANCHOR_FAILURE_AUDIT_ITSELF_FAILED"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_MODIFIED=false"
        echo "CACHE_MODIFIED=false"
        echo "GPU_USED=false"
        echo "TERMINAL_EVALUATION_STARTED=false"
        echo "NATIVE_BACKUP_STARTED=false"
        echo "AUDIT_RC=$RC"
        echo "PYTHON_STDERR=$OUT/python.stderr.log"
        echo "REPORT=$REPORT"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R2_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit "$RC"
fi

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json
import sys

d = json.load(open(sys.argv[1]))

print("FAILURE_CLASS=" + str(d.get("failure_class")))
print(
    "ANCHOR_STDERR_SIZE="
    + str(d.get("anchor_stderr_size"))
)
print(
    "ANCHOR_STDOUT_SIZE="
    + str(d.get("anchor_stdout_size"))
)
print(
    "CHEMISTRY_CANDIDATE_COUNT="
    + str(d.get("chemistry_candidate_count"))
)
print(
    "VALIDITY_PASS_COUNT="
    + str(d.get("validity_pass_count"))
)
print(
    "CHEMISTRY_VALIDITY_COUNT_EQUAL="
    + str(bool(d.get("chemistry_validity_count_equal"))).lower()
)

for key, value in sorted(
    d.get("actual_relationships", {}).items()
):
    print(
        f"PROVENANCE_RELATION {key}="
        f"{str(bool(value)).lower()}"
    )

for item in d.get("exception_lines", []):
    print(f"ANCHOR_EXCEPTION={item}")

for arg in d.get("argparse_options", []):
    print(
        "ANCHOR_CLI_ARG "
        f"flags={','.join(arg.get('flags', []))} "
        f"required={arg.get('required')} "
        f"default={arg.get('default')} "
        f"action={arg.get('action')}"
    )

for contract in d.get("contract_literals", []):
    print(f"ANCHOR_CONTRACT_LITERAL={contract}")

for call in d.get("load_content_addressed_calls", []):
    print(f"ANCHOR_LOAD_CALL={call}")

for stmt in d.get("raise_statements", []):
    print(f"ANCHOR_RAISE={stmt}")

for label, row in sorted(
    d.get("input_artifacts", {}).items()
):
    print(
        "ANCHOR_INPUT "
        f"label={label} "
        f"contract={row.get('contract')} "
        f"sha256={row.get('sha256')} "
        f"candidate_count={row.get('candidate_count')} "
        f"path={row.get('path')}"
    )
PY

FAILURE_CLASS="$(
    grep -E '^FAILURE_CLASS=' "$DETAILS" \
    | tail -1 | cut -d= -f2-
)"

{
    echo "CLASSIFICATION=R46_R9_R2_PORTFOLIO_ANCHOR_FAILURE_EXACTLY_AUDITED"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "GPU_USED=false"
    echo "TERMINAL_EVALUATION_STARTED=false"
    echo "NATIVE_BACKUP_STARTED=false"
    echo "TRAINING_STARTED=false"

    grep -E \
'^(FAILURE_CLASS|ANCHOR_STDERR_SIZE|ANCHOR_STDOUT_SIZE|CHEMISTRY_CANDIDATE_COUNT|VALIDITY_PASS_COUNT|CHEMISTRY_VALIDITY_COUNT_EQUAL|PROVENANCE_RELATION|ANCHOR_EXCEPTION|ANCHOR_CLI_ARG|ANCHOR_CONTRACT_LITERAL|ANCHOR_LOAD_CALL|ANCHOR_RAISE|ANCHOR_INPUT)=' \
      "$DETAILS" || true

    echo "R46_R9_R3_PATCH_SCOPE=PORTFOLIO_ANCHOR_ONLY"
    echo "NEXT=R46_R9_R3_PATCH_ONLY_CONFIRMED_PORTFOLIO_ANCHOR_INPUT_OR_CONTRACT_GAP_AND_RETRY_TERMINAL_WITH_BACKUP_DISABLED"
    echo "AUDIT_RC=$RC"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R9_R2_STATUS=PASS"
    echo "REPORT=$REPORT"
    echo "DETAILS=$DETAILS"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
