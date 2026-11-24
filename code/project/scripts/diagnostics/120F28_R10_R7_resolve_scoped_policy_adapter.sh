#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R7
# Scope-aware read-only resolution of production adapter.infer_batch and encode_leaf.
#
# R10_R6 found:
#   infer_batch=adapter.infer_batch
#   encode_leaf=encode_leaf
# but its top-level-only symbol resolver could not see that both bindings are
# created inside the runner's enclosing function scope.
#
# This stage performs lexical-scope-aware AST resolution around the exact
# execute_resumable_search_wave(...) call and follows:
#   adapter -> constructor/class/import -> infer_batch method
#   encode_leaf -> nested/local function definition
#   adapter constructor args -> model/checkpoint/device dependencies
#   model assignment -> class/loader/state_dict/eval/device path
#
# It does NOT import/execute the runner itself and does NOT run inference.
#
# Safety:
#   READ_ONLY; CPU only; no GPU; no model inference; no cache/tree/ledger/source
#   mutation; checkpoint bytes are only SHA-verified.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R7_resolve_scoped_policy_adapter.sh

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

    local r10r6_report="$log_root/120F28_R10_R6_infer_batch_callable.json"

    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R10_R7_scoped_policy_adapter.log"
    local report="$log_root/120F28_R10_R7_scoped_policy_adapter.json"
    local summary="$log_root/120F28_R10_R7_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" "$checkpoint" \
        "$r10r6_report" "$expanded_runner" "$continuation_runner"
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
            echo "STAGE_120F28_R10_R7_STATUS=FAIL"
            echo "REASON=SCOPED_POLICY_ADAPTER_AUDIT_PREREQUISITE_DIFFERS"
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
        "$r10r6_report" "$checkpoint" "$checkpoint_sha" "$report" \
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
    r10r6_s, checkpoint_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
r10r6_p = Path(r10r6_s)
checkpoint_p = Path(checkpoint_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


def read(path):
    return path.read_text(encoding="utf-8")


def up(node):
    return getattr(node, "_parent", None)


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


def number_source(lines, node, pad=0):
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


def containing_scope(node):
    cur = up(node)
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef, ast.Module)):
            return cur
        cur = up(cur)
    return None


def module_import_table(tree):
    table = {}
    for node in tree.body:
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
        elif isinstance(node, ast.Import):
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


def scope_statements(scope):
    return list(getattr(scope, "body", []))


def assignment_targets(node):
    names = []
    if isinstance(node, ast.Assign):
        for target in node.targets:
            if isinstance(target, ast.Name):
                names.append(target.id)
    elif isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
        names.append(node.target.id)
    return names


def resolve_local_before(scope, name, before_lineno, lines):
    candidates = []
    for stmt in scope_statements(scope):
        if getattr(stmt, "lineno", 10**9) >= before_lineno:
            continue
        if isinstance(stmt, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            if stmt.name == name:
                candidates.append({
                    "kind": type(stmt).__name__,
                    "lineno": stmt.lineno,
                    "node": stmt,
                    "source": number_source(lines, stmt),
                })
        elif isinstance(stmt, (ast.Assign, ast.AnnAssign)):
            if name in assignment_targets(stmt):
                value = stmt.value
                candidates.append({
                    "kind": type(stmt).__name__,
                    "lineno": stmt.lineno,
                    "node": stmt,
                    "value_node": value,
                    "value": unparse(value),
                    "source": number_source(lines, stmt),
                })
    if not candidates:
        return None
    return sorted(candidates, key=lambda x: x["lineno"])[-1]


def dotted_root(node):
    cur = node
    while isinstance(cur, ast.Attribute):
        cur = cur.value
    return cur.id if isinstance(cur, ast.Name) else None


def resolve_imported_object(name, imports):
    rec = imports.get(name)
    if not rec:
        return None
    try:
        if rec["kind"] == "ImportFrom":
            mod = importlib.import_module(rec["module"])
            obj = getattr(mod, rec["symbol"])
            return {
                "status": "PASS",
                "module": rec["module"],
                "symbol": rec["symbol"],
                "object_module": getattr(obj, "__module__", None),
                "object_name": getattr(obj, "__name__", type(obj).__name__),
                "signature": safe_sig(obj),
                "source": safe_src(obj),
                "file": str(Path(inspect.getsourcefile(obj)).resolve())
                    if inspect.getsourcefile(obj) else None,
            }
        if rec["kind"] == "Import":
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
            "import": rec,
        }
    return None


def names_loaded(node):
    return sorted({
        x.id for x in ast.walk(node)
        if isinstance(x, ast.Name) and isinstance(x.ctx, ast.Load)
    })


def analyze_runner(path):
    source = read(path)
    lines = source.splitlines()
    tree = ast.parse(source)
    attach_parents(tree)
    imports = module_import_table(tree)

    execute_calls = [
        n for n in ast.walk(tree)
        if isinstance(n, ast.Call)
        and "execute_resumable_search_wave" in unparse(n.func)
    ]
    if len(execute_calls) != 1:
        raise RuntimeError(
            f"{path}: expected one execute_resumable_search_wave call, "
            f"found {len(execute_calls)}"
        )

    call = execute_calls[0]
    scope = containing_scope(call)
    if scope is None:
        raise RuntimeError(f"{path}: execute call scope unavailable")

    kwargs = {
        kw.arg: kw.value for kw in call.keywords if kw.arg is not None
    }
    infer_expr = kwargs.get("infer_batch")
    encode_expr = kwargs.get("encode_leaf")
    if infer_expr is None or encode_expr is None:
        raise RuntimeError(f"{path}: infer_batch/encode_leaf wiring absent")

    # Resolve adapter from adapter.infer_batch.
    adapter_root = dotted_root(infer_expr)
    adapter_binding = (
        resolve_local_before(scope, adapter_root, call.lineno, lines)
        if adapter_root else None
    )

    adapter_constructor = None
    adapter_constructor_resolution = None
    adapter_infer_method = None
    adapter_infer_source = None
    adapter_infer_signature = None

    if adapter_binding and "value_node" in adapter_binding:
        value_node = adapter_binding["value_node"]
        if isinstance(value_node, ast.Call):
            adapter_constructor = unparse(value_node.func)
            constructor_root = dotted_root(value_node.func)
            if isinstance(value_node.func, ast.Name):
                constructor_name = value_node.func.id
                local_ctor = resolve_local_before(
                    scope, constructor_name, adapter_binding["lineno"], lines
                )
                if local_ctor:
                    adapter_constructor_resolution = {
                        "status": "LOCAL",
                        **{
                            k: v for k, v in local_ctor.items()
                            if k != "node" and k != "value_node"
                        },
                    }
                else:
                    adapter_constructor_resolution = resolve_imported_object(
                        constructor_name, imports
                    )
            elif constructor_root:
                adapter_constructor_resolution = resolve_imported_object(
                    constructor_root, imports
                )

            # Resolve actual class/object if simple imported constructor.
            if isinstance(value_node.func, ast.Name):
                rec = imports.get(value_node.func.id)
                if rec and rec["kind"] == "ImportFrom":
                    try:
                        mod = importlib.import_module(rec["module"])
                        cls = getattr(mod, rec["symbol"])
                        method = getattr(cls, "infer_batch", None)
                        if method is not None:
                            adapter_infer_method = (
                                f"{rec['module']}:{rec['symbol']}.infer_batch"
                            )
                            adapter_infer_source = safe_src(method)
                            adapter_infer_signature = safe_sig(method)
                    except Exception:
                        pass

    # Resolve encode_leaf as local nested function/assignment.
    encode_root = dotted_root(encode_expr)
    encode_binding = (
        resolve_local_before(scope, encode_root, call.lineno, lines)
        if encode_root else None
    )

    # Dependencies from adapter constructor assignment.
    adapter_dependencies = []
    if adapter_binding and "value_node" in adapter_binding:
        for name in names_loaded(adapter_binding["value_node"]):
            local = resolve_local_before(
                scope, name, adapter_binding["lineno"], lines
            )
            imported = resolve_imported_object(name, imports)
            adapter_dependencies.append({
                "name": name,
                "local_binding": (
                    {k: v for k, v in local.items()
                     if k not in ("node", "value_node")}
                    if local else None
                ),
                "import_resolution": imported,
            })

    # Dependencies from encode_leaf body.
    encode_dependencies = []
    if encode_binding and isinstance(
        encode_binding.get("node"),
        (ast.FunctionDef, ast.AsyncFunctionDef),
    ):
        fn = encode_binding["node"]
        params = {a.arg for a in fn.args.args}
        params |= {a.arg for a in fn.args.kwonlyargs}
        loaded = set(names_loaded(fn))
        # subtract locally stored names
        stored = {
            n.id for n in ast.walk(fn)
            if isinstance(n, ast.Name)
            and isinstance(n.ctx, (ast.Store, ast.Param))
        }
        for name in sorted(loaded - params - stored):
            local = resolve_local_before(
                scope, name, encode_binding["lineno"], lines
            )
            imported = resolve_imported_object(name, imports)
            encode_dependencies.append({
                "name": name,
                "local_binding": (
                    {k: v for k, v in local.items()
                     if k not in ("node", "value_node")}
                    if local else None
                ),
                "import_resolution": imported,
            })

    # Collect all likely model/checkpoint/device assignments in enclosing scope.
    runtime_assignments = []
    for stmt in scope_statements(scope):
        if getattr(stmt, "lineno", 10**9) >= call.lineno:
            continue
        if not isinstance(stmt, (ast.Assign, ast.AnnAssign)):
            continue
        text = number_source(lines, stmt)
        low = text.lower()
        if any(token in low for token in (
            "adapter",
            "model",
            "checkpoint",
            "device",
            "cuda",
            "load_state_dict",
            "torch.load",
            ".eval(",
            ".to(",
        )):
            runtime_assignments.append({
                "lineno": stmt.lineno,
                "source": text,
            })

    # Also collect expression statements such as model.load_state_dict(), model.eval().
    runtime_exprs = []
    for stmt in scope_statements(scope):
        if getattr(stmt, "lineno", 10**9) >= call.lineno:
            continue
        if isinstance(stmt, ast.Expr):
            text = number_source(lines, stmt)
            low = text.lower()
            if any(token in low for token in (
                "load_state_dict",
                ".eval(",
                ".to(",
                "cuda",
            )):
                runtime_exprs.append({
                    "lineno": stmt.lineno,
                    "source": text,
                })

    return {
        "runner": str(path),
        "enclosing_scope_name": getattr(scope, "name", "<module>"),
        "enclosing_scope_lineno": getattr(scope, "lineno", 1),
        "execute_lineno": call.lineno,
        "execute_source": number_source(lines, call, pad=5),
        "infer_expression": unparse(infer_expr),
        "infer_root_name": adapter_root,
        "adapter_binding": (
            {k: v for k, v in adapter_binding.items()
             if k not in ("node", "value_node")}
            if adapter_binding else None
        ),
        "adapter_constructor": adapter_constructor,
        "adapter_constructor_resolution": adapter_constructor_resolution,
        "adapter_infer_method": adapter_infer_method,
        "adapter_infer_signature": adapter_infer_signature,
        "adapter_infer_source": adapter_infer_source,
        "adapter_dependencies": adapter_dependencies,
        "encode_expression": unparse(encode_expr),
        "encode_root_name": encode_root,
        "encode_binding": (
            {k: v for k, v in encode_binding.items()
             if k not in ("node", "value_node")}
            if encode_binding else None
        ),
        "encode_dependencies": encode_dependencies,
        "runtime_assignments": runtime_assignments,
        "runtime_expression_statements": runtime_exprs,
        "imports": imports,
    }


r10r6 = load(r10r6_p)
if r10r6.get("classification") != \
        "INFER_BATCH_EXPRESSION_FOUND_BUT_DEPENDENCY_UNRESOLVED":
    raise SystemExit("F28_R10_R7_R10_R6_CLASSIFICATION_DIFFERS")
if r10r6.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R7_CHECKPOINT_DIFFERS")

analyses = [
    analyze_runner(expanded_runner_p),
    analyze_runner(continuation_runner_p),
]

adapter_resolved_count = sum(
    x["adapter_binding"] is not None
    and x["adapter_constructor"] is not None
    for x in analyses
)
encode_resolved_count = sum(
    x["encode_binding"] is not None
    for x in analyses
)
adapter_method_resolved_count = sum(
    x["adapter_infer_source"] not in (None, "<source unavailable>")
    for x in analyses
)

# Compare production paths between the two runners.
adapter_constructors = sorted(set(
    x["adapter_constructor"] for x in analyses
    if x["adapter_constructor"]
))
adapter_method_sources = [
    x["adapter_infer_source"] for x in analyses
    if x["adapter_infer_source"]
]
adapter_method_source_sha = sorted(set(
    hashlib.sha256(s.encode("utf-8")).hexdigest()
    for s in adapter_method_sources
))
encode_sources = [
    x["encode_binding"]["source"] for x in analyses
    if x["encode_binding"] and x["encode_binding"].get("source")
]
encode_source_sha = sorted(set(
    hashlib.sha256(s.encode("utf-8")).hexdigest()
    for s in encode_sources
))

# Semantic flags from exact resolved adapter method and runner construction path.
blob = "\n".join(
    (x.get("adapter_infer_source") or "")
    + "\n"
    + "\n".join(y["source"] for y in x["runtime_assignments"])
    + "\n"
    + "\n".join(y["source"] for y in x["runtime_expression_statements"])
    for x in analyses
)
low = blob.lower()
flags = {
    "softmax": "softmax" in low,
    "policy_logits": "policy_logits" in low or "logits" in low,
    "legal_action_mask": "legal_action_mask" in low,
    "packing_action_mask": "packing_action_mask" in low,
    "torch_load": "torch.load" in low,
    "load_state_dict": "load_state_dict" in low,
    "eval": ".eval(" in low or ".eval()" in low,
    "cuda": "cuda" in low,
    "device": "device" in low,
    "no_grad": "no_grad" in low,
    "inference_mode": "inference_mode" in low,
    "detach_cpu": ".detach()" in low and ".cpu()" in low,
}

same_adapter_constructor = len(adapter_constructors) == 1
same_adapter_method = len(adapter_method_source_sha) == 1
same_encode_semantics = len(encode_source_sha) == 1

exact_runtime_ready = (
    adapter_resolved_count == 2
    and encode_resolved_count == 2
    and adapter_method_resolved_count == 2
    and checkpoint_p.is_file()
    and same_adapter_constructor
    and same_adapter_method
)

if exact_runtime_ready:
    classification = "SCOPED_ADAPTER_AND_ENCODE_LEAF_RUNTIME_FULLY_RESOLVED"
    next_action = "BUILD_FROZEN_GPU3_POLICY_SUPPORT_PROBE_FROM_EXACT_RUNNER_RUNTIME"
elif adapter_resolved_count == 2 and encode_resolved_count == 2:
    classification = "SCOPED_BINDINGS_RESOLVED_ADAPTER_METHOD_SOURCE_INCOMPLETE"
    next_action = "AUDIT_ADAPTER_CLASS_MODULE_AND_METHOD_DEFINITION"
else:
    classification = "SCOPED_RUNNER_BINDINGS_STILL_INCOMPLETE"
    next_action = "REVIEW_R10_R7_SCOPE_RESOLUTION_REPORT"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "checkpoint_path": str(checkpoint_p),
    "runner_analyses": analyses,
    "adapter_resolved_count": adapter_resolved_count,
    "encode_leaf_resolved_count": encode_resolved_count,
    "adapter_infer_method_resolved_count": adapter_method_resolved_count,
    "unique_adapter_constructors": adapter_constructors,
    "unique_adapter_infer_method_source_sha256": adapter_method_source_sha,
    "unique_encode_leaf_source_sha256": encode_source_sha,
    "same_adapter_constructor": same_adapter_constructor,
    "same_adapter_infer_method": same_adapter_method,
    "same_encode_leaf_semantics": same_encode_semantics,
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

print("F28_R10_R7_AUDIT=PASS")
print("ADAPTER_RESOLVED_COUNT=", adapter_resolved_count)
print("ENCODE_LEAF_RESOLVED_COUNT=", encode_resolved_count)
print("ADAPTER_INFER_METHOD_RESOLVED_COUNT=", adapter_method_resolved_count)
print("UNIQUE_ADAPTER_CONSTRUCTOR_COUNT=", len(adapter_constructors))
print(
    "ADAPTER_CONSTRUCTORS=",
    json.dumps(adapter_constructors, sort_keys=True),
)
for i, row in enumerate(analyses, 1):
    print(f"RUNNER_{i}_SCOPE=", row["enclosing_scope_name"])
    print(f"RUNNER_{i}_INFER_EXPRESSION=", row["infer_expression"])
    print(
        f"RUNNER_{i}_ADAPTER_BINDING=",
        row["adapter_binding"]["source"]
        if row["adapter_binding"] else "UNRESOLVED",
    )
    print(
        f"RUNNER_{i}_ADAPTER_CONSTRUCTOR=",
        row["adapter_constructor"] or "UNRESOLVED",
    )
    print(
        f"RUNNER_{i}_ADAPTER_INFER_METHOD=",
        row["adapter_infer_method"] or "UNRESOLVED",
    )
    print(
        f"RUNNER_{i}_ADAPTER_INFER_SIGNATURE=",
        row["adapter_infer_signature"] or "UNRESOLVED",
    )
    print(f"RUNNER_{i}_ENCODE_EXPRESSION=", row["encode_expression"])
    print(
        f"RUNNER_{i}_ENCODE_BINDING_LINE=",
        row["encode_binding"]["lineno"]
        if row["encode_binding"] else "UNRESOLVED",
    )
print("SAME_ADAPTER_CONSTRUCTOR=", same_adapter_constructor)
print("SAME_ADAPTER_INFER_METHOD=", same_adapter_method)
print("SAME_ENCODE_LEAF_SEMANTICS=", same_encode_semantics)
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
            echo "STAGE_120F28_R10_R7_STATUS=FAIL"
            echo "REASON=SCOPED_POLICY_ADAPTER_AUDIT_FAILED"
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

    local classification next_action adapter_count encode_count method_count ctor_count ctors
    local same_ctor same_method same_encode softmax logits legal pack torchload state eval cuda ready
    local r1scope r1infer r1ctor r1method r1sig r1encode r1eline
    local r2scope r2infer r2ctor r2method r2sig r2encode r2eline

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    adapter_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["adapter_resolved_count"])' "$report")"
    encode_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["encode_leaf_resolved_count"])' "$report")"
    method_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["adapter_infer_method_resolved_count"])' "$report")"
    ctor_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["unique_adapter_constructors"]))' "$report")"
    ctors="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(json.dumps(d["unique_adapter_constructors"],separators=(",",":")))' "$report")"
    same_ctor="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["same_adapter_constructor"]).lower())' "$report")"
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

    # Compact runner-specific facts.
    r1scope="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][0]["enclosing_scope_name"])' "$report")"
    r1infer="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][0]["infer_expression"])' "$report")"
    r1ctor="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][0]["adapter_constructor"] or "UNRESOLVED")' "$report")"
    r1method="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][0]["adapter_infer_method"] or "UNRESOLVED")' "$report")"
    r1sig="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][0]["adapter_infer_signature"] or "UNRESOLVED")' "$report")"
    r1encode="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][0]["encode_expression"])' "$report")"
    r1eline="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["runner_analyses"][0]["encode_binding"];print(b["lineno"] if b else "UNRESOLVED")' "$report")"
    r2scope="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][1]["enclosing_scope_name"])' "$report")"
    r2infer="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][1]["infer_expression"])' "$report")"
    r2ctor="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][1]["adapter_constructor"] or "UNRESOLVED")' "$report")"
    r2method="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][1]["adapter_infer_method"] or "UNRESOLVED")' "$report")"
    r2sig="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][1]["adapter_infer_signature"] or "UNRESOLVED")' "$report")"
    r2encode="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runner_analyses"][1]["encode_expression"])' "$report")"
    r2eline="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["runner_analyses"][1]["encode_binding"];print(b["lineno"] if b else "UNRESOLVED")' "$report")"

    {
        echo "STAGE_120F28_R10_R7_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "ADAPTER_RESOLVED_COUNT=$adapter_count"
        echo "ENCODE_LEAF_RESOLVED_COUNT=$encode_count"
        echo "ADAPTER_INFER_METHOD_RESOLVED_COUNT=$method_count"
        echo "UNIQUE_ADAPTER_CONSTRUCTOR_COUNT=$ctor_count"
        echo "ADAPTER_CONSTRUCTORS=$ctors"
        echo "RUNNER_1_SCOPE=$r1scope"
        echo "RUNNER_1_INFER_EXPRESSION=$r1infer"
        echo "RUNNER_1_ADAPTER_CONSTRUCTOR=$r1ctor"
        echo "RUNNER_1_ADAPTER_INFER_METHOD=$r1method"
        echo "RUNNER_1_ADAPTER_INFER_SIGNATURE=$r1sig"
        echo "RUNNER_1_ENCODE_EXPRESSION=$r1encode"
        echo "RUNNER_1_ENCODE_BINDING_LINE=$r1eline"
        echo "RUNNER_2_SCOPE=$r2scope"
        echo "RUNNER_2_INFER_EXPRESSION=$r2infer"
        echo "RUNNER_2_ADAPTER_CONSTRUCTOR=$r2ctor"
        echo "RUNNER_2_ADAPTER_INFER_METHOD=$r2method"
        echo "RUNNER_2_ADAPTER_INFER_SIGNATURE=$r2sig"
        echo "RUNNER_2_ENCODE_EXPRESSION=$r2encode"
        echo "RUNNER_2_ENCODE_BINDING_LINE=$r2eline"
        echo "SAME_ADAPTER_CONSTRUCTOR=$same_ctor"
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
