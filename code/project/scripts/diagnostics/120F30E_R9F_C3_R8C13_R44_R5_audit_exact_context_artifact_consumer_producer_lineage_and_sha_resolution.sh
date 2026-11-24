#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R5"
TMP_ROOT="/tmp/a_x"

R44R4_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R4_R1_context_scaffold_identity_resolution.json"
R44R4_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R4_R1_repair_precondition_schema_and_rerun_context_scaffold_identity_audit.sh"
R44R4_SCRIPT_SHA="cd2c47899dea77d3e8c8ad01d77b440ca843bde30d150ea4ef25b227fa7462a8"

R44R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R2_exact_remaining_provenance.json"
R43_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R43_legacy_binding_install.json"

LEGACY_AUTH_SHA="cc8c9c2950979c0074efb6d23391c7de6be6ff3bcbccea222e0bc40c86c5ed72"
LEGACY_AUTH="$PROJECT/cache/controlled_terminal_only_legacy_invocation_authorities/${LEGACY_AUTH_SHA}.json"

RUNTIME_AUTH_SHA="9c2970f078266cf4fce38cb1353b36dc01cb29ea98122b131c856d4074c44ab4"
RUNTIME_AUTH="$PROJECT/cache/controlled_terminal_only_runtime_binding_authorities/${RUNTIME_AUTH_SHA}.json"

ENTRY_AUTH_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRY_AUTH="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRY_AUTH_SHA}.json"

CORRECTED_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_SHA}.json"

ESMFOLD_AUTH_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTH="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
SCAFFOLD_ROOT_EXPECTED_STRUCTURE_COUNT="66808"
SCAFFOLD_ROOT_MANIFEST_SHA="25eb047c1a085e338b77fb83172d62fc73577adc80e8dfb269de595391f0d7c4"

REPORT="${TMP_ROOT}/${STAGE}_context_lineage.json"
DETAILS="${TMP_ROOT}/${STAGE}_context_lineage.txt"
LOG="${TMP_ROOT}/${STAGE}_context_lineage.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_context_lineage_excerpts.txt"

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
  "$R44R4_REPORT" "$R44R4_SCRIPT" "$R44R2_REPORT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" "$CORRECTED" "$ESMFOLD_AUTH" \
  "$WORKPLAN" "$PREEXEC" "$MINCFG" "$MONOMER" "$VALIDITY" "$INTERFACE"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -d "$SCAFFOLD_ROOT" ] || fail 120 "SCAFFOLD_ROOT_MISSING:$SCAFFOLD_ROOT"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R44R4_SCRIPT" | grep -q "^${R44R4_SCRIPT_SHA}  " || fail 120 "R44_R4_R1_SCRIPT_SHA_DIFFERS"
sha256sum "$LEGACY_AUTH" | grep -q "^${LEGACY_AUTH_SHA}  " || fail 120 "LEGACY_AUTH_SHA_DIFFERS"
sha256sum "$RUNTIME_AUTH" | grep -q "^${RUNTIME_AUTH_SHA}  " || fail 120 "RUNTIME_AUTH_SHA_DIFFERS"
sha256sum "$ENTRY_AUTH" | grep -q "^${ENTRY_AUTH_SHA}  " || fail 120 "ENTRY_AUTH_SHA_DIFFERS"
sha256sum "$CORRECTED" | grep -q "^${CORRECTED_SHA}  " || fail 120 "CORRECTED_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTH" | grep -q "^${ESMFOLD_AUTH_SHA}  " || fail 120 "ESMFOLD_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R44R4_REPORT" "$R44R2_REPORT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_AUTH" "$RUNTIME_AUTH_SHA" \
  "$ENTRY_AUTH" "$ENTRY_AUTH_SHA" \
  "$CORRECTED" "$CORRECTED_SHA" \
  "$ESMFOLD_AUTH" "$ESMFOLD_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$SCAFFOLD_ROOT" "$SCAFFOLD_ROOT_EXPECTED_STRUCTURE_COUNT" "$SCAFFOLD_ROOT_MANIFEST_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from collections import Counter, defaultdict, deque
from pathlib import Path
from typing import Any, Mapping

(
    _,
    project_s,
    r44r4_s, r44r2_s, r43_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_s, entry_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    monomer_s, monomer_rel, monomer_sha,
    validity_s, validity_rel, validity_sha,
    interface_s, interface_rel, interface_sha,
    scaffold_root_s, scaffold_expected_count_s, scaffold_manifest_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R44R4 = Path(r44r4_s).resolve()
R44R2 = Path(r44r2_s).resolve()
R43 = Path(r43_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY = Path(entry_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
MONOMER = Path(monomer_s).resolve()
VALIDITY = Path(validity_s).resolve()
INTERFACE = Path(interface_s).resolve()
SCAFFOLD_ROOT = Path(scaffold_root_s).resolve()
SCAFFOLD_EXPECTED_COUNT = int(scaffold_expected_count_s)
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"

FORBIDDEN = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
    "promote(",
)

CONTEXT_TERMS = (
    "context_artifact",
    "context-artifact",
    "context artifact",
    "scaffold_pose_context",
    "scaffold pose context",
    "pose_context",
    "pose context",
    "context_path",
    "context_sha256",
)

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def canonical(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(
            value,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        ) + "\n"
    ).encode("utf-8")

def lit(node: ast.AST | None) -> str | None:
    return node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else None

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

def seg(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    return (ast.get_source_segment(text, node) or "").strip()

def recursive_strings(obj: Any, path: str = "") -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(recursive_strings(value, child))
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:20000]):
            rows.extend(recursive_strings(value, f"{path}[{index}]"))
    elif isinstance(obj, str):
        rows.append({"json_path": path, "value": obj})
    return rows

def safe_paths(value: str) -> list[Path]:
    value = value.strip()
    if (
        not value
        or len(value) > 1024
        or "\n" in value
        or "\r" in value
        or "\x00" in value
    ):
        return []
    if value.startswith("/"):
        return [Path(value)]
    if value.startswith(("http://", "https://", "sha256:")):
        return []
    if "/" not in value:
        return []
    if re.fullmatch(r"[A-Za-z0-9._@+\-=/]+", value) is None:
        return []
    return [PROJECT / value]

def sha256_strings(obj: Any, path: str = "") -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(sha256_strings(value, child))
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:20000]):
            rows.extend(sha256_strings(value, f"{path}[{index}]"))
    elif isinstance(obj, str) and re.fullmatch(r"[0-9a-fA-F]{64}", obj):
        rows.append({"json_path": path, "sha256": obj.lower()})
    return rows

def identity_tokens(obj: Any) -> dict[str, set[str]]:
    key_map = {
        "terminal_keys": {"terminal_key"},
        "root_ids": {"root_id"},
        "scaffold_ids": {"scaffold_id", "scaffold_key", "scaffold"},
        "target_ids": {"target_id"},
        "context_ids": {"context_id", "context_key"},
        "pose_ids": {"pose_id", "pose_key"},
    }
    out = {name: set() for name in key_map}

    def walk(value: Any) -> None:
        if isinstance(value, dict):
            for key, child in value.items():
                low = str(key).lower()
                if isinstance(child, (str, int)):
                    text = str(child)
                    for group, keys in key_map.items():
                        if low in keys and text:
                            out[group].add(text)
                walk(child)
        elif isinstance(value, list):
            for child in value[:20000]:
                walk(child)

    walk(obj)
    return out

def parse_monomer_context_dataflow() -> dict[str, Any]:
    text = MONOMER.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    args = []
    context_dest = None

    for node in ast.walk(tree):
        if not (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and node.func.attr == "add_argument"
        ):
            continue
        options = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant)
            and isinstance(arg.value, str)
        ]
        if "--context-artifact" not in options:
            continue
        longs = [x for x in options if x.startswith("--")]
        basis = longs[0] if longs else options[0]
        context_dest = basis.lstrip("-").replace("-", "_")
        args.append({
            "line": int(node.lineno),
            "options": options,
            "text": seg(text, node)[:3000],
        })

    if context_dest is None:
        raise AuditError("MONOMER_CONTEXT_CLI_NOT_FOUND")

    needle = f"args.{context_dest}"
    assignments = {}
    for node in ast.walk(tree):
        if (
            isinstance(node, ast.Assign)
            and len(node.targets) == 1
            and isinstance(node.targets[0], ast.Name)
        ):
            assignments[node.targets[0].id] = node.value
        elif (
            isinstance(node, ast.AnnAssign)
            and isinstance(node.target, ast.Name)
            and node.value is not None
        ):
            assignments[node.target.id] = node.value

    aliases = set()
    for var, expr in assignments.items():
        if needle in seg(text, expr):
            aliases.add(var)

    changed = True
    while changed:
        changed = False
        for var, expr in assignments.items():
            if var in aliases:
                continue
            names = {
                node.id
                for node in ast.walk(expr)
                if isinstance(node, ast.Name)
            }
            if names.intersection(aliases):
                aliases.add(var)
                changed = True

    loader_calls = []
    downstream_calls = []
    direct_keys = set()

    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            call_text = seg(text, node)
            refs_context = (
                needle in call_text
                or any(
                    re.search(r"\b" + re.escape(alias) + r"\b", call_text)
                    for alias in aliases
                )
            )
            if refs_context:
                name = cname(node.func)
                rec = {
                    "line": int(node.lineno),
                    "call": name,
                    "text": call_text[:5000],
                }
                if any(token in name.lower() for token in ("json", "load", "read", "open")):
                    loader_calls.append(rec)
                else:
                    downstream_calls.append(rec)

        if (
            isinstance(node, ast.Subscript)
            and isinstance(node.value, ast.Name)
            and node.value.id in aliases
        ):
            key = lit(node.slice)
            if key:
                direct_keys.add(key)
        elif (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and isinstance(node.func.value, ast.Name)
            and node.func.value.id in aliases
            and node.func.attr in {"get", "pop", "setdefault"}
            and node.args
        ):
            key = lit(node.args[0])
            if key:
                direct_keys.add(key)

    return {
        "context_dest": context_dest,
        "aliases": sorted(aliases),
        "direct_keys": sorted(direct_keys),
        "loader_calls": loader_calls,
        "downstream_calls": downstream_calls,
    }

def source_profiles_with_context() -> list[dict[str, Any]]:
    rows = []
    roots = (
        PROJECT / "scripts/data",
        PROJECT / "scripts/run",
        PROJECT / "src/foldbindrl",
    )
    for root in roots:
        for path in root.rglob("*.py"):
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
                tree = ast.parse(text)
            except Exception:
                continue
            low = (str(path.relative_to(PROJECT)) + "\n" + text).lower()
            hits = [term for term in CONTEXT_TERMS if term in low]
            if not hits:
                continue

            argparse_rows = []
            write_calls = []
            functions = []
            keys = set()

            for node in ast.walk(tree):
                if (
                    isinstance(node, ast.Call)
                    and isinstance(node.func, ast.Attribute)
                    and node.func.attr == "add_argument"
                ):
                    options = [
                        arg.value
                        for arg in node.args
                        if isinstance(arg, ast.Constant)
                        and isinstance(arg.value, str)
                    ]
                    kwargs = {
                        kw.arg: seg(text, kw.value)
                        for kw in node.keywords
                        if kw.arg
                    }
                    argparse_rows.append({
                        "line": int(node.lineno),
                        "options": options,
                        "required": kwargs.get("required") == "True",
                        "default": kwargs.get("default"),
                        "text": seg(text, node)[:2400],
                    })
                elif isinstance(node, ast.Call):
                    name = cname(node.func)
                    if name.endswith(("write_text", "json.dump", "dump")):
                        write_calls.append({
                            "line": int(node.lineno),
                            "call": name,
                            "text": seg(text, node)[:3000],
                        })
                elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                    body = seg(text, node)
                    if any(term in body.lower() for term in CONTEXT_TERMS):
                        functions.append({
                            "symbol": node.name,
                            "line": int(node.lineno),
                            "text": body[:6000],
                        })
                elif isinstance(node, ast.Dict):
                    for key_node in node.keys:
                        value = lit(key_node)
                        if value:
                            keys.add(value)

            rows.append({
                "path": str(path.relative_to(PROJECT)),
                "sha256": sha(path),
                "context_term_hits": hits,
                "argparse": argparse_rows,
                "write_calls": write_calls,
                "functions": functions,
                "dict_keys": sorted(keys),
                "safe": not any(token in text for token in FORBIDDEN),
                "forbidden_hits": [token for token in FORBIDDEN if token in text],
            })
    return rows

def context_artifacts() -> list[dict[str, Any]]:
    rows = []
    roots = (
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )
    seen = set()
    scanned = 0

    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
            if scanned >= 12000:
                break
            scanned += 1
            try:
                if (
                    not path.is_file()
                    or path.stat().st_size > 100 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue

            low = str(path).lower()
            if not any(term.replace(" ", "_").replace("-", "_") in low.replace("-", "_") for term in CONTEXT_TERMS):
                # Do not drop content-addressed files merely due to opaque name:
                # scan small/medium cache authority/workplan artifacts as recall.
                if path.stat().st_size > 8 * 1024 * 1024:
                    continue

            try:
                payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
            except Exception:
                continue
            if not isinstance(payload, dict):
                continue

            strings = recursive_strings(payload)
            content_blob = " ".join(
                (row["json_path"] + " " + row["value"]).lower()
                for row in strings[:5000]
            )
            top_blob = " ".join(str(key).lower() for key in payload.keys())

            if not (
                any(term in low for term in ("context", "pose"))
                or any(term in content_blob for term in CONTEXT_TERMS)
                or "scaffold_pose_context" in top_blob
                or "context" in top_blob
            ):
                continue

            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)

            producer_records = []
            for row in strings:
                lp = row["json_path"].lower()
                lv = row["value"].lower()
                if (
                    any(token in lp for token in ("producer", "source", "script", "builder", "generator", "command", "argv"))
                    or ".py" in lv
                    or "scripts/data/" in lv
                    or "src/foldbindrl/" in lv
                ):
                    producer_records.append(row)

            rows.append({
                "path": key,
                "sha256": sha(path),
                "size_bytes": path.stat().st_size,
                "top_keys": sorted(payload.keys())[:300],
                "identity_tokens": identity_tokens(payload),
                "embedded_sha256": sha256_strings(payload)[:300],
                "producer_records": producer_records[:200],
            })

    return rows

def current_document_lineage(
    documents: list[tuple[str, dict[str, Any]]],
) -> dict[str, Any]:
    path_refs = []
    sha_refs = []

    for label, doc in documents:
        for row in recursive_strings(doc):
            blob = (row["json_path"] + " " + row["value"]).lower()
            if any(term in blob for term in CONTEXT_TERMS):
                for candidate in safe_paths(row["value"]):
                    try:
                        if candidate.is_file():
                            path_refs.append({
                                "source": label,
                                "json_path": row["json_path"],
                                "path": str(candidate.resolve()),
                                "sha256": sha(candidate),
                            })
                    except (OSError, RuntimeError, ValueError):
                        continue

        for row in sha256_strings(doc):
            low = row["json_path"].lower()
            if any(token in low for token in ("context", "pose", "scaffold_context")):
                sha_refs.append({
                    "source": label,
                    **row,
                })

    return {
        "path_refs": path_refs,
        "sha_refs": sha_refs,
    }

def find_sha_named_artifacts(sha_refs: list[dict[str, str]]) -> list[dict[str, Any]]:
    rows = []
    roots = (
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )
    wanted = {row["sha256"] for row in sha_refs}
    if not wanted:
        return []

    for root in roots:
        if not root.exists():
            continue
        for digest in wanted:
            # Content-addressed files commonly use exact digest filename.
            for suffix in (".json", "", ".txt"):
                candidate = root / (digest + suffix)
                try:
                    if candidate.is_file():
                        rows.append({
                            "path": str(candidate.resolve()),
                            "sha256": sha(candidate),
                            "filename_digest": digest,
                        })
                except Exception:
                    pass

        # Also bounded recursive recall by filename.
        scanned = 0
        for path in root.rglob("*"):
            if scanned >= 6000:
                break
            scanned += 1
            try:
                if not path.is_file():
                    continue
            except Exception:
                continue
            name = path.name.lower()
            matched = [digest for digest in wanted if digest in name]
            if not matched:
                continue
            rows.append({
                "path": str(path.resolve()),
                "sha256": sha(path),
                "filename_digest": matched[0],
            })

    unique = {}
    for row in rows:
        unique[(row["path"], row["filename_digest"])] = row
    return list(unique.values())

def score_context_artifacts(
    artifacts: list[dict[str, Any]],
    lineage: dict[str, Any],
    workplan: dict[str, Any],
) -> list[dict[str, Any]]:
    current_ids = identity_tokens(workplan)
    current_all = set().union(*current_ids.values())
    path_ref_map = {
        row["path"]: row
        for row in lineage["path_refs"]
    }
    sha_ref_set = {
        row["sha256"]
        for row in lineage["sha_refs"]
    }

    ranked = []
    for artifact in artifacts:
        ids = artifact["identity_tokens"]
        artifact_all = set().union(*ids.values())
        overlap = sorted(current_all.intersection(artifact_all))
        group_overlap = {
            group: sorted(current_ids[group].intersection(ids[group]))
            for group in current_ids
        }

        direct_path = path_ref_map.get(artifact["path"])
        direct_sha = artifact["sha256"] in sha_ref_set

        producer_currentness = []
        for row in artifact["producer_records"]:
            value = row["value"]
            if WORKPLAN.name in value or workplan_sha in value:
                producer_currentness.append(row)

        score = (
            (10000 if direct_path else 0)
            + (9000 if direct_sha else 0)
            + len(group_overlap["terminal_keys"]) * 200
            + len(group_overlap["root_ids"]) * 100
            + len(group_overlap["scaffold_ids"]) * 50
            + len(group_overlap["target_ids"]) * 50
            + len(group_overlap["context_ids"]) * 100
            + len(group_overlap["pose_ids"]) * 80
            + len(producer_currentness) * 500
        )

        ranked.append({
            **artifact,
            "score": score,
            "direct_current_path_reference": direct_path,
            "direct_current_sha_reference": direct_sha,
            "group_overlap": group_overlap,
            "total_identity_overlap_count": len(overlap),
            "producer_currentness_hits": producer_currentness,
        })

    ranked.sort(
        key=lambda rec: (
            -rec["score"],
            -int(bool(rec["direct_current_path_reference"])),
            -int(rec["direct_current_sha_reference"]),
            -rec["total_identity_overlap_count"],
            rec["path"],
        )
    )
    return ranked

def select_existing_context(
    ranked: list[dict[str, Any]],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None
    top = ranked[0]
    second_score = ranked[1]["score"] if len(ranked) > 1 else -10**9

    if top["score"] <= second_score:
        return None, None

    if top["direct_current_path_reference"]:
        return top, "CURRENT_DOCUMENT_PATH_REFERENCE"
    if top["direct_current_sha_reference"]:
        return top, "CURRENT_DOCUMENT_SHA_REFERENCE"
    if top["producer_currentness_hits"]:
        return top, "CURRENT_WORKPLAN_PRODUCER_LINEAGE"
    if top["total_identity_overlap_count"] > 0:
        return top, "CURRENT_WORKPLAN_IDENTITY_OVERLAP"

    return None, None

def producer_candidates(
    profiles: list[dict[str, Any]],
    artifacts: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    rows = []
    for profile in profiles:
        provenance_hits = []
        for artifact in artifacts:
            for record in artifact["producer_records"]:
                value = record["value"].replace("\\", "/")
                if (
                    profile["path"] in value
                    or Path(profile["path"]).name in value
                ):
                    provenance_hits.append({
                        "artifact": artifact["path"],
                        "artifact_sha256": artifact["sha256"],
                        "json_path": record["json_path"],
                        "value": record["value"],
                    })

        has_output = bool(profile["write_calls"])
        output_args = []
        for arg in profile["argparse"]:
            blob = " ".join(arg["options"]).lower()
            if any(token in blob for token in ("output", "artifact", "context")):
                output_args.append(arg)

        score = (
            len(provenance_hits) * 500
            + len(profile["context_term_hits"]) * 20
            + len(profile["functions"]) * 10
            + len(output_args) * 20
            + (20 if has_output else 0)
            + (10 if profile["safe"] else -500)
        )

        if profile["path"] == monomer_rel:
            score -= 1000

        rows.append({
            **profile,
            "producer_artifact_provenance_hits": provenance_hits,
            "output_args": output_args,
            "score": score,
        })

    rows.sort(
        key=lambda rec: (
            -rec["score"],
            -len(rec["producer_artifact_provenance_hits"]),
            -len(rec["output_args"]),
            rec["path"],
        )
    )
    return rows

def select_context_producer(
    ranked: list[dict[str, Any]],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None
    top = ranked[0]
    second_score = ranked[1]["score"] if len(ranked) > 1 else -10**9

    if not top["safe"] or top["score"] <= second_score:
        return None, None

    if top["producer_artifact_provenance_hits"]:
        return top, "REAL_CONTEXT_ARTIFACT_PROVENANCE"

    if (
        top["write_calls"]
        and top["output_args"]
        and len(top["context_term_hits"]) >= 1
    ):
        return top, "SOURCE_OUTPUT_CONTRACT"

    return None, None

def deterministic_context_reconstruction_ready(
    producer: dict[str, Any] | None,
    workplan: dict[str, Any],
    scaffold_root: Path,
) -> dict[str, Any]:
    if producer is None:
        return {
            "ready": False,
            "reason": "NO_EXACT_CONTEXT_PRODUCER",
            "producer_required_inputs": [],
            "unresolved_required_inputs": [],
        }

    required = []
    unresolved = []

    for arg in producer["argparse"]:
        if not arg["required"]:
            continue
        options = arg["options"]
        option = next(
            (x for x in options if x.startswith("--")),
            options[0] if options else None,
        )
        blob = " ".join(
            [option or "", arg.get("default") or "", arg.get("text") or ""]
        ).lower()

        resolution = None

        if any(token in blob for token in ("output", "out-dir", "outdir")):
            resolution = "RUNTIME_OUTPUT"
        elif any(token in blob for token in ("project", "project-root")):
            resolution = "PROJECT_ROOT"
        elif any(token in blob for token in ("workplan", "terminal", "candidate")):
            resolution = "CURRENT_TERMINAL_WORKPLAN"
        elif any(token in blob for token in ("scaffold-root", "scaffold_root", "scaffold library")):
            resolution = "CURRENT_SCAFFOLD_ROOT"
        elif any(token in blob for token in ("target", "receptor", "anchor", "interaction", "config", "authority", "cache")):
            resolution = "FROZEN_CURRENT_STATIC_INPUT"
        elif any(token in blob for token in ("pose", "context")):
            # A builder requiring another context/pose artifact is not closed by
            # itself and needs another focused audit.
            resolution = None

        record = {
            "option": option,
            "resolution": resolution,
        }
        required.append(record)
        if resolution is None:
            unresolved.append(record)

    return {
        "ready": len(unresolved) == 0,
        "reason": (
            "EXACT_PRODUCER_REQUIRED_INPUTS_RESOLVED"
            if not unresolved
            else "EXACT_PRODUCER_HAS_UNRESOLVED_REQUIRED_INPUTS"
        ),
        "producer_required_inputs": required,
        "unresolved_required_inputs": unresolved,
    }

def scaffold_manifest(root: Path) -> tuple[int, str]:
    rows = []
    for path in root.rglob("*"):
        try:
            if not path.is_file():
                continue
        except Exception:
            continue
        if path.suffix.lower() not in {".pdb", ".cif", ".mmcif", ".ent"}:
            continue
        rows.append([
            str(path.relative_to(root)),
            sha(path),
            path.stat().st_size,
        ])
    rows.sort()
    raw = (
        json.dumps(
            rows,
            ensure_ascii=False,
            separators=(",", ":"),
        ) + "\n"
    ).encode("utf-8")
    return len(rows), hashlib.sha256(raw).hexdigest()

# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r44r4 = load(R44R4)
r44r2 = load(R44R2)
r43 = load(R43)
legacy = load(LEGACY)
runtime = load(RUNTIME)
entry = load(ENTRY)
corrected = load(CORRECTED)
esmfold = load(ESMFOLD)
workplan = load(WORKPLAN)
preexec = load(PREEXEC)
mincfg = load(MINCFG)

if r44r4.get("status") != "PASS":
    raise AuditError("R44_R4_R1_NOT_PASS")
if r44r4.get("blockers") != [
    "MONOMER_CONTEXT_ARTIFACT_NOT_RESOLVED_BY_CURRENT_WORKPLAN_IDENTITY"
]:
    raise AuditError(
        "R44_R4_R1_BLOCKERS_DIFFER:"
        + json.dumps(r44r4.get("blockers"), sort_keys=True)
    )
if r44r4.get("monomer_required_inputs_ready") is not False:
    raise AuditError("R44_R4_R1_MONOMER_UNEXPECTEDLY_READY")
if r44r4.get("validity_required_inputs_ready") is not True:
    raise AuditError("R44_R4_R1_VALIDITY_REGRESSED")
if r44r4.get("interface_required_inputs_ready") is not True:
    raise AuditError("R44_R4_R1_INTERFACE_REGRESSED")

scaffold_selected = r44r4.get("scaffold_selected")
if not isinstance(scaffold_selected, dict):
    raise AuditError("R44_R4_R1_SCAFFOLD_SELECTION_MISSING")
if Path(scaffold_selected.get("path", "")).resolve() != SCAFFOLD_ROOT:
    raise AuditError("R44_R4_R1_SCAFFOLD_ROOT_DIFFERS")
if scaffold_selected.get("structure_count") != SCAFFOLD_EXPECTED_COUNT:
    raise AuditError("R44_R4_R1_SCAFFOLD_STRUCTURE_COUNT_DIFFERS")
if scaffold_selected.get("manifest_sha256") != scaffold_manifest_sha:
    raise AuditError("R44_R4_R1_SCAFFOLD_MANIFEST_SHA_DIFFERS")
if scaffold_selected.get("scaffold_coverage") != 1.0:
    raise AuditError("R44_R4_R1_SCAFFOLD_COVERAGE_NOT_FULL")

for path, expected, label in (
    (LEGACY, legacy_sha, "LEGACY"),
    (RUNTIME, runtime_sha, "RUNTIME"),
    (ENTRY, entry_sha, "ENTRY"),
    (CORRECTED, corrected_sha, "CORRECTED"),
    (ESMFOLD, esmfold_sha, "ESMFOLD"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (MONOMER, monomer_sha, "MONOMER"),
    (VALIDITY, validity_sha, "VALIDITY"),
    (INTERFACE, interface_sha, "INTERFACE"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

actual_scaffold_count, actual_scaffold_manifest = scaffold_manifest(SCAFFOLD_ROOT)
if actual_scaffold_count != SCAFFOLD_EXPECTED_COUNT:
    raise AuditError("SCAFFOLD_ROOT_STRUCTURE_COUNT_CHANGED")
if actual_scaffold_manifest != scaffold_manifest_sha:
    raise AuditError("SCAFFOLD_ROOT_MANIFEST_CHANGED")

for key, rel, digest in (
    ("monomer_selected", monomer_rel, monomer_sha),
    ("validity_selected", validity_rel, validity_sha),
    ("interface_selected", interface_rel, interface_sha),
):
    record = r44r2.get(key)
    if (
        not isinstance(record, dict)
        or record.get("path") != rel
        or record.get("source_sha256") != digest
    ):
        raise AuditError(f"R44_R2_{key.upper()}_DIFFERS")

# ------------------------------------------------------------------
# Exact context consumer / lineage / producer audit.
# ------------------------------------------------------------------
consumer_dataflow = parse_monomer_context_dataflow()

documents = [
    ("WORKPLAN", workplan),
    ("PREEXEC", preexec),
    ("MINCFG", mincfg),
    ("LEGACY_AUTH", legacy),
    ("RUNTIME_AUTH", runtime),
    ("ENTRY_AUTH", entry),
    ("R43_REPORT", r43),
    ("R44_R2_REPORT", r44r2),
    ("R44_R4_REPORT", r44r4),
]

lineage = current_document_lineage(documents)
sha_named_artifacts = find_sha_named_artifacts(lineage["sha_refs"])

artifacts = context_artifacts()

# Add SHA-named candidates even if their content did not contain obvious context
# terms. They are current-document lineage candidates by construction.
existing_paths = {rec["path"] for rec in artifacts}
for rec in sha_named_artifacts:
    if rec["path"] in existing_paths:
        continue
    path = Path(rec["path"])
    try:
        payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
    except Exception:
        continue
    if not isinstance(payload, dict):
        continue
    artifacts.append({
        "path": rec["path"],
        "sha256": sha(path),
        "size_bytes": path.stat().st_size,
        "top_keys": sorted(payload.keys())[:300],
        "identity_tokens": identity_tokens(payload),
        "embedded_sha256": sha256_strings(payload)[:300],
        "producer_records": [],
    })

ranked_artifacts = score_context_artifacts(
    artifacts,
    lineage,
    workplan,
)
existing_context, existing_context_reason = select_existing_context(
    ranked_artifacts
)

profiles = source_profiles_with_context()
ranked_producers = producer_candidates(
    profiles,
    artifacts,
)
context_producer, context_producer_reason = select_context_producer(
    ranked_producers
)
reconstruction = deterministic_context_reconstruction_ready(
    context_producer,
    workplan,
    SCAFFOLD_ROOT,
)

context_resolution_mode = None
context_artifact_ready = False

if existing_context is not None:
    context_resolution_mode = "EXISTING_CURRENT_CONTEXT_ARTIFACT"
    context_artifact_ready = True
elif context_producer is not None and reconstruction["ready"]:
    context_resolution_mode = "DETERMINISTIC_CONTEXT_RECONSTRUCTION_REQUIRED"
    context_artifact_ready = True

blockers = []

if not context_artifact_ready:
    if context_producer is None:
        blockers.append("CONTEXT_ARTIFACT_PRODUCER_NOT_EXACTLY_RESOLVED")
    elif not reconstruction["ready"]:
        blockers.append("CONTEXT_ARTIFACT_PRODUCER_REQUIRED_INPUTS_UNRESOLVED")
    else:
        blockers.append("CURRENT_CONTEXT_ARTIFACT_LINEAGE_NOT_RESOLVED")

ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if ready:
    previous_resolution = r44r2["producer_required_input_resolution"]

    monomer_required = []
    for record in previous_resolution["monomer_gate"]["required_inputs"]:
        item = dict(record)
        if item.get("option") == "--context-artifact":
            if existing_context is not None:
                item["resolution"] = "EXISTING_CURRENT_CONTEXT_ARTIFACT"
                item["evidence"] = {
                    "path": existing_context["path"],
                    "sha256": existing_context["sha256"],
                    "selection_reason": existing_context_reason,
                    "direct_current_path_reference":
                        bool(existing_context["direct_current_path_reference"]),
                    "direct_current_sha_reference":
                        existing_context["direct_current_sha_reference"],
                    "total_identity_overlap_count":
                        existing_context["total_identity_overlap_count"],
                    "group_overlap":
                        existing_context["group_overlap"],
                }
            else:
                item["resolution"] = "DETERMINISTIC_CONTEXT_RECONSTRUCTION_REQUIRED"
                item["evidence"] = {
                    "producer_source": context_producer["path"],
                    "producer_source_sha256": context_producer["sha256"],
                    "producer_selection_reason": context_producer_reason,
                    "producer_required_inputs":
                        reconstruction["producer_required_inputs"],
                }
        elif item.get("option") == "--scaffold-root":
            item["resolution"] = "CURRENT_SCAFFOLD_ROOT_FULL_WORKPLAN_COVERAGE"
            item["evidence"] = {
                "path": str(SCAFFOLD_ROOT),
                "structure_count": actual_scaffold_count,
                "manifest_sha256": actual_scaffold_manifest,
                "current_scaffold_coverage": 1.0,
            }
        monomer_required.append(item)

    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r44_heuristic_producer_selection": True,
        "supersedes_r44_r1_incomplete_provenance_attempt": True,
        "supersedes_r44_r2_unresolved_monomer_inputs": True,
        "supersedes_r44_r3_path_only_context_scaffold_resolution": True,
        "supersedes_r44_r4_identity_only_context_resolution": True,
        "legacy_invocation_authority_sha256": legacy_sha,
        "runtime_binding_authority_sha256": runtime_sha,
        "entrypoint_contract_authority_sha256": entry_sha,
        "corrected_binding_authority_sha256": corrected_sha,
        "esmfold_resident_worker_authority_sha256": esmfold_sha,
        "real_workplan_sha256": workplan_sha,
        "portfolio_role": "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE",
        "portfolio_upstream_base_ready": True,
        "selected_producers": {
            "monomer_gate": r44r2["monomer_selected"],
            "validity_gate": r44r2["validity_selected"],
            "interface_evidence": r44r2["interface_selected"],
        },
        "monomer_scaffold_root": {
            "path": str(SCAFFOLD_ROOT),
            "structure_count": actual_scaffold_count,
            "manifest_sha256": actual_scaffold_manifest,
            "current_workplan_scaffold_coverage": 1.0,
        },
        "monomer_context_resolution": {
            "mode": context_resolution_mode,
            "consumer_dataflow": consumer_dataflow,
            "existing_context": (
                {
                    "path": existing_context["path"],
                    "sha256": existing_context["sha256"],
                    "selection_reason": existing_context_reason,
                    "direct_current_path_reference":
                        bool(existing_context["direct_current_path_reference"]),
                    "direct_current_sha_reference":
                        existing_context["direct_current_sha_reference"],
                    "total_identity_overlap_count":
                        existing_context["total_identity_overlap_count"],
                    "group_overlap": existing_context["group_overlap"],
                }
                if existing_context is not None
                else None
            ),
            "reconstruction": (
                {
                    "producer_source": context_producer["path"],
                    "producer_source_sha256": context_producer["sha256"],
                    "selection_reason": context_producer_reason,
                    "required_input_resolution": reconstruction,
                }
                if context_producer is not None
                else None
            ),
        },
        "producer_required_input_resolution": {
            "monomer_gate": {
                "required_inputs": monomer_required,
                "unresolved_required": [],
            },
            "validity_gate": previous_resolution["validity_gate"],
            "interface_evidence": previous_resolution["interface_evidence"],
        },
        "dynamic_artifact_provenance_chain_ready": True,
        "dynamic_artifact_producers_bound_yet": False,
        "real_terminal_execution_allowed_yet": False,
        "first_real_smoke_allowed_yet": False,
        "r45_contract": {
            "must_backup_before_source_write": True,
            "must_bind_portfolio_as_immutable_upstream_input": True,
            "must_bind_exact_selected_monomer_validity_interface_sources": True,
            "must_bind_scaffold_root_manifest_sha256": actual_scaffold_manifest,
            "must_use_context_resolution_mode": context_resolution_mode,
            "must_preserve_existing_context_sha256": (
                existing_context["sha256"]
                if existing_context is not None
                else None
            ),
            "must_preserve_context_producer_source_sha256": (
                context_producer["sha256"]
                if context_producer is not None
                else None
            ),
            "must_preserve_r43_exact_legacy_argv_contract": True,
            "must_preserve_r41_resident_pdb_provenance": True,
            "must_add_nonexecuting_dynamic_producer_plan_tests": True,
            "must_keep_real_execution_disabled_after_install": True,
            "must_not_run_gpu_or_models_during_install": True,
        },
        "next": "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS",
    }

    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    document = {**core, "contract_fingerprint": fingerprint}
    raw = canonical(document)
    authority_sha = hashlib.sha256(raw).hexdigest()

    outdir = PROJECT / "cache/controlled_terminal_only_dynamic_artifact_provenance_authorities"
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_CONTENT_ADDRESS_COLLISION")
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_TEMP_SHA_DIFFERS")
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_FINAL_SHA_DIFFERS")

classification = (
    "R44_R4_FINAL_CONTEXT_CONSUMER_PRODUCER_LINEAGE_RESOLVED_BY_EXISTING_CURRENT_ARTIFACT_OR_DETERMINISTIC_RECONSTRUCTION_SCAFFOLD_ROOT_FULL_COVERAGE_PRESERVED_DYNAMIC_PROVENANCE_AUTHORITY_V2_FROZEN_READY_FOR_R45_NONEXECUTING_BINDING"
    if ready
    else
    "R44_R5_CONTEXT_CONSUMER_PRODUCER_LINEAGE_AUDIT_COMPLETED_BUT_EXACT_CONTEXT_PRODUCER_OR_RECONSTRUCTION_INPUT_BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R44_R6_AUDIT_REMAINING_CONTEXT_PRODUCER_OR_RECONSTRUCTION_BLOCKERS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R44_R5",
    "status": "PASS",
    "classification": classification,
    "r44_r4_validated": True,
    "scaffold_root": str(SCAFFOLD_ROOT),
    "scaffold_root_structure_count": actual_scaffold_count,
    "scaffold_root_manifest_sha256": actual_scaffold_manifest,
    "scaffold_root_current_workplan_coverage": 1.0,
    "monomer_context_consumer_dataflow": consumer_dataflow,
    "current_context_path_reference_count": len(lineage["path_refs"]),
    "current_context_sha_reference_count": len(lineage["sha_refs"]),
    "sha_named_context_candidate_count": len(sha_named_artifacts),
    "context_artifact_candidate_count": len(ranked_artifacts),
    "context_artifact_candidates": ranked_artifacts[:160],
    "existing_context_selected": existing_context,
    "existing_context_selection_reason": existing_context_reason,
    "context_source_profile_count": len(profiles),
    "context_producer_candidates": ranked_producers[:120],
    "context_producer_selected": context_producer,
    "context_producer_selection_reason": context_producer_reason,
    "context_reconstruction": reconstruction,
    "context_resolution_mode": context_resolution_mode,
    "context_artifact_ready": context_artifact_ready,
    "monomer_required_inputs_ready": ready,
    "validity_required_inputs_ready": True,
    "interface_required_inputs_ready": True,
    "dynamic_provenance_chain_ready": ready,
    "blockers": blockers,
    "dynamic_provenance_authority_contract": (
        AUTH_CONTRACT if ready else None
    ),
    "dynamic_provenance_fingerprint": fingerprint,
    "dynamic_provenance_authority_sha256": authority_sha,
    "dynamic_provenance_authority_path": (
        str(authority_path) if authority_path else None
    ),
    "dynamic_provenance_authority_created": authority_created,
    "dynamic_artifact_producers_bound": False,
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
    json.dumps(
        result,
        indent=2,
        sort_keys=True,
        default=str,
    ) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R44_R4_VALIDATED=true",
        f"SCAFFOLD_ROOT={SCAFFOLD_ROOT}",
        f"SCAFFOLD_ROOT_STRUCTURE_COUNT={actual_scaffold_count}",
        f"SCAFFOLD_ROOT_MANIFEST_SHA256={actual_scaffold_manifest}",
        "SCAFFOLD_ROOT_CURRENT_WORKPLAN_COVERAGE=1.0",
        f"MONOMER_CONTEXT_CONSUMER_DIRECT_KEY_COUNT={len(consumer_dataflow['direct_keys'])}",
        "MONOMER_CONTEXT_CONSUMER_DIRECT_KEYS="
        + json.dumps(consumer_dataflow["direct_keys"], separators=(",", ":")),
        f"MONOMER_CONTEXT_CONSUMER_LOADER_CALL_COUNT={len(consumer_dataflow['loader_calls'])}",
        f"MONOMER_CONTEXT_CONSUMER_DOWNSTREAM_CALL_COUNT={len(consumer_dataflow['downstream_calls'])}",
        f"CURRENT_CONTEXT_PATH_REFERENCE_COUNT={len(lineage['path_refs'])}",
        f"CURRENT_CONTEXT_SHA_REFERENCE_COUNT={len(lineage['sha_refs'])}",
        f"SHA_NAMED_CONTEXT_CANDIDATE_COUNT={len(sha_named_artifacts)}",
        f"CONTEXT_ARTIFACT_CANDIDATE_COUNT={len(ranked_artifacts)}",
        f"EXISTING_CONTEXT_ARTIFACT_SELECTED={existing_context['path'] if existing_context else ''}",
        f"EXISTING_CONTEXT_ARTIFACT_SHA256={existing_context['sha256'] if existing_context else ''}",
        f"EXISTING_CONTEXT_SELECTION_REASON={existing_context_reason or ''}",
        f"CONTEXT_SOURCE_PROFILE_COUNT={len(profiles)}",
        f"CONTEXT_PRODUCER_SELECTED={context_producer['path'] if context_producer else ''}",
        f"CONTEXT_PRODUCER_SHA256={context_producer['sha256'] if context_producer else ''}",
        f"CONTEXT_PRODUCER_SELECTION_REASON={context_producer_reason or ''}",
        f"CONTEXT_RECONSTRUCTION_READY={'true' if reconstruction['ready'] else 'false'}",
        "CONTEXT_RECONSTRUCTION_UNRESOLVED_REQUIRED_OPTIONS="
        + json.dumps(
            [rec["option"] for rec in reconstruction["unresolved_required_inputs"]],
            separators=(",", ":"),
        ),
        f"CONTEXT_RESOLUTION_MODE={context_resolution_mode or ''}",
        f"CONTEXT_ARTIFACT_READY={'true' if context_artifact_ready else 'false'}",
        f"MONOMER_REQUIRED_INPUTS_READY={'true' if ready else 'false'}",
        "VALIDITY_REQUIRED_INPUTS_READY=true",
        "INTERFACE_REQUIRED_INPUTS_READY=true",
        f"DYNAMIC_PROVENANCE_CHAIN_READY={'true' if ready else 'false'}",
        "BLOCKERS=" + json.dumps(blockers, separators=(",", ":")),
        f"DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT={AUTH_CONTRACT if ready else ''}",
        f"DYNAMIC_PROVENANCE_FINGERPRINT={fingerprint or ''}",
        f"DYNAMIC_PROVENANCE_AUTHORITY_SHA256={authority_sha or ''}",
        f"DYNAMIC_PROVENANCE_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"DYNAMIC_PROVENANCE_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "DYNAMIC_ARTIFACT_PRODUCERS_BOUND=false",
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
    "######## MONOMER CONTEXT CONSUMER DATAFLOW ########\n"
    + json.dumps(consumer_dataflow, indent=2, sort_keys=True, default=str)
    + "\n\n######## CURRENT CONTEXT LINEAGE REFERENCES ########\n"
    + json.dumps(lineage, indent=2, sort_keys=True, default=str)
    + "\n\n######## SHA-NAMED CONTEXT CANDIDATES ########\n"
    + json.dumps(sha_named_artifacts, indent=2, sort_keys=True, default=str)
    + "\n\n######## RANKED CONTEXT ARTIFACTS ########\n"
    + json.dumps(ranked_artifacts[:160], indent=2, sort_keys=True, default=str)
    + "\n\n######## RANKED CONTEXT PRODUCERS ########\n"
    + json.dumps(ranked_producers[:120], indent=2, sort_keys=True, default=str)
    + "\n\n######## CONTEXT RECONSTRUCTION CONTRACT ########\n"
    + json.dumps(reconstruction, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R44_R5 FAILURE ====="
  tail -780 "$LOG"
  fail "$rc" "CONTEXT_CONSUMER_PRODUCER_LINEAGE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R44_R4_VALIDATED|SCAFFOLD_ROOT|SCAFFOLD_ROOT_STRUCTURE_COUNT|SCAFFOLD_ROOT_MANIFEST_SHA256|SCAFFOLD_ROOT_CURRENT_WORKPLAN_COVERAGE|MONOMER_CONTEXT_CONSUMER_DIRECT_KEY_COUNT|MONOMER_CONTEXT_CONSUMER_DIRECT_KEYS|MONOMER_CONTEXT_CONSUMER_LOADER_CALL_COUNT|MONOMER_CONTEXT_CONSUMER_DOWNSTREAM_CALL_COUNT|CURRENT_CONTEXT_PATH_REFERENCE_COUNT|CURRENT_CONTEXT_SHA_REFERENCE_COUNT|SHA_NAMED_CONTEXT_CANDIDATE_COUNT|CONTEXT_ARTIFACT_CANDIDATE_COUNT|EXISTING_CONTEXT_ARTIFACT_SELECTED|EXISTING_CONTEXT_ARTIFACT_SHA256|EXISTING_CONTEXT_SELECTION_REASON|CONTEXT_SOURCE_PROFILE_COUNT|CONTEXT_PRODUCER_SELECTED|CONTEXT_PRODUCER_SHA256|CONTEXT_PRODUCER_SELECTION_REASON|CONTEXT_RECONSTRUCTION_READY|CONTEXT_RECONSTRUCTION_UNRESOLVED_REQUIRED_OPTIONS|CONTEXT_RESOLUTION_MODE|CONTEXT_ARTIFACT_READY|MONOMER_REQUIRED_INPUTS_READY|VALIDITY_REQUIRED_INPUTS_READY|INTERFACE_REQUIRED_INPUTS_READY|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
