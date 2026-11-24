#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R10_R5
# Read-only audit of the EXACT production encode_leaf -> infer_batch -> expand path.
#
# R10_R4 established:
#   - packing_action_mask is model feature support, NOT a hard expansion mask;
#   - 91.3% of its positive actions overlap committed packing positions;
#   - PackingPUCTTree.expand() consumes probabilities, not packing_action_mask.
#
# Therefore the next valid branching diagnosis must use the exact production
# node encoder and policy inference path. This stage resolves that path without
# running the model or GPU.
#
# It records:
#   1) exact DynamicPackingSampleEncoder module/class/signatures/source;
#   2) exact production encode_leaf and infer_batch definitions from both runners;
#   3) exact execute_resumable_search_wave call wiring;
#   4) checkpoint/model-loader/device/probability post-processing references;
#   5) hard legal-mask handling versus packing-feature handling;
#   6) whether an exact read-only policy-probability probe can be constructed
#      without guessing any runtime API.
#
# Safety:
#   READ_ONLY; no GPU; no inference; no cache/tree/ledger/source modification.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F28_R10_R5_audit_exact_policy_runtime_path.sh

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

    local r10r1_report="$log_root/120F28_R10_R1_exact_runtime_expansion_path.json"
    local r10r4_report="$log_root/120F28_R10_R4_packing_mask_semantics.json"

    local packing_executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local resumable_wave="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    local policy_value="$project/src/foldbindrl/model/packing_aware_policy_value.py"
    local expanded_runner="$project/scripts/diagnostics/run_expanded_gpu3_interleaved_wave.py"
    local continuation_runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"

    local log="$log_root/120F28_R10_R5_exact_policy_runtime_path.log"
    local report="$log_root/120F28_R10_R5_exact_policy_runtime_path.json"
    local summary="$log_root/120F28_R10_R5_SUMMARY.txt"

    mkdir -p "$log_root"
    : >"$log"
    : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$wave2" "$f27_commit" "$ledger" "$checkpoint" \
        "$r10r1_report" "$r10r4_report" "$packing_executor" "$resumable_wave" \
        "$policy_value" "$expanded_runner" "$continuation_runner"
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
            echo "STAGE_120F28_R10_R5_STATUS=FAIL"
            echo "REASON=EXACT_POLICY_RUNTIME_PATH_PREREQUISITE_DIFFERS"
            echo "AUDIT_MODE=READ_ONLY"
            echo "GPU_USED=false"
            echo "PRODUCTION_CODE_MODIFIED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$r10r1_report" "$r10r4_report" \
        "$packing_executor" "$resumable_wave" "$policy_value" \
        "$expanded_runner" "$continuation_runner" \
        "$checkpoint" "$checkpoint_sha" "$report" >>"$log" 2>&1 <<'PY' || audit_rc=$?
import ast
import builtins
import hashlib
import importlib
import inspect
import json
import re
import sys
import textwrap
from pathlib import Path

(
    project_s, r10r1_s, r10r4_s, packing_executor_s, resumable_wave_s,
    policy_value_s, expanded_runner_s, continuation_runner_s,
    checkpoint_s, checkpoint_sha, report_s,
) = sys.argv[1:]

project = Path(project_s)
r10r1_p = Path(r10r1_s)
r10r4_p = Path(r10r4_s)
packing_executor_p = Path(packing_executor_s)
resumable_wave_p = Path(resumable_wave_s)
policy_value_p = Path(policy_value_s)
expanded_runner_p = Path(expanded_runner_s)
continuation_runner_p = Path(continuation_runner_s)
checkpoint_p = Path(checkpoint_s)
report_p = Path(report_s)


def load(path):
    return json.loads(path.read_text(encoding="utf-8"))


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


r10r1 = load(r10r1_p)
r10r4 = load(r10r4_p)

if r10r1.get("classification") != "DYNAMIC_ENCODER_EXISTS_IN_DIFFERENT_MODULE":
    raise SystemExit("F28_R10_R5_R10_R1_CLASSIFICATION_DIFFERS")
if r10r4.get("classification") != \
        "PACKING_ACTION_MASK_IS_MODEL_FEATURE_SUPPORT_NOT_HARD_EXPANSION_MASK":
    raise SystemExit("F28_R10_R5_R10_R4_CLASSIFICATION_DIFFERS")

# ------------------------------------------------------------------
# 1. Resolve the exact DynamicPackingSampleEncoder symbol.
# ------------------------------------------------------------------
symbol_hits = r10r1.get("dynamic_packing_sample_encoder_symbol_hits", [])
resolved_defs = r10r1.get("resolved_encoder_definitions", [])

exact_encoder_candidates = [
    row for row in resolved_defs
    if row.get("name") == "DynamicPackingSampleEncoder"
    and row.get("import_status") == "PASS"
]

# If R10_R1's generic encoder-like filter did not retain the exact class,
# derive module from the exact source hit and import it.
if not exact_encoder_candidates:
    for hit in symbol_hits:
        path = Path(hit["path"])
        if not path.name.endswith(".py"):
            continue
        try:
            rel = path.relative_to(project / "src")
        except ValueError:
            continue
        module_name = ".".join(rel.with_suffix("").parts)
        try:
            mod = importlib.import_module(module_name)
            obj = getattr(mod, "DynamicPackingSampleEncoder")
            exact_encoder_candidates.append({
                "path": str(path),
                "module": module_name,
                "name": "DynamicPackingSampleEncoder",
                "kind": "ClassDef",
                "lineno": hit.get("lineno"),
                "import_status": "PASS",
                "signature": safe_signature(obj),
                "source": safe_source(obj),
            })
        except Exception:
            pass

if len(exact_encoder_candidates) != 1:
    raise SystemExit(
        "F28_R10_R5_EXACT_DYNAMIC_ENCODER_NOT_UNIQUE:"
        + str(len(exact_encoder_candidates))
    )

encoder_row = exact_encoder_candidates[0]
encoder_module = importlib.import_module(encoder_row["module"])
encoder_type = getattr(encoder_module, "DynamicPackingSampleEncoder")

encoder_contract = {
    "module": encoder_row["module"],
    "path": encoder_row["path"],
    "class_name": "DynamicPackingSampleEncoder",
    "constructor_signature": safe_signature(encoder_type),
    "encode_signature": safe_signature(getattr(encoder_type, "encode", None)),
    "call_signature": safe_signature(getattr(encoder_type, "__call__", None)),
    "source": safe_source(encoder_type),
    "encode_source": safe_source(getattr(encoder_type, "encode", None)),
}

# ------------------------------------------------------------------
# 2. Parse exact runner-local encode_leaf / infer_batch functions.
# ------------------------------------------------------------------
def function_records(path):
    source = read(path)
    lines = source.splitlines()
    tree = ast.parse(source)
    funcs = []
    imports = []
    execute_calls = []
    assignments = []

    for node in ast.walk(tree):
        if isinstance(node, ast.ImportFrom):
            imports.append({
                "lineno": node.lineno,
                "module": node.module,
                "names": [
                    {"name": x.name, "asname": x.asname}
                    for x in node.names
                ],
            })
        elif isinstance(node, ast.Import):
            imports.append({
                "lineno": node.lineno,
                "module": None,
                "names": [
                    {"name": x.name, "asname": x.asname}
                    for x in node.names
                ],
            })
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            lo = node.lineno
            hi = getattr(node, "end_lineno", node.lineno)
            text = "\n".join(lines[lo-1:hi])
            funcs.append({
                "name": node.name,
                "lineno": lo,
                "end_lineno": hi,
                "args": [x.arg for x in node.args.args],
                "kwonlyargs": [x.arg for x in node.args.kwonlyargs],
                "source": text,
            })
        elif isinstance(node, ast.Call):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            if "execute_resumable_search_wave" in text:
                execute_calls.append({
                    "lineno": node.lineno,
                    "call": text,
                })
        elif isinstance(node, (ast.Assign, ast.AnnAssign)):
            try:
                text = ast.unparse(node)
            except Exception:
                text = ""
            low = text.lower()
            if any(token in low for token in (
                "dynamicpackingsampleencoder",
                "model =",
                "checkpoint",
                "device",
                "cuda",
            )):
                assignments.append({
                    "lineno": node.lineno,
                    "source": text[:5000],
                })

    encode_funcs = [
        x for x in funcs
        if "encode" in x["name"].lower()
        and "leaf" in x["name"].lower()
    ]
    infer_funcs = [
        x for x in funcs
        if "infer" in x["name"].lower()
        and "batch" in x["name"].lower()
    ]

    return {
        "path": str(path),
        "imports": imports,
        "functions": funcs,
        "encode_leaf_functions": encode_funcs,
        "infer_batch_functions": infer_funcs,
        "execute_wave_calls": execute_calls,
        "relevant_assignments": assignments,
    }


expanded = function_records(expanded_runner_p)
continuation = function_records(continuation_runner_p)

# Deduplicate function source across two runners but preserve locations.
def source_fingerprints(records, key):
    out = {}
    for rec in records:
        for fn in rec[key]:
            digest = hashlib.sha256(
                fn["source"].encode("utf-8")
            ).hexdigest()
            entry = out.setdefault(digest, {
                "sha256": digest,
                "name": fn["name"],
                "args": fn["args"],
                "kwonlyargs": fn["kwonlyargs"],
                "source": fn["source"],
                "locations": [],
            })
            entry["locations"].append({
                "path": rec["path"],
                "lineno": fn["lineno"],
                "end_lineno": fn["end_lineno"],
            })
    return list(out.values())

runner_records = [expanded, continuation]
encode_defs = source_fingerprints(runner_records, "encode_leaf_functions")
infer_defs = source_fingerprints(runner_records, "infer_batch_functions")

# ------------------------------------------------------------------
# 3. Determine closure/global dependencies of encode_leaf/infer_batch.
# ------------------------------------------------------------------
builtin_names = set(dir(builtins))

def free_names(function_source):
    src = textwrap.dedent(function_source)
    tree = ast.parse(src)
    fns = [
        x for x in ast.walk(tree)
        if isinstance(x, (ast.FunctionDef, ast.AsyncFunctionDef))
    ]
    if not fns:
        return []
    fn = fns[0]
    params = {
        x.arg for x in (
            list(fn.args.args)
            + list(fn.args.kwonlyargs)
            + list(fn.args.posonlyargs)
        )
    }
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
        if isinstance(x, ast.Name)
        and isinstance(x.ctx, ast.Load)
    }
    return sorted(loads - params - stores - builtin_names)

for item in encode_defs:
    item["free_names"] = free_names(item["source"])
for item in infer_defs:
    item["free_names"] = free_names(item["source"])

# ------------------------------------------------------------------
# 4. Probability/mask/device/checkpoint semantics in exact runtime functions.
# ------------------------------------------------------------------
all_encode_source = "\n".join(x["source"] for x in encode_defs)
all_infer_source = "\n".join(x["source"] for x in infer_defs)
runner_source_blob = "\n".join((
    read(expanded_runner_p),
    read(continuation_runner_p),
))

def tokens_present(source, tokens):
    low = source.lower()
    return {
        token: token.lower() in low
        for token in tokens
    }

encode_semantics = tokens_present(all_encode_source, (
    "DynamicPackingSampleEncoder",
    "legal_action_mask",
    "packing_action_mask",
    "committed",
    "mutation_history",
    "remaining_budget",
    "parent_sequence",
    "sequence",
))
infer_semantics = tokens_present(all_infer_source, (
    "softmax",
    "log_softmax",
    "exp(",
    "numpy",
    ".cpu()",
    ".detach()",
    "legal_action_mask",
    "packing_action_mask",
    "policy",
    "logit",
    "value",
    "no_grad",
    "inference_mode",
))
runner_semantics = tokens_present(runner_source_blob, (
    "torch.load",
    "load_state_dict",
    "checkpoint",
    "cuda",
    "CUDA_VISIBLE_DEVICES",
    ".to(",
    ".eval()",
    "PackingAwarePolicyValueNetwork",
    "PackingPolicyValue",
    "DynamicPackingSampleEncoder",
))

# Identify imports mentioning likely network/model loader.
model_imports = []
for rec in runner_records:
    for imp in rec["imports"]:
        text = json.dumps(imp)
        if any(token.lower() in text.lower() for token in (
            "policy", "value", "model", "network", "checkpoint", "torch"
        )):
            model_imports.append({
                "runner": rec["path"],
                **imp,
            })

# ------------------------------------------------------------------
# 5. Wiring: encode_leaf/infer_batch passed into execute_resumable_search_wave.
# ------------------------------------------------------------------
execute_wiring = []
for rec in runner_records:
    for call in rec["execute_wave_calls"]:
        text = call["call"]
        execute_wiring.append({
            "runner": rec["path"],
            "lineno": call["lineno"],
            "call": text,
            "encode_leaf_keyword_present": "encode_leaf=" in text,
            "infer_batch_keyword_present": "infer_batch=" in text,
        })

exact_wiring_count = sum(
    x["encode_leaf_keyword_present"]
    and x["infer_batch_keyword_present"]
    for x in execute_wiring
)

# ------------------------------------------------------------------
# 6. Is the next exact policy probe reconstructible without guessing?
# ------------------------------------------------------------------
encoder_resolved = (
    encoder_contract["constructor_signature"] != "<unavailable>"
    and encoder_contract["encode_signature"] != "<unavailable>"
)
encode_resolved = len(encode_defs) >= 1
infer_resolved = len(infer_defs) >= 1
wiring_resolved = exact_wiring_count >= 1
checkpoint_verified = checkpoint_p.is_file()
device_path_present = (
    runner_semantics["cuda"]
    or runner_semantics[".to("]
)
model_load_path_present = (
    runner_semantics["torch.load"]
    or runner_semantics["load_state_dict"]
)

# A valid exact probe must use the production encoder + inference function and
# the frozen checkpoint. Do not proceed to GPU if any of these are unresolved.
exact_probe_ready = all((
    encoder_resolved,
    encode_resolved,
    infer_resolved,
    wiring_resolved,
    checkpoint_verified,
    model_load_path_present,
))

if exact_probe_ready:
    classification = "EXACT_PRODUCTION_POLICY_RUNTIME_PATH_RESOLVED"
    next_action = "RUN_READ_ONLY_GPU3_POLICY_PROBABILITY_SUPPORT_PROBE"
else:
    classification = "PRODUCTION_POLICY_RUNTIME_PATH_STILL_INCOMPLETE"
    next_action = "REVIEW_R10_R5_UNRESOLVED_RUNTIME_DEPENDENCIES"

report = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "checkpoint_sha256": checkpoint_sha,
    "checkpoint_path": str(checkpoint_p),
    "encoder_contract": encoder_contract,
    "expanded_runner": expanded,
    "continuation_runner": continuation,
    "unique_encode_leaf_definitions": encode_defs,
    "unique_infer_batch_definitions": infer_defs,
    "execute_wave_wiring": execute_wiring,
    "exact_wiring_count": exact_wiring_count,
    "encode_semantics": encode_semantics,
    "infer_semantics": infer_semantics,
    "runner_semantics": runner_semantics,
    "model_imports": model_imports,
    "encoder_resolved": encoder_resolved,
    "encode_leaf_resolved": encode_resolved,
    "infer_batch_resolved": infer_resolved,
    "execute_wiring_resolved": wiring_resolved,
    "checkpoint_verified": checkpoint_verified,
    "device_path_present": device_path_present,
    "model_load_path_present": model_load_path_present,
    "exact_policy_probe_ready": exact_probe_ready,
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

print("F28_R10_R5_AUDIT=PASS")
print("ENCODER_MODULE=", encoder_contract["module"])
print("ENCODER_CLASS=", encoder_contract["class_name"])
print("ENCODER_CONSTRUCTOR_SIGNATURE=", encoder_contract["constructor_signature"])
print("ENCODER_ENCODE_SIGNATURE=", encoder_contract["encode_signature"])
print("UNIQUE_ENCODE_LEAF_DEFINITION_COUNT=", len(encode_defs))
print("UNIQUE_INFER_BATCH_DEFINITION_COUNT=", len(infer_defs))
print("EXECUTE_WAVE_WIRING_COUNT=", len(execute_wiring))
print("EXACT_WIRING_COUNT=", exact_wiring_count)
print("ENCODER_RESOLVED=", encoder_resolved)
print("ENCODE_LEAF_RESOLVED=", encode_resolved)
print("INFER_BATCH_RESOLVED=", infer_resolved)
print("EXECUTE_WIRING_RESOLVED=", wiring_resolved)
print("CHECKPOINT_VERIFIED=", checkpoint_verified)
print("DEVICE_PATH_PRESENT=", device_path_present)
print("MODEL_LOAD_PATH_PRESENT=", model_load_path_present)
print("INFER_USES_SOFTMAX=", infer_semantics["softmax"])
print("INFER_USES_LEGAL_ACTION_MASK=", infer_semantics["legal_action_mask"])
print("INFER_USES_PACKING_ACTION_MASK=", infer_semantics["packing_action_mask"])
print("ENCODE_USES_LEGAL_ACTION_MASK=", encode_semantics["legal_action_mask"])
print("ENCODE_USES_PACKING_ACTION_MASK=", encode_semantics["packing_action_mask"])
print("EXACT_POLICY_PROBE_READY=", exact_probe_ready)
print("CLASSIFICATION=", classification)
print("NEXT_ACTION=", next_action)
print("REPORT=", report_p)
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
            echo "STAGE_120F28_R10_R5_STATUS=FAIL"
            echo "REASON=EXACT_POLICY_RUNTIME_PATH_AUDIT_FAILED"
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

    local classification next_action encoder_module encoder_class encoder_ctor encoder_encode
    local enc_defs inf_defs wiring exact_wiring enc_res enc_leaf inf_res wire_res checkpoint_ok
    local device_path model_path infer_softmax infer_legal infer_pack encode_legal encode_pack probe_ready

    classification="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["classification"])' "$report")"
    next_action="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_action"])' "$report")"
    encoder_module="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["encoder_contract"]["module"])' "$report")"
    encoder_class="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["encoder_contract"]["class_name"])' "$report")"
    encoder_ctor="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["encoder_contract"]["constructor_signature"])' "$report")"
    encoder_encode="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["encoder_contract"]["encode_signature"])' "$report")"
    enc_defs="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["unique_encode_leaf_definitions"]))' "$report")"
    inf_defs="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["unique_infer_batch_definitions"]))' "$report")"
    wiring="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(len(d["execute_wave_wiring"]))' "$report")"
    exact_wiring="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["exact_wiring_count"])' "$report")"
    enc_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["encoder_resolved"]).lower())' "$report")"
    enc_leaf="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["encode_leaf_resolved"]).lower())' "$report")"
    inf_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_batch_resolved"]).lower())' "$report")"
    wire_res="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["execute_wiring_resolved"]).lower())' "$report")"
    checkpoint_ok="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["checkpoint_verified"]).lower())' "$report")"
    device_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["device_path_present"]).lower())' "$report")"
    model_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["model_load_path_present"]).lower())' "$report")"
    infer_softmax="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantics"]["softmax"]).lower())' "$report")"
    infer_legal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantics"]["legal_action_mask"]).lower())' "$report")"
    infer_pack="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["infer_semantics"]["packing_action_mask"]).lower())' "$report")"
    encode_legal="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["encode_semantics"]["legal_action_mask"]).lower())' "$report")"
    encode_pack="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["encode_semantics"]["packing_action_mask"]).lower())' "$report")"
    probe_ready="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(str(d["exact_policy_probe_ready"]).lower())' "$report")"

    {
        echo "STAGE_120F28_R10_R5_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_WAVE2_SHA256=$wave2_sha"
        echo "SOURCE_F27_COMMIT_SHA256=$f27_commit_sha"
        echo "SOURCE_CANDIDATE_LEDGER_SHA256=$ledger_sha"
        echo "CHECKPOINT_SHA256=$checkpoint_sha"
        echo "ENCODER_MODULE=$encoder_module"
        echo "ENCODER_CLASS=$encoder_class"
        echo "ENCODER_CONSTRUCTOR_SIGNATURE=$encoder_ctor"
        echo "ENCODER_ENCODE_SIGNATURE=$encoder_encode"
        echo "UNIQUE_ENCODE_LEAF_DEFINITION_COUNT=$enc_defs"
        echo "UNIQUE_INFER_BATCH_DEFINITION_COUNT=$inf_defs"
        echo "EXECUTE_WAVE_WIRING_COUNT=$wiring"
        echo "EXACT_WIRING_COUNT=$exact_wiring"
        echo "ENCODER_RESOLVED=$enc_res"
        echo "ENCODE_LEAF_RESOLVED=$enc_leaf"
        echo "INFER_BATCH_RESOLVED=$inf_res"
        echo "EXECUTE_WIRING_RESOLVED=$wire_res"
        echo "CHECKPOINT_VERIFIED=$checkpoint_ok"
        echo "DEVICE_PATH_PRESENT=$device_path"
        echo "MODEL_LOAD_PATH_PRESENT=$model_path"
        echo "INFER_USES_SOFTMAX=$infer_softmax"
        echo "INFER_USES_LEGAL_ACTION_MASK=$infer_legal"
        echo "INFER_USES_PACKING_ACTION_MASK=$infer_pack"
        echo "ENCODE_USES_LEGAL_ACTION_MASK=$encode_legal"
        echo "ENCODE_USES_PACKING_ACTION_MASK=$encode_pack"
        echo "EXACT_POLICY_PROBE_READY=$probe_ready"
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
