#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117E-R11
# Focused Audit of the Actual On-demand Repacking Contract
#
# 目的
# ----
# R10 的宽搜索说明项目已经存在大量 rotamer / packing 组件，但其
# "EXISTING_ON_DEMAND_REPACKING_PRIMITIVE_READY" 分类可能被宽松关键词命中放大。
#
# 本阶段不再做全项目模糊检索，而是只审计真正可能组成运行时按需重打包链的核心模块：
#
#   provider.py
#   bbdep_candidate.py
#   bbdep_index.py
#   coordinate_expander.py
#   geometric_screen.py
#   simultaneous_packing.py
#
# 并检查它们是否已经被 production MCTS 直接调用。
#
# 只读、CPU-only，不执行 PyRosetta，不修改任何 production 文件。
#

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117e_r11_repacking_contract_${STAMP}

mkdir -p "$REPORT"

STATUS=PASS
AUDIT_RC=-1

FILES=(
  "$PROJECT/src/foldbindrl/rotamer_library/provider.py"
  "$PROJECT/src/foldbindrl/rotamer_library/bbdep_candidate.py"
  "$PROJECT/src/foldbindrl/rotamer_library/bbdep_index.py"
  "$PROJECT/src/foldbindrl/rotamer_library/coordinate_expander.py"
  "$PROJECT/src/foldbindrl/rotamer_library/geometric_screen.py"
  "$PROJECT/src/foldbindrl/rotamer_library/simultaneous_packing.py"
  "$PROJECT/src/foldbindrl/mcts/packing_puct_executor.py"
  "$PROJECT/scripts/run/run_gpu3_packing_puct_search.py"
)

for REQUIRED in "${FILES[@]}"; do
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

"$PYTHON" - "$PROJECT" "$REPORT" <<'PY' \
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
report = Path(sys.argv[2]).resolve()

targets = [
    project / "src/foldbindrl/rotamer_library/provider.py",
    project / "src/foldbindrl/rotamer_library/bbdep_candidate.py",
    project / "src/foldbindrl/rotamer_library/bbdep_index.py",
    project / "src/foldbindrl/rotamer_library/coordinate_expander.py",
    project / "src/foldbindrl/rotamer_library/geometric_screen.py",
    project / "src/foldbindrl/rotamer_library/simultaneous_packing.py",
    project / "src/foldbindrl/mcts/packing_puct_executor.py",
    project / "scripts/run/run_gpu3_packing_puct_search.py",
]

def read(path: Path) -> str:
    return path.read_text(encoding="utf-8", errors="replace")

def rel(path: Path) -> str:
    return str(path.relative_to(project))

def function_records(path: Path) -> list[dict[str, Any]]:
    source = read(path)
    lines = source.splitlines()
    tree = ast.parse(source, filename=str(path))
    rows: list[dict[str, Any]] = []

    def sig(node: ast.FunctionDef | ast.AsyncFunctionDef) -> str:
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
                        "signature": sig(child),
                        "line_start": start,
                        "line_end": end,
                        "source": "\n".join(
                            f"{i:5d}: {lines[i-1]}" for i in range(start, end + 1)
                        ),
                    })
        elif isinstance(node, (ast.FunctionDef, ast.AsyncFunctionDef)):
            start = node.lineno
            end = getattr(node, "end_lineno", node.lineno)
            rows.append({
                "kind": "function",
                "file": rel(path),
                "name": node.name,
                "signature": sig(node),
                "line_start": start,
                "line_end": end,
                "source": "\n".join(
                    f"{i:5d}: {lines[i-1]}" for i in range(start, end + 1)
                ),
            })
    return rows

records: list[dict[str, Any]] = []
for path in targets:
    records.extend(function_records(path))

# Exact names/classes that matter to a mutation-scoped adapter.
interesting_tokens = (
    "RotamerFeasibilityRequest",
    "RotamerFeasibility",
    "BBDep",
    "Candidate",
    "query",
    "lookup",
    "expand",
    "screen",
    "pack_context",
    "SimultaneousSidechainPacker",
)

focused = []
for row in records:
    text = (
        str(row.get("class", "")) + " "
        + str(row.get("name", "")) + " "
        + str(row.get("signature", "")) + " "
        + str(row.get("source", ""))
    )
    if any(token.lower() in text.lower() for token in interesting_tokens):
        focused.append(row)

# Search call sites across production source/scripts, excluding admin/diagnostics/tests/docs.
search_roots = [
    project / "src/foldbindrl",
    project / "scripts/run",
    project / "scripts/data",
]

call_patterns = {
    "RotamerFeasibilityRequest": re.compile(r"\bRotamerFeasibilityRequest\b"),
    "BiopythonRotamerCoordinateExpander": re.compile(r"\bBiopythonRotamerCoordinateExpander\b"),
    "ExplicitRotamerGeometricScreen": re.compile(r"\bExplicitRotamerGeometricScreen\b"),
    "SimultaneousSidechainPacker": re.compile(r"\bSimultaneousSidechainPacker\b"),
    "pack_context": re.compile(r"\.pack_context\s*\("),
    "packing_puct_imports_rotamer_library": re.compile(r"foldbindrl\.rotamer_library"),
}

call_sites: dict[str, list[dict[str, Any]]] = {key: [] for key in call_patterns}

for root in search_roots:
    if not root.exists():
        continue
    for path in sorted(root.rglob("*.py")):
        source = read(path)
        for name, pattern in call_patterns.items():
            for match in pattern.finditer(source):
                line = source.count("\n", 0, match.start()) + 1
                call_sites[name].append({
                    "file": rel(path),
                    "line": line,
                })

# Structural capability signals.
files = {rel(path): read(path) for path in targets}

provider_src = files["src/foldbindrl/rotamer_library/provider.py"]
candidate_src = files["src/foldbindrl/rotamer_library/bbdep_candidate.py"]
expander_src = files["src/foldbindrl/rotamer_library/coordinate_expander.py"]
screen_src = files["src/foldbindrl/rotamer_library/geometric_screen.py"]
packer_src = files["src/foldbindrl/rotamer_library/simultaneous_packing.py"]
mcts_src = files["src/foldbindrl/mcts/packing_puct_executor.py"]
runner_src = files["scripts/run/run_gpu3_packing_puct_search.py"]

signals = {
    "feasibility_request_present":
        "RotamerFeasibilityRequest" in provider_src,
    "request_mentions_position":
        bool(re.search(r"position|residue_index", provider_src, re.I)),
    "request_mentions_amino_acid":
        bool(re.search(r"amino_acid|residue_name", provider_src, re.I)),
    "bbdep_candidate_provider_present":
        bool(re.search(r"class\s+\w*Candidate\w*Provider|def\s+\w*(query|candidate|lookup)\w*\s*\(", candidate_src, re.I)),
    "coordinate_expander_present":
        "class BiopythonRotamerCoordinateExpander" in expander_src
        and bool(re.search(r"def\s+expand\s*\(", expander_src)),
    "geometric_screen_present":
        "class ExplicitRotamerGeometricScreen" in screen_src
        and bool(re.search(r"def\s+screen\s*\(", screen_src)),
    "simultaneous_packer_present":
        "class SimultaneousSidechainPacker" in packer_src
        and bool(re.search(r"def\s+pack_context\s*\(", packer_src)),
    "simultaneous_packer_accepts_candidates":
        bool(re.search(r"def\s+pack_context\s*\([^)]*candidates", packer_src, re.S)),
    "mcts_directly_imports_rotamer_library":
        "foldbindrl.rotamer_library" in mcts_src,
    "runner_directly_imports_rotamer_library":
        "foldbindrl.rotamer_library" in runner_src,
    "mcts_still_uses_packing_constraint_transition":
        "PackingConstraintTransition" in mcts_src,
}

# Important distinction:
# Component presence != already-integrated on-demand runtime adapter.
component_chain_ready = all([
    signals["feasibility_request_present"],
    signals["coordinate_expander_present"],
    signals["geometric_screen_present"],
    signals["simultaneous_packer_present"],
])

production_integrated = (
    signals["mcts_directly_imports_rotamer_library"]
    or signals["runner_directly_imports_rotamer_library"]
)

if component_chain_ready and not production_integrated:
    classification = "COMPONENT_CHAIN_PRESENT_RUNTIME_MCTS_ADAPTER_MISSING"
elif component_chain_ready and production_integrated:
    classification = "COMPONENT_CHAIN_AND_PRODUCTION_INTEGRATION_PRESENT"
else:
    classification = "INCOMPLETE_ON_DEMAND_COMPONENT_CHAIN"

# Explicitly audit whether these core runtime modules actually import PyRosetta.
core_runtime_sources = "\n".join([
    provider_src,
    candidate_src,
    expander_src,
    screen_src,
    packer_src,
])
core_runtime_uses_pyrosetta = bool(re.search(r"\bpyrosetta\b", core_runtime_sources, re.I))

summary = {
    "status": "PASS",
    "classification": classification,
    "component_chain_ready": component_chain_ready,
    "production_mcts_rotamer_runtime_integrated": production_integrated,
    "core_runtime_uses_pyrosetta": core_runtime_uses_pyrosetta,
    "signals": signals,
    "focused_definition_count": len(focused),
    "call_site_counts": {key: len(value) for key, value in call_sites.items()},
}

(report / "summary.json").write_text(
    json.dumps(summary, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

(report / "focused_definitions.json").write_text(
    json.dumps(focused, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)

(report / "call_sites.json").write_text(
    json.dumps(call_sites, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
    encoding="utf-8",
)

with (report / "focused_repacking_contract.txt").open("w", encoding="utf-8") as handle:
    handle.write("=== SUMMARY ===\n")
    handle.write(f"classification={classification}\n")
    handle.write(f"component_chain_ready={component_chain_ready}\n")
    handle.write(f"production_mcts_rotamer_runtime_integrated={production_integrated}\n")
    handle.write(f"core_runtime_uses_pyrosetta={core_runtime_uses_pyrosetta}\n")
    handle.write("\n=== SIGNALS ===\n")
    for key, value in sorted(signals.items()):
        handle.write(f"{key}={value}\n")
    handle.write("\n=== CALL SITE COUNTS ===\n")
    for key, value in sorted(summary["call_site_counts"].items()):
        handle.write(f"{key}={value}\n")
    handle.write("\n=== FOCUSED DEFINITIONS ===\n")
    for row in focused:
        handle.write(
            json.dumps(
                {k: v for k, v in row.items() if k != "source"},
                ensure_ascii=False,
                sort_keys=True,
            ) + "\n"
        )

with (report / "focused_source_excerpt.txt").open("w", encoding="utf-8") as handle:
    for row in focused:
        source = row.get("source")
        if not source:
            continue
        handle.write(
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
        handle.write(str(source) + "\n")

print(json.dumps({
    "status": "PASS",
    "classification": classification,
    "component_chain_ready": component_chain_ready,
    "production_mcts_rotamer_runtime_integrated": production_integrated,
    "core_runtime_uses_pyrosetta": core_runtime_uses_pyrosetta,
}, sort_keys=True))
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
print("COMPONENT_CHAIN_READY=" + str(x["component_chain_ready"]).lower())
print("PRODUCTION_MCTS_ROTAMER_RUNTIME_INTEGRATED=" + str(x["production_mcts_rotamer_runtime_integrated"]).lower())
print("CORE_RUNTIME_USES_PYROSETTA=" + str(x["core_runtime_uses_pyrosetta"]).lower())
print("FOCUSED_DEFINITION_COUNT=" + str(x["focused_definition_count"]))
print("CALL_SITE_COUNTS=" + json.dumps(x["call_site_counts"], sort_keys=True, separators=(",", ":")))
PY2
else
  : > "$REPORT/compact_values.txt"
fi

{
  echo "STAGE_117E_R11_STATUS=$STATUS"
  echo "AUDIT_MODE=READ_ONLY"
  cat "$REPORT/compact_values.txt" 2>/dev/null
  echo "PRODUCTION_CODE_MODIFIED=false"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "AUDIT_RC=$AUDIT_RC"
  echo "AUDIT_REPORT=$REPORT/focused_repacking_contract.txt"
  echo "SOURCE_EXCERPT=$REPORT/focused_source_excerpt.txt"
  echo "CALL_SITES=$REPORT/call_sites.json"
  echo "AUDIT_ERROR=$REPORT/audit_stderr.log"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

true
