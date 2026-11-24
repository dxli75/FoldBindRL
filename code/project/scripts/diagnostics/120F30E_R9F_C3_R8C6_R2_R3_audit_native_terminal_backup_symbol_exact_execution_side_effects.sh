#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C6_R2_R3"
TMP_ROOT="/tmp/a_x"

REPORT="${TMP_ROOT}/${STAGE}_native_terminal_backup_exact_execution_side_effects.json"
DETAILS="${TMP_ROOT}/${STAGE}_native_terminal_backup_exact_execution_side_effects.txt"
LOG="${TMP_ROOT}/${STAGE}_native_terminal_backup_exact_execution_side_effects.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_exact_source_excerpts.txt"

R2R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C6_R2_R2_builder_vs_execution_orchestrator_call_chain.json"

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
[ -f "$R2R2_REPORT" ] || fail 120 "R8C6_R2_R2_REPORT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - "$PROJECT" "$R2R2_REPORT" "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict, deque
from pathlib import Path
from typing import Any

PROJECT = Path(sys.argv[1]).resolve()
R2R2_REPORT = Path(sys.argv[2]).resolve()
REPORT = Path(sys.argv[3]).resolve()
DETAILS = Path(sys.argv[4]).resolve()
EXCERPTS = Path(sys.argv[5]).resolve()

TARGET_ID = "pdl1_generic_v1"

CLOSURE_AUTH_SHA = "82ae2493c3bf6c710c05829480ee17677ca6876121a1ce0f950c221b1b9ebd7f"
CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

CLOSURE_AUTH = PROJECT / "cache/validated_search_only_behavioral_closure_authorities" / f"{CLOSURE_AUTH_SHA}.json"
CANDIDATE = PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"
REGISTRY = PROJECT / "releases/model_registry" / TARGET_ID / "CURRENT.json"

SUSPECT_PATH = "src/foldbindrl/mcts/native_terminal_backup.py"
SUSPECT_SHA = "528ac1dde28c2865cbf7382e71c65bcf1f67996d91672ff404010a90cac1ecdd"
SUSPECT_SYMBOL = "build_native_terminal_backup_ledger"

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
        SUSPECT_SHA,
    "src/foldbindrl/mcts/expanded_interleaved_wave.py":
        "45193bb32e4345bb21e60b5698cf4defd557c67ef254ff3328183df51d9f71f9",
    "src/foldbindrl/mcts/multi_root_native_terminal.py":
        "d4a0013b7ad257bb517a792cd5fefc29400f5f52e98ac162f02d61de4ed28daf",
}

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
# 1. Freeze current authority/state and prior audit report.
# ---------------------------------------------------------------------------
require_file(R2R2_REPORT, "R8C6_R2_R2_REPORT")
require_file(CLOSURE_AUTH, "BEHAVIORAL_CLOSURE_AUTHORITY", CLOSURE_AUTH_SHA)
require_file(CANDIDATE, "VALIDATED_REPAIRED_CANDIDATE", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_GEN3_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)

prior = load_json(R2R2_REPORT)
registry = load_json(REGISTRY)

if prior.get("status") != "PASS":
    raise BoundaryError("R8C6_R2_R2_NOT_PASS")
if prior.get("architecture_classification") != "UNRESOLVED":
    raise BoundaryError(
        f"R8C6_R2_R2_ARCHITECTURE_DIFFERS:{prior.get('architecture_classification')}"
    )
if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("CANDIDATE_ALREADY_PRESENT_IN_ACTIVE_REGISTRY")
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("ACTIVE_GEN3_REFERENCE_MISSING")

for rel, expected_sha in FOCUSED_SOURCE_SHA.items():
    require_file(PROJECT / rel, f"FOCUSED_SOURCE:{rel}", expected_sha)

# ---------------------------------------------------------------------------
# 2. Parse all project Python files with STRICT import resolution.
#    IMPORTANT: no leaf-name fallback. Unresolved calls remain unresolved.
# ---------------------------------------------------------------------------
python_files = []
for base in (PROJECT / "src" / "foldbindrl", PROJECT / "scripts"):
    if base.exists():
        python_files.extend(sorted(base.rglob("*.py")))

def module_name_for(path: Path) -> str:
    rel = path.relative_to(PROJECT)
    parts = list(rel.parts)
    if parts[0] == "src":
        parts = parts[1:]
    parts[-1] = parts[-1][:-3]
    if parts[-1] == "__init__":
        parts = parts[:-1]
    return ".".join(parts)

module_to_path: dict[str, str] = {}
path_to_module: dict[str, str] = {}
for path in python_files:
    rel = str(path.relative_to(PROJECT))
    mod = module_name_for(path)
    path_to_module[rel] = mod
    if mod:
        module_to_path[mod] = rel

file_info: dict[str, dict[str, Any]] = {}
func_by_key: dict[tuple[str, str], dict[str, Any]] = {}

for path in python_files:
    rel = str(path.relative_to(PROJECT))
    try:
        text = path.read_text(encoding="utf-8")
        tree = ast.parse(text)
    except Exception:
        continue

    module_aliases: dict[str, str] = {}
    symbol_aliases: dict[str, tuple[str, str]] = {}

    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                local = alias.asname or alias.name.split(".")[0]
                module_aliases[local] = alias.name
        elif isinstance(node, ast.ImportFrom):
            module = node.module or ""
            for alias in node.names:
                local = alias.asname or alias.name
                symbol_aliases[local] = (module, alias.name)

    local_funcs = {}
    for node in tree.body:
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            rec = {
                "path": rel,
                "module": path_to_module[rel],
                "sha256": sha256_file(path),
                "symbol": node.name,
                "start_line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": [a.arg for a in node.args.args] + [a.arg for a in node.args.kwonlyargs],
                "node": node,
                "text": text,
            }
            local_funcs[node.name] = rec
            func_by_key[(rel, node.name)] = rec

    file_info[rel] = {
        "path": path,
        "text": text,
        "tree": tree,
        "module_aliases": module_aliases,
        "symbol_aliases": symbol_aliases,
        "local_funcs": local_funcs,
    }

def resolve_strict(rel: str, raw: str | None) -> list[tuple[str, str]]:
    if not raw:
        return []
    info = file_info[rel]
    parts = raw.split(".")
    first = parts[0]

    # Local same-file function.
    if len(parts) == 1 and first in info["local_funcs"]:
        return [(rel, first)]

    # `from module import symbol as local`; only exact imported symbol.
    if len(parts) == 1 and first in info["symbol_aliases"]:
        module, symbol = info["symbol_aliases"][first]
        target_rel = module_to_path.get(module)
        if target_rel and (target_rel, symbol) in func_by_key:
            return [(target_rel, symbol)]
        return []

    # `import module as alias; alias.symbol(...)`
    if first in info["module_aliases"] and len(parts) >= 2:
        module = info["module_aliases"][first]
        symbol = parts[-1]
        target_rel = module_to_path.get(module)
        if target_rel and (target_rel, symbol) in func_by_key:
            return [(target_rel, symbol)]
        return []

    return []

# ---------------------------------------------------------------------------
# 3. Exact suspect function analysis.
# ---------------------------------------------------------------------------
suspect = func_by_key.get((SUSPECT_PATH, SUSPECT_SYMBOL))
if suspect is None:
    raise BoundaryError("SUSPECT_FUNCTION_NOT_FOUND")

suspect_node = suspect["node"]
suspect_text = suspect["text"]

strict_calls = []
unresolved_calls = []
loops = []
returns = []
guards = []

for inner in ast.walk(suspect_node):
    if isinstance(inner, ast.Call):
        raw = callable_name(inner.func)
        targets = resolve_strict(SUSPECT_PATH, raw)
        rec = {
            "line": int(inner.lineno),
            "raw_call": raw,
            "text": source_segment(suspect_text, inner)[:2000],
            "targets": [
                {"path": p, "symbol": s}
                for p, s in targets
            ],
        }
        strict_calls.append(rec)
        if not targets:
            unresolved_calls.append(rec)
    elif isinstance(inner, (ast.For, ast.While, ast.AsyncFor)):
        loops.append({
            "line": int(inner.lineno),
            "kind": type(inner).__name__,
            "text": source_segment(suspect_text, inner)[:1500],
        })
    elif isinstance(inner, ast.Return):
        returns.append(source_segment(suspect_text, inner.value)[:1500])
    elif isinstance(inner, ast.If):
        guards.append({
            "line": int(inner.lineno),
            "test": source_segment(suspect_text, inner.test)[:1500],
        })

# Exact side-effect calls by raw symbol. These are runtime mutations even when
# target is from stdlib/third-party and therefore not resolvable to project code.
WRITE_CALL_PATTERNS = (
    r"(^|\.)write_text$",
    r"(^|\.)write_bytes$",
    r"(^|\.)write$",
    r"(^|\.)dump$",
    r"(^|\.)dumps$",
    r"(^|\.)save$",
    r"(^|\.)replace$",
    r"(^|\.)rename$",
    r"(^|\.)unlink$",
    r"(^|\.)remove$",
    r"(^|\.)mkdir$",
    r"(^|\.)makedirs$",
)
PROCESS_CALL_PATTERNS = (
    r"^subprocess\.",
    r"^os\.system$",
    r"^os\.popen$",
)
GPU_CALL_PATTERNS = (
    r"^torch\.cuda\.",
    r"^cuda\.",
)
NETWORK_CALL_PATTERNS = (
    r"^requests\.",
    r"^urllib\.",
    r"^httpx\.",
)

def matches_any(name: str | None, patterns: tuple[str, ...]) -> bool:
    if not name:
        return False
    return any(re.search(p, name, re.I) for p in patterns)

write_side_effect_calls = [
    c for c in strict_calls if matches_any(c["raw_call"], WRITE_CALL_PATTERNS)
]
process_side_effect_calls = [
    c for c in strict_calls if matches_any(c["raw_call"], PROCESS_CALL_PATTERNS)
]
gpu_side_effect_calls = [
    c for c in strict_calls if matches_any(c["raw_call"], GPU_CALL_PATTERNS)
]
network_side_effect_calls = [
    c for c in strict_calls if matches_any(c["raw_call"], NETWORK_CALL_PATTERNS)
]

# `open(..., mode)` write mode check.
open_write_calls = []
for inner in ast.walk(suspect_node):
    if not isinstance(inner, ast.Call):
        continue
    raw = callable_name(inner.func)
    if raw != "open":
        continue
    mode = None
    if len(inner.args) >= 2 and isinstance(inner.args[1], ast.Constant):
        mode = inner.args[1].value
    for kw in inner.keywords:
        if kw.arg == "mode" and isinstance(kw.value, ast.Constant):
            mode = kw.value.value
    if isinstance(mode, str) and any(ch in mode for ch in ("w", "a", "x", "+")):
        open_write_calls.append({
            "line": int(inner.lineno),
            "mode": mode,
            "text": source_segment(suspect_text, inner)[:1200],
        })

# Known capability modules; only strict exact targets count.
SEARCH_PATHS = {
    "src/foldbindrl/mcts/resumable_search_wave.py",
    "src/foldbindrl/mcts/packing_puct_executor.py",
    "scripts/run/run_gpu3_packing_puct_search.py",
    "src/foldbindrl/mcts/expanded_interleaved_wave.py",
}
TERMINAL_PATHS = {
    "src/foldbindrl/mcts/terminal_candidate_portfolio.py",
    "src/foldbindrl/mcts/interleaved_terminal_portfolio.py",
}
BACKUP_PATHS = {
    "src/foldbindrl/mcts/native_terminal_backup.py",
    "scripts/data/commit_interleaved_native_terminal_backups.py",
    "src/foldbindrl/mcts/multi_root_native_terminal.py",
}
CONTINUATION_PATHS = {
    "src/foldbindrl/mcts/interleaved_wave_continuation.py",
    "scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py",
}
SNAPSHOT_PATHS = {
    "src/foldbindrl/mcts/packing_puct_tree_snapshot.py",
}

def strict_calls_into(paths: set[str], exclude_self: bool = False) -> list[dict[str, Any]]:
    out = []
    for call in strict_calls:
        for target in call["targets"]:
            if target["path"] in paths:
                if exclude_self and target["path"] == SUSPECT_PATH:
                    continue
                out.append(call)
                break
    return out

suspect_search_calls = strict_calls_into(SEARCH_PATHS)
suspect_terminal_calls = strict_calls_into(TERMINAL_PATHS)
suspect_external_backup_calls = strict_calls_into(BACKUP_PATHS, exclude_self=True)
suspect_continuation_calls = strict_calls_into(CONTINUATION_PATHS)
suspect_snapshot_calls = strict_calls_into(SNAPSHOT_PATHS)

# Distinguish immutable input artifact transformation from execution.
builder_signature = set(suspect["args"]) >= {
    "search", "search_sha256",
    "workplan", "workplan_sha256",
    "portfolio", "portfolio_sha256",
    "terminal", "terminal_sha256",
}
returns_structured_value = bool(returns)
has_external_runtime_side_effect = bool(
    write_side_effect_calls
    or open_write_calls
    or process_side_effect_calls
    or gpu_side_effect_calls
    or network_side_effect_calls
    or suspect_search_calls
    or suspect_terminal_calls
    or suspect_external_backup_calls
    or suspect_continuation_calls
)

suspect_is_pure_or_near_pure_artifact_builder = bool(
    builder_signature
    and returns_structured_value
    and not has_external_runtime_side_effect
)

# ---------------------------------------------------------------------------
# 4. Exact callsite(s) using strict resolution.
# ---------------------------------------------------------------------------
exact_callsites = []
for rel, info in file_info.items():
    for fn_name, fn in info["local_funcs"].items():
        for inner in ast.walk(fn["node"]):
            if not isinstance(inner, ast.Call):
                continue
            raw = callable_name(inner.func)
            targets = resolve_strict(rel, raw)
            if (SUSPECT_PATH, SUSPECT_SYMBOL) in targets:
                exact_callsites.append({
                    "path": rel,
                    "sha256": fn["sha256"],
                    "caller_symbol": fn_name,
                    "caller_start_line": fn["start_line"],
                    "caller_end_line": fn["end_line"],
                    "call_line": int(inner.lineno),
                    "raw_call": raw,
                    "call_text": source_segment(fn["text"], inner)[:2500],
                })

# ---------------------------------------------------------------------------
# 5. Exact graph and transitive capability propagation without fuzzy fallback.
# ---------------------------------------------------------------------------
graph: dict[tuple[str, str], set[tuple[str, str]]] = defaultdict(set)
all_nodes = set(func_by_key.keys())
unresolved_edge_count = 0
strict_edge_count = 0

for rel, info in file_info.items():
    for fn_name, fn in info["local_funcs"].items():
        caller = (rel, fn_name)
        for inner in ast.walk(fn["node"]):
            if not isinstance(inner, ast.Call):
                continue
            raw = callable_name(inner.func)
            targets = resolve_strict(rel, raw)
            if targets:
                for target in targets:
                    graph[caller].add(target)
                    strict_edge_count += 1
            else:
                unresolved_edge_count += 1

base_caps: dict[tuple[str, str], set[str]] = defaultdict(set)
for node in all_nodes:
    rel, _ = node
    if rel in SEARCH_PATHS:
        base_caps[node].add("search")
    if rel in TERMINAL_PATHS:
        base_caps[node].add("terminal")
    if rel in BACKUP_PATHS:
        base_caps[node].add("backup")
    if rel in CONTINUATION_PATHS:
        base_caps[node].add("continuation")
    if rel in SNAPSHOT_PATHS:
        base_caps[node].add("snapshot")

caps = {node: set(base_caps[node]) for node in all_nodes}
changed = True
while changed:
    changed = False
    for caller, callees in graph.items():
        before = set(caps[caller])
        for callee in callees:
            caps[caller].update(caps.get(callee, set()))
        if caps[caller] != before:
            changed = True

# Candidate full orchestrators: must inherit search+backup+continuation and
# contain at least one loop. Exclude the suspect itself if it only has base
# "backup" capability from living in native_terminal_backup.py.
transitive_orchestrator_candidates = []
for node, node_caps in caps.items():
    if not {"search", "backup", "continuation"}.issubset(node_caps):
        continue
    rec = func_by_key.get(node)
    if not rec:
        continue
    loop_count = sum(
        isinstance(x, (ast.For, ast.While, ast.AsyncFor))
        for x in ast.walk(rec["node"])
    )
    if loop_count < 1:
        continue
    transitive_orchestrator_candidates.append({
        "path": rec["path"],
        "sha256": rec["sha256"],
        "symbol": rec["symbol"],
        "start_line": rec["start_line"],
        "end_line": rec["end_line"],
        "loop_count": loop_count,
        "capabilities": sorted(node_caps),
        "direct_callees": [
            {"path": p, "symbol": s}
            for p, s in sorted(graph.get(node, set()))
        ],
    })

# The function should not count as an orchestrator simply because its module is
# a "backup" capability provider. For true orchestrator candidates require the
# search/continuation capabilities to be acquired through an outgoing edge.
def capability_reached_via_edge(node: tuple[str, str], capability: str) -> bool:
    return any(
        capability in caps.get(callee, set())
        for callee in graph.get(node, set())
    )

strict_runtime_orchestrators = [
    rec for rec in transitive_orchestrator_candidates
    if capability_reached_via_edge((rec["path"], rec["symbol"]), "search")
    and capability_reached_via_edge((rec["path"], rec["symbol"]), "backup")
    and capability_reached_via_edge((rec["path"], rec["symbol"]), "continuation")
]

# Stagewise top-level candidates that connect at least two capabilities.
stagewise_candidates = []
for node, rec in func_by_key.items():
    reached = {
        cap
        for cap in ("search", "terminal", "backup", "continuation", "snapshot")
        if capability_reached_via_edge(node, cap)
    }
    if len(reached) >= 2:
        stagewise_candidates.append({
            "path": rec["path"],
            "sha256": rec["sha256"],
            "symbol": rec["symbol"],
            "start_line": rec["start_line"],
            "end_line": rec["end_line"],
            "reached_capabilities": sorted(reached),
            "direct_callees": [
                {"path": p, "symbol": s}
                for p, s in sorted(graph.get(node, set()))
            ],
        })

# ---------------------------------------------------------------------------
# 6. Reclassify the suspect and overall architecture.
# ---------------------------------------------------------------------------
if suspect_is_pure_or_near_pure_artifact_builder:
    suspect_classification = "ARTIFACT_LEDGER_BUILDER_NOT_EXECUTION_ORCHESTRATOR"
elif suspect_continuation_calls:
    suspect_classification = "EXECUTION_SIDE_EFFECTS_INCLUDE_CONTINUATION"
elif has_external_runtime_side_effect:
    suspect_classification = "HAS_RUNTIME_SIDE_EFFECTS_BUT_NO_CONTINUATION_EXECUTION_PROVEN"
else:
    suspect_classification = "STATIC_TRANSFORMER_OR_BUILDER"

if suspect_classification == "ARTIFACT_LEDGER_BUILDER_NOT_EXECUTION_ORCHESTRATOR":
    if strict_runtime_orchestrators:
        classification = (
            "BUILD_NATIVE_TERMINAL_BACKUP_LEDGER_CONFIRMED_AS_ARTIFACT_BUILDER_"
            "NOT_EXECUTION_ORCHESTRATOR_DIFFERENT_STRICTLY_RESOLVED_MULTI_ROUND_"
            "RUNTIME_ORCHESTRATOR_CANDIDATE_EXISTS"
        )
        architecture = "REAL_EXECUTION_ORCHESTRATOR_EXISTS_ELSEWHERE"
        next_stage = (
            "120F30E_R9F_C3_R8C6_R2_R4_AUDIT_STRICT_RUNTIME_ORCHESTRATOR_"
            "CANDIDATE_EXACT_SEQUENCE_AND_STATE_LINEAGE"
        )
    else:
        classification = (
            "BUILD_NATIVE_TERMINAL_BACKUP_LEDGER_CONFIRMED_AS_ARTIFACT_BUILDER_"
            "NOT_EXECUTION_ORCHESTRATOR_NO_STRICTLY_RESOLVED_COMPLETE_SEARCH_"
            "BACKUP_CONTINUATION_LOOP_FOUND_EXISTING_FLOW_IS_STAGEWISE"
        )
        architecture = "STAGEWISE_COMPONENT_CHAIN"
        next_stage = (
            "120F30E_R9F_C3_R8C7_AUDIT_MINIMAL_TOP_LEVEL_MULTI_ROUND_"
            "ORCHESTRATOR_MODIFICATION_TARGETS_AND_TEST_CONTRACTS"
        )
else:
    classification = (
        "NATIVE_TERMINAL_BACKUP_SYMBOL_HAS_RUNTIME_SIDE_EFFECTS_REQUIRING_"
        "ONE_MORE_EXACT_SEQUENCE_AUDIT_BEFORE_ARCHITECTURE_RECLASSIFICATION"
    )
    architecture = "SUSPECT_RUNTIME_SIDE_EFFECTS_REMAIN"
    next_stage = (
        "120F30E_R9F_C3_R8C6_R2_R4_AUDIT_SUSPECT_EXACT_CALL_ORDER_AND_"
        "MUTATION_BOUNDARY"
    )

# ---------------------------------------------------------------------------
# 7. Focused excerpts.
# ---------------------------------------------------------------------------
def excerpt(rel: str, start: int, end: int, pad: int = 8) -> str:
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
parts.append("######## SUSPECT EXACT FUNCTION ########\n")
parts.append(excerpt(SUSPECT_PATH, suspect["start_line"], suspect["end_line"], 10))

for cs in exact_callsites:
    parts.append(
        f"\n######## EXACT CALLSITE {cs['path']}::{cs['caller_symbol']} ########\n"
    )
    parts.append(excerpt(cs["path"], cs["caller_start_line"], cs["caller_end_line"], 8))

for rec in strict_runtime_orchestrators[:8]:
    parts.append(
        f"\n######## STRICT RUNTIME ORCHESTRATOR CANDIDATE {rec['path']}::{rec['symbol']} ########\n"
    )
    parts.append(excerpt(rec["path"], rec["start_line"], rec["end_line"], 8))

for rec in stagewise_candidates[:12]:
    parts.append(
        f"\n######## STAGEWISE EXACT CANDIDATE {rec['path']}::{rec['symbol']} ########\n"
    )
    parts.append(excerpt(rec["path"], rec["start_line"], rec["end_line"], 5))

EXCERPTS.write_text("".join(parts), encoding="utf-8")

# ---------------------------------------------------------------------------
# 8. Report.
# ---------------------------------------------------------------------------
report = {
    "stage": "120F30E_R9F_C3_R8C6_R2_R3",
    "status": "PASS",
    "classification": classification,
    "architecture_classification": architecture,
    "behavioral_closure_authority_sha256": CLOSURE_AUTH_SHA,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_is_active": False,
    "candidate_is_promoted": False,
    "suspect": {
        "path": SUSPECT_PATH,
        "sha256": SUSPECT_SHA,
        "symbol": SUSPECT_SYMBOL,
        "args": suspect["args"],
        "loop_count": len(loops),
        "strict_calls": strict_calls,
        "unresolved_calls": unresolved_calls,
        "guards": guards,
        "returns": returns,
        "write_side_effect_calls": write_side_effect_calls,
        "open_write_calls": open_write_calls,
        "process_side_effect_calls": process_side_effect_calls,
        "gpu_side_effect_calls": gpu_side_effect_calls,
        "network_side_effect_calls": network_side_effect_calls,
        "strict_search_calls": suspect_search_calls,
        "strict_terminal_calls": suspect_terminal_calls,
        "strict_external_backup_calls": suspect_external_backup_calls,
        "strict_continuation_calls": suspect_continuation_calls,
        "strict_snapshot_calls": suspect_snapshot_calls,
        "builder_signature": builder_signature,
        "returns_structured_value": returns_structured_value,
        "has_external_runtime_side_effect": has_external_runtime_side_effect,
        "is_pure_or_near_pure_artifact_builder": suspect_is_pure_or_near_pure_artifact_builder,
        "classification": suspect_classification,
    },
    "exact_suspect_callsite_count": len(exact_callsites),
    "exact_suspect_callsites": exact_callsites,
    "project_python_file_count": len(python_files),
    "strict_call_edge_count": strict_edge_count,
    "unresolved_call_count": unresolved_edge_count,
    "transitive_orchestrator_candidate_count": len(transitive_orchestrator_candidates),
    "strict_runtime_orchestrator_count": len(strict_runtime_orchestrators),
    "strict_runtime_orchestrators": strict_runtime_orchestrators,
    "stagewise_candidate_count": len(stagewise_candidates),
    "stagewise_candidates": stagewise_candidates,
    "source_change_allowed_yet": False,
    "runtime_canary_allowed_yet": False,
    "multi_round_native_backup_execution_allowed_yet": False,
    "next": next_stage,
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
    f"SUSPECT_PATH={SUSPECT_PATH}",
    f"SUSPECT_SHA256={SUSPECT_SHA}",
    f"SUSPECT_SYMBOL={SUSPECT_SYMBOL}",
    f"SUSPECT_CLASSIFICATION={suspect_classification}",
    f"SUSPECT_BUILDER_SIGNATURE={'true' if builder_signature else 'false'}",
    f"SUSPECT_HAS_EXTERNAL_RUNTIME_SIDE_EFFECT={'true' if has_external_runtime_side_effect else 'false'}",
    f"SUSPECT_IS_PURE_OR_NEAR_PURE_ARTIFACT_BUILDER={'true' if suspect_is_pure_or_near_pure_artifact_builder else 'false'}",
    f"SUSPECT_STRICT_SEARCH_CALL_COUNT={len(suspect_search_calls)}",
    f"SUSPECT_STRICT_TERMINAL_CALL_COUNT={len(suspect_terminal_calls)}",
    f"SUSPECT_STRICT_EXTERNAL_BACKUP_CALL_COUNT={len(suspect_external_backup_calls)}",
    f"SUSPECT_STRICT_CONTINUATION_CALL_COUNT={len(suspect_continuation_calls)}",
    f"SUSPECT_STRICT_SNAPSHOT_CALL_COUNT={len(suspect_snapshot_calls)}",
    f"SUSPECT_WRITE_SIDE_EFFECT_CALL_COUNT={len(write_side_effect_calls) + len(open_write_calls)}",
    f"SUSPECT_PROCESS_SIDE_EFFECT_CALL_COUNT={len(process_side_effect_calls)}",
    f"SUSPECT_GPU_SIDE_EFFECT_CALL_COUNT={len(gpu_side_effect_calls)}",
    f"SUSPECT_NETWORK_SIDE_EFFECT_CALL_COUNT={len(network_side_effect_calls)}",
    f"EXACT_SUSPECT_CALLSITE_COUNT={len(exact_callsites)}",
    f"PROJECT_PYTHON_FILE_COUNT={len(python_files)}",
    f"STRICT_CALL_EDGE_COUNT={strict_edge_count}",
    f"UNRESOLVED_CALL_COUNT={unresolved_edge_count}",
    f"TRANSITIVE_ORCHESTRATOR_CANDIDATE_COUNT={len(transitive_orchestrator_candidates)}",
    f"STRICT_RUNTIME_ORCHESTRATOR_COUNT={len(strict_runtime_orchestrators)}",
    f"STAGEWISE_CANDIDATE_COUNT={len(stagewise_candidates)}",
    "STRICT_RUNTIME_ORCHESTRATORS="
    + json.dumps(strict_runtime_orchestrators, sort_keys=True, separators=(",", ":"), default=str),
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
  echo "===== R8C6_R2_R3 PYTHON FAILURE ====="
  tail -180 "$LOG"
  fail "$rc" "C3_R8C6_R2_R3_NATIVE_TERMINAL_BACKUP_EXACT_SIDE_EFFECT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ARCHITECTURE_CLASSIFICATION|BEHAVIORAL_CLOSURE_AUTHORITY_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_IS_ACTIVE|CANDIDATE_IS_PROMOTED|SUSPECT_PATH|SUSPECT_SHA256|SUSPECT_SYMBOL|SUSPECT_CLASSIFICATION|SUSPECT_BUILDER_SIGNATURE|SUSPECT_HAS_EXTERNAL_RUNTIME_SIDE_EFFECT|SUSPECT_IS_PURE_OR_NEAR_PURE_ARTIFACT_BUILDER|SUSPECT_STRICT_SEARCH_CALL_COUNT|SUSPECT_STRICT_TERMINAL_CALL_COUNT|SUSPECT_STRICT_EXTERNAL_BACKUP_CALL_COUNT|SUSPECT_STRICT_CONTINUATION_CALL_COUNT|SUSPECT_STRICT_SNAPSHOT_CALL_COUNT|SUSPECT_WRITE_SIDE_EFFECT_CALL_COUNT|SUSPECT_PROCESS_SIDE_EFFECT_CALL_COUNT|SUSPECT_GPU_SIDE_EFFECT_CALL_COUNT|SUSPECT_NETWORK_SIDE_EFFECT_CALL_COUNT|EXACT_SUSPECT_CALLSITE_COUNT|PROJECT_PYTHON_FILE_COUNT|STRICT_CALL_EDGE_COUNT|UNRESOLVED_CALL_COUNT|TRANSITIVE_ORCHESTRATOR_CANDIDATE_COUNT|STRICT_RUNTIME_ORCHESTRATOR_COUNT|STAGEWISE_CANDIDATE_COUNT|SOURCE_CHANGE_ALLOWED_YET|RUNTIME_CANARY_ALLOWED_YET|MULTI_ROUND_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|NEXT|SOURCE_MODIFIED|RUNNER_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
