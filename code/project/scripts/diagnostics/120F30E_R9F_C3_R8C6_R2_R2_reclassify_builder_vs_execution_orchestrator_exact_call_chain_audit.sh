#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C6_R2_R2"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_builder_vs_execution_orchestrator_call_chain.json"
DETAILS="${TMP_ROOT}/${STAGE}_builder_vs_execution_orchestrator_call_chain.txt"
LOG="${TMP_ROOT}/${STAGE}_builder_vs_execution_orchestrator_call_chain.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_call_chain_excerpts.txt"

R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C6_R1_detected_multi_round_orchestrator_exact_runtime_contract.json"
R2R1_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C6_R2_R1_complete_runtime_io_and_canary_contract.json"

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

[ -d "$PROJECT" ] || fail 120 "PROJECT_ROOT_MISSING"
[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"
[ -f "$R1_REPORT" ] || fail 120 "R8C6_R1_REPORT_MISSING"
[ -f "$R2R1_REPORT" ] || fail 120 "R8C6_R2_R1_REPORT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$R1_REPORT" "$R2R1_REPORT" "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

PROJECT = Path(sys.argv[1]).resolve()
R1_REPORT = Path(sys.argv[2]).resolve()
R2R1_REPORT = Path(sys.argv[3]).resolve()
REPORT = Path(sys.argv[4]).resolve()
DETAILS = Path(sys.argv[5]).resolve()
EXCERPTS = Path(sys.argv[6]).resolve()

TARGET_ID = "pdl1_generic_v1"

CLOSURE_AUTH_SHA = "82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

CLOSURE_AUTH = PROJECT / "cache/validated_search_only_behavioral_closure_authorities" / f"{CLOSURE_AUTH_SHA}.json"
CANDIDATE = PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"
REGISTRY = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"

FOCUSED_SOURCE_SHA = {
    "src/foldbindrl/mcts/interleaved_terminal_portfolio.py":
        "8041f650d2032e30eb842af7e81ee31e21410fabe62be7c3fe63a9f06c3e5bc2",
    "scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py":
        "6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2",
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
    "scripts/data/commit_interleaved_native_terminal_backups.py":
        "cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8",
    "src/foldbindrl/mcts/interleaved_wave_continuation.py":
        "ebff8b648998545e65cfe9880775d37e8126e3b516a4af79bd65be38bd842b84",
    "src/foldbindrl/mcts/packing_puct_tree_snapshot.py":
        "695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df",
    "scripts/run/run_gpu3_packing_puct_search.py":
        "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60",
    "src/foldbindrl/mcts/terminal_candidate_portfolio.py":
        "263a0093c0e5f1ead8adf9eba43818d6d0defa138b0cd0ebb97914b13f421331",
    "src/foldbindrl/mcts/interleaved_wave_contract.py":
        "dc5db6075818fd48fa4cddd6d8699ca2957ad4f158d85a856ae150a56b5a8109",
    "scripts/run/run_production_learning_cycle.py":
        "d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f",
    "src/foldbindrl/mcts/native_terminal_backup.py":
        "528ac1dde28c2865cbf7382e71c65bcf1f67996d91672ff404010a90cac1ecdd",
    "src/foldbindrl/mcts/expanded_interleaved_wave.py":
        "45193bb32e4345bb21e60b5698cf4defd557c67ef254ff3328183df51d9f71f9",
    "src/foldbindrl/mcts/multi_root_native_terminal.py":
        "d4a0013b7ad257bb517a792cd5fefc29400f5f52e98ac162f02d61de4ed28daf",
}

SUSPECT_PATH = "src/foldbindrl/mcts/native_terminal_backup.py"
SUSPECT_SYMBOL = "build_native_terminal_backup_ledger"

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_file(path: Path, label: str, expected_sha: str | None = None) -> Path:
    if not path.is_file():
        raise BoundaryError(f"{label}_MISSING:{path}")
    path = path.resolve()
    if expected_sha is not None:
        observed = sha256_file(path)
        if observed != expected_sha:
            raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected_sha}")
    return path

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def contains_scalar(x: Any, target: Any) -> bool:
    if isinstance(x, dict):
        return any(contains_scalar(k, target) or contains_scalar(v, target) for k, v in x.items())
    if isinstance(x, list):
        return any(contains_scalar(v, target) for v in x)
    return x == target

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

# ---------------------------------------------------------------------------
# 1. Freeze prerequisite state and confirm previous classification.
# ---------------------------------------------------------------------------
require_file(R1_REPORT, "R8C6_R1_REPORT")
require_file(R2R1_REPORT, "R8C6_R2_R1_REPORT")
require_file(CLOSURE_AUTH, "BEHAVIORAL_CLOSURE_AUTHORITY", CLOSURE_AUTH_SHA)
require_file(CANDIDATE, "VALIDATED_REPAIRED_CANDIDATE", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_GEN3_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)

r1 = load_json(R1_REPORT)
r2r1 = load_json(R2R1_REPORT)
registry = load_json(REGISTRY)

if r1.get("status") != "PASS":
    raise BoundaryError("R8C6_R1_NOT_PASS")
if r2r1.get("status") != "PASS":
    raise BoundaryError("R8C6_R2_R1_NOT_PASS")
if r2r1.get("exact_runtime_orchestrator", {}).get("path") != SUSPECT_PATH:
    raise BoundaryError("R8C6_R2_R1_SUSPECT_PATH_DIFFERS")
if r2r1.get("exact_runtime_orchestrator", {}).get("symbol") != SUSPECT_SYMBOL:
    raise BoundaryError("R8C6_R2_R1_SUSPECT_SYMBOL_DIFFERS")
if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("CANDIDATE_ALREADY_PRESENT_IN_ACTIVE_REGISTRY")
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("ACTIVE_GEN3_REFERENCE_MISSING")

focused_paths = {}
for rel, expected_sha in FOCUSED_SOURCE_SHA.items():
    focused_paths[rel] = require_file(PROJECT / rel, f"FOCUSED_SOURCE:{rel}", expected_sha)

# ---------------------------------------------------------------------------
# 2. Parse ALL project Python files and build import-aware call index.
# ---------------------------------------------------------------------------
python_files = []
for base in (PROJECT / "src" / "foldbindrl", PROJECT / "scripts"):
    if base.exists():
        python_files.extend(sorted(base.rglob("*.py")))

module_by_path: dict[str, str] = {}
path_by_module: dict[str, str] = {}

def module_name_for(path: Path) -> str:
    rel = path.relative_to(PROJECT)
    parts = list(rel.parts)
    if parts[0] == "src":
        parts = parts[1:]
    if parts[-1].endswith(".py"):
        parts[-1] = parts[-1][:-3]
    if parts[-1] == "__init__":
        parts = parts[:-1]
    return ".".join(parts)

for path in python_files:
    rel = str(path.relative_to(PROJECT))
    mod = module_name_for(path)
    module_by_path[rel] = mod
    if mod:
        path_by_module[mod] = rel

file_infos: dict[str, dict[str, Any]] = {}
function_defs: dict[tuple[str, str], dict[str, Any]] = {}
leaf_defs: dict[str, list[dict[str, Any]]] = defaultdict(list)

for path in python_files:
    rel = str(path.relative_to(PROJECT))
    try:
        text = path.read_text(encoding="utf-8")
        tree = ast.parse(text)
    except Exception:
        continue

    aliases: dict[str, str] = {}
    imports = []

    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                local = alias.asname or alias.name.split(".")[0]
                aliases[local] = alias.name
                imports.append({"local": local, "target": alias.name, "kind": "import"})
        elif isinstance(node, ast.ImportFrom):
            module = node.module or ""
            for alias in node.names:
                local = alias.asname or alias.name
                target = f"{module}.{alias.name}" if module else alias.name
                aliases[local] = target
                imports.append({"local": local, "target": target, "kind": "from"})

    funcs = []
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        rec = {
            "path": rel,
            "module": module_by_path.get(rel, ""),
            "sha256": sha256_file(path),
            "symbol": node.name,
            "start_line": int(node.lineno),
            "end_line": int(getattr(node, "end_lineno", node.lineno)),
            "args": [a.arg for a in node.args.args] + [a.arg for a in node.args.kwonlyargs],
            "node": node,
            "text": text,
        }
        funcs.append(rec)
        function_defs[(rel, node.name)] = rec
        leaf_defs[node.name].append(rec)

    file_infos[rel] = {
        "path": path,
        "text": text,
        "tree": tree,
        "aliases": aliases,
        "imports": imports,
        "functions": funcs,
    }

def resolve_call(rel: str, raw: str | None) -> list[dict[str, Any]]:
    if not raw:
        return []
    info = file_infos[rel]
    aliases = info["aliases"]
    parts = raw.split(".")
    first = parts[0]
    resolved = None
    if first in aliases:
        target = aliases[first]
        if len(parts) > 1:
            resolved = target + "." + ".".join(parts[1:])
        else:
            resolved = target
    else:
        resolved = raw

    leaf = resolved.split(".")[-1]
    candidates = list(leaf_defs.get(leaf, []))

    # Strong module-path narrowing.
    narrowed = []
    prefix = ".".join(resolved.split(".")[:-1])
    if prefix:
        for c in candidates:
            mod = c["module"]
            if mod == prefix or mod.endswith(prefix) or prefix.endswith(mod):
                narrowed.append(c)
    return narrowed or candidates

call_edges = []
for rel, info in file_infos.items():
    text = info["text"]
    for fn in info["functions"]:
        node = fn["node"]
        for inner in ast.walk(node):
            if not isinstance(inner, ast.Call):
                continue
            raw = callable_name(inner.func)
            resolved_targets = resolve_call(rel, raw)
            call_edges.append({
                "caller_path": rel,
                "caller_symbol": fn["symbol"],
                "caller_line": int(inner.lineno),
                "raw_call": raw,
                "text": source_segment(text, inner)[:1600],
                "targets": [
                    {
                        "path": t["path"],
                        "module": t["module"],
                        "symbol": t["symbol"],
                        "start_line": t["start_line"],
                    }
                    for t in resolved_targets
                ],
            })

# ---------------------------------------------------------------------------
# 3. Exact audit of the suspect "orchestrator".
# ---------------------------------------------------------------------------
suspect = function_defs.get((SUSPECT_PATH, SUSPECT_SYMBOL))
if suspect is None:
    raise BoundaryError("SUSPECT_FUNCTION_NOT_FOUND")

suspect_node = suspect["node"]
suspect_text = suspect["text"]
suspect_body = source_segment(suspect_text, suspect_node)
suspect_calls = []
suspect_loops = []
suspect_returns = []
suspect_mutations = []

for inner in ast.walk(suspect_node):
    if isinstance(inner, ast.Call):
        raw = callable_name(inner.func)
        suspect_calls.append({
            "line": int(inner.lineno),
            "raw_call": raw,
            "text": source_segment(suspect_text, inner)[:1600],
            "resolved_targets": resolve_call(SUSPECT_PATH, raw),
        })
    elif isinstance(inner, (ast.For, ast.While, ast.AsyncFor)):
        suspect_loops.append({
            "line": int(inner.lineno),
            "kind": type(inner).__name__,
            "text": source_segment(suspect_text, inner)[:1200],
        })
    elif isinstance(inner, ast.Return):
        suspect_returns.append(source_segment(suspect_text, inner.value)[:1200])
    elif isinstance(inner, (ast.Assign, ast.AugAssign, ast.AnnAssign)):
        suspect_mutations.append({
            "line": int(inner.lineno),
            "text": source_segment(suspect_text, inner)[:1200],
        })

# Capability classification is based on RESOLVED callee module/path, not words
# merely present in this function body.
SEARCH_PROVIDER_PATH_TOKENS = (
    "resumable_search_wave.py",
    "packing_puct_executor.py",
    "run_gpu3_packing_puct_search.py",
    "expanded_interleaved_wave.py",
)
CONTINUATION_PROVIDER_PATH_TOKENS = (
    "interleaved_wave_continuation.py",
    "run_gpu3_interleaved_continuation_wave.py",
)
BACKUP_PROVIDER_PATH_TOKENS = (
    "native_terminal_backup.py",
    "commit_interleaved_native_terminal_backups.py",
    "multi_root_native_terminal.py",
)
TERMINAL_PROVIDER_PATH_TOKENS = (
    "terminal_candidate_portfolio.py",
    "interleaved_terminal_portfolio.py",
)

def target_paths(call: dict[str, Any]) -> list[str]:
    return [t["path"] for t in call["resolved_targets"]]

def calls_path_group(call: dict[str, Any], tokens: tuple[str, ...], allow_self: bool = True) -> bool:
    for p in target_paths(call):
        if not allow_self and p == SUSPECT_PATH:
            continue
        if any(p.endswith(tok) for tok in tokens):
            return True
    return False

suspect_calls_search_executor = any(
    calls_path_group(c, SEARCH_PROVIDER_PATH_TOKENS)
    for c in suspect_calls
)
suspect_calls_continuation_executor = any(
    calls_path_group(c, CONTINUATION_PROVIDER_PATH_TOKENS)
    for c in suspect_calls
)
suspect_calls_terminal_pipeline = any(
    calls_path_group(c, TERMINAL_PROVIDER_PATH_TOKENS)
    for c in suspect_calls
)
suspect_calls_external_backup_executor = any(
    calls_path_group(c, BACKUP_PROVIDER_PATH_TOKENS, allow_self=False)
    for c in suspect_calls
)

# Detect subprocess/shell/process launch, which could still orchestrate stages.
suspect_calls_subprocess = any(
    (c["raw_call"] or "").lower().startswith(("subprocess.", "os.system", "os.popen"))
    for c in suspect_calls
)

suspect_artifact_builder_signature = set(suspect["args"]) >= {
    "search", "search_sha256", "workplan", "workplan_sha256",
    "portfolio", "portfolio_sha256", "terminal", "terminal_sha256",
}

suspect_returns_ledger_like = any(
    any(token in ret.lower() for token in ("ledger", "dict", "{", "artifact"))
    for ret in suspect_returns
)

suspect_is_execution_orchestrator = bool(
    suspect_calls_search_executor
    and suspect_calls_continuation_executor
    and (
        suspect_calls_terminal_pipeline
        or suspect_calls_external_backup_executor
    )
)

suspect_is_artifact_builder = bool(
    suspect_artifact_builder_signature
    and not suspect_calls_search_executor
    and not suspect_calls_continuation_executor
    and not suspect_calls_subprocess
)

# All exact callsites of suspect across full project.
suspect_callsites = []
for edge in call_edges:
    if any(
        t["path"] == SUSPECT_PATH and t["symbol"] == SUSPECT_SYMBOL
        for t in edge["targets"]
    ):
        suspect_callsites.append(edge)

# ---------------------------------------------------------------------------
# 4. Find REAL execution orchestrators by resolved call graph.
# ---------------------------------------------------------------------------
def edge_calls_group(edge: dict[str, Any], tokens: tuple[str, ...]) -> bool:
    return any(
        any(t["path"].endswith(tok) for tok in tokens)
        for t in edge["targets"]
    )

edges_by_caller: dict[tuple[str, str], list[dict[str, Any]]] = defaultdict(list)
for edge in call_edges:
    edges_by_caller[(edge["caller_path"], edge["caller_symbol"])].append(edge)

real_orchestrator_candidates = []
stagewise_runtime_candidates = []

for (rel, symbol), edges in edges_by_caller.items():
    fn = function_defs.get((rel, symbol))
    if not fn:
        continue
    node = fn["node"]
    loop_count = sum(
        isinstance(x, (ast.For, ast.While, ast.AsyncFor))
        for x in ast.walk(node)
    )
    has_search = any(edge_calls_group(e, SEARCH_PROVIDER_PATH_TOKENS) for e in edges)
    has_cont = any(edge_calls_group(e, CONTINUATION_PROVIDER_PATH_TOKENS) for e in edges)
    has_backup = any(edge_calls_group(e, BACKUP_PROVIDER_PATH_TOKENS) for e in edges)
    has_terminal = any(edge_calls_group(e, TERMINAL_PROVIDER_PATH_TOKENS) for e in edges)
    has_subprocess = any(
        (e["raw_call"] or "").lower().startswith(("subprocess.", "os.system", "os.popen"))
        for e in edges
    )

    rec = {
        "path": rel,
        "sha256": fn["sha256"],
        "symbol": symbol,
        "start_line": fn["start_line"],
        "end_line": fn["end_line"],
        "loop_count": loop_count,
        "has_search_call": has_search,
        "has_terminal_call": has_terminal,
        "has_backup_call": has_backup,
        "has_continuation_call": has_cont,
        "has_subprocess_call": has_subprocess,
        "calls": edges,
    }

    # True in-process loop requires direct resolved edges to search + backup +
    # continuation, not mere keywords.
    if loop_count >= 1 and has_search and has_backup and has_cont:
        real_orchestrator_candidates.append(rec)
    elif sum(bool(x) for x in (has_search, has_terminal, has_backup, has_cont)) >= 2:
        stagewise_runtime_candidates.append(rec)

# ---------------------------------------------------------------------------
# 5. Detect process-level orchestration in shell/Python scripts.
# ---------------------------------------------------------------------------
# Some orchestration may happen through subprocess commands rather than direct
# Python imports. Search exact script path/name literals around subprocess calls.
PROCESS_STAGE_TOKENS = {
    "search": (
        "run_gpu3_packing_puct_search.py",
        "run_gpu3_interleaved_continuation_wave.py",
        "run_expanded_gpu3_interleaved_wave.py",
    ),
    "backup": (
        "commit_interleaved_native_terminal_backups.py",
    ),
    "continuation": (
        "run_gpu3_interleaved_continuation_wave.py",
    ),
    "learning_cycle": (
        "run_production_learning_cycle.py",
    ),
}

process_orchestration_candidates = []
for rel, info in file_infos.items():
    text = info["text"]
    low = text.lower()
    stage_hits = {
        stage: [tok for tok in toks if tok.lower() in low]
        for stage, toks in PROCESS_STAGE_TOKENS.items()
    }
    positive = [k for k, v in stage_hits.items() if v]
    if len(positive) >= 2:
        process_orchestration_candidates.append({
            "path": rel,
            "sha256": sha256_file(info["path"]),
            "stage_hits": stage_hits,
            "has_subprocess": "subprocess" in low or "os.system" in low or "popen" in low,
        })

# ---------------------------------------------------------------------------
# 6. Identify exact stage boundary APIs.
# ---------------------------------------------------------------------------
def defs_from_path(path_suffix: str) -> list[dict[str, Any]]:
    out = []
    for rec in function_defs.values():
        if rec["path"].endswith(path_suffix):
            out.append({
                "path": rec["path"],
                "sha256": rec["sha256"],
                "symbol": rec["symbol"],
                "start_line": rec["start_line"],
                "end_line": rec["end_line"],
                "args": rec["args"],
            })
    return sorted(out, key=lambda r: (r["path"], r["start_line"]))

stage_api_inventory = {
    "search": (
        defs_from_path("resumable_search_wave.py")
        + defs_from_path("packing_puct_executor.py")
        + defs_from_path("run_gpu3_packing_puct_search.py")
    ),
    "terminal_portfolio": (
        defs_from_path("terminal_candidate_portfolio.py")
        + defs_from_path("interleaved_terminal_portfolio.py")
    ),
    "native_backup": (
        defs_from_path("native_terminal_backup.py")
        + defs_from_path("commit_interleaved_native_terminal_backups.py")
        + defs_from_path("multi_root_native_terminal.py")
    ),
    "snapshot": defs_from_path("packing_puct_tree_snapshot.py"),
    "continuation": (
        defs_from_path("interleaved_wave_continuation.py")
        + defs_from_path("run_gpu3_interleaved_continuation_wave.py")
    ),
    "top_level_learning_cycle": defs_from_path("run_production_learning_cycle.py"),
}

# ---------------------------------------------------------------------------
# 7. Reclassify architecture.
# ---------------------------------------------------------------------------
previous_complete_loop_false_positive = bool(
    suspect_is_artifact_builder
    and not suspect_is_execution_orchestrator
)

real_inprocess_loop_present = bool(real_orchestrator_candidates)
real_process_loop_present = any(
    c["has_subprocess"]
    and c["stage_hits"].get("search")
    and c["stage_hits"].get("backup")
    and c["stage_hits"].get("continuation")
    for c in process_orchestration_candidates
)

if previous_complete_loop_false_positive and real_inprocess_loop_present:
    classification = (
        "PREVIOUS_COMPLETE_RUNTIME_LOOP_CLASSIFICATION_WAS_FALSE_POSITIVE_"
        "NATIVE_TERMINAL_BACKUP_SYMBOL_IS_ARTIFACT_BUILDER_BUT_A_DIFFERENT_"
        "REAL_IN_PROCESS_MULTI_ROUND_EXECUTION_ORCHESTRATOR_IS_CONFIRMED"
    )
    architecture = "REAL_EXECUTION_ORCHESTRATOR_EXISTS_ELSEWHERE"
    source_change_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_R3_AUDIT_REAL_EXECUTION_ORCHESTRATOR_"
        "EXACT_INPUT_OUTPUT_AND_CANDIDATE_AUTHORITY_CONTRACT"
    )
elif previous_complete_loop_false_positive and real_process_loop_present:
    classification = (
        "PREVIOUS_COMPLETE_RUNTIME_LOOP_CLASSIFICATION_WAS_FALSE_POSITIVE_"
        "NATIVE_TERMINAL_BACKUP_SYMBOL_IS_ARTIFACT_BUILDER_REAL_MULTI_ROUND_"
        "ORCHESTRATION_EXISTS_AT_PROCESS_SCRIPT_LEVEL"
    )
    architecture = "PROCESS_LEVEL_MULTI_ROUND_ORCHESTRATOR"
    source_change_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_R3_AUDIT_PROCESS_LEVEL_MULTI_ROUND_"
        "ORCHESTRATOR_EXACT_CONTRACT"
    )
elif previous_complete_loop_false_positive:
    classification = (
        "PREVIOUS_COMPLETE_RUNTIME_LOOP_CLASSIFICATION_WAS_FALSE_POSITIVE_"
        "BUILD_NATIVE_TERMINAL_BACKUP_LEDGER_IS_AN_ARTIFACT_BUILDER_NOT_AN_"
        "EXECUTION_ORCHESTRATOR_NO_REAL_COMPLETE_SEARCH_BACKUP_CONTINUATION_"
        "LOOP_IS_PROVEN_EXISTING_FLOW_IS_STAGEWISE"
    )
    architecture = "STAGEWISE_COMPONENT_CHAIN"
    source_change_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C7_AUDIT_MINIMAL_TOP_LEVEL_MULTI_ROUND_"
        "ORCHESTRATOR_MODIFICATION_TARGETS_AND_TEST_CONTRACTS"
    )
else:
    classification = (
        "SUSPECT_NATIVE_TERMINAL_BACKUP_SYMBOL_REQUIRES_FURTHER_RUNTIME_"
        "DISAMBIGUATION_BEFORE_ARCHITECTURE_RECLASSIFICATION"
    )
    architecture = "UNRESOLVED"
    source_change_allowed = False
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_R3_AUDIT_NATIVE_TERMINAL_BACKUP_SYMBOL_"
        "EXACT_EXECUTION_SIDE_EFFECTS"
    )

# ---------------------------------------------------------------------------
# 8. Write focused excerpts.
# ---------------------------------------------------------------------------
def excerpt(rel: str, start: int, end: int, pad: int = 6) -> str:
    path = PROJECT / rel
    lines = path.read_text(encoding="utf-8").splitlines()
    lo = max(1, start - pad)
    hi = min(len(lines), end + pad)
    return (
        f"\n===== {rel} [{start}-{end}] sha256={sha256_file(path)} =====\n"
        + "\n".join(f"{i:05d}: {lines[i-1]}" for i in range(lo, hi + 1))
        + "\n"
    )

parts = []
parts.append(
    f"######## SUSPECT SYMBOL: {SUSPECT_PATH}::{SUSPECT_SYMBOL} ########\n"
)
parts.append(excerpt(SUSPECT_PATH, suspect["start_line"], suspect["end_line"], 8))

for callsite in suspect_callsites[:20]:
    parts.append(
        f"\n######## SUSPECT CALLSITE {callsite['caller_path']}::{callsite['caller_symbol']} ########\n"
    )
    parts.append(
        excerpt(
            callsite["caller_path"],
            callsite["caller_line"],
            callsite["caller_line"],
            12,
        )
    )

for rec in real_orchestrator_candidates[:10]:
    parts.append(
        f"\n######## REAL IN-PROCESS ORCHESTRATOR CANDIDATE {rec['path']}::{rec['symbol']} ########\n"
    )
    parts.append(excerpt(rec["path"], rec["start_line"], rec["end_line"], 8))

for rec in stagewise_runtime_candidates[:12]:
    parts.append(
        f"\n######## STAGEWISE CANDIDATE {rec['path']}::{rec['symbol']} ########\n"
    )
    parts.append(excerpt(rec["path"], rec["start_line"], rec["end_line"], 5))

EXCERPTS.write_text("".join(parts), encoding="utf-8")

# ---------------------------------------------------------------------------
# 9. Report.
# ---------------------------------------------------------------------------
report = {
    "stage": "120F30E_R9F_C3_R8C6_R2_R2",
    "status": "PASS",
    "classification": classification,
    "architecture_classification": architecture,
    "behavioral_closure_authority_sha256": CLOSURE_AUTH_SHA,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_is_active": False,
    "candidate_is_promoted": False,
    "previous_r8c6_r1_architecture_classification": r1.get("architecture_classification"),
    "previous_r8c6_r2_r1_classification": r2r1.get("classification"),
    "previous_complete_loop_classification_false_positive": previous_complete_loop_false_positive,
    "suspect_symbol": {
        "path": SUSPECT_PATH,
        "sha256": FOCUSED_SOURCE_SHA[SUSPECT_PATH],
        "symbol": SUSPECT_SYMBOL,
        "start_line": suspect["start_line"],
        "end_line": suspect["end_line"],
        "args": suspect["args"],
        "loop_count": len(suspect_loops),
        "calls": [
            {
                "line": c["line"],
                "raw_call": c["raw_call"],
                "text": c["text"],
                "resolved_targets": [
                    {
                        "path": t["path"],
                        "symbol": t["symbol"],
                        "start_line": t["start_line"],
                    }
                    for t in c["resolved_targets"]
                ],
            }
            for c in suspect_calls
        ],
        "returns": suspect_returns,
        "artifact_builder_signature": suspect_artifact_builder_signature,
        "returns_ledger_like": suspect_returns_ledger_like,
        "calls_search_executor": suspect_calls_search_executor,
        "calls_terminal_pipeline": suspect_calls_terminal_pipeline,
        "calls_external_backup_executor": suspect_calls_external_backup_executor,
        "calls_continuation_executor": suspect_calls_continuation_executor,
        "calls_subprocess": suspect_calls_subprocess,
        "is_execution_orchestrator": suspect_is_execution_orchestrator,
        "is_artifact_builder": suspect_is_artifact_builder,
        "callsite_count": len(suspect_callsites),
        "callsites": suspect_callsites,
    },
    "project_python_file_count": len(python_files),
    "call_edge_count": len(call_edges),
    "real_inprocess_orchestrator_count": len(real_orchestrator_candidates),
    "real_inprocess_orchestrators": real_orchestrator_candidates,
    "process_orchestration_candidate_count": len(process_orchestration_candidates),
    "process_orchestration_candidates": process_orchestration_candidates,
    "real_process_loop_present": real_process_loop_present,
    "stagewise_runtime_candidate_count": len(stagewise_runtime_candidates),
    "stagewise_runtime_candidates": stagewise_runtime_candidates,
    "stage_api_inventory": stage_api_inventory,
    "source_change_allowed_yet": source_change_allowed,
    "runtime_canary_allowed_yet": False,
    "multi_round_native_backup_execution_allowed_yet": False,
    "frozen_invariants": {
        "candidate_checkpoint_sha256": CANDIDATE_SHA,
        "checkpoint_change_inside_tree_allowed": False,
        "persistent_candidate_ledger_clear_allowed": False,
        "old_root_reward_transfer_allowed": False,
        "terminal_threshold_change_allowed": False,
        "duplicate_terminal_event_backup_allowed": False,
        "position_in_committed_guard_relaxation_allowed": False,
        "maximum_branching": 4,
        "maximum_on_demand_proposals": 8,
        "on_demand_candidate_limit": 8,
        "on_demand_cumulative_probability": 0.95,
        "training_inside_same_tree_allowed": False,
        "promotion_allowed_yet": False,
    },
    "next": next_stage,
    "source_modified": False,
    "runner_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "provider_inference_called": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
}
REPORT.write_text(
    json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

details = [
    f"CLASSIFICATION={classification}",
    f"ARCHITECTURE_CLASSIFICATION={architecture}",
    f"BEHAVIORAL_CLOSURE_AUTHORITY_SHA256={CLOSURE_AUTH_SHA}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"ACTIVE_CHECKPOINT_SHA256={ACTIVE_SHA}",
    "CANDIDATE_IS_ACTIVE=false",
    "CANDIDATE_IS_PROMOTED=false",
    f"PREVIOUS_COMPLETE_LOOP_CLASSIFICATION_FALSE_POSITIVE={'true' if previous_complete_loop_false_positive else 'false'}",
    f"SUSPECT_PATH={SUSPECT_PATH}",
    f"SUSPECT_SHA256={FOCUSED_SOURCE_SHA[SUSPECT_PATH]}",
    f"SUSPECT_SYMBOL={SUSPECT_SYMBOL}",
    f"SUSPECT_ARG_COUNT={len(suspect['args'])}",
    f"SUSPECT_LOOP_COUNT={len(suspect_loops)}",
    f"SUSPECT_CALLSITE_COUNT={len(suspect_callsites)}",
    f"SUSPECT_ARTIFACT_BUILDER_SIGNATURE={'true' if suspect_artifact_builder_signature else 'false'}",
    f"SUSPECT_CALLS_SEARCH_EXECUTOR={'true' if suspect_calls_search_executor else 'false'}",
    f"SUSPECT_CALLS_TERMINAL_PIPELINE={'true' if suspect_calls_terminal_pipeline else 'false'}",
    f"SUSPECT_CALLS_EXTERNAL_BACKUP_EXECUTOR={'true' if suspect_calls_external_backup_executor else 'false'}",
    f"SUSPECT_CALLS_CONTINUATION_EXECUTOR={'true' if suspect_calls_continuation_executor else 'false'}",
    f"SUSPECT_CALLS_SUBPROCESS={'true' if suspect_calls_subprocess else 'false'}",
    f"SUSPECT_IS_EXECUTION_ORCHESTRATOR={'true' if suspect_is_execution_orchestrator else 'false'}",
    f"SUSPECT_IS_ARTIFACT_BUILDER={'true' if suspect_is_artifact_builder else 'false'}",
    f"PROJECT_PYTHON_FILE_COUNT={len(python_files)}",
    f"CALL_EDGE_COUNT={len(call_edges)}",
    f"REAL_INPROCESS_ORCHESTRATOR_COUNT={len(real_orchestrator_candidates)}",
    f"REAL_PROCESS_LOOP_PRESENT={'true' if real_process_loop_present else 'false'}",
    f"PROCESS_ORCHESTRATION_CANDIDATE_COUNT={len(process_orchestration_candidates)}",
    f"STAGEWISE_RUNTIME_CANDIDATE_COUNT={len(stagewise_runtime_candidates)}",
    "REAL_INPROCESS_ORCHESTRATORS="
    + json.dumps(real_orchestrator_candidates, sort_keys=True, separators=(",", ":"), default=str),
    "PROCESS_ORCHESTRATION_CANDIDATES="
    + json.dumps(process_orchestration_candidates, sort_keys=True, separators=(",", ":"), default=str),
    "SOURCE_CHANGE_ALLOWED_YET=false",
    "RUNTIME_CANARY_ALLOWED_YET=false",
    "MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
    f"NEXT={next_stage}",
    "SOURCE_MODIFIED=false",
    "RUNNER_MODIFIED=false",
    "CHECKPOINT_MODIFIED=false",
    "REGISTRY_MODIFIED=false",
    "REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false",
    "WAVE2_MODIFIED=false",
    "CACHE_MODIFIED=false",
    "GPU_USED=false",
    "PROVIDER_INFERENCE_CALLED=false",
    "MCTS_USED=false",
    "TERMINAL_EVALUATION_STARTED=false",
    "NATIVE_BACKUP_STARTED=false",
    "TRAINING_STARTED=false",
    "PROMOTION_STARTED=false",
]
DETAILS.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C6_R2_R2 PYTHON FAILURE ====="
  tail -160 "$LOG"
  fail "$rc" "C3_R8C6_R2_R2_BUILDER_VS_EXECUTION_ORCHESTRATOR_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ARCHITECTURE_CLASSIFICATION|BEHAVIORAL_CLOSURE_AUTHORITY_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_IS_ACTIVE|CANDIDATE_IS_PROMOTED|PREVIOUS_COMPLETE_LOOP_CLASSIFICATION_FALSE_POSITIVE|SUSPECT_PATH|SUSPECT_SHA256|SUSPECT_SYMBOL|SUSPECT_ARG_COUNT|SUSPECT_LOOP_COUNT|SUSPECT_CALLSITE_COUNT|SUSPECT_ARTIFACT_BUILDER_SIGNATURE|SUSPECT_CALLS_SEARCH_EXECUTOR|SUSPECT_CALLS_TERMINAL_PIPELINE|SUSPECT_CALLS_EXTERNAL_BACKUP_EXECUTOR|SUSPECT_CALLS_CONTINUATION_EXECUTOR|SUSPECT_CALLS_SUBPROCESS|SUSPECT_IS_EXECUTION_ORCHESTRATOR|SUSPECT_IS_ARTIFACT_BUILDER|PROJECT_PYTHON_FILE_COUNT|CALL_EDGE_COUNT|REAL_INPROCESS_ORCHESTRATOR_COUNT|REAL_PROCESS_LOOP_PRESENT|PROCESS_ORCHESTRATION_CANDIDATE_COUNT|STAGEWISE_RUNTIME_CANDIDATE_COUNT|SOURCE_CHANGE_ALLOWED_YET|RUNTIME_CANARY_ALLOWED_YET|MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
