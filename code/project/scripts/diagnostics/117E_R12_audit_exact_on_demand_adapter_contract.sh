#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R12
# Exact On-demand Rotamer/Packing Adapter Contract Audit
#
# 目的
# ----
# Stage 117E-R11 已确认：
#
#   COMPONENT_CHAIN_PRESENT_RUNTIME_MCTS_ADAPTER_MISSING
#   COMPONENT_CHAIN_READY=true
#   PRODUCTION_MCTS_ROTAMER_RUNTIME_INTEGRATED=false
#
# 本阶段不修改 production 代码，而是精确回答：
#
# 1. 现有 rotamer / packing 组件的真实函数签名和输入数据结构是什么？
# 2. 现有 batch pipeline 是如何把这些组件串起来的？
# 3. production MCTS 当前已经持有哪些 runtime 输入？
# 4. 按需 mutation feasibility（突变可行性）还缺哪些静态几何输入？
# 5. 下一步能否直接实现 OnDemandRotamerPackingAdapter，
#    还是必须先补一个 static geometry runtime loader？
#
# 只读、CPU-only：
# - 不执行 PyRosetta
# - 不运行 GPU
# - 不运行 rotamer screen / packing
# - 不修改 source/cache/config/checkpoint
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

TARGET_ID=pdl1_generic_v1
CYCLE_ID=g0002_c7d7164ba9d4_explore02
CYCLE="$PROJECT/runs/learning_cycles/$TARGET_ID/$CYCLE_ID"

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r12_adapter_contract_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

REQUIRED_FILES=(
  "$PROJECT/src/foldbindrl/rotamer_library/provider.py"
  "$PROJECT/src/foldbindrl/rotamer_library/bbdep_candidate.py"
  "$PROJECT/src/foldbindrl/rotamer_library/bbdep_index.py"
  "$PROJECT/src/foldbindrl/rotamer_library/coordinate_expander.py"
  "$PROJECT/src/foldbindrl/rotamer_library/geometric_screen.py"
  "$PROJECT/src/foldbindrl/rotamer_library/simultaneous_packing.py"
  "$PROJECT/src/foldbindrl/rotamer_library/screen_shard.py"
  "$PROJECT/src/foldbindrl/context/rotamer_verified.py"
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
  "$PROJECT/src/foldbindrl/model/packing_aware_policy_value.py"
  "$PROJECT/scripts/data/execute_rotamer_screen_shard.py"
  "$PROJECT/scripts/data/pack_simultaneous_sidechains.py"
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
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
from collections import defaultdict
from pathlib import Path
from typing import Any

project = Path(sys.argv[1]).resolve()
cycle = Path(sys.argv[2]).resolve()
report = Path(sys.argv[3]).resolve()

FILES = {
    "provider": project / "src/foldbindrl/rotamer_library/provider.py",
    "candidate": project / "src/foldbindrl/rotamer_library/bbdep_candidate.py",
    "index": project / "src/foldbindrl/rotamer_library/bbdep_index.py",
    "expander": project / "src/foldbindrl/rotamer_library/coordinate_expander.py",
    "screen": project / "src/foldbindrl/rotamer_library/geometric_screen.py",
    "packer": project / "src/foldbindrl/rotamer_library/simultaneous_packing.py",
    "screen_shard": project / "src/foldbindrl/rotamer_library/screen_shard.py",
    "verified": project / "src/foldbindrl/context/rotamer_verified.py",
    "mcts": project / "src/foldbindrl/mcts/packing_puct_executor.py",
    "model_loader": project / "src/foldbindrl/model/packing_aware_policy_value.py",
    "screen_cli": project / "scripts/data/execute_rotamer_screen_shard.py",
    "pack_cli": project / "scripts/data/pack_simultaneous_sidechains.py",
    "runner": project / "scripts/run/run_gpu3_packing_puct_search.py",
}

def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")

def rel(path: Path) -> str:
    return str(path.relative_to(project))

def ast_defs(path: Path) -> list[dict[str, Any]]:
    source = read(path)
    lines = source.splitlines()
    tree = ast.parse(source, filename=str(path))
    rows: list[dict[str, Any]] = []

    def signature(node: ast.FunctionDef | ast.AsyncFunctionDef) -> str:
        try:
            return ast.unparse(node.args)
        except Exception:
            return ""

    for node in tree.body:
        if isinstance(node, ast.ClassDef):
            rows.append({
                "kind": "class",
                "file": rel(path),
                "class": node.name,
                "line_start": node.lineno,
                "line_end": getattr(node, "end_lineno", node.lineno),
            })
            for child in node.body:
                if isinstance(child, (ast.FunctionDef, ast.AsyncFunctionDef)):
                    start = child.lineno
                    end = getattr(child, "end_lineno", child.lineno)
                    rows.append({
                        "kind": "method",
                        "file": rel(path),
                        "class": node.name,
                        "name": child.name,
                        "signature": signature(child),
                        "line_start": start,
                        "line_end": end,
                        "source": "\n".join(
                            f"{i:5d}: {lines[i-1]}"
                            for i in range(start, end + 1)
                        ),
                    })
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            start = node.lineno
            end = getattr(node, "end_lineno", node.lineno)
            rows.append({
                "kind": "function",
                "file": rel(path),
                "name": node.name,
                "signature": signature(node),
                "line_start": start,
                "line_end": end,
                "source": "\n".join(
                    f"{i:5d}: {lines[i-1]}"
                    for i in range(start, end + 1)
                ),
            })
    return rows

all_defs: list[dict[str, Any]] = []
for path in FILES.values():
    all_defs.extend(ast_defs(path))

# Exact target methods/classes.
TARGET_SYMBOLS = (
    "RotamerFeasibilityRequest",
    "DeferredRotamerProvider",
    "BBDep",
    "BiopythonRotamerCoordinateExpander",
    "ExplicitRotamerGeometricScreen",
    "SimultaneousSidechainPacker",
    "pack_context",
    "screen",
    "expand",
    "PackingConstraintTransition",
    "DynamicPackingSampleEncoder",
)

focused: list[dict[str, Any]] = []
for row in all_defs:
    text = " ".join(
        str(row.get(key, ""))
        for key in ("class", "name", "signature")
    )
    if any(symbol.lower() in text.lower() for symbol in TARGET_SYMBOLS):
        focused.append(row)

# Extract dictionary-key dependencies from each focused implementation.
key_patterns = [
    re.compile(r'\[\s*["\']([^"\']+)["\']\s*\]'),
    re.compile(r'\.get\(\s*["\']([^"\']+)["\']'),
]

dependency_rows = []
for row in focused:
    source = str(row.get("source", ""))
    if not source:
        continue
    keys = set()
    for pattern in key_patterns:
        keys.update(pattern.findall(source))
    dependency_rows.append({
        "file": row.get("file"),
        "class": row.get("class"),
        "name": row.get("name"),
        "signature": row.get("signature"),
        "mapping_keys": sorted(keys),
    })

# Stage03 exact CLI args from current state.
state = json.loads((cycle / "state.json").read_text(encoding="utf-8"))
command = (
    state.get("steps", {})
    .get("03_gpu3_mcts_search", {})
    .get("command", [])
)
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

# Production MCTS currently-held geometry signals.
mcts_src = read(FILES["mcts"])
loader_src = read(FILES["model_loader"])
runner_src = read(FILES["runner"])
screen_cli_src = read(FILES["screen_cli"])
pack_cli_src = read(FILES["pack_cli"])

signals = {
    "stage03_has_scaffold_root":
        "--scaffold-root" in stage03_args,

    "stage03_has_field_artifact":
        "--field-artifact" in stage03_args,

    "stage03_has_verified_context_artifact":
        "--verified-context-artifact" in stage03_args,

    "stage03_has_receptor_path_arg":
        any(
            key in stage03_args
            for key in (
                "--receptor",
                "--receptor-path",
                "--receptor-structure",
                "--receptor-structure-path",
            )
        ),

    "model_loader_only_extracts_ca":
        "_ca_positions" in loader_src
        and not bool(
            re.search(
                r"def\s+_backbone_positions|def\s+_n_ca_c",
                loader_src,
            )
        ),

    "dynamic_sample_carries_binder_coordinates":
        "binder_coordinates=source.binder_coordinates" in mcts_src,

    "dynamic_sample_carries_target_anchors":
        "target_anchor_features=source.target_anchor_features" in mcts_src
        and "target_anchor_coordinates=source.target_anchor_coordinates" in mcts_src,

    "dynamic_sample_carries_receptor_atoms":
        bool(
            re.search(
                r"receptor_atoms\s*=",
                mcts_src,
            )
        ),

    "mcts_directly_calls_expander":
        "BiopythonRotamerCoordinateExpander" in mcts_src,

    "mcts_directly_calls_screen":
        "ExplicitRotamerGeometricScreen" in mcts_src,

    "mcts_directly_calls_packer":
        "SimultaneousSidechainPacker" in mcts_src,

    "runner_directly_calls_expander":
        "BiopythonRotamerCoordinateExpander" in runner_src,

    "runner_directly_calls_screen":
        "ExplicitRotamerGeometricScreen" in runner_src,

    "runner_directly_calls_packer":
        "SimultaneousSidechainPacker" in runner_src,

    "batch_screen_pipeline_has_receptor_atoms":
        "receptor_atoms" in screen_cli_src,

    "batch_screen_pipeline_has_backbone_atoms":
        "scaffold_backbone_atoms" in screen_cli_src
        or "backbone_atoms" in screen_cli_src,

    "batch_screen_pipeline_uses_expander":
        "BiopythonRotamerCoordinateExpander" in screen_cli_src,

    "batch_screen_pipeline_uses_geometric_screen":
        "ExplicitRotamerGeometricScreen" in screen_cli_src,

    "batch_pack_pipeline_uses_simultaneous_packer":
        "SimultaneousSidechainPacker" in pack_cli_src
        and ".pack_context(" in pack_cli_src,
}

# Find relevant imports/calls in batch pipelines.
def line_hits(source: str, patterns: tuple[str, ...]) -> list[str]:
    result = []
    for lineno, line in enumerate(source.splitlines(), start=1):
        lower = line.lower()
        if any(pattern.lower() in lower for pattern in patterns):
            result.append(f"{lineno:5d}: {line}")
    return result

batch_screen_hits = line_hits(
    screen_cli_src,
    (
        "RotamerFeasibilityRequest",
        "candidate",
        "BBDep",
        "BiopythonRotamerCoordinateExpander",
        "ExplicitRotamerGeometricScreen",
        "receptor_atoms",
        "backbone_atoms",
        "anchors",
    ),
)

batch_pack_hits = line_hits(
    pack_cli_src,
    (
        "SimultaneousSidechainPacker",
        "pack_context",
        "candidate",
        "packing",
    ),
)

runner_hits = line_hits(
    runner_src,
    (
        "load_real_packing_policy_value_samples",
        "PackingPUCTTree",
        "DynamicPackingSampleEncoder",
        "scaffold-root",
        "field-artifact",
        "verified-context-artifact",
        "receptor",
        "rotamer",
        "packing",
    ),
)

# Determine the adapter prerequisite class.
component_chain_static_ready = all([
    signals["batch_screen_pipeline_uses_expander"],
    signals["batch_screen_pipeline_uses_geometric_screen"],
    signals["batch_pack_pipeline_uses_simultaneous_packer"],
])

production_runtime_integrated = any([
    signals["mcts_directly_calls_expander"],
    signals["mcts_directly_calls_screen"],
    signals["mcts_directly_calls_packer"],
    signals["runner_directly_calls_expander"],
    signals["runner_directly_calls_screen"],
    signals["runner_directly_calls_packer"],
])

# Full sidechain geometric screening needs N/CA/C frame and receptor atoms.
# Current sample visibly carries CA + target anchors; receptor atoms are not
# carried in the tree sample. If Stage03 also lacks receptor path, a static
# geometry loader boundary is required before direct adapter wiring.
needs_static_geometry_loader = (
    signals["model_loader_only_extracts_ca"]
    or not signals["dynamic_sample_carries_receptor_atoms"]
    or not signals["stage03_has_receptor_path_arg"]
)

if (
    component_chain_static_ready
    and not production_runtime_integrated
    and needs_static_geometry_loader
):
    classification = (
        "ADAPTER_IMPLEMENTATION_READY_BUT_STATIC_GEOMETRY_RUNTIME_LOADER_REQUIRED"
    )
elif (
    component_chain_static_ready
    and not production_runtime_integrated
):
    classification = "DIRECT_ON_DEMAND_ADAPTER_IMPLEMENTATION_READY"
elif production_runtime_integrated:
    classification = "PRODUCTION_RUNTIME_ALREADY_PARTIALLY_INTEGRATED"
else:
    classification = "COMPONENT_CHAIN_REQUIRES_FURTHER_REPAIR"

missing_runtime_inputs = []
if signals["model_loader_only_extracts_ca"]:
    missing_runtime_inputs.append("FULL_SCAFFOLD_BACKBONE_FRAME_N_CA_C")
if not signals["dynamic_sample_carries_receptor_atoms"]:
    missing_runtime_inputs.append("RECEPTOR_HEAVY_ATOMS")
if not signals["stage03_has_receptor_path_arg"]:
    missing_runtime_inputs.append("RECEPTOR_STRUCTURE_PATH_OR_RESOLVER")
if not signals["dynamic_sample_carries_target_anchors"]:
    missing_runtime_inputs.append("TARGET_ANCHOR_GEOMETRY")

summary = {
    "status": "PASS",
    "classification": classification,
    "component_chain_static_ready": component_chain_static_ready,
    "production_runtime_integrated": production_runtime_integrated,
    "needs_static_geometry_runtime_loader": needs_static_geometry_loader,
    "missing_runtime_inputs": missing_runtime_inputs,
    "stage03_argument_names": sorted(stage03_args),
    "signals": signals,
    "focused_definition_count": len(focused),
    "dependency_record_count": len(dependency_rows),
}

(report / "summary.json").write_text(
    json.dumps(summary, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)
(report / "focused_definitions.json").write_text(
    json.dumps(focused, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)
(report / "component_mapping_dependencies.json").write_text(
    json.dumps(dependency_rows, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)

with (report / "exact_adapter_contract.txt").open("w", encoding="utf-8") as h:
    h.write("=== SUMMARY ===\n")
    h.write(f"classification={classification}\n")
    h.write(f"component_chain_static_ready={component_chain_static_ready}\n")
    h.write(f"production_runtime_integrated={production_runtime_integrated}\n")
    h.write(f"needs_static_geometry_runtime_loader={needs_static_geometry_loader}\n")
    h.write("missing_runtime_inputs=" + json.dumps(missing_runtime_inputs) + "\n")
    h.write("stage03_argument_names=" + json.dumps(sorted(stage03_args)) + "\n")

    h.write("\n=== SIGNALS ===\n")
    for key, value in sorted(signals.items()):
        h.write(f"{key}={value}\n")

    h.write("\n=== FOCUSED COMPONENT SIGNATURES ===\n")
    for row in focused:
        h.write(json.dumps({
            k: v for k, v in row.items() if k != "source"
        }, ensure_ascii=False, sort_keys=True) + "\n")

    h.write("\n=== COMPONENT MAPPING-KEY DEPENDENCIES ===\n")
    for row in dependency_rows:
        h.write(json.dumps(row, ensure_ascii=False, sort_keys=True) + "\n")

    h.write("\n=== EXISTING BATCH SCREEN ASSEMBLY HITS ===\n")
    for value in batch_screen_hits:
        h.write(value + "\n")

    h.write("\n=== EXISTING BATCH PACK ASSEMBLY HITS ===\n")
    for value in batch_pack_hits:
        h.write(value + "\n")

    h.write("\n=== PRODUCTION MCTS RUNNER HITS ===\n")
    for value in runner_hits:
        h.write(value + "\n")

with (report / "focused_source_excerpt.txt").open("w", encoding="utf-8") as h:
    for row in focused:
        source = row.get("source")
        if not source:
            continue
        h.write(
            "\n=== "
            + str(row.get("file"))
            + " :: "
            + (
                str(row.get("class")) + "."
                if row.get("class")
                else ""
            )
            + str(row.get("name"))
            + " ===\n"
        )
        h.write(str(source) + "\n")

with (report / "pipeline_assembly_excerpt.txt").open("w", encoding="utf-8") as h:
    h.write("=== ROTAMER SCREEN PIPELINE ===\n")
    for value in batch_screen_hits:
        h.write(value + "\n")
    h.write("\n=== SIMULTANEOUS PACKING PIPELINE ===\n")
    for value in batch_pack_hits:
        h.write(value + "\n")
    h.write("\n=== PRODUCTION MCTS RUNNER ===\n")
    for value in runner_hits:
        h.write(value + "\n")

print(json.dumps({
    "status": "PASS",
    "classification": classification,
    "component_chain_static_ready": component_chain_static_ready,
    "production_runtime_integrated": production_runtime_integrated,
    "needs_static_geometry_runtime_loader": needs_static_geometry_loader,
    "missing_runtime_inputs": missing_runtime_inputs,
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
print("COMPONENT_CHAIN_STATIC_READY=" + str(x["component_chain_static_ready"]).lower())
print("PRODUCTION_RUNTIME_INTEGRATED=" + str(x["production_runtime_integrated"]).lower())
print("NEEDS_STATIC_GEOMETRY_RUNTIME_LOADER=" + str(x["needs_static_geometry_runtime_loader"]).lower())
print("MISSING_RUNTIME_INPUTS=" + json.dumps(x["missing_runtime_inputs"], separators=(",", ":")))
print("FOCUSED_DEFINITION_COUNT=" + str(x["focused_definition_count"]))
print("DEPENDENCY_RECORD_COUNT=" + str(x["dependency_record_count"]))
PY2
else
  : > "$REPORT/compact_values.txt"
fi

{
  echo "STAGE_117E_R12_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/exact_adapter_contract.txt"
  echo "SOURCE_EXCERPT=$REPORT/focused_source_excerpt.txt"
  echo "PIPELINE_EXCERPT=$REPORT/pipeline_assembly_excerpt.txt"
  echo "DEPENDENCIES=$REPORT/component_mapping_dependencies.json"
  echo "AUDIT_ERROR=$REPORT/audit_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
