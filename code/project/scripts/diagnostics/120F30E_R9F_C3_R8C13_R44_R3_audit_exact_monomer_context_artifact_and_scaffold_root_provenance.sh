#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R3"
TMP_ROOT="/tmp/a_x"

R44R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R2_exact_remaining_provenance.json"
R44R2_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R2_audit_exact_monomer_validity_interface_producers_and_required_inputs.sh"
R44R2_SCRIPT_SHA="6b1717a2f636bc5b575dddc774c572989626fe11a0b52b5e6041545e12ea927c"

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

R43_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R43_legacy_binding_install.json"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

REPORT="${TMP_ROOT}/${STAGE}_monomer_context_scaffold_provenance.json"
DETAILS="${TMP_ROOT}/${STAGE}_monomer_context_scaffold_provenance.txt"
LOG="${TMP_ROOT}/${STAGE}_monomer_context_scaffold_provenance.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_monomer_context_scaffold_provenance_excerpts.txt"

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
  "$R44R2_REPORT" "$R44R2_SCRIPT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" "$CORRECTED" "$ESMFOLD_AUTH" \
  "$WORKPLAN" "$PREEXEC" "$MINCFG" "$MONOMER" "$VALIDITY" "$INTERFACE"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R44R2_SCRIPT" | grep -q "^${R44R2_SCRIPT_SHA}  " || fail 120 "R44_R2_SCRIPT_SHA_DIFFERS"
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
  "$PROJECT" "$R44R2_REPORT" "$R43_REPORT" \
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
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import shlex
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Mapping

(
    _,
    project_s, r44r2_s, r43_s,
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
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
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
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"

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
        )
        + "\n"
    ).encode("utf-8")

def lit(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None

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

def parse_cli(path: Path) -> tuple[str, ast.Module, list[dict[str, Any]]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    rows = []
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
            if isinstance(arg, ast.Constant) and isinstance(arg.value, str)
        ]
        kwargs = {
            kw.arg: seg(text, kw.value)
            for kw in node.keywords
            if kw.arg
        }
        dest = None
        if options:
            longs = [x for x in options if x.startswith("--")]
            basis = longs[0] if longs else options[0]
            dest = basis.lstrip("-").replace("-", "_")
        rows.append({
            "line": int(node.lineno),
            "options": options,
            "dest": dest,
            "required": kwargs.get("required") == "True",
            "default": kwargs.get("default"),
            "text": seg(text, node)[:2200],
        })
    return text, tree, rows

def opt(arg: Mapping[str, Any]) -> str | None:
    options = arg.get("options") or []
    longs = [x for x in options if isinstance(x, str) and x.startswith("--")]
    return longs[0] if longs else (options[0] if options else None)

def recursive_strings(obj: Any, path: str = "") -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(recursive_strings(value, child))
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:5000]):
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
    if any(token in value for token in ("[{", "}]", "{\"", "\":", "=[{")):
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

def json_path_references(
    label: str,
    document: dict[str, Any],
    key_terms: tuple[str, ...],
) -> list[dict[str, Any]]:
    rows = []
    for rec in recursive_strings(document):
        blob = (rec["json_path"] + " " + rec["value"]).lower()
        if not any(term in blob for term in key_terms):
            continue
        for path in safe_paths(rec["value"]):
            try:
                if not path.exists():
                    continue
                rows.append({
                    "source": label,
                    "json_path": rec["json_path"],
                    "path": str(path.resolve()),
                    "is_file": path.is_file(),
                    "is_dir": path.is_dir(),
                    "sha256": (
                        sha(path)
                        if path.is_file()
                        and path.stat().st_size <= 100 * 1024 * 1024
                        else None
                    ),
                })
            except (OSError, RuntimeError, ValueError):
                continue
    return rows

def trace_option_use(
    text: str,
    tree: ast.Module,
    dest: str,
) -> dict[str, Any]:
    needle = f"args.{dest}"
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

    accessed_keys = set()
    excerpts = []
    for node in ast.walk(tree):
        node_text = seg(text, node)
        if needle in node_text or any(alias in node_text for alias in aliases):
            if isinstance(node, (ast.Assign, ast.AnnAssign, ast.Call, ast.If, ast.For)):
                if node_text:
                    excerpts.append({
                        "line": int(getattr(node, "lineno", 0)),
                        "text": node_text[:3000],
                    })
        if (
            isinstance(node, ast.Subscript)
            and isinstance(node.value, ast.Name)
            and node.value.id in aliases
        ):
            key = lit(node.slice)
            if key:
                accessed_keys.add(key)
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
                accessed_keys.add(key)

    unique_excerpts = []
    seen = set()
    for rec in sorted(excerpts, key=lambda x: x["line"]):
        key = (rec["line"], rec["text"])
        if key in seen:
            continue
        seen.add(key)
        unique_excerpts.append(rec)

    return {
        "dest": dest,
        "aliases": sorted(aliases),
        "accessed_keys": sorted(accessed_keys),
        "excerpts": unique_excerpts[:80],
    }

def join_continuations(text: str) -> list[str]:
    commands = []
    buf = ""
    for raw in text.splitlines():
        line = raw.rstrip()
        if buf:
            buf += " " + line.lstrip()
        else:
            buf = line
        if buf.rstrip().endswith("\\"):
            buf = buf.rstrip()[:-1].rstrip()
            continue
        if buf.strip():
            commands.append(buf)
        buf = ""
    if buf.strip():
        commands.append(buf)
    return commands

def historical_monomer_invocations() -> list[dict[str, Any]]:
    basename = MONOMER.name
    roots = (
        PROJECT / "scripts",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )
    rows = []
    scanned = 0
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*"):
            if scanned >= 9000:
                break
            scanned += 1
            try:
                if (
                    not path.is_file()
                    or path.resolve() == MONOMER
                    or path.stat().st_size > 8 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue
            if path.suffix.lower() not in {
                ".sh", ".py", ".txt", ".md", ".log"
            }:
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if basename not in text:
                continue
            for command in join_continuations(text):
                if basename not in command:
                    continue
                values = {}
                for option in ("--terminal-workplan", "--context-artifact", "--scaffold-root", "--esmfold-run-artifact", "--mkdssp", "--project-root"):
                    match = re.search(
                        re.escape(option)
                        + r"\s+(?P<value>'[^']*'|\"[^\"]*\"|[^\s]+)",
                        command,
                    )
                    if match:
                        values[option] = match.group("value").strip("'\"")
                current_workplan = False
                wp = values.get("--terminal-workplan")
                if wp:
                    current_workplan = (
                        wp == str(WORKPLAN)
                        or wp.endswith("/" + WORKPLAN.name)
                        or WORKPLAN.name in wp
                    )
                rows.append({
                    "source_file": str(path.resolve()),
                    "command": command[:12000],
                    "values": values,
                    "current_workplan_match": current_workplan,
                })
    return rows

def context_schema(path: Path) -> dict[str, Any] | None:
    try:
        if (
            not path.is_file()
            or path.suffix.lower() != ".json"
            or path.stat().st_size > 100 * 1024 * 1024
        ):
            return None
        payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
    except Exception:
        return None
    if not isinstance(payload, dict):
        return None
    return {
        "path": str(path.resolve()),
        "sha256": sha(path),
        "top_keys": sorted(payload.keys())[:300],
        "payload": payload,
    }

def context_candidates(
    expected_keys: set[str],
    direct_refs: list[dict[str, Any]],
    invocations: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    candidates: dict[str, dict[str, Any]] = {}

    def add(path: Path, source: str, score: int, evidence: Any) -> None:
        try:
            meta = context_schema(path)
        except (OSError, RuntimeError, ValueError):
            meta = None
        if meta is None:
            return
        key = meta["path"]
        rec = candidates.setdefault(
            key,
            {
                "path": key,
                "sha256": meta["sha256"],
                "top_keys": meta["top_keys"],
                "score": 0,
                "evidence": [],
            },
        )
        rec["score"] += score
        rec["evidence"].append({
            "source": source,
            "detail": evidence,
        })

    for ref in direct_refs:
        if ref["is_file"]:
            add(Path(ref["path"]), "CURRENT_FROZEN_DOCUMENT_REFERENCE", 1000, ref)

    for inv in invocations:
        raw = inv["values"].get("--context-artifact")
        if not raw:
            continue
        for path in safe_paths(raw):
            try:
                if not path.is_file():
                    continue
            except (OSError, RuntimeError, ValueError):
                continue
            add(
                path,
                "HISTORICAL_MONOMER_INVOCATION_CURRENT_WORKPLAN"
                if inv["current_workplan_match"]
                else "HISTORICAL_MONOMER_INVOCATION",
                800 if inv["current_workplan_match"] else 120,
                inv,
            )

    # Bounded schema scan is recall-only and cannot by itself override current
    # frozen/current-workplan evidence.
    roots = (
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )
    scanned = 0
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
            if scanned >= 5000:
                break
            scanned += 1
            low = str(path).lower()
            if "context" not in low and "pose" not in low and "scaffold" not in low:
                continue
            meta = context_schema(path)
            if meta is None:
                continue
            overlap = expected_keys.intersection(meta["top_keys"])
            if expected_keys and len(overlap) >= max(1, len(expected_keys) // 2):
                add(
                    path,
                    "SCHEMA_RECALL",
                    min(60, 10 * len(overlap)),
                    {"schema_overlap": sorted(overlap)},
                )

    rows = list(candidates.values())
    for rec in rows:
        overlap = sorted(expected_keys.intersection(rec["top_keys"]))
        rec["schema_overlap"] = overlap
        rec["schema_ready"] = (
            not expected_keys
            or expected_keys.issubset(set(rec["top_keys"]))
            or len(overlap) >= max(1, len(expected_keys) // 2)
        )
        if rec["schema_ready"]:
            rec["score"] += 40
    rows.sort(key=lambda x: (-x["score"], -len(x["schema_overlap"]), x["path"]))
    return rows

def select_context(rows: list[dict[str, Any]]) -> tuple[dict[str, Any] | None, str | None]:
    if not rows:
        return None, None
    top = rows[0]
    second = rows[1]["score"] if len(rows) > 1 else -10**9
    strong_current = any(
        ev["source"] in {
            "CURRENT_FROZEN_DOCUMENT_REFERENCE",
            "HISTORICAL_MONOMER_INVOCATION_CURRENT_WORKPLAN",
        }
        for ev in top["evidence"]
    )
    if top["schema_ready"] and top["score"] > second and strong_current:
        reason = (
            "CURRENT_FROZEN_DOCUMENT_REFERENCE"
            if any(ev["source"] == "CURRENT_FROZEN_DOCUMENT_REFERENCE" for ev in top["evidence"])
            else "CURRENT_WORKPLAN_HISTORICAL_INVOCATION"
        )
        return top, reason
    return None, None

def scaffold_manifest(root: Path) -> dict[str, Any] | None:
    try:
        if not root.is_dir():
            return None
    except (OSError, RuntimeError, ValueError):
        return None
    files = []
    for path in root.rglob("*"):
        try:
            if not path.is_file():
                continue
        except Exception:
            continue
        if path.suffix.lower() not in {".pdb", ".cif", ".mmcif", ".ent"}:
            continue
        rel = str(path.relative_to(root))
        files.append((rel, path.stat().st_size, sha(path)))
    files.sort()
    if not files:
        return None
    raw = (
        json.dumps(files, ensure_ascii=False, separators=(",", ":")) + "\n"
    ).encode("utf-8")
    return {
        "path": str(root.resolve()),
        "structure_count": len(files),
        "manifest_sha256": hashlib.sha256(raw).hexdigest(),
        "first_entries": [
            {"relative_path": rel, "size_bytes": size, "sha256": digest}
            for rel, size, digest in files[:20]
        ],
    }

def scaffold_candidates(
    direct_refs: list[dict[str, Any]],
    invocations: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    candidates: dict[str, dict[str, Any]] = {}

    def add(root: Path, source: str, score: int, detail: Any) -> None:
        meta = scaffold_manifest(root)
        if meta is None:
            return
        rec = candidates.setdefault(
            meta["path"],
            {
                **meta,
                "score": 0,
                "evidence": [],
            },
        )
        rec["score"] += score
        rec["evidence"].append({"source": source, "detail": detail})

    for ref in direct_refs:
        if ref["is_dir"]:
            add(Path(ref["path"]), "CURRENT_FROZEN_DOCUMENT_REFERENCE", 1000, ref)

    for inv in invocations:
        raw = inv["values"].get("--scaffold-root")
        if not raw:
            continue
        for path in safe_paths(raw):
            add(
                path,
                "HISTORICAL_MONOMER_INVOCATION_CURRENT_WORKPLAN"
                if inv["current_workplan_match"]
                else "HISTORICAL_MONOMER_INVOCATION",
                800 if inv["current_workplan_match"] else 120,
                inv,
            )

    # Discover only within the project's scaffold-library resource tree.
    resource_root = PROJECT / "resources/scaffold_library"
    if resource_root.exists():
        for root in resource_root.rglob("*"):
            try:
                if not root.is_dir():
                    continue
            except Exception:
                continue
            low = str(root).lower()
            if "scaffold" not in low and "cao" not in low:
                continue
            meta = scaffold_manifest(root)
            if meta is None:
                continue
            add(root, "PROJECT_SCAFFOLD_LIBRARY_DISCOVERY", 40, {
                "structure_count": meta["structure_count"],
            })

    rows = list(candidates.values())
    for rec in rows:
        low = rec["path"].lower()
        if "/resources/scaffold_library/" in low:
            rec["score"] += 30
        if "/cao_2021/" in low:
            rec["score"] += 30
        if low.endswith("/scaffolds"):
            rec["score"] += 20
    rows.sort(key=lambda x: (-x["score"], -x["structure_count"], x["path"]))
    return rows

def select_scaffold(rows: list[dict[str, Any]]) -> tuple[dict[str, Any] | None, str | None]:
    if not rows:
        return None, None
    top = rows[0]
    second = rows[1]["score"] if len(rows) > 1 else -10**9
    strong_current = any(
        ev["source"] in {
            "CURRENT_FROZEN_DOCUMENT_REFERENCE",
            "HISTORICAL_MONOMER_INVOCATION_CURRENT_WORKPLAN",
        }
        for ev in top["evidence"]
    )
    if top["score"] > second and top["structure_count"] > 0 and strong_current:
        reason = (
            "CURRENT_FROZEN_DOCUMENT_REFERENCE"
            if any(ev["source"] == "CURRENT_FROZEN_DOCUMENT_REFERENCE" for ev in top["evidence"])
            else "CURRENT_WORKPLAN_HISTORICAL_INVOCATION"
        )
        return top, reason
    return None, None

# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r44 = load(R44R2)
r43 = load(R43)
legacy = load(LEGACY)
runtime = load(RUNTIME)
entry = load(ENTRY)
corrected = load(CORRECTED)
esmfold = load(ESMFOLD)
workplan = load(WORKPLAN)
preexec = load(PREEXEC)
mincfg = load(MINCFG)

if r44.get("status") != "PASS":
    raise AuditError("R44_R2_NOT_PASS")
if r44.get("portfolio_role_mode") != "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE":
    raise AuditError("PORTFOLIO_ROLE_MODE_DIFFERS")
if r44.get("portfolio_upstream_base_ready") is not True:
    raise AuditError("PORTFOLIO_UPSTREAM_BASE_NOT_READY")
if r44.get("blockers") != ["MONOMER_GATE_REQUIRED_INPUTS_UNRESOLVED"]:
    raise AuditError(
        "R44_R2_BLOCKERS_DIFFER:" + json.dumps(r44.get("blockers"), sort_keys=True)
    )
if r44.get("dynamic_provenance_chain_ready") is not False:
    raise AuditError("R44_R2_UNEXPECTEDLY_READY")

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

monomer_selected = r44.get("monomer_selected")
validity_selected = r44.get("validity_selected")
interface_selected = r44.get("interface_selected")
if not isinstance(monomer_selected, dict) or monomer_selected.get("path") != monomer_rel or monomer_selected.get("source_sha256") != monomer_sha:
    raise AuditError("R44_R2_MONOMER_SELECTION_DIFFERS")
if not isinstance(validity_selected, dict) or validity_selected.get("path") != validity_rel or validity_selected.get("source_sha256") != validity_sha:
    raise AuditError("R44_R2_VALIDITY_SELECTION_DIFFERS")
if not isinstance(interface_selected, dict) or interface_selected.get("path") != interface_rel or interface_selected.get("source_sha256") != interface_sha:
    raise AuditError("R44_R2_INTERFACE_SELECTION_DIFFERS")

monomer_resolution = r44.get("producer_required_input_resolution", {}).get("monomer_gate")
if not isinstance(monomer_resolution, dict):
    raise AuditError("R44_R2_MONOMER_RESOLUTION_MISSING")
unresolved_options = [
    rec.get("option")
    for rec in monomer_resolution.get("unresolved_required", [])
]
if unresolved_options != ["--context-artifact", "--scaffold-root"]:
    raise AuditError(
        "R44_R2_MONOMER_UNRESOLVED_OPTIONS_DIFFER:"
        + json.dumps(unresolved_options)
    )

# ------------------------------------------------------------------
# Exact source use and current provenance discovery.
# ------------------------------------------------------------------
monomer_text, monomer_tree, monomer_cli = parse_cli(MONOMER)
context_arg = next(
    (arg for arg in monomer_cli if "--context-artifact" in arg["options"]),
    None,
)
scaffold_arg = next(
    (arg for arg in monomer_cli if "--scaffold-root" in arg["options"]),
    None,
)
if context_arg is None or scaffold_arg is None:
    raise AuditError("MONOMER_CONTEXT_OR_SCAFFOLD_CLI_MISSING")
if context_arg["required"] is not True or scaffold_arg["required"] is not True:
    raise AuditError("MONOMER_CONTEXT_OR_SCAFFOLD_NOT_REQUIRED")

context_use = trace_option_use(
    monomer_text,
    monomer_tree,
    context_arg["dest"],
)
scaffold_use = trace_option_use(
    monomer_text,
    monomer_tree,
    scaffold_arg["dest"],
)
context_expected_keys = set(context_use["accessed_keys"])

documents = [
    ("WORKPLAN", workplan),
    ("PREEXEC", preexec),
    ("MINCFG", mincfg),
    ("LEGACY_AUTH", legacy),
    ("RUNTIME_AUTH", runtime),
    ("ENTRY_AUTH", entry),
    ("R43_REPORT", r43),
    ("R44_R2_REPORT", r44),
]

context_direct_refs = []
scaffold_direct_refs = []
for label, document in documents:
    context_direct_refs.extend(
        json_path_references(
            label,
            document,
            ("context_artifact", "context-artifact", "context artifact"),
        )
    )
    scaffold_direct_refs.extend(
        json_path_references(
            label,
            document,
            ("scaffold_root", "scaffold-root", "scaffold root", "cao_2021"),
        )
    )

invocations = historical_monomer_invocations()
current_workplan_invocations = [
    rec for rec in invocations
    if rec["current_workplan_match"]
]

context_rows = context_candidates(
    context_expected_keys,
    context_direct_refs,
    invocations,
)
context_selected, context_reason = select_context(context_rows)

scaffold_rows = scaffold_candidates(
    scaffold_direct_refs,
    invocations,
)
scaffold_selected, scaffold_reason = select_scaffold(scaffold_rows)

blockers = []

if context_selected is None:
    blockers.append("MONOMER_CONTEXT_ARTIFACT_NOT_EXACTLY_RESOLVED")
if scaffold_selected is None:
    blockers.append("MONOMER_SCAFFOLD_ROOT_NOT_EXACTLY_RESOLVED")

monomer_required_inputs_ready = len(blockers) == 0

# Previous validity/interface resolution is already complete.
validity_unresolved = (
    r44.get("producer_required_input_resolution", {})
    .get("validity_gate", {})
    .get("unresolved_required", [])
)
interface_unresolved = (
    r44.get("producer_required_input_resolution", {})
    .get("interface_evidence", {})
    .get("unresolved_required", [])
)
if validity_unresolved:
    blockers.append("VALIDITY_REQUIRED_INPUTS_REGRESSED")
if interface_unresolved:
    blockers.append("INTERFACE_REQUIRED_INPUTS_REGRESSED")

dynamic_provenance_chain_ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if dynamic_provenance_chain_ready:
    previous_resolution = r44["producer_required_input_resolution"]
    updated_monomer_resolution = {
        "required_inputs": [],
        "unresolved_required": [],
    }
    for rec in previous_resolution["monomer_gate"]["required_inputs"]:
        item = dict(rec)
        if item.get("option") == "--context-artifact":
            item["resolution"] = "CURRENT_CONTEXT_ARTIFACT"
            item["evidence"] = {
                "path": context_selected["path"],
                "sha256": context_selected["sha256"],
                "selection_reason": context_reason,
                "schema_overlap": context_selected["schema_overlap"],
            }
        elif item.get("option") == "--scaffold-root":
            item["resolution"] = "CURRENT_SCAFFOLD_LIBRARY_ROOT"
            item["evidence"] = {
                "path": scaffold_selected["path"],
                "structure_count": scaffold_selected["structure_count"],
                "manifest_sha256": scaffold_selected["manifest_sha256"],
                "selection_reason": scaffold_reason,
            }
        updated_monomer_resolution["required_inputs"].append(item)

    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r44_heuristic_producer_selection": True,
        "supersedes_r44_r1_incomplete_provenance_attempt": True,
        "supersedes_r44_r2_unresolved_monomer_inputs": True,
        "legacy_invocation_authority_sha256": legacy_sha,
        "runtime_binding_authority_sha256": runtime_sha,
        "entrypoint_contract_authority_sha256": entry_sha,
        "corrected_binding_authority_sha256": corrected_sha,
        "esmfold_resident_worker_authority_sha256": esmfold_sha,
        "real_workplan_sha256": workplan_sha,
        "portfolio_role": "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE",
        "portfolio_upstream_base_ready": True,
        "selected_producers": {
            "monomer_gate": monomer_selected,
            "validity_gate": validity_selected,
            "interface_evidence": interface_selected,
        },
        "monomer_context_artifact": {
            "path": context_selected["path"],
            "sha256": context_selected["sha256"],
            "selection_reason": context_reason,
            "expected_keys": sorted(context_expected_keys),
            "schema_overlap": context_selected["schema_overlap"],
            "evidence": context_selected["evidence"],
        },
        "monomer_scaffold_root": {
            "path": scaffold_selected["path"],
            "structure_count": scaffold_selected["structure_count"],
            "manifest_sha256": scaffold_selected["manifest_sha256"],
            "selection_reason": scaffold_reason,
            "evidence": scaffold_selected["evidence"],
        },
        "producer_required_input_resolution": {
            "monomer_gate": updated_monomer_resolution,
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
            "must_bind_exact_context_artifact_sha256": context_selected["sha256"],
            "must_bind_scaffold_root_manifest_sha256": scaffold_selected["manifest_sha256"],
            "must_preserve_selected_source_sha256": True,
            "must_preserve_r43_legacy_argv_contract": True,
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
    "R44_R2_FINAL_MONOMER_CONTEXT_ARTIFACT_AND_SCAFFOLD_ROOT_EXACTLY_RESOLVED_VALIDITY_AND_INTERFACE_BINDINGS_PRESERVED_DYNAMIC_PROVENANCE_AUTHORITY_V2_FROZEN_READY_FOR_R45_NONEXECUTING_BINDING"
    if dynamic_provenance_chain_ready
    else
    "R44_R3_MONOMER_CONTEXT_AND_SCAFFOLD_PROVENANCE_AUDIT_COMPLETED_BUT_ONE_OR_MORE_EXACT_CURRENT_INPUT_BLOCKERS_REMAIN"
)
next_stage = (
    "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS"
    if dynamic_provenance_chain_ready
    else
    "120F30E_R9F_C3_R8C13_R44_R4_AUDIT_REMAINING_MONOMER_CURRENT_INPUT_PROVENANCE_BLOCKERS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R44_R3",
    "status": "PASS",
    "classification": classification,
    "r44_r2_validated": True,
    "monomer_source": monomer_rel,
    "monomer_source_sha256": monomer_sha,
    "validity_source": validity_rel,
    "validity_source_sha256": validity_sha,
    "interface_source": interface_rel,
    "interface_source_sha256": interface_sha,
    "monomer_context_option_use": context_use,
    "monomer_scaffold_option_use": scaffold_use,
    "context_expected_keys": sorted(context_expected_keys),
    "context_direct_reference_count": len(context_direct_refs),
    "scaffold_direct_reference_count": len(scaffold_direct_refs),
    "historical_monomer_invocation_count": len(invocations),
    "historical_current_workplan_invocation_count": len(current_workplan_invocations),
    "context_candidates": context_rows,
    "context_selected": context_selected,
    "context_selection_reason": context_reason,
    "scaffold_candidates": scaffold_rows,
    "scaffold_selected": scaffold_selected,
    "scaffold_selection_reason": scaffold_reason,
    "monomer_required_inputs_ready": monomer_required_inputs_ready,
    "dynamic_provenance_chain_ready": dynamic_provenance_chain_ready,
    "blockers": blockers,
    "dynamic_provenance_authority_contract": (
        AUTH_CONTRACT if dynamic_provenance_chain_ready else None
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
    json.dumps(result, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R44_R2_VALIDATED=true",
        f"MONOMER_GATE_PRODUCER={monomer_rel}",
        f"MONOMER_GATE_PRODUCER_SHA256={monomer_sha}",
        "MONOMER_CONTEXT_REQUIRED=true",
        "MONOMER_SCAFFOLD_ROOT_REQUIRED=true",
        f"CONTEXT_EXPECTED_KEY_COUNT={len(context_expected_keys)}",
        "CONTEXT_EXPECTED_KEYS="+json.dumps(sorted(context_expected_keys), separators=(",",":")),
        f"CONTEXT_DIRECT_REFERENCE_COUNT={len(context_direct_refs)}",
        f"HISTORICAL_MONOMER_INVOCATION_COUNT={len(invocations)}",
        f"HISTORICAL_CURRENT_WORKPLAN_INVOCATION_COUNT={len(current_workplan_invocations)}",
        f"CONTEXT_ARTIFACT_SELECTED={context_selected['path'] if context_selected else ''}",
        f"CONTEXT_ARTIFACT_SHA256={context_selected['sha256'] if context_selected else ''}",
        f"CONTEXT_ARTIFACT_SELECTION_REASON={context_reason or ''}",
        f"CONTEXT_ARTIFACT_SCHEMA_READY={'true' if context_selected and context_selected['schema_ready'] else 'false'}",
        f"SCAFFOLD_DIRECT_REFERENCE_COUNT={len(scaffold_direct_refs)}",
        f"SCAFFOLD_ROOT_SELECTED={scaffold_selected['path'] if scaffold_selected else ''}",
        f"SCAFFOLD_ROOT_STRUCTURE_COUNT={scaffold_selected['structure_count'] if scaffold_selected else 0}",
        f"SCAFFOLD_ROOT_MANIFEST_SHA256={scaffold_selected['manifest_sha256'] if scaffold_selected else ''}",
        f"SCAFFOLD_ROOT_SELECTION_REASON={scaffold_reason or ''}",
        f"MONOMER_REQUIRED_INPUTS_READY={'true' if monomer_required_inputs_ready else 'false'}",
        f"VALIDITY_REQUIRED_INPUTS_READY={'true' if not validity_unresolved else 'false'}",
        f"INTERFACE_REQUIRED_INPUTS_READY={'true' if not interface_unresolved else 'false'}",
        f"DYNAMIC_PROVENANCE_CHAIN_READY={'true' if dynamic_provenance_chain_ready else 'false'}",
        "BLOCKERS="+json.dumps(blockers, separators=(",",":")),
        f"DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT={AUTH_CONTRACT if dynamic_provenance_chain_ready else ''}",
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
    "######## R44_R2 SELECTED PRODUCERS / RESOLUTION ########\n"
    + json.dumps({
        "monomer_selected": monomer_selected,
        "validity_selected": validity_selected,
        "interface_selected": interface_selected,
        "producer_required_input_resolution": r44.get("producer_required_input_resolution"),
    }, indent=2, sort_keys=True, default=str)
    + "\n\n######## MONOMER CONTEXT OPTION USE ########\n"
    + json.dumps(context_use, indent=2, sort_keys=True, default=str)
    + "\n\n######## MONOMER SCAFFOLD OPTION USE ########\n"
    + json.dumps(scaffold_use, indent=2, sort_keys=True, default=str)
    + "\n\n######## CURRENT CONTEXT REFERENCES ########\n"
    + json.dumps(context_direct_refs, indent=2, sort_keys=True, default=str)
    + "\n\n######## CURRENT SCAFFOLD REFERENCES ########\n"
    + json.dumps(scaffold_direct_refs, indent=2, sort_keys=True, default=str)
    + "\n\n######## HISTORICAL MONOMER INVOCATIONS ########\n"
    + json.dumps(invocations[:200], indent=2, sort_keys=True, default=str)
    + "\n\n######## CONTEXT CANDIDATES ########\n"
    + json.dumps(context_rows[:100], indent=2, sort_keys=True, default=str)
    + "\n\n######## SCAFFOLD CANDIDATES ########\n"
    + json.dumps(scaffold_rows[:100], indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R44_R3 FAILURE ====="
  tail -760 "$LOG"
  fail "$rc" "MONOMER_CONTEXT_SCAFFOLD_PROVENANCE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R44_R2_VALIDATED|MONOMER_GATE_PRODUCER|MONOMER_GATE_PRODUCER_SHA256|MONOMER_CONTEXT_REQUIRED|MONOMER_SCAFFOLD_ROOT_REQUIRED|CONTEXT_EXPECTED_KEY_COUNT|CONTEXT_EXPECTED_KEYS|CONTEXT_DIRECT_REFERENCE_COUNT|HISTORICAL_MONOMER_INVOCATION_COUNT|HISTORICAL_CURRENT_WORKPLAN_INVOCATION_COUNT|CONTEXT_ARTIFACT_SELECTED|CONTEXT_ARTIFACT_SHA256|CONTEXT_ARTIFACT_SELECTION_REASON|CONTEXT_ARTIFACT_SCHEMA_READY|SCAFFOLD_DIRECT_REFERENCE_COUNT|SCAFFOLD_ROOT_SELECTED|SCAFFOLD_ROOT_STRUCTURE_COUNT|SCAFFOLD_ROOT_MANIFEST_SHA256|SCAFFOLD_ROOT_SELECTION_REASON|MONOMER_REQUIRED_INPUTS_READY|VALIDITY_REQUIRED_INPUTS_READY|INTERFACE_REQUIRED_INPUTS_READY|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
