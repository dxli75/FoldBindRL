#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R1
# Read-only audit to locate the exact runtime encoder / tree-construction path
# used by the installed production MCTS implementation.
#
# This repairs the R10 diagnostic assumption only:
#   DynamicPackingSampleEncoder is NOT exported from
#   foldbindrl.model.packing_aware_policy_value.
#
# No GPU. No project artifact mutation. No src/foldbindrl modification.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R1_audit_exact_runtime_expansion_path.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local wave2_sha=b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99
    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local wave2="$project/cache/interleaved_mcts_wave_runs/$wave2_sha.json"
    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local ledger="$project/cache/interleaved_terminal_candidate_ledgers/$ledger_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"

    local src_root="$project/src/foldbindrl"
    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local resumable_wave="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    local policy_value="$project/src/foldbindrl/model/packing_aware_policy_value.py"
    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R10_R1_exact_runtime_expansion_path.log"
    local report="$log_root/120F28_R10_R1_exact_runtime_expansion_path.json"
    local summary="$log_root/120F28_R10_R1_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" "$roots" \
        "$src_root" "$packing_executor" "$resumable_wave" "$policy_value" \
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
$roots|$roots_sha
EOF

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R1_STATUS=FAIL"
            echo "REASON=RUNTIME_PATH_AUDIT_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$src_root" "$packing_executor" "$resumable_wave" \
        "$policy_value" "$expanded_runner" "$continuation_runner" \
        "$checkpoint_sha" "$report" >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import hashlib
import importlib
import inspect
import json
import re
import sys
from pathlib import Path

(
    project_s, src_root_s, packing_executor_s, resumable_wave_s,
    policy_value_s, expanded_runner_s, continuation_runner_s,
    checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
src_root = Path(src_root_s)
packing_executor_p = Path(packing_executor_s)
resumable_wave_p = Path(resumable_wave_s)
policy_value_p = Path(policy_value_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
report_p = Path(report_s)


def read(path):
    return path.read_text(encoding="utf-8")


def safe_signature(obj):
    try:
        return str(inspect.signature(obj))
    except Exception:
        return "<unavailable>"


def safe_source(obj):
    try:
        return inspect.getsource(obj)
    except Exception:
        return "<source unavailable>"


def module_name_from_path(path):
    rel = path.relative_to(project / "src")
    parts = list(rel.with_suffix("").parts)
    return ".".join(parts)


# ------------------------------------------------------------------
# 1. Search exact symbol / semantic encoder implementations.
# ------------------------------------------------------------------
symbol_hits = []
semantic_hits = []
encoder_like_defs = []

for path in sorted(src_root.rglob("*.py")):
    source = read(path)
    if "DynamicPackingSampleEncoder" in source:
        for i, line in enumerate(source.splitlines(), 1):
            if "DynamicPackingSampleEncoder" in line:
                symbol_hits.append({
                    "path": str(path),
                    "lineno": i,
                    "line": line.strip(),
                })
    try:
        tree = ast.parse(source)
    except SyntaxError:
        continue

    for node in ast.walk(tree):
        if isinstance(node, (ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            name = node.name
            low = name.lower()
            if (
                "encoder" in low
                and any(token in low for token in ("packing", "sample", "dynamic"))
            ):
                encoder_like_defs.append({
                    "path": str(path),
                    "module": module_name_from_path(path),
                    "kind": type(node).__name__,
                    "name": name,
                    "lineno": node.lineno,
                    "end_lineno": getattr(node, "end_lineno", node.lineno),
                })

        if isinstance(node, ast.Call):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            low = text.lower()
            if (
                "encode" in low
                and any(token in low for token in ("packing", "sample", "policy"))
            ):
                semantic_hits.append({
                    "path": str(path),
                    "lineno": getattr(node, "lineno", None),
                    "call": text[:1500],
                })

# ------------------------------------------------------------------
# 2. AST imports/calls in actual production runners.
# ------------------------------------------------------------------
def runner_analysis(path):
    source = read(path)
    tree = ast.parse(source)
    imports = []
    calls = []
    assignments = []

    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom):
            imports.append({
                "module": node.module,
                "names": [x.name for x in node.names],
                "lineno": node.lineno,
            })
        elif isinstance(node, ast.Import):
            imports.append({
                "module": None,
                "names": [x.name for x in node.names],
                "lineno": node.lineno,
            })
        elif isinstance(node, ast.Call):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            low = text.lower()
            if any(token in low for token in (
                "packingpucttree",
                "execute_resumable_search_wave",
                "load_real_packing_policy_value_samples",
                "encoder",
                ".encode(",
                "packing_provider",
            )):
                calls.append({
                    "lineno": node.lineno,
                    "call": text[:3000],
                })
        elif isinstance(node, (ast.Assign, ast.AnnAssign)):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            low = text.lower()
            if any(token in low for token in (
                "sample", "encoder", "tree", "packing_provider"
            )):
                assignments.append({
                    "lineno": node.lineno,
                    "source": text[:2500],
                })

    return {
        "path": str(path),
        "imports": imports,
        "calls": calls,
        "assignments": assignments,
    }


expanded_runner = runner_analysis(expanded_runner_p)
continuation_runner = runner_analysis(continuation_runner_p)

# ------------------------------------------------------------------
# 3. Runtime import contracts for core modules; no guessed imports.
# ------------------------------------------------------------------
import foldbindrl.mcts.packing_puct_executor as ppe
import foldbindrl.mcts.resumable_search_wave as rsw
import foldbindrl.model.packing_aware_policy_value as papv

tree_classes = [
    (name, obj) for name, obj in vars(ppe).items()
    if inspect.isclass(obj)
    and hasattr(obj, "expand")
    and hasattr(obj, "select_leaf")
]
if not tree_classes:
    raise SystemExit("F28_R10_R1_TREE_CLASS_NOT_FOUND")
tree_name, tree_type = tree_classes[0]

runtime_contracts = {
    "tree_class": tree_name,
    "tree_constructor_signature": safe_signature(tree_type),
    "select_leaf_signature": safe_signature(tree_type.select_leaf),
    "expand_signature": safe_signature(tree_type.expand),
    "execute_resumable_search_wave_signature":
        safe_signature(rsw.execute_resumable_search_wave),
    "load_real_packing_policy_value_samples_signature":
        safe_signature(papv.load_real_packing_policy_value_samples),
    "packing_aware_policy_value_exports": sorted(
        name for name in vars(papv)
        if not name.startswith("_")
    ),
}

# ------------------------------------------------------------------
# 4. Resolve encoder-like definitions and import them safely.
# ------------------------------------------------------------------
resolved_encoder_defs = []
for row in encoder_like_defs:
    module_name = row["module"]
    try:
        mod = importlib.import_module(module_name)
        obj = getattr(mod, row["name"])
        resolved_encoder_defs.append({
            **row,
            "import_status": "PASS",
            "signature": safe_signature(obj),
            "source": safe_source(obj)[:12000],
        })
    except Exception as exc:
        resolved_encoder_defs.append({
            **row,
            "import_status": "FAIL",
            "exception_type": type(exc).__name__,
            "exception": str(exc),
        })

# ------------------------------------------------------------------
# 5. Inspect exact execution function source.
# ------------------------------------------------------------------
execute_source = safe_source(rsw.execute_resumable_search_wave)
expand_source = safe_source(tree_type.expand)

# Discover helper call names inside execute_resumable_search_wave.
execute_helpers = []
try:
    execute_tree = ast.parse(__import__("textwrap").dedent(execute_source))
    for node in ast.walk(execute_tree):
        if isinstance(node, ast.Call):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            if any(token in text.lower() for token in (
                "encode", "sample", "policy", "inference", "expand"
            )):
                execute_helpers.append({
                    "lineno": node.lineno,
                    "call": text[:2500],
                })
except Exception:
    pass

# ------------------------------------------------------------------
# 6. Determine the exact repair direction for R10 probe.
# ------------------------------------------------------------------
exact_symbol_present = bool(symbol_hits)
actual_encoder_candidates = [
    row for row in resolved_encoder_defs
    if row.get("import_status") == "PASS"
]

runner_uses_named_dynamic_encoder = any(
    "DynamicPackingSampleEncoder" in json.dumps(runner)
    for runner in (expanded_runner, continuation_runner)
)

if not exact_symbol_present and actual_encoder_candidates:
    classification = "R10_WRONG_ENCODER_SYMBOL_REAL_ENCODER_CANDIDATE_FOUND"
    next_action = "REBUILD_EPHEMERAL_PROBE_FROM_ACTUAL_RUNNER_ENCODER_PATH"
elif not exact_symbol_present and not actual_encoder_candidates:
    classification = "NO_DYNAMIC_ENCODER_CLASS_PRODUCTION_RUNTIME_USES_DIFFERENT_SAMPLE_PATH"
    next_action = "REBUILD_EPHEMERAL_PROBE_FROM_EXECUTE_WAVE_AND_RUNNER_CALL_GRAPH"
elif exact_symbol_present:
    classification = "DYNAMIC_ENCODER_EXISTS_IN_DIFFERENT_MODULE"
    next_action = "REBUILD_EPHEMERAL_PROBE_WITH_CORRECT_ENCODER_IMPORT"
else:
    classification = "RUNTIME_ENCODER_PATH_REQUIRES_MANUAL_SOURCE_REVIEW"
    next_action = "REVIEW_R10_R1_REPORT"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "dynamic_packing_sample_encoder_symbol_hit_count": len(symbol_hits),
    "dynamic_packing_sample_encoder_symbol_hits": symbol_hits,
    "encoder_like_definition_count": len(encoder_like_defs),
    "encoder_like_definitions": encoder_like_defs,
    "resolved_encoder_definitions": resolved_encoder_defs,
    "semantic_encode_call_hits": semantic_hits,
    "expanded_runner_analysis": expanded_runner,
    "continuation_runner_analysis": continuation_runner,
    "runtime_contracts": runtime_contracts,
    "runner_uses_named_dynamic_encoder": runner_uses_named_dynamic_encoder,
    "execute_resumable_search_wave_helpers": execute_helpers,
    "execute_resumable_search_wave_source": execute_source,
    "packing_puct_expand_source": expand_source,
    "classification": classification,
    "next_action": next_action,
    "source_sha256": {
        "packing_puct_executor":
            hashlib.sha256(packing_executor_p.read_bytes()).hexdigest(),
        "resumable_search_wave":
            hashlib.sha256(resumable_wave_p.read_bytes()).hexdigest(),
        "packing_aware_policy_value":
            hashlib.sha256(policy_value_p.read_bytes()).hexdigest(),
        "expanded_runner":
            hashlib.sha256(expanded_runner_p.read_bytes()).hexdigest(),
        "continuation_runner":
            hashlib.sha256(continuation_runner_p.read_bytes()).hexdigest(),
    },
    "gpu_used": False,
    "production_code_modified": False,
    "project_cache_modified": False,
    "candidate_ledger_modified": False,
    "mcts_tree_artifact_modified": False,
}
report_p.write_text(
    json.dumps(report, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

print("F28_R10_R1_AUDIT=PASS")
print("TREE_CLASS=", tree_name)
print("TREE_CONSTRUCTOR_SIGNATURE=", runtime_contracts["tree_constructor_signature"])
print("EXPAND_SIGNATURE=", runtime_contracts["expand_signature"])
print(
    "EXECUTE_WAVE_SIGNATURE=",
    runtime_contracts["execute_resumable_search_wave_signature"],
)
print(
    "DYNAMIC_ENCODER_SYMBOL_HIT_COUNT=",
    len(symbol_hits),
)
print(
    "ENCODER_LIKE_DEFINITION_COUNT=",
    len(encoder_like_defs),
)
print(
    "RESOLVED_ENCODER_DEFINITION_COUNT=",
    len(actual_encoder_candidates),
)
for row in actual_encoder_candidates:
    print(
        "RESOLVED_ENCODER=",
        row["module"] + ":" + row["name"] + ":" + row["signature"],
    )
print(
    "RUNNER_USES_NAMED_DYNAMIC_ENCODER=",
    runner_uses_named_dynamic_encoder,
)
print("EXECUTE_HELPER_CALL_COUNT=", len(execute_helpers))
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R1_STATUS=FAIL"
            echo "REASON=EXACT_RUNTIME_PATH_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "PROJECT_CACHE_MODIFIED=false"
            echo "CANDIDATE_LEDGER_UNCHANGED=true"
            echo "MCTS_TREE_ARTIFACT_MODIFIED=false"
            echo "REPORT=$report"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local classification next_action tree constructor expand execute hits defs resolved runner_named helper_count

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    tree="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runtime_contracts"]["tree_class"])' "$report")"
    constructor="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runtime_contracts"]["tree_constructor_signature"])' "$report")"
    expand="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runtime_contracts"]["expand_signature"])' "$report")"
    execute="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["runtime_contracts"]["execute_resumable_search_wave_signature"])' "$report")"
    hits="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["dynamic_packing_sample_encoder_symbol_hit_count"])' "$report")"
    defs="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["encoder_like_definition_count"])' "$report")"
    resolved="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(sum(x.get("import_status")=="PASS" for x in d["resolved_encoder_definitions"]))' "$report")"
    runner_named="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["runner_uses_named_dynamic_encoder"]).lower())' "$report")"
    helper_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["execute_resumable_search_wave_helpers"]))' "$report")"

    {
        echo "STAGE_120F28_R10_R1_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "TREE_CLASS=$tree"
        echo "TREE_CONSTRUCTOR_SIGNATURE=$constructor"
        echo "EXPAND_SIGNATURE=$expand"
        echo "EXECUTE_WAVE_SIGNATURE=$execute"
        echo "DYNAMIC_ENCODER_SYMBOL_HIT_COUNT=$hits"
        echo "ENCODER_LIKE_DEFINITION_COUNT=$defs"
        echo "RESOLVED_ENCODER_DEFINITION_COUNT=$resolved"
        echo "RUNNER_USES_NAMED_DYNAMIC_ENCODER=$runner_named"
        echo "EXECUTE_HELPER_CALL_COUNT=$helper_count"
        echo "CLASSIFICATION=$classification"
        echo "NEXT=$next_action"
        echo "GPU_USED=false"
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
