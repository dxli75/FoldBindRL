#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
GPU_PHYSICAL="${GPU_PHYSICAL:-3}"

STAGE="120F30E_R9F_C3_R8C13_R31"
TMP_ROOT="/tmp/a_x"

R30R2_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R30_R2_esmfold_exact_package_contract.json"
R30R2_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R30_R2_repair_exact_esmfold_console_module_resolution_and_freeze_package_contract.sh"
R30R2_SCRIPT_SHA="b7b46eddbcb7bd88091985514cee17d88ca2e6ad26c3181c6bd8e608dbd426f6"

R28_EXCERPTS="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R28_direct_function_slices_and_injection_seams_excerpts.txt"

ADAPTER="$PROJECT/src/foldbindrl/runtime/esmfold_run_scoped_adapter.py"
ADAPTER_SHA="b9f7697050395a4e9563402abd5bad2a1ddc83db993bbda7d2dc0eea13826081"

ESMFOLD_BIN_SHA="255a1d4aae4770b4713c5ff470b3cb02c5ffb7d73ed840d1118ec2fcc30eed18"

REPORT="${TMP_ROOT}/${STAGE}_resident_worker_authority_build.json"
DETAILS="${TMP_ROOT}/${STAGE}_resident_worker_authority_build.txt"
LOG="${TMP_ROOT}/${STAGE}_resident_worker_authority_build.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_resident_worker_authority_build_excerpts.txt"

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
  "$R30R2_REPORT" "$R30R2_SCRIPT" "$R28_EXCERPTS" \
  "$ADAPTER" "$ESMFOLD_BIN"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"
[ -x "$ESMFOLD_PYTHON" ] || fail 120 "ESMFOLD_PYTHON_NOT_EXECUTABLE:$ESMFOLD_PYTHON"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R30R2_REPORT" "$R30R2_SCRIPT" "$R30R2_SCRIPT_SHA" \
  "$R28_EXCERPTS" \
  "$ADAPTER" "$ADAPTER_SHA" \
  "$ESMFOLD_PYTHON" "$ESMFOLD_BIN" "$ESMFOLD_BIN_SHA" \
  "$GPU_PHYSICAL" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import os
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r30r2_report_s, r30r2_script_s, r30r2_script_sha,
    r28_excerpts_s,
    adapter_s, adapter_sha,
    esmfold_python_s, esmfold_bin_s, esmfold_bin_sha,
    gpu_physical_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R30R2_REPORT = Path(r30r2_report_s).resolve()
R30R2_SCRIPT = Path(r30r2_script_s).resolve()
R28_EXCERPTS = Path(r28_excerpts_s).resolve()
ADAPTER = Path(adapter_s).resolve()
ESMFOLD_PYTHON = Path(esmfold_python_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s).resolve()
GPU_PHYSICAL = str(gpu_physical_s)
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTHORITY_CONTRACT = "esmfold-resident-worker-authority-v1"
PROTOCOL = "ESMFOLD_RESIDENT_JSONL_V1"

class AuthorityError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise AuthorityError(
            f"{label}_SHA_DIFFERS:{observed}:{expected}"
        )

def load_json(path: Path) -> dict[str, Any]:
    obj = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(obj, dict):
        raise AuthorityError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return obj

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

def parent_map(tree: ast.AST) -> dict[int, ast.AST]:
    out = {}
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            out[id(child)] = parent
    return out

def enclosing_function(node: ast.AST, parents: dict[int, ast.AST]) -> str | None:
    cur = parents.get(id(node))
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur.name
        cur = parents.get(id(cur))
    return None

def import_aliases(tree: ast.Module) -> dict[str, str]:
    out = {}
    for node in tree.body:
        if isinstance(node, ast.Import):
            for alias in node.names:
                out[alias.asname or alias.name] = alias.name
        elif isinstance(node, ast.ImportFrom) and node.module:
            for alias in node.names:
                out[alias.asname or alias.name] = (
                    f"{node.module}.{alias.name}"
                )
    return out

def normalize_name(name: str, aliases: dict[str, str]) -> str:
    if not name:
        return ""
    parts = name.split(".")
    root = parts[0]
    if root not in aliases:
        return name
    mapped = aliases[root]
    return (
        mapped
        if len(parts) == 1
        else mapped + "." + ".".join(parts[1:])
    )

def parse_json_section(
    text: str,
    start_marker: str,
    end_marker: str,
) -> Any:
    start = text.find(start_marker)
    if start < 0:
        raise AuthorityError(
            f"SECTION_START_NOT_FOUND:{start_marker}"
        )
    start += len(start_marker)
    end = text.find(end_marker, start)
    if end < 0:
        raise AuthorityError(
            f"SECTION_END_NOT_FOUND:{end_marker}"
        )
    return json.loads(text[start:end].strip())

def runtime_metadata(python: Path) -> dict[str, Any]:
    code = (
        "import importlib.metadata as m, json, sys, torch\n"
        "dist={}\n"
        "for name in ('fair-esm','esm'):\n"
        "  try: dist[name]=m.version(name)\n"
        "  except Exception: dist[name]=None\n"
        "print(json.dumps({"
        "'executable':sys.executable,"
        "'version':sys.version,"
        "'torch_version':torch.__version__,"
        "'torch_hub_dir':torch.hub.get_dir(),"
        "'distributions':dist"
        "}, sort_keys=True))\n"
    )
    env = dict(os.environ)
    env["CUDA_VISIBLE_DEVICES"] = ""
    proc = subprocess.run(
        [str(python), "-c", code],
        env=env,
        capture_output=True,
        text=True,
        timeout=90,
    )
    if proc.returncode != 0:
        raise AuthorityError(
            "ESMFOLD_RUNTIME_METADATA_FAILED:"
            + proc.stderr[-4000:]
        )
    return json.loads(proc.stdout.strip())

def collect_model_tokens(pretrained_path: Path) -> dict[str, Any]:
    text = pretrained_path.read_text(
        encoding="utf-8",
        errors="ignore",
    )
    tree = ast.parse(text)

    literals = sorted(set(
        node.value
        for node in ast.walk(tree)
        if isinstance(node, ast.Constant)
        and isinstance(node.value, str)
        and "esmfold" in node.value.lower()
    ))

    tokens = set()
    filenames = set()
    urls = set()

    for value in literals:
        low = value.lower()
        if low.startswith(("http://", "https://")):
            urls.add(value)
            filenames.add(Path(value.split("?", 1)[0]).name)

        for match in re.findall(
            r"esmfold[_A-Za-z0-9.-]+",
            value,
            flags=re.IGNORECASE,
        ):
            token = match.rstrip(".,;:")
            if token.lower().endswith(
                (".pt", ".pth", ".ckpt")
            ):
                filenames.add(Path(token).name)
                token = re.sub(
                    r"(-contact-regression)?\.(pt|pth|ckpt)$",
                    "",
                    token,
                    flags=re.IGNORECASE,
                )
            tokens.add(token)

    # Function names are not checkpoint identities; keep only tokens that
    # include a digit/model-size/version signal, or appear in a URL/file name.
    strong_tokens = sorted(
        token
        for token in tokens
        if any(ch.isdigit() for ch in token)
        or any(
            token.lower() in name.lower()
            for name in filenames
        )
    )

    return {
        "source_path": str(pretrained_path),
        "source_sha256": sha256_file(pretrained_path),
        "esmfold_string_literals": literals,
        "model_tokens": strong_tokens,
        "explicit_filenames": sorted(filenames),
        "urls": sorted(urls),
    }

def select_model_cache(
    runtime: dict[str, Any],
    token_info: dict[str, Any],
) -> dict[str, Any]:
    hub_dir = Path(
        runtime["torch_hub_dir"]
    ).expanduser().resolve()
    checkpoint_dir = hub_dir / "checkpoints"

    if not checkpoint_dir.is_dir():
        raise AuthorityError(
            f"TORCH_HUB_CHECKPOINT_DIR_MISSING:{checkpoint_dir}"
        )

    files = sorted(
        p.resolve()
        for p in checkpoint_dir.iterdir()
        if p.is_file()
    )

    tokens = [
        token.lower()
        for token in token_info["model_tokens"]
    ]
    explicit = set(
        name.lower()
        for name in token_info["explicit_filenames"]
    )

    selected = []
    for path in files:
        name_low = path.name.lower()
        exact_explicit = name_low in explicit
        token_match = [
            token
            for token in tokens
            if token and token in name_low
        ]
        if (
            exact_explicit
            or token_match
            or (
                "esmfold" in name_low
                and path.suffix.lower()
                in (".pt", ".pth", ".ckpt")
            )
        ):
            selected.append({
                "path": str(path),
                "name": path.name,
                "size_bytes": path.stat().st_size,
                "match": (
                    "EXPLICIT_FILENAME"
                    if exact_explicit
                    else (
                        "MODEL_TOKEN:"
                        + ",".join(token_match)
                        if token_match
                        else "ESMFOLD_CHECKPOINT_NAME"
                    )
                ),
            })

    if not selected:
        raise AuthorityError(
            "NO_ESMFOLD_MODEL_CACHE_FILES_SELECTED:"
            f"{checkpoint_dir}"
        )

    # Full SHA freeze is intentional here. R31 is the authority stage and must
    # make future worker startup fail closed against exact cached weights.
    for rec in selected:
        rec["sha256"] = sha256_file(
            Path(rec["path"])
        )

    return {
        "torch_hub_dir": str(hub_dir),
        "checkpoint_dir": str(checkpoint_dir),
        "selected_file_count": len(selected),
        "selected_files": selected,
    }

def parse_fold_predict_contract(fold_path: Path) -> dict[str, Any]:
    text = fold_path.read_text(
        encoding="utf-8",
        errors="ignore",
    )
    tree = ast.parse(text)
    parents = parent_map(tree)
    aliases = import_aliases(tree)

    parser_options = []
    predict_calls = []
    predict_assignments = []
    write_calls = []

    for node in ast.walk(tree):
        if isinstance(node, ast.Call):
            raw = callable_name(node.func)
            norm = normalize_name(raw, aliases)
            call_text = source_segment(text, node)

            if raw.endswith("add_argument"):
                opts = [
                    arg.value
                    for arg in node.args
                    if isinstance(arg, ast.Constant)
                    and isinstance(arg.value, str)
                ]
                kwargs = {}
                for kw in node.keywords:
                    if not kw.arg:
                        continue
                    try:
                        value = ast.literal_eval(kw.value)
                    except Exception:
                        value = source_segment(text, kw.value)
                    kwargs[kw.arg] = value
                parser_options.append({
                    "line": int(node.lineno),
                    "options": opts,
                    "kwargs": kwargs,
                })

            if isinstance(node.func, ast.Attribute):
                method = node.func.attr
                if method in (
                    "infer_pdb",
                    "infer_pdbs",
                    "infer",
                    "predict",
                    "fold",
                    "forward",
                ):
                    predict_calls.append({
                        "line": int(node.lineno),
                        "function":
                            enclosing_function(node, parents),
                        "receiver":
                            callable_name(node.func.value),
                        "method": method,
                        "arguments": [
                            source_segment(text, arg)
                            for arg in node.args
                        ],
                        "text": call_text[:2200],
                    })

                if method == "write":
                    write_calls.append({
                        "line": int(node.lineno),
                        "function":
                            enclosing_function(node, parents),
                        "arguments": [
                            source_segment(text, arg)
                            for arg in node.args
                        ],
                        "text": call_text[:1800],
                    })

    for node in ast.walk(tree):
        if not isinstance(
            node,
            (ast.Assign, ast.AnnAssign),
        ):
            continue

        if isinstance(node, ast.Assign):
            if len(node.targets) != 1:
                continue
            target = node.targets[0]
            value = node.value
        else:
            target = node.target
            value = node.value

        if value is None or not isinstance(value, ast.Call):
            continue
        if not isinstance(value.func, ast.Attribute):
            continue
        if value.func.attr not in (
            "infer_pdb",
            "infer_pdbs",
            "infer",
            "predict",
            "fold",
            "forward",
        ):
            continue

        predict_assignments.append({
            "line": int(node.lineno),
            "function":
                enclosing_function(node, parents),
            "target": source_segment(text, target),
            "method": value.func.attr,
            "receiver":
                callable_name(value.func.value),
            "arguments": [
                source_segment(text, arg)
                for arg in value.args
            ],
            "text": source_segment(text, node)[:2200],
        })

    methods = sorted(set(
        rec["method"]
        for rec in predict_calls
    ))

    pdb_text_supported = False
    pdb_text_evidence = []

    for assignment in predict_assignments:
        target = assignment["target"]
        if not target:
            continue
        for write in write_calls:
            if (
                write["function"]
                == assignment["function"]
                and target in write["arguments"]
            ):
                pdb_text_supported = True
                pdb_text_evidence.append({
                    "predict_assignment":
                        assignment,
                    "write_call":
                        write,
                })

    # Direct f.write(model.infer_pdb(...)) style.
    for write in write_calls:
        if any(
            "infer_pdb(" in arg
            or "infer_pdbs(" in arg
            for arg in write["arguments"]
        ):
            pdb_text_supported = True
            pdb_text_evidence.append({
                "predict_assignment": None,
                "write_call": write,
            })

    return {
        "path": str(fold_path),
        "sha256": sha256_file(fold_path),
        "predict_methods": methods,
        "predict_calls": predict_calls,
        "predict_assignments":
            predict_assignments,
        "pdb_write_calls": write_calls,
        "pdb_text_supported":
            pdb_text_supported,
        "pdb_text_evidence":
            pdb_text_evidence,
        "cli_parser_options":
            parser_options,
    }

def r28_cli_flags(excerpts_path: Path) -> dict[str, Any]:
    text = excerpts_path.read_text(
        encoding="utf-8",
        errors="ignore",
    )
    records = parse_json_section(
        text,
        "######## ESMFOLD SYMBOLIC COMMANDS ########",
        "######## INPROCESS CONSTRUCTORS ########",
    )

    flags = set()
    for rec in records:
        blob = json.dumps(
            rec,
            sort_keys=True,
        )
        flags.update(
            re.findall(
                r"--[A-Za-z0-9][A-Za-z0-9_-]*",
                blob,
            )
        )

    return {
        "record_count": len(records),
        "flag_tokens": sorted(flags),
        "records": records,
    }

# ------------------------------------------------------------------
# 1. Freeze prerequisite identities.
# ------------------------------------------------------------------
require_sha(
    R30R2_SCRIPT,
    r30r2_script_sha,
    "R30_R2_SCRIPT",
)
require_sha(
    ADAPTER,
    adapter_sha,
    "R24_ADAPTER",
)
require_sha(
    ESMFOLD_BIN,
    esmfold_bin_sha,
    "ESMFOLD_BIN",
)

r30 = load_json(R30R2_REPORT)

if r30.get("status") != "PASS":
    raise AuthorityError("R30_R2_NOT_PASS")
if r30.get("worker_contract_ready") is not True:
    raise AuthorityError(
        "R30_R2_WORKER_CONTRACT_NOT_READY"
    )
if r30.get("blockers") != []:
    raise AuthorityError(
        "R30_R2_BLOCKERS_PRESENT:"
        + json.dumps(
            r30.get("blockers"),
            sort_keys=True,
        )
    )

fold_path_s = r30.get(
    "console_entry_target_path"
)
fold_sha = r30.get(
    "console_entry_target_sha256"
)
pretrained_path_s = r30.get(
    "pretrained_source_path"
)
pretrained_sha = r30.get(
    "pretrained_source_sha256"
)

if not all(
    isinstance(value, str) and value
    for value in (
        fold_path_s,
        fold_sha,
        pretrained_path_s,
        pretrained_sha,
    )
):
    raise AuthorityError(
        "R30_R2_EXACT_SOURCE_IDENTITIES_MISSING"
    )

FOLD_PATH = Path(fold_path_s).resolve()
PRETRAINED_PATH = Path(
    pretrained_path_s
).resolve()

require_sha(
    FOLD_PATH,
    fold_sha,
    "ESM_SCRIPTS_FOLD_SOURCE",
)
require_sha(
    PRETRAINED_PATH,
    pretrained_sha,
    "ESM_PRETRAINED_SOURCE",
)

if r30.get(
    "load_once_per_process_proven"
) is not True:
    raise AuthorityError(
        "LOAD_ONCE_PER_PROCESS_NOT_PROVEN"
    )
if r30.get(
    "multi_sequence_reuse_proven"
) is not True:
    raise AuthorityError(
        "MULTI_SEQUENCE_REUSE_NOT_PROVEN"
    )
if r30.get(
    "batch_input_surface_proven"
) is not True:
    raise AuthorityError(
        "BATCH_INPUT_SURFACE_NOT_PROVEN"
    )
if r30.get(
    "structure_output_surface_proven"
) is not True:
    raise AuthorityError(
        "STRUCTURE_OUTPUT_SURFACE_NOT_PROVEN"
    )

# ------------------------------------------------------------------
# 2. Freeze environment + exact model cache.
# ------------------------------------------------------------------
runtime = runtime_metadata(
    ESMFOLD_PYTHON
)
token_info = collect_model_tokens(
    PRETRAINED_PATH
)
model_cache = select_model_cache(
    runtime,
    token_info,
)

# ------------------------------------------------------------------
# 3. Freeze exact predict/output and current CLI-option evidence.
# ------------------------------------------------------------------
predict_contract = parse_fold_predict_contract(
    FOLD_PATH
)
cli_evidence = r28_cli_flags(
    R28_EXCERPTS
)

if not predict_contract["predict_methods"]:
    raise AuthorityError(
        "NO_ESMFOLD_PREDICT_METHOD_RESOLVED"
    )

if "infer_pdb" in predict_contract[
    "predict_methods"
]:
    prediction_api = "infer_pdb"
elif "infer_pdbs" in predict_contract[
    "predict_methods"
]:
    prediction_api = "infer_pdbs"
else:
    raise AuthorityError(
        "PREDICT_METHOD_NOT_SUPPORTED_FOR_"
        "RESIDENT_PROTOCOL:"
        + json.dumps(
            predict_contract[
                "predict_methods"
            ]
        )
    )

if (
    prediction_api == "infer_pdb"
    and not predict_contract[
        "pdb_text_supported"
    ]
):
    raise AuthorityError(
        "INFER_PDB_PDB_TEXT_HANDOFF_NOT_PROVEN"
    )

# ------------------------------------------------------------------
# 4. Freeze request/response protocol.
# ------------------------------------------------------------------
request_schema = {
    "protocol": {
        "type": "literal",
        "value": PROTOCOL,
    },
    "op": {
        "type": "enum",
        "values": [
            "health",
            "predict",
            "close",
        ],
    },
    "request_id": {
        "type": "non_empty_string",
        "required_for": [
            "health",
            "predict",
            "close",
        ],
    },
    "predict": {
        "records": {
            "type": "non_empty_list",
            "item": {
                "record_id": {
                    "type":
                        "non_empty_string",
                },
                "sequence": {
                    "type":
                        "non_empty_amino_acid_string",
                },
            },
        },
        "runtime_options": {
            "type": "object",
            "policy":
                "FROZEN_AT_WORKER_START_"
                "OR_EXPLICIT_AUTHORITY_BOUND_ONLY",
            "per_request_model_reload_forbidden":
                True,
        },
    },
}

response_schema = {
    "ready": {
        "protocol": PROTOCOL,
        "op": "ready",
        "status": "PASS",
        "pid": "owned_worker_pid",
        "model_loaded": True,
        "gpu_physical": GPU_PHYSICAL,
        "cache_authority_sha256":
            "bound_at_worker_start",
    },
    "health_result": {
        "protocol": PROTOCOL,
        "op": "health_result",
        "request_id": "echo",
        "status": "PASS|FAIL",
        "model_loaded": True,
    },
    "predict_result": {
        "protocol": PROTOCOL,
        "op": "predict_result",
        "request_id": "echo",
        "status": "PASS|PARTIAL|FAIL",
        "results": [
            {
                "record_id": "echo",
                "pdb_text":
                    "PDB_STRING_FROM_EXACT_ESMFOLD_"
                    + prediction_api,
            }
        ],
        "errors": [
            {
                "record_id":
                    "record_or_null",
                "error_type":
                    "string",
                "message":
                    "string",
            }
        ],
    },
    "close_result": {
        "protocol": PROTOCOL,
        "op": "close_result",
        "request_id": "echo",
        "status": "PASS",
    },
}

protocol_invariants = {
    "transport":
        "ONE_JSON_OBJECT_PER_LINE_UTF8",
    "stdout_reserved_for_protocol_jsonl":
        True,
    "diagnostics_and_library_stdout":
        "REDIRECT_TO_STDERR",
    "one_response_per_request":
        True,
    "request_id_echo_required":
        True,
    "model_load_once_before_ready":
        True,
    "same_model_reused_across_predict_requests":
        True,
    "per_request_model_reload_forbidden":
        True,
    "worker_process_reuse_across_terminal_rounds":
        True,
    "pdb_text_written_to_project_artifacts_by_client":
        True,
    "worker_must_not_modify_learning_cycle_state":
        True,
}

# ------------------------------------------------------------------
# 5. Freeze process ownership / GPU / no-network contract.
# ------------------------------------------------------------------
process_contract = {
    "client_target":
        "src/foldbindrl/runtime/"
        "esmfold_resident_worker_client.py",
    "worker_target":
        "scripts/workers/"
        "esmfold_resident_jsonl_worker.py",
    "launch": {
        "argv": [
            str(ESMFOLD_PYTHON),
            "<PROJECT>/scripts/workers/"
            "esmfold_resident_jsonl_worker.py",
            "--authority",
            "<CONTENT_ADDRESSED_AUTHORITY>",
        ],
        "shell": False,
        "stdin": "PIPE",
        "stdout": "PIPE",
        "stderr":
            "DEDICATED_RUN_LOG_FILE",
        "text": True,
        "bufsize": 1,
        "env_overrides": {
            "CUDA_VISIBLE_DEVICES":
                GPU_PHYSICAL,
            "PYTHONUNBUFFERED": "1",
        },
    },
    "ownership": {
        "client_stores_exact_popen_handle":
            True,
        "worker_pid_from_exact_handle_only":
            True,
        "close_first_sends_jsonl_close":
            True,
        "wait_after_close_required":
            True,
        "terminate_allowed_only_on_owned_handle_after_timeout":
            True,
        "kill_allowed_only_on_owned_handle_as_last_resort":
            True,
        "broad_process_discovery_for_cleanup_forbidden":
            True,
        "pkill_forbidden": True,
        "killall_forbidden": True,
        "fuser_k_forbidden": True,
        "external_process_termination_forbidden":
            True,
    },
    "lifecycle": {
        "exactly_one_worker_per_controlled_multi_round_run":
            True,
        "round1_round2_share_same_worker":
            True,
        "worker_closed_at_run_end":
            True,
        "client_close_idempotent":
            True,
        "cleanup_on_exception_required":
            True,
    },
}

gpu_contract = {
    "physical_gpu": GPU_PHYSICAL,
    "worker_cuda_visible_devices":
        GPU_PHYSICAL,
    "worker_visible_cuda_index": 0,
    "gpu_binding_must_not_change_within_run":
        True,
}

network_contract = {
    "silent_network_download_forbidden":
        True,
    "model_cache_preflight_required":
        True,
    "all_selected_cache_files_must_match_sha256":
        True,
    "missing_or_sha_mismatched_cache_file":
        "FAIL_BEFORE_MODEL_CONSTRUCTOR",
    "runtime_download_guard_required":
        True,
    "network_access_not_required_for_r31":
        True,
}

# ------------------------------------------------------------------
# 6. Freeze source + cache + protocol authority.
# ------------------------------------------------------------------
r30_report_sha = sha256_file(
    R30R2_REPORT
)

core = {
    "contract": AUTHORITY_CONTRACT,
    "protocol": PROTOCOL,
    "r30_r2_report_sha256":
        r30_report_sha,
    "r30_r2_script_sha256":
        r30r2_script_sha,
    "r24_adapter_sha256":
        adapter_sha,
    "esmfold_environment": {
        "python":
            str(ESMFOLD_PYTHON),
        "runtime_executable":
            runtime["executable"],
        "python_version":
            runtime["version"],
        "torch_version":
            runtime["torch_version"],
        "distributions":
            runtime["distributions"],
        "console_entry":
            str(ESMFOLD_BIN),
        "console_entry_sha256":
            esmfold_bin_sha,
    },
    "source_of_truth": {
        "fold_source_path":
            str(FOLD_PATH),
        "fold_source_sha256":
            fold_sha,
        "pretrained_source_path":
            str(PRETRAINED_PATH),
        "pretrained_source_sha256":
            pretrained_sha,
        "prediction_api":
            prediction_api,
        "predict_contract":
            predict_contract,
        "current_project_cli_evidence":
            cli_evidence,
    },
    "model_cache": model_cache,
    "model_token_evidence":
        token_info,
    "request_schema":
        request_schema,
    "response_schema":
        response_schema,
    "protocol_invariants":
        protocol_invariants,
    "process_contract":
        process_contract,
    "gpu_contract":
        gpu_contract,
    "network_contract":
        network_contract,
    "terminal_integration_boundary": {
        "terminal_only_runner_target":
            "scripts/run/"
            "run_controlled_terminal_only_evaluation.py",
        "worker_client_is_backend_for_r24_adapter":
            True,
        "whole_learning_cycle_config_forbidden":
            True,
        "mcts_inside_worker_forbidden":
            True,
        "native_backup_inside_worker_forbidden":
            True,
        "replay_inside_worker_forbidden":
            True,
        "training_inside_worker_forbidden":
            True,
        "promotion_inside_worker_forbidden":
            True,
        "registry_update_inside_worker_forbidden":
            True,
    },
    "execution_allowed_yet": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R32_"
        "BACKUP_AND_IMPLEMENT_ESMFOLD_RESIDENT_"
        "JSONL_WORKER_AND_OWNED_CLIENT_WITH_UNIT_TESTS"
    ),
}

fingerprint = hashlib.sha256(
    canonical_bytes(core)
).hexdigest()

document = {
    **core,
    "authority_fingerprint":
        fingerprint,
}

artifact_bytes = canonical_bytes(
    document
)
artifact_sha = hashlib.sha256(
    artifact_bytes
).hexdigest()

outdir = (
    PROJECT
    / "cache/esmfold_resident_worker_authorities"
)
outdir.mkdir(
    parents=True,
    exist_ok=True,
)
authority_path = (
    outdir
    / f"{artifact_sha}.json"
)

if authority_path.exists():
    if authority_path.read_bytes() != artifact_bytes:
        raise AuthorityError(
            "AUTHORITY_CONTENT_ADDRESS_COLLISION:"
            f"{authority_path}"
        )
    created = False
else:
    tmp = (
        outdir
        / f".{artifact_sha}.tmp.{os.getpid()}"
    )
    tmp.write_bytes(
        artifact_bytes
    )
    if sha256_file(tmp) != artifact_sha:
        tmp.unlink(missing_ok=True)
        raise AuthorityError(
            "TEMP_AUTHORITY_SHA_DIFFERS"
        )
    os.replace(
        tmp,
        authority_path,
    )
    created = True

if sha256_file(
    authority_path
) != artifact_sha:
    raise AuthorityError(
        "FINAL_AUTHORITY_SHA_DIFFERS"
    )

if load_json(
    authority_path
) != document:
    raise AuthorityError(
        "AUTHORITY_ROUNDTRIP_DIFFERS"
    )

classification = (
    "EXACT_ESMFOLD_RESIDENT_WORKER_AUTHORITY_FROZEN_"
    "MODEL_CACHE_SHA_BOUND_JSONL_REQUEST_RESPONSE_GPU3_"
    "OWNED_PROCESS_AND_NO_NETWORK_CONTRACT_READY_FOR_"
    "WORKER_CLIENT_IMPLEMENTATION"
)

report = {
    "stage":
        "120F30E_R9F_C3_R8C13_R31",
    "status": "PASS",
    "classification":
        classification,
    "authority_contract":
        AUTHORITY_CONTRACT,
    "protocol":
        PROTOCOL,
    "authority_fingerprint":
        fingerprint,
    "authority_artifact_sha256":
        artifact_sha,
    "authority_path":
        str(authority_path),
    "authority_created":
        created,
    "prediction_api":
        prediction_api,
    "model_cache_file_count":
        model_cache[
            "selected_file_count"
        ],
    "model_cache_files":
        model_cache[
            "selected_files"
        ],
    "gpu_physical":
        GPU_PHYSICAL,
    "request_schema_frozen":
        True,
    "response_schema_frozen":
        True,
    "process_ownership_frozen":
        True,
    "model_cache_sha_frozen":
        True,
    "silent_network_download_forbidden":
        True,
    "r24_adapter_reusable":
        True,
    "source_modified":
        False,
    "adapter_modified":
        False,
    "cache_modified":
        created,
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
    "gpu_used":
        False,
    "esmfold_model_loaded":
        False,
    "esmfold_inference_executed":
        False,
    "mcts_used":
        False,
    "terminal_evaluation_started":
        False,
    "native_backup_started":
        False,
    "training_started":
        False,
    "promotion_started":
        False,
    "production_execution_allowed":
        False,
    "next":
        core["next"],
}

REPORT.write_text(
    json.dumps(
        report,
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
        f"AUTHORITY_CONTRACT={AUTHORITY_CONTRACT}",
        f"PROTOCOL={PROTOCOL}",
        f"AUTHORITY_FINGERPRINT={fingerprint}",
        f"AUTHORITY_ARTIFACT_SHA256={artifact_sha}",
        f"AUTHORITY={authority_path}",
        f"AUTHORITY_CREATED={'true' if created else 'false'}",
        f"PREDICTION_API={prediction_api}",
        f"MODEL_CACHE_FILE_COUNT={model_cache['selected_file_count']}",
        "MODEL_CACHE_FILES="
        + json.dumps(
            model_cache["selected_files"],
            sort_keys=True,
            separators=(",", ":"),
        ),
        f"GPU_PHYSICAL={GPU_PHYSICAL}",
        "REQUEST_SCHEMA_FROZEN=true",
        "RESPONSE_SCHEMA_FROZEN=true",
        "PROCESS_OWNERSHIP_FROZEN=true",
        "MODEL_CACHE_SHA_FROZEN=true",
        "SILENT_NETWORK_DOWNLOAD_FORBIDDEN=true",
        "R24_ADAPTER_REUSABLE=true",
        "SOURCE_MODIFIED=false",
        "ADAPTER_MODIFIED=false",
        f"CACHE_MODIFIED={'true' if created else 'false'}",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "GPU_USED=false",
        "ESMFOLD_MODEL_LOADED=false",
        "ESMFOLD_INFERENCE_EXECUTED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        "PRODUCTION_EXECUTION_ALLOWED=false",
        f"NEXT={core['next']}",
    ])
    + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## ESMFOLD RUNTIME ########\n"
    + json.dumps(
        runtime,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## MODEL TOKEN EVIDENCE ########\n"
    + json.dumps(
        token_info,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## MODEL CACHE ########\n"
    + json.dumps(
        model_cache,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PREDICT CONTRACT ########\n"
    + json.dumps(
        predict_contract,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## CURRENT CLI EVIDENCE ########\n"
    + json.dumps(
        cli_evidence,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## REQUEST SCHEMA ########\n"
    + json.dumps(
        request_schema,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## RESPONSE SCHEMA ########\n"
    + json.dumps(
        response_schema,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## PROCESS CONTRACT ########\n"
    + json.dumps(
        process_contract,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## AUTHORITY DOCUMENT ########\n"
    + json.dumps(
        document,
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R31 FAILURE ====="
  tail -380 "$LOG"
  fail "$rc" "ESMFOLD_RESIDENT_WORKER_AUTHORITY_FREEZE_FAILED"
fi

grep -E \
'^(CLASSIFICATION|AUTHORITY_CONTRACT|PROTOCOL|AUTHORITY_FINGERPRINT|AUTHORITY_ARTIFACT_SHA256|AUTHORITY|AUTHORITY_CREATED|PREDICTION_API|MODEL_CACHE_FILE_COUNT|MODEL_CACHE_FILES|GPU_PHYSICAL|REQUEST_SCHEMA_FROZEN|RESPONSE_SCHEMA_FROZEN|PROCESS_OWNERSHIP_FROZEN|MODEL_CACHE_SHA_FROZEN|SILENT_NETWORK_DOWNLOAD_FORBIDDEN|R24_ADAPTER_REUSABLE|SOURCE_MODIFIED|ADAPTER_MODIFIED|CACHE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
