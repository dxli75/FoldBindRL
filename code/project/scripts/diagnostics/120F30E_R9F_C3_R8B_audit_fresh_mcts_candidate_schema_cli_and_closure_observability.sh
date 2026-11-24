#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8B
#
# READ-ONLY exact pre-run audit after R8A confirmed:
#   - an explicit --checkpoint interface exists;
#   - scripts/run/run_gpu3_packing_puct_search.py is a search-only entrypoint.
#
# R8A did NOT yet prove three things that must be proven before GPU/provider use:
#   1) the warmup candidate checkpoint schema is accepted by the search runtime;
#   2) the exact CLI/root/output contract needed for a fresh closure canary;
#   3) the search output exposes enough proposal/provider/child evidence to
#      judge root1 2:Q PASS vs 6:R GEOMETRY and the other contrast roots.
#
# This stage resolves those exact contracts without GPU/provider/MCTS.
#
# It:
#   - pins the search runner to the SHA recorded by R8A;
#   - parses argparse definitions and prints `--help` with CUDA hidden;
#   - traces args.checkpoint call sites and local runtime loader contracts;
#   - inspects the candidate payload on CPU (no model inference);
#   - searches prior scripts/reports for successful exact runner invocations;
#   - audits output/report fields for proposal/provider/expansion observability.
#
# No source/runner/checkpoint/cache/registry/replay/ledger/Wave2 writes.
# Only /tmp/a_x report/details/log are written.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

RUNNER="$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"

R7_REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
R8_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8_validated_candidate_and_fresh_mcts_closure_contract.json"
R8A_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8A_exact_fresh_mcts_candidate_binding_and_search_only_entrypoint.json"

ACTIVE_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE_GEN3="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_GEN3_SHA.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R8B_fresh_mcts_candidate_schema_cli_and_closure_observability.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8B_fresh_mcts_candidate_schema_cli_and_closure_observability.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8B_fresh_mcts_candidate_schema_cli_and_closure_observability.log"
HELP="$LOG_ROOT/120F30E_R9F_C3_R8B_run_gpu3_packing_puct_search.help.txt"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS" "$HELP"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R8B_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
[ -f "$RUNNER" ] || fail 120 "SEARCH_RUNNER_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

# --help must terminate before runtime work. CUDA is deliberately hidden.
rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" "$RUNNER" --help >"$HELP" 2>>"$LOG" || rc=$?
if [ "$rc" -ne 0 ]; then
  fail 120 "SEARCH_RUNNER_HELP_FAILED"
fi

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$RUNNER" "$CANDIDATE" "$CANDIDATE_SHA" \
"$R7_REPORT" "$R8_REPORT" "$R8A_REPORT" "$HELP" \
"$ACTIVE_GEN3" "$ACTIVE_GEN3_SHA" "$REGISTRY" "$EXPECTED_REGISTRY_SHA" \
"$LEDGER" "$LEDGER_SHA" "$WAVE2" "$WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import importlib.util
import json
import re
import sys
from pathlib import Path
from typing import Any

import torch

project=Path(sys.argv[1]).resolve()
runner_path=Path(sys.argv[2]).resolve()
candidate_path=Path(sys.argv[3]).resolve()
candidate_sha=sys.argv[4]
r7_path=Path(sys.argv[5]).resolve()
r8_path=Path(sys.argv[6]).resolve()
r8a_path=Path(sys.argv[7]).resolve()
help_path=Path(sys.argv[8]).resolve()
active_path=Path(sys.argv[9]).resolve()
active_sha=sys.argv[10]
registry_path=Path(sys.argv[11]).resolve()
registry_sha=sys.argv[12]
ledger_path=Path(sys.argv[13]).resolve()
ledger_sha=sys.argv[14]
wave2_path=Path(sys.argv[15]).resolve()
wave2_sha=sys.argv[16]
report_path=Path(sys.argv[17]).resolve()
details_path=Path(sys.argv[18]).resolve()

def sha(path:Path)->str:
    h=hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda:f.read(1<<20),b""):
            h.update(chunk)
    return h.hexdigest()

def verify(label:str,path:Path,expected:str)->None:
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")
    got=sha(path)
    if got!=expected:
        raise SystemExit(f"{label}_SHA_DIFFERS:{got}:expected={expected}")

verify("CANDIDATE",candidate_path,candidate_sha)
verify("ACTIVE_GEN3",active_path,active_sha)
verify("REGISTRY",registry_path,registry_sha)
verify("LEDGER",ledger_path,ledger_sha)
verify("WAVE2",wave2_path,wave2_sha)

for label,path in (
    ("R7_REPORT",r7_path),
    ("R8_REPORT",r8_path),
    ("R8A_REPORT",r8a_path),
    ("HELP",help_path),
):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r7=json.loads(r7_path.read_text(encoding="utf-8"))
r8=json.loads(r8_path.read_text(encoding="utf-8"))
r8a=json.loads(r8a_path.read_text(encoding="utf-8"))

if r7.get("status")!="PASS":
    raise SystemExit("R7_NOT_PASS")
if r8.get("status")!="PASS":
    raise SystemExit("R8_NOT_PASS")
if r8a.get("status")!="PASS":
    raise SystemExit("R8A_NOT_PASS")
if r8a.get("classification") != (
    "EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_AND_SEARCH_ONLY_ENTRYPOINT_CONFIRMED"
):
    raise SystemExit("R8A_CLASSIFICATION_DIFFERS")

# Pin exact runner SHA from R8A analyzed_files authority.
runner_rows=[
    row for row in r8a.get("analyzed_files",[])
    if row.get("path")=="scripts/run/run_gpu3_packing_puct_search.py"
]
if len(runner_rows)!=1:
    raise SystemExit(f"R8A_RUNNER_RECORD_COUNT_DIFFERS:{len(runner_rows)}")
expected_runner_sha=runner_rows[0].get("sha256")
if not isinstance(expected_runner_sha,str) or len(expected_runner_sha)!=64:
    raise SystemExit("R8A_RUNNER_SHA_MISSING")
verify("SEARCH_RUNNER",runner_path,expected_runner_sha)

# ---------------------------------------------------------------------------
# Candidate payload schema.
# ---------------------------------------------------------------------------
candidate=torch.load(candidate_path,map_location="cpu",weights_only=False)
active=torch.load(active_path,map_location="cpu",weights_only=False)

candidate_schema={
    "top_level_keys":sorted(candidate.keys()) if isinstance(candidate,dict) else None,
    "contract":candidate.get("contract") if isinstance(candidate,dict) else None,
    "has_model_state_dict":isinstance(candidate,dict) and isinstance(candidate.get("model_state_dict"),dict),
    "has_metadata":isinstance(candidate,dict) and isinstance(candidate.get("metadata"),dict),
    "parent_checkpoint_sha256":candidate.get("parent_checkpoint_sha256") if isinstance(candidate,dict) else None,
}
active_schema={
    "top_level_keys":sorted(active.keys()) if isinstance(active,dict) else None,
    "contract":active.get("contract") if isinstance(active,dict) else None,
    "metadata_contract":(
        active.get("metadata",{}).get("contract")
        if isinstance(active,dict) and isinstance(active.get("metadata"),dict)
        else None
    ),
    "has_model_state_dict":isinstance(active,dict) and isinstance(active.get("model_state_dict"),dict),
    "has_metadata":isinstance(active,dict) and isinstance(active.get("metadata"),dict),
}

if not candidate_schema["has_model_state_dict"]:
    raise SystemExit("CANDIDATE_MODEL_STATE_DICT_MISSING")
if candidate_schema["parent_checkpoint_sha256"]!=active_sha:
    raise SystemExit("CANDIDATE_PARENT_ACTIVE_SHA_DIFFERS")

# ---------------------------------------------------------------------------
# AST helpers.
# ---------------------------------------------------------------------------
runner_text=runner_path.read_text(encoding="utf-8")
runner_lines=runner_text.splitlines()
tree=ast.parse(runner_text,filename=str(runner_path))

def dotted(node:ast.AST)->str:
    if isinstance(node,ast.Name):
        return node.id
    if isinstance(node,ast.Attribute):
        left=dotted(node.value)
        return f"{left}.{node.attr}" if left else node.attr
    return ""

def literal(node:ast.AST)->Any:
    try:
        return ast.literal_eval(node)
    except Exception:
        return None

def excerpt(lines:list[str],lineno:int,radius:int=4)->dict[str,Any]:
    start=max(1,lineno-radius)
    end=min(len(lines),lineno+radius)
    return {
        "start_line":start,
        "end_line":end,
        "text":"\n".join(
            f"{i:05d}: {lines[i-1]}" for i in range(start,end+1)
        ),
    }

arg_defs=[]
checkpoint_uses=[]
output_like_uses=[]
runtime_calls=[]
imports=[]

for node in ast.walk(tree):
    if isinstance(node,ast.Import):
        for alias in node.names:
            imports.append({"module":alias.name,"name":None})
    elif isinstance(node,ast.ImportFrom):
        for alias in node.names:
            imports.append({"module":node.module or "","name":alias.name})
    elif isinstance(node,ast.Call):
        name=dotted(node.func)
        if name.endswith(".add_argument") or name=="add_argument":
            opts=[]
            for a in node.args:
                v=literal(a)
                if isinstance(v,str):
                    opts.append(v)
            kwargs={}
            for kw in node.keywords:
                if kw.arg:
                    kwargs[kw.arg]=literal(kw.value)
            arg_defs.append({
                "options":opts,
                "kwargs":kwargs,
                "lineno":node.lineno,
                "excerpt":excerpt(runner_lines,node.lineno,3),
            })

        # Calls containing args.checkpoint
        try:
            call_source=ast.unparse(node)
        except Exception:
            call_source=""
        if "args.checkpoint" in call_source:
            checkpoint_uses.append({
                "call":name,
                "lineno":node.lineno,
                "source":call_source,
                "excerpt":excerpt(runner_lines,node.lineno,5),
            })

        if any(tok in name.lower() for tok in (
            "search","wave","mcts","puct","run","execute"
        )):
            runtime_calls.append({
                "call":name,
                "lineno":node.lineno,
                "source":call_source,
            })

        if any(tok in call_source.lower() for tok in (
            "report","output","artifact","result","snapshot","trace","json"
        )):
            output_like_uses.append({
                "call":name,
                "lineno":node.lineno,
                "source":call_source,
            })

# Normalize CLI.
cli={}
for row in arg_defs:
    opts=row["options"]
    long_opts=[x for x in opts if x.startswith("--")]
    if not long_opts:
        continue
    key=long_opts[0]
    cli[key]={
        "options":opts,
        "required":row["kwargs"].get("required"),
        "default":row["kwargs"].get("default"),
        "action":row["kwargs"].get("action"),
        "type":str(row["kwargs"].get("type")),
        "lineno":row["lineno"],
    }

if "--checkpoint" not in cli:
    raise SystemExit("RUNNER_CHECKPOINT_CLI_MISSING")

help_text=help_path.read_text(encoding="utf-8",errors="replace")
if "--checkpoint" not in help_text:
    raise SystemExit("RUNNER_HELP_CHECKPOINT_MISSING")

# ---------------------------------------------------------------------------
# Trace local imported symbols and checkpoint loader compatibility.
# ---------------------------------------------------------------------------
# Map local imports to source files when possible.
module_to_path={}
src_root=project/"src"
scripts_root=project/"scripts"

for imp in imports:
    module=imp["module"]
    name=imp["name"]
    if module.startswith("foldbindrl."):
        rel=Path(*module.split("."))
        p=src_root/(str(rel)+".py")
        if p.is_file():
            module_to_path[module]=p
        pkg=src_root/rel/"__init__.py"
        if pkg.is_file():
            module_to_path[module]=pkg

local_files={runner_path}
for p in module_to_path.values():
    local_files.add(p.resolve())

# Add the known MCTS runtime sources because checkpoint may flow through
# function arguments rather than an imported loader in the runner itself.
for p in (
    project/"src/foldbindrl/mcts/gpu3_wave_runtime.py",
    project/"src/foldbindrl/mcts/resumable_search_wave.py",
    project/"src/foldbindrl/mcts/packing_puct_executor.py",
    project/"src/foldbindrl/mcts/fresh_corrected_canary_authority.py",
):
    if p.is_file():
        local_files.add(p.resolve())

loader_contracts=[]
checkpoint_contract_literals=set()
model_state_accesses=[]
metadata_accesses=[]
schema_reject_literals=set()
output_field_literals=set()
observability_tokens={
    "proposal":False,
    "provider":False,
    "feasible":False,
    "geometry_reject":False,
    "child":False,
    "packing":False,
    "root":False,
    "rank":False,
}

for path in sorted(local_files):
    text=path.read_text(encoding="utf-8")
    lines=text.splitlines()
    try:
        tr=ast.parse(text,filename=str(path))
    except SyntaxError:
        continue

    for node in ast.walk(tr):
        if isinstance(node,ast.Call):
            name=dotted(node.func)
            try:
                src=ast.unparse(node)
            except Exception:
                src=""

            if name=="torch.load" or name.endswith(".load_checkpoint"):
                loader_contracts.append({
                    "path":str(path.relative_to(project)),
                    "kind":"checkpoint_load",
                    "call":name,
                    "lineno":node.lineno,
                    "source":src,
                    "excerpt":excerpt(lines,node.lineno,5),
                })
            if name.endswith(".load_state_dict"):
                loader_contracts.append({
                    "path":str(path.relative_to(project)),
                    "kind":"load_state_dict",
                    "call":name,
                    "lineno":node.lineno,
                    "source":src,
                    "excerpt":excerpt(lines,node.lineno,5),
                })
            if "model_state_dict" in src:
                model_state_accesses.append({
                    "path":str(path.relative_to(project)),
                    "lineno":node.lineno,
                    "source":src,
                })
            if "metadata" in src:
                metadata_accesses.append({
                    "path":str(path.relative_to(project)),
                    "lineno":node.lineno,
                    "source":src,
                })

        if isinstance(node,ast.Constant) and isinstance(node.value,str):
            s=node.value
            low=s.lower()
            if "checkpoint" in low and (
                "contract" in low or "schema" in low or "metadata" in low
            ):
                schema_reject_literals.add(s)
            if s.endswith("-v1") or s.endswith("-v2") or s.endswith("-v3"):
                if any(tok in low for tok in ("checkpoint","packing","policy","mcts","warm")):
                    checkpoint_contract_literals.add(s)

            # Candidate/report observability strings.
            if any(tok in low for tok in (
                "proposal","provider","feasible","geometry","child",
                "packing","root","rank","candidate"
            )):
                output_field_literals.add(s)
                for tok in observability_tokens:
                    if tok in low:
                        observability_tokens[tok]=True
                if "reject_proposed_rotamer_geometry" in low:
                    observability_tokens["geometry_reject"]=True

# Direct payload compatibility is only PROVEN if the runtime loader reaches
# model_state_dict without a mandatory metadata/contract gate that candidate
# lacks. We use conservative textual/AST evidence.
candidate_has_metadata=candidate_schema["has_metadata"]
candidate_contract=candidate_schema["contract"]

# Find whether runner/runtime source contains exact candidate contract string.
candidate_contract_mentioned=any(
    candidate_contract == lit for lit in checkpoint_contract_literals
) if isinstance(candidate_contract,str) else False

# Determine whether a metadata contract appears mandatory near loader sites.
mandatory_metadata_evidence=[]
for path in sorted(local_files):
    text=path.read_text(encoding="utf-8")
    if "model_state_dict" not in text:
        continue
    # Capture lines around metadata/contract checks.
    lines=text.splitlines()
    for i,line in enumerate(lines,1):
        low=line.lower()
        if "metadata" in low or "contract" in low:
            if any(x in low for x in ("raise ","raise(", "!=","==","get(")):
                mandatory_metadata_evidence.append({
                    "path":str(path.relative_to(project)),
                    "lineno":i,
                    "excerpt":excerpt(lines,i,3),
                })

# If the candidate contract is explicitly recognized, direct compatibility.
# Otherwise, if candidate lacks metadata and runtime has mandatory metadata
# evidence, direct compatibility is not proven.
if candidate_contract_mentioned:
    direct_schema_compatible=True
    schema_reason="EXACT_CANDIDATE_CONTRACT_LITERAL_RECOGNIZED_BY_SEARCH_RUNTIME"
elif (not candidate_has_metadata) and mandatory_metadata_evidence:
    direct_schema_compatible=False
    schema_reason="CANDIDATE_LACKS_METADATA_WHILE_RUNTIME_CONTAINS_METADATA_CONTRACT_GATES"
else:
    # Still conservative: model_state_dict presence alone is insufficient.
    direct_schema_compatible=False
    schema_reason="DIRECT_CANDIDATE_SCHEMA_ACCEPTANCE_NOT_PROVEN_FROM_STATIC_CONTRACT"

# ---------------------------------------------------------------------------
# Exact previous invocation discovery.
# ---------------------------------------------------------------------------
invocations=[]
search_roots=[
    project/"scripts",
    project/"docs",
]
needle="run_gpu3_packing_puct_search.py"
for root in search_roots:
    if not root.exists():
        continue
    for path in root.rglob("*"):
        if not path.is_file():
            continue
        if path.resolve()==runner_path:
            continue
        if path.suffix not in {".sh",".py",".md",".txt"}:
            continue
        try:
            text=path.read_text(encoding="utf-8",errors="replace")
        except Exception:
            continue
        if needle not in text:
            continue
        lines=text.splitlines()
        for i,line in enumerate(lines,1):
            if needle in line:
                start=max(1,i-8)
                end=min(len(lines),i+25)
                invocations.append({
                    "path":str(path.relative_to(project)),
                    "lineno":i,
                    "excerpt":"\n".join(
                        f"{j:05d}: {lines[j-1]}"
                        for j in range(start,end+1)
                    ),
                })

# ---------------------------------------------------------------------------
# Root/input/output CLI categories.
# ---------------------------------------------------------------------------
root_cli=[
    k for k in cli
    if any(tok in k.lower() for tok in ("root","seed","authority","input"))
]
config_cli=[
    k for k in cli
    if any(tok in k.lower() for tok in (
        "simulation","branch","proposal","puct","dirichlet",
        "probability","batch","budget"
    ))
]
output_cli=[
    k for k in cli
    if any(tok in k.lower() for tok in (
        "output","report","artifact","result","snapshot","trace","log"
    ))
]

required_cli=[
    k for k,row in cli.items()
    if row.get("required") is True
]

# Closure observability requires proposal/provider/child-level evidence.
# If exact strings are absent, we do not assume report sufficiency.
observability_ready=(
    observability_tokens["proposal"]
    and observability_tokens["provider"]
    and observability_tokens["child"]
    and observability_tokens["packing"]
)

# Candidate direct-run readiness additionally requires exact schema acceptance.
exact_cli_contract_ready=(
    "--checkpoint" in cli
    and bool(root_cli)
    and bool(output_cli)
)

if direct_schema_compatible and exact_cli_contract_ready and observability_ready:
    classification=(
        "CANDIDATE_SCHEMA_CLI_AND_CLOSURE_OBSERVABILITY_READY_"
        "FRESH_MCTS_BEHAVIORAL_CANARY_MAY_RUN_DIRECTLY"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C_RUN_FRESH_MCTS_BEHAVIORAL_CLOSURE_CANARY"
    )
elif (not direct_schema_compatible) and exact_cli_contract_ready:
    classification=(
        "SEARCH_ENTRYPOINT_READY_BUT_WARMUP_CANDIDATE_SCHEMA_NOT_DIRECTLY_PROVEN_"
        "REQUIRES_SEARCH_CHECKPOINT_ADAPTER"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C_BUILD_CONTENT_ADDRESSED_SEARCH_CHECKPOINT_"
        "ADAPTER_FOR_VALIDATED_CANDIDATE"
    )
elif direct_schema_compatible and not observability_ready:
    classification=(
        "CANDIDATE_AND_SEARCH_CLI_READY_BUT_CLOSURE_OBSERVABILITY_INSUFFICIENT"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C_INSTALL_READ_ONLY_FRESH_MCTS_CLOSURE_OBSERVER"
    )
else:
    classification=(
        "FRESH_MCTS_PRE_RUN_CONTRACT_INCOMPLETE_REQUIRES_TARGETED_RESOLUTION"
    )
    next_stage=(
        "120F30E_R9F_C3_R8C_RESOLVE_EXACT_SEARCH_CLI_SCHEMA_OR_OUTPUT_CONTRACT"
    )

report={
    "stage":"120F30E_R9F_C3_R8B",
    "status":"PASS",
    "audit_mode":"READ_ONLY_PRE_RUN_SCHEMA_CLI_OBSERVABILITY_AUDIT",
    "classification":classification,
    "candidate_sha256":candidate_sha,
    "candidate_path":str(candidate_path),
    "search_runner":{
        "path":str(runner_path.relative_to(project)),
        "sha256":expected_runner_sha,
        "help_path":str(help_path),
        "cli":cli,
        "required_cli":required_cli,
        "root_or_input_cli":root_cli,
        "search_config_cli":config_cli,
        "output_cli":output_cli,
        "checkpoint_uses":checkpoint_uses,
        "runtime_calls":runtime_calls,
    },
    "candidate_schema":candidate_schema,
    "active_gen3_schema":active_schema,
    "checkpoint_schema_binding":{
        "checkpoint_contract_literals":sorted(checkpoint_contract_literals),
        "candidate_contract_mentioned_by_runtime":candidate_contract_mentioned,
        "model_state_accesses":model_state_accesses,
        "metadata_accesses":metadata_accesses,
        "mandatory_metadata_evidence":mandatory_metadata_evidence,
        "direct_candidate_schema_compatible_proven":direct_schema_compatible,
        "schema_reason":schema_reason,
        "loader_contracts":loader_contracts,
    },
    "previous_exact_runner_invocations":invocations[:30],
    "closure_observability":{
        "tokens":observability_tokens,
        "candidate_output_field_literals":sorted(output_field_literals)[:300],
        "proposal_provider_child_observability_ready":observability_ready,
        "required_root1_behavior":[
            "observe whether 2:Q enters proposal/provider opportunity",
            "observe whether 6:R enters proposal/provider opportunity",
            "if 6:R provider-called, confirm geometry reject",
            "if 2:Q provider-called, confirm real packing PASS",
            "observe whether 2:Q can become a child",
            "compare actual ordering/exposure against the old failure mode",
        ],
    },
    "pre_run_readiness":{
        "exact_checkpoint_cli_present":"--checkpoint" in cli,
        "exact_root_or_input_cli_present":bool(root_cli),
        "exact_output_cli_present":bool(output_cli),
        "direct_candidate_schema_compatible_proven":direct_schema_compatible,
        "closure_observability_ready":observability_ready,
        "fresh_mcts_gpu3_run_allowed_yet":(
            direct_schema_compatible and exact_cli_contract_ready and observability_ready
        ),
    },
    "frozen_constraints":{
        "candidate_checkpoint_frozen":True,
        "fresh_tree_required":True,
        "resume_old_wave2_allowed":False,
        "maximum_branching":4,
        "maximum_on_demand_proposals":8,
        "cumulative_probability":0.95,
        "online_sidechain_packing_required":True,
        "terminal_evaluation_enabled":False,
        "native_backup_enabled":False,
        "training_enabled":False,
        "promotion_enabled":False,
    },
    "model_status":{
        "parameter_level_candidate_validated":True,
        "fresh_mcts_behavioral_closure_complete":False,
        "model_problem_closed":False,
        "multi_round_native_backup_allowed_yet":False,
    },
    "source_modified":False,
    "runner_modified":False,
    "checkpoint_modified":False,
    "registry_modified":False,
    "replay_modified":False,
    "ledger_modified":False,
    "wave2_modified":False,
    "cache_modified":False,
    "gpu_used":False,
    "provider_called":False,
    "mcts_used":False,
    "terminal_evaluation_started":False,
    "native_backup_started":False,
    "training_started":False,
    "promotion_started":False,
    "next_stage":next_stage,
}

report_path.write_text(
    json.dumps(report,ensure_ascii=False,sort_keys=True,indent=2)+"\n",
    encoding="utf-8",
)

details=[
    "F30E_R9F_C3_R8B FRESH MCTS PRE-RUN SCHEMA / CLI / OBSERVABILITY AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"SEARCH_RUNNER_SHA256={expected_runner_sha}",
    f"CANDIDATE_CONTRACT={candidate_schema['contract']}",
    f"DIRECT_SCHEMA_COMPATIBLE={direct_schema_compatible}",
    f"SCHEMA_REASON={schema_reason}",
    f"OBSERVABILITY_READY={observability_ready}",
    "",
    "EXACT CLI",
    "-"*118,
    json.dumps(cli,sort_keys=True,indent=2),
    "",
    "CHECKPOINT USES",
    "-"*118,
    json.dumps(checkpoint_uses,sort_keys=True,indent=2),
    "",
    "CHECKPOINT SCHEMA BINDING",
    "-"*118,
    json.dumps(report["checkpoint_schema_binding"],sort_keys=True,indent=2),
    "",
    "PREVIOUS EXACT INVOCATIONS",
    "-"*118,
    json.dumps(invocations[:30],sort_keys=True,indent=2),
    "",
    "CLOSURE OBSERVABILITY",
    "-"*118,
    json.dumps(report["closure_observability"],sort_keys=True,indent=2),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+candidate_sha)
print("SEARCH_RUNNER_SHA256="+expected_runner_sha)
print("REQUIRED_CLI="+json.dumps(required_cli))
print("ROOT_OR_INPUT_CLI="+json.dumps(root_cli))
print("SEARCH_CONFIG_CLI="+json.dumps(config_cli))
print("OUTPUT_CLI="+json.dumps(output_cli))
print("CHECKPOINT_USES="+json.dumps(checkpoint_uses,sort_keys=True))
print("CANDIDATE_SCHEMA="+json.dumps(candidate_schema,sort_keys=True))
print("ACTIVE_GEN3_SCHEMA="+json.dumps(active_schema,sort_keys=True))
print("CHECKPOINT_SCHEMA_BINDING="+json.dumps(report["checkpoint_schema_binding"],sort_keys=True))
print("PREVIOUS_EXACT_RUNNER_INVOCATION_COUNT="+str(len(invocations)))
print("PREVIOUS_EXACT_RUNNER_INVOCATIONS="+json.dumps(invocations[:10],sort_keys=True))
print("CLOSURE_OBSERVABILITY="+json.dumps(report["closure_observability"],sort_keys=True))
print("PRE_RUN_READINESS="+json.dumps(report["pre_run_readiness"],sort_keys=True))
print("FRESH_MCTS_GPU3_RUN_ALLOWED_YET="+str(report["pre_run_readiness"]["fresh_mcts_gpu3_run_allowed_yet"]).lower())
print("MODEL_PROBLEM_CLOSED=false")
print("MULTI_ROUND_NATIVE_BACKUP_ALLOWED_YET=false")
print("SOURCE_MODIFIED=false")
print("RUNNER_MODIFIED=false")
print("CHECKPOINT_MODIFIED=false")
print("REGISTRY_MODIFIED=false")
print("REPLAY_MODIFIED=false")
print("LEDGER_MODIFIED=false")
print("WAVE2_MODIFIED=false")
print("CACHE_MODIFIED=false")
print("GPU_USED=false")
print("PROVIDER_CALLED=false")
print("MCTS_USED=false")
print("NATIVE_BACKUP_STARTED=false")
print("TRAINING_STARTED=false")
print("NEXT_STAGE="+next_stage)
PY

if [ "$rc" -ne 0 ]; then
  fail 120 "C3_R8B_FRESH_MCTS_PRE_RUN_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8B_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE_SHA256=$(getf candidate_sha256)"
echo "SEARCH_RUNNER=$(getf search_runner)"
echo "CANDIDATE_SCHEMA=$(getf candidate_schema)"
echo "CHECKPOINT_SCHEMA_BINDING=$(getf checkpoint_schema_binding)"
echo "CLOSURE_OBSERVABILITY=$(getf closure_observability)"
echo "PRE_RUN_READINESS=$(getf pre_run_readiness)"
echo "FROZEN_CONSTRAINTS=$(getf frozen_constraints)"
echo "MODEL_STATUS=$(getf model_status)"
echo 'SOURCE_MODIFIED=false'
echo 'RUNNER_MODIFIED=false'
echo 'CHECKPOINT_MODIFIED=false'
echo 'REGISTRY_MODIFIED=false'
echo 'REPLAY_MODIFIED=false'
echo 'LEDGER_MODIFIED=false'
echo 'WAVE2_MODIFIED=false'
echo 'CACHE_MODIFIED=false'
echo 'GPU_USED=false'
echo 'PROVIDER_CALLED=false'
echo 'MCTS_USED=false'
echo 'NATIVE_BACKUP_STARTED=false'
echo 'TRAINING_STARTED=false'
echo "REPORT=$REPORT"
echo "DETAILS=$DETAILS"
echo "HELP=$HELP"
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
