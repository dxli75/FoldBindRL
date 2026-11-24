#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R17"
TMP_ROOT="/tmp/a_x"

R16_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R16_dedicated_terminal_only_entrypoint_boundary.json"
R16_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R16_audit_dedicated_terminal_only_entrypoint_with_explicit_config_binding.sh"
R16_SCRIPT_SHA="74770aab60d588a58dc6f78ef00f5f0e28a1dbd04cd5fbcd74efa8b2c836842a"

R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

CONTROLLED_AUTH_SHA="c5b07df9c9b301b12880fc3497c03fc2a72177e0feca025339d7254d4c5cae3e"
CONTROLLED_AUTH="$PROJECT/cache/controlled_multi_round_native_backup_canary_authorities/${CONTROLLED_AUTH_SHA}.json"

PLAN_SHA="9132cf79803a4af5be4c998f211e3e076767fa06644748b42c0dfe01a411b48a"
PLAN="$PROJECT/cache/stagewise_controlled_native_backup_canary_plans/${PLAN_SHA}.json"

WORKPLAN_SHA="11434486f7bf42bbc5a5b8f5141b52160d605bd81ec0703559110b1673e78632"
WORKPLAN="$PROJECT/cache/search_only_candidate_mcts_workplans/${WORKPLAN_SHA}.json"

CANDIDATE_AUTH_SHA="a567c334e14f5e1a7b4e8b489db3c489bde7e2221005f19f79d16500279d430e"
CANDIDATE_AUTH="$PROJECT/cache/search_only_candidate_authorities/${CANDIDATE_AUTH_SHA}.json"

CFG0="$PROJECT/configs/learning_cycles/pdl1_generic_v1.json"
CFG0_SHA="1bcf7953e553ccad8db1bf2a6bb936633189158fef2c5bad9f153f7ab613692e"
CFG1="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v1.json"
CFG1_SHA="8491a1e89b414a830dd9d06ccbc78b26f37dfa869513547e8e53517522188a68"
CFG2="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
CFG2_SHA="278f62adafac8e4df4929bacc8ab174a300c18c780093a8588b805d0f4f1c712"
CFG3="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"
CFG3_SHA="ea2978d54fdf3b8d9b6cc8b0500406ef8b3c85b0bbefc0e17ccc74dd75372c40"
CFG4="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v3_on_demand.json"
CFG4_SHA="8868da04afb23641856b6e81be4efcebfa2d6d41b149b45b75510ca8a8995fbf"

REPORT="${TMP_ROOT}/${STAGE}_discriminating_terminal_config_authority.json"
DETAILS="${TMP_ROOT}/${STAGE}_discriminating_terminal_config_authority.txt"
LOG="${TMP_ROOT}/${STAGE}_discriminating_terminal_config_authority.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_discriminating_terminal_config_authority_excerpts.txt"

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
  "$R16_REPORT" "$R16_SCRIPT" "$R7_REPORT" \
  "$PREEXEC_AUTH" "$CONTROLLED_AUTH" "$PLAN" "$WORKPLAN" "$CANDIDATE_AUTH" \
  "$CFG0" "$CFG1" "$CFG2" "$CFG3" "$CFG4"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R16_REPORT" \
  "$R16_SCRIPT" "$R16_SCRIPT_SHA" \
  "$R7_REPORT" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$CONTROLLED_AUTH" "$CONTROLLED_AUTH_SHA" \
  "$PLAN" "$PLAN_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$CANDIDATE_AUTH" "$CANDIDATE_AUTH_SHA" \
  "$CFG0" "$CFG0_SHA" \
  "$CFG1" "$CFG1_SHA" \
  "$CFG2" "$CFG2_SHA" \
  "$CFG3" "$CFG3_SHA" \
  "$CFG4" "$CFG4_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r16_report_s,
    r16_script_s, r16_script_sha,
    r7_report_s,
    preexec_s, preexec_sha,
    controlled_s, controlled_sha,
    plan_s, plan_sha,
    workplan_s, workplan_sha,
    candidate_auth_s, candidate_auth_sha,
    cfg0_s, cfg0_sha,
    cfg1_s, cfg1_sha,
    cfg2_s, cfg2_sha,
    cfg3_s, cfg3_sha,
    cfg4_s, cfg4_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R16_REPORT = Path(r16_report_s).resolve()
R16_SCRIPT = Path(r16_script_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
PREEXEC = Path(preexec_s).resolve()
CONTROLLED = Path(controlled_s).resolve()
PLAN = Path(plan_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
CANDIDATE_AUTH = Path(candidate_auth_s).resolve()
CONFIGS = [
    (Path(cfg0_s).resolve(), cfg0_sha),
    (Path(cfg1_s).resolve(), cfg1_sha),
    (Path(cfg2_s).resolve(), cfg2_sha),
    (Path(cfg3_s).resolve(), cfg3_sha),
    (Path(cfg4_s).resolve(), cfg4_sha),
]
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

STAGES = [
    "terminal_candidate_materialization",
    "ESMFold_monomer_evaluation",
    "DSSP_monomer_hard_gate",
    "Boltz_complex_evaluation",
    "target_patch_and_physics_evaluation",
    "frozen_terminal_value",
]
PAIRS = [f"{a}->{b}" for a, b in zip(STAGES[:-1], STAGES[1:])]

CONFIGISH_ROOT_TOKENS = (
    "config", "cfg", "settings", "threshold", "params", "options"
)

SEARCH_ONLY_TOKENS = (
    "c_puct", "dirichlet", "simulations", "branching",
    "on_demand", "proposal_multiplier", "candidate_limit",
    "cumulative_probability", "inference_batch", "tree",
)

TRAIN_PROMOTE_TOKENS = (
    "train", "training", "optimizer", "loss", "replay",
    "promotion", "promote", "registry", "stage17", "valid",
)

TERMINAL_TOKENS = (
    "terminal", "esmfold", "dssp", "monomer", "boltz",
    "complex", "physics", "interface", "target_patch",
    "contact", "anchor", "reward", "sequence_gate",
)

class BoundaryError(RuntimeError):
    pass

def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def require_sha(path: Path, expected: str, label: str) -> None:
    observed = sha256_file(path)
    if observed != expected:
        raise BoundaryError(f"{label}_SHA_DIFFERS:{observed}:{expected}")

def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise BoundaryError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def flatten(x: Any, prefix: tuple[str, ...] = ()) -> dict[str, Any]:
    out: dict[str, Any] = {}
    if isinstance(x, dict):
        for k, v in x.items():
            out.update(flatten(v, prefix + (str(k),)))
    elif isinstance(x, list):
        for i, v in enumerate(x):
            out.update(flatten(v, prefix + (str(i),)))
    else:
        out[".".join(prefix)] = x
    return out

def leaf(path: str) -> str:
    return path.split(".")[-1]

def callable_name(node: ast.AST) -> str | None:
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
    return None

def source_segment(text: str, node: ast.AST | None) -> str:
    if node is None:
        return ""
    try:
        seg = ast.get_source_segment(text, node)
    except Exception:
        seg = None
    return (seg or "").strip()

def root_name(node: ast.AST) -> str:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        cur: Any = node
        while isinstance(cur, ast.Attribute):
            cur = cur.value
        if isinstance(cur, ast.Name):
            return cur.id
    if isinstance(node, ast.Subscript):
        return root_name(node.value)
    return ""

def configish(name: str) -> bool:
    low = name.lower()
    return any(tok in low for tok in CONFIGISH_ROOT_TOKENS)

def find_function(path: Path, symbol: str) -> tuple[str, ast.AST] | None:
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
            return text, node
    return None

def exact_config_accesses(path: Path, symbol: str) -> list[dict[str, Any]]:
    found = find_function(path, symbol)
    if found is None:
        return []
    text, fn = found

    configish_vars = {
        a.arg for a in fn.args.args + fn.args.kwonlyargs
        if configish(a.arg)
    }

    # Propagate simple aliases: local = config / config["section"] / config.get(...)
    changed = True
    while changed:
        changed = False
        for node in ast.walk(fn):
            if not isinstance(node, (ast.Assign, ast.AnnAssign)):
                continue

            if isinstance(node, ast.Assign):
                targets = [
                    t.id for t in node.targets
                    if isinstance(t, ast.Name)
                ]
                value = node.value
            else:
                targets = [node.target.id] if isinstance(node.target, ast.Name) else []
                value = node.value

            if not targets or value is None:
                continue

            root = root_name(value)
            if root in configish_vars:
                for t in targets:
                    if t not in configish_vars:
                        configish_vars.add(t)
                        changed = True

    out = []

    for node in ast.walk(fn):
        # cfg.get("key")
        if isinstance(node, ast.Call):
            name = callable_name(node.func) or ""
            if name.endswith(".get") and node.args:
                base = node.func.value if isinstance(node.func, ast.Attribute) else None
                root = root_name(base) if base is not None else ""
                arg0 = node.args[0]
                if (
                    root in configish_vars
                    and isinstance(arg0, ast.Constant)
                    and isinstance(arg0.value, str)
                ):
                    out.append({
                        "path": str(path.relative_to(PROJECT)),
                        "symbol": symbol,
                        "line": int(node.lineno),
                        "root": root,
                        "key": arg0.value,
                        "kind": "get",
                        "text": source_segment(text, node)[:1200],
                    })

        # cfg["key"]
        if isinstance(node, ast.Subscript):
            root = root_name(node.value)
            sl = node.slice
            if (
                root in configish_vars
                and isinstance(sl, ast.Constant)
                and isinstance(sl.value, str)
            ):
                out.append({
                    "path": str(path.relative_to(PROJECT)),
                    "symbol": symbol,
                    "line": int(node.lineno),
                    "root": root,
                    "key": sl.value,
                    "kind": "subscript",
                    "text": source_segment(text, node)[:1200],
                })

    # Dedup.
    seen = set()
    dedup = []
    for rec in out:
        key = (rec["line"], rec["root"], rec["key"], rec["kind"])
        if key in seen:
            continue
        seen.add(key)
        dedup.append(rec)
    return sorted(dedup, key=lambda x: (x["line"], x["key"]))

def recursively_collect_scalars(x: Any, prefix: tuple[str, ...] = ()) -> list[tuple[str, Any]]:
    out = []
    if isinstance(x, dict):
        for k, v in x.items():
            out.extend(recursively_collect_scalars(v, prefix + (str(k),)))
    elif isinstance(x, list):
        for i, v in enumerate(x):
            out.extend(recursively_collect_scalars(v, prefix + (str(i),)))
    else:
        out.append((".".join(prefix), x))
    return out

def frozen_value_evidence(
    full_path: str,
    leaf_name: str,
    frozen_docs: dict[str, dict[str, Any]],
) -> list[dict[str, Any]]:
    evidence = []
    for doc_name, doc in frozen_docs.items():
        flat = flatten(doc)

        # Exact path is strongest.
        if full_path in flat:
            evidence.append({
                "document": doc_name,
                "strength": "EXACT_PATH",
                "path": full_path,
                "value": flat[full_path],
            })

        # Exact leaf name anywhere is supporting only; ambiguity is retained.
        for path, value in flat.items():
            if leaf(path) == leaf_name:
                evidence.append({
                    "document": doc_name,
                    "strength": "EXACT_LEAF",
                    "path": path,
                    "value": value,
                })
    return evidence

def unique_strong_frozen_value(evidence: list[dict[str, Any]]) -> tuple[bool, Any, str]:
    exact_path = [
        e for e in evidence if e["strength"] == "EXACT_PATH"
    ]
    if exact_path:
        reps = {
            json.dumps(e["value"], sort_keys=True)
            for e in exact_path
        }
        if len(reps) == 1:
            return True, exact_path[0]["value"], "EXACT_PATH"

    leaf_evidence = [
        e for e in evidence if e["strength"] == "EXACT_LEAF"
    ]
    if leaf_evidence:
        reps = {
            json.dumps(e["value"], sort_keys=True)
            for e in leaf_evidence
        }
        if len(reps) == 1:
            return True, leaf_evidence[0]["value"], "UNIQUE_EXACT_LEAF"

    return False, None, "UNRESOLVED"

def config_paths_for_key(flat_cfg: dict[str, Any], key_name: str) -> list[str]:
    return [
        p for p in flat_cfg
        if leaf(p) == key_name
    ]

def classify_path(path: str, key_name: str) -> str:
    low = f"{path} {key_name}".lower()
    if any(tok in low for tok in TRAIN_PROMOTE_TOKENS):
        return "TRAINING_OR_PROMOTION"
    if any(tok in low for tok in SEARCH_ONLY_TOKENS):
        return "SEARCH_OR_MCTS"
    if any(tok in low for tok in TERMINAL_TOKENS):
        return "TERMINAL_RUNTIME"
    return "UNCLASSIFIED"

# ------------------------------------------------------------------
# 1. Exact prerequisite state.
# ------------------------------------------------------------------
for path, expected, label in (
    (R16_SCRIPT, r16_script_sha, "R16_SCRIPT"),
    (PREEXEC, preexec_sha, "PREEXEC_AUTHORITY"),
    (CONTROLLED, controlled_sha, "CONTROLLED_AUTHORITY"),
    (PLAN, plan_sha, "CANARY_PLAN"),
    (WORKPLAN, workplan_sha, "WORKPLAN"),
    (CANDIDATE_AUTH, candidate_auth_sha, "CANDIDATE_AUTHORITY"),
):
    require_sha(path, expected, label)

for i, (path, expected) in enumerate(CONFIGS):
    require_sha(path, expected, f"CONFIG_{i}")

r16 = load_json(R16_REPORT)
r7 = load_json(R7_REPORT)
preexec = load_json(PREEXEC)
controlled = load_json(CONTROLLED)
plan = load_json(PLAN)
workplan = load_json(WORKPLAN)
candidate_auth = load_json(CANDIDATE_AUTH)

if r16.get("status") != "PASS":
    raise BoundaryError("R16_NOT_PASS")
if r16.get("terminal_primitive_chain_complete") is not True:
    raise BoundaryError("R16_PRIMITIVE_CHAIN_NOT_COMPLETE")
if r16.get("terminal_source_config_subset_invariant") is not False:
    raise BoundaryError("R16_CONFIG_SUBSET_UNEXPECTEDLY_INVARIANT")
if r7.get("status") != "PASS":
    raise BoundaryError("R7_NOT_PASS")
if r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R7_ADJACENT_DATAFLOWS_NOT_PROVEN")

# ------------------------------------------------------------------
# 2. Reconstruct exact primitive source/symbol set from R7 evidence.
# ------------------------------------------------------------------
primitive_symbols: dict[str, set[str]] = defaultdict(set)

for field in (
    "local_flow_evidence",
    "schema_handoff_evidence",
    "ordered_call_evidence",
):
    block = r7.get(field)
    if not isinstance(block, dict):
        continue
    for pair, evidences in block.items():
        if pair not in PAIRS or not isinstance(evidences, list):
            continue
        for ev in evidences:
            if not isinstance(ev, dict):
                continue
            for path_key, symbol_key in (
                ("path", "symbol"),
                ("upstream_path", "upstream_symbol"),
                ("downstream_path", "downstream_symbol"),
            ):
                rel = ev.get(path_key)
                sym = ev.get(symbol_key)
                if (
                    isinstance(rel, str)
                    and isinstance(sym, str)
                    and (PROJECT / rel).is_file()
                    and rel.endswith(".py")
                ):
                    primitive_symbols[rel].add(sym)

if not primitive_symbols:
    raise BoundaryError("NO_EXACT_PRIMITIVE_SYMBOLS_FROM_R7")

# ------------------------------------------------------------------
# 3. Extract only config accesses from exact primitive symbols.
# ------------------------------------------------------------------
access_records = []

for rel, symbols in sorted(primitive_symbols.items()):
    path = PROJECT / rel
    for symbol in sorted(symbols):
        accesses = exact_config_accesses(path, symbol)
        access_records.extend(accesses)

exact_source_keys = sorted({
    rec["key"] for rec in access_records
})

# ------------------------------------------------------------------
# 4. Compare the five configs only for exact primitive source keys.
# ------------------------------------------------------------------
config_docs = []
for path, sha in CONFIGS:
    doc = load_json(path)
    config_docs.append({
        "path": str(path),
        "name": path.name,
        "sha256": sha,
        "doc": doc,
        "flat": flatten(doc),
    })

key_records = []
for key_name in exact_source_keys:
    config_path_candidates = {
        rec["name"]: config_paths_for_key(rec["flat"], key_name)
        for rec in config_docs
    }

    union_paths = sorted({
        p for ps in config_path_candidates.values() for p in ps
    })

    for full_path in union_paths:
        values = {
            rec["name"]: rec["flat"].get(full_path, "__MISSING__")
            for rec in config_docs
        }
        reps = {
            json.dumps(v, sort_keys=True)
            for v in values.values()
        }

        key_records.append({
            "source_key": key_name,
            "full_path": full_path,
            "classification": classify_path(full_path, key_name),
            "values": values,
            "discriminating": len(reps) > 1,
            "source_accesses": [
                rec for rec in access_records
                if rec["key"] == key_name
            ],
        })

exact_discriminating = [
    rec for rec in key_records if rec["discriminating"]
]

# ------------------------------------------------------------------
# 5. Bind discriminating fields to frozen authorities if possible.
# ------------------------------------------------------------------
frozen_docs = {
    "preexecution_authority": preexec,
    "controlled_canary_authority": controlled,
    "stagewise_canary_plan": plan,
    "search_workplan": workplan,
    "candidate_search_only_authority": candidate_auth,
}

bound_fields = []
unresolved_fields = []

for rec in exact_discriminating:
    evidence = frozen_value_evidence(
        rec["full_path"],
        rec["source_key"],
        frozen_docs,
    )
    resolved, value, strength = unique_strong_frozen_value(evidence)

    config_matches = []
    if resolved:
        for cfg_name, cfg_value in rec["values"].items():
            if cfg_value == value:
                config_matches.append(cfg_name)

    field = {
        **rec,
        "frozen_evidence": evidence,
        "authority_resolved": resolved,
        "authority_value": value,
        "authority_strength": strength,
        "matching_configs": sorted(config_matches),
    }

    if resolved:
        bound_fields.append(field)
    else:
        unresolved_fields.append(field)

# ------------------------------------------------------------------
# 6. Whole-config selection only if every exact primitive discriminating field
#    is authority-bound and exactly one config matches all authority values.
# ------------------------------------------------------------------
config_match_counts = {
    rec["name"]: 0 for rec in config_docs
}
all_bound = len(unresolved_fields) == 0

if all_bound:
    for field in bound_fields:
        for cfg_name in field["matching_configs"]:
            config_match_counts[cfg_name] += 1

required_match_count = len(bound_fields)
full_matches = sorted([
    name for name, count in config_match_counts.items()
    if count == required_match_count
])

whole_config_authority_resolved = (
    all_bound and len(full_matches) == 1
)

resolved_config = None
if whole_config_authority_resolved:
    name = full_matches[0]
    rec = next(r for r in config_docs if r["name"] == name)
    resolved_config = {
        "path": rec["path"],
        "name": rec["name"],
        "sha256": rec["sha256"],
        "matched_bound_field_count": required_match_count,
    }

# ------------------------------------------------------------------
# 7. Minimal terminal config authority possibility.
# ------------------------------------------------------------------
# A whole learning-cycle config is not required if exact primitive terminal
# fields can be frozen field-by-field. Search/training fields are excluded from
# the terminal-only config contract.
terminal_bound_fields = [
    field for field in bound_fields
    if field["classification"] in ("TERMINAL_RUNTIME", "UNCLASSIFIED")
]
terminal_unresolved_fields = [
    field for field in unresolved_fields
    if field["classification"] in ("TERMINAL_RUNTIME", "UNCLASSIFIED")
]

minimal_terminal_config_authority_ready = (
    len(terminal_unresolved_fields) == 0
)

minimal_terminal_config_values = {
    field["full_path"]: field["authority_value"]
    for field in terminal_bound_fields
}

# ------------------------------------------------------------------
# 8. Decision.
# ------------------------------------------------------------------
if whole_config_authority_resolved:
    classification = (
        "EXACT_PRIMITIVE_CONFIG_AUDIT_RESOLVED_ONE_EXISTING_LEARNING_CYCLE_"
        "CONFIG_MATCHING_ALL_FROZEN_DISCRIMINATING_TERMINAL_FIELDS_READY_TO_"
        "FREEZE_TERMINAL_CONFIG_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R18_FREEZE_EXACT_TERMINAL_CONFIG_AUTHORITY"
    )

elif minimal_terminal_config_authority_ready:
    classification = (
        "NO_SINGLE_WHOLE_LEARNING_CYCLE_CONFIG_REQUIRED_EXACT_PRIMITIVE_"
        "TERMINAL_FIELDS_CAN_BE_FROZEN_FIELD_BY_FIELD_READY_TO_BUILD_MINIMAL_"
        "TERMINAL_CONFIG_AUTHORITY"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R18_BUILD_AND_FREEZE_MINIMAL_TERMINAL_CONFIG_"
        "AUTHORITY"
    )

else:
    classification = (
        "EXACT_PRIMITIVE_CONFIG_AUDIT_FOUND_UNRESOLVED_DISCRIMINATING_"
        "TERMINAL_FIELDS_REQUIRES_FOCUSED_FIELD_AUTHORITY_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R18_AUDIT_UNRESOLVED_TERMINAL_CONFIG_FIELDS"
    )

# ------------------------------------------------------------------
# 9. Output.
# ------------------------------------------------------------------
EXCERPTS.write_text(
    "######## EXACT R7 PRIMITIVE SYMBOLS ########\n"
    + json.dumps(
        {k: sorted(v) for k, v in primitive_symbols.items()},
        indent=2,
        sort_keys=True,
    )
    + "\n\n######## EXACT CONFIG ACCESSES ########\n"
    + json.dumps(access_records, indent=2, sort_keys=True)
    + "\n\n######## EXACT SOURCE KEY RECORDS ########\n"
    + json.dumps(key_records, indent=2, sort_keys=True)
    + "\n\n######## AUTHORITY-BOUND FIELDS ########\n"
    + json.dumps(bound_fields, indent=2, sort_keys=True)
    + "\n\n######## UNRESOLVED FIELDS ########\n"
    + json.dumps(unresolved_fields, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R17",
    "status": "PASS",
    "classification": classification,
    "exact_primitive_source_count": len(primitive_symbols),
    "exact_primitive_symbol_count": sum(
        len(v) for v in primitive_symbols.values()
    ),
    "exact_source_config_key_count": len(exact_source_keys),
    "exact_source_config_keys": exact_source_keys,
    "exact_config_record_count": len(key_records),
    "exact_discriminating_field_count": len(exact_discriminating),
    "authority_bound_field_count": len(bound_fields),
    "authority_unresolved_field_count": len(unresolved_fields),
    "authority_unresolved_fields": [
        {
            "full_path": f["full_path"],
            "source_key": f["source_key"],
            "classification": f["classification"],
            "values": f["values"],
        }
        for f in unresolved_fields
    ],
    "whole_config_authority_resolved": whole_config_authority_resolved,
    "resolved_config": resolved_config,
    "config_match_counts": config_match_counts,
    "minimal_terminal_config_authority_ready":
        minimal_terminal_config_authority_ready,
    "minimal_terminal_config_values": minimal_terminal_config_values,
    "terminal_unresolved_field_count": len(terminal_unresolved_fields),
    "terminal_unresolved_fields": [
        {
            "full_path": f["full_path"],
            "source_key": f["source_key"],
            "classification": f["classification"],
            "values": f["values"],
        }
        for f in terminal_unresolved_fields
    ],
    "execution_started": False,
    "source_modified": False,
    "checkpoint_modified": False,
    "registry_modified": False,
    "replay_modified": False,
    "ledger_modified": False,
    "wave2_modified": False,
    "cache_modified": False,
    "gpu_used": False,
    "mcts_used": False,
    "terminal_evaluation_started": False,
    "native_backup_started": False,
    "training_started": False,
    "promotion_started": False,
    "next": next_stage,
}
REPORT.write_text(
    json.dumps(report, indent=2, sort_keys=True, default=str) + "\n",
    encoding="utf-8",
)

DETAILS.write_text(
    "\n".join([
        f"CLASSIFICATION={classification}",
        f"EXACT_PRIMITIVE_SOURCE_COUNT={len(primitive_symbols)}",
        f"EXACT_PRIMITIVE_SYMBOL_COUNT={sum(len(v) for v in primitive_symbols.values())}",
        f"EXACT_SOURCE_CONFIG_KEY_COUNT={len(exact_source_keys)}",
        "EXACT_SOURCE_CONFIG_KEYS="
        + json.dumps(exact_source_keys, separators=(",", ":")),
        f"EXACT_CONFIG_RECORD_COUNT={len(key_records)}",
        f"EXACT_DISCRIMINATING_FIELD_COUNT={len(exact_discriminating)}",
        f"AUTHORITY_BOUND_FIELD_COUNT={len(bound_fields)}",
        f"AUTHORITY_UNRESOLVED_FIELD_COUNT={len(unresolved_fields)}",
        "AUTHORITY_UNRESOLVED_FIELDS="
        + json.dumps(
            [
                {
                    "full_path": f["full_path"],
                    "source_key": f["source_key"],
                    "classification": f["classification"],
                    "values": f["values"],
                }
                for f in unresolved_fields
            ],
            sort_keys=True,
            separators=(",", ":"),
        ),
        f"WHOLE_CONFIG_AUTHORITY_RESOLVED={'true' if whole_config_authority_resolved else 'false'}",
        "RESOLVED_CONFIG="
        + json.dumps(resolved_config, sort_keys=True, separators=(",", ":")),
        "CONFIG_MATCH_COUNTS="
        + json.dumps(config_match_counts, sort_keys=True, separators=(",", ":")),
        f"MINIMAL_TERMINAL_CONFIG_AUTHORITY_READY={'true' if minimal_terminal_config_authority_ready else 'false'}",
        f"MINIMAL_TERMINAL_CONFIG_FIELD_COUNT={len(minimal_terminal_config_values)}",
        f"TERMINAL_UNRESOLVED_FIELD_COUNT={len(terminal_unresolved_fields)}",
        "TERMINAL_UNRESOLVED_FIELDS="
        + json.dumps(
            [
                {
                    "full_path": f["full_path"],
                    "source_key": f["source_key"],
                    "classification": f["classification"],
                    "values": f["values"],
                }
                for f in terminal_unresolved_fields
            ],
            sort_keys=True,
            separators=(",", ":"),
        ),
        "EXECUTION_STARTED=false",
        "SOURCE_MODIFIED=false",
        "CHECKPOINT_MODIFIED=false",
        "REGISTRY_MODIFIED=false",
        "REPLAY_MODIFIED=false",
        "LEDGER_MODIFIED=false",
        "WAVE2_MODIFIED=false",
        "CACHE_MODIFIED=false",
        "GPU_USED=false",
        "MCTS_USED=false",
        "TERMINAL_EVALUATION_STARTED=false",
        "NATIVE_BACKUP_STARTED=false",
        "TRAINING_STARTED=false",
        "PROMOTION_STARTED=false",
        f"NEXT={next_stage}",
    ]) + "\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R17 FAILURE ====="
  tail -260 "$LOG"
  fail "$rc" "DISCRIMINATING_TERMINAL_CONFIG_AUTHORITY_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|EXACT_PRIMITIVE_SOURCE_COUNT|EXACT_PRIMITIVE_SYMBOL_COUNT|EXACT_SOURCE_CONFIG_KEY_COUNT|EXACT_SOURCE_CONFIG_KEYS|EXACT_CONFIG_RECORD_COUNT|EXACT_DISCRIMINATING_FIELD_COUNT|AUTHORITY_BOUND_FIELD_COUNT|AUTHORITY_UNRESOLVED_FIELD_COUNT|AUTHORITY_UNRESOLVED_FIELDS|WHOLE_CONFIG_AUTHORITY_RESOLVED|RESOLVED_CONFIG|CONFIG_MATCH_COUNTS|MINIMAL_TERMINAL_CONFIG_AUTHORITY_READY|MINIMAL_TERMINAL_CONFIG_FIELD_COUNT|TERMINAL_UNRESOLVED_FIELD_COUNT|TERMINAL_UNRESOLVED_FIELDS|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
