#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R8
# Block-scope-aware read-only resolver for production policy inference wiring.
#
# R10_R7 correctly found that execute_resumable_search_wave(...) is inside main(),
# but its resolver only inspected statements directly in main.body. Production
# adapter / encode_leaf bindings can live inside try/with/if blocks while still
# belonging to main's runtime lexical scope.
#
# This audit recursively walks all compound blocks inside main() while excluding
# assignments inside nested function/class bodies. It resolves the exact nearest
# pre-call bindings for:
#   infer_batch=adapter.infer_batch
#   encode_leaf=encode_leaf
#
# It then resolves the adapter constructor/import/class and infer_batch method,
# captures encode_leaf source and free dependencies, and records the exact
# model/checkpoint/device/load_state_dict/eval path preceding the wave call.
#
# Safety:
#   READ_ONLY; CPU only; no GPU; no model inference; no source/cache/tree/ledger
#   mutation; checkpoint bytes are SHA-verified only.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R8_resolve_block_scoped_runtime.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local ledger="$project/cache/interleaved_terminal_candidate_ledgers/$ledger_sha.json"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"

    local r10r7_report="$log_root/120F28_R10_R7_scoped_policy_adapter.json"

    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R10_R8_block_scoped_runtime.log"
    local report="$log_root/120F28_R10_R8_block_scoped_runtime.json"
    local summary="$log_root/120F28_R10_R8_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" "$checkpoint" \
        "$r10r7_report" "$expanded_runner" "$continuation_runner"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >>"$log"
            preflight_rc=1
        fi
    done

    local p expected observed
    while IFS='|' read -r p expected; do
        [ -z "$p" ] && continue
        observed="$(sha256sum "$p" 2>>"$log" | awk '{print $1}')"
        if [ "$observed" != "$expected" ]; then
            echo "AUTHORITY_SHA_DIFFERS=$p EXPECTED=$expected OBSERVED=$observed" >>"$log"
            preflight_rc=1
        fi
    done <<EOF
$wave2|$wave2_sha
$f27_commit|$f27_commit_sha
$ledger|$ledger_sha
$checkpoint|$checkpoint_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R8_STATUS=FAIL"
            echo "REASON=BLOCK_SCOPED_RUNTIME_AUDIT_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "MODEL_INFERENCE_STARTED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$expanded_runner" "$continuation_runner" \
        "$r10r7_report" "$checkpoint" "$checkpoint_sha" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import hashlib
import importlib
import inspect
import json
import sys
from pathlib import Path

(
    project_s, expanded_runner_s, continuation_runner_s,
    r10r7_s, checkpoint_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
r10r7_p = Path(r10r7_s)
checkpoint_p = Path(checkpoint_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def read(path):
    return path.read_text(encoding="utf-8")


def unparse(node):
    try:
        return ast.unparse(node)
    except Exception:
        return "<unparseable>"


def safe_sig(obj):
    try:
        return str(inspect.signature(obj))
    except Exception:
        return "<unavailable>"


def safe_src(obj):
    try:
        return inspect.getsource(obj)
    except Exception:
        return "<source unavailable>"


def source_excerpt(lines, node, pad=0):
    lo = max(1, getattr(node, "lineno", 1) - pad)
    hi = min(
        len(lines),
        getattr(node, "end_lineno", getattr(node, "lineno", 1)) + pad,
    )
    return "\n".join(
        f"{i}:{lines[i-1]}" for i in range(lo, hi + 1)
    )


def attach_parents(tree):
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            child._parent = parent


def nearest_function_ancestor(node):
    cur = getattr(node, "_parent", None)
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur
        cur = getattr(cur, "_parent", None)
    return None


def belongs_to_runtime_scope(node, scope):
    # For a nested function/class definition itself, inspect its parent.
    cur = getattr(node, "_parent", None)
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur is scope
        if isinstance(cur, ast.ClassDef):
            return False
        cur = getattr(cur, "_parent", None)
    return False


def target_names(node):
    names = []
    if isinstance(node, ast.Assign):
        targets = node.targets
    elif isinstance(node, ast.AnnAssign):
        targets = [node.target]
    elif isinstance(node, ast.NamedExpr):
        targets = [node.target]
    else:
        targets = []
    for target in targets:
        for sub in ast.walk(target):
            if isinstance(sub, ast.Name) and isinstance(sub.ctx, ast.Store):
                names.append(sub.id)
    return sorted(set(names))


def build_import_table(tree, scope, before_lineno):
    table = {}
    for node in ast.walk(tree):
        if getattr(node, "lineno", 10**9) >= before_lineno:
            continue
        # Module imports are allowed; local imports must belong to main runtime.
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            f = nearest_function_ancestor(node)
            if f is not None and f is not scope:
                continue
            if isinstance(node, ast.ImportFrom):
                for alias in node.names:
                    local = alias.asname or alias.name
                    table[local] = {
                        "kind": "ImportFrom",
                        "module": node.module,
                        "symbol": alias.name,
                        "asname": alias.asname,
                        "lineno": node.lineno,
                    }
            else:
                for alias in node.names:
                    local = alias.asname or alias.name.split(".")[0]
                    table[local] = {
                        "kind": "Import",
                        "module": alias.name,
                        "symbol": None,
                        "asname": alias.asname,
                        "lineno": node.lineno,
                    }
    return table


def resolve_import(name, imports):
    rec = imports.get(name)
    if not rec:
        return None
    try:
        if rec["kind"] == "ImportFrom":
            mod = importlib.import_module(rec["module"])
            obj = getattr(mod, rec["symbol"])
            file = inspect.getsourcefile(obj)
            return {
                "status": "PASS",
                "module": rec["module"],
                "symbol": rec["symbol"],
                "signature": safe_sig(obj),
                "source": safe_src(obj),
                "file": str(Path(file).resolve()) if file else None,
            }
        mod = importlib.import_module(rec["module"])
        return {
            "status": "PASS",
            "module": rec["module"],
            "symbol": None,
            "file": getattr(mod, "__file__", None),
        }
    except Exception as exc:
        return {
            "status": "FAIL",
            "exception_type": type(exc).__name__,
            "exception": str(exc),
            "import_record": rec,
        }


def root_name(expr):
    cur = expr
    while isinstance(cur, ast.Attribute):
        cur = cur.value
    return cur.id if isinstance(cur, ast.Name) else None


def all_runtime_bindings(scope, name, before_lineno, lines):
    rows = []
    for node in ast.walk(scope):
        if getattr(node, "lineno", 10**9) >= before_lineno:
            continue
        if not belongs_to_runtime_scope(node, scope):
            continue

        if isinstance(node, (ast.Assign, ast.AnnAssign, ast.NamedExpr)):
            if name in target_names(node):
                value = node.value
                rows.append({
                    "kind": type(node).__name__,
                    "lineno": node.lineno,
                    "end_lineno": getattr(node, "end_lineno", node.lineno),
                    "value": unparse(value),
                    "value_node": value,
                    "source": source_excerpt(lines, node),
                })
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            if node.name == name:
                rows.append({
                    "kind": type(node).__name__,
                    "lineno": node.lineno,
                    "end_lineno": getattr(node, "end_lineno", node.lineno),
                    "node": node,
                    "source": source_excerpt(lines, node),
                })
    return sorted(rows, key=lambda x: x["lineno"])


def free_names(fn):
    params = {a.arg for a in fn.args.args}
    params |= {a.arg for a in fn.args.kwonlyargs}
    params |= {a.arg for a in getattr(fn.args, "posonlyargs", [])}
    if fn.args.vararg:
        params.add(fn.args.vararg.arg)
    if fn.args.kwarg:
        params.add(fn.args.kwarg.arg)
    stores = {
        x.id for x in ast.walk(fn)
        if isinstance(x, ast.Name)
        and isinstance(x.ctx, (ast.Store, ast.Param))
    }
    loads = {
        x.id for x in ast.walk(fn)
        if isinstance(x, ast.Name) and isinstance(x.ctx, ast.Load)
    }
    import builtins
    return sorted(loads - stores - params - set(dir(builtins)))


def resolve_constructor(expr, scope, before_lineno, lines, imports):
    if not isinstance(expr, ast.Call):
        return {
            "status": "NOT_A_CALL",
            "expression": unparse(expr),
        }
    func = expr.func
    name = root_name(func)
    result = {
        "status": "PARTIAL",
        "call": unparse(expr),
        "constructor_expression": unparse(func),
        "constructor_root": name,
        "arguments": [unparse(x) for x in expr.args],
        "keywords": {
            kw.arg: unparse(kw.value)
            for kw in expr.keywords if kw.arg is not None
        },
    }

    if isinstance(func, ast.Name):
        local = all_runtime_bindings(
            scope, func.id, before_lineno, lines
        )
        if local:
            result["local_constructor_bindings"] = [
                {k: v for k, v in row.items()
                 if k not in ("node", "value_node")}
                for row in local
            ]
        imp = resolve_import(func.id, imports)
        if imp:
            result["import_resolution"] = imp
            if imp.get("status") == "PASS" and imp.get("module") and imp.get("symbol"):
                try:
                    mod = importlib.import_module(imp["module"])
                    cls = getattr(mod, imp["symbol"])
                    result["runtime_class_signature"] = safe_sig(cls)
                    method = getattr(cls, "infer_batch", None)
                    if method is not None:
                        result["infer_batch_method"] = {
                            "qualified_name":
                                f"{imp['module']}:{imp['symbol']}.infer_batch",
                            "signature": safe_sig(method),
                            "source": safe_src(method),
                            "file": str(Path(inspect.getsourcefile(method)).resolve())
                                if inspect.getsourcefile(method) else None,
                        }
                    result["status"] = "RESOLVED_IMPORTED_CLASS"
                except Exception as exc:
                    result["runtime_class_error"] = (
                        type(exc).__name__ + ": " + str(exc)
                    )
    elif isinstance(func, ast.Attribute) and name:
        imp = resolve_import(name, imports)
        if imp:
            result["root_import_resolution"] = imp
            try:
                # Resolve attribute chain against imported module.
                rec = imports.get(name)
                if rec and rec["kind"] == "Import":
                    obj = importlib.import_module(rec["module"])
                    parts = unparse(func).split(".")[1:]
                    for part in parts:
                        obj = getattr(obj, part)
                    result["runtime_class_signature"] = safe_sig(obj)
                    method = getattr(obj, "infer_batch", None)
                    if method is not None:
                        result["infer_batch_method"] = {
                            "qualified_name":
                                unparse(func) + ".infer_batch",
                            "signature": safe_sig(method),
                            "source": safe_src(method),
                            "file": str(Path(inspect.getsourcefile(method)).resolve())
                                if inspect.getsourcefile(method) else None,
                        }
                    result["status"] = "RESOLVED_ATTRIBUTE_CLASS"
            except Exception as exc:
                result["runtime_class_error"] = (
                    type(exc).__name__ + ": " + str(exc)
                )
    return result


def analyze_runner(path):
    source = read(path)
    lines = source.splitlines()
    tree = ast.parse(source)
    attach_parents(tree)

    execute_calls = [
        node for node in ast.walk(tree)
        if isinstance(node, ast.Call)
        and "execute_resumable_search_wave" in unparse(node.func)
    ]
    if len(execute_calls) != 1:
        raise RuntimeError(
            f"{path}: execute call count differs: {len(execute_calls)}"
        )

    call = execute_calls[0]
    scope = nearest_function_ancestor(call)
    if scope is None:
        raise RuntimeError(f"{path}: enclosing function unavailable")

    kwargs = {
        kw.arg: kw.value for kw in call.keywords if kw.arg is not None
    }
    infer_expr = kwargs.get("infer_batch")
    encode_expr = kwargs.get("encode_leaf")
    if infer_expr is None or encode_expr is None:
        raise RuntimeError(f"{path}: required wiring absent")

    imports = build_import_table(tree, scope, call.lineno)

    adapter_name = root_name(infer_expr)
    encode_name = root_name(encode_expr)

    adapter_candidates = all_runtime_bindings(
        scope, adapter_name, call.lineno, lines
    )
    encode_candidates = all_runtime_bindings(
        scope, encode_name, call.lineno, lines
    )

    nearest_adapter = adapter_candidates[-1] if adapter_candidates else None
    nearest_encode = encode_candidates[-1] if encode_candidates else None

    constructor_resolution = None
    if nearest_adapter and "value_node" in nearest_adapter:
        constructor_resolution = resolve_constructor(
            nearest_adapter["value_node"],
            scope,
            nearest_adapter["lineno"],
            lines,
            imports,
        )

    encode_free = []
    encode_dependency_bindings = {}
    if nearest_encode and isinstance(
        nearest_encode.get("node"),
        (ast.FunctionDef, ast.AsyncFunctionDef),
    ):
        encode_free = free_names(nearest_encode["node"])
        for name in encode_free:
            local = all_runtime_bindings(
                scope, name, nearest_encode["lineno"], lines
            )
            imp = resolve_import(name, imports)
            encode_dependency_bindings[name] = {
                "local_bindings": [
                    {k: v for k, v in row.items()
                     if k not in ("node", "value_node")}
                    for row in local
                ],
                "import_resolution": imp,
            }

    # Runtime statements before the execute call, recursively in main scope.
    runtime_evidence = []
    for node in ast.walk(scope):
        if getattr(node, "lineno", 10**9) >= call.lineno:
            continue
        if not belongs_to_runtime_scope(node, scope):
            continue
        if not isinstance(
            node,
            (ast.Assign, ast.AnnAssign, ast.NamedExpr, ast.Expr),
        ):
            continue
        text = unparse(node)
        low = text.lower()
        if any(token in low for token in (
            "adapter",
            "checkpoint",
            "torch.load",
            "load_state_dict",
            ".eval(",
            ".to(",
            "cuda",
            "device",
            "model",
        )):
            runtime_evidence.append({
                "lineno": node.lineno,
                "source": source_excerpt(lines, node),
            })

    return {
        "runner": str(path),
        "scope_name": scope.name,
        "scope_lineno": scope.lineno,
        "execute_lineno": call.lineno,
        "execute_source": source_excerpt(lines, call, pad=5),
        "infer_expression": unparse(infer_expr),
        "adapter_name": adapter_name,
        "adapter_candidate_count": len(adapter_candidates),
        "adapter_candidates": [
            {k: v for k, v in row.items()
             if k not in ("node", "value_node")}
            for row in adapter_candidates
        ],
        "nearest_adapter_binding": (
            {k: v for k, v in nearest_adapter.items()
             if k not in ("node", "value_node")}
            if nearest_adapter else None
        ),
        "adapter_constructor_resolution": constructor_resolution,
        "encode_expression": unparse(encode_expr),
        "encode_name": encode_name,
        "encode_candidate_count": len(encode_candidates),
        "encode_candidates": [
            {k: v for k, v in row.items()
             if k not in ("node", "value_node")}
            for row in encode_candidates
        ],
        "nearest_encode_binding": (
            {k: v for k, v in nearest_encode.items()
             if k not in ("node", "value_node")}
            if nearest_encode else None
        ),
        "encode_free_names": encode_free,
        "encode_dependency_bindings": encode_dependency_bindings,
        "runtime_evidence": sorted(
            runtime_evidence, key=lambda x: x["lineno"]
        ),
        "imports": imports,
    }


r10r7 = load(r10r7_p)
if r10r7.get("classification") != "SCOPED_RUNNER_BINDINGS_STILL_INCOMPLETE":
    raise SystemExit("F28_R10_R8_R10_R7_CLASSIFICATION_DIFFERS")
if r10r7.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R8_CHECKPOINT_DIFFERS")

analyses = [
    analyze_runner(expanded_runner_p),
    analyze_runner(continuation_runner_p),
]

adapter_binding_resolved = all(
    x["nearest_adapter_binding"] is not None for x in analyses
)
encode_binding_resolved = all(
    x["nearest_encode_binding"] is not None for x in analyses
)
adapter_method_resolved = all(
    x["adapter_constructor_resolution"] is not None
    and x["adapter_constructor_resolution"].get("infer_batch_method") is not None
    for x in analyses
)

adapter_method_shas = []
for x in analyses:
    c = x["adapter_constructor_resolution"] or {}
    m = c.get("infer_batch_method") or {}
    src = m.get("source")
    if src:
        adapter_method_shas.append(
            hashlib.sha256(src.encode("utf-8")).hexdigest()
        )
encode_shas = []
for x in analyses:
    b = x["nearest_encode_binding"]
    if b and b.get("source"):
        encode_shas.append(
            hashlib.sha256(
                b["source"].encode("utf-8")
            ).hexdigest()
        )

same_adapter_method = (
    len(adapter_method_shas) == 2
    and len(set(adapter_method_shas)) == 1
)
same_encode_leaf = (
    len(encode_shas) == 2 and len(set(encode_shas)) == 1
)

# Aggregate semantics.
blob_parts = []
for x in analyses:
    c = x["adapter_constructor_resolution"] or {}
    m = c.get("infer_batch_method") or {}
    blob_parts.append(m.get("source", ""))
    blob_parts.extend(y["source"] for y in x["runtime_evidence"])
    if x["nearest_encode_binding"]:
        blob_parts.append(x["nearest_encode_binding"].get("source", ""))
blob = "\n".join(blob_parts).lower()

flags = {
    "softmax": "softmax" in blob,
    "policy_logits": "policy_logits" in blob or "logits" in blob,
    "legal_action_mask": "legal_action_mask" in blob,
    "packing_action_mask": "packing_action_mask" in blob,
    "torch_load": "torch.load" in blob,
    "load_state_dict": "load_state_dict" in blob,
    "eval": ".eval(" in blob or ".eval()" in blob,
    "cuda": "cuda" in blob,
    "device": "device" in blob,
    "no_grad": "no_grad" in blob,
    "inference_mode": "inference_mode" in blob,
}

exact_runtime_ready = all((
    adapter_binding_resolved,
    encode_binding_resolved,
    adapter_method_resolved,
    same_adapter_method,
    checkpoint_p.is_file(),
))

if exact_runtime_ready:
    classification = "BLOCK_SCOPED_POLICY_RUNTIME_FULLY_RESOLVED"
    next_action = "BUILD_FROZEN_GPU3_POLICY_SUPPORT_PROBE_FROM_RESOLVED_RUNTIME"
elif adapter_binding_resolved and encode_binding_resolved:
    classification = "BLOCK_SCOPED_BINDINGS_FOUND_ADAPTER_METHOD_IMPORT_UNRESOLVED"
    next_action = "AUDIT_ADAPTER_CONSTRUCTOR_DEFINITION_ONLY"
else:
    classification = "BLOCK_SCOPED_BINDINGS_STILL_UNRESOLVED"
    next_action = "REVIEW_R10_R8_CANDIDATE_BINDINGS"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "checkpoint_path": str(checkpoint_p),
    "runner_analyses": analyses,
    "adapter_binding_resolved": adapter_binding_resolved,
    "encode_leaf_binding_resolved": encode_binding_resolved,
    "adapter_infer_method_resolved": adapter_method_resolved,
    "same_adapter_infer_method": same_adapter_method,
    "same_encode_leaf_semantics": same_encode_leaf,
    "adapter_infer_method_sha256": sorted(set(adapter_method_shas)),
    "encode_leaf_sha256": sorted(set(encode_shas)),
    "runtime_semantic_flags": flags,
    "exact_runtime_ready": exact_runtime_ready,
    "classification": classification,
    "next_action": next_action,
    "source_sha256": {
        "expanded_runner":
            hashlib.sha256(expanded_runner_p.read_bytes()).hexdigest(),
        "continuation_runner":
            hashlib.sha256(continuation_runner_p.read_bytes()).hexdigest(),
    },
    "gpu_used": False,
    "model_inference_started": False,
    "production_code_modified": False,
    "project_cache_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_artifact_modified": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R10_R8_AUDIT=PASS")
for i, row in enumerate(analyses, 1):
    print(f"RUNNER_{i}_SCOPE=", row["scope_name"])
    print(f"RUNNER_{i}_EXECUTE_LINE=", row["execute_lineno"])
    print(f"RUNNER_{i}_ADAPTER_CANDIDATE_COUNT=", row["adapter_candidate_count"])
    print(
        f"RUNNER_{i}_ADAPTER_BINDING_LINE=",
        row["nearest_adapter_binding"]["lineno"]
        if row["nearest_adapter_binding"] else "UNRESOLVED",
    )
    print(
        f"RUNNER_{i}_ADAPTER_BINDING_VALUE=",
        row["nearest_adapter_binding"].get("value", "NA")
        if row["nearest_adapter_binding"] else "UNRESOLVED",
    )
    c = row["adapter_constructor_resolution"] or {}
    print(
        f"RUNNER_{i}_ADAPTER_CONSTRUCTOR_STATUS=",
        c.get("status", "UNRESOLVED"),
    )
    m = c.get("infer_batch_method") or {}
    print(
        f"RUNNER_{i}_ADAPTER_INFER_METHOD=",
        m.get("qualified_name", "UNRESOLVED"),
    )
    print(
        f"RUNNER_{i}_ADAPTER_INFER_SIGNATURE=",
        m.get("signature", "UNRESOLVED"),
    )
    print(f"RUNNER_{i}_ENCODE_CANDIDATE_COUNT=", row["encode_candidate_count"])
    print(
        f"RUNNER_{i}_ENCODE_BINDING_LINE=",
        row["nearest_encode_binding"]["lineno"]
        if row["nearest_encode_binding"] else "UNRESOLVED",
    )
    print(
        f"RUNNER_{i}_ENCODE_FREE_NAMES=",
        ",".join(row["encode_free_names"]),
    )

print("ADAPTER_BINDING_RESOLVED=", adapter_binding_resolved)
print("ENCODE_LEAF_BINDING_RESOLVED=", encode_binding_resolved)
print("ADAPTER_INFER_METHOD_RESOLVED=", adapter_method_resolved)
print("SAME_ADAPTER_INFER_METHOD=", same_adapter_method)
print("SAME_ENCODE_LEAF_SEMANTICS=", same_encode_leaf)
print("RUNTIME_SOFTMAX_PRESENT=", flags["softmax"])
print("RUNTIME_POLICY_LOGITS_PRESENT=", flags["policy_logits"])
print("RUNTIME_LEGAL_ACTION_MASK_PRESENT=", flags["legal_action_mask"])
print("RUNTIME_PACKING_ACTION_MASK_PRESENT=", flags["packing_action_mask"])
print("RUNTIME_TORCH_LOAD_PRESENT=", flags["torch_load"])
print("RUNTIME_LOAD_STATE_DICT_PRESENT=", flags["load_state_dict"])
print("RUNTIME_EVAL_PRESENT=", flags["eval"])
print("RUNTIME_CUDA_PRESENT=", flags["cuda"])
print("EXACT_RUNTIME_READY=", exact_runtime_ready)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R8_STATUS=FAIL"
            echo "REASON=BLOCK_SCOPED_RUNTIME_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "MODEL_INFERENCE_STARTED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "CANDIDATE_LEDGER_UNCHANGED=true"
            echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action adapter_res encode_res method_res same_method same_encode
    local softmax logits legal pack torchload state eval cuda ready
    local r1ac r1al r1av r1cs r1method r1sig r1ec r1el r1free
    local r2ac r2al r2av r2cs r2method r2sig r2ec r2el r2free

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    adapter_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["adapter_binding_resolved"]).lower())' "$report")"
    encode_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["encode_leaf_binding_resolved"]).lower())' "$report")"
    method_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["adapter_infer_method_resolved"]).lower())' "$report")"
    same_method="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["same_adapter_infer_method"]).lower())' "$report")"
    same_encode="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["same_encode_leaf_semantics"]).lower())' "$report")"
    softmax="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["softmax"]).lower())' "$report")"
    logits="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["policy_logits"]).lower())' "$report")"
    legal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["legal_action_mask"]).lower())' "$report")"
    pack="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["packing_action_mask"]).lower())' "$report")"
    torchload="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["torch_load"]).lower())' "$report")"
    state="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["load_state_dict"]).lower())' "$report")"
    eval="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["eval"]).lower())' "$report")"
    cuda="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runtime_semantic_flags"]["cuda"]).lower())' "$report")"
    ready="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["exact_runtime_ready"]).lower())' "$report")"

    # Runner compact fields
    read_runner_fields() {
        local idx="$1"
        local prefix="$2"
        eval "${prefix}ac=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];print(r["adapter_candidate_count"])' "$report" "$idx")\""
        eval "${prefix}al=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];b=r["nearest_adapter_binding"];print(b["lineno"] if b else "UNRESOLVED")' "$report" "$idx")\""
        eval "${prefix}av=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];b=r["nearest_adapter_binding"];print(b.get("value","NA") if b else "UNRESOLVED")' "$report" "$idx")\""
        eval "${prefix}cs=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];c=r["adapter_constructor_resolution"] or {};print(c.get("status","UNRESOLVED"))' "$report" "$idx")\""
        eval "${prefix}method=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];m=(r["adapter_constructor_resolution"] or {}).get("infer_batch_method") or {};print(m.get("qualified_name","UNRESOLVED"))' "$report" "$idx")\""
        eval "${prefix}sig=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];m=(r["adapter_constructor_resolution"] or {}).get("infer_batch_method") or {};print(m.get("signature","UNRESOLVED"))' "$report" "$idx")\""
        eval "${prefix}ec=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];print(r["encode_candidate_count"])' "$report" "$idx")\""
        eval "${prefix}el=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];b=r["nearest_encode_binding"];print(b["lineno"] if b else "UNRESOLVED")' "$report" "$idx")\""
        eval "${prefix}free=\"\$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));r=d["runner_analyses"][int(sys.argv[2])];print(",".join(r["encode_free_names"]))' "$report" "$idx")\""
    }

    read_runner_fields 0 r1
    read_runner_fields 1 r2

    {
        echo "STAGE_120F28_R10_R8_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "RUNNER_1_ADAPTER_CANDIDATE_COUNT=$r1ac"
        echo "RUNNER_1_ADAPTER_BINDING_LINE=$r1al"
        echo "RUNNER_1_ADAPTER_BINDING_VALUE=$r1av"
        echo "RUNNER_1_ADAPTER_CONSTRUCTOR_STATUS=$r1cs"
        echo "RUNNER_1_ADAPTER_INFER_METHOD=$r1method"
        echo "RUNNER_1_ADAPTER_INFER_SIGNATURE=$r1sig"
        echo "RUNNER_1_ENCODE_CANDIDATE_COUNT=$r1ec"
        echo "RUNNER_1_ENCODE_BINDING_LINE=$r1el"
        echo "RUNNER_1_ENCODE_FREE_NAMES=$r1free"
        echo "RUNNER_2_ADAPTER_CANDIDATE_COUNT=$r2ac"
        echo "RUNNER_2_ADAPTER_BINDING_LINE=$r2al"
        echo "RUNNER_2_ADAPTER_BINDING_VALUE=$r2av"
        echo "RUNNER_2_ADAPTER_CONSTRUCTOR_STATUS=$r2cs"
        echo "RUNNER_2_ADAPTER_INFER_METHOD=$r2method"
        echo "RUNNER_2_ADAPTER_INFER_SIGNATURE=$r2sig"
        echo "RUNNER_2_ENCODE_CANDIDATE_COUNT=$r2ec"
        echo "RUNNER_2_ENCODE_BINDING_LINE=$r2el"
        echo "RUNNER_2_ENCODE_FREE_NAMES=$r2free"
        echo "ADAPTER_BINDING_RESOLVED=$adapter_res"
        echo "ENCODE_LEAF_BINDING_RESOLVED=$encode_res"
        echo "ADAPTER_INFER_METHOD_RESOLVED=$method_res"
        echo "SAME_ADAPTER_INFER_METHOD=$same_method"
        echo "SAME_ENCODE_LEAF_SEMANTICS=$same_encode"
        echo "RUNTIME_SOFTMAX_PRESENT=$softmax"
        echo "RUNTIME_POLICY_LOGITS_PRESENT=$logits"
        echo "RUNTIME_LEGAL_ACTION_MASK_PRESENT=$legal"
        echo "RUNTIME_PACKING_ACTION_MASK_PRESENT=$pack"
        echo "RUNTIME_TORCH_LOAD_PRESENT=$torchload"
        echo "RUNTIME_LOAD_STATE_DICT_PRESENT=$state"
        echo "RUNTIME_EVAL_PRESENT=$eval"
        echo "RUNTIME_CUDA_PRESENT=$cuda"
        echo "EXACT_RUNTIME_READY=$ready"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
        echo "MODEL_INFERENCE_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "REPORT=$report"
        echo "LOG=$log"
    } | tee "$summary"
}

main "$@"
