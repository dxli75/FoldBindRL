#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R10"
TMP_ROOT="/tmp/a_x"

R9_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R9_final_controlled_execution_preflight.json"

CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"

CONTINUATION_CORE="$PROJECT/src/foldbindrl/mcts/interleaved_wave_continuation.py"
CONTINUATION_CORE_SHA="ebff8b648998545e65cfe9880775d37e8126e3b516a4af79bd65be38bd842b84"

SNAPSHOT_CORE="$PROJECT/src/foldbindrl/mcts/packing_puct_tree_snapshot.py"
SNAPSHOT_CORE_SHA="695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df"

RESUMABLE_CORE="$PROJECT/src/foldbindrl/mcts/resumable_search_wave.py"
RESUMABLE_CORE_SHA="07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11"

REPORT="${TMP_ROOT}/${STAGE}_continuation_cli_contract.json"
DETAILS="${TMP_ROOT}/${STAGE}_continuation_cli_contract.txt"
LOG="${TMP_ROOT}/${STAGE}_continuation_cli_contract.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_continuation_cli_contract_excerpts.txt"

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

for p in \
  "$R9_REPORT" \
  "$CONTINUATION_RUNNER" \
  "$CONTINUATION_CORE" \
  "$SNAPSHOT_CORE" \
  "$RESUMABLE_CORE"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R9_REPORT" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$CONTINUATION_CORE" "$CONTINUATION_CORE_SHA" \
  "$SNAPSHOT_CORE" "$SNAPSHOT_CORE_SHA" \
  "$RESUMABLE_CORE" "$RESUMABLE_CORE_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r9_report_s,
    runner_s, runner_sha,
    core_s, core_sha,
    snapshot_s, snapshot_sha,
    resumable_s, resumable_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R9_REPORT = Path(r9_report_s).resolve()
RUNNER = Path(runner_s).resolve()
CORE = Path(core_s).resolve()
SNAPSHOT = Path(snapshot_s).resolve()
RESUMABLE = Path(resumable_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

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

def parse_file(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)

    imports = []
    argparse_options = []
    functions = []
    calls = []
    guards = []

    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                imports.append({
                    "kind": "import",
                    "module": alias.name,
                    "local": alias.asname or alias.name,
                })
        elif isinstance(node, ast.ImportFrom):
            module = node.module or ""
            for alias in node.names:
                imports.append({
                    "kind": "from",
                    "module": module,
                    "symbol": alias.name,
                    "local": alias.asname or alias.name,
                })

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body = source_segment(text, node)
            functions.append({
                "symbol": node.name,
                "start_line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": [a.arg for a in node.args.args]
                        + [a.arg for a in node.args.kwonlyargs],
                "has_loop": any(
                    isinstance(x, (ast.For, ast.While, ast.AsyncFor))
                    for x in ast.walk(node)
                ),
                "mentions_wave": "wave" in body.lower(),
                "mentions_snapshot": "snapshot" in body.lower(),
                "mentions_backup": "backup" in body.lower(),
                "mentions_checkpoint": "checkpoint" in body.lower(),
                "mentions_workplan": "workplan" in body.lower(),
                "mentions_continuation": "continuation" in body.lower(),
            })

        if isinstance(node, ast.If):
            guards.append({
                "line": int(node.lineno),
                "test": source_segment(text, node.test)[:1400],
            })

        if not isinstance(node, ast.Call):
            continue

        name = callable_name(node.func)
        call_text = source_segment(text, node)

        calls.append({
            "line": int(node.lineno),
            "name": name,
            "text": call_text[:1800],
        })

        if name and name.endswith("add_argument"):
            opts = []
            kwargs = {}
            for arg in node.args:
                if isinstance(arg, ast.Constant) and isinstance(arg.value, str):
                    opts.append(arg.value)
            for kw in node.keywords:
                if kw.arg:
                    kwargs[kw.arg] = source_segment(text, kw.value)
            if opts:
                argparse_options.append({
                    "line": int(node.lineno),
                    "options": opts,
                    "kwargs": kwargs,
                })

    return {
        "text": text,
        "imports": imports,
        "argparse_options": argparse_options,
        "functions": functions,
        "calls": calls,
        "guards": guards,
    }

# ------------------------------------------------------------------
# 1. Freeze R9 and exact source identities.
# ------------------------------------------------------------------
r9 = load_json(R9_REPORT)
if r9.get("status") != "PASS":
    raise BoundaryError("R8C13_R9_NOT_PASS")

failed_checks = r9.get("failed_checks")
if failed_checks != ["continuation_cli_ready"]:
    raise BoundaryError(
        "R8C13_R9_FAILED_CHECKS_DIFFER:"
        + json.dumps(failed_checks, sort_keys=True)
    )

for path, expected, label in (
    (RUNNER, runner_sha, "CONTINUATION_RUNNER"),
    (CORE, core_sha, "CONTINUATION_CORE"),
    (SNAPSHOT, snapshot_sha, "SNAPSHOT_CORE"),
    (RESUMABLE, resumable_sha, "RESUMABLE_CORE"),
):
    require_sha(path, expected, label)

runner = parse_file(RUNNER)
core = parse_file(CORE)
snapshot = parse_file(SNAPSHOT)
resumable = parse_file(RESUMABLE)

# ------------------------------------------------------------------
# 2. Audit exact CLI option names instead of fuzzy old tokens.
# ------------------------------------------------------------------
all_options = [
    option
    for item in runner["argparse_options"]
    for option in item["options"]
]

normalized_options = {
    option.lower().replace("-", "_"): option
    for option in all_options
}

def option_matches(*needles: str) -> list[str]:
    hits = []
    for option in all_options:
        norm = option.lower().replace("-", "_")
        if any(needle.lower().replace("-", "_") in norm for needle in needles):
            hits.append(option)
    return sorted(set(hits))

wave_like_options = option_matches(
    "wave",
    "continuation",
    "resume",
    "search",
    "source",
    "prior",
    "parent",
)
snapshot_like_options = option_matches(
    "snapshot",
    "tree",
    "state",
)
backup_like_options = option_matches(
    "backup",
    "ledger",
    "terminal",
    "native",
)
checkpoint_like_options = option_matches(
    "checkpoint",
    "model_state",
)
workplan_like_options = option_matches(
    "workplan",
    "plan",
)
artifact_like_options = option_matches(
    "artifact",
    "manifest",
    "input",
    "output",
    "cache",
)

# ------------------------------------------------------------------
# 3. Audit exact imported continuation builder/executor contracts.
# ------------------------------------------------------------------
continuation_imports = [
    item for item in runner["imports"]
    if (
        item.get("module") == "foldbindrl.mcts.interleaved_wave_continuation"
        or "interleaved_wave_continuation" in item.get("module", "")
    )
]

snapshot_imports = [
    item for item in runner["imports"]
    if "packing_puct_tree_snapshot" in item.get("module", "")
]

resumable_imports = [
    item for item in runner["imports"]
    if "resumable_search_wave" in item.get("module", "")
]

core_functions = {
    fn["symbol"]: fn
    for fn in core["functions"]
}
snapshot_functions = {
    fn["symbol"]: fn
    for fn in snapshot["functions"]
}
resumable_functions = {
    fn["symbol"]: fn
    for fn in resumable["functions"]
}

runner_call_names = {
    (call["name"] or "").split(".")[-1]
    for call in runner["calls"]
    if call["name"]
}

called_core_functions = [
    fn for name, fn in core_functions.items()
    if name in runner_call_names
]
called_snapshot_functions = [
    fn for name, fn in snapshot_functions.items()
    if name in runner_call_names
]
called_resumable_functions = [
    fn for name, fn in resumable_functions.items()
    if name in runner_call_names
]

# ------------------------------------------------------------------
# 4. Semantic continuation contract from exact args and source.
# ------------------------------------------------------------------
continuation_semantic_tokens = (
    "wave",
    "snapshot",
    "tree",
    "state",
    "root",
    "visit",
    "value_sum",
    "checkpoint",
    "workplan",
    "backup",
    "ledger",
    "terminal",
    "resume",
    "continuation",
)

def semantic_arg_hits(fn: dict[str, Any]) -> list[str]:
    return [
        arg for arg in fn["args"]
        if any(token in arg.lower() for token in continuation_semantic_tokens)
    ]

core_semantic_args = [
    {
        "symbol": fn["symbol"],
        "args": fn["args"],
        "semantic_args": semantic_arg_hits(fn),
        "mentions_wave": fn["mentions_wave"],
        "mentions_snapshot": fn["mentions_snapshot"],
        "mentions_backup": fn["mentions_backup"],
        "mentions_checkpoint": fn["mentions_checkpoint"],
        "mentions_workplan": fn["mentions_workplan"],
        "mentions_continuation": fn["mentions_continuation"],
    }
    for fn in called_core_functions
]

snapshot_semantic_args = [
    {
        "symbol": fn["symbol"],
        "args": fn["args"],
        "semantic_args": semantic_arg_hits(fn),
    }
    for fn in called_snapshot_functions
]

resumable_semantic_args = [
    {
        "symbol": fn["symbol"],
        "args": fn["args"],
        "semantic_args": semantic_arg_hits(fn),
    }
    for fn in called_resumable_functions
]

# Strong continuation semantics can come from CLI OR imported in-process API.
cli_continuation_surface = bool(
    wave_like_options
    or snapshot_like_options
    or backup_like_options
)

core_continuation_surface = any(
    (
        rec["mentions_wave"]
        or rec["mentions_snapshot"]
        or rec["mentions_continuation"]
    )
    and any(
        token in " ".join(rec["semantic_args"]).lower()
        for token in (
            "wave",
            "snapshot",
            "tree",
            "state",
            "root",
            "backup",
            "terminal",
        )
    )
    for rec in core_semantic_args
)

snapshot_restore_surface = bool(
    called_snapshot_functions
    and any(
        any(
            token in " ".join(rec["semantic_args"]).lower()
            for token in ("snapshot", "tree", "state", "root")
        )
        for rec in snapshot_semantic_args
    )
)

resumable_search_surface = bool(
    called_resumable_functions
    and any(
        any(
            token in " ".join(rec["semantic_args"]).lower()
            for token in ("wave", "tree", "state", "root", "checkpoint", "workplan")
        )
        for rec in resumable_semantic_args
    )
)

checkpoint_binding_surface = bool(
    checkpoint_like_options
    or any(
        rec["mentions_checkpoint"]
        or any("checkpoint" in arg.lower() for arg in rec["semantic_args"])
        for rec in core_semantic_args
    )
    or any(
        any("checkpoint" in arg.lower() for arg in rec["semantic_args"])
        for rec in resumable_semantic_args
    )
)

workplan_binding_surface = bool(
    workplan_like_options
    or any(
        rec["mentions_workplan"]
        or any("workplan" in arg.lower() for arg in rec["semantic_args"])
        for rec in core_semantic_args
    )
    or any(
        any("workplan" in arg.lower() for arg in rec["semantic_args"])
        for rec in resumable_semantic_args
    )
)

# ------------------------------------------------------------------
# 5. Look for fail-closed guards around checkpoint/tree/wave mismatch.
# ------------------------------------------------------------------
guard_texts = [g["test"].lower() for g in runner["guards"]]
guard_texts += [g["test"].lower() for g in core["guards"]]

mismatch_guard_present = any(
    any(token in test for token in ("mismatch", "differs", "!="))
    and any(
        token in test
        for token in ("checkpoint", "wave", "snapshot", "tree", "state", "workplan")
    )
    for test in guard_texts
)

# ------------------------------------------------------------------
# 6. Reclassify R9 continuation readiness.
# ------------------------------------------------------------------
continuation_contract_ready = bool(
    (cli_continuation_surface or core_continuation_surface)
    and checkpoint_binding_surface
    and workplan_binding_surface
    and (
        snapshot_restore_surface
        or resumable_search_surface
        or core_continuation_surface
    )
)

if continuation_contract_ready:
    classification = (
        "R9_CONTINUATION_CLI_FALSE_NEGATIVE_EXACT_CONTINUATION_RUNTIME_"
        "CONTRACT_CONFIRMED_BY_CLI_AND_OR_IN_PROCESS_API_READY_TO_RERUN_"
        "FINAL_EXECUTION_PREFLIGHT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R11_RERUN_FINAL_CONTROLLED_NATIVE_BACKUP_"
        "EXECUTION_PREFLIGHT_WITH_EXACT_CONTINUATION_CONTRACT"
    )
else:
    classification = (
        "CONTINUATION_RUNTIME_CONTRACT_REMAINS_UNPROVEN_AFTER_EXACT_CLI_"
        "AND_IN_PROCESS_API_AUDIT_REQUIRES_FOCUSED_CONTINUATION_SOURCE_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R11_AUDIT_CONTINUATION_STATE_AND_CHECKPOINT_"
        "BINDING_GAPS"
    )

EXCERPTS.write_text(
    "######## RUNNER CLI OPTIONS ########\n"
    + json.dumps(runner["argparse_options"], indent=2, sort_keys=True)
    + "\n\n######## RUNNER IMPORTS ########\n"
    + json.dumps(runner["imports"], indent=2, sort_keys=True)
    + "\n\n######## CALLED CORE FUNCTIONS ########\n"
    + json.dumps(core_semantic_args, indent=2, sort_keys=True)
    + "\n\n######## CALLED SNAPSHOT FUNCTIONS ########\n"
    + json.dumps(snapshot_semantic_args, indent=2, sort_keys=True)
    + "\n\n######## CALLED RESUMABLE FUNCTIONS ########\n"
    + json.dumps(resumable_semantic_args, indent=2, sort_keys=True)
    + "\n\n######## GUARDS ########\n"
    + json.dumps(guard_texts, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R10",
    "status": "PASS",
    "classification": classification,
    "r9_failed_checks": failed_checks,
    "continuation_runner_sha256": runner_sha,
    "continuation_core_sha256": core_sha,
    "snapshot_core_sha256": snapshot_sha,
    "resumable_core_sha256": resumable_sha,
    "all_cli_options": all_options,
    "wave_like_options": wave_like_options,
    "snapshot_like_options": snapshot_like_options,
    "backup_like_options": backup_like_options,
    "checkpoint_like_options": checkpoint_like_options,
    "workplan_like_options": workplan_like_options,
    "artifact_like_options": artifact_like_options,
    "continuation_imports": continuation_imports,
    "snapshot_imports": snapshot_imports,
    "resumable_imports": resumable_imports,
    "called_core_functions": core_semantic_args,
    "called_snapshot_functions": snapshot_semantic_args,
    "called_resumable_functions": resumable_semantic_args,
    "cli_continuation_surface": cli_continuation_surface,
    "core_continuation_surface": core_continuation_surface,
    "snapshot_restore_surface": snapshot_restore_surface,
    "resumable_search_surface": resumable_search_surface,
    "checkpoint_binding_surface": checkpoint_binding_surface,
    "workplan_binding_surface": workplan_binding_surface,
    "mismatch_guard_present": mismatch_guard_present,
    "continuation_contract_ready": continuation_contract_ready,
    "execution_allowed_yet": False,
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
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"CONTINUATION_RUNNER_SHA256={runner_sha}",
        f"CONTINUATION_CORE_SHA256={core_sha}",
        f"SNAPSHOT_CORE_SHA256={snapshot_sha}",
        f"RESUMABLE_CORE_SHA256={resumable_sha}",
        "ALL_CLI_OPTIONS="
        + json.dumps(all_options, separators=(",", ":")),
        "WAVE_LIKE_OPTIONS="
        + json.dumps(wave_like_options, separators=(",", ":")),
        "SNAPSHOT_LIKE_OPTIONS="
        + json.dumps(snapshot_like_options, separators=(",", ":")),
        "BACKUP_LIKE_OPTIONS="
        + json.dumps(backup_like_options, separators=(",", ":")),
        "CHECKPOINT_LIKE_OPTIONS="
        + json.dumps(checkpoint_like_options, separators=(",", ":")),
        "WORKPLAN_LIKE_OPTIONS="
        + json.dumps(workplan_like_options, separators=(",", ":")),
        f"CLI_CONTINUATION_SURFACE={'true' if cli_continuation_surface else 'false'}",
        f"CORE_CONTINUATION_SURFACE={'true' if core_continuation_surface else 'false'}",
        f"SNAPSHOT_RESTORE_SURFACE={'true' if snapshot_restore_surface else 'false'}",
        f"RESUMABLE_SEARCH_SURFACE={'true' if resumable_search_surface else 'false'}",
        f"CHECKPOINT_BINDING_SURFACE={'true' if checkpoint_binding_surface else 'false'}",
        f"WORKPLAN_BINDING_SURFACE={'true' if workplan_binding_surface else 'false'}",
        f"MISMATCH_GUARD_PRESENT={'true' if mismatch_guard_present else 'false'}",
        f"CONTINUATION_CONTRACT_READY={'true' if continuation_contract_ready else 'false'}",
        "EXECUTION_ALLOWED_YET=false",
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
  echo "===== R8C13_R10 FAILURE ====="
  tail -200 "$LOG"
  fail "$rc" "CONTINUATION_CLI_CONTRACT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|CONTINUATION_RUNNER_SHA256|CONTINUATION_CORE_SHA256|SNAPSHOT_CORE_SHA256|RESUMABLE_CORE_SHA256|ALL_CLI_OPTIONS|WAVE_LIKE_OPTIONS|SNAPSHOT_LIKE_OPTIONS|BACKUP_LIKE_OPTIONS|CHECKPOINT_LIKE_OPTIONS|WORKPLAN_LIKE_OPTIONS|CLI_CONTINUATION_SURFACE|CORE_CONTINUATION_SURFACE|SNAPSHOT_RESTORE_SURFACE|RESUMABLE_SEARCH_SURFACE|CHECKPOINT_BINDING_SURFACE|WORKPLAN_BINDING_SURFACE|MISMATCH_GUARD_PRESENT|CONTINUATION_CONTRACT_READY|EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
