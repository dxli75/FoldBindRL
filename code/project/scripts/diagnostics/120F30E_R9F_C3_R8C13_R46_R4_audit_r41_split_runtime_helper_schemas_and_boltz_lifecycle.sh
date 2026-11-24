#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R4"
TMP_ROOT="/tmp/a_x"

R46R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_R3_interprocedural_schema_boltz_runtime.json"
R46R3_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R3_audit_interprocedural_consumer_schema_and_exact_run_scoped_boltz_runtime.sh"
R46R3_SCRIPT_SHA="2a04212f3285e114ee969617b188f9b2efd6650f436b19b1b6f34796ed4cdc8a"

R46_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_current_run_artifact_contracts.json"
R45_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R45_dynamic_binding_install.json"

DYNAMIC_AUTH_SHA="0f1144cf4bce0d8264c6901de3589ccfc30a8c08adc74e93239e7438a3c9fe47"
DYNAMIC_AUTH="$PROJECT/cache/controlled_terminal_only_dynamic_artifact_provenance_authorities/${DYNAMIC_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

MONOMER="$PROJECT/scripts/data/evaluate_production_monomer_gate.py"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

INTERFACE="$PROJECT/scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

VALIDITY="$PROJECT/scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

ESMFOLD_BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
ESMFOLD_BRIDGE="$PROJECT/$ESMFOLD_BRIDGE_REL"
ESMFOLD_BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"

ESMFOLD_CLIENT_REL="src/foldbindrl/runtime/esmfold_resident_worker_client.py"
ESMFOLD_CLIENT="$PROJECT/$ESMFOLD_CLIENT_REL"
ESMFOLD_CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

ESMFOLD_BRIDGE_TEST_REL="tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
ESMFOLD_BRIDGE_TEST="$PROJECT/$ESMFOLD_BRIDGE_TEST_REL"
ESMFOLD_BRIDGE_TEST_SHA="9b954f55daa04583d8884c0327f343431c476c8b1775e8b3f3d6390651c38a43"

BOLTZ_SELECTED_REL="scripts/run/run_boltz2_complex_workplan.py"
BOLTZ_SELECTED="$PROJECT/$BOLTZ_SELECTED_REL"
BOLTZ_SELECTED_SHA="0ed43b5bf00ce0a57b5fde6b5d2e323a6fd3e77700ae13041ac78074d52b2136"

CONTROLLED_ENTRY="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
CONTROLLED_ENTRY_SHA="850248dd01859509ac530d570eb730c216c18132b4935272ff94caed89be28db"

REPORT="${TMP_ROOT}/${STAGE}_split_runtime_helper_lifecycle.json"
DETAILS="${TMP_ROOT}/${STAGE}_split_runtime_helper_lifecycle.txt"
LOG="${TMP_ROOT}/${STAGE}_split_runtime_helper_lifecycle.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_split_runtime_helper_lifecycle_excerpts.txt"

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
  "$R46R3_REPORT" "$R46R3_SCRIPT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$WORKPLAN" "$MONOMER" "$INTERFACE" "$VALIDITY" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_CLIENT" "$ESMFOLD_BRIDGE_TEST" \
  "$BOLTZ_SELECTED" "$CONTROLLED_ENTRY"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R46R3_SCRIPT" | grep -q "^${R46R3_SCRIPT_SHA}  " || fail 120 "R46_R3_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$ESMFOLD_BRIDGE" | grep -q "^${ESMFOLD_BRIDGE_SHA}  " || fail 120 "ESMFOLD_BRIDGE_SHA_DIFFERS"
sha256sum "$ESMFOLD_CLIENT" | grep -q "^${ESMFOLD_CLIENT_SHA}  " || fail 120 "ESMFOLD_CLIENT_SHA_DIFFERS"
sha256sum "$ESMFOLD_BRIDGE_TEST" | grep -q "^${ESMFOLD_BRIDGE_TEST_SHA}  " || fail 120 "ESMFOLD_BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$BOLTZ_SELECTED" | grep -q "^${BOLTZ_SELECTED_SHA}  " || fail 120 "BOLTZ_SELECTED_SHA_DIFFERS"
sha256sum "$CONTROLLED_ENTRY" | grep -q "^${CONTROLLED_ENTRY_SHA}  " || fail 120 "CONTROLLED_ENTRY_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R46R3_REPORT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" "$WORKPLAN" "$WORKPLAN_SHA" \
  "$MONOMER" "$MONOMER_SHA" "$INTERFACE" "$INTERFACE_SHA" "$VALIDITY" "$VALIDITY_SHA" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_BRIDGE_REL" "$ESMFOLD_BRIDGE_SHA" \
  "$ESMFOLD_CLIENT" "$ESMFOLD_CLIENT_REL" "$ESMFOLD_CLIENT_SHA" \
  "$ESMFOLD_BRIDGE_TEST" "$ESMFOLD_BRIDGE_TEST_REL" "$ESMFOLD_BRIDGE_TEST_SHA" \
  "$BOLTZ_SELECTED" "$BOLTZ_SELECTED_REL" "$BOLTZ_SELECTED_SHA" \
  "$CONTROLLED_ENTRY" "$CONTROLLED_ENTRY_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s, r46r3_s, r46_s, r45_s,
    dyn_s, dyn_sha, workplan_s, workplan_sha,
    monomer_s, monomer_sha, interface_s, interface_sha, validity_s, validity_sha,
    bridge_s, bridge_rel, bridge_sha,
    client_s, client_rel, client_sha,
    bridge_test_s, bridge_test_rel, bridge_test_sha,
    boltz_s, boltz_rel, boltz_sha,
    controlled_entry_s, controlled_entry_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R46R3 = Path(r46r3_s).resolve()
R46 = Path(r46_s).resolve()
R45 = Path(r45_s).resolve()
DYNAMIC_AUTH = Path(dyn_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
MONOMER = Path(monomer_s).resolve()
INTERFACE = Path(interface_s).resolve()
VALIDITY = Path(validity_s).resolve()
BRIDGE = Path(bridge_s).resolve()
CLIENT = Path(client_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
BOLTZ = Path(boltz_s).resolve()
CONTROLLED_ENTRY = Path(controlled_entry_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-current-run-artifact-contract-authority-v1"

HARMLESS_CALL_TAILS = {
    "isinstance", "issubclass", "str", "int", "float", "bool", "len",
    "dict", "list", "tuple", "set", "sorted", "min", "max", "sum",
    "enumerate", "zip", "range", "Path", "resolve", "read_text",
    "loads", "load", "get", "items", "values", "keys", "append", "extend",
}
HARMLESS_SUFFIXES = ("Error", "Exception")

FORBIDDEN_BROAD_PROCESS = ("pkill", "killall", "pgrep")
FORBIDDEN_CONTROL = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "native_terminal_backup",
    "model_registry",
    "promote(",
)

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

def canonical(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
        + "\n"
    ).encode("utf-8")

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

def project_function_method_index() -> dict[str, list[dict[str, Any]]]:
    index: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for root in (
        PROJECT/"src/foldbindrl",
        PROJECT/"scripts/data",
        PROJECT/"scripts/run",
        PROJECT/"scripts/workers",
    ):
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
                tree = ast.parse(text)
            except Exception:
                continue
            for node in ast.walk(tree):
                if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                    continue
                params = (
                    [arg.arg for arg in node.args.posonlyargs]
                    + [arg.arg for arg in node.args.args]
                    + [arg.arg for arg in node.args.kwonlyargs]
                )
                index[node.name].append({
                    "path": str(path.relative_to(PROJECT)),
                    "source_sha256": sha(path),
                    "line": int(node.lineno),
                    "name": node.name,
                    "params": params,
                    "text": text,
                    "node": node,
                })
    return index

FUNCTION_INDEX = project_function_method_index()

def direct_param_keys(rec: dict[str, Any], tainted_params: set[str]) -> set[str]:
    keys = set()
    node = rec["node"]
    for child in ast.walk(node):
        if isinstance(child, ast.Subscript):
            if isinstance(child.value, ast.Name) and child.value.id in tainted_params:
                key = lit(child.slice)
                if key:
                    keys.add(key)
        elif (
            isinstance(child, ast.Call)
            and isinstance(child.func, ast.Attribute)
            and isinstance(child.func.value, ast.Name)
            and child.func.value.id in tainted_params
            and child.func.attr in {"get", "pop", "setdefault", "__getitem__"}
            and child.args
        ):
            key = lit(child.args[0])
            if key:
                keys.add(key)
    return keys

def classify_unresolved_calls(flow: dict[str, Any]) -> dict[str, Any]:
    recovered_keys = set(flow.get("required_keys", []))
    harmless = []
    recovered = []
    serious = []

    for call in flow.get("unresolved_tainted_calls", []):
        name = call.get("call", "")
        tail = name.split(".")[-1] if name else ""
        if (
            tail in HARMLESS_CALL_TAILS
            or tail.endswith(HARMLESS_SUFFIXES)
            or name.startswith(("json.", "Path.", "typing.", "collections."))
        ):
            harmless.append(call)
            continue

        candidates = FUNCTION_INDEX.get(tail, [])
        if len(candidates) == 1:
            candidate = candidates[0]
            params = set()
            for idx in call.get("tainted_positional_indices", []):
                if isinstance(idx, int) and idx < len(candidate["params"]):
                    params.add(candidate["params"][idx])
            for kw in call.get("tainted_keyword_names", []):
                if kw in candidate["params"]:
                    params.add(kw)

            keys = direct_param_keys(candidate, params)
            recovered_keys.update(keys)
            recovered.append({
                "call": call,
                "candidate": {
                    "path": candidate["path"],
                    "source_sha256": candidate["source_sha256"],
                    "line": candidate["line"],
                    "name": candidate["name"],
                    "params": candidate["params"],
                },
                "tainted_params": sorted(params),
                "recovered_keys": sorted(keys),
            })
            # A uniquely resolved helper with no direct key access may still just
            # validate/forward the object. It is not silently treated as harmless
            # unless its name is structurally validator-like.
            if not keys and not re.search(
                r"(validate|check|require|ensure|load|read|parse|normalize|coerce)",
                tail,
                flags=re.I,
            ):
                serious.append({
                    "call": call,
                    "reason": "UNIQUE_HELPER_NO_DIRECT_SCHEMA_EVIDENCE",
                    "candidate": recovered[-1]["candidate"],
                })
            continue

        serious.append({
            "call": call,
            "reason": (
                "NO_PROJECT_HELPER_MATCH"
                if len(candidates) == 0
                else "AMBIGUOUS_PROJECT_HELPER_MATCH"
            ),
            "candidate_count": len(candidates),
            "candidates": [
                {
                    "path": rec["path"],
                    "source_sha256": rec["source_sha256"],
                    "line": rec["line"],
                    "name": rec["name"],
                }
                for rec in candidates[:20]
            ],
        })

    return {
        "base_required_keys": sorted(flow.get("required_keys", [])),
        "recovered_required_keys": sorted(recovered_keys),
        "harmless_unresolved_calls": harmless,
        "recovered_helper_calls": recovered,
        "serious_unresolved_calls": serious,
        "serious_unresolved_call_count": len(serious),
    }

def bridge_client_split_contract() -> dict[str, Any]:
    bridge_text = BRIDGE.read_text(encoding="utf-8", errors="ignore")
    client_text = CLIENT.read_text(encoding="utf-8", errors="ignore")
    test_text = BRIDGE_TEST.read_text(encoding="utf-8", errors="ignore")
    bridge_tree = ast.parse(bridge_text)
    client_tree = ast.parse(client_text)

    bridge_calls = []
    bridge_subprocess_calls = []
    bridge_predict_calls = []
    bridge_atomic_calls = []
    bridge_direct_infer_calls = []

    for node in ast.walk(bridge_tree):
        if not isinstance(node, ast.Call):
            continue
        name = cname(node.func)
        text = seg(bridge_text, node)
        rec = {"line": int(node.lineno), "call": name, "text": text[:3500]}
        bridge_calls.append(rec)

        low_name = name.lower()
        low_text = text.lower()

        if "subprocess" in low_name or low_name.endswith(("popen", "run")):
            bridge_subprocess_calls.append(rec)
        if name.endswith("predict_records") or "predict_records(" in text:
            bridge_predict_calls.append(rec)
        if name in {"os.replace", "Path.replace"} or name.endswith(".replace"):
            bridge_atomic_calls.append(rec)
        if (
            name.endswith(".infer")
            or name == "infer"
            or "model.infer" in low_text
            or "esm-fold" in low_text
        ):
            bridge_direct_infer_calls.append(rec)

    client_classes = []
    client_process_calls = []
    broad_process_hits = [
        token for token in FORBIDDEN_BROAD_PROCESS if token in client_text.lower()
    ]

    for node in client_tree.body:
        if not isinstance(node, ast.ClassDef):
            continue
        methods = {
            child.name
            for child in node.body
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef))
        }
        method_text = {
            child.name: seg(client_text, child)
            for child in node.body
            if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef))
        }
        process_calls = []
        for child in ast.walk(node):
            if not isinstance(child, ast.Call):
                continue
            name = cname(child.func)
            if (
                "popen" in name.lower()
                or name in {"subprocess.Popen", "subprocess.run"}
                or name.endswith((".terminate", ".kill", ".wait"))
            ):
                process_calls.append({
                    "line": int(child.lineno),
                    "call": name,
                    "text": seg(client_text, child)[:3000],
                })
                client_process_calls.append(process_calls[-1])

        client_classes.append({
            "name": node.name,
            "methods": sorted(methods),
            "has_start": "start" in methods,
            "has_health": any(x in methods for x in ("health", "healthcheck", "check_health")),
            "has_predict_records": "predict_records" in methods,
            "has_close": any(x in methods for x in ("close", "stop", "shutdown")),
            "process_calls": process_calls,
            "method_text": method_text,
        })

    lifecycle_classes = [
        rec for rec in client_classes
        if rec["has_start"]
        and rec["has_predict_records"]
        and rec["has_close"]
        and rec["process_calls"]
    ]

    # R37 bridge tests are semantic evidence: ensure current test still imports/
    # references the bridge and checks path/atomic/provenance behavior.
    test_signals = {
        "references_bridge": "terminal_esmfold_resident_bridge" in test_text,
        "references_external_output_root": "external_output_root" in test_text,
        "references_sha256": "sha256" in test_text.lower(),
        "references_microbatch": "microbatch" in test_text.lower(),
        "assert_count": sum(
            1 for line in test_text.splitlines()
            if line.strip().startswith("assert ")
        ),
    }

    # Split ownership is the intended contract: bridge has no process/model
    # ownership; client owns one exact process and request lifecycle.
    ready = bool(
        not bridge_subprocess_calls
        and not bridge_direct_infer_calls
        and bridge_predict_calls
        and lifecycle_classes
        and not broad_process_hits
        and test_signals["references_bridge"]
        and test_signals["references_sha256"]
    )

    return {
        "ready": ready,
        "bridge_path": bridge_rel,
        "bridge_sha256": sha(BRIDGE),
        "client_path": client_rel,
        "client_sha256": sha(CLIENT),
        "bridge_test_path": bridge_test_rel,
        "bridge_test_sha256": sha(BRIDGE_TEST),
        "bridge_subprocess_call_count": len(bridge_subprocess_calls),
        "bridge_direct_infer_call_count": len(bridge_direct_infer_calls),
        "bridge_predict_records_call_count": len(bridge_predict_calls),
        "bridge_atomic_call_count": len(bridge_atomic_calls),
        "client_lifecycle_classes": [
            {
                k: v
                for k, v in rec.items()
                if k != "method_text"
            }
            for rec in lifecycle_classes
        ],
        "client_process_call_count": len(client_process_calls),
        "client_broad_process_hits": broad_process_hits,
        "test_signals": test_signals,
        "split_ownership_semantics":
            "BRIDGE_PURE_ARTIFACT_ORCHESTRATION_CLIENT_EXACT_PROCESS_OWNERSHIP",
    }

def process_call_ancestors(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parent: dict[ast.AST, ast.AST] = {}
    for node in ast.walk(tree):
        for child in ast.iter_child_nodes(node):
            parent[child] = node

    boltz_constants = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            if "boltz" in node.value.lower():
                boltz_constants.append({
                    "line": int(getattr(node, "lineno", 0)),
                    "value": node.value[:500],
                })

    process_calls = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = cname(node.func)
        if not (
            "subprocess" in name.lower()
            or "popen" in name.lower()
            or name.endswith(".run")
        ):
            continue

        ancestors = []
        cur = parent.get(node)
        inside_loop = False
        function_name = None
        while cur is not None:
            if isinstance(cur, (ast.For, ast.AsyncFor, ast.While)):
                inside_loop = True
                ancestors.append(type(cur).__name__)
            if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
                function_name = cur.name
                ancestors.append(f"FUNCTION:{cur.name}")
                break
            cur = parent.get(cur)

        call_text = seg(text, node)
        process_calls.append({
            "line": int(node.lineno),
            "call": name,
            "function": function_name,
            "inside_loop": inside_loop,
            "ancestors": ancestors,
            "text": call_text[:5000],
        })

    low = text.lower()
    lifecycle = {
        "resident_token": "resident" in low,
        "run_scoped_token": ("run_scoped" in low or "run-scoped" in low),
        "worker_token": "worker" in low,
        "health_token": "health" in low,
        "close_token": ("close(" in low or ".close(" in low),
        "terminate_token": ".terminate(" in low,
        "wait_token": ".wait(" in low,
    }

    direct_boltz_process_calls = [
        rec for rec in process_calls
        if (
            "boltz" in rec["text"].lower()
            or "boltz" in Path(path).name.lower()
            or bool(boltz_constants)
        )
    ]

    looped = [rec for rec in direct_boltz_process_calls if rec["inside_loop"]]
    nonlooped = [rec for rec in direct_boltz_process_calls if not rec["inside_loop"]]

    if (
        direct_boltz_process_calls
        and lifecycle["resident_token"]
        and lifecycle["health_token"]
        and (
            lifecycle["close_token"]
            or lifecycle["terminate_token"]
        )
    ):
        mode = "RESIDENT_REQUEST_REUSE"
    elif len(direct_boltz_process_calls) == 1 and len(nonlooped) == 1:
        mode = "WORKPLAN_SCOPED_SINGLE_CLI"
    elif looped:
        mode = "PER_RECORD_OR_LOOPED_CLI"
    elif direct_boltz_process_calls:
        mode = "MULTI_PROCESS_NONRESIDENT"
    else:
        mode = "NO_DIRECT_BOLTZ_PROCESS"

    return {
        "path": str(path.relative_to(PROJECT)),
        "source_sha256": sha(path),
        "boltz_constants": boltz_constants[:80],
        "process_calls": process_calls,
        "direct_boltz_process_calls": direct_boltz_process_calls,
        "direct_boltz_process_call_count": len(direct_boltz_process_calls),
        "looped_boltz_process_call_count": len(looped),
        "nonlooped_boltz_process_call_count": len(nonlooped),
        "lifecycle": lifecycle,
        "runtime_mode": mode,
        "forbidden_broad_process_hits": [
            token for token in FORBIDDEN_BROAD_PROCESS if token in low
        ],
        "forbidden_control_hits": [
            token for token in FORBIDDEN_CONTROL if token in low
        ],
    }

def resident_boltz_candidates() -> list[dict[str, Any]]:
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
                low = path.read_text(encoding="utf-8", errors="ignore").lower()
            except Exception:
                continue
            if "boltz" not in low and "boltz" not in path.name.lower():
                continue
            try:
                audit = process_call_ancestors(path)
            except Exception:
                continue
            score = {
                "RESIDENT_REQUEST_REUSE": 10000,
                "WORKPLAN_SCOPED_SINGLE_CLI": 5000,
                "MULTI_PROCESS_NONRESIDENT": 1000,
                "PER_RECORD_OR_LOOPED_CLI": 500,
                "NO_DIRECT_BOLTZ_PROCESS": 0,
            }[audit["runtime_mode"]]
            audit["score"] = (
                score
                - len(audit["forbidden_broad_process_hits"]) * 10000
                - len(audit["forbidden_control_hits"]) * 10000
            )
            rows.append(audit)
    rows.sort(key=lambda rec: (-rec["score"], rec["path"]))
    return rows

# Preconditions.
r46r3 = load(R46R3)
r46 = load(R46)
r45 = load(R45)
dyn = load(DYNAMIC_AUTH)

if r46r3.get("status") != "PASS":
    raise AuditError("R46_R3_NOT_PASS")
if r46r3.get("blockers") != ["R41_RESIDENT_ESMFOLD_BRIDGE_RUNTIME_CONTRACT_REGRESSED"]:
    raise AuditError(
        "R46_R3_BLOCKERS_DIFFER:"
        + json.dumps(r46r3.get("blockers"), sort_keys=True)
    )
if r46r3.get("dynamic_producer_output_contracts_ready") is not True:
    raise AuditError("R46_R3_DYNAMIC_OUTPUTS_REGRESSED")
if r46r3.get("boltz_run_scoped_runtime", {}).get("path") != boltz_rel:
    raise AuditError("R46_R3_BOLTZ_SELECTED_PATH_DIFFERS")
if r46r3.get("boltz_run_scoped_runtime", {}).get("source_sha256") != boltz_sha:
    raise AuditError("R46_R3_BOLTZ_SELECTED_SHA_DIFFERS")
if r46r3.get("r46_r2_boltz_entrypoint_false_positive_corrected") is not True:
    raise AuditError("R46_R3_ENTRYPOINT_FALSE_POSITIVE_NOT_CORRECTED")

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
    (MONOMER, monomer_sha, "MONOMER"),
    (INTERFACE, interface_sha, "INTERFACE"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (BRIDGE, bridge_sha, "ESMFOLD_BRIDGE"),
    (CLIENT, client_sha, "ESMFOLD_CLIENT"),
    (BRIDGE_TEST, bridge_test_sha, "ESMFOLD_BRIDGE_TEST"),
    (BOLTZ, boltz_sha, "BOLTZ_SELECTED"),
    (CONTROLLED_ENTRY, controlled_entry_sha, "CONTROLLED_ENTRY"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if dyn.get("dynamic_artifact_provenance_chain_ready") is not True:
    raise AuditError("DYNAMIC_AUTH_NOT_READY")
if r46.get("monomer_output_contract_ready") is not True:
    raise AuditError("MONOMER_OUTPUT_CONTRACT_REGRESSED")
if r46.get("interface_output_contract_ready") is not True:
    raise AuditError("INTERFACE_OUTPUT_CONTRACT_REGRESSED")
if r46.get("validity_output_contract_ready") is not True:
    raise AuditError("VALIDITY_OUTPUT_CONTRACT_REGRESSED")

# 1) Reclassify unresolved helper calls and recover additional keys.
esmfold_helper = classify_unresolved_calls(
    r46r3["esmfold_interprocedural_consumer_contract"]
)
boltz_helper = classify_unresolved_calls(
    r46r3["boltz_interprocedural_consumer_contract"]
)

esmfold_keys = set(esmfold_helper["recovered_required_keys"])
boltz_keys = set(boltz_helper["recovered_required_keys"])

# 2) Audit the actual split R41 ownership contract instead of requiring the
# bridge itself to own a process.
split_contract = bridge_client_split_contract()

# 3) Audit exact Boltz lifecycle semantics and search for a real resident source.
selected_boltz_lifecycle = process_call_ancestors(BOLTZ)
boltz_candidates = resident_boltz_candidates()

resident_candidates = [
    rec for rec in boltz_candidates
    if rec["runtime_mode"] == "RESIDENT_REQUEST_REUSE"
    and not rec["forbidden_broad_process_hits"]
    and not rec["forbidden_control_hits"]
]

exact_resident_boltz = None
if len(resident_candidates) == 1:
    exact_resident_boltz = resident_candidates[0]

# Current architecture requires run-scoped reuse, not merely one CLI call per
# artifact/workplan. Keep the one-shot source as audited evidence but do not
# silently promote it to resident semantics.
boltz_resident_ready = exact_resident_boltz is not None

esmfold_schema_ready = bool(esmfold_keys) and esmfold_helper["serious_unresolved_call_count"] == 0
boltz_schema_ready = bool(boltz_keys) and boltz_helper["serious_unresolved_call_count"] == 0

esmfold_thin_adapter_required = bool(
    esmfold_schema_ready and split_contract["ready"]
)
boltz_thin_artifact_adapter_required = bool(
    boltz_schema_ready and boltz_resident_ready
)

blockers = []

if not esmfold_schema_ready:
    blockers.append("ESMFOLD_CONSUMER_HELPER_SCHEMA_NOT_FULLY_CLOSED")
if not boltz_schema_ready:
    blockers.append("BOLTZ_CONSUMER_HELPER_SCHEMA_NOT_FULLY_CLOSED")
if not split_contract["ready"]:
    blockers.append("R41_ESMFOLD_SPLIT_BRIDGE_CLIENT_RUNTIME_CONTRACT_NOT_READY")
if not boltz_resident_ready:
    blockers.append("RUN_SCOPED_RESIDENT_BOLTZ_REQUEST_REUSE_RUNTIME_NOT_EXACTLY_RESOLVED")

ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if ready:
    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r46_shallow_consumer_schema_attempt": True,
        "supersedes_r46_r1_ast_only_consumer_schema_attempt": True,
        "supersedes_r46_r2_missing_history_and_false_boltz_resident_heuristic": True,
        "supersedes_r46_r3_bridge_process_ownership_misclassification": True,
        "dynamic_provenance_authority_sha256": dyn_sha,
        "real_workplan_sha256": workplan_sha,
        "esmfold_consumer_required_keys": sorted(esmfold_keys),
        "esmfold_helper_resolution": esmfold_helper,
        "esmfold_split_runtime_contract": split_contract,
        "esmfold_compatibility_mode":
            "THIN_ADAPTER_FROM_R41_RESIDENT_PDB_TO_RESOLVED_CONSUMER_SCHEMA",
        "esmfold_thin_adapter_required": True,
        "boltz_consumer_required_keys": sorted(boltz_keys),
        "boltz_helper_resolution": boltz_helper,
        "r46_r3_selected_boltz_workplan_source_lifecycle": selected_boltz_lifecycle,
        "boltz_resident_runtime": exact_resident_boltz,
        "boltz_artifact_mode":
            "THIN_ADAPTER_FROM_CURRENT_RESIDENT_BOLTZ_RESPONSE_TO_RESOLVED_CONSUMER_SCHEMA",
        "boltz_thin_artifact_adapter_required": True,
        "monomer_output_contract": r46.get("monomer_output_contract"),
        "interface_output_contract": r46.get("interface_output_contract"),
        "validity_output_contract": r46.get("validity_output_contract"),
        "current_run_artifact_contracts_ready": True,
        "current_run_artifacts_bound_yet": False,
        "producer_runtime_outputs_bound_yet": False,
        "real_terminal_execution_allowed_yet": False,
        "first_real_smoke_allowed_yet": False,
        "r47_contract": {
            "must_backup_before_source_write": True,
            "must_preserve_r45_dynamic_provenance": True,
            "must_preserve_r41_split_bridge_client_ownership": True,
            "must_not_move_process_ownership_into_esmfold_bridge": True,
            "must_not_rerun_esmfold_in_compatibility_adapter": True,
            "must_bind_exact_resident_boltz_runtime_source_sha256":
                exact_resident_boltz["source_sha256"],
            "must_not_fall_back_to_workplan_scoped_or_per_record_boltz_cli": True,
            "must_bind_runtime_output_paths_nonexecuting_first": True,
            "must_add_nonexecuting_tests": True,
            "must_keep_real_execution_disabled_after_install": True,
            "must_not_use_gpu_or_models_during_install": True,
        },
        "next":
            "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_BOLTZ_AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS",
    }

    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    document = {**core, "contract_fingerprint": fingerprint}
    raw = canonical(document)
    authority_sha = hashlib.sha256(raw).hexdigest()

    outdir = (
        PROJECT
        / "cache/controlled_terminal_only_current_run_artifact_contract_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError("CURRENT_RUN_ARTIFACT_AUTHORITY_CONTENT_ADDRESS_COLLISION")
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError("CURRENT_RUN_ARTIFACT_AUTHORITY_TEMP_SHA_DIFFERS")
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError("CURRENT_RUN_ARTIFACT_AUTHORITY_FINAL_SHA_DIFFERS")

classification = (
    "R46_R3_R41_BRIDGE_REGRESSION_FALSE_POSITIVE_REPAIRED_SPLIT_BRIDGE_CLIENT_"
    "OWNERSHIP_CONFIRMED_HELPER_SCHEMA_CLOSED_EXACT_RESIDENT_BOLTZ_REQUEST_REUSE_"
    "RUNTIME_RESOLVED_CURRENT_RUN_ARTIFACT_AUTHORITY_FROZEN_READY_FOR_R47"
    if ready
    else
    "R46_R4_R41_SPLIT_RUNTIME_HELPER_SCHEMA_AND_BOLTZ_LIFECYCLE_AUDIT_COMPLETED_"
    "BUT_ONE_OR_MORE_EXACT_HELPER_OR_RESIDENT_BOLTZ_BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_BOLTZ_"
    "AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R46_R5_AUDIT_OR_IMPLEMENT_REQUIRED_RESIDENT_BOLTZ_"
    "AND_REMAINING_HELPER_SCHEMA_CONTRACTS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R46_R4",
    "status": "PASS",
    "classification": classification,
    "r46_r3_validated": True,
    "esmfold_required_keys": sorted(esmfold_keys),
    "boltz_required_keys": sorted(boltz_keys),
    "esmfold_helper_resolution": esmfold_helper,
    "boltz_helper_resolution": boltz_helper,
    "esmfold_schema_ready": esmfold_schema_ready,
    "boltz_schema_ready": boltz_schema_ready,
    "r41_split_runtime_contract": split_contract,
    "r41_split_runtime_contract_ready": split_contract["ready"],
    "esmfold_thin_adapter_required": esmfold_thin_adapter_required,
    "r46_r3_selected_boltz_lifecycle": selected_boltz_lifecycle,
    "boltz_resident_candidates": boltz_candidates[:100],
    "exact_resident_boltz_runtime": exact_resident_boltz,
    "boltz_resident_runtime_ready": boltz_resident_ready,
    "boltz_thin_artifact_adapter_required": boltz_thin_artifact_adapter_required,
    "dynamic_producer_output_contracts_ready": True,
    "current_run_artifact_contracts_ready": ready,
    "blockers": blockers,
    "current_run_artifact_authority_contract": AUTH_CONTRACT if ready else None,
    "current_run_artifact_fingerprint": fingerprint,
    "current_run_artifact_authority_sha256": authority_sha,
    "current_run_artifact_authority_path":
        str(authority_path) if authority_path else None,
    "current_run_artifact_authority_created": authority_created,
    "current_run_artifacts_bound": False,
    "producer_runtime_outputs_bound": False,
    "real_terminal_execution_allowed": False,
    "first_real_smoke_allowed": False,
    "cache_modified": authority_created,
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
        "R46_R3_VALIDATED=true",
        "ESMFOLD_REQUIRED_KEYS=" + json.dumps(sorted(esmfold_keys), separators=(",", ":")),
        f"ESMFOLD_SERIOUS_UNRESOLVED_HELPER_COUNT={esmfold_helper['serious_unresolved_call_count']}",
        f"ESMFOLD_SCHEMA_READY={'true' if esmfold_schema_ready else 'false'}",
        "BOLTZ_REQUIRED_KEYS=" + json.dumps(sorted(boltz_keys), separators=(",", ":")),
        f"BOLTZ_SERIOUS_UNRESOLVED_HELPER_COUNT={boltz_helper['serious_unresolved_call_count']}",
        f"BOLTZ_SCHEMA_READY={'true' if boltz_schema_ready else 'false'}",
        f"R41_SPLIT_RUNTIME_CONTRACT_READY={'true' if split_contract['ready'] else 'false'}",
        f"R41_BRIDGE_SUBPROCESS_CALL_COUNT={split_contract['bridge_subprocess_call_count']}",
        f"R41_BRIDGE_DIRECT_INFER_CALL_COUNT={split_contract['bridge_direct_infer_call_count']}",
        f"R41_BRIDGE_PREDICT_RECORDS_CALL_COUNT={split_contract['bridge_predict_records_call_count']}",
        f"R41_CLIENT_LIFECYCLE_CLASS_COUNT={len(split_contract['client_lifecycle_classes'])}",
        f"R41_CLIENT_PROCESS_CALL_COUNT={split_contract['client_process_call_count']}",
        f"ESMFOLD_THIN_ADAPTER_REQUIRED={'true' if esmfold_thin_adapter_required else 'false'}",
        f"R46_R3_SELECTED_BOLTZ_RUNTIME_MODE={selected_boltz_lifecycle['runtime_mode']}",
        f"R46_R3_SELECTED_BOLTZ_PROCESS_CALL_COUNT={selected_boltz_lifecycle['direct_boltz_process_call_count']}",
        f"R46_R3_SELECTED_BOLTZ_LOOPED_PROCESS_CALL_COUNT={selected_boltz_lifecycle['looped_boltz_process_call_count']}",
        f"BOLTZ_RESIDENT_CANDIDATE_COUNT={len(resident_candidates)}",
        f"EXACT_RESIDENT_BOLTZ_RUNTIME={exact_resident_boltz['path'] if exact_resident_boltz else ''}",
        f"EXACT_RESIDENT_BOLTZ_RUNTIME_SHA256={exact_resident_boltz['source_sha256'] if exact_resident_boltz else ''}",
        f"BOLTZ_RESIDENT_RUNTIME_READY={'true' if boltz_resident_ready else 'false'}",
        f"BOLTZ_THIN_ARTIFACT_ADAPTER_REQUIRED={'true' if boltz_thin_artifact_adapter_required else 'false'}",
        "DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY=true",
        f"CURRENT_RUN_ARTIFACT_CONTRACTS_READY={'true' if ready else 'false'}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        f"CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT={AUTH_CONTRACT if ready else ''}",
        f"CURRENT_RUN_ARTIFACT_FINGERPRINT={fingerprint or ''}",
        f"CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256={authority_sha or ''}",
        f"CURRENT_RUN_ARTIFACT_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "CURRENT_RUN_ARTIFACTS_BOUND=false",
        "PRODUCER_RUNTIME_OUTPUTS_BOUND=false",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        f"CACHE_MODIFIED={'true' if authority_created else 'false'}",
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
    "######## ESMFOLD HELPER RESOLUTION ########\n"
    + json.dumps(esmfold_helper, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ HELPER RESOLUTION ########\n"
    + json.dumps(boltz_helper, indent=2, sort_keys=True, default=str)
    + "\n\n######## R41 SPLIT BRIDGE/CLIENT CONTRACT ########\n"
    + json.dumps(split_contract, indent=2, sort_keys=True, default=str)
    + "\n\n######## R46_R3 SELECTED BOLTZ LIFECYCLE ########\n"
    + json.dumps(selected_boltz_lifecycle, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ RESIDENT CANDIDATES ########\n"
    + json.dumps(boltz_candidates[:100], indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R46_R4 FAILURE ====="
  tail -900 "$LOG"
  fail "$rc" "R41_SPLIT_RUNTIME_HELPER_SCHEMA_BOLTZ_LIFECYCLE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R46_R3_VALIDATED|ESMFOLD_REQUIRED_KEYS|ESMFOLD_SERIOUS_UNRESOLVED_HELPER_COUNT|ESMFOLD_SCHEMA_READY|BOLTZ_REQUIRED_KEYS|BOLTZ_SERIOUS_UNRESOLVED_HELPER_COUNT|BOLTZ_SCHEMA_READY|R41_SPLIT_RUNTIME_CONTRACT_READY|R41_BRIDGE_SUBPROCESS_CALL_COUNT|R41_BRIDGE_DIRECT_INFER_CALL_COUNT|R41_BRIDGE_PREDICT_RECORDS_CALL_COUNT|R41_CLIENT_LIFECYCLE_CLASS_COUNT|R41_CLIENT_PROCESS_CALL_COUNT|ESMFOLD_THIN_ADAPTER_REQUIRED|R46_R3_SELECTED_BOLTZ_RUNTIME_MODE|R46_R3_SELECTED_BOLTZ_PROCESS_CALL_COUNT|R46_R3_SELECTED_BOLTZ_LOOPED_PROCESS_CALL_COUNT|BOLTZ_RESIDENT_CANDIDATE_COUNT|EXACT_RESIDENT_BOLTZ_RUNTIME|EXACT_RESIDENT_BOLTZ_RUNTIME_SHA256|BOLTZ_RESIDENT_RUNTIME_READY|BOLTZ_THIN_ARTIFACT_ADAPTER_REQUIRED|DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY|CURRENT_RUN_ARTIFACT_CONTRACTS_READY|BLOCKERS|CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT|CURRENT_RUN_ARTIFACT_FINGERPRINT|CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256|CURRENT_RUN_ARTIFACT_AUTHORITY|CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED|CURRENT_RUN_ARTIFACTS_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
