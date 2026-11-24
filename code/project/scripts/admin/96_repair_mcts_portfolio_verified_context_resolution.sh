#!/usr/bin/env bash
# FoldBindRL_next Stage 10AN R1: resolve verified MCTS context IDs to generalized source contexts.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/96_repair_mcts_portfolio_verified_context_resolution.log"
    local patcher="${log_root}/stage10an_r1_patcher.$$"
    local backup_root="${log_root}/mcts_portfolio_context_resolution_backup.96.$$"
    local test_rc=0
    mkdir -p "$log_root" "$backup_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        printf '[INFO] started_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    } >"$log_file"

    local module="$project/src/foldbindrl/mcts/portfolio_monomer_gate.py"
    local evaluator="$project/scripts/data/evaluate_mcts_portfolio_monomer_gate.py"
    if [ ! -f "$module" ] || [ ! -f "$evaluator" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AN_R1_STATUS=FAIL\nRC=960\nREASON=STAGE_10AN_SOURCE_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 960
    fi
    cp "$module" "$backup_root/portfolio_monomer_gate.py.before"
    cp "$evaluator" "$backup_root/evaluate_mcts_portfolio_monomer_gate.py.before"

    cat >"$patcher" <<'PY'
from pathlib import Path
import sys

project = Path(sys.argv[1])
module = project / "src/foldbindrl/mcts/portfolio_monomer_gate.py"
evaluator = project / "scripts/data/evaluate_mcts_portfolio_monomer_gate.py"

module_text = module.read_text("utf-8")
module_anchor = '''    return bindings


class MCTSPortfolioMonomerGateStore:
'''
module_replacement = '''    return bindings


def resolve_verified_source_context(
    candidate: Mapping[str, Any], *,
    verified_by_id: Mapping[str, Mapping[str, Any]],
    source_by_id: Mapping[str, Mapping[str, Any]],
    static_by_id: Mapping[str, Mapping[str, Any]],
) -> tuple[Mapping[str, Any], Mapping[str, Any], Mapping[str, Any]]:
    """Resolve verified-context identity without confusing it with source context identity."""
    verified = verified_by_id.get(str(candidate.get("context_id", "")))
    if verified is None:
        raise MCTSPortfolioMonomerGateError("candidate verified context is absent")
    if verified.get("pose_id") != candidate.get("pose_id") \\
            or verified.get("scaffold_id") != candidate.get("scaffold_id"):
        raise MCTSPortfolioMonomerGateError("candidate/verified context geometry identity differs")
    source = source_by_id.get(str(verified.get("source_context_id", "")))
    if source is None:
        raise MCTSPortfolioMonomerGateError("verified context source is absent")
    if source.get("pose_id") != verified.get("pose_id") \\
            or source.get("scaffold_id") != verified.get("scaffold_id") \\
            or source.get("scaffold_static_id") != verified.get("scaffold_static_id"):
        raise MCTSPortfolioMonomerGateError("verified/source context provenance differs")
    static = static_by_id.get(str(verified.get("scaffold_static_id", "")))
    if static is None or static.get("scaffold_id") != verified.get("scaffold_id"):
        raise MCTSPortfolioMonomerGateError("verified context static scaffold is absent or differs")
    return verified, source, static


class MCTSPortfolioMonomerGateStore:
'''
if module_anchor not in module_text:
    raise SystemExit("STAGE_10AN_MODULE_SOURCE_NOT_RECOGNIZED")
module.write_text(module_text.replace(module_anchor, module_replacement, 1), "utf-8")

text = evaluator.read_text("utf-8")
replacements = [
    (
'''    candidate_request_bindings,
)''',
'''    candidate_request_bindings,
    resolve_verified_source_context,
)'''
    ),
    (
'''    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--metric-source-workplan", required=True, type=Path)
''',
'''    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--metric-source-workplan", required=True, type=Path)
'''
    ),
    (
'''        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        metric_path, metric_source = load_content_addressed(
''',
'''        context_path, contexts = load_content_addressed(
            args.context_artifact, "generalized-multi-scaffold-pose-context-collection-v1",
        )
        verified_path, verified_contexts = load_content_addressed(
            args.verified_context_artifact, "rotamer-verified-mcts-context-collection-v1",
        )
        metric_path, metric_source = load_content_addressed(
'''
    ),
    (
'''        if contexts.get("target_id") != portfolio.get("target_id") \\
                or metric_source.get("target_id") != portfolio.get("target_id"):
            raise MCTSPortfolioMonomerGateError("target identity differs across artifacts")
''',
'''        if contexts.get("target_id") != portfolio.get("target_id") \\
                or verified_contexts.get("target_id") != portfolio.get("target_id") \\
                or metric_source.get("target_id") != portfolio.get("target_id"):
            raise MCTSPortfolioMonomerGateError("target identity differs across artifacts")
        if verified_contexts.get("source_context_artifact_sha256") != context_path.stem:
            raise MCTSPortfolioMonomerGateError("verified contexts refer to another source context artifact")
'''
    ),
    (
'''        static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
        context_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
        scaffold_root = args.scaffold_root.resolve()
''',
'''        static_by_id = {str(value["scaffold_static_id"]): value for value in contexts["scaffolds"]}
        source_by_id = {str(value["context_id"]): value for value in contexts["contexts"]}
        verified_by_id = {
            str(value["context_id"]): value for value in verified_contexts["contexts"]
        }
        scaffold_root = args.scaffold_root.resolve()
'''
    ),
    (
'''            context = context_by_id.get(str(candidate["context_id"]))
            if context is None or context.get("pose_id") != candidate.get("pose_id") \\
                    or context.get("scaffold_id") != candidate.get("scaffold_id"):
                raise MCTSPortfolioMonomerGateError("candidate source context identity differs")
            static = static_by_id.get(str(context["scaffold_static_id"]))
            if static is None or static.get("scaffold_id") != candidate.get("scaffold_id"):
                raise MCTSPortfolioMonomerGateError("candidate source scaffold identity differs")
''',
'''            verified_context, source_context, static = resolve_verified_source_context(
                candidate, verified_by_id=verified_by_id,
                source_by_id=source_by_id, static_by_id=static_by_id,
            )
'''
    ),
    (
'''            "source_context_artifact_sha256": context_path.stem,
            "metric_source_workplan_sha256": metric_path.stem,
''',
'''            "source_context_artifact_sha256": context_path.stem,
            "verified_context_artifact_sha256": verified_path.stem,
            "metric_source_workplan_sha256": metric_path.stem,
'''
    ),
]
for old, new in replacements:
    if old not in text:
        raise SystemExit("STAGE_10AN_EVALUATOR_SOURCE_NOT_RECOGNIZED")
    text = text.replace(old, new, 1)
evaluator.write_text(text, "utf-8")
PY

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" "$patcher" "$project" >>"$log_file" 2>&1
    local patch_rc=$?
    rm -f "$patcher"
    if [ "$patch_rc" -ne 0 ]; then
        cp "$backup_root/portfolio_monomer_gate.py.before" "$module"
        cp "$backup_root/evaluate_mcts_portfolio_monomer_gate.py.before" "$evaluator"
        printf 'STAGE_10AN_R1_STATUS=FAIL\nRC=961\nPATCH_RC=%s\nREASON=STAGE_10AN_SOURCE_NOT_RECOGNIZED\nBACKUP=%s\nLOG=%s\n' \
            "$patch_rc" "$backup_root" "$log_file"
        return 961
    fi

    mkdir -p "$project/tests/unit/mcts"
    cat >"$project/tests/unit/mcts/test_portfolio_verified_context_resolution.py" <<'PY'
import pytest

from foldbindrl.mcts.portfolio_monomer_gate import resolve_verified_source_context


def _records():
    candidate = {"context_id": "verified", "pose_id": "pose", "scaffold_id": "scaffold"}
    verified = {
        "context_id": "verified", "source_context_id": "source",
        "pose_id": "pose", "scaffold_id": "scaffold", "scaffold_static_id": "static",
    }
    source = {
        "context_id": "source", "pose_id": "pose", "scaffold_id": "scaffold",
        "scaffold_static_id": "static",
    }
    static = {"scaffold_static_id": "static", "scaffold_id": "scaffold"}
    return candidate, verified, source, static


def test_verified_context_resolves_to_immutable_source_context():
    candidate, verified, source, static = _records()
    result = resolve_verified_source_context(
        candidate, verified_by_id={"verified": verified},
        source_by_id={"source": source}, static_by_id={"static": static},
    )
    assert result == (verified, source, static)


def test_verified_context_resolution_rejects_pose_drift():
    candidate, verified, source, static = _records()
    candidate["pose_id"] = "other"
    with pytest.raises(ValueError, match="geometry identity differs"):
        resolve_verified_source_context(
            candidate, verified_by_id={"verified": verified},
            source_by_id={"source": source}, static_by_id={"static": static},
        )
PY

    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" \
        "$python_bin" -m pytest -q \
        "$project/tests/unit/mcts/test_portfolio_verified_context_resolution.py" \
        "$project/tests/unit/mcts/test_portfolio_monomer_gate.py" \
        "$project/tests/unit/terminal/test_production_monomer_gate.py" \
        >>"$log_file" 2>&1 || test_rc=$?
    if [ "$test_rc" -ne 0 ]; then
        cp "$backup_root/portfolio_monomer_gate.py.before" "$module"
        cp "$backup_root/evaluate_mcts_portfolio_monomer_gate.py.before" "$evaluator"
        printf 'STAGE_10AN_R1_STATUS=FAIL\nRC=962\nTEST_RC=%s\nREASON=VERIFIED_CONTEXT_RESOLUTION_OR_REGRESSION_TESTS_FAILED\nBACKUP=%s\nLOG=%s\n' \
            "$test_rc" "$backup_root" "$log_file"
        return 962
    fi
    printf '%s\n' \
        'STAGE_10AN_R1_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'VERIFIED_CONTEXT_TO_SOURCE_CONTEXT_RESOLUTION_REPAIRED=true' \
        'ROTAMER_VERIFIED_CONTEXT_PROVENANCE_REQUIRED=true' \
        'POSE_SCAFFOLD_STATIC_IDENTITY_CHAIN_PRESERVED=true' \
        'DIRECT_VERIFIED_AS_SOURCE_CONTEXT_LOOKUP_PREVENTED=true' \
        'REAL_MONOMER_GATE_REEXECUTION_REQUIRED=true' \
        'REAL_BOLTZ_EXECUTION_BLOCKED_UNTIL_GATE=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "BACKUP=$backup_root" "LOG=$log_file"
}

main "$@"
