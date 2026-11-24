#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R6
# Read-only resolver for the exact infer_batch callable used by production waves.
#
# R10_R5 resolved DynamicPackingSampleEncoder and execute-wave wiring, but its
# name-based function scan did not find an infer_batch function definition.
# This stage follows the actual AST value passed as `infer_batch=...` instead of
# assuming that the callable itself is named infer_batch.
#
# It resolves:
#   - exact `infer_batch=` AST expressions in both production runners;
#   - local Name / Attribute / lambda / functools.partial bindings;
#   - imported symbols and their defining modules;
#   - model/checkpoint/device dependencies reachable from that callable;
#   - probability post-processing (softmax/masking/reshape/detach/cpu);
#   - whether the exact frozen-checkpoint probability probe is now constructible.
#
# Safety:
#   READ_ONLY; no GPU; no model inference; no source/cache/tree/ledger mutation.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R6_resolve_infer_batch_callable.sh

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

    local r10r5_report="$log_root/120F28_R10_R5_exact_policy_runtime_path.json"

    local src_root="$project/src/foldbindrl"
    local scripts_root="$project/scripts"
    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R10_R6_infer_batch_callable.log"
    local report="$log_root/120F28_R10_R6_infer_batch_callable.json"
    local summary="$log_root/120F28_R10_R6_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" "$checkpoint" \
        "$r10r5_report" "$src_root" "$scripts_root" \
        "$expanded_runner" "$continuation_runner"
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
            echo "STAGE_120F28_R10_R6_STATUS=FAIL"
            echo "REASON=INFER_CALLABLE_AUDIT_PREREQUISITE_DIFFERS"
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
        "$project" "$src_root" "$scripts_root" \
        "$expanded_runner" "$continuation_runner" \
        "$r10r5_report" "$checkpoint" "$checkpoint_sha" "$report" \
        >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import hashlib
import importlib
import inspect
import json
import sys
import textwrap
from pathlib import Path

(
    project_s, src_root_s, scripts_root_s,
    expanded_runner_s, continuation_runner_s,
    r10r5_s, checkpoint_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
src_root = Path(src_root_s)
scripts_root = Path(scripts_root_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
r10r5_p = Path(r10r5_s)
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


def source_segment(lines, node, pad=0):
    lo = max(1, getattr(node, "lineno", 1) - pad)
    hi = min(
        len(lines),
        getattr(node, "end_lineno", getattr(node, "lineno", 1)) + pad,
    )
    return "\n".join(
        f"{i}:{lines[i-1]}" for i in range(lo, hi + 1)
    )


def module_from_project_path(path):
    try:
        rel = path.relative_to(project / "src")
    except ValueError:
        return None
    return ".".join(rel.with_suffix("").parts)


def resolve_module_file(module_name):
    if not module_name:
        return None
    try:
        mod = importlib.import_module(module_name)
        file = getattr(mod, "__file__", None)
        if file:
            return Path(file).resolve()
    except Exception:
        return None
    return None


r10r5 = load(r10r5_p)
if r10r5.get("status") != "PASS":
    raise SystemExit("F28_R10_R6_R10_R5_NOT_PASS")
if r10r5.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("F28_R10_R6_CHECKPOINT_DIFFERS")

# ------------------------------------------------------------------
# Build a local symbol table for each runner and resolve the actual
# keyword expression passed as infer_batch=...
# ------------------------------------------------------------------
def analyze_runner(path):
    source = read(path)
    lines = source.splitlines()
    tree = ast.parse(source)

    imports = {}
    defs = {}
    assigns = {}
    execute_calls = []

    for node in tree.body:
        if isinstance(node, ast.ImportFrom):
            for alias in node.names:
                local = alias.asname or alias.name
                imports[local] = {
                    "kind": "ImportFrom",
                    "module": node.module,
                    "name": alias.name,
                    "asname": alias.asname,
                    "lineno": node.lineno,
                    "source": source_segment(lines, node),
                }
        elif isinstance(node, ast.Import):
            for alias in node.names:
                local = alias.asname or alias.name.split(".")[0]
                imports[local] = {
                    "kind": "Import",
                    "module": alias.name,
                    "name": None,
                    "asname": alias.asname,
                    "lineno": node.lineno,
                    "source": source_segment(lines, node),
                }
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)):
            defs[node.name] = {
                "kind": type(node).__name__,
                "lineno": node.lineno,
                "end_lineno": getattr(node, "end_lineno", node.lineno),
                "source": source_segment(lines, node),
                "ast": node,
            }
        elif isinstance(node, (ast.Assign, ast.AnnAssign)):
            value = node.value if hasattr(node, "value") else None
            targets = []
            if isinstance(node, ast.Assign):
                for target in node.targets:
                    if isinstance(target, ast.Name):
                        targets.append(target.id)
            elif isinstance(node.target, ast.Name):
                targets.append(node.target.id)
            for name in targets:
                assigns[name] = {
                    "lineno": node.lineno,
                    "source": source_segment(lines, node),
                    "value": unparse(value),
                    "value_ast": value,
                }

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        func_text = unparse(node.func)
        if "execute_resumable_search_wave" not in func_text:
            continue
        keywords = {
            kw.arg: unparse(kw.value)
            for kw in node.keywords
            if kw.arg is not None
        }
        kw_ast = {
            kw.arg: kw.value
            for kw in node.keywords
            if kw.arg is not None
        }
        execute_calls.append({
            "lineno": node.lineno,
            "end_lineno": getattr(node, "end_lineno", node.lineno),
            "call": unparse(node),
            "keywords": keywords,
            "keyword_ast": kw_ast,
            "source": source_segment(lines, node, pad=4),
        })

    return {
        "path": str(path),
        "source": source,
        "lines": lines,
        "tree": tree,
        "imports": imports,
        "defs": defs,
        "assigns": assigns,
        "execute_calls": execute_calls,
    }


def node_root_names(node):
    names = []
    for sub in ast.walk(node):
        if isinstance(sub, ast.Name):
            names.append(sub.id)
    return sorted(set(names))


def resolve_name(name, analysis, depth=0, seen=None):
    if seen is None:
        seen = set()
    if depth > 8 or name in seen:
        return {"name": name, "status": "DEPTH_OR_CYCLE"}
    seen = set(seen)
    seen.add(name)

    if name in analysis["defs"]:
        rec = analysis["defs"][name]
        result = {
            "name": name,
            "status": "LOCAL_DEF",
            "kind": rec["kind"],
            "path": analysis["path"],
            "lineno": rec["lineno"],
            "source": rec["source"],
        }
        if isinstance(rec["ast"], (ast.FunctionDef, ast.AsyncFunctionDef)):
            result["referenced_names"] = node_root_names(rec["ast"])
        return result

    if name in analysis["assigns"]:
        rec = analysis["assigns"][name]
        value_ast = rec["value_ast"]
        result = {
            "name": name,
            "status": "LOCAL_ASSIGNMENT",
            "path": analysis["path"],
            "lineno": rec["lineno"],
            "source": rec["source"],
            "value": rec["value"],
            "referenced_names": node_root_names(value_ast) if value_ast else [],
        }
        # If alias assignment is a simple Name, follow it.
        if isinstance(value_ast, ast.Name):
            result["resolved_value"] = resolve_name(
                value_ast.id, analysis, depth + 1, seen
            )
        return result

    if name in analysis["imports"]:
        rec = analysis["imports"][name]
        module_name = rec["module"]
        imported_name = rec["name"]
        module_file = resolve_module_file(module_name)
        result = {
            "name": name,
            "status": "IMPORTED_SYMBOL",
            "import": rec,
            "module_file": str(module_file) if module_file else None,
        }
        if module_file and module_file.is_file() and imported_name:
            try:
                mod = importlib.import_module(module_name)
                obj = getattr(mod, imported_name)
                result["runtime_signature"] = str(inspect.signature(obj))
                result["runtime_source"] = inspect.getsource(obj)
            except Exception as exc:
                result["runtime_resolution_error"] = (
                    type(exc).__name__ + ": " + str(exc)
                )
        return result

    return {"name": name, "status": "UNRESOLVED"}


runner_analyses = [
    analyze_runner(expanded_runner_p),
    analyze_runner(continuation_runner_p),
]

infer_bindings = []
encode_bindings = []
for analysis in runner_analyses:
    for call in analysis["execute_calls"]:
        for keyword, bucket in (
            ("infer_batch", infer_bindings),
            ("encode_leaf", encode_bindings),
        ):
            expr = call["keywords"].get(keyword)
            expr_ast = call["keyword_ast"].get(keyword)
            if expr is None or expr_ast is None:
                continue
            names = node_root_names(expr_ast)
            bucket.append({
                "runner": analysis["path"],
                "execute_lineno": call["lineno"],
                "expression": expr,
                "expression_names": names,
                "resolutions": [
                    resolve_name(name, analysis) for name in names
                ],
                "execute_source": call["source"],
            })

# ------------------------------------------------------------------
# Recursively search repository for exact symbols and model-loading semantics
# that appear in infer_batch expressions/resolutions.
# ------------------------------------------------------------------
candidate_symbols = set()
for binding in infer_bindings:
    candidate_symbols.update(binding["expression_names"])
    for resolution in binding["resolutions"]:
        candidate_symbols.add(resolution["name"])
        for name in resolution.get("referenced_names", []):
            candidate_symbols.add(name)

repo_hits = []
search_roots = [src_root, scripts_root]
interesting_tokens = set(candidate_symbols)
interesting_tokens.update({
    "torch.load",
    "load_state_dict",
    "softmax",
    "log_softmax",
    "policy_logits",
    "legal_action_mask",
    "packing_action_mask",
    "checkpoint",
    "CUDA_VISIBLE_DEVICES",
    "cuda",
    "inference_mode",
    "no_grad",
})

for root in search_roots:
    for path in sorted(root.rglob("*.py")):
        try:
            source = read(path)
        except Exception:
            continue
        lines = source.splitlines()
        for i, line in enumerate(lines, 1):
            matched = [
                token for token in interesting_tokens
                if token and token in line
            ]
            if not matched:
                continue
            repo_hits.append({
                "path": str(path),
                "lineno": i,
                "matched_tokens": sorted(matched),
                "line": line.strip(),
                "excerpt": "\n".join(
                    f"{j}:{lines[j-1]}"
                    for j in range(max(1, i-3), min(len(lines), i+3)+1)
                ),
            })

# ------------------------------------------------------------------
# Extract semantic flags from all resolved infer callable source.
# ------------------------------------------------------------------
resolved_source_parts = []
for binding in infer_bindings:
    resolved_source_parts.append(binding["expression"])
    for resolution in binding["resolutions"]:
        resolved_source_parts.append(resolution.get("source", ""))
        resolved_source_parts.append(resolution.get("runtime_source", ""))
infer_blob = "\n".join(resolved_source_parts)
low = infer_blob.lower()

semantic_flags = {
    "softmax": "softmax" in low,
    "log_softmax": "log_softmax" in low,
    "policy_logits": "policy_logits" in low or "logits" in low,
    "legal_action_mask": "legal_action_mask" in low,
    "packing_action_mask": "packing_action_mask" in low,
    "torch_load": "torch.load" in low,
    "load_state_dict": "load_state_dict" in low,
    "cuda": "cuda" in low,
    "eval": ".eval(" in low or ".eval()" in low,
    "no_grad": "no_grad" in low,
    "inference_mode": "inference_mode" in low,
    "detach_cpu": ".detach()" in low and ".cpu()" in low,
}

# Search repo hits for model-loader semantics even if callable closes over a model
# initialized elsewhere in the runner.
repo_model_loader_present = any(
    any(token in row["matched_tokens"] for token in (
        "torch.load", "load_state_dict"
    ))
    for row in repo_hits
)
repo_softmax_present = any(
    any(token in row["matched_tokens"] for token in (
        "softmax", "log_softmax"
    ))
    for row in repo_hits
)

# ------------------------------------------------------------------
# Determine whether the next probability-support probe can be generated from
# exact discovered code rather than guessed API.
# ------------------------------------------------------------------
infer_expression_resolved = (
    len(infer_bindings) >= 1
    and all(
        len(binding["resolutions"]) >= 1
        and all(
            r["status"] != "UNRESOLVED"
            for r in binding["resolutions"]
        )
        for binding in infer_bindings
    )
)
encode_expression_resolved = (
    len(encode_bindings) >= 1
    and all(
        len(binding["resolutions"]) >= 1
        and all(
            r["status"] != "UNRESOLVED"
            for r in binding["resolutions"]
        )
        for binding in encode_bindings
    )
)

# Exact probe is considered ready once actual infer expression + encode expression
# are resolved and checkpoint authority exists. Model loading can be closure-based;
# record loader presence separately, but do not require a guessed helper name.
exact_probability_probe_ready = (
    infer_expression_resolved
    and encode_expression_resolved
    and checkpoint_p.is_file()
)

if exact_probability_probe_ready:
    classification = "EXACT_INFER_BATCH_CALLABLE_AND_ENCODE_WIRING_RESOLVED"
    next_action = "BUILD_FROZEN_CHECKPOINT_GPU3_POLICY_SUPPORT_PROBE_FROM_RUNNER_BINDINGS"
elif infer_bindings and not infer_expression_resolved:
    classification = "INFER_BATCH_EXPRESSION_FOUND_BUT_DEPENDENCY_UNRESOLVED"
    next_action = "REVIEW_R10_R6_UNRESOLVED_INFER_SYMBOLS"
else:
    classification = "INFER_BATCH_CALLABLE_NOT_FOUND_IN_EXECUTE_WIRING"
    next_action = "REVIEW_EXECUTE_WAVE_CALL_AST"

# JSON-safe copy: strip raw AST/source-only internal analysis objects.
def clean_analysis(a):
    return {
        "path": a["path"],
        "imports": a["imports"],
        "defs": {
            k: {
                kk: vv for kk, vv in v.items()
                if kk != "ast"
            }
            for k, v in a["defs"].items()
        },
        "assigns": {
            k: {
                kk: vv for kk, vv in v.items()
                if kk != "value_ast"
            }
            for k, v in a["assigns"].items()
        },
        "execute_calls": [
            {
                k: v for k, v in rec.items()
                if k != "keyword_ast"
            }
            for rec in a["execute_calls"]
        ],
    }

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "checkpoint_path": str(checkpoint_p),
    "runner_analyses": [clean_analysis(x) for x in runner_analyses],
    "infer_batch_bindings": infer_bindings,
    "encode_leaf_bindings": encode_bindings,
    "candidate_symbols": sorted(candidate_symbols),
    "repository_semantic_hits": repo_hits,
    "infer_semantic_flags": semantic_flags,
    "repository_model_loader_present": repo_model_loader_present,
    "repository_softmax_present": repo_softmax_present,
    "infer_expression_resolved": infer_expression_resolved,
    "encode_expression_resolved": encode_expression_resolved,
    "exact_probability_probe_ready": exact_probability_probe_ready,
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

print("F28_R10_R6_AUDIT=PASS")
print("INFER_BATCH_BINDING_COUNT=", len(infer_bindings))
for i, binding in enumerate(infer_bindings, 1):
    print(f"INFER_BATCH_EXPRESSION_{i}=", binding["expression"])
    print(
        f"INFER_BATCH_RESOLUTION_STATUS_{i}=",
        ",".join(
            r["name"] + ":" + r["status"]
            for r in binding["resolutions"]
        ),
    )
print("ENCODE_LEAF_BINDING_COUNT=", len(encode_bindings))
for i, binding in enumerate(encode_bindings, 1):
    print(f"ENCODE_LEAF_EXPRESSION_{i}=", binding["expression"])
    print(
        f"ENCODE_LEAF_RESOLUTION_STATUS_{i}=",
        ",".join(
            r["name"] + ":" + r["status"]
            for r in binding["resolutions"]
        ),
    )
print("INFER_EXPRESSION_RESOLVED=", infer_expression_resolved)
print("ENCODE_EXPRESSION_RESOLVED=", encode_expression_resolved)
print("REPOSITORY_MODEL_LOADER_PRESENT=", repo_model_loader_present)
print("REPOSITORY_SOFTMAX_PRESENT=", repo_softmax_present)
print("INFER_SOFTMAX_PRESENT=", semantic_flags["softmax"])
print("INFER_POLICY_LOGITS_PRESENT=", semantic_flags["policy_logits"])
print("INFER_LEGAL_ACTION_MASK_PRESENT=", semantic_flags["legal_action_mask"])
print("INFER_PACKING_ACTION_MASK_PRESENT=", semantic_flags["packing_action_mask"])
print("INFER_CUDA_PRESENT=", semantic_flags["cuda"])
print("EXACT_PROBABILITY_PROBE_READY=", exact_probability_probe_ready)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R6_STATUS=FAIL"
            echo "REASON=INFER_CALLABLE_RESOLUTION_FAILED"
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

    local classification next_action infer_count encode_count infer_res encode_res loader softmax
    local infer_softmax infer_logits infer_legal infer_pack infer_cuda ready
    local infer_expr1 infer_status1 infer_expr2 infer_status2
    local encode_expr1 encode_status1 encode_expr2 encode_status2

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    infer_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["infer_batch_bindings"]))' "$report")"
    encode_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["encode_leaf_bindings"]))' "$report")"
    infer_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_expression_resolved"]).lower())' "$report")"
    encode_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["encode_expression_resolved"]).lower())' "$report")"
    loader="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["repository_model_loader_present"]).lower())' "$report")"
    softmax="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["repository_softmax_present"]).lower())' "$report")"
    infer_softmax="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantic_flags"]["softmax"]).lower())' "$report")"
    infer_logits="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantic_flags"]["policy_logits"]).lower())' "$report")"
    infer_legal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantic_flags"]["legal_action_mask"]).lower())' "$report")"
    infer_pack="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantic_flags"]["packing_action_mask"]).lower())' "$report")"
    infer_cuda="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantic_flags"]["cuda"]).lower())' "$report")"
    ready="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["exact_probability_probe_ready"]).lower())' "$report")"

    # Compact expressions/statuses; absent bindings print NA.
    infer_expr1="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["infer_batch_bindings"];print(b[0]["expression"] if len(b)>0 else "NA")' "$report")"
    infer_status1="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["infer_batch_bindings"];print(",".join(x["name"]+":"+x["status"] for x in b[0]["resolutions"]) if len(b)>0 else "NA")' "$report")"
    infer_expr2="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["infer_batch_bindings"];print(b[1]["expression"] if len(b)>1 else "NA")' "$report")"
    infer_status2="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["infer_batch_bindings"];print(",".join(x["name"]+":"+x["status"] for x in b[1]["resolutions"]) if len(b)>1 else "NA")' "$report")"
    encode_expr1="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["encode_leaf_bindings"];print(b[0]["expression"] if len(b)>0 else "NA")' "$report")"
    encode_status1="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["encode_leaf_bindings"];print(",".join(x["name"]+":"+x["status"] for x in b[0]["resolutions"]) if len(b)>0 else "NA")' "$report")"
    encode_expr2="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["encode_leaf_bindings"];print(b[1]["expression"] if len(b)>1 else "NA")' "$report")"
    encode_status2="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));b=d["encode_leaf_bindings"];print(",".join(x["name"]+":"+x["status"] for x in b[1]["resolutions"]) if len(b)>1 else "NA")' "$report")"

    {
        echo "STAGE_120F28_R10_R6_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "INFER_BATCH_BINDING_COUNT=$infer_count"
        echo "INFER_BATCH_EXPRESSION_1=$infer_expr1"
        echo "INFER_BATCH_RESOLUTION_STATUS_1=$infer_status1"
        echo "INFER_BATCH_EXPRESSION_2=$infer_expr2"
        echo "INFER_BATCH_RESOLUTION_STATUS_2=$infer_status2"
        echo "ENCODE_LEAF_BINDING_COUNT=$encode_count"
        echo "ENCODE_LEAF_EXPRESSION_1=$encode_expr1"
        echo "ENCODE_LEAF_RESOLUTION_STATUS_1=$encode_status1"
        echo "ENCODE_LEAF_EXPRESSION_2=$encode_expr2"
        echo "ENCODE_LEAF_RESOLUTION_STATUS_2=$encode_status2"
        echo "INFER_EXPRESSION_RESOLVED=$infer_res"
        echo "ENCODE_EXPRESSION_RESOLVED=$encode_res"
        echo "REPOSITORY_MODEL_LOADER_PRESENT=$loader"
        echo "REPOSITORY_SOFTMAX_PRESENT=$softmax"
        echo "INFER_SOFTMAX_PRESENT=$infer_softmax"
        echo "INFER_POLICY_LOGITS_PRESENT=$infer_logits"
        echo "INFER_LEGAL_ACTION_MASK_PRESENT=$infer_legal"
        echo "INFER_PACKING_ACTION_MASK_PRESENT=$infer_pack"
        echo "INFER_CUDA_PRESENT=$infer_cuda"
        echo "EXACT_PROBABILITY_PROBE_READY=$ready"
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
