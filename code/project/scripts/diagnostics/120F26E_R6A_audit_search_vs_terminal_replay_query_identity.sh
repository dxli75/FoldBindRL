#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F26E_R6A
#
# READ-ONLY audit of the REAL remaining blocker:
# search-time OnDemandPackingQuery identity vs Stage13 terminal-replay query identity.
#
# R6 proved proposal_multiplier is NOT an Anchor CLI parameter. The installed
# Stage13 contract intentionally carries candidate_limit and cumulative_probability
# only. Therefore this audit does not try to add proposal_multiplier.
#
# No source/config/cache mutation.
# No Anchor execution, reward mapping, MCTS backup, replay dataset, training, GPU,
# ESMFold, Boltz2, or AF3.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/diagnostics/120F26E_R6A_audit_search_vs_terminal_replay_query_identity.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local tmp="${LOG_ROOT:-/tmp/a_x}"

    local portfolio_sha="e7ce2965e1bec754092fc04f542fc15fd69ec005a11639ff5b65ff5a4ca774da"
    local portfolio="$project/cache/mcts_terminal_candidate_portfolios/$portfolio_sha.json"

    local contract_src="$project/src/foldbindrl/mcts/on_demand_packing_contract.py"
    local cache_src="$project/src/foldbindrl/mcts/persistent_on_demand_packing_cache.py"
    local search_src="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local replay_src="$project/src/foldbindrl/mcts/on_demand_terminal_replay.py"
    local provider_src="$project/src/foldbindrl/mcts/on_demand_rotamer_packing.py"
    local anchor_cli="$project/scripts/data/cache_mcts_portfolio_anchor_realization.py"
    local cycle="$project/scripts/run/run_production_learning_cycle.py"
    local config="$project/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"

    local report="$tmp/120F26E_R6A_search_vs_terminal_replay_query_identity.json"
    local detail="$tmp/120F26E_R6A_search_vs_terminal_replay_query_identity.txt"
    local log="$tmp/120F26E_R6A_audit.log"
    local summary="$tmp/120F26E_R6A_SUMMARY.txt"

    mkdir -p "$tmp"
    : > "$log"
    : > "$detail"
    : > "$summary"

    local rc=0
    for p in \
        "$python_bin" "$portfolio" "$contract_src" "$cache_src" "$search_src" \
        "$replay_src" "$provider_src" "$anchor_cli" "$cycle" "$config"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >> "$log"
            rc=1
        fi
    done

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6A_STATUS=FAIL"
            echo "REASON=PREREQUISITE_MISSING"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local portfolio_before contract_before cache_before search_before replay_before provider_before anchor_before cycle_before config_before
    portfolio_before="$(sha256sum "$portfolio" | awk '{print $1}')"
    contract_before="$(sha256sum "$contract_src" | awk '{print $1}')"
    cache_before="$(sha256sum "$cache_src" | awk '{print $1}')"
    search_before="$(sha256sum "$search_src" | awk '{print $1}')"
    replay_before="$(sha256sum "$replay_src" | awk '{print $1}')"
    provider_before="$(sha256sum "$provider_src" | awk '{print $1}')"
    anchor_before="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_before="$(sha256sum "$cycle" | awk '{print $1}')"
    config_before="$(sha256sum "$config" | awk '{print $1}')"

    rc=0
    PYTHONPATH="$project/src" \
    "$python_bin" - \
        "$project" "$portfolio" "$contract_src" "$cache_src" "$search_src" \
        "$replay_src" "$provider_src" "$anchor_cli" "$cycle" "$config" \
        "$portfolio_sha" "$report" "$detail" \
        >> "$log" 2>&1 <<'PY' || rc=$?
import ast
import hashlib
import json
import re
import sys
from pathlib import Path

(
    project_s,
    portfolio_s,
    contract_s,
    cache_s,
    search_s,
    replay_s,
    provider_s,
    anchor_s,
    cycle_s,
    config_s,
    portfolio_sha,
    report_s,
    detail_s,
) = sys.argv[1:]

project = Path(project_s).resolve()
portfolio_p = Path(portfolio_s).resolve()
contract_p = Path(contract_s).resolve()
cache_p = Path(cache_s).resolve()
search_p = Path(search_s).resolve()
replay_p = Path(replay_s).resolve()
provider_p = Path(provider_s).resolve()
anchor_p = Path(anchor_s).resolve()
cycle_p = Path(cycle_s).resolve()
config_p = Path(config_s).resolve()
report_p = Path(report_s).resolve()
detail_p = Path(detail_s).resolve()

FAIL_REASON = "replayed terminal packing fingerprints differ from the search record"
SHA_RE = re.compile(r"^[0-9a-f]{64}$")

def sha256(p: Path) -> str:
    return hashlib.sha256(p.read_bytes()).hexdigest()

def load_json(p: Path):
    return json.loads(p.read_text(encoding="utf-8"))

def source_and_tree(p: Path):
    text = p.read_text(encoding="utf-8", errors="replace")
    return text, ast.parse(text, filename=str(p))

def call_name(node):
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        left = call_name(node.value)
        return (left + "." if left else "") + node.attr
    return ""

def unparse(node):
    try:
        return ast.unparse(node)
    except Exception:
        return ast.dump(node)

def find_calls(tree, tail):
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = call_name(node.func)
        if name == tail or name.endswith("." + tail):
            rows.append({
                "lineno": getattr(node, "lineno", None),
                "function": name,
                "args": [unparse(x) for x in node.args],
                "keywords": {
                    str(k.arg): unparse(k.value)
                    for k in node.keywords
                    if k.arg is not None
                },
            })
    return sorted(rows, key=lambda x: (x["lineno"] or 0))

def excerpt(text, center, before=18, after=25):
    lines = text.splitlines()
    if not center:
        return []
    lo = max(1, int(center) - before)
    hi = min(len(lines), int(center) + after)
    return [f"{i}:{lines[i-1]}" for i in range(lo, hi + 1)]

def candidate_hits(obj, cid, prefix=""):
    rows = []
    if isinstance(obj, dict):
        if str(obj.get("candidate_id", "")) == cid:
            rows.append((prefix, obj))
        for k, v in obj.items():
            kp = f"{prefix}.{k}" if prefix else str(k)
            rows.extend(candidate_hits(v, cid, kp))
    elif isinstance(obj, list):
        for i, v in enumerate(obj):
            rows.extend(candidate_hits(v, cid, f"{prefix}[{i}]"))
    return rows

if sha256(portfolio_p) != portfolio_sha:
    raise SystemExit("R6A_PORTFOLIO_SHA_DIFFERS")

portfolio = load_json(portfolio_p)
config = load_json(config_p)

# Current two candidates known to have reached chemistry/Anchor.
candidate_ids = sorted([
    "80b78bd9bb219e2f95b5c63f30f5c513fd6c063f02ef3648dac7e3b94f535963",
    "93eba90d26e789b1f772458ab434f4ebc4aa029fcb9347f023fb0e4bd6ccc388",
])

candidate_records = {}
for cid in candidate_ids:
    hits = candidate_hits(portfolio, cid)
    if not hits:
        raise SystemExit("R6A_CURRENT_CANDIDATE_MISSING_FROM_PORTFOLIO:" + cid)
    preferred = sorted(
        hits,
        key=lambda x: (
            0 if isinstance(x[1].get("terminal_compatible_packing_fingerprints"), list) else 1,
            len(x[0]),
        ),
    )[0]
    keypath, row = preferred
    candidate_records[cid] = {
        "record_path": keypath,
        "root_id": row.get("root_id"),
        "context_id": row.get("context_id"),
        "scaffold_id": row.get("scaffold_id"),
        "sequence": row.get("binder_sequence", row.get("sequence")),
        "mutation_history": row.get("mutation_history"),
        "search_path_node_ids": row.get("search_path_node_ids"),
        "path_fingerprint": row.get("path_fingerprint"),
        "terminal_compatible_packing_fingerprints": row.get(
            "terminal_compatible_packing_fingerprints"
        ),
    }

contract_text, contract_tree = source_and_tree(contract_p)
cache_text, cache_tree = source_and_tree(cache_p)
search_text, search_tree = source_and_tree(search_p)
replay_text, replay_tree = source_and_tree(replay_p)
provider_text, provider_tree = source_and_tree(provider_p)
anchor_text, anchor_tree = source_and_tree(anchor_p)
cycle_text, cycle_tree = source_and_tree(cycle_p)

# ------------------------------------------------------------------
# Query schema: exact annotated fields + methods of OnDemandPackingQuery.
# ------------------------------------------------------------------
query_classes = [
    n for n in contract_tree.body
    if isinstance(n, ast.ClassDef) and n.name == "OnDemandPackingQuery"
]
if len(query_classes) != 1:
    raise SystemExit("R6A_ON_DEMAND_PACKING_QUERY_CLASS_COUNT_DIFFERS:" + str(len(query_classes)))
query_cls = query_classes[0]

query_fields = []
query_methods = []
for node in query_cls.body:
    if isinstance(node, ast.AnnAssign) and isinstance(node.target, ast.Name):
        query_fields.append({
            "name": node.target.id,
            "annotation": unparse(node.annotation),
            "default": unparse(node.value) if node.value is not None else None,
            "lineno": getattr(node, "lineno", None),
        })
    elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        query_methods.append({
            "name": node.name,
            "lineno": getattr(node, "lineno", None),
            "args": [a.arg for a in node.args.args],
            "source": excerpt(contract_text, getattr(node, "lineno", None), 2, 22),
        })

query_field_names = [x["name"] for x in query_fields]

# Exact query construction at search time and replay time.
search_query_calls = find_calls(search_tree, "OnDemandPackingQuery")
replay_query_calls = find_calls(replay_tree, "OnDemandPackingQuery")

# If a factory/helper constructs queries, collect any call mentioning Query.
def query_related_calls(tree):
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        name = call_name(node.func)
        rendered = unparse(node)
        if "PackingQuery" in rendered or "packing_query" in rendered.lower():
            rows.append({
                "lineno": getattr(node, "lineno", None),
                "function": name,
                "rendered": rendered,
            })
    return sorted(rows, key=lambda x: (x["lineno"] or 0))

# ------------------------------------------------------------------
# Locate real replay mismatch function and its full query/provider flow.
# ------------------------------------------------------------------
parents = {}
for node in ast.walk(replay_tree):
    for child in ast.iter_child_nodes(node):
        parents[child] = node

raise_node = None
for node in ast.walk(replay_tree):
    if isinstance(node, ast.Raise) and FAIL_REASON in unparse(node):
        raise_node = node
        break
if raise_node is None:
    raise SystemExit("R6A_REAL_REPLAY_FAILURE_RAISE_NOT_FOUND")

cur = raise_node
replay_func = None
while cur in parents:
    cur = parents[cur]
    if isinstance(cur, (ast.FunctionDef, ast.AsyncFunctionDef)):
        replay_func = cur
        break
if replay_func is None:
    raise SystemExit("R6A_REAL_REPLAY_FUNCTION_NOT_FOUND")

replay_func_src = excerpt(replay_text, replay_func.lineno, 2, max(40, (getattr(replay_func, "end_lineno", replay_func.lineno) - replay_func.lineno) + 2))

# Provider/cache calls inside replay function.
replay_function_calls = []
for node in ast.walk(replay_func):
    if isinstance(node, ast.Call):
        replay_function_calls.append({
            "lineno": getattr(node, "lineno", None),
            "function": call_name(node.func),
            "rendered": unparse(node),
        })
replay_function_calls = sorted(replay_function_calls, key=lambda x: (x["lineno"] or 0))

# Persistent cache: collect methods/functions that mention query/request/hash.
cache_functions = []
for node in ast.walk(cache_tree):
    if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        continue
    body = unparse(node)
    low = body.lower()
    if "query" in low and (
        "request" in low or "fingerprint" in low or "sha256" in low
        or "canonical" in low or "packing_fingerprints" in low
    ):
        cache_functions.append({
            "name": node.name,
            "lineno": getattr(node, "lineno", None),
            "args": [a.arg for a in node.args.args],
            "source": excerpt(cache_text, node.lineno, 2, min(55, max(20, getattr(node, "end_lineno", node.lineno)-node.lineno+3))),
        })

# Provider: collect signatures involving query and candidate/cumulative controls.
provider_functions = []
for node in ast.walk(provider_tree):
    if not isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        continue
    rendered = unparse(node)
    low = rendered.lower()
    if "query" in low and (
        "candidate_limit" in low or "cumulative_probability" in low
        or "packing_fingerprint" in low or "packing_fingerprints" in low
    ):
        provider_functions.append({
            "name": node.name,
            "lineno": getattr(node, "lineno", None),
            "args": [a.arg for a in node.args.args],
            "source": excerpt(provider_text, node.lineno, 2, min(65, max(20, getattr(node, "end_lineno", node.lineno)-node.lineno+3))),
        })

# Anchor CLI call into replay module + all on-demand parser options.
anchor_on_demand_options = []
anchor_replay_calls = []
for node in ast.walk(anchor_tree):
    if isinstance(node, ast.Call):
        name = call_name(node.func)
        if name.endswith("add_argument") and node.args:
            rendered_arg0 = unparse(node.args[0])
            if "on-demand" in rendered_arg0:
                anchor_on_demand_options.append({
                    "lineno": getattr(node, "lineno", None),
                    "option": rendered_arg0,
                    "rendered": unparse(node),
                })
        rendered = unparse(node)
        if "replay" in name.lower() or "terminal_replay" in rendered.lower():
            anchor_replay_calls.append({
                "lineno": getattr(node, "lineno", None),
                "function": name,
                "rendered": rendered,
            })

# Search runner vs Stage13 parameter asymmetry, using current server source.
proposal_lines = [
    {"lineno": i+1, "line": line}
    for i, line in enumerate(cycle_text.splitlines())
    if "proposal_multiplier" in line or "on-demand-proposal-multiplier" in line
]
stage13_lines = [
    {"lineno": i+1, "line": line}
    for i, line in enumerate(cycle_text.splitlines())
    if 329 <= i+1 <= 368
]

od = config.get("on_demand_packing", {})
config_controls = {
    k: od.get(k)
    for k in (
        "candidate_limit",
        "cumulative_probability",
        "proposal_multiplier",
        "enabled",
    )
}

# Compare direct keyword sets if direct Query calls exist.
search_kw = sorted({k for row in search_query_calls for k in row["keywords"]})
replay_kw = sorted({k for row in replay_query_calls for k in row["keywords"]})
keyword_only_search = sorted(set(search_kw) - set(replay_kw))
keyword_only_replay = sorted(set(replay_kw) - set(search_kw))
keyword_common = sorted(set(search_kw) & set(replay_kw))

classification = "QUERY_IDENTITY_AUDIT_RESOLVED"
if not search_query_calls or not replay_query_calls:
    classification = "QUERY_CONSTRUCTION_IS_INDIRECT_REQUIRES_HELPER_LEVEL_REPAIR"
elif keyword_only_search or keyword_only_replay:
    classification = "SEARCH_REPLAY_QUERY_KEYWORD_SET_DIFFERS"
else:
    # Same fields can still be populated from different identity sources.
    differing_expr = {}
    for key in keyword_common:
        svals = sorted({row["keywords"].get(key) for row in search_query_calls if key in row["keywords"]})
        rvals = sorted({row["keywords"].get(key) for row in replay_query_calls if key in row["keywords"]})
        if svals != rvals:
            differing_expr[key] = {"search": svals, "replay": rvals}
    if differing_expr:
        classification = "SEARCH_REPLAY_QUERY_FIELD_SOURCE_EXPRESSIONS_DIFFER"
else_differing_expr = {}
if search_query_calls and replay_query_calls:
    for key in keyword_common:
        svals = sorted({row["keywords"].get(key) for row in search_query_calls if key in row["keywords"]})
        rvals = sorted({row["keywords"].get(key) for row in replay_query_calls if key in row["keywords"]})
        if svals != rvals:
            else_differing_expr[key] = {"search": svals, "replay": rvals}

result = {
    "status": "PASS",
    "audit_mode": "READ_ONLY",
    "classification": classification,
    "query_schema": {
        "fields": query_fields,
        "field_names": query_field_names,
        "methods": query_methods,
    },
    "search_query_calls": search_query_calls,
    "replay_query_calls": replay_query_calls,
    "search_query_related_calls": query_related_calls(search_tree),
    "replay_query_related_calls": query_related_calls(replay_tree),
    "query_keyword_comparison": {
        "search_keywords": search_kw,
        "replay_keywords": replay_kw,
        "common": keyword_common,
        "only_search": keyword_only_search,
        "only_replay": keyword_only_replay,
        "differing_source_expressions": else_differing_expr,
    },
    "replay_failure_function": {
        "name": replay_func.name,
        "lineno": replay_func.lineno,
        "source": replay_func_src,
        "calls": replay_function_calls,
    },
    "persistent_cache_functions": cache_functions,
    "provider_functions": provider_functions,
    "anchor_on_demand_options": anchor_on_demand_options,
    "anchor_replay_calls": anchor_replay_calls,
    "production_cycle_proposal_multiplier_lines": proposal_lines,
    "production_stage13_lines": stage13_lines,
    "active_config_controls": config_controls,
    "candidate_records": candidate_records,
    "source_sha256": {
        "contract": sha256(contract_p),
        "persistent_cache": sha256(cache_p),
        "search_executor": sha256(search_p),
        "terminal_replay": sha256(replay_p),
        "provider": sha256(provider_p),
        "anchor_cli": sha256(anchor_p),
        "production_cycle": sha256(cycle_p),
        "active_config": sha256(config_p),
    },
}
report_p.write_text(
    json.dumps(result, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)

with detail_p.open("w", encoding="utf-8") as f:
    f.write("===== QUERY SCHEMA =====\n")
    f.write(json.dumps(query_fields, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== SEARCH QUERY CALLS =====\n")
    f.write(json.dumps(search_query_calls, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== REPLAY QUERY CALLS =====\n")
    f.write(json.dumps(replay_query_calls, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== QUERY KEYWORD COMPARISON =====\n")
    f.write(json.dumps(result["query_keyword_comparison"], ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== REAL REPLAY FAILURE FUNCTION =====\n")
    for line in replay_func_src:
        f.write(line + "\n")
    f.write("\n===== PERSISTENT CACHE FUNCTIONS =====\n")
    for item in cache_functions:
        f.write(json.dumps(item, ensure_ascii=False, sort_keys=True) + "\n")
    f.write("\n===== PROVIDER FUNCTIONS =====\n")
    for item in provider_functions:
        f.write(json.dumps(item, ensure_ascii=False, sort_keys=True) + "\n")
    f.write("\n===== ANCHOR CLI ON-DEMAND OPTIONS / REPLAY CALLS =====\n")
    f.write(json.dumps(anchor_on_demand_options, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write(json.dumps(anchor_replay_calls, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== PRODUCTION PROPOSAL MULTIPLIER LINES =====\n")
    f.write(json.dumps(proposal_lines, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== PRODUCTION STAGE13 =====\n")
    f.write(json.dumps(stage13_lines, ensure_ascii=False, sort_keys=True, indent=2) + "\n")
    f.write("\n===== CURRENT CANDIDATES =====\n")
    f.write(json.dumps(candidate_records, ensure_ascii=False, sort_keys=True, indent=2) + "\n")

print("F26E_R6A_AUDIT=PASS")
print("CLASSIFICATION=" + classification)
print("QUERY_FIELDS=" + json.dumps(query_field_names, sort_keys=True))
print("SEARCH_QUERY_CALL_COUNT=" + str(len(search_query_calls)))
print("REPLAY_QUERY_CALL_COUNT=" + str(len(replay_query_calls)))
print("SEARCH_QUERY_KEYWORDS=" + json.dumps(search_kw, sort_keys=True))
print("REPLAY_QUERY_KEYWORDS=" + json.dumps(replay_kw, sort_keys=True))
print("QUERY_KEYWORDS_ONLY_SEARCH=" + json.dumps(keyword_only_search, sort_keys=True))
print("QUERY_KEYWORDS_ONLY_REPLAY=" + json.dumps(keyword_only_replay, sort_keys=True))
print("QUERY_FIELD_SOURCE_DIFF_COUNT=" + str(len(else_differing_expr)))
for key, value in sorted(else_differing_expr.items()):
    print("QUERY_FIELD_SOURCE_DIFF=" + key + ":" + json.dumps(value, sort_keys=True))
print("REAL_REPLAY_FUNCTION=" + replay_func.name)
print("ANCHOR_ON_DEMAND_OPTION_COUNT=" + str(len(anchor_on_demand_options)))
print("PROPOSAL_MULTIPLIER_IN_SRC_FOLDBINDRL=" + str("proposal_multiplier" in (contract_text + cache_text + search_text + replay_text + provider_text)).lower())
print("ACTIVE_CONFIG_PROPOSAL_MULTIPLIER=" + str(config_controls.get("proposal_multiplier")))
print("REPORT=" + str(report_p))
print("DETAIL=" + str(detail_p))
PY

    if [ "$rc" -ne 0 ]; then
        {
            echo "STAGE_120F26E_R6A_STATUS=FAIL"
            echo "REASON=SEARCH_VS_REPLAY_QUERY_IDENTITY_AUDIT_FAILED"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local portfolio_after contract_after cache_after search_after replay_after provider_after anchor_after cycle_after config_after
    portfolio_after="$(sha256sum "$portfolio" | awk '{print $1}')"
    contract_after="$(sha256sum "$contract_src" | awk '{print $1}')"
    cache_after="$(sha256sum "$cache_src" | awk '{print $1}')"
    search_after="$(sha256sum "$search_src" | awk '{print $1}')"
    replay_after="$(sha256sum "$replay_src" | awk '{print $1}')"
    provider_after="$(sha256sum "$provider_src" | awk '{print $1}')"
    anchor_after="$(sha256sum "$anchor_cli" | awk '{print $1}')"
    cycle_after="$(sha256sum "$cycle" | awk '{print $1}')"
    config_after="$(sha256sum "$config" | awk '{print $1}')"

    if [ "$portfolio_before" != "$portfolio_after" ] \
       || [ "$contract_before" != "$contract_after" ] \
       || [ "$cache_before" != "$cache_after" ] \
       || [ "$search_before" != "$search_after" ] \
       || [ "$replay_before" != "$replay_after" ] \
       || [ "$provider_before" != "$provider_after" ] \
       || [ "$anchor_before" != "$anchor_after" ] \
       || [ "$cycle_before" != "$cycle_after" ] \
       || [ "$config_before" != "$config_after" ]; then
        {
            echo "STAGE_120F26E_R6A_STATUS=FAIL"
            echo "REASON=SOURCE_CHANGED_DURING_READ_ONLY_AUDIT"
            echo "AUDIT_MODE=READ_ONLY"
            echo "ANCHOR_REALIZATION_STARTED=false"
            echo "TERMINAL_REWARD_MAPPING_STARTED=false"
            echo "MCTS_BACKUP_STARTED=false"
            echo "GPU_REQUIRED=false"
            echo "REPORT=$report"
            echo "DETAIL=$detail"
            echo "LOG=$log"
        } | tee "$summary"
        return 126
    fi

    local classification
    classification="$("$python_bin" -c 'import json,sys;print(json.load(open(sys.argv[1]))["classification"])' "$report")"

    {
        echo "STAGE_120F26E_R6A_STATUS=PASS"
        echo "AUDIT_MODE=READ_ONLY"
        echo "CLASSIFICATION=$classification"
        echo "PROPOSAL_MULTIPLIER_STAGE13_REPAIR_ATTEMPTED=false"
        echo "ANCHOR_REALIZATION_STARTED=false"
        echo "TERMINAL_REWARD_MAPPING_STARTED=false"
        echo "MCTS_BACKUP_STARTED=false"
        echo "GPU_REQUIRED=false"
        echo "PRODUCTION_CODE_MODIFIED=false"
        echo "SOURCE_ARTIFACTS_UNCHANGED=true"
        echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
        echo "TERMINAL_REWARD_UNCHANGED=true"
        echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
        echo "TRAINING_LOSS_UNCHANGED=true"
        echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
        echo "NEXT=120F26E_R7_REPAIR_SEARCH_TERMINAL_REPLAY_QUERY_IDENTITY"
        echo "REPORT=$report"
        echo "DETAIL=$detail"
        echo "LOG=$log"
    } | tee "$summary"

    return 0
}

main "$@"
