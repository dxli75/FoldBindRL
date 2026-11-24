#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R2"
TMP_ROOT="/tmp/a_x"

R46R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_R1_exact_artifact_producer_lineage.json"
R46R1_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_R1_repair_consumer_dataflow_and_audit_exact_esmfold_boltz_producer_lineage.sh"
R46R1_SCRIPT_SHA="358403b035e05bb09e8246ce5c13b7b49dcf7bf9b58ef27ca1696e3debfbb08d"

R46_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_current_run_artifact_contracts.json"
R45_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R45_dynamic_binding_install.json"

DYNAMIC_AUTH_SHA="0f1144cf4bce0d8264c6901de3589ccfc30a8c08adc74e93239e7438a3c9fe47"
DYNAMIC_AUTH="$PROJECT/cache/controlled_terminal_only_dynamic_artifact_provenance_authorities/${DYNAMIC_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

ESMFOLD_BRIDGE_REL="src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
ESMFOLD_BRIDGE="$PROJECT/$ESMFOLD_BRIDGE_REL"
ESMFOLD_BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"

ESMFOLD_CLIENT_REL="src/foldbindrl/runtime/esmfold_resident_worker_client.py"
ESMFOLD_CLIENT="$PROJECT/$ESMFOLD_CLIENT_REL"
ESMFOLD_CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"

REPORT="${TMP_ROOT}/${STAGE}_historical_schema_resident_surfaces.json"
DETAILS="${TMP_ROOT}/${STAGE}_historical_schema_resident_surfaces.txt"
LOG="${TMP_ROOT}/${STAGE}_historical_schema_resident_surfaces.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_historical_schema_resident_surfaces_excerpts.txt"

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
  "$R46R1_REPORT" "$R46R1_SCRIPT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$WORKPLAN" "$MONOMER" "$INTERFACE" "$VALIDITY" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_CLIENT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R46R1_SCRIPT" | grep -q "^${R46R1_SCRIPT_SHA}  " || fail 120 "R46_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$ESMFOLD_BRIDGE" | grep -q "^${ESMFOLD_BRIDGE_SHA}  " || fail 120 "ESMFOLD_BRIDGE_SHA_DIFFERS"
sha256sum "$ESMFOLD_CLIENT" | grep -q "^${ESMFOLD_CLIENT_SHA}  " || fail 120 "ESMFOLD_CLIENT_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R46R1_REPORT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" "$WORKPLAN" "$WORKPLAN_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_BRIDGE_REL" "$ESMFOLD_BRIDGE_SHA" \
  "$ESMFOLD_CLIENT" "$ESMFOLD_CLIENT_REL" "$ESMFOLD_CLIENT_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import Counter
from pathlib import Path
from typing import Any

(
    _,
    project_s, r46r1_s, r46_s, r45_s,
    dynamic_auth_s, dynamic_auth_sha,
    workplan_s, workplan_sha,
    monomer_s, monomer_rel, monomer_sha,
    interface_s, interface_rel, interface_sha,
    validity_s, validity_rel, validity_sha,
    esmfold_bridge_s, esmfold_bridge_rel, esmfold_bridge_sha,
    esmfold_client_s, esmfold_client_rel, esmfold_client_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R46R1 = Path(r46r1_s).resolve()
R46 = Path(r46_s).resolve()
R45 = Path(r45_s).resolve()
DYNAMIC_AUTH = Path(dynamic_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
MONOMER = Path(monomer_s).resolve()
INTERFACE = Path(interface_s).resolve()
VALIDITY = Path(validity_s).resolve()
ESMFOLD_BRIDGE = Path(esmfold_bridge_s).resolve()
ESMFOLD_CLIENT = Path(esmfold_client_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-current-run-artifact-contract-authority-v1"

TEXT_SUFFIXES = {".sh", ".py", ".txt", ".md", ".log", ".json", ".yaml", ".yml"}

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

def recursive_strings(obj: Any, path: str = "") -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(recursive_strings(value, child))
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:30000]):
            rows.extend(recursive_strings(value, f"{path}[{index}]"))
    elif isinstance(obj, str):
        rows.append({"json_path": path, "value": obj})
    return rows

def schema_paths(obj: Any, path: str = "") -> set[str]:
    rows = set()
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.add(re.sub(r"\[\d+\]", "[]", child))
            rows.update(schema_paths(value, child))
    elif isinstance(obj, list):
        for value in obj[:200]:
            child = f"{path}[]" if path else "[]"
            rows.add(child)
            rows.update(schema_paths(value, child))
    return rows

def join_commands(text: str) -> list[str]:
    rows = []
    buf = ""
    for raw in text.splitlines():
        line = raw.rstrip()
        buf = (buf + " " + line.lstrip()).strip() if buf else line
        if buf.rstrip().endswith("\\"):
            buf = buf.rstrip()[:-1].rstrip()
            continue
        if buf.strip():
            rows.append(buf)
        buf = ""
    if buf.strip():
        rows.append(buf)
    return rows

def extract_option(command: str, option: str) -> str | None:
    m = re.search(
        re.escape(option) + r"\s+(?P<value>'[^']*'|\"[^\"]*\"|[^\s\\]+)",
        command,
    )
    return m.group("value").strip("'\"") if m else None

def resolve_raw(raw: str) -> Path | None:
    value = raw.strip().strip("'\"")
    for key, replacement in (
        ("${PROJECT}", str(PROJECT)),
        ("$PROJECT", str(PROJECT)),
        ("${PWD}", str(PROJECT)),
        ("$PWD", str(PROJECT)),
    ):
        value = value.replace(key, replacement)
    if not value or "$" in value or "`" in value or "$(" in value:
        return None
    candidate = Path(value) if value.startswith("/") else PROJECT / value
    try:
        return candidate.resolve()
    except (OSError, RuntimeError, ValueError):
        return None

def historical_invocations(consumer: Path, option: str) -> list[dict[str, Any]]:
    basename = consumer.name
    rows = []
    seen = set()
    scanned = 0
    for root in (PROJECT/"scripts", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x")):
        if not root.exists():
            continue
        for path in root.rglob("*"):
            if scanned >= 18000:
                break
            scanned += 1
            try:
                if (
                    not path.is_file()
                    or path.resolve() == consumer.resolve()
                    or path.stat().st_size > 10 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue
            if path.suffix.lower() not in TEXT_SUFFIXES:
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if basename not in text or option not in text:
                continue
            for command in join_commands(text):
                if basename not in command or option not in command:
                    continue
                raw = extract_option(command, option)
                if raw is None:
                    continue
                key = (str(path.resolve()), command, raw)
                if key in seen:
                    continue
                seen.add(key)
                resolved = resolve_raw(raw)
                rows.append({
                    "source_file": str(path.resolve()),
                    "raw_value": raw,
                    "resolved_path": str(resolved) if resolved else None,
                    "resolved_exists": bool(resolved and resolved.is_file()),
                    "command": command[:16000],
                })
    return rows

def artifacts_from_invocations(invocations: list[dict[str, Any]]) -> list[dict[str, Any]]:
    rows = []
    seen = set()
    for invocation in invocations:
        value = invocation.get("resolved_path")
        if not value:
            continue
        path = Path(value)
        try:
            if (
                not path.is_file()
                or path.suffix.lower() != ".json"
                or path.stat().st_size > 100 * 1024 * 1024
            ):
                continue
            payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
        except Exception:
            continue
        if not isinstance(payload, dict):
            continue
        key = str(path.resolve())
        if key in seen:
            continue
        seen.add(key)

        producers = []
        for record in recursive_strings(payload):
            lp = record["json_path"].lower()
            lv = record["value"].lower()
            if (
                any(token in lp for token in (
                    "producer", "script", "source", "builder", "runner",
                    "generator", "command", "argv"
                ))
                or ".py" in lv
                or "scripts/" in lv
                or "src/foldbindrl/" in lv
            ):
                producers.append(record)

        schema = sorted(schema_paths(payload))
        signature = hashlib.sha256(
            (json.dumps(schema, separators=(",", ":")) + "\n").encode("utf-8")
        ).hexdigest()

        rows.append({
            "path": key,
            "sha256": sha(path),
            "top_keys": sorted(payload.keys()),
            "schema_paths": schema,
            "schema_signature": signature,
            "producer_records": producers[:300],
        })
    return rows

def schema_consensus(artifacts: list[dict[str, Any]]) -> dict[str, Any]:
    if not artifacts:
        return {
            "ready": False,
            "artifact_count": 0,
            "signature_count": 0,
            "dominant_schema_signature": None,
            "dominant_schema_count": 0,
            "dominant_schema_fraction": 0.0,
            "exemplar_path": None,
            "exemplar_sha256": None,
            "dominant_top_keys": [],
            "dominant_schema_paths": [],
        }
    counts = Counter(rec["schema_signature"] for rec in artifacts)
    signature, count = counts.most_common(1)[0]
    members = [rec for rec in artifacts if rec["schema_signature"] == signature]
    exemplar = members[0]
    fraction = count / len(artifacts)
    return {
        "ready": bool(count >= 1 and (len(artifacts) == 1 or fraction >= 0.5)),
        "artifact_count": len(artifacts),
        "signature_count": len(counts),
        "dominant_schema_signature": signature,
        "dominant_schema_count": count,
        "dominant_schema_fraction": fraction,
        "exemplar_path": exemplar["path"],
        "exemplar_sha256": exemplar["sha256"],
        "dominant_top_keys": exemplar["top_keys"],
        "dominant_schema_paths": exemplar["schema_paths"],
    }

def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    low = text.lower()
    try:
        tree = ast.parse(text)
    except Exception:
        tree = ast.parse("")
    classes = []
    functions = []
    call_names = set()
    write_count = 0
    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            classes.append(node.name)
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            functions.append(node.name)
        elif isinstance(node, ast.Call):
            if isinstance(node.func, ast.Name):
                call_names.add(node.func.id)
            elif isinstance(node.func, ast.Attribute):
                call_names.add(node.func.attr)
            if isinstance(node.func, ast.Attribute) and node.func.attr in {"write_text", "dump"}:
                write_count += 1
    return {
        "path": str(path.relative_to(PROJECT)),
        "source_sha256": sha(path),
        "class_names": sorted(classes),
        "function_names": sorted(functions),
        "call_names": sorted(call_names),
        "write_site_count": write_count,
        "resident_markers": [
            token for token in
            ("resident", "worker", "run_scoped", "run-scoped", "jsonl", "health", "close")
            if token in low
        ],
        "boltz_markers": [
            token for token in ("boltz", "boltz2", "predict", "complex")
            if token in low
        ],
        "esmfold_markers": [
            token for token in ("esmfold", "predict_records", "resident")
            if token in low
        ],
        "forbidden_control_hits": [
            token for token in FORBIDDEN_CONTROL if token in low
        ],
        "text": text,
    }

def runtime_inventory(kind: str) -> list[dict[str, Any]]:
    rows = []
    for root in (
        PROJECT/"src/foldbindrl/runtime",
        PROJECT/"scripts/workers",
        PROJECT/"scripts/run",
        PROJECT/"scripts/data",
    ):
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                profile = source_profile(path)
            except Exception:
                continue
            if kind == "boltz" and not profile["boltz_markers"]:
                continue
            if kind == "esmfold" and not profile["esmfold_markers"]:
                continue
            rows.append(profile)
    return rows

def producer_hits(source: dict[str, Any], artifacts: list[dict[str, Any]]) -> list[dict[str, Any]]:
    rows = []
    basename = Path(source["path"]).name
    for artifact in artifacts:
        for record in artifact["producer_records"]:
            value = record["value"].replace("\\", "/")
            if source["path"] in value or basename in value:
                rows.append({
                    "artifact": artifact["path"],
                    "artifact_sha256": artifact["sha256"],
                    "json_path": record["json_path"],
                    "value": record["value"],
                })
    return rows

def rank_boltz_runtime(
    sources: list[dict[str, Any]],
    historical_artifacts: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    rows = []
    for source in sources:
        hits = producer_hits(source, historical_artifacts)
        resident_strength = len(set(source["resident_markers"]).intersection({
            "resident", "worker", "run_scoped", "run-scoped", "jsonl", "health", "close"
        }))
        score = (
            len(hits) * 1200
            + resident_strength * 120
            + len(source["boltz_markers"]) * 25
            + (20 if source["write_site_count"] else 0)
            - len(source["forbidden_control_hits"]) * 1000
        )
        rows.append({
            **{k: v for k, v in source.items() if k != "text"},
            "historical_artifact_producer_hits": hits,
            "resident_strength": resident_strength,
            "score": score,
        })
    rows.sort(key=lambda rec: (
        -rec["score"],
        -len(rec["historical_artifact_producer_hits"]),
        -rec["resident_strength"],
        rec["path"],
    ))
    return rows

def select_boltz_runtime(
    ranked: list[dict[str, Any]],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None
    top = ranked[0]
    second = ranked[1]["score"] if len(ranked) > 1 else -10**9
    if top["forbidden_control_hits"] or top["score"] <= second:
        return None, None
    if top["historical_artifact_producer_hits"] and top["resident_strength"] > 0:
        return top, "HISTORICAL_ARTIFACT_PROVENANCE_PLUS_RESIDENT_RUNTIME"
    if top["resident_strength"] >= 3:
        return top, "STRONG_RESIDENT_RUNTIME_SURFACE"
    return None, None

def esmfold_upstream_ready() -> dict[str, Any]:
    bridge = source_profile(ESMFOLD_BRIDGE)
    client = source_profile(ESMFOLD_CLIENT)
    bridge_ok = (
        bridge["source_sha256"] == esmfold_bridge_sha
        and bool(bridge["esmfold_markers"])
        and not bridge["forbidden_control_hits"]
    )
    client_ok = (
        client["source_sha256"] == esmfold_client_sha
        and bool(client["resident_markers"])
        and not client["forbidden_control_hits"]
    )
    return {
        "ready": bridge_ok and client_ok,
        "bridge": {k: v for k, v in bridge.items() if k != "text"},
        "client": {k: v for k, v in client.items() if k != "text"},
    }

# Preconditions.
r46r1 = load(R46R1)
r46 = load(R46)
r45 = load(R45)
dynamic_auth = load(DYNAMIC_AUTH)

if r46r1.get("status") != "PASS":
    raise AuditError("R46_R1_NOT_PASS")
if r46r1.get("blockers") != [
    "ESMFOLD_RUN_ARTIFACT_CONSUMER_SCHEMA_NOT_RESOLVED",
    "CURRENT_RUN_BOLTZ_ARTIFACT_PRODUCER_NOT_EXACTLY_RESOLVED",
]:
    raise AuditError("R46_R1_BLOCKERS_DIFFER:" + json.dumps(r46r1.get("blockers"), sort_keys=True))
if r46r1.get("dynamic_producer_output_contracts_ready") is not True:
    raise AuditError("R46_R1_DYNAMIC_PRODUCER_OUTPUTS_REGRESSED")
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
    (DYNAMIC_AUTH, dynamic_auth_sha, "DYNAMIC_AUTH"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (MONOMER, monomer_sha, "MONOMER"),
    (INTERFACE, interface_sha, "INTERFACE"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (ESMFOLD_BRIDGE, esmfold_bridge_sha, "ESMFOLD_BRIDGE"),
    (ESMFOLD_CLIENT, esmfold_client_sha, "ESMFOLD_CLIENT"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if dynamic_auth.get("dynamic_artifact_provenance_chain_ready") is not True:
    raise AuditError("DYNAMIC_AUTH_NOT_READY")

# Recover exact legacy/current artifact schemas from real historical consumer invocations.
esmfold_invocations = historical_invocations(MONOMER, "--esmfold-run-artifact")
boltz_invocations = historical_invocations(INTERFACE, "--boltz-run-artifact")

esmfold_artifacts = artifacts_from_invocations(esmfold_invocations)
boltz_artifacts = artifacts_from_invocations(boltz_invocations)

esmfold_schema = schema_consensus(esmfold_artifacts)
boltz_schema = schema_consensus(boltz_artifacts)

esmfold_upstream = esmfold_upstream_ready()

boltz_sources = runtime_inventory("boltz")
boltz_ranked = rank_boltz_runtime(boltz_sources, boltz_artifacts)
boltz_resident, boltz_reason = select_boltz_runtime(boltz_ranked)

esmfold_thin_adapter_required = bool(
    esmfold_schema["ready"] and esmfold_upstream["ready"]
)
boltz_thin_adapter_required = bool(
    boltz_schema["ready"] and boltz_resident is not None
)

blockers = []
if not esmfold_schema["ready"]:
    blockers.append("HISTORICAL_ESMFOLD_RUN_ARTIFACT_SCHEMA_NOT_EXACTLY_RECOVERED")
if not esmfold_upstream["ready"]:
    blockers.append("R41_RESIDENT_ESMFOLD_UPSTREAM_NOT_READY")
if not boltz_schema["ready"]:
    blockers.append("HISTORICAL_BOLTZ_RUN_ARTIFACT_SCHEMA_NOT_EXACTLY_RECOVERED")
if boltz_resident is None:
    blockers.append("RUN_SCOPED_RESIDENT_BOLTZ_RUNTIME_NOT_EXACTLY_RESOLVED")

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
        "dynamic_provenance_authority_sha256": dynamic_auth_sha,
        "real_workplan_sha256": workplan_sha,
        "esmfold_historical_schema": esmfold_schema,
        "esmfold_historical_artifact_examples": esmfold_artifacts[:20],
        "esmfold_current_runtime_upstream": esmfold_upstream,
        "esmfold_compatibility_mode":
            "THIN_ADAPTER_FROM_R41_RESIDENT_PDB_TO_EXACT_HISTORICAL_RUN_ARTIFACT_SCHEMA",
        "esmfold_thin_adapter_required": True,
        "boltz_historical_schema": boltz_schema,
        "boltz_historical_artifact_examples": boltz_artifacts[:20],
        "boltz_resident_runtime": boltz_resident,
        "boltz_resident_runtime_selection_reason": boltz_reason,
        "boltz_artifact_mode":
            "THIN_ARTIFACT_ADAPTER_FROM_CURRENT_RESIDENT_BOLTZ_OUTPUT_TO_EXACT_HISTORICAL_RUN_ARTIFACT_SCHEMA",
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
            "must_preserve_esmfold_schema_signature":
                esmfold_schema["dominant_schema_signature"],
            "must_build_esmfold_compatibility_from_r41_resident_artifacts_only": True,
            "must_not_rerun_esmfold_in_compatibility_adapter": True,
            "must_preserve_boltz_schema_signature":
                boltz_schema["dominant_schema_signature"],
            "must_bind_exact_run_scoped_resident_boltz_runtime_source_sha256":
                boltz_resident["source_sha256"],
            "must_not_fall_back_to_legacy_one_shot_boltz": True,
            "must_bind_dynamic_producer_output_paths_nonexecuting_first": True,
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
    "R46_R1_AST_ONLY_CONSUMER_SCHEMA_LIMIT_CONFIRMED_EXACT_HISTORICAL_"
    "ESMFOLD_AND_BOLTZ_RUN_ARTIFACT_SCHEMAS_RECOVERED_FROM_REAL_CONSUMER_"
    "INVOCATIONS_R41_RESIDENT_ESMFOLD_UPSTREAM_PRESERVED_RUN_SCOPED_"
    "RESIDENT_BOLTZ_RUNTIME_EXACTLY_RESOLVED_THIN_COMPATIBILITY_ARTIFACT_"
    "ADAPTERS_REQUIRED_CURRENT_RUN_ARTIFACT_AUTHORITY_FROZEN_READY_FOR_"
    "R47_NONEXECUTING_BINDING"
    if ready
    else
    "R46_R2_HISTORICAL_ARTIFACT_SCHEMA_AND_RESIDENT_RUNTIME_AUDIT_"
    "COMPLETED_BUT_ONE_OR_MORE_EXACT_CURRENT_RUN_RUNTIME_OR_SCHEMA_"
    "BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_BOLTZ_"
    "AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R46_R3_AUDIT_REMAINING_EXACT_CURRENT_RUN_"
    "RUNTIME_OR_ARTIFACT_SCHEMA_BLOCKERS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R46_R2",
    "status": "PASS",
    "classification": classification,
    "r46_r1_validated": True,
    "esmfold_historical_consumer_invocation_count": len(esmfold_invocations),
    "esmfold_resolved_historical_artifact_count": len(esmfold_artifacts),
    "esmfold_historical_schema": esmfold_schema,
    "esmfold_current_runtime_upstream": esmfold_upstream,
    "esmfold_thin_adapter_required": esmfold_thin_adapter_required,
    "boltz_historical_consumer_invocation_count": len(boltz_invocations),
    "boltz_resolved_historical_artifact_count": len(boltz_artifacts),
    "boltz_historical_schema": boltz_schema,
    "boltz_runtime_candidates": boltz_ranked[:120],
    "boltz_resident_runtime": boltz_resident,
    "boltz_resident_runtime_selection_reason": boltz_reason,
    "boltz_thin_artifact_adapter_required": boltz_thin_adapter_required,
    "dynamic_producer_output_contracts_ready":
        r46r1.get("dynamic_producer_output_contracts_ready") is True,
    "current_run_artifact_contracts_ready": ready,
    "blockers": blockers,
    "current_run_artifact_authority_contract":
        AUTH_CONTRACT if ready else None,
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
        "R46_R1_VALIDATED=true",
        f"ESMFOLD_HISTORICAL_CONSUMER_INVOCATION_COUNT={len(esmfold_invocations)}",
        f"ESMFOLD_RESOLVED_HISTORICAL_ARTIFACT_COUNT={len(esmfold_artifacts)}",
        f"ESMFOLD_HISTORICAL_SCHEMA_READY={'true' if esmfold_schema['ready'] else 'false'}",
        f"ESMFOLD_HISTORICAL_SCHEMA_SIGNATURE={esmfold_schema['dominant_schema_signature'] or ''}",
        f"ESMFOLD_HISTORICAL_SCHEMA_COUNT={esmfold_schema['dominant_schema_count']}",
        f"ESMFOLD_HISTORICAL_SCHEMA_FRACTION={esmfold_schema['dominant_schema_fraction']}",
        f"ESMFOLD_HISTORICAL_EXEMPLAR={esmfold_schema['exemplar_path'] or ''}",
        f"ESMFOLD_HISTORICAL_EXEMPLAR_SHA256={esmfold_schema['exemplar_sha256'] or ''}",
        f"R41_RESIDENT_ESMFOLD_UPSTREAM_READY={'true' if esmfold_upstream['ready'] else 'false'}",
        f"ESMFOLD_THIN_ADAPTER_REQUIRED={'true' if esmfold_thin_adapter_required else 'false'}",
        "ESMFOLD_COMPATIBILITY_MODE="
        + (
            "THIN_ADAPTER_FROM_R41_RESIDENT_PDB_TO_EXACT_HISTORICAL_RUN_ARTIFACT_SCHEMA"
            if esmfold_thin_adapter_required else ""
        ),
        f"BOLTZ_HISTORICAL_CONSUMER_INVOCATION_COUNT={len(boltz_invocations)}",
        f"BOLTZ_RESOLVED_HISTORICAL_ARTIFACT_COUNT={len(boltz_artifacts)}",
        f"BOLTZ_HISTORICAL_SCHEMA_READY={'true' if boltz_schema['ready'] else 'false'}",
        f"BOLTZ_HISTORICAL_SCHEMA_SIGNATURE={boltz_schema['dominant_schema_signature'] or ''}",
        f"BOLTZ_HISTORICAL_SCHEMA_COUNT={boltz_schema['dominant_schema_count']}",
        f"BOLTZ_HISTORICAL_SCHEMA_FRACTION={boltz_schema['dominant_schema_fraction']}",
        f"BOLTZ_HISTORICAL_EXEMPLAR={boltz_schema['exemplar_path'] or ''}",
        f"BOLTZ_HISTORICAL_EXEMPLAR_SHA256={boltz_schema['exemplar_sha256'] or ''}",
        f"BOLTZ_RESIDENT_RUNTIME={boltz_resident['path'] if boltz_resident else ''}",
        f"BOLTZ_RESIDENT_RUNTIME_SHA256={boltz_resident['source_sha256'] if boltz_resident else ''}",
        f"BOLTZ_RESIDENT_RUNTIME_SELECTION_REASON={boltz_reason or ''}",
        f"BOLTZ_THIN_ARTIFACT_ADAPTER_REQUIRED={'true' if boltz_thin_adapter_required else 'false'}",
        f"DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY={'true' if result['dynamic_producer_output_contracts_ready'] else 'false'}",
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
    "######## ESMFOLD HISTORICAL INVOCATIONS ########\n"
    + json.dumps(esmfold_invocations[:250], indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD HISTORICAL ARTIFACTS ########\n"
    + json.dumps(esmfold_artifacts[:100], indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD SCHEMA CONSENSUS ########\n"
    + json.dumps(esmfold_schema, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD CURRENT RUNTIME UPSTREAM ########\n"
    + json.dumps(esmfold_upstream, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ HISTORICAL INVOCATIONS ########\n"
    + json.dumps(boltz_invocations[:250], indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ HISTORICAL ARTIFACTS ########\n"
    + json.dumps(boltz_artifacts[:100], indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ SCHEMA CONSENSUS ########\n"
    + json.dumps(boltz_schema, indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ RESIDENT RUNTIME RANKING ########\n"
    + json.dumps(boltz_ranked[:120], indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R46_R2 FAILURE ====="
  tail -840 "$LOG"
  fail "$rc" "HISTORICAL_SCHEMA_RESIDENT_RUNTIME_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R46_R1_VALIDATED|ESMFOLD_HISTORICAL_CONSUMER_INVOCATION_COUNT|ESMFOLD_RESOLVED_HISTORICAL_ARTIFACT_COUNT|ESMFOLD_HISTORICAL_SCHEMA_READY|ESMFOLD_HISTORICAL_SCHEMA_SIGNATURE|ESMFOLD_HISTORICAL_SCHEMA_COUNT|ESMFOLD_HISTORICAL_SCHEMA_FRACTION|ESMFOLD_HISTORICAL_EXEMPLAR|ESMFOLD_HISTORICAL_EXEMPLAR_SHA256|R41_RESIDENT_ESMFOLD_UPSTREAM_READY|ESMFOLD_THIN_ADAPTER_REQUIRED|ESMFOLD_COMPATIBILITY_MODE|BOLTZ_HISTORICAL_CONSUMER_INVOCATION_COUNT|BOLTZ_RESOLVED_HISTORICAL_ARTIFACT_COUNT|BOLTZ_HISTORICAL_SCHEMA_READY|BOLTZ_HISTORICAL_SCHEMA_SIGNATURE|BOLTZ_HISTORICAL_SCHEMA_COUNT|BOLTZ_HISTORICAL_SCHEMA_FRACTION|BOLTZ_HISTORICAL_EXEMPLAR|BOLTZ_HISTORICAL_EXEMPLAR_SHA256|BOLTZ_RESIDENT_RUNTIME|BOLTZ_RESIDENT_RUNTIME_SHA256|BOLTZ_RESIDENT_RUNTIME_SELECTION_REASON|BOLTZ_THIN_ARTIFACT_ADAPTER_REQUIRED|DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY|CURRENT_RUN_ARTIFACT_CONTRACTS_READY|BLOCKERS|CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT|CURRENT_RUN_ARTIFACT_FINGERPRINT|CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256|CURRENT_RUN_ARTIFACT_AUTHORITY|CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED|CURRENT_RUN_ARTIFACTS_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
