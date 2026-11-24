#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
STAGE="120F30E_R9F_C3_R8C13_R21"
TMP_ROOT="/tmp/a_x"

R20_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R20_unsafe_primitive_and_esmfold_lifecycle.json"
R20_SCRIPT="$PROJECT/scripts/diagnostics/120F30E_R9F_C3_R8C13_R20_audit_unsafe_terminal_primitive_and_esmfold_adapter_lifecycle.sh"
R20_SCRIPT_SHA="8aed78166948b97e6b5be60560b1fa096fd02dd1fe27e18279dbe034b7f6acd3"

R19_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R19_primitive_signature_output_test_boundary.json"
R7_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R7_terminal_subchain_adjacent_dataflow_gaps.json"
R7_REPORT_SHA="15e5831c863a6607809c0633f070eef060afc31d920126d724f9c20ba981c847"

MINCFG_AUTH_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG_AUTH="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_AUTH_SHA}.json"

PREEXEC_AUTH_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC_AUTH="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_AUTH_SHA}.json"

REPORT="${TMP_ROOT}/${STAGE}_alternate_safe_terminal_primitive_chain.json"
DETAILS="${TMP_ROOT}/${STAGE}_alternate_safe_terminal_primitive_chain.txt"
LOG="${TMP_ROOT}/${STAGE}_alternate_safe_terminal_primitive_chain.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_alternate_safe_terminal_primitive_chain_excerpts.txt"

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
  "$R20_REPORT" "$R20_SCRIPT" "$R19_REPORT" "$R7_REPORT" \
  "$MINCFG_AUTH" "$PREEXEC_AUTH"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" \
  "$R20_REPORT" \
  "$R20_SCRIPT" "$R20_SCRIPT_SHA" \
  "$R19_REPORT" \
  "$R7_REPORT" "$R7_REPORT_SHA" \
  "$MINCFG_AUTH" "$MINCFG_AUTH_SHA" \
  "$PREEXEC_AUTH" "$PREEXEC_AUTH_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations

import ast
import hashlib
import json
import sys
from collections import defaultdict
from pathlib import Path
from typing import Any

(
    _,
    project_s,
    r20_report_s,
    r20_script_s, r20_script_sha,
    r19_report_s,
    r7_report_s, r7_report_sha,
    mincfg_s, mincfg_sha,
    preexec_s, preexec_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R20_REPORT = Path(r20_report_s).resolve()
R20_SCRIPT = Path(r20_script_s).resolve()
R19_REPORT = Path(r19_report_s).resolve()
R7_REPORT = Path(r7_report_s).resolve()
MINCFG = Path(mincfg_s).resolve()
PREEXEC = Path(preexec_s).resolve()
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

DANGEROUS_CALL_TOKENS = (
    "optimizer.step",
    ".backward",
    "train_model",
    "run_training",
    "fit_model",
    "stage17",
    "promote",
    "promotion",
    "update_registry",
    "write_registry",
    "set_current",
    "activate_checkpoint",
)
DANGEROUS_WRITE_TOKENS = (
    "registry",
    "current.json",
    "promotion",
    "promote",
)

ESMFOLD_TOKENS = ("esmfold", "esm_fold", "esm-fold")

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
        return (ast.get_source_segment(text, node) or "").strip()
    except Exception:
        return ""

def find_function(path: Path, symbol: str):
    text = path.read_text(encoding="utf-8")
    tree = ast.parse(text)
    for node in ast.walk(tree):
        if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)) and node.name == symbol:
            return text, tree, node
    return None

def function_safety(path: Path, symbol: str) -> dict[str, Any]:
    found = find_function(path, symbol)
    if found is None:
        return {
            "path": str(path.relative_to(PROJECT)),
            "symbol": symbol,
            "resolved": False,
            "safe": False,
            "actual_dangerous_calls": [],
            "dangerous_writes": [],
        }

    text, _, fn = found
    actual_dangerous_calls = []
    dangerous_writes = []
    lexical_mentions = []
    esmfold_calls = []

    doc = ast.get_docstring(fn, clean=False) or ""
    for token in DANGEROUS_CALL_TOKENS:
        if token in doc.lower():
            lexical_mentions.append({
                "kind": "docstring",
                "token": token,
            })

    for node in ast.walk(fn):
        if isinstance(node, ast.Call):
            name = callable_name(node.func) or ""
            call = source_segment(text, node)
            low = f"{name} {call}".lower()

            matches = [
                tok for tok in DANGEROUS_CALL_TOKENS
                if tok in low
            ]
            if matches:
                actual_dangerous_calls.append({
                    "line": int(node.lineno),
                    "name": name,
                    "matched_tokens": matches,
                    "text": call[:1800],
                })

            lname = name.lower()
            if any(
                token in lname
                for token in (
                    "write_text",
                    "write_bytes",
                    "json.dump",
                    "replace",
                    "rename",
                )
            ) and any(
                token in low
                for token in DANGEROUS_WRITE_TOKENS
            ):
                dangerous_writes.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call[:1800],
                })

            if any(tok in low for tok in ESMFOLD_TOKENS):
                esmfold_calls.append({
                    "line": int(node.lineno),
                    "name": name,
                    "text": call[:1600],
                })

        elif isinstance(node, (ast.Assign, ast.AnnAssign, ast.If, ast.Return)):
            txt = source_segment(text, node)
            low = txt.lower()
            hits = [
                tok for tok in ("promotion", "promote", "registry", "stage17")
                if tok in low
            ]
            if hits:
                lexical_mentions.append({
                    "kind": type(node).__name__,
                    "line": int(getattr(node, "lineno", 0) or 0),
                    "hits": hits,
                    "text": txt[:1400],
                })

    safe = not actual_dangerous_calls and not dangerous_writes
    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha256_file(path),
        "symbol": symbol,
        "resolved": True,
        "safe": safe,
        "actual_dangerous_calls": actual_dangerous_calls,
        "dangerous_writes": dangerous_writes,
        "lexical_mentions": lexical_mentions,
        "esmfold_calls": esmfold_calls,
    }

def evidence_symbol_refs(ev: dict[str, Any]) -> list[tuple[str, str]]:
    refs = []
    for pkey, skey in (
        ("path", "symbol"),
        ("upstream_path", "upstream_symbol"),
        ("downstream_path", "downstream_symbol"),
    ):
        rel = ev.get(pkey)
        sym = ev.get(skey)
        if isinstance(rel, str) and isinstance(sym, str):
            refs.append((rel, sym))
    # Deduplicate preserving order.
    seen = set()
    out = []
    for ref in refs:
        if ref in seen:
            continue
        seen.add(ref)
        out.append(ref)
    return out

# ------------------------------------------------------------------
# 1. Exact prerequisites.
# ------------------------------------------------------------------
require_sha(R20_SCRIPT, r20_script_sha, "R20_SCRIPT")
require_sha(R7_REPORT, r7_report_sha, "R7_REPORT")
require_sha(MINCFG, mincfg_sha, "MINCFG_AUTHORITY")
require_sha(PREEXEC, preexec_sha, "PREEXEC_AUTHORITY")

r20 = load_json(R20_REPORT)
r19 = load_json(R19_REPORT)
r7 = load_json(R7_REPORT)
mincfg = load_json(MINCFG)
preexec = load_json(PREEXEC)

if r20.get("status") != "PASS":
    raise BoundaryError("R20_NOT_PASS")
if r20.get("forbidden_primitive_actual_side_effect") is not True:
    raise BoundaryError("R20_FORBIDDEN_PRIMITIVE_NOT_REAL_SIDE_EFFECT")
if r20.get("source_change_ready") is not False:
    raise BoundaryError("R20_SOURCE_CHANGE_UNEXPECTEDLY_READY")
if r19.get("status") != "PASS":
    raise BoundaryError("R19_NOT_PASS")
if r7.get("status") != "PASS":
    raise BoundaryError("R7_NOT_PASS")
if r7.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("R7_ALL_ADJACENT_DATAFLOWS_NOT_PROVEN")
if mincfg.get("learning_cycle_config_allowed") is not False:
    raise BoundaryError("MINCFG_LEARNING_CYCLE_CONFIG_ALLOWED")
if preexec.get("all_adjacent_dataflows_proven") is not True:
    raise BoundaryError("PREEXEC_DATAFLOW_NOT_PROVEN")

unsafe_rel = r20.get("r19_forbidden_primitive_path")
unsafe_symbol = r20.get("r19_forbidden_primitive_symbol")
if not isinstance(unsafe_rel, str) or not isinstance(unsafe_symbol, str):
    raise BoundaryError("R20_UNSAFE_PRIMITIVE_FIELDS_INVALID")
unsafe_ref = (unsafe_rel, unsafe_symbol)

# ------------------------------------------------------------------
# 2. Reconstruct all R7 evidence and classify every referenced function.
# ------------------------------------------------------------------
all_refs = set()
evidence_records = []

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
            refs = evidence_symbol_refs(ev)
            if not refs:
                continue
            for ref in refs:
                all_refs.add(ref)
            evidence_records.append({
                "field": field,
                "pair": pair,
                "evidence_type": ev.get("evidence_type"),
                "refs": refs,
                "raw": ev,
            })

safety_by_ref = {}
for rel, sym in sorted(all_refs):
    path = PROJECT / rel
    if not path.is_file():
        safety_by_ref[(rel, sym)] = {
            "path": rel,
            "symbol": sym,
            "resolved": False,
            "safe": False,
        }
        continue
    safety_by_ref[(rel, sym)] = function_safety(path, sym)

# Ensure R20 unsafe primitive remains unsafe here.
unsafe_safety = safety_by_ref.get(unsafe_ref)
if unsafe_safety is None:
    # It may appear only through R19's broad primitive set; audit directly.
    path = PROJECT / unsafe_rel
    unsafe_safety = function_safety(path, unsafe_symbol)
    safety_by_ref[unsafe_ref] = unsafe_safety

if unsafe_safety.get("safe") is not False:
    raise BoundaryError("R20_UNSAFE_PRIMITIVE_NOT_REPRODUCED_AS_UNSAFE")

# ------------------------------------------------------------------
# 3. Safe evidence coverage after completely excluding the unsafe function.
# ------------------------------------------------------------------
safe_pair_evidence = defaultdict(list)
unsafe_pair_evidence = defaultdict(list)

for rec in evidence_records:
    refs = rec["refs"]
    if unsafe_ref in refs:
        unsafe_pair_evidence[rec["pair"]].append({
            "field": rec["field"],
            "evidence_type": rec["evidence_type"],
            "refs": refs,
            "reason": "REFERENCES_KNOWN_UNSAFE_PRIMITIVE",
        })
        continue

    ref_status = [
        safety_by_ref.get(ref, {"safe": False, "resolved": False})
        for ref in refs
    ]

    if all(s.get("resolved") and s.get("safe") for s in ref_status):
        safe_pair_evidence[rec["pair"]].append({
            "field": rec["field"],
            "evidence_type": rec["evidence_type"],
            "refs": refs,
        })
    else:
        unsafe_pair_evidence[rec["pair"]].append({
            "field": rec["field"],
            "evidence_type": rec["evidence_type"],
            "refs": refs,
            "reason": "REFERENCES_OTHER_UNSAFE_OR_UNRESOLVED_PRIMITIVE",
        })

safe_pair_coverage = {
    pair: len(safe_pair_evidence[pair])
    for pair in PAIRS
}
missing_safe_pairs = [
    pair for pair in PAIRS
    if safe_pair_coverage[pair] <= 0
]
alternate_safe_chain_complete = not missing_safe_pairs

# ------------------------------------------------------------------
# 4. Minimal safe primitive set: greedily choose evidence records covering all
# pairs, preferring fewer refs and local-flow evidence.
# ------------------------------------------------------------------
field_priority = {
    "local_flow_evidence": 0,
    "schema_handoff_evidence": 1,
    "ordered_call_evidence": 2,
}

selected_evidence = []
selected_refs = set()

if alternate_safe_chain_complete:
    for pair in PAIRS:
        candidates = safe_pair_evidence[pair]
        ranked = sorted(
            candidates,
            key=lambda rec: (
                field_priority.get(rec["field"], 99),
                len(rec["refs"]),
                sorted(rec["refs"]),
            ),
        )
        best = ranked[0]
        selected_evidence.append({
            "pair": pair,
            **best,
        })
        selected_refs.update(best["refs"])

selected_safe_primitives = [
    safety_by_ref[ref]
    for ref in sorted(selected_refs)
]

selected_safe_esmfold_primitives = [
    {
        "path": rec["path"],
        "sha256": rec.get("sha256"),
        "symbol": rec["symbol"],
        "esmfold_calls": rec.get("esmfold_calls", []),
    }
    for rec in selected_safe_primitives
    if rec.get("esmfold_calls")
]

# ------------------------------------------------------------------
# 5. Check exact callsites/tests for selected safe primitives.
# Reuse R19 records when available; this is evidence only, no source edit.
# ------------------------------------------------------------------
r19_primitive_index = {}
for rec in r19.get("relevant_tests", []) or []:
    # This is an aggregate test list, not per-symbol.
    pass

r19_record_index = {}
# R19 doesn't expose full primitive_records in JSON report; reconstruct tests
# by direct text matching for the selected symbols.
test_records = []
test_root = PROJECT / "tests"
if test_root.exists():
    for p in test_root.rglob("*.py"):
        try:
            text = p.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        hits = [
            f"{rec['path']}::{rec['symbol']}"
            for rec in selected_safe_primitives
            if rec["symbol"] in text
        ]
        if hits:
            assertions = [
                line.strip()
                for line in text.splitlines()
                if line.strip().startswith("assert ")
                or "pytest.raises" in line
            ]
            test_records.append({
                "path": str(p.relative_to(PROJECT)),
                "sha256": sha256_file(p),
                "primitive_hits": hits,
                "assertion_count": len(assertions),
                "assertion_samples": assertions[:20],
            })

selected_without_test = []
for rec in selected_safe_primitives:
    label = f"{rec['path']}::{rec['symbol']}"
    if not any(label in t["primitive_hits"] for t in test_records):
        selected_without_test.append(label)

# ------------------------------------------------------------------
# 6. Decision. ESMFold lifecycle remains a separate blocker from R20.
# ------------------------------------------------------------------
if not alternate_safe_chain_complete:
    classification = (
        "ALTERNATE_SAFE_TERMINAL_PRIMITIVE_CHAIN_INCOMPLETE_AFTER_EXCLUDING_"
        "PRODUCTION_LEARNING_CYCLE_MAIN_REQUIRES_FOCUSED_MISSING_PAIR_AUDIT"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R22_AUDIT_MISSING_SAFE_TERMINAL_PRIMITIVE_PAIRS"
    )
    source_change_ready = False

else:
    classification = (
        "ALTERNATE_SAFE_TERMINAL_PRIMITIVE_CHAIN_COMPLETE_WITHOUT_"
        "PRODUCTION_LEARNING_CYCLE_MAIN_ESMFOLD_RUN_SCOPED_LIFECYCLE_REMAINS_"
        "SOLE_ARCHITECTURAL_BLOCKER_BEFORE_SOURCE_CHANGE"
    )
    next_stage = (
        "120F30E_R9F_C3_R8C13_R22_AUDIT_ESMFOLD_RUN_SCOPED_WORKER_"
        "LIFECYCLE_IMPLEMENTATION_AND_THIN_ADAPTER_BOUNDARY"
    )
    source_change_ready = False

# ------------------------------------------------------------------
# 7. Output.
# ------------------------------------------------------------------
safety_records = [
    safety_by_ref[ref]
    for ref in sorted(safety_by_ref)
]

EXCERPTS.write_text(
    "######## FUNCTION SAFETY ########\n"
    + json.dumps(safety_records, indent=2, sort_keys=True, default=str)
    + "\n\n######## SAFE PAIR EVIDENCE ########\n"
    + json.dumps(
        {k: v for k, v in safe_pair_evidence.items()},
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## UNSAFE/EXCLUDED PAIR EVIDENCE ########\n"
    + json.dumps(
        {k: v for k, v in unsafe_pair_evidence.items()},
        indent=2,
        sort_keys=True,
        default=str,
    )
    + "\n\n######## SELECTED SAFE CHAIN ########\n"
    + json.dumps(selected_evidence, indent=2, sort_keys=True, default=str)
    + "\n\n######## SELECTED SAFE PRIMITIVES ########\n"
    + json.dumps(selected_safe_primitives, indent=2, sort_keys=True, default=str)
    + "\n\n######## TEST RECORDS ########\n"
    + json.dumps(test_records, indent=2, sort_keys=True)
    + "\n",
    encoding="utf-8",
)

report = {
    "stage": "120F30E_R9F_C3_R8C13_R21",
    "status": "PASS",
    "classification": classification,
    "excluded_unsafe_primitive": {
        "path": unsafe_rel,
        "symbol": unsafe_symbol,
        "sha256": unsafe_safety.get("sha256"),
        "actual_dangerous_call_count":
            len(unsafe_safety.get("actual_dangerous_calls", [])),
        "dangerous_write_count":
            len(unsafe_safety.get("dangerous_writes", [])),
    },
    "audited_function_count": len(safety_records),
    "safe_function_count": sum(1 for r in safety_records if r.get("safe")),
    "unsafe_or_unresolved_function_count":
        sum(1 for r in safety_records if not r.get("safe")),
    "safe_pair_coverage": safe_pair_coverage,
    "missing_safe_pairs": missing_safe_pairs,
    "alternate_safe_chain_complete": alternate_safe_chain_complete,
    "selected_safe_evidence": selected_evidence,
    "selected_safe_primitive_count": len(selected_safe_primitives),
    "selected_safe_primitives": [
        {
            "path": r["path"],
            "sha256": r.get("sha256"),
            "symbol": r["symbol"],
        }
        for r in selected_safe_primitives
    ],
    "selected_safe_esmfold_primitive_count":
        len(selected_safe_esmfold_primitives),
    "selected_safe_esmfold_primitives":
        selected_safe_esmfold_primitives,
    "selected_safe_primitive_test_count": len(test_records),
    "selected_safe_primitives_without_test": selected_without_test,
    "r20_esmfold_exact_integrated_lifecycle_ready":
        r20.get("esmfold_exact_integrated_lifecycle_ready"),
    "r20_esmfold_resident_capability_exists_but_not_integrated":
        r20.get("esmfold_resident_capability_exists_but_not_integrated"),
    "esmfold_lifecycle_still_blocking": True,
    "base_orchestrator_safe_chain_ready": alternate_safe_chain_complete,
    "source_change_ready": source_change_ready,
    "core_source_modification_required": False,
    "proposed_new_entrypoint":
        "scripts/run/run_controlled_terminal_only_evaluation.py",
    "proposed_test":
        "tests/unit/run/test_controlled_terminal_only_evaluation.py",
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
        f"EXCLUDED_UNSAFE_PRIMITIVE={unsafe_rel}::{unsafe_symbol}",
        f"AUDITED_FUNCTION_COUNT={len(safety_records)}",
        f"SAFE_FUNCTION_COUNT={sum(1 for r in safety_records if r.get('safe'))}",
        f"UNSAFE_OR_UNRESOLVED_FUNCTION_COUNT={sum(1 for r in safety_records if not r.get('safe'))}",
        "SAFE_PAIR_COVERAGE="
        + json.dumps(safe_pair_coverage, sort_keys=True, separators=(",", ":")),
        "MISSING_SAFE_PAIRS="
        + json.dumps(missing_safe_pairs, separators=(",", ":")),
        f"ALTERNATE_SAFE_CHAIN_COMPLETE={'true' if alternate_safe_chain_complete else 'false'}",
        f"SELECTED_SAFE_PRIMITIVE_COUNT={len(selected_safe_primitives)}",
        "SELECTED_SAFE_PRIMITIVES="
        + json.dumps(
            [
                {
                    "path": r["path"],
                    "sha256": r.get("sha256"),
                    "symbol": r["symbol"],
                }
                for r in selected_safe_primitives
            ],
            sort_keys=True,
            separators=(",", ":"),
        ),
        f"SELECTED_SAFE_ESMFOLD_PRIMITIVE_COUNT={len(selected_safe_esmfold_primitives)}",
        f"SELECTED_SAFE_PRIMITIVE_TEST_COUNT={len(test_records)}",
        "SELECTED_SAFE_PRIMITIVES_WITHOUT_TEST="
        + json.dumps(selected_without_test, separators=(",", ":")),
        f"R20_ESMFOLD_EXACT_INTEGRATED_LIFECYCLE_READY={'true' if r20.get('esmfold_exact_integrated_lifecycle_ready') is True else 'false'}",
        f"R20_ESMFOLD_RESIDENT_CAPABILITY_EXISTS_BUT_NOT_INTEGRATED={'true' if r20.get('esmfold_resident_capability_exists_but_not_integrated') is True else 'false'}",
        "ESMFOLD_LIFECYCLE_STILL_BLOCKING=true",
        f"BASE_ORCHESTRATOR_SAFE_CHAIN_READY={'true' if alternate_safe_chain_complete else 'false'}",
        "SOURCE_CHANGE_READY=false",
        "CORE_SOURCE_MODIFICATION_REQUIRED=false",
        "PROPOSED_NEW_ENTRYPOINT=scripts/run/run_controlled_terminal_only_evaluation.py",
        "PROPOSED_TEST=tests/unit/run/test_controlled_terminal_only_evaluation.py",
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
  echo "===== R8C13_R21 FAILURE ====="
  tail -260 "$LOG"
  fail "$rc" "ALTERNATE_SAFE_TERMINAL_PRIMITIVE_CHAIN_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|EXCLUDED_UNSAFE_PRIMITIVE|AUDITED_FUNCTION_COUNT|SAFE_FUNCTION_COUNT|UNSAFE_OR_UNRESOLVED_FUNCTION_COUNT|SAFE_PAIR_COVERAGE|MISSING_SAFE_PAIRS|ALTERNATE_SAFE_CHAIN_COMPLETE|SELECTED_SAFE_PRIMITIVE_COUNT|SELECTED_SAFE_PRIMITIVES|SELECTED_SAFE_ESMFOLD_PRIMITIVE_COUNT|SELECTED_SAFE_PRIMITIVE_TEST_COUNT|SELECTED_SAFE_PRIMITIVES_WITHOUT_TEST|R20_ESMFOLD_EXACT_INTEGRATED_LIFECYCLE_READY|R20_ESMFOLD_RESIDENT_CAPABILITY_EXISTS_BUT_NOT_INTEGRATED|ESMFOLD_LIFECYCLE_STILL_BLOCKING|BASE_ORCHESTRATOR_SAFE_CHAIN_READY|SOURCE_CHANGE_READY|CORE_SOURCE_MODIFICATION_REQUIRED|PROPOSED_NEW_ENTRYPOINT|PROPOSED_TEST|EXECUTION_STARTED|SOURCE_MODIFIED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|CACHE_MODIFIED|GPU_USED|MCTS_USED|TERMINAL_EVALUATION_STARTED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
