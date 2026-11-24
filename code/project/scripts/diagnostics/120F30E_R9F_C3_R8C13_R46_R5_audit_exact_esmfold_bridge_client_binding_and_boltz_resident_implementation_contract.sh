#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R5"
TMP_ROOT="/tmp/a_x"

R46R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_R4_split_runtime_helper_lifecycle.json"
R46R4_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R4_audit_r41_split_runtime_helper_schemas_and_boltz_lifecycle.sh"
R46R4_SCRIPT_SHA="23330816826b1f1d3470bfbfd001a16573efbf687e31c714b92df0f48482f882"

R46_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_current_run_artifact_contracts.json"
R45_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R45_dynamic_binding_install.json"

DYNAMIC_AUTH_SHA="0f1144cf4bce0d8264c6901de3589ccfc30a8c08adc74e93239e7438a3c9fe47"
DYNAMIC_AUTH="$PROJECT/cache/controlled_terminal_only_dynamic_artifact_provenance_authorities/${DYNAMIC_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE="$PROJECT/$BRIDGE_REL"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"

CLIENT_REL="src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT="$PROJECT/$CLIENT_REL"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

BRIDGE_TEST_REL="tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE_TEST="$PROJECT/$BRIDGE_TEST_REL"
BRIDGE_TEST_SHA="9b954f55daa04583d8884c0327f343431c476c8b1775e8b3f3d6390651c38a43"

ENTRY_REL="scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRY="$PROJECT/$ENTRY_REL"
ENTRY_SHA="850248dd01859509ac530d570eb730c216c18132b4935272ff94caed89be28db"

BOLTZ_WORKPLAN_REL="scripts/run/run_boltz2_complex_workplan.py"
BOLTZ_WORKPLAN="$PROJECT/$BOLTZ_WORKPLAN_REL"
BOLTZ_WORKPLAN_SHA="0ed43b5bf00ce0a57b5fde6b5d2e323a6fd3e77700ae13041ac78074d52b2136"

BOLTZ_INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
BOLTZ_INTERFACE="$PROJECT/$BOLTZ_INTERFACE_REL"
BOLTZ_INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

REPORT="${TMP_ROOT}/${STAGE}_esmfold_binding_boltz_resident_contract.json"
DETAILS="${TMP_ROOT}/${STAGE}_esmfold_binding_boltz_resident_contract.txt"
LOG="${TMP_ROOT}/${STAGE}_esmfold_binding_boltz_resident_contract.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_esmfold_binding_boltz_resident_contract_excerpts.txt"

mkdir -p "$TMP_ROOT"
: >"$LOG"
: >"$EXCERPTS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "EXCERPTS=${EXCERPTS}"
  exit "$rc"
}

for p in \
  "$R46R4_REPORT" "$R46R4_SCRIPT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$WORKPLAN" "$BRIDGE" "$CLIENT" "$BRIDGE_TEST" \
  "$ENTRY" "$BOLTZ_WORKPLAN" "$BOLTZ_INTERFACE"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R46R4_SCRIPT" | grep -q "^${R46R4_SCRIPT_SHA}  " || fail 120 "R46_R4_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " || fail 120 "BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$ENTRY" | grep -q "^${ENTRY_SHA}  " || fail 120 "ENTRY_SHA_DIFFERS"
sha256sum "$BOLTZ_WORKPLAN" | grep -q "^${BOLTZ_WORKPLAN_SHA}  " || fail 120 "BOLTZ_WORKPLAN_SHA_DIFFERS"
sha256sum "$BOLTZ_INTERFACE" | grep -q "^${BOLTZ_INTERFACE_SHA}  " || fail 120 "BOLTZ_INTERFACE_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R46R4_REPORT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" "$WORKPLAN" "$WORKPLAN_SHA" \
  "$BRIDGE" "$BRIDGE_REL" "$BRIDGE_SHA" \
  "$CLIENT" "$CLIENT_REL" "$CLIENT_SHA" \
  "$BRIDGE_TEST" "$BRIDGE_TEST_REL" "$BRIDGE_TEST_SHA" \
  "$ENTRY" "$ENTRY_REL" "$ENTRY_SHA" \
  "$BOLTZ_WORKPLAN" "$BOLTZ_WORKPLAN_REL" "$BOLTZ_WORKPLAN_SHA" \
  "$BOLTZ_INTERFACE" "$BOLTZ_INTERFACE_REL" "$BOLTZ_INTERFACE_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s, r46r4_s, r46_s, r45_s,
    dyn_s, dyn_sha, workplan_s, workplan_sha,
    bridge_s, bridge_rel, bridge_sha,
    client_s, client_rel, client_sha,
    bridge_test_s, bridge_test_rel, bridge_test_sha,
    entry_s, entry_rel, entry_sha,
    boltz_workplan_s, boltz_workplan_rel, boltz_workplan_sha,
    boltz_interface_s, boltz_interface_rel, boltz_interface_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R46R4 = Path(r46r4_s).resolve()
R46 = Path(r46_s).resolve()
R45 = Path(r45_s).resolve()
DYNAMIC_AUTH = Path(dyn_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
BRIDGE = Path(bridge_s).resolve()
CLIENT = Path(client_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
ENTRY = Path(entry_s).resolve()
BOLTZ_WORKPLAN = Path(boltz_workplan_s).resolve()
BOLTZ_INTERFACE = Path(boltz_interface_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def lit(node: ast.AST | None) -> str | None:
    return node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else None

def seg(text: str, node: ast.AST | None) -> str:
    return (ast.get_source_segment(text, node) or "").strip() if node is not None else ""

def cname(node: ast.AST) -> str:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts = []
        cur: Any = node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr)
            cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def functions(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    rows = []
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            rows.append({
                "name": node.name,
                "line": int(node.lineno),
                "params": (
                    [arg.arg for arg in node.args.posonlyargs]
                    + [arg.arg for arg in node.args.args]
                    + [arg.arg for arg in node.args.kwonlyargs]
                ),
                "text": seg(text, node),
                "node": node,
            })
    return rows

def classes(path: Path) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.ClassDef):
            continue
        methods = []
        for child in node.body:
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)):
                methods.append({
                    "name": child.name,
                    "line": int(child.lineno),
                    "params": (
                        [arg.arg for arg in child.args.posonlyargs]
                        + [arg.arg for arg in child.args.args]
                        + [arg.arg for arg in child.args.kwonlyargs]
                    ),
                    "text": seg(text, child),
                    "node": child,
                })
        rows.append({
            "name": node.name,
            "line": int(node.lineno),
            "methods": methods,
            "text": seg(text, node),
        })
    return rows

def bridge_binding_contract() -> dict[str, Any]:
    bridge_text = BRIDGE.read_text(encoding="utf-8", errors="ignore")
    client_text = CLIENT.read_text(encoding="utf-8", errors="ignore")
    entry_text = ENTRY.read_text(encoding="utf-8", errors="ignore")
    test_text = BRIDGE_TEST.read_text(encoding="utf-8", errors="ignore")

    bridge_fns = functions(BRIDGE)
    client_classes = classes(CLIENT)
    entry_fns = functions(ENTRY)

    predictor_params = []
    predictor_calls = []
    method_calls = []
    for rec in bridge_fns:
        params = set(rec["params"])
        likely = {
            p for p in params
            if re.search(r"(predict|client|backend|worker|infer)", p, re.I)
        }
        predictor_params.extend(sorted(likely))
        for node in ast.walk(rec["node"]):
            if not isinstance(node, ast.Call):
                continue
            call_text = seg(bridge_text, node)
            name = cname(node.func)
            if isinstance(node.func, ast.Name) and node.func.id in likely:
                predictor_calls.append({
                    "function": rec["name"],
                    "line": int(node.lineno),
                    "parameter": node.func.id,
                    "call": name,
                    "text": call_text[:5000],
                })
            elif (
                isinstance(node.func, ast.Attribute)
                and isinstance(node.func.value, ast.Name)
                and node.func.value.id in likely
            ):
                method_calls.append({
                    "function": rec["name"],
                    "line": int(node.lineno),
                    "parameter": node.func.value.id,
                    "method": node.func.attr,
                    "call": name,
                    "text": call_text[:5000],
                })

    client_predict = []
    client_lifecycle = []
    for cls in client_classes:
        names = {m["name"] for m in cls["methods"]}
        predict_methods = [
            m for m in cls["methods"]
            if m["name"] == "predict_records"
        ]
        if predict_methods:
            client_predict.append({
                "class": cls["name"],
                "methods": sorted(names),
                "predict_records": [
                    {
                        "line": m["line"],
                        "params": m["params"],
                        "text": m["text"][:6000],
                    }
                    for m in predict_methods
                ],
            })
        if (
            "start" in names
            and "predict_records" in names
            and any(x in names for x in ("close", "stop", "shutdown"))
        ):
            client_lifecycle.append({
                "class": cls["name"],
                "methods": sorted(names),
            })

    factory_bindings = []
    for rec in entry_fns:
        body = rec["text"]
        if (
            "ESMFoldResidentWorkerClient" in body
            or "terminal_esmfold_resident_bridge" in body
            or "TerminalESMFoldResidentBridge" in body
            or "RunScopedESMFold" in body
        ):
            factory_bindings.append({
                "function": rec["name"],
                "line": rec["line"],
                "text": body[:8000],
            })

    test_predictor_signals = []
    for lineno, line in enumerate(test_text.splitlines(), 1):
        if re.search(r"(predictor|predict_records|backend|client|bridge)", line, re.I):
            test_predictor_signals.append({
                "line": lineno,
                "text": line[:1000],
            })

    bridge_subprocess = bool(re.search(r"\bsubprocess\b|\bPopen\s*\(", bridge_text))
    bridge_model_infer = bool(re.search(r"model\.infer|\.infer\s*\(|esm-fold", bridge_text, re.I))

    exact_binding_ready = bool(
        client_predict
        and client_lifecycle
        and not bridge_subprocess
        and not bridge_model_infer
        and (
            predictor_calls
            or any(
                rec["method"] == "predict_records"
                for rec in method_calls
            )
            or test_predictor_signals
        )
    )

    return {
        "ready": exact_binding_ready,
        "bridge_predictor_parameters": sorted(set(predictor_params)),
        "bridge_direct_predictor_calls": predictor_calls,
        "bridge_predictor_method_calls": method_calls,
        "client_predict_records_surfaces": client_predict,
        "client_lifecycle_surfaces": client_lifecycle,
        "entrypoint_factory_binding_evidence": factory_bindings,
        "bridge_test_binding_evidence": test_predictor_signals[:120],
        "bridge_owns_subprocess": bridge_subprocess,
        "bridge_direct_model_inference": bridge_model_infer,
        "semantics":
            "INJECTED_PREDICTOR_OR_CLIENT_CALLABLE_WITH_CLIENT_OWNED_PROCESS",
    }

def unresolved_helper_detail(flow: dict[str, Any]) -> list[dict[str, Any]]:
    rows = []
    for rec in flow.get("serious_unresolved_calls", []):
        call = rec.get("call", {})
        rows.append({
            "reason": rec.get("reason"),
            "call": call.get("call"),
            "caller": call.get("caller"),
            "caller_path": call.get("caller_path"),
            "line": call.get("line"),
            "text": call.get("text"),
            "candidate_count": rec.get("candidate_count"),
            "candidates": rec.get("candidates", []),
        })
    return rows

def process_calls(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parent: dict[ast.AST, ast.AST] = {}
    for node in ast.walk(tree):
        for child in ast.iter_child_nodes(node):
            parent[child] = node

    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = cname(node.func)
        low_name = name.lower()
        if not (
            "subprocess" in low_name
            or "popen" in low_name
            or name.endswith(".run")
        ):
            continue

        cur = parent.get(node)
        function_name = None
        loop_depth = 0
        while cur is not None:
            if isinstance(cur, (ast.For, ast.AsyncFor, ast.While)):
                loop_depth += 1
            if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
                function_name = cur.name
                break
            cur = parent.get(cur)

        rows.append({
            "line": int(node.lineno),
            "call": name,
            "function": function_name,
            "loop_depth": loop_depth,
            "text": seg(text, node)[:7000],
        })

    return {
        "path": str(path.relative_to(PROJECT)),
        "source_sha256": sha(path),
        "process_calls": rows,
        "process_call_count": len(rows),
    }

def boltz_workplan_semantics() -> dict[str, Any]:
    text = BOLTZ_WORKPLAN.read_text(encoding="utf-8", errors="ignore")
    low = text.lower()
    proc = process_calls(BOLTZ_WORKPLAN)
    fns = functions(BOLTZ_WORKPLAN)

    cli_invocations = []
    non_inference = []
    inference = []

    for call in proc["process_calls"]:
        blob = call["text"].lower()
        rec = dict(call)
        if any(token in blob for token in ("--help", "--version", "nvidia-smi", "which ", "conda", "python -c")):
            non_inference.append(rec)
        elif "boltz" in blob or "predict" in blob:
            inference.append(rec)
        else:
            cli_invocations.append(rec)

    lifecycle_evidence = []
    for rec in fns:
        body = rec["text"].lower()
        if any(token in body for token in ("resident", "worker", "health", "close", "terminate", "wait")):
            lifecycle_evidence.append({
                "function": rec["name"],
                "line": rec["line"],
                "text": rec["text"][:7000],
            })

    # Find whether one process handles a whole workplan/list, or each candidate.
    record_iteration = []
    for rec in fns:
        tree = ast.parse(rec["text"])
        loops = []
        for node in ast.walk(tree):
            if isinstance(node, (ast.For, ast.AsyncFor, ast.While)):
                loops.append({
                    "line": int(getattr(node, "lineno", 0)),
                    "text": seg(rec["text"], node)[:5000],
                })
        if loops:
            record_iteration.append({
                "function": rec["name"],
                "loops": loops,
            })

    if (
        len(inference) == 1
        and inference[0]["loop_depth"] == 0
        and not lifecycle_evidence
    ):
        mode = "WORKPLAN_SCOPED_SINGLE_INFERENCE_PROCESS"
    elif any(call["loop_depth"] > 0 for call in inference):
        mode = "PER_RECORD_OR_LOOPED_INFERENCE_PROCESS"
    elif lifecycle_evidence and inference:
        mode = "POSSIBLE_RESIDENT_OR_MANAGED_RUNTIME"
    elif len(inference) > 1:
        mode = "MULTIPLE_INFERENCE_PROCESS_SURFACES"
    else:
        mode = "INFERENCE_PROCESS_NOT_EXACTLY_CLASSIFIED"

    return {
        "path": boltz_workplan_rel,
        "source_sha256": sha(BOLTZ_WORKPLAN),
        "all_process_calls": proc["process_calls"],
        "inference_process_calls": inference,
        "non_inference_process_calls": non_inference,
        "other_process_calls": cli_invocations,
        "inference_process_call_count": len(inference),
        "non_inference_process_call_count": len(non_inference),
        "lifecycle_evidence": lifecycle_evidence,
        "record_iteration_evidence": record_iteration,
        "runtime_mode": mode,
        "has_broad_kill": any(token in low for token in ("pkill", "killall")),
    }

def resident_boltz_inventory() -> list[dict[str, Any]]:
    rows = []
    for root in (
        PROJECT/"src/foldbindrl/runtime",
        PROJECT/"scripts/workers",
        PROJECT/"scripts/run",
    ):
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
                low = text.lower()
            except Exception:
                continue
            if "boltz" not in low and "boltz" not in path.name.lower():
                continue

            proc = process_calls(path)
            classes_ = classes(path)

            lifecycle_classes = []
            for cls in classes_:
                names = {m["name"] for m in cls["methods"]}
                if (
                    any(x in names for x in ("start", "open"))
                    and any(re.search(r"(predict|request|run|evaluate)", x, re.I) for x in names)
                    and any(x in names for x in ("close", "stop", "shutdown"))
                ):
                    lifecycle_classes.append({
                        "class": cls["name"],
                        "methods": sorted(names),
                    })

            worker_loop = bool(
                ("jsonl" in low or "stdin" in low)
                and ("while " in low or "for line in" in low)
                and ("boltz" in low)
            )
            broad_kill = any(token in low for token in ("pkill", "killall"))

            score = (
                len(lifecycle_classes) * 500
                + (600 if worker_loop else 0)
                + proc["process_call_count"] * 30
                - (2000 if broad_kill else 0)
            )

            rows.append({
                "path": str(path.relative_to(PROJECT)),
                "source_sha256": sha(path),
                "lifecycle_classes": lifecycle_classes,
                "worker_loop": worker_loop,
                "process_call_count": proc["process_call_count"],
                "broad_kill": broad_kill,
                "score": score,
            })

    rows.sort(key=lambda rec: (-rec["score"], rec["path"]))
    return rows

# Preconditions.
r46r4 = load(R46R4)
r46 = load(R46)
r45 = load(R45)
dyn = load(DYNAMIC_AUTH)

expected_blockers = {
    "R41_ESMFOLD_SPLIT_BRIDGE_CLIENT_RUNTIME_CONTRACT_NOT_READY",
    "RUN_SCOPED_RESIDENT_BOLTZ_REQUEST_REUSE_RUNTIME_NOT_EXACTLY_RESOLVED",
}
if r46r4.get("status") != "PASS":
    raise AuditError("R46_R4_NOT_PASS")
if set(r46r4.get("blockers", [])) != expected_blockers:
    raise AuditError(
        "R46_R4_BLOCKERS_DIFFER:"
        + json.dumps(r46r4.get("blockers"), sort_keys=True)
    )
if r46r4.get("esmfold_schema_ready") is not True:
    raise AuditError("R46_R4_ESMFOLD_SCHEMA_NOT_READY")
if r46r4.get("boltz_schema_ready") is not True:
    raise AuditError("R46_R4_BOLTZ_SCHEMA_NOT_READY")
if r46r4.get("dynamic_producer_output_contracts_ready") is not True:
    raise AuditError("R46_R4_DYNAMIC_OUTPUTS_REGRESSED")
if r46.get("monomer_output_contract_ready") is not True:
    raise AuditError("R46_MONOMER_OUTPUT_NOT_READY")
if r46.get("interface_output_contract_ready") is not True:
    raise AuditError("R46_INTERFACE_OUTPUT_NOT_READY")
if r46.get("validity_output_contract_ready") is not True:
    raise AuditError("R46_VALIDITY_OUTPUT_NOT_READY")

for key in (
    "selected_producer_contracts_bound",
    "immutable_context_bound",
    "immutable_scaffold_root_bound",
    "dynamic_artifact_provenance_bound",
):
    if r45.get(key) is not True:
        raise AuditError(f"R45_REQUIRED_FALSE:{key}")

for path, expected, label in (
    (DYNAMIC_AUTH, dyn_sha, "DYNAMIC_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (CLIENT, client_sha, "CLIENT"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (ENTRY, entry_sha, "ENTRY"),
    (BOLTZ_WORKPLAN, boltz_workplan_sha, "BOLTZ_WORKPLAN"),
    (BOLTZ_INTERFACE, boltz_interface_sha, "BOLTZ_INTERFACE"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if dyn.get("dynamic_artifact_provenance_chain_ready") is not True:
    raise AuditError("DYNAMIC_AUTH_NOT_READY")

# Exact ESMFold bridge/client binding.
esmfold_binding = bridge_binding_contract()

# Preserve schemas; expose unresolved-helper details only as audit evidence.
esmfold_helper = r46r4.get("esmfold_helper_resolution", {})
boltz_helper = r46r4.get("boltz_helper_resolution", {})
esmfold_unresolved_detail = unresolved_helper_detail(esmfold_helper)
boltz_unresolved_detail = unresolved_helper_detail(boltz_helper)

# Exact Boltz lifecycle.
boltz_semantics = boltz_workplan_semantics()
boltz_inventory = resident_boltz_inventory()
exact_resident = [
    rec for rec in boltz_inventory
    if (rec["lifecycle_classes"] or rec["worker_loop"])
    and not rec["broad_kill"]
    and rec["path"] != boltz_workplan_rel
]

resident_boltz_exists = len(exact_resident) == 1
resident_boltz = exact_resident[0] if resident_boltz_exists else None

esmfold_ready = esmfold_binding["ready"]

# If no exact resident Boltz implementation exists, freeze an implementation
# contract rather than weakening the run-scoped-resident requirement.
boltz_resident_implementation_required = not resident_boltz_exists

blockers = []

if not esmfold_ready:
    blockers.append("R41_ESMFOLD_EXACT_BRIDGE_CLIENT_BINDING_NOT_PROVEN")

if resident_boltz_exists:
    pass
else:
    blockers.append("RUN_SCOPED_RESIDENT_BOLTZ_IMPLEMENTATION_REQUIRED")

# This R46_R5 stage is expected to either fully close or produce one precise
# implementation blocker. Do not create current-run authority until runtime exists.
ready = len(blockers) == 0

implementation_contract = None
if boltz_resident_implementation_required:
    implementation_contract = {
        "contract": "run-scoped-resident-boltz-runtime-implementation-contract-v1",
        "source_inputs_to_preserve": {
            "existing_workplan_runner": {
                "path": boltz_workplan_rel,
                "sha256": boltz_workplan_sha,
                "runtime_mode": boltz_semantics["runtime_mode"],
            },
            "interface_consumer": {
                "path": boltz_interface_rel,
                "sha256": boltz_interface_sha,
            },
        },
        "required_new_surfaces": {
            "worker": "scripts/workers/boltz_resident_jsonl_worker.py",
            "client": "src/foldbindrl/runtime/boltz_resident_worker_client.py",
            "artifact_adapter":
                "src/foldbindrl/runtime/terminal_boltz_resident_artifact_adapter.py",
        },
        "lifecycle": [
            "start_exact_owned_worker_once_per_smoke_or_mcts_run",
            "healthcheck",
            "predict_or_run_multiple_requests_without_reloading_runtime",
            "close_exact_owned_worker_only",
            "release_gpu_after_run",
        ],
        "resource_contract": {
            "cuda_visible_devices": "3",
            "boltz_environment":
                "/public/ldx/program/miniconda3/envs/foldbindrl_boltz2",
            "boltz_executable":
                "/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz",
            "cache_root":
                "/public/ldx/x_proj/FoldBindRL/cache/boltz2",
            "silent_network_downloads_forbidden": True,
            "external_process_termination_forbidden": True,
        },
        "semantic_requirements": [
            "preserve_current_boltz_complex_workplan_input_semantics",
            "preserve_frozen_interface_evidence_consumer_contract",
            "do_not_modify_terminal_reward_or_thresholds",
            "do_not_modify_checkpoint_or_training",
            "do_not_use_legacy_one_shot_cli_as_resident_runtime",
            "do_not_broad_kill_processes",
        ],
        "preimplementation_requirements": [
            "backup_all_touched_source_and_tests",
            "audit_exact_existing_boltz_workplan_cli_arguments_and_output_layout",
            "audit_boltz_cache_and_network_offline_contract",
            "add_fake_backend_unit_tests_before_real_gpu_smoke",
            "keep_real_terminal_execution_disabled_after_install",
        ],
    }

classification = (
    "R46_R4_ESMFOLD_SPLIT_RUNTIME_FALSE_NEGATIVE_REPAIRED_EXACT_BRIDGE_CLIENT_"
    "BINDING_PROVEN_BOLTZ_RESIDENT_RUNTIME_ALREADY_EXISTS_CURRENT_RUN_CONTRACT_"
    "CAN_ADVANCE_TO_R47"
    if ready
    else
    "R46_R5_ESMFOLD_EXACT_BRIDGE_CLIENT_BINDING_AUDITED_BOLTZ_WORKPLAN_LIFECYCLE_"
    "CLASSIFIED_NO_UNIQUE_RUN_SCOPED_RESIDENT_BOLTZ_RUNTIME_FOUND_MINIMAL_RESIDENT_"
    "BOLTZ_IMPLEMENTATION_CONTRACT_REQUIRED_BEFORE_R47"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_BOLTZ_"
    "AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R46_R6_BACKUP_IMPLEMENT_MINIMAL_RUN_SCOPED_RESIDENT_"
    "BOLTZ_WORKER_CLIENT_AND_ARTIFACT_ADAPTER_NONEXECUTING"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R46_R5",
    "status": "PASS",
    "classification": classification,
    "r46_r4_validated": True,
    "esmfold_exact_bridge_client_binding": esmfold_binding,
    "esmfold_exact_bridge_client_binding_ready": esmfold_ready,
    "esmfold_thin_adapter_required": esmfold_ready,
    "esmfold_unresolved_helper_detail": esmfold_unresolved_detail,
    "boltz_unresolved_helper_detail": boltz_unresolved_detail,
    "boltz_selected_workplan_lifecycle": boltz_semantics,
    "boltz_resident_inventory": boltz_inventory[:100],
    "resident_boltz_candidate_count": len(exact_resident),
    "exact_resident_boltz_runtime": resident_boltz,
    "resident_boltz_runtime_ready": resident_boltz_exists,
    "boltz_resident_implementation_required": boltz_resident_implementation_required,
    "boltz_resident_implementation_contract": implementation_contract,
    "dynamic_producer_output_contracts_ready": True,
    "current_run_artifact_contracts_ready": ready,
    "blockers": blockers,
    "current_run_artifacts_bound": False,
    "producer_runtime_outputs_bound": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
    "cache_modified": False,
    "source_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "boltz_model_loaded": False,
    "boltz_inference_executed": False,
    "terminal_evaluation_started": False,
    "mcts_used": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "terminal_reward_thresholds_modified": False,
    "promotion_thresholds_modified": False,
    "next": next_stage,
}

REPORT.write_text(
    json.dumps(result, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R46_R4_VALIDATED=true",
        f"ESMFOLD_EXACT_BRIDGE_CLIENT_BINDING_READY={'true' if esmfold_ready else 'false'}",
        f"ESMFOLD_BRIDGE_OWNS_SUBPROCESS={'true' if esmfold_binding['bridge_owns_subprocess'] else 'false'}",
        f"ESMFOLD_BRIDGE_DIRECT_MODEL_INFERENCE={'true' if esmfold_binding['bridge_direct_model_inference'] else 'false'}",
        f"ESMFOLD_BRIDGE_DIRECT_PREDICTOR_CALL_COUNT={len(esmfold_binding['bridge_direct_predictor_calls'])}",
        f"ESMFOLD_BRIDGE_PREDICTOR_METHOD_CALL_COUNT={len(esmfold_binding['bridge_predictor_method_calls'])}",
        f"ESMFOLD_CLIENT_PREDICT_RECORDS_SURFACE_COUNT={len(esmfold_binding['client_predict_records_surfaces'])}",
        f"ESMFOLD_CLIENT_LIFECYCLE_SURFACE_COUNT={len(esmfold_binding['client_lifecycle_surfaces'])}",
        f"ESMFOLD_ENTRYPOINT_FACTORY_BINDING_COUNT={len(esmfold_binding['entrypoint_factory_binding_evidence'])}",
        f"ESMFOLD_TEST_BINDING_EVIDENCE_COUNT={len(esmfold_binding['bridge_test_binding_evidence'])}",
        f"ESMFOLD_THIN_ADAPTER_REQUIRED={'true' if esmfold_ready else 'false'}",
        f"ESMFOLD_SERIOUS_UNRESOLVED_HELPER_DETAIL_COUNT={len(esmfold_unresolved_detail)}",
        f"BOLTZ_SERIOUS_UNRESOLVED_HELPER_DETAIL_COUNT={len(boltz_unresolved_detail)}",
        f"BOLTZ_SELECTED_WORKPLAN_RUNTIME_MODE={boltz_semantics['runtime_mode']}",
        f"BOLTZ_SELECTED_WORKPLAN_INFERENCE_PROCESS_CALL_COUNT={boltz_semantics['inference_process_call_count']}",
        f"BOLTZ_SELECTED_WORKPLAN_NONINFERENCE_PROCESS_CALL_COUNT={boltz_semantics['non_inference_process_call_count']}",
        f"BOLTZ_SELECTED_WORKPLAN_HAS_BROAD_KILL={'true' if boltz_semantics['has_broad_kill'] else 'false'}",
        f"BOLTZ_RESIDENT_CANDIDATE_COUNT={len(exact_resident)}",
        f"EXACT_RESIDENT_BOLTZ_RUNTIME={resident_boltz['path'] if resident_boltz else ''}",
        f"EXACT_RESIDENT_BOLTZ_RUNTIME_SHA256={resident_boltz['source_sha256'] if resident_boltz else ''}",
        f"BOLTZ_RESIDENT_RUNTIME_READY={'true' if resident_boltz_exists else 'false'}",
        f"BOLTZ_RESIDENT_IMPLEMENTATION_REQUIRED={'true' if boltz_resident_implementation_required else 'false'}",
        f"BOLTZ_RESIDENT_IMPLEMENTATION_CONTRACT={implementation_contract['contract'] if implementation_contract else ''}",
        "DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY=true",
        f"CURRENT_RUN_ARTIFACT_CONTRACTS_READY={'true' if ready else 'false'}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        "CURRENT_RUN_ARTIFACTS_BOUND=false",
        "PRODUCER_RUNTIME_OUTPUTS_BOUND=false",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        "CACHE_MODIFIED=false",
        "SOURCE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "BOLTZ_MODEL_LOADED=false",
        "BOLTZ_INFERENCE_EXECUTED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "MCTS_USED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false",
        "PROMOTION_THRESHOLDS_MODIFIED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## EXACT ESMFOLD BRIDGE-CLIENT BINDING ########\n"
    + json.dumps(esmfold_binding, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD UNRESOLVED HELPER DETAIL ########\n"
    + json.dumps(esmfold_unresolved_detail, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ UNRESOLVED HELPER DETAIL ########\n"
    + json.dumps(boltz_unresolved_detail, indent=2, sort_keys=True, default=str)
    + "\n\n######## SELECTED BOLTZ WORKPLAN LIFECYCLE ########\n"
    + json.dumps(boltz_semantics, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ RESIDENT INVENTORY ########\n"
    + json.dumps(boltz_inventory[:100], indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ RESIDENT IMPLEMENTATION CONTRACT ########\n"
    + json.dumps(implementation_contract, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R46_R5 FAILURE ====="
  tail -900 "$LOG"
  fail "$rc" "EXACT_ESMFOLD_BINDING_BOLTZ_RESIDENT_CONTRACT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R46_R4_VALIDATED|ESMFOLD_EXACT_BRIDGE_CLIENT_BINDING_READY|ESMFOLD_BRIDGE_OWNS_SUBPROCESS|ESMFOLD_BRIDGE_DIRECT_MODEL_INFERENCE|ESMFOLD_BRIDGE_DIRECT_PREDICTOR_CALL_COUNT|ESMFOLD_BRIDGE_PREDICTOR_METHOD_CALL_COUNT|ESMFOLD_CLIENT_PREDICT_RECORDS_SURFACE_COUNT|ESMFOLD_CLIENT_LIFECYCLE_SURFACE_COUNT|ESMFOLD_ENTRYPOINT_FACTORY_BINDING_COUNT|ESMFOLD_TEST_BINDING_EVIDENCE_COUNT|ESMFOLD_THIN_ADAPTER_REQUIRED|ESMFOLD_SERIOUS_UNRESOLVED_HELPER_DETAIL_COUNT|BOLTZ_SERIOUS_UNRESOLVED_HELPER_DETAIL_COUNT|BOLTZ_SELECTED_WORKPLAN_RUNTIME_MODE|BOLTZ_SELECTED_WORKPLAN_INFERENCE_PROCESS_CALL_COUNT|BOLTZ_SELECTED_WORKPLAN_NONINFERENCE_PROCESS_CALL_COUNT|BOLTZ_SELECTED_WORKPLAN_HAS_BROAD_KILL|BOLTZ_RESIDENT_CANDIDATE_COUNT|EXACT_RESIDENT_BOLTZ_RUNTIME|EXACT_RESIDENT_BOLTZ_RUNTIME_SHA256|BOLTZ_RESIDENT_RUNTIME_READY|BOLTZ_RESIDENT_IMPLEMENTATION_REQUIRED|BOLTZ_RESIDENT_IMPLEMENTATION_CONTRACT|DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY|CURRENT_RUN_ARTIFACT_CONTRACTS_READY|BLOCKERS|CURRENT_RUN_ARTIFACTS_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
