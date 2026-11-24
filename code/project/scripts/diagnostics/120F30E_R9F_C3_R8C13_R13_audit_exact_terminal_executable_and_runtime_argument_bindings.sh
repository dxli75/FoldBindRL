#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R13"
TMP_ROOT="/tmp/a_x"

R12_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R12_execution_script_builder.json"

R12_MANIFEST="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R12_REAL_execution_manifest.json"
R12_MANIFEST_SHA="2b6d8b655a561a234d888f75a143d70641c722be47a09056265b01a0a19e4035"

R12_SCHEMA="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R12_resolved_runtime_cli_schema.json"

R12_SCRIPT="$PROJECT/scripts/data/120F30E_R9F_C3_R8C13_R12_build_first_real_controlled_multi_round_native_backup_execution_script.sh"
R12_SCRIPT_SHA="b1cc6d74332d922844d9ea27a3e01d85dd11d3f47a89f5c838cea32e53b4c366"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

BACKUP_RUNNER_SHA="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"
BACKUP_RUNNER="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"
CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

SEARCH_RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"

REPORT="${TMP_ROOT}/${STAGE}_runtime_argument_bindings.json"
DETAILS="${TMP_ROOT}/${STAGE}_runtime_argument_bindings.txt"
LOG="${TMP_ROOT}/${STAGE}_runtime_argument_bindings.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_runtime_argument_binding_excerpts.txt"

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
  "$R12_REPORT" "$R12_MANIFEST" "$R12_SCHEMA" "$R12_SCRIPT" \
  "$PREEXEC_AUTH" "$PLAN" "$WORKPLAN" \
  "$BACKUP_RUNNER" "$CONTINUATION_RUNNER" "$SEARCH_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R12_REPORT" \
  "$R12_MANIFEST" "$R12_MANIFEST_SHA" \
  "$R12_SCHEMA" \
  "$R12_SCRIPT" "$R12_SCRIPT_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$BACKUP_RUNNER" "$BACKUP_RUNNER_SHA" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$SEARCH_RUNNER" "$SEARCH_RUNNER_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r12_report_s,
    manifest_s, manifest_sha,
    schema_s,
    r12_script_s, r12_script_sha,
    preexec_s, preexec_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    backup_s, backup_sha,
    continuation_s, continuation_sha,
    search_s, search_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R12_REPORT = Path(r12_report_s).resolve()
MANIFEST = Path(manifest_s).resolve()
SCHEMA = Path(schema_s).resolve()
R12_SCRIPT = Path(r12_script_s).resolve()
PREEXEC = Path(preexec_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
BACKUP = Path(backup_s).resolve()
CONTINUATION = Path(continuation_s).resolve()
SEARCH = Path(search_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

KNOWN_STATIC_SHA_BY_OPTION = {
    "--packing-root-artifact":
        "30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93",
    "--verified-context-artifact":
        "8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8",
    "--context-artifact":
        "3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218",
    "--field-artifact":
        "de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d",
    "--packing-feature-artifact":
        "5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9",
    "--rotamer-index-artifact":
        "090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9",
    "--geometry-audit":
        "2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9",
}

KNOWN_DIRECT_BINDINGS = {
    "--search-workplan": str(WORKPLAN),
    "--scaffold-root":
        str(PROJECT / "resources/scaffold_library/raw/cao_2021/scaffolds"),
}

DYNAMIC_BINDING_MODES = {
    "--wave-manifest": "ROUND1_SEARCH_OUTPUT",
    "--terminal-evaluations": "ROUND1_TERMINAL_OUTPUT",
    "--backup-commit": "ROUND1_EXACTLY_ONCE_BACKUP_OUTPUT",
    "--source-wave-manifest": "POST_BACKUP_SOURCE_WAVE_MANIFEST",
}

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

def callable_name(node: ast.AST) -> str | None:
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
    return None

def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        seg = ast.get_source_segment(text, node)
    except Exception:
        seg = None
    return (seg or "").strip()

def parse_cli(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    opts = []
    calls = []
    assignments = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Assign):
            assignments.append({
                "line": int(node.lineno),
                "text": source_segment(text, node)[:1800],
            })
        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func)
        calls.append({
            "line": int(node.lineno),
            "name": name,
            "text": source_segment(text, node)[:2200],
        })
        if name and name.endswith("add_argument"):
            names = []
            kwargs = {}
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    names.append(arg.value)
            for kw in node.keywords:
                if kw.arg:
                    kwargs[kw.arg] = source_segment(text, kw.value)
            if names:
                opts.append({
                    "line": int(node.lineno),
                    "options": names,
                    "kwargs": kwargs,
                })
    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "text": text,
        "argparse_options": opts,
        "calls": calls,
        "assignments": assignments,
    }

def get_option(cli: dict[str, Any], opt: str) -> dict[str, Any] | None:
    for rec in cli["argparse_options"]:
        if opt in rec["options"]:
            return rec
    return None

def resolve_path_string(s: str, base: Path) -> Path | None:
    s = s.strip().strip("'\"")
    if not s:
        return None
    if "$" in s or "{" in s or "}" in s:
        return None
    p = Path(s)
    if not p.is_absolute():
        p = base / p
    try:
        return p.resolve()
    except Exception:
        return None

def string_literals(text: str) -> set[str]:
    try:
        tree = ast.parse(text)
    except Exception:
        return set()
    out = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            out.add(node.value)
    return out

def recursively_collect_strings(x: Any) -> list[str]:
    out = []
    if isinstance(x, dict):
        for k, v in x.items():
            if isinstance(k, str):
                out.append(k)
            out.extend(recursively_collect_strings(v))
    elif isinstance(x, list):
        for v in x:
            out.extend(recursively_collect_strings(v))
    elif isinstance(x, str):
        out.append(x)
    return out

def candidate_existing_paths_from_json(*docs: dict[str, Any]) -> set[Path]:
    out = set()
    for doc in docs:
        for s in recursively_collect_strings(doc):
            p = resolve_path_string(s, PROJECT)
            if p and p.exists():
                out.add(p)
    return out

def find_sha_named_candidates(sha: str) -> list[Path]:
    hits = []
    prefixes = (sha, sha[:32], sha[:16], sha[:12])
    roots = [
        PROJECT / "cache",
        PROJECT / "outputs",
        PROJECT / "runs",
        PROJECT / "resources",
        PROJECT / "data",
    ]
    for root in roots:
        if not root.exists():
            continue
        for prefix in prefixes:
            try:
                for p in root.rglob(f"*{prefix}*"):
                    if p.is_file():
                        hits.append(p.resolve())
            except Exception:
                pass
        if hits:
            break
    # Deduplicate.
    return sorted(set(hits))

def verify_known_sha_candidate(path: Path, expected_sha: str) -> bool:
    try:
        return path.is_file() and sha256_file(path) == expected_sha
    except Exception:
        return False

def grep_callsite_values(script_name: str, option: str) -> list[dict[str, Any]]:
    results = []
    roots = [PROJECT / "scripts", PROJECT / "docs", PROJECT / "tests"]
    opt_re = re.escape(option)
    pat = re.compile(
        rf"{opt_re}\s+(?P<value>[^\s\\]+)"
    )
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*"):
            if not p.is_file() or p.suffix not in (".sh", ".py", ".md", ".txt"):
                continue
            try:
                text = p.read_text(encoding="utf-8", errors="ignore")
            except Exception:
                continue
            if script_name not in text or option not in text:
                continue
            for m in pat.finditer(text):
                results.append({
                    "path": str(p.relative_to(PROJECT)),
                    "value": m.group("value"),
                })
    return results

# ------------------------------------------------------------------
# 1. Exact R12 state.
# ------------------------------------------------------------------
for path, expected, label in (
    (MANIFEST, manifest_sha, "R12_MANIFEST"),
    (R12_SCRIPT, r12_script_sha, "R12_SCRIPT"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (BACKUP, backup_sha, "BACKUP_RUNNER"),
    (CONTINUATION, continuation_sha, "CONTINUATION_RUNNER"),
    (SEARCH, search_sha, "SEARCH_RUNNER"),
):
    require_sha(path, expected, label)

r12 = load_json(R12_REPORT)
manifest = load_json(MANIFEST)
schema = load_json(SCHEMA)
preexec = load_json(PREEXEC)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)

if r12.get("status") != "PASS":
    raise BoundaryError("R12_NOT_PASS")
if r12.get("execution_script_built") is not False:
    raise BoundaryError("R12_EXECUTION_SCRIPT_UNEXPECTEDLY_BUILT")
if r12.get("terminal_full_executable_count") != 1:
    raise BoundaryError(
        f"R12_TERMINAL_EXECUTABLE_COUNT_DIFFERS:"
        f"{r12.get('terminal_full_executable_count')}"
    )

expected_blockers = set(r12.get("build_blockers") or [])
if (
    "TERMINAL_REQUIRED_ARGS_UNRESOLVED=--config" not in expected_blockers
    or "BACKUP_NONARTIFACT_ARGS_UNRESOLVED=--expected-event-count"
       not in expected_blockers
):
    raise BoundaryError(
        "R12_BLOCKERS_DIFFER:"
        + json.dumps(sorted(expected_blockers))
    )

selected = manifest.get("selected_terminal")
if not isinstance(selected, dict):
    raise BoundaryError("R12_SELECTED_TERMINAL_MISSING")
terminal_rel = selected.get("path")
terminal_sha = selected.get("sha256")
if not isinstance(terminal_rel, str) or not isinstance(terminal_sha, str):
    raise BoundaryError("R12_SELECTED_TERMINAL_INVALID")

TERMINAL = PROJECT / terminal_rel
if not TERMINAL.is_file():
    raise BoundaryError(f"SELECTED_TERMINAL_MISSING:{terminal_rel}")
require_sha(TERMINAL, terminal_sha, "SELECTED_TERMINAL")

terminal_cli = parse_cli(TERMINAL)
backup_cli = parse_cli(BACKUP)
continuation_cli = parse_cli(CONTINUATION)
search_cli = parse_cli(SEARCH)

# ------------------------------------------------------------------
# 2. Exact --config contract.
# ------------------------------------------------------------------
config_opt = get_option(terminal_cli, "--config")
if config_opt is None:
    raise BoundaryError("SELECTED_TERMINAL_CONFIG_OPTION_MISSING")

config_record = {
    "option": "--config",
    "argparse": config_opt,
    "source_usages": [],
    "callsites": grep_callsite_values(TERMINAL.name, "--config"),
    "existing_candidates": [],
}

terminal_text = terminal_cli["text"]
for lineno, line in enumerate(terminal_text.splitlines(), start=1):
    low = line.lower()
    if (
        "args.config" in low
        or ".config" in low and "arg" in low
        or "config_path" in low
        or "load_config" in low
    ):
        config_record["source_usages"].append({
            "line": lineno,
            "text": line.strip()[:1600],
        })

# Candidate configs from real callsites and already-frozen documents.
candidate_configs = set()
for rec in config_record["callsites"]:
    p = resolve_path_string(rec["value"], PROJECT)
    if p and p.is_file():
        candidate_configs.add(p)

json_paths = candidate_existing_paths_from_json(preexec, plan, workplan, manifest)
for p in json_paths:
    if p.suffix.lower() in (".json", ".yaml", ".yml", ".toml"):
        try:
            txt = p.read_text(encoding="utf-8", errors="ignore").lower()
        except Exception:
            continue
        if (
            "terminal" in txt
            or "esmfold" in txt
            or "boltz" in txt
            or "monomer" in txt
        ):
            candidate_configs.add(p)

# Project config search constrained by basename/callsite semantics.
for root in (PROJECT / "configs", PROJECT / "config"):
    if not root.exists():
        continue
    for p in root.rglob("*"):
        if not p.is_file() or p.suffix.lower() not in (".json", ".yaml", ".yml", ".toml"):
            continue
        try:
            txt = p.read_text(encoding="utf-8", errors="ignore").lower()
        except Exception:
            continue
        if (
            "esmfold" in txt
            and "boltz" in txt
            and ("terminal" in txt or "monomer" in txt)
        ):
            candidate_configs.add(p.resolve())

for p in sorted(candidate_configs):
    config_record["existing_candidates"].append({
        "path": str(p),
        "sha256": sha256_file(p),
    })

config_exact_resolved = len(config_record["existing_candidates"]) == 1
config_binding = (
    config_record["existing_candidates"][0]
    if config_exact_resolved else None
)

# ------------------------------------------------------------------
# 3. Exact --expected-event-count semantics.
# ------------------------------------------------------------------
expected_opt = get_option(backup_cli, "--expected-event-count")
if expected_opt is None:
    raise BoundaryError("BACKUP_EXPECTED_EVENT_COUNT_OPTION_MISSING")

expected_record = {
    "option": "--expected-event-count",
    "argparse": expected_opt,
    "source_usages": [],
    "callsites": grep_callsite_values(BACKUP.name, "--expected-event-count"),
}

backup_text = backup_cli["text"]
for lineno, line in enumerate(backup_text.splitlines(), start=1):
    low = line.lower()
    if (
        "expected_event_count" in low
        or "event_count" in low
        or "terminal_evaluations" in low
    ):
        expected_record["source_usages"].append({
            "line": lineno,
            "text": line.strip()[:1800],
        })

# Determine whether exact runtime derivation is structurally supported:
# terminal evaluations are an explicit required input AND expected count is
# checked against actual selected/committed events.
terminal_evals_opt = get_option(backup_cli, "--terminal-evaluations")
terminal_evaluations_required = (
    terminal_evals_opt is not None
    and terminal_evals_opt["kwargs"].get("required", "").strip() == "True"
)

usage_blob = "\n".join(
    rec["text"] for rec in expected_record["source_usages"]
).lower()

expected_count_compared = (
    "expected_event_count" in usage_blob
    and any(token in usage_blob for token in ("!=", "==", "len(", "count"))
)

expected_event_count_dynamic_binding_ready = bool(
    terminal_evaluations_required
    and expected_count_compared
)

expected_event_count_binding = {
    "mode": (
        "DERIVE_FROM_CURRENT_TERMINAL_EVALUATIONS_EVENT_SET"
        if expected_event_count_dynamic_binding_ready
        else "UNRESOLVED"
    ),
    "terminal_evaluations_required": terminal_evaluations_required,
    "expected_count_compared_in_source": expected_count_compared,
    "historical_callsites": expected_record["callsites"],
}

# ------------------------------------------------------------------
# 4. Static artifact bindings.
# ------------------------------------------------------------------
document_paths = candidate_existing_paths_from_json(
    preexec, plan, workplan, manifest
)

static_options = sorted(
    (
        set(manifest.get("backup_artifact_required_options") or [])
        | set(manifest.get("continuation_artifact_required_options") or [])
    )
    - set(DYNAMIC_BINDING_MODES)
)

static_bindings: dict[str, dict[str, Any]] = {}
unresolved_static = []

for opt in static_options:
    if opt in KNOWN_DIRECT_BINDINGS:
        p = Path(KNOWN_DIRECT_BINDINGS[opt]).resolve()
        static_bindings[opt] = {
            "status": "RESOLVED_DIRECT",
            "path": str(p),
            "exists": p.exists(),
            "sha256": sha256_file(p) if p.is_file() else None,
        }
        if not p.exists():
            unresolved_static.append(opt)
        continue

    if opt == "--receptor":
        # Resolve receptor only from already-frozen JSON documents. Never guess
        # from arbitrary PDB/CIF files.
        receptor_candidates = []
        for p in sorted(document_paths):
            name = p.name.lower()
            if p.suffix.lower() in (".pdb", ".cif", ".mmcif") or "receptor" in name:
                receptor_candidates.append(p)
        receptor_candidates = sorted(set(receptor_candidates))
        static_bindings[opt] = {
            "status": (
                "RESOLVED_FROM_FROZEN_DOCUMENTS"
                if len(receptor_candidates) == 1
                else "UNRESOLVED"
            ),
            "candidates": [
                {
                    "path": str(p),
                    "sha256": sha256_file(p) if p.is_file() else None,
                }
                for p in receptor_candidates
            ],
        }
        if len(receptor_candidates) != 1:
            unresolved_static.append(opt)
        continue

    expected_sha = KNOWN_STATIC_SHA_BY_OPTION.get(opt)
    if expected_sha is None:
        static_bindings[opt] = {
            "status": "UNRESOLVED_NO_FROZEN_SHA_MAPPING",
        }
        unresolved_static.append(opt)
        continue

    candidates = []
    # First exact file-content matches among frozen-document paths.
    for p in sorted(document_paths):
        if verify_known_sha_candidate(p, expected_sha):
            candidates.append(p)

    # Then content-addressed filename candidates.
    if not candidates:
        for p in find_sha_named_candidates(expected_sha):
            if verify_known_sha_candidate(p, expected_sha):
                candidates.append(p)

    candidates = sorted(set(candidates))
    static_bindings[opt] = {
        "status": (
            "RESOLVED_EXACT_SHA"
            if len(candidates) == 1
            else "UNRESOLVED"
        ),
        "expected_sha256": expected_sha,
        "candidates": [str(p) for p in candidates],
    }
    if len(candidates) != 1:
        unresolved_static.append(opt)

# ------------------------------------------------------------------
# 5. Dynamic artifact producer/consumer binding evidence.
# ------------------------------------------------------------------
dynamic_bindings = {}
unresolved_dynamic = []

producer_sources = {
    "--wave-manifest": search_cli,
    "--terminal-evaluations": terminal_cli,
    "--backup-commit": backup_cli,
    "--source-wave-manifest": continuation_cli,
}

producer_key_hints = {
    "--wave-manifest": ("WAVE_MANIFEST", "SEARCH_ARTIFACT", "MANIFEST"),
    "--terminal-evaluations": (
        "TERMINAL_EVALUATIONS", "TERMINAL_EVALUATION",
        "TERMINAL_ARTIFACT", "EVALUATIONS"
    ),
    "--backup-commit": ("BACKUP_COMMIT", "COMMIT", "LEDGER"),
    "--source-wave-manifest": (
        "SOURCE_WAVE_MANIFEST", "WAVE_MANIFEST", "MANIFEST"
    ),
}

for opt, mode in DYNAMIC_BINDING_MODES.items():
    cli = producer_sources[opt]
    text = cli["text"]
    keys = []
    for hint in producer_key_hints[opt]:
        # Exact stdout-like KEY= patterns or dict keys.
        if re.search(rf"['\"]?{re.escape(hint)}['\"]?\s*[:=]", text):
            keys.append(hint)
        if re.search(rf"print\s*\([^)]*{re.escape(hint)}", text):
            keys.append(hint)
    keys = sorted(set(keys))

    dynamic_bindings[opt] = {
        "mode": mode,
        "producer_path": cli["path"],
        "producer_sha256": cli["sha256"],
        "candidate_output_keys": keys,
        "resolved": bool(keys),
    }
    if not keys:
        unresolved_dynamic.append(opt)

# ------------------------------------------------------------------
# 6. Final classification.
# ------------------------------------------------------------------
binding_ready = bool(
    config_exact_resolved
    and expected_event_count_dynamic_binding_ready
    and not unresolved_static
    and not unresolved_dynamic
)

if binding_ready:
    classification = (
        "EXACT_TERMINAL_CONFIG_EXPECTED_EVENT_COUNT_STATIC_ARTIFACT_AND_"
        "DYNAMIC_RUNTIME_BINDINGS_RESOLVED_READY_TO_FREEZE_EXECUTION_BINDING_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R14_FREEZE_EXACT_REAL_EXECUTION_RUNTIME_"
        "BINDING_AUTHORITY"
    )
else:
    focused = []
    if not config_exact_resolved:
        focused.append("TERMINAL_CONFIG")
    if not expected_event_count_dynamic_binding_ready:
        focused.append("EXPECTED_EVENT_COUNT")
    if unresolved_static:
        focused.append("STATIC_ARTIFACTS")
    if unresolved_dynamic:
        focused.append("DYNAMIC_ARTIFACT_KEYS")

    classification = (
        "REAL_EXECUTION_RUNTIME_BINDINGS_PARTIALLY_RESOLVED_FAIL_CLOSED_"
        "REQUIRES_FOCUSED_BINDING_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R14_AUDIT_REMAINING_RUNTIME_BINDINGS_"
        + "_".join(focused)
    )

# ------------------------------------------------------------------
# 7. Reports.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## SELECTED TERMINAL ########\n"
    + json.dumps(
        {
            "path": terminal_rel,
            "sha256": terminal_sha,
            "config": config_record,
        },
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## EXPECTED EVENT COUNT ########\n"
    + json.dumps(expected_record, indent=2, sort_keys=True)
    + "\n\n######## STATIC BINDINGS ########\n"
    + json.dumps(static_bindings, indent=2, sort_keys=True)
    + "\n\n######## DYNAMIC BINDINGS ########\n"
    + json.dumps(dynamic_bindings, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R13",
    "status": "PASS",
    "classification": classification,
    "r12_manifest_sha256": manifest_sha,
    "selected_terminal_path": terminal_rel,
    "selected_terminal_sha256": terminal_sha,
    "config_binding_resolved": config_exact_resolved,
    "config_binding": config_binding,
    "config_record": config_record,
    "expected_event_count_dynamic_binding_ready":
        expected_event_count_dynamic_binding_ready,
    "expected_event_count_binding": expected_event_count_binding,
    "static_artifact_bindings": static_bindings,
    "unresolved_static_artifacts": unresolved_static,
    "dynamic_artifact_bindings": dynamic_bindings,
    "unresolved_dynamic_artifact_keys": unresolved_dynamic,
    "runtime_binding_ready": binding_ready,
    "execution_started": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"R12_MANIFEST_SHA256={manifest_sha}",
        f"SELECTED_TERMINAL={terminal_rel}",
        f"SELECTED_TERMINAL_SHA256={terminal_sha}",
        f"CONFIG_BINDING_RESOLVED={'true' if config_exact_resolved else 'false'}",
        f"CONFIG_CANDIDATE_COUNT={len(config_record['existing_candidates'])}",
        "CONFIG_CANDIDATES="
        + json.dumps(config_record["existing_candidates"], separators=(",", ":")),
        f"EXPECTED_EVENT_COUNT_DYNAMIC_BINDING_READY={'true' if expected_event_count_dynamic_binding_ready else 'false'}",
        "EXPECTED_EVENT_COUNT_BINDING="
        + json.dumps(expected_event_count_binding, sort_keys=True, separators=(",", ":")),
        "UNRESOLVED_STATIC_ARTIFACTS="
        + json.dumps(unresolved_static, separators=(",", ":")),
        "UNRESOLVED_DYNAMIC_ARTIFACT_KEYS="
        + json.dumps(unresolved_dynamic, separators=(",", ":")),
        f"RUNTIME_BINDING_READY={'true' if binding_ready else 'false'}",
        "EXECUTION_STARTED=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R13 FAILURE ====="
  tail -220 "$LOG"
  fail "$rc" "RUNTIME_ARGUMENT_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R12_MANIFEST_SHA256|SELECTED_TERMINAL|SELECTED_TERMINAL_SHA256|CONFIG_BINDING_RESOLVED|CONFIG_CANDIDATE_COUNT|CONFIG_CANDIDATES|EXPECTED_EVENT_COUNT_DYNAMIC_BINDING_READY|EXPECTED_EVENT_COUNT_BINDING|UNRESOLVED_STATIC_ARTIFACTS|UNRESOLVED_DYNAMIC_ARTIFACT_KEYS|RUNTIME_BINDING_READY|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
