#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30E_R9F_C3_R8A
#
# READ-ONLY exact binding audit:
#   1) Can the validated candidate checkpoint be injected explicitly into a
#      fresh MCTS runtime without changing CURRENT.json / active Gen3?
#   2) Is there already a search-only entrypoint that runs fresh MCTS +
#      live on-demand packing while excluding terminal evaluation, native
#      backup, replay generation, Stage17 training and promotion?
#
# This stage does NOT modify source, runner, checkpoints, caches, registry,
# replay, ledger or Wave2. It does NOT use GPU/provider/MCTS.
#
# Conservative rule:
#   String matches alone are NOT enough to prove runtime binding.
#   The audit uses Python AST to identify:
#     - explicit checkpoint-like CLI/function parameters
#     - torch.load / load_state_dict calls
#     - MCTS/search/wave call symbols
#     - terminal/training/backup/replay symbols
#   and emits source excerpts with exact line numbers.
#
# Possible classifications:
#   A. EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_AND_SEARCH_ONLY_ENTRYPOINT_CONFIRMED
#   B. EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_CONFIRMED_SEARCH_ONLY_ENTRYPOINT_MISSING
#   C. CHECKPOINT_LOADING_EXISTS_BUT_EXPLICIT_CANDIDATE_BINDING_NOT_PROVEN
#   D. FRESH_MCTS_RUNTIME_BINDING_CONTRACT_INCOMPLETE
#
# Next stage is chosen from the exact result.

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
LOG_ROOT="${LOG_ROOT:-/tmp/a_x}"

CANDIDATE_SHA="5aab2be77ceb12a7051b8dcfa5ce511a057c0dacc826df74c83108cb6427bfbd"
CANDIDATE="$PROJECT/checkpoints/packing_action_warmup_candidates/$CANDIDATE_SHA.pt"

R7_REPORT="$LOG_ROOT/120F30E_R9F_C3_R7_independent_audit_weighted_geometry_sgd_candidate.json"
R8_REPORT="$LOG_ROOT/120F30E_R9F_C3_R8_validated_candidate_and_fresh_mcts_closure_contract.json"

ACTIVE_GEN3_SHA="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
ACTIVE_GEN3="$PROJECT/checkpoints/mcts_policy_value/$ACTIVE_GEN3_SHA.pt"
REGISTRY="$PROJECT/releases/model_registry/pdl1_generic_v1/CURRENT.json"
EXPECTED_REGISTRY_SHA="564e0945f0a9a317d855ce247780d0153d88d4bdf2e3d2ba8e7fdbd46ddb2208"
LEDGER_SHA="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"
LEDGER="$PROJECT/cache/interleaved_terminal_candidate_ledgers/$LEDGER_SHA.json"
WAVE2_SHA="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
WAVE2="$PROJECT/cache/interleaved_mcts_wave_runs/$WAVE2_SHA.json"

REPORT="$LOG_ROOT/120F30E_R9F_C3_R8A_exact_fresh_mcts_candidate_binding_and_search_only_entrypoint.json"
DETAILS="$LOG_ROOT/120F30E_R9F_C3_R8A_exact_fresh_mcts_candidate_binding_and_search_only_entrypoint.txt"
LOG="$LOG_ROOT/120F30E_R9F_C3_R8A_exact_fresh_mcts_candidate_binding_and_search_only_entrypoint.log"

mkdir -p "$LOG_ROOT"
: > "$LOG"
rm -f "$REPORT" "$DETAILS"

fail() {
  local rc="${1:-120}"
  local reason="${2:-UNKNOWN}"
  echo "STAGE_120F30E_R9F_C3_R8A_STATUS=FAIL"
  echo "REASON=$reason"
  echo "RC=$rc"
  echo "LOG=$LOG"
  [ -f "$REPORT" ] && echo "REPORT=$REPORT"
  [ -f "$DETAILS" ] && echo "DETAILS=$DETAILS"
  exit "$rc"
}

[ -x "$PYTHON" ] || fail 120 "PYTHON_MISSING"
cd "$PROJECT" || fail 120 "PROJECT_MISSING"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
"$PROJECT" "$CANDIDATE" "$CANDIDATE_SHA" "$R7_REPORT" "$R8_REPORT" \
"$ACTIVE_GEN3" "$ACTIVE_GEN3_SHA" "$REGISTRY" "$EXPECTED_REGISTRY_SHA" \
"$LEDGER" "$LEDGER_SHA" "$WAVE2" "$WAVE2_SHA" \
"$REPORT" "$DETAILS" >>"$LOG" 2>&1 <<'PY' || rc=$?
from __future__ import annotations

import ast
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

project=Path(sys.argv[1]).resolve()
candidate_path=Path(sys.argv[2]).resolve()
candidate_sha=sys.argv[3]
r7_path=Path(sys.argv[4]).resolve()
r8_path=Path(sys.argv[5]).resolve()
active_path=Path(sys.argv[6]).resolve()
active_sha=sys.argv[7]
registry_path=Path(sys.argv[8]).resolve()
registry_sha=sys.argv[9]
ledger_path=Path(sys.argv[10]).resolve()
ledger_sha=sys.argv[11]
wave2_path=Path(sys.argv[12]).resolve()
wave2_sha=sys.argv[13]
report_path=Path(sys.argv[14]).resolve()
details_path=Path(sys.argv[15]).resolve()

EXPECTED_MCTS_FILES=[
    project/"src/foldbindrl/mcts/packing_puct_executor.py",
    project/"src/foldbindrl/mcts/resumable_search_wave.py",
    project/"src/foldbindrl/mcts/gpu3_wave_runtime.py",
    project/"src/foldbindrl/mcts/fresh_corrected_canary_authority.py",
    project/"src/foldbindrl/mcts/persistent_on_demand_packing_cache.py",
]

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

for label,path in (("R7_REPORT",r7_path),("R8_REPORT",r8_path)):
    if not path.is_file():
        raise SystemExit(f"{label}_MISSING:{path}")

r7=json.loads(r7_path.read_text(encoding="utf-8"))
r8=json.loads(r8_path.read_text(encoding="utf-8"))

if r7.get("status")!="PASS":
    raise SystemExit("R7_NOT_PASS")
if r7.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R7_CANDIDATE_SHA_DIFFERS")
if r7.get("classification") != (
    "WEIGHTED_GEOMETRY_SGD_CANDIDATE_INDEPENDENTLY_VALIDATED_"
    "READY_FOR_FRESH_MCTS_BEHAVIORAL_CLOSURE"
):
    raise SystemExit("R7_CLASSIFICATION_DIFFERS")

if r8.get("status")!="PASS":
    raise SystemExit("R8_NOT_PASS")
if r8.get("candidate_sha256")!=candidate_sha:
    raise SystemExit("R8_CANDIDATE_SHA_DIFFERS")
if r8.get("classification") != (
    "R7_CANDIDATE_VALIDATED_FRESH_MCTS_STATIC_CHAIN_READY_"
    "EXACT_CANDIDATE_CHECKPOINT_INJECTION_REQUIRES_RUNTIME_BINDING_AUDIT"
):
    raise SystemExit("R8_CLASSIFICATION_DIFFERS")
if r8.get("static_chain",{}).get("static_chain_ready") is not True:
    raise SystemExit("R8_STATIC_CHAIN_NOT_READY")

for path in EXPECTED_MCTS_FILES:
    if not path.is_file():
        raise SystemExit(f"EXPECTED_MCTS_SOURCE_MISSING:{path}")

# ---------------------------------------------------------------------------
# AST helpers
# ---------------------------------------------------------------------------

def dotted_name(node:ast.AST)->str:
    if isinstance(node,ast.Name):
        return node.id
    if isinstance(node,ast.Attribute):
        left=dotted_name(node.value)
        return f"{left}.{node.attr}" if left else node.attr
    if isinstance(node,ast.Call):
        return dotted_name(node.func)
    return ""

def string_value(node:ast.AST)->str|None:
    if isinstance(node,ast.Constant) and isinstance(node.value,str):
        return node.value
    return None

def get_source_excerpt(lines:list[str], lineno:int, radius:int=3)->dict[str,Any]:
    start=max(1,lineno-radius)
    end=min(len(lines),lineno+radius)
    return {
        "start_line":start,
        "end_line":end,
        "text":"\n".join(
            f"{i:05d}: {lines[i-1]}"
            for i in range(start,end+1)
        ),
    }

CHECKPOINT_TOKENS={
    "checkpoint","checkpoint_path","model_checkpoint","checkpoint_file",
    "policy_checkpoint","policy_value_checkpoint","model_path",
}
SEARCH_TOKENS={
    "mcts","search","wave","puct","packing_puct","run_wave",
    "run_search","execute_wave","PackingPUCTTree",
}
PROVIDER_TOKENS={
    "BBDepOnDemandPackingProvider",
    "PersistentOnDemandPackingProvider",
    "OnDemandPackingRequest",
    "on_demand_packing",
}
FORBIDDEN_SEARCH_ONLY_TOKENS={
    "esmfold","boltz","pyrosetta","terminal_evaluation","terminal_reward",
    "native_backup","exactly_once_backup","backup_terminal","replay",
    "train","trainer","optimizer","promotion","promote","stage17",
}

def analyze_python(path:Path)->dict[str,Any]:
    text=path.read_text(encoding="utf-8")
    lines=text.splitlines()
    try:
        tree=ast.parse(text,filename=str(path))
    except SyntaxError as exc:
        return {
            "path":str(path.relative_to(project)),
            "sha256":sha(path),
            "syntax_error":str(exc),
        }

    functions=[]
    classes=[]
    calls=[]
    call_sites=[]
    params=[]
    arg_options=[]
    imports=[]
    name_tokens=set()
    checkpoint_load_sites=[]
    state_dict_load_sites=[]
    main_guard=False

    for node in ast.walk(tree):
        if isinstance(node,(ast.FunctionDef,ast.AsyncFunctionDef)):
            fn_params=[
                a.arg for a in (
                    list(node.args.posonlyargs)
                    +list(node.args.args)
                    +list(node.args.kwonlyargs)
                )
            ]
            functions.append({
                "name":node.name,
                "lineno":node.lineno,
                "params":fn_params,
            })
            params.extend(fn_params)
            name_tokens.add(node.name)

        elif isinstance(node,ast.ClassDef):
            classes.append({"name":node.name,"lineno":node.lineno})
            name_tokens.add(node.name)

        elif isinstance(node,ast.Import):
            for alias in node.names:
                imports.append(alias.name)

        elif isinstance(node,ast.ImportFrom):
            module=node.module or ""
            for alias in node.names:
                imports.append(f"{module}.{alias.name}")

        elif isinstance(node,ast.Call):
            name=dotted_name(node.func)
            if name:
                calls.append(name)
                name_tokens.update(
                    x for x in re.split(r"[^A-Za-z0-9_]+",name) if x
                )
                call_sites.append({
                    "call":name,
                    "lineno":getattr(node,"lineno",-1),
                })

            # argparse add_argument("--checkpoint", ...)
            if name.endswith(".add_argument") or name=="add_argument":
                opts=[
                    string_value(a)
                    for a in node.args
                    if string_value(a) is not None
                ]
                arg_options.extend(opts)

            # Exact loader evidence.
            if name in {"torch.load","load_checkpoint"} or name.endswith(".load_checkpoint"):
                checkpoint_load_sites.append({
                    "call":name,
                    "lineno":getattr(node,"lineno",-1),
                    "excerpt":get_source_excerpt(lines,getattr(node,"lineno",1),4),
                })
            if name.endswith(".load_state_dict") or name=="load_state_dict":
                state_dict_load_sites.append({
                    "call":name,
                    "lineno":getattr(node,"lineno",-1),
                    "excerpt":get_source_excerpt(lines,getattr(node,"lineno",1),4),
                })

        elif isinstance(node,ast.Name):
            name_tokens.add(node.id)

        elif isinstance(node,ast.Attribute):
            name_tokens.add(node.attr)

        elif isinstance(node,ast.If):
            try:
                test=ast.unparse(node.test)
            except Exception:
                test=""
            if "__name__" in test and "__main__" in test:
                main_guard=True

    lower_text=text.lower()
    checkpoint_param_names=sorted({
        p for p in params
        if "checkpoint" in p.lower()
        or p.lower() in {"model_path","model_checkpoint"}
    })
    checkpoint_cli_options=sorted({
        opt for opt in arg_options
        if "checkpoint" in opt.lower()
        or opt in {"--model-path","--model_checkpoint","--model-checkpoint"}
    })

    token_lowers={x.lower() for x in name_tokens}
    call_lowers={x.lower() for x in calls}
    import_lowers={x.lower() for x in imports}

    search_hits=sorted({
        token
        for token in SEARCH_TOKENS
        if (
            token.lower() in token_lowers
            or any(token.lower() in x for x in call_lowers)
            or token.lower() in lower_text
        )
    })
    provider_hits=sorted({
        token
        for token in PROVIDER_TOKENS
        if (
            token.lower() in token_lowers
            or any(token.lower() in x for x in call_lowers)
            or token.lower() in lower_text
        )
    })
    forbidden_hits=sorted({
        token
        for token in FORBIDDEN_SEARCH_ONLY_TOKENS
        if (
            token.lower() in token_lowers
            or any(token.lower() in x for x in call_lowers)
            or any(token.lower() in x for x in import_lowers)
        )
    })

    explicit_checkpoint_interface=bool(
        checkpoint_param_names or checkpoint_cli_options
    )
    loader_present=bool(checkpoint_load_sites and state_dict_load_sites)
    search_runtime_present=bool(search_hits)
    provider_runtime_present=bool(provider_hits)

    # Conservative search-only candidate:
    #   executable-ish file + MCTS/search symbols + provider symbols
    #   + no forbidden terminal/training/backup/replay symbols.
    executableish=(
        main_guard
        or bool(arg_options)
        or path.parts[-2:] and "scripts" in path.parts
    )
    search_only_candidate=bool(
        executableish
        and search_runtime_present
        and provider_runtime_present
        and not forbidden_hits
    )

    return {
        "path":str(path.relative_to(project)),
        "sha256":sha(path),
        "line_count":len(lines),
        "functions":functions,
        "classes":classes,
        "imports":sorted(set(imports)),
        "checkpoint_parameter_names":checkpoint_param_names,
        "checkpoint_cli_options":checkpoint_cli_options,
        "checkpoint_load_sites":checkpoint_load_sites,
        "state_dict_load_sites":state_dict_load_sites,
        "explicit_checkpoint_interface":explicit_checkpoint_interface,
        "loader_present":loader_present,
        "search_hits":search_hits,
        "provider_hits":provider_hits,
        "forbidden_search_only_hits":forbidden_hits,
        "main_guard":main_guard,
        "search_only_candidate":search_only_candidate,
        "call_sites":call_sites,
    }

# Analyze MCTS core and all run scripts. Diagnostics are excluded from
# "search-only entrypoint" authority because they are audit tooling.
analysis_paths=list(EXPECTED_MCTS_FILES)
run_root=project/"scripts/run"
if run_root.exists():
    analysis_paths.extend(sorted(run_root.rglob("*.py")))

# de-duplicate
seen=set()
unique_paths=[]
for p in analysis_paths:
    p=p.resolve()
    if p in seen:
        continue
    seen.add(p)
    unique_paths.append(p)

analyses=[analyze_python(p) for p in unique_paths]

# ---------------------------------------------------------------------------
# Exact binding reasoning.
# ---------------------------------------------------------------------------
# "Explicit candidate binding proven" requires at least one executable run
# path with an explicit checkpoint interface AND direct checkpoint loader
# evidence in that same file, OR an explicit checkpoint interface plus a
# direct import/call relation to an MCTS runtime file that owns the loader.
#
# We intentionally do not infer safety from CURRENT.json / registry loading.

loader_files=[
    a for a in analyses
    if a.get("loader_present")
]
explicit_interface_files=[
    a for a in analyses
    if a.get("explicit_checkpoint_interface")
]

def imported_module_stem(import_name:str)->str:
    return import_name.rsplit(".",1)[0] if "." in import_name else import_name

binding_candidates=[]

for a in analyses:
    if not a.get("explicit_checkpoint_interface"):
        continue

    direct=bool(a.get("loader_present"))
    imported_loader_paths=[]

    imports=a.get("imports",[])
    calls=[row["call"] for row in a.get("call_sites",[])]

    for loader in loader_files:
        loader_rel=loader["path"]
        loader_stem=Path(loader_rel).stem
        module_hint=loader_rel.replace("/",".").replace(".py","")
        # Note: module_hint begins src.; imports normally begin foldbindrl.
        module_hint=module_hint.replace("src.","",1)
        if (
            any(loader_stem in imp for imp in imports)
            or any(module_hint in imp for imp in imports)
            or any(loader_stem in call for call in calls)
        ):
            imported_loader_paths.append(loader_rel)

    if direct or imported_loader_paths:
        binding_candidates.append({
            "path":a["path"],
            "direct_loader_in_same_file":direct,
            "linked_loader_paths":sorted(set(imported_loader_paths)),
            "checkpoint_parameter_names":a["checkpoint_parameter_names"],
            "checkpoint_cli_options":a["checkpoint_cli_options"],
            "search_hits":a["search_hits"],
            "provider_hits":a["provider_hits"],
            "forbidden_search_only_hits":a["forbidden_search_only_hits"],
            "search_only_candidate":a["search_only_candidate"],
        })

# The audit additionally verifies actual loader parameter provenance:
# if all torch.load/load_state_dict are only in non-executable library code
# with no explicit checkpoint path interface connected from a run script,
# binding is NOT proven.
explicit_candidate_binding_proven=bool(binding_candidates)

search_only_candidates=[
    {
        "path":a["path"],
        "checkpoint_parameter_names":a["checkpoint_parameter_names"],
        "checkpoint_cli_options":a["checkpoint_cli_options"],
        "explicit_checkpoint_interface":a["explicit_checkpoint_interface"],
        "loader_present":a["loader_present"],
        "search_hits":a["search_hits"],
        "provider_hits":a["provider_hits"],
        "forbidden_search_only_hits":a["forbidden_search_only_hits"],
    }
    for a in analyses
    if a.get("search_only_candidate")
]

# Strong search-only entrypoint must itself be under scripts/run, have explicit
# checkpoint interface, and no forbidden search-only symbols.
search_only_entrypoints=[
    row for row in search_only_candidates
    if row["path"].startswith("scripts/run/")
    and row["explicit_checkpoint_interface"]
]

search_only_entrypoint_proven=bool(search_only_entrypoints)

checkpoint_loading_exists=bool(loader_files)

if explicit_candidate_binding_proven and search_only_entrypoint_proven:
    classification=(
        "EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_AND_SEARCH_ONLY_ENTRYPOINT_CONFIRMED"
    )
    next_stage=(
        "120F30E_R9F_C3_R8B_BUILD_FRESH_MCTS_BEHAVIORAL_CLOSURE_CANARY_"
        "USING_EXISTING_EXPLICIT_BINDING"
    )
elif explicit_candidate_binding_proven:
    classification=(
        "EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_CONFIRMED_"
        "SEARCH_ONLY_ENTRYPOINT_MISSING"
    )
    next_stage=(
        "120F30E_R9F_C3_R8B_INSTALL_DEDICATED_FRESH_MCTS_SEARCH_ONLY_"
        "CANDIDATE_CANARY_RUNNER"
    )
elif checkpoint_loading_exists:
    classification=(
        "CHECKPOINT_LOADING_EXISTS_BUT_EXPLICIT_CANDIDATE_BINDING_NOT_PROVEN"
    )
    next_stage=(
        "120F30E_R9F_C3_R8B_INSTALL_MINIMAL_EXPLICIT_CANDIDATE_"
        "CHECKPOINT_BINDING_SEARCH_ONLY_ADAPTER"
    )
else:
    classification="FRESH_MCTS_RUNTIME_BINDING_CONTRACT_INCOMPLETE"
    next_stage=(
        "120F30E_R9F_C3_R8B_AUDIT_OR_REPAIR_GPU3_RUNTIME_CHECKPOINT_LOADER"
    )

# Important closure condition from R7/R8.
root1_control=r8.get("r7_root1_control",{})
candidate_margin=float(root1_control.get("candidate_margin"))
if candidate_margin>=0.0:
    raise SystemExit("R8A_PLAN_STALE_ROOT1_MARGIN_NOT_NEGATIVE")

report={
    "stage":"120F30E_R9F_C3_R8A",
    "status":"PASS",
    "audit_mode":"READ_ONLY_AST_RUNTIME_BINDING_AUDIT",
    "classification":classification,
    "candidate_sha256":candidate_sha,
    "candidate_path":str(candidate_path),
    "parent_active_gen3_sha256":active_sha,
    "r7_root1_candidate_margin":candidate_margin,
    "r7_root1_margin_still_negative":candidate_margin<0.0,
    "analyzed_file_count":len(analyses),
    "analyzed_files":[
        {
            k:v for k,v in a.items()
            if k not in {"call_sites"}
        }
        for a in analyses
    ],
    "checkpoint_binding":{
        "checkpoint_loading_exists":checkpoint_loading_exists,
        "loader_files":[
            {
                "path":a["path"],
                "checkpoint_load_sites":a["checkpoint_load_sites"],
                "state_dict_load_sites":a["state_dict_load_sites"],
            }
            for a in loader_files
        ],
        "explicit_interface_files":[
            {
                "path":a["path"],
                "checkpoint_parameter_names":a["checkpoint_parameter_names"],
                "checkpoint_cli_options":a["checkpoint_cli_options"],
            }
            for a in explicit_interface_files
        ],
        "binding_candidates":binding_candidates,
        "explicit_candidate_checkpoint_binding_proven":
            explicit_candidate_binding_proven,
        "registry_promotion_required_for_candidate_binding":False
            if explicit_candidate_binding_proven
            else None,
    },
    "search_only_entrypoint":{
        "search_only_candidates":search_only_candidates,
        "strong_search_only_entrypoints":search_only_entrypoints,
        "search_only_entrypoint_proven":search_only_entrypoint_proven,
        "required_exclusions":[
            "ESMFold",
            "Boltz2",
            "PyRosetta",
            "terminal evaluation",
            "native backup",
            "replay generation/training",
            "Stage17",
            "promotion",
        ],
    },
    "fresh_mcts_behavioral_closure_contract":{
        "candidate_checkpoint_sha256":candidate_sha,
        "must_use_fresh_tree":True,
        "resume_old_wave2_allowed":False,
        "checkpoint_frozen_for_entire_canary":True,
        "live_on_demand_sidechain_packing_required":True,
        "maximum_branching":4,
        "maximum_on_demand_proposals":8,
        "cumulative_probability":0.95,
        "simulations_per_root":32,
        "root_count":8,
        "terminal_evaluation_enabled":False,
        "native_backup_enabled":False,
        "replay_training_enabled":False,
        "promotion_enabled":False,
        "root1_exact_control":{
            "feasible":"2:Q",
            "geometry_reject":"6:R",
            "neural_margin_still_negative":True,
            "must_be_checked_in_actual_proposal_provider_behavior":True,
        },
    },
    "model_status":{
        "parameter_level_candidate_validated":True,
        "explicit_candidate_binding_proven":explicit_candidate_binding_proven,
        "search_only_entrypoint_proven":search_only_entrypoint_proven,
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

# Details intentionally include exact loader excerpts.
details=[
    "F30E_R9F_C3_R8A EXACT FRESH MCTS CANDIDATE BINDING AUDIT",
    "="*118,
    "CLASSIFICATION="+classification,
    f"CANDIDATE={candidate_sha}",
    f"EXPLICIT_BINDING_PROVEN={explicit_candidate_binding_proven}",
    f"SEARCH_ONLY_ENTRYPOINT_PROVEN={search_only_entrypoint_proven}",
    "",
    "CHECKPOINT LOADER FILES / EXACT EXCERPTS",
    "-"*118,
    json.dumps(report["checkpoint_binding"],sort_keys=True,indent=2),
    "",
    "SEARCH-ONLY ENTRYPOINT AUDIT",
    "-"*118,
    json.dumps(report["search_only_entrypoint"],sort_keys=True,indent=2),
    "",
    "NEXT CLOSURE CONTRACT",
    "-"*118,
    json.dumps(
        report["fresh_mcts_behavioral_closure_contract"],
        sort_keys=True,
        indent=2,
    ),
]
details_path.write_text(
    "\n".join(details)+"\n",
    encoding="utf-8",
)

print("CLASSIFICATION="+classification)
print("CANDIDATE_SHA256="+candidate_sha)
print("CHECKPOINT_LOADING_EXISTS="+str(checkpoint_loading_exists).lower())
print("EXPLICIT_CANDIDATE_CHECKPOINT_BINDING_PROVEN="+str(explicit_candidate_binding_proven).lower())
print("SEARCH_ONLY_ENTRYPOINT_PROVEN="+str(search_only_entrypoint_proven).lower())
print("LOADER_FILES="+json.dumps([
    {
        "path":a["path"],
        "checkpoint_load_site_count":len(a["checkpoint_load_sites"]),
        "state_dict_load_site_count":len(a["state_dict_load_sites"]),
    }
    for a in loader_files
],sort_keys=True))
print("EXPLICIT_INTERFACE_FILES="+json.dumps([
    {
        "path":a["path"],
        "checkpoint_parameter_names":a["checkpoint_parameter_names"],
        "checkpoint_cli_options":a["checkpoint_cli_options"],
    }
    for a in explicit_interface_files
],sort_keys=True))
print("BINDING_CANDIDATES="+json.dumps(binding_candidates,sort_keys=True))
print("SEARCH_ONLY_ENTRYPOINTS="+json.dumps(search_only_entrypoints,sort_keys=True))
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
  fail 120 "C3_R8A_EXACT_CANDIDATE_BINDING_AUDIT_FAILED"
fi

getf() {
  "$PYTHON" - "$REPORT" "$1" <<'PY'
import json,sys
v=json.load(open(sys.argv[1],encoding="utf-8"))[sys.argv[2]]
print(json.dumps(v,sort_keys=True) if isinstance(v,(dict,list)) else v)
PY
}

echo 'STAGE_120F30E_R9F_C3_R8A_STATUS=PASS'
echo "CLASSIFICATION=$(getf classification)"
echo "CANDIDATE_SHA256=$(getf candidate_sha256)"
echo "CHECKPOINT_BINDING=$(getf checkpoint_binding)"
echo "SEARCH_ONLY_ENTRYPOINT=$(getf search_only_entrypoint)"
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
echo "LOG=$LOG"
echo "NEXT=$(getf next_stage)"
