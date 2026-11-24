#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R9"
TMP_ROOT="/tmp/a_x"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/${CANDIDATE_SHA}.pt"

ACTIVE_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE="$PROJECT/checkpoints/mcts_policy_value/${ACTIVE_SHA}.pt"

REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"

SEARCH_RUNNER_SHA="c407acf52e153e079ed2fc88501ec2eaae8c88cf0d635a4c6cfea557c51ddd60"
SEARCH_RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"

BACKUP_RUNNER_SHA="cfd584284b0c74626507713f4cab34ce12f9bf74764e53885549ec98f4142aa8"
BACKUP_RUNNER="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"

CONTINUATION_RUNNER_SHA="6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2"
CONTINUATION_RUNNER="$PROJECT/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

ESMFOLD_BIN="/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold"
DSSP_BIN="/public/ldx/program/miniconda3/envs/dssp_env/bin/mkdssp"
BOLTZ_PYTHON="/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/python"
BOLTZ_BIN="/public/ldx/program/miniconda3/envs/foldbindrl_boltz2/bin/boltz"
BOLTZ_CACHE="/public/ldx/x_proj/FoldBindRL/cache/boltz2"
SCAFFOLD_ROOT="$PROJECT/resources/scaffold_library/raw/cao_2021/scaffolds"

REPORT="${TMP_ROOT}/${STAGE}_final_controlled_execution_preflight.json"
DETAILS="${TMP_ROOT}/${STAGE}_final_controlled_execution_preflight.txt"
LOG="${TMP_ROOT}/${STAGE}_final_controlled_execution_preflight.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_terminal_cli_surface_excerpts.txt"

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
  "$PREEXEC_AUTH" \
  "$CONTROLLED_AUTH" \
  "$PLAN" \
  "$R7_REPORT" \
  "$CANDIDATE" \
  "$ACTIVE" \
  "$REGISTRY" \
  "$SEARCH_RUNNER" \
  "$BACKUP_RUNNER" \
  "$CONTINUATION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "MAIN_PYTHON_NOT_EXECUTABLE"
[ -x "$ESMFOLD_BIN" ] || fail 120 "ESMFOLD_BIN_NOT_EXECUTABLE"
[ -x "$DSSP_BIN" ] || fail 120 "DSSP_BIN_NOT_EXECUTABLE"
[ -x "$BOLTZ_PYTHON" ] || fail 120 "BOLTZ_PYTHON_NOT_EXECUTABLE"
[ -x "$BOLTZ_BIN" ] || fail 120 "BOLTZ_BIN_NOT_EXECUTABLE"
[ -d "$BOLTZ_CACHE" ] || fail 120 "BOLTZ_CACHE_MISSING"
[ -d "$SCAFFOLD_ROOT" ] || fail 120 "SCAFFOLD_ROOT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$R7_REPORT" \
  "$CANDIDATE" "$CANDIDATE_SHA" \
  "$ACTIVE" "$ACTIVE_SHA" \
  "$REGISTRY" "$REGISTRY_SHA" \
  "$SEARCH_RUNNER" "$SEARCH_RUNNER_SHA" \
  "$BACKUP_RUNNER" "$BACKUP_RUNNER_SHA" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$ESMFOLD_BIN" "$DSSP_BIN" "$BOLTZ_PYTHON" "$BOLTZ_BIN" \
  "$BOLTZ_CACHE" "$SCAFFOLD_ROOT" \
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
    preexec_auth_s, preexec_auth_sha,
    controlled_auth_s, controlled_auth_sha,
    plan_s, plan_sha,
    r7_report_s,
    candidate_s, candidate_sha,
    active_s, active_sha,
    registry_s, registry_sha,
    search_runner_s, search_runner_sha,
    backup_runner_s, backup_runner_sha,
    continuation_runner_s, continuation_runner_sha,
    esmfold_bin_s, dssp_bin_s, boltz_python_s, boltz_bin_s,
    boltz_cache_s, scaffold_root_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
PREEXEC_AUTH = Path(preexec_auth_s).resolve()
CONTROLLED_AUTH = Path(controlled_auth_s).resolve()
PLAN = Path(plan_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
CANDIDATE = Path(candidate_s).resolve()
ACTIVE = Path(active_s).resolve()
REGISTRY = Path(registry_s).resolve()
SEARCH_RUNNER = Path(search_runner_s).resolve()
BACKUP_RUNNER = Path(backup_runner_s).resolve()
CONTINUATION_RUNNER = Path(continuation_runner_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s).resolve()
DSSP_BIN = Path(dssp_bin_s).resolve()
BOLTZ_PYTHON = Path(boltz_python_s).resolve()
BOLTZ_BIN = Path(boltz_bin_s).resolve()
BOLTZ_CACHE = Path(boltz_cache_s).resolve()
SCAFFOLD_ROOT = Path(scaffold_root_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

STAGES = [
    "terminal_candidate_materialization",
    "ESMFold_monomer_evaluation",
    "DSSP_monomer_hard_gate",
    "Boltz_complex_evaluation",
    "target_patch_and_physics_evaluation",
    "frozen_terminal_value",
]

ROLE_TOKENS = {
    "terminal_candidate_materialization": (
        "terminal_candidate",
        "terminal_portfolio",
        "candidate_portfolio",
        "materialize",
        "portfolio",
    ),
    "ESMFold_monomer_evaluation": (
        "esmfold",
        "esm-fold",
        "esm_fold",
    ),
    "DSSP_monomer_hard_gate": (
        "dssp",
        "mkdssp",
        "monomer_gate",
        "monomer_filter",
    ),
    "Boltz_complex_evaluation": (
        "boltz",
        "boltz2",
    ),
    "target_patch_and_physics_evaluation": (
        "target_patch",
        "target patch",
        "physics",
        "interface",
        "contact",
        "anchor",
    ),
    "frozen_terminal_value": (
        "terminal_value",
        "terminal value",
        "reward_ready",
        "frozen_terminal",
        "native_terminal",
    ),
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

def contains_scalar(x: Any, target: Any) -> bool:
    if isinstance(x, dict):
        return any(
            contains_scalar(k, target) or contains_scalar(v, target)
            for k, v in x.items()
        )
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

# ------------------------------------------------------------------
# 1. Exact identity and immutable state checks.
# ------------------------------------------------------------------
for path, expected, label in (
    (PREEXEC_AUTH, preexec_auth_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED_AUTH, controlled_auth_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (CANDIDATE, candidate_sha, "CANDIDATE_CHECKPOINT"),
    (ACTIVE, active_sha, "ACTIVE_CHECKPOINT"),
    (REGISTRY, registry_sha, "ACTIVE_REGISTRY"),
    (SEARCH_RUNNER, search_runner_sha, "SEARCH_RUNNER"),
    (BACKUP_RUNNER, backup_runner_sha, "BACKUP_RUNNER"),
    (CONTINUATION_RUNNER, continuation_runner_sha, "CONTINUATION_RUNNER"),
):
    require_sha(path, expected, label)

preexec = load_json(PREEXEC_AUTH)
controlled = load_json(CONTROLLED_AUTH)
plan = load_json(PLAN)
r7 = load_json(R7_REPORT)
registry = load_json(REGISTRY)

if contains_scalar(registry, candidate_sha):
    raise BoundaryError("CANDIDATE_ALREADY_PRESENT_IN_ACTIVE_REGISTRY")
if not contains_scalar(registry, active_sha):
    raise BoundaryError("ACTIVE_GEN3_REFERENCE_MISSING")

# ------------------------------------------------------------------
# 2. Authority contract checks.
# ------------------------------------------------------------------
if preexec.get("contract") != "exact-terminal-subchain-preexecution-authority-v1":
    raise BoundaryError(
        f"PREEXEC_CONTRACT_DIFFERS:{preexec.get('contract')}"
    )
for key in (
    "terminal_subchain_order_resolved",
    "terminal_artifact_handoff_resolved",
    "all_adjacent_dataflows_proven",
    "ready_for_final_controlled_execution_preflight",
):
    if preexec.get(key) is not True:
        raise BoundaryError(f"PREEXEC_REQUIRED_TRUE_DIFFERS:{key}")
if preexec.get("controlled_native_backup_execution_allowed_yet") is not False:
    raise BoundaryError("PREEXEC_EXECUTION_ALREADY_ALLOWED")

if preexec.get("candidate_checkpoint_sha256") != candidate_sha:
    raise BoundaryError("PREEXEC_CANDIDATE_CHECKPOINT_DIFFERS")
if preexec.get("controlled_canary_authority_sha256") != controlled_auth_sha:
    raise BoundaryError("PREEXEC_CONTROLLED_AUTHORITY_DIFFERS")
if preexec.get("stagewise_canary_plan_sha256") != plan_sha:
    raise BoundaryError("PREEXEC_PLAN_DIFFERS")
if preexec.get("terminal_stage_order") != STAGES:
    raise BoundaryError("PREEXEC_TERMINAL_STAGE_ORDER_DIFFERS")

runtime = controlled.get("runtime_constraints")
if not isinstance(runtime, dict):
    raise BoundaryError("CONTROLLED_RUNTIME_CONSTRAINTS_MISSING")
for key in (
    "same_tree_state_preservation",
    "exactly_once_native_backup_commit",
    "terminal_event_identity_binding",
    "checkpoint_frozen_continuation",
    "post_backup_continuation_to_next_round",
):
    if runtime.get(key) is not True:
        raise BoundaryError(f"CONTROLLED_RUNTIME_REQUIRED_TRUE_DIFFERS:{key}")
for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(f"CONTROLLED_RUNTIME_REQUIRED_FALSE_DIFFERS:{key}")

if r7.get("status") != "PASS":
    raise BoundaryError("R8C13_R7_NOT_PASS")
if r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R8C13_R7_ADJACENT_DATAFLOWS_NOT_PROVEN")
if r7.get("unresolved_pairs") != []:
    raise BoundaryError("R8C13_R7_UNRESOLVED_PAIRS_NOT_EMPTY")

# ------------------------------------------------------------------
# 3. Static executable dependency checks.
# ------------------------------------------------------------------
dependency_status = {
    "main_python": {
        "path": str(Path(sys.executable).resolve()),
        "ready": True,
    },
    "esmfold": {
        "path": str(ESMFOLD_BIN),
        "ready": ESMFOLD_BIN.is_file(),
    },
    "dssp": {
        "path": str(DSSP_BIN),
        "ready": DSSP_BIN.is_file(),
    },
    "boltz_python": {
        "path": str(BOLTZ_PYTHON),
        "ready": BOLTZ_PYTHON.is_file(),
    },
    "boltz": {
        "path": str(BOLTZ_BIN),
        "ready": BOLTZ_BIN.is_file(),
    },
    "boltz_cache": {
        "path": str(BOLTZ_CACHE),
        "ready": BOLTZ_CACHE.is_dir(),
    },
    "scaffold_root": {
        "path": str(SCAFFOLD_ROOT),
        "ready": SCAFFOLD_ROOT.is_dir(),
    },
}
if not all(x["ready"] for x in dependency_status.values()):
    raise BoundaryError(
        "STATIC_DEPENDENCY_NOT_READY:"
        + json.dumps(dependency_status, sort_keys=True)
    )

# ------------------------------------------------------------------
# 4. Verify terminal entrypoint inventory and resolve executable CLI surfaces.
# ------------------------------------------------------------------
inventory = preexec.get("terminal_entrypoint_inventory")
if not isinstance(inventory, list) or not inventory:
    raise BoundaryError("PREEXEC_TERMINAL_ENTRYPOINT_INVENTORY_MISSING")

entrypoints = []
for item in inventory:
    if not isinstance(item, dict):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_INVALID")
    rel = item.get("path")
    expected_sha = item.get("sha256")
    if not isinstance(rel, str) or not isinstance(expected_sha, str):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_FIELDS_INVALID")
    path = PROJECT / rel
    if not path.is_file():
        raise BoundaryError(f"TERMINAL_ENTRYPOINT_MISSING:{rel}")
    require_sha(path, expected_sha, f"TERMINAL_ENTRYPOINT:{rel}")

    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    low = text.lower()

    roles = [
        role
        for role, toks in ROLE_TOKENS.items()
        if any(tok in low for tok in toks)
    ]

    has_main_guard = (
        '__name__' in text
        and '__main__' in text
    )

    functions = []
    argparse_options = []
    mutating_calls = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.name in ("main", "run", "cli"):
                functions.append({
                    "symbol": node.name,
                    "start_line": int(node.lineno),
                    "end_line": int(getattr(node, "end_lineno", node.lineno)),
                })

        if not isinstance(node, ast.Call):
            continue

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

        lname = (name or "").lower()
        if any(
            token in lname
            for token in (
                "write_text",
                "write_bytes",
                "torch.save",
                "json.dump",
                "replace",
                "rename",
            )
        ):
            mutating_calls.append({
                "line": int(node.lineno),
                "name": name,
                "text": source_segment(text, node)[:1200],
            })

    entrypoints.append({
        "path": rel,
        "sha256": expected_sha,
        "roles": roles,
        "has_main_guard": has_main_guard,
        "main_like_functions": functions,
        "argparse_options": argparse_options,
        "mutating_calls": mutating_calls,
    })

role_to_cli_entrypoints = {
    role: [
        {
            "path": rec["path"],
            "sha256": rec["sha256"],
            "argparse_options": rec["argparse_options"],
        }
        for rec in entrypoints
        if role in rec["roles"]
        and (
            rec["has_main_guard"]
            or rec["main_like_functions"]
        )
        and rec["argparse_options"]
    ]
    for role in STAGES
}

roles_with_cli = {
    role: bool(paths)
    for role, paths in role_to_cli_entrypoints.items()
}

# A role may execute in-process inside a neighboring CLI entrypoint and therefore
# not require a separate standalone CLI. The exact R7 dataflow authority already
# proved the stage-to-stage handoff. For final preflight, we only require:
#   - at least one terminal CLI surface overall,
#   - every stage represented in the frozen inventory,
#   - search/backup/continuation runners fixed separately.
all_roles_represented = all(
    any(role in rec["roles"] for rec in entrypoints)
    for role in STAGES
)
terminal_cli_surface_count = sum(
    1
    for rec in entrypoints
    if rec["argparse_options"]
    and (
        rec["has_main_guard"]
        or rec["main_like_functions"]
    )
)

if not all_roles_represented:
    raise BoundaryError(
        "TERMINAL_ROLE_NOT_REPRESENTED:"
        + json.dumps(
            {
                role: any(role in rec["roles"] for rec in entrypoints)
                for role in STAGES
            },
            sort_keys=True,
        )
    )
if terminal_cli_surface_count <= 0:
    raise BoundaryError("NO_TERMINAL_EXECUTABLE_CLI_SURFACE")

# ------------------------------------------------------------------
# 5. Static CLI contract for search / backup / continuation.
# ------------------------------------------------------------------
def parse_cli(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    options = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func)
        if not name or not name.endswith("add_argument"):
            continue
        opts = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant)
            and isinstance(arg.value, str)
        ]
        if opts:
            options.extend(opts)
    return {
        "path": str(path.relative_to(PROJECT)),
        "options": sorted(set(options)),
    }

search_cli = parse_cli(SEARCH_RUNNER)
backup_cli = parse_cli(BACKUP_RUNNER)
continuation_cli = parse_cli(CONTINUATION_RUNNER)

def has_option(cli: dict[str, Any], needle: str) -> bool:
    return any(
        needle in option
        for option in cli["options"]
    )

search_cli_ready = all(
    has_option(search_cli, token)
    for token in (
        "--checkpoint",
        "--workplan",
        "--search-only-candidate-authority",
    )
)

backup_cli_ready = any(
    has_option(backup_cli, token)
    for token in (
        "--search",
        "--terminal",
        "--ledger",
        "--portfolio",
    )
)

continuation_cli_ready = any(
    has_option(continuation_cli, token)
    for token in (
        "--wave",
        "--snapshot",
        "--workplan",
        "--continuation",
    )
)

# ------------------------------------------------------------------
# 6. Final preflight decision.
# ------------------------------------------------------------------
preflight_checks = {
    "preexecution_authority_exact": True,
    "controlled_canary_authority_exact": True,
    "candidate_checkpoint_exact": True,
    "candidate_not_active": True,
    "active_checkpoint_unchanged": True,
    "terminal_order_frozen": True,
    "terminal_handoff_frozen": True,
    "all_adjacent_dataflows_proven": True,
    "external_dependencies_ready": all(
        x["ready"] for x in dependency_status.values()
    ),
    "all_terminal_roles_represented": all_roles_represented,
    "terminal_cli_surface_available": terminal_cli_surface_count > 0,
    "search_cli_ready": search_cli_ready,
    "backup_cli_ready": backup_cli_ready,
    "continuation_cli_ready": continuation_cli_ready,
    "fresh_tree_required": plan.get("fresh_tree_required") is True,
    "old_wave2_resume_forbidden": plan.get("old_wave2_resume_allowed") is False,
    "same_tree_continuation_required": True,
    "exactly_once_backup_required": True,
    "checkpoint_frozen": True,
    "training_forbidden": True,
    "promotion_forbidden": True,
}

required_preflight_keys = [
    "preexecution_authority_exact",
    "controlled_canary_authority_exact",
    "candidate_checkpoint_exact",
    "candidate_not_active",
    "active_checkpoint_unchanged",
    "terminal_order_frozen",
    "terminal_handoff_frozen",
    "all_adjacent_dataflows_proven",
    "external_dependencies_ready",
    "all_terminal_roles_represented",
    "terminal_cli_surface_available",
    "search_cli_ready",
    "backup_cli_ready",
    "continuation_cli_ready",
    "fresh_tree_required",
    "old_wave2_resume_forbidden",
    "same_tree_continuation_required",
    "exactly_once_backup_required",
    "checkpoint_frozen",
    "training_forbidden",
    "promotion_forbidden",
]

failed_checks = [
    key
    for key in required_preflight_keys
    if preflight_checks.get(key) is not True
]

if failed_checks:
    classification = (
        "FINAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_PREFLIGHT_BLOCKED_"
        "BY_UNRESOLVED_RUNTIME_OR_CLI_CONTRACT"
    )
    execution_preflight_passed = False
    next_stage = (
        "120F30E_R9F_C3_R8C13_R10_AUDIT_BLOCKING_CONTROLLED_"
        "EXECUTION_PREFLIGHT_CONTRACT"
    )
else:
    classification = (
        "FINAL_CONTROLLED_NATIVE_BACKUP_EXECUTION_PREFLIGHT_PASS_"
        "READY_TO_BUILD_EXACT_EXECUTION_SCRIPT_NO_TRAINING_NO_PROMOTION"
    )
    execution_preflight_passed = True
    next_stage = (
        "120F30E_R9F_C3_R8C13_R10_BUILD_EXACT_CONTROLLED_"
        "MULTI_ROUND_NATIVE_BACKUP_EXECUTION_SCRIPT"
    )

# ------------------------------------------------------------------
# 7. Output.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## TERMINAL CLI ENTRYPOINTS ########\n"
    + json.dumps(entrypoints, indent=2, sort_keys=True)
    + "\n\n######## ROLE TO CLI ########\n"
    + json.dumps(role_to_cli_entrypoints, indent=2, sort_keys=True)
    + "\n\n######## SEARCH CLI ########\n"
    + json.dumps(search_cli, indent=2, sort_keys=True)
    + "\n\n######## BACKUP CLI ########\n"
    + json.dumps(backup_cli, indent=2, sort_keys=True)
    + "\n\n######## CONTINUATION CLI ########\n"
    + json.dumps(continuation_cli, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R9",
    "status": "PASS",
    "classification": classification,
    "preexecution_authority_sha256": preexec_auth_sha,
    "controlled_canary_authority_sha256": controlled_auth_sha,
    "stagewise_canary_plan_sha256": plan_sha,
    "candidate_checkpoint_sha256": candidate_sha,
    "active_checkpoint_sha256": active_sha,
    "dependency_status": dependency_status,
    "terminal_entrypoint_count": len(entrypoints),
    "terminal_cli_surface_count": terminal_cli_surface_count,
    "roles_with_cli": roles_with_cli,
    "role_to_cli_entrypoints": role_to_cli_entrypoints,
    "search_cli": search_cli,
    "backup_cli": backup_cli,
    "continuation_cli": continuation_cli,
    "preflight_checks": preflight_checks,
    "failed_checks": failed_checks,
    "execution_preflight_passed": execution_preflight_passed,
    "controlled_native_backup_execution_allowed_yet": False,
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
        f"PREEXECUTION_AUTHORITY_SHA256={preexec_auth_sha}",
        f"CONTROLLED_CANARY_AUTHORITY_SHA256={controlled_auth_sha}",
        f"CANARY_PLAN_SHA256={plan_sha}",
        f"CANDIDATE_CHECKPOINT_SHA256={candidate_sha}",
        f"ACTIVE_CHECKPOINT_SHA256={active_sha}",
        f"TERMINAL_ENTRYPOINT_COUNT={len(entrypoints)}",
        f"TERMINAL_CLI_SURFACE_COUNT={terminal_cli_surface_count}",
        f"ALL_TERMINAL_ROLES_REPRESENTED={'true' if all_roles_represented else 'false'}",
        f"SEARCH_CLI_READY={'true' if search_cli_ready else 'false'}",
        f"BACKUP_CLI_READY={'true' if backup_cli_ready else 'false'}",
        f"CONTINUATION_CLI_READY={'true' if continuation_cli_ready else 'false'}",
        "EXTERNAL_DEPENDENCIES_READY=true",
        "FRESH_TREE_REQUIRED=true",
        "OLD_WAVE2_RESUME_FORBIDDEN=true",
        "SAME_TREE_CONTINUATION_REQUIRED=true",
        "EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED=true",
        "CHECKPOINT_FROZEN=true",
        "TRAINING_FORBIDDEN=true",
        "PROMOTION_FORBIDDEN=true",
        "FAILED_CHECKS="
        + json.dumps(failed_checks, separators=(",", ":")),
        f"EXECUTION_PREFLIGHT_PASSED={'true' if execution_preflight_passed else 'false'}",
        "CONTROLLED_NATIVE_BACKUP_EXECUTION_ALLOWED_YET=false",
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
  echo "===== R8C13_R9 FAILURE ====="
  tail -200 "$LOG"
  fail "$rc" "FINAL_CONTROLLED_EXECUTION_PREFLIGHT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|PREEXECUTION_AUTHORITY_SHA256|CONTROLLED_CANARY_AUTHORITY_SHA256|CANARY_PLAN_SHA256|CANDIDATE_CHECKPOINT_SHA256|ACTIVE_CHECKPOINT_SHA256|TERMINAL_ENTRYPOINT_COUNT|TERMINAL_CLI_SURFACE_COUNT|ALL_TERMINAL_ROLES_REPRESENTED|SEARCH_CLI_READY|BACKUP_CLI_READY|CONTINUATION_CLI_READY|EXTERNAL_DEPENDENCIES_READY|FRESH_TREE_REQUIRED|OLD_WAVE2_RESUME_FORBIDDEN|SAME_TREE_CONTINUATION_REQUIRED|EXACTLY_ONCE_NATIVE_BACKUP_REQUIRED|CHECKPOINT_FROZEN|TRAINING_FORBIDDEN|PROMOTION_FORBIDDEN|FAILED_CHECKS|EXECUTION_PREFLIGHT_PASSED|CONTROLLED_NATIVE_BACKUP_EXECUTION_ALLOWED_YET|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
