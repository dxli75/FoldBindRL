#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
ESMFOLD_PYTHON="${ESMFOLD_PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/python}"
ESMFOLD_BIN="${ESMFOLD_BIN:-/public/ldx/program/miniconda3/envs/foldbindrl_esmfold/bin/esm-fold}"
GPU_PHYSICAL="${GPU_PHYSICAL:-3}"

STAGE="120F30E_R9F_C3_R8C13_R31_R3"
TMP_ROOT="/tmp/a_x"

R31R2_SCRIPT="$PROJECT/scripts/data/120F30E_R9F_C3_R8C13_R31_R2_freeze_esmfold_infer_output_to_pdb_resident_worker_authority.sh"
R31R2_SCRIPT_SHA="45e435a2aa78bf040a03ba1a0962dd0da40cbe92db488d4b015143788291deab"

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
  "$R31R2_SCRIPT" "$R30R2_REPORT" "$R30R2_SCRIPT" "$R28_EXCERPTS" \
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
  "$R31R2_SCRIPT" "$R31R2_SCRIPT_SHA" \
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
    r31r2_script_s, r31r2_script_sha,
    r30_report_s, r30_script_s, r30_script_sha,
    r28_excerpts_s,
    adapter_s, adapter_sha,
    esmfold_python_s, esmfold_bin_s, esmfold_bin_sha,
    gpu_physical_s,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R31R2_SCRIPT = Path(r31r2_script_s).resolve()
R30_REPORT = Path(r30_report_s).resolve()
R30_SCRIPT = Path(r30_script_s).resolve()
R28_EXCERPTS = Path(r28_excerpts_s).resolve()
ADAPTER = Path(adapter_s).resolve()
ESMFOLD_PYTHON = Path(esmfold_python_s).resolve()
ESMFOLD_BIN = Path(esmfold_bin_s).resolve()
GPU_PHYSICAL = str(gpu_physical_s)
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTHORITY_CONTRACT = "esmfold-resident-worker-authority-v3"
PROTOCOL = "ESMFOLD_RESIDENT_JSONL_V1"

class AuthorityError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(16 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise AuthorityError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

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

def parse_json_section(text: str, start_marker: str, end_marker: str) -> Any:
    start = text.find(start_marker)
    if start < 0:
        raise AuthorityError(f"SECTION_START_NOT_FOUND:{start_marker}")
    start += len(start_marker)
    end = text.find(end_marker, start)
    if end < 0:
        raise AuthorityError(f"SECTION_END_NOT_FOUND:{end_marker}")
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
            "ESMFOLD_RUNTIME_METADATA_FAILED:" + proc.stderr[-4000:]
        )
    return json.loads(proc.stdout.strip())

def exact_spec_paths(python: Path, modules: list[str]) -> dict[str, str | None]:
    lines = [
        "import importlib.util, json",
        "mods=" + repr(modules),
        "out={}",
        "for m in mods:",
        "  try:",
        "    s=importlib.util.find_spec(m)",
        "    out[m]=None if s is None else s.origin",
        "  except Exception as e:",
        "    out[m]=None",
        "print(json.dumps(out, sort_keys=True))",
    ]
    env = dict(os.environ)
    env["CUDA_VISIBLE_DEVICES"] = ""
    proc = subprocess.run(
        [str(python), "-c", "\n".join(lines)],
        env=env,
        capture_output=True,
        text=True,
        timeout=60,
    )
    if proc.returncode != 0:
        raise AuthorityError(
            "SPEC_PATH_DISCOVERY_FAILED:" + proc.stderr[-3000:]
        )
    return json.loads(proc.stdout.strip())

def tuple_names(node: ast.AST) -> list[str]:
    if isinstance(node, ast.Name):
        return [node.id]
    if isinstance(node, (ast.Tuple, ast.List)):
        out = []
        for elt in node.elts:
            out.extend(tuple_names(elt))
        return out
    return []

def names_in_expr(node: ast.AST) -> set[str]:
    return {
        sub.id
        for sub in ast.walk(node)
        if isinstance(sub, ast.Name)
    }

def write_handoffs_in_loop(
    loop: ast.For | ast.AsyncFor,
    collection_name: str,
    text: str,
) -> list[dict[str, Any]]:
    target_vars = tuple_names(loop.target)
    element_vars = set()

    # for pdb_string in pdbs:
    if isinstance(loop.iter, ast.Name) and loop.iter.id == collection_name:
        if len(target_vars) == 1:
            element_vars.add(target_vars[0])

    # for i, pdb_string in enumerate(pdbs):
    if isinstance(loop.iter, ast.Call):
        callee = callable_name(loop.iter.func)
        if callee == "enumerate" and loop.iter.args:
            if (
                isinstance(loop.iter.args[0], ast.Name)
                and loop.iter.args[0].id == collection_name
                and len(target_vars) >= 2
            ):
                element_vars.add(target_vars[-1])

        # for ..., pdb_string, ... in zip(..., pdbs, ...):
        if callee == "zip":
            for idx, arg in enumerate(loop.iter.args):
                if (
                    isinstance(arg, ast.Name)
                    and arg.id == collection_name
                    and idx < len(target_vars)
                ):
                    element_vars.add(target_vars[idx])

    if not element_vars:
        return []

    handoffs = []
    file_handles = set()

    # Detect with open(...) as handle inside loop.
    for node in ast.walk(loop):
        if isinstance(node, ast.withitem):
            expr = node.context_expr
            if (
                isinstance(expr, ast.Call)
                and callable_name(expr.func) == "open"
                and isinstance(node.optional_vars, ast.Name)
            ):
                file_handles.add(node.optional_vars.id)

    for node in ast.walk(loop):
        if not isinstance(node, ast.Call):
            continue

        method = ""
        receiver = ""
        if isinstance(node.func, ast.Attribute):
            method = node.func.attr
            receiver = callable_name(node.func.value)

        arg_names = set()
        for arg in node.args:
            arg_names |= names_in_expr(arg)

        used_elements = sorted(element_vars & arg_names)
        if not used_elements:
            continue

        # pathlib.Path.write_text(pdb_string)
        if method in ("write_text", "write_bytes"):
            handoffs.append({
                "line": int(node.lineno),
                "mode": method,
                "receiver": receiver,
                "element_vars": used_elements,
                "text": source_segment(text, node)[:1800],
            })
            continue

        # f.write(pdb_string)
        if method == "write":
            root = receiver.split(".")[0] if receiver else ""
            handoffs.append({
                "line": int(node.lineno),
                "mode": "file_write",
                "receiver": receiver,
                "receiver_is_with_open_handle": root in file_handles,
                "element_vars": used_elements,
                "text": source_segment(text, node)[:1800],
            })
            continue

        # print(pdb_string, file=f)
        if callable_name(node.func) == "print":
            if any(kw.arg == "file" for kw in node.keywords):
                handoffs.append({
                    "line": int(node.lineno),
                    "mode": "print_file",
                    "receiver": "print",
                    "element_vars": used_elements,
                    "text": source_segment(text, node)[:1800],
                })

    return handoffs

def parse_exact_pipeline(fold_path: Path) -> dict[str, Any]:
    text = fold_path.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    parents = parent_map(tree)

    infer_records = []
    convert_records = []
    loops = []

    for node in ast.walk(tree):
        if isinstance(node, (ast.Assign, ast.AnnAssign)):
            if isinstance(node, ast.Assign):
                if len(node.targets) != 1:
                    continue
                target = source_segment(text, node.targets[0])
                value = node.value
            else:
                target = source_segment(text, node.target)
                value = node.value

            if not isinstance(value, ast.Call):
                continue
            if not isinstance(value.func, ast.Attribute):
                continue

            method = value.func.attr
            rec = {
                "line": int(node.lineno),
                "function": enclosing_function(node, parents),
                "target": target,
                "receiver": callable_name(value.func.value),
                "method": method,
                "arguments": [
                    source_segment(text, arg) for arg in value.args
                ],
                "keywords": {
                    kw.arg: source_segment(text, kw.value)
                    for kw in value.keywords if kw.arg
                },
                "text": source_segment(text, node)[:2200],
            }

            if method == "infer":
                infer_records.append(rec)
            elif method == "output_to_pdb":
                convert_records.append(rec)

        elif isinstance(node, (ast.For, ast.AsyncFor)):
            loops.append(node)

    pipelines = []

    for infer in infer_records:
        for convert in convert_records:
            if convert["function"] != infer["function"]:
                continue
            if convert["line"] <= infer["line"]:
                continue
            if convert["receiver"] != infer["receiver"]:
                continue

            infer_var = infer["target"]
            exact_infer_handoff = (
                infer_var in " ".join(convert["arguments"])
            )
            pdbs_var = convert["target"]

            persistence = []
            for loop in loops:
                if enclosing_function(loop, parents) != infer["function"]:
                    continue
                if int(loop.lineno) <= convert["line"]:
                    continue
                persistence.extend(
                    write_handoffs_in_loop(
                        loop,
                        pdbs_var,
                        text,
                    )
                )

            pipelines.append({
                "mode": "INFER_THEN_OUTPUT_TO_PDB_COLLECTION_WRITE",
                "function": infer["function"],
                "model_receiver": infer["receiver"],
                "infer_line": infer["line"],
                "infer_target": infer_var,
                "infer_keywords": infer["keywords"],
                "output_to_pdb_line": convert["line"],
                "pdb_collection_target": pdbs_var,
                "exact_infer_output_arg_handoff": exact_infer_handoff,
                "pdb_element_persistence": persistence,
                "pdb_element_persistence_proven": bool(persistence),
            })

    ready = [
        p for p in pipelines
        if p["exact_infer_output_arg_handoff"]
        and p["pdb_element_persistence_proven"]
    ]

    selected = ready[0] if len(ready) == 1 else None

    return {
        "path": str(fold_path),
        "sha256": sha256_file(fold_path),
        "pipelines": pipelines,
        "selected_pipeline": selected,
        "pipeline_resolved": selected is not None,
    }

def collect_model_tokens(paths: list[Path]) -> dict[str, Any]:
    tokens = set()
    explicit_files = set()
    urls = set()

    for path in paths:
        if not path or not path.is_file():
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
        try:
            tree = ast.parse(text)
        except SyntaxError:
            continue

        for node in ast.walk(tree):
            if isinstance(node, ast.Constant) and isinstance(node.value, str):
                value = node.value
                low = value.lower()
                if low.startswith(("http://", "https://")):
                    urls.add(value)
                    name = Path(value.split("?", 1)[0]).name
                    if name:
                        explicit_files.add(name)
                for match in re.findall(
                    r"(?:esmfold|esm2)_[A-Za-z0-9_.-]+",
                    value,
                    flags=re.IGNORECASE,
                ):
                    token = match.rstrip(".,;:)]}")
                    tokens.add(token)
                    if token.lower().endswith((".pt", ".pth", ".ckpt")):
                        explicit_files.add(Path(token).name)

            if isinstance(node, ast.Call):
                name = callable_name(node.func).split(".")[-1]
                if name.lower().startswith(("esmfold", "esm2_")):
                    tokens.add(name)

    cleaned = set()
    for token in tokens:
        cleaned.add(
            re.sub(
                r"(-contact-regression)?[.](pt|pth|ckpt)$",
                "",
                token,
                flags=re.IGNORECASE,
            )
        )

    return {
        "model_tokens": sorted(cleaned),
        "explicit_filenames": sorted(explicit_files),
        "urls": sorted(urls),
    }

def freeze_model_cache(
    runtime: dict[str, Any],
    token_info: dict[str, Any],
) -> dict[str, Any]:
    hub_dir = Path(runtime["torch_hub_dir"]).expanduser().resolve()
    checkpoint_dir = hub_dir / "checkpoints"

    if not checkpoint_dir.is_dir():
        raise AuthorityError(
            f"TORCH_HUB_CHECKPOINT_DIR_MISSING:{checkpoint_dir}"
        )

    explicit = {
        x.lower() for x in token_info["explicit_filenames"]
    }
    tokens = [
        x.lower()
        for x in token_info["model_tokens"]
        if any(ch.isdigit() for ch in x)
    ]

    selected = []
    for path in checkpoint_dir.iterdir():
        if not path.is_file():
            continue
        path = path.resolve()
        if path.suffix.lower() not in (".pt", ".pth", ".ckpt"):
            continue
        name_low = path.name.lower()
        exact = name_low in explicit
        matched = [t for t in tokens if t and t in name_low]
        if not exact and not matched:
            continue
        selected.append({
            "path": str(path),
            "name": path.name,
            "size_bytes": path.stat().st_size,
            "match": (
                "EXPLICIT_FILENAME"
                if exact
                else "MODEL_TOKEN:" + ",".join(matched)
            ),
        })

    if not selected:
        raise AuthorityError(
            "NO_SOURCE_MATCHED_ESMFOLD_CACHE_FILES:"
            + json.dumps(token_info, sort_keys=True)
        )

    selected.sort(key=lambda x: x["path"])
    for rec in selected:
        rec["sha256"] = sha256_file(Path(rec["path"]))

    manifest_core = {
        "torch_hub_dir": str(hub_dir),
        "checkpoint_dir": str(checkpoint_dir),
        "files": selected,
    }

    return {
        **manifest_core,
        "selected_file_count": len(selected),
        "manifest_sha256": hashlib.sha256(
            canonical_bytes(manifest_core)
        ).hexdigest(),
    }

def current_cli_evidence(excerpts: Path) -> dict[str, Any]:
    text = excerpts.read_text(encoding="utf-8", errors="ignore")
    records = parse_json_section(
        text,
        "######## ESMFOLD SYMBOLIC COMMANDS ########",
        "######## INPROCESS CONSTRUCTORS ########",
    )
    flags = sorted(set(
        flag
        for rec in records
        for flag in re.findall(
            r"--[A-Za-z0-9][A-Za-z0-9_-]*",
            json.dumps(rec, sort_keys=True),
        )
    ))
    return {
        "record_count": len(records),
        "flags": flags,
    }

# ------------------------------------------------------------------
# 1. Preconditions.
# ------------------------------------------------------------------
require_sha(R31R2_SCRIPT, r31r2_script_sha, "R31_R2_SCRIPT")
require_sha(R30_SCRIPT, r30_script_sha, "R30_R2_SCRIPT")
require_sha(ADAPTER, adapter_sha, "R24_ADAPTER")
require_sha(ESMFOLD_BIN, esmfold_bin_sha, "ESMFOLD_BIN")

r30 = load_json(R30_REPORT)
if r30.get("status") != "PASS":
    raise AuthorityError("R30_R2_NOT_PASS")
if r30.get("worker_contract_ready") is not True:
    raise AuthorityError("R30_R2_WORKER_CONTRACT_NOT_READY")
if r30.get("blockers") != []:
    raise AuthorityError(
        "R30_R2_BLOCKERS_PRESENT:"
        + json.dumps(r30.get("blockers"), sort_keys=True)
    )

fold_path = Path(r30["console_entry_target_path"]).resolve()
fold_sha = r30["console_entry_target_sha256"]
pretrained_path = Path(r30["pretrained_source_path"]).resolve()
pretrained_sha = r30["pretrained_source_sha256"]

require_sha(fold_path, fold_sha, "ESM_SCRIPTS_FOLD_SOURCE")
require_sha(pretrained_path, pretrained_sha, "ESM_PRETRAINED_SOURCE")

# ------------------------------------------------------------------
# 2. Repair exact persistence handoff.
# ------------------------------------------------------------------
pipeline = parse_exact_pipeline(fold_path)

if pipeline["pipeline_resolved"] is not True:
    raise AuthorityError(
        "OUTPUT_TO_PDB_PERSISTENCE_PIPELINE_UNRESOLVED:"
        + json.dumps(pipeline["pipelines"], sort_keys=True)
    )

selected_pipeline = pipeline["selected_pipeline"]

# ------------------------------------------------------------------
# 3. Runtime + exact dependency cache.
# ------------------------------------------------------------------
runtime = runtime_metadata(ESMFOLD_PYTHON)
specs = exact_spec_paths(
    ESMFOLD_PYTHON,
    ["esm.esmfold.v1.pretrained"],
)
v1_pretrained = None
origin = specs.get("esm.esmfold.v1.pretrained")
if isinstance(origin, str) and Path(origin).is_file():
    v1_pretrained = Path(origin).resolve()

dependency_paths = [pretrained_path]
if v1_pretrained is not None:
    dependency_paths.append(v1_pretrained)

token_info = collect_model_tokens(dependency_paths)
model_cache = freeze_model_cache(runtime, token_info)
cli_evidence = current_cli_evidence(R28_EXCERPTS)

response_semantic = (
    "PDB_TEXT_ELEMENT_FROM_MODEL_OUTPUT_TO_PDB_OF_MODEL_INFER_OUTPUT"
)

# ------------------------------------------------------------------
# 4. Frozen protocol / ownership.
# ------------------------------------------------------------------
request_schema = {
    "protocol": {"type": "literal", "value": PROTOCOL},
    "op": {
        "type": "enum",
        "values": ["health", "predict", "close"],
    },
    "request_id": {"type": "non_empty_string", "required": True},
    "predict": {
        "records": {
            "type": "non_empty_list",
            "item": {
                "record_id": {"type": "non_empty_string"},
                "sequence": {"type": "non_empty_amino_acid_string"},
            },
        },
        "runtime_options": {
            "policy":
                "BOUND_AT_WORKER_START_FROM_FROZEN_CURRENT_CLI_SEMANTICS",
            "current_cli_flags": cli_evidence["flags"],
            "per_request_model_reload_forbidden": True,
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
        "model_cache_manifest_sha256": model_cache["manifest_sha256"],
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
            {"record_id": "echo", "pdb_text": response_semantic}
        ],
        "errors": [
            {
                "record_id": "record_or_null",
                "error_type": "string",
                "message": "string",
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
    "transport": "ONE_JSON_OBJECT_PER_LINE_UTF8",
    "stdout_reserved_for_protocol_jsonl": True,
    "library_stdout_redirected_to_stderr": True,
    "one_response_per_request": True,
    "request_id_echo_required": True,
    "model_load_once_before_ready": True,
    "same_model_reused_across_predict_requests": True,
    "per_request_model_reload_forbidden": True,
    "worker_reused_across_terminal_rounds": True,
    "pdb_text_persisted_by_main_environment_client": True,
    "worker_must_not_modify_learning_cycle_state": True,
}

process_contract = {
    "worker_target": "scripts/workers/esmfold_resident_jsonl_worker.py",
    "client_target": "src/foldbindrl/runtime/esmfold_resident_worker_client.py",
    "adapter_target": "src/foldbindrl/runtime/esmfold_run_scoped_adapter.py",
    "launch": {
        "python": str(ESMFOLD_PYTHON),
        "shell": False,
        "stdin": "PIPE",
        "stdout": "PIPE",
        "stderr": "DEDICATED_RUN_LOG_FILE",
        "text": True,
        "bufsize": 1,
        "env": {
            "CUDA_VISIBLE_DEVICES": GPU_PHYSICAL,
            "PYTHONUNBUFFERED": "1",
        },
    },
    "ownership": {
        "client_stores_exact_popen_handle": True,
        "close_sends_jsonl_close_first": True,
        "wait_after_close_required": True,
        "terminate_only_owned_handle_after_timeout": True,
        "kill_only_owned_handle_as_last_resort": True,
        "broad_process_discovery_for_cleanup_forbidden": True,
        "pkill_forbidden": True,
        "killall_forbidden": True,
        "fuser_k_forbidden": True,
        "external_process_termination_forbidden": True,
    },
    "lifecycle": {
        "one_worker_per_controlled_multi_round_run": True,
        "rounds_share_same_worker": True,
        "worker_closed_at_run_end": True,
        "client_close_idempotent": True,
        "cleanup_on_exception_required": True,
    },
}

gpu_contract = {
    "physical_gpu": GPU_PHYSICAL,
    "cuda_visible_devices": GPU_PHYSICAL,
    "worker_visible_cuda_index": 0,
    "gpu_binding_frozen_for_run": True,
}

network_contract = {
    "silent_network_download_forbidden": True,
    "source_matched_model_cache_preflight_required": True,
    "all_selected_cache_files_must_match_sha256": True,
    "cache_miss_or_sha_mismatch": "FAIL_BEFORE_MODEL_CONSTRUCTOR",
    "runtime_download_guard_required": True,
}

# ------------------------------------------------------------------
# 5. Authority.
# ------------------------------------------------------------------
core = {
    "contract": AUTHORITY_CONTRACT,
    "protocol": PROTOCOL,
    "r31_r2_failed_script_sha256": r31r2_script_sha,
    "r30_r2_report_sha256": sha256_file(R30_REPORT),
    "r30_r2_script_sha256": r30_script_sha,
    "r24_adapter_sha256": adapter_sha,
    "esmfold_environment": {
        "python": str(ESMFOLD_PYTHON),
        "runtime_executable": runtime["executable"],
        "python_version": runtime["version"],
        "torch_version": runtime["torch_version"],
        "distributions": runtime["distributions"],
        "console_entry": str(ESMFOLD_BIN),
        "console_entry_sha256": esmfold_bin_sha,
    },
    "source_of_truth": {
        "fold_source_path": str(fold_path),
        "fold_source_sha256": fold_sha,
        "pretrained_source_path": str(pretrained_path),
        "pretrained_source_sha256": pretrained_sha,
        "esmfold_v1_pretrained_source_path":
            str(v1_pretrained) if v1_pretrained else None,
        "esmfold_v1_pretrained_source_sha256":
            sha256_file(v1_pretrained)
            if v1_pretrained and v1_pretrained.is_file()
            else None,
        "prediction_pipeline":
            selected_pipeline,
        "prediction_pipeline_mode":
            selected_pipeline["mode"],
        "response_semantic": response_semantic,
        "current_project_cli_evidence": cli_evidence,
    },
    "model_cache": model_cache,
    "model_dependency_token_evidence": token_info,
    "request_schema": request_schema,
    "response_schema": response_schema,
    "protocol_invariants": protocol_invariants,
    "process_contract": process_contract,
    "gpu_contract": gpu_contract,
    "network_contract": network_contract,
    "terminal_integration_boundary": {
        "terminal_only_runner_target":
            "scripts/run/run_controlled_terminal_only_evaluation.py",
        "worker_client_is_backend_for_r24_adapter": True,
        "whole_learning_cycle_config_forbidden": True,
        "mcts_inside_worker_forbidden": True,
        "native_backup_inside_worker_forbidden": True,
        "replay_inside_worker_forbidden": True,
        "training_inside_worker_forbidden": True,
        "promotion_inside_worker_forbidden": True,
        "registry_update_inside_worker_forbidden": True,
    },
    "execution_allowed_yet": False,
    "next": (
        "120F30E_R9F_C3_R8C13_R32_"
        "BACKUP_AND_IMPLEMENT_ESMFOLD_RESIDENT_JSONL_WORKER_"
        "AND_OWNED_CLIENT_WITH_UNIT_TESTS"
    ),
}

fingerprint = hashlib.sha256(canonical_bytes(core)).hexdigest()
document = {**core, "authority_fingerprint": fingerprint}
artifact_bytes = canonical_bytes(document)
artifact_sha = hashlib.sha256(artifact_bytes).hexdigest()

outdir = PROJECT / "cache/esmfold_resident_worker_authorities"
outdir.mkdir(parents=True, exist_ok=True)
authority_path = outdir / f"{artifact_sha}.json"

if authority_path.exists():
    if authority_path.read_bytes() != artifact_bytes:
        raise AuthorityError(
            f"AUTHORITY_CONTENT_ADDRESS_COLLISION:{authority_path}"
        )
    created = False
else:
    tmp = outdir / f".{artifact_sha}.tmp.{os.getpid()}"
    tmp.write_bytes(artifact_bytes)
    if sha256_file(tmp) != artifact_sha:
        tmp.unlink(missing_ok=True)
        raise AuthorityError("TEMP_AUTHORITY_SHA_DIFFERS")
    os.replace(tmp, authority_path)
    created = True

if sha256_file(authority_path) != artifact_sha:
    raise AuthorityError("FINAL_AUTHORITY_SHA_DIFFERS")
if load_json(authority_path) != document:
    raise AuthorityError("AUTHORITY_ROUNDTRIP_DIFFERS")

classification = (
    "R31_R2_PDB_PERSISTENCE_FALSE_NEGATIVE_REPAIRED_"
    "INFER_OUTPUT_TO_PDB_COLLECTION_ELEMENT_WRITE_PROVEN_"
    "SOURCE_MATCHED_CACHE_SHA_JSONL_GPU3_OWNED_PROCESS_"
    "AND_NO_NETWORK_AUTHORITY_READY_FOR_WORKER_CLIENT_IMPLEMENTATION"
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R31_R3",
    "status": "PASS",
    "classification": classification,
    "r31_r2_failure_repaired": True,
    "authority_contract": AUTHORITY_CONTRACT,
    "protocol": PROTOCOL,
    "authority_fingerprint": fingerprint,
    "authority_artifact_sha256": artifact_sha,
    "authority_path": str(authority_path),
    "authority_created": created,
    "prediction_pipeline_mode": selected_pipeline["mode"],
    "pdb_element_persistence_count":
        len(selected_pipeline["pdb_element_persistence"]),
    "model_cache_file_count": model_cache["selected_file_count"],
    "model_cache_manifest_sha256": model_cache["manifest_sha256"],
    "gpu_physical": GPU_PHYSICAL,
    "request_schema_frozen": True,
    "response_schema_frozen": True,
    "process_ownership_frozen": True,
    "model_cache_sha_frozen": True,
    "silent_network_download_forbidden": True,
    "r24_adapter_reusable": True,
    "source_modified": False,
    "adapter_modified": False,
    "cache_modified": created,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "gpu_used": False,
    "esmfold_model_loaded": False,
    "esmfold_inference_executed": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "production_execution_allowed": False,
    "next": core["next"],
}

REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        "R31_R2_FAILURE_REPAIRED=true",
        f"AUTHORITY_CONTRACT={AUTHORITY_CONTRACT}",
        f"PROTOCOL={PROTOCOL}",
        f"AUTHORITY_FINGERPRINT={fingerprint}",
        f"AUTHORITY_ARTIFACT_SHA256={artifact_sha}",
        f"AUTHORITY={authority_path}",
        f"AUTHORITY_CREATED={'true' if created else 'false'}",
        f"PREDICTION_PIPELINE_MODE={selected_pipeline['mode']}",
        f"PDB_ELEMENT_PERSISTENCE_COUNT={len(selected_pipeline['pdb_element_persistence'])}",
        f"MODEL_CACHE_FILE_COUNT={model_cache['selected_file_count']}",
        f"MODEL_CACHE_MANIFEST_SHA256={model_cache['manifest_sha256']}",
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
    ]) + "\n",
    encoding="utf-8",
)

EXCERPTS.write_text(
    "######## EXACT PDB PERSISTENCE PIPELINE ########\n"
    + json.dumps(pipeline, indent=2, sort_keys=True, default=str)
    + "\n\n######## ESMFOLD RUNTIME ########\n"
    + json.dumps(runtime, indent=2, sort_keys=True, default=str)
    + "\n\n######## MODEL TOKENS ########\n"
    + json.dumps(token_info, indent=2, sort_keys=True, default=str)
    + "\n\n######## MODEL CACHE ########\n"
    + json.dumps(model_cache, indent=2, sort_keys=True, default=str)
    + "\n\n######## AUTHORITY DOCUMENT ########\n"
    + json.dumps(document, indent=2, sort_keys=True, default=str)
    + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R31_R3 FAILURE ====="
  tail -420 "$LOG"
  fail "$rc" "ESMFOLD_RESIDENT_WORKER_AUTHORITY_R3_FREEZE_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R31_R2_FAILURE_REPAIRED|AUTHORITY_CONTRACT|PROTOCOL|AUTHORITY_FINGERPRINT|AUTHORITY_ARTIFACT_SHA256|AUTHORITY|AUTHORITY_CREATED|PREDICTION_PIPELINE_MODE|PDB_ELEMENT_PERSISTENCE_COUNT|MODEL_CACHE_FILE_COUNT|MODEL_CACHE_MANIFEST_SHA256|GPU_PHYSICAL|REQUEST_SCHEMA_FROZEN|RESPONSE_SCHEMA_FROZEN|PROCESS_OWNERSHIP_FROZEN|MODEL_CACHE_SHA_FROZEN|SILENT_NETWORK_DOWNLOAD_FORBIDDEN|R24_ADAPTER_REUSABLE|SOURCE_MODIFIED|ADAPTER_MODIFIED|CACHE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|PRODUCTION_EXECUTION_ALLOWED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
