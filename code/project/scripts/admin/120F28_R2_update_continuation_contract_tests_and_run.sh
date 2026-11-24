#!/usr/bin/env bash
set -uo pipefail

# FoldBindRL_next Stage 120F28_R2
# Update the continuation contract unit test to the generalized 10-root semantics,
# reinstall the already real-state-validated continuation module/runner, then run
# one bounded same-tree GPU3 wave from the F27 post-backup snapshots.
#
# Server install:
# /public/ldx/x_proj/FoldBindRL_next/scripts/admin/120F28_R2_update_continuation_contract_tests_and_run.sh

main() {
    local project="${PROJECT:-/public/ldx/x_proj/FoldBindRL_next}"
    local python_bin="${PYTHON:-/public/ldx/program/miniconda3/envs/foldbindrl_main_v2/bin/python}"
    local log_root="${LOG_ROOT:-/tmp/a_x}"
    local gpu_id=3
    local target_id=pdl1_generic_v1

    local f27_commit_sha=adef2a0938c4eaec765174def034953611b326b65ca0f64d7ac84023568af03c
    local source_wave_sha=f8ce3c7e23ddcd28b6d4a021929f829464238174fd4329a259c47fa63b15e7ef
    local expanded_workplan_sha=6a0679f3eadd3959903006a8698bdfd1a27c3ec59354326fb20cf44b6f897d1a
    local historical_workplan_sha=a31ba5ce45bd32c5e0f66bf40e103cb2db3981d08376148a53be3e519d326c3f
    local historical_commit_sha=f693aa29c0b8e23796b9b3721472ed4b2d6e9635f55d1cf9aa6aebb53df39e79
    local source_ledger_sha=423595d77fbdf36155a0712c793e77b335dc2cd66fc06e8e3ac7a5074ee41a8d
    local checkpoint_sha=bcb824f2c8fd94b9b21eb8f8e1640ef61c6b6afabe2ec0f589403cfc70f5d79a

    local roots_sha=30a4cda8ab6efd576d0eb55f366b27b67b8d426afd48daba5a7fd2f0719ddb93
    local contexts_sha=3ed3bd1cfb46fb4042d82ac55911795ddc3b8be47710f91932d38b52f48b5218
    local verified_sha=8a601833b20bf6ce5d2d08d15f93a25f398a8917a2d559b3f21ea5e7b8a04fe8
    local packing_features_sha=5a44fab71aaa9a82c162437f294ed76bfd6578d103d26fde981ae4ff6d7f46e9
    local field_sha=de992963c0ed2f23c5104ec342c369b53fa012a87fc23257df85072d7908687d
    local rotamer_sha=090c5a55aba6d5a1b1434dbacc16a6fa440d588e3d744db622eda175ebabc5c9
    local geometry_sha=2d3ecb6d0532416fae7298a5105e368fbeb6c0e552cf29496c5b88f117e00ec9

    local baseline_module_sha=fcd26c0f4074038b3154b0c39a3bfd5a92001ad341c428815bcd7e71fceff98c
    local baseline_runner_sha=045ee92ca3255b25c69560e517defa9e4c1da2911b7dc18d4e354ac7ccae3e88
    local repaired_module_sha=ebff8b648998545e65cfe9880775d37e8126e3b516a4af79bd65be38bd842b84
    local repaired_runner_sha=6c5f2304f07578856846c1c8f7e19baa1484b143d0bd5f9969ba20925b85cbf2
    local repaired_test_sha=370a5b259edc53a109484dfe8de01eea8b4a169334cfdeea694ec1d3b0e64e95

    local f27_commit="$project/cache/interleaved_native_terminal_backup_commits/$f27_commit_sha.json"
    local source_wave="$project/cache/interleaved_mcts_wave_runs/$source_wave_sha.json"
    local workplan="$project/cache/interleaved_mcts_expanded_root_workplans/$expanded_workplan_sha.json"
    local historical_workplan="$project/cache/interleaved_mcts_canary_workplans/$historical_workplan_sha.json"
    local historical_commit="$project/cache/interleaved_native_terminal_backup_commits/$historical_commit_sha.json"
    local roots="$project/cache/packing_bound_seed_roots/$roots_sha.json"
    local contexts="$project/cache/generalized_scaffold_pose_contexts/$contexts_sha.json"
    local verified="$project/cache/rotamer_verified_contexts/$verified_sha.json"
    local packing_features="$project/cache/packing_policy_features/$packing_features_sha.json"
    local field="$project/cache/interaction_fields/$field_sha.json"
    local rotamer="$project/cache/rotamer_index_manifests/$rotamer_sha.json"
    local geometry="$project/cache/sidechain_geometry_source_audits/$geometry_sha.json"
    local scaffold_root="$project/resources/scaffold_library/raw/cao_2021/scaffolds"
    local receptor="$project/resources/targets/$target_id/normalized/clean_${target_id}.pdb"
    local checkpoint="$project/checkpoints/mcts_policy_value/$checkpoint_sha.pt"
    local pointer="$project/releases/model_registry/$target_id/CURRENT.json"

    local module="$project/src/foldbindrl/mcts/interleaved_wave_continuation.py"
    local runner="$project/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
    local test_file="$project/tests/unit/mcts/test_interleaved_wave_continuation.py"

    local log="$log_root/120F28_R2.log"
    local result="$log_root/120F28_R2_result.json"
    local stderr_file="$log_root/120F28_R2.stderr"
    local report="$log_root/120F28_R2_report.json"
    local summary="$log_root/120F28_R2_SUMMARY.txt"
    mkdir -p "$log_root"
    : >"$log"; : >"$stderr_file"; : >"$summary"

    local preflight_rc=0
    for p in "$python_bin" "$f27_commit" "$source_wave" "$workplan"         "$historical_workplan" "$historical_commit" "$roots" "$contexts"         "$verified" "$packing_features" "$field" "$rotamer" "$geometry"         "$scaffold_root" "$receptor" "$checkpoint" "$pointer"         "$module" "$runner" "$test_file"
    do
        if [ ! -e "$p" ]; then
            echo "MISSING=$p" >>"$log"
            preflight_rc=1
        fi
    done

    # Current production sources must still be the byte-identical restored R1 baseline.
    local observed_module_sha observed_runner_sha
    observed_module_sha="$(sha256sum "$module" | awk '{print $1}')"
    observed_runner_sha="$(sha256sum "$runner" | awk '{print $1}')"
    if [ "$observed_module_sha" != "$baseline_module_sha" ]             || [ "$observed_runner_sha" != "$baseline_runner_sha" ]; then
        echo "SOURCE_BASELINE_DIFFERS=true" >>"$log"
        echo "MODULE_SHA=$observed_module_sha" >>"$log"
        echo "RUNNER_SHA=$observed_runner_sha" >>"$log"
        preflight_rc=1
    fi

    # Exact current authority checks.
    local p expected observed
    while IFS='|' read -r p expected; do
        [ -z "$p" ] && continue
        observed="$(sha256sum "$p" 2>>"$log" | awk '{print $1}')"
        if [ "$observed" != "$expected" ]; then
            echo "AUTHORITY_SHA_DIFFERS=$p EXPECTED=$expected OBSERVED=$observed" >>"$log"
            preflight_rc=1
        fi
    done <<EOF
$f27_commit|$f27_commit_sha
$source_wave|$source_wave_sha
$workplan|$expanded_workplan_sha
$historical_workplan|$historical_workplan_sha
$historical_commit|$historical_commit_sha
$roots|$roots_sha
$verified|$verified_sha
$packing_features|$packing_features_sha
$rotamer|$rotamer_sha
$geometry|$geometry_sha
$checkpoint|$checkpoint_sha
EOF

    # Field SHA is semantic in this project; existence is the correct preflight.
    [ -f "$field" ] || preflight_rc=1

    # Confirm F27 state and absence of any wave-2 continuation.
    local state_rc=0
    "$python_bin" - "$project" "$f27_commit" "$source_wave"         "$source_ledger_sha" "$checkpoint_sha" >>"$log" 2>&1 <<'PY' || state_rc=$?
import json,sys
from pathlib import Path
project=Path(sys.argv[1])
commit_p=Path(sys.argv[2]); wave_p=Path(sys.argv[3])
ledger_sha=sys.argv[4]; checkpoint=sys.argv[5]
commit=json.loads(commit_p.read_text(encoding="utf-8"))
wave=json.loads(wave_p.read_text(encoding="utf-8"))
if commit.get("source_wave_manifest_sha256")!=wave_p.stem:
    raise SystemExit("F28_R2_COMMIT_WAVE_LINEAGE_DIFFERS")
if commit.get("checkpoint_sha256")!=checkpoint or wave.get("checkpoint_sha256")!=checkpoint:
    raise SystemExit("F28_R2_CHECKPOINT_LINEAGE_DIFFERS")
if wave.get("terminal_candidate_ledger_artifact_sha256")!=ledger_sha:
    raise SystemExit("F28_R2_SOURCE_LEDGER_DIFFERS")
rows=commit.get("output_tree_snapshots",[])
if len(rows)!=10:
    raise SystemExit("F28_R2_TREE_COUNT_DIFFERS")
if sum(int(x["native_terminal_backup_count"]) for x in rows)!=7:
    raise SystemExit("F28_R2_NATIVE_COUNT_DIFFERS")
if sum(len(x.get("applied_terminal_event_ids",[])) for x in rows)!=7:
    raise SystemExit("F28_R2_EVENT_COUNT_DIFFERS")
hits=[]
root=project/"cache/interleaved_mcts_continuations"
if root.is_dir():
    for p in root.glob("*.json"):
        try:d=json.loads(p.read_text(encoding="utf-8"))
        except Exception:continue
        if d.get("source_native_backup_commit_sha256")==commit_p.stem                 and d.get("source_wave_manifest_sha256")==wave_p.stem                 and int(d.get("wave_index",-1))==2:
            hits.append(str(p))
if hits:
    print("EXISTING_F28_WAVE2=",hits)
    raise SystemExit("F28_R2_EXISTING_WAVE2_REQUIRES_AUDIT")
print("F28_R2_STATE_PREFLIGHT=PASS")
PY
    [ "$state_rc" -eq 0 ] || preflight_rc=1

    # GPU3 capacity-aware coexistence. Record foreign PIDs; never terminate them.
    local gpu_uuid="" foreign_pids="" memory_line=""
    local memory_total_mib=0 memory_used_mib=0 memory_free_mib=0
    local minimum_free_memory_mib="${FOLDBINDRL_MINIMUM_FREE_GPU_MEMORY_MIB:-8192}"
    if ! command -v nvidia-smi >/dev/null 2>&1; then
        preflight_rc=1
        echo "NVIDIA_SMI_MISSING=true" >>"$log"
    else
        gpu_uuid="$(nvidia-smi -i "$gpu_id" --query-gpu=uuid --format=csv,noheader             2>>"$log" | head -n1 | tr -d '[:space:]')"
        foreign_pids="$(nvidia-smi --query-compute-apps=gpu_uuid,pid             --format=csv,noheader,nounits 2>>"$log" | awk -F',' -v uuid="$gpu_uuid" '
              {gsub(/[[:space:]]/,"",$1);gsub(/[[:space:]]/,"",$2)}
              $1==uuid && $2~/^[0-9]+$/ {print $2}
            ' | sort -u | paste -sd, -)"
        memory_line="$(nvidia-smi -i "$gpu_id"             --query-gpu=memory.total,memory.used,memory.free             --format=csv,noheader,nounits 2>>"$log" | head -n1)"
        IFS=',' read -r memory_total_mib memory_used_mib memory_free_mib <<<"$memory_line"
        memory_total_mib="${memory_total_mib//[[:space:]]/}"
        memory_used_mib="${memory_used_mib//[[:space:]]/}"
        memory_free_mib="${memory_free_mib//[[:space:]]/}"
        {
          echo "GPU_UUID=$gpu_uuid"
          echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
          echo "GPU3_MEMORY_TOTAL_MIB=$memory_total_mib"
          echo "GPU3_MEMORY_USED_BEFORE_MIB=$memory_used_mib"
          echo "GPU3_MEMORY_FREE_BEFORE_MIB=$memory_free_mib"
        } >>"$log"
        if [ -z "$gpu_uuid" ] || ! [[ "$memory_free_mib" =~ ^[0-9]+$ ]]                 || [ "$memory_free_mib" -lt "$minimum_free_memory_mib" ]; then
            preflight_rc=1
            echo "GPU3_CAPACITY_PREFLIGHT=FAIL" >>"$log"
        else
            echo "GPU3_CAPACITY_PREFLIGHT=PASS" >>"$log"
        fi
    fi

    if [ "$preflight_rc" -ne 0 ]; then
        {
          echo "STAGE_120F28_R2_STATUS=FAIL"
          echo "REASON=PREFLIGHT_OR_GPU3_CAPACITY_FAILED"
          echo "SOURCE_CODE_MODIFIED=false"
          echo "GPU_RUN_STARTED=false"
          echo "NO_FOREIGN_PROCESS_TERMINATED=true"
          echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local pointer_before checkpoint_before f27_before wave_before workplan_before
    pointer_before="$(sha256sum "$pointer"|awk '{print $1}')"
    checkpoint_before="$(sha256sum "$checkpoint"|awk '{print $1}')"
    f27_before="$(sha256sum "$f27_commit"|awk '{print $1}')"
    wave_before="$(sha256sum "$source_wave"|awk '{print $1}')"
    workplan_before="$(sha256sum "$workplan"|awk '{print $1}')"

    # Backup all three files before changing the generalized contract/test surface.
    local stamp backup_root backup_module backup_runner backup_test
    stamp="$(date -u +%Y%m%dT%H%M%SZ)"
    backup_root="$project/backups/stage120F28_R2/$stamp"
    backup_module="$backup_root/src/foldbindrl/mcts/interleaved_wave_continuation.py"
    backup_runner="$backup_root/scripts/diagnostics/run_gpu3_interleaved_continuation_wave.py"
    backup_test="$backup_root/tests/unit/mcts/test_interleaved_wave_continuation.py"
    mkdir -p "$(dirname "$backup_module")" "$(dirname "$backup_runner")" "$(dirname "$backup_test")"
    cp -a "$module" "$backup_module"
    cp -a "$runner" "$backup_runner"
    cp -a "$test_file" "$backup_test"
    {
      echo "STAGE=120F28_R2"
      echo "MODULE_SHA256_BEFORE=$(sha256sum "$module"|awk '{print $1}')"
      echo "RUNNER_SHA256_BEFORE=$(sha256sum "$runner"|awk '{print $1}')"
      echo "TEST_SHA256_BEFORE=$(sha256sum "$test_file"|awk '{print $1}')"
      echo "MODULE_BACKUP=$backup_module"
      echo "RUNNER_BACKUP=$backup_runner"
      echo "TEST_BACKUP=$backup_test"
    } >"$backup_root/BACKUP_MANIFEST.txt"

    cmp -s "$module" "$backup_module" || return 128
    cmp -s "$runner" "$backup_runner" || return 128
    cmp -s "$test_file" "$backup_test" || return 128

    local tmp_module="$log_root/interleaved_wave_continuation.F28_R2.$$.py"
    local tmp_runner="$log_root/run_gpu3_interleaved_continuation_wave.F28_R2.$$.py"
    local tmp_test="$log_root/test_interleaved_wave_continuation.F28_R2.$$.py"

    cat >"$tmp_module" <<'PY_MODULE'
"""Lineage and state-reuse checks for a post-native-backup search wave."""

from __future__ import annotations

from typing import Any, Mapping, Sequence


INTERLEAVED_WAVE_CONTINUATION_CONTRACT = "interleaved-wave-continuation-v1"


class InterleavedWaveContinuationError(ValueError):
    pass


def validate_continuation_sources(
    *, commit: Mapping[str, Any], wave: Mapping[str, Any],
    workplan_sha256: str, checkpoint_sha256: str,
) -> tuple[Mapping[str, Any], ...]:
    if commit.get("exactly_once_backup_status") != "COMPLETE" \
            or commit.get("same_run_q_visit_update_status") != "COMPLETE" \
            or commit.get("next_wave_status") != "READY":
        raise InterleavedWaveContinuationError("native backup is not continuation-ready")
    if commit.get("source_wave_manifest_sha256") != wave.get("artifact_sha256"):
        raise InterleavedWaveContinuationError("commit/wave lineage differs")
    if commit.get("source_search_workplan_sha256") != workplan_sha256 \
            or wave.get("search_workplan_sha256") != workplan_sha256:
        raise InterleavedWaveContinuationError("continuation workplan binding differs")
    if commit.get("checkpoint_sha256") != checkpoint_sha256 \
            or wave.get("checkpoint_sha256") != checkpoint_sha256:
        raise InterleavedWaveContinuationError("continuation checkpoint binding differs")
    for key in ("target_id", "cycle_id", "run_id", "wave_index"):
        if commit.get(key) != wave.get(key):
            raise InterleavedWaveContinuationError(
                f"continuation {key} identity differs"
            )
    rows = commit.get("output_tree_snapshots")
    if not isinstance(rows, list) or not rows \
            or len(rows) != int(commit.get("root_count", -1)) \
            or len(rows) != int(wave.get("root_count", -1)):
        raise InterleavedWaveContinuationError("post-backup snapshot inventory differs")
    root_ids = [str(row.get("root_id", "")) for row in rows]
    if not all(root_ids) or len(root_ids) != len(set(root_ids)):
        raise InterleavedWaveContinuationError("post-backup root identity is duplicated")
    total_native = 0
    total_events = 0
    for row in rows:
        visits = int(row.get("root_visits", -1))
        native = int(row.get("native_terminal_backup_count", -1))
        events = row.get("applied_terminal_event_ids")
        if visits < 1 or native < 0 or not isinstance(events, list):
            raise InterleavedWaveContinuationError("post-backup tree state is invalid")
        if len(events) != native or len(events) != len(set(events)):
            raise InterleavedWaveContinuationError(
                "post-backup exactly-once event state differs"
            )
        total_native += native
        total_events += len(events)
    if total_native != total_events:
        raise InterleavedWaveContinuationError(
            "post-backup native/event totals differ"
        )
    return tuple(rows)


def audit_wave_reuse(
    *, committed_snapshots: Sequence[Mapping[str, Any]],
    per_root_results: Sequence[Mapping[str, Any]],
    output_snapshots: Sequence[Mapping[str, Any]], simulations_per_root: int,
) -> None:
    before = {str(value["root_id"]): value for value in committed_snapshots}
    wave_rows = {str(value["root_id"]): value for value in per_root_results}
    after = {str(value["root_id"]): value for value in output_snapshots}
    if len(before) != len(committed_snapshots) \
            or len(wave_rows) != len(per_root_results) \
            or len(after) != len(output_snapshots) \
            or set(before) != set(wave_rows) or set(before) != set(after):
        raise InterleavedWaveContinuationError("continuation root inventory differs")
    for root_id, left in before.items():
        middle, right = wave_rows[root_id], after[root_id]
        if int(middle["root_visit_count_before"]) != int(left["root_visits"]):
            raise InterleavedWaveContinuationError(
                "wave did not start from post-backup visits"
            )
        if int(middle["root_visit_count_after"]) \
                != int(left["root_visits"]) + int(simulations_per_root):
            raise InterleavedWaveContinuationError(
                "wave simulation visit delta differs"
            )
        native_before = int(left["native_terminal_backup_count"])
        events_before = sorted(left.get("applied_terminal_event_ids", ()))
        native_after = int(right["counters"]["native_terminal_backup_count"])
        events_after = sorted(right["applied_terminal_event_ids"])
        if native_after != native_before:
            raise InterleavedWaveContinuationError("native backup counter was lost")
        if events_after != events_before:
            raise InterleavedWaveContinuationError(
                "applied terminal event state was lost"
            )
        if len(events_after) != native_after:
            raise InterleavedWaveContinuationError(
                "continued tree exactly-once state differs"
            )


__all__ = [
    "INTERLEAVED_WAVE_CONTINUATION_CONTRACT",
    "InterleavedWaveContinuationError", "validate_continuation_sources",
    "audit_wave_reuse",
]
PY_MODULE

    cat >"$tmp_runner" <<'PY_RUNNER'
#!/usr/bin/env python3
"""Continue a real post-backup interleaved MCTS wave on physical GPU3."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import sys
from pathlib import Path
from typing import Any, Mapping

from foldbindrl.context.generalized_multi_scaffold import (
    canonical, load_content_addressed, sha256_file,
)
from foldbindrl.mcts.expanded_interleaved_root_workplan import (
    EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.gpu3_wave_runtime import (
    ActiveGPU3WaveInferenceAdapter, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
    audit_physical_gpu_binding, write_interleaved_wave_artifacts,
)
from foldbindrl.mcts.interleaved_canary_workplan import (
    INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
)
from foldbindrl.mcts.interleaved_native_backup_commit import (
    INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
)
from foldbindrl.mcts.interleaved_wave_continuation import (
    INTERLEAVED_WAVE_CONTINUATION_CONTRACT,
    InterleavedWaveContinuationError, audit_wave_reuse,
    validate_continuation_sources,
)
from foldbindrl.mcts.on_demand_rotamer_packing import (
    BBDepOnDemandPackingProvider, OnDemandRotamerPackingConfig,
)
from foldbindrl.mcts.packing_puct_executor import DynamicPackingSampleEncoder
from foldbindrl.mcts.packing_puct_tree_snapshot import (
    PACKING_PUCT_TREE_SNAPSHOT_CONTRACT, restore_tree,
)
from foldbindrl.mcts.persistent_on_demand_packing_cache import (
    PersistentOnDemandPackingProvider,
)
from foldbindrl.mcts.resumable_search_wave import (
    TERMINAL_CANDIDATE_LEDGER_CONTRACT, TerminalCandidateLedger,
    execute_resumable_search_wave,
)
from foldbindrl.model.active_policy_value_provider import ActivePolicyValueProvider
from foldbindrl.model.packing_aware_policy_value import (
    load_real_packing_policy_value_samples,
)
from foldbindrl.runtime.static_geometry_resolver import StaticGeometryResolver


def _write(root: Path, document: Mapping[str, Any]) -> tuple[Path, str]:
    payload = canonical(document)
    digest = hashlib.sha256(payload).hexdigest()
    root.mkdir(parents=True, exist_ok=True)
    output = root / f"{digest}.json"
    if output.exists() and output.read_bytes() != payload:
        raise InterleavedWaveContinuationError("continuation artifact collision")
    if not output.exists():
        temporary = output.with_suffix(output.suffix + f".tmp.{os.getpid()}")
        temporary.write_bytes(payload)
        os.replace(temporary, output)
    if sha256_file(output) != digest:
        raise InterleavedWaveContinuationError("continuation artifact hash differs")
    return output, digest


def _load_supported_workplan(path: Path):
    source = path.resolve()
    try:
        probe = json.loads(source.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise InterleavedWaveContinuationError(
            f"search workplan is not valid JSON: {error}"
        ) from error
    contract = str(probe.get("contract", ""))
    if contract not in {
        INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
        EXPANDED_INTERLEAVED_ROOT_WORKPLAN_CONTRACT,
    }:
        raise InterleavedWaveContinuationError(
            "search workplan contract is unsupported"
        )
    return load_content_addressed(source, contract)


def _task_map(document: Mapping[str, Any], label: str) -> dict[str, Mapping[str, Any]]:
    tasks = document.get("tasks")
    if not isinstance(tasks, list) or not tasks:
        raise InterleavedWaveContinuationError(f"{label} task inventory is absent")
    result = {str(value["root_id"]): value for value in tasks}
    if len(result) != len(tasks):
        raise InterleavedWaveContinuationError(f"{label} root identity is duplicated")
    return result


def _resolve_task_authority(
    *,
    committed: tuple[Mapping[str, Any], ...],
    workplan: Mapping[str, Any],
    historical_workplan: Mapping[str, Any] | None,
    historical_workplan_sha256: str | None,
    historical_commit: Mapping[str, Any] | None,
) -> tuple[dict[str, Mapping[str, Any]], set[str]]:
    committed_roots = {str(value["root_id"]) for value in committed}
    primary = _task_map(workplan, "primary workplan")
    if not set(primary) <= committed_roots:
        raise InterleavedWaveContinuationError(
            "primary workplan contains roots outside the continuation inventory"
        )
    missing = committed_roots - set(primary)
    if not missing:
        return primary, set()
    if historical_workplan is None or historical_commit is None \
            or historical_workplan_sha256 is None:
        raise InterleavedWaveContinuationError(
            "historical task authority is required for continuation"
        )
    if historical_commit.get("contract") != INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT \
            or historical_commit.get("exactly_once_backup_status") != "COMPLETE":
        raise InterleavedWaveContinuationError(
            "historical native-backup commit is incomplete"
        )
    if historical_commit.get("source_search_workplan_sha256") \
            != historical_workplan_sha256:
        raise InterleavedWaveContinuationError(
            "historical task/backup provenance differs"
        )
    historical_rows = historical_commit.get("output_tree_snapshots")
    if not isinstance(historical_rows, list) or not historical_rows:
        raise InterleavedWaveContinuationError(
            "historical backed-root inventory is absent"
        )
    historical_roots = {str(value["root_id"]) for value in historical_rows}
    if missing != historical_roots:
        raise InterleavedWaveContinuationError(
            "missing current tasks differ from historical backed roots"
        )
    historical = _task_map(historical_workplan, "historical workplan")
    if not missing <= set(historical) or set(primary) & missing:
        raise InterleavedWaveContinuationError(
            "historical task authority does not resolve current roots"
        )
    merged = dict(primary)
    for root_id in sorted(missing):
        merged[root_id] = historical[root_id]
    if set(merged) != committed_roots:
        raise InterleavedWaveContinuationError(
            "merged task authority does not cover continuation roots"
        )
    return merged, missing


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--project-root", required=True, type=Path)
    parser.add_argument("--target-id", required=True)
    parser.add_argument("--backup-commit", required=True, type=Path)
    parser.add_argument("--source-wave-manifest", required=True, type=Path)
    parser.add_argument("--search-workplan", required=True, type=Path)
    parser.add_argument("--historical-task-workplan", type=Path)
    parser.add_argument("--historical-backup-commit", type=Path)
    parser.add_argument("--packing-root-artifact", required=True, type=Path)
    parser.add_argument("--context-artifact", required=True, type=Path)
    parser.add_argument("--verified-context-artifact", required=True, type=Path)
    parser.add_argument("--packing-feature-artifact", required=True, type=Path)
    parser.add_argument("--field-artifact", required=True, type=Path)
    parser.add_argument("--rotamer-index-artifact", required=True, type=Path)
    parser.add_argument("--geometry-audit", required=True, type=Path)
    parser.add_argument("--scaffold-root", required=True, type=Path)
    parser.add_argument("--receptor", required=True, type=Path)
    parser.add_argument("--physical-gpu-id", default=3, type=int)
    parser.add_argument("--simulations-per-root", default=32, type=int)
    parser.add_argument("--inference-batch-size", default=16, type=int)
    parser.add_argument("--terminal-candidate-budget", default=16, type=int)
    parser.add_argument("--maximum-candidates-per-root", default=2, type=int)
    parser.add_argument("--on-demand-candidate-limit", default=8, type=int)
    parser.add_argument("--on-demand-cumulative-probability", default=0.95, type=float)
    parser.add_argument("--write", action="store_true")
    args = parser.parse_args(argv)

    try:
        project = args.project_root.resolve()
        gpu = audit_physical_gpu_binding(args.physical_gpu_id)

        commit_path, commit = load_content_addressed(
            args.backup_commit, INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
        )
        wave_path, wave = load_content_addressed(
            args.source_wave_manifest, INTERLEAVED_WAVE_ARTIFACT_CONTRACT,
        )
        workplan_path, workplan = _load_supported_workplan(args.search_workplan)

        historical_workplan_path = None
        historical_workplan = None
        historical_commit_path = None
        historical_commit = None
        if args.historical_task_workplan is not None \
                or args.historical_backup_commit is not None:
            if args.historical_task_workplan is None \
                    or args.historical_backup_commit is None:
                raise InterleavedWaveContinuationError(
                    "historical workplan and backup commit must be supplied together"
                )
            historical_workplan_path, historical_workplan = load_content_addressed(
                args.historical_task_workplan,
                INTERLEAVED_CANARY_WORKPLAN_CONTRACT,
            )
            historical_commit_path, historical_commit = load_content_addressed(
                args.historical_backup_commit,
                INTERLEAVED_NATIVE_BACKUP_COMMIT_CONTRACT,
            )

        active = ActivePolicyValueProvider.load_active(
            project, args.target_id, device="cuda:0"
        )
        adapter = ActiveGPU3WaveInferenceAdapter(active)

        wave_with_sha = {**wave, "artifact_sha256": wave_path.stem}
        committed = validate_continuation_sources(
            commit=commit, wave=wave_with_sha,
            workplan_sha256=workplan_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
        )
        if commit_path.stem != args.backup_commit.stem \
                or str(workplan.get("target_id")) != args.target_id \
                or str(workplan.get("cycle_id")) != str(wave["cycle_id"]) \
                or str(workplan.get("run_id")) != str(wave["run_id"]):
            raise InterleavedWaveContinuationError(
                "continuation run identity differs"
            )

        task_by_root, historical_root_ids = _resolve_task_authority(
            committed=committed,
            workplan=workplan,
            historical_workplan=historical_workplan,
            historical_workplan_sha256=(
                None if historical_workplan_path is None
                else historical_workplan_path.stem
            ),
            historical_commit=historical_commit,
        )

        roots_path, roots = load_content_addressed(
            args.packing_root_artifact,
            "packing-bound-mcts-seed-root-collection-v1",
        )
        _, verified = load_content_addressed(
            args.verified_context_artifact,
            "rotamer-verified-mcts-context-collection-v1",
        )

        ledger_path = Path(str(wave["terminal_candidate_ledger_cache_path"]))
        expected_ledger_sha = str(wave["terminal_candidate_ledger_artifact_sha256"])
        loaded_ledger_path, ledger_document = load_content_addressed(
            ledger_path, TERMINAL_CANDIDATE_LEDGER_CONTRACT,
        )
        ledger = TerminalCandidateLedger.create(
            run_id=str(ledger_document["run_id"]),
            issued_request_ids=ledger_document["issued_request_ids"],
            issued_node_ids=ledger_document["issued_node_ids"],
            issued_context_sequence_keys=ledger_document[
                "issued_context_sequence_keys"
            ],
        )
        if loaded_ledger_path.stem != expected_ledger_sha \
                or ledger.to_dict() != ledger_document \
                or ledger.run_id != str(wave["run_id"]):
            raise InterleavedWaveContinuationError(
                "source candidate ledger differs"
            )
        ledger_count_before = len(ledger_document["issued_request_ids"])
        if len(ledger_document["issued_node_ids"]) != ledger_count_before \
                or len(ledger_document["issued_context_sequence_keys"]) \
                    != ledger_count_before:
            raise InterleavedWaveContinuationError(
                "source candidate ledger inventory differs"
            )

        root_rows = roots.get("roots")
        context_rows = verified.get("contexts")
        if not isinstance(root_rows, list) or not isinstance(context_rows, list):
            raise InterleavedWaveContinuationError(
                "root/context runtime inventory is absent"
            )
        root_by_id = {str(value["root_id"]): value for value in root_rows}
        context_by_id = {str(value["context_id"]): value for value in context_rows}
        if len(root_by_id) != len(root_rows) \
                or len(context_by_id) != len(context_rows):
            raise InterleavedWaveContinuationError(
                "root/context runtime identity is duplicated"
            )

        samples = load_real_packing_policy_value_samples(
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            packing_seed_root_artifact=args.packing_root_artifact,
            packing_feature_artifact=args.packing_feature_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
        )
        sample_by_root = {str(value.base.root_id): value for value in samples}
        committed_root_ids = {str(value["root_id"]) for value in committed}
        if not committed_root_ids <= set(root_by_id) \
                or not committed_root_ids <= set(sample_by_root):
            raise InterleavedWaveContinuationError(
                "continuation root/sample runtime is incomplete"
            )

        resolver = StaticGeometryResolver(
            project_root=project,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            field_artifact=args.field_artifact,
            scaffold_root=args.scaffold_root,
            receptor_path=args.receptor,
        )
        raw_provider = BBDepOnDemandPackingProvider(
            project_root=project,
            resolver=resolver,
            context_artifact=args.context_artifact,
            verified_context_artifact=args.verified_context_artifact,
            index_artifact=args.rotamer_index_artifact,
            geometry_audit_artifact=args.geometry_audit,
            config=OnDemandRotamerPackingConfig(
                maximum_candidates_per_amino_acid=args.on_demand_candidate_limit,
                cumulative_probability=args.on_demand_cumulative_probability,
            ),
        )
        provider = PersistentOnDemandPackingProvider(
            raw_provider,
            cache_root=project / "cache" / "on_demand_packing_decisions",
        )

        trees = []
        for row in sorted(committed, key=lambda value: str(value["root_id"])):
            snapshot_path = Path(str(row["cache_path"]))
            loaded_path, document = load_content_addressed(
                snapshot_path, PACKING_PUCT_TREE_SNAPSHOT_CONTRACT,
            )
            if loaded_path.stem != row["artifact_sha256"] \
                    or document["snapshot_fingerprint"] \
                        != row["snapshot_fingerprint"]:
                raise InterleavedWaveContinuationError(
                    "post-backup snapshot binding differs"
                )
            root_id = str(row["root_id"])
            task = task_by_root[root_id]
            context_id = str(task["context_id"])
            if context_id not in context_by_id:
                raise InterleavedWaveContinuationError(
                    "continuation context runtime is absent"
                )
            tree = restore_tree(
                document,
                task=task,
                root_record=root_by_id[root_id],
                verified_context=context_by_id[context_id],
                expected_search_workplan_sha256=workplan_path.stem,
                expected_checkpoint_sha256=adapter.checkpoint_sha256,
                packing_provider=provider,
                static_geometry=resolver.resolve(context_id),
            )
            trees.append(tree)

        encoder = DynamicPackingSampleEncoder(on_demand_mode=True)
        initial_budget = int(roots["config"]["initial_mcts_mutation_budget"])

        def encode_leaf(tree, leaf):
            root_id = str(tree.task["root_id"])
            return encoder.encode(
                initial_sample=sample_by_root[root_id],
                parent_sequence=str(tree.root_record["parent_sequence"]),
                context=tree.context,
                node=leaf,
                initial_budget=initial_budget,
            )

        source_wave_index = int(wave["wave_index"])
        next_wave_index = source_wave_index + 1
        result = execute_resumable_search_wave(
            trees=tuple(trees),
            encode_leaf=encode_leaf,
            infer_batch=adapter.infer_batch,
            ledger=ledger,
            target_id=args.target_id,
            cycle_id=str(wave["cycle_id"]),
            run_id=str(wave["run_id"]),
            wave_index=next_wave_index,
            search_workplan_sha256=workplan_path.stem,
            checkpoint_sha256=adapter.checkpoint_sha256,
            simulations_per_root=args.simulations_per_root,
            inference_batch_size=args.inference_batch_size,
            terminal_candidate_budget=args.terminal_candidate_budget,
            maximum_candidates_per_root=args.maximum_candidates_per_root,
        )
        audit_wave_reuse(
            committed_snapshots=committed,
            per_root_results=result["per_root_results"],
            output_snapshots=result["tree_snapshots"],
            simulations_per_root=args.simulations_per_root,
        )

        next_ledger_document = result["terminal_candidate_ledger"]
        ledger_count_after = len(next_ledger_document["issued_request_ids"])
        fresh = int(result["fresh_terminal_request_count"])
        if ledger_count_after - ledger_count_before != fresh \
                or len(next_ledger_document["issued_node_ids"]) != ledger_count_after \
                or len(next_ledger_document["issued_context_sequence_keys"]) \
                    != ledger_count_after:
            raise InterleavedWaveContinuationError(
                "continuation candidate ledger delta differs"
            )

        wave_artifact = (
            write_interleaved_wave_artifacts(project, result)
            if args.write else None
        )
        terminal_yield_status = (
            "FRESH_TERMINAL_EVENTS"
            if fresh > 0 else "NO_FRESH_TERMINAL_EVENTS"
        )
        next_stage = (
            "NEW_TERMINAL_PORTFOLIO"
            if fresh > 0 else "SEARCH_SATURATION_REVIEW"
        )

        core = {
            "contract": INTERLEAVED_WAVE_CONTINUATION_CONTRACT,
            "target_id": args.target_id,
            "cycle_id": wave["cycle_id"],
            "run_id": wave["run_id"],
            "input_wave_index": source_wave_index,
            "wave_index": next_wave_index,
            "source_wave_manifest_sha256": wave_path.stem,
            "source_native_backup_commit_sha256": commit_path.stem,
            "source_search_workplan_sha256": workplan_path.stem,
            "source_candidate_ledger_sha256": loaded_ledger_path.stem,
            "source_historical_task_workplan_sha256": (
                None if historical_workplan_path is None
                else historical_workplan_path.stem
            ),
            "source_historical_backup_commit_sha256": (
                None if historical_commit_path is None
                else historical_commit_path.stem
            ),
            "historical_task_authority_root_count": len(historical_root_ids),
            "checkpoint_sha256": adapter.checkpoint_sha256,
            "root_count": len(trees),
            "simulations_per_root": args.simulations_per_root,
            "total_simulation_count": result["total_simulation_count"],
            "fresh_terminal_request_count": fresh,
            "terminal_yield_status": terminal_yield_status,
            "next_stage": next_stage,
            "candidate_ledger_issued_count_before": ledger_count_before,
            "candidate_ledger_issued_count_after": ledger_count_after,
            "candidate_ledger_reset": False,
            "input_root_visit_counts": {
                str(row["root_id"]): int(row["root_visits"])
                for row in committed
            },
            "output_root_visit_counts": {
                str(row["root_id"]): int(row["root_visit_count_after"])
                for row in result["per_root_results"]
            },
            "preserved_native_terminal_backup_count": sum(
                int(value["counters"]["native_terminal_backup_count"])
                for value in result["tree_snapshots"]
            ),
            "preserved_terminal_event_count": sum(
                len(value["applied_terminal_event_ids"])
                for value in result["tree_snapshots"]
            ),
            "same_run_q_visit_reuse_verified": True,
            "fresh_candidate_exclusion_verified": True,
            "wave_artifact": wave_artifact,
            "wave_result_fingerprint": result["wave_result_fingerprint"],
            "model_and_checkpoint_unchanged": True,
            "physical_gpu_id": args.physical_gpu_id,
            "gpu_binding_verified": gpu["gpu_binding_verified"],
            **adapter.statistics(),
            **provider.statistics(),
        }

        path = digest = None
        if args.write:
            path, digest = _write(
                project / "cache" / "interleaved_mcts_continuations",
                core,
            )

        print(json.dumps({
            "status": "PASS",
            **core,
            "artifact_sha256": digest,
            "cache_path": None if path is None else str(path),
            "roundtrip_verified": bool(
                path and digest and sha256_file(path) == digest
            ),
        }, sort_keys=True, separators=(",", ":")))
        return 0
    except Exception as error:
        print(json.dumps({"status": "FAIL", "reason": str(error)}, sort_keys=True))
        return 1


if __name__ == "__main__":
    sys.exit(main())
PY_RUNNER

    cat >"$tmp_test" <<'PY_TEST'
import pytest

from foldbindrl.mcts.interleaved_wave_continuation import (
    InterleavedWaveContinuationError,
    audit_wave_reuse,
    validate_continuation_sources,
)


def _wave():
    return {
        "artifact_sha256": "a" * 64,
        "target_id": "t",
        "cycle_id": "cycle",
        "run_id": "run",
        "wave_index": 1,
        "root_count": 2,
        "search_workplan_sha256": "b" * 64,
        "checkpoint_sha256": "c" * 64,
    }


def _commit():
    return {
        "target_id": "t",
        "cycle_id": "cycle",
        "run_id": "run",
        "wave_index": 1,
        "root_count": 2,
        "exactly_once_backup_status": "COMPLETE",
        "same_run_q_visit_update_status": "COMPLETE",
        "next_wave_status": "READY",
        "source_wave_manifest_sha256": "a" * 64,
        "source_search_workplan_sha256": "b" * 64,
        "checkpoint_sha256": "c" * 64,
        "output_tree_snapshots": [
            {
                "root_id": "native",
                "root_visits": 5,
                "native_terminal_backup_count": 1,
                "applied_terminal_event_ids": ["d" * 64],
            },
            {
                "root_id": "zero",
                "root_visits": 4,
                "native_terminal_backup_count": 0,
                "applied_terminal_event_ids": [],
            },
        ],
    }


def test_valid_continuation_accepts_native_and_zero_native_roots():
    rows = validate_continuation_sources(
        commit=_commit(),
        wave=_wave(),
        workplan_sha256="b" * 64,
        checkpoint_sha256="c" * 64,
    )
    assert len(rows) == 2
    audit_wave_reuse(
        committed_snapshots=rows,
        per_root_results=[
            {
                "root_id": "native",
                "root_visit_count_before": 5,
                "root_visit_count_after": 9,
            },
            {
                "root_id": "zero",
                "root_visit_count_before": 4,
                "root_visit_count_after": 8,
            },
        ],
        output_snapshots=[
            {
                "root_id": "native",
                "counters": {"native_terminal_backup_count": 1},
                "applied_terminal_event_ids": ["d" * 64],
            },
            {
                "root_id": "zero",
                "counters": {"native_terminal_backup_count": 0},
                "applied_terminal_event_ids": [],
            },
        ],
        simulations_per_root=4,
    )


def test_checkpoint_change_is_rejected():
    with pytest.raises(InterleavedWaveContinuationError):
        validate_continuation_sources(
            commit=_commit(),
            wave=_wave(),
            workplan_sha256="b" * 64,
            checkpoint_sha256="e" * 64,
        )


def test_native_event_count_mismatch_is_rejected():
    commit = _commit()
    commit["output_tree_snapshots"][0]["native_terminal_backup_count"] = 2
    with pytest.raises(
        InterleavedWaveContinuationError,
        match="exactly-once event state",
    ):
        validate_continuation_sources(
            commit=commit,
            wave=_wave(),
            workplan_sha256="b" * 64,
            checkpoint_sha256="c" * 64,
        )


def test_root_inventory_count_mismatch_is_rejected():
    commit = _commit()
    commit["root_count"] = 3
    with pytest.raises(
        InterleavedWaveContinuationError,
        match="snapshot inventory",
    ):
        validate_continuation_sources(
            commit=commit,
            wave=_wave(),
            workplan_sha256="b" * 64,
            checkpoint_sha256="c" * 64,
        )
PY_TEST

    local msha rsha tsha
    msha="$(sha256sum "$tmp_module"|awk '{print $1}')"
    rsha="$(sha256sum "$tmp_runner"|awk '{print $1}')"
    tsha="$(sha256sum "$tmp_test"|awk '{print $1}')"
    if [ "$msha" != "$repaired_module_sha" ]             || [ "$rsha" != "$repaired_runner_sha" ]             || [ "$tsha" != "$repaired_test_sha" ]; then
        rm -f "$tmp_module" "$tmp_runner" "$tmp_test"
        echo "STAGE_120F28_R2_STATUS=FAIL"
        echo "REASON=EMBEDDED_PAYLOAD_SHA_DIFFERS"
        echo "GPU_RUN_STARTED=false"
        return 128
    fi

    local validate_rc=0
    "$python_bin" - "$tmp_module" "$tmp_runner" "$tmp_test" >>"$log" 2>&1 <<'PY' || validate_rc=$?
import ast,sys
from pathlib import Path
for raw in sys.argv[1:]:
    p=Path(raw)
    ast.parse(p.read_text(encoding="utf-8"),filename=str(p))
print("F28_R2_PAYLOAD_AST=PASS")
PY
    if [ "$validate_rc" -ne 0 ]; then
        rm -f "$tmp_module" "$tmp_runner" "$tmp_test"
        echo "STAGE_120F28_R2_STATUS=FAIL"
        echo "REASON=PAYLOAD_AST_FAILED"
        echo "GPU_RUN_STARTED=false"
        return 128
    fi

    install -m 0644 "$tmp_module" "$module"
    install -m 0750 "$tmp_runner" "$runner"
    install -m 0644 "$tmp_test" "$test_file"
    rm -f "$tmp_module" "$tmp_runner" "$tmp_test"

    # Tests must pass against the generalized contract before GPU starts.
    local test_rc=0
    "$python_bin" -m py_compile "$module" "$runner" "$test_file" >>"$log" 2>&1 || test_rc=$?
    PYTHONPATH="$project/src" "$python_bin" -m pytest -q         "$test_file"         "$project/tests/unit/mcts/test_packing_puct_tree_snapshot.py"         "$project/tests/unit/mcts/test_resumable_search_wave.py"         -p no:cacheprovider >>"$log" 2>&1 || test_rc=$?

    PYTHONPATH="$project/src" "$python_bin" - "$f27_commit" "$source_wave"         "$expanded_workplan_sha" "$checkpoint_sha" >>"$log" 2>&1 <<'PY' || test_rc=$?
import json,sys
from pathlib import Path
from foldbindrl.mcts.interleaved_wave_continuation import validate_continuation_sources
commit=json.loads(Path(sys.argv[1]).read_text(encoding="utf-8"))
wave=json.loads(Path(sys.argv[2]).read_text(encoding="utf-8"))
wave={**wave,"artifact_sha256":Path(sys.argv[2]).stem}
rows=validate_continuation_sources(
    commit=commit,wave=wave,
    workplan_sha256=sys.argv[3],checkpoint_sha256=sys.argv[4]
)
if len(rows)!=10:
    raise SystemExit("F28_R2_REAL_TREE_COUNT_DIFFERS")
if sum(int(x["native_terminal_backup_count"]) for x in rows)!=7:
    raise SystemExit("F28_R2_REAL_NATIVE_COUNT_DIFFERS")
if sum(len(x["applied_terminal_event_ids"]) for x in rows)!=7:
    raise SystemExit("F28_R2_REAL_EVENT_COUNT_DIFFERS")
if sum(int(x["native_terminal_backup_count"])==0 for x in rows)!=4:
    raise SystemExit("F28_R2_REAL_ZERO_NATIVE_ROOT_COUNT_DIFFERS")
print("F28_R2_REAL_GENERALIZED_VALIDATOR=PASS")
PY

    "$python_bin" "$runner" --help >>"$log" 2>&1 || test_rc=$?

    if [ "$test_rc" -ne 0 ]; then
        cp -a "$backup_module" "$module"
        cp -a "$backup_runner" "$runner"
        cp -a "$backup_test" "$test_file"
        {
          echo "STAGE_120F28_R2_STATUS=FAIL"
          echo "REASON=GENERALIZED_CONTRACT_TEST_FAILED"
          echo "SOURCE_RESTORED_FROM_BACKUP=true"
          echo "GPU_RUN_STARTED=false"
          echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    # One bounded same-tree wave: input wave index 1 -> output wave index 2.
    local run_rc=0
    CUDA_VISIBLE_DEVICES="$gpu_id" PYTHONPATH="$project/src"     "$python_bin" "$runner"         --project-root "$project"         --target-id "$target_id"         --backup-commit "$f27_commit"         --source-wave-manifest "$source_wave"         --search-workplan "$workplan"         --historical-task-workplan "$historical_workplan"         --historical-backup-commit "$historical_commit"         --packing-root-artifact "$roots"         --context-artifact "$contexts"         --verified-context-artifact "$verified"         --packing-feature-artifact "$packing_features"         --field-artifact "$field"         --rotamer-index-artifact "$rotamer"         --geometry-audit "$geometry"         --scaffold-root "$scaffold_root"         --receptor "$receptor"         --physical-gpu-id "$gpu_id"         --simulations-per-root 32         --inference-batch-size 16         --terminal-candidate-budget 16         --maximum-candidates-per-root 2         --on-demand-candidate-limit 8         --on-demand-cumulative-probability 0.95         --write >"$result" 2>"$stderr_file" || run_rc=$?

    if [ "$run_rc" -ne 0 ]; then
        {
          echo "STAGE_120F28_R2_STATUS=FAIL"
          echo "REASON=SAME_TREE_CONTINUATION_RUNTIME_FAILED"
          echo "GPU_RUN_STARTED=true"
          echo "DO_NOT_RERUN_BEFORE_ARTIFACT_AUDIT=true"
          echo "RESULT=$result"
          echo "STDERR=$stderr_file"
          echo "BACKUP_ROOT=$backup_root"
          echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    local audit_rc=0
    "$python_bin" - "$result" "$report" "$f27_commit"         "$pointer_before" "$pointer" "$checkpoint_before" "$checkpoint"         "$source_wave_sha" "$f27_commit_sha" "$expanded_workplan_sha"         "$source_ledger_sha" >>"$log" 2>&1 <<'PY' || audit_rc=$?
import hashlib,json,sys
from pathlib import Path

(result_p,report_p,commit_p,pointer_before,pointer_p,checkpoint_before,
 checkpoint_p,source_wave_sha,commit_sha,workplan_sha,source_ledger_sha)=sys.argv[1:]

def sha(p):
    h=hashlib.sha256()
    with Path(p).open("rb") as f:
        for c in iter(lambda:f.read(1<<20),b""):
            h.update(c)
    return h.hexdigest()

r=json.loads(Path(result_p).read_text(encoding="utf-8"))
commit=json.loads(Path(commit_p).read_text(encoding="utf-8"))
required={
    "status":"PASS","target_id":"pdl1_generic_v1",
    "input_wave_index":1,"wave_index":2,
    "source_wave_manifest_sha256":source_wave_sha,
    "source_native_backup_commit_sha256":commit_sha,
    "source_search_workplan_sha256":workplan_sha,
    "source_candidate_ledger_sha256":source_ledger_sha,
    "historical_task_authority_root_count":2,
    "root_count":10,"simulations_per_root":32,
    "total_simulation_count":320,
    "candidate_ledger_issued_count_before":7,
    "candidate_ledger_reset":False,
    "preserved_native_terminal_backup_count":7,
    "preserved_terminal_event_count":7,
    "same_run_q_visit_reuse_verified":True,
    "fresh_candidate_exclusion_verified":True,
    "model_and_checkpoint_unchanged":True,
    "physical_gpu_id":3,"gpu_binding_verified":True,
    "roundtrip_verified":True,
}
for k,v in required.items():
    if r.get(k)!=v:
        raise SystemExit(f"F28_R2_RESULT_DIFFERS:{k}={r.get(k)!r}")

fresh=int(r["fresh_terminal_request_count"])
after=int(r["candidate_ledger_issued_count_after"])
if fresh<0 or fresh>16 or after!=7+fresh:
    raise SystemExit("F28_R2_LEDGER_DELTA_DIFFERS")
status="FRESH_TERMINAL_EVENTS" if fresh>0 else "NO_FRESH_TERMINAL_EVENTS"
next_stage="NEW_TERMINAL_PORTFOLIO" if fresh>0 else "SEARCH_SATURATION_REVIEW"
if r.get("terminal_yield_status")!=status or r.get("next_stage")!=next_stage:
    raise SystemExit("F28_R2_YIELD_CLASSIFICATION_DIFFERS")

before={str(x["root_id"]):int(x["root_visits"]) for x in commit["output_tree_snapshots"]}
if r.get("input_root_visit_counts")!=before:
    raise SystemExit("F28_R2_INPUT_VISITS_DIFFER")
for rid,v in r["output_root_visit_counts"].items():
    if int(v)!=before[rid]+32:
        raise SystemExit("F28_R2_OUTPUT_VISIT_DELTA_DIFFERS:"+rid)

wave=r.get("wave_artifact")
if not isinstance(wave,dict) or wave.get("status")!="PASS"         or wave.get("wave_index")!=2 or wave.get("root_count")!=10         or wave.get("roundtrip_verified") is not True:
    raise SystemExit("F28_R2_WAVE_ARTIFACT_DIFFERS")
wave_p=Path(str(wave["cache_path"])).resolve()
wave_sha=str(wave["artifact_sha256"])
if not wave_p.is_file() or wave_p.stem!=wave_sha or sha(wave_p)!=wave_sha:
    raise SystemExit("F28_R2_WAVE_HASH_DIFFERS")
wave_doc=json.loads(wave_p.read_text(encoding="utf-8"))
if len(wave_doc.get("tree_snapshot_artifacts",[]))!=10         or int(wave_doc.get("fresh_terminal_request_count",-1))!=fresh:
    raise SystemExit("F28_R2_WAVE_DOCUMENT_DIFFERS")

ledger_sha=str(wave_doc["terminal_candidate_ledger_artifact_sha256"])
ledger_p=Path(str(wave_doc["terminal_candidate_ledger_cache_path"])).resolve()
if not ledger_p.is_file() or ledger_p.stem!=ledger_sha or sha(ledger_p)!=ledger_sha:
    raise SystemExit("F28_R2_LEDGER_HASH_DIFFERS")
ledger=json.loads(ledger_p.read_text(encoding="utf-8"))
if len(ledger["issued_request_ids"])!=after:
    raise SystemExit("F28_R2_LEDGER_COUNT_DIFFERS")

cont_p=Path(str(r["cache_path"])).resolve()
cont_sha=str(r["artifact_sha256"])
if not cont_p.is_file() or cont_p.stem!=cont_sha or sha(cont_p)!=cont_sha:
    raise SystemExit("F28_R2_CONTINUATION_HASH_DIFFERS")

if sha(pointer_p)!=pointer_before:
    raise SystemExit("F28_R2_ACTIVE_POINTER_CHANGED")
if sha(checkpoint_p)!=checkpoint_before:
    raise SystemExit("F28_R2_CHECKPOINT_CHANGED")

report={
    "status":"PASS",
    "continuation_sha256":cont_sha,
    "continuation_path":str(cont_p),
    "wave_sha256":wave_sha,
    "wave_path":str(wave_p),
    "new_candidate_ledger_sha256":ledger_sha,
    "new_candidate_ledger_path":str(ledger_p),
    "input_wave_index":1,"wave_index":2,
    "root_count":10,"simulations_per_root":32,
    "total_simulation_count":320,
    "preserved_native_terminal_backup_count":7,
    "preserved_terminal_event_count":7,
    "fresh_terminal_request_count":fresh,
    "candidate_ledger_count_before":7,
    "candidate_ledger_count_after":after,
    "terminal_yield_status":status,
    "next_stage":next_stage,
    "checkpoint_sha256":r["checkpoint_sha256"],
}
Path(report_p).write_text(
    json.dumps(report,sort_keys=True,indent=2)+"\n",encoding="utf-8"
)
print("F28_R2_POST_AUDIT=PASS")
PY

    if [ "$audit_rc" -ne 0 ]; then
        {
          echo "STAGE_120F28_R2_STATUS=FAIL"
          echo "REASON=POST_RUN_AUDIT_FAILED"
          echo "GPU_RUN_STARTED=true"
          echo "DO_NOT_RERUN_BEFORE_ARTIFACT_AUDIT=true"
          echo "RESULT=$result"
          echo "REPORT=$report"
          echo "LOG=$log"
        } | tee "$summary"
        return 128
    fi

    if [ "$(sha256sum "$pointer"|awk '{print $1}')" != "$pointer_before" ]             || [ "$(sha256sum "$checkpoint"|awk '{print $1}')" != "$checkpoint_before" ]             || [ "$(sha256sum "$f27_commit"|awk '{print $1}')" != "$f27_before" ]             || [ "$(sha256sum "$source_wave"|awk '{print $1}')" != "$wave_before" ]             || [ "$(sha256sum "$workplan"|awk '{print $1}')" != "$workplan_before" ]; then
        echo "STAGE_120F28_R2_STATUS=FAIL"
        echo "REASON=IMMUTABLE_AUTHORITY_CHANGED"
        echo "GPU_RUN_STARTED=true"
        echo "REPORT=$report"
        return 128
    fi

    local continuation_sha continuation_path wave_sha wave_path new_ledger_sha
    local fresh before_count after_count yield_status next_stage
    continuation_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["continuation_sha256"])' "$report")"
    continuation_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["continuation_path"])' "$report")"
    wave_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["wave_sha256"])' "$report")"
    wave_path="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["wave_path"])' "$report")"
    new_ledger_sha="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["new_candidate_ledger_sha256"])' "$report")"
    fresh="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["fresh_terminal_request_count"])' "$report")"
    before_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["candidate_ledger_count_before"])' "$report")"
    after_count="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["candidate_ledger_count_after"])' "$report")"
    yield_status="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["terminal_yield_status"])' "$report")"
    next_stage="$("$python_bin" -c 'import json,sys;d=json.load(open(sys.argv[1]));print(d["next_stage"])' "$report")"

    {
      echo "STAGE_120F28_R2_STATUS=PASS"
      echo "UNIT_TEST_CONTRACT_UPDATED=true"
      echo "CONTINUATION_VALIDATOR_GENERALIZED=true"
      echo "MIXED_TASK_AUTHORITY_RESOLVED=true"
      echo "PRODUCTION_MODULE_SHA256=$repaired_module_sha"
      echo "PRODUCTION_RUNNER_SHA256=$repaired_runner_sha"
      echo "CONTINUATION_TEST_SHA256=$repaired_test_sha"
      echo "SOURCE_BACKUP_ROOT=$backup_root"
      echo "INPUT_WAVE_INDEX=1"
      echo "OUTPUT_WAVE_INDEX=2"
      echo "ROOT_COUNT=10"
      echo "SIMULATIONS_PER_ROOT=32"
      echo "TOTAL_SIMULATION_COUNT=320"
      echo "PRESERVED_NATIVE_TERMINAL_BACKUP_COUNT=7"
      echo "PRESERVED_TERMINAL_EVENT_COUNT=7"
      echo "FRESH_TERMINAL_REQUEST_COUNT=$fresh"
      echo "CANDIDATE_LEDGER_COUNT_BEFORE=$before_count"
      echo "CANDIDATE_LEDGER_COUNT_AFTER=$after_count"
      echo "CANDIDATE_LEDGER_RESET=false"
      echo "NEW_CANDIDATE_LEDGER_SHA256=$new_ledger_sha"
      echo "TERMINAL_YIELD_STATUS=$yield_status"
      echo "SAME_RUN_Q_VISIT_REUSE_VERIFIED=true"
      echo "ACTIVE_CHECKPOINT_UNCHANGED=true"
      echo "GPU3_USED=true"
      echo "GPU_SHARING_MODE=CAPACITY_AWARE_COEXISTENCE"
      echo "EXTERNAL_GPU3_COMPUTE_PIDS=$foreign_pids"
      echo "NO_FOREIGN_PROCESS_TERMINATED=true"
      echo "TERMINAL_EVALUATION_STARTED=false"
      echo "NATIVE_BACKUP_STARTED=false"
      echo "RL_REPLAY_STARTED=false"
      echo "TRAINING_STARTED=false"
      echo "CONTINUATION_SHA256=$continuation_sha"
      echo "CONTINUATION=$continuation_path"
      echo "WAVE_SHA256=$wave_sha"
      echo "WAVE=$wave_path"
      echo "REPORT=$report"
      echo "LOG=$log"
      echo "NEXT=$next_stage"
    } | tee "$summary"
}

main "$@"
