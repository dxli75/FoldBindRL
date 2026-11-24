#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R14"
TMP_ROOT="/tmp/a_x"

R13_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R13_runtime_argument_bindings.json"

R13_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R13_audit_exact_terminal_executable_and_runtime_argument_bindings.sh"
R13_SCRIPT_SHA="8db2ce1caeb3f02f4dab3654ee60570de206056c3413e1f343faa1a5436df6b5"

R12_MANIFEST="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R12_REAL_execution_manifest.json"
R12_MANIFEST_SHA="2b6d8b655a561a234d888f75a143d70641c722be47a09056265b01a0a19e4035"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"

SELECTED_TERMINAL="$PROJECT/scripts/run/run_production_learning_cycle.py"
SELECTED_TERMINAL_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
SEARCH_RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"

BACKUP_RUNNER="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
BACKUP_RUNNER_SHA="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"

CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"

FIELD_SEMANTIC_SHA="de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d"
FIELD_EXPECTED_PATH="$PROJECT/cache/interaction_fields/${FIELD_SEMANTIC_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_remaining_runtime_bindings.json"
DETAILS="${TMP_ROOT}/${STAGE}_remaining_runtime_bindings.txt"
LOG="${TMP_ROOT}/${STAGE}_remaining_runtime_bindings.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_remaining_runtime_binding_excerpts.txt"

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
  "$R13_REPORT" "$R13_SCRIPT" "$R12_MANIFEST" \
  "$PREEXEC_AUTH" "$CONTROLLED_AUTH" "$PLAN" "$WORKPLAN" "$CANDIDATE_AUTH" \
  "$SELECTED_TERMINAL" "$SEARCH_RUNNER" "$BACKUP_RUNNER" "$CONTINUATION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R13_REPORT" \
  "$R13_SCRIPT" "$R13_SCRIPT_SHA" \
  "$R12_MANIFEST" "$R12_MANIFEST_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$CANDIDATE_SHA" \
  "$SELECTED_TERMINAL" "$SELECTED_TERMINAL_SHA" \
  "$SEARCH_RUNNER" "$SEARCH_RUNNER_SHA" \
  "$BACKUP_RUNNER" "$BACKUP_RUNNER_SHA" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$FIELD_EXPECTED_PATH" "$FIELD_SEMANTIC_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r13_report_s,
    r13_script_s, r13_script_sha,
    r12_manifest_s, r12_manifest_sha,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    candidate_auth_s, candidate_auth_sha,
    candidate_sha,
    selected_terminal_s, selected_terminal_sha,
    search_s, search_sha,
    backup_s, backup_sha,
    continuation_s, continuation_sha,
    field_expected_s, field_semantic_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R13_REPORT = Path(r13_report_s).resolve()
R13_SCRIPT = Path(r13_script_s).resolve()
R12_MANIFEST = Path(r12_manifest_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
SELECTED_TERMINAL = Path(selected_terminal_s).resolve()
SEARCH = Path(search_s).resolve()
BACKUP = Path(backup_s).resolve()
CONTINUATION = Path(continuation_s).resolve()
FIELD_EXPECTED = Path(field_expected_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CONFIG_CANDIDATES = [
    PROJECT / "configs/learning_cycles/pdl1_generic_v1.json",
    PROJECT / "configs/learning_cycles/pdl1_generic_v1_explore_v1.json",
    PROJECT / "configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json",
    PROJECT / "configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json",
    PROJECT / "configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json",
]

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

def recursively_collect_scalars(x: Any, prefix: tuple[str, ...] = ()) -> list[tuple[tuple[str, ...], Any]]:
    out = []
    if isinstance(x, dict):
        for k, v in x.items():
            out.extend(recursively_collect_scalars(v, prefix + (str(k),)))
    elif isinstance(x, list):
        for i, v in enumerate(x):
            out.extend(recursively_collect_scalars(v, prefix + (str(i),)))
    elif isinstance(x, (str, int, float, bool)) or x is None:
        out.append((prefix, x))
    return out

def load_structured(path: Path) -> Any:
    suffix = path.suffix.lower()
    if suffix == ".json":
        return json.loads(path.read_text(encoding="utf-8"))
    # YAML is optional; use PyYAML if available.
    if suffix in (".yaml", ".yml"):
        try:
            import yaml  # type: ignore
        except Exception:
            return None
        return yaml.safe_load(path.read_text(encoding="utf-8"))
    return None

def parse_python(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    options = []
    calls = []
    string_literals = []
    assignments = []
    guards = []
    functions = []

    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str):
            string_literals.append({
                "line": int(getattr(node, "lineno", 0) or 0),
                "value": node.value,
            })

        if isinstance(node, ast.Assign):
            assignments.append({
                "line": int(node.lineno),
                "text": source_segment(text, node)[:2000],
            })

        if isinstance(node, ast.If):
            guards.append({
                "line": int(node.lineno),
                "test": source_segment(text, node.test)[:1800],
            })

        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            functions.append({
                "symbol": node.name,
                "line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "mentions_training": any(
                    tok in body.lower()
                    for tok in (
                        "train", "training", "stage17", "optimizer",
                        "backward", "loss"
                    )
                ),
                "mentions_promotion": any(
                    tok in body.lower()
                    for tok in ("promotion", "promote", "registry")
                ),
                "mentions_terminal": "terminal" in body.lower(),
                "mentions_boltz": "boltz" in body.lower(),
                "mentions_esmfold": "esmfold" in body.lower() or "esm_fold" in body.lower(),
            })

        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func)
        calls.append({
            "line": int(node.lineno),
            "name": name,
            "text": source_segment(text, node)[:2600],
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
                options.append({
                    "line": int(node.lineno),
                    "options": names,
                    "kwargs": kwargs,
                })

    return {
        "text": text,
        "tree": tree,
        "options": options,
        "calls": calls,
        "string_literals": string_literals,
        "assignments": assignments,
        "guards": guards,
        "functions": functions,
    }

def get_option(parsed: dict[str, Any], opt: str) -> dict[str, Any] | None:
    for rec in parsed["options"]:
        if opt in rec["options"]:
            return rec
    return None

def project_text_files() -> list[Path]:
    out = []
    roots = [
        PROJECT / "scripts",
        PROJECT / "configs",
        PROJECT / "docs",
        PROJECT / "tests",
        PROJECT / "runs",
        PROJECT / "releases",
    ]
    for root in roots:
        if not root.exists():
            continue
        for p in root.rglob("*"):
            if not p.is_file():
                continue
            if p.suffix.lower() not in (
                ".sh", ".py", ".json", ".yaml", ".yml", ".md", ".txt"
            ):
                continue
            # Avoid enormous generated logs/artifacts.
            try:
                if p.stat().st_size > 2_000_000:
                    continue
            except Exception:
                continue
            out.append(p)
    return out

TEXT_FILES = project_text_files()

def read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        return ""

def cooccurrence_hits(needle_a: str, needle_b: str) -> list[dict[str, Any]]:
    hits = []
    for p in TEXT_FILES:
        text = read_text(p)
        if needle_a not in text or needle_b not in text:
            continue
        idx_a = text.find(needle_a)
        idx_b = text.find(needle_b)
        distance = abs(idx_a - idx_b)
        lo = max(0, min(idx_a, idx_b) - 500)
        hi = min(len(text), max(idx_a, idx_b) + max(len(needle_a), len(needle_b)) + 500)
        hits.append({
            "path": str(p.relative_to(PROJECT)),
            "distance": distance,
            "excerpt": text[lo:hi].replace("\x00", "")[:3500],
        })
    return sorted(hits, key=lambda x: (x["distance"], x["path"]))

def uppercase_keys_from_text(text: str) -> set[str]:
    keys = set()
    for m in re.finditer(r"\b([A-Z][A-Z0-9_]{3,})\s*=", text):
        keys.add(m.group(1))
    for m in re.finditer(r"['\"]([A-Z][A-Z0-9_]{3,})['\"]\s*:", text):
        keys.add(m.group(1))
    return keys

def semantic_key_candidates(keys: set[str], required_parts: tuple[str, ...]) -> list[str]:
    out = []
    for key in keys:
        low = key.lower()
        score = sum(1 for part in required_parts if part in low)
        if score >= max(1, len(required_parts) - 1):
            out.append(key)
    return sorted(out)

def shell_assignments(text: str) -> dict[str, str]:
    out = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*)=(?:\"([^\"]*)\"|'([^']*)'|([^\s#]+))", line)
        if not m:
            continue
        val = m.group(2) or m.group(3) or m.group(4) or ""
        out[m.group(1)] = val
    return out

def expand_simple_shell_value(value: str, assigns: dict[str, str]) -> str | None:
    value = value.strip().strip("'\"")
    if not value:
        return None
    env = {
        "PROJECT": str(PROJECT),
        "PWD": str(PROJECT),
    }
    env.update(assigns)

    def repl(m: re.Match[str]) -> str:
        name = m.group(1) or m.group(2)
        return env.get(name, m.group(0))

    current = value
    for _ in range(5):
        nxt = re.sub(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)", repl, current)
        if nxt == current:
            break
        current = nxt

    if "$" in current or "`" in current or "$(" in current:
        return None
    return current

def historical_option_values(runner_name: str, option: str) -> list[dict[str, Any]]:
    results = []
    pat = re.compile(re.escape(option) + r"\s+(\"[^\"]+\"|'[^']+'|[^\s\\]+)")
    for p in TEXT_FILES:
        if p.suffix.lower() not in (".sh", ".py", ".md", ".txt"):
            continue
        text = read_text(p)
        if runner_name not in text or option not in text:
            continue
        assigns = shell_assignments(text)
        for m in pat.finditer(text):
            raw = m.group(1)
            expanded = expand_simple_shell_value(raw, assigns)
            rec = {
                "path": str(p.relative_to(PROJECT)),
                "raw": raw,
                "expanded": expanded,
                "exists": False,
                "resolved_path": None,
                "sha256": None,
            }
            if expanded:
                pp = Path(expanded)
                if not pp.is_absolute():
                    pp = PROJECT / pp
                try:
                    pp = pp.resolve()
                except Exception:
                    pass
                rec["resolved_path"] = str(pp)
                rec["exists"] = pp.exists()
                if pp.is_file():
                    rec["sha256"] = sha256_file(pp)
            results.append(rec)
    return results

def json_contains_value(x: Any, target: str) -> bool:
    if isinstance(x, dict):
        return any(
            json_contains_value(k, target) or json_contains_value(v, target)
            for k, v in x.items()
        )
    if isinstance(x, list):
        return any(json_contains_value(v, target) for v in x)
    return x == target

def json_strings_matching(x: Any, predicate) -> list[str]:
    return [s for s in recursively_collect_strings(x) if predicate(s)]

# ------------------------------------------------------------------
# 1. Exact prior-state prerequisites.
# ------------------------------------------------------------------
for path, expected, label in (
    (R13_SCRIPT, r13_script_sha, "R13_SCRIPT"),
    (R12_MANIFEST, r12_manifest_sha, "R12_MANIFEST"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
    (SELECTED_TERMINAL, selected_terminal_sha, "SELECTED_TERMINAL"),
    (SEARCH, search_sha, "SEARCH_RUNNER"),
    (BACKUP, backup_sha, "BACKUP_RUNNER"),
    (CONTINUATION, continuation_sha, "CONTINUATION_RUNNER"),
):
    require_sha(path, expected, label)

r13 = load_json(R13_REPORT)
manifest = load_json(R12_MANIFEST)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)
candidate_auth = load_json(CANDIDATE_AUTH)

if r13.get("status") != "PASS":
    raise BoundaryError("R13_NOT_PASS")
if r13.get("runtime_binding_ready") is not False:
    raise BoundaryError("R13_RUNTIME_BINDING_UNEXPECTEDLY_READY")
if r13.get("selected_terminal_path") != str(SELECTED_TERMINAL.relative_to(PROJECT)):
    raise BoundaryError(
        "R13_SELECTED_TERMINAL_DIFFERS:"
        + str(r13.get("selected_terminal_path"))
    )
if r13.get("expected_event_count_dynamic_binding_ready") is not True:
    raise BoundaryError("R13_EXPECTED_EVENT_COUNT_NOT_READY")

# ------------------------------------------------------------------
# 2. Audit whether selected terminal can be invoked terminal-only.
#    This is required before resolving --config.
# ------------------------------------------------------------------
terminal_parsed = parse_python(SELECTED_TERMINAL)
terminal_options = sorted({
    opt for rec in terminal_parsed["options"] for opt in rec["options"]
})

stage_control_options = [
    opt for opt in terminal_options
    if any(
        tok in opt.lower()
        for tok in (
            "stage", "stop", "resume", "through", "until",
            "only", "skip", "train", "promotion", "promote"
        )
    )
]

terminal_text_low = terminal_parsed["text"].lower()

training_tokens = {
    "stage17": "stage17" in terminal_text_low,
    "training": "training" in terminal_text_low or "train" in terminal_text_low,
    "optimizer": "optimizer" in terminal_text_low,
    "backward": "backward" in terminal_text_low,
}
promotion_tokens = {
    "promotion": "promotion" in terminal_text_low,
    "promote": "promote" in terminal_text_low,
    "registry": "registry" in terminal_text_low,
}

terminal_only_guard_evidence = []
for rec in terminal_parsed["guards"]:
    test = rec["test"].lower()
    if (
        any(tok in test for tok in ("stage", "stop", "resume", "skip", "train", "promot"))
        and any(op in test for op in ("==", "!=", " in ", "not ", "<=", ">="))
    ):
        terminal_only_guard_evidence.append(rec)

terminal_only_cli_candidates = [
    opt for opt in stage_control_options
    if any(
        tok in opt.lower()
        for tok in (
            "stop", "until", "through", "stage", "resume",
            "skip-train", "no-train", "disable-train",
            "skip-promotion", "no-promotion"
        )
    )
]

selected_terminal_requires_safety_audit = bool(
    any(training_tokens.values()) or any(promotion_tokens.values())
)
terminal_only_control_present = bool(
    terminal_only_cli_candidates and terminal_only_guard_evidence
)

# ------------------------------------------------------------------
# 3. Resolve --config by frozen provenance, not filename intuition.
# ------------------------------------------------------------------
config_records = []
frozen_docs = {
    "preexec": preexec,
    "controlled": controlled,
    "plan": plan,
    "workplan": workplan,
    "candidate_auth": candidate_auth,
    "manifest": manifest,
}

for path in CONFIG_CANDIDATES:
    if not path.is_file():
        raise BoundaryError(f"CONFIG_CANDIDATE_MISSING:{path}")
    cfg_sha = sha256_file(path)
    cfg = load_structured(path)
    if not isinstance(cfg, dict):
        raise BoundaryError(f"CONFIG_NOT_OBJECT:{path}")

    exact_refs = []
    for doc_name, doc in frozen_docs.items():
        if json_contains_value(doc, str(path)) or json_contains_value(doc, str(path.relative_to(PROJECT))):
            exact_refs.append(f"{doc_name}:path")
        if json_contains_value(doc, cfg_sha):
            exact_refs.append(f"{doc_name}:sha256")

    co_hits = []
    for provenance_token in (
        candidate_sha,
        workplan_sha,
        preexec_sha,
        plan_sha,
        candidate_auth_sha,
    ):
        hits = cooccurrence_hits(path.name, provenance_token)
        if hits:
            co_hits.extend({
                "token": provenance_token,
                **hit,
            } for hit in hits[:8])

    callsite_hits = []
    for p in TEXT_FILES:
        if p.suffix.lower() not in (".sh", ".py", ".md", ".txt"):
            continue
        text = read_text(p)
        if SELECTED_TERMINAL.name not in text or "--config" not in text:
            continue
        if path.name in text or str(path) in text or str(path.relative_to(PROJECT)) in text:
            callsite_hits.append(str(p.relative_to(PROJECT)))

    # Match frozen scalar leaf names and values. This is support only.
    cfg_scalars = recursively_collect_scalars(cfg)
    workplan_scalars = recursively_collect_scalars(workplan)
    workplan_by_leaf = defaultdict(set)
    for pth, value in workplan_scalars:
        if pth:
            workplan_by_leaf[pth[-1]].add(json.dumps(value, sort_keys=True))
    scalar_matches = []
    for pth, value in cfg_scalars:
        if not pth:
            continue
        leaf = pth[-1]
        rep = json.dumps(value, sort_keys=True)
        if rep in workplan_by_leaf.get(leaf, set()):
            scalar_matches.append({
                "path": ".".join(pth),
                "leaf": leaf,
                "value": value,
            })

    config_records.append({
        "path": str(path),
        "sha256": cfg_sha,
        "exact_frozen_references": sorted(set(exact_refs)),
        "provenance_cooccurrence_hits": co_hits[:20],
        "production_cycle_callsites": sorted(set(callsite_hits)),
        "workplan_scalar_match_count": len(scalar_matches),
        "workplan_scalar_matches": scalar_matches[:40],
    })

# Strong config resolution requires exactly one config with an exact frozen
# reference OR exactly one with a production-cycle callsite that co-occurs with
# current candidate/workplan authority.
strong_config_candidates = []
for rec in config_records:
    strong = bool(rec["exact_frozen_references"])
    if not strong:
        strong = bool(
            rec["production_cycle_callsites"]
            and rec["provenance_cooccurrence_hits"]
        )
    if strong:
        strong_config_candidates.append(rec)

config_binding_resolved = len(strong_config_candidates) == 1
resolved_config = strong_config_candidates[0] if config_binding_resolved else None

# ------------------------------------------------------------------
# 4. Resolve interaction field by semantic identity, not content SHA.
# ------------------------------------------------------------------
field_record: dict[str, Any] = {
    "path": str(FIELD_EXPECTED),
    "exists": FIELD_EXPECTED.is_file(),
    "semantic_sha256": field_semantic_sha,
    "content_sha256": sha256_file(FIELD_EXPECTED) if FIELD_EXPECTED.is_file() else None,
    "semantic_identity_inside_document": False,
    "historical_backup_values": historical_option_values(BACKUP.name, "--field-artifact"),
    "historical_continuation_values": historical_option_values(
        CONTINUATION.name, "--field-artifact"
    ),
}

if FIELD_EXPECTED.is_file():
    try:
        field_json = load_json(FIELD_EXPECTED)
        field_record["semantic_identity_inside_document"] = (
            json_contains_value(field_json, field_semantic_sha)
            or FIELD_EXPECTED.stem == field_semantic_sha
        )
    except Exception:
        field_record["semantic_identity_inside_document"] = (
            FIELD_EXPECTED.stem == field_semantic_sha
        )

field_binding_resolved = bool(
    FIELD_EXPECTED.is_file()
    and FIELD_EXPECTED.stem == field_semantic_sha
    and field_record["semantic_identity_inside_document"]
)

# ------------------------------------------------------------------
# 5. Resolve receptor from frozen docs + historical exact runner calls.
# ------------------------------------------------------------------
receptor_historical = (
    historical_option_values(BACKUP.name, "--receptor")
    + historical_option_values(CONTINUATION.name, "--receptor")
)

receptor_existing = []
for rec in receptor_historical:
    if rec["exists"] and rec["resolved_path"]:
        p = Path(rec["resolved_path"])
        if p.is_file() and p.suffix.lower() in (".pdb", ".cif", ".mmcif"):
            receptor_existing.append({
                "path": str(p),
                "sha256": rec["sha256"],
                "source": rec["path"],
            })

# Frozen JSON references to structure-like files.
for doc_name, doc in frozen_docs.items():
    for s in recursively_collect_strings(doc):
        low = s.lower()
        if not low.endswith((".pdb", ".cif", ".mmcif")):
            continue
        p = Path(s)
        if not p.is_absolute():
            p = PROJECT / p
        try:
            p = p.resolve()
        except Exception:
            continue
        if p.is_file():
            receptor_existing.append({
                "path": str(p),
                "sha256": sha256_file(p),
                "source": f"frozen:{doc_name}",
            })

# Deduplicate by exact path+sha.
seen = set()
dedup_receptors = []
for rec in receptor_existing:
    key = (rec["path"], rec["sha256"])
    if key in seen:
        continue
    seen.add(key)
    dedup_receptors.append(rec)

# Strong receptor resolution requires exactly one exact structure identity,
# even if referenced by multiple sources.
receptor_identities = defaultdict(list)
for rec in dedup_receptors:
    receptor_identities[(rec["path"], rec["sha256"])].append(rec["source"])

receptor_binding_resolved = len(receptor_identities) == 1
resolved_receptor = None
if receptor_binding_resolved:
    (path_sha, sources), = receptor_identities.items()
    resolved_receptor = {
        "path": path_sha[0],
        "sha256": path_sha[1],
        "sources": sorted(set(sources)),
    }

# ------------------------------------------------------------------
# 6. Resolve dynamic producer keys and alias semantics.
# ------------------------------------------------------------------
search_parsed = parse_python(SEARCH)
backup_parsed = parse_python(BACKUP)
continuation_parsed = parse_python(CONTINUATION)

producer_keys = {
    "search": uppercase_keys_from_text(search_parsed["text"]),
    "terminal": uppercase_keys_from_text(terminal_parsed["text"]),
    "backup": uppercase_keys_from_text(backup_parsed["text"]),
    "continuation": uppercase_keys_from_text(continuation_parsed["text"]),
}

# Historical scripts often consume stdout via grep/cut/jq. Collect uppercase
# keys only within files that mention the relevant producer.
historical_key_evidence = {
    "search": Counter(),
    "terminal": Counter(),
    "backup": Counter(),
    "continuation": Counter(),
}

producer_names = {
    "search": SEARCH.name,
    "terminal": SELECTED_TERMINAL.name,
    "backup": BACKUP.name,
    "continuation": CONTINUATION.name,
}

for label, runner_name in producer_names.items():
    for p in TEXT_FILES:
        if p.suffix.lower() not in (".sh", ".py", ".md", ".txt"):
            continue
        text = read_text(p)
        if runner_name not in text:
            continue
        for key in uppercase_keys_from_text(text):
            historical_key_evidence[label][key] += 1

def choose_key(
    producer_label: str,
    required_parts: tuple[str, ...],
    preferred: tuple[str, ...] = (),
) -> dict[str, Any]:
    source_keys = set(producer_keys[producer_label])
    historical = historical_key_evidence[producer_label]

    candidates = semantic_key_candidates(
        source_keys | set(historical.keys()),
        required_parts,
    )

    for p in preferred:
        if p in candidates:
            return {
                "resolved": True,
                "key": p,
                "candidates": candidates,
                "source_declared": p in source_keys,
                "historical_count": historical[p],
            }

    # Exact unique source-declared semantic key is strong.
    source_candidates = [k for k in candidates if k in source_keys]
    if len(source_candidates) == 1:
        k = source_candidates[0]
        return {
            "resolved": True,
            "key": k,
            "candidates": candidates,
            "source_declared": True,
            "historical_count": historical[k],
        }

    # Exact unique key with >=2 historical references is also strong.
    repeated = [k for k in candidates if historical[k] >= 2]
    if len(repeated) == 1:
        k = repeated[0]
        return {
            "resolved": True,
            "key": k,
            "candidates": candidates,
            "source_declared": k in source_keys,
            "historical_count": historical[k],
        }

    return {
        "resolved": False,
        "key": None,
        "candidates": candidates,
        "source_candidates": source_candidates,
        "historical_counts": {
            k: historical[k] for k in candidates
        },
    }

wave_key = choose_key(
    "search",
    ("wave", "manifest"),
    preferred=("WAVE_MANIFEST", "WAVE_MANIFEST_PATH", "SEARCH_WAVE_MANIFEST"),
)
terminal_eval_key = choose_key(
    "terminal",
    ("terminal", "evaluation"),
    preferred=(
        "TERMINAL_EVALUATIONS",
        "TERMINAL_EVALUATIONS_PATH",
        "TERMINAL_EVALUATION_ARTIFACT",
    ),
)
backup_commit_key = choose_key(
    "backup",
    ("backup", "commit"),
    preferred=("BACKUP_COMMIT", "BACKUP_COMMIT_PATH", "NATIVE_BACKUP_COMMIT"),
)

# source-wave-manifest is not a fourth producer. It should alias the same
# Round-1 search wave manifest consumed by backup --wave-manifest.
source_wave_alias_ready = bool(wave_key["resolved"])

dynamic_bindings = {
    "--wave-manifest": {
        "producer": "search",
        **wave_key,
    },
    "--terminal-evaluations": {
        "producer": "terminal",
        **terminal_eval_key,
    },
    "--backup-commit": {
        "producer": "backup",
        **backup_commit_key,
    },
    "--source-wave-manifest": {
        "producer": "search",
        "alias_of": "--wave-manifest",
        "resolved": source_wave_alias_ready,
        "key": wave_key.get("key"),
    },
}

unresolved_dynamic = sorted(
    opt for opt, rec in dynamic_bindings.items()
    if not rec.get("resolved")
)

# ------------------------------------------------------------------
# 7. Historical alias proof for wave-manifest/source-wave-manifest.
# ------------------------------------------------------------------
backup_wave_values = historical_option_values(BACKUP.name, "--wave-manifest")
continuation_source_wave_values = historical_option_values(
    CONTINUATION.name, "--source-wave-manifest"
)

backup_wave_existing = {
    (rec["resolved_path"], rec["sha256"])
    for rec in backup_wave_values
    if rec["exists"] and rec["resolved_path"]
}
continuation_wave_existing = {
    (rec["resolved_path"], rec["sha256"])
    for rec in continuation_source_wave_values
    if rec["exists"] and rec["resolved_path"]
}
wave_alias_historical_overlap = sorted(
    backup_wave_existing & continuation_wave_existing
)

# ------------------------------------------------------------------
# 8. Decide remaining blockers.
# ------------------------------------------------------------------
blockers = []

if selected_terminal_requires_safety_audit and not terminal_only_control_present:
    blockers.append("SELECTED_TERMINAL_TERMINAL_ONLY_CONTROL_UNPROVEN")

if not config_binding_resolved:
    blockers.append(
        f"TERMINAL_CONFIG_STRONG_CANDIDATE_COUNT={len(strong_config_candidates)}"
    )

if not field_binding_resolved:
    blockers.append("FIELD_SEMANTIC_BINDING_UNRESOLVED")

if not receptor_binding_resolved:
    blockers.append(
        f"RECEPTOR_IDENTITY_COUNT={len(receptor_identities)}"
    )

if unresolved_dynamic:
    blockers.append(
        "DYNAMIC_KEYS_UNRESOLVED=" + ",".join(unresolved_dynamic)
    )

runtime_binding_ready = not blockers

if runtime_binding_ready:
    classification = (
        "REMAINING_RUNTIME_BINDINGS_RESOLVED_SELECTED_TERMINAL_SAFELY_BOUND_"
        "CONFIG_FIELD_RECEPTOR_AND_DYNAMIC_KEYS_READY_TO_FREEZE_EXECUTION_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R15_FREEZE_EXACT_REAL_EXECUTION_RUNTIME_"
        "BINDING_AUTHORITY"
    )
else:
    classification = (
        "REMAINING_RUNTIME_BINDINGS_AUDITED_FAIL_CLOSED_FOCUSED_BLOCKERS_"
        "IDENTIFIED_BEFORE_REAL_EXECUTION"
    )

    if "SELECTED_TERMINAL_TERMINAL_ONLY_CONTROL_UNPROVEN" in blockers:
        next_stage = (
            "120F30E_R9F_C3_R8C13_R15_AUDIT_OR_BUILD_DEDICATED_"
            "TERMINAL_ONLY_EXECUTION_ENTRYPOINT_BOUNDARY"
        )
    elif not config_binding_resolved:
        next_stage = (
            "120F30E_R9F_C3_R8C13_R15_AUDIT_EXACT_TERMINAL_CONFIG_PROVENANCE"
        )
    elif not receptor_binding_resolved or not field_binding_resolved:
        next_stage = (
            "120F30E_R9F_C3_R8C13_R15_AUDIT_EXACT_STATIC_GEOMETRY_"
            "RECEPTOR_AND_FIELD_BINDINGS"
        )
    else:
        next_stage = (
            "120F30E_R9F_C3_R8C13_R15_AUDIT_EXACT_RUNTIME_OUTPUT_KEYS"
        )

# ------------------------------------------------------------------
# 9. Reports.
# ------------------------------------------------------------------
config_summary = [
    {
        "path": rec["path"],
        "sha256": rec["sha256"],
        "exact_frozen_references": rec["exact_frozen_references"],
        "production_cycle_callsites": rec["production_cycle_callsites"],
        "provenance_cooccurrence_count": len(rec["provenance_cooccurrence_hits"]),
        "workplan_scalar_match_count": rec["workplan_scalar_match_count"],
    }
    for rec in config_records
]

receptor_summary = [
    {
        "path": path,
        "sha256": sha,
        "sources": sorted(set(sources)),
    }
    for (path, sha), sources in receptor_identities.items()
]

EXCERPTS.write_text(
    "######## SELECTED TERMINAL SAFETY ########\n"
    + json.dumps(
        {
            "path": str(SELECTED_TERMINAL.relative_to(PROJECT)),
            "sha256": selected_terminal_sha,
            "stage_control_options": stage_control_options,
            "terminal_only_cli_candidates": terminal_only_cli_candidates,
            "terminal_only_guard_evidence": terminal_only_guard_evidence,
            "training_tokens": training_tokens,
            "promotion_tokens": promotion_tokens,
        },
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## CONFIG RECORDS ########\n"
    + json.dumps(config_records, indent=2, sort_keys=True)
    + "\n\n######## FIELD ########\n"
    + json.dumps(field_record, indent=2, sort_keys=True)
    + "\n\n######## RECEPTOR HISTORICAL ########\n"
    + json.dumps(receptor_historical, indent=2, sort_keys=True)
    + "\n\n######## RECEPTOR RESOLVED IDENTITIES ########\n"
    + json.dumps(receptor_summary, indent=2, sort_keys=True)
    + "\n\n######## PRODUCER KEYS ########\n"
    + json.dumps(
        {k: sorted(v) for k, v in producer_keys.items()},
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## HISTORICAL KEY EVIDENCE ########\n"
    + json.dumps(
        {
            k: dict(v.most_common())
            for k, v in historical_key_evidence.items()
        },
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## DYNAMIC BINDINGS ########\n"
    + json.dumps(dynamic_bindings, indent=2, sort_keys=True)
    + "\n\n######## HISTORICAL WAVE ALIAS OVERLAP ########\n"
    + json.dumps(wave_alias_historical_overlap, indent=2)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R14",
    "status": "PASS",
    "classification": classification,
    "selected_terminal_path": str(SELECTED_TERMINAL.relative_to(PROJECT)),
    "selected_terminal_sha256": selected_terminal_sha,
    "selected_terminal_requires_safety_audit": selected_terminal_requires_safety_audit,
    "terminal_only_control_present": terminal_only_control_present,
    "stage_control_options": stage_control_options,
    "terminal_only_cli_candidates": terminal_only_cli_candidates,
    "terminal_only_guard_evidence": terminal_only_guard_evidence,
    "config_binding_resolved": config_binding_resolved,
    "strong_config_candidate_count": len(strong_config_candidates),
    "resolved_config": resolved_config,
    "config_candidates": config_summary,
    "field_binding_resolved": field_binding_resolved,
    "field_binding": field_record,
    "receptor_binding_resolved": receptor_binding_resolved,
    "resolved_receptor": resolved_receptor,
    "receptor_candidates": receptor_summary,
    "expected_event_count_dynamic_binding_ready":
        r13.get("expected_event_count_dynamic_binding_ready"),
    "dynamic_artifact_bindings": dynamic_bindings,
    "unresolved_dynamic_artifact_keys": unresolved_dynamic,
    "wave_alias_historical_overlap": wave_alias_historical_overlap,
    "runtime_binding_ready": runtime_binding_ready,
    "blockers": blockers,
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
        f"SELECTED_TERMINAL={SELECTED_TERMINAL.relative_to(PROJECT)}",
        f"SELECTED_TERMINAL_SHA256={selected_terminal_sha}",
        f"SELECTED_TERMINAL_REQUIRES_SAFETY_AUDIT={'true' if selected_terminal_requires_safety_audit else 'false'}",
        f"TERMINAL_ONLY_CONTROL_PRESENT={'true' if terminal_only_control_present else 'false'}",
        "STAGE_CONTROL_OPTIONS="
        + json.dumps(stage_control_options, separators=(",", ":")),
        "TERMINAL_ONLY_CLI_CANDIDATES="
        + json.dumps(terminal_only_cli_candidates, separators=(",", ":")),
        f"CONFIG_BINDING_RESOLVED={'true' if config_binding_resolved else 'false'}",
        f"STRONG_CONFIG_CANDIDATE_COUNT={len(strong_config_candidates)}",
        "RESOLVED_CONFIG="
        + json.dumps(resolved_config, sort_keys=True, separators=(",", ":")),
        f"FIELD_BINDING_RESOLVED={'true' if field_binding_resolved else 'false'}",
        f"FIELD_PATH={FIELD_EXPECTED}",
        f"FIELD_SEMANTIC_SHA256={field_semantic_sha}",
        f"FIELD_CONTENT_SHA256={field_record.get('content_sha256') or ''}",
        f"RECEPTOR_BINDING_RESOLVED={'true' if receptor_binding_resolved else 'false'}",
        f"RECEPTOR_IDENTITY_COUNT={len(receptor_identities)}",
        "RESOLVED_RECEPTOR="
        + json.dumps(resolved_receptor, sort_keys=True, separators=(",", ":")),
        "EXPECTED_EVENT_COUNT_DYNAMIC_BINDING_READY=true",
        "DYNAMIC_ARTIFACT_BINDINGS="
        + json.dumps(dynamic_bindings, sort_keys=True, separators=(",", ":")),
        "UNRESOLVED_DYNAMIC_ARTIFACT_KEYS="
        + json.dumps(unresolved_dynamic, separators=(",", ":")),
        f"WAVE_ALIAS_HISTORICAL_OVERLAP_COUNT={len(wave_alias_historical_overlap)}",
        "BLOCKERS="
        + json.dumps(blockers, separators=(",", ":")),
        f"RUNTIME_BINDING_READY={'true' if runtime_binding_ready else 'false'}",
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
  echo "===== R8C13_R14 FAILURE ====="
  tail -240 "$LOG"
  fail "$rc" "REMAINING_RUNTIME_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|SELECTED_TERMINAL|SELECTED_TERMINAL_SHA256|SELECTED_TERMINAL_REQUIRES_SAFETY_AUDIT|TERMINAL_ONLY_CONTROL_PRESENT|STAGE_CONTROL_OPTIONS|TERMINAL_ONLY_CLI_CANDIDATES|CONFIG_BINDING_RESOLVED|STRONG_CONFIG_CANDIDATE_COUNT|RESOLVED_CONFIG|FIELD_BINDING_RESOLVED|FIELD_PATH|FIELD_SEMANTIC_SHA256|FIELD_CONTENT_SHA256|RECEPTOR_BINDING_RESOLVED|RECEPTOR_IDENTITY_COUNT|RESOLVED_RECEPTOR|EXPECTED_EVENT_COUNT_DYNAMIC_BINDING_READY|DYNAMIC_ARTIFACT_BINDINGS|UNRESOLVED_DYNAMIC_ARTIFACT_KEYS|WAVE_ALIAS_HISTORICAL_OVERLAP_COUNT|BLOCKERS|RUNTIME_BINDING_READY|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
