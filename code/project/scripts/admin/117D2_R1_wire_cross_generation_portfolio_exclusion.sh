#!/usr/bin/env bash
#
# FoldBindRL_next Stage 117D2-R1
# Cross-generation Portfolio Exclusion Production Wiring
#
# 目的：
# 将 Cross-generation Portfolio Exclusion（跨代候选组合排除）正式接入
# Production Learning Cycle（正式学习循环）。
#
# Stable Complex-evaluation Identity（稳定复合物评价身份）：
#   context_id + sequence
#
# 注意：现有 candidate_id 绑定 source_search_sha256/request_id，跨 generation 不稳定，
# 因此不能直接作为跨代排除身份。
#
# 新数据流：
#   Stage 03 MCTS Search
#       -> Stage 03B Historical Portfolio Exclusion Index
#       -> Stage 04 Terminal Portfolio
#       -> exact context+sequence exclusion
#       -> Novel Candidate Portfolio
#       -> ESMFold / Boltz2 / Terminal Evaluation
#
# 不修改：Terminal Reward、Exactly-once Backup、Training Loss、Promotion Threshold、Active Checkpoint。
# 不自动启动 Explore02，不启动 GPU。
#
# 安全：不使用顶层 set -e；patch 前备份；测试失败自动 rollback；quiet mode。

PROJECT=/public/ldx/x_proj/FoldBindRL_next
PYTHON=/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python

STAMP=$(date +%Y%m%d_%H%M%S)
REPORT=/tmp/a_x/foldbindrl_stage117d2_cross_generation_portfolio_${STAMP}
BACKUP="$REPORT/backups"
STAGED="$REPORT/staged"

mkdir -p \
  "$REPORT" \
  "$BACKUP" \
  "$STAGED/src/foldbindrl/mcts/exploration" \
  "$STAGED/scripts/data" \
  "$STAGED/tests/unit/mcts/exploration" \
  "$STAGED/tests/unit/mcts" \
  "$STAGED/configs/learning_cycles" \
  "$STAGED/docs/architecture"

STATUS=PASS
PATCH_RC=-1
CONFIG_RC=-1
SYNTAX_RC=-1
IMPORT_RC=-1
STATIC_RC=-1
TEST_RC=-1
ROLLBACK_APPLIED=false

PORTFOLIO_CORE="$PROJECT/src/foldbindrl/mcts/terminal_candidate_portfolio.py"
PORTFOLIO_BUILD="$PROJECT/scripts/data/build_mcts_terminal_candidate_portfolio.py"
CYCLE="$PROJECT/scripts/run/run_production_learning_cycle.py"
PORTFOLIO_EXCLUSION="$PROJECT/src/foldbindrl/mcts/exploration/portfolio_exclusion.py"
ROOTNOISE_CANARY="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_rootnoise_canary.json"

INDEX_MODULE_TARGET="$PROJECT/src/foldbindrl/mcts/exploration/cross_generation_portfolio.py"
INDEX_SCRIPT_TARGET="$PROJECT/scripts/data/cache_cross_generation_terminal_portfolio_exclusion_index.py"
TEST_INDEX_TARGET="$PROJECT/tests/unit/mcts/exploration/test_cross_generation_portfolio.py"
TEST_WIRING_TARGET="$PROJECT/tests/unit/mcts/test_cross_generation_portfolio_wiring.py"
FULL_CANARY_TARGET="$PROJECT/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
DOC_TARGET="$PROJECT/docs/architecture/cross_generation_portfolio_exclusion_v1.md"

INDEX_MODULE_STAGED="$STAGED/src/foldbindrl/mcts/exploration/cross_generation_portfolio.py"
INDEX_SCRIPT_STAGED="$STAGED/scripts/data/cache_cross_generation_terminal_portfolio_exclusion_index.py"
TEST_INDEX_STAGED="$STAGED/tests/unit/mcts/exploration/test_cross_generation_portfolio.py"
TEST_WIRING_STAGED="$STAGED/tests/unit/mcts/test_cross_generation_portfolio_wiring.py"
FULL_CANARY_STAGED="$STAGED/configs/learning_cycles/pdl1_generic_v1_explore_v2_full_canary.json"
DOC_STAGED="$STAGED/docs/architecture/cross_generation_portfolio_exclusion_v1.md"
CREATED_FILES="$REPORT/created_files.txt"

# ---------------------------------------------------------------------------
# 1. Preflight（前置检查）
# ---------------------------------------------------------------------------
for REQUIRED in \
  "$PORTFOLIO_CORE" \
  "$PORTFOLIO_BUILD" \
  "$CYCLE" \
  "$PORTFOLIO_EXCLUSION" \
  "$ROOTNOISE_CANARY"
do
  if [ ! -s "$REQUIRED" ]; then
    STATUS=FAIL
    echo "MISSING_PREREQUISITE=$REQUIRED" >> "$REPORT/preflight_errors.txt"
  fi
done

if [ ! -x "$PYTHON" ]; then
  STATUS=FAIL
  echo "PYTHON_NOT_FOUND=$PYTHON" >> "$REPORT/preflight_errors.txt"
fi

# ---------------------------------------------------------------------------
# 2. Stable identity + exclusion-index core module
# ---------------------------------------------------------------------------
cat > "$INDEX_MODULE_STAGED" <<'PY'
"""Cross-generation terminal portfolio exclusion index."""
from __future__ import annotations

import hashlib
from collections.abc import Mapping, Sequence
from typing import Any

from foldbindrl.context.generalized_multi_scaffold import canonical

CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT = (
    "mcts-cross-generation-portfolio-exclusion-index-v1"
)
COMPLEX_EVALUATION_IDENTITY_CONTRACT = "mcts-complex-evaluation-identity-v1"
TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT = "mcts-terminal-candidate-portfolio-v1"


class CrossGenerationPortfolioIndexError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def stable_complex_evaluation_identity(*, context_id: str, sequence: str) -> str:
    """Stable identity = context_id + sequence; excludes cycle-local candidate_id."""
    context = str(context_id).strip()
    seq = str(sequence).strip()
    if len(context) != 64:
        raise CrossGenerationPortfolioIndexError("context_id must be a 64-character identity")
    if not seq:
        raise CrossGenerationPortfolioIndexError("sequence must not be empty")
    return _sha({
        "contract": COMPLEX_EVALUATION_IDENTITY_CONTRACT,
        "context_id": context,
        "sequence": seq,
    })


def build_cross_generation_portfolio_exclusion_index(
    *, target_id: str, source_portfolios: Sequence[tuple[str, Mapping[str, Any]]]
) -> dict[str, Any]:
    target = str(target_id).strip()
    if not target:
        raise CrossGenerationPortfolioIndexError("target_id must not be empty")
    if not source_portfolios:
        raise CrossGenerationPortfolioIndexError("at least one historical portfolio is required")

    digests: list[str] = []
    identities: set[str] = set()
    historical_candidate_count = 0

    for digest, portfolio in source_portfolios:
        digest = str(digest)
        if len(digest) != 64:
            raise CrossGenerationPortfolioIndexError("source portfolio digest is invalid")
        if portfolio.get("contract") != TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT:
            raise CrossGenerationPortfolioIndexError("historical portfolio contract differs")
        if str(portfolio.get("target_id")) != target:
            raise CrossGenerationPortfolioIndexError("historical portfolio target differs")
        rows = portfolio.get("candidates")
        if not isinstance(rows, Sequence) or isinstance(rows, (str, bytes)):
            raise CrossGenerationPortfolioIndexError("historical candidate inventory is invalid")
        digests.append(digest)
        for row in rows:
            if not isinstance(row, Mapping):
                raise CrossGenerationPortfolioIndexError("historical candidate record is invalid")
            historical_candidate_count += 1
            identities.add(stable_complex_evaluation_identity(
                context_id=str(row["context_id"]), sequence=str(row["sequence"])
            ))

    core = {
        "contract": CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
        "target_id": target,
        "identity_contract": COMPLEX_EVALUATION_IDENTITY_CONTRACT,
        "identity_semantics": "CONTEXT_ID_PLUS_SEQUENCE",
        "source_portfolio_sha256s": sorted(set(digests)),
        "source_portfolio_count": len(set(digests)),
        "historical_candidate_count": historical_candidate_count,
        "unique_complex_evaluation_identity_count": len(identities),
        "complex_evaluation_identities": sorted(identities),
        "exclude_exact_context_sequence_only": True,
        "exclude_entire_root": False,
        "exclude_entire_scaffold": False,
        "exclude_entire_pose": False,
    }
    return {**core, "index_fingerprint": _sha(core)}


def validate_cross_generation_portfolio_exclusion_index(
    document: Mapping[str, Any], *, expected_target_id: str | None = None
) -> frozenset[str]:
    if document.get("contract") != CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT:
        raise CrossGenerationPortfolioIndexError("cross-generation exclusion contract differs")
    if document.get("identity_contract") != COMPLEX_EVALUATION_IDENTITY_CONTRACT \
            or document.get("identity_semantics") != "CONTEXT_ID_PLUS_SEQUENCE":
        raise CrossGenerationPortfolioIndexError("cross-generation identity semantics differ")
    if expected_target_id is not None and str(document.get("target_id")) != str(expected_target_id):
        raise CrossGenerationPortfolioIndexError("cross-generation exclusion target differs")
    rows = document.get("complex_evaluation_identities")
    if not isinstance(rows, Sequence) or isinstance(rows, (str, bytes)):
        raise CrossGenerationPortfolioIndexError("cross-generation identity inventory is invalid")
    identities = frozenset(str(value) for value in rows)
    if len(identities) != len(rows) or any(len(value) != 64 for value in identities):
        raise CrossGenerationPortfolioIndexError("cross-generation identity inventory differs")
    core = {key: value for key, value in document.items() if key != "index_fingerprint"}
    if str(document.get("index_fingerprint")) != _sha(core):
        raise CrossGenerationPortfolioIndexError("cross-generation exclusion fingerprint differs")
    return identities
PY

# ---------------------------------------------------------------------------
# 3. Content-addressed Stage 03B builder
# ---------------------------------------------------------------------------
cat > "$INDEX_SCRIPT_STAGED" <<'PY'
#!/usr/bin/env python3
"""Cache a content-addressed cross-generation terminal portfolio exclusion index."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.terminal_candidate_portfolio import TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT
from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
    CrossGenerationPortfolioIndexError,
    build_cross_generation_portfolio_exclusion_index,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "cross_generation_portfolio_exclusion_indices"
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise CrossGenerationPortfolioIndexError("content-addressed exclusion-index collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--portfolio", action="append", required=True, type=Path)
    parser.add_argument("--minimum-source-count", type=int, default=1)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        paths = sorted({value.resolve() for value in args.portfolio})
        if args.minimum_source_count < 1 or len(paths) < args.minimum_source_count:
            raise CrossGenerationPortfolioIndexError("historical portfolio source count is below minimum")
        sources = []
        for path in paths:
            loaded_path, document = load_content_addressed(path, TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT)
            sources.append((loaded_path.stem, document))
        document = build_cross_generation_portfolio_exclusion_index(
            target_id=args.target_id, source_portfolios=sources
        )
        cache_path = artifact_sha = None
        roundtrip = False
        if args.write:
            cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS",
            "contract": CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
            "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "target_id": document["target_id"],
            "source_portfolio_count": document["source_portfolio_count"],
            "historical_candidate_count": document["historical_candidate_count"],
            "unique_complex_evaluation_identity_count": document["unique_complex_evaluation_identity_count"],
            "identity_semantics": document["identity_semantics"],
            "roundtrip_verified": roundtrip,
        }, sort_keys=True))
        return 0
    except (CrossGenerationPortfolioIndexError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY

# ---------------------------------------------------------------------------
# 4. Tests
# ---------------------------------------------------------------------------
cat > "$TEST_INDEX_STAGED" <<'PY'
from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    build_cross_generation_portfolio_exclusion_index,
    stable_complex_evaluation_identity,
    validate_cross_generation_portfolio_exclusion_index,
)

A = "a" * 64
B = "b" * 64


def _portfolio(rows):
    return {
        "contract": "mcts-terminal-candidate-portfolio-v1",
        "target_id": "pdl1_generic_v1",
        "candidates": [
            {"candidate_id": str(index + 1) * 64, "context_id": context, "sequence": sequence}
            for index, (context, sequence) in enumerate(rows)
        ],
    }


def test_stable_identity_is_deterministic():
    assert stable_complex_evaluation_identity(context_id=A, sequence="AAAA") \
        == stable_complex_evaluation_identity(context_id=A, sequence="AAAA")


def test_identity_changes_with_context_or_sequence():
    base = stable_complex_evaluation_identity(context_id=A, sequence="AAAA")
    assert base != stable_complex_evaluation_identity(context_id=B, sequence="AAAA")
    assert base != stable_complex_evaluation_identity(context_id=A, sequence="AAAK")


def test_index_deduplicates_same_context_sequence_across_cycles():
    index = build_cross_generation_portfolio_exclusion_index(
        target_id="pdl1_generic_v1",
        source_portfolios=[
            ("1" * 64, _portfolio([(A, "AAAA"), (B, "BBBB")])),
            ("2" * 64, _portfolio([(A, "AAAA")])),
        ],
    )
    assert index["source_portfolio_count"] == 2
    assert index["historical_candidate_count"] == 3
    assert index["unique_complex_evaluation_identity_count"] == 2
    assert len(validate_cross_generation_portfolio_exclusion_index(
        index, expected_target_id="pdl1_generic_v1"
    )) == 2
PY

cat > "$TEST_WIRING_STAGED" <<'PY'
import hashlib

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.exploration.cross_generation_portfolio import stable_complex_evaluation_identity
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT, TERMINAL_REQUEST_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import TerminalPortfolioConfig, build_terminal_candidate_portfolio


def _sha(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def _request(request_id, sequence, root_id):
    path = ["f" * 64]
    return {
        "contract": TERMINAL_REQUEST_CONTRACT,
        "request_id": request_id,
        "task_id": "task-1",
        "root_id": root_id,
        "context_id": "a" * 64,
        "scaffold_id": "HHH_test",
        "pose_id": "b" * 64,
        "sequence": sequence,
        "mutation_history": [],
        "node_visit_count": 1,
        "node_mean_bootstrap_value": -0.5,
        "search_path_node_ids": path,
        "path_fingerprint": _sha(path),
        "terminal_compatible_packing_fingerprints": ["c" * 64],
        "structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
    }


def test_historical_context_sequence_is_removed_before_esmfold():
    old = _request("1" * 64, "AAAA", "d" * 64)
    new = _request("2" * 64, "AAAK", "e" * 64)
    search = {
        "contract": PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
        "target_id": "pdl1_generic_v1",
        "search_execution_status": "COMPLETE",
        "terminal_structure_evaluation_status": "PENDING_ESMFOLD_THEN_BOLTZ",
        "native_terminal_tree_backup_count": 0,
        "rl_replay_record_count": 0,
        "total_simulation_count": 2,
        "total_bootstrap_leaf_backup_count": 2,
        "neural_forward_leaf_backup_count": 2,
        "inherited_terminal_fallback_backup_count": 0,
        "novel_terminal_request_count": 2,
        "terminal_requests": [old, new],
        "results": [{"task_id": "task-1", "root_node_id": "f" * 64}],
    }
    historical = stable_complex_evaluation_identity(context_id="a" * 64, sequence="AAAA")
    document = build_terminal_candidate_portfolio(
        search=search,
        source_search_sha256="9" * 64,
        config=TerminalPortfolioConfig(
            maximum_candidate_count=8,
            maximum_candidates_per_context=8,
            maximum_candidates_per_root=8,
        ),
        excluded_complex_evaluation_identities=frozenset({historical}),
        source_exclusion_index_sha256="8" * 64,
    )
    assert document["cross_generation_excluded_terminal_request_count"] == 1
    assert document["novel_terminal_request_count_after_cross_generation_exclusion"] == 1
    assert document["selected_candidate_count"] == 1
    candidate = document["candidates"][0]
    assert candidate["sequence"] == "AAAK"
    assert candidate["complex_evaluation_identity"] == stable_complex_evaluation_identity(
        context_id="a" * 64, sequence="AAAK"
    )
    assert len(candidate["candidate_id"]) == 64
PY

# ---------------------------------------------------------------------------
# 5. Architecture document
# ---------------------------------------------------------------------------
cat > "$DOC_STAGED" <<'MD'
# Cross-generation Portfolio Exclusion v1

## Stable Complex-evaluation Identity

现有 `candidate_id` 绑定 `source_search_sha256 + request_id`，属于 cycle-local provenance identity。
跨 generation 的稳定评价身份必须使用：

    context_id + sequence

## Pipeline

    Stage 03 MCTS Search
            |
            v
    Historical Stage-04 Portfolios
            |
            v
    Stage 03B Content-addressed Exclusion Index
            |
            v
    Stage 04 Terminal Portfolio
            |
            v
    Exact context+sequence exclusion
            |
            v
    Novel Candidate Portfolio
            |
            v
    ESMFold -> Boltz2 -> Terminal Evaluation

## 与 Root Dirichlet Noise 的关系

Root Dirichlet Noise 负责扩大 root action support（根动作支持集）；
Cross-generation Portfolio Exclusion 负责阻止已经评价过的 exact context+sequence 再次消耗结构推理预算。

排除器不会排除整个 root、scaffold 或 pose，因此同一 root 在新 Dirichlet noise 下产生的新 sequence 仍然允许进入评价。

## Frozen invariants

不修改 Terminal Reward、Exactly-once Native Backup、Policy/Value Loss、Strict Promotion Gate、Active Checkpoint、AF3 external-validation boundary。
MD

# ---------------------------------------------------------------------------
# 6. Full canary config：Root Dirichlet + Cross-generation Exclusion
# ---------------------------------------------------------------------------
if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$ROOTNOISE_CANARY" "$FULL_CANARY_STAGED" <<'PY' \
    > "$REPORT/config_build.log" 2> "$REPORT/config_build_error.log"
import json
import sys
from pathlib import Path

source = Path(sys.argv[1])
target = Path(sys.argv[2])
config = json.loads(source.read_text(encoding="utf-8"))
if config.get("contract") != "production-learning-cycle-config-v1":
    raise SystemExit("unexpected learning-cycle contract")
portfolio = config.get("portfolio")
if not isinstance(portfolio, dict):
    raise SystemExit("portfolio configuration is absent")
portfolio["cross_generation_exclusion_enabled"] = True
target.write_text(json.dumps(config, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
print("CONFIG_BUILD=PASS")
PY
  CONFIG_RC=$?
  if [ "$CONFIG_RC" -ne 0 ]; then STATUS=FAIL; fi
fi

# ---------------------------------------------------------------------------
# 7. New-file conflict check
# ---------------------------------------------------------------------------
check_conflict() {
  local SRC="$1" DST="$2"
  if [ -e "$DST" ] && ! cmp -s "$SRC" "$DST"; then
    echo "CONFLICT=$DST" >> "$REPORT/preflight_conflicts.txt"
    STATUS=FAIL
  fi
}

check_conflict "$INDEX_MODULE_STAGED" "$INDEX_MODULE_TARGET"
check_conflict "$INDEX_SCRIPT_STAGED" "$INDEX_SCRIPT_TARGET"
check_conflict "$TEST_INDEX_STAGED" "$TEST_INDEX_TARGET"
check_conflict "$TEST_WIRING_STAGED" "$TEST_WIRING_TARGET"
check_conflict "$FULL_CANARY_STAGED" "$FULL_CANARY_TARGET"
check_conflict "$DOC_STAGED" "$DOC_TARGET"

# ---------------------------------------------------------------------------
# 8. Precision patcher（精确补丁）
# ---------------------------------------------------------------------------
PATCHER="$REPORT/patch_stage117d2.py"
cat > "$PATCHER" <<'PY'
from __future__ import annotations

import shutil
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
backup = Path(sys.argv[2]).resolve()


def patch_once(relative, old, new, marker):
    path = project / relative
    text = path.read_text(encoding="utf-8")
    if marker in text:
        return "ALREADY_PATCHED"
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{relative}: expected exactly one source pattern, found {count}")
    backup_path = backup / relative
    backup_path.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(path, backup_path)
    path.write_text(text.replace(old, new, 1), encoding="utf-8", newline="\n")
    return "PATCHED"

results = {}

relative = "src/foldbindrl/mcts/terminal_candidate_portfolio.py"
old = '''from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
    TERMINAL_REQUEST_CONTRACT,
)
'''
new = '''from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
    TERMINAL_REQUEST_CONTRACT,
)
from foldbindrl.mcts.exploration.portfolio_exclusion import CrossGenerationPortfolioExclusion
from foldbindrl.mcts.exploration.cross_generation_portfolio import stable_complex_evaluation_identity
'''
results["portfolio_imports"] = patch_once(relative, old, new, "stable_complex_evaluation_identity")

old = '''def build_terminal_candidate_portfolio(
    *, search: Mapping[str, Any], source_search_sha256: str,
    config: TerminalPortfolioConfig,
) -> dict[str, Any]:
    config.validate()
    if len(source_search_sha256) != 64:
        raise TerminalCandidatePortfolioError("source search digest is invalid")
    requests = _validate_search(search)
    fallback = int(search["inherited_terminal_fallback_backup_count"])
'''
new = '''def build_terminal_candidate_portfolio(
    *, search: Mapping[str, Any], source_search_sha256: str,
    config: TerminalPortfolioConfig,
    excluded_complex_evaluation_identities: frozenset[str] = frozenset(),
    source_exclusion_index_sha256: str | None = None,
) -> dict[str, Any]:
    config.validate()
    if len(source_search_sha256) != 64:
        raise TerminalCandidatePortfolioError("source search digest is invalid")
    if source_exclusion_index_sha256 is not None and len(str(source_exclusion_index_sha256)) != 64:
        raise TerminalCandidatePortfolioError("source exclusion-index digest is invalid")
    requests = _validate_search(search)
    exclusion = CrossGenerationPortfolioExclusion.from_candidate_ids(
        excluded_complex_evaluation_identities
    )
    novel_requests = []
    excluded_request_count = 0
    for request in requests:
        complex_identity = stable_complex_evaluation_identity(
            context_id=str(request["context_id"]), sequence=str(request["sequence"])
        )
        if exclusion.is_excluded(complex_identity):
            excluded_request_count += 1
            continue
        novel_requests.append(request)
    if not novel_requests:
        raise TerminalCandidatePortfolioError(
            "cross-generation exclusion removed every terminal request; collect genuinely novel MCTS candidates"
        )
    fallback = int(search["inherited_terminal_fallback_backup_count"])
'''
results["portfolio_exclusion"] = patch_once(
    relative, old, new, "excluded_complex_evaluation_identities: frozenset[str]"
)

old = '''    representatives: dict[tuple[str, str], Mapping[str, Any]] = {}
    for request in requests:
        key = (str(request["context_id"]), str(request["sequence"]))
'''
new = '''    representatives: dict[tuple[str, str], Mapping[str, Any]] = {}
    for request in novel_requests:
        key = (str(request["context_id"]), str(request["sequence"]))
'''
results["portfolio_novel_representatives"] = patch_once(relative, old, new, "for request in novel_requests:")

old = '''    expected_contexts = {str(value["context_id"]) for value in requests}
    selected_contexts = {str(value["context_id"]) for value in selected}
'''
new = '''    expected_contexts = {str(value["context_id"]) for value in novel_requests}
    selected_contexts = {str(value["context_id"]) for value in selected}
'''
results["portfolio_coverage"] = patch_once(relative, old, new, "for value in novel_requests}")

old = '''        candidates.append({
            "candidate_id": _sha(identity), "portfolio_rank": rank,
            "source_request_id": request["request_id"],
'''
new = '''        complex_evaluation_identity = stable_complex_evaluation_identity(
            context_id=str(request["context_id"]), sequence=str(request["sequence"])
        )
        candidates.append({
            "candidate_id": _sha(identity), "portfolio_rank": rank,
            "complex_evaluation_identity": complex_evaluation_identity,
            "source_request_id": request["request_id"],
'''
results["portfolio_candidate_identity"] = patch_once(
    relative, old, new, '"complex_evaluation_identity": complex_evaluation_identity'
)

old = '''        "source_terminal_request_count": len(requests),
        "deduplicated_context_sequence_count": len(representatives),
        "selected_candidate_count": len(candidates),
'''
new = '''        "source_terminal_request_count": len(requests),
        "source_exclusion_index_sha256": source_exclusion_index_sha256,
        "historical_complex_evaluation_identity_count": len(excluded_complex_evaluation_identities),
        "cross_generation_excluded_terminal_request_count": excluded_request_count,
        "novel_terminal_request_count_after_cross_generation_exclusion": len(novel_requests),
        "cross_generation_exclusion_status": (
            "ACTIVE" if source_exclusion_index_sha256 is not None else "DISABLED"
        ),
        "cross_generation_exclusion_identity_semantics": "CONTEXT_ID_PLUS_SEQUENCE",
        "deduplicated_context_sequence_count": len(representatives),
        "selected_candidate_count": len(candidates),
'''
results["portfolio_metadata"] = patch_once(relative, old, new, '"cross_generation_exclusion_status": (')

relative = "scripts/data/build_mcts_terminal_candidate_portfolio.py"
old = '''from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT, TerminalCandidatePortfolioError,
    TerminalPortfolioConfig, build_terminal_candidate_portfolio,
)
'''
new = '''from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT, TerminalCandidatePortfolioError,
    TerminalPortfolioConfig, build_terminal_candidate_portfolio,
)
from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
    validate_cross_generation_portfolio_exclusion_index,
)
'''
results["builder_imports"] = patch_once(relative, old, new, "validate_cross_generation_portfolio_exclusion_index")

old = '''    parser.add_argument("--search-run", required=True, type=Path)
    parser.add_argument("--maximum-candidate-count", type=int, default=64)
'''
new = '''    parser.add_argument("--search-run", required=True, type=Path)
    parser.add_argument("--exclusion-index", type=Path)
    parser.add_argument("--maximum-candidate-count", type=int, default=64)
'''
results["builder_parser"] = patch_once(relative, old, new, 'parser.add_argument("--exclusion-index", type=Path)')

old = '''        document = build_terminal_candidate_portfolio(
            search=search, source_search_sha256=search_path.stem, config=config,
        )
'''
new = '''        excluded_complex_identities = frozenset()
        source_exclusion_index_sha256 = None
        if args.exclusion_index is not None:
            exclusion_path, exclusion_document = load_content_addressed(
                args.exclusion_index,
                CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
            )
            excluded_complex_identities = validate_cross_generation_portfolio_exclusion_index(
                exclusion_document, expected_target_id=str(search["target_id"])
            )
            source_exclusion_index_sha256 = exclusion_path.stem
        document = build_terminal_candidate_portfolio(
            search=search,
            source_search_sha256=search_path.stem,
            config=config,
            excluded_complex_evaluation_identities=excluded_complex_identities,
            source_exclusion_index_sha256=source_exclusion_index_sha256,
        )
'''
results["builder_load_index"] = patch_once(relative, old, new, "excluded_complex_identities = frozenset()")

old = '''            "source_terminal_request_count": document["source_terminal_request_count"],
            "deduplicated_context_sequence_count": document["deduplicated_context_sequence_count"],
            "selected_candidate_count": document["selected_candidate_count"],
'''
new = '''            "source_terminal_request_count": document["source_terminal_request_count"],
            "source_exclusion_index_sha256": document["source_exclusion_index_sha256"],
            "historical_complex_evaluation_identity_count": document["historical_complex_evaluation_identity_count"],
            "cross_generation_excluded_terminal_request_count": document["cross_generation_excluded_terminal_request_count"],
            "novel_terminal_request_count_after_cross_generation_exclusion": document["novel_terminal_request_count_after_cross_generation_exclusion"],
            "cross_generation_exclusion_status": document["cross_generation_exclusion_status"],
            "cross_generation_exclusion_identity_semantics": document["cross_generation_exclusion_identity_semantics"],
            "deduplicated_context_sequence_count": document["deduplicated_context_sequence_count"],
            "selected_candidate_count": document["selected_candidate_count"],
'''
results["builder_summary"] = patch_once(
    relative, old, new, '"cross_generation_excluded_terminal_request_count": document['
)

relative = "scripts/run/run_production_learning_cycle.py"
old = '''        portfolio = runner.run("04_terminal_portfolio", _command(
            python, project, "scripts/data/build_mcts_terminal_candidate_portfolio.py",
            "--project-root", project, "--search-run", search_path,
            "--maximum-candidate-count", portfolio_config["maximum_candidate_count"],
            "--maximum-candidates-per-context", portfolio_config["maximum_candidates_per_context"],
            "--maximum-candidates-per-root", portfolio_config["maximum_candidates_per_root"],
            "--esmfold-num-recycles", config["esmfold"]["num_recycles"],
            "--esmfold-chunk-size", config["esmfold"]["chunk_size"],
            "--esmfold-max-tokens-per-batch", config["esmfold"]["max_tokens_per_batch"], "--write",
        ))
'''
new = '''        exclusion_path = None
        if portfolio_config.get("cross_generation_exclusion_enabled", False):
            historical_portfolio_paths = set()
            for prior_state_path in sorted(cycle_root.parent.glob("*/state.json")):
                if prior_state_path.resolve() == state_path.resolve():
                    continue
                try:
                    prior_state = read_object(prior_state_path, "prior learning-cycle state")
                except ProductionLearningCycleError:
                    continue
                prior_step = prior_state.get("steps", {}).get("04_terminal_portfolio", {})
                prior_result = prior_step.get("result") if prior_step.get("status") == "PASS" else None
                if isinstance(prior_result, dict):
                    prior_cache = Path(str(prior_result.get("cache_path", ""))).resolve()
                    if prior_cache.is_file():
                        historical_portfolio_paths.add(prior_cache)
            if not historical_portfolio_paths:
                raise ProductionLearningCycleBlocked(
                    "cross-generation portfolio exclusion is enabled but no completed historical portfolio exists"
                )
            exclusion_command = list(_command(
                python, project,
                "scripts/data/cache_cross_generation_terminal_portfolio_exclusion_index.py",
                "--project-root", project,
                "--target-id", target_id,
                "--minimum-source-count", 1,
                "--write",
            ))
            for historical_portfolio_path in sorted(historical_portfolio_paths):
                exclusion_command.extend(("--portfolio", str(historical_portfolio_path)))
            exclusion = runner.run(
                "03b_cross_generation_portfolio_exclusion_index",
                exclusion_command,
            )
            exclusion_path = require_path(
                exclusion["cache_path"],
                "cross-generation terminal portfolio exclusion index",
            )

        portfolio_command = list(_command(
            python, project, "scripts/data/build_mcts_terminal_candidate_portfolio.py",
            "--project-root", project, "--search-run", search_path,
            "--maximum-candidate-count", portfolio_config["maximum_candidate_count"],
            "--maximum-candidates-per-context", portfolio_config["maximum_candidates_per_context"],
            "--maximum-candidates-per-root", portfolio_config["maximum_candidates_per_root"],
            "--esmfold-num-recycles", config["esmfold"]["num_recycles"],
            "--esmfold-chunk-size", config["esmfold"]["chunk_size"],
            "--esmfold-max-tokens-per-batch", config["esmfold"]["max_tokens_per_batch"], "--write",
        ))
        if exclusion_path is not None:
            portfolio_command.extend(("--exclusion-index", str(exclusion_path)))
        portfolio = runner.run("04_terminal_portfolio", portfolio_command)
'''
results["cycle_wiring"] = patch_once(
    relative, old, new, "03b_cross_generation_portfolio_exclusion_index"
)

for key, value in sorted(results.items()):
    print(f"{key}={value}")
PY

if [ "$STATUS" = PASS ]; then
  "$PYTHON" "$PATCHER" "$PROJECT" "$BACKUP" \
    > "$REPORT/patch.log" 2> "$REPORT/patch_error.log"
  PATCH_RC=$?
  if [ "$PATCH_RC" -ne 0 ]; then STATUS=FAIL; fi
fi

# ---------------------------------------------------------------------------
# 9. Install new files
# ---------------------------------------------------------------------------
install_new_or_identical() {
  local SRC="$1" DST="$2" MODE="$3"
  mkdir -p "$(dirname "$DST")"
  if [ ! -e "$DST" ]; then
    cp "$SRC" "$DST" || return 1
    chmod "$MODE" "$DST" || return 1
    echo "$DST" >> "$CREATED_FILES"
    return 0
  fi
  cmp -s "$SRC" "$DST" || return 1
  chmod "$MODE" "$DST" || return 1
}

if [ "$STATUS" = PASS ]; then
  install_new_or_identical "$INDEX_MODULE_STAGED" "$INDEX_MODULE_TARGET" 0644 || STATUS=FAIL
  install_new_or_identical "$INDEX_SCRIPT_STAGED" "$INDEX_SCRIPT_TARGET" 0750 || STATUS=FAIL
  install_new_or_identical "$TEST_INDEX_STAGED" "$TEST_INDEX_TARGET" 0644 || STATUS=FAIL
  install_new_or_identical "$TEST_WIRING_STAGED" "$TEST_WIRING_TARGET" 0644 || STATUS=FAIL
  install_new_or_identical "$FULL_CANARY_STAGED" "$FULL_CANARY_TARGET" 0644 || STATUS=FAIL
  install_new_or_identical "$DOC_STAGED" "$DOC_TARGET" 0644 || STATUS=FAIL
fi

# ---------------------------------------------------------------------------
# 10. Syntax check
# ---------------------------------------------------------------------------
if [ "$STATUS" = PASS ]; then
  "$PYTHON" - \
    "$INDEX_MODULE_TARGET" "$INDEX_SCRIPT_TARGET" "$PORTFOLIO_CORE" "$PORTFOLIO_BUILD" \
    "$CYCLE" "$TEST_INDEX_TARGET" "$TEST_WIRING_TARGET" <<'PY' \
    > "$REPORT/syntax.log" 2> "$REPORT/syntax_error.log"
import sys
from pathlib import Path
for raw in sys.argv[1:]:
    path = Path(raw)
    compile(path.read_text(encoding="utf-8"), str(path), "exec")
    print(f"OK {path}")
PY
  SYNTAX_RC=$?
  if [ "$SYNTAX_RC" -ne 0 ]; then STATUS=FAIL; fi
fi

# ---------------------------------------------------------------------------
# 11. Clean import + config verification
# ---------------------------------------------------------------------------
if [ "$STATUS" = PASS ]; then
  (
    cd /tmp 2>/dev/null || true
    env -u PYTHONPATH PYTHONDONTWRITEBYTECODE=1 "$PYTHON" - "$FULL_CANARY_TARGET" <<'PY'
import json
import sys
from pathlib import Path
from foldbindrl.mcts.exploration.cross_generation_portfolio import (
    CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT,
    stable_complex_evaluation_identity,
)
config = json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
checks = {
    "root_dirichlet_enabled": config["search"].get("root_dirichlet_enabled") is True,
    "cross_generation_exclusion_enabled": config["portfolio"].get("cross_generation_exclusion_enabled") is True,
    "identity_length": len(stable_complex_evaluation_identity(context_id="a" * 64, sequence="AAAA")) == 64,
    "index_contract": CROSS_GENERATION_PORTFOLIO_EXCLUSION_INDEX_CONTRACT == "mcts-cross-generation-portfolio-exclusion-index-v1",
}
ok = all(checks.values())
print(json.dumps({"status": "PASS" if ok else "FAIL", "checks": checks}, indent=2, sort_keys=True))
raise SystemExit(0 if ok else 1)
PY
  ) > "$REPORT/import_verification.json" 2> "$REPORT/import_verification_error.log"
  IMPORT_RC=$?
  if [ "$IMPORT_RC" -ne 0 ]; then STATUS=FAIL; fi
fi

# ---------------------------------------------------------------------------
# 12. Static production wiring audit
# ---------------------------------------------------------------------------
if [ "$STATUS" = PASS ]; then
  "$PYTHON" - "$PORTFOLIO_CORE" "$PORTFOLIO_BUILD" "$CYCLE" <<'PY' \
    > "$REPORT/static_wiring.json" 2> "$REPORT/static_wiring_error.log"
import json
import sys
from pathlib import Path
core = Path(sys.argv[1]).read_text(encoding="utf-8")
builder = Path(sys.argv[2]).read_text(encoding="utf-8")
cycle = Path(sys.argv[3]).read_text(encoding="utf-8")
stage03b_position = cycle.find(
    '"03b_cross_generation_portfolio_exclusion_index"'
)
stage04_execution_position = cycle.find(
    'runner.run("04_terminal_portfolio", portfolio_command)'
)

checks = {
    "stable_identity_in_core": "stable_complex_evaluation_identity" in core,
    "candidate_id_semantics_retained": '"candidate_id": _sha(identity)' in core,
    "complex_identity_added": '"complex_evaluation_identity"' in core,
    "builder_accepts_index": "--exclusion-index" in builder,
    "stage03b_present": stage03b_position >= 0,
    "historical_stage04_scan": '.get("04_terminal_portfolio", {})' in cycle,
    "stage04_execution_present": stage04_execution_position >= 0,
    "exclusion_before_stage04_execution": (
        stage03b_position >= 0
        and stage04_execution_position >= 0
        and stage03b_position < stage04_execution_position
    ),
}
ok = all(checks.values())
print(json.dumps({"status": "PASS" if ok else "FAIL", "checks": checks}, indent=2, sort_keys=True))
raise SystemExit(0 if ok else 1)
PY
  STATIC_RC=$?
  if [ "$STATIC_RC" -ne 0 ]; then STATUS=FAIL; fi
fi

# ---------------------------------------------------------------------------
# 13. Targeted tests
# ---------------------------------------------------------------------------
if [ "$STATUS" = PASS ]; then
  (
    cd "$PROJECT" 2>/dev/null || true
    env -u PYTHONPATH PYTHONDONTWRITEBYTECODE=1 "$PYTHON" -m pytest \
      "$PROJECT/tests/unit/mcts/exploration" \
      "$PROJECT/tests/unit/mcts/test_terminal_candidate_portfolio.py" \
      "$PROJECT/tests/unit/mcts/test_cross_generation_portfolio_wiring.py" \
      "$PROJECT/tests/unit/orchestration/test_production_learning_cycle.py" \
      -q -p no:cacheprovider
  ) > "$REPORT/pytest.log" 2> "$REPORT/pytest_error.log"
  TEST_RC=$?
  if [ "$TEST_RC" -ne 0 ]; then STATUS=FAIL; fi
fi

# ---------------------------------------------------------------------------
# 14. Rollback on failure
# ---------------------------------------------------------------------------
if [ "$STATUS" != PASS ]; then
  if [ -d "$BACKUP" ]; then
    while IFS= read -r FILE; do
      RELATIVE="${FILE#"$BACKUP"/}"
      TARGET="$PROJECT/$RELATIVE"
      mkdir -p "$(dirname "$TARGET")"
      cp "$FILE" "$TARGET"
    done < <(find "$BACKUP" -type f -print)
  fi
  if [ -s "$CREATED_FILES" ]; then
    while IFS= read -r CREATED; do rm -f "$CREATED"; done < "$CREATED_FILES"
  fi
  ROLLBACK_APPLIED=true
fi

# ---------------------------------------------------------------------------
# 15. Quiet summary
# ---------------------------------------------------------------------------
TEST_SUMMARY=$(tail -n 1 "$REPORT/pytest.log" 2>/dev/null)
if [ "$STATUS" = PASS ]; then READY=true; else READY=false; fi

{
  echo "STAGE_117D2_R1_STATUS=$STATUS"
  echo "CROSS_GENERATION_PORTFOLIO_EXCLUSION_READY=$READY"
  echo "STABLE_COMPLEX_IDENTITY=CONTEXT_ID_PLUS_SEQUENCE"
  echo "CANDIDATE_ID_SEMANTICS_UNCHANGED=true"
  echo "EXCLUSION_STAGE=03b_cross_generation_portfolio_exclusion_index"
  echo "EXCLUSION_BEFORE_ESMFOLD=true"
  echo "EXCLUDE_EXACT_CONTEXT_SEQUENCE_ONLY=true"
  echo "EXCLUDE_ENTIRE_ROOT=false"
  echo "EXCLUDE_ENTIRE_SCAFFOLD=false"
  echo "EXCLUDE_ENTIRE_POSE=false"
  echo "ROOT_DIRICHLET_PRODUCTION_WIRING_UNCHANGED=true"
  echo "EXPLORE02_STARTED=false"
  echo "PROMOTION_THRESHOLDS_UNCHANGED=true"
  echo "TERMINAL_REWARD_UNCHANGED=true"
  echo "TRAINING_LOSS_UNCHANGED=true"
  echo "EXACTLY_ONCE_BACKUP_UNCHANGED=true"
  echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
  echo "ROLLBACK_APPLIED=$ROLLBACK_APPLIED"
  echo "PATCH_RC=$PATCH_RC"
  echo "CONFIG_RC=$CONFIG_RC"
  echo "SYNTAX_RC=$SYNTAX_RC"
  echo "IMPORT_RC=$IMPORT_RC"
  echo "STATIC_RC=$STATIC_RC"
  echo "TEST_RC=$TEST_RC"
  echo "TEST_SUMMARY=$TEST_SUMMARY"
  echo "FULL_CANARY_CONFIG=$FULL_CANARY_TARGET"
  echo "BACKUP=$BACKUP"
  echo "REPORT=$REPORT"
} > "$REPORT/SUMMARY.txt"

cat "$REPORT/SUMMARY.txt"

if [ "$STATUS" = PASS ]; then true; else false; fi
