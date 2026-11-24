#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R1"
TMP_ROOT="/tmp/a_x"

R44_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_dynamic_artifact_producer_chain.json"
R44_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_audit_exact_dynamic_artifact_producer_chain_from_resident_pdb_to_terminal_inputs.sh"
R44_SCRIPT_SHA="12a0247429fb36250567d50bf4e28c5a02cbe8858e3105cbf9e90f6008a18afb"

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

ENTRYPOINT="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_SHA="b64db4fe6ee6acf599fd1023c300074cd192454d1ff4d3efaee0b09d750fe082"

POST_ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_SHA="b7473cd64fa3dcf8f749973ad0635b1af13c3ff9359b62cc3ccf330bcb067acd"

PRIMARY_REL="scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
PRIMARY="$PROJECT/$PRIMARY_REL"
PRIMARY_SHA="8ec703d5197fcfe3ea270d8d3dd7be9f6567c616cea7ddf204fa00630377b2fc"

REPORT="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance.json"
DETAILS="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance.txt"
LOG="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_dynamic_provenance_excerpts.txt"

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
  "$R44_REPORT" "$R44_SCRIPT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" "$CORRECTED" "$ESMFOLD_AUTH" \
  "$WORKPLAN" "$PREEXEC" "$MINCFG" "$ENTRYPOINT" "$POST_ADAPTER" "$PRIMARY"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R44_SCRIPT" | grep -q "^${R44_SCRIPT_SHA}  " || fail 120 "R44_SCRIPT_SHA_DIFFERS"
sha256sum "$LEGACY_AUTH" | grep -q "^${LEGACY_AUTH_SHA}  " || fail 120 "LEGACY_AUTH_SHA_DIFFERS"
sha256sum "$RUNTIME_AUTH" | grep -q "^${RUNTIME_AUTH_SHA}  " || fail 120 "RUNTIME_AUTH_SHA_DIFFERS"
sha256sum "$ENTRY_AUTH" | grep -q "^${ENTRY_AUTH_SHA}  " || fail 120 "ENTRY_AUTH_SHA_DIFFERS"
sha256sum "$CORRECTED" | grep -q "^${CORRECTED_SHA}  " || fail 120 "CORRECTED_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTH" | grep -q "^${ESMFOLD_AUTH_SHA}  " || fail 120 "ESMFOLD_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_SHA}  " || fail 120 "ENTRYPOINT_SHA_DIFFERS"
sha256sum "$POST_ADAPTER" | grep -q "^${POST_ADAPTER_SHA}  " || fail 120 "POST_ADAPTER_SHA_DIFFERS"
sha256sum "$PRIMARY" | grep -q "^${PRIMARY_SHA}  " || fail 120 "PRIMARY_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R44_REPORT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_AUTH" "$RUNTIME_AUTH_SHA" \
  "$ENTRY_AUTH" "$ENTRY_AUTH_SHA" \
  "$CORRECTED" "$CORRECTED_SHA" \
  "$ESMFOLD_AUTH" "$ESMFOLD_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_SHA" \
  "$PRIMARY" "$PRIMARY_REL" "$PRIMARY_SHA" \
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
    project_s, r44_s, r43_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_s, entry_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    entrypoint_s, entrypoint_sha,
    post_s, post_sha,
    primary_s, primary_rel, primary_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R44 = Path(r44_s).resolve()
R43 = Path(r43_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY = Path(entry_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
POST = Path(post_s).resolve()
PRIMARY = Path(primary_s).resolve()
PRIMARY_REL = primary_rel
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = (
    "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"
)

ROLE_NAMES = (
    "portfolio",
    "monomer_gate",
    "validity_gate",
    "interface_evidence",
)

ROLE_TERMS = {
    "portfolio": (
        "mcts_portfolio",
        "terminal_candidate_portfolio",
        "candidate_portfolio",
        "portfolio_artifact",
        "portfolio",
    ),
    "monomer_gate": (
        "mcts_portfolio_monomer_gate",
        "production_monomer_gate",
        "monomer_gate",
        "monomer-gate",
    ),
    "validity_gate": (
        "mcts_portfolio_complex_validity",
        "complex_validity_gate",
        "validity_gate",
        "validity-gate",
        "validity",
    ),
    "interface_evidence": (
        "mcts_portfolio_complex_interface_evidence",
        "complex_interface_evidence",
        "interface_evidence",
        "interface-evidence",
    ),
}

EXPECTED_PRODUCER_BASENAME_HINTS = {
    "portfolio": (
        "build_mcts_terminal_candidate_portfolio.py",
        "build_mcts_portfolio",
        "portfolio",
    ),
    "monomer_gate": (
        "evaluate_mcts_portfolio_monomer_gate.py",
        "evaluate_production_monomer_gate.py",
        "monomer_gate",
    ),
    "validity_gate": (
        "validity",
        "complex_validity",
    ),
    "interface_evidence": (
        "interface_evidence",
        "complex_interface",
    ),
}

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


def literal(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None


def call_name(node: ast.AST) -> str:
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


def segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    return (ast.get_source_segment(text, node) or "").strip()


def string_keys(node: ast.AST) -> set[str]:
    out = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Dict):
            for key in sub.keys:
                value = literal(key)
                if value:
                    out.add(value)
        elif isinstance(sub, ast.Subscript):
            value = literal(sub.slice)
            if value:
                out.add(value)
        elif (
            isinstance(sub, ast.Call)
            and isinstance(sub.func, ast.Attribute)
            and sub.func.attr in {"get", "pop", "setdefault"}
            and sub.args
        ):
            value = literal(sub.args[0])
            if value:
                out.add(value)
    return out


def parse_cli(text: str, tree: ast.AST) -> list[dict[str, Any]]:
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
            if isinstance(arg, ast.Constant)
            and isinstance(arg.value, str)
        ]
        kwargs = {
            kw.arg: segment(text, kw.value)
            for kw in node.keywords
            if kw.arg
        }
        dest = None
        if options:
            longs = [
                value
                for value in options
                if value.startswith("--")
            ]
            basis = longs[0] if longs else options[0]
            dest = basis.lstrip("-").replace("-", "_")

        rows.append(
            {
                "line": int(node.lineno),
                "options": options,
                "dest": dest,
                "required": kwargs.get("required") == "True",
                "default": kwargs.get("default"),
                "text": segment(text, node)[:2200],
            }
        )
    return rows


def option_name(arg: Mapping[str, Any]) -> str | None:
    options = arg.get("options") or []
    longs = [
        value
        for value in options
        if isinstance(value, str)
        and value.startswith("--")
    ]
    if longs:
        return longs[0]
    return options[0] if options else None


def module_name(path: Path) -> str:
    rel = path.relative_to(PROJECT)
    parts = list(rel.parts)
    if parts[0] == "src":
        parts = parts[1:]
    if parts[-1].endswith(".py"):
        parts[-1] = parts[-1][:-3]
    return ".".join(parts)


def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    try:
        tree = ast.parse(text)
    except Exception:
        return {
            "path": str(path.relative_to(PROJECT)),
            "sha256": sha(path),
            "parse_error": True,
        }

    cli = parse_cli(text, tree)
    low = (
        str(path.relative_to(PROJECT))
        + "\n"
        + text
    ).lower()

    role_hits = {
        role: [
            term
            for term in ROLE_TERMS[role]
            if term in low
        ]
        for role in ROLE_NAMES
    }

    output_surface = bool(
        any(
            any(
                token in (
                    (arg.get("dest") or "")
                    + " "
                    + " ".join(arg.get("options") or [])
                ).lower()
                for token in (
                    "output",
                    "artifact",
                    "result",
                    "report",
                    "cache",
                )
            )
            for arg in cli
        )
        or any(
            call_name(node.func).endswith(
                ("write_text", "dump", "dumps")
            )
            for node in ast.walk(tree)
            if isinstance(node, ast.Call)
        )
    )

    return {
        "path": str(path.relative_to(PROJECT)),
        "module": module_name(path),
        "sha256": sha(path),
        "parse_error": False,
        "keys": sorted(string_keys(tree)),
        "cli": cli,
        "role_hits": role_hits,
        "output_surface": output_surface,
        "safe": not any(token in text for token in FORBIDDEN),
        "forbidden_hits": [
            token
            for token in FORBIDDEN
            if token in text
        ],
    }


def scan_source_profiles() -> dict[str, dict[str, Any]]:
    profiles = {}
    roots = (
        PROJECT / "scripts/data",
        PROJECT / "scripts/run",
        PROJECT / "src/foldbindrl",
    )
    for root in roots:
        for path in root.rglob("*.py"):
            rec = source_profile(path.resolve())
            if not rec.get("parse_error"):
                profiles[rec["path"]] = rec
    return profiles


def recursive_string_records(
    obj: Any,
    path: str = "",
) -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(
                recursive_string_records(value, child)
            )
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:4000]):
            child = f"{path}[{index}]"
            rows.extend(
                recursive_string_records(value, child)
            )
    elif isinstance(obj, str):
        rows.append(
            {
                "json_path": path,
                "value": obj,
            }
        )
    return rows


def path_records_from_json(
    obj: dict[str, Any],
    label: str,
) -> list[dict[str, Any]]:
    out = []
    for row in recursive_string_records(obj):
        value = row["value"].strip()
        if not value or len(value) > 4096:
            continue

        candidates = []
        if value.startswith("/"):
            candidates.append(Path(value))
        elif (
            "/" in value
            and not value.startswith("http")
            and not value.startswith("sha256:")
        ):
            candidates.append(PROJECT / value)

        for candidate in candidates:
            try:
                exists = candidate.exists()
            except Exception:
                exists = False
            if not exists:
                continue
            out.append(
                {
                    "source": label,
                    "json_path": row["json_path"],
                    "value": value,
                    "resolved_path": str(
                        candidate.resolve()
                    ),
                    "is_file": candidate.is_file(),
                    "is_dir": candidate.is_dir(),
                    "sha256": (
                        sha(candidate)
                        if candidate.is_file()
                        and candidate.stat().st_size
                        <= 100 * 1024 * 1024
                        else None
                    ),
                }
            )
            break
    return out


def artifact_metadata(
    path: Path,
) -> dict[str, Any] | None:
    try:
        if (
            not path.is_file()
            or path.suffix.lower() != ".json"
            or path.stat().st_size > 30 * 1024 * 1024
        ):
            return None
        payload = json.loads(
            path.read_text(
                encoding="utf-8",
                errors="ignore",
            )
        )
    except Exception:
        return None
    if not isinstance(payload, dict):
        return None

    strings = recursive_string_records(payload)
    producer_strings = []
    for row in strings:
        low_path = row["json_path"].lower()
        low_val = row["value"].lower()
        if any(
            token in low_path
            for token in (
                "producer",
                "script",
                "source",
                "command",
                "argv",
                "generator",
                "builder",
                "evaluator",
            )
        ) or any(
            token in low_val
            for token in (
                ".py",
                "scripts/data/",
                "scripts/run/",
            )
        ):
            producer_strings.append(row)

    return {
        "path": str(path.resolve()),
        "sha256": sha(path),
        "top_keys": sorted(payload.keys())[:160],
        "producer_strings": producer_strings[:100],
        "size_bytes": path.stat().st_size,
    }


def role_artifacts(
    role: str,
) -> list[dict[str, Any]]:
    roots = (
        PROJECT / "cache",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    )
    terms = ROLE_TERMS[role]
    rows = []
    seen = set()
    scanned = 0

    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
            if scanned >= 5000:
                break
            scanned += 1
            low = str(path).lower().replace("-", "_")
            if not any(
                term.replace("-", "_") in low
                for term in terms
            ):
                continue
            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)
            meta = artifact_metadata(path)
            if meta:
                rows.append(meta)

    rows.sort(
        key=lambda rec: (
            -len(rec["producer_strings"]),
            rec["path"],
        )
    )
    return rows[:100]


def source_test_evidence(
    profile: dict[str, Any],
) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []
    stem = Path(profile["path"]).stem
    module = profile.get("module") or ""
    rows = []
    for path in root.rglob("*.py"):
        text = path.read_text(
            encoding="utf-8",
            errors="ignore",
        )
        if stem not in text and module not in text:
            continue
        rows.append(
            {
                "path": str(path.relative_to(PROJECT)),
                "sha256": sha(path),
                "assertion_count": sum(
                    1
                    for line in text.splitlines()
                    if line.strip().startswith("assert ")
                    or "pytest.raises" in line
                ),
            }
        )
    return rows[:50]


def historical_invocations(
    source_path: Path,
) -> list[dict[str, Any]]:
    basename = source_path.name
    module = module_name(source_path)
    roots = (
        PROJECT / "scripts",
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
        for path in root.rglob("*"):
            if scanned >= 6000:
                break
            scanned += 1
            try:
                if (
                    not path.is_file()
                    or path.resolve()
                    == source_path.resolve()
                    or path.stat().st_size
                    > 4 * 1024 * 1024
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
            if basename not in text and module not in text:
                continue

            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)

            options = sorted(
                set(
                    re.findall(
                        r"(?<!\w)(--[A-Za-z0-9][A-Za-z0-9_-]*)",
                        text,
                    )
                )
            )
            rows.append(
                {
                    "path": key,
                    "options": options,
                    "basename_hit": basename in text,
                    "module_hit": module in text,
                }
            )

    return rows[:100]


def consumer_contract() -> dict[str, Any]:
    text = PRIMARY.read_text(
        encoding="utf-8",
        errors="ignore",
    )
    tree = ast.parse(text)
    cli = parse_cli(text, tree)
    option_map = {
        "portfolio": "--portfolio-artifact",
        "monomer_gate": "--monomer-gate-artifact",
        "validity_gate": "--validity-gate-artifact",
        "interface_evidence": "--interface-evidence-artifact",
    }
    result = {}

    assignments = {}
    for node in ast.walk(tree):
        if (
            isinstance(node, ast.Assign)
            and len(node.targets) == 1
            and isinstance(node.targets[0], ast.Name)
        ):
            assignments[
                node.targets[0].id
            ] = node.value

    for role, option in option_map.items():
        arg = next(
            (
                record
                for record in cli
                if option in record["options"]
            ),
            None,
        )
        dest = arg["dest"] if arg else None
        aliases = set()
        if dest:
            needle = f"args.{dest}"
            for var, expr in assignments.items():
                if needle in segment(text, expr):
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

        role_keys = set()
        for node in ast.walk(tree):
            if (
                isinstance(node, ast.Subscript)
                and isinstance(node.value, ast.Name)
                and node.value.id in aliases
            ):
                value = literal(node.slice)
                if value:
                    role_keys.add(value)
            elif (
                isinstance(node, ast.Call)
                and isinstance(node.func, ast.Attribute)
                and isinstance(node.func.value, ast.Name)
                and node.func.value.id in aliases
                and node.func.attr
                in {"get", "pop", "setdefault"}
                and node.args
            ):
                value = literal(node.args[0])
                if value:
                    role_keys.add(value)

        result[role] = {
            "option": option,
            "dest": dest,
            "aliases": sorted(aliases),
            "keys": sorted(role_keys),
        }

    return result


def exact_producer_source_evidence(
    role: str,
    profiles: dict[str, dict[str, Any]],
    artifacts: list[dict[str, Any]],
) -> dict[str, Any]:
    scores = defaultdict(
        lambda: {
            "artifact_provenance_hits": [],
            "filename_hits": [],
            "schema_hits": [],
            "test_evidence": [],
            "historical_invocations": [],
        }
    )

    # 1) Artifact-embedded source/script provenance is strongest.
    for artifact in artifacts:
        for row in artifact["producer_strings"]:
            value = row["value"]
            normalized = value.replace("\\", "/")
            for path, profile in profiles.items():
                if (
                    path in normalized
                    or Path(path).name
                    in normalized
                ):
                    scores[path][
                        "artifact_provenance_hits"
                    ].append(
                        {
                            "artifact": artifact["path"],
                            "json_path": row["json_path"],
                            "value": value,
                        }
                    )

    # 2) Filename/role candidates.
    for path, profile in profiles.items():
        low = path.lower()
        hits = [
            hint
            for hint in EXPECTED_PRODUCER_BASENAME_HINTS[role]
            if hint in low
        ]
        if hits:
            scores[path]["filename_hits"] = hits

    # 3) Real artifact top-key overlap with source string keys.
    consumer = consumer_contract()[role]
    consumer_keys = set(consumer["keys"])
    real_keys = set()
    for artifact in artifacts:
        real_keys.update(artifact["top_keys"])

    target_keys = consumer_keys | real_keys
    for path, profile in profiles.items():
        overlap = sorted(
            target_keys.intersection(
                set(profile["keys"])
            )
        )
        if overlap:
            scores[path]["schema_hits"] = overlap

    # 4) Tests/history are supporting evidence.
    for path in list(scores):
        profile = profiles.get(path)
        if profile is None:
            continue
        scores[path]["test_evidence"] = (
            source_test_evidence(profile)
        )
        scores[path]["historical_invocations"] = (
            historical_invocations(
                PROJECT / path
            )
        )

    ranked = []
    for path, evidence in scores.items():
        profile = profiles.get(path)
        if profile is None:
            continue

        provenance_count = len(
            evidence["artifact_provenance_hits"]
        )
        filename_count = len(
            evidence["filename_hits"]
        )
        schema_count = len(
            evidence["schema_hits"]
        )
        tests_count = len(
            evidence["test_evidence"]
        )
        history_count = len(
            evidence["historical_invocations"]
        )

        score = (
            provenance_count * 100
            + filename_count * 20
            + min(schema_count, 20) * 4
            + min(tests_count, 10) * 3
            + min(history_count, 10) * 2
            + (8 if profile["output_surface"] else 0)
            + (5 if profile["safe"] else -100)
        )

        # Final terminal consumer is never a producer.
        if path == PRIMARY_REL:
            score -= 500

        ranked.append(
            {
                "path": path,
                "source_sha256": profile["sha256"],
                "score": score,
                "safe": profile["safe"],
                "forbidden_hits": profile["forbidden_hits"],
                "cli": profile["cli"],
                "keys": profile["keys"],
                "output_surface": profile["output_surface"],
                **evidence,
            }
        )

    ranked.sort(
        key=lambda rec: (
            -rec["score"],
            -len(rec["artifact_provenance_hits"]),
            -len(rec["historical_invocations"]),
            rec["path"],
        )
    )

    selected = None
    reason = None

    if ranked:
        top = ranked[0]
        second_score = (
            ranked[1]["score"]
            if len(ranked) > 1
            else -10**9
        )
        has_strong_provenance = bool(
            top["artifact_provenance_hits"]
        )
        has_multi_support = sum(
            bool(top[key])
            for key in (
                "filename_hits",
                "schema_hits",
                "test_evidence",
                "historical_invocations",
            )
        ) >= 2

        if (
            top["safe"]
            and top["score"] > second_score
            and (
                has_strong_provenance
                or has_multi_support
            )
        ):
            selected = top
            reason = (
                "ARTIFACT_PROVENANCE"
                if has_strong_provenance
                else "MULTI_SOURCE_CORROBORATION"
            )

    return {
        "ranked": ranked[:60],
        "selected": selected,
        "selection_reason": reason,
    }


def cli_dependency_resolution(
    role: str,
    selected: dict[str, Any] | None,
    role_sources: dict[str, dict[str, Any] | None],
) -> dict[str, Any] | None:
    if selected is None:
        return None

    dependencies = []
    unresolved = []

    for arg in selected["cli"]:
        option = option_name(arg)
        dest = (arg.get("dest") or "").lower()
        blob = " ".join(
            [
                option or "",
                dest,
                arg.get("default") or "",
                arg.get("text") or "",
            ]
        ).lower()

        resolution = None

        if any(
            token in blob
            for token in (
                "output",
                "out-dir",
                "outdir",
                "result",
                "report",
                "cache-out",
            )
        ):
            resolution = "RUNTIME_OUTPUT"

        # Portfolio is upstream base, not downstream of resident PDB.
        if resolution is None and any(
            token in blob
            for token in (
                "portfolio",
                "candidate",
            )
        ):
            resolution = "UPSTREAM_PORTFOLIO_BASE"

        if resolution is None and any(
            token in blob
            for token in (
                "pdb",
                "esmfold",
                "structure",
            )
        ):
            resolution = (
                "R41_RESIDENT_PDB_OR_COMPATIBILITY_MANIFEST"
            )

        if resolution is None and any(
            token in blob
            for token in (
                "workplan",
                "terminal-workplan",
            )
        ):
            resolution = "R43_REAL_WORKPLAN"

        if resolution is None:
            for other_role, other in role_sources.items():
                if (
                    other_role == role
                    or other is None
                ):
                    continue
                if any(
                    term in blob
                    for term in ROLE_TERMS[other_role]
                ):
                    resolution = (
                        "SELECTED_PRODUCER_OUTPUT:"
                        + other_role
                    )
                    break

        if resolution is None and any(
            token in blob
            for token in (
                "project",
                "receptor",
                "target",
                "anchor",
                "dssp",
                "mkdssp",
                "boltz",
                "physics",
                "pyrosetta",
                "config",
                "authority",
                "cache",
                "msa",
            )
        ):
            resolution = (
                "R42_FROZEN_STATIC_DEPENDENCY"
            )

        if (
            resolution is None
            and not arg["required"]
        ):
            resolution = "OPTIONAL"

        rec = {
            "option": option,
            "dest": arg.get("dest"),
            "required": arg["required"],
            "resolution": resolution,
        }
        dependencies.append(rec)
        if (
            arg["required"]
            and resolution is None
        ):
            unresolved.append(rec)

    return {
        "dependencies": dependencies,
        "unresolved_required": unresolved,
    }


def find_upstream_portfolio_artifact(
    documents: list[
        tuple[str, dict[str, Any]]
    ],
) -> list[dict[str, Any]]:
    rows = []
    for label, document in documents:
        for record in recursive_string_records(
            document
        ):
            low_path = record["json_path"].lower()
            low_value = record["value"].lower()
            if "portfolio" not in (
                low_path + " " + low_value
            ):
                continue

            value = record["value"].strip()
            candidate_paths = []
            if value.startswith("/"):
                candidate_paths.append(
                    Path(value)
                )
            elif (
                "/" in value
                and not value.startswith("http")
            ):
                candidate_paths.append(
                    PROJECT / value
                )

            for candidate in candidate_paths:
                if not candidate.is_file():
                    continue
                rows.append(
                    {
                        "source": label,
                        "json_path":
                            record["json_path"],
                        "path":
                            str(candidate.resolve()),
                        "sha256": sha(candidate),
                    }
                )
    # Deduplicate.
    unique = {}
    for row in rows:
        unique[
            (
                row["source"],
                row["json_path"],
                row["path"],
            )
        ] = row
    return list(unique.values())


# ------------------------------------------------------------------
# Preconditions and correction of R44 role semantics.
# ------------------------------------------------------------------
r44 = load(R44)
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
    raise AuditError("R44_NOT_PASS")

expected_blockers = {
    "PORTFOLIO_PRODUCER_NOT_UNIQUELY_RESOLVED",
    "MONOMER_GATE_PRODUCER_REQUIRED_INPUTS_UNRESOLVED",
    "VALIDITY_GATE_PRODUCER_NOT_UNIQUELY_RESOLVED",
    "INTERFACE_EVIDENCE_PRODUCER_NOT_UNIQUELY_RESOLVED",
}
if set(r44.get("blockers", [])) != expected_blockers:
    raise AuditError(
        "R44_BLOCKERS_DIFFER:"
        + json.dumps(
            r44.get("blockers"),
            sort_keys=True,
        )
    )

if r43.get("status") != "PASS":
    raise AuditError("R43_NOT_PASS")

for key in (
    "legacy_file_artifact_invocation_contract_bound",
    "static_terminal_dependencies_bound",
    "resident_client_factory_bound",
    "post_esmfold_downstream_adapter_bound",
):
    if r43.get(key) is not True:
        raise AuditError(
            f"R43_REQUIRED_PROOF_FALSE:{key}"
        )

for key in (
    "legacy_file_artifact_invocation_executed",
    "dynamic_artifact_producers_bound",
    "resident_client_started",
    "real_terminal_execution_allowed",
    "first_real_smoke_allowed",
):
    if r43.get(key) is not False:
        raise AuditError(
            f"R43_EXPECTED_FALSE:{key}"
        )

for path, expected, label in (
    (LEGACY, legacy_sha, "LEGACY"),
    (RUNTIME, runtime_sha, "RUNTIME"),
    (ENTRY, entry_sha, "ENTRY"),
    (CORRECTED, corrected_sha, "CORRECTED"),
    (ESMFOLD, esmfold_sha, "ESMFOLD"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (POST, post_sha, "POST_ADAPTER"),
    (PRIMARY, primary_sha, "PRIMARY"),
):
    if sha(path) != expected:
        raise AuditError(
            f"{label}_SHA_DIFFERS"
        )

if (
    legacy.get("contract")
    != "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1"
):
    raise AuditError(
        "LEGACY_AUTH_CONTRACT_DIFFERS"
    )
if (
    runtime.get("contract")
    != "controlled-terminal-only-runtime-binding-contract-v1"
):
    raise AuditError(
        "RUNTIME_AUTH_CONTRACT_DIFFERS"
    )
if (
    entry.get(
        "production_execution_allowed_yet"
    )
    is not False
):
    raise AuditError(
        "ENTRY_AUTH_ALREADY_EXECUTING"
    )
if (
    corrected.get("execution_allowed_yet")
    is not False
):
    raise AuditError(
        "CORRECTED_BINDING_ALREADY_EXECUTING"
    )
if (
    esmfold.get("contract")
    != "esmfold-resident-worker-authority-v3"
):
    raise AuditError(
        "ESMFOLD_AUTH_CONTRACT_DIFFERS"
    )
if (
    mincfg.get(
        "learning_cycle_config_allowed"
    )
    is not False
):
    raise AuditError(
        "MINCFG_LEARNING_CYCLE_ALLOWED"
    )
if (
    not isinstance(
        workplan.get("candidates"),
        list,
    )
    or len(workplan["candidates"]) != 41
):
    raise AuditError(
        "WORKPLAN_RECORD_COUNT_DIFFERS"
    )

profiles = scan_source_profiles()
consumer = consumer_contract()

artifacts = {
    role: role_artifacts(role)
    for role in ROLE_NAMES
}

producer_evidence = {
    role: exact_producer_source_evidence(
        role,
        profiles,
        artifacts[role],
    )
    for role in ROLE_NAMES
}

# Portfolio is upstream candidate identity/state evidence, not a post-PDB
# producer.  Resolve a real immutable portfolio artifact from existing frozen
# authorities/workplan/provenance before considering source producers.
portfolio_base_evidence = (
    find_upstream_portfolio_artifact(
        [
            ("WORKPLAN", workplan),
            ("PREEXEC", preexec),
            ("LEGACY_AUTH", legacy),
            ("RUNTIME_AUTH", runtime),
            ("R43_REPORT", r43),
        ]
    )
)

portfolio_upstream_base_ready = (
    len(portfolio_base_evidence) > 0
)

selected = {
    role: producer_evidence[role][
        "selected"
    ]
    for role in ROLE_NAMES
}

# Do not require a downstream portfolio producer when exact upstream base
# evidence exists.
portfolio_role_mode = (
    "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE"
    if portfolio_upstream_base_ready
    else "PRODUCER_REQUIRED"
)

role_sources_for_dependencies = {
    role: selected[role]
    for role in ROLE_NAMES
}

dependencies = {
    role: cli_dependency_resolution(
        role,
        selected[role],
        role_sources_for_dependencies,
    )
    for role in ROLE_NAMES
}

# Determine whether monomer's unresolved ESMFold/PDB input is actually a
# compatibility-manifest requirement rather than missing resident geometry.
monomer_compatibility_manifest_required = False
monomer_unresolved_after_compatibility = []
if dependencies["monomer_gate"] is not None:
    for rec in dependencies[
        "monomer_gate"
    ]["unresolved_required"]:
        option_blob = (
            (rec["option"] or "")
            + " "
            + (rec["dest"] or "")
        ).lower()
        if any(
            token in option_blob
            for token in (
                "esmfold",
                "pdb",
                "structure",
            )
        ):
            monomer_compatibility_manifest_required = True
        else:
            monomer_unresolved_after_compatibility.append(
                rec
            )

# Corrected graph semantics:
# portfolio is upstream base;
# resident PDB enters monomer;
# validity/interface may depend on earlier artifacts/static/Boltz.
graph_edges = []
if portfolio_upstream_base_ready:
    graph_edges.append(
        {
            "from": "upstream_portfolio_base",
            "to": "portfolio",
            "evidence_count":
                len(portfolio_base_evidence),
        }
    )

for role, audit in dependencies.items():
    if audit is None:
        continue
    for rec in audit["dependencies"]:
        resolution = rec["resolution"]
        if resolution == "UPSTREAM_PORTFOLIO_BASE":
            graph_edges.append(
                {
                    "from": "portfolio",
                    "to": role,
                    "option": rec["option"],
                }
            )
        elif resolution == "R41_RESIDENT_PDB_OR_COMPATIBILITY_MANIFEST":
            graph_edges.append(
                {
                    "from": "resident_pdb",
                    "to": role,
                    "option": rec["option"],
                }
            )
        elif resolution == "R43_REAL_WORKPLAN":
            graph_edges.append(
                {
                    "from": "real_workplan",
                    "to": role,
                    "option": rec["option"],
                }
            )
        elif resolution == "R42_FROZEN_STATIC_DEPENDENCY":
            graph_edges.append(
                {
                    "from": "static_dependency",
                    "to": role,
                    "option": rec["option"],
                }
            )
        elif (
            isinstance(resolution, str)
            and resolution.startswith(
                "SELECTED_PRODUCER_OUTPUT:"
            )
        ):
            graph_edges.append(
                {
                    "from":
                        resolution.split(":", 1)[1],
                    "to": role,
                    "option": rec["option"],
                }
            )

reachable = {
    "upstream_portfolio_base",
    "resident_pdb",
    "real_workplan",
    "static_dependency",
}
changed = True
while changed:
    changed = False
    for edge in graph_edges:
        if (
            edge["from"] in reachable
            and edge["to"] not in reachable
        ):
            reachable.add(edge["to"])
            changed = True

blockers = []

if not portfolio_upstream_base_ready:
    if selected["portfolio"] is None:
        blockers.append(
            "UPSTREAM_PORTFOLIO_BASE_NOT_RESOLVED_AND_NO_UNIQUE_PORTFOLIO_PRODUCER"
        )

for role in (
    "monomer_gate",
    "validity_gate",
    "interface_evidence",
):
    if selected[role] is None:
        blockers.append(
            role.upper()
            + "_PRODUCER_NOT_EXACTLY_RESOLVED"
        )
    elif not selected[role]["safe"]:
        blockers.append(
            role.upper()
            + "_PRODUCER_NOT_SAFE"
        )

# Required-input blockers after accepting exact R41 resident-PDB compatibility
# semantics for monomer.
for role in (
    "validity_gate",
    "interface_evidence",
):
    audit = dependencies[role]
    if (
        audit is not None
        and audit["unresolved_required"]
    ):
        blockers.append(
            role.upper()
            + "_PRODUCER_REQUIRED_INPUTS_UNRESOLVED"
        )

if monomer_unresolved_after_compatibility:
    blockers.append(
        "MONOMER_GATE_REQUIRED_INPUTS_UNRESOLVED_BEYOND_RESIDENT_PDB_COMPATIBILITY"
    )

required_nodes = {
    "portfolio",
    "monomer_gate",
    "validity_gate",
    "interface_evidence",
}
if not required_nodes.issubset(reachable):
    blockers.append(
        "CORRECTED_TERMINAL_ARTIFACT_GRAPH_NOT_FULLY_REACHABLE"
    )

producer_chain_ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
authority_fingerprint = None

if producer_chain_ready:
    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r44_heuristic_dynamic_producer_role_semantics":
            True,
        "legacy_invocation_authority_sha256":
            legacy_sha,
        "runtime_binding_authority_sha256":
            runtime_sha,
        "entrypoint_contract_authority_sha256":
            entry_sha,
        "corrected_binding_authority_sha256":
            corrected_sha,
        "esmfold_resident_worker_authority_sha256":
            esmfold_sha,
        "real_workplan_sha256":
            workplan_sha,
        "r43_entrypoint_sha256":
            entrypoint_sha,
        "r43_post_esmfold_adapter_sha256":
            post_sha,
        "primary_terminal_evaluator_source":
            PRIMARY_REL,
        "primary_terminal_evaluator_source_sha256":
            primary_sha,
        "role_semantics": {
            "portfolio":
                "UPSTREAM_IMMUTABLE_CANDIDATE_PORTFOLIO_BASE",
            "monomer_gate":
                "POST_RESIDENT_ESMFOLD_PDB_DYNAMIC_ARTIFACT",
            "validity_gate":
                "POST_COMPLEX_EVIDENCE_DYNAMIC_ARTIFACT",
            "interface_evidence":
                "POST_COMPLEX_EVIDENCE_DYNAMIC_ARTIFACT",
        },
        "portfolio_upstream_base_evidence":
            portfolio_base_evidence,
        "selected_producers":
            {
                role: selected[role]
                for role in (
                    "monomer_gate",
                    "validity_gate",
                    "interface_evidence",
                )
            },
        "consumer_artifact_contract":
            consumer,
        "producer_dependencies":
            dependencies,
        "monomer_resident_pdb_compatibility_manifest_required":
            monomer_compatibility_manifest_required,
        "corrected_graph_edges":
            graph_edges,
        "corrected_graph_reachable_nodes":
            sorted(reachable),
        "dynamic_artifact_provenance_chain_ready":
            True,
        "r45_contract": {
            "must_backup_before_source_write":
                True,
            "must_not_regenerate_or_mutate_upstream_portfolio":
                True,
            "must_bind_portfolio_as_immutable_input":
                True,
            "must_bind_exact_selected_monomer_validity_interface_producers":
                True,
            "must_add_resident_pdb_compatibility_manifest_if_required":
                monomer_compatibility_manifest_required,
            "must_preserve_source_sha256_of_selected_producers":
                True,
            "must_preserve_r43_exact_legacy_argv_contract":
                True,
            "must_keep_real_execution_disabled_after_install":
                True,
            "must_not_use_gpu_or_run_models_during_install":
                True,
        },
        "dynamic_artifact_producers_bound_yet":
            False,
        "real_terminal_execution_allowed_yet":
            False,
        "first_real_smoke_allowed_yet":
            False,
        "next":
            "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS",
    }

    authority_fingerprint = hashlib.sha256(
        canonical(core)
    ).hexdigest()
    document = {
        **core,
        "contract_fingerprint":
            authority_fingerprint,
    }
    raw = canonical(document)
    authority_sha = hashlib.sha256(
        raw
    ).hexdigest()

    outdir = (
        PROJECT
        / "cache/controlled_terminal_only_dynamic_artifact_provenance_authorities"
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
                "DYNAMIC_PROVENANCE_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = (
            outdir
            / f".{authority_sha}.tmp.{os.getpid()}"
        )
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "DYNAMIC_PROVENANCE_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(
            tmp,
            authority_path,
        )
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "DYNAMIC_PROVENANCE_AUTHORITY_FINAL_SHA_DIFFERS"
        )

if producer_chain_ready:
    classification = (
        "R44_ROLE_SEMANTICS_REPAIRED_PORTFOLIO_CLASSIFIED_AS_UPSTREAM_"
        "IMMUTABLE_BASE_NOT_POST_PDB_PRODUCER_MONOMER_VALIDITY_AND_INTERFACE_"
        "PRODUCERS_EXACTLY_RESOLVED_WITH_ARTIFACT_TEST_OR_HISTORICAL_"
        "PROVENANCE_CORRECTED_GRAPH_REACHABLE_DYNAMIC_PROVENANCE_AUTHORITY_"
        "FROZEN_READY_FOR_R45_NONEXECUTING_BINDING"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_"
        "ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS"
    )
else:
    classification = (
        "R44_ROLE_SEMANTICS_REPAIRED_PORTFOLIO_RECLASSIFIED_AS_UPSTREAM_"
        "BASE_FOCUSED_PROVENANCE_AUDIT_COMPLETED_BUT_ONE_OR_MORE_EXACT_"
        "MONOMER_VALIDITY_INTERFACE_PRODUCER_OR_INPUT_BLOCKERS_REMAIN"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R44_R2_AUDIT_REMAINING_EXACT_"
        "MONOMER_VALIDITY_INTERFACE_PROVENANCE_BLOCKERS"
    )

result = {
    "stage":
        "120F30E_R9F_C3_R8C13_R44_R1",
    "status":
        "PASS",
    "classification":
        classification,
    "r44_original_blockers":
        r44.get("blockers"),
    "r44_role_semantics_repaired":
        True,
    "portfolio_role_mode":
        portfolio_role_mode,
    "portfolio_upstream_base_ready":
        portfolio_upstream_base_ready,
    "portfolio_upstream_base_evidence":
        portfolio_base_evidence,
    "consumer_artifact_contract":
        consumer,
    "producer_evidence":
        producer_evidence,
    "selected_producers":
        selected,
    "producer_dependencies":
        dependencies,
    "monomer_resident_pdb_compatibility_manifest_required":
        monomer_compatibility_manifest_required,
    "monomer_unresolved_after_compatibility":
        monomer_unresolved_after_compatibility,
    "corrected_graph_edges":
        graph_edges,
    "corrected_graph_reachable_nodes":
        sorted(reachable),
    "producer_chain_ready":
        producer_chain_ready,
    "blockers":
        blockers,
    "dynamic_provenance_authority_contract": (
        AUTH_CONTRACT
        if producer_chain_ready
        else None
    ),
    "dynamic_provenance_fingerprint":
        authority_fingerprint,
    "dynamic_provenance_authority_sha256":
        authority_sha,
    "dynamic_provenance_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "dynamic_provenance_authority_created":
        authority_created,
    "dynamic_artifact_producers_bound":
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
    )
    + "\n",
    encoding="utf-8",
)


def source_label(
    role: str,
) -> str:
    record = selected[role]
    return (
        record["path"]
        if record
        else ""
    )


def source_sha(
    role: str,
) -> str:
    record = selected[role]
    return (
        record["source_sha256"]
        if record
        else ""
    )


DETAILS.write_text(
    "\n".join(
        [
            f"CLASSIFICATION={classification}",
            "R44_ROLE_SEMANTICS_REPAIRED=true",
            "R44_ORIGINAL_BLOCKERS="
            + json.dumps(
                r44.get("blockers"),
                separators=(",", ":"),
            ),
            f"PORTFOLIO_ROLE_MODE={portfolio_role_mode}",
            f"PORTFOLIO_UPSTREAM_BASE_READY={'true' if portfolio_upstream_base_ready else 'false'}",
            f"PORTFOLIO_UPSTREAM_BASE_EVIDENCE_COUNT={len(portfolio_base_evidence)}",
            f"MONOMER_GATE_PRODUCER={source_label('monomer_gate')}",
            f"MONOMER_GATE_PRODUCER_SHA256={source_sha('monomer_gate')}",
            f"VALIDITY_GATE_PRODUCER={source_label('validity_gate')}",
            f"VALIDITY_GATE_PRODUCER_SHA256={source_sha('validity_gate')}",
            f"INTERFACE_EVIDENCE_PRODUCER={source_label('interface_evidence')}",
            f"INTERFACE_EVIDENCE_PRODUCER_SHA256={source_sha('interface_evidence')}",
            f"MONOMER_RESIDENT_PDB_COMPATIBILITY_MANIFEST_REQUIRED={'true' if monomer_compatibility_manifest_required else 'false'}",
            f"MONOMER_UNRESOLVED_AFTER_COMPATIBILITY_COUNT={len(monomer_unresolved_after_compatibility)}",
            "CORRECTED_GRAPH_REACHABLE_NODES="
            + json.dumps(
                sorted(reachable),
                separators=(",", ":"),
            ),
            f"DYNAMIC_PROVENANCE_CHAIN_READY={'true' if producer_chain_ready else 'false'}",
            "BLOCKERS="
            + json.dumps(
                blockers,
                separators=(",", ":"),
            ),
            f"DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT={AUTH_CONTRACT if producer_chain_ready else ''}",
            f"DYNAMIC_PROVENANCE_FINGERPRINT={authority_fingerprint or ''}",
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
        ]
    )
    + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## R44 ORIGINAL RESULT ########\n"
    + json.dumps(
        {
            "blockers": r44.get("blockers"),
            "selected_producers":
                r44.get("selected_producers"),
            "producer_dependencies":
                r44.get("producer_dependencies"),
            "ranked_candidates":
                r44.get("ranked_candidates"),
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PORTFOLIO UPSTREAM BASE EVIDENCE ########\n"
    + json.dumps(
        portfolio_base_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## EXACT PRODUCER EVIDENCE ########\n"
    + json.dumps(
        producer_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SELECTED PRODUCERS ########\n"
    + json.dumps(
        selected,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PRODUCER DEPENDENCIES ########\n"
    + json.dumps(
        dependencies,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CORRECTED GRAPH ########\n"
    + json.dumps(
        {
            "edges":
                graph_edges,
            "reachable":
                sorted(reachable),
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## REAL ARTIFACT EVIDENCE ########\n"
    + json.dumps(
        artifacts,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R44_R1 FAILURE ====="
  tail -760 "$LOG"
  fail "$rc" "FOCUSED_DYNAMIC_PROVENANCE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R44_ROLE_SEMANTICS_REPAIRED|R44_ORIGINAL_BLOCKERS|PORTFOLIO_ROLE_MODE|PORTFOLIO_UPSTREAM_BASE_READY|PORTFOLIO_UPSTREAM_BASE_EVIDENCE_COUNT|MONOMER_GATE_PRODUCER|MONOMER_GATE_PRODUCER_SHA256|VALIDITY_GATE_PRODUCER|VALIDITY_GATE_PRODUCER_SHA256|INTERFACE_EVIDENCE_PRODUCER|INTERFACE_EVIDENCE_PRODUCER_SHA256|MONOMER_RESIDENT_PDB_COMPATIBILITY_MANIFEST_REQUIRED|MONOMER_UNRESOLVED_AFTER_COMPATIBILITY_COUNT|CORRECTED_GRAPH_REACHABLE_NODES|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
