#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R3"
TMP_ROOT="/tmp/a_x"

AUTHORITY_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
AUTHORITY="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${AUTHORITY_SHA}.json"

R2R3_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C6_R2_R3_native_terminal_backup_exact_execution_side_effects.json"
R13R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R2_restore_content_addressed_authority.json"

REPORT="${TMP_ROOT}/${STAGE}_real_controlled_native_backup_execution_entrypoint.json"
DETAILS="${TMP_ROOT}/${STAGE}_real_controlled_native_backup_execution_entrypoint.txt"
LOG="${TMP_ROOT}/${STAGE}_real_controlled_native_backup_execution_entrypoint.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_focused_entrypoint_excerpts.txt"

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
[ -f "$AUTHORITY" ] || fail 120 "CONTROLLED_CANARY_AUTHORITY_MISSING"
[ -f "$R2R3_REPORT" ] || fail 120 "R8C6_R2_R3_REPORT_MISSING"
[ -f "$R13R2_REPORT" ] || fail 120 "R8C13_R2_REPORT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$AUTHORITY" "$AUTHORITY_SHA" \
  "$R2R3_REPORT" "$R13R2_REPORT" \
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
    authority_s,
    authority_sha,
    r2r3_report_s,
    r13r2_report_s,
    report_s,
    details_s,
    excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
AUTHORITY = Path(authority_s).resolve()
R2R3_REPORT = Path(r2r3_report_s).resolve()
R13R2_REPORT = Path(r13r2_report_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CANDIDATE_SHA = "5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
ACTIVE_SHA = "bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
REGISTRY_SHA = "564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"

CANDIDATE = PROJECT / "checkpoints/packing_action_warmup_candidates" / f"{CANDIDATE_SHA}.pt"
ACTIVE = PROJECT / "checkpoints/mcts_policy_value" / f"{ACTIVE_SHA}.pt"
REGISTRY = PROJECT / "releases/model_registry/pdl1_generic_v1/CURRENT.json"

# Exact source identities already established before this stage.
FROZEN_SOURCE_SHA = {
    "scripts/data/commit_interleaved_native_terminal_backups.py":
        "cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8",
    "scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py":
        "6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2",
    "scripts/run/run_gpu3_packing_puct_search.py":
        "c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60",
    "scripts/run/run_production_learning_cycle.py":
        "d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f",
    "src/foldbindrl/mcts/native_terminal_backup.py":
        "528ac1dde28c2865cbf7382e71c65bcf1f67996d91672ff404010a90cac1ecdd",
    "src/foldbindrl/mcts/interleaved_wave_continuation.py":
        "ebff8b648998545e65cfe9880775d37e8126e3b516a4af79bd65be38bd842b84",
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "07f9a94910d71a3a853baba0da55fb694f4ae3ea179adee72096ee0790ee9d11",
    "src/foldbindrl/mcts/packing_puct_tree_snapshot.py":
        "695bd4d37dd6b0ad2d776196e517af1887cf32f91694ebd6d04cb790359320df",
    "src/foldbindrl/mcts/multi_root_native_terminal.py":
        "d4a0013b7ad257bb517a792cd5fefc29400f5f52e98ac162f02d61de4ed28daf",
    "src/foldbindrl/mcts/interleaved_terminal_portfolio.py":
        "8041f650d2032e30eb842af7e81ee31e21410fabe62be7c3fe63a9f06c3e5bc2",
    "src/foldbindrl/mcts/terminal_candidate_portfolio.py":
        "263a0093c0e5f1ead8adf9eba43818d6d0defa138b0cd0ebb97914b13f421331",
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
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return data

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
        parts: list[str] = []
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

# ---------------------------------------------------------------------
# 1. Prerequisite authority/state integrity.
# ---------------------------------------------------------------------
require_file(AUTHORITY, "CONTROLLED_CANARY_AUTHORITY", authority_sha)
require_file(CANDIDATE, "VALIDATED_REPAIRED_CANDIDATE", CANDIDATE_SHA)
require_file(ACTIVE, "ACTIVE_GEN3_CHECKPOINT", ACTIVE_SHA)
require_file(REGISTRY, "ACTIVE_REGISTRY", REGISTRY_SHA)

for rel, expected_sha in FROZEN_SOURCE_SHA.items():
    require_file(PROJECT / rel, f"FROZEN_SOURCE:{rel}", expected_sha)

authority = load_json(AUTHORITY)
r2r3 = load_json(R2R3_REPORT)
r13r2 = load_json(R13R2_REPORT)
registry = load_json(REGISTRY)

if authority.get("authority_contract") != "controlled-multi-round-native-backup-canary-v1":
    raise BoundaryError(
        f"AUTHORITY_CONTRACT_DIFFERS:{authority.get('authority_contract')}"
    )

runtime = authority.get("runtime_constraints")
if not isinstance(runtime, dict):
    raise BoundaryError("AUTHORITY_RUNTIME_CONSTRAINTS_MISSING")

required_runtime_true = (
    "same_tree_state_preservation",
    "exactly_once_native_backup_commit",
    "terminal_event_identity_binding",
    "checkpoint_frozen_continuation",
    "post_backup_continuation_to_next_round",
)
for key in required_runtime_true:
    if runtime.get(key) is not True:
        raise BoundaryError(f"AUTHORITY_RUNTIME_TRUE_DIFFERS:{key}:{runtime.get(key)!r}")

for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(f"AUTHORITY_RUNTIME_FALSE_DIFFERS:{key}:{runtime.get(key)!r}")

if r13r2.get("status") != "PASS":
    raise BoundaryError("R8C13_R2_REPORT_NOT_PASS")
if r13r2.get("content_address_invariant_restored") is not True:
    raise BoundaryError("R8C13_R2_CONTENT_ADDRESS_NOT_RESTORED")
if r2r3.get("status") != "PASS":
    raise BoundaryError("R8C6_R2_R3_REPORT_NOT_PASS")
if r2r3.get("architecture_classification") != "STAGEWISE_COMPONENT_CHAIN":
    raise BoundaryError(
        f"ARCHITECTURE_NOT_STAGEWISE:{r2r3.get('architecture_classification')}"
    )

if contains_scalar(registry, CANDIDATE_SHA):
    raise BoundaryError("CANDIDATE_ALREADY_ACTIVE_IN_REGISTRY")
if not contains_scalar(registry, ACTIVE_SHA):
    raise BoundaryError("ACTIVE_GEN3_REFERENCE_MISSING")

# ---------------------------------------------------------------------
# 2. Discover concrete executable entrypoints and CLI surfaces.
# ---------------------------------------------------------------------
candidate_scripts: list[Path] = []

for pattern in (
    "scripts/data/*terminal*backup*.py",
    "scripts/data/*terminal*.py",
    "scripts/diagnostics/*continuation*.py",
    "scripts/diagnostics/*interleaved*.py",
    "scripts/run/*packing*puct*search*.py",
    "scripts/run/*learning*cycle*.py",
):
    candidate_scripts.extend(PROJECT.glob(pattern))

# De-duplicate while preserving sorted order.
candidate_scripts = sorted({p.resolve() for p in candidate_scripts if p.is_file()})

def parse_script(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    rel = str(path.relative_to(PROJECT))

    imports = []
    functions = []
    argparse_options = []
    subprocess_calls = []
    file_write_calls = []
    project_import_symbols = []

    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                imports.append(alias.name)
        elif isinstance(node, ast.ImportFrom):
            module = node.module or ""
            for alias in node.names:
                imports.append(f"{module}.{alias.name}")
                if module.startswith("foldbindrl"):
                    project_import_symbols.append({
                        "module": module,
                        "symbol": alias.name,
                        "local_name": alias.asname or alias.name,
                    })

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            body_text = source_segment(text, node)
            functions.append({
                "symbol": node.name,
                "start_line": int(node.lineno),
                "end_line": int(getattr(node, "end_lineno", node.lineno)),
                "args": [a.arg for a in node.args.args] + [a.arg for a in node.args.kwonlyargs],
                "has_loop": any(
                    isinstance(x, (ast.For, ast.While, ast.AsyncFor))
                    for x in ast.walk(node)
                ),
                "mentions_checkpoint": "checkpoint" in body_text.lower(),
                "mentions_ledger": "ledger" in body_text.lower(),
                "mentions_snapshot": "snapshot" in body_text.lower(),
                "mentions_continuation": "continuation" in body_text.lower(),
                "mentions_terminal": "terminal" in body_text.lower(),
                "mentions_backup": "backup" in body_text.lower(),
            })
        elif isinstance(node, ast.Call):
            name = callable_name(node.func)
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
            if name and (
                name.startswith("subprocess.")
                or name in ("os.system", "os.popen")
            ):
                subprocess_calls.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": source_segment(text, node)[:1500],
                })
            if name and (
                name.endswith(".write_text")
                or name.endswith(".write_bytes")
                or name.endswith(".replace")
                or name.endswith(".rename")
                or name in ("json.dump", "torch.save")
            ):
                file_write_calls.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": source_segment(text, node)[:1500],
                })

    low = text.lower()
    capabilities = {
        "search": any(t in low for t in (
            "packing_puct", "resumable_search", "run_gpu3_packing_puct_search",
        )),
        "terminal_evaluation": any(t in low for t in (
            "esmfold", "esm-fold", "boltz", "terminal_evaluation", "reward_ready",
        )),
        "native_backup_commit": any(t in low for t in (
            "native_terminal_backup", "commit_interleaved_native_terminal_backups",
            "apply_native", "native backup",
        )),
        "snapshot": "snapshot" in low,
        "continuation": any(t in low for t in (
            "continuation", "resume", "resumable",
        )),
        "training": any(t in low for t in (
            "stage17", "training", "optimizer", "backward(",
        )),
        "promotion": "promotion" in low or "promote" in low,
    }

    return {
        "path": rel,
        "sha256": sha256_file(path),
        "imports": imports,
        "project_import_symbols": project_import_symbols,
        "functions": functions,
        "argparse_options": argparse_options,
        "subprocess_calls": subprocess_calls,
        "file_write_calls": file_write_calls,
        "capabilities": capabilities,
    }

script_records = [parse_script(p) for p in candidate_scripts]

# ---------------------------------------------------------------------
# 3. Classify concrete stage executables.
# ---------------------------------------------------------------------
def cli_has(rec: dict[str, Any], *tokens: str) -> bool:
    text = " ".join(
        opt
        for item in rec["argparse_options"]
        for opt in item["options"]
    ).lower()
    return any(token.lower() in text for token in tokens)

backup_entrypoints = [
    r for r in script_records
    if r["capabilities"]["native_backup_commit"]
    and (
        r["path"].endswith("commit_interleaved_native_terminal_backups.py")
        or cli_has(r, "terminal", "ledger", "backup")
    )
]

continuation_entrypoints = [
    r for r in script_records
    if r["capabilities"]["continuation"]
    and r["capabilities"]["search"]
    and (
        "continuation" in r["path"].lower()
        or cli_has(r, "wave", "resume", "snapshot", "workplan")
    )
]

search_entrypoints = [
    r for r in script_records
    if r["capabilities"]["search"]
    and (
        r["path"].endswith("run_gpu3_packing_puct_search.py")
        or cli_has(r, "workplan", "checkpoint")
    )
]

terminal_eval_entrypoints = [
    r for r in script_records
    if r["capabilities"]["terminal_evaluation"]
    and (
        cli_has(r, "terminal", "portfolio", "project")
        or "terminal" in r["path"].lower()
        or r["path"].endswith("run_production_learning_cycle.py")
    )
]

# The current architecture is known stagewise. We require at minimum:
#   fresh search entrypoint + native backup commit entrypoint + continuation
# entrypoint. Terminal evaluation may still be embedded in another stage and
# is therefore reported separately rather than guessed.
search_resolved = bool(search_entrypoints)
backup_resolved = bool(backup_entrypoints)
continuation_resolved = bool(continuation_entrypoints)
terminal_eval_resolved = bool(terminal_eval_entrypoints)

# Candidate checkpoint/search-only authority compatibility on search runner.
candidate_search_runner = next(
    (
        r for r in search_entrypoints
        if r["path"].endswith("scripts/run/run_gpu3_packing_puct_search.py")
    ),
    None,
)

candidate_checkpoint_cli = bool(
    candidate_search_runner and cli_has(candidate_search_runner, "checkpoint")
)
candidate_authority_cli = bool(
    candidate_search_runner and cli_has(
        candidate_search_runner,
        "search-only-candidate-authority",
        "authority",
    )
)
workplan_cli = bool(
    candidate_search_runner and cli_has(candidate_search_runner, "workplan")
)

# Backup commit entrypoint must expose artifact inputs and must not itself train.
backup_cli_contract_ready = any(
    cli_has(r, "search", "workplan", "portfolio", "terminal")
    and not r["capabilities"]["training"]
    for r in backup_entrypoints
)

# Continuation entrypoint must expose a wave/snapshot/continuation input and
# not silently train/promote.
continuation_cli_contract_ready = any(
    (
        cli_has(r, "wave", "snapshot", "continuation", "workplan")
        or any(
            f["mentions_snapshot"] and f["mentions_continuation"]
            for f in r["functions"]
        )
    )
    and not r["capabilities"]["training"]
    and not r["capabilities"]["promotion"]
    for r in continuation_entrypoints
)

# ---------------------------------------------------------------------
# 4. Decide the next safe boundary.
# ---------------------------------------------------------------------
if (
    search_resolved
    and backup_resolved
    and continuation_resolved
    and candidate_checkpoint_cli
    and candidate_authority_cli
    and workplan_cli
    and backup_cli_contract_ready
    and continuation_cli_contract_ready
):
    if terminal_eval_resolved:
        classification = (
            "STAGEWISE_CONTROLLED_NATIVE_BACKUP_EXECUTION_ENTRYPOINT_CHAIN_"
            "RESOLVED_WITH_SEARCH_TERMINAL_BACKUP_AND_CONTINUATION_SURFACES_"
            "READY_TO_BUILD_EXACT_NONEXECUTING_CANARY_PLAN"
        )
        next_stage = (
            "120F30E_R9F_C3_R8C13_R4_BUILD_EXACT_STAGEWISE_CONTROLLED_NATIVE_"
            "BACKUP_CANARY_EXECUTION_PLAN"
        )
    else:
        classification = (
            "SEARCH_BACKUP_AND_CONTINUATION_ENTRYPOINTS_RESOLVED_BUT_EXACT_"
            "TERMINAL_EVALUATION_ENTRYPOINT_NOT_YET_PROVEN_REQUIRES_FOCUSED_"
            "TERMINAL_EXECUTION_AUDIT"
        )
        next_stage = (
            "120F30E_R9F_C3_R8C13_R4_AUDIT_EXACT_TERMINAL_EVALUATION_"
            "ENTRYPOINT_FOR_CONTROLLED_CANARY"
        )
else:
    classification = (
        "CONTROLLED_NATIVE_BACKUP_EXECUTION_ENTRYPOINT_CHAIN_INCOMPLETE_OR_"
        "CLI_CONTRACT_NOT_YET_PROVEN_REQUIRES_FOCUSED_ENTRYPOINT_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R4_AUDIT_MISSING_STAGEWISE_EXECUTION_ENTRYPOINT"
    )

# ---------------------------------------------------------------------
# 5. Excerpts for exact next-stage engineering.
# ---------------------------------------------------------------------
def excerpt(path: Path, line: int, pad: int = 8) -> str:
    lines = path.read_text(encoding="utf-8").splitlines()
    lo = max(1, line - pad)
    hi = min(len(lines), line + pad)
    return "\n".join(f"{i:05d}: {lines[i-1]}" for i in range(lo, hi + 1))

parts = []
for group_name, rows in (
    ("SEARCH_ENTRYPOINTS", search_entrypoints),
    ("TERMINAL_EVAL_ENTRYPOINTS", terminal_eval_entrypoints),
    ("BACKUP_ENTRYPOINTS", backup_entrypoints),
    ("CONTINUATION_ENTRYPOINTS", continuation_entrypoints),
):
    parts.append(f"\n######## {group_name} ########\n")
    for rec in rows[:8]:
        parts.append(
            f"\n===== {rec['path']} sha256={rec['sha256']} =====\n"
            + json.dumps(
                {
                    "capabilities": rec["capabilities"],
                    "argparse_options": rec["argparse_options"],
                    "project_import_symbols": rec["project_import_symbols"],
                    "functions": rec["functions"],
                },
                indent=2,
                sort_keys=True,
            )
            + "\n"
        )
        path = PROJECT / rec["path"]
        for opt in rec["argparse_options"][:12]:
            parts.append(excerpt(path, opt["line"], 4) + "\n")

EXCERPTS.write_text("".join(parts), encoding="utf-8")

report = {
    "stage": "120F30E_R9F_C3_R8C13_R3",
    "status": "PASS",
    "classification": classification,
    "architecture_classification": "STAGEWISE_COMPONENT_CHAIN",
    "controlled_canary_authority_sha256": authority_sha,
    "candidate_checkpoint_sha256": CANDIDATE_SHA,
    "active_checkpoint_sha256": ACTIVE_SHA,
    "candidate_is_active": False,
    "candidate_is_promoted": False,
    "search_entrypoint_count": len(search_entrypoints),
    "terminal_evaluation_entrypoint_count": len(terminal_eval_entrypoints),
    "native_backup_entrypoint_count": len(backup_entrypoints),
    "continuation_entrypoint_count": len(continuation_entrypoints),
    "search_entrypoints": search_entrypoints,
    "terminal_evaluation_entrypoints": terminal_eval_entrypoints,
    "native_backup_entrypoints": backup_entrypoints,
    "continuation_entrypoints": continuation_entrypoints,
    "candidate_checkpoint_cli": candidate_checkpoint_cli,
    "candidate_authority_cli": candidate_authority_cli,
    "workplan_cli": workplan_cli,
    "backup_cli_contract_ready": backup_cli_contract_ready,
    "continuation_cli_contract_ready": continuation_cli_contract_ready,
    "terminal_evaluation_entrypoint_resolved": terminal_eval_resolved,
    "real_execution_started": False,
    "source_modified": False,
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
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

details = [
    f"CLASSIFICATION={classification}",
    "ARCHITECTURE_CLASSIFICATION=STAGEWISE_COMPONENT_CHAIN",
    f"CONTROLLED_CANARY_AUTHORITY_SHA256={authority_sha}",
    f"CANDIDATE_CHECKPOINT_SHA256={CANDIDATE_SHA}",
    f"ACTIVE_CHECKPOINT_SHA256={ACTIVE_SHA}",
    "CANDIDATE_IS_ACTIVE=false",
    "CANDIDATE_IS_PROMOTED=false",
    f"SEARCH_ENTRYPOINT_COUNT={len(search_entrypoints)}",
    f"TERMINAL_EVALUATION_ENTRYPOINT_COUNT={len(terminal_eval_entrypoints)}",
    f"NATIVE_BACKUP_ENTRYPOINT_COUNT={len(backup_entrypoints)}",
    f"CONTINUATION_ENTRYPOINT_COUNT={len(continuation_entrypoints)}",
    f"CANDIDATE_CHECKPOINT_CLI={'true' if candidate_checkpoint_cli else 'false'}",
    f"CANDIDATE_AUTHORITY_CLI={'true' if candidate_authority_cli else 'false'}",
    f"WORKPLAN_CLI={'true' if workplan_cli else 'false'}",
    f"BACKUP_CLI_CONTRACT_READY={'true' if backup_cli_contract_ready else 'false'}",
    f"CONTINUATION_CLI_CONTRACT_READY={'true' if continuation_cli_contract_ready else 'false'}",
    f"TERMINAL_EVALUATION_ENTRYPOINT_RESOLVED={'true' if terminal_eval_resolved else 'false'}",
    "REAL_EXECUTION_STARTED=false",
    "SOURCE_MODIFIED=false",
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
    f"NEXT={next_stage}",
]
DETAILS.write_text("\n".join(details) + "\n", encoding="utf-8")
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R3 FAILURE ====="
  tail -160 "$LOG"
  fail "$rc" "REAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_ENTRYPOINT_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|ARCHITECTURE_CLASSIFICATION|CONTROLLED_CANARY_AUTHORITY_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|CANDIDATE_IS_ACTIVE|CANDIDATE_IS_PROMOTED|SEARCH_ENTRYPOINT_COUNT|TERMINAL_EVALUATION_ENTRYPOINT_COUNT|NATIVE_BACKUP_ENTRYPOINT_COUNT|CONTINUATION_ENTRYPOINT_COUNT|CANDIDATE_CHECKPOINT_CLI|CANDIDATE_AUTHORITY_CLI|WORKPLAN_CLI|BACKUP_CLI_CONTRACT_READY|CONTINUATION_CLI_CONTRACT_READY|TERMINAL_EVALUATION_ENTRYPOINT_RESOLVED|REAL_EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|PROVIDER_INFERENCE_CALLED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
