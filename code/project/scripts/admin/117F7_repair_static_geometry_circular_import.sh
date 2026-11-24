#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F7
# Break the package-initialization cycle introduced by Stage 117F2:
# input -> runtime -> static_geometry_resolver -> input.
#
# The repair keeps the public runtime exports intact. StructureLoader is
# resolved lazily only when real static geometry is instantiated, after package
# initialization has completed. No search, physics, reward, model, or training
# behavior is changed.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report backup summary log_file
    local patch_rc=0 syntax_rc=0 import_rc=0 cli_rc=0 test_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f7_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F7_SUMMARY.txt"
    log_file="$log_root/117F7_repair_static_geometry_circular_import.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local resolver="$project/src/foldbindrl/runtime/static_geometry_resolver.py"
    local f2_installer="$project/scripts/admin/117F2_initialize_concrete_static_geometry_resolver.sh"
    local active_audit="$project/scripts/diagnostics/audit_active_policy_value_provider.py"
    local regression="$project/tests/unit/runtime/test_static_geometry_import_order.py"
    local doc_file="$project/docs/architecture/static_geometry_import_boundary_repair_v1.md"

    for required in "$resolver" "$f2_installer" "$active_audit"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F7_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary" "$log_file"
            return 71
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F7_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
            echo "PYTHON=$python_bin"
        } | tee "$summary" "$log_file"
        return 72
    fi

    for relative in \
        src/foldbindrl/runtime/static_geometry_resolver.py \
        scripts/admin/117F2_initialize_concrete_static_geometry_resolver.sh; do
        mkdir -p "$backup/$(dirname "$relative")"
        cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
    done
    for relative in \
        tests/unit/runtime/test_static_geometry_import_order.py \
        docs/architecture/static_geometry_import_boundary_repair_v1.md; do
        if [ -f "$project/$relative" ]; then
            mkdir -p "$backup/$(dirname "$relative")"
            cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
        else
            echo "$relative" >> "$backup/CREATED_FILES.txt"
        fi
    done

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1]).resolve()
resolver = project / "src/foldbindrl/runtime/static_geometry_resolver.py"
f2_installer = project / "scripts/admin/117F2_initialize_concrete_static_geometry_resolver.sh"
regression = project / "tests/unit/runtime/test_static_geometry_import_order.py"
doc_file = project / "docs/architecture/static_geometry_import_boundary_repair_v1.md"

old_import = "from foldbindrl.input import StructureLoader\n"
lazy_helper = '''def _load_structure(path: Path):
    """Load a structure after package initialization has completed.

    Importing through ``foldbindrl.input`` at module import time creates the
    cycle input -> runtime -> static_geometry_resolver -> input. The concrete
    submodule is intentionally resolved only at the I/O boundary.
    """
    from foldbindrl.input.structure_loader import StructureLoader

    return StructureLoader().load(path)


'''


def repair_resolver(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    if old_import in text:
        text = text.replace(old_import, "", 1)
    elif "from foldbindrl.input.structure_loader import StructureLoader" not in text:
        raise RuntimeError("resolver StructureLoader import anchor is unavailable")

    count = text.count("StructureLoader().load(")
    if count:
        text = text.replace("StructureLoader().load(", "_load_structure(")
    if "def _load_structure(path: Path):" not in text:
        marker = 'STATIC_GEOMETRY_RESOLVER_CONTRACT = "stage03-static-geometry-resolver-v1"\n'
        if marker not in text:
            raise RuntimeError("resolver contract anchor is unavailable")
        text = text.replace(marker, lazy_helper + marker, 1)
    if text.count("_load_structure(") < 3:
        raise RuntimeError("resolver lazy-load call sites are incomplete")
    path.write_text(text, encoding="utf-8", newline="\n")


def repair_f2_installer(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    if old_import in text:
        text = text.replace(old_import, "", 1)
    elif "from foldbindrl.input.structure_loader import StructureLoader" not in text:
        raise RuntimeError("F2 installer StructureLoader import anchor is unavailable")

    count = text.count("StructureLoader().load(")
    if count:
        text = text.replace("StructureLoader().load(", "_load_structure(")
    if "def _load_structure(path: Path):" not in text:
        marker = 'STATIC_GEOMETRY_RESOLVER_CONTRACT = "stage03-static-geometry-resolver-v1"\n'
        if marker not in text:
            raise RuntimeError("F2 installer contract anchor is unavailable")
        text = text.replace(marker, lazy_helper + marker, 1)
    # Two call sites live in the embedded resolver and one occurrence is the
    # helper itself, matching the installed module.
    if text.count("_load_structure(") < 3:
        raise RuntimeError("F2 installer lazy-load call sites are incomplete")
    path.write_text(text, encoding="utf-8", newline="\n")


repair_resolver(resolver)
repair_f2_installer(f2_installer)

regression.parent.mkdir(parents=True, exist_ok=True)
regression.write_text(
    '''"""Regression coverage for the Stage 117F7 package import boundary."""

from __future__ import annotations

import os
from pathlib import Path
import subprocess
import sys


PROJECT = Path(__file__).resolve().parents[3]


def _clean_import(code: str) -> subprocess.CompletedProcess[str]:
    env = dict(os.environ)
    env["PYTHONPATH"] = str(PROJECT / "src")
    return subprocess.run(
        [sys.executable, "-c", code],
        cwd=PROJECT,
        env=env,
        text=True,
        capture_output=True,
        check=False,
    )


def test_active_provider_import_has_no_input_runtime_cycle():
    result = _clean_import(
        "from foldbindrl.model.active_policy_value_provider import "
        "ActivePolicyValueProvider; print('ACTIVE_PROVIDER_IMPORT=PASS')"
    )
    assert result.returncode == 0, result.stderr
    assert "ACTIVE_PROVIDER_IMPORT=PASS" in result.stdout


def test_input_then_runtime_import_order_is_supported():
    result = _clean_import(
        "import foldbindrl.input; import foldbindrl.runtime; "
        "from foldbindrl.runtime import StaticGeometryResolver; "
        "print('INPUT_RUNTIME_ORDER=PASS')"
    )
    assert result.returncode == 0, result.stderr


def test_runtime_then_input_import_order_is_supported():
    result = _clean_import(
        "import foldbindrl.runtime; import foldbindrl.input; "
        "from foldbindrl.input.structure_loader import StructureLoader; "
        "print('RUNTIME_INPUT_ORDER=PASS')"
    )
    assert result.returncode == 0, result.stderr
''',
    encoding="utf-8",
    newline="\n",
)

doc_file.parent.mkdir(parents=True, exist_ok=True)
doc_file.write_text(
    """# Static Geometry Import Boundary Repair v1

Stage 117F7 removes an initialization-time circular import without changing
the public Static Geometry Runtime API.

The original chain was:

`foldbindrl.input -> foldbindrl.runtime -> static_geometry_resolver -> foldbindrl.input`

`StaticGeometryResolver` still remains publicly exported from
`foldbindrl.runtime`. Only `StructureLoader` construction moves behind a lazy
I/O boundary inside `_load_structure`. Real receptor/scaffold loading, SHA256
enforcement, pose transforms, backbone frames, target anchors, BBDep2010
packing, action masks, rewards, checkpoints, and promotion rules are unchanged.

The F2 installer source is repaired as well, preventing a later idempotent
reinstall from restoring the circular import. Clean-process regression tests
cover both package import orders and the Active Policy-Value Provider path.
""",
    encoding="utf-8",
    newline="\n",
)
PY

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" "$report/patch.py" "$project" \
            >> "$log_file" 2>&1 || patch_rc=$?
    fi

    if [ "$patch_rc" -eq 0 ]; then
        "$python_bin" -m py_compile \
            "$resolver" "$regression" "$active_audit" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        bash -n "$f2_installer" >> "$log_file" 2>&1 || syntax_rc=$?

        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || import_rc=$?
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.input.structure_loader import StructureLoader
from foldbindrl.runtime import StaticGeometryResolver
print("ACTIVE_PROVIDER_IMPORT=PASS")
print("STRUCTURE_LOADER_IMPORT=PASS")
print("STATIC_GEOMETRY_RESOLVER_IMPORT=PASS")
PY

        PYTHONPATH="$project/src" "$python_bin" "$active_audit" --help \
            >> "$log_file" 2>&1 || cli_rc=$?

        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$regression" \
            "$project/tests/unit/runtime/test_static_geometry_resolver.py" \
            "$project/tests/unit/runtime/test_static_geometry_runtime.py" \
            -p no:cacheprovider >> "$log_file" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$cli_rc" -ne 0 ] \
            || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/src/foldbindrl/runtime/static_geometry_resolver.py" "$resolver"
        cp -p "$backup/scripts/admin/117F2_initialize_concrete_static_geometry_resolver.sh" "$f2_installer"
        if [ -f "$backup/tests/unit/runtime/test_static_geometry_import_order.py" ]; then
            cp -p "$backup/tests/unit/runtime/test_static_geometry_import_order.py" "$regression"
        else
            rm -f "$regression"
        fi
        if [ -f "$backup/docs/architecture/static_geometry_import_boundary_repair_v1.md" ]; then
            cp -p "$backup/docs/architecture/static_geometry_import_boundary_repair_v1.md" "$doc_file"
        else
            rm -f "$doc_file"
        fi
        {
            echo 'STAGE_117F7_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "ACTIVE_PROVIDER_HELP_RC=$cli_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 73
    fi

    {
        echo 'STAGE_117F7_STATUS=PASS'
        echo 'STATIC_GEOMETRY_CIRCULAR_IMPORT_REPAIRED=true'
        echo 'STRUCTURE_LOADER_LAZY_IO_BOUNDARY_READY=true'
        echo 'ACTIVE_POLICY_VALUE_PROVIDER_IMPORT_READY=true'
        echo 'BIDIRECTIONAL_PACKAGE_IMPORT_ORDER_READY=true'
        echo 'F2_REINSTALL_REGRESSION_PREVENTED=true'
        echo 'FAILED_ON_DEMAND_CYCLE_RESUMED=false'
        echo 'NEW_ON_DEMAND_CYCLE_REQUIRED=true'
        echo 'ACTIVE_CHECKPOINT_UNCHANGED=true'
        echo 'STATIC_GEOMETRY_SEMANTICS_UNCHANGED=true'
        echo 'BBDEP_DATA_UNCHANGED=true'
        echo 'PHYSICAL_THRESHOLDS_UNCHANGED=true'
        echo 'PACKING_ACTION_MASK_BEHAVIOR_UNCHANGED=true'
        echo 'ROOT_DIRICHLET_WIRING_UNCHANGED=true'
        echo 'CROSS_GENERATION_EXCLUSION_UNCHANGED=true'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo 'PROMOTION_THRESHOLDS_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "ACTIVE_PROVIDER_HELP_RC=$cli_rc"
        echo "TEST_RC=$test_rc"
        echo "ROLLBACK_APPLIED=$rollback_applied"
        echo "PROJECT=$project"
        echo "REPORT=$report"
        echo "SUMMARY=$summary"
        echo "LOG=$log_file"
    } | tee "$summary"
}

main "$@"
exit $?
