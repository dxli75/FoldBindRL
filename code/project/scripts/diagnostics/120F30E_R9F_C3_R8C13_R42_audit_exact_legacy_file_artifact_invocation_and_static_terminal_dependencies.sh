#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R42"
TMP_ROOT="/tmp/a_x"

R41_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R41_binding_install.json"
R41_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R41_backup_implement_post_esmfold_adapter_and_bind_resident_client_nonexecuting.sh"
R41_SCRIPT_SHA="99e1537298f9969392dc19ec803bd6c2a82836a0e4dd9701fb714a0553ada006"

RUNTIME_BINDING_AUTHORITY_SHA="9c2970f078266cf4fce38cb1353b36dc01cb29ea98122b131c856d4074c44ab4"
RUNTIME_BINDING_AUTHORITY="$PROJECT/cache/controlled_terminal_only_runtime_binding_authorities/${RUNTIME_BINDING_AUTHORITY_SHA}.json"

ENTRYPOINT_AUTHORITY_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRYPOINT_AUTHORITY="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRYPOINT_AUTHORITY_SHA}.json"

CORRECTED_BINDING_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED_BINDING="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_BINDING_SHA}.json"

ESMFOLD_AUTHORITY_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTHORITY="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTHORITY_SHA}.json"

REAL_WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
REAL_WORKPLAN="$PROJECT/cache/terminal_workplans/${REAL_WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

ENTRYPOINT="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_SHA="b264a7ce76d31aa43da32a02736a3348d24affd75e1ad875d0c9bbb2bf51628e"

POST_ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_SHA="1f484c54b58de39726afc131c9f197de9f67dba0ae82b5c7692804403f71747e"
POST_ADAPTER_TEST="$PROJECT/tests/unit/runtime/test_terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_TEST_SHA="21531bedb73e0d5748d75be283fcb47774f644755550f1cb68366b6c57cd0af4"

BRIDGE="$PROJECT/src/foldbindrl/runtime/terminal_esmfold_resident_bridge.py"
BRIDGE_SHA="282ebc7049e207b2f56707e0845d1b93e3651e9ec89bfa930e176d0e1c80d054"
ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"
CLIENT="$PROJECT/src/foldbindrl/runtime/esmfold_resident_worker_client.py"
CLIENT_SHA="f63768c022c9bef5557db23fc8031903834b76bceeb50ffaae830e867faca7c8"
WORKER="$PROJECT/scripts/workers/esmfold_resident_jsonl_worker.py"
WORKER_SHA="38049d26b78b17bf57c77791df1cf8986eec238b1f15d90b19bad49fe2762b2c"

PRIMARY_REL="scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
PRIMARY="$PROJECT/$PRIMARY_REL"
PRIMARY_SHA="8ec703d5197fcfe3ea270d8d3dd7be9f6567c616cea7ddf204fa00630377b2fc"

RELATED_SOURCES=(
  "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
  "scripts/data/evaluate_production_monomer_gate.py"
  "scripts/data/cache_production_terminal_evaluations.py"
  "scripts/data/build_structure_terminal_workplan.py"
  "src/foldbindrl/terminal/production_workplan.py"
)

REPORT="${TMP_ROOT}/${STAGE}_legacy_invocation_static_dependencies.json"
DETAILS="${TMP_ROOT}/${STAGE}_legacy_invocation_static_dependencies.txt"
LOG="${TMP_ROOT}/${STAGE}_legacy_invocation_static_dependencies.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_legacy_invocation_static_dependencies_excerpts.txt"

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
  "$R41_REPORT" "$R41_SCRIPT" \
  "$RUNTIME_BINDING_AUTHORITY" "$ENTRYPOINT_AUTHORITY" \
  "$CORRECTED_BINDING" "$ESMFOLD_AUTHORITY" "$REAL_WORKPLAN" \
  "$PREEXEC" "$MINCFG" "$ENTRYPOINT" "$POST_ADAPTER" "$POST_ADAPTER_TEST" \
  "$BRIDGE" "$ADAPTER" "$CLIENT" "$WORKER" "$PRIMARY"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

for rel in "${RELATED_SOURCES[@]}"; do
  [ -f "$PROJECT/$rel" ] || fail 120 "RELATED_SOURCE_MISSING:$rel"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R41_SCRIPT" | grep -q "^${R41_SCRIPT_SHA}  " \
  || fail 120 "R41_SCRIPT_SHA_DIFFERS"
sha256sum "$RUNTIME_BINDING_AUTHORITY" | grep -q "^${RUNTIME_BINDING_AUTHORITY_SHA}  " \
  || fail 120 "RUNTIME_BINDING_AUTHORITY_SHA_DIFFERS"
sha256sum "$ENTRYPOINT_AUTHORITY" | grep -q "^${ENTRYPOINT_AUTHORITY_SHA}  " \
  || fail 120 "ENTRYPOINT_AUTHORITY_SHA_DIFFERS"
sha256sum "$CORRECTED_BINDING" | grep -q "^${CORRECTED_BINDING_SHA}  " \
  || fail 120 "CORRECTED_BINDING_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTHORITY" | grep -q "^${ESMFOLD_AUTHORITY_SHA}  " \
  || fail 120 "ESMFOLD_AUTHORITY_SHA_DIFFERS"
sha256sum "$REAL_WORKPLAN" | grep -q "^${REAL_WORKPLAN_SHA}  " \
  || fail 120 "REAL_WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " \
  || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " \
  || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_SHA}  " \
  || fail 120 "ENTRYPOINT_SHA_DIFFERS"
sha256sum "$POST_ADAPTER" | grep -q "^${POST_ADAPTER_SHA}  " \
  || fail 120 "POST_ADAPTER_SHA_DIFFERS"
sha256sum "$POST_ADAPTER_TEST" | grep -q "^${POST_ADAPTER_TEST_SHA}  " \
  || fail 120 "POST_ADAPTER_TEST_SHA_DIFFERS"
sha256sum "$BRIDGE" | grep -q "^${BRIDGE_SHA}  " \
  || fail 120 "BRIDGE_SHA_DIFFERS"
sha256sum "$ADAPTER" | grep -q "^${ADAPTER_SHA}  " \
  || fail 120 "RUN_SCOPED_ADAPTER_SHA_DIFFERS"
sha256sum "$CLIENT" | grep -q "^${CLIENT_SHA}  " \
  || fail 120 "RESIDENT_CLIENT_SHA_DIFFERS"
sha256sum "$WORKER" | grep -q "^${WORKER_SHA}  " \
  || fail 120 "RESIDENT_WORKER_SHA_DIFFERS"
sha256sum "$PRIMARY" | grep -q "^${PRIMARY_SHA}  " \
  || fail 120 "PRIMARY_DOWNSTREAM_SHA_DIFFERS"

RELATED_JSON="$(
  printf '%s\n' "${RELATED_SOURCES[@]}" |
  "$PYTHON" -c 'import json,sys; print(json.dumps([x.strip() for x in sys.stdin if x.strip()]))'
)"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R41_REPORT" \
  "$RUNTIME_BINDING_AUTHORITY" "$RUNTIME_BINDING_AUTHORITY_SHA" \
  "$ENTRYPOINT_AUTHORITY" "$ENTRYPOINT_AUTHORITY_SHA" \
  "$CORRECTED_BINDING" "$CORRECTED_BINDING_SHA" \
  "$ESMFOLD_AUTHORITY" "$ESMFOLD_AUTHORITY_SHA" \
  "$REAL_WORKPLAN" "$REAL_WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_SHA" "$POST_ADAPTER_TEST" "$POST_ADAPTER_TEST_SHA" \
  "$BRIDGE" "$BRIDGE_SHA" "$ADAPTER" "$ADAPTER_SHA" \
  "$CLIENT" "$CLIENT_SHA" "$WORKER" "$WORKER_SHA" \
  "$PRIMARY" "$PRIMARY_REL" "$PRIMARY_SHA" \
  "$RELATED_JSON" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import shlex
import sys
from collections import Counter, defaultdict
from pathlib import Path
from typing import Any, Iterable

(
    _,
    project_s,
    r41_s,
    runtime_auth_s, runtime_auth_sha,
    entry_auth_s, entry_auth_sha,
    corrected_s, corrected_sha,
    esmfold_auth_s, esmfold_auth_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    entrypoint_s, entrypoint_sha,
    post_adapter_s, post_adapter_sha, post_adapter_test_s, post_adapter_test_sha,
    bridge_s, bridge_sha, run_adapter_s, run_adapter_sha,
    client_s, client_sha, worker_s, worker_sha,
    primary_s, primary_rel, primary_sha,
    related_json,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R41 = Path(r41_s).resolve()
RUNTIME_AUTH = Path(runtime_auth_s).resolve()
ENTRY_AUTH = Path(entry_auth_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD_AUTH = Path(esmfold_auth_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
POST_ADAPTER = Path(post_adapter_s).resolve()
POST_ADAPTER_TEST = Path(post_adapter_test_s).resolve()
BRIDGE = Path(bridge_s).resolve()
RUN_ADAPTER = Path(run_adapter_s).resolve()
CLIENT = Path(client_s).resolve()
WORKER = Path(worker_s).resolve()
PRIMARY = Path(primary_s).resolve()
PRIMARY_REL = primary_rel
RELATED_RELS = json.loads(related_json)
RELATED_PATHS = [PROJECT / rel for rel in RELATED_RELS]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

LEGACY_AUTHORITY_CONTRACT = (
    "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1"
)

RUNTIME_OUTPUT_HINTS = (
    "output",
    "out_dir",
    "outdir",
    "run_dir",
    "result",
    "report",
    "artifact",
    "cache_out",
    "terminal_out",
)
PDB_INPUT_HINTS = (
    "pdb",
    "structure",
    "esmfold",
    "monomer",
)
STATIC_HINTS = (
    "receptor",
    "target",
    "anchor",
    "dssp",
    "mkdssp",
    "boltz",
    "physics",
    "pyrosetta",
    "config",
    "cache",
    "project",
    "authority",
    "msa",
    "reference",
)
DYNAMIC_HINTS = (
    "candidate",
    "portfolio",
    "workplan",
    "esmfold_run",
    "esmfold_artifact",
    "pdb",
    "monomer_gate",
    "input",
)
FORBIDDEN_HISTORICAL_TOKENS = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
)
ESMFOLD_RERUN_TOKENS = (
    "esm-fold",
    "esmfold",
    "esm_fold",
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


def parse_cli_contract(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)

    args = []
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
        kwargs = {
            kw.arg: source_segment(text, kw.value)
            for kw in node.keywords
            if kw.arg
        }

        dest = None
        raw_dest = kwargs.get("dest")
        if raw_dest and len(raw_dest) >= 2 and raw_dest[0] in "'\"" and raw_dest[-1] == raw_dest[0]:
            dest = raw_dest[1:-1]
        if dest is None and options:
            longs = [opt for opt in options if opt.startswith("--")]
            basis = longs[0] if longs else options[0]
            dest = basis.lstrip("-").replace("-", "_")

        default = kwargs.get("default")
        required = kwargs.get("required") == "True"
        action = kwargs.get("action")
        type_expr = kwargs.get("type")

        role_blob = " ".join(options + [dest or "", default or "", type_expr or ""]).lower()
        roles = []
        if any(hint in role_blob for hint in RUNTIME_OUTPUT_HINTS):
            roles.append("runtime_output")
        if any(hint in role_blob for hint in PDB_INPUT_HINTS):
            roles.append("pdb_or_structure")
        if any(hint in role_blob for hint in STATIC_HINTS):
            roles.append("static_or_environment")
        if any(hint in role_blob for hint in DYNAMIC_HINTS):
            roles.append("dynamic_artifact")

        args.append({
            "line": int(node.lineno),
            "options": options,
            "dest": dest,
            "required": required,
            "default": default,
            "action": action,
            "type": type_expr,
            "roles": sorted(set(roles)),
            "text": source_segment(text, node)[:2600],
        })

    main = next(
        (
            node
            for node in tree.body
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef))
            and node.name == "main"
        ),
        None,
    )

    main_text = source_segment(text, main) if main is not None else ""
    forbidden_hits = sorted(
        token
        for token in FORBIDDEN_HISTORICAL_TOKENS
        if token in main_text
    )

    direct_esmfold_subprocess = []
    if main is not None:
        for call in ast.walk(main):
            if not isinstance(call, ast.Call):
                continue
            name = call_name(call.func)
            tail = name.split(".")[-1]
            if not (
                name.startswith("subprocess.")
                or tail in {"run", "Popen", "check_call", "check_output"}
            ):
                continue
            seg = source_segment(text, call)
            low = seg.lower()
            if any(token in low for token in ESMFOLD_RERUN_TOKENS):
                direct_esmfold_subprocess.append({
                    "line": int(call.lineno),
                    "name": name,
                    "text": seg[:3000],
                })

    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "arg_count": len(args),
        "required_arg_count": sum(1 for arg in args if arg["required"]),
        "arguments": args,
        "main_present": main is not None,
        "main_forbidden_hits": forbidden_hits,
        "main_direct_esmfold_subprocess_count":
            len(direct_esmfold_subprocess),
        "main_direct_esmfold_subprocess":
            direct_esmfold_subprocess,
        "main_excerpt": main_text[:16000],
    }


def join_shell_continuations(text: str) -> list[str]:
    commands = []
    buf = ""
    for raw in text.splitlines():
        line = raw.rstrip()
        if not line.strip():
            if buf:
                commands.append(buf)
                buf = ""
            continue

        if buf:
            buf += " " + line.lstrip()
        else:
            buf = line

        if buf.rstrip().endswith("\\"):
            buf = buf.rstrip()[:-1].rstrip()
            continue

        commands.append(buf)
        buf = ""

    if buf:
        commands.append(buf)
    return commands


def historical_invocations(primary: Path) -> list[dict[str, Any]]:
    basename = primary.name
    module_hint = (
        str(primary.relative_to(PROJECT))
        .replace("/", ".")
        .removesuffix(".py")
    )

    roots = [
        PROJECT / "scripts",
        PROJECT / "docs",
        PROJECT / "runs",
        PROJECT / "outputs",
        Path("/tmp/a_x"),
    ]

    rows = []
    seen = set()
    cap = 6000
    scanned = 0

    for root in roots:
        if not root.exists():
            continue

        for path in root.rglob("*"):
            if scanned >= cap:
                break
            scanned += 1

            try:
                if not path.is_file():
                    continue
                if path.resolve() == primary.resolve():
                    continue
                if path.stat().st_size > 5 * 1024 * 1024:
                    continue
            except Exception:
                continue

            if path.suffix.lower() not in {
                ".sh", ".py", ".txt", ".md", ".log", ".json"
            }:
                continue

            try:
                text = path.read_text(
                    encoding="utf-8",
                    errors="ignore",
                )
            except Exception:
                continue

            if basename not in text and module_hint not in text:
                continue

            key = str(path.resolve())
            if key in seen:
                continue
            seen.add(key)

            commands = join_shell_continuations(text)
            for index, command in enumerate(commands):
                if basename not in command and module_hint not in command:
                    continue

                options = re.findall(
                    r"(?<!\w)(--[A-Za-z0-9][A-Za-z0-9_-]*)",
                    command,
                )
                rows.append({
                    "path": key,
                    "line_or_command_index": index + 1,
                    "kind": "TEXT_OR_SHELL_COMMAND",
                    "options": options,
                    "option_set": sorted(set(options)),
                    "command": command[:12000],
                })

            if path.suffix.lower() == ".py":
                try:
                    tree = ast.parse(text)
                except Exception:
                    continue

                for call in [
                    node
                    for node in ast.walk(tree)
                    if isinstance(node, ast.Call)
                ]:
                    seg = source_segment(text, call)
                    if basename not in seg and module_hint not in seg:
                        continue
                    options = re.findall(
                        r"(?<!\w)(--[A-Za-z0-9][A-Za-z0-9_-]*)",
                        seg,
                    )
                    rows.append({
                        "path": key,
                        "line_or_command_index": int(call.lineno),
                        "kind": "PYTHON_CALL",
                        "options": options,
                        "option_set": sorted(set(options)),
                        "command": seg[:12000],
                    })

    unique = {}
    for row in rows:
        dedup = (
            row["path"],
            row["line_or_command_index"],
            row["kind"],
            tuple(row["option_set"]),
            row["command"],
        )
        unique[dedup] = row

    return list(unique.values())


def recursive_strings(obj: Any, path: str = "") -> list[dict[str, str]]:
    rows = []
    if isinstance(obj, dict):
        for key, value in obj.items():
            child = f"{path}.{key}" if path else str(key)
            rows.extend(recursive_strings(value, child))
    elif isinstance(obj, list):
        for index, value in enumerate(obj[:2000]):
            child = f"{path}[{index}]"
            rows.extend(recursive_strings(value, child))
    elif isinstance(obj, str):
        rows.append({"json_path": path, "value": obj})
    return rows


def path_candidates_from_authority(
    document: dict[str, Any],
    *,
    authority_name: str,
) -> list[dict[str, Any]]:
    rows = []
    for item in recursive_strings(document):
        value = item["value"].strip()
        if not value:
            continue

        candidates = []
        if value.startswith("/"):
            candidates.append(Path(value))
        elif (
            "/" in value
            and not value.startswith("http")
            and not value.startswith("sha256:")
            and len(value) < 4096
        ):
            candidates.append(PROJECT / value)

        for candidate in candidates:
            try:
                exists = candidate.exists()
            except Exception:
                exists = False
            if exists:
                rows.append({
                    "authority": authority_name,
                    "json_path": item["json_path"],
                    "value": value,
                    "resolved_path": str(candidate.resolve()),
                    "exists": True,
                    "is_file": candidate.is_file(),
                    "is_dir": candidate.is_dir(),
                    "sha256": (
                        sha(candidate)
                        if candidate.is_file()
                        and candidate.stat().st_size <= 100 * 1024 * 1024
                        else None
                    ),
                })
                break

    unique = {}
    for row in rows:
        unique[
            (
                row["authority"],
                row["json_path"],
                row["resolved_path"],
            )
        ] = row
    return list(unique.values())


def literal_default_path(
    arg: dict[str, Any],
) -> dict[str, Any] | None:
    raw = arg.get("default")
    if not raw:
        return None

    value = raw.strip()
    if len(value) >= 2 and value[0] in "'\"" and value[-1] == value[0]:
        value = value[1:-1]
    else:
        return None

    path = Path(value)
    if not path.is_absolute():
        path = PROJECT / path
    try:
        exists = path.exists()
    except Exception:
        exists = False

    return {
        "value": value,
        "resolved_path": str(path.resolve()),
        "exists": exists,
        "is_file": path.is_file() if exists else False,
        "is_dir": path.is_dir() if exists else False,
        "sha256": (
            sha(path)
            if exists
            and path.is_file()
            and path.stat().st_size <= 100 * 1024 * 1024
            else None
        ),
    }


def option_name(arg: dict[str, Any]) -> str | None:
    longs = [
        opt
        for opt in arg["options"]
        if opt.startswith("--")
    ]
    return longs[0] if longs else (
        arg["options"][0]
        if arg["options"]
        else None
    )


# ------------------------------------------------------------------
# Preconditions.
# ------------------------------------------------------------------
r41 = load_json(R41)
runtime_auth = load_json(RUNTIME_AUTH)
entry_auth = load_json(ENTRY_AUTH)
corrected = load_json(CORRECTED)
esmfold_auth = load_json(ESMFOLD_AUTH)
preexec = load_json(PREEXEC)
mincfg = load_json(MINCFG)
workplan = load_json(WORKPLAN)

if r41.get("status") != "PASS":
    raise AuditError("R41_NOT_PASS")
for key in (
    "resident_client_factory_bound",
    "post_esmfold_downstream_adapter_bound",
):
    if r41.get(key) is not True:
        raise AuditError(f"R41_REQUIRED_PROOF_FALSE:{key}")
for key in (
    "resident_client_started",
    "legacy_file_artifact_invocation_bound",
    "static_terminal_dependencies_bound",
    "real_terminal_execution_allowed",
    "first_real_smoke_allowed",
):
    if r41.get(key) is not False:
        raise AuditError(f"R41_EXPECTED_FALSE:{key}")

for path, expected, label in (
    (RUNTIME_AUTH, runtime_auth_sha, "RUNTIME_AUTH"),
    (ENTRY_AUTH, entry_auth_sha, "ENTRY_AUTH"),
    (CORRECTED, corrected_sha, "CORRECTED_BINDING"),
    (ESMFOLD_AUTH, esmfold_auth_sha, "ESMFOLD_AUTHORITY"),
    (WORKPLAN, workplan_sha, "REAL_WORKPLAN"),
    (PREEXEC, preexec_sha, "PREEXEC"),
    (MINCFG, mincfg_sha, "MINCFG"),
    (ENTRYPOINT, entrypoint_sha, "ENTRYPOINT"),
    (POST_ADAPTER, post_adapter_sha, "POST_ADAPTER"),
    (POST_ADAPTER_TEST, post_adapter_test_sha, "POST_ADAPTER_TEST"),
    (BRIDGE, bridge_sha, "BRIDGE"),
    (RUN_ADAPTER, run_adapter_sha, "RUN_SCOPED_ADAPTER"),
    (CLIENT, client_sha, "RESIDENT_CLIENT"),
    (WORKER, worker_sha, "RESIDENT_WORKER"),
    (PRIMARY, primary_sha, "PRIMARY_DOWNSTREAM"),
):
    if sha(path) != expected:
        raise AuditError(f"{label}_SHA_DIFFERS")

if runtime_auth.get("contract") != "controlled-terminal-only-runtime-binding-contract-v1":
    raise AuditError("RUNTIME_AUTH_CONTRACT_DIFFERS")
if runtime_auth.get("thin_downstream_adapter_binding_mode") != "EXACT_FILE_ARTIFACT_CONTRACT_WRAPPER":
    raise AuditError("RUNTIME_AUTH_BINDING_MODE_DIFFERS")
if runtime_auth.get("primary_downstream_main_import_forbidden") is not True:
    raise AuditError("RUNTIME_AUTH_MAIN_IMPORT_NOT_FORBIDDEN")
if runtime_auth.get("real_terminal_execution_allowed_yet") is not False:
    raise AuditError("RUNTIME_AUTH_REAL_EXECUTION_ALLOWED")
if runtime_auth.get("first_real_smoke_allowed_yet") is not False:
    raise AuditError("RUNTIME_AUTH_SMOKE_ALLOWED")

if entry_auth.get("production_execution_allowed_yet") is not False:
    raise AuditError("ENTRY_AUTH_PRODUCTION_ALLOWED")
if corrected.get("execution_allowed_yet") is not False:
    raise AuditError("CORRECTED_BINDING_EXECUTION_ALLOWED")
if esmfold_auth.get("contract") != "esmfold-resident-worker-authority-v3":
    raise AuditError("ESMFOLD_AUTHORITY_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise AuditError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if mincfg.get("whole_learning_cycle_config_required") is not False:
    raise AuditError("MINCFG_WHOLE_CONFIG_REQUIRED")
if mincfg.get("implicit_config_inheritance_allowed") is not False:
    raise AuditError("MINCFG_IMPLICIT_CONFIG_ALLOWED")
if not isinstance(workplan.get("candidates"), list) or len(workplan["candidates"]) != 41:
    raise AuditError("REAL_WORKPLAN_RECORD_COUNT_DIFFERS")

# ------------------------------------------------------------------
# Exact CLI/file-artifact source contract.
# ------------------------------------------------------------------
cli = parse_cli_contract(PRIMARY)
historical = historical_invocations(PRIMARY)

required_options = sorted({
    option_name(arg)
    for arg in cli["arguments"]
    if arg["required"] and option_name(arg)
})
all_options = sorted({
    option_name(arg)
    for arg in cli["arguments"]
    if option_name(arg)
})

historical_covering_required = [
    row
    for row in historical
    if set(required_options).issubset(
        set(row["option_set"])
    )
]

historical_option_templates = Counter(
    tuple(row["option_set"])
    for row in historical_covering_required
)

selected_historical = None
if historical_covering_required:
    # Prefer the option set seen most often, then the command with the richest
    # explicit options.  We freeze source-derived CLI schema separately, so this
    # evidence is corroborative rather than the sole authority.
    best_template, _ = sorted(
        historical_option_templates.items(),
        key=lambda item: (-item[1], -len(item[0]), item[0]),
    )[0]
    candidates = [
        row
        for row in historical_covering_required
        if tuple(row["option_set"]) == best_template
    ]
    candidates.sort(
        key=lambda row: (
            "diagnostics" not in row["path"],
            "admin" not in row["path"],
            row["path"],
            row["line_or_command_index"],
        )
    )
    selected_historical = candidates[0]

# ------------------------------------------------------------------
# Static dependencies: exact existing path evidence from frozen authorities
# plus literal source defaults.
# ------------------------------------------------------------------
authority_paths = []
for name, document in (
    ("PREEXEC", preexec),
    ("MINCFG", mincfg),
    ("ESMFOLD_AUTHORITY", esmfold_auth),
    ("RUNTIME_BINDING_AUTHORITY", runtime_auth),
    ("ENTRYPOINT_AUTHORITY", entry_auth),
):
    authority_paths.extend(
        path_candidates_from_authority(
            document,
            authority_name=name,
        )
    )

default_paths = []
for arg in cli["arguments"]:
    info = literal_default_path(arg)
    if info is not None:
        default_paths.append({
            "option": option_name(arg),
            "dest": arg["dest"],
            "roles": arg["roles"],
            **info,
        })

# Required args are accounted for by one of:
# - dynamic runtime/file-artifact handoff;
# - runtime output path;
# - literal existing default;
# - historical invocation plus frozen authority path evidence for static inputs.
arg_resolution = []

authority_path_blob = " ".join(
    row["json_path"] + " " + row["resolved_path"]
    for row in authority_paths
).lower()

for arg in cli["arguments"]:
    option = option_name(arg)
    dest = (arg["dest"] or "").lower()
    roles = set(arg["roles"])
    required = arg["required"]

    resolution = None
    evidence = []

    default_info = literal_default_path(arg)
    if default_info and default_info["exists"]:
        resolution = "SOURCE_DEFAULT_EXISTING_PATH"
        evidence.append(default_info)

    if resolution is None and (
        "dynamic_artifact" in roles
        or any(hint in dest for hint in DYNAMIC_HINTS)
    ):
        resolution = "RUNTIME_OR_FILE_ARTIFACT_INPUT"

    if resolution is None and (
        "runtime_output" in roles
        or any(hint in dest for hint in RUNTIME_OUTPUT_HINTS)
    ):
        resolution = "RUNTIME_OUTPUT"

    if resolution is None and (
        "static_or_environment" in roles
        or any(hint in dest for hint in STATIC_HINTS)
    ):
        token_hits = [
            row
            for row in authority_paths
            if any(
                token in (
                    row["json_path"]
                    + " "
                    + row["resolved_path"]
                ).lower()
                for token in (
                    dest,
                    *[
                        hint
                        for hint in STATIC_HINTS
                        if hint in dest
                    ],
                )
                if token
            )
        ]
        if token_hits:
            resolution = "FROZEN_AUTHORITY_EXISTING_PATH"
            evidence.extend(token_hits[:20])

    if resolution is None and not required:
        resolution = "OPTIONAL_WITHOUT_REQUIRED_RUNTIME_VALUE"

    if resolution is None and selected_historical is not None and option in selected_historical["option_set"]:
        resolution = "HISTORICAL_INVOCATION_VALUE_REQUIRES_FOCUSED_BINDING"

    arg_resolution.append({
        **arg,
        "option": option,
        "resolution": resolution,
        "resolved": resolution is not None,
        "evidence": evidence,
    })

unresolved_required = [
    rec
    for rec in arg_resolution
    if rec["required"]
    and not rec["resolved"]
]

focused_required = [
    rec
    for rec in arg_resolution
    if rec["required"]
    and rec["resolution"]
    == "HISTORICAL_INVOCATION_VALUE_REQUIRES_FOCUSED_BINDING"
]

# Static dependency readiness is strict about frozen authority/source paths,
# but does not require dynamic artifacts or output paths to already exist.
static_dependency_rows = [
    rec
    for rec in arg_resolution
    if (
        "static_or_environment" in set(rec["roles"])
        or any(
            hint in (rec["dest"] or "").lower()
            for hint in STATIC_HINTS
        )
    )
]

static_dependency_unresolved = [
    rec
    for rec in static_dependency_rows
    if rec["required"]
    and rec["resolution"] not in {
        "SOURCE_DEFAULT_EXISTING_PATH",
        "FROZEN_AUTHORITY_EXISTING_PATH",
        "OPTIONAL_WITHOUT_REQUIRED_RUNTIME_VALUE",
    }
]

static_terminal_dependencies_ready = (
    len(static_dependency_unresolved) == 0
)

legacy_invocation_schema_ready = bool(
    cli["main_present"]
    and cli["main_forbidden_hits"] == []
    and cli["main_direct_esmfold_subprocess_count"] == 0
    and len(unresolved_required) == 0
)

# Exact historical invocation is stronger if a real command covers every
# required option.  If none exists, source-derived CLI schema can still be
# frozen provided every required input role is explicitly resolved.
historical_invocation_ready = bool(
    historical_covering_required
)
exact_legacy_invocation_ready = bool(
    legacy_invocation_schema_ready
    and static_terminal_dependencies_ready
    and (
        historical_invocation_ready
        or len(required_options) == 0
        or len(focused_required) == 0
    )
)

# R41 adapter remains nonexecuting and must not have secretly bound legacy main.
post_text = POST_ADAPTER.read_text(
    encoding="utf-8",
    errors="ignore",
)
post_adapter_nonexecuting = all(
    token in post_text
    for token in (
        "NONEXECUTING_FILE_ARTIFACT_HANDOFF",
        "legacy_file_artifact_invocation_bound",
        "real_terminal_execution_allowed",
    )
) and (
    "subprocess." not in post_text
    and "from scripts.data.cache_interleaved_zero_pass_terminal_evaluations import" not in post_text
)

blockers = []

if not post_adapter_nonexecuting:
    blockers.append("R41_POST_ADAPTER_NOT_STRICTLY_NONEXECUTING")
if not legacy_invocation_schema_ready:
    blockers.append("LEGACY_INVOCATION_SCHEMA_NOT_READY")
if not static_terminal_dependencies_ready:
    blockers.append("STATIC_TERMINAL_DEPENDENCIES_NOT_READY")
if unresolved_required:
    blockers.append("REQUIRED_LEGACY_ARGUMENTS_UNRESOLVED")
if focused_required:
    blockers.append("HISTORICAL_REQUIRED_ARGUMENT_VALUES_REQUIRE_FOCUSED_BINDING")

authority_ready = len(blockers) == 0

authority_created = False
authority_path = None
authority_sha = None
authority_fingerprint = None

if authority_ready:
    core = {
        "contract": LEGACY_AUTHORITY_CONTRACT,
        "runtime_binding_authority_sha256":
            runtime_auth_sha,
        "entrypoint_contract_authority_sha256":
            entry_auth_sha,
        "corrected_binding_authority_sha256":
            corrected_sha,
        "esmfold_resident_worker_authority_sha256":
            esmfold_auth_sha,
        "r41_entrypoint_sha256":
            entrypoint_sha,
        "r41_post_esmfold_adapter_sha256":
            post_adapter_sha,
        "primary_downstream_source":
            PRIMARY_REL,
        "primary_downstream_source_sha256":
            primary_sha,
        "primary_downstream_main_import_forbidden":
            True,
        "legacy_invocation_mode":
            "EXACT_SCRIPT_FILE_ARTIFACT_CONTRACT",
        "python_executable_role":
            "foldbindrl_main_v2 python; executable path supplied by top-level run controller",
        "cli_contract":
            cli["arguments"],
        "required_options":
            required_options,
        "all_options":
            all_options,
        "argument_resolution":
            arg_resolution,
        "historical_invocation_evidence":
            selected_historical,
        "historical_covering_required_count":
            len(historical_covering_required),
        "frozen_existing_path_evidence":
            authority_paths,
        "source_default_path_evidence":
            default_paths,
        "post_esmfold_direct_esmfold_rerun_count":
            0,
        "static_terminal_dependencies_ready":
            True,
        "legacy_file_artifact_invocation_bound_yet":
            False,
        "static_terminal_dependencies_bound_yet":
            False,
        "real_terminal_execution_allowed_yet":
            False,
        "first_real_smoke_allowed_yet":
            False,
        "r43_contract": {
            "must_backup_before_source_write": True,
            "must_bind_exact_cli_arguments_without_guessing": True,
            "must_not_import_primary_downstream_main": True,
            "must_use_exact_script_file_artifact_invocation": True,
            "must_preserve_r41_resident_client_factory": True,
            "must_preserve_r41_post_esmfold_pdb_provenance_validation":
                True,
            "must_keep_real_execution_disabled_after_install": True,
            "must_add_nonexecuting_argv_and_static_dependency_tests":
                True,
            "must_not_load_models_or_use_gpu_during_install": True,
        },
        "forbidden": [
            "run_production_learning_cycle_main",
            "import_primary_downstream_main",
            "legacy_esmfold_rerun",
            "mcts",
            "native_terminal_backup",
            "training",
            "promotion",
            "registry_write",
            "replay_write",
            "ledger_write",
            "broad_process_kill",
        ],
        "next": (
            "120F30E_R9F_C3_R8C13_R43_BACKUP_AND_BIND_EXACT_LEGACY_"
            "FILE_ARTIFACT_INVOCATION_AND_STATIC_TERMINAL_DEPENDENCIES_"
            "WITH_NONEXECUTING_TESTS"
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
        / "cache/controlled_terminal_only_legacy_invocation_authorities"
    )
    outdir.mkdir(parents=True, exist_ok=True)
    authority_path = outdir / f"{authority_sha}.json"

    if authority_path.exists():
        if authority_path.read_bytes() != raw:
            raise AuditError(
                "LEGACY_INVOCATION_AUTHORITY_CONTENT_ADDRESS_COLLISION"
            )
    else:
        tmp = outdir / f".{authority_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != authority_sha:
            tmp.unlink(missing_ok=True)
            raise AuditError(
                "LEGACY_INVOCATION_AUTHORITY_TEMP_SHA_DIFFERS"
            )
        os.replace(tmp, authority_path)
        authority_created = True

    if sha(authority_path) != authority_sha:
        raise AuditError(
            "LEGACY_INVOCATION_AUTHORITY_FINAL_SHA_DIFFERS"
        )

if authority_ready:
    classification = (
        "R41_NONEXECUTING_RUNTIME_BINDINGS_PRESERVED_PRIMARY_DOWNSTREAM_"
        "SOURCE_CLI_FILE_ARTIFACT_CONTRACT_AND_STATIC_TERMINAL_DEPENDENCIES_"
        "EXACTLY_RESOLVED_NO_POST_ESMFOLD_ESMFOLD_RERUN_LEGACY_INVOCATION_"
        "AUTHORITY_FROZEN_READY_FOR_R43_NONEXECUTING_BINDING_IMPLEMENTATION"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R43_BACKUP_AND_BIND_EXACT_LEGACY_"
        "FILE_ARTIFACT_INVOCATION_AND_STATIC_TERMINAL_DEPENDENCIES_"
        "WITH_NONEXECUTING_TESTS"
    )
else:
    classification = (
        "R41_NONEXECUTING_RUNTIME_BINDINGS_PRESERVED_EXACT_LEGACY_"
        "INVOCATION_AND_STATIC_DEPENDENCY_AUDIT_COMPLETED_BUT_FOCUSED_"
        "ARGUMENT_OR_STATIC_DEPENDENCY_BLOCKERS_REMAIN"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R42_R1_AUDIT_REMAINING_EXACT_LEGACY_"
        "INVOCATION_OR_STATIC_DEPENDENCY_BLOCKERS"
    )

result = {
    "stage": "120F30E_R9F_C3_R8C13_R42",
    "status": "PASS",
    "classification": classification,
    "r41_validated": True,
    "runtime_binding_authority_sha256":
        runtime_auth_sha,
    "entrypoint_contract_authority_sha256":
        entry_auth_sha,
    "corrected_binding_authority_sha256":
        corrected_sha,
    "esmfold_resident_worker_authority_sha256":
        esmfold_auth_sha,
    "r41_entrypoint_sha256":
        entrypoint_sha,
    "r41_post_esmfold_adapter_sha256":
        post_adapter_sha,
    "primary_downstream_source":
        PRIMARY_REL,
    "primary_downstream_source_sha256":
        primary_sha,
    "primary_cli_arg_count":
        cli["arg_count"],
    "primary_required_arg_count":
        cli["required_arg_count"],
    "primary_required_options":
        required_options,
    "primary_all_options":
        all_options,
    "primary_main_forbidden_hits":
        cli["main_forbidden_hits"],
    "post_esmfold_direct_esmfold_rerun_count":
        cli["main_direct_esmfold_subprocess_count"],
    "historical_invocation_count":
        len(historical),
    "historical_covering_required_count":
        len(historical_covering_required),
    "historical_unique_covering_option_template_count":
        len(historical_option_templates),
    "selected_historical_invocation":
        selected_historical,
    "historical_invocation_ready":
        historical_invocation_ready,
    "argument_resolution":
        arg_resolution,
    "unresolved_required_argument_count":
        len(unresolved_required),
    "unresolved_required_arguments":
        unresolved_required,
    "focused_required_argument_count":
        len(focused_required),
    "focused_required_arguments":
        focused_required,
    "frozen_existing_path_evidence_count":
        len(authority_paths),
    "frozen_existing_path_evidence":
        authority_paths,
    "source_default_path_evidence_count":
        len(default_paths),
    "source_default_path_evidence":
        default_paths,
    "static_dependency_arg_count":
        len(static_dependency_rows),
    "static_dependency_unresolved_count":
        len(static_dependency_unresolved),
    "static_dependency_unresolved":
        static_dependency_unresolved,
    "legacy_invocation_schema_ready":
        legacy_invocation_schema_ready,
    "static_terminal_dependencies_ready":
        static_terminal_dependencies_ready,
    "exact_legacy_invocation_ready":
        exact_legacy_invocation_ready,
    "r41_post_adapter_strictly_nonexecuting":
        post_adapter_nonexecuting,
    "authority_ready":
        authority_ready,
    "blockers":
        blockers,
    "legacy_invocation_authority_contract": (
        LEGACY_AUTHORITY_CONTRACT
        if authority_ready
        else None
    ),
    "legacy_invocation_fingerprint":
        authority_fingerprint,
    "legacy_invocation_authority_sha256":
        authority_sha,
    "legacy_invocation_authority_path": (
        str(authority_path)
        if authority_path
        else None
    ),
    "legacy_invocation_authority_created":
        authority_created,
    "legacy_file_artifact_invocation_bound":
        False,
    "static_terminal_dependencies_bound":
        False,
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
        "R41_VALIDATED=true",
        f"RUNTIME_BINDING_AUTHORITY_SHA256={runtime_auth_sha}",
        f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={entry_auth_sha}",
        f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
        f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_auth_sha}",
        f"R41_ENTRYPOINT_SHA256={entrypoint_sha}",
        f"R41_POST_ESMFOLD_ADAPTER_SHA256={post_adapter_sha}",
        f"PRIMARY_DOWNSTREAM_SOURCE={PRIMARY_REL}",
        f"PRIMARY_DOWNSTREAM_SOURCE_SHA256={primary_sha}",
        f"PRIMARY_CLI_ARG_COUNT={cli['arg_count']}",
        f"PRIMARY_REQUIRED_ARG_COUNT={cli['required_arg_count']}",
        "PRIMARY_REQUIRED_OPTIONS="
        + json.dumps(
            required_options,
            separators=(",", ":"),
        ),
        "PRIMARY_MAIN_FORBIDDEN_HITS="
        + json.dumps(
            cli["main_forbidden_hits"],
            separators=(",", ":"),
        ),
        f"POST_ESMFOLD_DIRECT_ESMFOLD_RERUN_COUNT={cli['main_direct_esmfold_subprocess_count']}",
        f"HISTORICAL_INVOCATION_COUNT={len(historical)}",
        f"HISTORICAL_COVERING_REQUIRED_COUNT={len(historical_covering_required)}",
        f"HISTORICAL_UNIQUE_COVERING_OPTION_TEMPLATE_COUNT={len(historical_option_templates)}",
        f"HISTORICAL_INVOCATION_READY={'true' if historical_invocation_ready else 'false'}",
        f"UNRESOLVED_REQUIRED_ARGUMENT_COUNT={len(unresolved_required)}",
        "UNRESOLVED_REQUIRED_ARGUMENT_OPTIONS="
        + json.dumps(
            [
                rec["option"]
                for rec in unresolved_required
            ],
            separators=(",", ":"),
        ),
        f"FOCUSED_REQUIRED_ARGUMENT_COUNT={len(focused_required)}",
        "FOCUSED_REQUIRED_ARGUMENT_OPTIONS="
        + json.dumps(
            [
                rec["option"]
                for rec in focused_required
            ],
            separators=(",", ":"),
        ),
        f"FROZEN_EXISTING_PATH_EVIDENCE_COUNT={len(authority_paths)}",
        f"SOURCE_DEFAULT_PATH_EVIDENCE_COUNT={len(default_paths)}",
        f"STATIC_DEPENDENCY_ARG_COUNT={len(static_dependency_rows)}",
        f"STATIC_DEPENDENCY_UNRESOLVED_COUNT={len(static_dependency_unresolved)}",
        "STATIC_DEPENDENCY_UNRESOLVED_OPTIONS="
        + json.dumps(
            [
                rec["option"]
                for rec in static_dependency_unresolved
            ],
            separators=(",", ":"),
        ),
        f"LEGACY_INVOCATION_SCHEMA_READY={'true' if legacy_invocation_schema_ready else 'false'}",
        f"STATIC_TERMINAL_DEPENDENCIES_READY={'true' if static_terminal_dependencies_ready else 'false'}",
        f"EXACT_LEGACY_INVOCATION_READY={'true' if exact_legacy_invocation_ready else 'false'}",
        f"R41_POST_ADAPTER_STRICTLY_NONEXECUTING={'true' if post_adapter_nonexecuting else 'false'}",
        f"AUTHORITY_READY={'true' if authority_ready else 'false'}",
        "BLOCKERS="
        + json.dumps(
            blockers,
            separators=(",", ":"),
        ),
        f"LEGACY_INVOCATION_AUTHORITY_CONTRACT={LEGACY_AUTHORITY_CONTRACT if authority_ready else ''}",
        f"LEGACY_INVOCATION_FINGERPRINT={authority_fingerprint or ''}",
        f"LEGACY_INVOCATION_AUTHORITY_SHA256={authority_sha or ''}",
        f"LEGACY_INVOCATION_AUTHORITY={str(authority_path) if authority_path else ''}",
        f"LEGACY_INVOCATION_AUTHORITY_CREATED={'true' if authority_created else 'false'}",
        "LEGACY_FILE_ARTIFACT_INVOCATION_BOUND=false",
        "STATIC_TERMINAL_DEPENDENCIES_BOUND=false",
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
    "######## PRIMARY CLI CONTRACT ########\n"
    + json.dumps(
        cli,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## HISTORICAL INVOCATIONS ########\n"
    + json.dumps(
        historical[:120],
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SELECTED HISTORICAL INVOCATION ########\n"
    + json.dumps(
        selected_historical,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## ARGUMENT RESOLUTION ########\n"
    + json.dumps(
        arg_resolution,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## FROZEN EXISTING PATH EVIDENCE ########\n"
    + json.dumps(
        authority_paths,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SOURCE DEFAULT PATH EVIDENCE ########\n"
    + json.dumps(
        default_paths,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## STATIC DEPENDENCY UNRESOLVED ########\n"
    + json.dumps(
        static_dependency_unresolved,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R42 FAILURE ====="
  tail -720 "$LOG"
  fail "$rc" "EXACT_LEGACY_INVOCATION_STATIC_DEPENDENCY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R41_VALIDATED|RUNTIME_BINDING_AUTHORITY_SHA256|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|R41_ENTRYPOINT_SHA256|R41_POST_ESMFOLD_ADAPTER_SHA256|PRIMARY_DOWNSTREAM_SOURCE|PRIMARY_DOWNSTREAM_SOURCE_SHA256|PRIMARY_CLI_ARG_COUNT|PRIMARY_REQUIRED_ARG_COUNT|PRIMARY_REQUIRED_OPTIONS|PRIMARY_MAIN_FORBIDDEN_HITS|POST_ESMFOLD_DIRECT_ESMFOLD_RERUN_COUNT|HISTORICAL_INVOCATION_COUNT|HISTORICAL_COVERING_REQUIRED_COUNT|HISTORICAL_UNIQUE_COVERING_OPTION_TEMPLATE_COUNT|HISTORICAL_INVOCATION_READY|UNRESOLVED_REQUIRED_ARGUMENT_COUNT|UNRESOLVED_REQUIRED_ARGUMENT_OPTIONS|FOCUSED_REQUIRED_ARGUMENT_COUNT|FOCUSED_REQUIRED_ARGUMENT_OPTIONS|FROZEN_EXISTING_PATH_EVIDENCE_COUNT|SOURCE_DEFAULT_PATH_EVIDENCE_COUNT|STATIC_DEPENDENCY_ARG_COUNT|STATIC_DEPENDENCY_UNRESOLVED_COUNT|STATIC_DEPENDENCY_UNRESOLVED_OPTIONS|LEGACY_INVOCATION_SCHEMA_READY|STATIC_TERMINAL_DEPENDENCIES_READY|EXACT_LEGACY_INVOCATION_READY|R41_POST_ADAPTER_STRICTLY_NONEXECUTING|AUTHORITY_READY|BLOCKERS|LEGACY_INVOCATION_AUTHORITY_CONTRACT|LEGACY_INVOCATION_FINGERPRINT|LEGACY_INVOCATION_AUTHORITY_SHA256|LEGACY_INVOCATION_AUTHORITY|LEGACY_INVOCATION_AUTHORITY_CREATED|LEGACY_FILE_ARTIFACT_INVOCATION_BOUND|STATIC_TERMINAL_DEPENDENCIES_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
