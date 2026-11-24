#!/usr/bin/env bash
set -uo pipefail

PROJECT="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
PYTHON="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"

STAGE="120F30E_R9F_C3_R8C13_R44"
TMP_ROOT="/tmp/a_x"

R43_REPORT="${TMP_ROOT}/120F30E_R9F_C3_R8C13_R43_legacy_binding_install.json"
R43_SCRIPT="$PROJECT/scripts/admin/120F30E_R9F_C3_R8C13_R43_backup_bind_exact_legacy_invocation_and_static_dependencies_nonexecuting.sh"
R43_SCRIPT_SHA="281c3021c2a6f14c710bfb827258b908c8a83065b03e700461a6dd5f4ba533e5"

LEGACY_AUTH_SHA="cc8c9c2950979c0074efb6d23391c7de6be6ff3bcbccea222e0bc40c86c5ed72"
LEGACY_AUTH="$PROJECT/cache/controlled_terminal_only_legacy_invocation_authorities/${LEGACY_AUTH_SHA}.json"

RUNTIME_AUTH_SHA="9c2970f078266cf4fce38cb1353b36dc01cb29ea98122b131c856d4074c44ab4"
RUNTIME_AUTH="$PROJECT/cache/controlled_terminal_only_runtime_binding_authorities/${RUNTIME_AUTH_SHA}.json"

ENTRY_AUTH_SHA="ac2bba2e60ec0e61370e51f78ebf3c2ff4e69fdf3f99cbebd129bd95ecbf7b5f"
ENTRY_AUTH="$PROJECT/cache/controlled_terminal_only_entrypoint_contract_authorities/${ENTRY_AUTH_SHA}.json"

CORRECTED_SHA="5879f1c4ec84d71a3165c455ddfe15a3d324bdb243bcaf85112c36f1e0f0aa2a"
CORRECTED="$PROJECT/cache/terminal_esmfold_resident_binding_authorities/${CORRECTED_SHA}.json"

ESMFOLD_AUTH_SHA="e4ef9fe2ca9f4c756fc4912a0478f0ca57087b715ddf286e4a78c9d6edb63ae7"
ESMFOLD_AUTH="$PROJECT/cache/esmfold_resident_worker_authorities/${ESMFOLD_AUTH_SHA}.json"

WORKPLAN_SHA="9e5ceffbd2d3b646ccad8abea2e9b99a3ad8bdc23c1e439f7f0318826151b8be"
WORKPLAN="$PROJECT/cache/terminal_workplans/${WORKPLAN_SHA}.json"

PREEXEC_SHA="a20a9de8224d778ecf965a78a35f0ba22933f78d5eaa3102ee6ef8f251235e2b"
PREEXEC="$PROJECT/cache/terminal_subchain_preexecution_authorities/${PREEXEC_SHA}.json"

MINCFG_SHA="05fe4c2594bdf7a9623b7ecaa944099060f806e4123b8efda718e8af0d5bf14b"
MINCFG="$PROJECT/cache/minimal_terminal_config_authorities/${MINCFG_SHA}.json"

ENTRYPOINT="$PROJECT/scripts/run/run_controlled_terminal_only_evaluation.py"
ENTRYPOINT_SHA="b64db4fe6ee6acf599fd1023c300074cd192454d1ff4d3efaee0b09d750fe082"

POST_ADAPTER="$PROJECT/src/foldbindrl/runtime/terminal_post_esmfold_downstream_adapter.py"
POST_ADAPTER_SHA="b7473cd64fa3dcf8f749973ad0635b1af13c3ff9359b62cc3ccf330bcb067acd"

PRIMARY_REL="scripts/data/cache_interleaved_zero_pass_terminal_evaluations.py"
PRIMARY="$PROJECT/$PRIMARY_REL"
PRIMARY_SHA="8ec703d5197fcfe3ea270d8d3dd7be9f6567c616cea7ddf204fa00630377b2fc"

REPORT="${TMP_ROOT}/${STAGE}_dynamic_artifact_producer_chain.json"
DETAILS="${TMP_ROOT}/${STAGE}_dynamic_artifact_producer_chain.txt"
LOG="${TMP_ROOT}/${STAGE}_dynamic_artifact_producer_chain.log"
EXCERPTS="${TMP_ROOT}/${STAGE}_dynamic_artifact_producer_chain_excerpts.txt"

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
  "$R43_REPORT" "$R43_SCRIPT" "$LEGACY_AUTH" "$RUNTIME_AUTH" "$ENTRY_AUTH" \
  "$CORRECTED" "$ESMFOLD_AUTH" "$WORKPLAN" "$PREEXEC" "$MINCFG" \
  "$ENTRYPOINT" "$POST_ADAPTER" "$PRIMARY"
do
  [ -f "$p" ] || fail 120 "REQUIRED_FILE_MISSING:$p"
done

[ -x "$PYTHON" ] || fail 120 "PYTHON_NOT_EXECUTABLE:$PYTHON"

sha256sum "$R43_SCRIPT" | grep -q "^${R43_SCRIPT_SHA}  " || fail 120 "R43_SCRIPT_SHA_DIFFERS"
sha256sum "$LEGACY_AUTH" | grep -q "^${LEGACY_AUTH_SHA}  " || fail 120 "LEGACY_AUTH_SHA_DIFFERS"
sha256sum "$RUNTIME_AUTH" | grep -q "^${RUNTIME_AUTH_SHA}  " || fail 120 "RUNTIME_AUTH_SHA_DIFFERS"
sha256sum "$ENTRY_AUTH" | grep -q "^${ENTRY_AUTH_SHA}  " || fail 120 "ENTRY_AUTH_SHA_DIFFERS"
sha256sum "$CORRECTED" | grep -q "^${CORRECTED_SHA}  " || fail 120 "CORRECTED_SHA_DIFFERS"
sha256sum "$ESMFOLD_AUTH" | grep -q "^${ESMFOLD_AUTH_SHA}  " || fail 120 "ESMFOLD_AUTH_SHA_DIFFERS"
sha256sum "$WORKPLAN" | grep -q "^${WORKPLAN_SHA}  " || fail 120 "WORKPLAN_SHA_DIFFERS"
sha256sum "$PREEXEC" | grep -q "^${PREEXEC_SHA}  " || fail 120 "PREEXEC_SHA_DIFFERS"
sha256sum "$MINCFG" | grep -q "^${MINCFG_SHA}  " || fail 120 "MINCFG_SHA_DIFFERS"
sha256sum "$ENTRYPOINT" | grep -q "^${ENTRYPOINT_SHA}  " || fail 120 "ENTRYPOINT_SHA_DIFFERS"
sha256sum "$POST_ADAPTER" | grep -q "^${POST_ADAPTER_SHA}  " || fail 120 "POST_ADAPTER_SHA_DIFFERS"
sha256sum "$PRIMARY" | grep -q "^${PRIMARY_SHA}  " || fail 120 "PRIMARY_SHA_DIFFERS"

rc=0
CUDA_VISIBLE_DEVICES="" \
PYTHONPATH="$PROJECT/src:$PROJECT${PYTHONPATH:+:$PYTHONPATH}" \
"$PYTHON" - \
  "$PROJECT" "$R43_REPORT" \
  "$LEGACY_AUTH" "$LEGACY_AUTH_SHA" \
  "$RUNTIME_AUTH" "$RUNTIME_AUTH_SHA" \
  "$ENTRY_AUTH" "$ENTRY_AUTH_SHA" \
  "$CORRECTED" "$CORRECTED_SHA" \
  "$ESMFOLD_AUTH" "$ESMFOLD_AUTH_SHA" \
  "$WORKPLAN" "$WORKPLAN_SHA" \
  "$PREEXEC" "$PREEXEC_SHA" "$MINCFG" "$MINCFG_SHA" \
  "$ENTRYPOINT" "$ENTRYPOINT_SHA" \
  "$POST_ADAPTER" "$POST_ADAPTER_SHA" \
  "$PRIMARY" "$PRIMARY_REL" "$PRIMARY_SHA" \
  "$REPORT" "$DETAILS" "$EXCERPTS" >>"$LOG" 2>&1 <<'PY' || rc=$?

from __future__ import annotations
import ast, hashlib, json, os, re, sys
from collections import defaultdict
from pathlib import Path
from typing import Any, Mapping

(
    _,
    project_s, r43_s,
    legacy_s, legacy_sha,
    runtime_s, runtime_sha,
    entry_s, entry_sha,
    corrected_s, corrected_sha,
    esmfold_s, esmfold_sha,
    workplan_s, workplan_sha,
    preexec_s, preexec_sha, mincfg_s, mincfg_sha,
    entrypoint_s, entrypoint_sha,
    post_s, post_sha,
    primary_s, primary_rel, primary_sha,
    report_s, details_s, excerpts_s,
) = sys.argv

PROJECT = Path(project_s).resolve()
R43 = Path(r43_s).resolve()
LEGACY = Path(legacy_s).resolve()
RUNTIME = Path(runtime_s).resolve()
ENTRY = Path(entry_s).resolve()
CORRECTED = Path(corrected_s).resolve()
ESMFOLD = Path(esmfold_s).resolve()
WORKPLAN = Path(workplan_s).resolve()
PREEXEC = Path(preexec_s).resolve()
MINCFG = Path(mincfg_s).resolve()
ENTRYPOINT = Path(entrypoint_s).resolve()
POST = Path(post_s).resolve()
PRIMARY = Path(primary_s).resolve()
PRIMARY_REL = primary_rel
REPORT = Path(report_s).resolve()
DETAILS = Path(details_s).resolve()
EXCERPTS = Path(excerpts_s).resolve()

AUTH_CONTRACT = "controlled-terminal-only-dynamic-artifact-producer-authority-v1"
ROLES = ("portfolio", "monomer_gate", "validity_gate", "interface_evidence")
ROLE_HINTS = {
    "portfolio": ("portfolio", "candidate_portfolio", "terminal_candidate"),
    "monomer_gate": ("monomer_gate", "monomer-gate"),
    "validity_gate": ("validity_gate", "validity-gate", "complex_validity"),
    "interface_evidence": ("interface_evidence", "interface-evidence", "complex_interface"),
}
BASE_HINTS = {
    "resident_pdb": ("pdb_path", "pdb_root", "structure_path", "esmfold"),
    "workplan": ("workplan", "terminal_workplan"),
    "static": ("receptor", "target", "anchor", "dssp", "mkdssp", "boltz", "physics", "pyrosetta", "config", "authority"),
    "project": ("project_root", "--project-root", "project"),
}
FORBIDDEN = (
    "run_production_learning_cycle",
    "optimizer.step",
    ".backward(",
    "model_registry",
    "native_terminal_backup",
    "promote(",
)

class AuditError(RuntimeError):
    pass

def sha(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()

def load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise AuditError(f"JSON_ROOT_NOT_OBJECT:{path}")
    return value

def canonical(value: dict[str, Any]) -> bytes:
    return (json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")) + "\n").encode()

def lit(node: ast.AST | None) -> str | None:
    return node.value if isinstance(node, ast.Constant) and isinstance(node.value, str) else None

def cname(node: ast.AST) -> str:
    if isinstance(node, ast.Name):
        return node.id
    if isinstance(node, ast.Attribute):
        parts, cur = [], node
        while isinstance(cur, ast.Attribute):
            parts.append(cur.attr); cur = cur.value
        if isinstance(cur, ast.Name):
            parts.append(cur.id)
        return ".".join(reversed(parts))
    return ""

def seg(text: str, node: ast.AST | None) -> str:
    return (ast.get_source_segment(text, node) or "").strip() if node is not None else ""

def keys(node: ast.AST) -> set[str]:
    out = set()
    for sub in ast.walk(node):
        if isinstance(sub, ast.Dict):
            for key in sub.keys:
                value = lit(key)
                if value: out.add(value)
        elif isinstance(sub, ast.Subscript):
            value = lit(sub.slice)
            if value: out.add(value)
        elif isinstance(sub, ast.Call) and isinstance(sub.func, ast.Attribute):
            if sub.func.attr in {"get", "pop", "setdefault"} and sub.args:
                value = lit(sub.args[0])
                if value: out.add(value)
    return out

def parse_args(text: str, tree: ast.AST) -> list[dict[str, Any]]:
    rows = []
    for node in ast.walk(tree):
        if not isinstance(node, ast.Call) or not isinstance(node.func, ast.Attribute) or node.func.attr != "add_argument":
            continue
        options = [x.value for x in node.args if isinstance(x, ast.Constant) and isinstance(x.value, str)]
        kwargs = {kw.arg: seg(text, kw.value) for kw in node.keywords if kw.arg}
        dest = None
        if options:
            longs = [x for x in options if x.startswith("--")]
            dest = (longs[0] if longs else options[0]).lstrip("-").replace("-", "_")
        rows.append({
            "line": node.lineno,
            "options": options,
            "dest": dest,
            "required": kwargs.get("required") == "True",
            "default": kwargs.get("default"),
            "text": seg(text, node)[:1600],
        })
    return rows

def opt(arg: Mapping[str, Any]) -> str | None:
    options = arg.get("options") or []
    longs = [x for x in options if isinstance(x, str) and x.startswith("--")]
    return longs[0] if longs else (options[0] if options else None)

def profile(path: Path) -> dict[str, Any]:
    text = path.read_text(encoding="utf-8", errors="ignore")
    try:
        tree = ast.parse(text)
    except Exception:
        return {"path": str(path.relative_to(PROJECT)), "sha256": sha(path), "parse_error": True}
    cli = parse_args(text, tree)
    blob = (str(path.relative_to(PROJECT)) + "\n" + text).lower()
    roles = [role for role, hints in ROLE_HINTS.items() if any(h in blob for h in hints)]
    output_surface = any(
        any(h in ((arg.get("dest") or "") + " " + " ".join(arg.get("options") or [])).lower() for h in ("output", "artifact", "result", "report", "cache"))
        for arg in cli
    ) or any(
        cname(call.func).endswith(("write_text", "dump", "dumps"))
        for call in ast.walk(tree) if isinstance(call, ast.Call)
    )
    return {
        "path": str(path.relative_to(PROJECT)),
        "sha256": sha(path),
        "parse_error": False,
        "roles": roles,
        "keys": sorted(keys(tree)),
        "cli": cli,
        "output_surface": output_surface,
        "safe": not any(x in text for x in FORBIDDEN),
        "forbidden_hits": [x for x in FORBIDDEN if x in text],
    }

def consumer_contract() -> dict[str, Any]:
    text = PRIMARY.read_text(encoding="utf-8", errors="ignore")
    tree = ast.parse(text)
    cli = parse_args(text, tree)
    option_map = {
        "portfolio": "--portfolio-artifact",
        "monomer_gate": "--monomer-gate-artifact",
        "validity_gate": "--validity-gate-artifact",
        "interface_evidence": "--interface-evidence-artifact",
    }
    out = {}
    for role, option in option_map.items():
        arg = next((a for a in cli if option in a["options"]), None)
        dest = arg["dest"] if arg else None
        role_keys = set()
        if dest:
            needle = f"args.{dest}"
            aliases = set()
            assignments = {}
            for node in ast.walk(tree):
                if isinstance(node, ast.Assign) and len(node.targets) == 1 and isinstance(node.targets[0], ast.Name):
                    assignments[node.targets[0].id] = node.value
            for var, expr in assignments.items():
                if needle in seg(text, expr):
                    aliases.add(var)
            changed = True
            while changed:
                changed = False
                for var, expr in assignments.items():
                    if var in aliases: continue
                    names = {n.id for n in ast.walk(expr) if isinstance(n, ast.Name)}
                    if names & aliases:
                        aliases.add(var); changed = True
            for node in ast.walk(tree):
                if isinstance(node, ast.Subscript) and isinstance(node.value, ast.Name) and node.value.id in aliases:
                    value = lit(node.slice)
                    if value: role_keys.add(value)
                elif isinstance(node, ast.Call) and isinstance(node.func, ast.Attribute):
                    if isinstance(node.func.value, ast.Name) and node.func.value.id in aliases and node.func.attr == "get" and node.args:
                        value = lit(node.args[0])
                        if value: role_keys.add(value)
        out[role] = {"option": option, "dest": dest, "keys": sorted(role_keys)}
    return out

def tests_for(p: dict[str, Any]) -> list[str]:
    root = PROJECT / "tests"
    if not root.exists(): return []
    stem = Path(p["path"]).stem
    hits = []
    for test in root.rglob("*.py"):
        text = test.read_text(encoding="utf-8", errors="ignore")
        if stem in text or any(h in text.lower() for role in p["roles"] for h in ROLE_HINTS[role]):
            hits.append(str(test.relative_to(PROJECT)))
    return hits[:30]

def historical_refs(path: Path) -> list[str]:
    roots = [PROJECT/"scripts", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x")]
    basename = path.name
    hits = []
    scanned = 0
    for root in roots:
        if not root.exists(): continue
        for p in root.rglob("*"):
            if scanned > 2500: break
            scanned += 1
            try:
                if not p.is_file() or p.resolve() == path.resolve() or p.stat().st_size > 2_000_000:
                    continue
            except Exception:
                continue
            if p.suffix.lower() not in {".sh",".py",".txt",".md",".log",".json"}: continue
            try: text = p.read_text(encoding="utf-8", errors="ignore")
            except Exception: continue
            if basename in text:
                hits.append(str(p.resolve()))
    return hits[:40]

def artifact_refs(role: str) -> list[str]:
    roots = [PROJECT/"cache", PROJECT/"runs", PROJECT/"outputs", Path("/tmp/a_x")]
    hits = []
    scanned = 0
    for root in roots:
        if not root.exists(): continue
        for p in root.rglob("*.json"):
            if scanned > 2000: break
            scanned += 1
            low = str(p).lower()
            if any(h.replace("-","_") in low for h in ROLE_HINTS[role]):
                hits.append(str(p.resolve()))
    return hits[:40]

# Preconditions
r43, legacy, runtime, entry, corrected, esmfold, workplan, preexec, mincfg = (
    load(R43), load(LEGACY), load(RUNTIME), load(ENTRY), load(CORRECTED),
    load(ESMFOLD), load(WORKPLAN), load(PREEXEC), load(MINCFG)
)
if r43.get("status") != "PASS": raise AuditError("R43_NOT_PASS")
for k in ("legacy_file_artifact_invocation_contract_bound","static_terminal_dependencies_bound","resident_client_factory_bound","post_esmfold_downstream_adapter_bound"):
    if r43.get(k) is not True: raise AuditError(f"R43_REQUIRED_FALSE:{k}")
for k in ("legacy_file_artifact_invocation_executed","dynamic_artifact_producers_bound","resident_client_started","real_terminal_execution_allowed","first_real_smoke_allowed"):
    if r43.get(k) is not False: raise AuditError(f"R43_EXPECTED_FALSE:{k}")
for path, expected, label in (
    (LEGACY,legacy_sha,"LEGACY"),(RUNTIME,runtime_sha,"RUNTIME"),(ENTRY,entry_sha,"ENTRY"),
    (CORRECTED,corrected_sha,"CORRECTED"),(ESMFOLD,esmfold_sha,"ESMFOLD"),(WORKPLAN,workplan_sha,"WORKPLAN"),
    (PREEXEC,preexec_sha,"PREEXEC"),(MINCFG,mincfg_sha,"MINCFG"),(ENTRYPOINT,entrypoint_sha,"ENTRYPOINT"),
    (POST,post_sha,"POST"),(PRIMARY,primary_sha,"PRIMARY"),
):
    if sha(path) != expected: raise AuditError(f"{label}_SHA_DIFFERS")
if legacy.get("contract") != "controlled-terminal-only-legacy-file-artifact-invocation-authority-v1": raise AuditError("LEGACY_CONTRACT_DIFFERS")
if legacy.get("static_terminal_dependencies_ready") is not True: raise AuditError("LEGACY_STATIC_NOT_READY")
if runtime.get("contract") != "controlled-terminal-only-runtime-binding-contract-v1": raise AuditError("RUNTIME_CONTRACT_DIFFERS")
if entry.get("production_execution_allowed_yet") is not False: raise AuditError("ENTRY_ALREADY_EXECUTING")
if corrected.get("execution_allowed_yet") is not False: raise AuditError("CORRECTED_ALREADY_EXECUTING")
if esmfold.get("contract") != "esmfold-resident-worker-authority-v3": raise AuditError("ESMFOLD_CONTRACT_DIFFERS")
if mincfg.get("learning_cycle_config_allowed") is not False: raise AuditError("MINCFG_LEARNING_CYCLE_ALLOWED")
if not isinstance(workplan.get("candidates"), list) or len(workplan["candidates"]) != 41: raise AuditError("WORKPLAN_COUNT_DIFFERS")

consumer = consumer_contract()

files = []
for root in (PROJECT/"scripts/data", PROJECT/"scripts/run", PROJECT/"src/foldbindrl"):
    for p in root.rglob("*.py"):
        files.append(p.resolve())
profiles = {p["path"]: p for p in (profile(path) for path in files) if not p.get("parse_error")}

ranked, selected = {}, {}
for role in ROLES:
    ckeys = set(consumer[role]["keys"])
    candidates = []
    for p in profiles.values():
        path_low = p["path"].lower()
        filename_match = any(h.replace("-","_") in path_low for h in ROLE_HINTS[role])
        role_match = role in p["roles"]
        overlap = sorted(ckeys & set(p["keys"]))
        if not (filename_match or role_match or overlap): continue
        score = (30 if filename_match else 0) + (18 if role_match else 0) + min(len(overlap),10)*4 + (10 if p["output_surface"] else 0) + (5 if p["safe"] else -40)
        if p["path"] == PRIMARY_REL: score -= 100
        rec = {
            "path": p["path"], "source_sha256": p["sha256"], "score": score,
            "filename_match": filename_match, "role_match": role_match,
            "schema_overlap": overlap, "safe": p["safe"], "forbidden_hits": p["forbidden_hits"],
            "cli": p["cli"], "test_evidence": tests_for(p),
        }
        if score > 0: candidates.append(rec)
    candidates.sort(key=lambda x:(-x["score"],-int(x["safe"]),-len(x["schema_overlap"]),x["path"]))
    ranked[role] = candidates[:40]
    chosen = None
    if candidates:
        top = candidates[0]
        ties = [x for x in candidates if (x["score"],x["safe"],len(x["schema_overlap"])) == (top["score"],top["safe"],len(top["schema_overlap"]))]
        if len(ties) == 1 and top["safe"]: chosen = top
    selected[role] = chosen

def dep_audit(role: str, rec: dict[str, Any] | None) -> dict[str, Any] | None:
    if rec is None: return None
    deps, unresolved = [], []
    for arg in rec["cli"]:
        option = opt(arg)
        blob = " ".join([option or "",arg.get("dest") or "",arg.get("default") or "",arg.get("text") or ""]).lower()
        resolution = None
        if any(x in blob for x in ("output","result","report","cache-out","out-dir","outdir")):
            resolution = "RUNTIME_OUTPUT"
        if resolution is None:
            for other in ROLES:
                if other == role: continue
                if any(h in blob for h in ROLE_HINTS[other]) and selected.get(other):
                    resolution = f"SELECTED_PRODUCER_OUTPUT:{other}"; break
        if resolution is None:
            if any(h in blob for h in BASE_HINTS["resident_pdb"]): resolution = "R41_RESIDENT_PDB_HANDOFF"
            elif any(h in blob for h in BASE_HINTS["workplan"]): resolution = "R43_REAL_WORKPLAN"
            elif any(h in blob for h in BASE_HINTS["static"]): resolution = "R42_FROZEN_STATIC_DEPENDENCY"
            elif any(h in blob for h in BASE_HINTS["project"]): resolution = "PROJECT_ROOT"
            elif not arg["required"]: resolution = "OPTIONAL"
        item = {"option":option,"dest":arg.get("dest"),"required":arg["required"],"resolution":resolution}
        deps.append(item)
        if arg["required"] and resolution is None: unresolved.append(item)
    return {"dependencies":deps,"unresolved_required":unresolved}

deps = {role: dep_audit(role, selected[role]) for role in ROLES}
graph = []
for role, audit in deps.items():
    if audit is None: continue
    for item in audit["dependencies"]:
        r = item["resolution"]
        if isinstance(r,str) and r.startswith("SELECTED_PRODUCER_OUTPUT:"):
            graph.append({"from":r.split(":",1)[1],"to":role,"option":item["option"]})
        elif r in {"R41_RESIDENT_PDB_HANDOFF","R43_REAL_WORKPLAN","R42_FROZEN_STATIC_DEPENDENCY","PROJECT_ROOT"}:
            base = {"R41_RESIDENT_PDB_HANDOFF":"resident_pdb","R43_REAL_WORKPLAN":"real_workplan","R42_FROZEN_STATIC_DEPENDENCY":"static_dependency","PROJECT_ROOT":"project_root"}[r]
            graph.append({"from":base,"to":role,"option":item["option"]})

reachable = {"resident_pdb","real_workplan","static_dependency","project_root"}
changed = True
while changed:
    changed = False
    for edge in graph:
        if edge["from"] in reachable and edge["to"] not in reachable:
            reachable.add(edge["to"]); changed = True

hist, artifacts, evidence_ready = {}, {}, {}
for role in ROLES:
    rec = selected[role]
    hist[role] = historical_refs(PROJECT/rec["path"]) if rec else []
    artifacts[role] = artifact_refs(role)
    evidence_ready[role] = bool(rec and (rec["test_evidence"] or hist[role] or artifacts[role]))

blockers = []
for role in ROLES:
    if selected[role] is None: blockers.append(f"{role.upper()}_PRODUCER_NOT_UNIQUELY_RESOLVED")
    elif not selected[role]["safe"]: blockers.append(f"{role.upper()}_PRODUCER_NOT_SAFE")
    if deps[role] is not None and deps[role]["unresolved_required"]: blockers.append(f"{role.upper()}_PRODUCER_REQUIRED_INPUTS_UNRESOLVED")
if all(selected.values()) and not all(role in reachable for role in ROLES):
    blockers.append("DYNAMIC_PRODUCER_GRAPH_NOT_REACHABLE_FROM_RESIDENT_PDB_OR_FROZEN_BASES")
if all(selected.values()) and not all(evidence_ready.values()):
    blockers.append("ONE_OR_MORE_SELECTED_PRODUCERS_LACK_TEST_HISTORICAL_OR_ARTIFACT_EVIDENCE")

ready = len(blockers) == 0
auth_created = False
auth_path = auth_sha = fingerprint = None

if ready:
    core = {
        "contract": AUTH_CONTRACT,
        "legacy_invocation_authority_sha256": legacy_sha,
        "runtime_binding_authority_sha256": runtime_sha,
        "entrypoint_contract_authority_sha256": entry_sha,
        "corrected_binding_authority_sha256": corrected_sha,
        "esmfold_resident_worker_authority_sha256": esmfold_sha,
        "real_workplan_sha256": workplan_sha,
        "r43_entrypoint_sha256": entrypoint_sha,
        "r43_post_esmfold_adapter_sha256": post_sha,
        "primary_terminal_evaluator_source": PRIMARY_REL,
        "primary_terminal_evaluator_source_sha256": primary_sha,
        "consumer_artifact_contract": consumer,
        "selected_producers": selected,
        "producer_dependencies": deps,
        "producer_graph_edges": graph,
        "producer_graph_reachable_nodes": sorted(reachable),
        "historical_reference_evidence": hist,
        "real_artifact_evidence": artifacts,
        "dynamic_artifact_producer_chain_ready": True,
        "dynamic_artifact_producers_bound_yet": False,
        "real_terminal_execution_allowed_yet": False,
        "first_real_smoke_allowed_yet": False,
        "next": "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_EXACT_DYNAMIC_ARTIFACT_PRODUCER_CHAIN_WITH_NONEXECUTING_TESTS",
    }
    fingerprint = hashlib.sha256(canonical(core)).hexdigest()
    doc = {**core, "contract_fingerprint": fingerprint}
    raw = canonical(doc)
    auth_sha = hashlib.sha256(raw).hexdigest()
    outdir = PROJECT/"cache/controlled_terminal_only_dynamic_artifact_producer_authorities"
    outdir.mkdir(parents=True, exist_ok=True)
    auth_path = outdir/f"{auth_sha}.json"
    if auth_path.exists():
        if auth_path.read_bytes() != raw: raise AuditError("DYNAMIC_AUTH_CONTENT_ADDRESS_COLLISION")
    else:
        tmp = outdir/f".{auth_sha}.tmp.{os.getpid()}"
        tmp.write_bytes(raw)
        if sha(tmp) != auth_sha: raise AuditError("DYNAMIC_AUTH_TEMP_SHA_DIFFERS")
        os.replace(tmp,auth_path); auth_created=True
    if sha(auth_path) != auth_sha: raise AuditError("DYNAMIC_AUTH_FINAL_SHA_DIFFERS")

classification = (
    "R43_EXACT_LEGACY_ARGV_BINDING_PRESERVED_ALL_FOUR_DYNAMIC_ARTIFACT_PRODUCERS_UNIQUELY_RESOLVED_SAFE_AND_REACHABLE_DYNAMIC_PRODUCER_AUTHORITY_FROZEN_READY_FOR_R45_NONEXECUTING_BINDING"
    if ready else
    "R43_EXACT_LEGACY_ARGV_BINDING_PRESERVED_DYNAMIC_ARTIFACT_PRODUCER_AUDIT_COMPLETED_BUT_FOCUSED_PRODUCER_DEPENDENCY_OR_REACHABILITY_BLOCKERS_REMAIN"
)
next_stage = (
    "120F30E_R9F_C3_R8C13_R45_BACKUP_AND_BIND_EXACT_DYNAMIC_ARTIFACT_PRODUCER_CHAIN_WITH_NONEXECUTING_TESTS"
    if ready else
    "120F30E_R9F_C3_R8C13_R44_R1_AUDIT_REMAINING_EXACT_DYNAMIC_ARTIFACT_PRODUCER_CHAIN_BLOCKERS"
)

result = {
    "stage":"120F30E_R9F_C3_R8C13_R44","status":"PASS","classification":classification,
    "r43_validated":True,
    "legacy_invocation_authority_sha256":legacy_sha,
    "runtime_binding_authority_sha256":runtime_sha,
    "entrypoint_contract_authority_sha256":entry_sha,
    "corrected_binding_authority_sha256":corrected_sha,
    "esmfold_resident_worker_authority_sha256":esmfold_sha,
    "real_workplan_sha256":workplan_sha,
    "r43_entrypoint_sha256":entrypoint_sha,
    "r43_post_esmfold_adapter_sha256":post_sha,
    "scanned_python_file_count":len(files),
    "consumer_artifact_contract":consumer,
    "selected_producers":selected,"ranked_candidates":ranked,
    "producer_dependencies":deps,"producer_graph_edges":graph,
    "producer_graph_reachable_nodes":sorted(reachable),
    "historical_reference_evidence":hist,"real_artifact_evidence":artifacts,
    "role_evidence_ready":evidence_ready,
    "dynamic_producer_chain_ready":ready,"blockers":blockers,
    "dynamic_producer_authority_contract":AUTH_CONTRACT if ready else None,
    "dynamic_producer_fingerprint":fingerprint,
    "dynamic_producer_authority_sha256":auth_sha,
    "dynamic_producer_authority_path":str(auth_path) if auth_path else None,
    "dynamic_producer_authority_created":auth_created,
    "dynamic_artifact_producers_bound":False,
    "real_terminal_execution_allowed":False,"first_real_smoke_allowed":False,
    "cache_modified":auth_created,"source_modified":False,"gpu_used":False,
    "esmfold_model_loaded":False,"esmfold_inference_executed":False,
    "boltz_model_loaded":False,"boltz_inference_executed":False,
    "terminal_evaluation_started":False,"mcts_used":False,
    "native_backup_started":False,"training_started":False,"promotion_started":False,
    "checkpoint_modified":False,"registry_modified":False,"replay_modified":False,
    "ledger_modified":False,"wave2_modified":False,
    "terminal_reward_thresholds_modified":False,"promotion_thresholds_modified":False,
    "next":next_stage,
}
REPORT.write_text(json.dumps(result,indent=2,sort_keys=True,default=str)+"\n",encoding="utf-8")

def path_of(role):
    return selected[role]["path"] if selected[role] else ""
def sha_of(role):
    return selected[role]["source_sha256"] if selected[role] else ""

DETAILS.write_text("\n".join([
    f"CLASSIFICATION={classification}",
    "R43_VALIDATED=true",
    f"LEGACY_INVOCATION_AUTHORITY_SHA256={legacy_sha}",
    f"RUNTIME_BINDING_AUTHORITY_SHA256={runtime_sha}",
    f"ENTRYPOINT_CONTRACT_AUTHORITY_SHA256={entry_sha}",
    f"CORRECTED_BINDING_AUTHORITY_SHA256={corrected_sha}",
    f"ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256={esmfold_sha}",
    f"REAL_WORKPLAN_SHA256={workplan_sha}",
    f"R43_ENTRYPOINT_SHA256={entrypoint_sha}",
    f"R43_POST_ESMFOLD_ADAPTER_SHA256={post_sha}",
    f"SCANNED_PYTHON_FILE_COUNT={len(files)}",
    f"PORTFOLIO_PRODUCER={path_of('portfolio')}",
    f"PORTFOLIO_PRODUCER_SHA256={sha_of('portfolio')}",
    f"MONOMER_GATE_PRODUCER={path_of('monomer_gate')}",
    f"MONOMER_GATE_PRODUCER_SHA256={sha_of('monomer_gate')}",
    f"VALIDITY_GATE_PRODUCER={path_of('validity_gate')}",
    f"VALIDITY_GATE_PRODUCER_SHA256={sha_of('validity_gate')}",
    f"INTERFACE_EVIDENCE_PRODUCER={path_of('interface_evidence')}",
    f"INTERFACE_EVIDENCE_PRODUCER_SHA256={sha_of('interface_evidence')}",
    f"ALL_PRODUCER_ROLES_REACHABLE={'true' if all(role in reachable for role in ROLES) else 'false'}",
    f"ALL_PRODUCER_EVIDENCE_READY={'true' if all(evidence_ready.values()) else 'false'}",
    "PRODUCER_GRAPH_REACHABLE_NODES="+json.dumps(sorted(reachable),separators=(",",":")),
    f"DYNAMIC_PRODUCER_CHAIN_READY={'true' if ready else 'false'}",
    "BLOCKERS="+json.dumps(blockers,separators=(",",":")),
    f"DYNAMIC_PRODUCER_AUTHORITY_CONTRACT={AUTH_CONTRACT if ready else ''}",
    f"DYNAMIC_PRODUCER_FINGERPRINT={fingerprint or ''}",
    f"DYNAMIC_PRODUCER_AUTHORITY_SHA256={auth_sha or ''}",
    f"DYNAMIC_PRODUCER_AUTHORITY={str(auth_path) if auth_path else ''}",
    f"DYNAMIC_PRODUCER_AUTHORITY_CREATED={'true' if auth_created else 'false'}",
    "DYNAMIC_ARTIFACT_PRODUCERS_BOUND=false",
    "REAL_TERMINAL_EXECUTION_ALLOWED=false",
    "FIRST_REAL_SMOKE_ALLOWED=false",
    f"CACHE_MODIFIED={'true' if auth_created else 'false'}",
    "SOURCE_MODIFIED=false","GPU_USED=false",
    "ESMFOLD_MODEL_LOADED=false","ESMFOLD_INFERENCE_EXECUTED=false",
    "BOLTZ_MODEL_LOADED=false","BOLTZ_INFERENCE_EXECUTED=false",
    "TERMINAL_EVALUATION_STARTED=false","MCTS_USED=false",
    "NATIVE_BACKUP_STARTED=false","TRAINING_STARTED=false","PROMOTION_STARTED=false",
    "CHECKPOINT_MODIFIED=false","REGISTRY_MODIFIED=false","REPLAY_MODIFIED=false",
    "LEDGER_MODIFIED=false","WAVE2_MODIFIED=false",
    "TERMINAL_REWARD_THRESHOLDS_MODIFIED=false","PROMOTION_THRESHOLDS_MODIFIED=false",
    f"NEXT={next_stage}",
])+"\n",encoding="utf-8")

EXCERPTS.write_text(
    "######## CONSUMER CONTRACT ########\n"+json.dumps(consumer,indent=2,sort_keys=True)+"\n\n"
    "######## SELECTED PRODUCERS ########\n"+json.dumps(selected,indent=2,sort_keys=True,default=str)+"\n\n"
    "######## PRODUCER DEPENDENCIES ########\n"+json.dumps(deps,indent=2,sort_keys=True,default=str)+"\n\n"
    "######## PRODUCER GRAPH ########\n"+json.dumps({"edges":graph,"reachable":sorted(reachable)},indent=2,sort_keys=True)+"\n\n"
    "######## RANKED CANDIDATES ########\n"+json.dumps(ranked,indent=2,sort_keys=True,default=str)+"\n\n"
    "######## HISTORICAL REFERENCES ########\n"+json.dumps(hist,indent=2,sort_keys=True)+"\n\n"
    "######## ARTIFACT REFERENCES ########\n"+json.dumps(artifacts,indent=2,sort_keys=True)+"\n",
    encoding="utf-8",
)
PY

if [ "$rc" -ne 0 ]; then
  echo "===== R8C13_R44 FAILURE ====="
  tail -700 "$LOG"
  fail "$rc" "DYNAMIC_ARTIFACT_PRODUCER_CHAIN_AUDIT_FAILED"
fi

grep -E \
'^(CLASSIFICATION|R43_VALIDATED|LEGACY_INVOCATION_AUTHORITY_SHA256|RUNTIME_BINDING_AUTHORITY_SHA256|ENTRYPOINT_CONTRACT_AUTHORITY_SHA256|CORRECTED_BINDING_AUTHORITY_SHA256|ESMFOLD_RESIDENT_WORKER_AUTHORITY_SHA256|REAL_WORKPLAN_SHA256|R43_ENTRYPOINT_SHA256|R43_POST_ESMFOLD_ADAPTER_SHA256|SCANNED_PYTHON_FILE_COUNT|PORTFOLIO_PRODUCER|PORTFOLIO_PRODUCER_SHA256|MONOMER_GATE_PRODUCER|MONOMER_GATE_PRODUCER_SHA256|VALIDITY_GATE_PRODUCER|VALIDITY_GATE_PRODUCER_SHA256|INTERFACE_EVIDENCE_PRODUCER|INTERFACE_EVIDENCE_PRODUCER_SHA256|ALL_PRODUCER_ROLES_REACHABLE|ALL_PRODUCER_EVIDENCE_READY|PRODUCER_GRAPH_REACHABLE_NODES|DYNAMIC_PRODUCER_CHAIN_READY|BLOCKERS|DYNAMIC_PRODUCER_AUTHORITY_CONTRACT|DYNAMIC_PRODUCER_FINGERPRINT|DYNAMIC_PRODUCER_AUTHORITY_SHA256|DYNAMIC_PRODUCER_AUTHORITY|DYNAMIC_PRODUCER_AUTHORITY_CREATED|DYNAMIC_ARTIFACT_PRODUCERS_BOUND|REAL_TERMINAL_EXECUTION_ALLOWED|FIRST_REAL_SMOKE_ALLOWED|CACHE_MODIFIED|SOURCE_MODIFIED|GPU_USED|ESMFOLD_MODEL_LOADED|ESMFOLD_INFERENCE_EXECUTED|BOLTZ_MODEL_LOADED|BOLTZ_INFERENCE_EXECUTED|TERMINAL_EVALUATION_STARTED|MCTS_USED|NATIVE_BACKUP_STARTED|TRAINING_STARTED|PROMOTION_STARTED|CHECKPOINT_MODIFIED|REGISTRY_MODIFIED|REPLAY_MODIFIED|LEDGER_MODIFIED|WAVE2_MODIFIED|TERMINAL_REWARD_THRESHOLDS_MODIFIED|PROMOTION_THRESHOLDS_MODIFIED|NEXT)=' \
"$DETAILS"

echo "STAGE_${STAGE}_STATUS=PASS"
echo "REPORT=${REPORT}"
echo "DETAILS=${DETAILS}"
echo "LOG=${LOG}"
echo "EXCERPTS=${EXCERPTS}"
