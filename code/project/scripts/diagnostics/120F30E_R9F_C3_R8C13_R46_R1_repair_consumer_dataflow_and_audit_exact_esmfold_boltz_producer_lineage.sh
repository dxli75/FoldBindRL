#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R1"
TMP_ROOT="/tmp/a_x"

R46_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R46_current_run_artifact_contracts.json"
R46_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R46_audit_current_run_esmfold_boltz_artifacts_and_dynamic_producer_output_contracts.sh"
R46_SCRIPT_SHA="a5ccb4679b832f2b626652b0cc26a42e7edaa9e6f9a971ec4640c65e167dca93"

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

REPORT="${TMP_ROOT}/${STAGE}_exact_artifact_producer_lineage.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_artifact_producer_lineage.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_artifact_producer_lineage.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_exact_artifact_producer_lineage_excerpts.txt"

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
  "$R46_REPORT" "$R46_SCRIPT" "$R45_REPORT" "$DYNAMIC_AUTH" "$WORKPLAN" \
  "$MONOMER" "$INTERFACE" "$VALIDITY" "$ESMFOLD_BRIDGE"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R46_SCRIPT" | grep -q "^${R46_SCRIPT_SHA}  " || fail 120 "R46_SCRIPT_SHA_DIFFERS"
sha256sum "$DYNAMIC_AUTH" | grep -q "^${DYNAMIC_AUTH_SHA}  " || fail 120 "DYNAMIC_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$MONOMER" | grep -q "^${MONOMER_SHA}  " || fail 120 "MONOMER_SHA_DIFFERS"
sha256sum "$INTERFACE" | grep -q "^${INTERFACE_SHA}  " || fail 120 "INTERFACE_SHA_DIFFERS"
sha256sum "$VALIDITY" | grep -q "^${VALIDITY_SHA}  " || fail 120 "VALIDITY_SHA_DIFFERS"
sha256sum "$ESMFOLD_BRIDGE" | grep -q "^${ESMFOLD_BRIDGE_SHA}  " || fail 120 "ESMFOLD_BRIDGE_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R46_REPORT" "$R45_REPORT" \
  "$DYNAMIC_AUTH" "$DYNAMIC_AUTH_SHA" "$WORKPLAN" "$WORKPLAN_SHA" \
  "$MONOMER" "$MONOMER_REL" "$MONOMER_SHA" \
  "$INTERFACE" "$INTERFACE_REL" "$INTERFACE_SHA" \
  "$VALIDITY" "$VALIDITY_REL" "$VALIDITY_SHA" \
  "$ESMFOLD_BRIDGE" "$ESMFOLD_BRIDGE_REL" "$ESMFOLD_BRIDGE_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import sys
from pathlib import Path
from typing import Any, Mapping

(
    _,
    project_s, r46_s, r45_s,
    dynamic_auth_s, dynamic_auth_sha,
    workplan_s, workplan_sha,
    monomer_s, monomer_rel, monomer_sha,
    interface_s, interface_rel, interface_sha,
    validity_s, validity_rel, validity_sha,
    esmfold_bridge_s, esmfold_bridge_rel, esmfold_bridge_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R46 = Path(r46_s).resolve()
R45 = Path(r45_s).resolve()
DYNAMIC_AUTH = Path(dynamic_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
MONOMER = Path(monomer_s).resolve()
INTERFACE = Path(interface_s).resolve()
VALIDITY = Path(validity_s).resolve()
ESMFOLD_BRIDGE = Path(esmfold_bridge_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = (
    "controlled-terminal-only-current-run-artifact-contract-authority-v1"
)

FORBIDDEN = (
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
        )
        + "\n"
    ).encode("utf-8")


def lit(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None


def seg(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    return (ast.get_source_segment(text, node) or "").strip()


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


def safe_path(value: str) -> Path | None:
    value = value.strip()
    if (
        not value
        or len(value) > 1024
        or "\n" in value
        or "\r" in value
        or "\x00" in value
    ):
        return None
    if value.startswith(("http://", "https://", "sha256:")):
        return None
    if value.startswith("/"):
        candidate = Path(value)
    elif "/" in value and re.fullmatch(r"[A-Za-z0-9._@+\-=/]+", value):
        candidate = PROJECT / value
    else:
        return None
    try:
        return candidate.resolve()
    except (OSError, RuntimeError, ValueError):
        return None


def cli_dest(tree: ast.AST, option: str) -> str:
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
        if option not in options:
            continue
        longs = [value for value in options if value.startswith("--")]
        basis = longs[0] if longs else options[0]
        return basis.lstrip("-").replace("-", "_")
    raise AuditError(f"CLI_OPTION_NOT_FOUND:{option}")


def improved_consumer_dataflow(source: Path, option: str) -> dict[str, Any]:
    """Track the option path through loader calls into the loaded mapping.

    R46 only tainted direct aliases of args.<dest>; it did not taint variables
    assigned from calls such as payload = load_json(args.<dest>).  That caused
    required_keys=[] even when the loaded artifact is consumed in the same file.
    """
    text = source.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    dest = cli_dest(tree, option)
    needle = f"args.{dest}"

    tainted = set()
    origins: dict[str, str] = {}
    assignments: list[tuple[str, ast.AST, int]] = []

    for node in ast.walk(tree):
        target = None
        value = None
        if (
            isinstance(node, ast.Assign)
            and len(node.targets) == 1
            and isinstance(node.targets[0], ast.Name)
        ):
            target = node.targets[0].id
            value = node.value
        elif (
            isinstance(node, ast.AnnAssign)
            and isinstance(node.target, ast.Name)
            and node.value is not None
        ):
            target = node.target.id
            value = node.value
        if target and value is not None:
            assignments.append((target, value, int(getattr(node, "lineno", 0))))

    for target, value, _line in assignments:
        value_text = seg(text, value)
        if needle in value_text:
            tainted.add(target)
            origins[target] = value_text[:3000]

    changed = True
    while changed:
        changed = False
        for target, value, _line in assignments:
            if target in tainted:
                continue
            names = {
                n.id
                for n in ast.walk(value)
                if isinstance(n, ast.Name)
            }
            if names.intersection(tainted):
                tainted.add(target)
                origins[target] = seg(text, value)[:3000]
                changed = True

    keys = set()
    loader_calls = []
    relevant_calls = []
    excerpts = []

    for node in ast.walk(tree):
        node_text = seg(text, node)
        refs = (
            needle in node_text
            or any(
                re.search(r"\b" + re.escape(name) + r"\b", node_text)
                for name in tainted
            )
        )

        if isinstance(node, ast.Call) and refs:
            name = cname(node.func)
            rec = {
                "line": int(getattr(node, "lineno", 0)),
                "call": name,
                "text": node_text[:4500],
            }
            relevant_calls.append(rec)
            if any(
                token in name.lower()
                for token in ("json", "load", "read", "open")
            ):
                loader_calls.append(rec)

        if isinstance(node, ast.Subscript):
            base = node.value
            if isinstance(base, ast.Name) and base.id in tainted:
                key = lit(node.slice)
                if key:
                    keys.add(key)

        if (
            isinstance(node, ast.Call)
            and isinstance(node.func, ast.Attribute)
            and isinstance(node.func.value, ast.Name)
            and node.func.value.id in tainted
            and node.func.attr in {"get", "pop", "setdefault"}
            and node.args
        ):
            key = lit(node.args[0])
            if key:
                keys.add(key)

        if refs and isinstance(
            node,
            (ast.Assign, ast.AnnAssign, ast.If, ast.For, ast.Call),
        ):
            if node_text:
                excerpts.append({
                    "line": int(getattr(node, "lineno", 0)),
                    "text": node_text[:5000],
                })

    unique_excerpts = []
    seen = set()
    for rec in sorted(excerpts, key=lambda item: item["line"]):
        key = (rec["line"], rec["text"])
        if key in seen:
            continue
        seen.add(key)
        unique_excerpts.append(rec)

    return {
        "source": str(source.relative_to(PROJECT)),
        "source_sha256": sha(source),
        "option": option,
        "dest": dest,
        "tainted_variables": sorted(tainted),
        "taint_origins": origins,
        "required_keys": sorted(keys),
        "loader_calls": loader_calls,
        "relevant_calls": relevant_calls[:100],
        "use_excerpts": unique_excerpts[:120],
    }


def bridge_schema() -> dict[str, Any]:
    text = ESMFOLD_BRIDGE.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    dataclasses = []
    dict_keys = set()

    for node in tree.body:
        if not isinstance(node, ast.ClassDef):
            continue
        decorator_names = {
            cname(dec)
            for dec in node.decorator_list
        }
        if not any(name.endswith("dataclass") for name in decorator_names):
            continue
        fields = []
        for child in node.body:
            if isinstance(child, ast.AnnAssign) and isinstance(child.target, ast.Name):
                fields.append(child.target.id)
        dataclasses.append({
            "name": node.name,
            "fields": fields,
        })

    for node in ast.walk(tree):
        if isinstance(node, ast.Dict):
            for key_node in node.keys:
                value = lit(key_node)
                if value:
                    dict_keys.add(value)

    forbidden_hits = [
        token
        for token in (
            "esm-fold",
            "model.infer",
            ".infer(",
            "optimizer.step",
            "native_terminal_backup",
        )
        if token in text
    ]

    return {
        "path": esmfold_bridge_rel,
        "sha256": sha(ESMFOLD_BRIDGE),
        "dataclasses": dataclasses,
        "dict_keys": sorted(dict_keys),
        "forbidden_or_inference_hits": forbidden_hits,
    }


def source_inventory() -> list[dict[str, Any]]:
    rows = []
    for root in (
        PROJECT / "scripts/data",
        PROJECT / "scripts/run",
        PROJECT / "scripts/workers",
        PROJECT / "src/foldbindrl",
    ):
        if not root.exists():
            continue
        for path in root.rglob("*.py"):
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
                tree = ast.parse(text)
            except Exception:
                continue

            low = (
                str(path.relative_to(PROJECT))
                + "\n"
                + text
            ).lower()

            if not any(token in low for token in ("esmfold", "boltz", "complex_interface", "run_artifact")):
                continue

            dict_keys = set()
            cli = []
            write_sites = []
            call_names = set()

            for node in ast.walk(tree):
                if isinstance(node, ast.Dict):
                    for key_node in node.keys:
                        value = lit(key_node)
                        if value:
                            dict_keys.add(value)

                if isinstance(node, ast.Call):
                    call_names.add(cname(node.func))
                    if (
                        isinstance(node.func, ast.Attribute)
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
                        cli.append({
                            "line": int(node.lineno),
                            "options": options,
                            "required": kwargs.get("required") == "True",
                            "default": kwargs.get("default"),
                            "text": seg(text, node)[:2400],
                        })

                    name = cname(node.func)
                    if name.endswith(("write_text", "json.dump", "dump")):
                        write_sites.append({
                            "line": int(node.lineno),
                            "call": name,
                            "text": seg(text, node)[:4000],
                        })

            rows.append({
                "path": str(path.relative_to(PROJECT)),
                "source_sha256": sha(path),
                "dict_keys": sorted(dict_keys),
                "cli": cli,
                "write_sites": write_sites,
                "call_names": sorted(call_names),
                "safe": not any(token in text for token in FORBIDDEN),
                "forbidden_hits": [token for token in FORBIDDEN if token in text],
                "text": text,
            })
    return rows


def artifact_inventory(kind: str) -> list[dict[str, Any]]:
    terms = (
        ("esmfold", "esmfold_run_artifact", "esmfold-run-artifact")
        if kind == "esmfold"
        else ("boltz", "boltz2", "boltz_run_artifact", "boltz-run-artifact")
    )
    rows = []
    seen = set()
    scanned = 0

    for root in (
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    ):
        if not root.exists():
            continue

        for path in root.rglob("*.json"):
            if scanned >= 16000:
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

            low_path = str(path).lower()
            try:
                payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
            except Exception:
                continue
            if not isinstance(payload, dict):
                continue

            strings = recursive_strings(payload)
            blob = " ".join(
                (row["json_path"] + " " + row["value"]).lower()
                for row in strings[:5000]
            )

            if not (
                any(term in low_path for term in terms)
                or any(term in blob for term in terms)
            ):
                continue

            producer_records = []
            for row in strings:
                lp = row["json_path"].lower()
                lv = row["value"].lower()
                if (
                    any(
                        token in lp
                        for token in (
                            "producer",
                            "script",
                            "source",
                            "builder",
                            "runner",
                            "command",
                            "argv",
                        )
                    )
                    or ".py" in lv
                    or "scripts/" in lv
                    or "src/foldbindrl/" in lv
                ):
                    producer_records.append(row)

            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)

            rows.append({
                "path": key,
                "sha256": sha(path),
                "top_keys": sorted(payload.keys())[:400],
                "producer_records": producer_records[:250],
            })

    return rows[:400]


def historical_source_refs(source_rel: str) -> list[dict[str, Any]]:
    basename = Path(source_rel).name
    rows = []
    scanned = 0

    for root in (
        PROJECT / "scripts",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    ):
        if not root.exists():
            continue

        for path in root.rglob("*"):
            if scanned >= 12000:
                break
            scanned += 1
            try:
                if (
                    not path.is_file()
                    or path.stat().st_size > 8 * 1024 * 1024
                ):
                    continue
            except Exception:
                continue

            if path.suffix.lower() not in {
                ".sh", ".py", ".txt", ".md", ".log", ".json"
            }:
                continue

            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue

            if basename not in text:
                continue

            rows.append({
                "path": str(path.resolve()),
                "options": sorted(set(
                    re.findall(r"(?<!\w)(--[A-Za-z0-9][A-Za-z0-9_-]*)", text)
                )),
            })

    return rows[:160]


def rank_sources(
    *,
    kind: str,
    required_keys: set[str],
    sources: list[dict[str, Any]],
    artifacts: list[dict[str, Any]],
) -> list[dict[str, Any]]:
    ranked = []

    for src in sources:
        path_low = src["path"].lower()
        text_low = src["text"].lower()

        if kind == "esmfold":
            semantic_hit = (
                "esmfold" in path_low
                or "esmfold" in text_low
            )
        else:
            semantic_hit = (
                "boltz" in path_low
                or "boltz" in text_low
            )

        if not semantic_hit:
            continue

        provenance_hits = []
        for artifact in artifacts:
            for record in artifact["producer_records"]:
                value = record["value"].replace("\\", "/")
                if (
                    src["path"] in value
                    or Path(src["path"]).name in value
                ):
                    provenance_hits.append({
                        "artifact": artifact["path"],
                        "artifact_sha256": artifact["sha256"],
                        "json_path": record["json_path"],
                        "value": record["value"],
                    })

        schema_overlap = sorted(
            required_keys.intersection(src["dict_keys"])
        )

        history = historical_source_refs(src["path"])

        output_surface = bool(
            src["write_sites"]
            or any(
                any(
                    token in " ".join(arg["options"]).lower()
                    for token in ("output", "artifact", "result", "report")
                )
                for arg in src["cli"]
            )
        )

        inference_markers = []
        if kind == "esmfold":
            for token in (
                "esm-fold",
                "model.infer",
                ".infer(",
                "esmfoldresidentworkerclient",
                "predict_records(",
            ):
                if token in text_low:
                    inference_markers.append(token)
        else:
            for token in (
                "boltz",
                "subprocess",
                "popen",
                "predict",
            ):
                if token in text_low:
                    inference_markers.append(token)

        score = (
            len(provenance_hits) * 1000
            + len(schema_overlap) * 100
            + min(len(history), 20) * 10
            + (40 if output_surface else 0)
            + (20 if src["safe"] else -1000)
        )

        # For ESMFold, compatibility construction must not rerun inference.
        if kind == "esmfold" and inference_markers:
            score -= 1500

        ranked.append({
            "path": src["path"],
            "source_sha256": src["source_sha256"],
            "score": score,
            "safe": src["safe"],
            "forbidden_hits": src["forbidden_hits"],
            "schema_overlap": schema_overlap,
            "artifact_provenance_hits": provenance_hits,
            "historical_evidence": history,
            "output_surface": output_surface,
            "inference_markers": inference_markers,
            "cli": src["cli"],
            "write_sites": src["write_sites"],
            "dict_keys": src["dict_keys"],
        })

    ranked.sort(
        key=lambda rec: (
            -rec["score"],
            -len(rec["artifact_provenance_hits"]),
            -len(rec["schema_overlap"]),
            -len(rec["historical_evidence"]),
            rec["path"],
        )
    )
    return ranked


def select_exact(
    *,
    kind: str,
    ranked: list[dict[str, Any]],
    required_keys: set[str],
) -> tuple[dict[str, Any] | None, str | None]:
    if not ranked:
        return None, None

    top = ranked[0]
    second_score = ranked[1]["score"] if len(ranked) > 1 else -10**9

    if not top["safe"] or top["score"] <= second_score:
        return None, None

    if kind == "esmfold" and top["inference_markers"]:
        return None, None

    if top["artifact_provenance_hits"]:
        return top, "REAL_ARTIFACT_PROVENANCE"

    if required_keys and set(top["schema_overlap"]) == required_keys and top["historical_evidence"]:
        return top, "FULL_CONSUMER_SCHEMA_PLUS_HISTORICAL_EVIDENCE"

    return None, None


def bridge_can_form_schema(
    bridge: dict[str, Any],
    required_keys: set[str],
) -> dict[str, Any]:
    available = set(bridge["dict_keys"])
    for record in bridge["dataclasses"]:
        available.update(record["fields"])

    overlap = sorted(required_keys.intersection(available))
    missing = sorted(required_keys - available)

    return {
        "available_fields": sorted(available),
        "required_keys": sorted(required_keys),
        "overlap": overlap,
        "missing": missing,
        "direct_schema_coverage": (
            len(overlap) / len(required_keys)
            if required_keys
            else 0.0
        ),
        "inference_free": (
            len(bridge["forbidden_or_inference_hits"]) == 0
        ),
    }


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r46 = load(R46)
r45 = load(R45)
dynamic_auth = load(DYNAMIC_AUTH)
workplan = load(WORKPLAN)

if r46.get("status") != "PASS":
    raise AuditError("R46_NOT_PASS")
if r46.get("blockers") != [
    "CURRENT_RUN_ESMFOLD_COMPATIBILITY_PRODUCER_NOT_EXACTLY_RESOLVED",
    "CURRENT_RUN_BOLTZ_ARTIFACT_PRODUCER_NOT_EXACTLY_RESOLVED",
]:
    raise AuditError(
        "R46_BLOCKERS_DIFFER:"
        + json.dumps(r46.get("blockers"), sort_keys=True)
    )
if r46.get("monomer_output_contract_ready") is not True:
    raise AuditError("R46_MONOMER_OUTPUT_REGRESSED")
if r46.get("interface_output_contract_ready") is not True:
    raise AuditError("R46_INTERFACE_OUTPUT_REGRESSED")
if r46.get("validity_output_contract_ready") is not True:
    raise AuditError("R46_VALIDITY_OUTPUT_REGRESSED")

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
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if dynamic_auth.get("dynamic_artifact_provenance_chain_ready") is not True:
    raise AuditError("DYNAMIC_AUTH_NOT_READY")

# ------------------------------------------------------------------
# Repair R46 consumer-dataflow weakness.
# ------------------------------------------------------------------
esmfold_consumer = improved_consumer_dataflow(
    MONOMER,
    "--esmfold-run-artifact",
)
boltz_consumer = improved_consumer_dataflow(
    INTERFACE,
    "--boltz-run-artifact",
)

esmfold_required_keys = set(esmfold_consumer["required_keys"])
boltz_required_keys = set(boltz_consumer["required_keys"])

bridge = bridge_schema()
bridge_schema_coverage = bridge_can_form_schema(
    bridge,
    esmfold_required_keys,
)

sources = source_inventory()
esmfold_artifacts = artifact_inventory("esmfold")
boltz_artifacts = artifact_inventory("boltz")

esmfold_ranked = rank_sources(
    kind="esmfold",
    required_keys=esmfold_required_keys,
    sources=sources,
    artifacts=esmfold_artifacts,
)
boltz_ranked = rank_sources(
    kind="boltz",
    required_keys=boltz_required_keys,
    sources=sources,
    artifacts=boltz_artifacts,
)

esmfold_selected, esmfold_reason = select_exact(
    kind="esmfold",
    ranked=esmfold_ranked,
    required_keys=esmfold_required_keys,
)
boltz_selected, boltz_reason = select_exact(
    kind="boltz",
    ranked=boltz_ranked,
    required_keys=boltz_required_keys,
)

# If no existing inference-free ESMFold compatibility producer exists but the
# consumer schema is explicit, distinguish this from a generic unresolved
# producer. It means R47 needs a thin schema adapter around R41 resident PDB
# artifacts, not another ESMFold model execution path.
esmfold_thin_adapter_required = False
esmfold_contract_ready = False
esmfold_mode = ""

if esmfold_selected is not None:
    esmfold_contract_ready = True
    esmfold_mode = "EXISTING_INFERENCE_FREE_COMPATIBILITY_PRODUCER"
elif esmfold_required_keys:
    esmfold_thin_adapter_required = True
    esmfold_contract_ready = True
    esmfold_mode = "NEW_THIN_COMPATIBILITY_ADAPTER_REQUIRED"
else:
    esmfold_contract_ready = False
    esmfold_mode = "CONSUMER_SCHEMA_STILL_UNRESOLVED"

boltz_contract_ready = boltz_selected is not None

blockers = []

if not esmfold_contract_ready:
    blockers.append("ESMFOLD_RUN_ARTIFACT_CONSUMER_SCHEMA_NOT_RESOLVED")

if not boltz_contract_ready:
    blockers.append("CURRENT_RUN_BOLTZ_ARTIFACT_PRODUCER_NOT_EXACTLY_RESOLVED")

# Producer output contracts were already exact in R46 and remain frozen.
producer_outputs_ready = (
    r46.get("monomer_output_contract_ready") is True
    and r46.get("interface_output_contract_ready") is True
    and r46.get("validity_output_contract_ready") is True
)

if not producer_outputs_ready:
    blockers.append("DYNAMIC_PRODUCER_OUTPUT_CONTRACT_REGRESSION")

ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
fingerprint = None

if ready:
    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r46_shallow_consumer_dataflow": True,
        "dynamic_provenance_authority_sha256": dynamic_auth_sha,
        "real_workplan_sha256": workplan_sha,
        "esmfold_run_artifact_consumer_contract": esmfold_consumer,
        "boltz_run_artifact_consumer_contract": boltz_consumer,
        "esmfold_compatibility_mode": esmfold_mode,
        "esmfold_existing_compatibility_producer": esmfold_selected,
        "esmfold_existing_selection_reason": esmfold_reason,
        "esmfold_thin_adapter_required": esmfold_thin_adapter_required,
        "esmfold_resident_bridge": bridge,
        "esmfold_bridge_schema_coverage": bridge_schema_coverage,
        "boltz_run_artifact_producer": boltz_selected,
        "boltz_run_artifact_selection_reason": boltz_reason,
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
            "must_preserve_r46_dynamic_producer_output_contracts": True,
            "must_use_esmfold_compatibility_mode": esmfold_mode,
            "must_not_rerun_esmfold_in_compatibility_path": True,
            "must_bind_exact_boltz_run_artifact_producer": True,
            "must_bind_runtime_output_paths_nonexecuting_first": True,
            "must_add_nonexecuting_tests": True,
            "must_keep_real_execution_disabled_after_install": True,
            "must_not_use_gpu_or_models_during_install": True,
        },
        "next": (
            "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_"
            "ESMFOLD_BOLTZ_AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_"
            "WITH_NONEXECUTING_TESTS"
        ),
    }

    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    document = {
        **core,
        "contract_fingerprint": fingerprint,
    }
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
            raise AuditError(
                "CURRENT_RUN_ARTIFACT_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "CURRENT_RUN_ARTIFACT_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "CURRENT_RUN_ARTIFACT_AUTHORITY_FINAL_SHA_DIFFERS"
        )

classification = (
    "R46_SHALLOW_CONSUMER_DATAFLOW_REPAIRED_ESMFOLD_RUN_ARTIFACT_SCHEMA_"
    "RESOLVED_AS_EXISTING_INFERENCE_FREE_PRODUCER_OR_THIN_R41_RESIDENT_PDB_"
    "COMPATIBILITY_ADAPTER_BOLTZ_RUN_ARTIFACT_PRODUCER_EXACTLY_RESOLVED_"
    "DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_PRESERVED_CURRENT_RUN_ARTIFACT_"
    "AUTHORITY_FROZEN_READY_FOR_R47_NONEXECUTING_BINDING"
    if ready
    else
    "R46_R1_REPAIRED_CONSUMER_DATAFLOW_AUDIT_COMPLETED_BUT_ONE_OR_MORE_"
    "EXACT_CURRENT_RUN_ARTIFACT_PRODUCER_BLOCKERS_REMAIN"
)

next_stage = (
    "120F30E_R9F_C3_R8C13_R47_BACKUP_AND_BIND_CURRENT_RUN_ESMFOLD_"
    "BOLTZ_AND_DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_WITH_NONEXECUTING_TESTS"
    if ready
    else
    "120F30E_R9F_C3_R8C13_R46_R2_AUDIT_REMAINING_EXACT_CURRENT_RUN_"
    "ARTIFACT_PRODUCER_BLOCKERS"
)

result = {
    "stage": "120F30E_R9F_C3_R8C13_R46_R1",
    "status": "PASS",
    "classification": classification,
    "r46_validated": True,
    "r46_shallow_consumer_dataflow_confirmed": (
        r46.get("esmfold_run_artifact_consumer_contract", {}).get("required_keys") == []
        and r46.get("boltz_run_artifact_consumer_contract", {}).get("required_keys") == []
    ),
    "esmfold_consumer_contract": esmfold_consumer,
    "boltz_consumer_contract": boltz_consumer,
    "esmfold_consumer_required_key_count": len(esmfold_required_keys),
    "boltz_consumer_required_key_count": len(boltz_required_keys),
    "esmfold_resident_bridge_schema": bridge,
    "esmfold_bridge_schema_coverage": bridge_schema_coverage,
    "esmfold_producer_candidates": esmfold_ranked[:120],
    "boltz_producer_candidates": boltz_ranked[:120],
    "esmfold_compatibility_producer": esmfold_selected,
    "esmfold_compatibility_selection_reason": esmfold_reason,
    "esmfold_thin_adapter_required": esmfold_thin_adapter_required,
    "esmfold_compatibility_mode": esmfold_mode,
    "esmfold_contract_ready": esmfold_contract_ready,
    "boltz_run_artifact_producer": boltz_selected,
    "boltz_run_artifact_selection_reason": boltz_reason,
    "boltz_contract_ready": boltz_contract_ready,
    "dynamic_producer_output_contracts_ready": producer_outputs_ready,
    "current_run_artifact_contracts_ready": ready,
    "blockers": blockers,
    "current_run_artifact_authority_contract": (
        AUTH_CONTRACT if ready else None
    ),
    "current_run_artifact_fingerprint": fingerprint,
    "current_run_artifact_authority_sha256": authority_sha,
    "current_run_artifact_authority_path": (
        str(authority_path) if authority_path else None
    ),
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

def selected_path(rec: dict[str, Any] | None) -> str:
    return rec["path"] if rec else ""

def selected_sha(rec: dict[str, Any] | None) -> str:
    return rec["source_sha256"] if rec else ""

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R46_VALIDATED=true",
        f"R46_SHALLOW_CONSUMER_DATAFLOW_CONFIRMED={'true' if result['r46_shallow_consumer_dataflow_confirmed'] else 'false'}",
        f"ESMFOLD_CONSUMER_REQUIRED_KEY_COUNT={len(esmfold_required_keys)}",
        "ESMFOLD_CONSUMER_REQUIRED_KEYS="
        + json.dumps(sorted(esmfold_required_keys), separators=(",", ":")),
        f"BOLTZ_CONSUMER_REQUIRED_KEY_COUNT={len(boltz_required_keys)}",
        "BOLTZ_CONSUMER_REQUIRED_KEYS="
        + json.dumps(sorted(boltz_required_keys), separators=(",", ":")),
        f"ESMFOLD_BRIDGE_DIRECT_SCHEMA_COVERAGE={bridge_schema_coverage['direct_schema_coverage']}",
        "ESMFOLD_BRIDGE_SCHEMA_MISSING="
        + json.dumps(bridge_schema_coverage["missing"], separators=(",", ":")),
        f"ESMFOLD_COMPATIBILITY_PRODUCER={selected_path(esmfold_selected)}",
        f"ESMFOLD_COMPATIBILITY_PRODUCER_SHA256={selected_sha(esmfold_selected)}",
        f"ESMFOLD_COMPATIBILITY_SELECTION_REASON={esmfold_reason or ''}",
        f"ESMFOLD_THIN_ADAPTER_REQUIRED={'true' if esmfold_thin_adapter_required else 'false'}",
        f"ESMFOLD_COMPATIBILITY_MODE={esmfold_mode}",
        f"ESMFOLD_COMPATIBILITY_CONTRACT_READY={'true' if esmfold_contract_ready else 'false'}",
        f"BOLTZ_RUN_ARTIFACT_PRODUCER={selected_path(boltz_selected)}",
        f"BOLTZ_RUN_ARTIFACT_PRODUCER_SHA256={selected_sha(boltz_selected)}",
        f"BOLTZ_RUN_ARTIFACT_SELECTION_REASON={boltz_reason or ''}",
        f"BOLTZ_RUN_ARTIFACT_CONTRACT_READY={'true' if boltz_contract_ready else 'false'}",
        f"DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY={'true' if producer_outputs_ready else 'false'}",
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
    "######## REPAIRED ESMFOLD CONSUMER DATAFLOW ########\n"
    + json.dumps(esmfold_consumer, indent=2, sort_keys=True, default=str)
    + "\n\n######## REPAIRED BOLTZ CONSUMER DATAFLOW ########\n"
    + json.dumps(boltz_consumer, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD RESIDENT BRIDGE SCHEMA ########\n"
    + json.dumps(bridge, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD BRIDGE COVERAGE ########\n"
    + json.dumps(bridge_schema_coverage, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD PRODUCER RANKING ########\n"
    + json.dumps(esmfold_ranked[:120], indent=2, sort_keys=True, default=str)
    + "\n\n######## BOLTZ PRODUCER RANKING ########\n"
    + json.dumps(boltz_ranked[:120], indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R46_R1 FAILURE ====="
  tail -820 "$LOG"
  fail "$rc" "REPAIRED_CONSUMER_DATAFLOW_PRODUCER_LINEAGE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R46_VALIDATED|R46_SHALLOW_CONSUMER_DATAFLOW_CONFIRMED|ESMFOLD_CONSUMER_REQUIRED_KEY_COUNT|ESMFOLD_CONSUMER_REQUIRED_KEYS|BOLTZ_CONSUMER_REQUIRED_KEY_COUNT|BOLTZ_CONSUMER_REQUIRED_KEYS|ESMFOLD_BRIDGE_DIRECT_SCHEMA_COVERAGE|ESMFOLD_BRIDGE_SCHEMA_MISSING|ESMFOLD_COMPATIBILITY_PRODUCER|ESMFOLD_COMPATIBILITY_PRODUCER_SHA256|ESMFOLD_COMPATIBILITY_SELECTION_REASON|ESMFOLD_THIN_ADAPTER_REQUIRED|ESMFOLD_COMPATIBILITY_MODE|ESMFOLD_COMPATIBILITY_CONTRACT_READY|BOLTZ_RUN_ARTIFACT_PRODUCER|BOLTZ_RUN_ARTIFACT_PRODUCER_SHA256|BOLTZ_RUN_ARTIFACT_SELECTION_REASON|BOLTZ_RUN_ARTIFACT_CONTRACT_READY|DYNAMIC_PRODUCER_OUTPUT_CONTRACTS_READY|CURRENT_RUN_ARTIFACT_CONTRACTS_READY|BLOCKERS|CURRENT_RUN_ARTIFACT_AUTHORITY_CONTRACT|CURRENT_RUN_ARTIFACT_FINGERPRINT|CURRENT_RUN_ARTIFACT_AUTHORITY_SHA256|CURRENT_RUN_ARTIFACT_AUTHORITY|CURRENT_RUN_ARTIFACT_AUTHORITY_CREATED|CURRENT_RUN_ARTIFACTS_BOUND|PRODUCER_RUNTIME_OUTPUTS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
