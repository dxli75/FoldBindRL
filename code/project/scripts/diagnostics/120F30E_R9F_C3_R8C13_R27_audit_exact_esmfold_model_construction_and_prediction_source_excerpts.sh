#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R27"
TMP_ROOT="/tmp/a_x"

R26_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R26_esmfold_object_flow_api_audit.json"
R26_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R26_audit_ambiguous_esmfold_factory_predictor_by_object_flow.sh"
R26_SCRIPT_SHA="eff559b1055279edb0b2ceef6e8be6488ce8d66c6640205f2ea81835c686bfd5"

R24_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R24_adapter_install.json"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

REPORT="${TMP_ROOT}/${STAGE}_exact_esmfold_source_excerpts.json"
DETAILS="${TMP_ROOT}/${STAGE}_exact_esmfold_source_excerpts.txt"
LOG="${TMP_ROOT}/${STAGE}_exact_esmfold_source_excerpts.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_exact_esmfold_source_excerpts_full.txt"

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

for p in "$R26_REPORT" "$R26_SCRIPT" "$R24_REPORT" "$ADAPTER"; do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R26_REPORT" "$R26_SCRIPT" "$R26_SCRIPT_SHA" \
  "$R24_REPORT" "$ADAPTER" "$ADAPTER_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r26_report_s, r26_script_s, r26_script_sha,
    r24_report_s, adapter_s, adapter_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R26_REPORT = Path(r26_report_s).resolve()
R26_SCRIPT = Path(r26_script_s).resolve()
R24_REPORT = Path(r24_report_s).resolve()
ADAPTER = Path(adapter_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

PRIMARY_REL = [
    "src/foldbindrl/workers/esmfold_batch.py",
    "src/foldbindrl/mcts/portfolio_esmfold_bridge.py",
    "src/foldbindrl/workers/terminal_esmfold.py",
    "scripts/data/build_mcts_terminal_candidate_portfolio.py",
    "scripts/data/build_structure_terminal_workplan.py",
    "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py",
    "scripts/data/cache_production_terminal_evaluations.py",
]

ESMFOLD_LEXICAL = (
    "esmfold",
    "esm_fold",
    "esm-fold",
    "esm for protein folding",
)

MODEL_CONSTRUCTOR_MARKERS = (
    "esm.pretrained.esmfold_v1",
    "pretrained.esmfold_v1",
    "esmfold_v1",
    "esmforproteinfolding",
    "torch.hub.load",
    "from_pretrained",
    "load_model_and_alphabet",
    "load_model",
    "load_backend",
)

PREDICT_MARKERS = (
    "infer_pdb",
    "infer_pdbs",
    ".infer(",
    ".predict(",
    ".fold(",
    "output_to_pdb",
)

PROCESS_CALLS = {
    "subprocess.run",
    "subprocess.Popen",
    "subprocess.check_call",
    "subprocess.check_output",
    "os.system",
    "os.popen",
    "asyncio.create_subprocess_exec",
    "asyncio.create_subprocess_shell",
}

MODELISH_NAMES = (
    "model",
    "backend",
    "esmfold",
    "folding_model",
    "runner",
    "worker",
)

PREDICT_METHOD_NAMES = {
    "infer_pdb",
    "infer_pdbs",
    "infer",
    "predict",
    "fold",
    "forward",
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
    obj = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(obj, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return obj

def callable_name(node: ast.AST) -> str:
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

def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        return (ast.get_source_segment(text, node) or "").strip()
    except Exception:
        return ""

def module_name(path: Path) -> str | None:
    rel = path.relative_to(PROJECT)
    if rel.parts and rel.parts[0] == "src":
        return ".".join(rel.with_suffix("").parts[1:])
    return None

def resolve_project_module(module: str) -> Path | None:
    if not module.startswith("foldbindrl."):
        return None
    rel = Path("src") / Path(*module.split("."))
    py = PROJECT / rel.with_suffix(".py")
    if py.is_file():
        return py.resolve()
    init = PROJECT / rel / "__init__.py"
    if init.is_file():
        return init.resolve()
    return None

def import_alias_map(tree: ast.Module) -> dict[str, str]:
    aliases = {}
    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                aliases[alias.asname or alias.name] = alias.name
        elif isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                aliases[alias.asname or alias.name] = f"{node.module}.{alias.name}"
    return aliases

def normalize_callable(name: str, aliases: dict[str, str]) -> str:
    if not name:
        return ""
    parts = name.split(".")
    root = parts[0]
    if root not in aliases:
        return name
    mapped = aliases[root]
    if len(parts) == 1:
        return mapped
    return mapped + "." + ".".join(parts[1:])

def enclosing_function(node: ast.AST, parents: dict[int, ast.AST]) -> str | None:
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur.name
        cur = parents.get(id(cur))
    return None

def parent_map(tree: ast.AST) -> dict[int, ast.AST]:
    out = {}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[id(child)] = parent
    return out

def assignment_targets(node: ast.AST) -> list[str]:
    if isinstance(node, ast.Name):
        return [node.id]
    if isinstance(node, ast.Attribute):
        return [callable_name(node)]
    if isinstance(node, (ast.Tuple, ast.List)):
        out = []
        for elt in node.elts:
            out.extend(assignment_targets(elt))
        return out
    return []

def extract_string_literals(node: ast.AST) -> list[str]:
    vals = []
    for sub in ast.walk(node):
        if isinstance(sub, ast.Constant) and isinstance(sub.value, str):
            vals.append(sub.value)
    return vals

def parse_source(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parents = parent_map(tree)
    aliases = import_alias_map(tree)

    imports = [
        {
            "local": local,
            "resolved": resolved,
        }
        for local, resolved in sorted(aliases.items())
    ]

    lexical_lines = []
    for lineno, line in enumerate(text.splitlines(), 1):
        low = line.lower()
        if any(tok in low for tok in ESMFOLD_LEXICAL):
            lexical_lines.append({
                "line": lineno,
                "text": line.strip()[:1800],
            })

    constructor_calls = []
    process_calls = []
    predict_calls = []
    helper_calls = []
    assigned_calls = []
    classes = []
    functions = []

    for node in ast.walk(tree):
        if isinstance(node, ast.ClassDef):
            body = source_segment(text, node)
            if any(tok in body.lower() or tok in node.name.lower() for tok in ESMFOLD_LEXICAL):
                classes.append({
                    "symbol": node.name,
                    "line": int(node.lineno),
                    "methods": [
                        child.name for child in node.body
                        if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef))
                    ],
                    "excerpt": body[:5000],
                })

        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            if any(tok in body.lower() or tok in node.name.lower() for tok in ESMFOLD_LEXICAL):
                functions.append({
                    "symbol": node.name,
                    "line": int(node.lineno),
                    "end_line": int(getattr(node, "end_lineno", node.lineno)),
                    "args": [a.arg for a in node.args.args] + [a.arg for a in node.args.kwonlyargs],
                    "excerpt": body[:7000],
                })

        if not isinstance(node, ast.Call):
            continue

        raw_name = callable_name(node.func)
        norm_name = normalize_callable(raw_name, aliases)
        call_text = source_segment(text, node)
        low = f"{raw_name} {norm_name} {call_text}".lower()
        fn = enclosing_function(node, parents)

        call_rec = {
            "line": int(node.lineno),
            "function": fn,
            "raw_name": raw_name,
            "normalized_name": norm_name,
            "text": call_text[:2600],
        }

        if any(marker in low for marker in MODEL_CONSTRUCTOR_MARKERS):
            constructor_calls.append(call_rec)

        if raw_name in PROCESS_CALLS or norm_name in PROCESS_CALLS:
            strings = extract_string_literals(node)
            proc = {
                **call_rec,
                "string_literals": strings,
                "esmfold_related": any(
                    tok in " ".join(strings).lower() or tok in low
                    for tok in ESMFOLD_LEXICAL
                ),
            }
            process_calls.append(proc)

        method = raw_name.split(".")[-1] if raw_name else ""
        if method in PREDICT_METHOD_NAMES or any(marker in low for marker in PREDICT_MARKERS):
            predict_calls.append(call_rec)

        # Collect project helper calls for recursive tracing.
        root = raw_name.split(".")[0] if raw_name else ""
        resolved_import = aliases.get(root)
        if resolved_import and resolved_import.startswith("foldbindrl."):
            helper_calls.append({
                **call_rec,
                "import_root": root,
                "import_resolved": resolved_import,
            })

    # Map constructor/process calls that are direct RHS of assignment.
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Assign, ast.AnnAssign)):
            continue

        if isinstance(node, ast.Assign):
            value = node.value
            targets = []
            for target in node.targets:
                targets.extend(assignment_targets(target))
        else:
            value = node.value
            targets = assignment_targets(node.target)

        if value is None or not isinstance(value, ast.Call):
            continue

        raw_name = callable_name(value.func)
        norm_name = normalize_callable(raw_name, aliases)
        call_text = source_segment(text, value)
        low = f"{raw_name} {norm_name} {call_text}".lower()
        assigned_calls.append({
            "line": int(node.lineno),
            "function": enclosing_function(node, parents),
            "targets": targets,
            "raw_name": raw_name,
            "normalized_name": norm_name,
            "constructor_like": any(marker in low for marker in MODEL_CONSTRUCTOR_MARKERS),
            "text": source_segment(text, node)[:2600],
        })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "module": module_name(path),
        "imports": imports,
        "lexical_lines": lexical_lines,
        "constructor_calls": constructor_calls,
        "process_calls": process_calls,
        "predict_calls": predict_calls,
        "helper_calls": helper_calls,
        "assigned_calls": assigned_calls,
        "classes": classes,
        "functions": functions,
    }

# ------------------------------------------------------------------
# 1. Preconditions and byte-identical source freeze.
# ------------------------------------------------------------------
require_sha(R26_SCRIPT, r26_script_sha, "R26_SCRIPT")
require_sha(ADAPTER, adapter_sha, "R24_ADAPTER")

r26 = load_json(R26_REPORT)
r24 = load_json(R24_REPORT)

if r26.get("status") != "PASS":
    raise BoundaryError("R26_NOT_PASS")
if r26.get("r25_factory_false_positive") is not True:
    raise BoundaryError("R26_R25_FACTORY_FALSE_POSITIVE_NOT_CONFIRMED")
if r26.get("factory_resolved") is not False:
    raise BoundaryError("R26_FACTORY_UNEXPECTEDLY_RESOLVED")
if r26.get("predictor_resolved") is not False:
    raise BoundaryError("R26_PREDICTOR_UNEXPECTEDLY_RESOLVED")
if r26.get("monolithic_load_predict_count") != 0:
    raise BoundaryError("R26_MONOLITHIC_UNEXPECTEDLY_RESOLVED")

if r24.get("status") != "PASS":
    raise BoundaryError("R24_NOT_PASS")
if r24.get("referenced_core_unchanged") is not True:
    raise BoundaryError("R24_REFERENCED_CORE_CHANGED")
if r24.get("adapter_sha256") != adapter_sha:
    raise BoundaryError("R24_ADAPTER_SHA_DIFFERS")

core_before = r24.get("referenced_core_before")
if not isinstance(core_before, dict):
    raise BoundaryError("R24_REFERENCED_CORE_BEFORE_MISSING")

for rel, expected in core_before.items():
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"R24_CORE_PATH_MISSING:{rel}")
    require_sha(path, expected, f"R24_CORE:{rel}")

# ------------------------------------------------------------------
# 2. Recursively audit ESMFold-relevant project source.
# ------------------------------------------------------------------
seed_paths = []
for rel in PRIMARY_REL:
    path = PROJECT / rel
    if path.is_file():
        seed_paths.append(path.resolve())

seen = set()
queue = deque((path, 0) for path in seed_paths)
profiles = {}
MAX_DEPTH = 5

while queue:
    path, depth = queue.popleft()
    if path in seen or depth > MAX_DEPTH:
        continue
    seen.add(path)

    profile = parse_source(path)
    profiles[profile["path"]] = profile

    # Follow project imports/helper dependencies only from source files that
    # contain ESMFold evidence or are primary seeds.
    relevant = bool(
        profile["lexical_lines"]
        or profile["constructor_calls"]
        or profile["process_calls"]
        or profile["predict_calls"]
        or depth == 0
    )
    if not relevant:
        continue

    for imp in profile["imports"]:
        resolved = imp["resolved"]
        # For "from module import symbol", progressively strip final symbol
        # until a project module resolves.
        parts = resolved.split(".")
        candidate = None
        for cut in range(len(parts), 1, -1):
            module = ".".join(parts[:cut])
            candidate = resolve_project_module(module)
            if candidate is not None:
                break
        if candidate is not None and candidate not in seen:
            queue.append((candidate, depth + 1))

# Also project-wide discover files whose path/name/content is explicitly
# ESMFold-related, but cap to source/scripts and do not execute anything.
discovered_paths = []
for root in (PROJECT / "src/foldbindrl", PROJECT / "scripts"):
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        if path.resolve() in seen:
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        low = f"{path.name} {text}".lower()
        if any(tok in low for tok in ESMFOLD_LEXICAL):
            discovered_paths.append(path.resolve())

for path in discovered_paths:
    try:
        profile = parse_source(path)
    except Exception:
        continue
    profiles[profile["path"]] = profile

# ------------------------------------------------------------------
# 3. Aggregate exact evidence.
# ------------------------------------------------------------------
constructor_evidence = []
process_evidence = []
predict_evidence = []
assigned_constructor_evidence = []
class_evidence = []
function_evidence = []
lexical_evidence = []

for rel, profile in sorted(profiles.items()):
    for rec in profile["constructor_calls"]:
        constructor_evidence.append({"path": rel, **rec})
    for rec in profile["process_calls"]:
        if rec["esmfold_related"]:
            process_evidence.append({"path": rel, **rec})
    for rec in profile["predict_calls"]:
        predict_evidence.append({"path": rel, **rec})
    for rec in profile["assigned_calls"]:
        if rec["constructor_like"]:
            assigned_constructor_evidence.append({"path": rel, **rec})
    for rec in profile["classes"]:
        class_evidence.append({"path": rel, **rec})
    for rec in profile["functions"]:
        function_evidence.append({"path": rel, **rec})
    for rec in profile["lexical_lines"]:
        lexical_evidence.append({"path": rel, **rec})

# Exact executable/path strings from subprocess calls.
executable_strings = []
for rec in process_evidence:
    for value in rec.get("string_literals", []):
        low = value.lower()
        if any(tok in low for tok in ESMFOLD_LEXICAL):
            executable_strings.append(value)

executable_strings = sorted(set(executable_strings))

# Detect project wrapper constructors by class names containing ESMFold and
# assignment calls to those classes.
wrapper_class_names = {
    rec["symbol"] for rec in class_evidence
    if any(tok in rec["symbol"].lower() for tok in ("esmfold", "esm_fold"))
}
wrapper_constructor_evidence = []
for rel, profile in profiles.items():
    for rec in profile["assigned_calls"]:
        tail = rec["raw_name"].split(".")[-1] if rec["raw_name"] else ""
        if tail in wrapper_class_names:
            wrapper_constructor_evidence.append({"path": rel, **rec})

# Detect explicit model-object method prediction by tracing assignment targets
# of exact constructors/wrappers in the same function.
model_method_predict_evidence = []
for rel, profile in profiles.items():
    model_targets_by_function = defaultdict(set)

    for rec in profile["assigned_calls"]:
        tail = rec["raw_name"].split(".")[-1] if rec["raw_name"] else ""
        if rec["constructor_like"] or tail in wrapper_class_names:
            model_targets_by_function[rec["function"]].update(rec["targets"])

    for pred in profile["predict_calls"]:
        raw = pred["raw_name"]
        root = raw.split(".")[0] if raw else ""
        if root and root in model_targets_by_function.get(pred["function"], set()):
            model_method_predict_evidence.append({
                "path": rel,
                **pred,
                "model_root": root,
            })

# ------------------------------------------------------------------
# 4. Resolve actual execution mode.
# ------------------------------------------------------------------
has_external_cli = bool(process_evidence)
has_exact_constructor = bool(assigned_constructor_evidence)
has_wrapper_constructor = bool(wrapper_constructor_evidence)
has_model_predict = bool(model_method_predict_evidence)

if has_external_cli and not (has_exact_constructor or has_wrapper_constructor):
    execution_mode = "EXTERNAL_ESMFOLD_PROCESS_OR_CLI"
elif (has_exact_constructor or has_wrapper_constructor) and has_model_predict and not has_external_cli:
    execution_mode = "INPROCESS_ESMFOLD_OBJECT"
elif has_external_cli and (has_exact_constructor or has_wrapper_constructor):
    execution_mode = "MIXED_ESMFOLD_EXECUTION_PATHS"
else:
    execution_mode = "UNRESOLVED_EXACT_SOURCE_PATH"

# R23 asserted direct in-process. R27 can explicitly retain or overturn it.
r23_direct_inprocess_retained = execution_mode == "INPROCESS_ESMFOLD_OBJECT"
r23_direct_inprocess_overturned = execution_mode in (
    "EXTERNAL_ESMFOLD_PROCESS_OR_CLI",
    "MIXED_ESMFOLD_EXECUTION_PATHS",
)

# Generic R24 adapter does not itself construct ESMFold. It can remain an
# ownership shell, but its exact backend factory/predictor must match the
# resolved execution mode.
adapter_generic_ownership_reusable = True

# ------------------------------------------------------------------
# 5. Identify load/predict source surfaces for next audit.
# ------------------------------------------------------------------
resolved_source_paths = sorted(set(
    [rec["path"] for rec in process_evidence]
    + [rec["path"] for rec in assigned_constructor_evidence]
    + [rec["path"] for rec in wrapper_constructor_evidence]
    + [rec["path"] for rec in model_method_predict_evidence]
))

if execution_mode == "EXTERNAL_ESMFOLD_PROCESS_OR_CLI":
    classification = (
        "EXACT_SOURCE_EXCERPT_AUDIT_OVERTURNS_R23_DIRECT_INPROCESS_ASSUMPTION_"
        "ESMFOLD_IS_EXECUTED_THROUGH_EXTERNAL_PROCESS_OR_CLI_REQUIRES_EXACT_"
        "BATCH_PROTOCOL_AND_PERSISTENT_OWNED_WORKER_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R28_AUDIT_EXACT_ESMFOLD_EXTERNAL_PROCESS_"
        "BATCH_PROTOCOL_AND_PERSISTENT_OWNED_WORKER_OPTIONS"
    )

elif execution_mode == "INPROCESS_ESMFOLD_OBJECT":
    classification = (
        "EXACT_SOURCE_EXCERPT_AUDIT_PROVES_INPROCESS_ESMFOLD_OBJECT_PATH_"
        "REQUIRES_EXACT_CONSTRUCTOR_PREDICT_METHOD_EXTRACTION_BOUNDARY_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R28_AUDIT_EXACT_INPROCESS_ESMFOLD_"
        "CONSTRUCTOR_AND_PREDICT_METHOD_EXTRACTION_BOUNDARY"
    )

elif execution_mode == "MIXED_ESMFOLD_EXECUTION_PATHS":
    classification = (
        "EXACT_SOURCE_EXCERPT_AUDIT_FINDS_MIXED_ESMFOLD_EXTERNAL_AND_"
        "INPROCESS_PATHS_REQUIRES_SELECTING_PRODUCTION_TERMINAL_PATH_BY_"
        "CALLSITE_AND_ARTIFACT_DATAFLOW"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R28_AUDIT_PRODUCTION_TERMINAL_ESMFOLD_"
        "CALLSITE_PATH_SELECTION_AND_ARTIFACT_DATAFLOW"
    )

else:
    classification = (
        "EXACT_SOURCE_EXCERPT_AUDIT_STILL_CANNOT_RESOLVE_ESMFOLD_EXECUTION_"
        "MODE_REQUIRES_DIRECT_SOURCE_SLICE_REVIEW_OF_DISCOVERED_FUNCTIONS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R28_AUDIT_DIRECT_ESMFOLD_FUNCTION_SOURCE_SLICES"
    )

# ------------------------------------------------------------------
# 6. Reports.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## EXACT CONSTRUCTOR CALLS ########\n"
    + json.dumps(constructor_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## ASSIGNED CONSTRUCTOR CALLS ########\n"
    + json.dumps(assigned_constructor_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## WRAPPER CONSTRUCTORS ########\n"
    + json.dumps(wrapper_constructor_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## EXTERNAL PROCESS CALLS ########\n"
    + json.dumps(process_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## MODEL METHOD PREDICT CALLS ########\n"
    + json.dumps(model_method_predict_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## ALL PREDICT-LIKE CALLS ########\n"
    + json.dumps(predict_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD-RELATED CLASSES ########\n"
    + json.dumps(class_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD-RELATED FUNCTIONS ########\n"
    + json.dumps(function_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD LEXICAL LINES ########\n"
    + json.dumps(lexical_evidence, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R27",
    "status": "PASS",
    "classification": classification,
    "audited_source_count": len(profiles),
    "constructor_call_count": len(constructor_evidence),
    "assigned_constructor_count": len(assigned_constructor_evidence),
    "wrapper_constructor_count": len(wrapper_constructor_evidence),
    "external_esmfold_process_call_count": len(process_evidence),
    "external_esmfold_executable_strings": executable_strings,
    "predict_like_call_count": len(predict_evidence),
    "model_method_predict_count": len(model_method_predict_evidence),
    "esmfold_related_class_count": len(class_evidence),
    "esmfold_related_function_count": len(function_evidence),
    "execution_mode": execution_mode,
    "resolved_source_paths": resolved_source_paths,
    "r23_direct_inprocess_retained": r23_direct_inprocess_retained,
    "r23_direct_inprocess_overturned": r23_direct_inprocess_overturned,
    "r24_adapter_generic_ownership_reusable": adapter_generic_ownership_reusable,
    "source_modified": False,
    "adapter_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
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
        f"AUDITED_SOURCE_COUNT={len(profiles)}",
        f"CONSTRUCTOR_CALL_COUNT={len(constructor_evidence)}",
        f"ASSIGNED_CONSTRUCTOR_COUNT={len(assigned_constructor_evidence)}",
        f"WRAPPER_CONSTRUCTOR_COUNT={len(wrapper_constructor_evidence)}",
        f"EXTERNAL_ESMFOLD_PROCESS_CALL_COUNT={len(process_evidence)}",
        "EXTERNAL_ESMFOLD_EXECUTABLE_STRINGS="
        + json.dumps(executable_strings, separators=(",", ":")),
        f"PREDICT_LIKE_CALL_COUNT={len(predict_evidence)}",
        f"MODEL_METHOD_PREDICT_COUNT={len(model_method_predict_evidence)}",
        f"ESMFOLD_RELATED_CLASS_COUNT={len(class_evidence)}",
        f"ESMFOLD_RELATED_FUNCTION_COUNT={len(function_evidence)}",
        f"EXECUTION_MODE={execution_mode}",
        "RESOLVED_SOURCE_PATHS="
        + json.dumps(resolved_source_paths, separators=(",", ":")),
        f"R23_DIRECT_INPROCESS_RETAINED={'true' if r23_direct_inprocess_retained else 'false'}",
        f"R23_DIRECT_INPROCESS_OVERTURNED={'true' if r23_direct_inprocess_overturned else 'false'}",
        f"R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE={'true' if adapter_generic_ownership_reusable else 'false'}",
        "SOURCE_MODIFIED=false",
        "ADAPTER_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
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
  echo "===== R8C13_R27 FAILURE ====="
  tail -320 "$LOG"
  fail "$rc" "EXACT_ESMFOLD_SOURCE_EXCERPT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUDITED_SOURCE_COUNT|CONSTRUCTOR_CALL_COUNT|ASSIGNED_CONSTRUCTOR_COUNT|WRAPPER_CONSTRUCTOR_COUNT|EXTERNAL_ESMFOLD_PROCESS_CALL_COUNT|EXTERNAL_ESMFOLD_EXECUTABLE_STRINGS|PREDICT_LIKE_CALL_COUNT|MODEL_METHOD_PREDICT_COUNT|ESMFOLD_RELATED_CLASS_COUNT|ESMFOLD_RELATED_FUNCTION_COUNT|EXECUTION_MODE|RESOLVED_SOURCE_PATHS|R23_DIRECT_INPROCESS_RETAINED|R23_DIRECT_INPROCESS_OVERTURNED|R24_ADAPTER_GENERIC_OWNERSHIP_REUSABLE|SOURCE_MODIFIED|ADAPTER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
