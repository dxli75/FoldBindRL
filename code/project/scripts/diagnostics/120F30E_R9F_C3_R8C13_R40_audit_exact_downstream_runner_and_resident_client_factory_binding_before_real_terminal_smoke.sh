#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R40"
TMP_ROOT="/tmp/a_x"

R39_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R39_entrypoint_install.json"
R39_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R39_backup_and_implement_minimal_controlled_terminal_only_entrypoint_with_tests.sh"
R39_SCRIPT_SHA="c82a54cfc04b87d16532dbb9fa6200fd8b0a23b5d153b437e5951b8608532981"

ENTRYPOINT_AUTHORITY_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRYPOINT_AUTHORITY="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRYPOINT_AUTHORITY_SHA}.json"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

ENTRYPOINT="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_SHA="80df6ebac758504642c90b6e8e3437b0672c09030b6be6a5b4891e9329cd146d"
ENTRYPOINT_TEST="$PROJECT/tests/unit/run/test_controlled_terminal_only_evaluation.py"
ENTRYPOINT_TEST_SHA="3520bcfbda62635ba78741706c9e2d5cddd4690e0ce05edc720692786e3360d1"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

PRODUCTION_RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"
PRODUCTION_RUNNER_SHA="d5bf79d253bb09bffd3e95af8943979578b9ca1f3f81ae3b898480f036c5f80f"

DOWNSTREAM_SOURCES=(
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
)

SUPPORT_SOURCES=(
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "src/foldbindrl/terminal/production_workplan.py"
  "scripts/data/build_structure_terminal_workplan.py"
)

REPORT="${TMP_ROOT}/${STAGE}_runtime_binding_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_runtime_binding_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_runtime_binding_audit.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_runtime_binding_audit_excerpts.txt"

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
  "$R39_REPORT" "$R39_SCRIPT" "$ENTRYPOINT_AUTHORITY" "$CORRECTED_BINDING" \
  "$ESMFOLD_AUTHORITY" "$ENTRYPOINT" "$ENTRYPOINT_TEST" "$BRIDGE" \
  "$ADAPTER" "$CLIENT" "$WORKER" "$REAL_WORKPLAN" "$PREEXEC" "$MINCFG" \
  "$PRODUCTION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${DOWNSTREAM_SOURCES[@]}" "${SUPPORT_SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDIT_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R39_SCRIPT" | grep -q "^${R39_SCRIPT_SHA}  " \
  || fail 120 "R39_SCRIPT_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_AUTHORITY" | grep -q "^${ENTRYPOINT_AUTHORITY_SHA}  " \
  || fail 120 "ENTRYPOINT_AUTHORITY_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_SHA}  " \
  || fail 120 "ENTRYPOINT_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_TEST" | grep -q "^${ENTRYPOINT_TEST_SHA}  " \
  || fail 120 "ENTRYPOINT_TEST_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "WORKER_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$PRODUCTION_RUNNER" | grep -q "^${PRODUCTION_RUNNER_SHA}  " \
  || fail 120 "PRODUCTION_RUNNER_SHA_DIFFERS"

DOWNSTREAM_JSON="$(
  printf '%s\n' "${DOWNSTREAM_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"
SUPPORT_JSON="$(
  printf '%s\n' "${SUPPORT_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R39_REPORT" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" "$ENTRYPOINT_TEST" "$ENTRYPOINT_TEST_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" \
  "$ADAPTER" "$ADAPTER_SHA" "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$PRODUCTION_RUNNER" "$PRODUCTION_RUNNER_SHA" \
  "$DOWNSTREAM_JSON" "$SUPPORT_JSON" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r39_report_s,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    entrypoint_s, entrypoint_sha, entrypoint_test_s, entrypoint_test_sha,
    bridge_s, bridge_sha,
    adapter_s, adapter_sha, client_s, client_sha, worker_s, worker_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    production_runner_s, production_runner_sha,
    downstream_json, support_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R39 = Path(r39_report_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
ENTRYPOINT_TEST = Path(entrypoint_test_s).resolve()
BRIDGE = Path(bridge_s).resolve()
ADAPTER = Path(adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
DOWNSTREAM_RELS = json.loads(downstream_json)
SUPPORT_RELS = json.loads(support_json)
DOWNSTREAM_PATHS = [PROJECT / rel for rel in DOWNSTREAM_RELS]
SUPPORT_PATHS = [PROJECT / rel for rel in SUPPORT_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

RUNTIME_BINDING_CONTRACT = "controlled-terminal-only-runtime-binding-contract-v1"

ROLE_TOKENS = {
    "pdb_input": (
        "pdb_path",
        "pdb_file",
        "structure_path",
        "monomer_pdb",
        "esmfold_pdb",
        "pdb_root",
        "structure_root",
    ),
    "monomer": (
        "dssp",
        "mkdssp",
        "monomer_gate",
        "secondary_structure",
        "monomer",
    ),
    "boltz": (
        "boltz",
        "complex",
        "interface",
    ),
    "physics": (
        "physics",
        "target_patch",
        "interface_chemistry",
        "anchor",
        "pyrosetta",
    ),
    "terminal_value": (
        "terminal_value",
        "terminal_reward",
        "terminal_evaluation",
        "frozen_terminal",
    ),
    "esmfold": (
        "esmfold",
        "esm-fold",
        "esm_fold",
    ),
}
FORBIDDEN_RUNTIME_TOKENS = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
)
CLIENT_REQUIRED_METHODS = {
    "__init__",
    "start",
    "health",
    "predict_records",
    "close",
    "__enter__",
    "__exit__",
}
ADAPTER_REQUIRED_METHODS = {
    "__init__",
    "start_once",
    "health_or_ready",
    "predict_many_or_request",
    "close_owned_worker",
    "__enter__",
    "__exit__",
}

class AuditError(RuntimeError):
    pass


def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON root not object: {path}")
    return value


def canonical_bytes(value: dict[str, Any]) -> bytes:
    return (
        json.dumps(
            value,
            ensure_ascii=False,
            sort_keys=True,
            separators=(",", ":"),
        )
        + "\n"
    ).encode("utf-8")


def literal_str(node: ast.AST | None) -> str | None:
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        return node.value
    return None


def call_name(node: ast.AST) -> str:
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


def semantic_roles(text: str) -> set[str]:
    low = text.lower()
    return {
        role
        for role, tokens in ROLE_TOKENS.items()
        if any(token in low for token in tokens)
    }


def function_args(
    text: str,
    fn: ast.FunctionDef | ast.AsyncFunctionDef,
) -> list[dict[str, Any]]:
    positional = list(fn.args.posonlyargs) + list(fn.args.args)
    defaults = [None] * (len(positional) - len(fn.args.defaults)) + list(fn.args.defaults)
    result = []
    for arg, default in zip(positional, defaults):
        result.append({
            "name": arg.arg,
            "required": default is None,
            "default": (
                source_segment(text, default)
                if default is not None
                else None
            ),
        })
    for arg, default in zip(fn.args.kwonlyargs, fn.args.kw_defaults):
        result.append({
            "name": arg.arg,
            "required": default is None,
            "default": (
                source_segment(text, default)
                if default is not None
                else None
            ),
        })
    return result


def dataclass_fields(path: Path, class_name: str) -> list[dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    klass = next(
        (
            node
            for node in tree.body
            if isinstance(node, ast.ClassDef) and node.name == class_name
        ),
        None,
    )
    if klass is None:
        return []

    result = []
    for node in klass.body:
        if not isinstance(node, ast.AnnAssign):
            continue
        if not isinstance(node.target, ast.Name):
            continue
        result.append({
            "name": node.target.id,
            "annotation": source_segment(text, node.annotation),
            "default": (
                source_segment(text, node.value)
                if node.value is not None
                else None
            ),
            "required": node.value is None,
        })
    return result


def class_methods(path: Path, class_name: str) -> dict[str, dict[str, Any]]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    klass = next(
        (
            node
            for node in tree.body
            if isinstance(node, ast.ClassDef) and node.name == class_name
        ),
        None,
    )
    if klass is None:
        return {}

    result = {}
    for node in klass.body:
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        body = source_segment(text, node)
        result[node.name] = {
            "line": int(node.lineno),
            "arguments": function_args(text, node),
            "body_roles": sorted(semantic_roles(body)),
            "calls": [
                {
                    "line": int(call.lineno),
                    "name": call_name(call.func),
                    "text": source_segment(text, call)[:1800],
                }
                for call in ast.walk(node)
                if isinstance(call, ast.Call)
            ],
            "body_excerpt": body[:7000],
        }
    return result


def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    functions = []
    for fn in [
        node
        for node in ast.walk(tree)
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]:
        body = source_segment(text, fn)
        roles = semantic_roles(body)
        calls = [
            {
                "line": int(call.lineno),
                "name": call_name(call.func),
                "roles": sorted(
                    semantic_roles(source_segment(text, call))
                ),
                "text": source_segment(text, call)[:2400],
            }
            for call in ast.walk(fn)
            if isinstance(call, ast.Call)
        ]
        functions.append({
            "symbol": fn.name,
            "line": int(fn.lineno),
            "arguments": function_args(text, fn),
            "argument_roles": sorted(
                semantic_roles(
                    " ".join(
                        rec["name"]
                        for rec in function_args(text, fn)
                    )
                )
            ),
            "body_roles": sorted(roles),
            "calls": calls,
            "body_excerpt": body[:9000],
        })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "file_roles": sorted(semantic_roles(text)),
        "functions": functions,
    }


def relevant_tests_for_profile(profile: dict[str, Any]) -> list[dict[str, Any]]:
    root = PROJECT / "tests"
    if not root.exists():
        return []

    function_names = {
        fn["symbol"]
        for fn in profile["functions"]
    }
    source_roles = set(profile["file_roles"])
    stem = Path(profile["path"]).stem

    rows = []
    for test in root.rglob("*.py"):
        text = test.read_text(encoding="utf-8", errors="ignore")
        low = text.lower()
        function_hits = sorted(
            fn
            for fn in function_names
            if fn in text
        )
        role_hits = sorted(
            role
            for role in source_roles
            if role in semantic_roles(text)
        )
        module_hit = stem in text
        score = (
            len(function_hits) * 3
            + len(role_hits) * 2
            + (3 if module_hit else 0)
        )
        if score >= 3:
            rows.append({
                "path": str(test.relative_to(PROJECT)),
                "sha256": sha(test),
                "score": score,
                "module_hit": module_hit,
                "function_hits": function_hits[:20],
                "role_hits": role_hits,
                "assertion_count": sum(
                    1
                    for line in text.splitlines()
                    if line.strip().startswith("assert ")
                    or "pytest.raises" in line
                ),
            })

    rows.sort(key=lambda rec: (-rec["score"], rec["path"]))
    return rows[:30]


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r39 = load_json(R39)
entry_auth = load_json(ENTRY_AUTH)
corrected = load_json(CORRECTED)
esmfold_auth = load_json(ESMFOLD_AUTH)
preexec = load_json(PREEXEC)
mincfg = load_json(MINCFG)
workplan = load_json(WORKPLAN)

if r39.get("status") != "PASS":
    raise AuditError("R39_NOT_PASS")
for key in (
    "dedicated_r39_tests_pass",
    "real_workplan_nonexecuting_probe_pass",
    "entrypoint_created",
    "entrypoint_contract_probe_only",
):
    if r39.get(key) is not True:
        raise AuditError(f"R39_REQUIRED_PROOF_FALSE:{key}")
for key in (
    "production_downstream_runner_bound",
    "resident_client_factory_bound",
    "production_execution_allowed",
):
    if r39.get(key) is not False:
        raise AuditError(f"R39_EXPECTED_FALSE:{key}")

for path, expected, label in (
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTHORITY"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (ENTRYPOINT_TEST, entrypoint_test_sha, "ENTRYPOINT_TEST"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (ADAPTER, adapter_sha, "ADAPTER"),
    (CLIENT, client_sha, "CLIENT"),
    (WORKER, worker_sha, "WORKER"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (PRODUCTION_RUNNER, production_runner_sha, "PRODUCTION_RUNNER"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if entry_auth.get("contract") != "controlled-terminal-only-entrypoint-contract-v1":
    raise AuditError("ENTRY_AUTHORITY_CONTRACT_DIFFERS")
if entry_auth.get("production_execution_allowed_yet") is not False:
    raise AuditError("ENTRY_AUTHORITY_ALREADY_EXECUTING")
if corrected.get("contract") != "terminal-esmfold-resident-binding-authority-v2":
    raise AuditError("CORRECTED_BINDING_CONTRACT_DIFFERS")
if corrected.get("execution_allowed_yet") is not False:
    raise AuditError("CORRECTED_BINDING_ALREADY_EXECUTING")
if esmfold_auth.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise AuditError("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise AuditError("MINCFG_IMPLICIT_CONFIG_ALLOWED")

records = workplan.get("candidates")
if not isinstance(records, list) or len(records) != 41:
    raise AuditError("REAL_WORKPLAN_RECORD_COUNT_DIFFERS")

preexec_blob = json.dumps(preexec, sort_keys=True).lower()
if "exact-terminal-subchain-preexecution-authority-v1" not in preexec_blob:
    raise AuditError("PREEXEC_CONTRACT_DIFFERS")

# ------------------------------------------------------------------
# Resident client factory binding.
# ------------------------------------------------------------------
client_fields = dataclass_fields(
    CLIENT,
    "ESMFoldResidentWorkerConfig",
)
client_methods = class_methods(
    CLIENT,
    "ESMFoldResidentWorkerClient",
)
adapter_methods = class_methods(
    ADAPTER,
    "RunScopedESMFoldAdapter",
)

client_field_names = [
    field["name"]
    for field in client_fields
]
client_methods_ready = CLIENT_REQUIRED_METHODS.issubset(
    client_methods
)
adapter_methods_ready = ADAPTER_REQUIRED_METHODS.issubset(
    adapter_methods
)

required_config_fields = [
    field
    for field in client_fields
    if field["required"]
]

# Require the current known run-scoped ownership inputs to exist in the exact
# dataclass; do not infer or synthesize unknown fields.
required_semantic_config_names = {
    "project",
    "authority",
    "esmfold_python",
    "worker_script",
    "gpu_physical",
    "stderr_log",
}
semantic_config_ready = required_semantic_config_names.issubset(
    set(client_field_names)
)

client_source = CLIENT.read_text(encoding="utf-8", errors="ignore")
broad_kill_absent = all(
    token not in client_source
    for token in (
        "pkill",
        "killall",
        "fuser -k",
        "psutil.process_iter",
    )
)
exact_owned_cleanup_present = (
    "_close_owned_process" in client_source
)
cuda_visible_devices_present = (
    "CUDA_VISIBLE_DEVICES" in client_source
)

resident_factory_binding_ready = bool(
    client_methods_ready
    and adapter_methods_ready
    and semantic_config_ready
    and broad_kill_absent
    and exact_owned_cleanup_present
    and cuda_visible_devices_present
)

resident_factory_contract = {
    "config_class": "ESMFoldResidentWorkerConfig",
    "client_class": "ESMFoldResidentWorkerClient",
    "adapter_class": "RunScopedESMFoldAdapter",
    "config_fields": client_fields,
    "required_config_fields": required_config_fields,
    "factory_semantics": {
        "backend_factory":
            "lambda: ESMFoldResidentWorkerClient(config).start()",
        "predictor":
            "lambda client, records: client.predict_records(records)",
        "healthcheck":
            "lambda client: client.health()",
        "cleanup":
            "lambda client: client.close()",
    },
    "gpu_contract":
        "CUDA_VISIBLE_DEVICES is set to the authority-bound physical GPU by the exact owned client process environment",
    "cleanup_contract":
        "close exact owned process handle only; no broad process kill",
}

# ------------------------------------------------------------------
# Exact post-ESMFold downstream runner audit.
# ------------------------------------------------------------------
profiles = {
    rel: source_profile(path)
    for rel, path in zip(DOWNSTREAM_RELS, DOWNSTREAM_PATHS)
}
support_profiles = {
    rel: source_profile(path)
    for rel, path in zip(SUPPORT_RELS, SUPPORT_PATHS)
}

tests = {
    rel: relevant_tests_for_profile(profile)
    for rel, profile in profiles.items()
}

candidate_functions = []

for rel, profile in profiles.items():
    for fn in profile["functions"]:
        roles = set(fn["body_roles"]) | set(fn["argument_roles"])
        # Exact downstream candidates must be post-ESMFold and cover at least
        # monomer plus one later-stage role.
        if "monomer" not in roles:
            continue
        later_roles = roles.intersection(
            {"boltz", "physics", "terminal_value"}
        )
        if not later_roles:
            continue

        body_text = fn["body_excerpt"]
        forbidden_hits = sorted({
            token
            for token in FORBIDDEN_RUNTIME_TOKENS
            if token in body_text
        })

        direct_esmfold_call_count = sum(
            1
            for call in fn["calls"]
            if "esmfold" in set(call["roles"])
            and (
                call["name"].startswith("subprocess.")
                or call["name"].split(".")[-1]
                in {"run", "Popen", "check_call", "check_output"}
            )
        )

        candidate_functions.append({
            "path": rel,
            "source_sha256": profile["sha256"],
            "symbol": fn["symbol"],
            "line": fn["line"],
            "arguments": fn["arguments"],
            "argument_roles": fn["argument_roles"],
            "body_roles": fn["body_roles"],
            "later_roles": sorted(later_roles),
            "forbidden_hits": forbidden_hits,
            "direct_esmfold_rerun_count": direct_esmfold_call_count,
            "test_evidence": tests[rel],
            "body_excerpt": body_text,
        })

# Rank by downstream role coverage and explicit PDB input.
for rec in candidate_functions:
    roles = set(rec["body_roles"])
    arg_roles = set(rec["argument_roles"])
    rec["role_coverage_count"] = len(
        roles.intersection(
            {"monomer", "boltz", "physics", "terminal_value"}
        )
    )
    rec["explicit_pdb_argument"] = (
        "pdb_input" in arg_roles
    )
    rec["safe"] = bool(
        not rec["forbidden_hits"]
        and rec["direct_esmfold_rerun_count"] == 0
    )

candidate_functions.sort(
    key=lambda rec: (
        -int(rec["safe"]),
        -rec["role_coverage_count"],
        -int(rec["explicit_pdb_argument"]),
        -len(rec["test_evidence"]),
        rec["path"],
        rec["symbol"],
    )
)

safe_candidates = [
    rec
    for rec in candidate_functions
    if rec["safe"]
]

single_existing_downstream_runner = None
if safe_candidates:
    top = safe_candidates[0]
    top_score = (
        top["role_coverage_count"],
        top["explicit_pdb_argument"],
        bool(top["test_evidence"]),
    )
    tied = [
        rec
        for rec in safe_candidates
        if (
            rec["role_coverage_count"],
            rec["explicit_pdb_argument"],
            bool(rec["test_evidence"]),
        ) == top_score
    ]
    if (
        len(tied) == 1
        and top["role_coverage_count"] == 4
        and top["explicit_pdb_argument"]
    ):
        single_existing_downstream_runner = top

single_existing_downstream_runner_ready = (
    single_existing_downstream_runner is not None
)

# If no monolithic callable exists, freeze the exact safe primitive chain from
# the actual sources/tests rather than forcing an unsafe main().
role_to_candidates: dict[str, list[dict[str, Any]]] = defaultdict(list)
for rec in safe_candidates:
    roles = set(rec["body_roles"])
    for role in ("monomer", "boltz", "physics", "terminal_value"):
        if role in roles:
            role_to_candidates[role].append(rec)

all_chain_roles_have_safe_candidate = all(
    role_to_candidates[role]
    for role in ("monomer", "boltz", "physics", "terminal_value")
)

thin_downstream_adapter_required = bool(
    not single_existing_downstream_runner_ready
    and all_chain_roles_have_safe_candidate
)

selected_primitive_chain = []
if thin_downstream_adapter_required:
    seen = set()
    # Pick strongest distinct safe candidate needed to cover all four roles.
    uncovered = {"monomer", "boltz", "physics", "terminal_value"}
    for rec in safe_candidates:
        covered = uncovered.intersection(rec["body_roles"])
        if not covered:
            continue
        key = (rec["path"], rec["symbol"])
        if key not in seen:
            selected_primitive_chain.append(rec)
            seen.add(key)
        uncovered -= covered
        if not uncovered:
            break

primitive_chain_roles = sorted({
    role
    for rec in selected_primitive_chain
    for role in rec["body_roles"]
    if role in {"monomer", "boltz", "physics", "terminal_value"}
})

primitive_chain_ready = bool(
    set(primitive_chain_roles)
    == {"monomer", "boltz", "physics", "terminal_value"}
    and all(rec["safe"] for rec in selected_primitive_chain)
)

# Exact entrypoint remains nonproduction.
entrypoint_text = ENTRYPOINT.read_text(
    encoding="utf-8",
    errors="ignore",
)
entrypoint_probe_only = all(
    token in entrypoint_text
    for token in (
        "--contract-probe-only",
        "production_execution_allowed",
        "_run_injected_nonproduction_contract_test",
    )
)
entrypoint_has_real_client_import = (
    "esmfold_resident_worker_client" in entrypoint_text
)
entrypoint_has_downstream_binding = any(
    rec["symbol"] in entrypoint_text
    for rec in safe_candidates
)

blockers = []

if not resident_factory_binding_ready:
    blockers.append("RESIDENT_CLIENT_FACTORY_BINDING_NOT_READY")
if not (
    single_existing_downstream_runner_ready
    or thin_downstream_adapter_required
):
    blockers.append("POST_ESMFOLD_DOWNSTREAM_RUNNER_OR_ADAPTER_CHAIN_NOT_RESOLVED")
if thin_downstream_adapter_required and not primitive_chain_ready:
    blockers.append("THIN_DOWNSTREAM_ADAPTER_PRIMITIVE_CHAIN_INCOMPLETE")
if not entrypoint_probe_only:
    blockers.append("R39_ENTRYPOINT_NOT_STRICTLY_PROBE_ONLY")
if entrypoint_has_real_client_import:
    blockers.append("R39_ENTRYPOINT_ALREADY_BINDS_REAL_RESIDENT_CLIENT")
if entrypoint_has_downstream_binding:
    blockers.append("R39_ENTRYPOINT_ALREADY_BINDS_REAL_DOWNSTREAM_RUNNER")

runtime_binding_audit_ready = len(blockers) == 0

# Freeze an implementation authority only if either an exact single runner is
# ready or the exact thin-adapter primitive chain is resolved.
authority_created = False
authority_path = None
authority_sha = None
authority_fingerprint = None

if runtime_binding_audit_ready:
    next_stage = (
        "120F30E_R9F_C3_R8C13_R41_BACKUP_AND_BIND_REAL_RESIDENT_CLIENT_"
        "AND_EXISTING_DOWNSTREAM_RUNNER_WITH_TESTS"
        if single_existing_downstream_runner_ready
        else
        "120F30E_R9F_C3_R8C13_R41_BACKUP_AND_IMPLEMENT_EXACT_"
        "POST_ESMFOLD_DOWNSTREAM_ADAPTER_AND_BIND_RESIDENT_CLIENT_WITH_TESTS"
    )

    core = {
        "contract": RUNTIME_BINDING_CONTRACT,
        "entrypoint_contract_authority_sha256":
            entry_auth_sha,
        "corrected_binding_authority_sha256":
            corrected_sha,
        "esmfold_resident_worker_authority_sha256":
            esmfold_auth_sha,
        "r39_entrypoint_sha256":
            entrypoint_sha,
        "resident_bridge_sha256":
            bridge_sha,
        "adapter_sha256":
            adapter_sha,
        "resident_client_sha256":
            client_sha,
        "resident_worker_sha256":
            worker_sha,
        "real_workplan_sha256":
            workplan_sha,
        "terminal_subchain_preexecution_authority_sha256":
            preexec_sha,
        "minimal_terminal_config_authority_sha256":
            mincfg_sha,
        "resident_client_factory_binding":
            resident_factory_contract,
        "single_existing_downstream_runner":
            single_existing_downstream_runner,
        "single_existing_downstream_runner_ready":
            single_existing_downstream_runner_ready,
        "thin_downstream_adapter_required":
            thin_downstream_adapter_required,
        "thin_downstream_adapter_target": (
            "src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
            if thin_downstream_adapter_required
            else None
        ),
        "thin_downstream_adapter_test_target": (
            "tests/unit/runtime/test_terminal_post_esmfold_downstream_adapter.py"
            if thin_downstream_adapter_required
            else None
        ),
        "selected_primitive_chain":
            selected_primitive_chain,
        "primitive_chain_roles":
            primitive_chain_roles,
        "r39_entrypoint_remains_probe_only":
            True,
        "real_terminal_execution_allowed_yet":
            False,
        "first_real_smoke_allowed_yet":
            False,
        "forbidden": [
            "run_production_learning_cycle_main",
            "mcts",
            "native_terminal_backup",
            "training",
            "promotion",
            "registry_write",
            "replay_write",
            "ledger_write",
            "broad_process_kill",
            "legacy_esmfold_rerun_after_resident_bridge",
        ],
        "next":
            next_stage,
    }

    authority_fingerprint = hashlib.sha256(
        canonical_bytes(core)
    ).hexdigest()
    document = {
        **core,
        "contract_fingerprint":
            authority_fingerprint,
    }
    raw = canonical_bytes(document)
    authority_sha = hashlib.sha256(raw).hexdigest()

    outdir = (
        PROJECT
        / "cache/controlled_terminal_only_runtime_binding_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError(
                "RUNTIME_BINDING_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "RUNTIME_BINDING_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "RUNTIME_BINDING_AUTHORITY_FINAL_SHA_DIFFERS"
        )
else:
    next_stage = (
        "120F30E_R9F_C3_R8C13_R40_R1_AUDIT_REMAINING_EXACT_RUNTIME_BINDING_BLOCKER"
    )

if runtime_binding_audit_ready and single_existing_downstream_runner_ready:
    classification = (
        "R39_ENTRYPOINT_BOUNDARY_PRESERVED_EXACT_RUN_SCOPED_RESIDENT_CLIENT_"
        "FACTORY_AND_SINGLE_EXISTING_POST_ESMFOLD_DOWNSTREAM_RUNNER_RESOLVED_"
        "RUNTIME_BINDING_AUTHORITY_FROZEN_READY_FOR_R41_BINDING_IMPLEMENTATION"
    )
elif runtime_binding_audit_ready and thin_downstream_adapter_required:
    classification = (
        "R39_ENTRYPOINT_BOUNDARY_PRESERVED_EXACT_RUN_SCOPED_RESIDENT_CLIENT_"
        "FACTORY_RESOLVED_NO_SAFE_SINGLE_MONOLITHIC_POST_ESMFOLD_RUNNER_"
        "SAFE_PRIMITIVE_CHAIN_COVERS_MONOMER_BOLTZ_PHYSICS_TERMINAL_VALUE_"
        "THIN_DOWNSTREAM_ADAPTER_REQUIRED_RUNTIME_BINDING_AUTHORITY_FROZEN"
    )
else:
    classification = (
        "R39_ENTRYPOINT_BOUNDARY_PRESERVED_RUNTIME_BINDING_AUDIT_COMPLETED_"
        "BUT_RESIDENT_CLIENT_FACTORY_OR_POST_ESMFOLD_RUNNER_RETAINS_FOCUSED_BLOCKERS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R40",
    "status": "PASS",
    "classification": classification,
    "r39_validated": True,
    "entrypoint_contract_authority_sha256":
        entry_auth_sha,
    "corrected_binding_authority_sha256":
        corrected_sha,
    "esmfold_resident_worker_authority_sha256":
        esmfold_auth_sha,
    "entrypoint_sha256":
        entrypoint_sha,
    "entrypoint_test_sha256":
        entrypoint_test_sha,
    "resident_bridge_sha256":
        bridge_sha,
    "adapter_sha256":
        adapter_sha,
    "resident_client_sha256":
        client_sha,
    "resident_worker_sha256":
        worker_sha,
    "real_workplan_sha256":
        workplan_sha,
    "resident_config_fields":
        client_fields,
    "resident_client_methods_ready":
        client_methods_ready,
    "run_scoped_adapter_methods_ready":
        adapter_methods_ready,
    "resident_semantic_config_ready":
        semantic_config_ready,
    "resident_broad_kill_absent":
        broad_kill_absent,
    "resident_exact_owned_cleanup_present":
        exact_owned_cleanup_present,
    "resident_cuda_visible_devices_present":
        cuda_visible_devices_present,
    "resident_client_factory_binding_ready":
        resident_factory_binding_ready,
    "resident_client_factory_contract":
        resident_factory_contract,
    "downstream_profiles":
        profiles,
    "downstream_test_evidence":
        tests,
    "downstream_candidate_function_count":
        len(candidate_functions),
    "safe_downstream_candidate_count":
        len(safe_candidates),
    "downstream_candidate_functions":
        candidate_functions,
    "single_existing_downstream_runner":
        single_existing_downstream_runner,
    "single_existing_downstream_runner_ready":
        single_existing_downstream_runner_ready,
    "thin_downstream_adapter_required":
        thin_downstream_adapter_required,
    "selected_primitive_chain":
        selected_primitive_chain,
    "primitive_chain_roles":
        primitive_chain_roles,
    "primitive_chain_ready":
        primitive_chain_ready,
    "r39_entrypoint_probe_only":
        entrypoint_probe_only,
    "r39_entrypoint_real_client_import":
        entrypoint_has_real_client_import,
    "r39_entrypoint_real_downstream_binding":
        entrypoint_has_downstream_binding,
    "runtime_binding_audit_ready":
        runtime_binding_audit_ready,
    "blockers":
        blockers,
    "runtime_binding_authority_contract": (
        RUNTIME_BINDING_CONTRACT
        if runtime_binding_audit_ready
        else None
    ),
    "runtime_binding_fingerprint":
        authority_fingerprint,
    "runtime_binding_authority_sha256":
        authority_sha,
    "runtime_binding_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "runtime_binding_authority_created":
        authority_created,
    "real_terminal_execution_allowed":
        False,
    "first_real_smoke_allowed":
        False,
    "cache_modified":
        authority_created,
    "source_modified":
        False,
    "gpu_used":
        False,
    "esmfold_model_loaded":
        False,
    "esmfold_inference_executed":
        False,
    "terminal_evaluation_started":
        False,
    "mcts_used":
        False,
    "native_backup_started":
        False,
    "training_started":
        False,
    "promotion_started":
        False,
    "checkpoint_modified":
        False,
    "registry_modified":
        False,
    "replay_modified":
        False,
    "ledger_modified":
        False,
    "wave2_modified":
        False,
    "terminal_reward_thresholds_modified":
        False,
    "promotion_thresholds_modified":
        False,
    "next":
        next_stage,
}

REPORT.write_text(
    json.dumps(
        result,
        indent=2,
        sort_keys=True,
        default=str,
    ) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R39_VALIDATED=true",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={entry_auth_sha}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_auth_sha}",
        f"ENTRYPOINT_SHA256={entrypoint_sha}",
        f"RESIDENT_BRIDGE_SHA256={bridge_sha}",
        f"ADAPTER_SHA256={adapter_sha}",
        f"RESIDENT_CLIENT_SHA256={client_sha}",
        f"RESIDENT_WORKER_SHA256={worker_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"RESIDENT_CONFIG_FIELD_COUNT={len(client_fields)}",
        f"RESIDENT_CLIENT_METHODS_READY={'true' if client_methods_ready else 'false'}",
        f"RUN_SCOPED_ADAPTER_METHODS_READY={'true' if adapter_methods_ready else 'false'}",
        f"RESIDENT_SEMANTIC_CONFIG_READY={'true' if semantic_config_ready else 'false'}",
        f"RESIDENT_BROAD_KILL_ABSENT={'true' if broad_kill_absent else 'false'}",
        f"RESIDENT_EXACT_OWNED_CLEANUP_PRESENT={'true' if exact_owned_cleanup_present else 'false'}",
        f"RESIDENT_CUDA_VISIBLE_DEVICES_PRESENT={'true' if cuda_visible_devices_present else 'false'}",
        f"RESIDENT_CLIENT_FACTORY_BINDING_READY={'true' if resident_factory_binding_ready else 'false'}",
        f"DOWNSTREAM_CANDIDATE_FUNCTION_COUNT={len(candidate_functions)}",
        f"SAFE_DOWNSTREAM_CANDIDATE_COUNT={len(safe_candidates)}",
        f"SINGLE_EXISTING_DOWNSTREAM_RUNNER_READY={'true' if single_existing_downstream_runner_ready else 'false'}",
        "SINGLE_EXISTING_DOWNSTREAM_RUNNER="
        + (
            f"{single_existing_downstream_runner['path']}::{single_existing_downstream_runner['symbol']}"
            if single_existing_downstream_runner
            else ""
        ),
        f"THIN_DOWNSTREAM_ADAPTER_REQUIRED={'true' if thin_downstream_adapter_required else 'false'}",
        "THIN_DOWNSTREAM_ADAPTER_TARGET="
        + (
            "src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
            if thin_downstream_adapter_required
            else ""
        ),
        f"SELECTED_PRIMITIVE_CHAIN_COUNT={len(selected_primitive_chain)}",
        "SELECTED_PRIMITIVE_CHAIN="
        + json.dumps(
            [
                f"{rec['path']}::{rec['symbol']}"
                for rec in selected_primitive_chain
            ],
            separators=(",", ":"),
        ),
        "PRIMITIVE_CHAIN_ROLES="
        + json.dumps(
            primitive_chain_roles,
            separators=(",", ":"),
        ),
        f"PRIMITIVE_CHAIN_READY={'true' if primitive_chain_ready else 'false'}",
        f"R39_ENTRYPOINT_PROBE_ONLY={'true' if entrypoint_probe_only else 'false'}",
        f"R39_ENTRYPOINT_REAL_CLIENT_IMPORT={'true' if entrypoint_has_real_client_import else 'false'}",
        f"R39_ENTRYPOINT_REAL_DOWNSTREAM_BINDING={'true' if entrypoint_has_downstream_binding else 'false'}",
        f"RUNTIME_BINDING_AUDIT_READY={'true' if runtime_binding_audit_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"RUNTIME_BINDING_AUTHORITY_CONTRACT={RUNTIME_BINDING_CONTRACT if runtime_binding_audit_ready else ''}",
        f"RUNTIME_BINDING_FINGERPRINT={authority_fingerprint or ''}",
        f"RUNTIME_BINDING_AUTHORITY_SHA256={authority_sha or ''}",
        f"RUNTIME_BINDING_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"RUNTIME_BINDING_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "REAL_TERMINAL_EXECUTION_ALLOWED=false",
        "FIRST_REAL_SMOKE_ALLOWED=false",
        f"CACHE_MODIFIED={'true' if authority_created else 'false'}",
        "SOURCE_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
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
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## RESIDENT CLIENT FACTORY CONTRACT ########\n"
    + json.dumps(
        resident_factory_contract,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DOWNSTREAM CANDIDATE FUNCTIONS ########\n"
    + json.dumps(
        candidate_functions,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SELECTED PRIMITIVE CHAIN ########\n"
    + json.dumps(
        selected_primitive_chain,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DOWNSTREAM TEST EVIDENCE ########\n"
    + json.dumps(
        tests,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SUPPORT SOURCE PROFILES ########\n"
    + json.dumps(
        support_profiles,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R40 FAILURE ====="
  tail -680 "$LOG"
  fail "$rc" "EXACT_RUNTIME_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R39_VALIDATED|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|ENTRYPOINT_SHA256|RESIDENT_BRIDGE_SHA256|ADAPTER_SHA256|RESIDENT_CLIENT_SHA256|RESIDENT_WORKER_SHA256|REAL_WORKPLAN_SHA256|RESIDENT_CONFIG_FIELD_COUNT|RESIDENT_CLIENT_METHODS_READY|RUN_SCOPED_ADAPTER_METHODS_READY|RESIDENT_SEMANTIC_CONFIG_READY|RESIDENT_BROAD_KILL_ABSENT|RESIDENT_EXACT_OWNED_CLEANUP_PRESENT|RESIDENT_CUDA_VISIBLE_DEVICES_PRESENT|RESIDENT_CLIENT_FACTORY_BINDING_READY|DOWNSTREAM_CANDIDATE_FUNCTION_COUNT|SAFE_DOWNSTREAM_CANDIDATE_COUNT|SINGLE_EXISTING_DOWNSTREAM_RUNNER_READY|SINGLE_EXISTING_DOWNSTREAM_RUNNER|THIN_DOWNSTREAM_ADAPTER_REQUIRED|THIN_DOWNSTREAM_ADAPTER_TARGET|SELECTED_PRIMITIVE_CHAIN_COUNT|SELECTED_PRIMITIVE_CHAIN|PRIMITIVE_CHAIN_ROLES|PRIMITIVE_CHAIN_READY|R39_ENTRYPOINT_PROBE_ONLY|R39_ENTRYPOINT_REAL_CLIENT_IMPORT|R39_ENTRYPOINT_REAL_DOWNSTREAM_BINDING|RUNTIME_BINDING_AUDIT_READY|BLOCKERS|RUNTIME_BINDING_AUTHORITY_CONTRACT|RUNTIME_BINDING_FINGERPRINT|RUNTIME_BINDING_AUTHORITY_SHA256|RUNTIME_BINDING_AUTHORITY|RUNTIME_BINDING_AUTHORITY_CREATED|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
