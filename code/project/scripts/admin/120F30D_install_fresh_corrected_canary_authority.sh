#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F30D
#
# Mission:
#   1) Persist F30B_R2 internal-node inference evidence as an independent
#      content-addressed artifact linked from the immutable Wave Manifest.
#   2) Add a backward-compatible root-only policy transform hook to the
#      resumable wave executor, so the next fresh GPU3 canary can apply the
#      already-authoritative Root Dirichlet policy without duplicating a second
#      MCTS simulation loop.
#   3) Add a fresh corrected canary run-authority builder and materialize one
#      immutable authority for the exact eight F30C fresh roots.
#
# This stage DOES NOT start GPU inference, ESMFold/Boltz2, terminal evaluation,
# native terminal backup, training, promotion, or Wave2 continuation.
#
# Server install path:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F30D_install_fresh_corrected_canary_authority.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"

    local checkpoint_sha="bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a"
    local roots_sha="30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93"
    local truth_sha="271178f06522717b712a53a2f2d04963f4fcbc26e6d43add729c4b14b077bd1f"
    local wave2_sha="b315e05e762ad6971ca60f15a1714a6a537febb91efe16ff8a546e48b7cefc99"
    local old_ledger_sha="423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d"

    local resumable="$project/src/foldbindrl/mcts/resumable_search_wave.py"
    local gpu_runtime="$project/src/foldbindrl/mcts/gpu3_wave_runtime.py"
    local authority_module="$project/src/foldbindrl/mcts/fresh_corrected_canary_authority.py"
    local test_authority="$project/tests/unit/mcts/test_fresh_corrected_canary_authority.py"
    local test_persistence="$project/tests/unit/mcts/test_f30d_internal_node_evidence_persistence.py"
    local test_root_transform="$project/tests/unit/mcts/test_f30d_root_policy_transform.py"

    local report="$log_root/120F30D_fresh_corrected_canary_authority.json"
    local log_file="$log_root/120F30D_fresh_corrected_canary_authority.log"
    local summary="$log_root/120F30D_SUMMARY.txt"
    local build_meta="$log_root/120F30D_authority_build_meta.json"

    local timestamp
    timestamp="$(date -u +%Y%m%dT%H%M%SZ)"
    local backup_root="$project/backups/stage120F30D/$timestamp"

    mkdir -p "$log_root"
    : > "$log_file"
    : > "$summary"
    rm -f "$report" "$build_meta"

    if [ ! -d "$project" ] || [ ! -x "$python_bin" ]; then
        echo 'STAGE_120F30D_STATUS=FAIL'
        echo 'REASON=PROJECT_OR_PYTHON_MISSING'
        return 120
    fi

    cd "$project" || return 120

    local preflight_rc=0
    "$python_bin" - "$project" "$checkpoint_sha" "$roots_sha" "$truth_sha" \
        "$wave2_sha" "$old_ledger_sha" >>"$log_file" 2>&1 <<'PY' || preflight_rc=$?
import hashlib
import json
import sys
from pathlib import Path

project = Path(sys.argv[1]).resolve()
checkpoint_sha, roots_sha, truth_sha, wave2_sha, ledger_sha = sys.argv[2:]

expected = {
    "src/foldbindrl/mcts/resumable_search_wave.py":
        "2c451012a7a7401a4c777c5b4dca6075a5c7d1a731554809c4cc0f9279dbdc2b",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py":
        "7987e3a294bbf0042ba715b5c187117dc8e2d9282a18aad67ba133b341bf65f8",
    "src/foldbindrl/mcts/internal_node_evidence.py":
        "5c7fa18a239d4c03dc7105bb126612c405a3f76dada8fc3c53ad5da67924fd7f",
    "src/foldbindrl/mcts/persistent_on_demand_packing_cache.py":
        "0eea0209fc5c81485abcde645bc19440f793391121b4e490be46880e654dff48",
    "src/foldbindrl/mcts/packing_puct_executor.py":
        "e2fe53e7056aeb40f49fcab0423b0f44b5740111546d99af0ec9d3ca746f0664",
}
for relative, wanted in expected.items():
    path = project / relative
    if not path.is_file():
        raise SystemExit(f"MISSING_SOURCE={relative}")
    got = hashlib.sha256(path.read_bytes()).hexdigest()
    if got != wanted:
        raise SystemExit(f"SOURCE_SHA_DIFFERS={relative} EXPECTED={wanted} GOT={got}")

for relative in (
    "src/foldbindrl/mcts/fresh_corrected_canary_authority.py",
    "tests/unit/mcts/test_fresh_corrected_canary_authority.py",
    "tests/unit/mcts/test_f30d_internal_node_evidence_persistence.py",
    "tests/unit/mcts/test_f30d_root_policy_transform.py",
):
    path = project / relative
    if path.exists():
        raise SystemExit(f"NEW_STAGE_PATH_ALREADY_EXISTS={path}")

def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

for path, digest in (
    (project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.pt", checkpoint_sha),
    (project / "cache/packing_bound_seed_roots" / f"{roots_sha}.json", roots_sha),
    (project / "cache/interleaved_mcts_wave_runs" / f"{wave2_sha}.json", wave2_sha),
    (project / "cache/interleaved_terminal_candidate_ledgers" / f"{ledger_sha}.json", ledger_sha),
):
    if not path.is_file() or sha(path) != digest:
        raise SystemExit(f"FROZEN_AUTHORITY_DIFFERS={path}")

truth_hits = []
for path in (project / "cache").rglob(f"{truth_sha}.json"):
    try:
        doc = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        continue
    if doc.get("contract") == "terminal-truth-value-label-ledger-v1" and sha(path) == truth_sha:
        truth_hits.append(path.resolve())
if not truth_hits:
    raise SystemExit("TERMINAL_TRUTH_AUTHORITY_NOT_FOUND")

pointer = json.loads(
    (project / "releases/model_registry/pdl1_generic_v1/CURRENT.json").read_text(
        encoding="utf-8"
    )
)
if pointer.get("status") != "ACTIVE" or pointer.get("checkpoint_sha256") != checkpoint_sha:
    raise SystemExit("ACTIVE_POINTER_CHECKPOINT_DIFFERS")

wave = json.loads(
    (project / "cache/interleaved_mcts_wave_runs" / f"{wave2_sha}.json").read_text(
        encoding="utf-8"
    )
)
if wave.get("contract") != "content-addressed-interleaved-wave-artifact-v1" \
        or int(wave.get("root_count", -1)) != 10:
    raise SystemExit("WAVE2_CONTRACT_OR_ROOT_COUNT_DIFFERS")

ledger_doc = json.loads(
    (project / "cache/interleaved_terminal_candidate_ledgers" / f"{ledger_sha}.json").read_text(
        encoding="utf-8"
    )
)
if ledger_doc.get("contract") != "interleaved-terminal-candidate-ledger-v1":
    raise SystemExit("OLD_LEDGER_CONTRACT_DIFFERS")

print("PREFLIGHT=PASS")
print("TERMINAL_TRUTH_PATH=" + str(sorted(truth_hits)[0]))
PY

    if [ "$preflight_rc" -ne 0 ]; then
        {
            echo 'STAGE_120F30D_STATUS=FAIL'
            echo 'REASON=PREFLIGHT_AUTHORITY_OR_SOURCE_IDENTITY_DIFFERS'
            echo "PREFLIGHT_RC=$preflight_rc"
            echo 'PRODUCTION_CODE_MODIFIED=false'
            echo 'GPU_USED=false'
            echo 'TRAINING_STARTED=false'
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    fi

    mkdir -p "$backup_root/src/foldbindrl/mcts"
    cp -p "$resumable" "$backup_root/src/foldbindrl/mcts/resumable_search_wave.py"
    cp -p "$gpu_runtime" "$backup_root/src/foldbindrl/mcts/gpu3_wave_runtime.py"

    rollback() {
        local authority_created=""
        if [ -f "$build_meta" ]; then
            authority_created="$("$python_bin" - "$build_meta" <<'PY' 2>/dev/null || true
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    if d.get("created") is True:
        print(d.get("cache_path", ""))
except Exception:
    pass
PY
)"
        fi
        cp -p "$backup_root/src/foldbindrl/mcts/resumable_search_wave.py" "$resumable"
        cp -p "$backup_root/src/foldbindrl/mcts/gpu3_wave_runtime.py" "$gpu_runtime"
        rm -f "$authority_module" "$test_authority" "$test_persistence" "$test_root_transform"
        if [ -n "$authority_created" ] && [ -f "$authority_created" ]; then
            rm -f "$authority_created"
        fi
        echo 'ROLLBACK_COMPLETE=true'
    }

    fail_stage() {
        local reason="$1"
        local rc="${2:-1}"
        rollback
        {
            echo 'STAGE_120F30D_STATUS=FAIL'
            echo "REASON=$reason"
            echo "FAIL_RC=$rc"
            echo 'GPU_USED=false'
            echo 'TRAINING_STARTED=false'
            echo 'TERMINAL_EVALUATION_STARTED=false'
            echo 'OLD_WAVE_RESUME_ALLOWED=false'
            echo "BACKUP_ROOT=$backup_root"
            echo "REPORT=$report"
            echo "LOG=$log_file"
        } | tee "$summary"
        return 120
    }

    local install_rc=0
    "$python_bin" - "$project" >>"$log_file" 2>&1 <<'PY' || install_rc=$?
from pathlib import Path
import hashlib
import sys

project = Path(sys.argv[1]).resolve()
resumable_path = project / "src/foldbindrl/mcts/resumable_search_wave.py"
gpu_path = project / "src/foldbindrl/mcts/gpu3_wave_runtime.py"
authority_path = project / "src/foldbindrl/mcts/fresh_corrected_canary_authority.py"
test_authority = project / "tests/unit/mcts/test_fresh_corrected_canary_authority.py"
test_persistence = project / "tests/unit/mcts/test_f30d_internal_node_evidence_persistence.py"
test_root_transform = project / "tests/unit/mcts/test_f30d_root_policy_transform.py"

def require_sha(path, expected):
    got = hashlib.sha256(path.read_bytes()).hexdigest()
    if got != expected:
        raise RuntimeError(f"pre-edit SHA differs: {path}: {got}")

require_sha(
    resumable_path,
    "2c451012a7a7401a4c777c5b4dca6075a5c7d1a731554809c4cc0f9279dbdc2b",
)
require_sha(
    gpu_path,
    "7987e3a294bbf0042ba715b5c187117dc8e2d9282a18aad67ba133b341bf65f8",
)

def replace_once(text, old, new, label):
    count = text.count(old)
    if count != 1:
        raise RuntimeError(f"{label}: expected one anchor, observed {count}")
    return text.replace(old, new, 1)

text = resumable_path.read_text(encoding="utf-8")
text = replace_once(
    text,
    'TERMINAL_CANDIDATE_LEDGER_CONTRACT = "interleaved-terminal-candidate-ledger-v1"\n'
    'RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT = "resumable-packing-puct-wave-result-v1"\n',
    'TERMINAL_CANDIDATE_LEDGER_CONTRACT = "interleaved-terminal-candidate-ledger-v1"\n'
    'RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT = "resumable-packing-puct-wave-result-v1"\n'
    'INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT = (\n'
    '    "interleaved-internal-node-evidence-collection-v1"\n'
    ')\n',
    "resumable constants",
)
text = replace_once(
    text,
    '    checkpoint_sha256: str, simulations_per_root: int, inference_batch_size: int,\n'
    '    terminal_candidate_budget: int, maximum_candidates_per_root: int,\n'
    ') -> Mapping[str, Any]:\n',
    '    checkpoint_sha256: str, simulations_per_root: int, inference_batch_size: int,\n'
    '    terminal_candidate_budget: int, maximum_candidates_per_root: int,\n'
    '    root_policy_transform: Callable[\n'
    '        [PackingPUCTTree, SearchNode, Any, np.ndarray], np.ndarray\n'
    '    ] | None = None,\n'
    ') -> Mapping[str, Any]:\n',
    "resumable signature",
)
text = replace_once(
    text,
    '                scalar = float(value)\n'
    '                if not math.isfinite(scalar) or not -1.0 <= scalar <= 1.0:\n'
    '                    raise ResumableSearchWaveError("inference value is invalid")\n'
    '                leaf.cached_value = scalar\n'
    '                evidence = tree.expand(\n',
    '                scalar = float(value)\n'
    '                if not math.isfinite(scalar) or not -1.0 <= scalar <= 1.0:\n'
    '                    raise ResumableSearchWaveError("inference value is invalid")\n'
    '                if root_policy_transform is not None and leaf is tree.root:\n'
    '                    transformed = np.asarray(\n'
    '                        root_policy_transform(\n'
    '                            tree, leaf, sample, np.array(array, copy=True)\n'
    '                        ),\n'
    '                        dtype=np.float64,\n'
    '                    )\n'
    '                    if transformed.shape != array.shape \\\n'
    '                            or not np.isfinite(transformed).all() \\\n'
    '                            or (transformed < 0.0).any() \\\n'
    '                            or float(transformed.sum()) <= 0.0:\n'
    '                        raise ResumableSearchWaveError(\n'
    '                            "root policy transform returned an invalid policy"\n'
    '                        )\n'
    '                    array = transformed\n'
    '                leaf.cached_value = scalar\n'
    '                evidence = tree.expand(\n',
    "root-only policy transform",
)
collection_line = (
    '            "contract": "interleaved-internal-node-evidence-collection-v1",'
)
if text.count(collection_line) != 2:
    raise RuntimeError(
        "internal evidence collection contract-line count differs: "
        f"{text.count(collection_line)}"
    )
text = text.replace(
    collection_line,
    '            "contract": INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,',
)
text = replace_once(
    text,
    '__all__ = [\n'
    '    "RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT", "TERMINAL_CANDIDATE_LEDGER_CONTRACT",\n',
    '__all__ = [\n'
    '    "INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT",\n'
    '    "RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT", "TERMINAL_CANDIDATE_LEDGER_CONTRACT",\n',
    "resumable __all__",
)
resumable_path.write_text(text, encoding="utf-8")

text = gpu_path.read_text(encoding="utf-8")
text = replace_once(
    text,
    'from foldbindrl.mcts.resumable_search_wave import (\n'
    '    RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT,\n'
    '    TERMINAL_CANDIDATE_LEDGER_CONTRACT,\n'
    '    TerminalCandidateLedger,\n'
    ')\n',
    'from foldbindrl.mcts.resumable_search_wave import (\n'
    '    INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,\n'
    '    RESUMABLE_SEARCH_WAVE_RESULT_CONTRACT,\n'
    '    TERMINAL_CANDIDATE_LEDGER_CONTRACT,\n'
    '    TerminalCandidateLedger,\n'
    ')\n',
    "gpu runtime imports",
)
text = replace_once(
    text,
    '    ledger_path, ledger_sha = _write_content_addressed(\n'
    '        project / "cache" / "interleaved_terminal_candidate_ledgers",\n'
    '        ledger_document,\n'
    '    )\n'
    '    manifest_core = {\n',
    '    ledger_path, ledger_sha = _write_content_addressed(\n'
    '        project / "cache" / "interleaved_terminal_candidate_ledgers",\n'
    '        ledger_document,\n'
    '    )\n'
    '\n'
    '    evidence_document = wave_result.get("internal_node_evidence")\n'
    '    evidence_path = None\n'
    '    evidence_sha = None\n'
    '    evidence_count = 0\n'
    '    evidence_collection_fingerprint = None\n'
    '    if evidence_document is not None:\n'
    '        if not isinstance(evidence_document, Mapping) \\\n'
    '                or evidence_document.get("contract") \\\n'
    '                    != INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT:\n'
    '            raise GPU3WaveRuntimeError(\n'
    '                "internal-node evidence collection contract differs"\n'
    '            )\n'
    '        evidence_records = evidence_document.get("records")\n'
    '        if not isinstance(evidence_records, list) \\\n'
    '                or int(evidence_document.get("record_count", -1)) \\\n'
    '                    != len(evidence_records):\n'
    '            raise GPU3WaveRuntimeError(\n'
    '                "internal-node evidence record inventory differs"\n'
    '            )\n'
    '        evidence_core = {\n'
    '            "contract": INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,\n'
    '            "records": evidence_records,\n'
    '        }\n'
    '        evidence_collection_fingerprint = str(\n'
    '            evidence_document.get("collection_fingerprint", "")\n'
    '        )\n'
    '        if not _HEX64.fullmatch(evidence_collection_fingerprint) \\\n'
    '                or evidence_collection_fingerprint != _sha(evidence_core):\n'
    '            raise GPU3WaveRuntimeError(\n'
    '                "internal-node evidence collection fingerprint differs"\n'
    '            )\n'
    '        evidence_path, evidence_sha = _write_content_addressed(\n'
    '            project / "cache" / "interleaved_internal_node_evidence",\n'
    '            evidence_document,\n'
    '        )\n'
    '        evidence_count = len(evidence_records)\n'
    '\n'
    '    manifest_core = {\n',
    "gpu runtime evidence persistence",
)
text = replace_once(
    text,
    '        "terminal_candidate_ledger_artifact_sha256": ledger_sha,\n'
    '        "terminal_candidate_ledger_cache_path": str(ledger_path),\n'
    '    }\n'
    '    manifest = {**manifest_core, "manifest_fingerprint": _sha(manifest_core)}\n',
    '        "terminal_candidate_ledger_artifact_sha256": ledger_sha,\n'
    '        "terminal_candidate_ledger_cache_path": str(ledger_path),\n'
    '    }\n'
    '    if evidence_document is not None:\n'
    '        manifest_core.update({\n'
    '            "internal_node_evidence_artifact_sha256": evidence_sha,\n'
    '            "internal_node_evidence_cache_path": str(evidence_path),\n'
    '            "internal_node_evidence_record_count": evidence_count,\n'
    '            "internal_node_evidence_collection_fingerprint":\n'
    '                evidence_collection_fingerprint,\n'
    '        })\n'
    '    manifest = {**manifest_core, "manifest_fingerprint": _sha(manifest_core)}\n',
    "gpu runtime manifest binding",
)
text = replace_once(
    text,
    '        "terminal_candidate_ledger_artifact_sha256": ledger_sha,\n'
    '        "manifest_fingerprint": manifest["manifest_fingerprint"],\n'
    '        "roundtrip_verified": True,\n',
    '        "terminal_candidate_ledger_artifact_sha256": ledger_sha,\n'
    '        "internal_node_evidence_artifact_sha256": evidence_sha,\n'
    '        "internal_node_evidence_record_count": evidence_count,\n'
    '        "internal_node_evidence_collection_fingerprint":\n'
    '            evidence_collection_fingerprint,\n'
    '        "manifest_fingerprint": manifest["manifest_fingerprint"],\n'
    '        "roundtrip_verified": True,\n',
    "gpu runtime return evidence",
)
gpu_path.write_text(text, encoding="utf-8")

authority_path.write_text(r'''# Immutable authority for a fresh corrected F30-generation MCTS canary.

from __future__ import annotations

import hashlib
import math
from dataclasses import asdict, dataclass
from typing import Any, Mapping, Sequence

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.resumable_search_wave import TerminalCandidateLedger


FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT = (
    "fresh-corrected-canary-run-authority-v1"
)
FRESH_CORRECTED_CANARY_TASK_CONTRACT = (
    "fresh-corrected-canary-search-task-v1"
)


class FreshCorrectedCanaryAuthorityError(ValueError):
    pass


def _sha(value: Any) -> str:
    return hashlib.sha256(canonical(value)).hexdigest()


def _hex64(value: Any, label: str) -> str:
    text = str(value)
    if len(text) != 64 or any(ch not in "0123456789abcdef" for ch in text):
        raise FreshCorrectedCanaryAuthorityError(f"{label} is not a SHA256")
    return text


@dataclass(frozen=True, slots=True)
class FreshCorrectedCanaryConfig:
    physical_gpu_id: int = 3
    simulations_per_root: int = 32
    inference_batch_size: int = 8
    c_puct: float = 2.5
    maximum_branching: int = 4
    maximum_on_demand_proposals: int = 8
    terminal_candidate_budget: int = 8
    maximum_candidates_per_root: int = 2
    on_demand_candidate_limit: int = 8
    on_demand_cumulative_probability: float = 0.95
    root_dirichlet_enabled: bool = True
    root_dirichlet_alpha: float = 0.3
    root_dirichlet_epsilon: float = 0.25
    root_dirichlet_seed: int = 20260812

    def validate(self) -> None:
        counts = (
            self.simulations_per_root,
            self.inference_batch_size,
            self.maximum_branching,
            self.maximum_on_demand_proposals,
            self.terminal_candidate_budget,
            self.maximum_candidates_per_root,
            self.on_demand_candidate_limit,
        )
        if any(isinstance(value, bool) or int(value) < 1 for value in counts):
            raise FreshCorrectedCanaryAuthorityError(
                "fresh corrected canary counts must be positive"
            )
        if self.physical_gpu_id != 3:
            raise FreshCorrectedCanaryAuthorityError(
                "fresh corrected canary must remain bound to physical GPU3"
            )
        if self.maximum_branching > 4:
            raise FreshCorrectedCanaryAuthorityError(
                "maximum branching must not exceed four"
            )
        if self.maximum_on_demand_proposals != 8 \
                or self.on_demand_candidate_limit != 8:
            raise FreshCorrectedCanaryAuthorityError(
                "on-demand proposal and BBDep candidate limits must remain eight"
            )
        if not math.isfinite(self.on_demand_cumulative_probability) \
                or abs(self.on_demand_cumulative_probability - 0.95) > 1e-12:
            raise FreshCorrectedCanaryAuthorityError(
                "on-demand cumulative probability must remain 0.95"
            )
        if not math.isfinite(self.c_puct) or self.c_puct <= 0.0:
            raise FreshCorrectedCanaryAuthorityError("c_puct must be positive")
        if self.root_dirichlet_enabled is not True \
                or abs(self.root_dirichlet_alpha - 0.3) > 1e-12 \
                or abs(self.root_dirichlet_epsilon - 0.25) > 1e-12:
            raise FreshCorrectedCanaryAuthorityError(
                "root Dirichlet authority must remain enabled at alpha=0.3 epsilon=0.25"
            )
        if isinstance(self.root_dirichlet_seed, bool) \
                or not isinstance(self.root_dirichlet_seed, int) \
                or self.root_dirichlet_seed < 0:
            raise FreshCorrectedCanaryAuthorityError(
                "root Dirichlet seed must be a non-negative integer"
            )

    @property
    def fingerprint(self) -> str:
        self.validate()
        return _sha({
            "contract": "fresh-corrected-canary-search-config-v1",
            **asdict(self),
        })


def build_fresh_corrected_canary_authority(
    *,
    target_id: str,
    cycle_id: str,
    run_id: str,
    checkpoint_sha256: str,
    packing_roots: Mapping[str, Any],
    packing_roots_sha256: str,
    terminal_truth: Mapping[str, Any],
    terminal_truth_sha256: str,
    fresh_root_ids: Sequence[str],
    excluded_prior_root_ids: Sequence[str],
    forbidden_wave_sha256: str,
    forbidden_ledger_sha256: str,
    config: FreshCorrectedCanaryConfig,
) -> Mapping[str, Any]:
    config.validate()
    target = str(target_id).strip()
    cycle = str(cycle_id).strip()
    run = str(run_id).strip()
    if not target or not cycle or not run:
        raise FreshCorrectedCanaryAuthorityError(
            "target, cycle and run identities must be non-empty"
        )
    if packing_roots.get("contract") != "packing-bound-mcts-seed-root-collection-v1" \
            or terminal_truth.get("contract") \
                != "terminal-truth-value-label-ledger-v1":
        raise FreshCorrectedCanaryAuthorityError("source contract differs")
    if str(packing_roots.get("target_id")) != target \
            or str(terminal_truth.get("target_id")) != target:
        raise FreshCorrectedCanaryAuthorityError("source target differs")

    checkpoint = _hex64(checkpoint_sha256, "checkpoint")
    roots_sha = _hex64(packing_roots_sha256, "packing roots")
    truth_sha = _hex64(terminal_truth_sha256, "terminal truth")
    old_wave_sha = _hex64(forbidden_wave_sha256, "forbidden wave")
    old_ledger_sha = _hex64(forbidden_ledger_sha256, "forbidden ledger")

    selected_ids = tuple(_hex64(value, "fresh root") for value in fresh_root_ids)
    excluded_ids = tuple(
        _hex64(value, "excluded prior root") for value in excluded_prior_root_ids
    )
    if len(selected_ids) != 8 or len(set(selected_ids)) != 8:
        raise FreshCorrectedCanaryAuthorityError(
            "fresh corrected canary requires exactly eight unique roots"
        )
    if set(selected_ids) & set(excluded_ids):
        raise FreshCorrectedCanaryAuthorityError(
            "fresh roots overlap prior Wave2 root authority"
        )

    root_rows = packing_roots.get("roots")
    label_rows = terminal_truth.get("labels")
    if not isinstance(root_rows, Sequence) or isinstance(root_rows, (str, bytes)) \
            or not isinstance(label_rows, Sequence) \
            or isinstance(label_rows, (str, bytes)):
        raise FreshCorrectedCanaryAuthorityError(
            "packing-root or terminal-label inventory is absent"
        )
    root_by_id = {str(value["root_id"]): value for value in root_rows}
    label_by_root = {str(value["root_id"]): value for value in label_rows}
    if len(root_by_id) != len(root_rows) or len(label_by_root) != len(label_rows):
        raise FreshCorrectedCanaryAuthorityError(
            "source root or terminal-label identity is duplicated"
        )

    tasks = []
    for root_id in selected_ids:
        root = root_by_id.get(root_id)
        label = label_by_root.get(root_id)
        if root is None or label is None:
            raise FreshCorrectedCanaryAuthorityError(
                "fresh root or terminal label is absent"
            )
        context_id = str(root.get("context_id", ""))
        sequence = str(root.get("sequence", ""))
        state = root.get("initial_mcts_state")
        if not context_id or not sequence or not isinstance(state, Mapping) \
                or str(state.get("context_id")) != context_id \
                or str(state.get("sequence")) != sequence \
                or str(label.get("context_id")) != context_id \
                or str(label.get("sequence")) != sequence:
            raise FreshCorrectedCanaryAuthorityError(
                "fresh root state/terminal-label binding differs"
            )
        identity = {
            "contract": "fresh-corrected-canary-search-task-identity-v1",
            "target_id": target,
            "cycle_id": cycle,
            "run_id": run,
            "root_id": root_id,
            "context_id": context_id,
            "checkpoint_sha256": checkpoint,
        }
        tasks.append({
            "contract": FRESH_CORRECTED_CANARY_TASK_CONTRACT,
            "task_id": _sha(identity),
            "root_id": root_id,
            "context_id": context_id,
            "scaffold_id": str(root["scaffold_id"]),
            "pose_id": str(root["pose_id"]),
            "initial_state": dict(state),
            "known_root_value_target": float(label["value_target"]),
            "source_terminal_label_id": str(label["label_id"]),
            "initial_tree_state": "FRESH_UNBACKED_ROOT",
            "native_terminal_backup_count": 0,
        })

    empty_ledger = TerminalCandidateLedger.create(run_id=run).to_dict()
    if empty_ledger["issued_candidate_count"] != 0:
        raise FreshCorrectedCanaryAuthorityError(
            "new terminal-candidate ledger is not empty"
        )

    core = {
        "contract": FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT,
        "target_id": target,
        "cycle_id": cycle,
        "run_id": run,
        "checkpoint_sha256": checkpoint,
        "checkpoint_frozen_for_run": True,
        "source_packing_roots_sha256": roots_sha,
        "source_terminal_truth_sha256": truth_sha,
        "forbidden_prior_wave_sha256": old_wave_sha,
        "forbidden_prior_ledger_sha256": old_ledger_sha,
        "excluded_prior_root_ids": sorted(set(excluded_ids)),
        "fresh_root_ids": list(selected_ids),
        "fresh_root_count": len(selected_ids),
        "search_config": asdict(config),
        "search_config_fingerprint": config.fingerprint,
        "terminal_candidate_ledger": empty_ledger,
        "new_terminal_candidate_ledger_required": True,
        "old_wave_snapshot_restore_forbidden": True,
        "old_wave_resume_allowed": False,
        "reward_transfer_from_prior_run": False,
        "native_terminal_backup_count_at_start": 0,
        "tasks": tasks,
        "task_count": len(tasks),
        "training_started": False,
        "terminal_evaluation_started": False,
        "production_mcts_eligible": False,
        "production_rl_training_eligible": False,
    }
    return {**core, "authority_fingerprint": _sha(core)}


__all__ = [
    "FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT",
    "FRESH_CORRECTED_CANARY_TASK_CONTRACT",
    "FreshCorrectedCanaryAuthorityError",
    "FreshCorrectedCanaryConfig",
    "build_fresh_corrected_canary_authority",
]
''', encoding="utf-8")

test_authority.write_text(r'''import hashlib

import pytest

from foldbindrl.mcts.fresh_corrected_canary_authority import (
    FreshCorrectedCanaryAuthorityError,
    FreshCorrectedCanaryConfig,
    build_fresh_corrected_canary_authority,
)


def _id(text):
    return hashlib.sha256(text.encode()).hexdigest()


def _sources():
    roots = []
    labels = []
    for index in range(10):
        root_id = _id(f"root-{index}")
        context_id = _id(f"ctx-{index // 2}")
        sequence = "A" * 8 + chr(ord("C") + index)
        roots.append({
            "root_id": root_id,
            "context_id": context_id,
            "scaffold_id": f"scaf-{index}",
            "pose_id": _id(f"pose-{index}"),
            "sequence": sequence,
            "initial_mcts_state": {
                "context_id": context_id,
                "sequence": sequence,
                "mutation_history": [],
                "remaining_budget": 12,
                "viable_packing_fingerprints": [_id(f"packing-{index}")],
                "rotamer_assignments": [],
            },
        })
        labels.append({
            "root_id": root_id,
            "context_id": context_id,
            "sequence": sequence,
            "value_target": -1.0 + index * 0.01,
            "label_id": _id(f"label-{index}"),
        })
    return (
        {
            "contract": "packing-bound-mcts-seed-root-collection-v1",
            "target_id": "target",
            "roots": roots,
        },
        {
            "contract": "terminal-truth-value-label-ledger-v1",
            "target_id": "target",
            "labels": labels,
        },
        roots,
    )


def _build(config=None, overlap=False):
    packing, truth, roots = _sources()
    selected = [value["root_id"] for value in roots[2:10]]
    excluded = [value["root_id"] for value in roots[:2]]
    if overlap:
        excluded.append(selected[0])
    return build_fresh_corrected_canary_authority(
        target_id="target",
        cycle_id="cycle-new",
        run_id="run-new",
        checkpoint_sha256="c" * 64,
        packing_roots=packing,
        packing_roots_sha256="a" * 64,
        terminal_truth=truth,
        terminal_truth_sha256="b" * 64,
        fresh_root_ids=selected,
        excluded_prior_root_ids=excluded,
        forbidden_wave_sha256="d" * 64,
        forbidden_ledger_sha256="e" * 64,
        config=config or FreshCorrectedCanaryConfig(),
    )


def test_fresh_authority_has_exact_eight_unbacked_roots_and_empty_new_ledger():
    value = _build()
    assert value["fresh_root_count"] == value["task_count"] == 8
    assert value["old_wave_resume_allowed"] is False
    assert value["old_wave_snapshot_restore_forbidden"] is True
    assert value["reward_transfer_from_prior_run"] is False
    assert value["terminal_candidate_ledger"]["issued_candidate_count"] == 0
    assert all(task["native_terminal_backup_count"] == 0 for task in value["tasks"])
    assert value["search_config"]["maximum_branching"] == 4
    assert value["search_config"]["maximum_on_demand_proposals"] == 8
    assert value["search_config"]["on_demand_candidate_limit"] == 8
    assert value["search_config"]["on_demand_cumulative_probability"] == 0.95


def test_prior_wave_root_overlap_is_rejected():
    with pytest.raises(FreshCorrectedCanaryAuthorityError, match="overlap"):
        _build(overlap=True)


def test_branching_above_frozen_cap_is_rejected():
    with pytest.raises(FreshCorrectedCanaryAuthorityError, match="branching"):
        _build(config=FreshCorrectedCanaryConfig(maximum_branching=5))
''', encoding="utf-8")

test_persistence.write_text(r'''import hashlib
import json
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical
from foldbindrl.mcts.gpu3_wave_runtime import write_interleaved_wave_artifacts
from foldbindrl.mcts.packing_puct_executor import PackingPUCTTree
from foldbindrl.mcts.packing_puct_tree_snapshot import snapshot_tree
from foldbindrl.mcts.resumable_search_wave import (
    INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
    TerminalCandidateLedger,
)


def _sha(value):
    return hashlib.sha256(canonical(value)).hexdigest()


def _tree():
    task = {
        "task_id": "task",
        "root_id": "root",
        "context_id": "ctx",
        "scaffold_id": "HHH",
        "pose_id": "pose",
        "known_root_value_target": -1.0,
        "initial_state": {
            "context_id": "ctx",
            "sequence": "AAA",
            "mutation_history": [],
            "remaining_budget": 2,
            "viable_packing_fingerprints": ["a" * 64],
            "rotamer_assignments": [],
        },
    }
    return PackingPUCTTree(
        task=task,
        root_record={},
        verified_context={},
        maximum_branching=2,
        c_puct=1.5,
    )


def _wave_result():
    snapshot = snapshot_tree(
        tree=_tree(),
        target_id="target",
        cycle_id="cycle",
        run_id="run",
        wave_index=0,
        search_workplan_sha256="c" * 64,
        checkpoint_sha256="d" * 64,
    )
    ledger = TerminalCandidateLedger.create(run_id="run").to_dict()
    records = [{
        "contract": "packing-puct-internal-node-inference-evidence-v1",
        "node_id": "e" * 64,
        "evidence_fingerprint": "f" * 64,
    }]
    evidence_core = {
        "contract": INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
        "records": records,
    }
    evidence = {
        **evidence_core,
        "record_count": len(records),
        "collection_fingerprint": _sha(evidence_core),
    }
    core = {
        "contract": "resumable-packing-puct-wave-result-v1",
        "target_id": "target",
        "cycle_id": "cycle",
        "run_id": "run",
        "wave_index": 0,
        "search_workplan_sha256": "c" * 64,
        "checkpoint_sha256": "d" * 64,
        "root_count": 1,
        "simulations_per_root": 1,
        "total_simulation_count": 1,
        "fresh_terminal_request_count": 0,
        "terminal_requests": [],
        "terminal_candidate_ledger": ledger,
        "per_root_results": [],
        "internal_node_evidence": evidence,
        "tree_snapshots": [snapshot],
        "tree_snapshot_fingerprints": [snapshot["snapshot_fingerprint"]],
    }
    return {**core, "wave_result_fingerprint": _sha(core)}


def test_internal_node_evidence_is_hash_bound_and_linked_from_manifest(tmp_path):
    result = write_interleaved_wave_artifacts(tmp_path, _wave_result())
    evidence_sha = result["internal_node_evidence_artifact_sha256"]
    assert evidence_sha is not None
    evidence_path = (
        tmp_path / "cache" / "interleaved_internal_node_evidence"
        / f"{evidence_sha}.json"
    )
    assert evidence_path.is_file()
    assert hashlib.sha256(evidence_path.read_bytes()).hexdigest() == evidence_sha

    manifest = json.loads(Path(result["cache_path"]).read_text())
    assert manifest["internal_node_evidence_artifact_sha256"] == evidence_sha
    assert manifest["internal_node_evidence_record_count"] == 1
    assert manifest["internal_node_evidence_collection_fingerprint"] == \
        result["internal_node_evidence_collection_fingerprint"]
''', encoding="utf-8")

test_root_transform.write_text(r'''from types import SimpleNamespace

import numpy as np

from foldbindrl.mcts.packing_puct_executor import (
    AMINO_ACID_ORDER,
    PackingPUCTTree,
)
from foldbindrl.mcts.resumable_search_wave import (
    TerminalCandidateLedger,
    execute_resumable_search_wave,
)


class Provider:
    provider_id = "test-provider"

    def evaluate(self, request, geometry):
        return SimpleNamespace(
            feasible=True,
            reason="PASS",
            evaluated_candidate_count=1,
            packing_fingerprints=("b" * 64,),
        )


def _sample():
    return SimpleNamespace(
        base=SimpleNamespace(
            encoded=SimpleNamespace(input_fingerprint="1" * 64)
        ),
        packing_feature_fingerprint="2" * 64,
        policy_action_view_fingerprint="3" * 64,
        packing_features_current=False,
    )


def test_root_policy_transform_is_applied_before_tree_expansion():
    task = {
        "task_id": "task",
        "root_id": "root",
        "context_id": "ctx",
        "scaffold_id": "HHH",
        "pose_id": "pose",
        "known_root_value_target": -0.5,
        "initial_state": {
            "context_id": "ctx",
            "sequence": "AAA",
            "mutation_history": [],
            "remaining_budget": 2,
            "viable_packing_fingerprints": ["a" * 64],
            "rotamer_assignments": [],
        },
    }
    tree = PackingPUCTTree(
        task=task,
        root_record={},
        verified_context={},
        maximum_branching=1,
        c_puct=1.5,
        packing_provider=Provider(),
        static_geometry=SimpleNamespace(),
        maximum_on_demand_proposals=2,
    )

    def encode_leaf(tree, leaf):
        return _sample()

    def infer_batch(samples):
        policy = np.zeros((3, 20), dtype=np.float64)
        policy[1, AMINO_ACID_ORDER.index("E")] = 1.0
        return [(policy, 0.25) for _ in samples]

    calls = []

    def root_transform(tree, leaf, sample, policy):
        calls.append(leaf.node_id)
        result = np.zeros_like(policy)
        result[1, AMINO_ACID_ORDER.index("K")] = 1.0
        return result

    result = execute_resumable_search_wave(
        trees=(tree,),
        encode_leaf=encode_leaf,
        infer_batch=infer_batch,
        ledger=TerminalCandidateLedger.create(run_id="run"),
        target_id="target",
        cycle_id="cycle",
        run_id="run",
        wave_index=0,
        search_workplan_sha256="c" * 64,
        checkpoint_sha256="d" * 64,
        simulations_per_root=1,
        inference_batch_size=1,
        terminal_candidate_budget=2,
        maximum_candidates_per_root=1,
        root_policy_transform=root_transform,
    )
    assert calls == [tree.root.node_id]
    assert "1:K" in tree.root.children
    assert "1:E" not in tree.root.children
    assert result["internal_node_evidence"]["record_count"] == 1
''', encoding="utf-8")

print("INSTALL_PATCH=PASS")
PY

    if [ "$install_rc" -ne 0 ]; then
        fail_stage "SOURCE_INSTALL_OR_PATCH_FAILED" "$install_rc"
        return $?
    fi

    local syntax_rc=0 import_rc=0 test_rc=0 build_rc=0 audit_rc=0
    "$python_bin" -m py_compile \
        "$resumable" "$gpu_runtime" "$authority_module" \
        "$test_authority" "$test_persistence" "$test_root_transform" \
        >>"$log_file" 2>&1 || syntax_rc=$?

    if [ "$syntax_rc" -eq 0 ]; then
        PYTHONPATH="$project/src" "$python_bin" - <<'PY' >>"$log_file" 2>&1 || import_rc=$?
from foldbindrl.mcts.fresh_corrected_canary_authority import (
    FreshCorrectedCanaryConfig,
    build_fresh_corrected_canary_authority,
)
from foldbindrl.mcts.gpu3_wave_runtime import write_interleaved_wave_artifacts
from foldbindrl.mcts.resumable_search_wave import (
    INTERNAL_NODE_EVIDENCE_COLLECTION_CONTRACT,
    execute_resumable_search_wave,
)
print("IMPORT_CONTRACT=PASS")
PY
    fi

    if [ "$syntax_rc" -ne 0 ] || [ "$import_rc" -ne 0 ]; then
        fail_stage "SYNTAX_OR_IMPORT_FAILED" "$((syntax_rc + import_rc))"
        return $?
    fi

    PYTHONPATH="$project/src" "$python_bin" -m pytest -q \
        "$test_authority" \
        "$test_persistence" \
        "$test_root_transform" \
        "$project/tests/unit/mcts/test_gpu3_wave_runtime.py" \
        "$project/tests/unit/mcts/test_resumable_search_wave.py" \
        "$project/tests/unit/mcts/test_internal_node_evidence.py" \
        "$project/tests/unit/mcts/test_persistent_on_demand_packing_cache.py" \
        "$project/tests/unit/mcts/test_on_demand_puct_wiring.py" \
        "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py" \
        -p no:cacheprovider >>"$log_file" 2>&1 || test_rc=$?

    if [ "$test_rc" -ne 0 ]; then
        fail_stage "UNIT_OR_LEGACY_COMPATIBILITY_TEST_FAILED" "$test_rc"
        return $?
    fi

    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$checkpoint_sha" "$roots_sha" "$truth_sha" \
        "$wave2_sha" "$old_ledger_sha" "$build_meta" \
        >>"$log_file" 2>&1 <<'PY' || build_rc=$?
import hashlib
import json
import os
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.fresh_corrected_canary_authority import (
    FreshCorrectedCanaryConfig,
    build_fresh_corrected_canary_authority,
)

project = Path(sys.argv[1]).resolve()
checkpoint_sha, roots_sha, truth_sha, wave2_sha, ledger_sha = sys.argv[2:7]
meta_path = Path(sys.argv[7])

fresh_root_ids = [
    "1c746f3699b7c395e041ca0fbf76705940ffa7e239095c3f715cfb24cff3667b",
    "205e78cc040fa01a4be52c24b07c338f728110173e8f1b5d52d06478bf815db5",
    "23087c1e1e448a38168c9ce01f4cef7912ed094b271fcfb3e9abb004cf40ff88",
    "613a736bad14add5ea7b7acb99a5abace6469c6cb29c39ee60c75a37fb61dab7",
    "7db9cd8229cc6ffdf12c174606dc436bfc8fcaf2910f0601b491fee03b678bef",
    "ebf649c97a4389f6d9641666e7c2cbb9b209e546e2ba0ce2c0fd6e6cd11d1d0d",
    "ec51e5aa01e83976eefe2969b279093479213fc0c950000bab7ab17a19b44f94",
    "f46bea2cc2df17deaacf5046424fa91da404bf26ae6120f193a90a2c4176f56e",
]

roots_path = project / "cache/packing_bound_seed_roots" / f"{roots_sha}.json"
wave_path = project / "cache/interleaved_mcts_wave_runs" / f"{wave2_sha}.json"
ledger_path = (
    project / "cache/interleaved_terminal_candidate_ledgers" / f"{ledger_sha}.json"
)

truth_paths = []
for path in (project / "cache").rglob(f"{truth_sha}.json"):
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        continue
    if value.get("contract") == "terminal-truth-value-label-ledger-v1" \
            and sha256_file(path) == truth_sha:
        truth_paths.append(path.resolve())
if not truth_paths:
    raise RuntimeError("terminal truth authority is absent")
truth_path = sorted(truth_paths)[0]

roots = json.loads(roots_path.read_text(encoding="utf-8"))
truth = json.loads(truth_path.read_text(encoding="utf-8"))
wave = json.loads(wave_path.read_text(encoding="utf-8"))
ledger = json.loads(ledger_path.read_text(encoding="utf-8"))

snapshot_rows = wave.get("tree_snapshot_artifacts")
if not isinstance(snapshot_rows, list) or len(snapshot_rows) != 10:
    raise RuntimeError("Wave2 snapshot root inventory differs")
prior_root_ids = sorted({str(value["root_id"]) for value in snapshot_rows})
if set(fresh_root_ids) & set(prior_root_ids):
    raise RuntimeError("F30C fresh roots overlap Wave2 root inventory")
if ledger.get("contract") != "interleaved-terminal-candidate-ledger-v1":
    raise RuntimeError("old ledger contract differs")

run_seed = hashlib.sha256(canonical({
    "contract": "stage120f30d-fresh-run-seed-v1",
    "checkpoint_sha256": checkpoint_sha,
    "fresh_root_ids": fresh_root_ids,
    "forbidden_wave_sha256": wave2_sha,
    "forbidden_ledger_sha256": ledger_sha,
})).hexdigest()
cycle_id = "stage120f30d_fresh_corrected_canary_" + run_seed[:16]
run_id = "stage120f30d_fresh_corrected_run_" + run_seed[:16]

document = build_fresh_corrected_canary_authority(
    target_id="pdl1_generic_v1",
    cycle_id=cycle_id,
    run_id=run_id,
    checkpoint_sha256=checkpoint_sha,
    packing_roots=roots,
    packing_roots_sha256=roots_sha,
    terminal_truth=truth,
    terminal_truth_sha256=truth_sha,
    fresh_root_ids=fresh_root_ids,
    excluded_prior_root_ids=prior_root_ids,
    forbidden_wave_sha256=wave2_sha,
    forbidden_ledger_sha256=ledger_sha,
    config=FreshCorrectedCanaryConfig(),
)

payload = canonical(document)
digest = hashlib.sha256(payload).hexdigest()
root = project / "cache/fresh_corrected_canary_authorities"
root.mkdir(parents=True, exist_ok=True)
output = root / f"{digest}.json"
created = False
if output.exists():
    if output.read_bytes() != payload:
        raise RuntimeError("fresh authority content-addressed collision")
else:
    temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
    temporary.write_bytes(payload)
    os.replace(temporary, output)
    created = True
if sha256_file(output) != digest:
    raise RuntimeError("fresh authority written hash differs")

meta = {
    "status": "PASS",
    "artifact_sha256": digest,
    "cache_path": str(output),
    "created": created,
    "cycle_id": cycle_id,
    "run_id": run_id,
    "fresh_root_count": document["fresh_root_count"],
    "fresh_root_ids": document["fresh_root_ids"],
    "task_count": document["task_count"],
    "old_wave_resume_allowed": document["old_wave_resume_allowed"],
    "new_terminal_candidate_ledger_required":
        document["new_terminal_candidate_ledger_required"],
    "new_terminal_candidate_ledger_issued_count":
        document["terminal_candidate_ledger"]["issued_candidate_count"],
    "search_config": document["search_config"],
    "authority_fingerprint": document["authority_fingerprint"],
}
meta_path.write_text(
    json.dumps(meta, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)
print(json.dumps(meta, sort_keys=True, separators=(",", ":")))
PY

    if [ "$build_rc" -ne 0 ]; then
        fail_stage "REAL_FRESH_AUTHORITY_BUILD_FAILED" "$build_rc"
        return $?
    fi

    PYTHONPATH="$project/src" "$python_bin" - \
        "$project" "$checkpoint_sha" "$roots_sha" "$truth_sha" \
        "$wave2_sha" "$old_ledger_sha" "$build_meta" "$report" \
        >>"$log_file" 2>&1 <<'PY' || audit_rc=$?
import hashlib
import json
import sys
from pathlib import Path

from foldbindrl.context.generalized_multi_scaffold import canonical, sha256_file
from foldbindrl.mcts.fresh_corrected_canary_authority import (
    FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT,
)

project = Path(sys.argv[1]).resolve()
checkpoint_sha, roots_sha, truth_sha, wave2_sha, ledger_sha = sys.argv[2:7]
meta_path = Path(sys.argv[7])
report_path = Path(sys.argv[8])

meta = json.loads(meta_path.read_text(encoding="utf-8"))
authority_path = Path(meta["cache_path"]).resolve()
authority = json.loads(authority_path.read_text(encoding="utf-8"))

if authority.get("contract") != FRESH_CORRECTED_CANARY_AUTHORITY_CONTRACT:
    raise RuntimeError("fresh authority contract differs")
core = {k: v for k, v in authority.items() if k != "authority_fingerprint"}
if authority.get("authority_fingerprint") != hashlib.sha256(canonical(core)).hexdigest():
    raise RuntimeError("fresh authority fingerprint differs")
if sha256_file(authority_path) != meta["artifact_sha256"]:
    raise RuntimeError("fresh authority file hash differs")

cfg = authority["search_config"]
required_cfg = {
    "physical_gpu_id": 3,
    "maximum_branching": 4,
    "maximum_on_demand_proposals": 8,
    "on_demand_candidate_limit": 8,
    "on_demand_cumulative_probability": 0.95,
    "root_dirichlet_enabled": True,
    "root_dirichlet_alpha": 0.3,
    "root_dirichlet_epsilon": 0.25,
    "root_dirichlet_seed": 20260812,
}
for key, expected in required_cfg.items():
    if cfg.get(key) != expected:
        raise RuntimeError(f"fresh authority search config differs: {key}")

if authority.get("checkpoint_sha256") != checkpoint_sha \
        or authority.get("old_wave_resume_allowed") is not False \
        or authority.get("old_wave_snapshot_restore_forbidden") is not True \
        or authority.get("reward_transfer_from_prior_run") is not False \
        or authority.get("fresh_root_count") != 8 \
        or authority.get("task_count") != 8 \
        or authority["terminal_candidate_ledger"]["issued_candidate_count"] != 0:
    raise RuntimeError("fresh authority safety policy differs")

for label, path, expected in (
    ("checkpoint",
     project / "checkpoints/mcts_policy_value" / f"{checkpoint_sha}.pt",
     checkpoint_sha),
    ("packing_roots",
     project / "cache/packing_bound_seed_roots" / f"{roots_sha}.json",
     roots_sha),
    ("wave2",
     project / "cache/interleaved_mcts_wave_runs" / f"{wave2_sha}.json",
     wave2_sha),
    ("old_ledger",
     project / "cache/interleaved_terminal_candidate_ledgers" / f"{ledger_sha}.json",
     ledger_sha),
):
    if not path.is_file() or sha256_file(path) != expected:
        raise RuntimeError(f"frozen authority changed: {label}")

source_shas = {}
for relative in (
    "src/foldbindrl/mcts/resumable_search_wave.py",
    "src/foldbindrl/mcts/gpu3_wave_runtime.py",
    "src/foldbindrl/mcts/fresh_corrected_canary_authority.py",
    "src/foldbindrl/mcts/internal_node_evidence.py",
    "src/foldbindrl/mcts/persistent_on_demand_packing_cache.py",
    "src/foldbindrl/mcts/packing_puct_executor.py",
):
    path = project / relative
    source_shas[relative] = hashlib.sha256(path.read_bytes()).hexdigest()

report = {
    "stage": "120F30D",
    "status": "PASS",
    "classification":
        "FRESH_CORRECTED_CANARY_AUTHORITY_AND_DURABLE_INTERNAL_NODE_EVIDENCE_READY",
    "authority_artifact_sha256": meta["artifact_sha256"],
    "authority_cache_path": meta["cache_path"],
    "cycle_id": meta["cycle_id"],
    "run_id": meta["run_id"],
    "fresh_root_count": 8,
    "fresh_root_ids": authority["fresh_root_ids"],
    "new_terminal_candidate_ledger_issued_count": 0,
    "internal_node_evidence_content_addressed_persistence_ready": True,
    "wave_manifest_internal_node_evidence_binding_ready": True,
    "root_only_policy_transform_hook_ready": True,
    "root_dirichlet_authority_bound_for_next_stage": True,
    "tree_snapshot_contract_modified": False,
    "on_demand_request_decision_contract_modified": False,
    "old_wave_resume_allowed": False,
    "fresh_corrected_search_required": True,
    "checkpoint_frozen": True,
    "training_started": False,
    "gpu_used": False,
    "terminal_evaluation_started": False,
    "source_sha256": source_shas,
    "frozen_artifacts": {
        "checkpoint_sha256": checkpoint_sha,
        "packing_roots_sha256": roots_sha,
        "terminal_truth_sha256": truth_sha,
        "wave2_sha256": wave2_sha,
        "old_ledger_sha256": ledger_sha,
    },
    "next": "120F30E_RUN_FRESH_CORRECTED_GPU3_CANARY",
}
report_path.write_text(
    json.dumps(report, ensure_ascii=False, sort_keys=True, indent=2) + "\n",
    encoding="utf-8",
)
print(json.dumps(report, sort_keys=True, separators=(",", ":")))
PY

    if [ "$audit_rc" -ne 0 ]; then
        fail_stage "REAL_STATE_POSTINSTALL_AUDIT_FAILED" "$audit_rc"
        return $?
    fi

    local authority_sha authority_path_out
    authority_sha="$("$python_bin" - "$build_meta" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(d["artifact_sha256"])
PY
)"
    authority_path_out="$("$python_bin" - "$build_meta" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print(d["cache_path"])
PY
)"

    local resumable_sha gpu_sha authority_module_sha
    resumable_sha="$(sha256sum "$resumable" | awk '{print $1}')"
    gpu_sha="$(sha256sum "$gpu_runtime" | awk '{print $1}')"
    authority_module_sha="$(sha256sum "$authority_module" | awk '{print $1}')"

    {
        echo 'STAGE_120F30D_STATUS=PASS'
        echo 'CLASSIFICATION=FRESH_CORRECTED_CANARY_AUTHORITY_AND_DURABLE_INTERNAL_NODE_EVIDENCE_READY'
        echo 'INTERNAL_NODE_EVIDENCE_CONTENT_ADDRESSED_PERSISTENCE_READY=true'
        echo 'WAVE_MANIFEST_INTERNAL_NODE_EVIDENCE_BINDING_READY=true'
        echo 'ROOT_ONLY_POLICY_TRANSFORM_HOOK_READY=true'
        echo 'ROOT_DIRICHLET_AUTHORITY_BOUND_FOR_NEXT_STAGE=true'
        echo 'FRESH_ROOT_COUNT=8'
        echo 'NEW_TERMINAL_CANDIDATE_LEDGER_ISSUED_COUNT=0'
        echo 'TREE_SNAPSHOT_CONTRACT_MODIFIED=false'
        echo 'ON_DEMAND_REQUEST_DECISION_CONTRACT_MODIFIED=false'
        echo 'OLD_WAVE_RESUME_ALLOWED=false'
        echo 'FRESH_CORRECTED_SEARCH_REQUIRED=true'
        echo 'CHECKPOINT_FROZEN=true'
        echo 'TRAINING_STARTED=false'
        echo 'GPU_USED=false'
        echo 'TERMINAL_EVALUATION_STARTED=false'
        echo "RESUMABLE_WAVE_SHA256=$resumable_sha"
        echo "GPU3_WAVE_RUNTIME_SHA256=$gpu_sha"
        echo "FRESH_AUTHORITY_MODULE_SHA256=$authority_module_sha"
        echo "FRESH_AUTHORITY_ARTIFACT_SHA256=$authority_sha"
        echo "FRESH_AUTHORITY_PATH=$authority_path_out"
        echo "BACKUP_ROOT=$backup_root"
        echo "REPORT=$report"
        echo "LOG=$log_file"
        echo 'NEXT=120F30E_RUN_FRESH_CORRECTED_GPU3_CANARY'
    } | tee "$summary"

    return 0
}

main "$@"
