#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 117F4-R1
# Repair one stale precomputed-packing local-variable reference left in the
# on-demand DynamicPackingSampleEncoder path. Also repair the F4 installer's
# idempotency marker so a future reinstall cannot reproduce the defect.

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root=/tmp/a_x
    local stamp report backup summary log_file
    local patch_rc=0 syntax_rc=0 import_rc=0 static_rc=0 test_rc=0
    local rollback_applied=false

    stamp="$(date +%Y%m%d_%H%M%S)_$$"
    report="$log_root/foldbindrl_stage117f4_r1_${stamp}"
    backup="$report/backup"
    summary="$log_root/117F4_R1_SUMMARY.txt"
    log_file="$log_root/117F4_R1_repair_on_demand_encoder_terminal_binding.log"
    mkdir -p "$backup" "$log_root"
    : > "$log_file"

    local executor="$project/src/foldbindrl/mcts/packing_puct_executor.py"
    local runner="$project/scripts/run/run_gpu3_packing_puct_search.py"
    local f4_installer="$project/scripts/admin/117F4_wire_on_demand_packing_into_production_mcts_canary.sh"
    local test_file="$project/tests/unit/mcts/test_on_demand_puct_wiring.py"
    local doc_file="$project/docs/architecture/on_demand_encoder_terminal_binding_repair_v1.md"

    for required in "$executor" "$runner" "$f4_installer" "$test_file"; do
        if [ ! -f "$required" ]; then
            {
                echo 'STAGE_117F4_R1_STATUS=FAIL'
                echo "REASON=REQUIRED_COMPONENT_MISSING:$required"
                echo "PROJECT=$project"
            } | tee "$summary" "$log_file"
            return 51
        fi
    done
    if [ ! -x "$python_bin" ]; then
        {
            echo 'STAGE_117F4_R1_STATUS=FAIL'
            echo 'REASON=PYTHON_NOT_EXECUTABLE'
            echo "PYTHON=$python_bin"
        } | tee "$summary" "$log_file"
        return 52
    fi

    for relative in \
        src/foldbindrl/mcts/packing_puct_executor.py \
        scripts/admin/117F4_wire_on_demand_packing_into_production_mcts_canary.sh \
        tests/unit/mcts/test_on_demand_puct_wiring.py; do
        mkdir -p "$backup/$(dirname "$relative")"
        cp -p "$project/$relative" "$backup/$relative" || patch_rc=1
    done
    mkdir -p "$(dirname "$doc_file")"
    if [ -f "$doc_file" ]; then
        mkdir -p "$backup/docs/architecture"
        cp -p "$doc_file" "$backup/docs/architecture/$(basename "$doc_file")" || patch_rc=1
    else
        echo 'docs/architecture/on_demand_encoder_terminal_binding_repair_v1.md' \
            > "$backup/CREATED_FILES.txt"
    fi

    cat > "$report/patch.py" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1]).resolve()
executor = project / "src/foldbindrl/mcts/packing_puct_executor.py"
f4_installer = project / "scripts/admin/117F4_wire_on_demand_packing_into_production_mcts_canary.sh"
test_file = project / "tests/unit/mcts/test_on_demand_puct_wiring.py"
doc_file = project / "docs/architecture/on_demand_encoder_terminal_binding_repair_v1.md"


def replace_or_verify(path: Path, old: str, new: str, installed_marker: str) -> None:
    text = path.read_text(encoding="utf-8")
    observed = text.count(old)
    if observed == 1:
        path.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")
        return
    if observed == 0 and installed_marker in text:
        return
    raise RuntimeError(
        f"repair anchor mismatch in {path}: expected=1 observed={observed}"
    )


# The early no-action branch was already repaired by F4. This is the distinct
# post-PolicyValueInput binding that F4 skipped because its marker was too broad.
replace_or_verify(
    executor,
    '''        node.terminal_compatible_packing_fingerprints = \\
            packing.terminal_compatible_packing_fingerprints
        return PackingAwarePolicyValueSample(
''',
    '''        node.terminal_compatible_packing_fingerprints = terminal_packings
        return PackingAwarePolicyValueSample(
''',
    "node.terminal_compatible_packing_fingerprints = terminal_packings\n"
    "        return PackingAwarePolicyValueSample(",
)


# Make the F4 marker specific to the post-encoding assignment. The previous
# marker also matched the earlier "return None" branch and incorrectly skipped
# this replacement during the original install.
replace_or_verify(
    f4_installer,
    '''    "node.terminal_compatible_packing_fingerprints = terminal_packings",
)
''',
    '''    "node.terminal_compatible_packing_fingerprints = terminal_packings\\n"
    "        return PackingAwarePolicyValueSample(",
)
''',
    '"node.terminal_compatible_packing_fingerprints = terminal_packings\\\\n"',
)


test_text = test_file.read_text(encoding="utf-8")
test_marker = "def test_on_demand_encoder_post_branch_has_no_stale_packing_local"
if test_marker not in test_text:
    test_text += '''

def test_on_demand_encoder_post_branch_has_no_stale_packing_local():
    import inspect
    from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder

    source = inspect.getsource(DynamicPackingSampleEncoder.encode)
    post_encoding = source.split("encoded = PolicyValueInput(", 1)[1]
    assert "packing." not in post_encoding
    assert "terminal_compatible_packing_fingerprints = terminal_packings" in post_encoding
'''
    test_file.write_text(test_text, encoding="utf-8", newline="\n")


doc_file.write_text(
    """# On-demand Encoder Terminal Binding Repair v1

Stage 117F4-R1 fixes a control-flow binding defect in
`DynamicPackingSampleEncoder.encode`. In on-demand mode no legacy
`PackingPolicyFeatureEncoder` result named `packing` is created. The final
terminal-compatible packing binding must therefore use the branch-neutral
`terminal_packings` value created by both on-demand and precomputed modes.

The defect did not alter BBDep2010 data, physical thresholds, terminal reward,
Exactly-once Backup, Policy-Value training, Root Dirichlet Noise, or
Cross-generation Portfolio Exclusion. It failed before the first GPU3 canary
search sample could be completed.

The F4 installer's idempotency marker is also narrowed to the exact
post-encoding statement so future installation cannot silently skip it.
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
        "$python_bin" -m py_compile "$executor" "$runner" "$test_file" \
            >> "$log_file" 2>&1 || syntax_rc=$?
        bash -n "$f4_installer" >> "$log_file" 2>&1 || syntax_rc=$?

        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || import_rc=$?
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder
encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
assert encoder.on_demand_mode is True
print("ON_DEMAND_ENCODER_IMPORT=PASS")
PY

        PYTHONPATH="$project/src" "$python_bin" - <<'PY' \
            >> "$log_file" 2>&1 || static_rc=$?
import inspect
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder

source = inspect.getsource(DynamicPackingSampleEncoder.encode)
post_encoding = source.split("encoded = PolicyValueInput(", 1)[1]
if "packing." in post_encoding:
    raise SystemExit("stale packing local remains after PolicyValueInput construction")
if "terminal_compatible_packing_fingerprints = terminal_packings" not in post_encoding:
    raise SystemExit("branch-neutral terminal packing binding is missing")
print("ON_DEMAND_ENCODER_POST_BRANCH_STATIC_AUDIT=PASS")
PY

        PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
            "$project/tests/unit/mcts/test_packing_puct_executor.py" \
            "$test_file" -p no:cacheprovider \
            >> "$log_file" 2>&1 || test_rc=$?
    fi

    if [ "$patch_rc" -ne 0 ] || [ "$syntax_rc" -ne 0 ] \
            || [ "$import_rc" -ne 0 ] || [ "$static_rc" -ne 0 ] \
            || [ "$test_rc" -ne 0 ]; then
        rollback_applied=true
        cp -p "$backup/src/foldbindrl/mcts/packing_puct_executor.py" "$executor"
        cp -p "$backup/scripts/admin/117F4_wire_on_demand_packing_into_production_mcts_canary.sh" "$f4_installer"
        cp -p "$backup/tests/unit/mcts/test_on_demand_puct_wiring.py" "$test_file"
        if [ -f "$backup/docs/architecture/$(basename "$doc_file")" ]; then
            cp -p "$backup/docs/architecture/$(basename "$doc_file")" "$doc_file"
        else
            rm -f "$doc_file"
        fi
        {
            echo 'STAGE_117F4_R1_STATUS=FAIL'
            echo "PATCH_RC=$patch_rc"
            echo "SYNTAX_RC=$syntax_rc"
            echo "IMPORT_RC=$import_rc"
            echo "STATIC_AUDIT_RC=$static_rc"
            echo "TEST_RC=$test_rc"
            echo "ROLLBACK_APPLIED=$rollback_applied"
            echo "PROJECT=$project"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 53
    fi

    {
        echo 'STAGE_117F4_R1_STATUS=PASS'
        echo 'ON_DEMAND_ENCODER_UNBOUND_LOCAL_REPAIRED=true'
        echo 'BRANCH_NEUTRAL_TERMINAL_PACKING_BINDING_READY=true'
        echo 'F4_IDEMPOTENCY_MARKER_REPAIRED=true'
        echo 'LEGACY_PRECOMPUTED_MODE_PRESERVED=true'
        echo 'BBDEP_DATA_UNCHANGED=true'
        echo 'PHYSICAL_THRESHOLDS_UNCHANGED=true'
        echo 'ROOT_DIRICHLET_WIRING_PRESERVED=true'
        echo 'CROSS_GENERATION_EXCLUSION_PRESERVED=true'
        echo 'GPU3_CANARY_REEXECUTION_REQUIRED=true'
        echo 'FULL_EXPLORE02_RESUMED=false'
        echo 'TERMINAL_REWARD_UNCHANGED=true'
        echo 'EXACTLY_ONCE_BACKUP_UNCHANGED=true'
        echo 'TRAINING_LOSS_UNCHANGED=true'
        echo "SYNTAX_RC=$syntax_rc"
        echo "IMPORT_RC=$import_rc"
        echo "STATIC_AUDIT_RC=$static_rc"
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
