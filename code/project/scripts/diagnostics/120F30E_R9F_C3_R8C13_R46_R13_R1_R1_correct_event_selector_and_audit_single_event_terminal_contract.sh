#!/usr/bin/env bash
set -euo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R46_R13_R1_R1"
STAMP="$(date +%Y%m%d_%H%M%S)"
OUT="$PROJECT/outputs/diagnostics/${STAGE}_correct_event_selector_and_single_terminal_contract_${STAMP}"
REPORT="$OUT/r46_r13_r1_r1.json"
DETAILS="$OUT/r46_r13_r1_r1.txt"

mkdir -p "$OUT"

fail() {
    local rc="$1"
    shift
    echo "ERROR=$*"
    exit "$rc"
}

LATEST_R13_R1="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R13_R1_persistent_receipt_and_single_event_contract_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"
LATEST_R9="$(
  find "$PROJECT/outputs/diagnostics" -maxdepth 2 -type f \
    -path '*/120F30E_R9F_C3_R8C13_R46_R9_R3_R2_resume_anchor_with_on_demand_replay_*/summary.txt' \
    -printf '%T@ %p\n' 2>/dev/null \
  | sort -nr | head -1 | cut -d' ' -f2-
)"

[ -s "$LATEST_R13_R1" ] || fail 2 "R46_R13_R1_SUMMARY_NOT_FOUND"
[ -s "$LATEST_R9" ] || fail 2 "R46_R9_SUMMARY_NOT_FOUND"

grep -q '^STAGE_120F30E_R9F_C3_R8C13_R46_R13_R1_STATUS=PASS$' "$LATEST_R13_R1" \
  || fail 2 "R46_R13_R1_NOT_PASS"

TERMINAL="$(
  grep '^TERMINAL_EVALUATION_ARTIFACT=' "$LATEST_R9" | tail -1 | cut -d= -f2-
)"
[ -s "$TERMINAL" ] || fail 2 "TERMINAL_ARTIFACT_NOT_FOUND"

COMMIT_SCRIPT="$PROJECT/scripts/data/commit_interleaved_native_terminal_backups.py"
TERMINAL_CACHE_SCRIPT="$PROJECT/scripts/data/cache_mcts_portfolio_terminal_evaluations.py"
TERMINAL_SCHEMA="$PROJECT/src/foldbindrl/schema/terminal_evaluation.py"
INTERLEAVED_COMMIT="$PROJECT/src/foldbindrl/mcts/interleaved_native_backup_commit.py"

for f in "$COMMIT_SCRIPT" "$TERMINAL_CACHE_SCRIPT" "$TERMINAL_SCHEMA" "$INTERLEAVED_COMMIT"; do
  [ -s "$f" ] || fail 2 "REQUIRED_SOURCE_NOT_FOUND:$f"
done

PYTHONPATH="$PROJECT/src:$PROJECT" \
"$PYTHON" - \
  "$PROJECT" \
  "$TERMINAL" \
  "$COMMIT_SCRIPT" \
  "$TERMINAL_CACHE_SCRIPT" \
  "$TERMINAL_SCHEMA" \
  "$INTERLEAVED_COMMIT" \
  >"$REPORT" <<'PY'
from __future__ import annotations

import ast
import hashlib
import json
import pathlib
import re
import statistics
import sys
from typing import Any

P = pathlib.Path(sys.argv[1]).resolve()
TERMINAL_PATH = pathlib.Path(sys.argv[2]).resolve()
COMMIT_SCRIPT = pathlib.Path(sys.argv[3]).resolve()
CACHE_SCRIPT = pathlib.Path(sys.argv[4]).resolve()
SCHEMA = pathlib.Path(sys.argv[5]).resolve()
INTERLEAVED = pathlib.Path(sys.argv[6]).resolve()

sys.path.insert(0, str(P/"src"))
sys.path.insert(0, str(P))

from foldbindrl.context.generalized_multi_scaffold import load_content_addressed

def read(path: pathlib.Path) -> str:
    return path.read_text(encoding="utf-8", errors="ignore")

def sha_obj(obj: Any) -> str:
    return hashlib.sha256(
        json.dumps(obj, sort_keys=True, separators=(",", ":")).encode("utf-8")
    ).hexdigest()

def load_dynamic(path: pathlib.Path):
    raw = json.loads(path.read_text(encoding="utf-8"))
    return load_content_addressed(path, raw["contract"])

T, terminal = load_dynamic(TERMINAL_PATH)
commit_text = read(COMMIT_SCRIPT)
cache_text = read(CACHE_SCRIPT)
schema_text = read(SCHEMA)
inter_text = read(INTERLEAVED)

# Exact CLI audit: only explicit event identity selectors count.
commit_tree = ast.parse(commit_text)
cli = []
for node in ast.walk(commit_tree):
    if not isinstance(node, ast.Call):
        continue
    try:
        fn = ast.unparse(node.func)
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        continue
    if not fn.endswith("add_argument"):
        continue
    opts = []
    for arg in node.args:
        try:
            v = ast.literal_eval(arg)
        except Exception:
            continue
        if isinstance(v, str) and v.startswith("--"):
            opts.append(v)
    if opts:
        cli.append({"line": node.lineno, "options": opts, "source": src})

all_options = sorted({o for r in cli for o in r["options"]})

EXACT_EVENT_SELECTOR_NAMES = {
    "--event-id",
    "--event-ids",
    "--candidate-id",
    "--candidate-ids",
    "--root-id",
    "--root-ids",
    "--decision-fingerprint",
    "--decision-fingerprints",
    "--simulation-id",
    "--simulation-ids",
    "--terminal-label-id",
    "--terminal-label-ids",
    "--backup-id",
    "--backup-ids",
}
explicit_selectors = sorted(
    o for o in all_options
    if o in EXACT_EVENT_SELECTOR_NAMES
)

false_positive_options = sorted(
    o for o in all_options
    if "candidate" in o.lower() and o not in EXACT_EVENT_SELECTOR_NAMES
)

supports_explicit_event_subset_cli = bool(explicit_selectors)

# Prove whether main filters terminal decisions before commit_terminal_evaluations.
main_node = next(
    (
        n for n in commit_tree.body
        if isinstance(n, ast.FunctionDef) and n.name == "main"
    ),
    None,
)
if main_node is None:
    raise RuntimeError("commit main missing")
main_source = ast.get_source_segment(commit_text, main_node) or ast.unparse(main_node)

commit_call_sources = []
terminal_filter_surfaces = []
for node in ast.walk(main_node):
    try:
        src = ast.get_source_segment(commit_text, node) or ast.unparse(node)
    except Exception:
        src = ""
    low = src.lower()

    if isinstance(node, ast.Call):
        try:
            fn = ast.unparse(node.func)
        except Exception:
            fn = ""
        if fn.endswith("commit_terminal_evaluations"):
            commit_call_sources.append({
                "line": node.lineno,
                "source": src,
            })

    if isinstance(node, (ast.ListComp, ast.DictComp, ast.SetComp, ast.GeneratorExp, ast.If, ast.Assign)):
        if (
            "terminal" in low
            and "decision" in low
            and any(tok in low for tok in (
                "candidate_id",
                "event_id",
                "root_id",
                "decision_fingerprint",
                "simulation_id",
            ))
        ):
            terminal_filter_surfaces.append({
                "line": getattr(node, "lineno", None),
                "source": src[:5000],
            })

entrypoint_consumes_terminal_as_given = (
    bool(commit_call_sources)
    and not terminal_filter_surfaces
    and any(
        re.search(
            r"commit_terminal_evaluations\s*\(\s*trees\s*,\s*terminal\b",
            row["source"],
            flags=re.S,
        )
        for row in commit_call_sources
    )
)

# Current terminal inventory and selected smoke event.
decisions = terminal.get("decisions")
if not isinstance(decisions, list) or not decisions:
    raise RuntimeError("terminal decisions missing")

passes = [
    d for d in decisions
    if d.get("terminal_status") == "PASS_REWARD_READY"
]
selected = max(
    passes,
    key=lambda d: (float(d["terminal_reward"]), str(d["candidate_id"])),
)
selected_cid = str(selected["candidate_id"])

# Inspect builder/cache script for document fields that are derived from decisions.
cache_tree = ast.parse(cache_text)
document_assignments = []
for node in ast.walk(cache_tree):
    if isinstance(node, ast.Assign):
        try:
            src = ast.get_source_segment(cache_text, node) or ast.unparse(node)
        except Exception:
            src = ""
        if "document" in src and "{" in src:
            document_assignments.append({
                "line": node.lineno,
                "source": src[:16000],
            })

# Collect top-level fields whose current values are clearly aggregate/decision dependent.
aggregate_field_names = sorted(
    key for key in terminal.keys()
    if any(tok in key.lower() for tok in (
        "candidate_count",
        "status_counts",
        "rewarded_candidate_count",
        "backup_ready_count",
        "negative_terminal_candidate_count",
        "terminal_reward_minimum",
        "terminal_reward_median",
        "terminal_reward_maximum",
        "backup_value_minimum",
        "backup_value_median",
        "backup_value_maximum",
        "mcts_backup_count",
        "native_terminal_tree_backup_count",
        "rl_replay_record_count",
    ))
)

# Build an in-memory single-event view candidate conservatively.
single = json.loads(json.dumps(terminal))
single["decisions"] = [json.loads(json.dumps(selected))]

# Recompute common aggregates only if present in source document.
if "candidate_count" in single:
    single["candidate_count"] = 1
if "terminal_status_counts" in single:
    single["terminal_status_counts"] = {
        str(selected["terminal_status"]): 1
    }
if "rewarded_candidate_count" in single:
    single["rewarded_candidate_count"] = int(
        selected["terminal_status"] == "PASS_REWARD_READY"
    )
if "backup_ready_count" in single:
    single["backup_ready_count"] = 1
if "negative_terminal_candidate_count" in single:
    single["negative_terminal_candidate_count"] = int(
        float(selected["backup_value"]) < 0.0
    )

if "terminal_reward_minimum" in single:
    single["terminal_reward_minimum"] = float(selected["terminal_reward"])
if "terminal_reward_median" in single:
    single["terminal_reward_median"] = float(selected["terminal_reward"])
if "terminal_reward_maximum" in single:
    single["terminal_reward_maximum"] = float(selected["terminal_reward"])

if "backup_value_minimum" in single:
    single["backup_value_minimum"] = float(selected["backup_value"])
if "backup_value_median" in single:
    single["backup_value_median"] = float(selected["backup_value"])
if "backup_value_maximum" in single:
    single["backup_value_maximum"] = float(selected["backup_value"])

# Pending fields remain pending; no backup/replay side effects are introduced.
for key in (
    "mcts_backup_count",
    "native_terminal_tree_backup_count",
    "rl_replay_record_count",
):
    if key in single:
        single[key] = 0

# Preserve immutable metric mapping and provenance fields untouched.
single_view_sha = sha_obj(single)

# Inspect schema source for explicit validation requirements.
schema_tree = ast.parse(schema_text)
schema_functions = []
for node in schema_tree.body:
    if isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
        src = ast.get_source_segment(schema_text, node) or ast.unparse(node)
        low = src.lower()
        if any(tok in low for tok in (
            "terminal_evaluation",
            "candidate_count",
            "backup_ready_count",
            "terminal_status_counts",
            "decisions",
        )):
            schema_functions.append({
                "name": node.name,
                "line": node.lineno,
                "source": src[:18000],
            })

# Find exact contract constant and any content-addressed write helper in cache script.
contract_literals = []
for node in ast.walk(cache_tree):
    if isinstance(node, ast.Constant) and isinstance(node.value, str):
        if "terminal-evaluation" in node.value:
            contract_literals.append(node.value)

# A single-event view is structurally preflightable if:
# - no CLI selector exists,
# - entrypoint consumes terminal as supplied,
# - selected decision exists,
# - required aggregate fields can be deterministically recomputed,
# - contract remains identical.
single_event_view_structurally_ready = (
    not supports_explicit_event_subset_cli
    and entrypoint_consumes_terminal_as_given
    and len(single["decisions"]) == 1
    and single.get("contract") == terminal.get("contract")
    and single.get("candidate_count", 1) == 1
    and single.get("backup_ready_count", 1) == 1
)

result = {
    "contract":
        "r46-r13-r1-r1-correct-event-selector-and-single-terminal-contract-audit-v1",
    "audit_mode": "READ_ONLY",
    "terminal_artifact": str(T),
    "terminal_sha256": T.stem,
    "terminal_contract": terminal.get("contract"),
    "terminal_decision_count": len(decisions),
    "selected_candidate_id": selected_cid,
    "selected_root_id": selected.get("root_id"),
    "selected_terminal_status": selected.get("terminal_status"),
    "selected_terminal_reward": selected.get("terminal_reward"),
    "selected_backup_value": selected.get("backup_value"),
    "all_cli_options": all_options,
    "explicit_event_selector_options": explicit_selectors,
    "false_positive_candidate_options": false_positive_options,
    "supports_explicit_event_subset_cli_corrected":
        supports_explicit_event_subset_cli,
    "entrypoint_consumes_terminal_as_given":
        entrypoint_consumes_terminal_as_given,
    "terminal_filter_surfaces": terminal_filter_surfaces,
    "commit_call_surfaces": commit_call_sources,
    "aggregate_field_names": aggregate_field_names,
    "cache_document_assignments": document_assignments,
    "schema_functions": schema_functions,
    "contract_literals": sorted(set(contract_literals)),
    "single_event_view_preview": single,
    "single_event_view_sha256": single_view_sha,
    "single_event_view_structurally_ready":
        single_event_view_structurally_ready,
    "single_event_view_written": False,
    "persistent_write_executed": False,
    "source_modified": False,
    "cache_modified": False,
    "tree_modified": False,
    "ledger_modified": False,
    "native_backup_executed": False,
}
print(json.dumps(result, indent=2, sort_keys=True))
PY

"$PYTHON" - "$REPORT" >"$DETAILS" <<'PY'
import json, sys

d = json.load(open(sys.argv[1]))

print(
    "SUPPORTS_EXPLICIT_EVENT_SUBSET_CLI_CORRECTED="
    + str(bool(d["supports_explicit_event_subset_cli_corrected"])).lower()
)
print(
    "ENTRYPOINT_CONSUMES_TERMINAL_AS_GIVEN="
    + str(bool(d["entrypoint_consumes_terminal_as_given"])).lower()
)
print(
    "SINGLE_EVENT_VIEW_STRUCTURALLY_READY="
    + str(bool(d["single_event_view_structurally_ready"])).lower()
)
print(
    "TERMINAL_DECISION_COUNT="
    + str(d["terminal_decision_count"])
)
print(
    "SELECTED_CANDIDATE_ID="
    + str(d["selected_candidate_id"])
)
print(
    "SELECTED_BACKUP_VALUE="
    + str(d["selected_backup_value"])
)
print(
    "SINGLE_EVENT_VIEW_SHA256="
    + str(d["single_event_view_sha256"])
)
print(
    "EXPLICIT_EVENT_SELECTOR_OPTIONS="
    + ",".join(d["explicit_event_selector_options"])
)
print(
    "FALSE_POSITIVE_CANDIDATE_OPTIONS="
    + ",".join(d["false_positive_candidate_options"])
)
print(
    "AGGREGATE_FIELDS="
    + ",".join(d["aggregate_field_names"])
)

for row in d["commit_call_surfaces"]:
    print(
        "COMMIT_CALL "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["terminal_filter_surfaces"]:
    print(
        "TERMINAL_FILTER_SURFACE "
        f"line={row['line']} "
        f"source={row['source'].replace(chr(10),' ')}"
    )

for row in d["schema_functions"][:20]:
    print(
        "SCHEMA_FUNCTION "
        f"line={row['line']} "
        f"name={row['name']}"
    )
    for line in row["source"].splitlines():
        low = line.lower()
        if any(tok in low for tok in (
            "candidate_count",
            "terminal_status_counts",
            "backup_ready_count",
            "rewarded_candidate_count",
            "decisions",
            "raise ",
        )):
            print(
                "SCHEMA_FUNCTION_SOURCE "
                f"name={row['name']} "
                f"text={line.strip()}"
            )
PY

SELECTOR="$(
  grep '^SUPPORTS_EXPLICIT_EVENT_SUBSET_CLI_CORRECTED=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
CONSUMES="$(
  grep '^ENTRYPOINT_CONSUMES_TERMINAL_AS_GIVEN=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"
VIEW_READY="$(
  grep '^SINGLE_EVENT_VIEW_STRUCTURALLY_READY=' "$DETAILS" \
  | tail -1 | cut -d= -f2-
)"

{
  echo "CLASSIFICATION=R46_R13_R1_R1_EVENT_SELECTOR_FALSE_POSITIVE_CORRECTED_AND_SINGLE_EVENT_TERMINAL_CONTRACT_AUDITED_READ_ONLY"
  echo "AUDIT_MODE=READ_ONLY"
  echo "SOURCE_MODIFIED=false"
  echo "CACHE_MODIFIED=false"
  echo "TREE_MODIFIED=false"
  echo "LEDGER_MODIFIED=false"
  echo "NATIVE_BACKUP_EXECUTED=false"
  echo "PERSISTENT_WRITE_EXECUTED=false"
  echo "SAME_TREE_CONTINUATION_STARTED=false"
  echo "REPLAY_MODIFIED=false"
  echo "TRAINING_STARTED=false"

  grep -E \
'^(SUPPORTS_EXPLICIT_EVENT_SUBSET_CLI_CORRECTED|ENTRYPOINT_CONSUMES_TERMINAL_AS_GIVEN|SINGLE_EVENT_VIEW_STRUCTURALLY_READY|TERMINAL_DECISION_COUNT|SELECTED_CANDIDATE_ID|SELECTED_BACKUP_VALUE|SINGLE_EVENT_VIEW_SHA256|EXPLICIT_EVENT_SELECTOR_OPTIONS|FALSE_POSITIVE_CANDIDATE_OPTIONS|AGGREGATE_FIELDS|COMMIT_CALL|TERMINAL_FILTER_SURFACE|SCHEMA_FUNCTION|SCHEMA_FUNCTION_SOURCE)' \
    "$DETAILS" || true

  if [ "$SELECTOR" = "false" ] \
     && [ "$CONSUMES" = "true" ] \
     && [ "$VIEW_READY" = "true" ]; then
    echo "R46_R13_R2_SINGLE_EVENT_TERMINAL_VIEW_INPUT_READY=true"
    echo "NEXT=R46_R13_R2_MATERIALIZE_CONTENT_ADDRESSED_SINGLE_EVENT_TERMINAL_VIEW_AND_RUN_EXISTING_PERSISTENT_ENTRYPOINT_WITHOUT_WRITE_EXPECTED_EVENT_COUNT_1"
  else
    echo "R46_R13_R2_SINGLE_EVENT_TERMINAL_VIEW_INPUT_READY=false"
    echo "NEXT=R46_R13_R1_R2_CLOSE_REMAINING_SINGLE_EVENT_TERMINAL_CONTRACT_GAP"
  fi

  echo "STAGE_120F30E_R9F_C3_R8C13_R46_R13_R1_R1_STATUS=PASS"
  echo "REPORT=$REPORT"
  echo "DETAILS=$DETAILS"
  echo "REPORT_DIR=$OUT"
} | tee "$OUT/summary.txt"
