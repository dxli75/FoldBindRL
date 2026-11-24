#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46"
TMP_ROOT="/tmp/a_x"

R45_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R45_dynamic_binding_install.json"
R45_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R45_backup_bind_dynamic_provenance_contracts_nonexecuting.sh"
R45_SCRIPT_SHA="19967adaf90c9cc80e433ede6632d5792dc5827ae23f0d02aa688b3f567fc47e"

DYNAMIC_AUTH_SHA="0f1144cf4bce0d8264c6901de3589ccfc30a8c08adc74e93239e7438a3c9fe47"
DYNAMIC_AUTH="$PROJECT/cache/controlled_terminal_only_dynamic_artifact_provenance_authorities/${DYNAMIC_AUTH_SHA}.json"

DYNAMIC_MODULE="$PROJECT/src/foldbindrl/runtime/terminal_dynamic_artifact_provenance.py"
DYNAMIC_MODULE_SHA="407e6e8c82bbe8b6dd080a99aedad536fc74af1394d67b2d3bbed9dcd68e5529"

ENTRYPOINT="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_SHA="850248dd01859509ac530d570eb730c216c18132b4935272ff94caed89be28db"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

MONOMER_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER="$PROJECT/$MONOMER_REL"
MONOMER_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

VALIDITY_REL="scripts/data/cache_mcts_portfolio_complex_validity_gate.py"
VALIDITY="$PROJECT/$VALIDITY_REL"
VALIDITY_SHA="684afe90a42ba1d2a60f33e016cab7d201962c0cb85cfd5e9012fcb0d3f1c9a2"

INTERFACE_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE="$PROJECT/$INTERFACE_REL"
INTERFACE_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

CONTEXT="$PROJECT/cache/generalized_scaffold_pose_contexts/3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218.json"
CONTEXT_SHA="3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218"

SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"
SCAFFOLD_COUNT="66808"
SCAFFOLD_MANIFEST_SHA="25eb047c1a085e338b77fb83172d62fc73577adc80e8dfb269de595391f0d7c4"

REPORT="${TMP_ROOT}/${STAGE}_current_run_artifact_contracts.json"
DETAILS="${TMP_ROOT}/${STAGE}_current_run_artifact_contracts.txt"
LOG="${TMP_ROOT}/${STAGE}_current_run_artifact_contracts.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_current_run_artifact_contracts_excerpts.txt"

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
  "$R45_REPORT" "$R45_SCRIPT" "$DYNAMIC_AUTH" "$DYNAMIC_MODULE" "$ENTRYPOINT" \
  "$WORKPLAN" "$MONOMER" "$VALIDITY" "$INTERFACE" "$CONTEXT"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -d "$SCAFFOLD_ROOT" ] || fail 120 "SCAFFOLD_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R45_SCRIPT" | grep -q "^${R45_SCRIPT_SHA}  " || fail 120 "R45_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$DYNAMIC_MODULE" | grep -q "^${DYNAMIC_MODULE_SHA}  " || fail 120 "DYNAMIC_MODULE_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_SHA}  " || fail 120 "ENTRYPOINT_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"
sha256sum "$CONTEXT" | grep -q "^${CONTEXT_SHA}  " || fail 120 "CONTEXT_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" \
  "$DYNAMIC_MODULE" "$DYNAMIC_MODULE_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$CONTEXT" "$CONTEXT_SHA" \
  "$SCAFFOLD_ROOT" "$SCAFFOLD_COUNT" "$SCAFFOLD_MANIFEST_SHA" \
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
from typing import Any, Mapping

(
    _,
    project_s, r45_s,
    dynamic_auth_s, dynamic_auth_sha,
    dynamic_module_s, dynamic_module_sha,
    entrypoint_s, entrypoint_sha,
    workplan_s, workplan_sha,
    monomer_s, monomer_rel, monomer_sha,
    validity_s, validity_rel, validity_sha,
    interface_s, interface_rel, interface_sha,
    context_s, context_sha,
    scaffold_root_s, scaffold_count_s, scaffold_manifest_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R45 = Path(r45_s).resolve()
DYNAMIC_AUTH = Path(dynamic_auth_s).resolve()
DYNAMIC_MODULE = Path(dynamic_module_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
MONOMER = Path(monomer_s).resolve()
VALIDITY = Path(validity_s).resolve()
INTERFACE = Path(interface_s).resolve()
CONTEXT = Path(context_s).resolve()
SCAFFOLD_ROOT = Path(scaffold_root_s).resolve()
SCAFFOLD_COUNT = int(scaffold_count_s)
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = (
    "controlled-terminal-only-current-run-artifact-contract-authority-v1"
)

ROLES = (
    "esmfold_run_artifact",
    "boltz_run_artifact",
    "monomer_output",
    "interface_output",
    "validity_output",
)

FORBIDDEN_RUNTIME_TOKENS = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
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
        json.dumps(
            value,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        ) + "\n"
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


def parse_cli(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    args = []
    write_calls = []
    functions = []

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
            dest = None
            if options:
                longs = [x for x in options if x.startswith("--")]
                basis = longs[0] if longs else options[0]
                dest = basis.lstrip("-").replace("-", "_")

            args.append(
                {
                    "line": int(node.lineno),
                    "options": options,
                    "dest": dest,
                    "required": kwargs.get("required") == "True",
                    "default": kwargs.get("default"),
                    "action": kwargs.get("action"),
                    "type": kwargs.get("type"),
                    "text": seg(text, node)[:2500],
                }
            )

        if isinstance(node, ast.Call):
            name = cname(node.func)
            if name.endswith(("write_text", "json.dump", "dump")):
                write_calls.append(
                    {
                        "line": int(node.lineno),
                        "call": name,
                        "text": seg(text, node)[:3500],
                    }
                )

        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            functions.append(
                {
                    "symbol": node.name,
                    "line": int(node.lineno),
                    "text": seg(text, node)[:5000],
                }
            )

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "args": args,
        "write_calls": write_calls,
        "functions": functions,
        "safe": not any(token in text for token in FORBIDDEN_RUNTIME_TOKENS),
        "forbidden_hits": [
            token
            for token in FORBIDDEN_RUNTIME_TOKENS
            if token in text
        ],
        "text": text,
    }


def opt(arg: Mapping[str, Any]) -> str | None:
    options = arg.get("options") or []
    longs = [
        value
        for value in options
        if isinstance(value, str)
        and value.startswith("--")
    ]
    return longs[0] if longs else (options[0] if options else None)


def trace_input_schema(
    source: Path,
    option: str,
) -> dict[str, Any]:
    text = source.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    cli = parse_cli(source)["args"]
    arg = next(
        (
            row
            for row in cli
            if option in row["options"]
        ),
        None,
    )
    if arg is None:
        raise AuditError(
            f"INPUT_OPTION_NOT_FOUND:{source}:{option}"
        )

    dest = arg["dest"]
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
                n.id
                for n in ast.walk(expr)
                if isinstance(n, ast.Name)
            }
            if names.intersection(aliases):
                aliases.add(var)
                changed = True

    keys = set()
    loader_calls = []
    excerpts = []

    for node in ast.walk(tree):
        node_text = seg(text, node)
        refs = (
            needle in node_text
            or any(
                re.search(
                    r"\b" + re.escape(alias) + r"\b",
                    node_text,
                )
                for alias in aliases
            )
        )

        if isinstance(node, ast.Call) and refs:
            name = cname(node.func)
            if any(
                token in name.lower()
                for token in (
                    "json",
                    "load",
                    "read",
                    "open",
                )
            ):
                loader_calls.append(
                    {
                        "line": int(node.lineno),
                        "call": name,
                        "text": node_text[:4000],
                    }
                )

        if refs and isinstance(
            node,
            (
                ast.Assign,
                ast.AnnAssign,
                ast.Call,
                ast.If,
                ast.For,
            ),
        ):
            if node_text:
                excerpts.append(
                    {
                        "line": int(
                            getattr(
                                node,
                                "lineno",
                                0,
                            )
                        ),
                        "text": node_text[:4500],
                    }
                )

        if (
            isinstance(node, ast.Subscript)
            and isinstance(node.value, ast.Name)
            and node.value.id in aliases
        ):
            key = lit(node.slice)
            if key:
                keys.add(key)

        if (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and isinstance(node.func.value, ast.Name)
            and node.func.value.id in aliases
            and node.func.attr
            in {
                "get",
                "pop",
                "setdefault",
            }
            and node.args
        ):
            key = lit(node.args[0])
            if key:
                keys.add(key)

    unique = []
    seen = set()
    for rec in sorted(
        excerpts,
        key=lambda x: x["line"],
    ):
        key = (
            rec["line"],
            rec["text"],
        )
        if key in seen:
            continue
        seen.add(key)
        unique.append(rec)

    return {
        "source": str(source.relative_to(PROJECT)),
        "source_sha256": sha(source),
        "option": option,
        "dest": dest,
        "aliases": sorted(aliases),
        "required_keys": sorted(keys),
        "loader_calls": loader_calls,
        "use_excerpts": unique[:100],
    }


def output_contract(
    source: Path,
) -> dict[str, Any]:
    profile = parse_cli(source)

    output_args = []
    for arg in profile["args"]:
        blob = " ".join(
            [
                opt(arg) or "",
                arg.get("dest") or "",
                arg.get("default") or "",
                arg.get("text") or "",
            ]
        ).lower()
        if any(
            token in blob
            for token in (
                "output",
                "result",
                "report",
                "artifact",
                "cache-out",
                "out-dir",
                "outdir",
            )
        ):
            output_args.append(arg)

    # Static AST dict keys around write sites. This does not assume every key is
    # top-level; it is schema evidence only.
    text = profile["text"]
    tree = ast.parse(text)
    write_keys = set()
    write_sites = []

    for call in ast.walk(tree):
        if not isinstance(call, ast.Call):
            continue
        name = cname(call.func)
        if not name.endswith(("write_text", "json.dump", "dump")):
            continue
        call_text = seg(text, call)
        local_keys = set()
        for node in ast.walk(call):
            if isinstance(node, ast.Dict):
                for key_node in node.keys:
                    value = lit(key_node)
                    if value:
                        local_keys.add(value)
        write_keys.update(local_keys)
        write_sites.append(
            {
                "line": int(call.lineno),
                "call": name,
                "dict_keys": sorted(local_keys),
                "text": call_text[:4500],
            }
        )

    return {
        "source": profile["path"],
        "source_sha256": profile["sha256"],
        "output_args": output_args,
        "write_keys": sorted(write_keys),
        "write_sites": write_sites,
        "safe": profile["safe"],
        "forbidden_hits": profile["forbidden_hits"],
    }


def role_terms(role: str) -> tuple[str, ...]:
    mapping = {
        "esmfold_run_artifact": (
            "esmfold_run_artifact",
            "esmfold-run-artifact",
            "esmfold run artifact",
            "esmfold",
        ),
        "boltz_run_artifact": (
            "boltz_run_artifact",
            "boltz-run-artifact",
            "boltz run artifact",
            "boltz2",
            "boltz",
        ),
        "monomer_output": (
            "monomer_gate",
            "monomer-gate",
            "monomer gate",
        ),
        "interface_output": (
            "interface_evidence",
            "interface-evidence",
            "interface evidence",
        ),
        "validity_output": (
            "validity_gate",
            "validity-gate",
            "validity gate",
        ),
    }
    return mapping[role]


def artifact_candidates(
    role: str,
) -> list[dict[str, Any]]:
    terms = role_terms(role)
    roots = (
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )

    rows = []
    seen = set()
    scanned = 0

    for root in roots:
        if not root.exists():
            continue

        for path in root.rglob("*.json"):
            if scanned >= 14000:
                break
            scanned += 1

            try:
                if (
                    not path.is_file()
                    or path.stat().st_size
                    > 100 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue

            low = str(path).lower().replace("-", "_")
            filename_hit = any(
                term.replace("-", "_").replace(" ", "_")
                in low
                for term in terms
            )

            try:
                payload = json.loads(
                    path.read_text(
                        encoding="utf-8",
                        errors="ignore",
                    )
                )
            except Exception:
                continue

            if not isinstance(payload, dict):
                continue

            strings = recursive_strings(payload)
            content_blob = " ".join(
                (
                    rec["json_path"]
                    + " "
                    + rec["value"]
                ).lower()
                for rec in strings[:4000]
            )

            content_hit = any(
                term in content_blob
                for term in terms
            )

            if not filename_hit and not content_hit:
                continue

            producer_records = []
            for rec in strings:
                lp = rec["json_path"].lower()
                lv = rec["value"].lower()
                if (
                    any(
                        token in lp
                        for token in (
                            "producer",
                            "script",
                            "source",
                            "builder",
                            "generator",
                            "command",
                            "argv",
                            "runner",
                        )
                    )
                    or ".py" in lv
                    or "scripts/" in lv
                    or "src/foldbindrl/" in lv
                ):
                    producer_records.append(rec)

            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)

            rows.append(
                {
                    "path": key,
                    "sha256": sha(path),
                    "size_bytes": path.stat().st_size,
                    "top_keys": sorted(
                        payload.keys()
                    )[:300],
                    "producer_records":
                        producer_records[:200],
                }
            )

    rows.sort(
        key=lambda rec: (
            -len(rec["producer_records"]),
            rec["path"],
        )
    )
    return rows[:250]


def source_candidates(
    role: str,
) -> list[dict[str, Any]]:
    terms = role_terms(role)
    rows = []

    roots = (
        PROJECT / "scripts/data",
        PROJECT / "scripts/run",
        PROJECT / "scripts/workers",
        PROJECT / "src/foldbindrl",
    )

    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                text = path.read_text(
                    encoding="utf-8",
                    errors="ignore",
                )
                tree = ast.parse(text)
            except Exception:
                continue

            low = (
                str(path.relative_to(PROJECT))
                + "\n"
                + text
            ).lower()

            hits = [
                term
                for term in terms
                if term in low
            ]
            if not hits:
                continue

            profile = parse_cli(path)
            rows.append(
                {
                    "path": profile["path"],
                    "source_sha256":
                        profile["sha256"],
                    "term_hits": hits,
                    "args": profile["args"],
                    "write_calls":
                        profile["write_calls"],
                    "safe": profile["safe"],
                    "forbidden_hits":
                        profile["forbidden_hits"],
                }
            )

    return rows


def historical_refs(
    source_rel: str,
) -> list[dict[str, Any]]:
    basename = Path(source_rel).name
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
                    or path.stat().st_size
                    > 6 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue

            if path.suffix.lower() not in {
                ".sh",
                ".py",
                ".txt",
                ".md",
                ".log",
                ".json",
            }:
                continue

            try:
                text = path.read_text(
                    encoding="utf-8",
                    errors="ignore",
                )
            except Exception:
                continue

            if basename not in text:
                continue

            rows.append(
                {
                    "path": str(path.resolve()),
                    "option_tokens": sorted(
                        set(
                            re.findall(
                                r"(?<!\w)(--[A-Za-z0-9][A-Za-z0-9_-]*)",
                                text,
                            )
                        )
                    ),
                }
            )

    return rows[:120]


def producer_ranking(
    role: str,
    artifacts: list[dict[str, Any]],
    sources: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    ranked = []

    for source in sources:
        provenance_hits = []

        for artifact in artifacts:
            for rec in artifact["producer_records"]:
                value = rec["value"].replace("\\", "/")
                if (
                    source["path"] in value
                    or Path(source["path"]).name
                    in value
                ):
                    provenance_hits.append(
                        {
                            "artifact":
                                artifact["path"],
                            "artifact_sha256":
                                artifact["sha256"],
                            "json_path":
                                rec["json_path"],
                            "value":
                                rec["value"],
                        }
                    )

        history = historical_refs(
            source["path"]
        )

        score = (
            len(provenance_hits) * 500
            + len(source["term_hits"]) * 20
            + len(source["write_calls"]) * 15
            + len(source["args"]) * 2
            + min(len(history), 20) * 4
            + (
                10
                if source["safe"]
                else -500
            )
        )

        ranked.append(
            {
                **source,
                "artifact_provenance_hits":
                    provenance_hits,
                "historical_evidence":
                    history,
                "score": score,
            }
        )

    ranked.sort(
        key=lambda rec: (
            -rec["score"],
            -len(
                rec[
                    "artifact_provenance_hits"
                ]
            ),
            -len(
                rec["historical_evidence"]
            ),
            rec["path"],
        )
    )

    return ranked


def select_producer(
    role: str,
    ranked: list[dict[str, Any]],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None

    top = ranked[0]
    second_score = (
        ranked[1]["score"]
        if len(ranked) > 1
        else -10**9
    )

    if (
        not top["safe"]
        or top["score"] <= second_score
    ):
        return None, None

    if top["artifact_provenance_hits"]:
        return (
            top,
            "REAL_ARTIFACT_PROVENANCE",
        )

    if (
        top["write_calls"]
        and top["historical_evidence"]
    ):
        return (
            top,
            "SOURCE_OUTPUT_PLUS_HISTORICAL_EVIDENCE",
        )

    return None, None


def compatibility_builder_ready(
    selected: dict[str, Any] | None,
    *,
    role: str,
) -> dict[str, Any]:
    if selected is None:
        return {
            "ready": False,
            "reason":
                "NO_EXACT_PRODUCER",
            "requires_model_execution":
                None,
            "required_options": [],
            "unresolved_required_options":
                [],
        }

    required_options = []
    unresolved = []
    requires_model_execution = False

    for arg in selected["args"]:
        if arg.get("required") is not True:
            continue

        option = opt(arg)
        required_options.append(option)

        blob = " ".join(
            [
                option or "",
                arg.get("dest") or "",
                arg.get("default") or "",
                arg.get("text") or "",
            ]
        ).lower()

        resolution = None

        if any(
            token in blob
            for token in (
                "project",
                "project-root",
            )
        ):
            resolution = "PROJECT_ROOT"

        elif any(
            token in blob
            for token in (
                "workplan",
                "candidate",
                "portfolio",
            )
        ):
            resolution = "CURRENT_WORKPLAN_OR_PORTFOLIO"

        elif role == "esmfold_run_artifact" and any(
            token in blob
            for token in (
                "pdb",
                "structure",
                "esmfold",
            )
        ):
            # This is only safe for the ESMFold compatibility role if source
            # behavior does not call the model.
            resolution = "R41_RESIDENT_PDB_ARTIFACTS"

        elif role == "boltz_run_artifact" and any(
            token in blob
            for token in (
                "monomer",
                "sequence",
                "receptor",
                "target",
                "complex",
                "input",
            )
        ):
            resolution = "CURRENT_RUN_COMPLEX_INPUT"

        elif any(
            token in blob
            for token in (
                "output",
                "out-dir",
                "outdir",
                "result",
                "report",
            )
        ):
            resolution = "RUNTIME_OUTPUT"

        elif any(
            token in blob
            for token in (
                "config",
                "authority",
                "cache",
                "target",
                "receptor",
                "patch",
                "msa",
            )
        ):
            resolution = "FROZEN_STATIC_INPUT"

        if resolution is None:
            unresolved.append(option)

    source_text = (
        PROJECT / selected["path"]
    ).read_text(
        encoding="utf-8",
        errors="ignore",
    ).lower()

    if role == "esmfold_run_artifact":
        # A compatibility builder is invalid if it invokes an ESMFold model/CLI.
        requires_model_execution = any(
            token in source_text
            for token in (
                "esm-fold",
                "model.infer",
                ".infer(",
                "esmfoldresidentworkerclient",
            )
        )

    elif role == "boltz_run_artifact":
        # The Boltz run-artifact producer is expected to be the actual current
        # run Boltz execution contract, so model execution is allowed later, but
        # never during this audit.
        requires_model_execution = any(
            token in source_text
            for token in (
                "boltz",
                "predict",
                "subprocess",
                "popen",
            )
        )

    ready = (
        len(unresolved) == 0
        and (
            role != "esmfold_run_artifact"
            or not requires_model_execution
        )
    )

    return {
        "ready": ready,
        "reason": (
            "REQUIRED_INPUTS_RESOLVED"
            if ready
            else (
                "ESMFOLD_COMPATIBILITY_BUILDER_WOULD_RERUN_MODEL"
                if (
                    role
                    == "esmfold_run_artifact"
                    and requires_model_execution
                )
                else
                "REQUIRED_INPUTS_UNRESOLVED"
            )
        ),
        "requires_model_execution":
            requires_model_execution,
        "required_options":
            required_options,
        "unresolved_required_options":
            unresolved,
    }


def producer_output_ready(
    contract: dict[str, Any],
) -> bool:
    if not contract["safe"]:
        return False

    # Accept either an explicit output CLI surface or a concrete JSON write site.
    return bool(
        contract["output_args"]
        or contract["write_sites"]
    )


def scaffold_manifest(
    root: Path,
) -> tuple[int, str]:
    rows = []
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.suffix.lower() not in {
            ".pdb",
            ".cif",
            ".mmcif",
            ".ent",
        }:
            continue
        rows.append(
            [
                str(
                    path.relative_to(
                        root
                    )
                ),
                sha(path),
                path.stat().st_size,
            ]
        )
    rows.sort()
    raw = (
        json.dumps(
            rows,
            ensure_ascii=False,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")
    return (
        len(rows),
        hashlib.sha256(
            raw
        ).hexdigest(),
    )


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r45 = load(R45)
dynamic_auth = load(DYNAMIC_AUTH)
workplan = load(WORKPLAN)

if r45.get("status") != "PASS":
    raise AuditError("R45_NOT_PASS")

for key in (
    "selected_producer_contracts_bound",
    "immutable_context_bound",
    "immutable_scaffold_root_bound",
    "dynamic_artifact_provenance_bound",
):
    if r45.get(key) is not True:
        raise AuditError(
            f"R45_REQUIRED_PROOF_FALSE:{key}"
        )

for key in (
    "current_run_esmfold_artifact_bound",
    "current_run_boltz_artifact_bound",
    "producer_runtime_outputs_bound",
    "dynamic_artifact_producers_executed",
    "real_terminal_execution_allowed",
    "first_real_smoke_allowed",
):
    if r45.get(key) is not False:
        raise AuditError(
            f"R45_EXPECTED_FALSE:{key}"
        )

for path, expected, label in (
    (
        DYNAMIC_AUTH,
        dynamic_auth_sha,
        "DYNAMIC_AUTH",
    ),
    (
        DYNAMIC_MODULE,
        dynamic_module_sha,
        "DYNAMIC_MODULE",
    ),
    (
        ENTRYPOINT,
        entrypoint_sha,
        "ENTRYPOINT",
    ),
    (
        WORKPLAN,
        workplan_sha,
        "WORKPLAN",
    ),
    (
        MONOMER,
        monomer_sha,
        "MONOMER",
    ),
    (
        VALIDITY,
        validity_sha,
        "VALIDITY",
    ),
    (
        INTERFACE,
        interface_sha,
        "INTERFACE",
    ),
    (
        CONTEXT,
        context_sha,
        "CONTEXT",
    ),
):
    if sha(path) != expected:
        raise AuditError(
            f"{label}_SHA_DIFFERS"
        )

count, manifest = scaffold_manifest(
    SCAFFOLD_ROOT
)
if count != SCAFFOLD_COUNT:
    raise AuditError(
        "SCAFFOLD_STRUCTURE_COUNT_DIFFERS"
    )
if manifest != scaffold_manifest_sha:
    raise AuditError(
        "SCAFFOLD_MANIFEST_DIFFERS"
    )

if (
    dynamic_auth.get("contract")
    != "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"
):
    raise AuditError(
        "DYNAMIC_AUTH_CONTRACT_DIFFERS"
    )

if (
    dynamic_auth.get(
        "dynamic_artifact_provenance_chain_ready"
    )
    is not True
):
    raise AuditError(
        "DYNAMIC_AUTH_CHAIN_NOT_READY"
    )

selected = dynamic_auth.get(
    "selected_producers"
)
if not isinstance(
    selected,
    Mapping,
):
    raise AuditError(
        "DYNAMIC_AUTH_SELECTED_PRODUCERS_MISSING"
    )

for role, rel, digest in (
    (
        "monomer_gate",
        monomer_rel,
        monomer_sha,
    ),
    (
        "validity_gate",
        validity_rel,
        validity_sha,
    ),
    (
        "interface_evidence",
        interface_rel,
        interface_sha,
    ),
):
    record = selected.get(role)
    if (
        not isinstance(
            record,
            Mapping,
        )
        or record.get("path") != rel
        or record.get(
            "source_sha256"
        ) != digest
    ):
        raise AuditError(
            f"DYNAMIC_AUTH_{role.upper()}_SOURCE_DIFFERS"
        )

# ------------------------------------------------------------------
# Consumer schemas.
# ------------------------------------------------------------------
esmfold_consumer = trace_input_schema(
    MONOMER,
    "--esmfold-run-artifact",
)

boltz_consumer = trace_input_schema(
    INTERFACE,
    "--boltz-run-artifact",
)

# ------------------------------------------------------------------
# Exact output contracts of already-selected dynamic producers.
# ------------------------------------------------------------------
monomer_output = output_contract(
    MONOMER
)
interface_output = output_contract(
    INTERFACE
)
validity_output = output_contract(
    VALIDITY
)

# ------------------------------------------------------------------
# Candidate artifacts and producer sources for current-run ESMFold/Boltz roles.
# ------------------------------------------------------------------
esmfold_artifacts = artifact_candidates(
    "esmfold_run_artifact"
)
boltz_artifacts = artifact_candidates(
    "boltz_run_artifact"
)

esmfold_sources = source_candidates(
    "esmfold_run_artifact"
)
boltz_sources = source_candidates(
    "boltz_run_artifact"
)

esmfold_ranked = producer_ranking(
    "esmfold_run_artifact",
    esmfold_artifacts,
    esmfold_sources,
)
boltz_ranked = producer_ranking(
    "boltz_run_artifact",
    boltz_artifacts,
    boltz_sources,
)

esmfold_producer, esmfold_reason = (
    select_producer(
        "esmfold_run_artifact",
        esmfold_ranked,
    )
)

boltz_producer, boltz_reason = (
    select_producer(
        "boltz_run_artifact",
        boltz_ranked,
    )
)

esmfold_builder = (
    compatibility_builder_ready(
        esmfold_producer,
        role="esmfold_run_artifact",
    )
)
boltz_builder = (
    compatibility_builder_ready(
        boltz_producer,
        role="boltz_run_artifact",
    )
)

monomer_output_ready = (
    producer_output_ready(
        monomer_output
    )
)
interface_output_ready = (
    producer_output_ready(
        interface_output
    )
)
validity_output_ready = (
    producer_output_ready(
        validity_output
    )
)

blockers = []

if esmfold_producer is None:
    blockers.append(
        "CURRENT_RUN_ESMFOLD_COMPATIBILITY_PRODUCER_NOT_EXACTLY_RESOLVED"
    )
elif not esmfold_builder["ready"]:
    blockers.append(
        "CURRENT_RUN_ESMFOLD_COMPATIBILITY_BUILDER_NOT_READY"
    )

if boltz_producer is None:
    blockers.append(
        "CURRENT_RUN_BOLTZ_ARTIFACT_PRODUCER_NOT_EXACTLY_RESOLVED"
    )
elif not boltz_builder["ready"]:
    blockers.append(
        "CURRENT_RUN_BOLTZ_ARTIFACT_PRODUCER_CONTRACT_NOT_READY"
    )

if not monomer_output_ready:
    blockers.append(
        "MONOMER_OUTPUT_ARTIFACT_CONTRACT_NOT_READY"
    )

if not interface_output_ready:
    blockers.append(
        "INTERFACE_OUTPUT_ARTIFACT_CONTRACT_NOT_READY"
    )

if not validity_output_ready:
    blockers.append(
        "VALIDITY_OUTPUT_ARTIFACT_CONTRACT_NOT_READY"
    )

current_run_contracts_ready = (
    len(blockers) == 0
)

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if current_run_contracts_ready:
    core = {
        "contract":
            AUTH_CONTRACT,
        "dynamic_provenance_authority_sha256":
            dynamic_auth_sha,
        "r45_dynamic_module_sha256":
            dynamic_module_sha,
        "r45_entrypoint_sha256":
            entrypoint_sha,
        "real_workplan_sha256":
            workplan_sha,
        "current_context_artifact_sha256":
            context_sha,
        "scaffold_root_manifest_sha256":
            scaffold_manifest_sha,
        "esmfold_run_artifact_consumer_contract":
            esmfold_consumer,
        "boltz_run_artifact_consumer_contract":
            boltz_consumer,
        "current_run_esmfold_compatibility_producer":
            esmfold_producer,
        "current_run_esmfold_compatibility_selection_reason":
            esmfold_reason,
        "current_run_esmfold_compatibility_builder_contract":
            esmfold_builder,
        "current_run_boltz_artifact_producer":
            boltz_producer,
        "current_run_boltz_artifact_selection_reason":
            boltz_reason,
        "current_run_boltz_artifact_producer_contract":
            boltz_builder,
        "monomer_output_contract":
            monomer_output,
        "interface_output_contract":
            interface_output,
        "validity_output_contract":
            validity_output,
        "current_run_artifact_contracts_ready":
            True,
        "current_run_artifacts_bound_yet":
            False,
        "producer_runtime_outputs_bound_yet":
            False,
        "real_terminal_execution_allowed_yet":
            False,
        "first_real_smoke_allowed_yet":
            False,
        "r47_contract": {
            "must_backup_before_source_write":
                True,
            "must_bind_exact_esmfold_compatibility_builder":
                True,
            "must_not_rerun_esmfold_inside_compatibility_builder":
                True,
            "must_bind_exact_current_run_boltz_producer":
                True,
            "must_bind_monomer_interface_validity_output_paths":
                True,
            "must_preserve_r45_dynamic_provenance_authority":
                True,
            "must_keep_real_execution_disabled_after_install":
                True,
            "must_add_nonexecuting_runtime_artifact_plan_tests":
                True,
            "must_not_use_gpu_or_models_during_install":
                True,
        },
        "next": (
            "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_"
            "ESMFOLD_BOLTZ_AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_"
            "WITH_NONEXECUTING_TESTS"
        ),
    }

    fingerprint = hashlib.sha256(
        canonical(
            core
        )
    ).hexdigest()

    document = {
        **core,
        "contract_fingerprint":
            fingerprint,
    }

    raw = canonical(
        document
    )
    authority_sha = (
        hashlib.sha256(
            raw
        ).hexdigest()
    )

    outdir = (
        PROJECT
        / "cache/controlled_terminal_only_current_run_artifact_contract_authorities"
    )
    outdir.mkdir(
        parents=True,
        exist_ok=True,
    )

    authority_path = (
        outdir
        / f"{authority_sha}.json"
    )

    if authority_path.exists():
        if (
            authority_path.read_bytes()
            != raw
        ):
            raise AuditError(
                "CURRENT_RUN_ARTIFACT_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = (
            outdir
            / f".{authority_sha}.tmp.{os.getpid()}"
        )
        tmp.write_bytes(
            raw
        )

        if sha(tmp) != authority_sha:
            tmp.unlink(
                missing_ok=True
            )
            raise AuditError(
                "CURRENT_RUN_ARTIFACT_AUTHORITY_TEMP_SHA_DIFFERS"
            )

        os.replace(
            tmp,
            authority_path,
        )
        authority_created = True

    if (
        sha(authority_path)
        != authority_sha
    ):
        raise AuditError(
            "CURRENT_RUN_ARTIFACT_AUTHORITY_FINAL_SHA_DIFFERS"
        )

classification = (
    "R45_NONEXECUTING_DYNAMIC_PROVENANCE_BINDING_PRESERVED_CURRENT_RUN_"
    "ESMFOLD_COMPATIBILITY_ARTIFACT_AND_BOLTZ_RUN_ARTIFACT_PRODUCERS_"
    "EXACTLY_RESOLVED_MONOMER_INTERFACE_VALIDITY_OUTPUT_CONTRACTS_RESOLVED_"
    "CURRENT_RUN_ARTIFACT_AUTHORITY_FROZEN_READY_FOR_R47_NONEXECUTING_BINDING"
    if current_run_contracts_ready
    else
    "R45_NONEXECUTING_DYNAMIC_PROVENANCE_BINDING_PRESERVED_R46_AUDIT_"
    "COMPLETED_BUT_ONE_OR_MORE_CURRENT_RUN_ESMFOLD_BOLTZ_OR_PRODUCER_"
    "OUTPUT_CONTRACT_BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_"
    "BOLTZ_AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS"
    if current_run_contracts_ready
    else
    "120F30E_R9F_C3_R8C13_R46_R1_AUDIT_REMAINING_CURRENT_RUN_"
    "ARTIFACT_OR_PRODUCER_OUTPUT_CONTRACT_BLOCKERS"
)

result = {
    "stage":
        "120F30E_R9F_C3_R8C13_R46",
    "status":
        "PASS",
    "classification":
        classification,
    "r45_validated":
        True,
    "dynamic_provenance_authority_sha256":
        dynamic_auth_sha,
    "real_workplan_sha256":
        workplan_sha,
    "esmfold_run_artifact_consumer_contract":
        esmfold_consumer,
    "boltz_run_artifact_consumer_contract":
        boltz_consumer,
    "monomer_output_contract":
        monomer_output,
    "interface_output_contract":
        interface_output,
    "validity_output_contract":
        validity_output,
    "monomer_output_contract_ready":
        monomer_output_ready,
    "interface_output_contract_ready":
        interface_output_ready,
    "validity_output_contract_ready":
        validity_output_ready,
    "esmfold_artifact_evidence_count":
        len(
            esmfold_artifacts
        ),
    "boltz_artifact_evidence_count":
        len(
            boltz_artifacts
        ),
    "esmfold_producer_candidates":
        esmfold_ranked[:100],
    "boltz_producer_candidates":
        boltz_ranked[:100],
    "esmfold_compatibility_producer":
        esmfold_producer,
    "esmfold_compatibility_selection_reason":
        esmfold_reason,
    "esmfold_compatibility_builder_contract":
        esmfold_builder,
    "boltz_run_artifact_producer":
        boltz_producer,
    "boltz_run_artifact_selection_reason":
        boltz_reason,
    "boltz_run_artifact_producer_contract":
        boltz_builder,
    "current_run_artifact_contracts_ready":
        current_run_contracts_ready,
    "blockers":
        blockers,
    "current_run_artifact_authority_contract": (
        AUTH_CONTRACT
        if current_run_contracts_ready
        else None
    ),
    "current_run_artifact_fingerprint":
        fingerprint,
    "current_run_artifact_authority_sha256":
        authority_sha,
    "current_run_artifact_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "current_run_artifact_authority_created":
        authority_created,
    "current_run_artifacts_bound":
        False,
    "producer_runtime_outputs_bound":
        False,
    "real_terminal_execution_allowed":
        False,
    "first_real_smoke_allowed":
        False,
    "cache_modified":
        authority_created,
    "source_modified":
        False,
    "gpu_used":
        False,
    "esmfold_model_loaded":
        False,
    "esmfold_inference_executed":
        False,
    "boltz_model_loaded":
        False,
    "boltz_inference_executed":
        False,
    "terminal_evaluation_started":
        False,
    "mcts_used":
        False,
    "native_backup_started":
        False,
    "training_started":
        False,
    "promotion_started":
        False,
    "checkpoint_modified":
        False,
    "registry_modified":
        False,
    "replay_modified":
        False,
    "ledger_modified":
        False,
    "wave2_modified":
        False,
    "terminal_reward_thresholds_modified":
        False,
    "promotion_thresholds_modified":
        False,
    "next":
        next_stage,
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


def selected_path(
    rec: dict[str, Any] | None,
) -> str:
    return (
        rec["path"]
        if rec
        else ""
    )


def selected_sha(
    rec: dict[str, Any] | None,
) -> str:
    return (
        rec["source_sha256"]
        if rec
        else ""
    )


DETAILS.write_text(
    "\n".join(
        [
            f"CLASSIFICATION={classification}",
            "R45_VALIDATED=true",
            f"DYNAMIC_PROVENANCE_AUTHORITY_SHA256={dynamic_auth_sha}",
            f"REAL_WORKPLAN_SHA256={workplan_sha}",
            f"ESMFOLD_CONSUMER_REQUIRED_KEY_COUNT={len(esmfold_consumer['required_keys'])}",
            "ESMFOLD_CONSUMER_REQUIRED_KEYS="
            + json.dumps(
                esmfold_consumer[
                    "required_keys"
                ],
                separators=(",", ":"),
            ),
            f"BOLTZ_CONSUMER_REQUIRED_KEY_COUNT={len(boltz_consumer['required_keys'])}",
            "BOLTZ_CONSUMER_REQUIRED_KEYS="
            + json.dumps(
                boltz_consumer[
                    "required_keys"
                ],
                separators=(",", ":"),
            ),
            f"ESMFOLD_ARTIFACT_EVIDENCE_COUNT={len(esmfold_artifacts)}",
            f"BOLTZ_ARTIFACT_EVIDENCE_COUNT={len(boltz_artifacts)}",
            f"ESMFOLD_COMPATIBILITY_PRODUCER={selected_path(esmfold_producer)}",
            f"ESMFOLD_COMPATIBILITY_PRODUCER_SHA256={selected_sha(esmfold_producer)}",
            f"ESMFOLD_COMPATIBILITY_SELECTION_REASON={esmfold_reason or ''}",
            f"ESMFOLD_COMPATIBILITY_BUILDER_READY={'true' if esmfold_builder['ready'] else 'false'}",
            f"ESMFOLD_COMPATIBILITY_REQUIRES_MODEL_EXECUTION={'true' if esmfold_builder['requires_model_execution'] else 'false'}",
            "ESMFOLD_COMPATIBILITY_UNRESOLVED_REQUIRED_OPTIONS="
            + json.dumps(
                esmfold_builder[
                    "unresolved_required_options"
                ],
                separators=(",", ":"),
            ),
            f"BOLTZ_RUN_ARTIFACT_PRODUCER={selected_path(boltz_producer)}",
            f"BOLTZ_RUN_ARTIFACT_PRODUCER_SHA256={selected_sha(boltz_producer)}",
            f"BOLTZ_RUN_ARTIFACT_SELECTION_REASON={boltz_reason or ''}",
            f"BOLTZ_RUN_ARTIFACT_PRODUCER_CONTRACT_READY={'true' if boltz_builder['ready'] else 'false'}",
            "BOLTZ_RUN_ARTIFACT_UNRESOLVED_REQUIRED_OPTIONS="
            + json.dumps(
                boltz_builder[
                    "unresolved_required_options"
                ],
                separators=(",", ":"),
            ),
            f"MONOMER_OUTPUT_CONTRACT_READY={'true' if monomer_output_ready else 'false'}",
            f"MONOMER_OUTPUT_ARG_COUNT={len(monomer_output['output_args'])}",
            f"MONOMER_WRITE_SITE_COUNT={len(monomer_output['write_sites'])}",
            f"INTERFACE_OUTPUT_CONTRACT_READY={'true' if interface_output_ready else 'false'}",
            f"INTERFACE_OUTPUT_ARG_COUNT={len(interface_output['output_args'])}",
            f"INTERFACE_WRITE_SITE_COUNT={len(interface_output['write_sites'])}",
            f"VALIDITY_OUTPUT_CONTRACT_READY={'true' if validity_output_ready else 'false'}",
            f"VALIDITY_OUTPUT_ARG_COUNT={len(validity_output['output_args'])}",
            f"VALIDITY_WRITE_SITE_COUNT={len(validity_output['write_sites'])}",
            f"CURRENT_RUN_ARTIFACT_CONTRACTS_READY={'true' if current_run_contracts_ready else 'false'}",
            "BLOCKERS="
            + json.dumps(
                blockers,
                separators=(",", ":"),
            ),
            f"CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT={AUTH_CONTRACT if current_run_contracts_ready else ''}",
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
        ]
    ) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## ESMFOLD RUN ARTIFACT CONSUMER ########\n"
    + json.dumps(
        esmfold_consumer,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## BOLTZ RUN ARTIFACT CONSUMER ########\n"
    + json.dumps(
        boltz_consumer,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## ESMFOLD PRODUCER CANDIDATES ########\n"
    + json.dumps(
        esmfold_ranked[:100],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## BOLTZ PRODUCER CANDIDATES ########\n"
    + json.dumps(
        boltz_ranked[:100],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## MONOMER OUTPUT CONTRACT ########\n"
    + json.dumps(
        monomer_output,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## INTERFACE OUTPUT CONTRACT ########\n"
    + json.dumps(
        interface_output,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## VALIDITY OUTPUT CONTRACT ########\n"
    + json.dumps(
        validity_output,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R46 FAILURE ====="
  tail -800 "$LOG"
  fail "$rc" "CURRENT_RUN_ARTIFACT_CONTRACT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R45_VALIDATED|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|REAL_WORKPLAN_SHA256|ESMFOLD_CONSUMER_REQUIRED_KEY_COUNT|ESMFOLD_CONSUMER_REQUIRED_KEYS|BOLTZ_CONSUMER_REQUIRED_KEY_COUNT|BOLTZ_CONSUMER_REQUIRED_KEYS|ESMFOLD_ARTIFACT_EVIDENCE_COUNT|BOLTZ_ARTIFACT_EVIDENCE_COUNT|ESMFOLD_COMPATIBILITY_PRODUCER|ESMFOLD_COMPATIBILITY_PRODUCER_SHA256|ESMFOLD_COMPATIBILITY_SELECTION_REASON|ESMFOLD_COMPATIBILITY_BUILDER_READY|ESMFOLD_COMPATIBILITY_REQUIRES_MODEL_EXECUTION|ESMFOLD_COMPATIBILITY_UNRESOLVED_REQUIRED_OPTIONS|BOLTZ_RUN_ARTIFACT_PRODUCER|BOLTZ_RUN_ARTIFACT_PRODUCER_SHA256|BOLTZ_RUN_ARTIFACT_SELECTION_REASON|BOLTZ_RUN_ARTIFACT_PRODUCER_CONTRACT_READY|BOLTZ_RUN_ARTIFACT_UNRESOLVED_REQUIRED_OPTIONS|MONOMER_OUTPUT_CONTRACT_READY|MONOMER_OUTPUT_ARG_COUNT|MONOMER_WRITE_SITE_COUNT|INTERFACE_OUTPUT_CONTRACT_READY|INTERFACE_OUTPUT_ARG_COUNT|INTERFACE_WRITE_SITE_COUNT|VALIDITY_OUTPUT_CONTRACT_READY|VALIDITY_OUTPUT_ARG_COUNT|VALIDITY_WRITE_SITE_COUNT|CURRENT_RUN_ARTIFACT_CONTRACTS_READY|BLOCKERS|CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT|CURRENT_RUN_ARTIFACT_FINGERPRINT|CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256|CURRENT_RUN_ARTIFACT_AUTHORITY|CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED|CURRENT_RUN_ARTIFACTS_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
