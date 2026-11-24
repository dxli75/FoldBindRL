#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R10"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_exactly_once_native_backup_precheck_${STAMP}"
REPORT="$OUT/exactly_once_native_backup_precheck.json"
SOURCE_REPORT="$OUT/backup_source_surface.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

[ -d "$PROJECT" ] || fail 2 "PROJECT_NOT_FOUND"
[ -x "$PYTHON" ] || fail 2 "PYTHON_NOT_EXECUTABLE"

###############################################################################
# Resolve latest successful R46_R9_R3_R2 terminal artifact.
###############################################################################

LATEST_R9_SUMMARY="$(
    find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
      -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
      -printf '%T@ %p\n' 2>/dev/null \
    | sort -nr \
    | head -1 \
    | cut -d' ' -f2-
)"

[ -n "${LATEST_R9_SUMMARY:-}" ] && [ -s "$LATEST_R9_SUMMARY" ] \
    || fail 3 "R46_R9_R3_R2_PASS_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R9_R3_R2_STATUS=PASS$' \
    "$LATEST_R9_SUMMARY" \
    || fail 3 "R46_R9_R3_R2_NOT_PASS"

grep -q '^R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_INPUT_READY=true$' \
    "$LATEST_R9_SUMMARY" \
    || fail 3 "R46_R10_INPUT_NOT_READY"

TERMINAL_ARTIFACT="$(
    grep -E '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9_SUMMARY" \
    | tail -1 \
    | cut -d= -f2-
)"

[ -s "$TERMINAL_ARTIFACT" ] || fail 3 "TERMINAL_ARTIFACT_MISSING"

###############################################################################
# Read-only exact audit.
###############################################################################

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$TERMINAL_ARTIFACT" \
  >"$REPORT" 2>"$OUT/python.stderr.log" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import sys
from collections import Counter, defaultdict
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
TERMINAL_ARG = pathlib.Path(sys.argv[2]).resolve()

sys.path.insert(0, str(P / "src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as fh:
        for block in iter(lambda: fh.read(8 * 1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def raw_json(path: pathlib.Path):
    doc = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(doc, dict):
        raise RuntimeError(f"artifact is not an object: {path}")
    return doc

def load_dynamic(path: pathlib.Path):
    doc = raw_json(path)
    contract = doc.get("contract")
    if not isinstance(contract, str) or not contract:
        raise RuntimeError(f"artifact contract missing: {path}")
    return load_content_addressed(path, contract)

def walk(obj: Any):
    if isinstance(obj, dict):
        yield obj
        for value in obj.values():
            yield from walk(value)
    elif isinstance(obj, list):
        for value in obj:
            yield from walk(value)

def locate_sha(sha: str):
    if len(sha) != 64:
        raise RuntimeError(f"invalid content sha: {sha!r}")
    matches = sorted({
        path.resolve()
        for root in (P / "cache", P / "outputs")
        if root.exists()
        for path in root.rglob(f"{sha}.json")
        if path.is_file()
    })
    if len(matches) == 1:
        return matches[0]
    return None

terminal_path, terminal = load_dynamic(TERMINAL_ARG)

if terminal.get("exactly_once_backup_status") != "PENDING_LEDGER_COMMIT":
    raise RuntimeError("terminal artifact is not pending exactly-once ledger commit")
if int(terminal.get("native_terminal_tree_backup_count", -1)) != 0:
    raise RuntimeError("terminal artifact already contains native tree backup state")
if int(terminal.get("rl_replay_record_count", -1)) != 0:
    raise RuntimeError("terminal artifact already contains replay state")

decisions = terminal.get("decisions")
if not isinstance(decisions, list) or not decisions:
    raise RuntimeError("terminal decisions missing")

candidate_count = int(terminal.get("candidate_count", -1))
if candidate_count != len(decisions):
    raise RuntimeError("terminal candidate/decision count differs")

# Resolve exact upstream portfolio.
portfolio_sha = str(terminal.get("source_portfolio_sha256", ""))
portfolio_path = locate_sha(portfolio_sha)
if portfolio_path is None:
    raise RuntimeError(f"source portfolio artifact not uniquely resolved: {portfolio_sha}")
portfolio_path, portfolio = load_dynamic(portfolio_path)

# Candidate records from portfolio, preserving only records that contain
# an actual search path and candidate identity.
decision_ids = {str(row.get("candidate_id", "")) for row in decisions}
portfolio_candidates: dict[str, dict[str, Any]] = {}
portfolio_candidate_conflicts = []

for node in walk(portfolio):
    cid = str(node.get("candidate_id", ""))
    if cid not in decision_ids:
        continue
    path_nodes = node.get("search_path_node_ids")
    if not isinstance(path_nodes, list) or not path_nodes:
        continue
    if not node.get("root_id") or not node.get("task_id"):
        continue

    incumbent = portfolio_candidates.get(cid)
    if incumbent is None:
        portfolio_candidates[cid] = node
        continue

    keys = (
        "root_id",
        "task_id",
        "context_id",
        "sequence",
        "path_fingerprint",
        "search_path_node_ids",
    )
    if any(incumbent.get(k) != node.get(k) for k in keys):
        portfolio_candidate_conflicts.append(cid)

payload_rows = []
payload_errors = []
backup_identity_fingerprints = []

required_payload_keys = (
    "candidate_id",
    "root_id",
    "task_id",
    "terminal_node_id",
    "search_path_node_ids",
    "path_fingerprint",
    "target_value",
    "source_terminal_decision_fingerprint",
)

for decision in decisions:
    cid = str(decision.get("candidate_id", ""))
    payload = decision.get("pending_backup_payload")
    errors = []

    if not isinstance(payload, dict):
        errors.append("pending_backup_payload_missing")
        payload = {}

    missing = [key for key in required_payload_keys if key not in payload]
    if missing:
        errors.append("missing_keys:" + ",".join(missing))

    path_nodes = decision.get("search_path_node_ids")
    if not isinstance(path_nodes, list) or not path_nodes:
        errors.append("decision_search_path_missing")
        path_nodes = []

    if decision.get("backup_ready") is not True:
        errors.append("decision_backup_ready_false")
    if decision.get("backup_applied") is not False:
        errors.append("decision_backup_applied_not_false")
    if int(decision.get("native_terminal_tree_backup_count", -1)) != 0:
        errors.append("decision_native_backup_count_nonzero")
    if int(decision.get("rl_replay_record_count", -1)) != 0:
        errors.append("decision_replay_count_nonzero")

    if payload.get("candidate_id") != decision.get("candidate_id"):
        errors.append("candidate_id_differs")
    if payload.get("root_id") != decision.get("root_id"):
        errors.append("root_id_differs")
    if payload.get("task_id") != decision.get("task_id"):
        errors.append("task_id_differs")
    if payload.get("search_path_node_ids") != path_nodes:
        errors.append("search_path_node_ids_differs")
    if path_nodes and payload.get("terminal_node_id") != path_nodes[-1]:
        errors.append("terminal_node_id_differs")
    if payload.get("path_fingerprint") != decision.get("path_fingerprint"):
        errors.append("path_fingerprint_differs")
    if payload.get("source_terminal_decision_fingerprint") != decision.get(
        "decision_fingerprint"
    ):
        errors.append("decision_fingerprint_differs")

    try:
        if float(payload.get("target_value")) != float(decision.get("backup_value")):
            errors.append("target_value_differs")
    except Exception:
        errors.append("target_value_invalid")

    candidate = portfolio_candidates.get(cid)
    portfolio_match = candidate is not None
    if candidate is None:
        errors.append("portfolio_candidate_path_not_found")
    else:
        comparisons = (
            ("root_id", decision.get("root_id")),
            ("task_id", decision.get("task_id")),
            ("path_fingerprint", decision.get("path_fingerprint")),
            ("search_path_node_ids", path_nodes),
        )
        for key, expected in comparisons:
            if candidate.get(key) != expected:
                errors.append(f"portfolio_{key}_differs")
                portfolio_match = False

        if candidate.get("sequence") is not None and decision.get("sequence") is not None:
            if candidate.get("sequence") != decision.get("sequence"):
                errors.append("portfolio_sequence_differs")
                portfolio_match = False

    canonical_identity = {
        "candidate_id": payload.get("candidate_id"),
        "root_id": payload.get("root_id"),
        "task_id": payload.get("task_id"),
        "terminal_node_id": payload.get("terminal_node_id"),
        "path_fingerprint": payload.get("path_fingerprint"),
        "source_terminal_decision_fingerprint":
            payload.get("source_terminal_decision_fingerprint"),
    }
    identity_blob = json.dumps(
        canonical_identity,
        sort_keys=True,
        separators=(",", ":"),
    ).encode("utf-8")
    identity_fp = hashlib.sha256(identity_blob).hexdigest()
    backup_identity_fingerprints.append(identity_fp)

    payload_rows.append({
        "candidate_id": cid,
        "root_id": payload.get("root_id"),
        "task_id": payload.get("task_id"),
        "terminal_node_id": payload.get("terminal_node_id"),
        "path_length": len(path_nodes),
        "path_fingerprint": payload.get("path_fingerprint"),
        "decision_fingerprint": decision.get("decision_fingerprint"),
        "target_value": payload.get("target_value"),
        "terminal_status": decision.get("terminal_status"),
        "portfolio_path_match": portfolio_match,
        "backup_identity_fingerprint": identity_fp,
        "errors": errors,
    })
    payload_errors.extend(f"{cid}:{err}" for err in errors)

duplicate_identity_count = sum(
    count - 1 for count in Counter(backup_identity_fingerprints).values()
    if count > 1
)

payload_contract_ready = (
    len(payload_rows) == candidate_count
    and not payload_errors
    and duplicate_identity_count == 0
    and not portfolio_candidate_conflicts
)

###############################################################################
# Discover exact native-backup / ledger source surfaces.
###############################################################################

source_roots = [
    P / "src" / "foldbindrl",
    P / "scripts" / "run",
    P / "scripts" / "data",
]
source_hits = []
definition_hits = []
call_hits = []
ledger_literals = set()
backup_contract_literals = set()

terms = (
    "backup_once",
    "exactly_once",
    "exactly-once",
    "native_terminal_tree_backup",
    "native tree backup",
    "pending_backup_payload",
    "decision_fingerprint",
    "backup_ledger",
    "ledger_commit",
    "PENDING_LEDGER_COMMIT",
)

for root in source_roots:
    if not root.exists():
        continue
    for path in root.rglob("*.py"):
        if not path.is_file():
            continue
        try:
            text = path.read_text(encoding="utf-8", errors="ignore")
        except Exception:
            continue
        lower = text.lower()
        matched = [term for term in terms if term.lower() in lower]
        if not matched:
            continue

        rel = str(path.relative_to(P))
        source_hits.append({
            "path": rel,
            "sha256": sha256_file(path),
            "matched_terms": matched,
        })

        try:
            tree = ast.parse(text)
        except Exception:
            continue

        for node in ast.walk(tree):
            if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
                name_l = node.name.lower()
                if any(token in name_l for token in ("backup", "ledger", "commit")):
                    try:
                        signature = ast.unparse(node.args)
                    except Exception:
                        signature = "<unparse-failed>"
                    definition_hits.append({
                        "path": rel,
                        "lineno": node.lineno,
                        "kind": "function",
                        "name": node.name,
                        "signature": signature,
                    })

            if isinstance(node, ast.ClassDef):
                name_l = node.name.lower()
                if any(token in name_l for token in ("backup", "ledger", "commit")):
                    definition_hits.append({
                        "path": rel,
                        "lineno": node.lineno,
                        "kind": "class",
                        "name": node.name,
                        "signature": None,
                    })

            if isinstance(node, ast.Call):
                try:
                    call_src = ast.unparse(node)
                except Exception:
                    call_src = ""
                call_l = call_src.lower()
                if (
                    "backup_once(" in call_l
                    or ".backup(" in call_l
                    or "ledger" in call_l and "commit" in call_l
                ):
                    call_hits.append({
                        "path": rel,
                        "lineno": getattr(node, "lineno", None),
                        "source": call_src[:2000],
                    })

            if isinstance(node, ast.Constant) and isinstance(node.value, str):
                value = node.value
                low = value.lower()
                if "ledger" in low and ("backup" in low or "commit" in low):
                    ledger_literals.add(value)
                if (
                    value == "PENDING_LEDGER_COMMIT"
                    or "native-terminal" in low
                    or "exactly-once" in low
                ):
                    backup_contract_literals.add(value)

native_backup_defs = [
    row for row in definition_hits
    if "backup" in row["name"].lower()
]
ledger_defs = [
    row for row in definition_hits
    if "ledger" in row["name"].lower() or "commit" in row["name"].lower()
]
backup_once_calls = [
    row for row in call_hits
    if "backup_once(" in row["source"].lower()
]

backup_implementation_discovered = bool(native_backup_defs or backup_once_calls)
ledger_implementation_discovered = bool(ledger_defs or ledger_literals)

###############################################################################
# Read-only search for already-committed identities and source-tree evidence.
#
# Search only text artifacts; never modify or deserialize executable state.
###############################################################################

search_tokens = set()
for row in payload_rows:
    for key in (
        "candidate_id",
        "root_id",
        "terminal_node_id",
        "path_fingerprint",
        "decision_fingerprint",
        "backup_identity_fingerprint",
    ):
        value = row.get(key)
        if isinstance(value, str) and value:
            search_tokens.add(value)

text_roots = [
    P / "cache",
    P / "runs",
    P / "outputs" / "learning_cycles",
]
candidate_files = []
for root in text_roots:
    if not root.exists():
        continue
    for pattern in ("*.json", "*.jsonl"):
        candidate_files.extend(root.rglob(pattern))

# Exclude current terminal artifact and current diagnostics; we are looking
# for pre-existing tree/ledger state, not the evidence that created payloads.
terminal_resolved = terminal_path.resolve()
existing_identity_hits = defaultdict(list)
tree_state_hits = defaultdict(list)

for path in candidate_files:
    try:
        path = path.resolve()
        if path == terminal_resolved:
            continue
        if "outputs/diagnostics" in str(path):
            continue
        size = path.stat().st_size
        if size <= 0 or size > 64 * 1024 * 1024:
            continue
        text = path.read_text(encoding="utf-8", errors="ignore")
    except Exception:
        continue

    rel = str(path.relative_to(P))
    low_rel = rel.lower()
    looks_ledger = (
        "ledger" in low_rel
        or "backup" in low_rel
        or "commit" in low_rel
    )
    looks_tree = (
        "tree" in low_rel
        or "mcts" in low_rel
        or "wave" in low_rel
        or "portfolio" in low_rel
    )

    for token in search_tokens:
        if token not in text:
            continue
        if looks_ledger:
            existing_identity_hits[token].append(rel)
        if looks_tree:
            tree_state_hits[token].append(rel)

# Duplicate commit evidence is only strong if a decision fingerprint or our
# canonical backup identity appears in a ledger/backup/commit-named artifact.
strong_duplicate_hits = {}
for row in payload_rows:
    cid = row["candidate_id"]
    tokens = [
        row["decision_fingerprint"],
        row["backup_identity_fingerprint"],
    ]
    paths = sorted({
        p for token in tokens
        if token
        for p in existing_identity_hits.get(token, [])
    })
    if paths:
        strong_duplicate_hits[cid] = paths

existing_duplicate_commit_count = len(strong_duplicate_hits)

# Same-tree provenance readiness is intentionally conservative: every payload
# terminal node + path fingerprint must be discoverable in at least one
# tree/MCTS/wave/portfolio artifact outside the terminal evaluation itself.
same_tree_candidates_ready = []
for row in payload_rows:
    node_hits = tree_state_hits.get(str(row["terminal_node_id"]), [])
    path_hits = tree_state_hits.get(str(row["path_fingerprint"]), [])
    ready = bool(node_hits) and bool(path_hits)
    same_tree_candidates_ready.append({
        "candidate_id": row["candidate_id"],
        "terminal_node_hit_count": len(node_hits),
        "path_fingerprint_hit_count": len(path_hits),
        "ready": ready,
        "sample_terminal_node_files": sorted(node_hits)[:10],
        "sample_path_files": sorted(path_hits)[:10],
    })

same_tree_serialized_provenance_ready = (
    len(same_tree_candidates_ready) == candidate_count
    and all(row["ready"] for row in same_tree_candidates_ready)
)

# We do NOT claim the in-memory active tree is alive from serialized evidence.
# R46_R10 is a precheck only. A subsequent stage must bind these payloads to
# the exact native core / tree owner and ledger implementation.
commit_boundary_static_ready = (
    payload_contract_ready
    and backup_implementation_discovered
    and existing_duplicate_commit_count == 0
)

safe_to_execute_native_backup_now = False

result = {
    "contract":
        "r46-r10-exactly-once-native-backup-precheck-v1",
    "terminal_artifact": str(terminal_path),
    "terminal_artifact_sha256": terminal_path.stem,
    "terminal_contract": terminal.get("contract"),
    "terminal_candidate_count": candidate_count,
    "terminal_status_counts": terminal.get("terminal_status_counts"),
    "rewarded_candidate_count": terminal.get("rewarded_candidate_count"),
    "backup_ready_count": terminal.get("backup_ready_count"),
    "exactly_once_backup_status": terminal.get("exactly_once_backup_status"),
    "native_terminal_tree_backup_count":
        terminal.get("native_terminal_tree_backup_count"),
    "rl_replay_record_count": terminal.get("rl_replay_record_count"),
    "source_portfolio_artifact": str(portfolio_path),
    "source_portfolio_sha256": portfolio_path.stem,
    "portfolio_candidate_resolution_count": len(portfolio_candidates),
    "portfolio_candidate_conflicts": sorted(set(portfolio_candidate_conflicts)),
    "payload_rows": payload_rows,
    "payload_error_count": len(payload_errors),
    "payload_errors": payload_errors,
    "backup_identity_duplicate_count": duplicate_identity_count,
    "pending_backup_payload_contract_ready": payload_contract_ready,
    "source_surface_file_count": len(source_hits),
    "source_surfaces": source_hits,
    "backup_definitions": native_backup_defs,
    "ledger_definitions": ledger_defs,
    "backup_once_calls": backup_once_calls,
    "ledger_literals": sorted(ledger_literals),
    "backup_contract_literals": sorted(backup_contract_literals),
    "native_backup_implementation_discovered":
        backup_implementation_discovered,
    "ledger_implementation_discovered":
        ledger_implementation_discovered,
    "existing_duplicate_commit_count":
        existing_duplicate_commit_count,
    "existing_duplicate_commit_hits":
        strong_duplicate_hits,
    "same_tree_candidate_provenance": same_tree_candidates_ready,
    "same_tree_serialized_provenance_ready":
        same_tree_serialized_provenance_ready,
    "exactly_once_commit_boundary_static_ready":
        commit_boundary_static_ready,
    "active_in_memory_tree_proven": False,
    "native_backup_executed": False,
    "ledger_modified": False,
    "tree_modified": False,
    "mcts_continuation_started": False,
    "replay_modified": False,
    "training_started": False,
    "safe_to_execute_native_backup_now":
        safe_to_execute_native_backup_now,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

RC=$?

if [ "$RC" -ne 0 ]; then
    {
        echo "CLASSIFICATION=R46_R10_EXACTLY_ONCE_NATIVE_BACKUP_PRECHECK_FAILED"
        echo "AUDIT_MODE=READ_ONLY"
        echo "SOURCE_MODIFIED=false"
        echo "CACHE_MODIFIED=false"
        echo "TREE_MODIFIED=false"
        echo "LEDGER_MODIFIED=false"
        echo "NATIVE_BACKUP_EXECUTED=false"
        echo "MCTS_CONTINUATION_STARTED=false"
        echo "REPLAY_MODIFIED=false"
        echo "TRAINING_STARTED=false"
        echo "AUDIT_RC=$RC"
        echo "PYTHON_STDERR=$OUT/python.stderr.log"
        echo "REPORT=$REPORT"
        echo "STAGE_120F30E_R9F_C3_R8C13_R46_R10_STATUS=FAIL"
        echo "REPORT_DIR=$OUT"
    } | tee "$OUT/summary.txt"
    exit "$RC"
fi

"$PYTHON" - "$REPORT" >"$SOURCE_REPORT" <<'PY'
import json
import sys

d = json.load(open(sys.argv[1]))

print(
    "PENDING_BACKUP_PAYLOAD_CONTRACT_READY="
    + str(bool(d["pending_backup_payload_contract_ready"])).lower()
)
print(
    "PAYLOAD_ERROR_COUNT="
    + str(d["payload_error_count"])
)
print(
    "BACKUP_IDENTITY_DUPLICATE_COUNT="
    + str(d["backup_identity_duplicate_count"])
)
print(
    "NATIVE_BACKUP_IMPLEMENTATION_DISCOVERED="
    + str(bool(d["native_backup_implementation_discovered"])).lower()
)
print(
    "LEDGER_IMPLEMENTATION_DISCOVERED="
    + str(bool(d["ledger_implementation_discovered"])).lower()
)
print(
    "EXISTING_DUPLICATE_COMMIT_COUNT="
    + str(d["existing_duplicate_commit_count"])
)
print(
    "SAME_TREE_SERIALIZED_PROVENANCE_READY="
    + str(bool(d["same_tree_serialized_provenance_ready"])).lower()
)
print(
    "EXACTLY_ONCE_COMMIT_BOUNDARY_STATIC_READY="
    + str(bool(d["exactly_once_commit_boundary_static_ready"])).lower()
)
print(
    "ACTIVE_IN_MEMORY_TREE_PROVEN="
    + str(bool(d["active_in_memory_tree_proven"])).lower()
)
print(
    "SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW="
    + str(bool(d["safe_to_execute_native_backup_now"])).lower()
)

for row in d["payload_rows"]:
    print(
        "PAYLOAD "
        f"candidate_id={row['candidate_id']} "
        f"root_id={row['root_id']} "
        f"task_id={row['task_id']} "
        f"terminal_node_id={row['terminal_node_id']} "
        f"path_length={row['path_length']} "
        f"terminal_status={row['terminal_status']} "
        f"target_value={row['target_value']} "
        f"portfolio_path_match={str(bool(row['portfolio_path_match'])).lower()} "
        f"identity={row['backup_identity_fingerprint']} "
        f"errors={','.join(row['errors'])}"
    )

for row in d["backup_definitions"]:
    print(
        "BACKUP_DEF "
        f"path={row['path']} "
        f"line={row['lineno']} "
        f"kind={row['kind']} "
        f"name={row['name']} "
        f"signature={row.get('signature')}"
    )

for row in d["ledger_definitions"]:
    print(
        "LEDGER_DEF "
        f"path={row['path']} "
        f"line={row['lineno']} "
        f"kind={row['kind']} "
        f"name={row['name']} "
        f"signature={row.get('signature')}"
    )

for row in d["backup_once_calls"]:
    print(
        "BACKUP_ONCE_CALL "
        f"path={row['path']} "
        f"line={row['lineno']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["same_tree_candidate_provenance"]:
    print(
        "TREE_PROVENANCE "
        f"candidate_id={row['candidate_id']} "
        f"terminal_node_hits={row['terminal_node_hit_count']} "
        f"path_hits={row['path_fingerprint_hit_count']} "
        f"ready={str(bool(row['ready'])).lower()}"
    )

for cid, paths in sorted(
    d["existing_duplicate_commit_hits"].items()
):
    for path in paths:
        print(
            f"EXISTING_DUPLICATE_COMMIT candidate_id={cid} path={path}"
        )
PY

PAYLOAD_READY="$(
    grep -E '^PENDING_BACKUP_PAYLOAD_CONTRACT_READY=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
PAYLOAD_ERRORS="$(
    grep -E '^PAYLOAD_ERROR_COUNT=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
IDENTITY_DUPS="$(
    grep -E '^BACKUP_IDENTITY_DUPLICATE_COUNT=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
BACKUP_IMPL="$(
    grep -E '^NATIVE_BACKUP_IMPLEMENTATION_DISCOVERED=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
LEDGER_IMPL="$(
    grep -E '^LEDGER_IMPLEMENTATION_DISCOVERED=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
COMMIT_DUPS="$(
    grep -E '^EXISTING_DUPLICATE_COMMIT_COUNT=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
TREE_READY="$(
    grep -E '^SAME_TREE_SERIALIZED_PROVENANCE_READY=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"
STATIC_READY="$(
    grep -E '^EXACTLY_ONCE_COMMIT_BOUNDARY_STATIC_READY=' "$SOURCE_REPORT" \
    | tail -1 | cut -d= -f2-
)"

{
    echo "CLASSIFICATION=R46_R10_PENDING_BACKUP_PAYLOAD_AND_EXACTLY_ONCE_NATIVE_TREE_COMMIT_BOUNDARY_AUDITED_READ_ONLY"
    echo "AUDIT_MODE=READ_ONLY"
    echo "SOURCE_MODIFIED=false"
    echo "CACHE_MODIFIED=false"
    echo "TREE_MODIFIED=false"
    echo "LEDGER_MODIFIED=false"
    echo "NATIVE_BACKUP_EXECUTED=false"
    echo "MCTS_CONTINUATION_STARTED=false"
    echo "REPLAY_MODIFIED=false"
    echo "TRAINING_STARTED=false"

    echo "TERMINAL_CANDIDATE_COUNT=$(
        "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["terminal_candidate_count"])' "$REPORT"
    )"
    echo "BACKUP_READY_COUNT=$(
        "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["backup_ready_count"])' "$REPORT"
    )"
    echo "EXACTLY_ONCE_BACKUP_STATUS=$(
        "$PYTHON" -c 'import json,sys;print(json.load(open(sys.argv[1]))["exactly_once_backup_status"])' "$REPORT"
    )"

    echo "PENDING_BACKUP_PAYLOAD_CONTRACT_READY=$PAYLOAD_READY"
    echo "PAYLOAD_ERROR_COUNT=${PAYLOAD_ERRORS:-}"
    echo "BACKUP_IDENTITY_DUPLICATE_COUNT=${IDENTITY_DUPS:-}"

    echo "NATIVE_BACKUP_IMPLEMENTATION_DISCOVERED=$BACKUP_IMPL"
    echo "LEDGER_IMPLEMENTATION_DISCOVERED=$LEDGER_IMPL"
    echo "EXISTING_DUPLICATE_COMMIT_COUNT=${COMMIT_DUPS:-}"

    echo "SAME_TREE_SERIALIZED_PROVENANCE_READY=$TREE_READY"
    echo "EXACTLY_ONCE_COMMIT_BOUNDARY_STATIC_READY=$STATIC_READY"

    echo "ACTIVE_IN_MEMORY_TREE_PROVEN=false"
    echo "SAFE_TO_EXECUTE_NATIVE_BACKUP_NOW=false"

    if \
        [ "$PAYLOAD_READY" = "true" ] && \
        [ "${PAYLOAD_ERRORS:-1}" -eq 0 ] 2>/dev/null && \
        [ "${IDENTITY_DUPS:-1}" -eq 0 ] 2>/dev/null && \
        [ "$BACKUP_IMPL" = "true" ] && \
        [ "${COMMIT_DUPS:-1}" -eq 0 ] 2>/dev/null
    then
        echo "R46_R11_NATIVE_BACKUP_BINDING_AUDIT_INPUT_READY=true"
        echo "NEXT=R46_R11_AUDIT_EXACT_NATIVE_BACKUP_OWNER_TREE_OBJECT_AND_LEDGER_API_THEN_BUILD_SINGLE_COMMIT_SMOKE"
    else
        echo "R46_R11_NATIVE_BACKUP_BINDING_AUDIT_INPUT_READY=false"
        echo "NEXT=R46_R10_R1_REVIEW_PAYLOAD_BACKUP_IMPLEMENTATION_OR_DUPLICATE_COMMIT_GAP"
    fi

    echo "AUDIT_RC=$RC"
    echo "STAGE_120F30E_R9F_C3_R8C13_R46_R10_STATUS=PASS"
    echo "REPORT=$REPORT"
    echo "SOURCE_REPORT=$SOURCE_REPORT"
    echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
