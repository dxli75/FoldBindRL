#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R9
# Final pre-GPU read-only contract audit for the exact production policy runtime.
#
# R10_R8 postcheck established:
#   adapter = ActiveGPU3WaveInferenceAdapter(active)
#   adapter.infer_batch = production inference callable
#   encode_leaf is resolved in both runners
#   all frozen scientific authorities are unchanged
#
# This stage resolves the remaining construction details needed to build a
# scientifically exact GPU3 policy-probability support probe:
#   - binding and constructor of `active`
#   - ActiveGPU3WaveInferenceAdapter constructor + infer_batch source
#   - upstream active runtime class/functions and signatures
#   - exact checkpoint/model/device/eval/load path
#   - encoder/sample_by_root/initial_budget bindings
#   - semantic (AST-normalized) comparison of the two encode_leaf closures
#
# It does NOT load the checkpoint into GPU and does NOT run model inference.
#
# Safety:
#   READ_ONLY; CPU only; no GPU; no model inference; no source/cache/tree/ledger
#   mutation; checkpoint bytes are only SHA-verified.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R9_audit_active_gpu3_runtime_contract.sh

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

    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
    local gpu3_runtime="$project/src/foldbindrl/mcts/gpu3_wave_runtime.py"
    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"

    local report="$log_root/120F28_R10_R9_active_gpu3_runtime_contract.json"
    local log="$log_root/120F28_R10_R9_active_gpu3_runtime_contract.log"

    mkdir -p "$log_root"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" "$checkpoint" \
        "$expanded_runner" "$continuation_runner" "$gpu3_runtime" "$packing_executor"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >&2
            preflight_rc=1
        fi
    done

    local p expected observed
    while IFS='|' read -r p expected; do
        [ -z "$p" ] && continue
        observed="$(sha256sum "$p" 2>/dev/null | awk '{print $1}')"
        if [ "$observed" != "$expected" ]; then
            echo "AUTHORITY_SHA_DIFFERS=$p EXPECTED=$expected OBSERVED=$observed" >&2
            preflight_rc=1
        fi
    done <<EOF
$wave2|$wave2_sha
$f27_commit|$f27_commit_sha
$ledger|$ledger_sha
$checkpoint|$checkpoint_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        echo "STAGE_120F28_R10_R9_STATUS=FAIL"
        echo "REASON=PRE_GPU_RUNTIME_CONTRACT_PREREQUISITE_DIFFERS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "GPU_USED=false"
        echo "MODEL_INFERENCE_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        return 128
    fi

    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$expanded_runner" "$continuation_runner" \
        "$gpu3_runtime" "$packing_executor" "$checkpoint" "$checkpoint_sha" \
        "$report" 2>&1 <<'PY' | tee "$log"
import ast
import hashlib
import importlib
import inspect
import json
import sys
from pathlib import Path

(
    project_s, expanded_runner_s, continuation_runner_s,
    gpu3_runtime_s, packing_executor_s, checkpoint_s,
    checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
expanded_runner = Path(expanded_runner_s)
continuation_runner = Path(continuation_runner_s)
gpu3_runtime_p = Path(gpu3_runtime_s)
packing_executor_p = Path(packing_executor_s)
checkpoint_p = Path(checkpoint_s)
report_p = Path(report_s)


def read(path):
    return path.read_text(encoding="utf-8")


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


def unparse(node):
    try:
        return ast.unparse(node)
    except Exception:
        return "<unparseable>"


def attach_parents(tree):
    for parent in ast.walk(tree):
        for child in ast.iter_child_nodes(parent):
            child._parent = parent


def nearest_function(node):
    cur = getattr(node, "_parent", None)
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur
        cur = getattr(cur, "_parent", None)
    return None


def belongs_to_scope(node, scope):
    cur = getattr(node, "_parent", None)
    while cur is not None:
        if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
            return cur is scope
        if isinstance(cur, ast.ClassDef):
            return False
        cur = getattr(cur, "_parent", None)
    return False


def target_names(node):
    out = []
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
                out.append(sub.id)
    return sorted(set(out))


def scope_bindings(scope, name, before_lineno):
    rows = []
    for node in ast.walk(scope):
        if getattr(node, "lineno", 10**9) >= before_lineno:
            continue
        if not belongs_to_scope(node, scope):
            continue
        if isinstance(node, (ast.Assign, ast.AnnAssign, ast.NamedExpr)):
            if name in target_names(node):
                rows.append({
                    "kind": type(node).__name__,
                    "lineno": node.lineno,
                    "value": unparse(node.value),
                })
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            if node.name == name:
                rows.append({
                    "kind": type(node).__name__,
                    "lineno": node.lineno,
                    "source": safe_src_from_ast(node),
                })
    return sorted(rows, key=lambda x: x["lineno"])


def safe_src_from_ast(node):
    # ast.unparse is deterministic and avoids needing original source segment.
    try:
        return ast.unparse(node)
    except Exception:
        return "<unavailable>"


def normalize_function_ast(source):
    try:
        tree = ast.parse(source)
    except Exception:
        return None
    # Ignore the function name and source locations; compare executable body.
    fns = [x for x in ast.walk(tree) if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))]
    if not fns:
        return ast.dump(tree, include_attributes=False)
    fn = fns[0]
    clone = ast.Module(body=fn.body, type_ignores=[])
    return ast.dump(clone, include_attributes=False)


def import_table(tree, scope, before_lineno):
    table = {}
    for node in ast.walk(tree):
        if getattr(node, "lineno", 10**9) >= before_lineno:
            continue
        if not isinstance(node, (ast.Import, ast.ImportFrom)):
            continue
        f = nearest_function(node)
        if f is not None and f is not scope:
            continue
        if isinstance(node, ast.ImportFrom):
            for alias in node.names:
                local = alias.asname or alias.name
                table[local] = {
                    "kind": "ImportFrom",
                    "module": node.module,
                    "symbol": alias.name,
                    "lineno": node.lineno,
                }
        else:
            for alias in node.names:
                local = alias.asname or alias.name.split(".")[0]
                table[local] = {
                    "kind": "Import",
                    "module": alias.name,
                    "symbol": None,
                    "lineno": node.lineno,
                }
    return table


def resolve_import(name, table):
    rec = table.get(name)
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
        }


def root_name(expr):
    cur = expr
    while isinstance(cur, ast.Attribute):
        cur = cur.value
    return cur.id if isinstance(cur, ast.Name) else None


def names_loaded(node):
    return sorted({
        x.id for x in ast.walk(node)
        if isinstance(x, ast.Name) and isinstance(x.ctx, ast.Load)
    })


def analyze_runner(path):
    source = read(path)
    tree = ast.parse(source)
    attach_parents(tree)

    calls = [
        x for x in ast.walk(tree)
        if isinstance(x, ast.Call)
        and "execute_resumable_search_wave" in unparse(x.func)
    ]
    if len(calls) != 1:
        raise RuntimeError(f"{path}: execute call count={len(calls)}")
    call = calls[0]
    scope = nearest_function(call)
    if scope is None:
        raise RuntimeError(f"{path}: main scope unavailable")

    kws = {kw.arg: kw.value for kw in call.keywords if kw.arg is not None}
    infer_expr = kws["infer_batch"]
    encode_expr = kws["encode_leaf"]

    adapter_name = root_name(infer_expr)
    encode_name = root_name(encode_expr)

    adapter_bindings = scope_bindings(scope, adapter_name, call.lineno)
    encode_bindings = scope_bindings(scope, encode_name, call.lineno)
    active_bindings = scope_bindings(scope, "active", call.lineno)
    encoder_bindings = scope_bindings(scope, "encoder", call.lineno)
    sample_bindings = scope_bindings(scope, "sample_by_root", call.lineno)
    budget_bindings = scope_bindings(scope, "initial_budget", call.lineno)

    imports = import_table(tree, scope, call.lineno)

    # Resolve adapter constructor and the upstream `active` dependency.
    adapter_ctor = None
    if adapter_bindings:
        value = adapter_bindings[-1].get("value")
        adapter_ctor = value

    active_ctor = active_bindings[-1].get("value") if active_bindings else None

    # Exact encode function source.
    encode_source = encode_bindings[-1].get("source") if encode_bindings else None
    encode_norm = normalize_function_ast(encode_source) if encode_source else None

    # Identify constructor roots.
    adapter_ctor_root = None
    active_ctor_root = None
    if adapter_ctor:
        try:
            expr = ast.parse(adapter_ctor, mode="eval").body
            if isinstance(expr, ast.Call):
                adapter_ctor_root = root_name(expr.func)
        except Exception:
            pass
    if active_ctor:
        try:
            expr = ast.parse(active_ctor, mode="eval").body
            if isinstance(expr, ast.Call):
                active_ctor_root = root_name(expr.func)
        except Exception:
            pass

    adapter_import = resolve_import(adapter_ctor_root, imports) if adapter_ctor_root else None
    active_import = resolve_import(active_ctor_root, imports) if active_ctor_root else None

    # Runtime evidence preceding the wave call.
    runtime_evidence = []
    for node in ast.walk(scope):
        if getattr(node, "lineno", 10**9) >= call.lineno:
            continue
        if not belongs_to_scope(node, scope):
            continue
        if not isinstance(node, (ast.Assign, ast.AnnAssign, ast.NamedExpr, ast.Expr, ast.With, ast.Try)):
            continue
        text = unparse(node)
        low = text.lower()
        if any(token in low for token in (
            "active",
            "adapter",
            "checkpoint",
            "torch.load",
            "load_state_dict",
            ".eval(",
            ".to(",
            "cuda",
            "device",
            "model",
            "encoder",
            "sample_by_root",
            "initial_budget",
        )):
            runtime_evidence.append({
                "lineno": getattr(node, "lineno", None),
                "kind": type(node).__name__,
                "source": text[:8000],
            })

    return {
        "runner": str(path),
        "scope_name": scope.name,
        "execute_lineno": call.lineno,
        "infer_expression": unparse(infer_expr),
        "encode_expression": unparse(encode_expr),
        "adapter_binding": adapter_bindings[-1] if adapter_bindings else None,
        "active_binding": active_bindings[-1] if active_bindings else None,
        "encoder_binding": encoder_bindings[-1] if encoder_bindings else None,
        "sample_by_root_binding": sample_bindings[-1] if sample_bindings else None,
        "initial_budget_binding": budget_bindings[-1] if budget_bindings else None,
        "adapter_constructor_root": adapter_ctor_root,
        "active_constructor_root": active_ctor_root,
        "adapter_import_resolution": adapter_import,
        "active_import_resolution": active_import,
        "encode_source": encode_source,
        "encode_normalized_ast": encode_norm,
        "runtime_evidence": sorted(runtime_evidence, key=lambda x: x["lineno"] or 0),
        "imports": imports,
    }


analyses = [
    analyze_runner(expanded_runner),
    analyze_runner(continuation_runner),
]

# Exact runtime module introspection.
runtime_mod = importlib.import_module("foldbindrl.mcts.gpu3_wave_runtime")
runtime_exports = {}
for name, obj in sorted(vars(runtime_mod).items()):
    if name.startswith("_"):
        continue
    if inspect.isclass(obj) or inspect.isfunction(obj):
        runtime_exports[name] = {
            "kind": "class" if inspect.isclass(obj) else "function",
            "signature": safe_sig(obj),
            "source": safe_src(obj),
        }

adapter_cls = getattr(runtime_mod, "ActiveGPU3WaveInferenceAdapter", None)
if adapter_cls is None:
    raise RuntimeError("ActiveGPU3WaveInferenceAdapter missing")

adapter_contract = {
    "constructor_signature": safe_sig(adapter_cls),
    "source": safe_src(adapter_cls),
    "infer_batch_signature": safe_sig(adapter_cls.infer_batch),
    "infer_batch_source": safe_src(adapter_cls.infer_batch),
}

# Determine the active runtime class by runner constructor roots.
active_roots = sorted(set(
    x["active_constructor_root"] for x in analyses
    if x["active_constructor_root"]
))
active_contracts = {}
for root in active_roots:
    rec = None
    # First try same gpu3 runtime module.
    obj = getattr(runtime_mod, root, None)
    if obj is not None and (inspect.isclass(obj) or inspect.isfunction(obj)):
        rec = {
            "resolution": "gpu3_wave_runtime",
            "signature": safe_sig(obj),
            "source": safe_src(obj),
        }
    else:
        # Try imported resolution captured from runners.
        for row in analyses:
            if row["active_constructor_root"] == root and row["active_import_resolution"]:
                rec = row["active_import_resolution"]
                break
    active_contracts[root] = rec

# Semantic comparison of encode_leaf.
encode_norms = [x["encode_normalized_ast"] for x in analyses if x["encode_normalized_ast"]]
encode_semantically_same = (
    len(encode_norms) == 2 and len(set(encode_norms)) == 1
)

# Runtime semantic evidence.
blob = "\n".join(
    [
        adapter_contract["source"],
        adapter_contract["infer_batch_source"],
    ]
    + [v.get("source", "") for v in runtime_exports.values()]
    + [
        "\n".join(e["source"] for e in row["runtime_evidence"])
        for row in analyses
    ]
).lower()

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
    "detach_cpu": ".detach()" in blob and ".cpu()" in blob,
}

required_runner_bindings = all(
    row["adapter_binding"] is not None
    and row["active_binding"] is not None
    and row["encoder_binding"] is not None
    and row["sample_by_root_binding"] is not None
    and row["initial_budget_binding"] is not None
    and row["encode_source"] is not None
    for row in analyses
)

active_runtime_resolved = (
    len(active_roots) >= 1
    and all(active_contracts.get(root) is not None for root in active_roots)
)

gpu_probe_contract_ready = all((
    required_runner_bindings,
    active_runtime_resolved,
    checkpoint_p.is_file(),
    adapter_contract["infer_batch_signature"] != "<unavailable>",
))

if gpu_probe_contract_ready:
    classification = "EXACT_GPU3_POLICY_RUNTIME_CONTRACT_READY"
    next_action = "BUILD_READ_ONLY_FROZEN_CHECKPOINT_POLICY_SUPPORT_PROBE"
else:
    classification = "GPU3_POLICY_RUNTIME_CONTRACT_STILL_INCOMPLETE"
    next_action = "REVIEW_R10_R9_UNRESOLVED_BINDINGS"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "checkpoint_path": str(checkpoint_p),
    "runner_analyses": analyses,
    "gpu3_runtime_exports": runtime_exports,
    "adapter_contract": adapter_contract,
    "active_constructor_roots": active_roots,
    "active_runtime_contracts": active_contracts,
    "encode_leaf_semantically_same": encode_semantically_same,
    "runtime_semantic_flags": flags,
    "required_runner_bindings_resolved": required_runner_bindings,
    "active_runtime_resolved": active_runtime_resolved,
    "gpu_probe_contract_ready": gpu_probe_contract_ready,
    "classification": classification,
    "next_action": next_action,
    "source_sha256": {
        "expanded_runner": hashlib.sha256(expanded_runner.read_bytes()).hexdigest(),
        "continuation_runner": hashlib.sha256(continuation_runner.read_bytes()).hexdigest(),
        "gpu3_wave_runtime": hashlib.sha256(gpu3_runtime_p.read_bytes()).hexdigest(),
        "packing_puct_executor": hashlib.sha256(packing_executor_p.read_bytes()).hexdigest(),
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

print("STAGE_120F28_R10_R9_STATUS=PASS")
print("AUDIT_MODE=READ_ONLY")
print("CHECKPOINT_SHA256=", checkpoint_sha)
print("RUNNER_COUNT=", len(analyses))
for i, row in enumerate(analyses, 1):
    print(f"RUNNER_{i}_ADAPTER_VALUE=", (row["adapter_binding"] or {}).get("value"))
    print(f"RUNNER_{i}_ACTIVE_VALUE=", (row["active_binding"] or {}).get("value"))
    print(f"RUNNER_{i}_ENCODER_VALUE=", (row["encoder_binding"] or {}).get("value"))
    print(f"RUNNER_{i}_SAMPLE_BY_ROOT_VALUE=", (row["sample_by_root_binding"] or {}).get("value"))
    print(f"RUNNER_{i}_INITIAL_BUDGET_VALUE=", (row["initial_budget_binding"] or {}).get("value"))
    print(f"RUNNER_{i}_ACTIVE_CONSTRUCTOR_ROOT=", row["active_constructor_root"])
print("ADAPTER_CONSTRUCTOR_SIGNATURE=", adapter_contract["constructor_signature"])
print("ADAPTER_INFER_SIGNATURE=", adapter_contract["infer_batch_signature"])
print("ACTIVE_CONSTRUCTOR_ROOTS=", ",".join(active_roots))
print("REQUIRED_RUNNER_BINDINGS_RESOLVED=", required_runner_bindings)
print("ACTIVE_RUNTIME_RESOLVED=", active_runtime_resolved)
print("ENCODE_LEAF_SEMANTICALLY_SAME=", encode_semantically_same)
print("RUNTIME_SOFTMAX_PRESENT=", flags["softmax"])
print("RUNTIME_POLICY_LOGITS_PRESENT=", flags["policy_logits"])
print("RUNTIME_LEGAL_ACTION_MASK_PRESENT=", flags["legal_action_mask"])
print("RUNTIME_PACKING_ACTION_MASK_PRESENT=", flags["packing_action_mask"])
print("RUNTIME_TORCH_LOAD_PRESENT=", flags["torch_load"])
print("RUNTIME_LOAD_STATE_DICT_PRESENT=", flags["load_state_dict"])
print("RUNTIME_EVAL_PRESENT=", flags["eval"])
print("RUNTIME_CUDA_PRESENT=", flags["cuda"])
print("GPU_PROBE_CONTRACT_READY=", gpu_probe_contract_ready)
print("CLASSIFICATION=", classification)
print("NEXT=", next_action)
print("GPU_USED=false")
print("MODEL_INFERENCE_STARTED=false")
print("PRODUCTION_CODE_MODIFIED=false")
print("PROJECT_CACHE_MODIFIED=false")
print("CANDIDATE_LEDGER_UNCHANGED=true")
print("MCTS_TREE_ARTIFACT_MODIFIED=false")
print("ACTIVE_CHECKPOINT_UNCHANGED=true")
print("REPORT=", report_p)
PY
    local py_rc="${PIPESTATUS[0]}"

    if [ "$py_rc" -ne 0 ]; then
        echo "STAGE_120F28_R10_R9_STATUS=FAIL"
        echo "REASON=PRE_GPU_RUNTIME_CONTRACT_AUDIT_FAILED"
        echo "AUDIT_MODE=READ_ONLY"
        echo "GPU_USED=false"
        echo "MODEL_INFERENCE_STARTED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "PROJECT_CACHE_MODIFIED=false"
        echo "CANDIDATE_LEDGER_UNCHANGED=true"
        echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
        echo "LOG=$log"
        return 128
    fi
}

main "$@"
