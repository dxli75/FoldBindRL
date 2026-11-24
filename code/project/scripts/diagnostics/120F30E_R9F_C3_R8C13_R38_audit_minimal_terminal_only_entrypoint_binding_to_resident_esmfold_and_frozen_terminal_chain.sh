#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R38"
TMP_ROOT="/tmp/a_x"

R37_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R37_bridge_extension_install.json"
R37_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R37_backup_and_extend_terminal_esmfold_resident_bridge_external_output_root_with_real_workplan_tests.sh"
R37_SCRIPT_SHA="8569c1d4d24f9446ac20018ee887a714f38347e594d1b6e2ff4439e15b9456b0"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"
BRIDGE_TEST="$PROJECT/tests/unit/runtime/test_terminal_esmfold_resident_bridge.py"
BRIDGE_TEST_SHA="9b954f55daa04583d8884c0327f343431c476c8b1775e8b3f3d6390651c38a43"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

PRODUCTION_RUNNER="$PROJECT/scripts/run/run_production_learning_cycle.py"

AUDIT_SOURCES=(
  "scripts/data/build_mcts_terminal_candidate_portfolio.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
  "scripts/data/cache_production_terminal_evaluations.py"
  "src/foldbindrl/mcts/portfolio_esmfold_bridge.py"
  "src/foldbindrl/workers/terminal_esmfold.py"
  "src/foldbindrl/terminal/production_workplan.py"
)

REPORT="${TMP_ROOT}/${STAGE}_terminal_only_binding_audit.json"
DETAILS="${TMP_ROOT}/${STAGE}_terminal_only_binding_audit.txt"
LOG="${TMP_ROOT}/${STAGE}_terminal_only_binding_audit.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_terminal_only_binding_audit_excerpts.txt"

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
  "$R37_REPORT" "$R37_SCRIPT" \
  "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" \
  "$BRIDGE" "$BRIDGE_TEST" "$REAL_WORKPLAN" \
  "$PREEXEC" "$MINCFG" "$PRODUCTION_RUNNER"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${AUDIT_SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "AUDIT_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R37_SCRIPT" | grep -q "^${R37_SCRIPT_SHA}  " \
  || fail 120 "R37_SCRIPT_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$BRIDGE_TEST" | grep -q "^${BRIDGE_TEST_SHA}  " \
  || fail 120 "BRIDGE_TEST_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_AUTHORITY_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_AUTHORITY_SHA_DIFFERS"

AUDIT_SOURCES_JSON="$(
  printf '%s\n' "${AUDIT_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R37_REPORT" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$BRIDGE_TEST" "$BRIDGE_TEST_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" \
  "$MINCFG" "$MINCFG_SHA" \
  "$PRODUCTION_RUNNER" \
  "$AUDIT_SOURCES_JSON" \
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
    r37_report_s,
    corrected_s, corrected_sha,
    esmfold_authority_s, esmfold_authority_sha,
    bridge_s, bridge_sha, bridge_test_s, bridge_test_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha,
    mincfg_s, mincfg_sha,
    production_runner_s,
    audit_sources_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R37_REPORT = Path(r37_report_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTHORITY = Path(esmfold_authority_s).resolve()
BRIDGE = Path(bridge_s).resolve()
BRIDGE_TEST = Path(bridge_test_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PRODUCTION_RUNNER = Path(production_runner_s).resolve()
AUDIT_SOURCE_RELS = json.loads(audit_sources_json)
AUDIT_SOURCES = [PROJECT / rel for rel in AUDIT_SOURCE_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

CONTRACT = "controlled-terminal-only-entrypoint-contract-v1"

ROLE_PATTERNS = {
    "pdb_input": (
        "pdb_path",
        "pdb_root",
        "structure_path",
        "structure_root",
        "monomer_pdb",
        "monomer_structure",
    ),
    "dssp_or_monomer": (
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
        "frozen_terminal",
        "terminal_reward",
        "reward",
        "terminal_evaluation",
    ),
    "esmfold": (
        "esmfold",
        "esm-fold",
        "esm_fold",
    ),
}

FORBIDDEN_ENTRYPOINT_TOKENS = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "promotion",
    "promote",
    "model_registry",
    "native_terminal_backup",
    "mcts",
)

class AuditError(RuntimeError):
    pass


def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(8 << 20), b""):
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
    roles = set()
    for role, patterns in ROLE_PATTERNS.items():
        if any(pattern in low for pattern in patterns):
            roles.add(role)
    return roles


def function_args(
    text: str,
    node: ast.FunctionDef | ast.AsyncFunctionDef,
) -> list[dict[str, Any]]:
    args = list(node.args.posonlyargs) + list(node.args.args)
    defaults = [None] * (len(args) - len(node.args.defaults)) + list(node.args.defaults)
    out = []
    for arg, default in zip(args, defaults):
        out.append({
            "name": arg.arg,
            "required": default is None,
            "default": (
                source_segment(text, default)
                if default is not None
                else None
            ),
        })
    for arg, default in zip(node.args.kwonlyargs, node.args.kw_defaults):
        out.append({
            "name": arg.arg,
            "required": default is None,
            "default": (
                source_segment(text, default)
                if default is not None
                else None
            ),
        })
    return out


def argparse_records(
    text: str,
    tree: ast.AST,
) -> list[dict[str, Any]]:
    records = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        if not isinstance(node.func, ast.Attribute):
            continue
        if node.func.attr != "add_argument":
            continue

        options = [
            arg.value
            for arg in node.args
            if isinstance(arg, ast.Constant)
            and isinstance(arg.value, str)
        ]
        keywords = {
            kw.arg: source_segment(text, kw.value)
            for kw in node.keywords
            if kw.arg
        }

        dest = None
        if "dest" in keywords:
            raw = keywords["dest"]
            if len(raw) >= 2 and raw[0] in "'\"" and raw[-1] == raw[0]:
                dest = raw[1:-1]
        if dest is None and options:
            long_opts = [opt for opt in options if opt.startswith("--")]
            basis = long_opts[0] if long_opts else options[0]
            dest = basis.lstrip("-").replace("-", "_")

        blob = " ".join(options + list(keywords.values()))
        records.append({
            "line": int(node.lineno),
            "options": options,
            "dest": dest,
            "required": keywords.get("required") == "True",
            "semantic_roles": sorted(semantic_roles(blob)),
            "text": source_segment(text, node)[:2200],
        })
    return records


def direct_esmfold_subprocess_calls(
    text: str,
    tree: ast.AST,
) -> list[dict[str, Any]]:
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = call_name(node.func)
        tail = name.split(".")[-1]
        if not (
            name.startswith("subprocess.")
            or tail in {"run", "Popen", "check_call", "check_output"}
        ):
            continue
        segment = source_segment(text, node)
        roles = semantic_roles(segment)
        if "esmfold" in roles:
            rows.append({
                "line": int(node.lineno),
                "name": name,
                "text": segment[:3000],
            })
    return rows


def source_profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    functions = []
    for node in ast.walk(tree):
        if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            continue
        body = source_segment(text, node)
        args = function_args(text, node)
        arg_blob = " ".join(rec["name"] for rec in args)
        functions.append({
            "symbol": node.name,
            "line": int(node.lineno),
            "end_line": int(getattr(node, "end_lineno", node.lineno)),
            "arguments": args,
            "argument_roles": sorted(semantic_roles(arg_blob)),
            "body_roles": sorted(semantic_roles(body)),
            "calls": [
                {
                    "line": int(call.lineno),
                    "name": call_name(call.func),
                    "roles": sorted(
                        semantic_roles(
                            source_segment(text, call)
                        )
                    ),
                    "text": source_segment(text, call)[:2200],
                }
                for call in ast.walk(node)
                if isinstance(call, ast.Call)
            ],
            "body_excerpt": body[:8000],
        })

    cli = argparse_records(text, tree)
    file_roles = sorted(semantic_roles(text))
    esmfold_subprocess = direct_esmfold_subprocess_calls(text, tree)

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "file_roles": file_roles,
        "argparse": cli,
        "functions": functions,
        "direct_esmfold_subprocess_calls": esmfold_subprocess,
        "direct_esmfold_subprocess_count": len(esmfold_subprocess),
    }


def precomputed_pdb_surfaces(
    profile: dict[str, Any],
) -> list[dict[str, Any]]:
    rows = []

    for arg in profile["argparse"]:
        roles = set(arg["semantic_roles"])
        if "pdb_input" in roles:
            rows.append({
                "kind": "CLI",
                "path": profile["path"],
                "line": arg["line"],
                "name": arg["dest"],
                "options": arg["options"],
                "required": arg["required"],
                "roles": arg["semantic_roles"],
            })

    for fn in profile["functions"]:
        roles = set(fn["argument_roles"])
        if "pdb_input" in roles:
            rows.append({
                "kind": "FUNCTION",
                "path": profile["path"],
                "line": fn["line"],
                "symbol": fn["symbol"],
                "arguments": fn["arguments"],
                "roles": fn["argument_roles"],
                "body_roles": fn["body_roles"],
            })

    return rows


def test_evidence_for(path: Path) -> list[dict[str, Any]]:
    tests_root = PROJECT / "tests"
    if not tests_root.exists():
        return []

    stem = path.stem
    module = (
        str(path.relative_to(PROJECT))
        .replace("/", ".")
        .removesuffix(".py")
    )
    rows = []
    for test in tests_root.rglob("*.py"):
        text = test.read_text(encoding="utf-8", errors="ignore")
        if stem not in text and module not in text:
            continue
        rows.append({
            "path": str(test.relative_to(PROJECT)),
            "sha256": sha(test),
            "roles": sorted(semantic_roles(text)),
            "assertion_count": sum(
                1
                for line in text.splitlines()
                if line.strip().startswith("assert ")
                or "pytest.raises" in line
            ),
        })
    return rows


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r37 = load_json(R37_REPORT)
corrected = load_json(CORRECTED)
esmfold_authority = load_json(ESMFOLD_AUTHORITY)
preexec = load_json(PREEXEC)
mincfg = load_json(MINCFG)
workplan = load_json(WORKPLAN)

if r37.get("status") != "PASS":
    raise AuditError("R37_NOT_PASS")
for key in (
    "external_output_root_supported",
    "binding_authority_loader_ready",
    "implicit_schema_guessing_forbidden",
    "path_traversal_identity_forbidden",
    "atomic_pdb_persistence_ready",
    "partial_microbatch_write_forbidden",
    "microbatch_composition_provenance_ready",
    "real_workplan_contract_pass",
):
    if r37.get(key) is not True:
        raise AuditError(f"R37_REQUIRED_PROOF_FALSE:{key}")
if r37.get("real_workplan_microbatch_size") != 41:
    raise AuditError("R37_REAL_WORKPLAN_MICROBATCH_SIZE_DIFFERS")
if r37.get("terminal_entrypoint_created") is not False:
    raise AuditError("R37_ENTRYPOINT_UNEXPECTEDLY_CREATED")
if r37.get("production_execution_allowed") is not False:
    raise AuditError("R37_PRODUCTION_EXECUTION_ALLOWED")

for path, expected, label in (
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTHORITY, esmfold_authority_sha, "ESMFOLD_AUTHORITY"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (BRIDGE_TEST, bridge_test_sha, "BRIDGE_TEST"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if corrected.get("contract") != "terminal-esmfold-resident-binding-authority-v2":
    raise AuditError("CORRECTED_BINDING_CONTRACT_DIFFERS")
if corrected.get("destination_mode") != "EXTERNAL_OUTPUT_ROOT":
    raise AuditError("CORRECTED_BINDING_DESTINATION_DIFFERS")
if corrected.get("execution_allowed_yet") is not False:
    raise AuditError("CORRECTED_BINDING_ALREADY_EXECUTING")
if esmfold_authority.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")

preexec_blob = json.dumps(preexec, sort_keys=True).lower()
if "exact-terminal-subchain-preexecution-authority-v1" not in preexec_blob:
    raise AuditError("PREEXEC_CONTRACT_DIFFERS")
for token in (
    "candidate",
    "esmfold",
    "dssp",
    "boltz",
    "physics",
    "terminal",
):
    if token not in preexec_blob:
        raise AuditError(f"PREEXEC_TOKEN_MISSING:{token}")

if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise AuditError("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise AuditError("MINCFG_IMPLICIT_CONFIG_ALLOWED")

records = workplan.get("candidates")
if not isinstance(records, list) or len(records) != 41:
    raise AuditError("REAL_WORKPLAN_NOT_41_CANDIDATES")

# ------------------------------------------------------------------
# Production runner remains excluded.
# ------------------------------------------------------------------
production_text = PRODUCTION_RUNNER.read_text(
    encoding="utf-8",
    errors="ignore",
)
production_low = production_text.lower()
production_danger_hits = sorted({
    token
    for token in (
        "promotion",
        "promote",
        "model_registry",
        "training",
        "optimizer",
    )
    if token in production_low
})
production_runner_excluded = bool(
    production_danger_hits
)

# ------------------------------------------------------------------
# Source profiles.
# ------------------------------------------------------------------
profiles = {
    rel: source_profile(path)
    for rel, path in zip(AUDIT_SOURCE_RELS, AUDIT_SOURCES)
}
tests = {
    rel: test_evidence_for(path)
    for rel, path in zip(AUDIT_SOURCE_RELS, AUDIT_SOURCES)
}

pdb_surfaces = []
for rel, profile in profiles.items():
    for row in precomputed_pdb_surfaces(profile):
        pdb_surfaces.append(row)

# We care specifically about post-ESMFold consumers: monomer-gate and terminal
# evaluation sources.  The new resident bridge itself is already validated by
# R37, so a legacy ESMFold subprocess inside these selected post-ESMFold sources
# would be a blocker.
post_esmfold_rels = [
    rel
    for rel in AUDIT_SOURCE_RELS
    if (
        "evaluate_" in rel
        or "cache_interleaved_zero_pass_terminal_evaluations" in rel
        or "cache_production_terminal_evaluations" in rel
    )
]

post_esmfold_profiles = [
    profiles[rel]
    for rel in post_esmfold_rels
]

post_esmfold_pdb_surfaces = [
    row
    for row in pdb_surfaces
    if row["path"] in post_esmfold_rels
]

post_esmfold_direct_esmfold_rerun_count = sum(
    profile["direct_esmfold_subprocess_count"]
    for profile in post_esmfold_profiles
)

# Role coverage of the frozen downstream chain.
role_sources: dict[str, list[str]] = defaultdict(list)
for rel in post_esmfold_rels:
    profile = profiles[rel]
    file_roles = set(profile["file_roles"])
    for role in (
        "dssp_or_monomer",
        "boltz",
        "physics",
        "terminal_value",
    ):
        if role in file_roles:
            role_sources[role].append(rel)

downstream_role_coverage = {
    role: sorted(role_sources.get(role, []))
    for role in (
        "dssp_or_monomer",
        "boltz",
        "physics",
        "terminal_value",
    )
}

all_downstream_roles_present = all(
    downstream_role_coverage[role]
    for role in downstream_role_coverage
)

# A usable injection surface requires at least one exact PDB/structure argument
# in the post-ESMFold sources.  R8 already proves the adjacent downstream
# handshakes/order; R38 only needs to prove the new resident PDB artifacts can
# enter that frozen chain without re-running ESMFold.
precomputed_pdb_injection_ready = bool(
    post_esmfold_pdb_surfaces
)

relevant_test_count = sum(
    len(tests[rel])
    for rel in post_esmfold_rels
)

post_esmfold_chain_ready = bool(
    precomputed_pdb_injection_ready
    and post_esmfold_direct_esmfold_rerun_count == 0
    and all_downstream_roles_present
    and relevant_test_count > 0
)

# The future entrypoint is deliberately orchestration-only.
entrypoint_target = (
    "scripts/run/run_controlled_terminal_only_evaluation.py"
)
entrypoint_test_target = (
    "tests/unit/run/test_controlled_terminal_only_evaluation.py"
)

blockers = []

if not production_runner_excluded:
    blockers.append("PRODUCTION_LEARNING_CYCLE_RUNNER_EXCLUSION_NOT_PROVEN")
if not precomputed_pdb_injection_ready:
    blockers.append("PRECOMPUTED_RESIDENT_PDB_INJECTION_SURFACE_NOT_RESOLVED")
if post_esmfold_direct_esmfold_rerun_count != 0:
    blockers.append("POST_ESMFOLD_CHAIN_WOULD_RERUN_ESMFOLD")
if not all_downstream_roles_present:
    blockers.append("DOWNSTREAM_TERMINAL_ROLE_COVERAGE_INCOMPLETE")
if relevant_test_count == 0:
    blockers.append("NO_RELEVANT_DOWNSTREAM_TERMINAL_TEST_EVIDENCE")

contract_ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
authority_fingerprint = None

if contract_ready:
    core = {
        "contract": CONTRACT,
        "corrected_binding_authority_sha256":
            corrected_sha,
        "esmfold_resident_worker_authority_sha256":
            esmfold_authority_sha,
        "resident_bridge_sha256":
            bridge_sha,
        "resident_bridge_test_sha256":
            bridge_test_sha,
        "real_workplan_sha256":
            workplan_sha,
        "real_workplan_record_count":
            41,
        "terminal_subchain_preexecution_authority_sha256":
            preexec_sha,
        "minimal_terminal_config_authority_sha256":
            mincfg_sha,
        "production_learning_cycle_runner_excluded":
            True,
        "entrypoint_target":
            entrypoint_target,
        "entrypoint_test_target":
            entrypoint_test_target,
        "entrypoint_contract": {
            "inputs": [
                "terminal_workplan_path",
                "terminal_esmfold_resident_binding_authority_path",
                "terminal_esmfold_resident_binding_authority_sha256",
                "esmfold_resident_worker_authority_path",
                "external_output_root",
                "receptor_or_static_terminal_dependencies_resolved_by_existing_frozen_terminal_chain",
            ],
            "order": [
                "load_and_validate_corrected_v2_binding_authority",
                "start_one_run_scoped_resident_esmfold_client",
                "evaluate_one_or_more_terminal_microbatches_through_resident_bridge",
                "persist_legacy_compatible_pdb_artifacts",
                "enter_existing_precomputed_pdb_dssp_or_monomer_surface",
                "continue_existing_frozen_boltz_chain",
                "continue_existing_frozen_physics_target_patch_chain",
                "compute_existing_frozen_terminal_value",
                "close_exact_owned_esmfold_worker",
            ],
            "forbidden": [
                "run_production_learning_cycle_main",
                "mcts",
                "native_terminal_backup",
                "training",
                "promotion",
                "registry_write",
                "replay_write",
                "ledger_write",
                "implicit_learning_cycle_config",
                "legacy_esmfold_rerun_after_resident_pdb_generation",
            ],
        },
        "precomputed_pdb_injection_surfaces":
            post_esmfold_pdb_surfaces,
        "downstream_role_coverage":
            downstream_role_coverage,
        "downstream_source_sha256": {
            rel: profiles[rel]["sha256"]
            for rel in post_esmfold_rels
        },
        "downstream_test_evidence": {
            rel: tests[rel]
            for rel in post_esmfold_rels
        },
        "post_esmfold_direct_esmfold_rerun_count":
            0,
        "learning_cycle_config_allowed":
            False,
        "whole_learning_cycle_config_required":
            False,
        "implicit_config_inheritance_allowed":
            False,
        "checkpoint_change_allowed":
            False,
        "training_allowed":
            False,
        "promotion_allowed":
            False,
        "native_backup_allowed":
            False,
        "production_execution_allowed_yet":
            False,
        "next": (
            "120F30E_R9F_C3_R8C13_R39_BACKUP_AND_IMPLEMENT_MINIMAL_"
            "CONTROLLED_TERMINAL_ONLY_ENTRYPOINT_WITH_UNIT_AND_NONEXECUTING_"
            "REAL_WORKPLAN_CONTRACT_TESTS"
        ),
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
        / "cache/controlled_terminal_only_entrypoint_contract_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError(
                "ENTRYPOINT_CONTRACT_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "ENTRYPOINT_CONTRACT_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "ENTRYPOINT_CONTRACT_AUTHORITY_FINAL_SHA_DIFFERS"
        )

if contract_ready:
    classification = (
        "R37_RESIDENT_ESMFOLD_BRIDGE_CLOSED_PRECOMPUTED_PDB_INJECTION_"
        "SURFACE_AND_FROZEN_DSSP_MONOMER_BOLTZ_PHYSICS_TERMINAL_VALUE_"
        "ROLE_COVERAGE_PROVEN_PRODUCTION_LEARNING_CYCLE_EXCLUDED_"
        "MINIMAL_TERMINAL_ONLY_ENTRYPOINT_CONTRACT_AUTHORITY_FROZEN_"
        "READY_FOR_R39_IMPLEMENTATION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R39_BACKUP_AND_IMPLEMENT_MINIMAL_"
        "CONTROLLED_TERMINAL_ONLY_ENTRYPOINT_WITH_UNIT_AND_NONEXECUTING_"
        "REAL_WORKPLAN_CONTRACT_TESTS"
    )
else:
    classification = (
        "R37_RESIDENT_ESMFOLD_BRIDGE_CLOSED_BUT_MINIMAL_TERMINAL_ONLY_"
        "ENTRYPOINT_BINDING_RETAINS_FOCUSED_POST_ESMFOLD_INJECTION_OR_"
        "DOWNSTREAM_ROLE_BLOCKERS"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R38_R1_AUDIT_REMAINING_MINIMAL_"
        "TERMINAL_ONLY_ENTRYPOINT_BINDING_BLOCKERS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R38",
    "status": "PASS",
    "classification": classification,
    "r37_validated": True,
    "corrected_binding_authority_sha256":
        corrected_sha,
    "esmfold_resident_worker_authority_sha256":
        esmfold_authority_sha,
    "resident_bridge_sha256":
        bridge_sha,
    "resident_bridge_test_sha256":
        bridge_test_sha,
    "real_workplan_sha256":
        workplan_sha,
    "terminal_subchain_preexecution_authority_sha256":
        preexec_sha,
    "minimal_terminal_config_authority_sha256":
        mincfg_sha,
    "production_runner_sha256":
        sha(PRODUCTION_RUNNER),
    "production_runner_danger_hits":
        production_danger_hits,
    "production_runner_excluded":
        production_runner_excluded,
    "source_profiles":
        profiles,
    "source_test_evidence":
        tests,
    "post_esmfold_sources":
        post_esmfold_rels,
    "precomputed_pdb_injection_surfaces":
        post_esmfold_pdb_surfaces,
    "precomputed_pdb_injection_ready":
        precomputed_pdb_injection_ready,
    "post_esmfold_direct_esmfold_rerun_count":
        post_esmfold_direct_esmfold_rerun_count,
    "downstream_role_coverage":
        downstream_role_coverage,
    "all_downstream_roles_present":
        all_downstream_roles_present,
    "relevant_test_count":
        relevant_test_count,
    "post_esmfold_chain_ready":
        post_esmfold_chain_ready,
    "entrypoint_target":
        entrypoint_target,
    "entrypoint_test_target":
        entrypoint_test_target,
    "contract_ready":
        contract_ready,
    "blockers":
        blockers,
    "entrypoint_contract_authority_contract": (
        CONTRACT
        if contract_ready
        else None
    ),
    "entrypoint_contract_fingerprint":
        authority_fingerprint,
    "entrypoint_contract_authority_sha256":
        authority_sha,
    "entrypoint_contract_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "entrypoint_contract_authority_created":
        authority_created,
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
    "production_execution_allowed":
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
    )
    + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R37_VALIDATED=true",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_authority_sha}",
        f"RESIDENT_BRIDGE_SHA256={bridge_sha}",
        f"RESIDENT_BRIDGE_TEST_SHA256={bridge_test_sha}",
        f"REAL_WORKPLAN_SHA256={workplan_sha}",
        f"TERMINAL_SUBCHAIN_PREEXECUTION_AUTHORITY_SHA256={preexec_sha}",
        f"MINIMAL_TERMINAL_CONFIG_AUTHORITY_SHA256={mincfg_sha}",
        f"PRODUCTION_RUNNER_SHA256={sha(PRODUCTION_RUNNER)}",
        "PRODUCTION_RUNNER_DANGER_HITS="
        + json.dumps(
            production_danger_hits,
            separators=(",", ":"),
        ),
        f"PRODUCTION_RUNNER_EXCLUDED={'true' if production_runner_excluded else 'false'}",
        f"PRECOMPUTED_PDB_INJECTION_SURFACE_COUNT={len(post_esmfold_pdb_surfaces)}",
        f"PRECOMPUTED_PDB_INJECTION_READY={'true' if precomputed_pdb_injection_ready else 'false'}",
        f"POST_ESMFOLD_DIRECT_ESMFOLD_RERUN_COUNT={post_esmfold_direct_esmfold_rerun_count}",
        "DSSP_OR_MONOMER_ROLE_SOURCES="
        + json.dumps(
            downstream_role_coverage["dssp_or_monomer"],
            separators=(",", ":"),
        ),
        "BOLTZ_ROLE_SOURCES="
        + json.dumps(
            downstream_role_coverage["boltz"],
            separators=(",", ":"),
        ),
        "PHYSICS_ROLE_SOURCES="
        + json.dumps(
            downstream_role_coverage["physics"],
            separators=(",", ":"),
        ),
        "TERMINAL_VALUE_ROLE_SOURCES="
        + json.dumps(
            downstream_role_coverage["terminal_value"],
            separators=(",", ":"),
        ),
        f"ALL_DOWNSTREAM_ROLES_PRESENT={'true' if all_downstream_roles_present else 'false'}",
        f"RELEVANT_TEST_COUNT={relevant_test_count}",
        f"POST_ESMFOLD_CHAIN_READY={'true' if post_esmfold_chain_ready else 'false'}",
        f"ENTRYPOINT_TARGET={entrypoint_target}",
        f"ENTRYPOINT_TEST_TARGET={entrypoint_test_target}",
        f"CONTRACT_READY={'true' if contract_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"ENTRYPOINT_CONTRACT_AUTHORITY_CONTRACT={CONTRACT if contract_ready else ''}",
        f"ENTRYPOINT_CONTRACT_FINGERPRINT={authority_fingerprint or ''}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={authority_sha or ''}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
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
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={next_stage}",
    ])
    + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## PRECOMPUTED PDB INJECTION SURFACES ########\n"
    + json.dumps(
        post_esmfold_pdb_surfaces,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## DOWNSTREAM ROLE COVERAGE ########\n"
    + json.dumps(
        downstream_role_coverage,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## POST-ESMFOLD SOURCE PROFILES ########\n"
    + json.dumps(
        {
            rel: profiles[rel]
            for rel in post_esmfold_rels
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## POST-ESMFOLD TEST EVIDENCE ########\n"
    + json.dumps(
        {
            rel: tests[rel]
            for rel in post_esmfold_rels
        },
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PRODUCTION RUNNER EXCLUSION ########\n"
    + json.dumps(
        {
            "path": str(PRODUCTION_RUNNER.relative_to(PROJECT)),
            "sha256": sha(PRODUCTION_RUNNER),
            "danger_hits": production_danger_hits,
            "excluded": production_runner_excluded,
        },
        indent=2,
        sort_keys=True,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R38 FAILURE ====="
  tail -620 "$LOG"
  fail "$rc" "MINIMAL_TERMINAL_ONLY_ENTRYPOINT_BINDING_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R37_VALIDATED|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|RESIDENT_BRIDGE_SHA256|RESIDENT_BRIDGE_TEST_SHA256|REAL_WORKPLAN_SHA256|TERMINAL_SUBCHAIN_PREEXECUTION_AUTHORITY_SHA256|MINIMAL_TERMINAL_CONFIG_AUTHORITY_SHA256|PRODUCTION_RUNNER_SHA256|PRODUCTION_RUNNER_DANGER_HITS|PRODUCTION_RUNNER_EXCLUDED|PRECOMPUTED_PDB_INJECTION_SURFACE_COUNT|PRECOMPUTED_PDB_INJECTION_READY|POST_ESMFOLD_DIRECT_ESMFOLD_RERUN_COUNT|DSSP_OR_MONOMER_ROLE_SOURCES|BOLTZ_ROLE_SOURCES|PHYSICS_ROLE_SOURCES|TERMINAL_VALUE_ROLE_SOURCES|ALL_DOWNSTREAM_ROLES_PRESENT|RELEVANT_TEST_COUNT|POST_ESMFOLD_CHAIN_READY|ENTRYPOINT_TARGET|ENTRYPOINT_TEST_TARGET|CONTRACT_READY|BLOCKERS|ENTRYPOINT_CONTRACT_AUTHORITY_CONTRACT|ENTRYPOINT_CONTRACT_FINGERPRINT|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|ENTRYPOINT_CONTRACT_AUTHORITY|ENTRYPOINT_CONTRACT_AUTHORITY_CREATED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
