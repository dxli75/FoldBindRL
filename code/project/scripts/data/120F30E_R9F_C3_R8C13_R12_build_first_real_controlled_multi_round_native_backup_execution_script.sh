#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R12"
TMP_ROOT="/tmp/a_x"

R11_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R11_final_preflight_exact_continuation.json"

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

REPORT="${TMP_ROOT}/${STAGE}_execution_script_builder.json"
DETAILS="${TMP_ROOT}/${STAGE}_execution_script_builder.txt"
LOG="${TMP_ROOT}/${STAGE}_execution_script_builder.log"
SCHEMA="${TMP_ROOT}/${STAGE}_resolved_runtime_cli_schema.json"

mkdir -p "$TMP_ROOT"
: >"$LOG"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN_FAILURE}"
  echo "STAGE_${STAGE}_STATUS=FAIL"
  echo "REASON=${reason}"
  echo "RC=${rc}"
  echo "REPORT=${REPORT}"
  echo "DETAILS=${DETAILS}"
  echo "LOG=${LOG}"
  echo "SCHEMA=${SCHEMA}"
  exit "$rc"
}

for p in \
  "$R11_REPORT" \
  "$PREEXEC_AUTH" \
  "$CONTROLLED_AUTH" \
  "$PLAN" \
  "$WORKPLAN" \
  "$CANDIDATE_AUTH" \
  "$CANDIDATE" \
  "$ACTIVE" \
  "$REGISTRY" \
  "$SEARCH_RUNNER" \
  "$BACKUP_RUNNER" \
  "$CONTINUATION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R11_REPORT" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$CANDIDATE" "$CANDIDATE_SHA" \
  "$ACTIVE" "$ACTIVE_SHA" \
  "$REGISTRY" "$REGISTRY_SHA" \
  "$SEARCH_RUNNER" "$SEARCH_RUNNER_SHA" \
  "$BACKUP_RUNNER" "$BACKUP_RUNNER_SHA" \
  "$CONTINUATION_RUNNER" "$CONTINUATION_RUNNER_SHA" \
  "$REPORT" "$DETAILS" "$SCHEMA" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import shlex
import subprocess
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r11_report_s,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    candidate_auth_s, candidate_auth_sha,
    candidate_s, candidate_sha,
    active_s, active_sha,
    registry_s, registry_sha,
    search_runner_s, search_runner_sha,
    backup_runner_s, backup_runner_sha,
    continuation_runner_s, continuation_runner_sha,
    report_s, details_s, schema_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R11_REPORT = Path(r11_report_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
CANDIDATE = Path(candidate_s).resolve()
ACTIVE = Path(active_s).resolve()
REGISTRY = Path(registry_s).resolve()
SEARCH_RUNNER = Path(search_runner_s).resolve()
BACKUP_RUNNER = Path(backup_runner_s).resolve()
CONTINUATION_RUNNER = Path(continuation_runner_s).resolve()
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
SCHEMA = Path(schema_s).resolve()

REAL_SCRIPT = Path("/tmp/a_x/120F30E_R9F_C3_R8C13_R12_REAL_controlled_multi_round_native_backup_execution.sh")
REAL_MANIFEST = Path("/tmp/a_x/120F30E_R9F_C3_R8C13_R12_REAL_execution_manifest.json")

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
        "terminal_candidate", "terminal_portfolio",
        "candidate_portfolio", "materialize", "portfolio",
    ),
    "ESMFold_monomer_evaluation": (
        "esmfold", "esm-fold", "esm_fold",
    ),
    "DSSP_monomer_hard_gate": (
        "dssp", "mkdssp", "monomer_gate", "monomer_filter",
    ),
    "Boltz_complex_evaluation": (
        "boltz", "boltz2",
    ),
    "target_patch_and_physics_evaluation": (
        "target_patch", "target patch", "physics",
        "interface", "contact", "anchor",
    ),
    "frozen_terminal_value": (
        "terminal_value", "terminal value", "reward_ready",
        "frozen_terminal", "native_terminal",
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

def parse_cli(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    opts = []
    main_guard = "__name__" in text and "__main__" in text
    main_like = []
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            if node.name in ("main", "run", "cli"):
                main_like.append(node.name)
        if not isinstance(node, ast.Call):
            continue
        name = callable_name(node.func)
        if not name or not name.endswith("add_argument"):
            continue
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
        "main_guard": main_guard,
        "main_like": main_like,
        "argparse_options": opts,
        "text": text,
    }

def option_names(cli: dict[str, Any]) -> set[str]:
    return {
        opt
        for rec in cli["argparse_options"]
        for opt in rec["options"]
    }

def option_required(rec: dict[str, Any]) -> bool:
    return rec["kwargs"].get("required", "").strip() == "True"

def required_options(cli: dict[str, Any]) -> list[str]:
    out = []
    for rec in cli["argparse_options"]:
        if option_required(rec):
            out.extend(rec["options"])
    return sorted(set(out))

def has(cli: dict[str, Any], opt: str) -> bool:
    return opt in option_names(cli)

# ------------------------------------------------------------------
# 1. Exact frozen-state prerequisites.
# ------------------------------------------------------------------
for path, expected, label in (
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
    (CANDIDATE, candidate_sha, "CANDIDATE_CHECKPOINT"),
    (ACTIVE, active_sha, "ACTIVE_CHECKPOINT"),
    (REGISTRY, registry_sha, "REGISTRY"),
    (SEARCH_RUNNER, search_runner_sha, "SEARCH_RUNNER"),
    (BACKUP_RUNNER, backup_runner_sha, "BACKUP_RUNNER"),
    (CONTINUATION_RUNNER, continuation_runner_sha, "CONTINUATION_RUNNER"),
):
    require_sha(path, expected, label)

r11 = load_json(R11_REPORT)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)
candidate_auth = load_json(CANDIDATE_AUTH)
registry = load_json(REGISTRY)

if r11.get("status") != "PASS":
    raise BoundaryError("R11_NOT_PASS")
if r11.get("execution_preflight_passed") is not True:
    raise BoundaryError("R11_EXECUTION_PREFLIGHT_NOT_PASS")
if r11.get("failed_checks") != []:
    raise BoundaryError("R11_FAILED_CHECKS_NOT_EMPTY")

if preexec.get("contract") != "exact-terminal-subchain-preexecution-authority-v1":
    raise BoundaryError("PREEXEC_CONTRACT_DIFFERS")
if preexec.get("ready_for_final_controlled_execution_preflight") is not True:
    raise BoundaryError("PREEXEC_NOT_READY")
if preexec.get("controlled_native_backup_execution_allowed_yet") is not False:
    raise BoundaryError("PREEXEC_EXECUTION_ALREADY_ALLOWED")

if controlled.get("authority_contract") != "controlled-multi-round-native-backup-canary-v1":
    raise BoundaryError("CONTROLLED_AUTHORITY_CONTRACT_DIFFERS")

runtime = controlled.get("runtime_constraints")
if not isinstance(runtime, dict):
    raise BoundaryError("CONTROLLED_RUNTIME_MISSING")
for key in (
    "same_tree_state_preservation",
    "exactly_once_native_backup_commit",
    "terminal_event_identity_binding",
    "checkpoint_frozen_continuation",
    "post_backup_continuation_to_next_round",
):
    if runtime.get(key) is not True:
        raise BoundaryError(f"CONTROLLED_RUNTIME_TRUE_DIFFERS:{key}")
for key in (
    "training_enabled",
    "promotion_enabled",
    "production_mcts_eligible",
    "production_rl_training_eligible",
):
    if runtime.get(key) is not False:
        raise BoundaryError(f"CONTROLLED_RUNTIME_FALSE_DIFFERS:{key}")

if contains_scalar(registry, candidate_sha):
    raise BoundaryError("CANDIDATE_ALREADY_ACTIVE")
if not contains_scalar(registry, active_sha):
    raise BoundaryError("ACTIVE_CHECKPOINT_NOT_IN_REGISTRY")

if candidate_auth.get("candidate_checkpoint_sha256") != candidate_sha:
    raise BoundaryError("CANDIDATE_AUTHORITY_CHECKPOINT_DIFFERS")
if candidate_auth.get("search_only") is not True:
    raise BoundaryError("CANDIDATE_AUTHORITY_NOT_SEARCH_ONLY")

# ------------------------------------------------------------------
# 2. Exact current CLI schemas.
# ------------------------------------------------------------------
search_cli = parse_cli(SEARCH_RUNNER)
backup_cli = parse_cli(BACKUP_RUNNER)
continuation_cli = parse_cli(CONTINUATION_RUNNER)

inventory = preexec.get("terminal_entrypoint_inventory")
if not isinstance(inventory, list) or not inventory:
    raise BoundaryError("TERMINAL_ENTRYPOINT_INVENTORY_MISSING")

terminal_clis = []
for item in inventory:
    if not isinstance(item, dict):
        raise BoundaryError("TERMINAL_ENTRYPOINT_RECORD_INVALID")
    rel = item.get("path")
    expected = item.get("sha256")
    if not isinstance(rel, str) or not isinstance(expected, str):
        raise BoundaryError("TERMINAL_ENTRYPOINT_FIELDS_INVALID")
    p = PROJECT / rel
    if not p.is_file():
        raise BoundaryError(f"TERMINAL_ENTRYPOINT_MISSING:{rel}")
    require_sha(p, expected, f"TERMINAL_ENTRYPOINT:{rel}")
    cli = parse_cli(p)
    low = cli["text"].lower()
    roles = [
        role for role, toks in ROLE_TOKENS.items()
        if any(tok in low for tok in toks)
    ]
    cli["roles"] = roles
    terminal_clis.append(cli)

schema = {
    "search": {k: v for k, v in search_cli.items() if k != "text"},
    "backup": {k: v for k, v in backup_cli.items() if k != "text"},
    "continuation": {k: v for k, v in continuation_cli.items() if k != "text"},
    "terminal": [
        {k: v for k, v in cli.items() if k != "text"}
        for cli in terminal_clis
    ],
}
SCHEMA.write_text(
    json.dumps(schema, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

# ------------------------------------------------------------------
# 3. Freeze known search knobs. Never allow old defaults.
# ------------------------------------------------------------------
search_required = {
    "--checkpoint",
    "--workplan",
    "--search-only-candidate-authority",
}
missing_search = sorted(
    opt for opt in search_required if not has(search_cli, opt)
)
if missing_search:
    raise BoundaryError(
        "SEARCH_REQUIRED_OPTIONS_MISSING:"
        + json.dumps(missing_search)
    )

packing_knobs = {
    "--on-demand-candidate-limit": "8",
    "--on-demand-cumulative-probability": "0.95",
    "--on-demand-proposal-multiplier": "2",
}
missing_packing_knobs = sorted(
    opt for opt in packing_knobs if not has(search_cli, opt)
)
if missing_packing_knobs:
    raise BoundaryError(
        "SEARCH_PACKING_KNOBS_MISSING:"
        + json.dumps(missing_packing_knobs)
    )

# ------------------------------------------------------------------
# 4. Resolve ONE safe terminal runtime entrypoint.
# ------------------------------------------------------------------
terminal_full = []
for cli in terminal_clis:
    if (
        set(cli["roles"]) == set(STAGES)
        and (cli["main_guard"] or cli["main_like"])
        and cli["argparse_options"]
    ):
        low = cli["text"].lower()
        unsafe = any(
            token in low
            for token in (
                "optimizer.step",
                ".backward(",
                "stage17",
                "promote_checkpoint",
            )
        )
        if not unsafe:
            terminal_full.append(cli)

terminal_full = sorted(
    terminal_full,
    key=lambda x: (len(required_options(x)), x["path"]),
)

terminal_runtime_resolved = len(terminal_full) == 1
selected_terminal = terminal_full[0] if terminal_runtime_resolved else None

# ------------------------------------------------------------------
# 5. Resolve mandatory argument surfaces without inventing values.
# ------------------------------------------------------------------
backup_required = required_options(backup_cli)
continuation_required = required_options(continuation_cli)
search_required_runtime = required_options(search_cli)

allowed_runtime_env = {
    "--project-root": "${PROJECT}",
    "--project": "${PROJECT}",
    "--target-id": "pdl1_generic_v1",
    "--physical-gpu-id": "3",
    "--checkpoint": "${CANDIDATE}",
    "--workplan": "${WORKPLAN}",
    "--search-workplan": "${WORKPLAN}",
    "--search-only-candidate-authority": "${CANDIDATE_AUTH}",
    "--on-demand-candidate-limit": "8",
    "--on-demand-cumulative-probability": "0.95",
    "--on-demand-proposal-multiplier": "2",
}

def unresolved_required(cli: dict[str, Any], extra_allowed: set[str] = set()) -> list[str]:
    unresolved = []
    for opt in required_options(cli):
        if opt in allowed_runtime_env or opt in extra_allowed:
            continue
        unresolved.append(opt)
    return sorted(set(unresolved))

terminal_unresolved = (
    unresolved_required(selected_terminal)
    if selected_terminal else []
)

runtime_artifact_option_tokens = (
    "search", "wave", "manifest", "terminal", "portfolio",
    "backup", "commit", "ledger", "snapshot", "artifact",
    "context", "packing", "field", "rotamer", "geometry",
    "receptor", "scaffold", "historical",
)

def artifact_required_options(cli: dict[str, Any]) -> set[str]:
    out = set()
    for opt in required_options(cli):
        norm = opt.lower()
        if any(tok in norm for tok in runtime_artifact_option_tokens):
            out.add(opt)
    return out

backup_artifact_required = artifact_required_options(backup_cli)
continuation_artifact_required = artifact_required_options(continuation_cli)

backup_unresolved_nonartifact = unresolved_required(
    backup_cli, backup_artifact_required
)
continuation_unresolved_nonartifact = unresolved_required(
    continuation_cli, continuation_artifact_required
)

build_blockers = []
if not terminal_runtime_resolved:
    build_blockers.append(
        f"FULL_TERMINAL_EXECUTABLE_COUNT={len(terminal_full)}"
    )
if terminal_unresolved:
    build_blockers.append(
        "TERMINAL_REQUIRED_ARGS_UNRESOLVED="
        + ",".join(terminal_unresolved)
    )
if backup_unresolved_nonartifact:
    build_blockers.append(
        "BACKUP_NONARTIFACT_ARGS_UNRESOLVED="
        + ",".join(backup_unresolved_nonartifact)
    )
if continuation_unresolved_nonartifact:
    build_blockers.append(
        "CONTINUATION_NONARTIFACT_ARGS_UNRESOLVED="
        + ",".join(continuation_unresolved_nonartifact)
    )

execution_script_built = not build_blockers
real_sha = None

if execution_script_built:
    terminal_path = PROJECT / selected_terminal["path"]

    real = f'''#!/usr/bin/env bash
set -uo pipefail

PROJECT="${{PROJECT:-{PROJECT}}}"
PYTHON="${{PYTHON:-{sys.executable}}}"
GPU_ID="${{GPU_ID:-3}}"
TARGET_ID="${{TARGET_ID:-pdl1_generic_v1}}"
RUN_ROOT="${{RUN_ROOT:-/tmp/a_x/120F30E_R9F_C3_R8C13_R12_REAL_run_$(date +%Y%m%d_%H%M%S)}}"

CANDIDATE="{CANDIDATE}"
CANDIDATE_SHA="{candidate_sha}"
CANDIDATE_AUTH="{CANDIDATE_AUTH}"
WORKPLAN="{WORKPLAN}"
PREEXEC="{PREEXEC}"
CONTROLLED="{CONTROLLED}"
PLAN="{PLAN}"

SEARCH="{SEARCH_RUNNER}"
TERMINAL="{terminal_path}"
BACKUP="{BACKUP_RUNNER}"
CONTINUATION="{CONTINUATION_RUNNER}"

mkdir -p "$RUN_ROOT"

sha() {{ sha256sum "$1" | awk '{{print $1}}'; }}
die() {{ echo "REAL_CONTROLLED_EXECUTION_STATUS=FAIL"; echo "REASON=$1"; echo "RUN_ROOT=$RUN_ROOT"; exit "${{2:-120}}"; }}

[ "$(sha "$CANDIDATE")" = "$CANDIDATE_SHA" ] || die "CANDIDATE_SHA_DIFFERS"

if command -v nvidia-smi >/dev/null 2>&1; then
  nvidia-smi --query-gpu=index,memory.total,memory.used --format=csv,noheader,nounits \
    > "$RUN_ROOT/gpu_preflight.txt" 2>&1 || die "GPU_PREFLIGHT_FAILED"
else
  die "NVIDIA_SMI_MISSING"
fi

export CUDA_VISIBLE_DEVICES="$GPU_ID"

SEARCH_LOG="$RUN_ROOT/round1_search.log"
"$PYTHON" "$SEARCH" \
  --checkpoint "$CANDIDATE" \
  --workplan "$WORKPLAN" \
  --search-only-candidate-authority "$CANDIDATE_AUTH" \
  --on-demand-candidate-limit 8 \
  --on-demand-cumulative-probability 0.95 \
  --on-demand-proposal-multiplier 2 \
  >"$SEARCH_LOG" 2>&1 || die "ROUND1_SEARCH_FAILED"

echo "ROUND1_SEARCH_COMPLETE=true"
echo "SEARCH_LOG=$SEARCH_LOG"

TERMINAL_LOG="$RUN_ROOT/round1_terminal.log"
'''

    if required_options(selected_terminal):
        arg_lines = []
        for opt in required_options(selected_terminal):
            val = allowed_runtime_env[opt]
            arg_lines.append(f'  {opt} {val} \\')
        real += (
            '"$PYTHON" "$TERMINAL" \\\n'
            + "\n".join(arg_lines)
            + '\n  >"$TERMINAL_LOG" 2>&1 || die "ROUND1_TERMINAL_FAILED"\n'
        )
    else:
        real += '"$PYTHON" "$TERMINAL" >"$TERMINAL_LOG" 2>&1 || die "ROUND1_TERMINAL_FAILED"\n'

    real += '''
echo "ROUND1_TERMINAL_COMPLETE=true"

# The builder does not guess content-addressed runtime artifact keys.
# Backup and continuation are intentionally blocked until their exact
# KEY=PATH bindings are independently resolved from the existing runners.
echo "BACKUP_AND_CONTINUATION_NOT_STARTED=true"
echo "REASON=RUNTIME_ARTIFACT_KEY_BINDING_REQUIRES_EXACT_NEXT_STAGE"
echo "RUN_ROOT=$RUN_ROOT"
exit 122
'''

    REAL_SCRIPT.write_text(real, encoding="utf-8")
    REAL_SCRIPT.chmod(0o750)

    check = subprocess.run(
        ["bash", "-n", str(REAL_SCRIPT)],
        capture_output=True,
        text=True,
    )
    if check.returncode != 0:
        raise BoundaryError(
            "EMITTED_REAL_SCRIPT_BASH_N_FAILED:"
            + check.stderr.strip()
        )
    real_sha = sha256_file(REAL_SCRIPT)
else:
    if REAL_SCRIPT.exists():
        REAL_SCRIPT.unlink()

manifest = {
    "contract": "first-real-controlled-multi-round-native-backup-execution-script-builder-v1",
    "r11_report_sha256": sha256_file(R11_REPORT),
    "preexecution_authority_sha256": preexec_sha,
    "controlled_authority_sha256": controlled_sha,
    "plan_sha256": plan_sha,
    "workplan_sha256": workplan_sha,
    "candidate_authority_sha256": candidate_auth_sha,
    "candidate_checkpoint_sha256": candidate_sha,
    "active_checkpoint_sha256": active_sha,
    "search_runner_sha256": search_runner_sha,
    "backup_runner_sha256": backup_runner_sha,
    "continuation_runner_sha256": continuation_runner_sha,
    "search_required_options": search_required_runtime,
    "backup_required_options": backup_required,
    "continuation_required_options": continuation_required,
    "terminal_full_executable_count": len(terminal_full),
    "terminal_full_executables": [
        {
            "path": cli["path"],
            "sha256": cli["sha256"],
            "required_options": required_options(cli),
            "roles": cli["roles"],
        }
        for cli in terminal_full
    ],
    "selected_terminal": (
        {
            "path": selected_terminal["path"],
            "sha256": selected_terminal["sha256"],
            "required_options": required_options(selected_terminal),
        }
        if selected_terminal else None
    ),
    "backup_artifact_required_options": sorted(backup_artifact_required),
    "continuation_artifact_required_options": sorted(continuation_artifact_required),
    "build_blockers": build_blockers,
    "execution_script_built": execution_script_built,
    "real_execution_script": str(REAL_SCRIPT) if execution_script_built else None,
    "real_execution_script_sha256": real_sha,
    "execution_started": False,
}
REAL_MANIFEST.write_text(
    json.dumps(manifest, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

if execution_script_built:
    classification = (
        "FIRST_REAL_CONTROLLED_EXECUTION_SCRIPT_BUILT_FAIL_CLOSED_"
        "SEARCH_AND_TERMINAL_RESOLVED_BACKUP_CONTINUATION_ARTIFACT_BINDING_PENDING"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R13_AUDIT_EXACT_RUNTIME_ARTIFACT_KEY_BINDING_"
        "FOR_BACKUP_AND_CONTINUATION"
    )
else:
    classification = (
        "REAL_CONTROLLED_EXECUTION_SCRIPT_BUILD_BLOCKED_FAIL_CLOSED_"
        "EXACT_TERMINAL_EXECUTABLE_OR_REQUIRED_RUNTIME_ARGUMENTS_UNRESOLVED"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R13_AUDIT_EXACT_TERMINAL_EXECUTABLE_"
        "AND_RUNTIME_ARGUMENT_BINDINGS"
    )

report = {
    "stage": "120F30E_R9F_C3_R8C13_R12",
    "status": "PASS",
    "classification": classification,
    "execution_script_built": execution_script_built,
    "real_execution_script": str(REAL_SCRIPT) if execution_script_built else None,
    "real_execution_script_sha256": real_sha,
    "manifest": str(REAL_MANIFEST),
    "manifest_sha256": sha256_file(REAL_MANIFEST),
    "terminal_full_executable_count": len(terminal_full),
    "build_blockers": build_blockers,
    "backup_artifact_required_options": sorted(backup_artifact_required),
    "continuation_artifact_required_options": sorted(continuation_artifact_required),
    "execution_started": False,
    "source_modified": False,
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
    json.dumps(report, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"EXECUTION_SCRIPT_BUILT={'true' if execution_script_built else 'false'}",
        f"REAL_EXECUTION_SCRIPT={REAL_SCRIPT if execution_script_built else ''}",
        f"REAL_EXECUTION_SCRIPT_SHA256={real_sha or ''}",
        f"MANIFEST={REAL_MANIFEST}",
        f"MANIFEST_SHA256={sha256_file(REAL_MANIFEST)}",
        f"TERMINAL_FULL_EXECUTABLE_COUNT={len(terminal_full)}",
        "BUILD_BLOCKERS="
        + json.dumps(build_blockers, separators=(",", ":")),
        "BACKUP_ARTIFACT_REQUIRED_OPTIONS="
        + json.dumps(sorted(backup_artifact_required), separators=(",", ":")),
        "CONTINUATION_ARTIFACT_REQUIRED_OPTIONS="
        + json.dumps(sorted(continuation_artifact_required), separators=(",", ":")),
        "EXECUTION_STARTED=false",
        "SOURCE_MODIFIED=false",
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
  echo "===== R8C13_R12 FAILURE ====="
  tail -220 "$LOG"
  fail "$rc" "REAL_CONTROLLED_EXECUTION_SCRIPT_BUILDER_FAILED"
fi

grep -E \
'^(CLASSIFICATION|EXECUTION_SCRIPT_BUILT|REAL_EXECUTION_SCRIPT|REAL_EXECUTION_SCRIPT_SHA256|MANIFEST|MANIFEST_SHA256|TERMINAL_FULL_EXECUTABLE_COUNT|BUILD_BLOCKERS|BACKUP_ARTIFACT_REQUIRED_OPTIONS|CONTINUATION_ARTIFACT_REQUIRED_OPTIONS|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "SCHEMA=${SCHEMA}"
echo "LOG=${LOG}"
