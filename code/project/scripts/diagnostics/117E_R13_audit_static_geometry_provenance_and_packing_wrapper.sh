#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R13
# Static Geometry Provenance + Simultaneous Packing Wrapper Audit
#
# 目的
# ----
# Stage 117E-R12 已确认：
# - production MCTS 尚未接入 runtime rotamer/packing；
# - 动态 sample 只有 CA 坐标和 target anchors；
# - 显式 rotamer screen 需要 receptor heavy atoms + scaffold backbone N/CA/C；
# - Stage03 CLI 没有显式 receptor path；
# - R12 对 simultaneous packing 的检测可能因为使用 CollectionBuilder 包装器而出现 false negative。
#
# 本阶段只读，精确回答两个问题：
#
# 1) SimultaneousPackingCollectionBuilder 是否内部调用
#    SimultaneousSidechainPacker.pack_context()？
#
# 2) Stage03 已有输入（workplan/context/field/scaffold-root/project-root）
#    是否已经包含足够 provenance（来源信息）来解析 receptor structure，
#    以及 scaffold N/CA/C 是否可由 scaffold-root + static relative_path 重建？
#
# 不执行 GPU / ESMFold / Boltz / PyRosetta，不修改 production 代码。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r13_static_geometry_provenance_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

REQUIRED_FILES=(
  "$PROJECT/src/foldbindrl/rotamer_library/simultaneous_packing.py"
  "$PROJECT/scripts/data/pack_simultaneous_sidechains.py"
  "$PROJECT/scripts/data/execute_rotamer_screen_shard.py"
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
  "$PROJECT/configs/targets/pdl1_generic_v1.yaml"
  "$CYCLE/state.json"
)

for REQUIRED in "${REQUIRED_FILES[@]}"; do
  if [ ! -s "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" >> "$REPORT/preflight_errors.txt"
fi

if [ "$STATUS" = PASS ]; then

"$PYTHON" - "$PROJECT" "$CYCLE" "$REPORT" <<'PY' \
  > "$REPORT/audit_stdout.log" \
  2> "$REPORT/audit_stderr.log"

from __future__ import annotations

import ast
import json
import re
import sys
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
cycle = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")

def rel(path: Path) -> str:
    try:
        return str(path.resolve().relative_to(project))
    except Exception:
        return str(path)

def load_json(path: Path) -> Any:
    return json.loads(path.read_text(encoding="utf-8"))

state = load_json(cycle / "state.json")
step = state.get("steps", {}).get("03_gpu3_mcts_search", {})
command = step.get("command", [])
if not isinstance(command, list):
    raise RuntimeError("Stage03 command is invalid")

stage03_args: dict[str, str] = {}
i = 0
while i < len(command):
    token = str(command[i])
    if token.startswith("--") and i + 1 < len(command):
        value = str(command[i + 1])
        if not value.startswith("--"):
            stage03_args[token] = value
            i += 2
            continue
    i += 1

def resolve_arg(name: str) -> Path | None:
    value = stage03_args.get(name)
    if value is None:
        return None
    p = Path(value)
    if not p.is_absolute():
        p = project / p
    return p.resolve()

artifact_paths = {
    "workplan": resolve_arg("--workplan"),
    "context_artifact": resolve_arg("--context-artifact"),
    "verified_context_artifact": resolve_arg("--verified-context-artifact"),
    "packing_root_artifact": resolve_arg("--packing-root-artifact"),
    "packing_feature_artifact": resolve_arg("--packing-feature-artifact"),
    "field_artifact": resolve_arg("--field-artifact"),
    "scaffold_root": resolve_arg("--scaffold-root"),
}

artifact_docs: dict[str, Any] = {}
for name, path in artifact_paths.items():
    if path is None or name == "scaffold_root":
        continue
    if not path.is_file():
        raise RuntimeError(f"Stage03 artifact missing: {name}={path}")
    try:
        artifact_docs[name] = load_json(path)
    except json.JSONDecodeError:
        artifact_docs[name] = {"_non_json": True, "_path": str(path)}

# ------------------------------------------------------------
# A. Confirm simultaneous packing wrapper semantics.
# ------------------------------------------------------------
packing_file = project / "src/foldbindrl/rotamer_library/simultaneous_packing.py"
packing_src = read(packing_file)
packing_lines = packing_src.splitlines()
packing_tree = ast.parse(packing_src, filename=str(packing_file))

collection_builder = None
packer_class = None
for node in packing_tree.body:
    if isinstance(node, ast.ClassDef) and node.name == "SimultaneousPackingCollectionBuilder":
        collection_builder = node
    if isinstance(node, ast.ClassDef) and node.name == "SimultaneousSidechainPacker":
        packer_class = node

def node_source(node: ast.AST | None) -> str:
    if node is None:
        return ""
    start = getattr(node, "lineno", 1)
    end = getattr(node, "end_lineno", start)
    return "\n".join(
        f"{i:5d}: {packing_lines[i-1]}"
        for i in range(start, end + 1)
    )

collection_builder_src = node_source(collection_builder)
packer_src = node_source(packer_class)

wrapper_instantiates_packer = bool(
    re.search(r"SimultaneousSidechainPacker\s*\(", collection_builder_src)
)
wrapper_calls_pack_context = bool(
    re.search(r"\.pack_context\s*\(", collection_builder_src)
)
packer_has_pack_context = bool(
    re.search(r"def\s+pack_context\s*\(", packer_src)
)

packing_wrapper_confirmed = (
    collection_builder is not None
    and packer_class is not None
    and wrapper_instantiates_packer
    and wrapper_calls_pack_context
    and packer_has_pack_context
)

# ------------------------------------------------------------
# B. Inspect existing batch rotamer screen static-geometry assembly.
# ------------------------------------------------------------
screen_cli = project / "scripts/data/execute_rotamer_screen_shard.py"
screen_src = read(screen_cli)
screen_lines = screen_src.splitlines()

screen_relevant_patterns = (
    "StructureLoader",
    "receptor",
    "HeavyAtom",
    "scaffold_backbone",
    "backbone",
    "n_xyz",
    "ca_xyz",
    "c_xyz",
    "target_manifest",
    "structure_path",
    "relative_path",
    "field_artifact",
    "scaffold_root",
)

screen_hits = []
for lineno, line in enumerate(screen_lines, start=1):
    if any(pattern.lower() in line.lower() for pattern in screen_relevant_patterns):
        screen_hits.append(f"{lineno:5d}: {line}")

batch_screen_uses_structure_loader = "StructureLoader" in screen_src
batch_screen_builds_receptor_atoms = bool(
    re.search(r"receptor_atoms\s*=\s*\[\]", screen_src)
) and "HeavyAtom(" in screen_src
batch_screen_builds_scaffold_backbone = "scaffold_backbone" in screen_src
batch_screen_extracts_n_ca_c = all(
    token in screen_src for token in ("n_xyz", "ca_xyz", "c_xyz")
)

# Extract parser argument names from batch screen.
batch_screen_arg_names = sorted(set(
    re.findall(r'add_argument\(\s*["\'](--[^"\']+)["\']', screen_src)
))

# ------------------------------------------------------------
# C. Search Stage03 artifacts/config for receptor/path provenance.
# ------------------------------------------------------------
PATH_SUFFIXES = (".pdb", ".cif", ".mmcif", ".ent")
receptor_key_hits: list[dict[str, Any]] = []
path_value_hits: list[dict[str, Any]] = []
scaffold_provenance_hits: list[dict[str, Any]] = []

def walk(obj: Any, prefix: str, source: str) -> None:
    if isinstance(obj, dict):
        for key, value in obj.items():
            kp = f"{prefix}.{key}" if prefix else str(key)
            low = str(key).lower()

            if "receptor" in low or (
                "structure" in low and any(x in low for x in ("path", "file", "source"))
            ):
                receptor_key_hits.append({
                    "source": source,
                    "key_path": kp,
                    "value": value if isinstance(value, (str, int, float, bool, type(None))) else type(value).__name__,
                })

            if low in {
                "relative_path",
                "structure_sha256",
                "scaffold_static_id",
                "scaffold_id",
                "chain_id",
            }:
                scaffold_provenance_hits.append({
                    "source": source,
                    "key_path": kp,
                    "value": value if isinstance(value, (str, int, float, bool, type(None))) else type(value).__name__,
                })

            walk(value, kp, source)

    elif isinstance(obj, list):
        for idx, value in enumerate(obj[:200]):
            walk(value, f"{prefix}[{idx}]", source)

    elif isinstance(obj, str):
        low = obj.lower()
        if low.endswith(PATH_SUFFIXES):
            path_value_hits.append({
                "source": source,
                "key_path": prefix,
                "value": obj,
            })

for name, doc in artifact_docs.items():
    walk(doc, "", name)

# Target config is text/yaml; inspect lines without importing YAML dependency.
target_cfg = project / "configs/targets/pdl1_generic_v1.yaml"
target_cfg_src = read(target_cfg)
target_cfg_hits = []
for lineno, line in enumerate(target_cfg_src.splitlines(), start=1):
    lower = line.lower()
    if (
        "receptor" in lower
        or "structure" in lower
        or any(suffix in lower for suffix in PATH_SUFFIXES)
    ):
        target_cfg_hits.append(f"{lineno:5d}: {line}")

target_config_has_receptor_path_literal = any(
    suffix in target_cfg_src.lower() for suffix in PATH_SUFFIXES
)

# Resolve path-like values to actual files where possible.
resolved_structure_paths: list[dict[str, Any]] = []
for hit in path_value_hits:
    raw = Path(str(hit["value"]))
    candidates = [raw] if raw.is_absolute() else [
        project / raw,
        project / "resources" / raw,
    ]
    for candidate in candidates:
        candidate = candidate.resolve()
        if candidate.is_file():
            resolved_structure_paths.append({
                **hit,
                "resolved_path": str(candidate),
            })
            break

# Detect receptor-specific resolved paths.
resolved_receptor_paths = [
    value for value in resolved_structure_paths
    if "receptor" in str(value["key_path"]).lower()
    or "receptor" in str(value["source"]).lower()
]

# ------------------------------------------------------------
# D. Confirm scaffold static provenance is sufficient for N/CA/C reload.
# ------------------------------------------------------------
context_doc = artifact_docs.get("context_artifact", {})
scaffolds = context_doc.get("scaffolds") if isinstance(context_doc, dict) else None

scaffold_static_count = 0
scaffold_relative_path_count = 0
scaffold_structure_sha_count = 0
scaffold_chain_count = 0
resolvable_scaffold_structure_count = 0
scaffold_root = artifact_paths.get("scaffold_root")

if isinstance(scaffolds, list):
    scaffold_static_count = len(scaffolds)
    for value in scaffolds:
        if not isinstance(value, dict):
            continue
        if value.get("relative_path") is not None:
            scaffold_relative_path_count += 1
        if value.get("structure_sha256") is not None:
            scaffold_structure_sha_count += 1
        if value.get("chain_id") is not None:
            scaffold_chain_count += 1

        rel_path = value.get("relative_path")
        if scaffold_root is not None and rel_path:
            candidate = (scaffold_root / str(rel_path)).resolve()
            try:
                safe = candidate.is_relative_to(scaffold_root)
            except AttributeError:
                safe = str(candidate).startswith(str(scaffold_root))
            if safe and candidate.is_file():
                resolvable_scaffold_structure_count += 1

scaffold_geometry_provenance_ready = (
    scaffold_static_count > 0
    and scaffold_relative_path_count == scaffold_static_count
    and scaffold_structure_sha_count == scaffold_static_count
    and scaffold_chain_count == scaffold_static_count
    and resolvable_scaffold_structure_count == scaffold_static_count
)

# ------------------------------------------------------------
# E. Search for existing receptor resolver / manifest loader in src.
# ------------------------------------------------------------
resolver_candidates = []
for path in sorted((project / "src/foldbindrl").rglob("*.py")):
    source = read(path)
    if not (
        re.search(r"receptor", source, re.I)
        and re.search(r"(path|manifest|structure|resolve|load)", source, re.I)
    ):
        continue

    lines = source.splitlines()
    tree = ast.parse(source, filename=str(path))
    for node in tree.body:
        nodes = []
        if isinstance(node, ast.ClassDef):
            nodes.extend(
                child for child in node.body
                if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef))
            )
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            nodes.append(node)

        for child in nodes:
            start = child.lineno
            end = getattr(child, "end_lineno", start)
            snippet = "\n".join(lines[start - 1:end])
            if re.search(r"receptor", snippet, re.I) and re.search(
                r"(path|manifest|structure|resolve|load)", snippet, re.I
            ):
                resolver_candidates.append({
                    "file": rel(path),
                    "class": node.name if isinstance(node, ast.ClassDef) else None,
                    "name": child.name,
                    "line_start": start,
                    "line_end": end,
                })

# ------------------------------------------------------------
# F. Final classification.
# ------------------------------------------------------------
stage03_existing_receptor_provenance = bool(
    resolved_receptor_paths
    or target_config_has_receptor_path_literal
    or any(
        "receptor" in str(hit["key_path"]).lower()
        and isinstance(hit["value"], str)
        and any(suffix in str(hit["value"]).lower() for suffix in PATH_SUFFIXES)
        for hit in receptor_key_hits
    )
)

# We distinguish "provenance exists somewhere in project/config" from
# "already available through Stage03 inputs".
stage03_artifact_receptor_path_present = bool(resolved_receptor_paths)

if (
    packing_wrapper_confirmed
    and scaffold_geometry_provenance_ready
    and stage03_artifact_receptor_path_present
):
    classification = (
        "PACKER_WRAPPER_CONFIRMED_STATIC_GEOMETRY_RESOLVABLE_FROM_EXISTING_STAGE03_INPUTS"
    )
elif (
    packing_wrapper_confirmed
    and scaffold_geometry_provenance_ready
    and stage03_existing_receptor_provenance
):
    classification = (
        "PACKER_WRAPPER_CONFIRMED_RECEPTOR_RESOLVER_ADAPTER_REQUIRED"
    )
elif packing_wrapper_confirmed and scaffold_geometry_provenance_ready:
    classification = (
        "PACKER_WRAPPER_CONFIRMED_EXPLICIT_RECEPTOR_INPUT_REQUIRED"
    )
else:
    classification = (
        "PACKER_OR_SCAFFOLD_STATIC_GEOMETRY_PROVENANCE_UNRESOLVED"
    )

summary = {
    "status": "PASS",
    "classification": classification,
    "packing_wrapper_confirmed": packing_wrapper_confirmed,
    "wrapper_instantiates_packer": wrapper_instantiates_packer,
    "wrapper_calls_pack_context": wrapper_calls_pack_context,
    "packer_has_pack_context": packer_has_pack_context,
    "batch_screen_uses_structure_loader": batch_screen_uses_structure_loader,
    "batch_screen_builds_receptor_atoms": batch_screen_builds_receptor_atoms,
    "batch_screen_builds_scaffold_backbone": batch_screen_builds_scaffold_backbone,
    "batch_screen_extracts_n_ca_c": batch_screen_extracts_n_ca_c,
    "scaffold_geometry_provenance_ready": scaffold_geometry_provenance_ready,
    "scaffold_static_count": scaffold_static_count,
    "resolvable_scaffold_structure_count": resolvable_scaffold_structure_count,
    "stage03_artifact_receptor_path_present": stage03_artifact_receptor_path_present,
    "project_or_target_receptor_provenance_present": stage03_existing_receptor_provenance,
    "resolved_receptor_path_count": len(resolved_receptor_paths),
    "target_config_has_receptor_path_literal": target_config_has_receptor_path_literal,
    "resolver_candidate_count": len(resolver_candidates),
    "batch_screen_argument_names": batch_screen_arg_names,
}

(report / "summary.json").write_text(
    json.dumps(summary, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

(report / "artifact_provenance_hits.json").write_text(
    json.dumps({
        "receptor_key_hits": receptor_key_hits[:500],
        "path_value_hits": path_value_hits[:500],
        "resolved_structure_paths": resolved_structure_paths[:500],
        "resolved_receptor_paths": resolved_receptor_paths[:100],
        "scaffold_provenance_hits": scaffold_provenance_hits[:500],
        "target_config_hits": target_cfg_hits,
        "resolver_candidates": resolver_candidates[:200],
    }, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

with (report / "static_geometry_provenance.txt").open("w", encoding="utf-8") as h:
    h.write("=== SUMMARY ===\n")
    for key, value in summary.items():
        if key == "batch_screen_argument_names":
            h.write(f"{key}={json.dumps(value)}\n")
        else:
            h.write(f"{key}={value}\n")

    h.write("\n=== STAGE03 ARGUMENTS ===\n")
    for key in sorted(stage03_args):
        h.write(f"{key}={stage03_args[key]}\n")

    h.write("\n=== SCAFFOLD STATIC PROVENANCE ===\n")
    h.write(f"scaffold_static_count={scaffold_static_count}\n")
    h.write(f"relative_path_count={scaffold_relative_path_count}\n")
    h.write(f"structure_sha256_count={scaffold_structure_sha_count}\n")
    h.write(f"chain_id_count={scaffold_chain_count}\n")
    h.write(f"resolvable_scaffold_structure_count={resolvable_scaffold_structure_count}\n")

    h.write("\n=== TARGET CONFIG RECEPTOR HITS ===\n")
    for value in target_cfg_hits:
        h.write(value + "\n")

    h.write("\n=== RESOLVED RECEPTOR PATHS ===\n")
    for value in resolved_receptor_paths:
        h.write(json.dumps(value, ensure_ascii=False, sort_keys=True) + "\n")

    h.write("\n=== EXISTING RECEPTOR RESOLVER CANDIDATES ===\n")
    for value in resolver_candidates[:100]:
        h.write(json.dumps(value, ensure_ascii=False, sort_keys=True) + "\n")

with (report / "packing_wrapper_source.txt").open("w", encoding="utf-8") as h:
    h.write("=== SimultaneousPackingCollectionBuilder ===\n")
    h.write(collection_builder_src + "\n")
    h.write("\n=== SimultaneousSidechainPacker ===\n")
    h.write(packer_src + "\n")

with (report / "batch_static_geometry_assembly.txt").open("w", encoding="utf-8") as h:
    for value in screen_hits:
        h.write(value + "\n")

print(json.dumps({
    "status": "PASS",
    "classification": classification,
    "packing_wrapper_confirmed": packing_wrapper_confirmed,
    "scaffold_geometry_provenance_ready": scaffold_geometry_provenance_ready,
    "stage03_artifact_receptor_path_present": stage03_artifact_receptor_path_present,
    "project_or_target_receptor_provenance_present": stage03_existing_receptor_provenance,
    "resolved_receptor_path_count": len(resolved_receptor_paths),
}, ensure_ascii=False, sort_keys=True))
PY

  AUDIT_RC=$?
  if [ "$AUDIT_RC" -ne 0 ]; then
    STATUS=FAIL
  fi
fi

if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$REPORT/summary.json" <<'PY2' > "$REPORT/compact_values.txt" 2>/dev/null
import json, sys
x = json.load(open(sys.argv[1], encoding="utf-8"))
print("CLASSIFICATION=" + str(x["classification"]))
print("PACKING_WRAPPER_CONFIRMED=" + str(x["packing_wrapper_confirmed"]).lower())
print("WRAPPER_CALLS_PACK_CONTEXT=" + str(x["wrapper_calls_pack_context"]).lower())
print("BATCH_SCREEN_EXTRACTS_N_CA_C=" + str(x["batch_screen_extracts_n_ca_c"]).lower())
print("BATCH_SCREEN_BUILDS_RECEPTOR_ATOMS=" + str(x["batch_screen_builds_receptor_atoms"]).lower())
print("SCAFFOLD_GEOMETRY_PROVENANCE_READY=" + str(x["scaffold_geometry_provenance_ready"]).lower())
print("SCAFFOLD_STATIC_COUNT=" + str(x["scaffold_static_count"]))
print("RESOLVABLE_SCAFFOLD_STRUCTURE_COUNT=" + str(x["resolvable_scaffold_structure_count"]))
print("STAGE03_ARTIFACT_RECEPTOR_PATH_PRESENT=" + str(x["stage03_artifact_receptor_path_present"]).lower())
print("PROJECT_OR_TARGET_RECEPTOR_PROVENANCE_PRESENT=" + str(x["project_or_target_receptor_provenance_present"]).lower())
print("RESOLVED_RECEPTOR_PATH_COUNT=" + str(x["resolved_receptor_path_count"]))
print("RESOLVER_CANDIDATE_COUNT=" + str(x["resolver_candidate_count"]))
PY2
else
  : > "$REPORT/compact_values.txt"
fi

{
  echo "STAGE_117E_R13_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/static_geometry_provenance.txt"
  echo "PACKING_WRAPPER_SOURCE=$REPORT/packing_wrapper_source.txt"
  echo "BATCH_GEOMETRY_ASSEMBLY=$REPORT/batch_static_geometry_assembly.txt"
  echo "PROVENANCE_HITS=$REPORT/artifact_provenance_hits.json"
  echo "AUDIT_ERROR=$REPORT/audit_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
