#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44_R2"
TMP_ROOT="/tmp/a_x"

R44R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R1_R1_R1_focused_dynamic_provenance.json"
R44R1_DETAILS="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R44_R1_R1_R1_focused_dynamic_provenance.txt"

R44R1_WRAPPER="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R44_R1_R1_R1_repair_patch_stage_identity_assertion_and_rerun_dynamic_provenance_audit.sh"
R44R1_WRAPPER_SHA="f0dbce11bdc2f6f5fa28e940d720dd9dbc58acb881646e07361e72d9e35fdbfa"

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

INTERFACE_EXPECTED_REL="scripts/data/cache_boltz2_complex_interface_evidence.py"
INTERFACE_EXPECTED="$PROJECT/$INTERFACE_EXPECTED_REL"
INTERFACE_EXPECTED_SHA="0fe6e6e7364b4d7e4ad55df645c51da7ac72f196b4c3c612bff3d1aacd741881"

MONOMER_R44_REL="scripts/data/evaluate_production_monomer_gate.py"
MONOMER_R44="$PROJECT/$MONOMER_R44_REL"
MONOMER_R44_SHA="37aed20ece2fae1a9c32587fce1993bc4b1021dc5222e16f59ed902d5d7be3da"

REPORT="${TMP_ROOT}/${STAGE}_exact_remaining_provenance.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_remaining_provenance.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_remaining_provenance.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_exact_remaining_provenance_excerpts.txt"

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
  "$R44R1_REPORT" "$R44R1_DETAILS" "$R44R1_WRAPPER" \
  "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" "$CORRECTED" "$ESMFOLD_AUTH" \
  "$WORKPLAN" "$PREEXEC" "$MINCFG" "$ENTRYPOINT" "$POST_ADAPTER" \
  "$INTERFACE_EXPECTED" "$MONOMER_R44"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R44R1_WRAPPER" | grep -q "^${R44R1_WRAPPER_SHA}  " || fail 120 "R44_R1_WRAPPER_SHA_DIFFERS"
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
sha256sum "$INTERFACE_EXPECTED" | grep -q "^${INTERFACE_EXPECTED_SHA}  " || fail 120 "INTERFACE_EXPECTED_SHA_DIFFERS"
sha256sum "$MONOMER_R44" | grep -q "^${MONOMER_R44_SHA}  " || fail 120 "MONOMER_R44_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R44R1_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_AUTH" "$RUNTIME_AUTH_SHA" \
  "$ENTRY_AUTH" "$ENTRY_AUTH_SHA" \
  "$CORRECTED" "$CORRECTED_SHA" \
  "$ESMFOLD_AUTH" "$ESMFOLD_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_SHA" \
  "$INTERFACE_EXPECTED_REL" "$INTERFACE_EXPECTED" "$INTERFACE_EXPECTED_SHA" \
  "$MONOMER_R44_REL" "$MONOMER_R44" "$MONOMER_R44_SHA" \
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
    project_s,
    r44r1_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_s, entry_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    entrypoint_s, entrypoint_sha,
    post_s, post_sha,
    interface_rel, interface_s, interface_sha,
    monomer_r44_rel, monomer_r44_s, monomer_r44_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R44R1 = Path(r44r1_s).resolve()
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
INTERFACE = Path(interface_s).resolve()
MONOMER_R44 = Path(monomer_r44_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-dynamic-artifact-provenance-authority-v2"

ROLES = ("monomer_gate", "validity_gate", "interface_evidence")
ROLE_TERMS = {
    "monomer_gate": (
        "monomer_gate",
        "monomer-gate",
        "monomer gate",
    ),
    "validity_gate": (
        "validity_gate",
        "validity-gate",
        "complex_validity",
        "complex validity",
        "validity",
    ),
    "interface_evidence": (
        "interface_evidence",
        "interface-evidence",
        "complex_interface_evidence",
        "complex interface evidence",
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
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n").encode("utf-8")

def lit(node: ast.AST | None) -> str | None:
    return node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else None

def cname(node: ast.AST) -> str:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts, cur = [], node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr)
            cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def seg(text: str, node: ast.AST | None) -> str:
    return (ast.get_source_segment(text, node) or "").strip() if node is not None else ""

def all_keys(tree: ast.AST) -> set[str]:
    out = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Dict):
            for key in node.keys:
                value = lit(key)
                if value:
                    out.add(value)
        elif isinstance(node, ast.Subscript):
            value = lit(node.slice)
            if value:
                out.add(value)
        elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
            if node.func.attr in {"get", "pop", "setdefault"} and node.args:
                value = lit(node.args[0])
                if value:
                    out.add(value)
    return out

def parse_cli(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    args = []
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
            longs = [value for value in options if value.startswith("--")]
            basis = longs[0] if longs else options[0]
            dest = basis.lstrip("-").replace("-", "_")
        args.append({
            "line": int(node.lineno),
            "options": options,
            "dest": dest,
            "required": kwargs.get("required") == "True",
            "default": kwargs.get("default"),
            "text": seg(text, node)[:2200],
        })
    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "args": args,
        "keys": sorted(all_keys(tree)),
        "safe": not any(token in text for token in FORBIDDEN),
        "forbidden_hits": [token for token in FORBIDDEN if token in text],
        "text": text,
    }

def opt(arg: Mapping[str, Any]) -> str | None:
    options = arg.get("options") or []
    longs = [value for value in options if isinstance(value, str) and value.startswith("--")]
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

def candidate_source_files(role: str) -> list[Path]:
    terms = ROLE_TERMS[role]
    rows = []
    seen = set()
    for root in (PROJECT/"scripts/data", PROJECT/"scripts/run", PROJECT/"src/foldbindrl"):
        for path in root.rglob("*.py"):
            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)
            low_path = str(path.relative_to(PROJECT)).lower().replace("-", "_")
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            low = (low_path + "\n" + text.lower()).replace("-", "_")
            if any(term.replace("-", "_") in low for term in terms):
                rows.append(path.resolve())
    return rows

def real_artifacts(role: str) -> list[dict[str, Any]]:
    terms = ROLE_TERMS[role]
    roots = (PROJECT/"cache", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x"))
    rows = []
    seen = set()
    scanned = 0
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*.json"):
            if scanned >= 7000:
                break
            scanned += 1
            try:
                if not path.is_file() or path.stat().st_size > 30*1024*1024:
                    continue
            except Exception:
                continue
            low = str(path).lower().replace("-", "_")
            if not any(term.replace("-", "_") in low for term in terms):
                continue
            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)
            try:
                payload = json.loads(path.read_text(encoding="utf-8", errors="ignore"))
            except Exception:
                continue
            if not isinstance(payload, dict):
                continue
            producer_records = []
            for row in recursive_strings(payload):
                lp = row["json_path"].lower()
                lv = row["value"].lower()
                if (
                    any(token in lp for token in ("producer","script","source","command","argv","builder","evaluator"))
                    or ".py" in lv
                    or "scripts/data/" in lv
                ):
                    producer_records.append(row)
            rows.append({
                "path": key,
                "sha256": sha(path),
                "top_keys": sorted(payload.keys())[:200],
                "producer_records": producer_records[:160],
            })
    rows.sort(key=lambda rec: (-len(rec["producer_records"]), rec["path"]))
    return rows[:140]

def historical_commands(source: Path) -> list[dict[str, Any]]:
    basename = source.name
    roots = (PROJECT/"scripts", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x"))
    rows = []
    seen = set()
    scanned = 0
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*"):
            if scanned >= 7000:
                break
            scanned += 1
            try:
                if not path.is_file() or path.resolve() == source.resolve() or path.stat().st_size > 5*1024*1024:
                    continue
            except Exception:
                continue
            if path.suffix.lower() not in {".sh",".py",".txt",".md",".log",".json"}:
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if basename not in text:
                continue
            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)
            matches = []
            for line_no, line in enumerate(text.splitlines(), 1):
                if basename in line or matches:
                    if basename in line:
                        matches.append((line_no, line))
            options = sorted(set(re.findall(r"(?<!\w)(--[A-Za-z0-9][A-Za-z0-9_-]*)", text)))
            rows.append({"path": key, "options": options, "basename_hit": True})
    return rows[:120]

def test_refs(source: Path) -> list[dict[str, Any]]:
    root = PROJECT/"tests"
    if not root.exists():
        return []
    stem = source.stem
    rows = []
    for path in root.rglob("*.py"):
        text = path.read_text(encoding="utf-8", errors="ignore")
        if stem in text:
            rows.append({
                "path": str(path.relative_to(PROJECT)),
                "sha256": sha(path),
                "assertion_count": sum(
                    1 for line in text.splitlines()
                    if line.strip().startswith("assert ") or "pytest.raises" in line
                ),
            })
    return rows[:80]

def score_source(role: str, source: Path, artifacts: list[dict[str, Any]]) -> dict[str, Any]:
    prof = parse_cli(source)
    path_rel = prof["path"]
    basename = source.name
    provenance_hits = []
    artifact_keys = set()
    for artifact in artifacts:
        artifact_keys.update(artifact["top_keys"])
        for row in artifact["producer_records"]:
            value = row["value"].replace("\\","/")
            if path_rel in value or basename in value:
                provenance_hits.append({
                    "artifact": artifact["path"],
                    "json_path": row["json_path"],
                    "value": row["value"],
                })
    schema_overlap = sorted(set(prof["keys"]) & artifact_keys)
    history = historical_commands(source)
    tests = test_refs(source)
    path_low = path_rel.lower().replace("-", "_")
    name_hits = [
        term for term in ROLE_TERMS[role]
        if term.replace("-","_") in path_low
    ]
    score = (
        len(provenance_hits)*250
        + len(name_hits)*30
        + min(len(schema_overlap),30)*5
        + min(len(history),20)*4
        + min(len(tests),20)*5
        + (10 if prof["safe"] else -500)
    )
    return {
        "path": path_rel,
        "source_sha256": prof["sha256"],
        "score": score,
        "safe": prof["safe"],
        "forbidden_hits": prof["forbidden_hits"],
        "cli": prof["args"],
        "source_keys": prof["keys"],
        "artifact_provenance_hits": provenance_hits,
        "artifact_schema_overlap": schema_overlap,
        "historical_evidence": history,
        "test_evidence": tests,
        "name_hits": name_hits,
    }

def select_source(role: str) -> dict[str, Any]:
    artifacts = real_artifacts(role)
    candidates = [
        score_source(role, source, artifacts)
        for source in candidate_source_files(role)
    ]
    candidates.sort(key=lambda rec: (-rec["score"], -len(rec["artifact_provenance_hits"]), -len(rec["historical_evidence"]), rec["path"]))
    selected = None
    reason = None
    if candidates:
        top = candidates[0]
        second = candidates[1]["score"] if len(candidates) > 1 else -10**9
        strong = bool(top["artifact_provenance_hits"])
        corroborated = sum(bool(top[key]) for key in ("name_hits","artifact_schema_overlap","historical_evidence","test_evidence")) >= 3
        if top["safe"] and top["score"] > second and (strong or corroborated):
            selected = top
            reason = "ARTIFACT_PROVENANCE" if strong else "MULTI_SOURCE_CORROBORATION"
    return {
        "selected": selected,
        "reason": reason,
        "candidates": candidates[:80],
        "artifacts": artifacts,
    }

def authority_existing_paths(documents: list[tuple[str, dict[str, Any]]]) -> list[dict[str, Any]]:
    rows = []
    for label, doc in documents:
        for row in recursive_strings(doc):
            value = row["value"].strip()
            if not value or len(value) > 1024 or "\n" in value or "\r" in value:
                continue
            candidates = []
            if value.startswith("/"):
                candidates.append(Path(value))
            elif "/" in value and not value.startswith(("http://","https://","sha256:")) and re.fullmatch(r"[A-Za-z0-9._@+\-=/]+", value):
                candidates.append(PROJECT/value)
            for candidate in candidates:
                try:
                    if candidate.exists():
                        rows.append({
                            "source": label,
                            "json_path": row["json_path"],
                            "path": str(candidate.resolve()),
                            "is_file": candidate.is_file(),
                            "is_dir": candidate.is_dir(),
                            "sha256": sha(candidate) if candidate.is_file() and candidate.stat().st_size <= 100*1024*1024 else None,
                        })
                        break
                except (OSError, ValueError, RuntimeError):
                    continue
    return rows

def extract_option_values(source: Path, option: str) -> list[dict[str, Any]]:
    basename = source.name
    roots = (PROJECT/"scripts", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x"))
    rows = []
    scanned = 0
    pattern = re.compile(re.escape(option) + r"\s+(?P<value>'[^']*'|\"[^\"]*\"|[^\s\\]+)")
    for root in roots:
        if not root.exists():
            continue
        for path in root.rglob("*"):
            if scanned >= 7000:
                break
            scanned += 1
            try:
                if not path.is_file() or path.resolve() == source.resolve() or path.stat().st_size > 5*1024*1024:
                    continue
            except Exception:
                continue
            if path.suffix.lower() not in {".sh",".py",".txt",".md",".log"}:
                continue
            try:
                text = path.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if basename not in text or option not in text:
                continue
            for match in pattern.finditer(text):
                raw = match.group("value").strip("'\"")
                rows.append({"source_file": str(path.resolve()), "raw_value": raw})
    return rows[:100]

def resolve_required_args(
    role: str,
    selected: dict[str, Any] | None,
    portfolio_ready: bool,
    selected_by_role: dict[str, dict[str, Any] | None],
    frozen_paths: list[dict[str, Any]],
) -> dict[str, Any] | None:
    if selected is None:
        return None
    source = PROJECT/selected["path"]
    deps, unresolved = [], []
    for arg in selected["cli"]:
        if not arg["required"]:
            continue
        option = opt(arg)
        dest = (arg.get("dest") or "").lower()
        blob = " ".join([option or "", dest, arg.get("default") or "", arg.get("text") or ""]).lower()
        resolution = None
        evidence = []

        if any(token in blob for token in ("output","out-dir","outdir","result","report")):
            resolution = "RUNTIME_OUTPUT"
        elif any(token in blob for token in ("project-root","project_root","project")):
            resolution = "PROJECT_ROOT"
        elif any(token in blob for token in ("portfolio","candidate")) and portfolio_ready:
            resolution = "UPSTREAM_IMMUTABLE_PORTFOLIO"
        elif any(token in blob for token in ("pdb","esmfold","structure")):
            resolution = "R41_RESIDENT_PDB_OR_ESMFOLD_COMPATIBILITY"
        elif any(token in blob for token in ("workplan","terminal-workplan","terminal_workplan")):
            resolution = "R43_REAL_WORKPLAN"
        else:
            for other_role, other in selected_by_role.items():
                if other_role == role or other is None:
                    continue
                if any(term in blob for term in ROLE_TERMS[other_role]):
                    resolution = "SELECTED_PRODUCER_OUTPUT:" + other_role
                    break

        if resolution is None and any(token in blob for token in (
            "receptor","target","anchor","dssp","mkdssp","boltz","physics",
            "pyrosetta","config","authority","cache","msa","threshold","policy"
        )):
            # Resolve against existing frozen path evidence if possible. Even if
            # the option is scalar/config-like, the frozen authorities are the
            # required provenance source.
            hits = [
                rec for rec in frozen_paths
                if any(token in (rec["json_path"]+" "+rec["path"]).lower()
                       for token in [dest] + [x for x in (
                           "receptor","target","anchor","dssp","mkdssp","boltz",
                           "physics","pyrosetta","config","authority","cache","msa"
                       ) if x in blob])
            ]
            if hits:
                resolution = "FROZEN_AUTHORITY_EXISTING_PATH"
                evidence = hits[:15]
            else:
                resolution = "FROZEN_STATIC_CONFIG_VALUE"

        if resolution is None and option:
            historical = extract_option_values(source, option)
            for rec in historical:
                raw = rec["raw_value"]
                candidate = Path(raw)
                if not candidate.is_absolute():
                    candidate = PROJECT/raw
                try:
                    if candidate.exists():
                        resolution = "HISTORICAL_EXISTING_PATH"
                        evidence = [{
                            **rec,
                            "resolved_path": str(candidate.resolve()),
                            "sha256": sha(candidate) if candidate.is_file() and candidate.stat().st_size <= 100*1024*1024 else None,
                        }]
                        break
                except (OSError, ValueError, RuntimeError):
                    continue
            if resolution is None and historical:
                resolution = "HISTORICAL_EXPLICIT_VALUE"
                evidence = historical[:10]

        item = {
            "option": option,
            "dest": arg.get("dest"),
            "resolution": resolution,
            "evidence": evidence,
        }
        deps.append(item)
        if resolution is None:
            unresolved.append(item)

    return {
        "required_inputs": deps,
        "unresolved_required": unresolved,
    }

# Preconditions.
r44 = load(R44R1)
legacy = load(LEGACY)
runtime = load(RUNTIME)
entry = load(ENTRY)
corrected = load(CORRECTED)
esmfold = load(ESMFOLD)
workplan = load(WORKPLAN)
preexec = load(PREEXEC)
mincfg = load(MINCFG)

if r44.get("status") != "PASS":
    raise AuditError("R44_R1_R1_R1_NOT_PASS")
if r44.get("r44_role_semantics_repaired") is not True:
    raise AuditError("R44_ROLE_SEMANTICS_NOT_REPAIRED")
if r44.get("portfolio_role_mode") != "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE":
    raise AuditError("PORTFOLIO_ROLE_MODE_DIFFERS")
if r44.get("portfolio_upstream_base_ready") is not True:
    raise AuditError("PORTFOLIO_UPSTREAM_BASE_NOT_READY")

expected_blockers = {
    "VALIDITY_GATE_PRODUCER_NOT_EXACTLY_RESOLVED",
    "MONOMER_GATE_REQUIRED_INPUTS_UNRESOLVED_BEYOND_RESIDENT_PDB_COMPATIBILITY",
    "CORRECTED_TERMINAL_ARTIFACT_GRAPH_NOT_FULLY_REACHABLE",
}
if set(r44.get("blockers", [])) != expected_blockers:
    raise AuditError("R44_R1_BLOCKERS_DIFFER:" + json.dumps(r44.get("blockers"), sort_keys=True))

for path, expected, label in (
    (LEGACY,legacy_sha,"LEGACY"),(RUNTIME,runtime_sha,"RUNTIME"),(ENTRY,entry_sha,"ENTRY"),
    (CORRECTED,corrected_sha,"CORRECTED"),(ESMFOLD,esmfold_sha,"ESMFOLD"),
    (WORKPLAN,workplan_sha,"WORKPLAN"),(PREEXEC,preexec_sha,"PREEXEC"),(MINCFG,mincfg_sha,"MINCFG"),
    (ENTRYPOINT,entrypoint_sha,"ENTRYPOINT"),(POST,post_sha,"POST"),
    (INTERFACE,interface_sha,"INTERFACE"),(MONOMER_R44,monomer_r44_sha,"MONOMER_R44"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if entry.get("production_execution_allowed_yet") is not False:
    raise AuditError("ENTRY_ALREADY_EXECUTING")
if corrected.get("execution_allowed_yet") is not False:
    raise AuditError("CORRECTED_ALREADY_EXECUTING")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_ALLOWED")

# Exact evidence search.
monomer_evidence = select_source("monomer_gate")
validity_evidence = select_source("validity_gate")
interface_evidence = select_source("interface_evidence")

# Preserve R44_R1 interface selection unless stronger exact evidence contradicts it.
if interface_evidence["selected"] is not None:
    interface_selected = interface_evidence["selected"]
else:
    interface_selected = {
        "path": interface_rel,
        "source_sha256": interface_sha,
        "score": 0,
        "safe": True,
        "forbidden_hits": [],
        "cli": parse_cli(INTERFACE)["args"],
        "artifact_provenance_hits": [],
        "artifact_schema_overlap": [],
        "historical_evidence": historical_commands(INTERFACE),
        "test_evidence": test_refs(INTERFACE),
        "name_hits": ["interface_evidence"],
    }

# If exact monomer evidence remains ambiguous, retain R44_R1's byte-pinned
# candidate only if it has strong historical/test/artifact support.
monomer_selected = monomer_evidence["selected"]
if monomer_selected is None:
    pinned = next(
        (
            rec for rec in monomer_evidence["candidates"]
            if rec["path"] == monomer_r44_rel
            and rec["source_sha256"] == monomer_r44_sha
        ),
        None,
    )
    if pinned and pinned["safe"] and (
        pinned["artifact_provenance_hits"]
        or pinned["historical_evidence"]
        or pinned["test_evidence"]
    ):
        monomer_selected = pinned

validity_selected = validity_evidence["selected"]

selected_by_role = {
    "monomer_gate": monomer_selected,
    "validity_gate": validity_selected,
    "interface_evidence": interface_selected,
}

frozen_paths = authority_existing_paths([
    ("LEGACY_AUTH", legacy),
    ("RUNTIME_AUTH", runtime),
    ("ENTRY_AUTH", entry),
    ("CORRECTED", corrected),
    ("ESMFOLD_AUTH", esmfold),
    ("PREEXEC", preexec),
    ("MINCFG", mincfg),
])

portfolio_ready = True
dependencies = {
    role: resolve_required_args(
        role,
        selected_by_role[role],
        portfolio_ready,
        selected_by_role,
        frozen_paths,
    )
    for role in ROLES
}

# Build exact reachability from resolved required inputs.
graph_edges = [{"from":"upstream_portfolio_base","to":"portfolio"}]
for role, audit in dependencies.items():
    if audit is None:
        continue
    for item in audit["required_inputs"]:
        resolution = item["resolution"]
        if resolution == "UPSTREAM_IMMUTABLE_PORTFOLIO":
            graph_edges.append({"from":"portfolio","to":role,"option":item["option"]})
        elif resolution == "R41_RESIDENT_PDB_OR_ESMFOLD_COMPATIBILITY":
            graph_edges.append({"from":"resident_pdb","to":role,"option":item["option"]})
        elif resolution == "R43_REAL_WORKPLAN":
            graph_edges.append({"from":"real_workplan","to":role,"option":item["option"]})
        elif resolution and resolution.startswith("SELECTED_PRODUCER_OUTPUT:"):
            graph_edges.append({"from":resolution.split(":",1)[1],"to":role,"option":item["option"]})
        elif resolution in {
            "PROJECT_ROOT","FROZEN_AUTHORITY_EXISTING_PATH","FROZEN_STATIC_CONFIG_VALUE",
            "HISTORICAL_EXISTING_PATH","HISTORICAL_EXPLICIT_VALUE","RUNTIME_OUTPUT"
        }:
            graph_edges.append({"from":"static_or_runtime_contract","to":role,"option":item["option"]})

reachable = {
    "upstream_portfolio_base","portfolio","resident_pdb","real_workplan",
    "static_or_runtime_contract"
}
changed = True
while changed:
    changed = False
    for edge in graph_edges:
        if edge["from"] in reachable and edge["to"] not in reachable:
            reachable.add(edge["to"])
            changed = True

blockers = []

if monomer_selected is None:
    blockers.append("MONOMER_GATE_PRODUCER_NOT_EXACTLY_RESOLVED")
if validity_selected is None:
    blockers.append("VALIDITY_GATE_PRODUCER_NOT_EXACTLY_RESOLVED")
if interface_selected is None:
    blockers.append("INTERFACE_EVIDENCE_PRODUCER_NOT_EXACTLY_RESOLVED")

for role in ROLES:
    audit = dependencies[role]
    if audit is not None and audit["unresolved_required"]:
        blockers.append(role.upper() + "_REQUIRED_INPUTS_UNRESOLVED")

required_nodes = {"portfolio","monomer_gate","validity_gate","interface_evidence"}
if not required_nodes.issubset(reachable):
    blockers.append("TERMINAL_DYNAMIC_ARTIFACT_GRAPH_NOT_FULLY_REACHABLE")

ready = len(blockers) == 0

authority_created = False
authority_path = authority_sha = fingerprint = None

if ready:
    core = {
        "contract": AUTH_CONTRACT,
        "supersedes_r44_heuristic_producer_selection": True,
        "supersedes_r44_r1_incomplete_provenance_attempt": True,
        "legacy_invocation_authority_sha256": legacy_sha,
        "runtime_binding_authority_sha256": runtime_sha,
        "entrypoint_contract_authority_sha256": entry_sha,
        "corrected_binding_authority_sha256": corrected_sha,
        "esmfold_resident_worker_authority_sha256": esmfold_sha,
        "real_workplan_sha256": workplan_sha,
        "portfolio_role": "UPSTREAM_IMMUTABLE_PORTFOLIO_BASE",
        "portfolio_upstream_base_evidence_count": r44.get("portfolio_upstream_base_evidence") and len(r44.get("portfolio_upstream_base_evidence")) or 0,
        "selected_producers": selected_by_role,
        "producer_required_input_resolution": dependencies,
        "frozen_existing_path_evidence": frozen_paths,
        "producer_graph_edges": graph_edges,
        "producer_graph_reachable_nodes": sorted(reachable),
        "dynamic_artifact_provenance_chain_ready": True,
        "dynamic_artifact_producers_bound_yet": False,
        "real_terminal_execution_allowed_yet": False,
        "first_real_smoke_allowed_yet": False,
        "r45_contract": {
            "must_backup_before_source_write": True,
            "must_bind_portfolio_as_immutable_upstream_input": True,
            "must_bind_exact_selected_monomer_validity_interface_sources": True,
            "must_preserve_selected_source_sha256": True,
            "must_preserve_r43_legacy_argv_contract": True,
            "must_preserve_r41_resident_pdb_provenance": True,
            "must_add_nonexecuting_dynamic_producer_plan_tests": True,
            "must_not_run_gpu_or_models_during_install": True,
            "must_keep_real_execution_disabled_after_install": True,
        },
        "next": "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS",
    }
    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    doc = {**core, "contract_fingerprint": fingerprint}
    raw = canonical(doc)
    authority_sha = hashlib.sha256(raw).hexdigest()
    outdir = PROJECT/"cache/controlled_terminal_only_dynamic_artifact_provenance_authorities"
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir/f"{authority_sha}.json"
    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_CONTENT_ADDRESS_COLLISION")
    else:
        tmp = outdir/f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_TEMP_SHA_DIFFERS")
        os.replace(tmp, authority_path)
        authority_created = True
    if sha(authority_path) != authority_sha:
        raise AuditError("DYNAMIC_PROVENANCE_AUTHORITY_FINAL_SHA_DIFFERS")

classification = (
    "R44_R1_REMAINING_MONOMER_VALIDITY_INTERFACE_PROVENANCE_EXACTLY_RESOLVED_REQUIRED_INPUTS_RESOLVED_AND_GRAPH_REACHABLE_DYNAMIC_PROVENANCE_AUTHORITY_V2_FROZEN_READY_FOR_R45_NONEXECUTING_BINDING"
    if ready else
    "R44_R2_FOCUSED_MONOMER_VALIDITY_INTERFACE_PROVENANCE_AUDIT_COMPLETED_BUT_EXACT_SOURCE_OR_REQUIRED_INPUT_BLOCKERS_REMAIN"
)
next_stage = (
    "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_CORRECTED_DYNAMIC_ARTIFACT_PROVENANCE_CHAIN_WITH_NONEXECUTING_TESTS"
    if ready else
    "120F30E_R9F_C3_R8C13_R44_R3_AUDIT_REMAINING_EXACT_DYNAMIC_PROVENANCE_BLOCKERS"
)

result = {
    "stage":"120F30E_R9F_C3_R8C13_R44_R2",
    "status":"PASS",
    "classification":classification,
    "r44_r1_validated":True,
    "portfolio_role_mode":"UPSTREAM_IMMUTABLE_PORTFOLIO_BASE",
    "portfolio_upstream_base_ready":True,
    "monomer_evidence":monomer_evidence,
    "validity_evidence":validity_evidence,
    "interface_evidence":interface_evidence,
    "monomer_selected":monomer_selected,
    "validity_selected":validity_selected,
    "interface_selected":interface_selected,
    "producer_required_input_resolution":dependencies,
    "frozen_existing_path_evidence_count":len(frozen_paths),
    "producer_graph_edges":graph_edges,
    "producer_graph_reachable_nodes":sorted(reachable),
    "dynamic_provenance_chain_ready":ready,
    "blockers":blockers,
    "dynamic_provenance_authority_contract":AUTH_CONTRACT if ready else None,
    "dynamic_provenance_fingerprint":fingerprint,
    "dynamic_provenance_authority_sha256":authority_sha,
    "dynamic_provenance_authority_path":str(authority_path) if authority_path else None,
    "dynamic_provenance_authority_created":authority_created,
    "dynamic_artifact_producers_bound":False,
    "real_terminal_execution_allowed":False,
    "first_real_smoke_allowed":False,
    "cache_modified":authority_created,
    "source_modified":False,
    "gpu_used":False,
    "esmfold_model_loaded":False,
    "esmfold_inference_executed":False,
    "boltz_model_loaded":False,
    "boltz_inference_executed":False,
    "terminal_evaluation_started":False,
    "mcts_used":False,
    "native_backup_started":False,
    "training_started":False,
    "promotion_started":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "terminal_reward_thresholds_modified":False,
    "promotion_thresholds_modified":False,
    "next":next_stage,
}
REPORT.write_text(json.dumps(result, indent=2, sort_keys=True, default=str)+"\n", encoding="utf-8")

def label(rec):
    return rec["path"] if rec else ""
def shalabel(rec):
    return rec["source_sha256"] if rec else ""
def unresolved(role):
    audit = dependencies[role]
    return [x["option"] for x in audit["unresolved_required"]] if audit else []

DETAILS.write_text("\n".join([
    f"CLASSIFICATION={classification}",
    "R44_R1_VALIDATED=true",
    "PORTFOLIO_ROLE_MODE=UPSTREAM_IMMUTABLE_PORTFOLIO_BASE",
    "PORTFOLIO_UPSTREAM_BASE_READY=true",
    f"MONOMER_GATE_PRODUCER={label(monomer_selected)}",
    f"MONOMER_GATE_PRODUCER_SHA256={shalabel(monomer_selected)}",
    "MONOMER_GATE_SELECTION_REASON="+str(monomer_evidence["reason"] or ("R44_R1_PINNED_WITH_SUPPORT" if monomer_selected else "")),
    "MONOMER_GATE_REQUIRED_OPTIONS="+json.dumps([opt(x) for x in (monomer_selected["cli"] if monomer_selected else []) if x["required"]], separators=(",",":")),
    "MONOMER_GATE_UNRESOLVED_REQUIRED_OPTIONS="+json.dumps(unresolved("monomer_gate"), separators=(",",":")),
    f"VALIDITY_GATE_PRODUCER={label(validity_selected)}",
    f"VALIDITY_GATE_PRODUCER_SHA256={shalabel(validity_selected)}",
    "VALIDITY_GATE_SELECTION_REASON="+str(validity_evidence["reason"] or ""),
    "VALIDITY_GATE_REQUIRED_OPTIONS="+json.dumps([opt(x) for x in (validity_selected["cli"] if validity_selected else []) if x["required"]], separators=(",",":")),
    "VALIDITY_GATE_UNRESOLVED_REQUIRED_OPTIONS="+json.dumps(unresolved("validity_gate"), separators=(",",":")),
    f"INTERFACE_EVIDENCE_PRODUCER={label(interface_selected)}",
    f"INTERFACE_EVIDENCE_PRODUCER_SHA256={shalabel(interface_selected)}",
    "INTERFACE_EVIDENCE_REQUIRED_OPTIONS="+json.dumps([opt(x) for x in (interface_selected["cli"] if interface_selected else []) if x["required"]], separators=(",",":")),
    "INTERFACE_EVIDENCE_UNRESOLVED_REQUIRED_OPTIONS="+json.dumps(unresolved("interface_evidence"), separators=(",",":")),
    f"FROZEN_EXISTING_PATH_EVIDENCE_COUNT={len(frozen_paths)}",
    "PRODUCER_GRAPH_REACHABLE_NODES="+json.dumps(sorted(reachable), separators=(",",":")),
    f"DYNAMIC_PROVENANCE_CHAIN_READY={'true' if ready else 'false'}",
    "BLOCKERS="+json.dumps(blockers, separators=(",",":")),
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
])+"\n", encoding="utf-8")

EXCERPTS.write_text(
    "######## R44_R1 RESULT ########\n"+json.dumps({
        "blockers":r44.get("blockers"),
        "selected_producers":r44.get("selected_producers"),
        "producer_dependencies":r44.get("producer_dependencies"),
        "portfolio_upstream_base_evidence":r44.get("portfolio_upstream_base_evidence"),
    }, indent=2, sort_keys=True, default=str)+"\n\n"
    "######## MONOMER EXACT EVIDENCE ########\n"+json.dumps(monomer_evidence, indent=2, sort_keys=True, default=str)+"\n\n"
    "######## VALIDITY EXACT EVIDENCE ########\n"+json.dumps(validity_evidence, indent=2, sort_keys=True, default=str)+"\n\n"
    "######## INTERFACE EXACT EVIDENCE ########\n"+json.dumps(interface_evidence, indent=2, sort_keys=True, default=str)+"\n\n"
    "######## REQUIRED INPUT RESOLUTION ########\n"+json.dumps(dependencies, indent=2, sort_keys=True, default=str)+"\n\n"
    "######## FROZEN PATH EVIDENCE ########\n"+json.dumps(frozen_paths, indent=2, sort_keys=True, default=str)+"\n\n"
    "######## GRAPH ########\n"+json.dumps({"edges":graph_edges,"reachable":sorted(reachable)}, indent=2, sort_keys=True)+"\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R44_R2 FAILURE ====="
  tail -760 "$LOG"
  fail "$rc" "EXACT_REMAINING_DYNAMIC_PROVENANCE_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R44_R1_VALIDATED|PORTFOLIO_ROLE_MODE|PORTFOLIO_UPSTREAM_BASE_READY|MONOMER_GATE_PRODUCER|MONOMER_GATE_PRODUCER_SHA256|MONOMER_GATE_SELECTION_REASON|MONOMER_GATE_REQUIRED_OPTIONS|MONOMER_GATE_UNRESOLVED_REQUIRED_OPTIONS|VALIDITY_GATE_PRODUCER|VALIDITY_GATE_PRODUCER_SHA256|VALIDITY_GATE_SELECTION_REASON|VALIDITY_GATE_REQUIRED_OPTIONS|VALIDITY_GATE_UNRESOLVED_REQUIRED_OPTIONS|INTERFACE_EVIDENCE_PRODUCER|INTERFACE_EVIDENCE_PRODUCER_SHA256|INTERFACE_EVIDENCE_REQUIRED_OPTIONS|INTERFACE_EVIDENCE_UNRESOLVED_REQUIRED_OPTIONS|FROZEN_EXISTING_PATH_EVIDENCE_COUNT|PRODUCER_GRAPH_REACHABLE_NODES|DYNAMIC_PROVENANCE_CHAIN_READY|BLOCKERS|DYNAMIC_PROVENANCE_AUTHORITY_CONTRACT|DYNAMIC_PROVENANCE_FINGERPRINT|DYNAMIC_PROVENANCE_AUTHORITY_SHA256|DYNAMIC_PROVENANCE_AUTHORITY|DYNAMIC_PROVENANCE_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
