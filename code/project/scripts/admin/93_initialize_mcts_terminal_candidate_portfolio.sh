#!/usr/bin/env bash
# FoldBindRL_next Stage 10AL: diverse MCTS terminal-candidate portfolio for structure evaluation.
set -uo pipefail

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="/tmp/a_x"
    local log_file="${log_root}/93_initialize_mcts_terminal_candidate_portfolio.log"
    local payload="${log_root}/payload.93.$$"
    local import_rc=0 conflict_count=0 install_rc=0 test_rc=0

    mkdir -p "$log_root"
    {
        printf '[INFO] project=%s\n' "$project"
        printf '[INFO] python=%s\n' "$python_bin"
        date -u '+[INFO] started_utc=%Y-%m-%dT%H:%M:%SZ'
    } >>"$log_file" 2>&1
    if [ ! -f "$project/pyproject.toml" ] || [ ! -x "$python_bin" ]; then
        printf 'STAGE_10AL_STATUS=FAIL\nRC=931\nREASON=PROJECT_OR_PYTHON_MISSING\nLOG=%s\n' "$log_file"
        return 931
    fi
    if [ ! -f "$project/src/foldbindrl/mcts/packing_puct_executor.py" ] || \
       [ ! -f "$project/src/foldbindrl/mcts/production_workplan.py" ]; then
        printf 'STAGE_10AL_STATUS=FAIL\nRC=932\nREASON=STAGE_10AK_PREREQUISITE_MISSING\nLOG=%s\n' "$log_file"
        return 932
    fi
    PYTHONPATH="$project/src${PYTHONPATH:+:$PYTHONPATH}" "$python_bin" -c \
        'from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT' \
        >>"$log_file" 2>&1 || import_rc=$?
    if [ "$import_rc" -ne 0 ]; then
        printf 'STAGE_10AL_STATUS=FAIL\nRC=933\nREASON=PROJECT_IMPORT_FAILED\nIMPORT_RC=%s\nLOG=%s\n' "$import_rc" "$log_file"
        return 933
    fi

    rm -rf "$payload" >>"$log_file" 2>&1
    mkdir -p "$payload/src/foldbindrl/mcts" "$payload/scripts/data" \
        "$payload/tests/unit/mcts" "$payload/docs/architecture" >>"$log_file" 2>&1 || return 934

    cat >"$payload/src/foldbindrl/mcts/terminal_candidate_portfolio.py" <<'PY'
"""Diverse selection of packing-valid MCTS terminals before expensive structure inference."""

from __future__ import annotations

import hashlib
import math
from collections import defaultdict, deque
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.packing_puct_executor import (
    PRODUCTION_MCTS_SEARCH_RUN_CONTRACT,
    TERMINAL_REQUEST_CONTRACT,
)


TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT = "mcts-terminal-candidate-portfolio-v1"


class TerminalCandidatePortfolioError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


@dataclass(frozen=True, slots=True)
class TerminalPortfolioConfig:
    maximum_candidate_count: int = 64
    maximum_candidates_per_context: int = 6
    maximum_candidates_per_root: int = 2
    esmfold_num_recycles: int = 4
    esmfold_chunk_size: int = 128
    esmfold_max_tokens_per_batch: int = 1024

    def validate(self) -> None:
        if min(asdict(self).values()) < 1 \
                or self.maximum_candidates_per_context > self.maximum_candidate_count \
                or self.maximum_candidates_per_root > self.maximum_candidates_per_context:
            raise TerminalCandidatePortfolioError("terminal portfolio configuration is invalid")

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({"contract": "mcts-terminal-portfolio-config-v1", **asdict(self)})


def _validate_search(search: Mapping[str, Any]) -> list[Mapping[str, Any]]:
    if search.get("contract") != PRODUCTION_MCTS_SEARCH_RUN_CONTRACT \
            or search.get("search_execution_status") != "COMPLETE" \
            or search.get("terminal_structure_evaluation_status") != "PENDING_ESMFOLD_THEN_BOLTZ" \
            or int(search.get("native_terminal_tree_backup_count", -1)) != 0 \
            or int(search.get("rl_replay_record_count", -1)) != 0:
        raise TerminalCandidatePortfolioError("production search run is incomplete or already mutated")
    total = int(search.get("total_simulation_count", -1))
    backup = int(search.get("total_bootstrap_leaf_backup_count", -1))
    neural = int(search.get("neural_forward_leaf_backup_count", -1))
    inherited = int(search.get("inherited_terminal_fallback_backup_count", -1))
    if total < 1 or backup != total or neural + inherited != total:
        raise TerminalCandidatePortfolioError("bootstrap backup accounting differs from simulations")
    requests = search.get("terminal_requests")
    if not isinstance(requests, Sequence) or isinstance(requests, (str, bytes)) \
            or len(requests) != int(search.get("novel_terminal_request_count", -1)):
        raise TerminalCandidatePortfolioError("terminal request inventory differs")
    results = search.get("results")
    if not isinstance(results, Sequence) or isinstance(results, (str, bytes)):
        raise TerminalCandidatePortfolioError("search result inventory is invalid")
    result_by_task = {str(value["task_id"]): value for value in results}
    seen = set()
    for request in requests:
        request_id = str(request.get("request_id", ""))
        task_id = str(request.get("task_id", ""))
        path = request.get("search_path_node_ids")
        if request.get("contract") != TERMINAL_REQUEST_CONTRACT \
                or len(request_id) != 64 or request_id in seen \
                or task_id not in result_by_task \
                or not isinstance(path, list) or not path \
                or any(len(str(value)) != 64 for value in path) \
                or len(set(path)) != len(path) \
                or str(request.get("path_fingerprint")) != _sha(path) \
                or str(path[0]) != str(result_by_task[task_id]["root_node_id"]) \
                or request.get("structure_evaluation_status") != "PENDING_ESMFOLD_THEN_BOLTZ" \
                or not request.get("terminal_compatible_packing_fingerprints"):
            raise TerminalCandidatePortfolioError("terminal request identity, path or packing support differs")
        seen.add(request_id)
    return list(requests)


def build_terminal_candidate_portfolio(
    *, search: Mapping[str, Any], source_search_sha256: str,
    config: TerminalPortfolioConfig,
) -> dict[str, Any]:
    config.validate()
    if len(source_search_sha256) != 64:
        raise TerminalCandidatePortfolioError("source search digest is invalid")
    requests = _validate_search(search)
    fallback = int(search["inherited_terminal_fallback_backup_count"])
    total = int(search["total_simulation_count"])
    fallback_fraction = fallback / total

    # Context+sequence is the complex-evaluation identity at this stage. Keep the
    # strongest deterministic representative if the search emitted duplicates.
    representatives: dict[tuple[str, str], Mapping[str, Any]] = {}
    for request in requests:
        key = (str(request["context_id"]), str(request["sequence"]))
        incumbent = representatives.get(key)
        rank = (
            -float(request["node_mean_bootstrap_value"]),
            len(request["mutation_history"]),
            -int(request["node_visit_count"]),
            str(request["request_id"]),
        )
        if incumbent is None:
            representatives[key] = request
        else:
            incumbent_rank = (
                -float(incumbent["node_mean_bootstrap_value"]),
                len(incumbent["mutation_history"]),
                -int(incumbent["node_visit_count"]),
                str(incumbent["request_id"]),
            )
            if rank < incumbent_rank:
                representatives[key] = request

    by_context: dict[str, deque[Mapping[str, Any]]] = {}
    for context_id in sorted({value[0] for value in representatives}):
        values = [value for (context, _), value in representatives.items() if context == context_id]
        values.sort(key=lambda value: (
            -float(value["node_mean_bootstrap_value"]),
            len(value["mutation_history"]),
            -int(value["node_visit_count"]),
            str(value["request_id"]),
        ))
        by_context[context_id] = deque(values)
    selected = []
    per_context = defaultdict(int)
    per_root = defaultdict(int)
    while len(selected) < config.maximum_candidate_count:
        advanced = False
        for context_id in sorted(by_context):
            if len(selected) >= config.maximum_candidate_count:
                break
            if per_context[context_id] >= config.maximum_candidates_per_context:
                continue
            queue = by_context[context_id]
            choice = None
            while queue:
                value = queue.popleft()
                if per_root[str(value["root_id"])] < config.maximum_candidates_per_root:
                    choice = value; break
            if choice is None:
                continue
            selected.append(choice)
            per_context[context_id] += 1
            per_root[str(choice["root_id"])] += 1
            advanced = True
        if not advanced:
            break
    if not selected:
        raise TerminalCandidatePortfolioError("portfolio selection produced no candidates")
    expected_contexts = {str(value["context_id"]) for value in requests}
    selected_contexts = {str(value["context_id"]) for value in selected}
    if selected_contexts != expected_contexts:
        raise TerminalCandidatePortfolioError("diverse portfolio failed to cover every source context")

    candidates = []
    for rank, request in enumerate(selected, start=1):
        identity = {
            "contract": "mcts-terminal-candidate-identity-v1",
            "source_search_sha256": source_search_sha256,
            "request_id": request["request_id"],
        }
        candidates.append({
            "candidate_id": _sha(identity), "portfolio_rank": rank,
            "source_request_id": request["request_id"],
            "root_id": request["root_id"], "task_id": request["task_id"],
            "context_id": request["context_id"], "scaffold_id": request["scaffold_id"],
            "pose_id": request["pose_id"], "sequence": request["sequence"],
            "sequence_sha256": hashlib.sha256(str(request["sequence"]).encode()).hexdigest(),
            "mutation_history": request["mutation_history"],
            "terminal_compatible_packing_fingerprints": request["terminal_compatible_packing_fingerprints"],
            "search_path_node_ids": request["search_path_node_ids"],
            "path_fingerprint": request["path_fingerprint"],
            "bootstrap_value": float(request["node_mean_bootstrap_value"]),
            "visit_count": int(request["node_visit_count"]),
            "selection_score_semantics": "DIVERSITY_FIRST_BOOTSTRAP_VALUE_NOT_AFFINITY",
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_backup_status": "PENDING_STRUCTURE_TRUTH",
        })
    sequence_groups = defaultdict(list)
    for candidate in candidates:
        sequence_groups[str(candidate["sequence"])].append(candidate["candidate_id"])
    esmfold_config = {
        "num_recycles": config.esmfold_num_recycles,
        "chunk_size": config.esmfold_chunk_size,
        "max_tokens_per_batch": config.esmfold_max_tokens_per_batch,
    }
    monomer_requests = []
    for sequence in sorted(sequence_groups):
        identity = {
            "contract": "mcts-portfolio-esmfold-request-identity-v1",
            "sequence": sequence, "esmfold_config": esmfold_config,
        }
        monomer_requests.append({
            "request_id": _sha(identity), "sequence": sequence,
            "candidate_ids": sorted(sequence_groups[sequence]),
            "execution_status": "PENDING",
        })
    core = {
        "contract": TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT,
        "target_id": search["target_id"], "source_search_run_sha256": source_search_sha256,
        "config": asdict(config), "config_fingerprint": config.fingerprint,
        "source_terminal_request_count": len(requests),
        "deduplicated_context_sequence_count": len(representatives),
        "selected_candidate_count": len(candidates),
        "selected_context_count": len(selected_contexts),
        "selected_root_count": len({value["root_id"] for value in candidates}),
        "unique_monomer_sequence_count": len(monomer_requests),
        "inherited_terminal_fallback_fraction": fallback_fraction,
        "search_budget_diagnostic": (
            "SHALLOW_TREE_SATURATED_SIMULATION_BUDGET"
            if fallback_fraction >= 0.90 else "SEARCH_BUDGET_NOT_SATURATED"
        ),
        "candidates": candidates, "monomer_requests": monomer_requests,
        "monomer_evaluation_status": "PENDING_ESMFOLD",
        "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
        "native_terminal_tree_backup_count": 0,
        "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
        "production_mcts_eligible": False, "production_rl_training_eligible": False,
    }
    return {**core, "portfolio_fingerprint": _sha(core)}
PY

    cat >"$payload/scripts/data/build_mcts_terminal_candidate_portfolio.py" <<'PY'
#!/usr/bin/env python3
"""Build a diverse, sequence-deduplicated portfolio from novel MCTS terminals."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, load_content_addressed, sha256_file
from foldbindrl.mcts.packing_puct_executor import PRODUCTION_MCTS_SEARCH_RUN_CONTRACT
from foldbindrl.mcts.terminal_candidate_portfolio import (
    TERMINAL_CANDIDATE_PORTFOLIO_CONTRACT, TerminalCandidatePortfolioError,
    TerminalPortfolioConfig, build_terminal_candidate_portfolio,
)


def _write(project_root: Path, document: dict):
    payload = canonical(document); digest = hashlib.sha256(payload).hexdigest()
    root = project_root.resolve() / "cache" / "mcts_terminal_candidate_portfolios"
    root.mkdir(parents=True, exist_ok=True); output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise TerminalCandidatePortfolioError("content-addressed portfolio collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload); os.replace(temporary, output)
    return output, digest, sha256_file(output) == digest


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--search-run", required=True, type=Path)
    parser.add_argument("--maximum-candidate-count", type=int, default=64)
    parser.add_argument("--maximum-candidates-per-context", type=int, default=6)
    parser.add_argument("--maximum-candidates-per-root", type=int, default=2)
    parser.add_argument("--esmfold-num-recycles", type=int, default=4)
    parser.add_argument("--esmfold-chunk-size", type=int, default=128)
    parser.add_argument("--esmfold-max-tokens-per-batch", type=int, default=1024)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)
    try:
        search_path, search = load_content_addressed(args.search_run, PRODUCTION_MCTS_SEARCH_RUN_CONTRACT)
        config = TerminalPortfolioConfig(
            maximum_candidate_count=args.maximum_candidate_count,
            maximum_candidates_per_context=args.maximum_candidates_per_context,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
            esmfold_num_recycles=args.esmfold_num_recycles,
            esmfold_chunk_size=args.esmfold_chunk_size,
            esmfold_max_tokens_per_batch=args.esmfold_max_tokens_per_batch,
        )
        document = build_terminal_candidate_portfolio(
            search=search, source_search_sha256=search_path.stem, config=config,
        )
        cache_path = artifact_sha = None; roundtrip = False
        if args.write: cache_path, artifact_sha, roundtrip = _write(args.project_root, document)
        print(json.dumps({
            "status": "PASS", "artifact_sha256": artifact_sha,
            "cache_path": str(cache_path) if cache_path else None,
            "portfolio_fingerprint": document["portfolio_fingerprint"],
            "source_terminal_request_count": document["source_terminal_request_count"],
            "deduplicated_context_sequence_count": document["deduplicated_context_sequence_count"],
            "selected_candidate_count": document["selected_candidate_count"],
            "selected_context_count": document["selected_context_count"],
            "selected_root_count": document["selected_root_count"],
            "unique_monomer_sequence_count": document["unique_monomer_sequence_count"],
            "inherited_terminal_fallback_fraction": document["inherited_terminal_fallback_fraction"],
            "search_budget_diagnostic": document["search_budget_diagnostic"],
            "monomer_evaluation_status": "PENDING_ESMFOLD",
            "complex_evaluation_status": "BLOCKED_BY_MONOMER_GATE",
            "native_terminal_tree_backup_count": 0,
            "policy_supervision_record_count": 0, "rl_replay_record_count": 0,
            "production_mcts_eligible": False, "production_rl_training_eligible": False,
            "roundtrip_verified": roundtrip,
        }, sort_keys=True)); return 0
    except (TerminalCandidatePortfolioError, KeyError, OSError, TypeError, ValueError) as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True)); return 1


if __name__ == "__main__": sys.exit(main())
PY

    cat >"$payload/tests/unit/mcts/test_terminal_candidate_portfolio.py" <<'PY'
from foldbindrl.mcts.terminal_candidate_portfolio import TerminalPortfolioConfig


def test_portfolio_config_fingerprint_is_deterministic():
    first = TerminalPortfolioConfig(maximum_candidate_count=32)
    second = TerminalPortfolioConfig(maximum_candidate_count=32)
    first.validate()
    assert first.fingerprint == second.fingerprint
    assert len(first.fingerprint) == 64
PY

    cat >"$payload/docs/architecture/mcts_terminal_candidate_portfolio.md" <<'MD'
# MCTS terminal candidate portfolio

Stage 10AL does not interpret repeated inherited bootstrap backups as independent
evidence. It deduplicates by context and sequence, caps each root and context, and
round-robins across every context before expensive structure inference.

Bootstrap value is a weak deterministic ordering signal, not affinity. ESMFold
requests are deduplicated by sequence, while complex evaluation remains context/pose
conditioned and blocked by the monomer gate. No terminal backup, policy supervision
or replay record is produced by portfolio selection.
MD

    while IFS= read -r relative; do
        if [ -f "$project/$relative" ] && ! cmp -s "$payload/$relative" "$project/$relative"; then
            printf '[CONFLICT] %s\n' "$relative" >>"$log_file"; conflict_count=$((conflict_count + 1))
        fi
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    if [ "$conflict_count" -ne 0 ]; then
        printf 'STAGE_10AL_STATUS=FAIL\nRC=935\nREASON=EXISTING_FILE_CONFLICT\nCONFLICT_COUNT=%s\nLOG=%s\n' "$conflict_count" "$log_file"
        return 935
    fi
    while IFS= read -r relative; do
        mkdir -p "$(dirname "$project/$relative")" >>"$log_file" 2>&1 || install_rc=1
        [ -f "$project/$relative" ] || cp "$payload/$relative" "$project/$relative" >>"$log_file" 2>&1 || install_rc=1
    done < <(cd "$payload" && find . -type f -printf '%P\n' | sort)
    chmod 750 "$project/scripts/data/build_mcts_terminal_candidate_portfolio.py" >>"$log_file" 2>&1 || install_rc=1
    if [ "$install_rc" -ne 0 ]; then
        printf 'STAGE_10AL_STATUS=FAIL\nRC=936\nREASON=INSTALL_FAILED\nLOG=%s\n' "$log_file"; return 936
    fi
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q "$project/tests" >>"$log_file" 2>&1
    test_rc=$?; rm -rf "$payload" >>"$log_file" 2>&1
    if [ "$test_rc" -ne 0 ]; then
        printf 'STAGE_10AL_STATUS=FAIL\nRC=937\nTEST_RC=%s\nREASON=TERMINAL_PORTFOLIO_OR_REGRESSION_TESTS_FAILED\nLOG=%s\n' "$test_rc" "$log_file"; return 937
    fi
    printf '%s\n' \
        'STAGE_10AL_STATUS=PASS' 'RC=0' "PROJECT=$project" "PYTHON=$python_bin" \
        'CONTEXT_SEQUENCE_DEDUPLICATION_READY=true' 'DIVERSITY_FIRST_ROUND_ROBIN_READY=true' \
        'PER_ROOT_AND_CONTEXT_CAP_READY=true' 'SEQUENCE_DEDUPLICATED_ESMFOLD_REQUESTS_READY=true' \
        'SHALLOW_TREE_BUDGET_DIAGNOSTIC_READY=true' 'REAL_PORTFOLIO_BUILD_PENDING=true' \
        'REAL_ESMFOLD_EXECUTION_PENDING=true' 'REAL_BOLTZ_BLOCKED_BY_MONOMER_GATE=true' \
        'NATIVE_TERMINAL_TREE_BACKUP_COUNT=0' 'RL_REPLAY_RECORD_COUNT=0' \
        'PRODUCTION_MCTS_ELIGIBLE=false' 'PRODUCTION_RL_TRAINING_ELIGIBLE=false' \
        "TEST_RC=$test_rc" "LOG=$log_file"
}

main "$@"
